-- ALFA-705 Automated 104-Viewpoint Full-Coverage 1080p In-Game Visual QA Tour
-- Captures every exterior surface, all 3 airlocks, all 6 compartments (upper & lower, walls, ceilings, floors),
-- watertight doors (closed & auto-opened), Comp 3 retractable Sail ladder (stowed & deployed),
-- Comp 5 warm-amber zero-blue reactor 360°, and Comp 6 full-height Dry Dock (dry & flooded)
-- for deep visual inspection by subagent 'hydrogen'.

local Tour100 = {}

local TourSession = require("tour_session")

local function local_to_world(sub_loc, yaw_deg, lx, ly, lz)
    local rad = math.rad(yaw_deg)
    local wx = sub_loc.X + lx * math.cos(rad) - ly * math.sin(rad)
    local wy = sub_loc.Y + lx * math.sin(rad) + ly * math.cos(rad)
    local wz = sub_loc.Z + lz
    return { X = wx, Y = wy, Z = wz }
end

Tour100.STOPS = {
    -- === 1. EXTERIOR 360 & ALL 3 AIRLOCKS (16 shots: 001..016) ===
    { label = "001_Ext_Bow34_Port",         lx = -1100, ly = -2300, lz =  820, look_yaw =   46, pitch = -12 },
    { label = "002_Ext_Bow34_Stbd",         lx = -1100, ly =  2300, lz =  820, look_yaw =  -46, pitch = -12 },
    { label = "003_Ext_Bow_Direct",         lx = -1600, ly =     0, lz =  120, look_yaw =    0, pitch =  -4 },
    { label = "004_Ext_Bow_Airlock1_Close", lx =   350, ly =  -420, lz = -480, look_yaw =   90, pitch =  22 },
    { label = "005_Ext_Bow_Airlock1_Under", lx =   350, ly =     0, lz = -650, look_yaw =    0, pitch =  65 },
    { label = "006_Ext_Port_Broadside",     lx =  3000, ly = -3600, lz =  350, look_yaw =   90, pitch =  -4 },
    { label = "007_Ext_Stbd_Broadside",     lx =  3000, ly =  3600, lz =  350, look_yaw =  -90, pitch =  -4 },
    { label = "008_Ext_Sail_Hero_Port",     lx =   900, ly = -1200, lz = 1150, look_yaw =   42, pitch = -22 },
    { label = "009_Ext_Sail_Airlock2_Top",  lx =  1815, ly =  -320, lz =  820, look_yaw =   90, pitch = -35 },
    { label = "010_Ext_Sail_VLS_Bank",      lx =  2350, ly =  -550, lz =  880, look_yaw =  135, pitch = -35 },
    { label = "011_Ext_Top_FullLength",     lx =  3000, ly =     0, lz = 3600, look_yaw =    0, pitch = -85 },
    { label = "012_Ext_Stern34_Port",       lx =  7300, ly = -1800, lz =  650, look_yaw =  148, pitch = -10 },
    { label = "013_Ext_Stern34_Stbd",       lx =  7300, ly =  1800, lz =  650, look_yaw = -148, pitch = -10 },
    { label = "014_Ext_Stern_PumpJet",      lx =  7100, ly =     0, lz =   50, look_yaw =  180, pitch =  -2 },
    { label = "015_Ext_Belly_DryDock_Wide", lx =  4200, ly = -1400, lz = -950, look_yaw =   35, pitch =  22 },
    { label = "016_Ext_Belly_DryDock_Under",lx =  5150, ly =     0, lz = -820, look_yaw =    0, pitch =  72 },

    -- === 2. COMP 1 AR BRIDGE UPPER & LOWER (16 shots: 017..032) ===
    { label = "017_C1U_AR_Dome_Wide",       lx =   560, ly =    85, lz =  182, look_yaw =  172, pitch =  -4 },
    { label = "018_C1U_AR_Dome_Center",     lx =   365, ly =     0, lz =  178, look_yaw =  180, pitch =   0 },
    { label = "019_C1U_AR_Dome_Port",       lx =   420, ly =   110, lz =  175, look_yaw = -145, pitch =  -2 },
    { label = "020_C1U_AR_Dome_Stbd",       lx =   420, ly =  -110, lz =  175, look_yaw =  145, pitch =  -2 },
    { label = "021_C1U_Helm_Chair_Close",   lx =   520, ly =   -85, lz =  172, look_yaw =  155, pitch = -18 },
    { label = "022_C1U_Port_SubConsole",    lx =   510, ly =    60, lz =  165, look_yaw = -115, pitch = -16 },
    { label = "023_C1U_Stbd_SubConsole",    lx =   510, ly =   -60, lz =  165, look_yaw =  115, pitch = -16 },
    { label = "024_C1U_Ceiling_Soffit",     lx =   480, ly =     0, lz =  140, look_yaw =  180, pitch =  38 },
    { label = "025_C1U_Floor_Walkway",      lx =   420, ly =     0, lz =  170, look_yaw =    0, pitch = -35 },
    { label = "026_C1U_AftDoor_Closed",     lx =   460, ly =     0, lz =  160, look_yaw =    0, pitch =  -4, door_test = "close" },
    { label = "027_C1U_AftDoor_AutoOpen",   lx =   690, ly =     0, lz =  155, look_yaw =    0, pitch =  -4, door_test = "open_800" },
    { label = "028_C1U_Ladder_Well_Down",   lx =   620, ly =   -80, lz =  150, look_yaw =   35, pitch = -42 },
    { label = "029_C1L_DiagBay_Fwd",        lx =   580, ly =     0, lz = -105, look_yaw =  180, pitch =  -6 },
    { label = "030_C1L_BowAirlock_Hatch",   lx =   460, ly =     0, lz = -100, look_yaw =  180, pitch = -28 },
    { label = "031_C1L_Port_Wall_Tex",      lx =   520, ly =    80, lz = -105, look_yaw =  -90, pitch =   0 },
    { label = "032_C1L_Aft_Bulkhead",       lx =   420, ly =     0, lz = -105, look_yaw =    0, pitch =  -4 },

    -- === 3. COMP 2 TORPEDO CATHEDRAL UPPER & LOWER (14 shots: 033..046) ===
    { label = "033_C2U_Fwd_D08_Open",       lx =  1020, ly =     0, lz =  145, look_yaw =  180, pitch =  -4, door_test = "open_800" },
    { label = "034_C2U_Fwd_Wide",           lx =  1420, ly =     0, lz =  150, look_yaw =  180, pitch =  -5 },
    { label = "035_C2U_Aft_Wide",           lx =   960, ly =     0, lz =  150, look_yaw =    0, pitch =  -5 },
    { label = "036_C2U_Port_TorpRack",      lx =  1200, ly =    95, lz =  135, look_yaw =  -90, pitch =  -6 },
    { label = "037_C2U_Stbd_TorpRack",      lx =  1200, ly =   -95, lz =  135, look_yaw =   90, pitch =  -6 },
    { label = "038_C2U_Ceiling_Lights",     lx =  1200, ly =     0, lz =  135, look_yaw =    0, pitch =  35 },
    { label = "039_C2U_Aft_D16_AutoOpen",   lx =  1460, ly =     0, lz =  145, look_yaw =    0, pitch =  -4, door_test = "open_1600" },
    { label = "040_C2L_Fwd_Revolvers",      lx =  1420, ly =     0, lz = -110, look_yaw =  180, pitch =  -6 },
    { label = "041_C2L_Aft_Revolvers",      lx =  1020, ly =     0, lz = -110, look_yaw =    0, pitch =  -6 },
    { label = "042_C2L_Port_Tubes_Close",   lx =  1200, ly =    75, lz = -110, look_yaw =  -90, pitch =  -4 },
    { label = "043_C2L_Stbd_Tubes_Close",   lx =  1200, ly =   -75, lz = -110, look_yaw =   90, pitch =  -4 },
    { label = "044_C2L_Deck_Grate",         lx =  1200, ly =     0, lz =  -95, look_yaw =    0, pitch = -35 },
    { label = "045_C2L_D16L_Door_Open",     lx =  1460, ly =     0, lz = -110, look_yaw =    0, pitch =  -4, door_test = "open_1600L" },
    { label = "046_C2L_Ladder_Up",          lx =  1320, ly =    40, lz = -110, look_yaw =  -60, pitch =  28 },

    -- === 4. COMP 3 TACTICAL, RETRACTABLE SAIL LADDER, SCANNER & AI (16 shots: 047..062) ===
    { label = "047_C3U_SailLadder_Stowed",  lx =  1980, ly =     0, lz =  145, look_yaw =  180, pitch =   8, sail_ladder = "stow" },
    { label = "048_C3U_SailLadder_Deploy",  lx =  1980, ly =     0, lz =  145, look_yaw =  180, pitch =   8, sail_ladder = "deploy" },
    { label = "049_C3U_SailHatch_Up",       lx =  1815, ly =     0, lz =  130, look_yaw =    0, pitch =  72, sail_ladder = "deploy" },
    { label = "050_C3U_Upper_Fwd",          lx =  2250, ly =     0, lz =  148, look_yaw =  180, pitch =  -6, sail_ladder = "stow" },
    { label = "051_C3U_Upper_Aft",          lx =  1760, ly =     0, lz =  148, look_yaw =    0, pitch =  -6 },
    { label = "052_C3U_Port_Wall",          lx =  2050, ly =   100, lz =  145, look_yaw =  -90, pitch =  -4 },
    { label = "053_C3U_Stbd_Wall",          lx =  2050, ly =  -100, lz =  145, look_yaw =   90, pitch =  -4 },
    { label = "054_C3U_Aft_D24_AutoOpen",   lx =  2280, ly =     0, lz =  145, look_yaw =    0, pitch =  -4, door_test = "open_2400" },
    { label = "055_C3L_Scanner_Table",      lx =  1840, ly =     0, lz = -105, look_yaw =    0, pitch = -14 },
    { label = "056_C3L_NEONCAT_AI_Core",    lx =  2020, ly =   -60, lz = -105, look_yaw =   35, pitch =  -4 },
    { label = "057_C3L_Fab_Upgrade",        lx =  2350, ly =     0, lz = -105, look_yaw =  180, pitch =  -6 },
    { label = "058_C3L_DNA_CryoBay",        lx =  2100, ly =    75, lz = -105, look_yaw =  -80, pitch =  -6 },
    { label = "059_C3L_Port_Console",       lx =  2050, ly =    90, lz = -105, look_yaw =  -90, pitch =  -8 },
    { label = "060_C3L_Stbd_Console",       lx =  2050, ly =   -90, lz = -105, look_yaw =   90, pitch =  -8 },
    { label = "061_C3L_Floor_Ceiling",      lx =  2050, ly =     0, lz = -110, look_yaw =    0, pitch =  26 },
    { label = "062_C3L_D24L_AutoOpen",      lx =  2280, ly =     0, lz = -105, look_yaw =    0, pitch =  -4, door_test = "open_2400L" },

    -- === 5. COMP 4 KUKA 44-LOCKER LOGISTICS WAREHOUSE (14 shots: 063..076) ===
    { label = "063_C4U_Gantry_Aft",         lx =  2650, ly =     0, lz =  148, look_yaw =    0, pitch =  -6 },
    { label = "064_C4U_Gantry_Fwd",         lx =  3650, ly =     0, lz =  148, look_yaw =  180, pitch =  -6 },
    { label = "065_C4U_Gantry_Down",        lx =  3100, ly =     0, lz =  150, look_yaw =    0, pitch = -32 },
    { label = "066_C4U_Port_Catwalk",       lx =  3100, ly =  -150, lz =  145, look_yaw =    0, pitch =  -6 },
    { label = "067_C4U_Stbd_Catwalk",       lx =  3100, ly =   150, lz =  145, look_yaw =    0, pitch =  -6 },
    { label = "068_C4U_D40_Stbd_AutoOpen",  lx =  3860, ly =   235, lz =  145, look_yaw =    0, pitch =  -4, door_test = "open_4000" },
    { label = "069_C4L_KUKA_Aft_Wide",      lx =  2650, ly =     0, lz = -105, look_yaw =    0, pitch =  -4 },
    { label = "070_C4L_KUKA_Fwd_Wide",      lx =  3650, ly =     0, lz = -105, look_yaw =  180, pitch =  -4 },
    { label = "071_C4L_KUKA_Arm_Close",     lx =  3020, ly =   -55, lz = -100, look_yaw =   25, pitch =   8 },
    { label = "072_C4L_BayA_Lockers",       lx =  2800, ly =   -60, lz = -105, look_yaw =   75, pitch =  -4 },
    { label = "073_C4L_BayB_Lockers",       lx =  3150, ly =    60, lz = -105, look_yaw =  -75, pitch =  -4 },
    { label = "074_C4L_BayC_Lockers",       lx =  3500, ly =   -60, lz = -105, look_yaw =   75, pitch =  -4 },
    { label = "075_C4L_Floor_ZeroZFight",   lx =  3150, ly =     0, lz =  -95, look_yaw =    0, pitch = -38 },
    { label = "076_C4L_Ceiling_Rail",       lx =  3150, ly =     0, lz = -110, look_yaw =    0, pitch =  36 },

    -- === 6. COMP 5 LIQUID-METAL REACTOR (STRICTLY 2700K AMBER, ZERO BLUE!) (14 shots: 077..090) ===
    { label = "077_C5U_Reactor_AftCenter",  lx =  4680, ly =     0, lz =  155, look_yaw =  180, pitch =  -6 },
    { label = "078_C5U_Reactor_FwdStbd",    lx =  4080, ly =   210, lz =  145, look_yaw =   25, pitch = -10 },
    { label = "079_C5U_Reactor_FwdPort",    lx =  4080, ly =  -210, lz =  145, look_yaw =  -25, pitch = -10 },
    { label = "080_C5U_Reactor_MidStbd",    lx =  4350, ly =   230, lz =  145, look_yaw =  -90, pitch =  -8 },
    { label = "081_C5U_Reactor_MidPort",    lx =  4350, ly =  -230, lz =  145, look_yaw =   90, pitch =  -8 },
    { label = "082_C5U_Reactor_AftStbd",    lx =  4650, ly =   200, lz =  150, look_yaw =  150, pitch =  -8 },
    { label = "083_C5U_Reactor_AftPort",    lx =  4650, ly =  -200, lz =  150, look_yaw = -150, pitch =  -8 },
    { label = "084_C5U_Aft_PMS_Console",    lx =  4520, ly =     0, lz =  148, look_yaw =    0, pitch = -14 },
    { label = "085_C5U_Sphere_Crown_Up",    lx =  4620, ly =     0, lz =  140, look_yaw =  180, pitch =  25 },
    { label = "086_C5U_D48_DryDockDoor",    lx =  4680, ly =     0, lz =  148, look_yaw =    0, pitch =  -4, door_test = "open_4800" },
    { label = "087_C5L_Under_Reactor_Fwd",  lx =  4080, ly =   160, lz = -115, look_yaw =   25, pitch =  14 },
    { label = "088_C5L_Under_Reactor_Aft",  lx =  4620, ly =     0, lz = -115, look_yaw =  180, pitch =  16 },
    { label = "089_C5L_HeatExchanger_Port", lx =  4350, ly =  -180, lz = -115, look_yaw =   80, pitch =   4 },
    { label = "090_C5L_HeatExchanger_Stbd", lx =  4350, ly =   180, lz = -115, look_yaw =  -80, pitch =   4 },

    -- === 7. COMP 6 FULL-HEIGHT FLOOD/DRAIN DRY DOCK (14 shots: 091..104) ===
    { label = "091_C6_DryDock_Fwd_Wide",    lx =  5420, ly =     0, lz =  145, look_yaw =  180, pitch = -10 },
    { label = "092_C6_DryDock_Aft_Well",    lx =  4920, ly =     0, lz =  150, look_yaw =    0, pitch = -16 },
    { label = "093_C6_Sign_06S_Readable",   lx =  5050, ly =     0, lz =  160, look_yaw =  180, pitch =   8 },
    { label = "094_C6_SpareRack_OnlyOne",   lx =  5180, ly =  -110, lz =  145, look_yaw = -135, pitch =  -8 },
    { label = "095_C6_Port_Walkway",        lx =  5150, ly =  -210, lz =  145, look_yaw =    0, pitch =  -8 },
    { label = "096_C6_Stbd_Walkway",        lx =  5150, ly =   210, lz =  145, look_yaw =    0, pitch =  -8 },
    { label = "097_C6_Belly_Well_Floor",    lx =  5200, ly =     0, lz =  -95, look_yaw =    0, pitch = -20 },
    { label = "098_C6_Well_Looking_Up",     lx =  5200, ly =     0, lz =  -95, look_yaw =  180, pitch =  38 },
    { label = "099_C6_ClampArms_Close",     lx =  5020, ly =   120, lz =  130, look_yaw =  -30, pitch = -24 },
    { label = "100_C6_Umbilical_Ceiling",   lx =  5180, ly =     0, lz =  135, look_yaw =    0, pitch =  32 },
    { label = "101_C6_Control_Console",     lx =  5120, ly =   160, lz =  145, look_yaw =  -65, pitch = -15 },
    { label = "102_C6_Aft_Bulkhead_Stern",  lx =  5220, ly =     0, lz =  145, look_yaw =    0, pitch =  -4 },
    { label = "103_C6_Flooded_State",       lx =  4920, ly =     0, lz =  150, look_yaw =    0, pitch = -18, drydock = "flood" },
    { label = "104_C6_BH56_Lockdown_Check", lx =  4980, ly =     0, lz =  150, look_yaw =  180, pitch =  -4, drydock = "flood" },
}

local function stage_qa_scene(alfa, st)
    if st.door_test == "close" then
        alfa.fx:update_auto_doors(0.05, { X = 100, Y = 0, Z = 115 })
    elseif st.door_test == "open_800" then
        alfa.fx:update_auto_doors(0.05, { X = 800, Y = 0, Z = 115 })
    elseif st.door_test == "open_1600" then
        alfa.fx:update_auto_doors(0.05, { X = 1600, Y = 0, Z = 115 })
    elseif st.door_test == "open_1600L" then
        alfa.fx:update_auto_doors(0.05, { X = 1600, Y = 0, Z = -145 })
    elseif st.door_test == "open_2400" then
        alfa.fx:update_auto_doors(0.05, { X = 2400, Y = 0, Z = 115 })
    elseif st.door_test == "open_2400L" then
        alfa.fx:update_auto_doors(0.05, { X = 2400, Y = 0, Z = -145 })
    elseif st.door_test == "open_4000" then
        alfa.fx:update_auto_doors(0.05, { X = 4000, Y = 235, Z = 115 })
    elseif st.door_test == "open_4800" then
        alfa.fx:update_auto_doors(0.05, { X = 4800, Y = 0, Z = 115 })
    end

    if st.sail_ladder and alfa.fx and #(alfa.fx.sail_ladders or {}) > 0 then
        local sl = alfa.fx.sail_ladders[1]
        sl.deployed = (st.sail_ladder == "deploy")
        sl.target_z_off = sl.deployed and 0.0 or 195.0
        sl.cur_z_off = sl.target_z_off
        if sl.comp and sl.comp:IsValid() then
            sl.comp:K2_SetRelativeLocation({ X = sl.base_loc.X, Y = sl.base_loc.Y, Z = sl.base_loc.Z + sl.cur_z_off }, false, {}, true)
        end
    end

    if st.drydock == "flood" and alfa.drydock then
        if alfa.drydock.state == "DRY_EMPTY" then
            alfa.drydock:request_open_for_entry()
        end
        alfa.drydock.water_level = 0.85
        alfa.drydock.belly_doors_open = true
        alfa.drydock.bulkhead_56_locked = true
        alfa.fx:tick(0.05)
    end
end

function Tour100.run(alfa, spawn_fn)
    if alfa.tour_session then return false, "A tour is already active" end
    if not (alfa.sub_actor and alfa.sub_actor:IsValid()) then spawn_fn() end
    local session, reason = TourSession.start(alfa, "qa104", true)
    if not session then return false, reason end

    local out_dir = "./ALFA705_QA/tour"
    local ok, error_text = pcall(os.execute, 'mkdir "./ALFA705_QA/tour" 2>nul')
    if not ok then session:close(tostring(error_text)); return false, tostring(error_text) end
    local idx = 1
    local function move()
        local stop=Tour100.STOPS[idx]
        stage_qa_scene(alfa,stop)
        session:place(stop,local_to_world)
        session:schedule(350,function()
            local file=out_dir.."/"..stop.label..".png"
            session:shot('HighResShot 1280x720 filename="' .. file .. '"')
            idx=idx+1
            if idx<=#Tour100.STOPS then
                session:schedule(350,move)
            else
                session:schedule(350,function()
                    session:close()
                    if not session.cleaned then return end
                    local f=io.open(require("qa_mode").directory().."TOUR100_DONE.txt","w")
                    if f then f:write("DONE "..tostring(#Tour100.STOPS).."\n"); f:close() end
                    print("[ALFA-705][TOUR100] COMPLETE! "..tostring(#Tour100.STOPS).." screenshots requested.")
                end)
            end
        end)
    end
    if not session:schedule(350,move) then return false, "Camera timer unavailable" end
    return true
end

return Tour100
