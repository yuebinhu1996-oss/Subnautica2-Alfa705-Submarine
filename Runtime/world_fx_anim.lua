-- ALFA-705 3D Component Animations, Live Torpedo/VLS Projectiles, [E] Interaction & FMOD Audio (Fixes #6 & #9)
-- 1. Animates real cooked 3D components on BP_Alfa705_Submarine:
--      * SK_Alfa_Watertight_Door*  -> Swings open/closed on [E] & auto-locks Comp 5/6 bulkhead during Dry Dock flood
--      * Comp6_Dock_ClampArms      -> Opens/retracts during Dry Dock OPEN_HOMING / clamps on DOCKED_DRY
--      * Comp6_Dock_Umbilical      -> Lowers to charge docked Tadpole in DOCKED_DRY
--      * SK_Alfa_Torpedo_Doors     -> Pulses open when firing Comp 2 torpedoes
--      * SK_Alfa_KUKA_Arm6Axis     -> Gentle patrol sweep along Comp 4 gantry
-- 2. Spawns real 3D cooked StaticMeshActors for fired Heavy Torpedoes (SM_Alfa_HeavyTorpedo) and
--    Acoustic Relay Buoys / Sail VLS Decoys (SM_Alfa_AcousticRelayBuoy) with live velocity ticks.
-- 3. Proximity [E] world interaction inside the 60m hull (Bridge Chair, Bulkhead Doors, KUKA Lockers, Dry Dock).
-- 4. Best-effort native Subnautica 2 FMOD audio feedback via UFMODBlueprintStatics:PlayEvent2D.

local LocalController = require("local_controller")
local Traversal = require("ship_traversal")
local Cover = require("cover_runtime")
local Fold = require("foldable_ladder")
local DoorMotion = require("door_motion")
local MaterialBinder = require("material_binder")
local ConsoleScreens = require("console_screens")
local NativeScanner = require("native_scanner")
local HullNameplates = require("hull_nameplates")
local HullLivery = require("hull_livery")
local ReactorMonitor = require("reactor_monitor")
local Diagnostics = require("station_diagnostics")
local make_ftext
local TerminalUI = require("terminal_ui")
local HelmPanel = require("helm_panel_ui")
local WorldFX = {}
local HELM_BOARD_PROMPT = "[F] PILOT"
WorldFX.__index = WorldFX

local ok_ueh, UEHelpers = pcall(require, "UEHelpers")

local function safe_name(obj)
    if not obj then return "" end
    local ok, v = pcall(function() return obj:IsValid() end)
    if not ok or not v then return "" end
    local ok2, n = pcall(function() return obj:GetFullName() end)
    return ok2 and tostring(n) or ""
end

local function make_fname(s)
    if ok_ueh and UEHelpers and type(UEHelpers.FindOrAddFName) == "function" then
        local ok, fn = pcall(function() return UEHelpers.FindOrAddFName(s) end)
        if ok and fn then return fn end
    end
    return FName(s)
end

local function load_cooked_mesh(mesh_name)
    local pkg = "/Game/Mods/AlfaSubMod/Meshes/02_Comp2_Torpedo/Projectiles/" .. mesh_name
    local full = pkg .. "." .. mesh_name
    local m = StaticFindObject(full)
    if m and m:IsValid() then return m end
    local ok, loaded = pcall(function()
        local arh = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
        if arh and arh:IsValid() then
            return arh:GetAsset({
                ["PackageName"] = make_fname(pkg),
                ["AssetName"]   = make_fname(mesh_name),
            })
        end
        return nil
    end)
    if ok and loaded and loaded:IsValid() then return loaded end
    return nil
end

function WorldFX.new(alfa)
    local self = setmetatable({}, WorldFX)
    self.alfa = alfa
    self.doors = {}           -- { comp, base_rot, base_loc, lx, is_open, cur_angle, target_angle, is_bh56 }
    self.clamp_arms = {}      -- { comp, base_loc, base_rot }
    self.umbilicals = {}      -- { comp, base_loc }
    self.torp_doors = {}      -- { comp, base_rot }
    self.kuka_arms = {}       -- { comp, base_loc, base_rot }
    self.sail_ladders = {}    -- { comp, base_loc, deployed, cur_z_off, target_z_off }
    self.airlocks = {}        -- { comp, base_loc }
    self.bow_hatch = nil
    self.bow_inner_hatch = nil
    self.hatch_waiting_for_clearance = nil
    self.interact_meshes = {} -- keyword -> { comp, ... } for native 3D highlight!
    self.hovered_station = nil
    self.highlighted_comps = {}
    self.prompt_actors = {}   -- 3D TextRenderActors visible in UE5 Shipping builds!
    self.comp6_water_plane = nil -- C4: Comp 6 Dry Dock internal flood water plane (strictly inside Comp 6 only!)
    self.projectiles = {}     -- { actor, vel, ttl, is_buoy }
    self.covers = Cover.new()
    self.kuka_phase = 0.0
    self.fmod_events = nil
    self.spawned_proj_total = 0
    self.retired_d48_gates = {}
    return self
end

function WorldFX:cleanup_projectiles(retired_hull)
    require("impact_effects").clear(self)
    NativeScanner.cleanup(self)
    require("bow_partition").cleanup(self)
    require("helm_lights").cleanup(self)
    TerminalUI.close(self)
    self.helm_engine_off=nil
    self.helm_floodlights=nil
    HullLivery.cleanup(self)
    HullNameplates.cleanup(self,retired_hull)
    ConsoleScreens.cleanup(self)
    Traversal.finish(self)
    self:disable_console_camera()
    for _, p in ipairs(self.projectiles) do
        if p.actor and p.actor:IsValid() then
            pcall(function() p.actor:K2_DestroyActor() end)
        end
    end
    self.projectiles = {}
    for _, pa in ipairs(self.prompt_actors or {}) do
        if pa.actor and pa.actor:IsValid() then
            pcall(function() pa.actor:K2_DestroyActor() end)
        end
    end
    self.prompt_actors = {}
    self.drydock_prompt_text = nil
    if self.comp6_water_plane and self.comp6_water_plane:IsValid() then
        pcall(function() self.comp6_water_plane:K2_DestroyActor() end)
    end
    self.comp6_water_plane = nil
end

function WorldFX:bind_submarine(sub_actor)
    self.well_notice_pawn = nil
    self:cleanup_projectiles()
    self:clear_upper_d48_gate()
    self.doors = {}
    self.clamp_arms = {}
    self.umbilicals = {}
    self.torp_doors = {}
    self.covers = Cover.new()
    self.fold_ladder = nil
    self.kuka_arms = {}
    self.sail_ladders = {}
    self.airlocks = {}
    self.bow_hatch = nil
    self.bow_inner_hatch = nil
    self.hatch_waiting_for_clearance = nil
    self.interact_meshes = {
        EXT_BOW = {}, EXT_SAIL = {}, INT_LAD_TOP = {}, EXT_DOCK = {},
        INT_HELM = {}, INT_EXIT1 = {}, INT_TORP = {},
        INT_LAD = {}, INT_AI = {}, INT_KUKA = {},
        INT_RX = {}, INT_DOCK = {},
    }
    self.hovered_station = nil
    self.highlighted_comps = {}
    if not sub_actor or not sub_actor:IsValid() then return 0 end

    -- FAST O(148) component query on sub_actor ONLY (NEVER FindAllOf on 100,000+ L_Main world components!)
    local sm_cls = StaticFindObject("/Script/Engine.StaticMeshComponent")
    local ok_all, comps = pcall(function() return sub_actor:K2_GetComponentsByClass(sm_cls) end)
    if not ok_all or not comps then return 0 end

    local n = (type(comps.GetArrayNum) == "function") and comps:GetArrayNum() or #comps
    for i = 1, n do
        local raw = comps[i]
        local ok_g, inner = pcall(function() return raw and raw:get() end)
        local c = (ok_g and inner) or raw
        if c and c:IsValid() then
            if true then
                local mname = ""
                pcall(function()
                    if c.StaticMesh and c.StaticMesh:IsValid() then
                        mname = string.lower(safe_name(c.StaticMesh))
                    end
                end)
                local rl = { X = 0, Y = 0, Z = 0 }
                local rr = { Pitch = 0, Yaw = 0, Roll = 0 }
                pcall(function()
                    if c.RelativeLocation then rl = { X = c.RelativeLocation.X, Y = c.RelativeLocation.Y, Z = c.RelativeLocation.Z } end
                    if c.RelativeRotation then rr = { Pitch = c.RelativeRotation.Pitch, Yaw = c.RelativeRotation.Yaw, Roll = c.RelativeRotation.Roll } end
                end)

                if string.find(mname, "reactor_radmonitor", 1, true)
                    and math.abs(rl.X-4014)<2 and math.abs(rl.Y+305)<2 and math.abs(rl.Z-138)<2
                    and math.abs(rr.Yaw-90)<3 then
                    -- Keep the bracket on D40 and face the existing display into the reactor aisle.
                    local ok = pcall(function()
                        c:K2_SetRelativeRotation({Pitch=rr.Pitch,Yaw=-90,Roll=rr.Roll},false,{},true)
                    end)
                    if ok then print("[ALFA-705][FX] D40 radiation monitor faces the reactor aisle") end
                end

                if string.find(mname, "watertight_door", 1, true) and not string.find(mname, "_frame", 1, true) then
                    -- Compute REAL door center from Component World Bounds (modular FBXs have RelativeLocation=(0,0,0)!)
                    local door_lx, door_ly, door_lz = rl.X, rl.Y, rl.Z
                    pcall(function()
                        local b_orig = c:K2_GetComponentLocation()
                        if c.Bounds and c.Bounds.Origin then
                            b_orig = c.Bounds.Origin
                        end
                        if b_orig then
                            local sloc = self.alfa.pilot.loc
                            local syaw = self.alfa.pilot.yaw_deg
                            local dx = b_orig.X - sloc.X
                            local dy = b_orig.Y - sloc.Y
                            local dz = b_orig.Z - sloc.Z
                            local r = math.rad(-syaw)
                            door_lx = dx * math.cos(r) - dy * math.sin(r)
                            door_ly = dx * math.sin(r) + dy * math.cos(r)
                            door_lz = dz
                        end
                    end)
                    local split_leaf = string.find(mname, "_leaf", 1, true) ~= nil
                    local is_bh56 = rl.X >= 4750.0 and rl.X <= 4870.0
                    if split_leaf then
                        door_lx, door_ly, door_lz = rl.X, rl.Y, rl.Z
                        if rl.Z > 0 and rl.X > 3900 and rl.X < 4100 then
                            door_ly = -235
                        elseif math.abs(rl.Y) < 80 and rl.Z > 0 then
                            door_ly = 0
                        end
                    end
                    table.insert(self.doors, {
                        comp = c, base_loc = rl, base_rot = rr,
                        center_local = { X = door_lx, Y = door_ly, Z = door_lz },
                        lx = door_lx,
                        approach = split_leaf and DoorMotion.approach(rl) or nil,
                        is_open = false, cur_angle = 0.0, target_angle = 0.0, is_bh56 = is_bh56,
                        split_leaf = split_leaf, is_upper56 = split_leaf and is_bh56 and rl.Z > 0, is_merged_multi = not split_leaf and math.abs(rl.X) < 1.0,
                    })
                elseif string.find(mname, "dock_clamparms", 1, true) then
                    table.insert(self.clamp_arms, { comp = c, base_loc = rl, base_rot = rr })
                elseif string.find(mname, "dock_umbilical", 1, true) then
                    table.insert(self.umbilicals, { comp = c, base_loc = rl })
                elseif string.find(mname, "torpedo_doors", 1, true) then
                    if string.find(mname, "_leaf", 1, true) then
                        local port = string.find(mname, "_port", 1, true) ~= nil
                        table.insert(self.torp_doors, {comp=c,base_rot=rr,angle=0,sign=port and 1 or -1})
                    end
                elseif string.find(mname, "kuka_arm6axis", 1, true) then
                    table.insert(self.kuka_arms, { comp = c, base_loc = rl, base_rot = rr })
                elseif string.find(mname, "sail_accessladder", 1, true) then
                    local mesh_id=mname:match("%.([%w_]+)$") or mname
                    if mesh_id=="sk_alfa_sail_accessladder_upper" or mesh_id=="sk_alfa_sail_accessladder_lower" then
                        self.fold_ladder=self.fold_ladder or Fold.new()
                        if mesh_id=="sk_alfa_sail_accessladder_upper" then
                            self.fold_ladder.upper,self.fold_ladder.hinge=c,rl
                        else
                            self.fold_ladder.lower=c
                        end
                    else
                        -- The former one-piece mesh is retained only for its old package route.
                        table.insert(self.sail_ladders,{
                            comp=c,base_loc=rl,deployed=false,cur_z_off=195,target_z_off=195,
                        })
                    end
                elseif string.find(mname, "airlockouterhatch", 1, true) or string.find(mname, "airlock_bow", 1, true) or string.find(mname, "airlock_sail", 1, true) then
                    table.insert(self.airlocks, { comp = c, base_loc = rl })
                    -- Ensure outer hatch never physically traps the player when entering/exiting
                    if string.find(mname, "outerhatch", 1, true) then
                        if string.find(mname, "_leaf", 1, true) then
                            self.bow_hatch = {comp=c, base_rot=rr}
                            pcall(function() c:SetCollisionEnabled(3) end)
                        elseif not string.find(mname, "_frame", 1, true) then
                            pcall(function() c:SetCollisionEnabled(0) end)
                        end
                    end
                    if string.find(mname, "sail", 1, true) then
                        table.insert(self.interact_meshes.EXT_SAIL, c)
                    elseif string.find(mname, "outerhatch", 1, true) then
                        table.insert(self.interact_meshes.EXT_BOW, c)
                        table.insert(self.interact_meshes.INT_EXIT1, c)
                    else
                        if string.find(mname, "airlock_bow", 1, true) and string.find(mname, "_leaf", 1, true) then
                            self.bow_inner_hatch = {comp=c, base_rot=rr}
                            pcall(function() c:SetCollisionEnabled(3) end)
                        end
                        table.insert(self.interact_meshes.INT_EXIT1, c)
                    end
                end

                Cover.bind(self.covers, mname:match("%.([%w_]+)$") or mname, c, rl, rr)

                -- Bind station meshes for native 3D CustomDepth highlight when player looks at them!
                if string.find(mname, "helm_console", 1, true) or string.find(mname, "bridgechair", 1, true) or string.find(mname, "pilotchair", 1, true) or string.find(mname, "commandchair", 1, true) then
                    table.insert(self.interact_meshes.INT_HELM, c)
                elseif string.find(mname, "torpedo", 1, true) then
                    table.insert(self.interact_meshes.INT_TORP, c)
                elseif string.find(mname, "sail_accessladder", 1, true) then
                    table.insert(self.interact_meshes.INT_LAD, c)
                elseif string.find(mname, "scanner_table", 1, true) or string.find(mname, "ai_server", 1, true) then
                    table.insert(self.interact_meshes.INT_AI, c)
                elseif string.find(mname, "kuka_arm", 1, true) or string.find(mname, "cargolocker", 1, true) then
                    table.insert(self.interact_meshes.INT_KUKA, c)
                elseif string.find(mname, "reactor_aftconsole", 1, true) or string.find(mname, "reactor_sphere", 1, true) then
                    table.insert(self.interact_meshes.INT_RX, c)
                elseif string.find(mname, "drydock", 1, true) or string.find(mname, "dock_clamparms", 1, true) or string.find(mname, "dock_console", 1, true) then
                    table.insert(self.interact_meshes.INT_DOCK, c)
                    table.insert(self.interact_meshes.EXT_DOCK, c)
                end
            end
        end
    end

    -- Spawn crisp 3D GPU-rendered floating interaction prompts (TextRenderActor) visible in UE5 Shipping builds!
    self:spawn_3d_interact_prompts(sub_actor)

    -- C4: Spawn Comp-6-ONLY Dry Dock flood water surface plane (hidden when dry, rises smoothly when flooding!)
    pcall(function()
        local world = sub_actor:GetWorld()
        local sma_cls = StaticFindObject("/Script/Engine.StaticMeshActor")
        local plane_mesh = StaticFindObject("/Engine/BasicShapes/Plane.Plane")
        local water_mat = StaticFindObject("/Game/Art/Environment/Set/Alterra/Materials/MI_Alterra_Emissive_Fresnel_Blue_01.MI_Alterra_Emissive_Fresnel_Blue_01")
            or StaticFindObject("/Game/Art/Bases/Materials/MI_BaseBuilding_Glass.MI_BaseBuilding_Glass")
        if world and world:IsValid() and sma_cls and sma_cls:IsValid() and plane_mesh and plane_mesh:IsValid() then
            local sloc = self.alfa.pilot.loc
            local syaw = self.alfa.pilot.yaw_deg
            local rad = math.rad(syaw)
            local pos = {
                X = sloc.X + 5280.0 * math.cos(rad),
                Y = sloc.Y + 5280.0 * math.sin(rad),
                Z = sloc.Z - 260.0,
            }
            local wp = world:SpawnActor(sma_cls, pos, { Pitch = 0.0, Yaw = syaw, Roll = 0.0 })
            if wp and wp:IsValid() then
                local smc = wp.StaticMeshComponent
                if smc and smc:IsValid() then
                    smc:SetMobility(2)
                    smc:SetStaticMesh(plane_mesh)
                    if water_mat and water_mat:IsValid() then smc:SetMaterial(0, water_mat) end
                    smc:SetCollisionEnabled(0)
                    smc:SetVisibility(false, true)
                end
                wp:SetActorScale3D({ X = 8.4, Y = 6.2, Z = 1.0 })
                wp:SetActorHiddenInGame(true)
                wp:K2_AttachToActor(sub_actor, FName("None"), 1, 1, 1, false)
                self.comp6_water_plane = wp
            end
        end
    end)

    require("bow_partition").bind(self,sub_actor)
    local display_assets = {}
    for i = 1, n do
        local raw = comps[i]
        local ok, inner = pcall(function() return raw:get() end)
        local comp = (ok and inner) or raw
        if comp and comp:IsValid() then
            ConsoleScreens.note_asset(display_assets,string.lower(safe_name(comp.StaticMesh)))
        end
    end
    display_assets.native_scanner_table=true
    ConsoleScreens.bind(self,sub_actor,display_assets,make_ftext)
    local prior_retirement = self.alfa.on_native_pressure_hull_removed
    if not prior_retirement then
        self.alfa.on_native_pressure_hull_removed = function()
            NativeScanner.cleanup(self)
            ConsoleScreens.cleanup(self)
        end
    end

    for _, station in ipairs(WorldFX.STATIONS) do
        if station.mesh then
            self.interact_meshes[station.id] = {}
            for i = 1, n do
                local raw = comps[i]
                local ok, inner = pcall(function() return raw:get() end)
                local comp = (ok and inner) or raw
                if comp and comp:IsValid() and string.find(string.lower(safe_name(comp.StaticMesh)), station.mesh, 1, true) then
                    table.insert(self.interact_meshes[station.id], comp)
                end
            end
        end
    end
    -- The ceiling interaction accepts only the same native leaf used by traversal.
    if self.covers.sail then
        self.interact_meshes.INT_LAD_TOP = {self.covers.sail.comp}
    end
    self:create_upper_d48_gate(sub_actor)
    if self.fold_ladder then
        self.fold_ladder.mount=self.sail_ladders[1] and self.sail_ladders[1].comp
        self.sail_ladders={}
        self.interact_meshes.INT_LAD={self.fold_ladder.upper,self.fold_ladder.lower}
        Fold.apply(self.fold_ladder,0)
    else
        for _, ladder in ipairs(self.sail_ladders) do
            pcall(function()
                local at=ladder.base_loc
                ladder.comp:K2_SetRelativeLocation({X=at.X,Y=at.Y,Z=at.Z+195},false,{},true)
            end)
        end
    end
    HullNameplates.mount(self,sub_actor,make_ftext)
    HullLivery.bind(self,sub_actor)
    local fold_sections = 0
    if self.fold_ladder then
        if self.fold_ladder.upper and self.fold_ladder.upper:IsValid() then fold_sections=fold_sections+1 end
        if self.fold_ladder.lower and self.fold_ladder.lower:IsValid() then fold_sections=fold_sections+1 end
    end
    local sail_count = #self.sail_ladders + (fold_sections==2 and 1 or 0)
    local total = #self.doors + #self.clamp_arms + #self.umbilicals + #self.torp_doors + #self.kuka_arms
        + #self.sail_ladders + fold_sections + #self.airlocks
    print(string.format("[ALFA-705][FX] Bound %d animated/interactive 3D parts (Doors=%d, Airlocks=%d, SailLadder=%d, FoldSections=%d, Prompts=%d)",
        total, #self.doors, #self.airlocks, sail_count, fold_sections, #self.prompt_actors))
    return total
end

make_ftext = function(str)
    local ktl = StaticFindObject("/Script/Engine.Default__KismetTextLibrary")
    if ktl and ktl:IsValid() then
        local ok, ft = pcall(function() return ktl:Conv_StringToText(tostring(str)) end)
        if ok and ft then return ft end
    end
    if type(FText) == "function" then
        local ok, ft = pcall(function() return FText(tostring(str)) end)
        if ok and ft then return ft end
    end
    return tostring(str)
end

function WorldFX:spawn_3d_interact_prompts(sub_actor)
    local world = nil
    pcall(function() world = sub_actor:GetWorld() end)
    local tr_cls = StaticFindObject("/Script/Engine.TextRenderActor")
    if not (world and world:IsValid() and tr_cls and tr_cls:IsValid()) then return 0 end

    local sloc = self.alfa.pilot.loc
    local syaw = self.alfa.pilot.yaw_deg
    local rad = math.rad(syaw)
    local cy, sy = math.cos(rad), math.sin(rad)

    local prompts = {
        { id = "EXT_BOW",   lx =  350, ly =   0, lz = -340, yaw_off = 180, text = "[F] ENTER BOW AIRLOCK",        size = 32 },
        { id = "EXT_SAIL",  lx = 1815, ly =   0, lz =  652, yaw_off = 180, text = "[F] ENTER",                    size = 11, face_sail_view = true, lift = 10 },
        { id = "INT_LAD_TOP", lx = 1815, ly = 0, lz = 610, yaw_off = 0, text = "[F] EXIT", size = 11, face_sail_view = true, lift = 0 },
        { id = "EXT_DOCK",  lx = 5150, ly =   0, lz = -350, yaw_off = 180, text = "[F] ENTER COMP 6 DRY DOCK",    size = 32 },
        { id = "INT_HELM",  lx =  446, ly =   0, lz =  166, yaw_off =   0, text = HELM_BOARD_PROMPT,                    size = 11 },
        { id = "INT_EXIT1", lx =  380, ly =   0, lz =  -65, yaw_off =   0, text = "[F] EXIT BOW AIRLOCK",         size = 20 },
        { id = "INT_LAD",   lx = 1815, ly =   0, lz =  204, yaw_off =   0, text = "[F] CLIMB UP",                 size = 11, face_sail_view = true, lift = 16 },

        { id = "INT_RX",    lx = 4650, ly =   0, lz =  195, yaw_off = 180, text = "[F] REACTOR PMS / SILENT [X]", size = 20 },
        { id = "INT_DOCK",  lx = 5320, ly =   0, lz =  195, yaw_off = 180, text = "[F] DRY DOCK FLOOD/DRAIN [U]", size = 20 },
    }

    for _, pr in ipairs(prompts) do
        local pos = {
            X = sloc.X + pr.lx * cy - pr.ly * sy,
            Y = sloc.Y + pr.lx * sy + pr.ly * cy,
            Z = sloc.Z + pr.lz,
        }
        local ok_s, ta = pcall(function()
            return world:SpawnActor(tr_cls, pos, { Pitch = 0.0, Yaw = syaw + pr.yaw_off, Roll = 0.0 })
        end)
        if ok_s and ta and ta:IsValid() then
            pcall(function()
                local trc = ta.TextRender
                if trc and trc:IsValid() then
                    trc:SetMobility(2)
                    trc:K2_SetText(make_ftext(pr.text))
                    trc:SetWorldSize(pr.size)
                    trc:SetHorizontalAlignment(1) -- Center
                    trc:SetTextRenderColor({ R = 40, G = 235, B = 255, A = 255 })
                    -- Hidden by default so NO floating cyan text leaks into ocean/AR dome! Shown only on hover!
                    trc:SetVisibility(false, true)
                end
                ta:SetActorHiddenInGame(true)
                ta:K2_AttachToActor(sub_actor, FName("None"), 1, 1, 1, false)
            end)
            table.insert(self.prompt_actors, { id = pr.id, actor = ta, text = pr.text, size = pr.size,
                face_sail_view = pr.face_sail_view,
                sail_anchor = pr.face_sail_view and {X=pr.lx,Y=pr.ly,Z=pr.lz+pr.lift} or nil })
        end
    end
    return #self.prompt_actors
end

local function sail_text_visible(traces, world, pawn, eye, position, right, up, size, text)
    local width = math.max(size*1.6,#text*size*.37)
    local height = size*.55
    local color = {R=0,G=0,B=0,A=0}
    for _,offset in ipairs({{0,0},{-width,-height},{-width,height},{width,-height},{width,height}}) do
        local point = {X=position.X+offset[1]*right.X+offset[2]*up.X,
            Y=position.Y+offset[1]*right.Y+offset[2]*up.Y,
            Z=position.Z+offset[1]*right.Z+offset[2]*up.Z}
        if traces:LineTraceSingle(world,eye,point,0,false,{pawn},0,{},true,color,color,0) ~= false then
            return false
        end
    end
    return true
end

local function steep_sail_pose(traces, world, pawn, eye, anchor, camera, text)
    if not camera or type(camera.Pitch) ~= "number" or type(camera.Yaw) ~= "number" then return end
    local p,y = math.rad(camera.Pitch),math.rad(camera.Yaw)
    local cp,sp,cy,sy = math.cos(p),math.sin(p),math.cos(y),math.sin(y)
    local front = {X=cy*cp,Y=sy*cp,Z=sp}
    local right = {X=-sy,Y=cy,Z=0}
    local up = {X=-sp*cy,Y=-sp*sy,Z=cp}
    local ax,ay,az = anchor.X-eye.X,anchor.Y-eye.Y,anchor.Z-eye.Z
    local anchor_depth = ax*front.X+ay*front.Y+az*front.Z
    if anchor_depth < 31 then return end
    -- Off centre in camera space, with camera yaw resolving the vertical pole.
    for _,depth in ipairs({math.min(anchor_depth-8,anchor_depth*.74,115),math.min(anchor_depth*.52,80)}) do
        if depth >= 24 then
            for _,side in ipairs({1,-1}) do
                local across,rise = side*.22*depth,.15*depth
                local position = {X=eye.X+depth*front.X+across*right.X+rise*up.X,
                    Y=eye.Y+depth*front.Y+across*right.Y+rise*up.Y,
                    Z=eye.Z+depth*front.Z+across*right.Z+rise*up.Z}
                local size = math.max(2.6,math.min(6,depth*.082))
                if sail_text_visible(traces,world,pawn,eye,position,right,up,size,text) then
                    return position,{Pitch=-camera.Pitch,Yaw=camera.Yaw+180,Roll=0},
                        {X=-front.X,Y=-front.Y,Z=-front.Z},size
                end
            end
        end
    end
end

-- Rebuild the label position from its hull-local anchor, even after moving its TextRender root.
function WorldFX:face_sail_prompt(station_id, eye, action, pawn, camera)
    if station_id ~= "EXT_SAIL" and station_id ~= "INT_LAD" and station_id ~= "INT_LAD_TOP" then return end
    for _, prompt in ipairs(self.prompt_actors or {}) do
        if prompt.id == station_id and prompt.face_sail_view then
            local actor = prompt.actor
            local ok, visible = pcall(function()
                if not actor:IsValid() or not eye or not pawn or not pawn:IsValid() then return false end
                local drawing = actor.TextRender
                if not drawing:IsValid() then return false end
                local hull, anchor = self.alfa.sub_actor, prompt.sail_anchor
                local maths = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
                local traces = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
                local world = hull:GetWorld()
                local base = maths:TransformLocation(hull:GetTransform(),anchor)
                local dx, dy, dz = eye.X-base.X, eye.Y-base.Y, eye.Z-base.Z
                local distance = math.sqrt(dx*dx+dy*dy)
                local short = station_id == "EXT_SAIL" and "[F] ENTER"
                    or station_id == "INT_LAD_TOP" and "[F] EXIT" or string.upper(action or "[F] LADDER")
                local steep = station_id == "INT_LAD_TOP" or distance < 65 or math.abs(dz) > distance
                    or (camera and math.abs(camera.Pitch) >= 55)
                local position, rotation, forward, size
                if steep then
                    if short=="[F] CLIMB UP" then short="[F] UP"
                    elseif short=="[F] CLIMB DOWN" then short="[F] DOWN" end
                    position,rotation,forward,size=steep_sail_pose(traces,world,pawn,eye,base,camera,short)
                    if not position then return false end
                else
                    local fx, fy = dx/distance, dy/distance
                    position = {X=base.X+24*fx,Y=base.Y+24*fy,Z=base.Z}
                    local atan = math.atan2 or math.atan
                    rotation = {Pitch=0,Yaw=math.deg(atan(dy,dx)),Roll=0}
                    forward,size = {X=fx,Y=fy,Z=0},11
                    if not sail_text_visible(traces,world,pawn,eye,position,{X=-fy,Y=fx,Z=0},
                        {X=0,Y=0,Z=1},size,short) then return false end
                end
                drawing:K2_SetWorldLocationAndRotation(position,rotation,false,{},true)
                local actual, facing = drawing:K2_GetComponentLocation(),drawing:GetForwardVector()
                if math.abs(actual.X-position.X) > 1 or math.abs(actual.Y-position.Y) > 1
                    or math.abs(actual.Z-position.Z) > 1 or facing.X*forward.X+facing.Y*forward.Y
                    +facing.Z*forward.Z < .98 then return false end
                if size ~= prompt.size then
                    drawing:SetWorldSize(size)
                    prompt.size=size
                end
                if short ~= prompt.text then
                    drawing:K2_SetText(make_ftext(short))
                    prompt.text = short
                end
                return true
            end)
            local show = ok and visible == true
            if prompt.visible ~= show then
                local applied = pcall(function()
                    actor:SetActorHiddenInGame(not show)
                    actor.TextRender:SetVisibility(show, true)
                end)
                if applied then prompt.visible = show end
            end
            return
        end
    end
end

function WorldFX:set_piloting_prompt(piloting)
    self:set_prompt_text("INT_HELM", piloting and "[F] EXIT" or HELM_BOARD_PROMPT)
end

function WorldFX:set_prompt_text(id, new_text)
    for _, pa in ipairs(self.prompt_actors or {}) do
        if pa.id == id and pa.actor and pa.actor:IsValid() then
            pcall(function()
                if pa.actor.TextRender and pa.actor.TextRender:IsValid() then
                    pa.actor.TextRender:K2_SetText(make_ftext(new_text))
                end
            end)
        end
    end
end

function WorldFX:play_fmod_hint(keyword)
    -- Best-effort native Subnautica 2 FMOD audio cue (safe no-op if bank not loaded)
    local played = false
    pcall(function()
        if not self.fmod_events then
            self.fmod_events = {}
            local evs = FindAllOf("FMODEvent")
            if evs then
                for i = 1, #evs do
                    local n = string.lower(safe_name(evs[i]))
                    if n ~= "" then
                        table.insert(self.fmod_events, { obj = evs[i], name = n })
                    end
                end
            end
        end
        local fbs = StaticFindObject("/Script/FMODStudio.Default__FMODBlueprintStatics")
        local pc = FindFirstOf("PlayerController")
        if not (fbs and fbs:IsValid() and pc and pc:IsValid()) then return end
        local world = pc:GetWorld()
        if not (world and world:IsValid()) then return end
        local kw = string.lower(keyword or "ui")
        for _, e in ipairs(self.fmod_events) do
            if string.find(e.name, kw, 1, true) and e.obj:IsValid() then
                fbs:PlayEvent2D(world, e.obj, true)
                played = true
                break
            end
        end
    end)
    return played
end

function WorldFX:spawn_projectile(kind, port, commit)
    local sub = self.alfa.sub_actor
    if not sub or not sub:IsValid() then return false end
    local world = nil
    pcall(function() world = sub:GetWorld() end)
    if not world or not world:IsValid() then return false end

    local mesh_name = (kind == "VLS_DECOY" or kind == "ACOUSTIC_RELAY_BUOY") and "SM_Alfa_AcousticRelayBuoy" or "SM_Alfa_HeavyTorpedo"
    -- Rack meshes contain multiple rounds and are not launch assets.
    mesh_name=mesh_name.."_Projectile"
    local sm_asset = load_cooked_mesh(mesh_name)
    if not sm_asset or not sm_asset:IsValid() then return false,"Flight mesh unavailable: "..mesh_name end
    local sm_actor_cls = StaticFindObject("/Script/Engine.StaticMeshActor")
    if not (sm_actor_cls and sm_actor_cls:IsValid()) then return false end

    local loc = self.alfa.pilot.loc
    local yaw = self.alfa.pilot.yaw_deg
    local rad = math.rad(yaw)
    local fwd_x, fwd_y = -math.cos(rad), -math.sin(rad)

    local spawn_loc, vel, ttl
    if kind == "VLS_DECOY" then
        -- Launch vertically upward from Comp 3 Dorsal Sail VLS bank (local X=21m, Z=+4.8m)
        spawn_loc = {
            X = loc.X + math.cos(rad) * 2100.0,
            Y = loc.Y + math.sin(rad) * 2100.0,
            Z = loc.Z + 480.0,
        }
        vel = { X = fwd_x * 350.0, Y = fwd_y * 350.0, Z = 1400.0 }
        ttl = 7.0
    else
        if port then
            local side = port <= 2 and -300 or 300
            local height = port % 2 == 1 and 130 or -130
            spawn_loc = {X=loc.X+math.cos(rad)*198-math.sin(rad)*side,
                         Y=loc.Y+math.sin(rad)*198+math.cos(rad)*side,Z=loc.Z+height}
        else
            spawn_loc = {X=loc.X+fwd_x*200,Y=loc.Y+fwd_y*200,Z=loc.Z+40}
        end
        if kind == "ACOUSTIC_RELAY_BUOY" then
            vel = { X = fwd_x * 800.0, Y = fwd_y * 800.0, Z = 120.0 }
            ttl = 12.0
        else
            vel = { X = fwd_x * 3500.0, Y = fwd_y * 3500.0, Z = 0.0 }
            ttl = 8.0
        end
    end

    local ok_s, actor = pcall(function()
        return world:SpawnActor(sm_actor_cls, spawn_loc, { Pitch = 0.0, Yaw = yaw, Roll = 0.0 })
    end)
    if not ok_s or not actor or not actor:IsValid() then return false end

    local bound,detail=pcall(function()
        local smc=actor.StaticMeshComponent
        smc:SetMobility(2)
        smc:SetCollisionEnabled(0)
        smc:SetCastShadow(false)
        assert(smc:SetStaticMesh(sm_asset) and smc.StaticMesh:GetAddress()==sm_asset:GetAddress(),"flight mesh readback")
        local n=require("material_binder").apply_flight(smc,sub,mesh_name)
        assert(n>0,"flight material binding failed")
        smc:SetVisibility(true,true)
        assert(smc:IsVisible(),"hidden flight mesh")
        print("[ALFA-FLIGHT] spawned="..mesh_name.." port="..tostring(port).." slots="..n)
    end)
    if not bound or (commit and not commit()) then
        pcall(function() actor:K2_DestroyActor() end)
        return false,bound and "Payload unavailable or insufficient charge" or tostring(detail)
    end
    table.insert(self.projectiles, {
        actor = actor,
        loc = spawn_loc,
        vel = vel,
        ttl = ttl,
        kind=kind, port=port,
        flight=kind~="VLS_DECOY" and kind~="ACOUSTIC_RELAY_BUOY",
        is_buoy = (kind == "ACOUSTIC_RELAY_BUOY"),
    })
    self.spawned_proj_total = self.spawned_proj_total + 1
    pcall(self.play_fmod_hint,self,kind == "VLS_DECOY" and "decoy" or "torpedo")
    return true
end

function WorldFX:toggle_nearest_door(local_x_cm)
    local best = nil
    local best_dist = 999999.0
    for _, d in ipairs(self.doors) do
        local dist = math.abs(d.lx - local_x_cm)
        if dist < best_dist then
            best_dist = dist
            best = d
        end
    end
    if not best or best_dist > 550.0 then return false, "No bulkhead door nearby" end
    if best.is_bh56 and self.alfa.drydock.bulkhead_56_locked then
        return false, "Comp 5/6 Bulkhead LOCKED (Dry Dock Flooded!)"
    end
    best.is_open = not best.is_open
    best.target_angle = best.is_open and 85.0 or 0.0
    self:play_fmod_hint("door")
    return true, best.is_open and "Watertight Bulkhead Door OPENED" or "Watertight Bulkhead Door SEALED"
end

local function get_active_pawn(hull)
    if not hull then return nil,nil end
    return LocalController.pawn(hull)
end

function WorldFX:teleport_pawn_local(pawn, lx_cm, ly_cm, lz_cm)
    if not (pawn and pawn:IsValid()) then return false end
    local sub = self.alfa.sub_actor
    local sloc = self.alfa.pilot.loc
    local syaw = self.alfa.pilot.yaw_deg
    if sub and sub:IsValid() then
        pcall(function()
            local l = sub:K2_GetActorLocation()
            local r = sub:K2_GetActorRotation()
            if l then sloc = { X = l.X, Y = l.Y, Z = l.Z } end
            if r then syaw = r.Yaw or syaw end
        end)
    end
    local rad = math.rad(syaw)
    local wx = sloc.X + lx_cm * math.cos(rad) - ly_cm * math.sin(rad)
    local wy = sloc.Y + lx_cm * math.sin(rad) + ly_cm * math.cos(rad)
    local wz = sloc.Z + lz_cm
    local ok = pcall(function()
        pawn:K2_SetActorLocation({ X = wx, Y = wy, Z = wz }, false, {}, true)
    end)
    return ok
end

-- 11 exact 3D interactable stations (3 exterior hatches + 8 interior stations)
WorldFX.STATIONS = {
    {id="EXT_BOW", outside=true, lx=336, ly=0, lz=-330, max_dist=260, title="Bow Airlock #1", action="[F] Enter airlock"},
    {id="EXT_SAIL", outside=true, lx=1815, ly=0, lz=620, max_dist=230, title="Sail Airlock #2", action="[F] Enter airlock"},
    {id="EXT_DOCK", outside=true, lx=5150, ly=0, lz=-310, max_dist=230, title="Comp 6 Dry Dock", action="[F] Enter open dock"},
    {id="INT_HELM", lx=398, ly=0, lz=105, max_dist=220, rear_anchor={lx=432, lz=138, min_eye_x=449.4}, title="Bridge Command Chair", action="[F] Pilot"},
    {id="INT_HELM_PANEL", lx=269, ly=53, lz=93, max_dist=185, mesh="helm_console", title="Helm Console", action="[F] Pilot"},
    {id="INT_HELM_PANEL_PORT", lx=278, ly=-71, lz=93, max_dist=185, mesh="helm_console", title="Helm Console", action="[F] Pilot"},
    {id="INT_EXIT1", lx=336, ly=0, lz=-250, max_dist=210, title="Bow Airlock #1", action="[F] Exit to ocean"},
    {id="INT_TORP", lx=913, ly=-203, lz=142, max_dist=200, mesh="ammo_terminal", title="Torpedo Control", action="[F] Open payload control"},
    {id="INT_LAD1", lx=788, ly=-152, lz=-145, max_dist=165, mesh="sm_alfa_wallladder.", ladder={approach={X=690,Y=-137,Z=-165}, foot={X=735,Y=-137,Z=-165}, top={X=735,Y=-137,Z=118}, step={X=686,Y=-137,Z=118}}, title="Comp 1 Ladder"},
    {id="INT_LAD3", lx=1618, ly=-205, lz=-145, max_dist=165, mesh="wallladder_comp3", ladder={foot={X=1662,Y=-205,Z=-165}, top={X=1662,Y=-205,Z=118}, step={X=1714,Y=-205,Z=118}}, title="Comp 3 Ladder"},
    {id="INT_LAD4", lx=2430, ly=-205, lz=-145, max_dist=165, mesh="wallladder_04", ladder={foot={X=2462,Y=-205,Z=-165}, top={X=2462,Y=-205,Z=118}, step={X=2514,Y=-205,Z=118}}, title="Comp 4 Ladder"},
    {id="INT_LAD", lx=1815, ly=0, lz=145, max_dist=195, ladder={sail=true,lower_step={X=1745,Y=0,Z=100},foot={X=1815,Y=0,Z=100},top={X=1815,Y=0,Z=455},step={X=1815,Y=0,Z=515}}, title="Sail Access Ladder"},
    {id="INT_LAD_TOP", lx=1815, ly=0, lz=610, max_dist=160, title="Sail Airlock #2", action="[F] Exit to ocean"},
    {id="INT_EXTCAM", lx=741, ly=-224, lz=-159, max_dist=195, mesh="extcam_terminal", title="Exterior Cameras", action="[F] Feed  [F9] Zoom  [N] Night vision"},
    {id="INT_DIAG", lx=739, ly=155, lz=108, max_dist=220, mesh="diag_holotable", title="Hull Diagnostics", action="[F] Cycle power and dry dock status"},
    {id="INT_PAINT", lx=785, ly=-205, lz=145, max_dist=195, mesh="paint_terminal", title="Hull Name", action="[F] Open hull customisation"},
    {id="INT_BRIDGE_P", lx=459, ly=-157, lz=107, max_dist=190, mesh="bridge_subconsole", title="Port Weapons Console", action="[F] Inspect loadout"},
    {id="INT_BRIDGE_S", lx=459, ly=157, lz=107, max_dist=190, mesh="bridge_subconsole", title="Starboard Sonar Console", action="[F] Toggle scanner"},
    {id="INT_NEON", lx=2346, ly=-192, lz=-123, max_dist=190, mesh="ai_serverrack", title="NEON-CAT", action="[F] Run diagnostics"},
    {id="INT_UPGRADE", lx=1715, ly=263, lz=-76, max_dist=195, mesh="upgrade_console8", title="Upgrade Console", action="[F] Inspect installed modules"},
    {id="INT_FAB", lx=2065, ly=-228, lz=-113, max_dist=195, mesh="custom_fabricator", title="Fabricator", action="[F] Open production queue"},
    {id="INT_DNA", lx=2061, ly=231, lz=-115, max_dist=190, mesh="dna_cryobay", title="DNA Cryobank", action="[F] Inspect stored DNA"},
    {id="INT_KUKA", lx=2490, ly=235, lz=-116, max_dist=195, mesh="logistics_masterterm", title="KUKA Logistics", action="[F] Open stock and queue"},
    {id="INT_INTAKE",lx=3886,ly=0,lz=99,max_dist=165,mesh="logistics_chutein",title="Upper Intake",action="[F] Open inventory"},
    {id="INT_RX", lx=4676, ly=-155, lz=116, max_dist=210, mesh="reactor_aftconsole", title="Reactor PMS", action="[F] Toggle silent running"},
    {id="INT_RX_MON", lx=4022, ly=-305, lz=138, max_dist=165, mesh="reactor_radmonitor", title="Reactor Monitor", action="[F] Cycle power and fuel"},
    {id="INT_DOCK_BUILD", lx=5388, ly=19.5, lz=108, max_dist=170, mesh="drydock_buildconsole", title="Dry Dock Build", action="[F] Check vehicle fabrication"},
    {id="INT_DOCK", lx=5388, ly=-19.5, lz=108, max_dist=170, mesh="drydock_buildconsole", title="Dry Dock Control", action="[F] Cycle flood/drain"},
}
for _,station in ipairs(WorldFX.STATIONS) do require("layout").station(station) end

function WorldFX:_set_highlight_station(station_id)
    -- Clear previous CustomDepth highlight cleanly & hide all 3D prompt signs
    for _, c in ipairs(self.highlighted_comps or {}) do
        if c and c:IsValid() then
            pcall(function()
                c:SetRenderCustomDepth(false)
                c:SetCustomDepthStencilValue(0)
            end)
        end
    end
    self.highlighted_comps = {}
    for _, pa in ipairs(self.prompt_actors or {}) do
        if pa.actor and pa.actor:IsValid() then
            local show = (station_id ~= nil and pa.id == station_id and not pa.face_sail_view)
            if pa.face_sail_view then pa.visible = nil end
            pcall(function()
                pa.actor:SetActorHiddenInGame(not show)
                if pa.actor.TextRender and pa.actor.TextRender:IsValid() then
                    pa.actor.TextRender:SetVisibility(show, true)
                end
            end)
        end
    end
    if not station_id then return end
    local list = self.interact_meshes and self.interact_meshes[station_id]
    if station_id=="EXT_BOW" or station_id=="INT_EXIT1" then
        local leaf=station_id=="EXT_BOW" and self.bow_hatch or self.bow_inner_hatch
        list = leaf and {leaf.comp} or nil
    end
    if not list then return end
    for _, c in ipairs(list) do
        if c and c:IsValid() then
            pcall(function()
                c:SetRenderCustomDepth(true)
                c:SetCustomDepthStencilValue(1)
            end)
            table.insert(self.highlighted_comps, c)
        end
    end
end

local CONSOLE_CAMERAS = {
    {X=-180, Y=0, Z=110, yaw=180, pitch=-5},
    {X=1815, Y=0, Z=700, yaw=180, pitch=-10},
    {X=6200, Y=0, Z=95, yaw=0, pitch=-5},
}

function WorldFX:stop_console_camera()
    local capture = self.console_capture
    if not capture then return end
    self.console_capture = nil
    for _, screen in ipairs(capture.screens) do
        pcall(function()
            if screen.component:IsValid() and screen.material:IsValid() then
                screen.component:SetMaterial(screen.slot, screen.material)
            end
        end)
    end
    pcall(function()
        if capture.actor and capture.actor:IsValid() then capture.actor:K2_DestroyActor() end
    end)
end

function WorldFX:disable_console_camera()
    local tactical = self.alfa.tactical
    if tactical then
        tactical.ext_cam_active, tactical.ext_cam_index = false, 1
        tactical:refresh_camera_load()
    end
    self:stop_console_camera()
end

local function console_camera_fov(zoom)
    local base_half_angle = math.rad(85 / 2)
    return math.deg(2 * math.atan(math.tan(base_half_angle) / zoom))
end

function WorldFX:update_console_camera()
    self:stop_console_camera()
    local tactical = self.alfa.tactical
    if not tactical.ext_cam_active then return true end
    local sub = self.alfa.sub_actor
    if not sub or not sub:IsValid() or self.alfa.pilot:sync_from_actor() == false then return false end

    local capture = {screens={}}
    self.console_capture = capture
    local ok, reason = pcall(function()
        local world = sub:GetWorld()
        local krl = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        local cls = StaticFindObject("/Script/Engine.SceneCapture2D")
        local palette = MaterialBinder.discover_sn2_palette()
        assert(palette and palette.slate_mi and palette.slate_mi:IsValid(), "camera screen parent unavailable")
        local rt = krl:CreateRenderTarget2D(world, 640, 480, 3, {R=0,G=0,B=0,A=1}, false, false)
        assert(rt and rt:IsValid(), "render target unavailable")
        local point = CONSOLE_CAMERAS[tactical.ext_cam_index]
        local pilot = self.alfa.pilot
        local yaw = math.rad(pilot.yaw_deg)
        local origin = {
            X=pilot.loc.X+point.X*math.cos(yaw)-point.Y*math.sin(yaw),
            Y=pilot.loc.Y+point.X*math.sin(yaw)+point.Y*math.cos(yaw),
            Z=pilot.loc.Z+point.Z,
        }
        local actor = world:SpawnActor(cls, origin, {Pitch=point.pitch, Yaw=pilot.yaw_deg+point.yaw, Roll=0})
        assert(actor and actor:IsValid(), "capture actor unavailable")
        capture.actor, capture.rt = actor, rt
        local cc = actor.CaptureComponent2D
        cc:SetMobility(2)
        -- BaseColor renders a low-light view from actual scene geometry, without adding exterior lights.
        local low_light = not tactical.ext_cam_mode_selected or tactical.night_vision
        cc.TextureTarget, cc.CaptureSource = rt, low_light and 7 or 2
        cc.FOVAngle = console_camera_fov(tactical.ext_cam_zoom)
        cc.bCaptureEveryFrame, cc.bCaptureOnMovement = true, true
        cc.MaxViewDistanceOverride = 25000
        assert(actor:K2_AttachToActor(sub, make_fname("None"), 1, 1, 1, false), "capture attachment failed")
        for _, component in ipairs(self.interact_meshes.INT_EXTCAM or {}) do
            local slots = component:GetMaterialSlotNames()
            local count = type(slots.GetArrayNum) == "function" and slots:GetArrayNum() or #slots
            for i=1,count do
                local raw = slots[i]
                local resolved, wrapped = pcall(function() return raw:get() end)
                local value = (resolved and wrapped) or raw
                local named, name = pcall(function() return value:ToString() end)
                if string.find(string.lower(tostring(named and name or value)), "comp1l_ui_extcam", 1, true) then
                    local original = component:GetMaterial(i-1)
                    table.insert(capture.screens, {component=component, slot=i-1, material=original})
                    local mid = component:CreateDynamicMaterialInstance(i-1, palette.slate_mi, make_fname("None"))
                    assert(mid and mid:IsValid(), "camera screen material unavailable")
                    mid:SetTextureParameterValue(make_fname("SlateUI"), rt)
                end
            end
        end
        assert(#capture.screens > 0, "camera screen slot unavailable")
        cc:CaptureScene()
    end)
    if not ok then
        self:stop_console_camera()
        return false, tostring(reason)
    end
    return true
end

function WorldFX:cycle_console_camera()
    local tactical = self.alfa.tactical
    local active, name = tactical:cycle_ext_camera()
    local ok, reason = self:update_console_camera()
    if not ok then
        self:disable_console_camera()
        return false, "Exterior camera unavailable: " .. tostring(reason or "hull or feed unavailable")
    end
    local low_light = not tactical.ext_cam_mode_selected or tactical.night_vision
    return true, active and "Exterior camera: " .. name .. (low_light and " [low light]" or "") or "Exterior cameras off"
end

function WorldFX:can_control_active_console_camera()
    local tactical, sub = self.alfa.tactical, self.alfa.sub_actor
    if self.traversal or not tactical.ext_cam_active or safe_name(sub) == "" then return false end
    local checked, allowed = pcall(function()
        local world_name = safe_name(sub:GetWorld())
        if world_name == "" or world_name:find("L_ClientLobby", 1, true) then return false end
        if self.alfa.pilot.active then
            return self.alfa.pilot:owns_pilot_pair()
        end
        local controller,pawn=LocalController.pawn(sub)
        if controller and pawn then
            local station=self:update_hover_interactable(controller,pawn)
            return station and station.id=="INT_EXTCAM"
        end
        return false
    end)
    return checked and allowed == true
end

function WorldFX:apply_active_console_camera_settings(zoom, low_light)
    local ok, reason = pcall(function()
        local capture = self.console_capture
        assert(capture and capture.actor and capture.actor:IsValid(), "capture actor unavailable")
        local component = capture.actor.CaptureComponent2D
        assert(component and component:IsValid(), "capture component unavailable")
        local field_of_view = console_camera_fov(zoom)
        component.FOVAngle = field_of_view
        assert(math.abs(component.FOVAngle - field_of_view) < 0.01, "capture FOV readback mismatch")
        component.CaptureSource = low_light and 7 or 2
        component:CaptureScene()
    end)
    if not ok then
        self:disable_console_camera()
        return false, "Exterior camera unavailable: " .. tostring(reason)
    end
    return true
end

function WorldFX:cycle_console_zoom()
    if not self:can_control_active_console_camera() then return false end
    local tactical = self.alfa.tactical
    local previous_zoom = tactical.ext_cam_zoom
    local zoom = tactical:cycle_cam_zoom()
    local low_light = not tactical.ext_cam_mode_selected or tactical.night_vision
    local ok, reason = self:apply_active_console_camera_settings(zoom, low_light)
    if not ok then
        tactical.ext_cam_zoom = previous_zoom
        return false, reason
    end
    return true, string.format("Exterior camera zoom: %.1fx", zoom)
end

function WorldFX:toggle_console_night_vision()
    if not self:can_control_active_console_camera() then return false end
    local tactical = self.alfa.tactical
    local low_light = tactical.ext_cam_mode_selected and not tactical.night_vision
    local ok, reason = self:apply_active_console_camera_settings(tactical.ext_cam_zoom, low_light)
    if not ok then return false, reason end
    tactical.ext_cam_mode_selected, tactical.night_vision = true, low_light
    return true, "Exterior camera night vision: " .. (low_light and "ON" or "OFF")
end

local function clear_station_hover(self)
    TerminalUI.close(self)
    if not self.hovered_station then return end
    self.hovered_station = nil
    self:_set_highlight_station(nil)
    if self.alfa.hud then self.alfa.hud:clear_hover_prompt() end
end

-- Allow a terminal's bound surface to be hit just before its authored anchor.
-- A wall, deck, or another station is never an interaction surface for this station.
local STATION_SURFACE_ALLOWANCE = 35.0

local function station_anchor_local(station, pawn_z, eye_x)
    local rear = station.rear_anchor
    if rear and eye_x >= rear.min_eye_x then
        return rear.lx, station.ly, rear.lz
    end
    return station.lx, station.ly, Traversal.anchor_z(station, pawn_z)
end

local function station_vertical_aim(station, pawn_z, target_delta_z, aim_z)
    if station.id == "INT_LAD_TOP" then
        return target_delta_z > 0 and aim_z >= 0.20
    end
    if station.ladder and station.ladder.sail and pawn_z > 435 then
        return target_delta_z < 0 and aim_z <= -0.20
    end
    return true
end

local function station_visible(self, station, sub, pawn, eye, target, distance)
    local ok, visible = pcall(function()
        local traces = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        local world = sub:GetWorld()
        if not (traces and traces:IsValid() and world and world:IsValid()) then return false end
        local world_name = safe_name(world)
        if world_name == "" or safe_name(pawn:GetWorld()) ~= world_name then return false end
        local hit = {}
        local clear = {R=0, G=0, B=0, A=0}
        local blocked = traces:LineTraceSingle(world,eye,target,0,false,{pawn},0,hit,true,clear,clear,0)
        if blocked == false then return true end
        if blocked ~= true or type(hit.Distance) ~= "number"
            or hit.Distance < math.max(1.0, distance - STATION_SURFACE_ALLOWANCE)
            or hit.Distance > distance + 1.0 then return false end
        local component = hit.Component
        local component_name = safe_name(component)
        if component_name == "" and component then
            local unwrapped, object = pcall(function() return component:Get() end)
            if unwrapped then component_name = safe_name(object) end
            if component_name == "" then
                unwrapped, object = pcall(function() return component:get() end)
                if unwrapped then component_name = safe_name(object) end
            end
        end
        if component_name == "" then return false end
        for _, bound in ipairs(self.interact_meshes and self.interact_meshes[station.id] or {}) do
            if safe_name(bound) == component_name then return true end
        end
        return false
    end)
    return ok and visible == true
end

local drydock_actions = {
    DRY_EMPTY = "[F] Flood empty dock",
    FLOODING_ENTRY = "Flooding dry dock for entry",
    OPEN_HOMING = "[F] Close dock doors and drain",
    CLOSING_TO_DRY = "Closing dock doors",
    DRAINING_TO_DRY = "Draining dry dock",
    WAITING_FOR_NATIVE_AIR = "Waiting for dry chamber confirmation",
    DOCKED_DRY = "[F] Flood dry dock for departure",
    FLOODING_EXIT = "Flooding dry dock for departure",
    RELEASING = "Dock doors open for departure",
    DRAINING_EMPTY = "Draining empty dock",
}

local function drydock_action(dock)
    local paused=dock.belly_pause_message and dock:belly_pause_message()
    if paused then return paused end
    if dock.empty_drain_status then return dock.empty_drain_status end
    if dock.pending_flood_state then return "[F] Cancel queued flood request" end
    if dock.state == "DRY_EMPTY" and dock.build_active then return "Dry dock is building a vehicle" end
    return drydock_actions[dock.state] or "Dry dock unavailable"
end

-- Warn once per approach to the unguarded D48 opening. The side paths
-- lead to the aft console around the narrowed opening.
local function warn_at_well(self, sub, pawn, x, y, z)
    if x < 4360 or x > 5100 or z < 0 or math.abs(y) > 300 then
        self.well_notice_pawn = nil
        return
    end
    if x < 4560 or x > 4900 or math.abs(y) > 110 or z < 45 or z > 165 then return end
    local dock = self.alfa.drydock
    local hud = self.alfa.hud
    if not dock or dock.bulkhead_56_locked or not hud then return end
    local id = safe_name(pawn)
    if id == "" or self.well_notice_pawn == id then return end
    self.well_notice_pawn = id
    pcall(function()
        hud:notify_drydock_rejected(sub:GetWorld(), pawn,
            "Comp 6 Dry Dock: Open well ahead. Stay on the marked deck.")
    end)
end

function WorldFX:update_hover_interactable(pc, pawn)
    local sub = self.alfa.sub_actor
    if self.traversal or not (sub and sub:IsValid()) then
        clear_station_hover(self)
        HullNameplates.update_view(self)
        return nil
    end

    if self.alfa.pilot and self.alfa.pilot.active then
        TerminalUI.close(self)
        if self.hovered_station then
            self.hovered_station = nil
            self:_set_highlight_station(nil)
        end
        if self.alfa.hud and not HelmPanel.hover(self) then
            self.alfa.hud:set_hover_prompt("ALFA-705 HELM ACTIVE", "Hold [W/S] Drive  [A/D] Turn  [Q/E] Strafe  [Space/C] Depth  [F] Exit", 100.0)
        end
        HullNameplates.update_view(self)
        return nil
    end

    if not (pc and pawn) then pc, pawn = get_active_pawn(self.alfa.sub_actor) end
    if not (pc and pc:IsValid() and pawn and pawn:IsValid()) then
        clear_station_hover(self)
        HullNameplates.update_view(self)
        return nil
    end

    if NativeScanner.screen_open(self) or NativeScanner.owns_native_hover(self,pc) then
        clear_station_hover(self)
        TerminalUI.close(self)
        HullNameplates.update_view(self)
        return nil
    end
    local ok_l, ploc = pcall(function() return pawn:K2_GetActorLocation() end)
    if not (ok_l and ploc) then
        clear_station_hover(self)
        HullNameplates.update_view(self)
        return nil
    end

    -- Compute eye origin from Pawn location (so detached/menu cameras never break proximity!)
    -- and use PlayerCameraManager rotation for look direction when camera is near the pawn
    local eye_loc = { X = ploc.X, Y = ploc.Y, Z = ploc.Z + 65.0 }
    local cam_fwd, eye_offset_sq, camera_rotation
    pcall(function()
        local cm = pc.PlayerCameraManager
        if cm and cm:IsValid() then
            local cl = cm:GetCameraLocation()
            local cr = cm:GetCameraRotation()
            if cl and cr then
                local cdx, cdy, cdz = cl.X - ploc.X, cl.Y - ploc.Y, cl.Z - ploc.Z
                eye_offset_sq = cdx*cdx + cdy*cdy + cdz*cdz
                if eye_offset_sq <= 250000.0 then -- within 5m of pawn (first-person gameplay!)
                    eye_loc = { X = cl.X, Y = cl.Y, Z = cl.Z }
                    local pr = math.rad(cr.Pitch or 0.0)
                    local yr = math.rad(cr.Yaw or 0.0)
                    local cp = math.cos(pr)
                    cam_fwd = { X = math.cos(yr) * cp, Y = math.sin(yr) * cp, Z = math.sin(pr) }
                    camera_rotation = {Pitch=cr.Pitch or 0,Yaw=cr.Yaw or 0}
                end
            end
        end
    end)

    HullNameplates.update_view(self,eye_loc)

    if self.alfa.pilot:sync_from_actor() == false then
        clear_station_hover(self)
        return nil
    end
    local sloc = self.alfa.pilot.loc
    local syaw = self.alfa.pilot.yaw_deg
    local rad_pos = math.rad(syaw)
    local cy, sy = math.cos(rad_pos), math.sin(rad_pos)
    local inside = self.alfa.pilot:is_point_inside_hull(ploc)
    do
        local view_ok, is_pawn_view = pcall(function()
            local pawn_name = safe_name(pawn)
            return pawn_name ~= "" and safe_name(pc:GetViewTarget()) == pawn_name
        end)
        if not cam_fwd or eye_offset_sq > 10000.0 or not view_ok or not is_pawn_view then
            clear_station_hover(self)
            return nil, true
        end
    end

    if inside then
        local dx,dy = ploc.X-sloc.X, ploc.Y-sloc.Y
        local x=dx*cy+dy*sy
        if x<4360 or x>5100 or cam_fwd.X*cy+cam_fwd.Y*sy>.30 then
            warn_at_well(self,sub,pawn,x,dy*cy-dx*sy,ploc.Z-sloc.Z)
        end
    else
        self.well_notice_pawn = nil
    end
    local eye_local_x = (eye_loc.X - sloc.X) * cy + (eye_loc.Y - sloc.Y) * sy
    local best_st, best_score, best_dist = nil, -999.0, 999999.0
    local pawn_z = ploc.Z - sloc.Z
    for _, st in ipairs(WorldFX.STATIONS) do
        if Traversal.on_station_side(self, st, ploc, inside) and Traversal.available(self, st, pawn) then
            local lx, ly, lz = station_anchor_local(st, pawn_z, eye_local_x)
            local wx = sloc.X + lx * cy - ly * sy
            local wy = sloc.Y + lx * sy + ly * cy
            local wz = sloc.Z + lz
            local vx, vy, vz = wx - eye_loc.X, wy - eye_loc.Y, wz - eye_loc.Z
            local dist = math.sqrt(vx * vx + vy * vy + vz * vz)
            if dist <= st.max_dist then
                local dot = 1.0
                if cam_fwd and dist > 1.0 then
                    dot = (vx * cam_fwd.X + vy * cam_fwd.Y + vz * cam_fwd.Z) / dist
                end
                local eligible = dot >= (st.outside and 0.90 or 0.82)
                    and station_vertical_aim(st,pawn_z,vz,cam_fwd.Z)
                if eligible then
                    local score = dot * 1.5 - (dist / st.max_dist)
                    if score > best_score and (station_visible(
                        self, st, sub, pawn, eye_loc, {X=wx,Y=wy,Z=wz}, dist)) then
                        best_score = score
                        best_st = st
                        best_dist = dist
                    end
                end
            end
        end
    end

    if best_st then
        local prev_id = self.hovered_station and self.hovered_station.id or nil
        self.hovered_station = best_st
        if prev_id ~= best_st.id then
            self:_set_highlight_station(best_st.id)
        end
        local action_txt = Traversal.action(self, best_st, ploc.Z - sloc.Z)
        self:face_sail_prompt(best_st.id, eye_loc, action_txt, pawn, camera_rotation)
        if best_st.id == "INT_DOCK" and self.alfa.drydock then
            action_txt = drydock_action(self.alfa.drydock)
            if action_txt ~= self.drydock_prompt_text then
                self.drydock_prompt_text = action_txt
                self:set_prompt_text("INT_DOCK", action_txt)
            end
        end
        if self.alfa.hud and not TerminalUI.hover(self,best_st,pawn) then
            self.alfa.hud:set_hover_prompt(best_st.title, action_txt, best_dist)
        end
    else
        clear_station_hover(self)
    end
    return best_st, inside
end

function WorldFX:cycle_hull_livery()
    if self.alfa.pilot.active then return false end
    local pc,pawn = get_active_pawn(self.alfa.sub_actor)
    if not pawn then return false end
    local station = self:update_hover_interactable(pc,pawn)
    if not station or station.id ~= "INT_PAINT" then return false end
    return HullLivery.cycle(self)
end

local function console_address(object)
    if object and object:IsValid() then
        local address = object:GetAddress()
        if address and address ~= 0 then return address end
    end
end

local function console_monitors_match(capture,rt)
    if not capture or #capture.screens==0 then return false end
    for _,screen in ipairs(capture.screens) do
        local material=screen.component:GetMaterial(screen.slot)
        if not console_address(material) then return false end
        if rt then
            if console_address(material:K2_GetTextureParameterValue(make_fname("SlateUI")))~=rt then return false end
        elseif console_address(material)~=console_address(screen.material) then
            return false
        end
    end
    return true
end

local function console_owns_capture(capture,sub,world)
    if not capture or not console_address(capture.actor) then return end
    local rt=console_address(capture.rt)
    local component=capture.actor.CaptureComponent2D
    if rt and console_address(component)
        and console_address(capture.actor:GetWorld())==world
        and console_address(capture.actor:GetAttachParentActor())==sub
        and console_address(component.TextureTarget)==rt and console_monitors_match(capture,rt) then
        return rt
    end
end

local function prepare_console_receipt(self,pc,pawn,sub)
    local world=console_address(sub:GetWorld())
    local sub_id,pc_id,pawn_id=console_address(sub),console_address(pc),console_address(pawn)
    if not (world and sub_id and pc_id and pawn_id and console_address(pc:GetWorld())==world
        and console_address(pawn:GetWorld())==world and console_address(pc.Pawn)==pawn_id) then return end
    local tactical=self.alfa.tactical
    local capture=self.console_capture
    local previous_rt
    local next_index=1
    if tactical.ext_cam_active==true then
        local index=tactical.ext_cam_index
        if index~=1 and index~=2 and index~=3 then return end
        previous_rt=console_owns_capture(capture,sub_id,world)
        if not previous_rt then return end
        next_index=index+1
    elseif tactical.ext_cam_active~=false or capture~=nil then return end
    return {world=world,hull=sub_id,pc=pc_id,pawn=pawn_id,previous=capture,previous_rt=previous_rt,index=next_index}
end

local function confirm_console_receipt(self,before)
    local tactical=self.alfa.tactical
    local rt
    if before.index==4 then
        if tactical.ext_cam_active~=false or tactical.ext_cam_index~=1 or self.console_capture~=nil
            or not console_monitors_match(before.previous,nil) then return end
    else
        if tactical.ext_cam_active~=true or tactical.ext_cam_index~=before.index then return end
        rt=console_owns_capture(self.console_capture,before.hull,before.world)
        if not rt or rt==before.previous_rt then return end
    end
    return {station="INT_EXTCAM",world=before.world,hull=before.hull,pc=before.pc,pawn=before.pawn,
        rt=rt,index=before.index}
end

function WorldFX:interact_context(want_console_receipt)
    if self.alfa.pilot.active then
        return self.alfa.pilot:request_leave()
    end
    local sub = self.alfa.sub_actor
    if not sub or not sub:IsValid() then
        return false, "Spawn ALFA-705 first (F6)"
    end

    local pc, pawn = get_active_pawn(self.alfa.sub_actor)
    if not (pawn and pawn:IsValid()) then
        return false, "No active player pawn"
    end

    -- Use the same eligibility on key press as for the highlight.
    local st = self:update_hover_interactable(pc, pawn)
    if not st then
        return false, ""
    end

    local id = st.id
    local menu_open,menu_message=TerminalUI.open_or_use(self,st,pawn,pawn:GetWorld(),sub)
    if menu_open~=nil then return menu_open,menu_message end
    if id == "EXT_BOW" or id == "INT_EXIT1" or id == "EXT_SAIL" or id == "INT_LAD_TOP" or id == "EXT_DOCK" or st.ladder then
        return Traversal.start(self, pc, pawn, st)
    elseif id == "INT_HELM" or id == "INT_HELM_PANEL" or id == "INT_HELM_PANEL_PORT" then
        return self.alfa.pilot:toggle_piloting(pawn)
    elseif id == "INT_TORP" then
        local t = self.alfa.weapons:cycle_torpedo_type()
        local wt = self.alfa.weapons:get_telemetry()
        return true, string.format("Comp 2 Torpedo Bay: Selected %s (%d/%d)", tostring(t), wt.selected_count, wt.total_torpedoes)
    elseif id == "INT_EXTCAM" then
        local before
        if want_console_receipt then
            local checked,state=pcall(prepare_console_receipt,self,pc,pawn,sub)
            if checked then before=state end
        end
        local success,notice=self:cycle_console_camera()
        if success and before then
            local checked,receipt=pcall(confirm_console_receipt,self,before)
            if checked then return success,notice,receipt end
        end
        return success,notice
    elseif id == "INT_BRIDGE_P" then
        local ammo = self.alfa.weapons:get_telemetry()
        return true, string.format("Weapons | %s %d/%d",ammo.selected_type,ammo.selected_count,ammo.total_torpedoes)
    elseif id == "INT_BRIDGE_S" then
        local tactical = self.alfa.tactical
        tactical:toggle_scanner(sub)
        return true, tactical:scanner_readout()
    elseif id == "INT_DIAG" then
        local power = self.alfa.pms:get_telemetry()
        local dock = self.alfa.drydock:get_telemetry()
        local next_page = Diagnostics.advance(self.diagnostics_page)
        local readout = Diagnostics.readout(next_page, power, dock)
        self.diagnostics_page = next_page
        return true, readout
    elseif id == "INT_RX_MON" then
        local pms = self.alfa.pms
        local page = ReactorMonitor.next_page(self.reactor_monitor_page)
        local _, detail = ReactorMonitor.readout(page,pms:get_telemetry(),pms.fuel_rod_max)
        self.reactor_monitor_page = page
        return true, detail
    elseif id == "INT_PAINT" then
        return HullNameplates.cycle(self,sub,make_ftext)
    elseif id == "INT_NEON" then
        local detail,notice=self.alfa.tactical:ai_self_check()
        return true,detail,nil,{kind="neon_scanner",message=notice}
    elseif id == "INT_UPGRADE" then
        local slots = self.alfa.tactical.upgrade_slots
        local parts = {}
        for i = 1, 8 do parts[i] = slots[i] or "EMPTY" end
        return true, "Upgrade slots: " .. table.concat(parts, " | ")
    elseif id == "INT_FAB" then
        return true, self.alfa.logistics:queue_line(true)
    elseif id == "INT_DNA" then
        return true,string.format("Cryobank | DNA samples %d",self.alfa.logistics:get_telemetry().dna_samples)
    elseif id == "INT_KUKA" then
        self.kuka_queue_page = not self.kuka_queue_page
        local logistics = self.alfa.logistics
        return true, self.kuka_queue_page and logistics:stock_line() or logistics:queue_line(true)
    elseif id == "INT_RX" then
        local pms = self.alfa.pms
        pms:toggle_silent_running()
        local power=pms:get_telemetry()
        return true,ReactorMonitor.silent_acknowledgement(power),nil,
            {kind="silent_power",message=ReactorMonitor.silent_notice(power)}
    elseif id == "INT_DOCK_BUILD" then
        return self.alfa.drydock:start_vehicle_build()
    elseif id == "INT_DOCK" then
        local dd = self.alfa.drydock
        if dd.pending_flood_state then return dd:cancel_pending_flood() end
        if dd.state == "DRY_EMPTY" then
            local ok_d, err = dd:request_open_for_entry()
            return ok_d,tostring(err or "Dry dock requested")
        elseif dd.state == "OPEN_HOMING" then
            return dd:request_close_empty()
        elseif dd.state == "DOCKED_DRY" then
            local ok_d, err = dd:request_undock()
            return ok_d, ok_d and "Comp 6 Dry Dock: FLOODING FOR EXIT (4s)" or tostring(err)
        end
        return false, "Comp 6 Dry Dock cycling: " .. tostring(dd.state)
    end
    return false, ""
end

local d48_generation_counter = 0
local function gate_record(actor, box)
    local record = { actor=actor, box=box }
    pcall(function()
        record.world = actor:GetWorld()
        record.class = actor:GetClass()
        record.name = safe_name(actor)
    end)
    return record
end

local function gate_left_world(record)
    if not (record.world and record.class and record.name and record.name ~= "") then return false end
    if not record.world:IsValid() then return true end
    local ok, present = pcall(function()
        local statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        local active = {}
        statics:GetAllActorsOfClass(record.world, record.class, active)
        local count = type(active.GetArrayNum)=="function" and active:GetArrayNum() or #active
        for i=1,count do
            local raw=active[i]
            local readable, actor=pcall(function() return raw:get() end)
            if safe_name((readable and actor) or raw)==record.name then return true end
        end
        return false
    end)
    return ok and not present
end

function WorldFX:retire_d48_gates()
    for i = #self.retired_d48_gates, 1, -1 do
        local record = self.retired_d48_gates[i]
        if not (record.actor and record.actor:IsValid()) then
            table.remove(self.retired_d48_gates, i)
        else
            local ok, cleared = pcall(function()
                local box = record.box
                if box and box:IsValid() then
                    if box:GetCollisionEnabled() ~= 0 then box:SetCollisionEnabled(0) end
                    if box:GetCollisionEnabled() ~= 0 then return false end
                end
                record.actor:K2_DestroyActor()
                return true
            end)
            if not record.reported then
                print(string.format("[ALFA-705][D48] retirement %s disable/destroy=%s:%s", tostring(record.name), tostring(ok), tostring(cleared)))
                record.reported = true
            end
            if not record.actor:IsValid() or (ok and cleared and gate_left_world(record)) then
                print("[ALFA-705][D48] retired from the native world: " .. tostring(record.name))
                table.remove(self.retired_d48_gates, i)
            end
        end
    end
    return #self.retired_d48_gates == 0
end
function WorldFX:clear_upper_d48_gate()
    local dock = self.alfa.drydock
    if dock and dock.hull_generation == self.d48_generation and self.d48_generation then
        dock:bind_hull(nil)
    end
    self.upper_d48_leaf = nil
    if self.upper_d48_actor then
        table.insert(self.retired_d48_gates, gate_record(self.upper_d48_actor, self.upper_d48_box))
    end
    self.upper_d48_actor = nil
    self.upper_d48_box = nil
    self.upper_d48_parent = nil
    self.d48_generation = nil
    self.d48_was_locked = false
    return self:retire_d48_gates()
end

function WorldFX:service_d48_lifecycle()
    if self.upper_d48_parent and not self.upper_d48_parent:IsValid() then
        return self:clear_upper_d48_gate()
    end
    return self:retire_d48_gates()
end

function WorldFX:create_upper_d48_gate(sub)
    d48_generation_counter = d48_generation_counter + 1
    self.d48_generation = d48_generation_counter
    for _, door in ipairs(self.doors) do
        if door.is_upper56 then
            self.upper_d48_leaf, self.upper_d48_parent = door, sub
            return true
        end
    end
    local actor, box
    local ok, err = pcall(function()
        local world = sub:GetWorld()
        local cls = StaticFindObject("/Script/Engine.TriggerBox")
        local loc = sub:K2_GetActorLocation()
        local rot = sub:K2_GetActorRotation()
        local yaw = math.rad(rot.Yaw)
        local pos = {X=loc.X+4800.0*math.cos(yaw),Y=loc.Y+4800.0*math.sin(yaw),Z=loc.Z+112.5}
        actor = world:SpawnActor(cls, pos, rot)
        assert(actor and actor:IsValid(), "TriggerBox did not spawn")
        box = actor.RootComponent
        assert(box and box:IsValid(), "root UBoxComponent unavailable")
        box:SetCollisionEnabled(0)
        assert(actor:K2_AttachToActor(sub, make_fname("None"), 1, 1, 1, false), "D48 attachment failed")
        actor:K2_SetActorRelativeLocation({X=4800.0,Y=0.0,Z=112.5},false,{},true)
        local relative = box.RelativeLocation
        assert(math.abs(relative.X-4800.0)<0.5 and math.abs(relative.Y)<0.5
            and math.abs(relative.Z-112.5)<0.5, "D48 blocker is not at intended local center")
        box:SetGenerateOverlapEvents(false)
        box:SetBoxExtent({X=5.0,Y=60.0,Z=107.5},false)
        box:SetCollisionObjectType(1) -- WorldDynamic
        box:SetCollisionResponseToAllChannels(0)
        box:SetCollisionResponseToChannel(2,2) -- Pawn / Block
        box:SetCollisionResponseToChannel(3,2) -- Visibility diagnostic query / Block
        local extent = box:GetScaledBoxExtent()
        assert(math.abs(extent.X-5.0)<0.5 and math.abs(extent.Y-60.0)<0.5
            and math.abs(extent.Z-107.5)<0.5, "D48 blocker is not at intended scale")
    end)
    if not ok then
        if actor then
            table.insert(self.retired_d48_gates, gate_record(actor, box))
            self:retire_d48_gates()
        end
        print("[ALFA-705][D48] Blocker setup failed: " .. tostring(err))
        return false
    end
    self.upper_d48_actor = actor
    self.upper_d48_box = box
    self.upper_d48_parent = sub
    return true
end

local function touches_volume(p, radius, center, extent)
    return math.abs(p.X-center.X)<=extent.X+radius and math.abs(p.Y-center.Y)<=extent.Y+radius
        and math.abs(p.Z-center.Z)<=extent.Z+radius
end

function WorldFX:doorway_is_clear(parent, lower_doors, volume)
    local parent_world = safe_name(parent:GetWorld())
    local math_library = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    if parent_world == "" or not (math_library and math_library:IsValid()) then return false end
    local got_transform, transform = pcall(function() return parent:GetTransform() end)
    if not got_transform or not transform then transform = parent:GetActorTransform() end
    local controllers = LocalController.in_world(parent)
    if not controllers then return false end
    local characters = FindAllOf("SN2PlayerCharacter") or {}
    local checked = {}
    local function test(pawn)
        if not (pawn and pawn:IsValid()) then return true end
        local id = safe_name(pawn)
        local world = safe_name(pawn:GetWorld())
        if id == "" or world == "" then return false end
        if checked[id] or world ~= parent_world then return true end
        checked[id] = true
        local capsule = pawn.CapsuleComponent
        if not (capsule and capsule:IsValid()) then return false end
        local p = math_library:InverseTransformLocation(transform, capsule:K2_GetComponentLocation())
        -- The capsule fits inside a sphere of its actual scaled half height at any orientation.
        local radius = capsule:GetScaledCapsuleHalfHeight()
        if type(radius) ~= "number" or radius <= 0.0 then return false end
        if volume then
            if volume.use_capsule_axis then
                local width=capsule:GetScaledCapsuleRadius()
                if type(width)~="number" or width<=0 then return false end
                local c,e=volume.center,volume.extent
                return math.abs(p.X-c.X)>e.X+width or math.abs(p.Y-c.Y)>e.Y+width
                    or math.abs(p.Z-c.Z)>e.Z+radius
            end
            if touches_volume(p,radius,volume.center,volume.extent) then
                local class=id:match("^[^ ]+")
                local blocker
                if class=="BP_Tadpole_C" or class=="SN2Tadpole" then blocker="tadpole"
                elseif class=="BP_Character_01_C" or class=="SN2PlayerCharacter" then blocker="player" end
                return false,blocker
            end
            return true
        end
        local center = self.upper_d48_leaf and {X=4880,Y=67,Z=112.5} or {X=4800,Y=0,Z=112.5}
        local extent = self.upper_d48_leaf and {X=83,Y=148,Z=107.5} or {X=5,Y=60,Z=107.5}
        if touches_volume(p, radius, center, extent) then return false end
        for _,d in ipairs(lower_doors) do
            local c = d.center_local or d.base_loc
            -- The exported prototype stays inside a 105 cm radius through its hinge rotation.
            if touches_volume(p, radius, {X=c.X,Y=c.Y,Z=c.Z+114}, {X=105,Y=105,Z=128}) then return false end
        end
        return true
    end
    for _,pc in ipairs(controllers) do
        if pc and pc:IsValid() then
            local clear,blocker=test(pc.Pawn)
            if not clear then return false,blocker end
        end
    end
    for _,pawn in ipairs(characters) do
        local clear,blocker=test(pawn)
        if not clear then return false,blocker end
    end
    if volume and volume.check_vehicles then
        for _,vehicle in ipairs(FindAllOf("BP_Tadpole_C") or {}) do
            if vehicle:IsValid() and safe_name(vehicle:GetWorld())==parent_world then
                local p=math_library:InverseTransformLocation(transform,vehicle:K2_GetActorLocation())
                -- Keep a conservative clearance margin around the native Tadpole origin.
                if touches_volume(p,145,volume.center,volume.extent) then return false,"tadpole" end
            end
        end
    end
    return true
end

function WorldFX:update_fold_ladder(dt)
    local ladder=self.fold_ladder
    if not ladder then return end
    local hull=self.alfa.sub_actor
    if not (hull and hull:IsValid()) then return end
    local ok,near,occupied=pcall(function()
        local _,pawn=get_active_pawn(self.alfa.sub_actor)
        local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
        local approach=false
        if pawn and pawn:IsValid() and mathlib and mathlib:IsValid() then
            local at=mathlib:InverseTransformLocation(hull:GetTransform(),pawn:K2_GetActorLocation())
            approach=Fold.approach(at,ladder.near)
        end
        local busy=self.traversal
        local climbing=busy and (busy.station=="INT_LAD" or busy.station=="EXT_SAIL" or busy.station=="INT_LAD_TOP")
        local hatch=self.hatch_waiting_for_clearance
        local holding=climbing or (hatch and hatch.sail)
        if not holding and ladder.progress>0 then
            local clear=self:doorway_is_clear(hull,{},{
                center={X=1786,Y=0,Z=242},extent={X=74,Y=52,Z=202},use_capsule_axis=true,
            })
            holding=not clear
        end
        return approach,holding
    end)
    if not ok then return end
    Fold.apply(ladder,Fold.command(ladder,dt,near,occupied))
end

function WorldFX:bow_close_is_clear()
    local hull=self.alfa.sub_actor
    if not (hull and hull:IsValid()) then return false end
    return self:doorway_is_clear(hull,{},{
        center={X=328,Y=0,Z=-293},extent={X=73,Y=66,Z=116},use_capsule_axis=true,
    })
end

function WorldFX:sail_sweep_is_clear()
    local hull=self.alfa.sub_actor
    if not (hull and hull:IsValid()) then return false end
    return self:doorway_is_clear(hull,{},{
        center={X=1795,Y=0,Z=667},extent={X=99,Y=63,Z=53},
    })
end

function WorldFX:belly_sweep_status()
    local hull=self.alfa.sub_actor
    if not (hull and hull:IsValid()) then return false end
    local volume={center={X=5120,Y=0,Z=-310},extent={X=245,Y=220,Z=175},check_vehicles=true}
    return self:doorway_is_clear(hull,{},volume)
end

function WorldFX:step_belly(open,dt)
    local covers=self.covers
    if not Cover.belly_ready(covers) then return false end
    local clear,blocker=self:belly_sweep_status()
    local ready=Cover.step_belly(covers,open,dt,clear)
    return ready,not ready and blocker or nil
end

function WorldFX:queue_indexed_port(callback)
    return Cover.queue_port(self.covers,callback)
end

function WorldFX:confirm_bulkhead_56(generation, phase)
    local box, actor, parent = self.upper_d48_box, self.upper_d48_actor, self.upper_d48_parent
    if not generation or generation ~= self.d48_generation or #self.retired_d48_gates > 0 then
        return false, "Waiting for active hull or previous gate cleanup", false
    end
    if not Cover.belly_ready(self.covers) then return false, "Dry-dock bottom doors unavailable", false end
    local upper = self.upper_d48_leaf
    if not (parent and parent:IsValid() and (upper or (box and box:IsValid() and actor and actor:IsValid()))) then
        return false, "Bulkhead collider unavailable", false
    end
    local parent_name = safe_name(parent)
    if parent_name == "" or (actor and safe_name(actor:GetAttachParentActor()) ~= parent_name) then
        return false, "D48 gate attachment unavailable", false
    end
    local lower_doors = {}
    local closed = true
    for _,d in ipairs(self.doors) do
        if d.is_bh56 and not d.is_merged_multi and not d.is_upper56 then
            local c = d.comp
            if not (c and c:IsValid()) then return false, "Lower bulkhead component unavailable", false end
            table.insert(lower_doors,d)
            closed = closed and not d.is_open and math.abs(d.cur_angle)<=0.2 and c:GetCollisionEnabled()==3
                and c:GetCollisionResponseToChannel(2)==2
        end
    end
    if #lower_doors ~= 2 then return false, "Lower bulkhead inventory incomplete", false end
    local upper_closed
    if upper then
        upper_closed = upper.comp:IsValid() and not upper.is_open and math.abs(upper.cur_angle) <= 0.2
            and upper.comp:GetCollisionEnabled() == 3 and upper.comp:GetCollisionResponseToChannel(2) == 2
    else
        upper_closed = box:GetCollisionEnabled()==1 and box:GetCollisionResponseToChannel(2)==2
    end
    if phase ~= "wet" or not upper_closed or not closed then
        if not self:doorway_is_clear(parent, lower_doors) then
            return false, "Bulkhead doorway occupied or clearance unavailable", false
        end
    end
    if phase == "prepare" then return true, nil, true end
    if box and box:GetCollisionEnabled() ~= 1 then box:SetCollisionEnabled(1) end
    if (upper and not upper_closed) or (box and (box:GetCollisionEnabled() ~= 1 or box:GetCollisionResponseToChannel(2) ~= 2)) then
        return false, "D48 collision could not be confirmed", false
    end
    for _,d in ipairs(lower_doors) do
        local c = d.comp
        if d.is_open or math.abs(d.cur_angle)>0.2 then return false, "Closing Comp 5/6 bulkhead", true end
        if c:GetCollisionEnabled() ~= 3 then c:SetCollisionEnabled(3) end
        if c:GetCollisionEnabled() ~= 3 or c:GetCollisionResponseToChannel(2) ~= 2 then
            return false, "Lower door collision could not be confirmed", false
        end
    end
    return true, nil, true
end

function WorldFX:update_auto_doors(dt, override_player_local_cm)
    -- Auto-open all watertight doors when player approaches (<240cm), auto-close when leaving (>320cm)
    -- Strictly enforces Comp 5/6 watertight lockdown when Comp 6 Dry Dock is flooded!
    local bh56_locked = self.alfa.drydock and self.alfa.drydock.bulkhead_56_locked
    if not bh56_locked and self.upper_d48_box and self.upper_d48_box:IsValid() then
        if self.upper_d48_box:GetCollisionEnabled() ~= 0 then self.upper_d48_box:SetCollisionEnabled(0) end
    end
    local plx, ply, plz = nil, nil, nil

    if override_player_local_cm then
        plx, ply, plz = override_player_local_cm.X, override_player_local_cm.Y, override_player_local_cm.Z
    else
        pcall(function()
            local _, pawn = get_active_pawn(self.alfa.sub_actor)
            if pawn and pawn:IsValid() then
                local wloc = pawn:K2_GetActorLocation()
                if wloc then
                    local inside, lx_m = self.alfa.pilot:is_point_inside_hull(wloc)
                    if inside then
                        local dx = wloc.X - self.alfa.pilot.loc.X
                        local dy = wloc.Y - self.alfa.pilot.loc.Y
                        local dz = wloc.Z - self.alfa.pilot.loc.Z
                        local rad = math.rad(-self.alfa.pilot.yaw_deg)
                        plx = dx * math.cos(rad) - dy * math.sin(rad)
                        ply = dx * math.sin(rad) + dy * math.cos(rad)
                        plz = dz
                    end
                end
            end
        end)
    end

    -- Exact doorway thresholds (cm) for merged modular door meshes (D08, D16, D16-Lower, D24, D40, D48)
    local DOOR_THRESHOLDS = {
        { X =  800.0, Y =   0.0, Z =  115.0, is_bh56 = false },
        { X = 1600.0, Y =   0.0, Z =  115.0, is_bh56 = false },
        { X = 1600.0, Y =   0.0, Z = -145.0, is_bh56 = false },
        { X = 2400.0, Y =   0.0, Z =  115.0, is_bh56 = false },
        { X = 2400.0, Y =   0.0, Z = -145.0, is_bh56 = false },
        { X = 4000.0, Y = 235.0, Z =  115.0, is_bh56 = false },
        { X = 4800.0, Y =   0.0, Z =  115.0, is_bh56 = true  },
    }

    for _, d in ipairs(self.doors) do
        local prev_open = d.is_open
        local best_dist = math.huge
        if plx then
            if d.is_merged_multi then
                for _, threshold in ipairs(DOOR_THRESHOLDS) do
                    if not threshold.is_bh56 or not bh56_locked then
                        best_dist = math.min(best_dist, math.sqrt(
                            (plx-threshold.X)^2 + (ply-threshold.Y)^2 + (plz-threshold.Z)^2))
                    end
                end
            else
                local c = d.approach or d.center_local or d.base_loc
                local interaction_z = d.approach and d.approach.Z or d.split_leaf and (d.is_upper56 and 115 or c.Z + (d.base_loc.Z < 0 and 65 or 0)) or c.Z+110
                best_dist = math.sqrt((plx-c.X)^2 + (ply-c.Y)^2 + (plz-interaction_z)^2)
            end
        end

        if d.is_bh56 and bh56_locked then
            d.is_open = false
        elseif best_dist <= (d.is_upper56 and plz and plz>0 and 320 or 175) then
            d.is_open = true
        elseif best_dist >= (d.is_upper56 and 345 or 255) then
            d.is_open = false
        end
        if d.is_open ~= prev_open then self:play_fmod_hint("door") end
        -- Park D48 against the aft bulkhead, clear of the starboard turn.
        local limit = d.is_upper56 and 178 or 102
        d.target_angle = d.is_open and limit or 0
        if d.comp and d.comp:IsValid() then
            if d.split_leaf then
                local angle = DoorMotion.step(d.cur_angle,d.target_angle,d.is_upper56 and 245 or 155,dt)
                if angle ~= d.cur_angle then
                    local applied = pcall(function()
                        d.comp:K2_SetRelativeRotation({
                            Pitch=d.base_rot.Pitch, Yaw=d.base_rot.Yaw+angle, Roll=d.base_rot.Roll,
                        }, false, {}, true)
                    end)
                    if applied then d.cur_angle = angle end
                end
            else
                -- Previous Paks have complete frames and leaves baked into the same mesh.
                -- Preserve the authored parked appearance while temporarily clearing passage collision.
                if d.is_open ~= prev_open then
                    pcall(function() d.comp:SetCollisionEnabled(d.is_open and 0 or 3) end)
                end
                d.cur_angle = d.target_angle
            end
        end
    end
end
-- The merged trolley/arm is baked at X3073.6..3322.5 cm and Z-89.9..-22.6 cm.
-- Axial travel preserves the rail engagement. Do not lift or slide it laterally.
local KUKA_PARK_CM = 550.0

-- The shipped gantry is attached through a neutral Scene node. Accept only
-- a short, hull-owned identity chain so the sweep stays in hull centimetres.
local function gantry_in_hull_frame(component,hull)
    local parent=component:GetAttachParent()
    local root=hull.RootComponent:GetAddress()
    for index=1,4 do
        if not parent or not parent:IsValid() then return false end
        if parent:GetAddress()==root then return true end
        if parent:GetOwner():GetAddress()~=hull:GetAddress() then return false end
        local p,r,k=parent.RelativeLocation,parent.RelativeRotation,parent.RelativeScale3D
        if math.abs(p.X)+math.abs(p.Y)+math.abs(p.Z)>.5
            or math.abs(r.Pitch)+math.abs(r.Roll)+math.abs(r.Yaw)>.1
            or math.abs(k.X-1)+math.abs(k.Y-1)+math.abs(k.Z-1)>.001 then return false end
        parent=parent:GetAttachParent()
    end
    return false
end

function WorldFX:update_kuka(dt)
    local hull, logistics, pms = self.alfa.sub_actor, self.alfa.logistics, self.alfa.pms
    if not logistics or not pms or logistics.kuka_motion_supplied~=true or not hull or not hull:IsValid()
        or #self.kuka_arms~=1 then return end
    -- A settled zero-demand channel alone is not proof of an energized ship.
    local power=pms:get_telemetry()
    if power.power_depleted or (power.battery_energy<=0 and power.reactor_output_es<=0) then return end
    local ka=self.kuka_arms[1]
    local comp,base=ka.comp,ka.base_loc
    if not (comp and comp:IsValid() and base) then return end
    pcall(function()
        local mesh=safe_name(comp.StaticMesh):lower()
        if not mesh:match("%.sk_alfa_kuka_arm6axis$") or comp:GetOwner():GetAddress()~=hull:GetAddress()
            or math.abs(base.X)>1 or math.abs(base.Y)>1 or math.abs(base.Z)>1
            or not gantry_in_hull_frame(comp,hull) then return end
        local at=comp.RelativeLocation
        local current=at.X-base.X
        if current< -111 or current>KUKA_PARK_CM+1
            or math.abs(at.Y-base.Y)>0.5 or math.abs(at.Z-base.Z)>0.5 then return end
        logistics.kuka_gantry_x_m=31.4+current/100
        local busy=logistics.kuka_busy_timer>0
        -- This is a visual travel cycle. Logistics inventory and its 8 E/s
        -- working timer settle independently. Finish an already requested trip
        -- to the authored work origin before returning to the aft park.
        if busy and not ka.was_busy then ka.work_trip=true end
        ka.was_busy=busy
        if ka.work_trip and math.abs(current)<0.5 then ka.work_trip=false end
        local phase=self.kuka_phase
        if busy and not ka.work_trip then phase=phase+dt*0.45 end
        local target=KUKA_PARK_CM
        if ka.work_trip then
            target=0
        elseif busy then
            target=math.sin(phase)*110
        end
        local step=math.min(100*dt,5)
        local next_at=current+math.max(-step,math.min(step,target-current))
        if math.abs(next_at-current)<0.05 then
            self.kuka_phase=phase
            return
        end
        -- Check the swept full baked assembly against every local-world player.
        -- The existing occupancy helper uses the scaled capsule's enclosing sphere.
        local low=3073.6+base.X+math.min(current,next_at)-10
        local high=3322.5+base.X+math.max(current,next_at)+10
        local clear=self:doorway_is_clear(hull,{},{
            center={X=(low+high)/2,Y=base.Y,Z=-56.25+base.Z},
            extent={X=(high-low)/2,Y=80.6,Z=43.65},
        })
        if clear~=true then return end
        comp:K2_SetRelativeLocation({X=base.X+next_at,Y=base.Y,Z=base.Z},false,{},true)
        local observed=comp.RelativeLocation
        if math.abs(observed.X-base.X-next_at)<0.5
            and math.abs(observed.Y-base.Y)<0.5 and math.abs(observed.Z-base.Z)<0.5 then
            logistics.kuka_gantry_x_m=31.4+(observed.X-base.X)/100
            self.kuka_phase=phase
        end
    end)
end

function WorldFX:tick(dt, hud_externally_ticked)
    if dt <= 0.0 then return end
    ConsoleScreens.tick(self,dt,make_ftext)
    self:service_d48_lifecycle()
    self:update_fold_ladder(dt)
    Traversal.tick(self, dt)

    -- 1. Automatic proximity watertight doors + Comp 5/6 flood lockdown
    self:update_auto_doors(dt, nil)

    -- 1b. Live camera-aim hover prompt (native SN2 HUD) + 3D CustomDepth object highlight!
    self:update_hover_interactable()
    if not hud_externally_ticked and self.alfa.hud and not (self.alfa.pilot and self.alfa.pilot.active) then
        self.alfa.hud:tick(dt)
    end

    -- 2. Animate Comp 6 Dry Dock Clamp Arms & Umbilical based on water_level / docked state
    local dd = self.alfa.drydock
    if dd then
        -- Keep the top of the clamp below the widened gallery even at full lift.
        -- Authored top -21.1 cm, underside +5.1 cm, remaining gap 11.2 cm.
        local clamp_z = (dd.belly_doors_open and 15.0) or (dd.state == "DOCKED_DRY" and -25.0) or 0.0
        for _, ca in ipairs(self.clamp_arms) do
            if ca.comp and ca.comp:IsValid() then
                pcall(function()
                    ca.comp:K2_SetRelativeLocation({
                        X = ca.base_loc.X, Y = ca.base_loc.Y, Z = ca.base_loc.Z + clamp_z
                    }, false, {}, true)
                end)
            end
        end
        local umb_z = (dd.state == "DOCKED_DRY") and -45.0 or 0.0
        for _, um in ipairs(self.umbilicals) do
            if um.comp and um.comp:IsValid() then
                pcall(function()
                    um.comp:K2_SetRelativeLocation({
                        X = um.base_loc.X, Y = um.base_loc.Y, Z = um.base_loc.Z + um_z_safe(umb_z)
                    }, false, {}, true)
                end)
            end
        end
        -- C4: Update Comp-6-ONLY flood water surface height & visibility!
        if self.comp6_water_plane and self.comp6_water_plane:IsValid() then
            local wl = dd.water_level or 0.0
            local show_w = (wl > 0.02)
            pcall(function()
                self.comp6_water_plane:SetActorHiddenInGame(not show_w)
                if self.comp6_water_plane.StaticMeshComponent and self.comp6_water_plane.StaticMeshComponent:IsValid() then
                    self.comp6_water_plane.StaticMeshComponent:SetVisibility(show_w, true)
                end
                if show_w then
                    local sloc = self.alfa.pilot.loc
                    local syaw = self.alfa.pilot.yaw_deg
                    local rad = math.rad(syaw)
                    local wz = sloc.Z - 260.0 + wl * 390.0 -- rises from -2.6m keel to +1.3m upper deck!
                    self.comp6_water_plane:K2_SetActorLocation({
                        X = sloc.X + 5280.0 * math.cos(rad),
                        Y = sloc.Y + 5280.0 * math.sin(rad),
                        Z = wz,
                    }, false, {}, true)
                end
            end)
        end
    end

    Cover.tick_port(self.covers,dt,function(_,at)
        local hull=self.alfa.sub_actor
        if not (hull and hull:IsValid()) then return false end
        return self:doorway_is_clear(hull,{},{
            center={X=235,Y=at.Y*0.88,Z=at.Z},extent={X=107,Y=104,Z=68},check_vehicles=true,
        })
    end)

    -- 4. Park the trolley off the central working aisle when idle.
    self:update_kuka(dt)

    -- 4b. Smoothly animate Comp 3 Retractable Sail Access Ladder (stowed +195cm <-> deployed 0cm)
    for _, sl in ipairs(self.sail_ladders) do
        if math.abs(sl.cur_z_off - sl.target_z_off) > 0.5 then
            sl.cur_z_off = sl.cur_z_off + (sl.target_z_off - sl.cur_z_off) * math.min(1.0, dt * 5.0)
            if sl.comp and sl.comp:IsValid() then
                pcall(function()
                    sl.comp:K2_SetRelativeLocation({
                        X = sl.base_loc.X, Y = sl.base_loc.Y, Z = sl.base_loc.Z + sl.cur_z_off
                    }, false, {}, true)
                end)
            end
        end
    end

    require("impact_effects").tick(self,dt)
    -- 5. Advance active 3D Torpedo & VLS Decoy projectiles
    for i = #self.projectiles, 1, -1 do
        local p = self.projectiles[i]
        p.ttl = p.ttl - dt
        if p.ttl <= 0.0 or not p.actor or not p.actor:IsValid() then
            if p.actor and p.actor:IsValid() then
                pcall(function() p.actor:K2_DestroyActor() end)
            end
            table.remove(self.projectiles, i)
        else
            if p.is_buoy and p.ttl < 9.5 then
                -- Acoustic Relay Buoy decelerates and hovers on station!
                p.vel.X = p.vel.X * 0.90
                p.vel.Y = p.vel.Y * 0.90
                p.vel.Z = p.vel.Z * 0.90
            end
            local next_pos={X=p.loc.X+p.vel.X*dt,Y=p.loc.Y+p.vel.Y*dt,Z=p.loc.Z+p.vel.Z*dt}
            local ok,stopped=pcall(function()
                if p.flight then
                    local trace=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
                    local hit,color={},{R=0,G=0,B=0,A=0}
                    local blocked=trace:LineTraceSingle(p.actor:GetWorld(),p.loc,next_pos,0,false,{p.actor,self.alfa.sub_actor},0,hit,true,color,color,0)
                    assert(type(blocked)=="boolean","flight trace unavailable")
                    if blocked then
                        print("[ALFA-FLIGHT] contact "..p.kind.." port="..tostring(p.port).." age="..tostring(8-p.ttl))
                        local resolved,result=pcall(require("impact_effects").contact,self,p,hit)
                        if not resolved then print("[ALFA-IMPACT] error "..tostring(result)) end
                        self.alfa.hud:notify(resolved and result and "鱼雷命中生物" or "鱼雷命中障碍物",1.5)
                        return true
                    end
                end
                p.actor:K2_SetActorLocation(next_pos,false,{},true)
                p.loc=next_pos
                return false
            end)
            if not ok or stopped then
                if not ok then print("[ALFA-FLIGHT] retired: "..tostring(stopped)) end
                pcall(function() p.actor:K2_DestroyActor() end)
                table.remove(self.projectiles,i)
            end
        end
    end
end

function um_z_safe(v) return v or 0.0 end

return WorldFX











