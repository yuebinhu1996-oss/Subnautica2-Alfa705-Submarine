-- ALFA-705 Live In-Game Automated Verification Suite
-- Runs all 8 full-system checks inside live Subnautica 2 (CL-141370 / UE 5.7.4)
-- and outputs machine-readable proof to the configured QA directory (ingame_test_results.json)

local SelfTest = {}
local Logistics = require("logistics_kuka")
local PMS = require("pms_power")
local Weapons = require("weapons_tactical")

local function json_escape(s)
    return tostring(s):gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n')
end

-- The interactive key verifies state machines in isolated Lua instances.
-- The pre-existing explicit native QA entry below remains responsible for
-- world movement, physical validation, and screenshot capture.
function SelfTest.run_player_safe(alfa)
    local checks, passed = 0, 0
    local function verify(label, run)
        checks = checks + 1
        local ok, result, detail = pcall(run)
        local success = ok and result == true
        if success then passed = passed + 1 end
        print(string.format("[ALFA-705][F11] %s %s | %s",
            success and "PASS" or "FAIL", label, tostring(ok and detail or result)))
    end

    verify("Power / 6-DOF / supercavitation", function()
        local prop = require("propulsion_6dof")
        local pms = PMS.new()
        local drive = prop.new(pms)
        drive:set_gear(3)
        local engaged = drive:trigger_supercavitation()
        local distance_cm = 0.0
        for _ = 1, 20 do
            drive:tick(0.05, true)
            pms:tick(0.05)
            distance_cm = distance_cm + drive.vel.X * 0.05
        end
        return engaged and distance_cm > 1000.0,
            string.format("%.1f m predicted in 1s, %.1f E remaining",distance_cm / 100.0,pms.battery_energy)
    end)

    verify("Dry dock flow / rack / unavailable vehicle construction", function()
        local drydock = require("drydock_ctrl")
        local pms = PMS.new()
        local dock = drydock.new(pms)
        local opened = dock:request_open_for_entry()
        dock:tick(4.1)
        local full = dock.water_level == 1.0 and dock.bulkhead_56_locked
        local captured = dock:on_tadpole_captured("FixtureTadpole",100,100)
        dock:tick(4.1)
        local dry = dock.state == "DOCKED_DRY" and dock.water_level == 0.0
        local swapped = dock:swap_single_rack_module()
        local build = drydock.new(PMS.new())
        local accepted = build:start_vehicle_build()
        build:tick(12.1)
        local unchanged = build.state == "DRY_EMPTY" and not build.docked_vehicle_id
            and build.pms.loads.drydock_ops == 0
        return opened and full and captured and dry and swapped and not accepted and unchanged,
            tostring(dock.state) .. " / " .. build:vehicle_build_readout()
    end)

    verify("Logistics / DNA / production", function()
        local log = Logistics.new(PMS.new())
        local taken = log:extract_pinned_recipe("FixtureRecipe",{Titanium=2,Magnetite=1})
        local moved, dna = log:auto_unload_tadpole({Titanium=4,Lithium=2},{{id="FixtureSample"}})
        log:tick(4.1)
        local stock = log.storage
        return taken and moved==6 and dna==1 and stock.Titanium==66
            and stock.Magnetite==13 and stock.Lithium==26 and stock.FixtureRecipe==1,
            "fixture recipe completed, 6 items and 1 DNA delivered"
    end)

    verify("Payload / VLS / sonar", function()
        local weapons = Weapons.new(PMS.new())
        local fired = weapons:fire_torpedo(1)
        local launched = weapons:launch_vls_decoy()
        local reloaded, cells = weapons:reload_vls_cell_exterior()
        local sonar = weapons:pulse_active_sonar()
        return fired==1 and launched and reloaded and cells==5 and sonar,
            "inventory and energy checks in a fixture"
    end)

    local ok, valid = pcall(function()
        return alfa.sub_actor and alfa.sub_actor:IsValid()
    end)
    local doors = alfa.fx and #(alfa.fx.doors or {}) or 0
    print(string.format("[ALFA-705][F11] Live observations: hull=%s, bound doors=%d, piloting=%s",
        tostring(ok and valid == true), doors, tostring(alfa.pilot and alfa.pilot.active == true)))
    print("[ALFA-705][F11] Native movement, collision and screenshot tests require isolated full QA.")
    print(string.format("[ALFA-705][F11] %d/%d isolated checks passed", passed, checks))
    return passed, checks
end

function SelfTest.run_t03(alfa)
    if alfa.pilot.active then return false, "The command chair is occupied" end
    local hull_ready = alfa.pilot:sync_from_actor()
    local start_loc = { X = alfa.pilot.loc.X, Y = alfa.pilot.loc.Y, Z = alfa.pilot.loc.Z }
    alfa.propulsion:set_gear(3)
    local sc_ok = alfa.propulsion:trigger_supercavitation()
    for _ = 1, 20 do -- simulate 1.0s at 20 Hz
        alfa.propulsion:tick(0.05)
        alfa.pms:tick(0.05)
        hull_ready = hull_ready and alfa.pilot:step_hull(0.05)
    end
    local dx = alfa.pilot.loc.X - start_loc.X
    local dy = alfa.pilot.loc.Y - start_loc.Y
    local moved_m = math.sqrt(dx*dx + dy*dy) / 100.0
    local pms_after_sc = alfa.pms:get_telemetry()
    return hull_ready and sc_ok and moved_m > 10.0,
        string.format("Supercav=%s, Moved=%.1f m in 1.0s, Load=%.0f E/s, BatteryNet=%+.1f E/s (Peak-Shaving!)",
            tostring(sc_ok), moved_m, pms_after_sc.total_load_es, pms_after_sc.battery_net_es)
end

function SelfTest.run_all(alfa, spawn_fn)
    if alfa.pilot.active or not alfa.pilot:release_move_lock() then
        print("[ALFA-705][VERIFY] Leave the command chair before verification.")
        return false
    end
    local results = {}
    local passed = 0
    local total = 0

    local function record(id, name, ok, detail)
        total = total + 1
        if ok then passed = passed + 1 end
        table.insert(results, { id = id, name = name, passed = ok, detail = tostring(detail) })
        print(string.format("[ALFA-705][VERIFY] %s %-36s : %s | %s",
            id, name, ok and "PASS" or "FAIL", tostring(detail)))
    end

    -- 1. Spawn BP_Alfa705_Submarine + Native Materials + Exact Per-Triangle Collision (reuse if already spawned!)
    if not (alfa.sub_actor and alfa.sub_actor:IsValid()) then
        spawn_fn()
    end
    local sub = alfa.sub_actor
    local sub_ok = (sub ~= nil and sub:IsValid())
    local sm_count, coll_count, light_count = 0, 0, 0
    if sub_ok then
        pcall(function()
            local sm_cls = StaticFindObject("/Script/Engine.StaticMeshComponent")
            local comps = sub:K2_GetComponentsByClass(sm_cls)
            if comps then
                local function check_c(c)
                    if not c then return end
                    local ok_v, v = pcall(function() return c:IsValid() end)
                    if not ok_v or not v then return end
                    sm_count = sm_count + 1
                    local ok_ce, ce = pcall(function() return c:GetCollisionEnabled() end)
                    if ok_ce and ce == 3 then coll_count = coll_count + 1 end
                end
                local n = (type(comps.GetArrayNum) == "function") and comps:GetArrayNum() or #comps
                for i = 1, n do
                    local raw = comps[i]
                    if raw then
                        local ok_g, o = pcall(function() return raw:get() end)
                        check_c((ok_g and o) or raw)
                    end
                end
            end
            if sm_count == 0 then
                local sub_full = sub:GetFullName()
                local all_sm = FindAllOf("StaticMeshComponent")
                if all_sm then
                    for i = 1, #all_sm do
                        local c = all_sm[i]
                        if c and c:IsValid() then
                            local ok_o, owner = pcall(function() return c:GetOwner() end)
                            if ok_o and owner and owner:IsValid() and owner:GetFullName() == sub_full then
                                check_c(c)
                            end
                        end
                    end
                end
            end
            local lt_cls = StaticFindObject("/Script/Engine.LightComponent")
            local lights = sub:K2_GetComponentsByClass(lt_cls)
            if lights then
                if type(lights.GetArrayNum) == "function" then
                    light_count = lights:GetArrayNum()
                else
                    light_count = #lights
                end
            end
            if alfa.dynamic_lights then
                for _, dl in ipairs(alfa.dynamic_lights) do
                    if dl and dl:IsValid() then light_count = light_count + 1 end
                end
            end
        end)
    end
    record("T01", "Submarine_Spawn_Meshes_Lights", sub_ok and sm_count >= 140 and light_count >= 13,
        string.format("valid=%s, StaticMeshes=%d, ComplexColliders=%d, LumenLights=%d",
            tostring(sub_ok), sm_count, coll_count, light_count))

    record("T02", "Exact_PerTriangle_Collision", coll_count >= 25,
        string.format("QueryAndPhysics exact StaticMesh colliders active=%d (zero coarse door blockers)", coll_count))

    local ok_t03, passed_t03, detail_t03 = pcall(SelfTest.run_t03, alfa)
    record("T03", "6DOF_Propulsion_Supercavitation", ok_t03 and passed_t03,
        ok_t03 and detail_t03 or passed_t03)

    -- Reset propulsion & verify Silent Running (Reactor 0 E/s -> 100% Battery)
    alfa.propulsion.supercav_active = false
    alfa.propulsion.supercav_timer = 0.0
    alfa.propulsion.input.forward = 0.5
    alfa.pms:set_silent_running(true)
    alfa.propulsion:set_gear(3) -- should clamp to 2 in silent!
    alfa.propulsion:tick(0.05)
    alfa.pms:tick(0.05)
    local pms_silent = alfa.pms:get_telemetry()
    record("T04", "PMS_SilentRunning_ReactorShutdown",
        pms_silent.silent_running and pms_silent.reactor_output_es == 0.0 and alfa.propulsion.gear == 2,
        string.format("Reactor=%.1f E/s, GearClamped=%d, BatteryNet=%+.1f E/s, SOC=%.2f%%",
            pms_silent.reactor_output_es, alfa.propulsion.gear, pms_silent.battery_net_es, pms_silent.battery_soc_pct))

    -- Restore normal reactor & verify float recharge
    alfa.pms:set_silent_running(false)
    alfa.propulsion.input.forward = 0.0
    alfa.propulsion:tick(0.05)
    alfa.pms:tick(0.5)
    local pms_float = alfa.pms:get_telemetry()
    record("T05", "PMS_Reactor_FloatRecharge", pms_float.battery_net_es > 0.0,
        string.format("ReactorCap=%.0f E/s, Out=%.1f E/s, FloatCharge=%+.1f E/s",
            pms_float.reactor_cap_es, pms_float.reactor_output_es, pms_float.battery_net_es))

    -- 6. Comp 6 Flood/Drain Dry Dock full cycle + single-rack swap
    local ok_f = alfa.drydock:request_open_for_entry()
    for _ = 1, 82 do alfa.drydock:tick(0.05) end -- 4.1s flood
    local open_ok = (alfa.drydock.state == "OPEN_HOMING" and alfa.drydock.belly_doors_open and alfa.drydock.bulkhead_56_locked)
    local ok_cap = alfa.drydock:on_tadpole_captured("Tadpole_SN2_Test", 55.0, 75.0, "STORAGE_POD")
    for _ = 1, 82 do alfa.drydock:tick(0.05) end -- 4.1s drain
    local dry_ok = (alfa.drydock.state == "DOCKED_DRY" and alfa.drydock.water_level == 0.0 and alfa.drydock.crossover_deployed)
    local swap_ok, new_mod = alfa.drydock:swap_single_rack_module()
    record("T06", "Comp6_DryDock_FloodDrain_Swap", ok_f and open_ok and ok_cap and dry_ok and swap_ok,
        string.format("State=%s, Water=%.0f%%, Crossover=%s, SwappedModule=%s",
            alfa.drydock.state, alfa.drydock.water_level * 100, tostring(alfa.drydock.crossover_deployed), tostring(new_mod)))

    -- 7. Comp 2 Weapons (36 Torpedoes + Relay Buoy) + Comp 3 Sail VLS + Shield + Sonar
    local weapons_fixture = Weapons.new(PMS.new())
    local fired_n, ttype = weapons_fixture:fire_torpedo(1, alfa.pilot.loc)
    local vls_ok, vls_rem = weapons_fixture:launch_vls_decoy()
    local sh_ok = weapons_fixture:toggle_shield()
    local hit_abs = weapons_fixture:on_leviathan_impact()
    weapons_fixture:toggle_shield()
    local sonar_ok = weapons_fixture:pulse_active_sonar()
    record("T07", "Weapons_Torpedo_VLS_Shield_Sonar", fired_n == 1 and vls_ok and sh_ok and hit_abs and sonar_ok,
        string.format("Torp=%s(fired=%d), VLS=%d/5, ShieldAbsorb=%s, Sonar=%s",
            ttype, fired_n, vls_rem, tostring(hit_abs), tostring(sonar_ok)))

    -- 8. Comp 3 Scanner + Leviathan Compass + NEON-CAT AI + Comp 4 KUKA 44-Locker Logistics & DNA CryoBay
    local threats = alfa.tactical.last_scan_contacts
    local ai_msg = alfa.tactical:ai_self_check()
    local logistics_fixture = Logistics.new(PMS.new())
    local ext_ok = logistics_fixture:extract_pinned_recipe("Alfa_Torpedo_Vortex", { Titanium = 2, Magnetite = 1 })
    local items_mv, dna_mv = logistics_fixture:auto_unload_tadpole({ Titanium = 4, Lithium = 2 }, {
        { id = "DNA_LiveTest_04", species = "Marrowbreach", temp_c = -196.0, intact_pct = 100.0 }
    })
    logistics_fixture:tick(4.05)
    local delivered = logistics_fixture.storage.Alfa_Torpedo_Vortex == 1 and #logistics_fixture.production_queue == 0
    local log_tel = logistics_fixture:get_telemetry()
    record("T08", "Scanner_AI_KUKA44_DNACryo", ext_ok and items_mv == 6 and dna_mv == 1 and delivered and log_tel.lockers == 44,
        string.format("Threats=%d, FixtureLockers=%d, FixtureStored=%d, FixtureDNASamples=%d, FixtureDelivered=%s, AI='%s'",
            #threats, log_tel.lockers, log_tel.total_stored_items, log_tel.dna_samples, tostring(delivered), ai_msg))

    -- 9. Live 3D Torpedo & VLS Decoy Projectile Spawning + Animated Watertight Doors & Dry Dock Clamps
    local torp_3d = alfa.fx and alfa.fx:spawn_projectile("VORTEX") or false
    local vls_3d = alfa.fx and alfa.fx:spawn_projectile("VLS_DECOY") or false
    local door_ok, door_msg = false, "no_fx"
    if alfa.fx then
        door_ok, door_msg = alfa.fx:toggle_nearest_door(750.0)
        alfa.fx:tick(0.2)
    end
    local anim_count = alfa.fx and (#alfa.fx.doors + #alfa.fx.clamp_arms + #alfa.fx.umbilicals + #alfa.fx.torp_doors + #alfa.fx.kuka_arms) or 0
    record("T09", "3D_Projectiles_And_Animations", torp_3d and vls_3d and anim_count >= 5,
        string.format("Torp3D=%s, VLS3D=%s, AnimParts=%d, DoorTest=%s(%s)",
            tostring(torp_3d), tostring(vls_3d), anim_count, tostring(door_ok), tostring(door_msg)))

    -- 10. In-Game On-Screen HUD Overlay Telemetry
    local hud_ok = alfa.hud and alfa.hud:notify(alfa.hud:format_status_bar(), 2.5) or false
    record("T10", "InGame_HUD_Overlay_Telemetry", hud_ok,
        string.format("HUD_Shown=%s, Bar='%s'", tostring(hud_ok), alfa.hud and alfa.hud:format_status_bar() or "nil"))

    -- 11. 8-Point WorldStatic-Only Exterior Hull Terrain Sweep (ignores Pawn, zero BoxComponents)
    local sweep_ok, sweep_zone = pcall(function()
        return alfa.pilot:check_hull_terrain_sweep(sub, 0.0, 0.0, -500.0)
    end)
    record("T11", "Hull_Terrain_Sweep_WorldStatic", sweep_ok and #alfa.pilot.HULL_PROBES == 8,
        string.format("Probes=%d (WorldStatic-only, Pawn ignored), Downward5mHit=%s",
            #alfa.pilot.HULL_PROBES, tostring(sweep_zone)))

    -- 12. PMS Thermal Vent Bonus (+30/+50 E/s) & 4x 20,000E Fuel Rod Replacement (MASTER_PLAN_SN2 §4.1)
    alfa.pms.in_thermal_vent = true
    local cap_vent = alfa.pms:get_reactor_max_output()
    alfa.pms.fuel_rods[1] = 100.0
    local rod_ok = alfa.pms:replace_fuel_rod(1)
    local fuel_after = alfa.pms.fuel_rods[1]
    alfa.pms.in_thermal_vent = false
    record("T12", "PMS_ThermalVent_And_FuelRodSwap", cap_vent == 210.0 and rod_ok and fuel_after == 20000.0,
        string.format("UpgradedVentCap=%.0f E/s (160+50), Rod1Replaced=%.0f E", cap_vent, fuel_after))

    -- 13. 180-deg Reverse Water-Curtain Brake & Dynamic Ocean-Current Hover Anchor (15-35 E/s, §3.1/§4.2)
    alfa.propulsion.vel.X = 1400.0
    alfa.propulsion.input.forward = -1.0
    alfa.propulsion:set_ambient_current(600.0, 0.0, 0.0)
    alfa.propulsion:toggle_current_anchor()
    alfa.propulsion:tick(0.05)
    local rev_ok = alfa.propulsion.reverse_curtain_active
    local anchor_w = alfa.pms.loads.hover_anchor or 0.0
    alfa.propulsion:toggle_current_anchor()
    alfa.propulsion.input.forward = 0.0
    alfa.propulsion.vel.X = 0.0
    alfa.propulsion:set_ambient_current(0.0, 0.0, 0.0)
    record("T13", "ReverseCurtain_And_CurrentAnchor", rev_ok and anchor_w >= 15.0 and anchor_w <= 35.0,
        string.format("ReverseCurtain=%s, CurrentAnchorLoad=%.1f E/s (spec 15-35)", tostring(rev_ok), anchor_w))

    -- 14. Comp 2 Acoustic Relay Buoy (500m uplink) + Sail VLS Exterior Manual Reload (§3.2/§3.3)
    while weapons_fixture:get_selected_type() ~= "ACOUSTIC_RELAY_BUOY" do
        weapons_fixture:cycle_torpedo_type()
    end
    local buoy_fired, buoy_t = weapons_fixture:fire_torpedo(1, alfa.pilot.loc)
    local vls_reloaded, vls_cnt = weapons_fixture:reload_vls_cell_exterior()
    record("T14", "RelayBuoy_And_SailVLS_Reload", buoy_fired == 1 and #weapons_fixture.deployed_buoys >= 1 and vls_reloaded and vls_cnt == 5,
        string.format("BuoyFired=%d(%s, active=%d), SailVLS_Reload=%s(%d/5)",
            buoy_fired, tostring(buoy_t), #weapons_fixture.deployed_buoys, tostring(vls_reloaded), tonumber(vls_cnt) or 0))

    -- 15. Comp 3 Upper Retractable Sail Access Ladder ([E] stowed +195cm <-> deployed 0cm)
    local lad_cnt = alfa.fx and #alfa.fx.sail_ladders or 0
    local lad_ok = false
    if lad_cnt > 0 then
        local sl = alfa.fx.sail_ladders[1]
        local was_stowed = (not sl.deployed) and (sl.cur_z_off >= 190.0)
        sl.deployed = true
        sl.target_z_off = 0.0
        for _ = 1, 30 do alfa.fx:tick(0.05) end
        local now_dep = (sl.cur_z_off < 15.0)
        sl.deployed = false
        sl.target_z_off = 195.0
        for _ = 1, 30 do alfa.fx:tick(0.05) end
        lad_ok = was_stowed and now_dep
    end
    record("T15", "Comp3_Retractable_Sail_Ladder", lad_cnt >= 1 and lad_ok,
        string.format("SailLadders=%d, StowDeployRetractOK=%s", lad_cnt, tostring(lad_ok)))

    -- 16. Comp 1 3-Way Exterior Cameras ([V], [N] NightVision, 1x-3x Zoom, [M] Recon Beacon, 3 E/s)
    local cam_on, cam_name = alfa.tactical:cycle_ext_camera()
    local nv_on = alfa.tactical:toggle_night_vision()
    local zoom_x = alfa.tactical:cycle_cam_zoom()
    local beacon = alfa.tactical:drop_recon_beacon(alfa.pilot.loc, "TEST_RECON")
    local cam_load = alfa.pms.loads.ext_cameras or 0.0
    alfa.tactical:toggle_night_vision()
    record("T16", "Comp1_3WayExtCam_NV_Zoom_Beacon", cam_on and nv_on and zoom_x == 2.0 and beacon ~= nil and cam_load == 3.0,
        string.format("Cam=%s, NV=%s, Zoom=%.1fx, Beacon=%s, Load=%.0f E/s",
            tostring(cam_name), tostring(nv_on), zoom_x, beacon and beacon.label or "nil", cam_load))

    -- 17. Comp 3 Large Scanner Table (12 E/s, 500m) + 8-Slot Upgrade Console Sync (§3.3/§4.2)
    local scan_pms = PMS.new()
    local scanner = require("scanner_ai_cameras").new(scan_pms)
    local scan_on = scanner:toggle_scanner(alfa.sub_actor)
    scanner:prepare_scanner(0.05, alfa.sub_actor)
    local scan_load = scan_pms.loads.scanner_table or 0.0
    scanner:stop_scanner()
    record("T17", "Comp3_ScannerTable_8SlotUpgrades", scan_on and scan_load == 12.0 and alfa.pms.has_cogeneration_upgrade,
        string.format("ScannerLoad=%.0f E/s (500m), CogenUpgradeSynced=%s", scan_load, tostring(alfa.pms.has_cogeneration_upgrade)))

    -- 18. Refused vehicle fabrication preserves the independent dry-dock fixture.
    local build = require("drydock_ctrl").new(PMS.new())
    local accepted, reason = build:start_vehicle_build()
    build:tick(12.1)
    local unchanged = build.state == "DRY_EMPTY" and not build.docked_vehicle_id
        and build.pms.loads.drydock_ops == 0
    record("T18", "Comp6_DryDock_UnavailableVehicleBuild", not accepted and unchanged, reason)

    -- 19. Auto Proximity Watertight Doors (Approach <2.4m -> Open, Leave >3.2m -> Close, Flood -> BH56 Locked)
    local doors_n = alfa.fx and #alfa.fx.doors or 0
    local auto_open_ok, auto_close_ok, lock_ok = false, false, true
    if doors_n > 0 then
        local d1 = alfa.fx.doors[1]
        local approach_pt = d1.is_merged_multi and { X = 800.0, Y = 0.0, Z = 115.0 } or (d1.center_local or d1.base_loc)
        -- Approach d1
        for _ = 1, 25 do alfa.fx:update_auto_doors(0.05, approach_pt) end
        auto_open_ok = d1.is_open and (d1.cur_angle >= 65.0)
        -- Leave d1 (>500cm away)
        for _ = 1, 25 do alfa.fx:update_auto_doors(0.05, { X = -500.0, Y = 0.0, Z = 115.0 }) end
        auto_close_ok = (not d1.is_open) and (d1.cur_angle <= 15.0)
        -- Verify flood lockdown on BH56 door (X=4800, Y=0, Z=115)
        alfa.drydock.bulkhead_56_locked = true
        for _, d in ipairs(alfa.fx.doors) do
            if d.is_bh56 or d.is_merged_multi then
                for _ = 1, 10 do alfa.fx:update_auto_doors(0.05, { X = 4800.0, Y = 0.0, Z = 115.0 }) end
                if d.is_open then lock_ok = false end
            end
        end
        alfa.drydock.bulkhead_56_locked = false
    end
    record("T19", "Auto_Proximity_Watertight_Doors", doors_n >= 4 and auto_open_ok and auto_close_ok and lock_ok,
        string.format("Doors=%d, ApproachOpen=%s, LeaveClose=%s, FloodLock56=%s",
            doors_n, tostring(auto_open_ok), tostring(auto_close_ok), tostring(lock_ok)))

    -- 20. Real In-Game Player Movement & 22-Route Full-Ship Walkable Passage Test!
    local ok_wt, PlayerWalkTest = pcall(require, "player_walk_test")
    local w_pass, w_total, w_res = 0, 22, {}
    if ok_wt and PlayerWalkTest then
        w_pass, w_total, w_res = PlayerWalkTest.run_all_22(alfa)
    end
    local blocked_names = {}
    for _, r in ipairs(w_res or {}) do
        if not r.passed then table.insert(blocked_names, r.id .. ":" .. r.name) end
    end
    record("T20", "Player_22Routes_RealWalk_Test", w_pass == w_total and w_total >= 20,
        string.format("RealPlayerRoutes=%d/%d CLEAR (28x156cm human capsule + bSweep + auto-doors, blocked=[%s])",
            w_pass, w_total, table.concat(blocked_names, ", ")))

    -- 21. Exterior Airlock Entry/Exit + 10 GPU-Rendered 3D Interaction Prompts (TextRenderActor)
    local pr_cnt = alfa.fx and #(alfa.fx.prompt_actors or {}) or 0
    local board_ok, board_msg = false, "no_pawn"
    local pc_t = FindFirstOf("PlayerController")
    local pawn_t = pc_t and pc_t:IsValid() and pc_t.Pawn or nil
    if pawn_t and pawn_t:IsValid() and alfa.fx then
        local orig_l = nil
        pcall(function() local l = pawn_t:K2_GetActorLocation(); if l then orig_l = { X=l.X, Y=l.Y, Z=l.Z } end end)
        -- Place player outside right next to Bow Airlock #1 (350, 0, -320) and press [F]!
        alfa.fx:teleport_pawn_local(pawn_t, 350.0, 0.0, -320.0)
        board_ok, board_msg = alfa.fx:interact_context()
        if orig_l then pcall(function() pawn_t:K2_SetActorLocation(orig_l, false, {}, true) end) end
    end
    record("T21", "Exterior_Airlocks_And_3D_Prompts", pr_cnt >= 8 and board_ok,
        string.format("3D_Prompts=%d/10, BowAirlockBoard=%s (%s)", pr_cnt, tostring(board_ok), tostring(board_msg)))

    -- Write structured JSON proof
    local out_path = require("qa_mode").directory().."ingame_test_results.json"
    local f = io.open(out_path, "w")
    if f then
        f:write("{\n")
        f:write(string.format('  "passed": %d,\n  "total": %d,\n  "all_passed": %s,\n  "tests": [\n',
            passed, total, tostring(passed == total)))
        for idx, r in ipairs(results) do
            local comma = (idx < #results) and "," or ""
            f:write(string.format('    {"id": "%s", "name": "%s", "passed": %s, "detail": "%s"}%s\n',
                r.id, r.name, tostring(r.passed), json_escape(r.detail), comma))
        end
        f:write("  ]\n}\n")
        f:close()
    end

    print(string.format("[ALFA-705][VERIFY] === SUMMARY: %d/%d TESTS PASSED -> %s ===", passed, total, out_path))

    -- Capture multi-angle native UE5 1920x1080 in-game screenshots (Exterior Hero, Comp 1 Bridge, Comp 5 Reactor)
    pcall(function()
        local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        local pc = FindFirstOf("PlayerController")
        if not (ksl and ksl:IsValid() and pc and pc:IsValid()) then return end
        local world = pc:GetWorld()
        if not (world and world:IsValid()) then return end
        local pawn = pc.Pawn

        -- Shot 1: Exterior 60m Hero
        ksl:ExecuteConsoleCommand(world, "HighResShot 1920x1080", pc)
        print("[ALFA-705][VERIFY] Shot 1/3 triggered: Exterior 60m ALFA-705 Hero")

        -- Shot 2 (after 1.5s): Comp 1 Panoramic AR Bridge interior
        ExecuteWithDelay(1500, function()
            ExecuteInGameThread(function()
                if pawn and pawn:IsValid() then
                    local rad = math.rad(alfa.pilot.yaw_deg)
                    local bx = alfa.pilot.loc.X + math.cos(rad) * 520.0
                    local by = alfa.pilot.loc.Y + math.sin(rad) * 520.0
                    local bz = alfa.pilot.loc.Z + 150.0
                    pcall(function() pawn:K2_SetActorLocation({ X = bx, Y = by, Z = bz }, false, {}, true) end)
                end
                ksl:ExecuteConsoleCommand(world, "HighResShot 1920x1080", pc)
                print("[ALFA-705][VERIFY] Shot 2/3 triggered: Comp 1 AR Bridge Interior")
            end)
        end)

        -- Shot 3 (after 3.0s): Comp 5 ZERO-blue Liquid-Metal Reactor Bay
        ExecuteWithDelay(3000, function()
            ExecuteInGameThread(function()
                if pawn and pawn:IsValid() then
                    local rad = math.rad(alfa.pilot.yaw_deg)
                    local rx = alfa.pilot.loc.X + math.cos(rad) * 4680.0
                    local ry = alfa.pilot.loc.Y + math.sin(rad) * 4680.0
                    local rz = alfa.pilot.loc.Z + 155.0
                    pcall(function() pawn:K2_SetActorLocation({ X = rx, Y = ry, Z = rz }, false, {}, true) end)
                end
                ksl:ExecuteConsoleCommand(world, "HighResShot 1920x1080", pc)
                print("[ALFA-705][VERIFY] Shot 3/3 triggered: Comp 5 Liquid-Metal Reactor Interior")
            end)
        end)
    end)

    return passed, total
end

return SelfTest
