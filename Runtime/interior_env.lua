-- ALFA-705 Interior Dry-Air Volume & Lumen Lighting Enhancer
-- 1. Spawns & attaches a native Subnautica 2 AUWEWaterBiomeRegionActor (BRT_Air = 2)
--    covering the 56m x 7.4m x 6.0m pressure hull interior so underwater fog & caustics clear out.
-- 2. Boosts all 13 interior Lumen PointLights for crisp ceramic-white visibility in Comp 1-4 & 6,
--    and rich 2400K warm amber thermal illumination in Comp 5 (STRICTLY ZERO BLUE GLOW).

local LocalController = require("local_controller")
local GameplayInput = require("gameplay_input")
local InteriorEnv = {}

local function safe_name(obj)
    if not obj then return "" end
    local ok, valid = pcall(function() return obj:IsValid() end)
    if not ok or not valid then return "" end
    local ok2, n = pcall(function() return obj:GetFullName() end)
    return ok2 and tostring(n) or ""
end

local function local_to_world(sub_loc, yaw_deg, lx, ly, lz)
    local rad = math.rad(yaw_deg)
    local wx = sub_loc.X + lx * math.cos(rad) - ly * math.sin(rad)
    local wy = sub_loc.Y + lx * math.sin(rad) + ly * math.cos(rad)
    local wz = sub_loc.Z + lz
    return { X = wx, Y = wy, Z = wz }
end

local function retire_pressure_actor(actor)
    if not actor or not actor:IsValid() then return end
    pcall(function()
        local box = actor.WaterBoxVolumeComponent
        if box and box:IsValid() then box:SetCollisionEnabled(0) end
    end)
    local ok, err = pcall(function() actor:K2_DestroyActor() end)
    if not ok then print("[ALFA-705][ENV] Pressure actor destroy failed: " .. tostring(err)) end
end

local function clear_pressure_actors(alfa)
    alfa.pressure_owner = nil
    if alfa.pressure_air_actors then
        for _, actor in ipairs(alfa.pressure_air_actors) do
            retire_pressure_actor(actor)
        end
    else
        retire_pressure_actor(alfa.air_volume_tracker)
    end
    alfa.pressure_air_actors = nil
    alfa.air_volume_tracker = nil
end
-- C6 is independent of the forward six pressure boxes. Dimensions are from the
-- native C6 dry/wet/dry A/B probe; the box is intentionally not the full hull.
local C6_SEGMENTS = {
    -- Overlapping upper breathing space; retired with the dry well on flood.
    {id="aft_head_crown", x0=5280,x1=5460,hy=69,z0=125,z1=185},
    {id="aft_head_sides", x0=5290,x1=5430,hy=100,z0=100,z1=171},
    {id="aft_sill", x0=5360,x1=5450,hy=145,z0=1,z1=118},
    {id="D48_throat",       x0=4770, x1=4930, hy=45,  z0=20,   z1=205},
    -- Lower D48 shoulders: pressure stops before the open well at X4900.
    -- These mirrored volumes are retired with every other C6 dry segment.
    {id="D48_lower_port",      x0=4780, x1=4890, y=-135, hy=95, z0=-180,z1=-20},
    {id="D48_lower_starboard", x0=4780, x1=4890, y= 135, hy=95, z0=-180,z1=-20},
    -- Join each lower landing to the dry well without crossing the outer shell.
    {id="D48_step_port",    x0=4860, x1=4940, y=-107.5, hy=67.5, z0=-186, z1=-20},
    {id="D48_step_stbd",    x0=4860, x1=4940, y= 107.5, hy=67.5, z0=-186, z1=-20},
    {id="landing_forward",  x0=4900, x1=5270, hy=170, z0=-135, z1=145},
    -- Separate layers follow the documented side deck and forward dry well.
    -- Their outer corners stay inside the taper. Flooding disables both.
    -- Local cm. Extend head coverage along the narrowing upper gallery.
    -- Overlap the tracker diameter at each join. All retire on flooding.
    {id="side_deck_entry",   x0=4780, x1=4920, hy=226, z0=0, z1=180},
    {id="side_deck_turn",    x0=4900, x1=5000, hy=211, z0=0, z1=180},
    {id="side_deck_forward", x0=4980, x1=5070, hy=195, z0=0, z1=180},
    {id="side_deck_mid",     x0=5050, x1=5150, hy=173, z0=0, z1=180},
    {id="side_deck_rail",    x0=5130, x1=5230, hy=151, z0=0, z1=180},
    {id="side_deck_curve",   x0=5210, x1=5310, hy=128, z0=0, z1=180},
    {id="side_deck_return",  x0=5290, x1=5370, hy=104, z0=0, z1=180},
    {id="side_deck_console", x0=5350, x1=5430, hy=75,  z0=0, z1=180},
    {id="well_forward_low", x0=4930, x1=5165, hy=50, z0=-245, z1=-100},
    {id="well_mid",         x0=5240, x1=5430, hy=130, z0=-105, z1=135},
    {id="aft_walkway",      x0=5400, x1=5490, hy=105, z0=-72, z1=144},
    {id="aft_core",         x0=5530, x1=5655, hy=50,  z0=-55,  z1=125},
}
local C6_RETRY_SECONDS = 0.5

local function set_c6_mode(record, mode)
    if not record then return true end
    local ok, matched = pcall(function()
        local box = record.box
        if safe_name(box) == "" then return false end
        if box:GetCollisionEnabled() ~= mode then box:SetCollisionEnabled(mode) end
        return box:GetCollisionEnabled() == mode
    end)
    return ok and matched == true
end

local function c6_in_world(record)
    if safe_name(record.actor) == "" or safe_name(record.world) == "" then return false end
    local ok, present = pcall(function()
        local statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        assert(safe_name(statics) ~= "" and safe_name(record.class) ~= "")
        local actors = {}
        statics:GetAllActorsOfClass(record.world, record.class, actors)
        local count = type(actors.GetArrayNum) == "function" and actors:GetArrayNum() or #actors
        for i = 1, count do
            local raw = actors[i]
            local read, actor = pcall(function() return raw:get() end)
            if safe_name((read and actor) or raw) == record.name then return true end
        end
        return false
    end)
    if ok then return present end
    return nil
end

local function c6_retire(alfa)
    local current = alfa.c6_air
    if current then
        alfa.c6_air = nil
        alfa.c6_air_retired = alfa.c6_air_retired or {}
        for _,record in ipairs(current.parts) do table.insert(alfa.c6_air_retired, record) end
    end
end

local function c6_reap(alfa)
    local pending = alfa.c6_air_retired
    if not pending then return end
    for i = #pending, 1, -1 do
        local record = pending[i]
        if c6_in_world(record) == false then
            table.remove(pending, i)
        else
            record.disabled = set_c6_mode(record, 0)
            if not record.destroy_requested or not record.disabled then
                local ok = pcall(function() record.actor:K2_DestroyActor() end)
                record.destroy_requested = ok and record.disabled
            end
            if c6_in_world(record) == false then table.remove(pending, i) end
        end
    end
end

function InteriorEnv.clear_c6_air(alfa)
    alfa.c6_air_configured = false
    c6_retire(alfa)
    c6_reap(alfa)
end

local function set_c6_bundle_mode(current, mode)
    local complete = true
    if current then
        for _,record in ipairs(current.parts) do
            if not set_c6_mode(record, mode) then complete = false end
        end
    end
    return complete
end

function InteriorEnv.force_c6_wet(alfa)
    if alfa.c6_air then alfa.c6_air.dry_confirmed = false end
    if not set_c6_bundle_mode(alfa.c6_air, 0) then return false end
    for _,record in ipairs(alfa.c6_air_retired or {}) do
        if not record.disabled and c6_in_world(record) ~= false then return false end
    end
    return true
end

-- Confirm the native tracker sees the requested medium beyond the C5 overlap.
local C6_MEDIUM_CHECKS = {{5085, 0, 5}, {5335, 0, 15}, {4840,215,-166}, {4840,-215,-166}, {4840,112,-165}, {4840,-112,-165}}
-- Independent forward controls ensure C6 transitions leave the other compartments dry.
local FORWARD_MEDIUM_CHECKS = {{420, 0, -140}, {3000, 0, 100}, {4720, 0, 100}, {4760,215,-166}, {4760,-215,-166}}

function InteriorEnv.confirm_c6_medium(alfa, expected)
    local current = alfa.c6_air
    if expected == 1 and (not current or not current.dry_confirmed or #current.parts ~= #C6_SEGMENTS) then
        return false
    end
    local ok, matched = pcall(function()
        local sub = alfa.sub_actor
        local world = sub:GetWorld()
        if safe_name(world) == "" then return false end
        local statics = StaticFindObject("/Script/UWEVolumeTracker.Default__UWEVolumeTrackerStatics")
        if safe_name(statics) == "" then return false end
        local _,pawn=LocalController.pawn(world)
        if not pawn then return false end
        if expected == 1 then
            for _, part in ipairs(current.parts) do
                if safe_name(part.box) == "" or part.box:GetCollisionEnabled() ~= 1 then return false end
            end
        end
        local pivot, yaw = sub:K2_GetActorLocation(), sub:K2_GetActorRotation().Yaw
        for _, point in ipairs(C6_MEDIUM_CHECKS) do
            local sample = {}
            statics:QueryVolumes(world, sample, pawn,
                local_to_world(pivot, yaw, point[1], point[2], point[3]), 10)
            if sample.CurrentVolumeType ~= expected then return false end
        end
        for _, point in ipairs(FORWARD_MEDIUM_CHECKS) do
            local sample = {}
            statics:QueryVolumes(world, sample, pawn,
                local_to_world(pivot, yaw, point[1], point[2], point[3]), 10)
            if sample.CurrentVolumeType ~= 1 then return false end
        end
        return true
    end)
    return ok and matched == true
end

local function create_c6_segment(alfa, sub, segment)
    local center = {X=(segment.x0+segment.x1)*0.5,Y=segment.y or 0,Z=(segment.z0+segment.z1)*0.5}
    local half = {X=(segment.x1-segment.x0)*0.5,Y=segment.hy,Z=(segment.z1-segment.z0)*0.5}
    local record = {parent_name = safe_name(sub), segment_id = segment.id}
    local ok, err = pcall(function()
        local world = sub:GetWorld()
        local class = StaticFindObject("/UWEVolumeTracker/BP_AirVolume.BP_AirVolume_C")
        local pivot, rot = sub:K2_GetActorLocation(), sub:K2_GetActorRotation()
        record.world, record.class = world, class
        local actor = world:SpawnActor(class, pivot, rot)
        assert(safe_name(actor) ~= "", "C6 native air Actor spawn failed")
        record.actor, record.name = actor, safe_name(actor)
        local box = actor.WaterBoxVolumeComponent
        record.box = box
        assert(safe_name(box) ~= "", "C6 air collision component not available")
        assert(set_c6_mode(record, 0), "C6 native air box cannot be disabled")
        local pawn_response = box:GetCollisionResponseToChannel(2)
        assert(pawn_response == 0 or pawn_response == 1, "C6 native air box must not block Pawn")
        actor:SetActorHiddenInGame(true)
        actor.RootComponent:SetMobility(2)
        box:SetMobility(2)
        box:SetRelativeScale3D({X=1,Y=1,Z=1})
        box:SetBoxExtent(half, true)
        assert(actor:K2_AttachToActor(sub, FName("None"), 1, 1, 1, false), "C6 attach failed")
        local center_offset = box.RelativeLocation
        actor:K2_SetActorRelativeLocation({X=center.X-center_offset.X,Y=center.Y-center_offset.Y,
            Z=center.Z-center_offset.Z},false,{},true)
        assert(safe_name(actor:GetAttachParentActor()) == record.parent_name, "C6 pressure owner mismatch")
        local actual = actor.RootComponent.RelativeLocation
        local extent = box:GetScaledBoxExtent()
        assert(math.abs(actual.X+center_offset.X-center.X)<1
            and math.abs(actual.Y+center_offset.Y-center.Y)<1
            and math.abs(actual.Z+center_offset.Z-center.Z)<1
            and math.abs(extent.X-half.X)<1 and math.abs(extent.Y-half.Y)<1
            and math.abs(extent.Z-half.Z)<1, "C6 native pressure bounds mismatch")
    end)
    if not ok then
        if record.actor then
            alfa.c6_air_retired = alfa.c6_air_retired or {}
            table.insert(alfa.c6_air_retired, record)
            c6_reap(alfa)
        end
        print("[ALFA-705][ENV] C6 " .. segment.id .. " pressure setup failed: " .. tostring(err))
        return nil
    end
    return record
end

local function create_c6_air(alfa, sub)
    local current = {parent_name=safe_name(sub),parts={}}
    for _,segment in ipairs(C6_SEGMENTS) do
        local part = create_c6_segment(alfa, sub, segment)
        if not part then
            alfa.c6_air = current
            c6_retire(alfa)
            c6_reap(alfa)
            return nil
        end
        table.insert(current.parts, part)
    end
    return current
end

local function c6_bundle_missing(current)
    for _,part in ipairs(current.parts) do
        if c6_in_world(part) == false then return true end
    end
    return false
end

function InteriorEnv.tick_c6_air(alfa, dt)
    alfa.c6_air_elapsed = (alfa.c6_air_elapsed or C6_RETRY_SECONDS) + dt
    local polled = alfa.c6_air_elapsed >= C6_RETRY_SECONDS
    if polled then
        alfa.c6_air_elapsed = 0
        c6_reap(alfa)
    end
    local sub, dock = alfa.sub_actor, alfa.drydock
    local sub_name = safe_name(sub)
    local current = alfa.c6_air
    if current and (not alfa.c6_air_configured or sub_name ~= current.parent_name) then
        c6_retire(alfa)
        c6_reap(alfa)
        current = nil
    end
    if not alfa.c6_air_configured or sub_name == "" or not dock then return end
    if not dock:expects_native_dry_air() then
        InteriorEnv.force_c6_wet(alfa)
        return
    end
    if polled and current and c6_bundle_missing(current) then
        c6_retire(alfa)
        c6_reap(alfa)
        current = nil
    end
    if not current and polled and not (alfa.c6_air_retired and #alfa.c6_air_retired > 0) then
        current = create_c6_air(alfa, sub)
        alfa.c6_air = current
    end
    if current and (polled or not current.dry_confirmed) then
        current.dry_confirmed = set_c6_bundle_mode(current, 1)
        if not current.dry_confirmed then
            set_c6_bundle_mode(current, 0)
        end
    end
end


function InteriorEnv.cleanup(alfa)
    InteriorEnv.restore_dry_air_bubbles(alfa)
    InteriorEnv.clear_c6_air(alfa)
    if alfa.air_volume and alfa.air_volume:IsValid() then
        pcall(function() alfa.air_volume:K2_DestroyActor() end)
    end
    alfa.air_volume = nil
    clear_pressure_actors(alfa)
    if alfa.flood_air_volume and alfa.flood_air_volume:IsValid() then
        pcall(function() alfa.flood_air_volume:K2_DestroyActor() end)
    end
    alfa.flood_air_volume = nil
    alfa._was_inside_hull = false
    alfa._dry_air_tick_accum = 0.0
    if alfa.dynamic_lights then
        for _, dl in ipairs(alfa.dynamic_lights) do
            if dl and dl:IsValid() then
                pcall(function() dl:K2_DestroyActor() end)
            end
        end
    end
    alfa.dynamic_lights = {}
end

local function monitor_pressure_owner(alfa, world, sub)
    local owner = { name=safe_name(sub), class=sub:GetClass(), world_address=world:GetAddress(), world_name=safe_name(world) }
    assert(owner.name ~= "" and owner.class and owner.class:IsValid() and owner.world_name ~= "",
        "native pressure owner is missing")
    alfa.pressure_owner = owner

    local function check()
        if alfa.pressure_owner ~= owner then return end
        local _,active_world=LocalController.current()
        if not active_world then
            ExecuteInGameThreadWithDelay(500, check)
            return
        end
        if safe_name(active_world) ~= owner.world_name or active_world:GetAddress() ~= owner.world_address then
            -- The native world owns destruction of its actors during map travel.
            alfa.pressure_owner = nil
            print("[ALFA-705][ENV] Pressure owner monitor stopped after world travel.")
            return
        end
        local ok, present = pcall(function()
            local statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
            local actors = {}
            statics:GetAllActorsOfClass(active_world, owner.class, actors)
            local count = type(actors.GetArrayNum) == "function" and actors:GetArrayNum() or #actors
            for i = 1, count do
                local raw = actors[i]
                local readable, actor = pcall(function() return raw:get() end)
                if safe_name((readable and actor) or raw) == owner.name then return true end
            end
            return false
        end)
        if ok and not present then
            InteriorEnv.cleanup(alfa)
            print("[ALFA-705][ENV] Cleared interior after native hull removal.")
            if alfa.on_native_pressure_hull_removed then
                alfa.on_native_pressure_hull_removed()
            end
        else
            ExecuteInGameThreadWithDelay(500, check)
        end
    end
    ExecuteInGameThreadWithDelay(500, check)
end

-- Box half extents and centers use the hull coordinate system in centimeters.
-- Keep the pressure envelope inside the hull corners and forward of the floodable dock.
local pressure_boxes = {
    -- The stem tapers below the midbody radius. Keep its outer box corners
    -- within the measured inner hull while covering the lower bow hatch.
    { x=600, z=0, hx=270, hy=95, hz=265 },
    -- Bow airlock front and shoulders. Keep each corner within the STEP taper.
    { x=365, z=15, hx=115, hy=120, hz=210 },
    { x=382.5, z=-210, hx=72.5, hy=120, hz=44 },
    { x=502.5, z=0, hx=137.5, hy=244, hz=185 },
    -- Midbody: x=600..4380 cm.
    { x=2490, z=0, hx=1890, hy=320, hz=154 },
    -- Upper-deck head and lower-deck feet along the outboard logistics gantry.
    { x=2490, z=0, hx=1890, hy=295, hz=208 },
    { x=2490, z=-215, hx=1890, hy=243, hz=55 },
    { x=2490, z=-190, hx=1890, hy=235, hz=76 },
    { x=2490, z=190, hx=1890, hy=235, hz=76 },
    { x=2490, z=-275, hx=1890, hy=80, hz=65 },
    { x=2490, z=275, hx=1890, hy=80, hz=65 },
    -- Reactor taper: x=4330..4800 cm. The 50 cm overlap admits a
    -- full native 10 cm tracking sphere across the internal join.
    { x=4565, z=0, hx=235, hy=269, hz=140 },
    { x=4565, z=-170, hx=235, hy=190, hz=65 },
    { x=4565, z=170, hx=235, hy=190, hz=65 },
    { x=4565, z=-240, hx=235, hy=70, hz=55 },
    { x=4565, z=240, hx=235, hy=70, hz=55 },
    -- Forward of the D48 bulkhead, keep the dry lower shoulder breathable
    -- in both dock states. Do not extend the fixed pressure aft of X4800.
    { x=4750, y=-192.5, z=-110, hx=50, hy=37.5, hz=70 },
    { x=4750, y= 192.5, z=-110, hx=50, hy=37.5, hz=70 },
}
-- Standing head trackers reach Z≈170 cm on the Comp 5 catwalk. Narrow,
-- mirrored bands follow the outboard shoulder as the aft hull tapers.
-- The center, lower decks and floodable C6 retain their existing bounds.
local reactor_catwalk_shoulders = {
    { x=4507.5, hx=187.5, outside=277 },
    { x=4694, hx=29, outside=271 },
    { x=4727, hx=37, outside=259 },
}
for _, band in ipairs(reactor_catwalk_shoulders) do
    local inner = 165
    for _, side in ipairs({-1,1}) do
        pressure_boxes[#pressure_boxes+1] = {
            x=band.x, y=side*(inner+band.outside)/2, z=150.5,
            hx=band.hx, hy=(band.outside-inner)/2, hz=30.5,
        }
    end
end

local function install_pressure_box(alfa, world, class, sub, position, rotation, dimensions)
    -- The shipped AirVolume Blueprint places its box center 50 cm above its unit-scale root.
    local pivot = { X=position.X, Y=position.Y, Z=position.Z-50 }
    local actor = world:SpawnActor(class, pivot, rotation)
    assert(actor and actor:IsValid(), "native pressure actor failed to spawn")
    table.insert(alfa.pressure_air_actors, actor)
    local box = actor.WaterBoxVolumeComponent
    assert(box and box:IsValid(), "native pressure box component was missing")

    actor:SetActorHiddenInGame(true)
    actor.RootComponent:SetMobility(2)
    box:SetMobility(2)
    box:SetRelativeScale3D({ X=1,Y=1,Z=1 })
    box:SetBoxExtent({ X=dimensions.hx,Y=dimensions.hy,Z=dimensions.hz }, true)
    local attached = actor:K2_AttachToActor(sub, FName("None"), 1, 1, 1, false)
    assert(attached and safe_name(actor:GetAttachParentActor()) == safe_name(sub),
        "native pressure actor failed to attach to the hull")

    local center = box:K2_GetComponentLocation()
    local half = box:GetScaledBoxExtent()
    assert(math.abs(center.X-position.X)<1 and math.abs(center.Y-position.Y)<1 and math.abs(center.Z-position.Z)<1
        and math.abs(half.X-dimensions.hx)<1 and math.abs(half.Y-dimensions.hy)<1 and math.abs(half.Z-dimensions.hz)<1,
        "native pressure box bounds did not match the hull envelope")
end

function InteriorEnv.setup_dry_air_volume(alfa, world, sub_actor, sub_loc, yaw_deg)
    InteriorEnv.cleanup(alfa)
    if not world or not world:IsValid() or not sub_actor or not sub_actor:IsValid() then
        return false
    end

    local class = StaticFindObject("/UWEVolumeTracker/BP_AirVolume.BP_AirVolume_C")
    if not class or not class:IsValid() then return false end

    alfa.pressure_air_actors = {}
    local rotation = { Pitch=0, Yaw=yaw_deg, Roll=0 }
    local installed, err = pcall(function()
        for _, dimensions in ipairs(pressure_boxes) do
            local position = local_to_world(sub_loc, yaw_deg, dimensions.x, dimensions.y or 0, dimensions.z)
            install_pressure_box(alfa, world, class, sub_actor, position, rotation, dimensions)
        end
        monitor_pressure_owner(alfa, world, sub_actor)
    end)

    if not installed then
        clear_pressure_actors(alfa)
        print("[ALFA-705][ENV] Pressure envelope failed: " .. tostring(err))
        return false
    end
    alfa.air_volume_tracker = alfa.pressure_air_actors[1]
    print(string.format("[ALFA-705][ENV] Attached %d native pressure volumes forward of the dry dock.", #alfa.pressure_air_actors))
    return true
end
-- Suppress underwater scuba/swim bubble emitters & refresh scuba mask when player is inside ALFA-705 dry hull
function InteriorEnv.suppress_visible_player_bubbles(pawn, changed)
    if not (pawn and pawn:IsValid()) then return 0 end
    local touched = 0
    local function temporarily_hide(object, visible, set_visible)
        local id = safe_name(object)
        if id == "" then return end
        local ok, was_visible = pcall(visible, object)
        if ok and was_visible == true and pcall(set_visible, object, false) then
            changed[id] = function()
                if object:IsValid() then set_visible(object, true) end
            end
            touched = touched + 1
        end
    end
    pcall(function()
        -- Refresh native scuba mask / dry-air state on ASN2PlayerCharacter
        if type(pawn.UpdateScubaMaskVisibility) == "function" then
            pcall(function() pawn:UpdateScubaMaskVisibility() end)
        end
        -- Check all Niagara / ParticleSystem components attached to the player pawn (bubble trails / scuba exhales)
        local nia_cls = StaticFindObject("/Script/Niagara.NiagaraComponent")
        if nia_cls and nia_cls:IsValid() then
            local ncs = pawn:K2_GetComponentsByClass(nia_cls)
            if ncs then
                local nn = (type(ncs.GetArrayNum) == "function") and ncs:GetArrayNum() or #ncs
                for i = 1, nn do
                    local raw = ncs[i]
                    local ok_g, inner = pcall(function() return raw and raw:get() end)
                    local nc = (ok_g and inner) or raw
                    if nc and nc:IsValid() then
                        local cname = string.lower(safe_name(nc))
                        local asset_name = ""
                        pcall(function()
                            if nc.Asset and nc.Asset:IsValid() then
                                asset_name = string.lower(safe_name(nc.Asset))
                            end
                        end)
                        local full = cname .. " " .. asset_name
                        if string.find(full, "bubble", 1, true)
                            or string.find(full, "oxygen", 1, true)
                            or string.find(full, "submerged", 1, true)
                            or string.find(full, "swim", 1, true)
                            or string.find(full, "breath", 1, true)
                        then
                            temporarily_hide(nc,
                                function(component) return component:IsVisible() end,
                                function(component, visible) component:SetVisibility(visible, false) end)
                        end
                    end
                end
            end
        end
        -- Also check attached GameplayCueNotify actors owned by / attached to the player pawn (GC_Consume_Oxygen / GC_Player_Submerged)
        local attached = {}
        local ok_att, res = pcall(function() return pawn:GetAttachedActors(attached, true, true) end)
        local list = (type(res) == "table" and res) or attached
        if list then
            local na = (type(list.GetArrayNum) == "function") and list:GetArrayNum() or #list
            for i = 1, na do
                local raw = list[i]
                local ok_g, inner = pcall(function() return raw and raw:get() end)
                local act = (ok_g and inner) or raw
                if act and act:IsValid() then
                    local aname = string.lower(safe_name(act))
                    if string.find(aname, "bubble", 1, true)
                        or string.find(aname, "submerged", 1, true)
                        or string.find(aname, "consume_oxygen", 1, true)
                    then
                        temporarily_hide(act,
                            function(actor) return actor.bHidden == false end,
                            function(actor, visible) actor:SetActorHiddenInGame(not visible) end)
                    end
                end
            end
        end
    end)
    return touched
end

local function dry_shadow_lease(alfa,pawn)
    if alfa.dry_shadows or not safe_name(pawn) then return end
    local changed={}
    alfa.dry_shadows=changed
    for _,class_name in ipairs({"SkeletalMeshComponent","StaticMeshComponent"}) do
        local class=StaticFindObject("/Script/Engine."..class_name)
        local parts=pawn:K2_GetComponentsByClass(class)
        for i=1,(type(parts.GetArrayNum)=="function" and parts:GetArrayNum() or #parts) do
            local c=parts[i]
            pcall(function()
                local wrapped,item=pcall(function()return c:get()end)
                if wrapped then c=item end
                if c:GetOwner():GetAddress()==pawn:GetAddress() and (c.CastShadow==true or c.CastShadow==1) then
                    c:SetCastShadow(false)
                    changed[#changed+1]={c=c,pawn=pawn:GetAddress()}
                end
            end)
        end
    end
    print("[ALFA-R4] dry pawn shadow lease "..#changed)
end

function InteriorEnv.restore_dry_air_bubbles(alfa)
    local shadows=alfa.dry_shadows
    alfa.dry_shadows=nil
    for _,record in ipairs(shadows or {}) do
        pcall(function()
            local c=record.c
            if c:IsValid() and c:GetOwner():GetAddress()==record.pawn and (c.CastShadow==false or c.CastShadow==0) then c:SetCastShadow(true) end
        end)
    end
    if shadows then print("[ALFA-R4] dry pawn shadow release") end
    local pawn = alfa._dry_bubbles_pawn
    local changed = alfa._dry_bubbles_changed
    alfa._dry_bubbles_pawn = nil
    alfa._dry_bubbles_changed = nil
    alfa._was_inside_hull = false
    for _, restore in pairs(changed or {}) do pcall(restore) end
    if pawn then pcall(function() pawn:UpdateScubaMaskVisibility() end) end
end

local function cast_shadow_value(light)
    local value=light.CastShadows
    if value==true or value==1 then return true end
    if value==false or value==0 then return false end
end

function InteriorEnv.tick_player_dry_air(alfa, dt)
    alfa._dry_air_tick_accum = (alfa._dry_air_tick_accum or 0.0) + dt
    if alfa._dry_air_tick_accum < 0.25 then return end
    alfa._dry_air_tick_accum = 0.0


    local pawn = GameplayInput.local_player(function()
        local hull = alfa.sub_actor
        if not hull or not hull:IsValid() then return {} end
        local statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        return {statics:GetPlayerController(hull,0)}
    end,false)

    if alfa._dry_bubbles_pawn then
        local readable, same_pawn = pcall(function()
            return pawn and pawn:GetAddress() == alfa._dry_bubbles_pawn:GetAddress()
        end)
        if not readable or not same_pawn then InteriorEnv.restore_dry_air_bubbles(alfa) end
    end
    if not pawn then return end

    local ok, native_air = pcall(function()
        if not alfa.pilot or not alfa.pilot:is_point_inside_hull(pawn:K2_GetActorLocation()) then return false end
        local head = pawn.VolumeTrackerHead
        return head and head:IsValid() and head:GetCurrentVolumeType() == 1
    end)
    if ok and native_air then
        local first_air = not alfa._was_inside_hull
        local cast_ok,cast_reason=pcall(dry_shadow_lease,alfa,pawn)
        if not cast_ok then print("[ALFA-R4] shadow read "..tostring(cast_reason)) end
        alfa._dry_bubbles_pawn = pawn
        alfa._was_inside_hull = true
        alfa._dry_bubbles_changed = alfa._dry_bubbles_changed or {}
        InteriorEnv.suppress_visible_player_bubbles(pawn, alfa._dry_bubbles_changed)
        if first_air then print("[ALFA-705][ENV] Native air detected inside the pressure hull.") end
    elseif alfa._dry_bubbles_pawn then
        InteriorEnv.restore_dry_air_bubbles(alfa)
        print("[ALFA-705][ENV] Native air ended; underwater effects restored.")
    end
end

-- The local profile applies to both cooked point components and fallback point actors.
-- Values are visual calibration candidates; preserve shadow-casting key lights.
local C5_AMBER = { R = 1.0, G = 0.96, B = 0.89, A = 1.0 }
local C5_WARM_TEMPERATURE = 4300.0

local function soften_key_light(light,radius)
    local ok, observed = pcall(function()
        light:SetSourceRadius(radius)
        return math.abs(light.SourceRadius-radius)<0.05
    end)
    if not (ok and observed) then
        print("[ALFA-705][ENV] Local source radius unconfirmed: "..safe_name(light))
    end
end

local function record_power_lamp(alfa,light,adaptive,authored_intensity)
    if not alfa then return end
    local intensity = authored_intensity or light.Intensity
    if type(intensity) ~= "number" or intensity ~= intensity or intensity < 0 or intensity == math.huge then return end
    alfa.dynamic_lights = alfa.dynamic_lights or {}
    local lights = alfa.dynamic_lights
    lights.power_lamps = lights.power_lamps or {}
    -- Local ALFA lamps only. No engine-wide renderer overrides.
    pcall(function() light:SetCastShadows(false) end)
    pcall(function() light:SetCastRaytracedShadow(0) end)
    pcall(function() light:SetVolumetricScatteringIntensity(0) end)
    pcall(function() light:SetAttenuationRadius(math.min(light.AttenuationRadius,710)) end)
    if not adaptive then intensity=math.min(4600,intensity*.68) end
    pcall(function() light:SetIntensity(intensity) end)
    lights.power_lamps[#lights.power_lamps+1] = {component=light,baseline=intensity,adaptive=adaptive}
end

function InteriorEnv.boost_interior_lights(sub_actor,alfa)
    if not sub_actor or not sub_actor:IsValid() then return 0, 0 end
    local boosted_points = 0
    local boosted_spots = 0

    -- FAST O(15) query on sub_actor ONLY (NEVER FindAllOf on L_Main world lights!)
    local pt_cls = StaticFindObject("/Script/Engine.PointLightComponent")
    local ok_p, all_pts = pcall(function() return sub_actor:K2_GetComponentsByClass(pt_cls) end)
    if ok_p and all_pts then
        local np = (type(all_pts.GetArrayNum) == "function") and all_pts:GetArrayNum() or #all_pts
        for i = 1, np do
            local raw = all_pts[i]
            local ok_g, inner = pcall(function() return raw and raw:get() end)
            local l = (ok_g and inner) or raw
            if l and l:IsValid() then
                local lname = string.lower(safe_name(l))
                local is_comp5 = string.find(lname, "comp5", 1, true) ~= nil
                    or string.find(lname, "reactor", 1, true) ~= nil
                pcall(function()
                    local rl = l.RelativeLocation
                    if rl and rl.X >= 4000.0 and rl.X <= 4800.0 then
                        is_comp5 = true
                    end
                end)

                pcall(function()
                    l:SetVisibility(true, true)
                    l.bUseTemperature = true
                    if is_comp5 then
                        l:SetLightColor(C5_AMBER, true)
                        l:SetTemperature(C5_WARM_TEMPERATURE)
                        l:SetIntensity(4800.0)
                        l:SetAttenuationRadius(900.0)
                        soften_key_light(l,28.0)
                    else
                        l:SetLightColor({ R = 1.0, G = 0.98, B = 0.95, A = 1.0 }, true)
                        l:SetTemperature(6000.0)
                        l:SetIntensity(28000.0)
                        l:SetAttenuationRadius(1500.0)
                    end
                    -- Ship-owned point fills inside the pressure hull. Keep exterior spots and
                    -- independent route/emergency assets on their existing channels.
                    local pos = l.RelativeLocation
                    if pos and math.abs(pos.Y)<400 and math.abs(pos.Z)<400
                        and not lname:find("emergency",1,true) and not lname:find("egress",1,true) then
                        if not is_comp5 and pos.X>=805 and pos.X<1595 then
                            l:SetIntensity(pos.Z>=20 and 8500.0 or 10000.0)
                            l:SetAttenuationRadius(pos.Z>=20 and 1100.0 or 1000.0)
                            soften_key_light(l,24.0)
                        elseif not is_comp5 and pos.X>=1605 and pos.X<2395 then
                            l:SetIntensity(pos.Z>=20 and 12000.0 or 3500.0)
                            soften_key_light(l,24.0)
                        elseif not is_comp5 and pos.X>=2405 and pos.X<=3995 then
                            l:SetIntensity(pos.Z>=20 and 8500.0 or 6000.0)
                            l:SetAttenuationRadius(pos.Z>=20 and 1000.0 or 850.0)
                            soften_key_light(l,12.0)
                        end
                    end
                    if pos and pos.X>=0 and pos.X<=6000 and math.abs(pos.Y)<400 and math.abs(pos.Z)<400
                        and not lname:find("emergency",1,true) and not lname:find("egress",1,true) then
                        record_power_lamp(alfa,l)
                    end
                end)
                boosted_points = boosted_points + 1
            end
        end
    end

    local sp_cls = StaticFindObject("/Script/Engine.SpotLightComponent")
    local ok_s, all_spots = pcall(function() return sub_actor:K2_GetComponentsByClass(sp_cls) end)
    if ok_s and all_spots then
        local ns = (type(all_spots.GetArrayNum) == "function") and all_spots:GetArrayNum() or #all_spots
        for i = 1, ns do
            local raw = all_spots[i]
            local ok_g, inner = pcall(function() return raw and raw:get() end)
            local s = (ok_g and inner) or raw
            if s and s:IsValid() then
                pcall(function()
                    s:SetVisibility(true, true)
                    s:SetIntensity(120000.0)
                    s:SetAttenuationRadius(4500.0)
                end)
                boosted_spots = boosted_spots + 1
            end
        end
    end

    print(string.format("[ALFA-705][ENV] Boosted Lumen lights: %d interior PointLights + %d bow SpotLights.",
        boosted_points, boosted_spots))
    return boosted_points, boosted_spots
end

local function configure_drydock_channels(sub_actor, lights)
    if #lights ~= 3 then return end
    local gates = {}
    local expected_gates = {
        {"SK_Alfa_Watertight_Door_X4814_Leaf",4814,66.8,119.7},
        {"SK_Alfa_Watertight_Door_D24_Frame",4800,-112,-255},
        {"SK_Alfa_Watertight_Door_D24_Frame",4800,112,-255},
        {"SK_Alfa_Watertight_Door_D24_D24_Leaf",4815.5,-57.33,-214.08},
        {"SK_Alfa_Watertight_Door_D24_D24_Leaf",4815.5,166.67,-214.08},
    }
    local receivers_ok, ready = pcall(function()
        local cls = StaticFindObject("/Script/Engine.StaticMeshComponent")
        local components = sub_actor:K2_GetComponentsByClass(cls)
        local count = type(components.GetArrayNum)=="function" and components:GetArrayNum() or #components
        local outer, interior
        for i = 1, count do
            local raw = components[i]
            local read, component = pcall(function() return raw:get() end)
            component = read and component or raw
            local asset = safe_name(component.StaticMesh):match("%.([^%.]+)$")
            if asset=="SM_Alfa_OuterShellReceiver" then outer=component end
            if asset=="SM_Alfa_InteriorReceiver" then interior=component end
            for j, gate in ipairs(expected_gates) do
                if asset==gate[1] then
                    local pivot=component.RelativeLocation
                    if math.abs(pivot.X-gate[2])<.2 and math.abs(pivot.Y-gate[3])<.2
                        and math.abs(pivot.Z-gate[4])<.2 then
                        if gates[j] then return false end
                        gates[j]=component
                    end
                end
            end
        end
        if not outer or not interior or outer:GetCollisionEnabled()~=0
            or interior:GetCollisionEnabled()~=0 then return false end
        for j=1,#expected_gates do
            if not gates[j] then return false end
            local channels=gates[j].LightingChannels
            if not channels.bChannel0 or channels.bChannel1 or channels.bChannel2 then return false end
        end
        local out,inside=outer.LightingChannels,interior.LightingChannels
        return out.bChannel0 and not out.bChannel1 and not out.bChannel2
            and inside.bChannel0 and inside.bChannel1 and not inside.bChannel2
    end)
    if not receivers_ok or ready~=true then return end
    local assigned, reason = pcall(function()
        for _, gate in ipairs(gates) do
            gate:SetLightingChannels(true,true,false)
            local channels=gate.LightingChannels
            assert(channels.bChannel0 and channels.bChannel1 and not channels.bChannel2,
                "D48 receiver did not accept both interior channels")
        end
        for _, light in ipairs(lights) do
            light:SetLightingChannels(false,true,false)
            local channels = light.LightingChannels
            assert(not channels.bChannel0 and channels.bChannel1 and not channels.bChannel2,
                "C6 light did not accept isolated channel")
        end
    end)
    if not assigned then
        for _, gate in ipairs(gates) do
            pcall(function() gate:SetLightingChannels(true,false,false) end)
        end
        for _, light in ipairs(lights) do
            pcall(function() light:SetLightingChannels(true,false,false) end)
        end
        print("[ALFA-705][ENV] C6 lighting channel assignment unavailable: "..tostring(reason))
        return
    end
    print("[ALFA-705][ENV] C6 lighting split active on 3 lamps and 5 D48 receivers")
end

local BRIDGE_DAY_INTENSITY = 3000.0
local BRIDGE_NIGHT_INTENSITY = 920.0

local function bridge_light_intensity(world)
    local read, daylight = pcall(function()
        local time = world.GameState.TimeOfDayComponent
        if time and time:IsValid() then return time:GetNormalizedDaylight() end
    end)
    if not read or type(daylight) ~= "number" or daylight ~= daylight or math.abs(daylight) == math.huge then
        return nil
    end
    local sun = math.min(1.0, math.max(0.0, daylight))
    return BRIDGE_NIGHT_INTENSITY + (BRIDGE_DAY_INTENSITY - BRIDGE_NIGHT_INTENSITY) * sun
end

local function apply_lamp_intensity(light,desired)
    if not light:IsValid() then return false end
    local previous = light.Intensity
    if type(previous) ~= "number" then return false end
    if math.abs(previous-desired)<=0.05 then return true end
    local ok, confirmed = pcall(function()
        light:SetIntensity(desired)
        return math.abs(light.Intensity-desired)<=0.05
    end)
    if ok and confirmed then return true end
    pcall(function() light:SetIntensity(previous) end)
    return false
end

-- Called after PMS settlement. All runtime interior fills share the life-support
-- supply; authored colors, shadows, channels and non-light emissive cues are untouched.
function InteriorEnv.tick_c1_bridge_light(alfa, dt)
    local state = alfa.dynamic_lights
    local lights = state and state.power_lamps
    if not lights or #lights==0 then return end
    local pms = alfa.pms
    if not pms then return end
    local power = pms.power_depleted and "brownout" or (pms.silent_running and "silent" or "normal")
    local changed = state.light_power~=power
    state.light_elapsed = (state.light_elapsed or 0)+dt
    if not changed and state.light_elapsed<0.5 then return end
    state.light_elapsed = 0
    state.light_power = power
    local multiplier = ({normal=1,silent=0.5,brownout=0})[power]
    local daylight
    local ok, result = pcall(function() return bridge_light_intensity(alfa.sub_actor:GetWorld()) end)
    if ok then daylight=result end
    local failed = false
    for _, lamp in ipairs(lights) do
        if lamp.adaptive and daylight then lamp.baseline=daylight end
        -- Apply nonadaptive fills only on a power transition or a failed prior write,
        -- so existing single-lamp tests can still compare the authored normal state.
        if changed or lamp.adaptive or lamp.retry then
            local applied, confirmed = pcall(apply_lamp_intensity,lamp.component,lamp.baseline*multiplier)
            lamp.retry = not (applied and confirmed)
            failed = failed or lamp.retry
        end
    end
    if changed or failed~=state.lamp_power_failed then
        print(string.format("[ALFA-705][ENV] Interior lamps power=%s multiplier=%.2f managed=%d readback=%s",
            power,multiplier,#lights,failed and "partial" or "confirmed"))
    end
    state.lamp_power_failed = failed
end

local ROOF_CAVITY_LIGHTS = {
    { roof = true, lx = 2860.0, ly = -48.0, lz = 269.0, inten = 650.0, rad = 85.0 },
    { roof = true, lx = 3660.0, ly = -48.0, lz = 269.0, inten = 650.0, rad = 85.0 },
}

function InteriorEnv.spawn_runtime_interior_lights(alfa, world, sub_actor, sub_loc, yaw_deg, roof_only)
    if not (world and world:IsValid() and sub_actor and sub_actor:IsValid()) then return 0 end
    local pl_cls = StaticFindObject("/Script/Engine.PointLight")
    if not (pl_cls and pl_cls:IsValid()) then
        print("[ALFA-705][ENV] /Script/Engine.PointLight class not found.")
        return 0
    end

    -- 15 calibrated interior Lumen PointLights across Comp 1..6 (upper & lower decks)
    -- Comp 5 retains a warm cast with less saturated tint and lower output.
    local lower_reactor_tint = { R = 1.0, G = 0.98, B = 0.94, A = 1.0 }
    local specs = {
        { c1_bridge = true, shadow_zone = "C1_BRIDGE", lx = 330.0, ly = 0.0, lz = 235.0, comp5 = false, inten = BRIDGE_DAY_INTENSITY, rad = 1200.0 }, -- Comp 1 Upper AR Bridge (no headrest blowout)
        { lx =  450.0, ly =   0.0, lz =  -60.0, comp5 = false, inten =  2700.0, rad = 1300.0 }, -- Comp 1 Lower Diag Bay
        { lx = 1150.0, ly =   0.0, lz =  210.0, comp5 = false, inten = 8500.0, rad = 1100.0, source_radius=24.0 }, -- Comp 2 Upper Torpedo
        { lx = 1150.0, ly =   0.0, lz =  -60.0, comp5 = false, inten = 10000.0, rad = 1000.0, source_radius=24.0 }, -- Comp 2 Lower Revolvers
        { lx = 2050.0, ly =   0.0, lz =  210.0, comp5 = false, inten = 12000.0, rad = 1300.0, source_radius=24.0 }, -- Comp 3 Upper Scanner
        { lx = 2050.0, ly =   0.0, lz =  -60.0, comp5 = false, inten =  3500.0, rad = 1400.0, source_radius = 24.0 }, -- Comp 3 Lower AI & Fab
        { lx = 3050.0, ly =   0.0, lz =  210.0, comp5 = false, inten =  8500.0, rad = 1000.0, source_radius = 12.0 }, -- Comp 4 Upper Gantry
        { lx = 2900.0, ly =   0.0, lz =  -50.0, comp5 = false, inten =  6000.0, rad = 850.0, source_radius = 12.0 }, -- Comp 4 Lower KUKA Fwd
        { lx = 3350.0, ly =   0.0, lz =  -50.0, comp5 = false, inten =  6000.0, rad = 850.0, source_radius = 12.0 }, -- Comp 4 Lower KUKA Aft
        { lx = 3950.0, ly =   0.0, lz =  215.0, comp5 = true,  inten =  4800.0, rad = 900.0, source_radius=32.0 }, -- Comp 5 Reactor Fwd (Warm Amber)
        { shadow_zone = "C5_AFT", lx = 4500.0, ly =   0.0, lz =  215.0, comp5 = true,  inten =  2400.0, rad = 900.0, source_radius=32.0 }, -- Comp 5 Reactor Aft (Warm Amber)
        { lx = 4200.0, ly =   0.0, lz = -140.0, comp5 = true,  inten =  4200.0, rad = 900.0, source_radius=28.0 }, -- Comp 5 Reactor Lower (Warm Amber)
        { lx = 4338.7, ly = -214.0, lz = -100.0, comp5 = true, tint = lower_reactor_tint, inten = 1000.0, rad = 285.0, source_radius=18.0 },
        { lx = 4338.7, ly =  214.0, lz = -100.0, comp5 = true, tint = lower_reactor_tint, inten = 1000.0, rad = 285.0, source_radius=18.0 },
        { lx = 4700.0, ly =    0.0, lz = -110.0, comp5 = true, tint = lower_reactor_tint, inten = 1000.0, rad = 320.0, source_radius=18.0 },
        { c6 = true, lx = 5050.0, ly =   0.0, lz =  215.0, comp5 = false, inten =  4000.0, rad = 1400.0 }, -- Comp 6 Dry Dock Fwd
        { c6 = true, lx = 5450.0, ly =   0.0, lz =  195.0, comp5 = false, inten =  1312.5, rad = 1350.0 }, -- Comp 6 Dry Dock Aft
        { c6 = true, lx = 5250.0, ly =   0.0, lz =  -60.0, comp5 = false, inten =  1000.0, rad = 1350.0 }, -- Comp 6 Dry Dock Well
    }

    if roof_only then specs = {} end
    -- The chair back and lower return landings sit behind the main light.
    -- Bound the fill radius to the local recess and follow the same power rails.
    specs[#specs+1]={local_fill=true,lx=524,ly=0,lz=166,inten=270,rad=178}
    for _, y in ipairs({-135,135}) do
        specs[#specs+1]={local_fill=true,lx=4880,ly=y,lz=-62,inten=310,rad=148}
    end
    for _, y in ipairs({-165.0,165.0}) do
        specs[#specs+1] = {
            local_fill=true, lx=2050.0, ly=y, lz=-118.0,
            inten=550.0, rad=220.0
        }
    end
    -- Short, low-output fill into the shadowed flank of the C2 racks,
    -- and either side of the C5 core. The original key lights keep shadows.
    for _, y in ipairs({-145.0,145.0}) do
        specs[#specs+1]={local_fill=true,lx=1150,ly=y,lz=-95,inten=500,rad=250}
        specs[#specs+1]={local_fill=true,comp5=true,tint=lower_reactor_tint,
            lx=4410,ly=y,lz=170,inten=450,rad=320}
    end
    for _, spec in ipairs(ROOF_CAVITY_LIGHTS) do specs[#specs+1] = spec end

    alfa.dynamic_lights = alfa.dynamic_lights or {}
    local spawned = 0
    local c6_lights = {}
    for _, sp in ipairs(specs) do
        local pos = local_to_world(sub_loc, yaw_deg, sp.lx, sp.ly, sp.lz)
        local ok_s, pl = pcall(function()
            return world:SpawnActor(pl_cls, pos, { Pitch = 0.0, Yaw = yaw_deg, Roll = 0.0 })
        end)
        if ok_s and pl and pl:IsValid() then
            local configured = pcall(function()
                local lc = pl.PointLightComponent
                if sp.roof or sp.local_fill then
                    assert(lc and lc:IsValid(), "supplemental light component missing")
                    lc:SetVisibility(false, true)
                end
                if lc and lc:IsValid() then
                    lc:SetMobility(2) -- Movable so it attaches cleanly to the submarine
                    if sp.roof or sp.local_fill then
                        lc:SetCastShadows(false)
                        assert(cast_shadow_value(lc)==false, "supplemental shadow state unreadable")
                    else
                        lc:SetVisibility(true, true)
                        lc.bUseTemperature = true
                    end
                    if sp.comp5 then
                        lc.bUseTemperature = true
                        lc:SetLightColor(sp.tint or C5_AMBER, true)
                        lc:SetTemperature(C5_WARM_TEMPERATURE)
                    elseif not sp.roof then
                        lc.bUseTemperature = true
                        lc:SetLightColor({ R = 1.0, G = 0.98, B = 0.95, A = 1.0 }, true)
                        lc:SetTemperature(6000.0)
                    end
                    local intensity = sp.c1_bridge and bridge_light_intensity(world) or sp.inten
                    lc:SetIntensity(intensity)
                    lc:SetVolumetricScatteringIntensity(0.0)
                    lc:SetAttenuationRadius(sp.rad)
                    if sp.source_radius then soften_key_light(lc,sp.source_radius) end
                    if sp.c6 then c6_lights[#c6_lights+1] = lc end
                end
                local attached = pl:K2_AttachToActor(sub_actor, FName("None"), 1, 1, 1, false)
                if sp.roof or sp.local_fill then
                    local parent = pl:GetAttachParentActor()
                    assert(attached and parent and parent:IsValid()
                        and parent:GetAddress()==sub_actor:GetAddress(), "supplemental light attach failed")
                    local pms = alfa.pms
                    local scale = pms and pms.power_depleted and 0 or (pms and pms.silent_running and 0.5 or 1)
                    assert(lc.AttenuationRadius == sp.rad and lc.Intensity == sp.inten, "supplemental light readback failed")
                    assert(apply_lamp_intensity(lc,sp.inten*scale), "supplemental lamp initial power failed")
                    lc:SetVisibility(true, true)
                    record_power_lamp(alfa,lc,false,sp.inten)
                elseif attached and lc and lc:IsValid() then
                    record_power_lamp(alfa,lc,sp.c1_bridge)
                end
            end)
            if configured or not (sp.roof or sp.local_fill) then
                table.insert(alfa.dynamic_lights, pl)
                spawned = spawned + 1
            else
                pcall(function() pl:K2_DestroyActor() end)
                print("[ALFA-705][ENV] Bounded supplemental light setup failed")
            end
        end
    end
    if not roof_only then configure_drydock_channels(sub_actor,c6_lights) end
    print(string.format("[ALFA-705][ENV] Spawned & attached %d runtime Lumen PointLights (Comp 5 = 4300K warm amber)!", spawned))
    return spawned
end

function InteriorEnv.apply_all(alfa, world, sub_actor, sub_loc, yaw_deg)
    local air_ok = InteriorEnv.setup_dry_air_volume(alfa, world, sub_actor, sub_loc, yaw_deg)
    if air_ok then
        alfa.c6_air_configured = true
        alfa.c6_air_elapsed = C6_RETRY_SECONDS
        if alfa.drydock then InteriorEnv.tick_c6_air(alfa, 0.0) end
    end
    local pts, spots = InteriorEnv.boost_interior_lights(sub_actor,alfa)
    local dyn = InteriorEnv.spawn_runtime_interior_lights(alfa, world, sub_actor, sub_loc, yaw_deg, pts >= 10)
    pts = pts + dyn
    local n,casts=0,0
    for _,lamp in ipairs((alfa.dynamic_lights or {}).power_lamps or {}) do
        n=n+1
        if cast_shadow_value(lamp.component)~=false then casts=casts+1 end
    end
    print("[ALFA-R4] local lamps="..n.." shadows_or_unknown="..casts)
    return air_ok, pts, spots
end

return InteriorEnv


