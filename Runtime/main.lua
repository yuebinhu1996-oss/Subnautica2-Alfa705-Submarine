local QA = require("qa_mode")
local QA_ENABLED = false
-- ALFA-705 (Project 705) Main UE4SS Controller for Subnautica 2 (CL-141370 / UE 5.7.4)
-- Integrates PMS Power, 6-DOF Vector Propulsion, Comp 6 Dry Dock, and Comp 2/3 Tactical Systems.
--
-- Keybinds (Active when piloting / testing):
--   F6 -> Spawn / Locate BP_Alfa705_Submarine_C in front of player (once Pak is cooked & mounted)
--   F7 -> Print full ALFA-705 telemetry (PMS, Propulsion, DryDock, Weapons) to UE4SS console
--   X  -> Toggle Silent Running at the ready helm (Reactor 0 E/s -> Pure 12,000 E Keel Battery Drive)
--   Z  -> Toggle Depth-Hold / Dynamic Ocean-Current Hover Anchor
--   K  -> Toggle Conformal Hull Energy Shield (95 E/s)
--   G  -> Fire Active Phased-Array Terrain Sonar Pulse (35 E)
--   J  -> Launch Sail VLS Decoy (15 E)
--   Y  -> Cycle Comp 2 Torpedo Warhead / Acoustic Relay Buoy

local LocalController = require("local_controller")
local PMS            = require("pms_power")
local Propulsion     = require("propulsion_6dof")
local NativeDock     = require("native_dock_audit")
local DryDock        = require("drydock_ctrl")
local Weapons        = require("weapons_tactical")
local Logistics      = require("logistics_kuka")
local TacticalOps    = require("scanner_ai_cameras")
local NativeScanner  = require("native_scanner")
local ActiveSonar    = require("sonar_active")
local ReactorMonitor = require("reactor_monitor")
local MaterialBinder = require("material_binder")
local InteriorEnv    = require("interior_env")
local PilotBridge    = require("pilot_bridge")
local SubmarineMarker = require("submarine_marker")
local HudOverlay     = require("hud_overlay")
local CentralDetachHint = require("helm_central_detach_hint")
local WorldFX        = require("world_fx_anim")
local TerminalUI     = require("terminal_ui")
local HelmPanel      = require("helm_panel_ui")
local NativeClick    = require("helm_native_click")
local GameplayInput  = require("gameplay_input")
local RearPIP = require("rear_pip")
local BuilderMoveRace = require("helm_builder_move_race")
local ARLiveCapture  = require("ar_live_capture")
local PlayerWalkTest = require("player_walk_test")
local SelfTest       = require("selftest_suite")
local TourShots      = require("tour_shots")
local TourSession    = require("tour_session")
local ok_ueh, UEHelpers = pcall(require, "UEHelpers")

local WALKABLE_KEYWORDS = {
    "basehull", "torpedotubes", "walkway", "catwalk", "drydock", "wetwell",
    "ladder", "liftplatform", "liftmovingdeck", "airlock", "inspectglass", "wallpanel", "soffit",
    "watertight_door", "boarding", "pumpgrate", "helm_console", "subconsole",
    "scanner_table", "ai_server", "cryobay", "fabricator", "upgrade_console",
    "reactor_sphere", "reactor_frustum", "reactor_aftconsole", "cargolocker",
    "commandchair", "diag_holotable", "revolver_rack", "ai_serverrack", "extcam_terminal",
    "paint_terminal", "ammo_terminal", "largescanner_table"
}

local ALFA = {
    pms        = PMS.new(),
    propulsion = nil,
    drydock    = nil,
    weapons    = nil,
    logistics  = nil,
    tactical   = nil,
    pilot      = nil,
    sub_actor  = nil,
    piloting   = false,
    bp_package = "/Game/Mods/AlfaSubMod/Blueprints/BP_Alfa705_Submarine",
    bp_asset   = "BP_Alfa705_Submarine_C",
    bp_path    = "/Game/Mods/AlfaSubMod/Blueprints/BP_Alfa705_Submarine.BP_Alfa705_Submarine_C",
}

ALFA.propulsion = Propulsion.new(ALFA.pms)
ALFA.drydock    = DryDock.new(ALFA.pms)
ALFA.weapons    = Weapons.new(ALFA.pms)
ALFA.logistics  = Logistics.new(ALFA.pms)
ALFA.tactical   = TacticalOps.new(ALFA.pms, ALFA.weapons)
ALFA.pilot      = PilotBridge.new(ALFA)
ALFA.hud        = HudOverlay.new(ALFA)
ALFA.fx         = WorldFX.new(ALFA)
ALFA.drydock:set_flood_gate_check(function(generation, phase)
    return ALFA.fx:confirm_bulkhead_56(generation, phase)
end)
ALFA.drydock:set_belly_motion(function(open,dt)
    if ALFA.fx then return ALFA.fx:step_belly(open,dt) end
end,function()
    if ALFA.fx then return ALFA.fx:belly_sweep_status() end
end,function(message)
    local pawn,world=GameplayInput.local_player(FindAllOf,false)
    local hull=ALFA.sub_actor
    if pawn and world and GameplayInput.hull_in_world(hull,world) then
        ALFA.hud:notify_drydock_rejected(world,pawn,"Comp 6 Dry Dock: "..message)
    end
end)
ALFA.drydock:set_empty_drain_guard(function()
    local maths = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    return NativeDock.allow_empty_drain(ALFA.sub_actor, maths, FindAllOf)
end)
ALFA.drydock:set_native_air_check(function(dry)
    if not dry and not InteriorEnv.force_c6_wet(ALFA) then return false end
    return InteriorEnv.confirm_c6_medium(ALFA, dry and 1 or 2)
end)

local function log_info(msg)
    print("[ALFA-705] " .. tostring(msg))
end

local function print_telemetry()
    local p = ALFA.pms:get_telemetry()
    local m = ALFA.propulsion:get_telemetry()
    local d = ALFA.drydock:get_telemetry()
    local w = ALFA.weapons:get_telemetry()
    log_info("================ ALFA-705 TELEMETRY ================")
    log_info(string.format("PMS     | Silent=%s | Reactor=%.1f/%.1f E/s | Load=%.1f E/s | Batt=%.0f/%.0f E (%.1f%%, net=%+.1f E/s) | Fuel=%.0f E",
        tostring(p.silent_running), p.reactor_output_es, p.reactor_cap_es, p.total_load_es,
        p.battery_energy, p.battery_max, p.battery_soc_pct, p.battery_net_es, p.fuel_total_e))
    log_info(string.format("PROP    | Gear=%d(%s) | Supercav=%s(%.1fs) | DepthHold=%s | CurrentAnchor=%s | Vel=(%.0f,%.0f,%.0f) cm/s",
        m.gear, m.gear_name, tostring(m.supercav_active), m.supercav_timer,
        tostring(m.depth_hold), tostring(m.current_anchor), m.vel_cms.X, m.vel_cms.Y, m.vel_cms.Z))
    log_info(string.format("DRYDOCK | State=%s | Water=%.0f%% | DoorsOpen=%s | Crossover=%s | BH56Lock=%s | Mod=%s / Rack=%s",
        d.state, d.water_level * 100.0, tostring(d.belly_doors_open), tostring(d.crossover_deployed),
        tostring(d.bulkhead_56_locked), tostring(d.docked_module), tostring(d.spare_rack_module)))
    log_info(string.format("TACTICAL| Torp=%s(%d, total=%d) | VLS=%d/%d | Shield=%s | Buoys=%d",
        w.selected_type, w.selected_count, w.total_torpedoes, w.vls_loaded, w.vls_capacity,
        tostring(w.shield_active), w.deployed_buoy_count))
    log_info("====================================================")
end

local function new_submarine_marker()
    return SubmarineMarker.new(function()
        ALFA.hud:notify("ALFA-705 spawned. Follow the cyan compass marker.", 4.0)
    end)
end
ALFA.submarine_marker = new_submarine_marker()
local function current_player_world(include_controller)
    local controller,world=LocalController.current()
    if world then
        if include_controller then return world,controller end
        return world
    end
end

local SpawnTransaction = require("hull_spawn").new(ALFA,{
    interior=InteriorEnv, ar=ARLiveCapture, materials=MaterialBinder, fx=WorldFX,
    pilot=PilotBridge, walkable=WALKABLE_KEYWORDS, log=log_info,
    current_world=current_player_world,
    on_world_changed=function()
        ALFA.submarine_marker = new_submarine_marker()
        ALFA.hud.spawn_notice, ALFA.hud.drydock_notice = nil, nil
        ALFA.tactical:stop_scanner()
        ALFA.drydock:bind_hull(nil)
    end,
    on_commit=function(actor) return ALFA.submarine_marker:tick(0.5,actor) end,
})

local function spawn_or_locate_alfa()
    if type(StaticFindObject) ~= "function" then
        log_info("UE4SS runtime not detected (standalone test mode).")
        return
    end
    local cls = StaticFindObject(ALFA.bp_path)
    if not cls or not cls:IsValid() then
        log_info("Loading BP_Alfa705_Submarine_C via AssetRegistryHelpers (UE 5.7 IoStore)...")
        local ok_ar, loaded = pcall(function()
            local arh = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
            if arh and arh:IsValid() and ok_ueh and UEHelpers then
                local asset_data = {
                    ["PackageName"] = UEHelpers.FindOrAddFName(ALFA.bp_package),
                    ["AssetName"]   = UEHelpers.FindOrAddFName(ALFA.bp_asset),
                }
                return arh:GetAsset(asset_data)
            end
            return nil
        end)
        if ok_ar and loaded and loaded:IsValid() then
            cls = loaded
        else
            log_info("AssetRegistryHelpers result: ok=" .. tostring(ok_ar) .. " err=" .. tostring(loaded))
        end
    end
    if not cls or not cls:IsValid() then
        log_info("BP class not loaded yet: " .. ALFA.bp_path .. " (Check Subnautica2.log for AlfaSubMod_SN2_P mount!)")
        return
    end
    local pawn, world = GameplayInput.local_player(FindAllOf, true)
    if not pawn then
        log_info("No local player Pawn in the active world for F6.")
        return
    end
    TourSession.cancel(ALFA, "Tour ended before submarine replacement.")
    local loc = pawn:K2_GetActorLocation()
    local fwd = { X = 1.0, Y = 0.0, Z = 0.0 }
    local ok_f, fv = pcall(function() return pawn:GetActorForwardVector() end)
    if ok_f and fv then
        fwd = { X = fv.X, Y = fv.Y, Z = 0.0 }
        local len = math.sqrt(fwd.X * fwd.X + fwd.Y * fwd.Y)
        if len > 0.001 then
            fwd.X = fwd.X / len
            fwd.Y = fwd.Y / len
        end
    end

    -- Spawn 22m directly in front of player's look direction (or center of L_ClientLobby canyon if in menu)
    local spawn_loc = {
        X = loc.X + fwd.X * 2200.0,
        Y = loc.Y + fwd.Y * 2200.0,
        Z = loc.Z + 200.0,
    }
    local yaw_deg = math.deg(math.atan(fwd.Y, fwd.X)) + 90.0
    local ok_wname, wname = pcall(function() return world:GetFullName() end)
    local lobby = ok_wname and wname and string.find(tostring(wname), "L_ClientLobby", 1, true)
    if lobby then
        -- Place 60m ALFA-705 right in the middle of the underwater canyon framed by the Subnautica 2 camera!
        spawn_loc = { X = 1800.0, Y = 1200.0, Z = -1850.0 }
        yaw_deg = 125.0
    end
    local spawn_rot = { Pitch = 0.0, Yaw = yaw_deg, Roll = 0.0 }
    local ok, committed, reason = pcall(SpawnTransaction.spawn, SpawnTransaction,
        world, cls, pawn, spawn_loc, spawn_rot, lobby)
    if not ok or not committed then log_info("[F6] "..tostring(ok and reason or committed)) end
end

-- Schedule on the game thread and integrate the elapsed native game time.
local function start_sim_loop()
    if type(LoopInGameThreadWithDelay) ~= "function" then return end
    local nominal_dt, max_dt = 0.05, 0.125
    local previous_world, previous_hull, previous_time
    local function reset_sim_clock()
        previous_world, previous_hull, previous_time = nil, nil, nil
        NativeClick.reset(ALFA)
        GameplayInput.reset_helm_pulse(ALFA.pilot)
        if ALFA.pilot.active then ALFA.pilot:suspend_helm_input() end
    end
    local function elapsed_game_seconds(world,hull)
        local ok,world_address,hull_address,now=pcall(function()
            local clock=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
            return world:GetAddress(),hull:GetAddress(),clock:GetGameTimeInSeconds(world)
        end)
        if not ok or not world_address or not hull_address or type(now)~="number"
            or now~=now or now<0 or now==math.huge then
            reset_sim_clock()
            return 0.0
        end
        local elapsed=0.0
        if previous_world==world_address and previous_hull==hull_address and previous_time then
            elapsed=now-previous_time
        end
        previous_world,previous_hull,previous_time=world_address,hull_address,now
        -- Discard excess after a hitch instead of moving collision and doors several times in one engine frame.
        return math.min(max_dt,math.max(0.0,elapsed))
    end
    local quit_check = 0
    local exit_pending = false
    local trace_sequence = 0
    local frame_sampling=EngineTickAvailable and type(LoopInGameThreadAfterFrames)=="function"
    if frame_sampling then
        LoopInGameThreadAfterFrames(1,function()
            local pilot=ALFA.pilot
            if not pilot.active or exit_pending or SpawnTransaction.pending or ALFA._tour_running then
                NativeClick.reset(ALFA)
                GameplayInput.reset_helm_pulse(pilot)
                return
            end
            local click_ok=pcall(NativeClick.sample,ALFA)
            if not click_ok then NativeClick.reset(ALFA) end
            local ok,held=pcall(function()
                return GameplayInput.sample_helm_pulse(pilot,ALFA.sub_actor,pilot.controller:GetWorld())
            end)
            if not ok or not held then
                GameplayInput.reset_helm_pulse(pilot)
                pilot:suspend_helm_input()
            end
        end)
    end
    LoopInGameThreadWithDelay(50, function()
        local trace_tick = QA_ENABLED
            and (ALFA.sub_actor ~= nil or ALFA.pressure_owner ~= nil or SpawnTransaction.pending ~= nil)
        local trace
        if trace_tick then
            trace_sequence = trace_sequence + 1
            trace = "[ALFA-EXIT-TRACE] main seq=" .. trace_sequence
            print(trace .. " ENTER hull_ref=" .. tostring(ALFA.sub_actor ~= nil)
                .. " pressure_token=" .. tostring(ALFA.pressure_owner ~= nil)
                .. " staged_spawn=" .. tostring(SpawnTransaction.pending ~= nil))
        end
        local ok_loop, err_loop = pcall(function()
            if QA_ENABLED then quit_check = quit_check + 1 end
            if QA_ENABLED and quit_check >= 20 then
                quit_check = 0
                local fq = io.open(require("qa_mode").directory().."QUIT_GAME.flag", "r")
                if fq then
                    fq:close()
                    os.remove(require("qa_mode").directory().."QUIT_GAME.flag")
                    if exit_pending then return end
                    exit_pending = true
                    reset_sim_clock()
                    local attempts = 0
                    local function retire_and_exit()
                        TourSession.cancel(ALFA, "Tour ended before exit.")
                        attempts = attempts + 1
                        if not ALFA.submarine_marker:clear() and attempts < 10 then
                            ExecuteWithDelay(100, function() ExecuteInGameThread(retire_and_exit) end)
                            return
                        end
                        ALFA.pilot:prepare_exit(function()
                            local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
                            local pc = FindFirstOf("PlayerController")
                            if not (ksl and ksl:IsValid() and pc and pc:IsValid()) then return false end
                            local world = pc:GetWorld()
                            if not (world and world:IsValid()) then return false end
                            ksl:ExecuteConsoleCommand(world, "Exit", pc)
                            log_info("Graceful UE5 Exit requested via QUIT_GAME.flag!")
                            ExecuteWithDelay(1000, function()
                                ExecuteInGameThread(function()
                                    ALFA.pilot.exiting = false
                                    exit_pending = false
                                end)
                            end)
                            return true
                        end, function(ms, callback)
                            ExecuteWithDelay(ms, function() ExecuteInGameThread(callback) end)
                        end, function()
                            exit_pending = false
                            log_info("[EXIT] Exit deferred. Simulation remains available.")
                        end)
                    end
                    ExecuteInGameThread(retire_and_exit)
                    return
                end
                local fw = io.open(require("qa_mode").directory().."RUN_WALK22.flag", "r")
                if fw then
                    fw:close()
                    os.remove(require("qa_mode").directory().."RUN_WALK22.flag")
                    ExecuteInGameThread(function()
                        if not (ALFA.sub_actor and ALFA.sub_actor:IsValid()) then spawn_or_locate_alfa() end
                        local ok_w, err_w = pcall(function() PlayerWalkTest.run_all_22(ALFA) end)
                        if not ok_w then log_info("[WALK22] ERROR: " .. tostring(err_w)) end
                    end)
                end
                local fp = io.open(require("qa_mode").directory().."RUN_PLAYTEST.flag", "r")
                if fp then
                    fp:close()
                    os.remove(require("qa_mode").directory().."RUN_PLAYTEST.flag")
                    ExecuteInGameThread(function()
                        local ok_pt, pt_mod = pcall(require, "playtest_live")
                        if ok_pt and pt_mod and type(pt_mod.run) == "function" then
                            local ok_r, err_r = pcall(function() pt_mod.run(ALFA, spawn_or_locate_alfa) end)
                            if not ok_r then log_info("[PLAYTEST] ERROR: " .. tostring(err_r)) end
                        else
                            log_info("[PLAYTEST] Failed to load playtest_live: " .. tostring(pt_mod))
                        end
                    end)
                end
                local f100 = io.open(require("qa_mode").directory().."RUN_100SHOTS.flag", "r")
                if f100 then
                    f100:close()
                    os.remove(require("qa_mode").directory().."RUN_100SHOTS.flag")
                    ExecuteInGameThread(function()
                        local ok_t, t100 = pcall(require, "tour_100shots")
                        if ok_t and t100 and type(t100.run) == "function" then
                            local ok_r, accepted, reason = pcall(t100.run, ALFA, spawn_or_locate_alfa)
                            if not ok_r or not accepted then
                                log_info("[TOUR100] " .. tostring(ok_r and reason or accepted))
                            end
                        else
                            log_info("[TOUR100] Failed to load tour_100shots: " .. tostring(t100))
                        end
                    end)
                end
            end

            local ok_gt, err_gt = xpcall(function()
                if exit_pending then
                    local world,pc=current_player_world(true)
                    CentralDetachHint.tick(ALFA,world,pc,false)
                    RearPIP.stop(ALFA,world,true)
                    reset_sim_clock()
                    return
                end
                local world,pc
                if SpawnTransaction.world_key or ALFA.sub_actor then world,pc=current_player_world(true) end
                GameplayInput.refresh_helm_keys(FindAllOf,ALFA.pilot,ALFA.sub_actor,world)
                if SpawnTransaction.world_key and not SpawnTransaction:sync_world(world) then
                    if ALFA.pilot.active then ALFA.pilot:validate_pilot() end
                    CentralDetachHint.tick(ALFA,world,pc,false)
                    RearPIP.stop(ALFA,world,false)
                    reset_sim_clock()
                    ALFA.hud:tick(nominal_dt)
                    return
                end
                TourSession.service(ALFA)
                SpawnTransaction:service()
                if trace_tick then print(trace .. " phase=marker") end
                ALFA.submarine_marker:tick(nominal_dt, ALFA.sub_actor)
                if trace_tick then print(trace .. " phase=pilot") end
                ALFA.pilot:validate_pilot()
                if ALFA._tour_running then
                    CentralDetachHint.tick(ALFA,world,pc,false)
                    RearPIP.stop(ALFA,world,true)
                    reset_sim_clock()
                    return
                end
                -- Staging and the lobby showcase are not operating submarines.
                if SpawnTransaction.pending or not GameplayInput.can_simulate_hull(ALFA.sub_actor,world) then
                    CentralDetachHint.tick(ALFA,world,pc,false)
                    RearPIP.stop(ALFA,world,false)
                    reset_sim_clock()
                    ALFA.hud:tick(nominal_dt)
                    return
                end
                CentralDetachHint.tick(ALFA,world,pc,true)
                local dt=elapsed_game_seconds(world,ALFA.sub_actor)
                local held,any
                if not frame_sampling then
                    local click_ok=pcall(NativeClick.sample,ALFA)
                    if not click_ok then NativeClick.reset(ALFA) end
                end
                if ALFA.pilot.active then
                    if ALFA.fx.helm_engine_off then
                        GameplayInput.reset_helm_pulse(ALFA.pilot)
                        ALFA.pilot:suspend_helm_input()
                    elseif frame_sampling then
                        held,any=GameplayInput.sample_helm_pulse(ALFA.pilot,ALFA.sub_actor,world)
                        local axes,occupied=GameplayInput.consume_helm_pulse(ALFA.pilot,held,any,dt)
                        ALFA.pilot:apply_held_helm_input(axes,occupied)
                    else
                        held,any=GameplayInput.held_helm_axes(ALFA.pilot,ALFA.sub_actor,world)
                        ALFA.pilot:apply_held_helm_input(held,any)
                    end
                end
                ARLiveCapture.tick_helm_low_light(ALFA,world,dt)
                RearPIP.prepare(ALFA,world,held,dt)
                if dt<=0.0 then
                    ALFA.hud:tick(nominal_dt)
                    return
                end
                ALFA.pilot:sample_ambient_current()
                ALFA.propulsion:tick(dt, true)
                ALFA.weapons:tick(dt)
                local logistics_supplied = ALFA.logistics:prepare_tick(dt)
                -- Evaluate the pump after other demand updates and settle the same tick in PMS.
                ALFA.drydock:tick(dt)
                ALFA.tactical:prepare_scanner(dt, ALFA.sub_actor)
                NativeScanner.prepare(ALFA.fx,dt)
                require("helm_lights").prepare(ALFA.fx,dt)
                ALFA.pms:tick(dt)
                NativeScanner.settle(ALFA.fx)
                require("helm_lights").settle(ALFA.fx)
                ALFA.logistics:settle_tick(dt, logistics_supplied and not ALFA.pms.power_depleted)
                if ALFA.pilot.active then
                    ALFA.propulsion:apply_current_drift(dt)
                end
                if ALFA.sub_actor and ALFA.sub_actor:IsValid() then
                    if ALFA.pilot.active then
                        ALFA.pilot:tick(dt)
                    end
                if trace_tick then print(trace .. " phase=scanner") end
                    ALFA.tactical:tick_scanner(current_player_world)
                if trace_tick then print(trace .. " phase=fx") end
                    ALFA.fx:tick(dt, true)
                    local w_ok,w_err=pcall(require("workshop").tick,ALFA,dt)
                    if not w_ok and not ALFA.fx.w_error then ALFA.fx.w_error=true;print("[WORKSHOP-ERROR] "..tostring(w_err)) end
                    RearPIP.render(ALFA,world,dt)
                    InteriorEnv.tick_c6_air(ALFA, dt)
                    InteriorEnv.tick_c1_bridge_light(ALFA, dt)
                if trace_tick then print(trace .. " phase=dry_air") end
                    InteriorEnv.tick_player_dry_air(ALFA, dt)
                end
                if trace_tick then print(trace .. " phase=hud") end
                ALFA.hud:tick(dt)
            end, function(err)
                if type(debug) == "table" and type(debug.traceback) == "function" then
                    return debug.traceback(tostring(err), 2)
                end
                return tostring(err)
            end)
            if not ok_gt then
                pcall(function()RearPIP.stop(ALFA,current_player_world(),false)end)
                reset_sim_clock()
                log_info("[SIM_TICK] Recovered from error: " .. tostring(err_gt))
            end
        end)
        if not ok_loop then
            reset_sim_clock()
            log_info("[LOOP_ASYNC] Recovered from error: " .. tostring(err_loop))
        end
        if trace_tick then print(trace .. " EXIT") end
        return false -- allow cleanup to recover if native exit is declined
    end)
end

-- Defer all keybind registrations & 20 Hz loop until 10s after engine & HashTables finish booting
if type(RegisterKeyBind) == "function" and type(Key) == "table" then
    log_info("ALFA-705 Core Controller initialized (UE 5.7.4 / CL-141370). Deferring keybinds & sim loop by 10s for clean boot.")

    ExecuteWithDelay(10000, function()
        local source
        QA_ENABLED, source = QA.enabled()
        if QA_ENABLED then log_info("[QA] Diagnostics enabled via " .. source) end
        local f_press_serial=0
        local function safe_bind(key_name, fn, native_name)
            local k = Key[key_name]
            if k ~= nil then
                local latest_press=0
                pcall(RegisterKeyBind, k, function()
                    local trace=QA_ENABLED and (key_name=="F6" or key_name=="F7" or key_name=="T")
                    if trace then print("[ALFA_HOTKEY_GATE] raw "..key_name.."\n") end
                    latest_press=latest_press+1
                    local press=latest_press
                    if key_name=="F" then f_press_serial=press end
                    local has_frame_timer=EngineTickAvailable and type(ExecuteInGameThreadAfterFrames)=="function"
                    local function dispatch(prior)
                        if press~=latest_press then return end
                        local pawn,world,retry,reason=GameplayInput.hotkey_context(FindAllOf,native_name or key_name,ALFA.sub_actor,prior)
                        if trace then print(string.format("[ALFA_HOTKEY_GATE] %s frame=%d %s\n",key_name,prior and 2 or 1,tostring(reason))) end
                        if pawn then
                            fn(pawn,world)
                        elseif has_frame_timer and retry then
                            -- Shipping can expose the native edge one input tick later while swimming.
                            ExecuteInGameThreadAfterFrames(1,function() dispatch(retry) end)
                        end
                    end
                    if has_frame_timer then
                        ExecuteInGameThreadAfterFrames(1,function() dispatch() end)
                    else
                        ExecuteInGameThread(function() dispatch() end)
                    end
                end)
            end
        end

        safe_bind("F6", spawn_or_locate_alfa)
        safe_bind("F7", print_telemetry)
        -- Backspace is explicit emergency stop. Direction keys stay native.
        safe_bind("BACKSPACE", function()
            GameplayInput.reset_helm_pulse(ALFA.pilot)
            ALFA.pilot:all_stop()
        end)

        -- [F] (Subnautica 2 native Interact key!) — Aim-targeted interaction (NEVER hijacks [E] Swim Up!)
        local started, builder_race = pcall(BuilderMoveRace.start, ALFA, GameplayInput,
            function() return f_press_serial end)
        if not started then builder_race = nil end
        local function do_interact(pawn, world)
            if not ALFA.pilot.active then
                local _,_,pc=GameplayInput.local_player(FindAllOf,false)
                if NativeScanner.screen_open(ALFA.fx) then return end
                if NativeScanner.owns_native_hover(ALFA.fx,pc) then
                    NativeScanner.request_modal(ALFA.fx,pc)
                    return
                end
            end
            if ALFA.pilot.active then
                local _,_,pc=GameplayInput.local_player(FindAllOf,false)
                local ok,used,message=pcall(HelmPanel.activate,ALFA.fx,pawn,world,pc)
                if ok and used~=nil then
                    if message and message~="" then ALFA.hud:notify(message,2.5) end
                    return
                end
            end
            local was_piloting = ALFA.pilot.active
            if was_piloting then RearPIP.stop(ALFA,current_player_world(),true) end
            local old_seat = ALFA.pilot.seat
            local proof
            if not was_piloting and builder_race then
                local checked, sample = pcall(builder_race.claim, pawn, world)
                if checked then proof = sample end
            end
            local interacted, msg, receipt, feedback = ALFA.fx:interact_context(proof~=nil)
            if proof then pcall(builder_race.finish, proof, pawn, world, old_seat, interacted, receipt) end
            if msg and msg ~= "" then
                log_info("[INTERACT] " .. tostring(msg))
                if was_piloting or not ALFA.pilot.active then
                    if interacted and feedback and feedback.kind=="neon_scanner" then
                        if not ALFA.hud:notify_neon_scanner(world,pawn,feedback.message) then
                            ALFA.hud:notify(feedback.message,2.5)
                        end
                    elseif interacted and feedback and feedback.kind=="silent_power" then
                        if not ALFA.hud:notify_silent_power(world,pawn,feedback.message) then
                            ALFA.hud:notify(feedback.message,2.5)
                        end
                    else
                        ALFA.hud:notify(msg, 2.5)
                    end
                end
            end
        end
        safe_bind("F", do_interact)
        safe_bind("UP_ARROW", function() TerminalUI.move(ALFA.fx,-1) end)
        safe_bind("DOWN_ARROW", function() TerminalUI.move(ALFA.fx,1) end)
        safe_bind("R", function()
            local _, msg = ALFA.fx:cycle_hull_livery()
            if not msg then return end
            log_info("[INTERACT] " .. msg)
            ALFA.hud:notify(msg, 2.5)
        end)

        local function select_gear(requested,pawn,world)
            if SpawnTransaction.pending or ALFA._tour_running
                or not GameplayInput.ready_reserved_helm(ALFA.pilot,ALFA.sub_actor,pawn,world) then return end
            local gear=ALFA.propulsion:set_gear(requested)
            local spec=Propulsion.GEARS[gear]
            log_info("Gear -> " .. tostring(gear))
            local message=requested==3 and gear~=3 and "FLANK LOCKED IN SILENT MODE (GEAR 2)"
                or string.format("GEAR %d: %s (%d E/s)",gear,spec.name,spec.power_es)
            ALFA.hud:notify(message,2.0)
        end
        safe_bind("ONE",   function(pawn,world) select_gear(1,pawn,world) end)
        safe_bind("TWO",   function(pawn,world) select_gear(2,pawn,world) end)
        safe_bind("THREE", function(pawn,world) select_gear(3,pawn,world) end)
        safe_bind("LEFT_SHIFT", function(_, world)
            local axes = not SpawnTransaction.pending and not ALFA._tour_running
                and GameplayInput.held_helm_axes(ALFA.pilot, ALFA.sub_actor, world)
            if axes and axes.forward > 0 and not ALFA.fx.helm_engine_off and not ALFA.pilot.helm_wait_for_release then
                local ok_sc = ALFA.propulsion:trigger_supercavitation(true)
                local msg = ok_sc and "SUPERCAVITATION DASH ENGAGED! (260 E/s, 2.8s)" or "Supercavitation on cooldown or depleted"
                log_info(msg)
                ALFA.hud:notify(msg, 2.5)
            end
        end)

        safe_bind("U", function(pawn,world)
            local msg = ""
            local dock = ALFA.drydock
            local ok, detail
            if dock.pending_flood_state then
                ok, detail = dock:cancel_pending_flood()
            elseif dock.state == DryDock.STATES.DRY_EMPTY then
                ok, detail = dock:request_open_for_entry()
            elseif dock.state == DryDock.STATES.OPEN_HOMING then
                ok, detail = dock:request_close_empty()
            elseif dock.state == DryDock.STATES.DOCKED_DRY then
                ok, detail = dock:request_undock()
            else
                ok, detail = false, "Cycle busy: " .. tostring(dock.state)
            end
            msg = "Comp 6 Dry Dock: " .. tostring(detail or (ok and "Request accepted" or "Request rejected"))
            log_info(msg)
            if ok then
                if not dock:belly_pause_message() then ALFA.hud:notify(msg, 3.0) end
            else
                if not pawn then pawn,world=GameplayInput.local_player(FindAllOf,false) end
                if pawn and world then ALFA.hud:notify_drydock_rejected(world,pawn,msg) end
            end
        end)

        local function combat_seat(pawn,world)
            if SpawnTransaction.pending or not GameplayInput.hull_in_world(ALFA.sub_actor,world) then return end
            local pilot=ALFA.pilot
            local ok, seat=pcall(function()
                local controller=pilot.controller
                if not (pilot.active and not pilot.exiting and pilot:ready_for_helm() and pilot.seat and controller and controller:IsLocalPlayerController()
                    and controller:GetWorld():GetAddress()==world:GetAddress()
                    and controller.Pawn:GetAddress()==pawn:GetAddress()
                    and pilot.seat.pawn:GetAddress()==pawn:GetAddress()
                    and pilot:owns_pilot_pair() and pilot:has_seat_attachment()) then return end
                return pilot.seat
            end)
            if ok then return seat end
        end

        local function request_torpedo(pawn,world)
            local seat=combat_seat(pawn,world)
            if not seat then return end
            local fx,hull,pilot=ALFA.fx,ALFA.sub_actor,ALFA.pilot
            local world_address=world:GetAddress()
            local selected=ALFA.weapons:get_selected_type()
            if (ALFA.weapons.ammo_counts[selected] or 0)<=0 or ALFA.pms.battery_energy<25 then
                local reason=(ALFA.weapons.ammo_counts[selected] or 0)<=0 and "当前弹种已用尽" or "电量不足（需要 25 E）"
                ALFA.hud:notify(reason,2)
                return false,reason
            end
            local ok, reason = fx:queue_indexed_port(function(port)
                local requested_seat=seat
                seat=nil
                if not requested_seat or ALFA.fx~=fx or ALFA.sub_actor~=hull or ALFA.pilot~=pilot then return end
                local current_pawn,current_world=GameplayInput.local_player(FindAllOf,false)
                if not current_pawn or not current_world or current_world:GetAddress()~=world_address
                    or combat_seat(current_pawn,current_world)~=requested_seat then
                    return
                end
                local fired,why=fx:spawn_projectile(selected,port,function()
                    if selected~=ALFA.weapons:get_selected_type() then return false end
                    local n=ALFA.weapons:fire_torpedo(1,pilot.loc)
                    return n==1
                end)
                local msg=fired and ("鱼雷管 "..tostring(port).." 已发射 "..selected.." (-25 E)") or "发射取消，弹药和电量未扣除"
                if not fired then log_info("Launch rejected: "..tostring(why)) end
                log_info(msg)
                ALFA.hud:notify(msg, 2.5)
            end)
            if not ok then ALFA.hud:notify(reason,2.5) end
            return ok,reason
        end
        if QA_ENABLED then ALFA.qa_request_torpedo=request_torpedo end
        safe_bind("T",request_torpedo)

        safe_bind("X", function(pawn,world)
            local pilot=ALFA.pilot
            if ALFA._tour_running or not combat_seat(pawn,world)
                or not GameplayInput.helm_is_foreground()
                or not GameplayInput.helm_ui_clear(pilot.controller,world)
                or not GameplayInput.ready_reserved_helm(pilot,ALFA.sub_actor,pawn,world) then return end
            ALFA.pms:toggle_silent_running()
            local msg=ReactorMonitor.silent_notice(ALFA.pms:get_telemetry())
            log_info(msg)
            if not ALFA.hud:notify_silent_power(world,pawn,msg) then ALFA.hud:notify(msg,2.5) end
        end)

        safe_bind("Z", function()
            if ALFA.fx.helm_engine_off then return end
            local _, msg = ALFA.pilot:toggle_hover_hold()
            log_info(msg)
            ALFA.hud:notify(msg, 2.5)
        end)

        safe_bind("K", function(pawn,world)
            if not combat_seat(pawn,world) then return end
            local s = ALFA.weapons:toggle_shield()
            local msg = "Conformal Energy Shield: " .. (s and "ACTIVE (95 E/s)" or "OFFLINE")
            log_info(msg)
            ALFA.hud:notify(msg, 2.5)
        end)

        safe_bind("G", function(pawn,world)
            if SpawnTransaction.pending then return end
            local _, message = ActiveSonar.fire(ALFA,pawn,world)
            log_info(message)
            if not ALFA.hud:notify_active_sonar(world,pawn,message) then ALFA.hud:notify(message, 2.5) end
        end)

        safe_bind("J", function(pawn,world)
            if not combat_seat(pawn,world) then return end
            local rem
            local ok,why=ALFA.fx:spawn_projectile("VLS_DECOY",nil,function()
                local success
                success,rem=ALFA.weapons:launch_vls_decoy()
                return success
            end)
            if not ok then rem=rem or why end
            local msg = ok and ("Sail VLS Decoy LAUNCHED (-15 E), remaining: " .. tostring(rem)) or ("VLS blocked: " .. tostring(rem))
            log_info(msg)
            ALFA.hud:notify(msg, 2.5)
        end)

        safe_bind("Y", function()
            local t = ALFA.weapons:cycle_torpedo_type()
            local msg = "Selected Torpedo / Payload: " .. tostring(t)
            log_info(msg)
            ALFA.hud:notify(msg, 2.0)
        end)

        local function bind_camera_control(key, method)
            safe_bind(key, function()
                local _, msg = method(ALFA.fx)
                if not msg then return end
                log_info(msg)
                ALFA.hud:notify(msg, 2.0)
            end)
        end
        safe_bind("N", function(_, world)
            local _, msg
            if ALFA.pilot.active then
                if not ALFA.pilot:owns_pilot_pair() then return end
                _, msg = ARLiveCapture.toggle_helm_low_light(ALFA,world)
            else
                _, msg = ALFA.fx:toggle_console_night_vision()
            end
            if not msg then return end
            log_info(msg)
            ALFA.hud:notify(msg, 2.0)
        end)

        bind_camera_control("F9", ALFA.fx.cycle_console_zoom)

        safe_bind("M", function()
            local b = ALFA.tactical:drop_recon_beacon(ALFA.pilot.loc)
            local msg = "Recon Beacon Deployed: " .. tostring(b.label)
            log_info(msg)
            ALFA.hud:notify(msg, 2.5)
        end)

        safe_bind("F11", function()
            local ok_st, err_st = pcall(function()
                SelfTest.run_player_safe(ALFA)
            end)
            if not ok_st then
                log_info("[SELFTEST] ERROR: " .. tostring(err_st))
            end
        end)

        safe_bind("F12", function()
            if ALFA.fx.traversal then return end
            local ok, reason = TourShots.toggle(ALFA)
            if not ok then log_info("[TOUR] " .. tostring(reason)) end
        end)

        start_sim_loop()
        log_info("ALFA-705 keybinds & 20 Hz simulation loop ACTIVE! F6=Spawn, F=Interact, F7=Telemetry, F11=IsolatedVerify, F12=28ViewTour.")
    end)

    -- One-shot unattended verification and/or 28-shot 1080p tour (strictly sequential so SelfTest never shifts the sub mid-tour!)
    ExecuteWithDelay(18000, function()
        if not QA_ENABLED then return end
        local f_tour = io.open(require("qa_mode").directory().."RUN_TOUR.flag", "r")
        local want_tour = false
        if f_tour then
            f_tour:close()
            os.remove(require("qa_mode").directory().."RUN_TOUR.flag")
            want_tour = true
        end

        local f_st = io.open(require("qa_mode").directory().."RUN_AUTOTEST.flag", "r")
        local want_st = false
        if f_st then
            f_st:close()
            os.remove(require("qa_mode").directory().."RUN_AUTOTEST.flag")
            want_st = true
        end

        local function run_st()
            local ok_st, err_st = pcall(function()
                SelfTest.run_all(ALFA, spawn_or_locate_alfa)
            end)
            if not ok_st then
                log_info("[SELFTEST] ERROR: " .. tostring(err_st))
            end
        end

        if want_tour or want_st then
            ExecuteInGameThread(function()
                local active = ALFA.tour_session
                if active and active.mode == "interactive" then
                    TourSession.cancel(ALFA, "Player tour ended before explicit QA.")
                end
                if ALFA.tour_session or ALFA.tour_view_cleanup then
                    log_info("[QA] Explicit QA could not acquire a stable view.")
                    return
                end
                if want_tour then
                    local ok, accepted, reason = pcall(TourShots.run_tour, ALFA,
                        spawn_or_locate_alfa, want_st and run_st or nil)
                    if not ok or not accepted then
                        log_info("[TOUR] " .. tostring(ok and reason or accepted))
                    end
                else
                    run_st()
                end
            end)
        end
    end)
end

return ALFA







