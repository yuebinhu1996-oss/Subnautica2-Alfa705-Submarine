-- Local centimeter routes for assisted first-person boarding and ladder climbing.
-- Movement remains swept against the native pawn capsule on every frame.
local Traversal = {}
local DoorMotion = require("door_motion")
local Cover = require("cover_runtime")
local Pose = require("boarding_pose")
local LadderTool = require("ladder_tool")
local GameplayInput = require("gameplay_input")

local bow_dry_landing = {X=440,Y=0,Z=-150}
local routes = {
    EXT_BOW = {{X=336,Y=0,Z=-455}, {X=336,Y=0,Z=-150}, bow_dry_landing},
    INT_EXIT1 = {{X=336,Y=0,Z=-150}, {X=336,Y=0,Z=-500}},
    EXT_SAIL = {{X=1815,Y=0,Z=705}, {X=1815,Y=0,Z=510}},
    -- Continue up the same swept shaft until the player's capsule can clear the closing lid.
    INT_LAD_TOP = {{X=1815,Y=0,Z=510}, {X=1815,Y=0,Z=705}, {X=1815,Y=0,Z=820}},
    EXT_DOCK = {{X=5150,Y=0,Z=-410}, {X=5150,Y=0,Z=-120}},
}

local function same_object(a, b)
    return a and b and a:IsValid() and b:IsValid() and a:GetFullName() == b:GetFullName()
end

local function distance(a, b)
    return math.sqrt((a.X-b.X)^2 + (a.Y-b.Y)^2 + (a.Z-b.Z)^2)
end

local function to_local(self, position)
    local pilot = self.alfa.pilot
    local yaw = math.rad(pilot.yaw_deg)
    local dx, dy = position.X - pilot.loc.X, position.Y - pilot.loc.Y
    return {X=dx*math.cos(yaw)+dy*math.sin(yaw), Y=-dx*math.sin(yaw)+dy*math.cos(yaw), Z=position.Z-pilot.loc.Z}
end

local function to_world(self, position)
    local pilot = self.alfa.pilot
    local yaw = math.rad(pilot.yaw_deg)
    return {
        X=pilot.loc.X + position.X*math.cos(yaw)-position.Y*math.sin(yaw),
        Y=pilot.loc.Y + position.X*math.sin(yaw)+position.Y*math.cos(yaw),
        Z=pilot.loc.Z + position.Z,
    }
end

function Traversal.on_station_side(self, station, pawn_location, inside)
    local z = pawn_location.Z - self.alfa.pilot.loc.Z
    local id = station.id
    if id == "EXT_BOW" then return z < -345 end
    if id == "INT_EXIT1" then return inside and z > -285 end
    if id == "EXT_SAIL" then return z > 650 end
    if id == "INT_LAD_TOP" then return z > 435 and z < 590 end
    if station.ladder and station.ladder.sail then return z > 35 and z < 580 end
    if id == "EXT_DOCK" then return z < -345 end
    return (station.outside == true) == (not inside)
end

local function bow_station(id)
    return id=="EXT_BOW" or id=="INT_EXIT1"
end

local function live_leaf(part)
    if not (part and part.comp and part.comp:IsValid()) then return false end
    local ok, mode=pcall(function() return part.comp:GetCollisionEnabled() end)
    return ok and type(mode)=="number" and mode==3
end

function Traversal.bow_ready(self)
    return live_leaf(self.bow_hatch) and live_leaf(self.bow_inner_hatch) and
        not same_object(self.bow_hatch.comp,self.bow_inner_hatch.comp)
end

function Traversal.available(self, station, pawn)
    local id = station.id
    if station.mesh and #(self.interact_meshes[station.id] or {}) == 0 then return false end
    local pending=self.hatch_waiting_for_clearance
    local sail=id=="EXT_SAIL" or id=="INT_LAD_TOP"
    if bow_station(id) and not Traversal.bow_ready(self) then return false end
    if sail and not live_leaf(self.covers and self.covers.sail) then return false end
    if pending and ((sail and pending.sail) or (not pending.sail and (id=="EXT_BOW" or id=="INT_EXIT1"))) then
        return false
    end
    if id == "EXT_DOCK" then
        local dock=self.alfa.drydock
        if not (dock and dock.belly_doors_open) then return false end
        if not Cover.belly_ready(self.covers) then return false end
        return self.covers.belly==88 and (dock.state=="OPEN_HOMING" or dock.state=="RELEASING")
    end
    if station.ladder and station.ladder.sail then
        if self.fold_ladder then return self.fold_ladder.ready end
        local ladder = self.sail_ladders[1]
        return ladder ~= nil and (not ladder.deployed or ladder.cur_z_off <= 2)
    end
    return true
end

function Traversal.anchor_z(station, z)
    if station.ladder and z > (station.ladder.foot.Z + station.ladder.top.Z)*0.5 then
        return station.ladder.top.Z
    end
    return station.lz
end

function Traversal.action(self, station, z)
    local ladder = station.ladder
    if not ladder then return station.action end
    if ladder.sail and not self.fold_ladder and not self.sail_ladders[1].deployed then return "[F] Lower ladder" end
    return z < (ladder.foot.Z+ladder.top.Z)*0.5 and "[F] Climb up" or "[F] Climb down"
end

local function wrapped_error(a,b)
    return math.abs((a-b+180)%360-180)
end

local function hatch_angle_matches(hatch,angle)
    if not (hatch and hatch.comp:IsValid()) then return false end
    local ok, same=pcall(function()
        local current=hatch.comp.RelativeRotation
        local goal=hatch.base_rot
        local pitch=goal.Pitch+angle
        local tolerance=.6
        local is_direct=wrapped_error(current.Pitch,pitch)<tolerance
            and wrapped_error(current.Yaw,goal.Yaw)<tolerance
            and wrapped_error(current.Roll,goal.Roll)<tolerance
        if is_direct then return true end
        -- The same orientation can be stored as supplementary Euler pitch.
        return wrapped_error(current.Pitch,180-pitch)<tolerance
            and wrapped_error(current.Yaw,goal.Yaw+180)<tolerance
            and wrapped_error(current.Roll,goal.Roll+180)<tolerance
    end)
    return ok and same==true
end

local function set_hatches_angle(hatches,angle)
    local reached=true
    for _,hatch in ipairs(hatches) do
        local ok=pcall(function()
            if not hatch_angle_matches(hatch,angle) then
                hatch.comp:K2_SetRelativeRotation({
                    Pitch=hatch.base_rot.Pitch+angle, Yaw=hatch.base_rot.Yaw, Roll=hatch.base_rot.Roll,
                },false,{},true)
            end
        end)
        if not ok or not hatch_angle_matches(hatch,angle) then reached=false end
    end
    return reached
end

local function sail_point_is_dry(self,pawn,point)
    local ok,wet=pcall(function()
        local sub=self.alfa.sub_actor
        local world=sub:GetWorld()
        if not same_object(world,pawn:GetWorld()) or world:GetAddress()~=pawn:GetWorld():GetAddress() then return end
        local tracker=StaticFindObject("/Script/UWEVolumeTracker.Default__UWEVolumeTrackerStatics")
        if not tracker or not tracker:IsValid() then return end
        return tracker:IsLocationUnderwater(world,to_world(self,point),10)
    end)
    if ok and type(wet)=="boolean" then return not wet end
end

local function can_start_dry_sail_transit(self,pawn)
    local ok,clear=pcall(function()
        local hatch=self.covers and self.covers.sail
        if not Traversal.available(self,{id="INT_LAD_TOP"},pawn)
            or not live_leaf(hatch) or not hatch_angle_matches(hatch,0) then return false end
        local capsule=pawn.CapsuleComponent
        if not capsule or not capsule:IsValid() then return false end
        local half=capsule:GetScaledCapsuleHalfHeight()
        -- At Z820 with 2 cm route tolerance, the capsule must clear Z720.
        return type(half)=="number" and half>0 and half<98 and self:sail_sweep_is_clear()==true
    end)
    return ok and clear==true
end

local function close_zone_contains(p,sail)
    if sail then return p.Z>518 and p.Z<699 and math.abs(p.X-1815)<140 and math.abs(p.Y)<135 end
    return p.Z > -475 and p.Z < -114 and math.abs(p.X-336) < 95 and math.abs(p.Y) < 88
end

-- Short, interruptible guidance on the existing traversal tick. Store only
-- copied angles and native identities between ticks.
local function view_id(actor)
    if actor and actor:IsValid() then return actor:GetAddress() end
end

local function read_sail_view(self)
    local pawn,world,pc=GameplayInput.local_player(FindAllOf,false)
    local hull=self.alfa.sub_actor
    if not pc or self.alfa.fx~=self or not GameplayInput.hull_in_world(hull,world)
        or view_id(pc:GetViewTarget())~=view_id(pawn) or pc:IsLookInputIgnored()~=false then return end
    local gameplay=StaticFindObject("/Script/Engine.Default__GameplayStatics")
    if gameplay:IsGamePaused(world)~=false then return end
    local statics=StaticFindObject("/Script/Subnautica2.Default__SN2Statics")
    local modal=statics:GetWindowManager(pc):GetActiveWidget(3)
    if modal and modal:IsValid() and modal:IsActivated() and modal:IsVisible() then
        local class=modal:GetFullName():match("^([^ ]+) ")
        if class=="WBP_PDAScreen_C" or class=="WBP_BuilderScreen_C" then return end
    end
    local camera=pc.PlayerCameraManager
    local camera_id=view_id(camera)
    if not camera_id then return end
    local control,camera_rotation=pc:GetControlRotation(),camera:GetCameraRotation()
    local now=gameplay:GetRealTimeSeconds(world)
    if type(now)~="number" or now~=now or now<0 or now==math.huge then return end
    return {world=view_id(world),camera=camera_id,hull=view_id(hull),
        pc_id=view_id(pc),pawn_id=view_id(pawn),pitch=(control.Pitch+180)%360-180,
        yaw=control.Yaw,roll=control.Roll,camera_pitch=(camera_rotation.Pitch+180)%360-180,now=now},pc,pawn
end

local function same_sail_view(a,b)
    return a and b and a.pc_id==b.pc_id and a.pawn_id==b.pawn_id
        and a.world==b.world and a.camera==b.camera and a.hull==b.hull
end

local function in_wet_sail_landing(self,pawn)
    local location=to_local(self,pawn:K2_GetActorLocation())
    return pawn.CharacterMovement.MovementMode==4
        and math.abs(location.X-1815)<38 and math.abs(location.Y)<38
        and math.abs(location.Z-515)<28 and sail_point_is_dry(self,pawn,location)==false
end

local function start_sail_look(self,state)
    if state.station~="INT_LAD" or not state.climbing_up or not state.completed
        or not state.wet_sail_landing or state.blocked
        or self.alfa.fx~=self or not same_object(state.sub,self.alfa.sub_actor)
        or view_id(state.sub)~=view_id(self.alfa.sub_actor)
        or not state.pc:IsLocalPlayerController() or view_id(state.pc.Pawn)~=view_id(state.pawn)
        or not in_wet_sail_landing(self,state.pawn) then return end
    if self.alfa.hud then self.alfa.hud:notify("Look up at the sail hatch and press F to exit.",4) end
    local view=read_sail_view(self)
    local start=state.sail_start_view
    if not same_sail_view(start,view) or view.pc_id~=view_id(state.pc)
        or view.pawn_id~=view_id(state.pawn)
        or view.pitch>=55 or view.camera_pitch>=55 or wrapped_error(view.pitch,view.camera_pitch)>4
        or wrapped_error(view.pitch,start.pitch)>1.25 or wrapped_error(view.yaw,start.yaw)>1.25 then return end
    view.origin_pitch,view.started,view.original_yaw=view.pitch,view.now,view.yaw
    self.sail_look=view
end

local function advance_sail_look(self,guide)
    self.sail_look=nil
    local current,pc,pawn=read_sail_view(self)
    if not same_sail_view(guide,current) or not in_wet_sail_landing(self,pawn)
        or current.now<guide.now or current.now-guide.now>0.15
        or wrapped_error(current.pitch,guide.pitch)>1.25
        or wrapped_error(current.yaw,guide.original_yaw)>1.25 then return end
    local progress=math.min(1,(current.now-guide.started)/0.48)
    local eased=progress*progress*(3-2*progress)
    local pitch=guide.origin_pitch+(63-guide.origin_pitch)*eased
    pc:SetControlRotation({Pitch=pitch,Yaw=current.yaw,Roll=current.roll})
    local applied=pc:GetControlRotation()
    if progress<1 and wrapped_error(applied.Pitch,pitch)<0.25
        and wrapped_error(applied.Yaw,current.yaw)<0.25 then
        guide.now,guide.pitch=current.now,applied.Pitch
        self.sail_look=guide
    end
end

function Traversal.finish(self, message)
    local state = self.traversal
    if not state then return true end
    Pose.stop(state)
    if state.movement then
        pcall(function()
            if state.movement:IsValid() and state.movement.MovementMode == 5 then
                local mode = state.original_mode
                local custom = state.original_custom_mode
                if state.completed and state.station == "EXT_BOW" then mode,custom=1,0 end
                if state.completed and state.station == "INT_EXIT1" then mode,custom=4,0 end
                if state.dry_sail_transit then
                    if state.completed and state.dry_closed and not state.retreating and not state.blocked then
                        mode,custom=3,0 -- Native Falling onto the dry hatch or cabin deck.
                    end
                elseif state.completed and state.ladder then
                    mode,custom=(state.station=="INT_LAD" and state.climbing_up) and 4 or 1,0
                end
                state.movement:SetMovementMode(mode,custom)
            end
        end)
    end
    if state.capsule and state.ignored_ladder_components then
        for _, component in ipairs(state.ignored_ladder_components) do
            pcall(function()
                if state.capsule:IsValid() and component:IsValid() then
                    state.capsule:IgnoreComponentWhenMoving(component,false)
                end
            end)
        end
    end
    local unlocked = pcall(function()
        if state.pc:IsValid() then state.pc:SetIgnoreMoveInput(false) end
    end)
    if not unlocked then return false end
    self.traversal = nil
    LadderTool.restore(state)
    if not message then pcall(start_sail_look,self,state) end
    if message and self.alfa.hud then self.alfa.hud:notify(message, 2.5) end
    return true
end

function Traversal.start(self, pc, pawn, station)
    self.sail_look=nil
    if self.traversal or not Traversal.available(self, station, pawn) then return false, "" end
    local ladder = station.ladder
    if ladder and ladder.sail and not self.fold_ladder and not self.sail_ladders[1].deployed then
        local component = self.sail_ladders[1]
        component.deployed, component.target_z_off = true, 0.0
        self:play_fmod_hint("door")
        return true, "Lowering sail ladder"
    end
    local position = to_local(self, pawn:K2_GetActorLocation())
    local sail=station.id=="EXT_SAIL" or station.id=="INT_LAD_TOP"
    if sail and self.covers and self.covers.sail and not self:sail_sweep_is_clear() then
        return false,"Move clear of the hatch before opening"
    end
    local points = routes[station.id]
    if station.id == "INT_EXIT1" and position.X > (points[1].X + bow_dry_landing.X) * 0.5 then
        -- Approach the shaft along the same swept dry landing used on the way in.
        points = {bow_dry_landing, points[1], points[2]}
    end
    local climbing_up = ladder and position.Z < (ladder.foot.Z+ladder.top.Z)*0.5
    local dry_sail_exit,dry_sail_entry=false,false
    if station.id=="EXT_SAIL" then
        local vestibule_dry=sail_point_is_dry(self,pawn,routes.EXT_SAIL[2])
        if vestibule_dry==nil then return false,"Cannot verify water inside the sail hatch." end
        if vestibule_dry then
            local checked,owned=pcall(function()
                local world=pawn:GetWorld()
                return pc:IsLocalPlayerController() and same_object(pc.Pawn,pawn)
                    and pc.Pawn:GetAddress()==pawn:GetAddress()
                    and pc:GetWorld():GetAddress()==world:GetAddress()
            end)
            if not checked or owned~=true or sail_point_is_dry(self,pawn,position)~=true
                or not can_start_dry_sail_transit(self,pawn) then
                return false,"Sail return is not clear. Stay on the deck."
            end
            dry_sail_entry=true
            -- First rise over the current floor, then cross the opening at the
            -- existing exterior clearance height. Use the previously swept shaft
            -- and dry ladder points in reverse, then step onto the lower deck.
            local outside=routes.INT_LAD_TOP
            local rise_z=math.max(position.Z,outside[3].Z)
            points={{X=position.X,Y=position.Y,Z=rise_z},
                {X=outside[3].X,Y=outside[3].Y,Z=rise_z},outside[2],
                {X=1815,Y=0,Z=515},{X=1815,Y=0,Z=455},{X=1815,Y=0,Z=100},{X=1745,Y=0,Z=100}}
            if rise_z>outside[3].Z then table.insert(points,3,outside[3]) end
        end
    end
    if station.id=="INT_LAD" and climbing_up then
        dry_sail_exit=sail_point_is_dry(self,pawn,ladder.step)
        if dry_sail_exit==nil then return false,"Cannot verify water at the sail ladder. Stay below the hatch." end
        if dry_sail_exit then
            if not can_start_dry_sail_transit(self,pawn) then return false,"Sail exit is not clear. Stay below the hatch." end
            sail=true
        end
    end
    if ladder then
        if climbing_up then
            points = {ladder.foot, ladder.top, ladder.step}
            if ladder.approach and math.abs(position.X-ladder.foot.X)>20 then
                table.insert(points,1,ladder.approach)
            end
            if dry_sail_exit then
                local outside=routes.INT_LAD_TOP
                points[#points+1],points[#points+2]=outside[2],outside[3]
            end
        else
            points = {ladder.top, ladder.foot}
            local lower_step=ladder.lower_step or ladder.approach
            if lower_step then table.insert(points,lower_step) end
        end
    end
    if not points or not pcall(function() pc:SetIgnoreMoveInput(true) end) then return false, "" end
    local hatches = {}
    if sail and self.covers and self.covers.sail then
        local hatch=self.covers.sail
        hatch.sail=true
        table.insert(hatches,hatch)
    end
    if bow_station(station.id) then
        table.insert(hatches,self.bow_hatch)
        table.insert(hatches,self.bow_inner_hatch)
    end
    local dry_sail_transit=dry_sail_exit or dry_sail_entry
    self.traversal = {
        pc=pc, pawn=pawn, sub=self.alfa.sub_actor, points=points, index=1, stalled=0,
        hatches=hatches, angle=0, phase="open", elapsed=0, sail=sail, bow=bow_station(station.id), ladder=ladder ~= nil, climbing_up=climbing_up, station=station.id,
        dry_sail_transit=dry_sail_transit,
        safe_start=dry_sail_transit and position or nil,
        deadline=dry_sail_transit and 11.5 or 8,
    }
    if station.id=="INT_LAD" and climbing_up and dry_sail_exit==false then
        local state=self.traversal
        state.wet_sail_landing=true
        pcall(function()
            local view=read_sail_view(self)
            if view and view.pc_id==view_id(pc) and view.pawn_id==view_id(pawn) then
                state.sail_start_view=view
            end
        end)
    end
    local ok = pcall(function()
        if ladder or sail then
            local capsule = pawn.CapsuleComponent
            local components = self.interact_meshes[station.id] or {}
            if sail or (ladder and ladder.sail) then
                if self.fold_ladder then
                    components={self.fold_ladder.upper,self.fold_ladder.lower,self.fold_ladder.mount}
                elseif self.sail_ladders[1] then
                    components={self.sail_ladders[1].comp}
                end
            end
            if capsule and capsule:IsValid() then
                local state = self.traversal
                state.capsule, state.ignored_ladder_components = capsule, {}
                for _, component in ipairs(components) do
                    if component:IsValid() then
                        capsule:IgnoreComponentWhenMoving(component,true)
                        table.insert(state.ignored_ladder_components,component)
                    end
                end
            end
        end
        local movement = pawn.CharacterMovement
        if movement and movement:IsValid() then
            self.traversal.movement = movement
            self.traversal.original_mode = movement.MovementMode
            self.traversal.original_custom_mode = movement.CustomMovementMode or 0
            movement:StopMovementImmediately()
            if not sail then movement:SetMovementMode(5, 0) end
        end
    end)
    if not ok then
        Traversal.finish(self)
        return false, "Assisted movement unavailable"
    end
    self.hovered_station = nil
    self:_set_highlight_station(nil)
    if self.alfa.hud then self.alfa.hud:clear_hover_prompt() end
    return true, ladder and "Climbing ladder" or "Passing through airlock"
end

local function move_step(self, state, dt)
    local at = to_local(self, state.pawn:K2_GetActorLocation())
    local target = state.points[state.index]
    LadderTool.update(state,at,target)
    local left = distance(at, target)
    if left <= 2 then
        state.index = state.index + 1
        state.best_distance, state.stalled = nil, 0
        if state.index > #state.points then state.completed, state.phase = true, "close" end
        return
    end
    local move_dt=state.bow and math.min(dt,.05) or dt
    local alpha = math.min(1, move_dt*(state.ladder and 105 or 155)/left)
    local delta = {X=at.X+(target.X-at.X)*alpha, Y=at.Y+(target.Y-at.Y)*alpha, Z=at.Z+(target.Z-at.Z)*alpha}
    local hit = {}
    if state.movement and state.movement.MovementMode ~= 5 then state.movement:SetMovementMode(5,0) end
    state.pawn:K2_SetActorLocation(to_world(self, delta), true, hit, false)
    local now = to_local(self, state.pawn:K2_GetActorLocation())
    local remaining = distance(now, target)
    state.best_distance = state.best_distance or left
    if remaining < state.best_distance-0.8 then
        state.best_distance, state.stalled = remaining, 0
    else
        state.stalled = state.stalled + dt
    end
    if hit.bBlockingHit then
        local component = hit.Component
        local ok, name = pcall(function() return component:Get():GetFullName() end)
        if not ok then ok, name = pcall(function() return component:get():GetFullName() end) end
        if not ok then ok, name = pcall(function() return component:GetFullName() end) end
        state.last_blocker = ok and tostring(name) or nil
    end
    if state.stalled >= 0.55 or state.elapsed >= state.deadline then
        state.blocked,state.phase=true,"close"
        Pose.stop(state)
    end
end

local function retreat_dry_sail(state)
    if not state.dry_sail_transit or state.retreating or not live_leaf(state.hatches[1])
        or not hatch_angle_matches(state.hatches[1],105) then return false end
    local points={}
    for i=math.min(state.index-1,#state.points),1,-1 do points[#points+1]=state.points[i] end
    points[#points+1]=state.safe_start
    state.points,state.index,state.phase=points,1,"move"
    state.completed,state.blocked,state.retreating=false,true,true
    state.stalled,state.best_distance=0,nil
    state.deadline=state.elapsed+9.0
    return true
end

function Traversal.tick(self, dt)
    local state = self.traversal
    if not state then
        if self.sail_look then pcall(advance_sail_look,self,self.sail_look) end
        local pending = self.hatch_waiting_for_clearance
        if pending then
            pcall(function()
                local clear = not pending.pawn:IsValid() or
                    not close_zone_contains(to_local(self,pending.pawn:K2_GetActorLocation()),pending.sail)
                if pending.sail then clear=self:sail_sweep_is_clear() end
                if pending.bow then clear=self:bow_close_is_clear() end
                if clear then
                    local angle = DoorMotion.step(pending.angle,0,210,dt)
                    if set_hatches_angle(pending.hatches,angle) then pending.angle=angle end
                    if pending.angle == 0 then self.hatch_waiting_for_clearance = nil end
                end
            end)
        end
        return
    end
    local ok = pcall(function()
        if not same_object(state.pc.Pawn, state.pawn) or not same_object(state.sub, self.alfa.sub_actor)
            or self.alfa.pilot:sync_from_actor() == false then
            if #state.hatches>0 and same_object(state.sub,self.alfa.sub_actor) then
                self.hatch_waiting_for_clearance={hatches=state.hatches,pawn=state.pawn,
                    angle=state.angle,sail=state.sail,bow=state.bow}
            end
            Traversal.finish(self)
            return
        end
        if state.station=="INT_LAD" and self.fold_ladder and not self.fold_ladder.ready then
            Traversal.finish(self,"Ladder position unavailable")
            return
        end
        state.elapsed = state.elapsed + dt
        if state.phase == "open" then
            if state.sail and #state.hatches>0 and not self:sail_sweep_is_clear() then
                self.hatch_waiting_for_clearance={hatches=state.hatches,pawn=state.pawn,
                    angle=state.angle,sail=true}
                Traversal.finish(self,"Move clear of the hatch")
                return
            end
            if state.angle == 0 and not state.ladder then self:play_fmod_hint("door") end
            if #state.hatches > 0 then
                local angle = DoorMotion.step(state.angle,105,210,dt)
                if set_hatches_angle(state.hatches, angle) then state.angle=angle
                elseif state.elapsed>2 then
                    self.hatch_waiting_for_clearance={hatches=state.hatches,pawn=state.pawn,
                        angle=state.angle,sail=state.sail,bow=state.bow}
                    Traversal.finish(self,"Hatch response unavailable")
                    return
                end
            end
            if #state.hatches == 0 or state.angle >= 105 then state.phase = "move" end
        elseif state.phase == "move" then
            if state.sail and (not live_leaf(state.hatches[1]) or not hatch_angle_matches(state.hatches[1],105)) then
                state.blocked,state.phase=true,"close"
                Pose.stop(state)
                return
            end
            if state.bow then
                if not Traversal.bow_ready(self) or not hatch_angle_matches(state.hatches[1],105)
                    or not hatch_angle_matches(state.hatches[2],105) then
                    state.blocked,state.phase=true,"close"
                    Pose.stop(state)
                    return
                end
                Pose.update(self,state)
            end
            move_step(self, state, dt)
            if state.phase=="close" and state.blocked then retreat_dry_sail(state) end
        else
            Pose.stop(state)
            if #state.hatches > 0 then
                local location = to_local(self, state.pawn:K2_GetActorLocation())
                if (state.sail and not self:sail_sweep_is_clear()) or (state.bow and not self:bow_close_is_clear())
                    or (state.blocked and close_zone_contains(location,state.sail)) then
                    if retreat_dry_sail(state) then return end
                    self.hatch_waiting_for_clearance = {hatches=state.hatches,pawn=state.pawn,
                        angle=state.angle,sail=state.sail,bow=state.bow}
                    Traversal.finish(self, "Airlock obstructed. Move clear of the hatch.")
                    return
                end
                local angle = DoorMotion.step(state.angle,0,210,dt)
                if set_hatches_angle(state.hatches,angle) then state.angle=angle end
                if state.angle > 0 then
                    if state.elapsed > state.deadline then
                        self.hatch_waiting_for_clearance={hatches=state.hatches,pawn=state.pawn,
                            angle=state.angle,sail=state.sail,bow=state.bow}
                        Traversal.finish(self,"Hatch response unavailable")
                    end
                    return
                end
            end
            if state.dry_sail_transit then state.dry_closed=hatch_angle_matches(state.hatches[1],0) end
            Traversal.finish(self, state.blocked and "Passage obstructed" or nil)
        end
    end)
    if not ok then
        if #state.hatches>0 and state.sub==self.alfa.sub_actor then
            self.hatch_waiting_for_clearance={hatches=state.hatches,pawn=state.pawn,
                angle=state.angle,sail=state.sail,bow=state.bow}
        end
        Traversal.finish(self,"Passage interrupted")
    end
end

return Traversal




