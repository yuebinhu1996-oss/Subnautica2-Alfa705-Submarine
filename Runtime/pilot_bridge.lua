-- ALFA-705 Live 6-DOF Bridge Piloting & Ocean Current Integration
-- Press F to Enter / Exit Comp 1 Bridge Command Chair (X=3.92m, Y=0, Z=+1.35m)
-- While piloting:
--   W / S       -> Forward / Reverse vector pump-jet thrust (180-deg reverse curtain)
--   A / D       -> Differential yaw steering
--   Q / E       -> Port / starboard strafe
--   Space / C   -> Vertical ascent / descent
--   1 / 2 / 3   -> Speed Gear (Slow 18 E/s | Standard 48 E/s | Flank 105 E/s)
--   LeftShift   -> Supercavitation Dash (2.8s, 260 E/s, 42 m/s burst)
--   Z           -> Depth-Hold + Dynamic Ocean-Current Hover Anchor (queries AUWEOverlapWaterCurrent)
--   X           -> Silent Running (Reactor 0 E/s -> Pure 12,000 E Keel Battery)

local GameplayInput = require("gameplay_input")
local SeatPose = require("helm_seat_pose")
local lift_ok, PilotLift = pcall(require,"pilot_lift")
local spec_ok, LiftGeometry = pcall(require,"pilot_lift_validation_spec")
local DEPTH_RESPONSE_PER_SEC = 1.2
local DEPTH_MAX_RECOVERY_CMS = 100.0
local DEPTH_MAX_CORRECTION_CMS = 400.0

local function finite_number(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function clamp_symmetric(value, limit)
    return math.max(-limit, math.min(limit, value))
end

local PilotBridge = {}
PilotBridge.__index = PilotBridge

function PilotBridge.new(alfa)
    local self = setmetatable({}, PilotBridge)
    self.alfa = alfa
    self.active = false
    self.pawn = nil
    self.controller = nil
    self.owns_move_lock = false
    self.helm_wait_for_release = true
    self.yaw_deg = 0.0
    self.loc = { X = 0.0, Y = 0.0, Z = 0.0 }
    -- Explicit scripted commands. Player controls use the native held-input snapshot.
    self.throttle_step = 0.0  -- -1.0 .. +1.0
    self.yaw_step = 0.0       -- -1.0 .. +1.0
    self.vert_step = 0.0      -- -1.0 .. +1.0
    self.terrain_hits = 0
    self.last_hit_warn = 0.0
    self.sweep_probes_ready = true
    return self
end

-- 8 exterior hull surface probes (local cm + outward normal) for WorldStatic-only terrain sweep
-- Only traces LEADING probes facing the movement direction so trailing probes never block escaping a rock!
-- Zero physical BoxComponents added -> NEVER blocks doorways, ladders, airlocks, or dry dock!
PilotBridge.HULL_PROBES = {
    { name = "Bow",       lx =   -20.0, ly =    0.0, lz =    0.0, nx = -1.0, ny =  0.0, nz =  0.0 },
    { name = "BowPort",   lx =  1000.0, ly = -390.0, lz =    0.0, nx = -0.5, ny = -0.86, nz = 0.0 },
    { name = "BowStbd",   lx =  1000.0, ly =  390.0, lz =    0.0, nx = -0.5, ny =  0.86, nz = 0.0 },
    { name = "MidPort",   lx =  3000.0, ly = -410.0, lz =    0.0, nx =  0.0, ny = -1.0, nz =  0.0 },
    { name = "MidStbd",   lx =  3000.0, ly =  410.0, lz =    0.0, nx =  0.0, ny =  1.0, nz =  0.0 },
    { name = "Stern",     lx =  6020.0, ly =    0.0, lz =    0.0, nx =  1.0, ny =  0.0, nz =  0.0 },
    { name = "SailCrown", lx =  2100.0, ly =    0.0, lz =  610.0, nx =  0.0, ny =  0.0, nz =  1.0 },
    { name = "Keel",      lx =  3000.0, ly =    0.0, lz = -410.0, nx =  0.0, ny =  0.0, nz = -1.0 },
}

function PilotBridge:check_hull_terrain_sweep(sub, dx, dy, dz, yaw)
    local step_len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if step_len < 1.0 then return false, nil end

    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if not ksl or not ksl:IsValid() then return false, nil end
    local world = nil
    pcall(function() world = sub:GetWorld() end)
    if not world or not world:IsValid() then return false, nil end

    local inv_len = 1.0 / step_len
    local dir_x, dir_y, dir_z = dx * inv_len, dy * inv_len, dz * inv_len
    -- Extend trace by 120cm (1.2m) ahead of step for clean stand-off before rock contact
    local ext_x = dx + dir_x * 120.0
    local ext_y = dy + dir_y * 120.0
    local ext_z = dz + dir_z * 120.0

    local rad = math.rad(yaw or self.yaw_deg)
    local c_y, s_y = math.cos(rad), math.sin(rad)
    -- Convert movement unit direction into submarine local space to filter leading probes only
    local local_dir_x =  dir_x * c_y + dir_y * s_y
    local local_dir_y = -dir_x * s_y + dir_y * c_y
    local local_dir_z =  dir_z

    local ignore_actors = { sub }
    if self.pawn and self.pawn:IsValid() then
        table.insert(ignore_actors, self.pawn)
    end
    -- ObjectTypeQuery1 (0) = ECC_WorldStatic ONLY (ignores Pawn, Vehicle, and interior props!)
    local world_static_only = { 0 }

    for _, pr in ipairs(PilotBridge.HULL_PROBES) do
        -- Skip trailing probes facing away from motion (e.g., Stern when moving forward)
        local facing = pr.nx * local_dir_x + pr.ny * local_dir_y + pr.nz * local_dir_z
        if facing > 0.05 then
            local sx = self.loc.X + pr.lx * c_y - pr.ly * s_y
            local sy = self.loc.Y + pr.lx * s_y + pr.ly * c_y
            local sz = self.loc.Z + pr.lz
            local start_v = { X = sx, Y = sy, Z = sz }
            local end_v   = { X = sx + ext_x, Y = sy + ext_y, Z = sz + ext_z }
            local hit_res = {}
            local ok_t, did_hit = pcall(function()
                return ksl:LineTraceSingleForObjects(
                    world, start_v, end_v, world_static_only,
                    false, ignore_actors, 0, hit_res, true,
                    { R = 1.0, G = 0.0, B = 0.0, A = 1.0 },
                    { R = 0.0, G = 1.0, B = 0.0, A = 1.0 },
                    0.0
                )
            end)
            if ok_t and did_hit then
                return true, pr.name
            end
        end
    end
    return false, nil
end

local function object_name(object)
    if not object or not object:IsValid() then return nil end
    local name = object:GetFullName()
    return type(name) == "string" and name ~= "" and name or nil
end

local function pawn_in_world(controller, sub)
    local local_player = controller.IsLocalPlayerController or controller.IsLocalController
    if not local_player or not local_player(controller) then return nil end
    local pawn = controller.Pawn
    local hull_world = object_name(sub:GetWorld())
    if object_name(pawn) and hull_world and object_name(pawn:GetWorld()) == hull_world
        and object_name(controller:GetWorld()) == hull_world then
        return pawn
    end
end

local function find_local_pilot(sub)
    for _, controller in ipairs(FindAllOf("PlayerController") or {}) do
        local ok, pawn = pcall(function()
            if object_name(controller) then return pawn_in_world(controller, sub) end
        end)
        if ok and pawn then return controller, pawn end
    end
end

function PilotBridge:sync_from_actor()
    local ok, location, rotation = pcall(function()
        local sub = self.alfa.sub_actor
        assert(object_name(sub), "Invalid hull")
        return sub:K2_GetActorLocation(), sub:K2_GetActorRotation()
    end)
    if not ok or not location or not rotation or type(location.X) ~= "number"
        or type(location.Y) ~= "number" or type(location.Z) ~= "number" or type(rotation.Yaw) ~= "number" then
        return false
    end
    self.loc = {X=location.X,Y=location.Y,Z=location.Z}
    self.yaw_deg = rotation.Yaw
    return true
end

function PilotBridge:release_move_lock()
    local controller = self.lock_controller
    if not controller then return true end
    local ok, valid = pcall(function() return controller:IsValid() end)
    if not ok then return false end
    if valid and not pcall(function() controller:SetIgnoreMoveInput(false) end) then
        return false
    end
    self.lock_controller = nil
    return true
end

local function refresh_helm_ui(self, message)
    if self.alfa.fx then
        pcall(function() self.alfa.fx:set_piloting_prompt(self.active) end)
    end
    if self.alfa.hud then
        pcall(function()
            self.alfa.hud:clear_hover_prompt()
            if message then self.alfa.hud:notify(message, 2.5) end
        end)
    end
end

function PilotBridge:finish_piloting()
    local was_active = self.active
    local seat = self.seat
    self:stop_lift_motion()
    if was_active then self:all_stop(true) end
    self:release_hover_hold()
    self.active = false
    self.controller, self.pawn, self.hull_name, self.pawn_name = nil, nil, nil, nil
    local seat_released = self:release_seat()
    local released = self:release_move_lock() and seat_released
    if seat and seat.input_token then GameplayInput.release_helm_keys(FindAllOf,seat.input_token) end
    if seat_released and seat and seat.lift and not seat.lift:at_boarding_height() then
        self:recover_empty_platform(seat.lift, seat.hull_name)
    end
    if was_active then
        refresh_helm_ui(self, released and "Exited Bridge Command Chair" or "Bridge released. Restoring movement input.")
    end
    return released
end

function PilotBridge:owns_pilot_pair()
    local ok, owned = pcall(function()
        local hull = self.alfa.sub_actor
        if object_name(hull) ~= self.hull_name or not self.hull_name then return false end
        if not object_name(self.controller) or object_name(self.pawn) ~= self.pawn_name then return false end
        return object_name(pawn_in_world(self.controller, hull)) == self.pawn_name
    end)
    return ok and owned == true
end

function PilotBridge:validate_pilot()
    if self.pose_cleanup_seat and SeatPose.stop(self.pose_cleanup_seat,false) then
        self.pose_cleanup_seat=nil
    end
    if not self.active then
        self:release_seat()
        self:release_move_lock()
        return false
    end
    if not self:owns_pilot_pair() or not self:has_seat_attachment() then
        self:finish_piloting()
        return false
    end
    local seat=self.seat
    if seat and not seat.leaving and seat.helm_pose and not seat.pose_fallback then
        local state=SeatPose.update(seat)
        if state=="failed" then
            seat.pose_fallback=true
            -- An unavailable pose is a visual degradation, not a reason to
            -- deny the pre-existing helm interaction or movement lock.
            SeatPose.stop(seat,true)
            seat.pose_ready=true
        elseif state=="ready" then
            seat.pose_ready=true
        end
        if seat.pose_ready and seat.lift and not seat.pose_lift_started then
            seat.pose_lift_started=true
            seat.lift:move_to(true)
            if not pcall(self.service_lift_motion,self) then
                seat.lift:disembark()
                self:finish_piloting()
                return false
            end
        end
    elseif seat and seat.pose_fallback and seat.helm_pose then
        SeatPose.stop(seat,true)
    end
    return true
end

function PilotBridge:place_in_chair(pawn, lift)
    local rad = math.rad(self.yaw_deg)
    local location = { X=self.loc.X+math.cos(rad)*392, Y=self.loc.Y+math.sin(rad)*392, Z=self.loc.Z+135 }
    local ok, moved = pcall(function()
        if lift then
            local mathlib = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
            location = mathlib:TransformLocation(self.alfa.sub_actor:GetTransform(),LiftGeometry.seat_pawn_center)
        end
        if pawn:K2_SetActorLocation(location, false, {}, true) == true then return true end
        local actual = pawn:K2_GetActorLocation()
        return actual and math.abs(actual.X-location.X)<1 and math.abs(actual.Y-location.Y)<1
            and math.abs(actual.Z-location.Z)<1
    end)
    return ok and moved == true
end

function PilotBridge:release_seat()
    local seat = self.seat
    if not seat then return true end
    -- Keep movement/input restoration independent from optional animation API
    -- failures. Only a still-owned pose is retried in the existing update loop.
    if not SeatPose.stop(seat,false) then self.pose_cleanup_seat=seat end
    local ok, released = pcall(function()
        if not object_name(seat.pawn) then return true end
        local parent = object_name(seat.pawn:GetAttachParentActor())
        if parent == seat.hull_name then
            seat.pawn:K2_DetachFromActor(1, 1, 1) -- Keep world transform.
            if object_name(seat.pawn:GetAttachParentActor()) == parent then return false end
        end
        if seat.placed and not seat.committed then
            seat.pawn:K2_SetActorLocation(seat.origin, false, {}, true)
            seat.placed = false
        end
        if object_name(seat.movement) and seat.movement.MovementMode == 0 then
            seat.movement:SetMovementMode(seat.mode, seat.custom)
            if seat.movement.MovementMode == 0 and seat.mode ~= 0 then return false end
        end
        return true
    end)
    if ok and released then self.seat = nil end
    return ok and released == true
end

function PilotBridge:attach_seat(pawn, sub, lift)
    local ok, attached = pcall(function()
        if object_name(pawn:GetAttachParentActor()) then return false end
        local movement = pawn.CharacterMovement
        if not object_name(movement) or movement.MovementMode == 0 then return false end
        local origin = pawn:K2_GetActorLocation()
        self.seat = {
            pawn = pawn, movement = movement, hull_name = object_name(sub), lift = lift,
            mode = movement.MovementMode, custom = movement.CustomMovementMode,
            origin = { X = origin.X, Y = origin.Y, Z = origin.Z },
        }
        if lift then self:remember_boarding_location(self.seat,sub) end
        movement:StopMovementImmediately()
        movement:DisableMovement()
        if movement.MovementMode ~= 0 or not self:place_in_chair(pawn, lift) then return false end
        self.seat.placed = true
        pawn:K2_AttachToActor(sub, FName("None"), 1, 1, 1, false) -- Keep world transform.
        if object_name(pawn:GetAttachParentActor()) ~= self.seat.hull_name then return false end
        return not lift or lift:carry_pawn(pawn)
    end)
    return ok and attached == true
end

function PilotBridge:has_seat_attachment()
    local seat = self.seat
    if not seat then return false end
    local ok, attached = pcall(function()
        return object_name(seat.pawn:GetAttachParentActor()) == seat.hull_name
            and seat.movement.MovementMode == 0
            and (not seat.lift or object_name(seat.pawn.RootComponent:GetAttachParent()) == object_name(seat.lift.deck))
    end)
    return ok and attached == true
end

function PilotBridge:remember_boarding_location(seat, sub)
    local mathlib = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    seat.boarding_location = mathlib:InverseTransformLocation(sub:GetTransform(),seat.origin)
end

function PilotBridge:find_boarding_exit(seat)
    local sub = self.alfa.sub_actor
    local mathlib = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local world = seat.pawn:GetWorld()
    local frame = sub:GetTransform()
    local capsule = seat.pawn.CapsuleComponent
    local radius = capsule:GetScaledCapsuleRadius() - 1
    local height = (seat.original_half or capsule:GetScaledCapsuleHalfHeight()) - 1
    local entry = seat.boarding_location
    local fallback = LiftGeometry.boarding_exit
    local options = {
        fallback,
        {X=fallback.X,Y=-fallback.Y,Z=fallback.Z},
    }
    if entry and entry.X>=410 and entry.X<=555 and math.abs(entry.Y)>=55 and math.abs(entry.Y)<=130
        and entry.Z>=75 and entry.Z<=130 then
        table.insert(options,1,{X=entry.X,Y=entry.Y,Z=entry.Z+2})
    end
    for _, local_position in ipairs(options) do
        local target = mathlib:TransformLocation(frame,local_position)
        local end_point = {X=target.X,Y=target.Y,Z=target.Z+1.0}
        local hit, clear = {}, {R=0,G=0,B=0,A=0}
        local blocked = system:CapsuleTraceSingle(world,target,end_point,radius,height,0,true,
            {seat.pawn},0,hit,true,clear,clear,0)
        if blocked == false then return target end
    end
end

function PilotBridge:finish_at_boarding_height()
    local seat = self.seat
    self:stop_lift_motion()
    local ok, placed = pcall(function()
        local location = self:find_boarding_exit(seat)
        return location and seat.pawn:K2_SetActorLocation(location,false,{},true)
    end)
    if not ok or placed~=true then
        refresh_helm_ui(self,"Boarding exit blocked. Press F to retry.")
        return false,"Boarding exit blocked"
    end
    return self:finish_piloting(),"Exited Bridge Command Chair"
end

function PilotBridge:platform_for(sub)
    if not lift_ok or not spec_ok then return nil end
    local hull_name = object_name(sub)
    if self.platform_hull == hull_name then return self.platform end
    local ok, platform = pcall(PilotLift.bind,sub,LiftGeometry.stroke_cm,LiftGeometry.duration)
    if not ok then return nil, tostring(platform) end
    self.platform, self.platform_hull = platform, hull_name
    for _, panel in ipairs(self.alfa.fx.live_console_screens or {}) do
        if panel.key == "helm_speed" or panel.key == "helm_power" then
            pcall(function() panel.actor:K2_AttachToComponent(platform.deck,FName("None"),1,1,1,false) end)
        end
    end
    return platform
end

function PilotBridge:stop_lift_motion()
    self.lift_motion = nil
end

function PilotBridge:advance_lift_motion(request)
    local lift, seat = request.lift, request.seat
    if object_name(self.alfa.sub_actor)~=request.hull_name then self:stop_lift_motion(); return end
    if seat then
        if not self:validate_pilot() or self.seat~=seat then return end
        if not self:has_seat_attachment() then
            local mode = tostring(seat.movement.MovementMode)
            local actor = tostring(object_name(seat.pawn:GetAttachParentActor()))
            local parent = tostring(object_name(seat.pawn.RootComponent:GetAttachParent()))
            error("Lift passenger attachment lost: mode="..mode.." owner="..actor.." parent="..parent)
        end
    end
    local now = request.system:GetGameTimeInSeconds(request.world)
    local dt=math.min(0.10,math.max(0,now-request.previous))
    request.previous=now
    if not seat then
        lift:tick(dt)
        if lift:at_boarding_height() or now>=request.deadline then
            if not lift:at_boarding_height() then print("[ALFA-705][LIFT] Empty platform could not return to boarding height") end
            self:stop_lift_motion()
        end
        return
    end
    assert(lift:tick(dt),"Lift stage stopped")
    if lift:at_boarding_height() and seat.leaving then
        self:finish_at_boarding_height()
    elseif lift:at_piloting_height() then
        self:stop_lift_motion()
    end
end

function PilotBridge:queue_lift_motion(lift, hull, seat)
    local system=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local world=hull:GetWorld()
    local now=system:GetGameTimeInSeconds(world)
    if not self.lift_frame then
        self.lift_frame=LoopInGameThreadAfterFrames(1,function()
            local request=self.lift_motion
            if not request then return end
            local ok, err=pcall(self.advance_lift_motion,self,request)
            if ok then return end
            print("[ALFA-705][LIFT] "..tostring(err))
            self:stop_lift_motion()
            if request.seat and self.seat==request.seat then
                request.lift:disembark()
                if request.lift:at_boarding_height() then self:finish_at_boarding_height()
                else refresh_helm_ui(self,"Platform stopped. Press F to return to the boarding deck.") end
            end
        end)
    end
    self.lift_motion={
        lift=lift, seat=seat, world=world, system=system, hull_name=object_name(hull),
        previous=now, deadline=now+LiftGeometry.duration+1,
    }
end

function PilotBridge:recover_empty_platform(lift, hull_name)
    local hull=self.alfa.sub_actor
    if object_name(hull)~=hull_name then return end
    lift:disembark()
    local ok, err=pcall(self.queue_lift_motion,self,lift,hull,nil)
    if not ok then print("[ALFA-705][LIFT] Empty platform recovery: "..tostring(err)) end
end

function PilotBridge:service_lift_motion()
    self:queue_lift_motion(self.seat.lift,self.alfa.sub_actor,self.seat)
end

function PilotBridge:request_leave()
    local seat = self.seat
    if seat and seat.lift and not seat.lift:at_boarding_height() then
        self:all_stop(true)
        seat.leaving = true
        self:release_hover_hold()
        seat.lift:disembark()
        if not self.lift_motion then
            local ready = pcall(self.service_lift_motion,self)
            if not ready then return false,"Platform recovery could not start" end
        end
        refresh_helm_ui(self,"Returning platform to boarding height")
        return true,"Returning platform to boarding height"
    end
    if seat and seat.lift then return self:finish_at_boarding_height() end
    local released = self:finish_piloting()
    return released,released and "Exited Bridge Command Chair" or "Bridge released. Restoring movement input."
end

function PilotBridge:ready_for_helm()
    local seat = self.seat
    return self.active and seat and seat.pose_ready==true and not seat.leaving
        and (not seat.lift or seat.lift:at_piloting_height())
end

function PilotBridge:prepare_exit(exit_world, delay, resume)
    self.exiting = true
    local attempts = 0
    local function proceed()
        attempts = attempts + 1
        if self:finish_piloting() then
            local ok, accepted = pcall(exit_world)
            if ok and accepted then return end
        elseif attempts < 20 then
            local ok = pcall(delay, 100, proceed)
            if ok then return end
        end
        self.exiting = false
        resume()
    end
    proceed()
end

function PilotBridge:toggle_piloting(expected_pawn)
    if self.exiting then return false, "Exit pending" end
    if self.active then
        local _, message = self:request_leave()
        return self.active, message
    end
    if not self:release_seat() or not self:release_move_lock() then return false, "Restoring previous movement input" end
    if not self:sync_from_actor() then return false, "Unable to resolve active submarine pose" end
    local sub = self.alfa.sub_actor
    local lift, lift_error = self:platform_for(sub)
    if lift_error then return false, "Unable to bind pilot platform: " .. lift_error end
    if lift and not lift:at_boarding_height() then return false, "Platform has not returned to boarding height" end
    local ok, controller, pawn, hull_name, pawn_name = pcall(function()
        local pc, occupant = find_local_pilot(sub)
        local occupant_name = object_name(occupant)
        if expected_pawn and object_name(expected_pawn) ~= occupant_name then return nil end
        return pc, occupant, object_name(sub), occupant_name
    end)
    if not ok or not controller or not pawn_name then return false, "No local player pawn in this world" end
    if not pcall(function() controller:SetIgnoreMoveInput(true) end) then
        return false, "Unable to reserve movement input"
    end
    self.lock_controller = controller
    self.controller, self.pawn, self.hull_name, self.pawn_name = controller, pawn, hull_name, pawn_name
    if not self:owns_pilot_pair() or not self:attach_seat(pawn, sub, lift) or not self:owns_pilot_pair() then
        self:finish_piloting()
        return false, "Unable to seat the local player"
    end
    self.seat.committed = true
    self.seat.input_token = {}
    self.active = true
    local world
    pcall(function() world=sub:GetWorld() end)
    if world then GameplayInput.refresh_helm_keys(FindAllOf,self,sub,world) end
    self:all_stop(true)
    local started=SeatPose.start(self.seat,sub,controller)
    self.seat.pose_ready=not started
    if not started then
        self.seat.pose_fallback=true
        SeatPose.stop(self.seat,true)
    end
    if lift and self.seat.pose_ready then
        self.seat.pose_lift_started=true
        lift:move_to(true)
        local ready = pcall(self.service_lift_motion,self)
        if not ready then
            lift:disembark()
            self:finish_piloting()
            return false,"Platform motion could not start"
        end
    end
    refresh_helm_ui(self)
    if self.seat and self.seat.committed and self:owns_pilot_pair() and self.alfa.hud then
        local hint = "Bridge seat: press F to exit."
        local shown = false
        pcall(function()
            shown = self.alfa.hud:notify_helm_exit_hint(self.pawn:GetWorld(),self.pawn,hint)
        end)
        if not shown then
            pcall(function() self.alfa.hud:notify(hint,2.5) end)
        end
    end
    return true, started and "Bridge chair: preparing seated pose" or "Bridge chair: native pose unavailable; helm ready"
end

function PilotBridge:adjust_throttle(delta)
    if not self:ready_for_helm() then return end
    self.throttle_step = math.max(-1.0, math.min(1.0, self.throttle_step + delta))
    if math.abs(self.throttle_step) < 0.05 then self.throttle_step = 0.0 end
    self.alfa.propulsion.input.forward = self.throttle_step
    print(string.format("[ALFA-705] Helm Throttle: %+.0f%% (Gear %d)", self.throttle_step * 100, self.alfa.propulsion.gear))
end

function PilotBridge:adjust_yaw(delta)
    if not self:ready_for_helm() then return end
    self.yaw_step = math.max(-1.0, math.min(1.0, self.yaw_step + delta))
    if math.abs(self.yaw_step) < 0.05 then self.yaw_step = 0.0 end
    self.alfa.propulsion.input.yaw = self.yaw_step
    print(string.format("[ALFA-705] Helm Rudder: %+.0f%%", self.yaw_step * 100))
end

function PilotBridge:adjust_vertical(delta)
    if not self:ready_for_helm() then return end
    self.vert_step = math.max(-1.0, math.min(1.0, self.vert_step + delta))
    if math.abs(self.vert_step) < 0.05 then self.vert_step = 0.0 end
    self.alfa.propulsion.input.vertical = self.vert_step
    if self.vert_step ~= 0.0 then self.depth_target_z = nil end
    print(string.format("[ALFA-705] Ballast Vertical: %+.0f%%", self.vert_step * 100))
end

function PilotBridge:suspend_helm_input()
    self.helm_wait_for_release = true
    self.throttle_step, self.yaw_step, self.vert_step = 0.0, 0.0, 0.0
    local prop = self.alfa.propulsion
    local input = prop.input
    input.forward, input.yaw, input.vertical, input.strafe = 0.0, 0.0, 0.0, 0.0
    prop:stop_helm_boost()
end

function PilotBridge:apply_held_helm_input(axes, any)
    if not axes then
        self:suspend_helm_input()
        return
    end
    if self.helm_wait_for_release then
        if not any then self.helm_wait_for_release = false end
        return
    end
    local prop = self.alfa.propulsion
    local input = prop.input
    if any then
        self.throttle_step, self.yaw_step, self.vert_step = 0.0, 0.0, 0.0
    end
    input.forward = any and axes.forward or self.throttle_step
    input.yaw = any and axes.yaw or self.yaw_step
    input.vertical = any and axes.vertical or self.vert_step
    input.strafe = axes.strafe
    if input.vertical ~= 0.0 then self.depth_target_z = nil end
    if axes.forward <= 0 then prop:stop_helm_boost() end
end

function PilotBridge:all_stop(quiet)
    if not self.active then return end
    self:suspend_helm_input()
    local prop = self.alfa.propulsion
    prop:stop_helm_boost(true)
    prop.vel.X, prop.vel.Y, prop.vel.Z, prop.yaw_rate = 0.0, 0.0, 0.0, 0.0
    if not quiet then print("[ALFA-705] ALL STOP!") end
end

function PilotBridge:release_hover_hold()
    self.depth_target_z = nil
    local prop = self.alfa.propulsion
    prop.depth_hold = false
    if self.bridge_hover_hold then prop.current_anchor = false end
    self.bridge_hover_hold = false
end

function PilotBridge:read_depth_world_z()
    local ok, z = pcall(function()
        return self.alfa.sub_actor:K2_GetActorLocation().Z
    end)
    if ok and finite_number(z) then return z end
end

function PilotBridge:toggle_hover_hold()
    if not self:validate_pilot() or not self:ready_for_helm() then
        return false, "Sit at the helm to use depth hold and anchor"
    end
    if self.bridge_hover_hold then
        self:release_hover_hold()
        return true, "Depth hold and current anchor: RELEASED"
    end
    local prop = self.alfa.propulsion
    if prop.pms.power_depleted then return false, "Depth hold and anchor require power" end
    local z = self:read_depth_world_z()
    if z == nil then return false, "Unable to read hull depth" end

    self.bridge_hover_hold = true
    prop.depth_hold = true
    prop.current_anchor = true
    if prop.input.vertical == 0.0 then self.depth_target_z = z end
    return true, "Depth hold and current anchor: LOCKED"
end

function PilotBridge:depth_correction_cms()
    local prop = self.alfa.propulsion
    if not prop.depth_hold or prop.pms.power_depleted or prop.input.vertical ~= 0.0
        or not self:ready_for_helm() then
        self.depth_target_z = nil
        return 0.0
    end
    local z = self:read_depth_world_z()
    if z == nil then
        self.depth_target_z = nil
        return 0.0
    end
    self.loc.Z = z
    self.depth_target_z = self.depth_target_z or z
    local error_cm = self.depth_target_z - z
    local recovery = clamp_symmetric(error_cm * DEPTH_RESPONSE_PER_SEC, DEPTH_MAX_RECOVERY_CMS)
    -- Cancel residual vertical speed and drift within the available control authority.
    return clamp_symmetric(recovery - prop.vel.Z - prop.current_drift_cms.Z, DEPTH_MAX_CORRECTION_CMS)
end

local function wrapped_yaw(delta)
    return (delta + 180.0) % 360.0 - 180.0
end

local function native_hull_yaw(hull)
    local ok, yaw = pcall(function() return hull:K2_GetActorRotation().Yaw end)
    if ok and finite_number(yaw) then return yaw end
end

function PilotBridge:tick(dt)
    if not self:validate_pilot() then return false end
    if not self:has_seat_attachment() then
        self:finish_piloting()
        return false
    end
    local seat, controller, hull = self.seat, self.controller, self.alfa.sub_actor
    local planned_turn = self.alfa.propulsion.yaw_rate * dt
    local should_follow = seat and seat.committed and not self.exiting and not self.helm_wait_for_release
        and self:ready_for_helm() and finite_number(planned_turn) and math.abs(planned_turn) > .001
    local before_yaw = should_follow and native_hull_yaw(hull)
    local correction = self:depth_correction_cms()
    local ok, moved = pcall(self.step_hull, self, dt, correction)
    if not ok or not moved then
        self:finish_piloting()
        return false
    end
    if not self:validate_pilot() then return false end
    if before_yaw and self.seat == seat and self.controller == controller and self.alfa.sub_actor == hull
        and seat.committed and not self.exiting and not self.helm_wait_for_release and self:ready_for_helm() then
        local after_yaw = native_hull_yaw(hull)
        local delta = after_yaw and wrapped_yaw(after_yaw - before_yaw)
        -- Apply only the completed helm turn. An external rotation/invalid
        -- snapshot must not cause a later camera snap.
        if delta and math.abs(delta) > .001 and delta * planned_turn > 0.0
            and math.abs(delta) <= math.abs(planned_turn) + .05 then
            pcall(function()
                local view = controller:GetControlRotation()
                if finite_number(view.Pitch) and finite_number(view.Yaw) and finite_number(view.Roll) then
                    controller:SetControlRotation({
                        Pitch = view.Pitch, Yaw = wrapped_yaw(view.Yaw + delta), Roll = view.Roll,
                    })
                end
            end)
        end
    end
    return true
end

function PilotBridge:sample_ambient_current()
    local prop = self.alfa.propulsion
    prop:set_ambient_current(0.0, 0.0, 0.0)
    if not self.active then
        prop:clear_current_drift()
        if not prop.current_anchor then return end
    end

    local sub = self.alfa.sub_actor
    local read, world_name, location, currents = pcall(function()
        if not object_name(sub) then return end
        return object_name(sub:GetWorld()), sub:K2_GetActorLocation(), FindAllOf("UWEOverlapWaterCurrent")
    end)
    if not read or not world_name or not location or type(currents) ~= "table" then return end

    local cx, cy, cz = 0.0, 0.0, 0.0
    for _, current in ipairs(currents) do
        local ok, x, y, z = pcall(function()
            if not object_name(current) or object_name(current:GetWorld()) ~= world_name then return end
            local velocity = current:GetVelocityAtLocation(location)
            if velocity then return velocity.X, velocity.Y, velocity.Z end
        end)
        if ok and finite_number(x) and finite_number(y) and finite_number(z) then
            cx, cy, cz = cx + x, cy + y, cz + z
        end
    end
    if finite_number(cx) and finite_number(cy) and finite_number(cz) then
        prop:set_ambient_current(cx, cy, cz)
    end
end

-- Motion and F6 use the same conservative, bow-origin hull envelope in cm.
-- At the midpoint heading, pad each horizontal axis for every corner across
-- the complete turn; the box then travels along the simultaneous translation.
function PilotBridge:check_turn_terrain(sub, delta, dx, dy, dz, pitch)
    if not finite_number(delta) or math.abs(delta) > 3.5 + .001 or pitch ~= 0 then
        return false, "unverified rotation"
    end
    local yaw = self.yaw_deg + delta * .5
    local half_arc = math.rad(math.abs(delta) * .5)
    local s, shrink = math.sin(half_arc), 1 - math.cos(half_arc)
    local pad_x = 6025 * shrink + 430 * s
    local pad_y = 6025 * s + 430 * shrink
    local rad = math.rad(yaw)
    local center = {
        X = self.loc.X + 2895 * math.cos(rad),
        Y = self.loc.Y + 2895 * math.sin(rad),
        Z = self.loc.Z + 110,
    }
    local finish = {X=center.X+dx, Y=center.Y+dy, Z=center.Z+dz}
    if math.abs(dx)+math.abs(dy)+math.abs(dz) < .001 then finish.Z = center.Z + 1 end
    local extent = {X=3130+pad_x, Y=430+pad_y, Z=550}
    local rotation = {Pitch=0, Yaw=yaw, Roll=0}
    local ok, clear, reason = pcall(function()
        local system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        local world = sub:GetWorld()
        if not object_name(system) or not object_name(world) then return false, "unverified terrain" end
        local ignore = {sub}
        if object_name(self.pawn) then ignore[#ignore+1] = self.pawn end
        local red, green = {R=1,G=0,B=0,A=1}, {R=0,G=1,B=0,A=1}
        for _, complex in ipairs({false,true}) do
            local hit = system:BoxTraceSingleForObjects(world, center, finish, extent, rotation,
                {0}, complex, ignore, 0, {}, true, red, green, 0)
            if hit == true then return false, "terrain" end
            if hit ~= false then return false, "unverified terrain" end
        end
        return true
    end)
    if not ok then return false, "unverified terrain" end
    return clear, reason
end

local function hull_displacement(prop, yaw, dt, correction)
    local rad = math.rad(yaw)
    local c, s = math.cos(rad), math.sin(rad)
    local drift = prop.current_drift_cms
    -- Bow-forward is local -X and starboard is local -Y.
    return (-c * prop.vel.X + s * prop.vel.Y + drift.X) * dt,
           (-s * prop.vel.X - c * prop.vel.Y + drift.Y) * dt,
           (prop.vel.Z + drift.Z + (correction or 0.0)) * dt
end

-- The F6 hull origin is 200 cm above the player's water reference. Sample
-- 300 cm ahead of the bow, outside the authored dry-air volume.
local function surface_limited_rise(self, sub, dx, dy, dz, yaw)
    if dz <= 0 then return dz, false end
    local ok, limited = pcall(function()
        local sea = StaticFindObject("/Script/UWEVolumeTracker.Default__UWEVolumeTrackerStatics")
        local world = sub:GetWorld()
        assert(object_name(sea) and object_name(world))
        local radians = math.rad(yaw)
        local x = self.loc.X + dx - 300 * math.cos(radians)
        local y = self.loc.Y + dy - 300 * math.sin(radians)
        local function wet(rise)
            local result = sea:IsLocationUnderwater(world, {X=x, Y=y, Z=self.loc.Z - 200 + rise}, 10)
            assert(type(result) == "boolean", "native water sample unavailable")
            return result
        end
        if wet(dz) then return dz end
        if not wet(0) then return 0 end
        local lower, upper = 0, dz
        -- Endpoints remain respectively wet and dry throughout the search.
        for _ = 1, 9 do
            if upper - lower <= .1 then break end
            local middle = (lower + upper) * .5
            if wet(middle) then lower = middle else upper = middle end
        end
        return lower
    end)
    if not ok then
        if not self.surface_query_warned then
            self.surface_query_warned = true
            print("[ALFA-705][HELM] Native water surface unavailable; existing vertical movement retained")
        end
        return dz, false
    end
    return limited, limited < dz
end

-- The propulsion self-test uses this hull-only path without obtaining player control.
function PilotBridge:step_hull(dt, depth_correction_cms)
    local sub = self.alfa.sub_actor
    if not object_name(sub) then return false end
    local prop = self.alfa.propulsion
    local delta = prop.yaw_rate * dt
    if not finite_number(delta) then return false end
    local yaw = self.yaw_deg + delta
    local dx, dy, dz = hull_displacement(prop, yaw, dt, depth_correction_cms)
    local surface_limited
    dz, surface_limited = surface_limited_rise(self, sub, dx, dy, dz, yaw)
    local turn_reason
    if delta ~= 0 then
        local clear
        clear, turn_reason = self:check_turn_terrain(sub, delta, dx, dy, dz, prop.pitch_trim_deg)
        if not clear then
            yaw = self.yaw_deg
            dx, dy, dz = hull_displacement(prop, yaw, dt, depth_correction_cms)
            dz, surface_limited = surface_limited_rise(self, sub, dx, dy, dz, yaw)
        end
    end

    if self.last_hit_warn > 0.0 then
        self.last_hit_warn = math.max(0.0, self.last_hit_warn - dt)
    end
    local terrain_blocked, hit_zone = self:check_hull_terrain_sweep(sub, dx, dy, dz, yaw)
    if terrain_blocked and yaw ~= self.yaw_deg then
        -- The leading sensors can reject translation beyond the box sweep.
        -- Do not combine a turn with a rebound; try the existing heading first.
        yaw = self.yaw_deg
        turn_reason = "translation blocked at proposed heading"
        dx, dy, dz = hull_displacement(prop, yaw, dt, depth_correction_cms)
        dz, surface_limited = surface_limited_rise(self, sub, dx, dy, dz, yaw)
        terrain_blocked, hit_zone = self:check_hull_terrain_sweep(sub, dx, dy, dz, yaw)
    end

    if terrain_blocked then
        self.terrain_hits = self.terrain_hits + 1
        local drift = prop.current_drift_cms
        prop.vel.X = prop.vel.X * -0.25
        prop.vel.Y = prop.vel.Y * -0.25
        prop.vel.Z = prop.vel.Z * -0.25
        drift.X, drift.Y, drift.Z = drift.X * -0.25, drift.Y * -0.25, drift.Z * -0.25
        local slen = math.max(1.0, math.sqrt(dx * dx + dy * dy + dz * dz))
        dx, dy, dz = -(dx / slen) * 15.0, -(dy / slen) * 15.0, -(dz / slen) * 15.0
        local rebound_limited
        dz, rebound_limited = surface_limited_rise(self, sub, dx, dy, dz, yaw)
        surface_limited = surface_limited or rebound_limited
    elseif turn_reason == "terrain" then
        self.terrain_hits = self.terrain_hits + 1
    end
    if self.last_hit_warn <= 0.0 and (terrain_blocked or turn_reason) then
        self.last_hit_warn = 1.5
        local msg = terrain_blocked and string.format("HULL TERRAIN CONTACT (%s) - REBOUND!", tostring(hit_zone))
            or string.format("HULL TURN HELD (%s)", turn_reason)
        print("[ALFA-705][COLLISION] " .. msg)
        if self.alfa.hud then self.alfa.hud:notify(msg, 2.0) end
    end

    if surface_limited then
        prop.vel.Z = math.min(0, prop.vel.Z)
        prop.current_drift_cms.Z = math.min(0, prop.current_drift_cms.Z)
    end
    local next_x, next_y, next_z = self.loc.X + dx, self.loc.Y + dy, self.loc.Z + dz
    local moved = sub:K2_SetActorLocationAndRotation(
        { X = next_x, Y = next_y, Z = next_z },
        { Pitch = prop.pitch_trim_deg, Yaw = yaw, Roll = 0.0 },
        false, {}, true
    )
    if moved == false then
        local location = sub:K2_GetActorLocation()
        if not location or math.abs(location.X-next_x)>1 or math.abs(location.Y-next_y)>1
            or math.abs(location.Z-next_z)>1 then return false end
        if yaw ~= self.yaw_deg then
            local actual = native_hull_yaw(sub)
            if not actual or math.abs(wrapped_yaw(actual - yaw)) > .05 then return false end
        end
    end
    self.loc.X, self.loc.Y, self.loc.Z = next_x, next_y, next_z
    self.yaw_deg = yaw
    prop.motion_heading_rad = math.rad(yaw)
    return true
end

-- Check whether a world point (e.g., player pawn) is inside the 60m ALFA-705 pressure hull
function PilotBridge:is_point_inside_hull(world_loc)
    if not world_loc then return false, 0.0, 0.0 end
    local dx = world_loc.X - self.loc.X
    local dy = world_loc.Y - self.loc.Y
    local dz = world_loc.Z - self.loc.Z
    local rad = math.rad(-self.yaw_deg)
    local lx = dx * math.cos(rad) - dy * math.sin(rad)
    local ly = dx * math.sin(rad) + dy * math.cos(rad)
    local radial = math.sqrt(ly * ly + dz * dz)
    local inside = (lx >= 0.0 and lx <= 6000.0 and radial <= 385.0)
    return inside, lx / 100.0, radial / 100.0
end

return PilotBridge
