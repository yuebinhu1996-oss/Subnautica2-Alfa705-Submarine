-- ALFA-705 Automated 28-Viewpoint (4x) 1080p In-Game Exterior & Interior QA Screenshot Tour
-- Covers all 5 exterior angles + all 6 compartments (upper & lower decks, consoles, lockers, reactor, dry dock)
-- Designed for comprehensive visual inspection by subagent 'hydrogen'.

local TourShots = {}

local TourSession = require("tour_session")

local function local_to_world(sub_loc, yaw_deg, lx, ly, lz)
    local rad = math.rad(yaw_deg)
    local wx = sub_loc.X + lx * math.cos(rad) - ly * math.sin(rad)
    local wy = sub_loc.Y + lx * math.sin(rad) + ly * math.cos(rad)
    local wz = sub_loc.Z + lz
    return { X = wx, Y = wy, Z = wz }
end

TourShots.STOPS = {
    -- === EXTERIOR (5 angles) ===
    { label = "01_Ext_Bow34_Hero",         lx = -1100.0, ly = -2300.0, lz =  820.0, look_yaw =  46.0, pitch = -12.0 },
    { label = "02_Ext_Starboard_Broadside",lx =  3000.0, ly =  3600.0, lz =  350.0, look_yaw = -90.0, pitch =  -4.0 },
    { label = "03_Ext_Stern34_PumpJets",   lx =  7300.0, ly = -1800.0, lz =  650.0, look_yaw = 148.0, pitch = -10.0 },
    { label = "04_Ext_Dorsal_Sail_VLS",    lx =   900.0, ly = -1200.0, lz = 1350.0, look_yaw =  38.0, pitch = -28.0 },
    { label = "05_Ext_Belly_DryDock",      lx =  4200.0, ly = -1400.0, lz = -950.0, look_yaw =  35.0, pitch =  22.0 },

    -- === COMP 1: AR BRIDGE UPPER & LOWER (5 angles) ===
    { label = "06_Comp1_AR_Dome_Wide",     lx =   560.0, ly =    85.0, lz =  182.0, look_yaw = 172.0, pitch =  -4.0 },
    { label = "07_Comp1_AR_Dome_Center",   lx =   365.0, ly =     0.0, lz =  178.0, look_yaw = 180.0, pitch =   0.0 },
    { label = "08_Comp1_Helm_Consoles",    lx =   460.0, ly =   -90.0, lz =  175.0, look_yaw = 158.0, pitch = -20.0 },
    { label = "09_Comp1_Bridge_AftDoor",   lx =   260.0, ly =     0.0, lz =  160.0, look_yaw =   0.0, pitch =  -4.0 },
    { label = "10_Comp1_Lower_DiagBay",    lx =   540.0, ly =     0.0, lz = -105.0, look_yaw = 180.0, pitch =  -8.0 },

    -- === COMP 2: TORPEDO CATHEDRAL (4 angles) ===
    { label = "11_Comp2_Torp_Forward",     lx =  1420.0, ly =     0.0, lz =  145.0, look_yaw = 180.0, pitch =  -4.0 },
    { label = "12_Comp2_Torp_Aft",         lx =   980.0, ly =     0.0, lz =  145.0, look_yaw =   0.0, pitch =  -4.0 },
    { label = "13_Comp2_Torp_PortRack",    lx =  1200.0, ly =    95.0, lz =  135.0, look_yaw = -90.0, pitch =  -6.0 },
    { label = "14_Comp2_Lower_Revolvers",  lx =  1050.0, ly =     0.0, lz = -110.0, look_yaw =   0.0, pitch =  -4.0 },

    -- === COMP 3: TACTICAL, SCANNER & AI CORE (4 angles) ===
    { label = "15_Comp3_Upper_Scanner",    lx =  1820.0, ly =     0.0, lz =  145.0, look_yaw =   0.0, pitch =  -8.0 },
    { label = "16_Comp3_Upper_Aft",        lx =  2350.0, ly =     0.0, lz =  145.0, look_yaw = 180.0, pitch =  -6.0 },
    { label = "17_Comp3_Lower_AI_Core",    lx =  1920.0, ly =     0.0, lz = -105.0, look_yaw =   0.0, pitch =  -3.0 },
    { label = "18_Comp3_Lower_FabUpgrade", lx =  2380.0, ly =     0.0, lz = -105.0, look_yaw = 180.0, pitch =  -5.0 },

    -- === COMP 4: KUKA 44-LOCKER LOGISTICS & DNA CRYO (4 angles) ===
    { label = "19_Comp4_Upper_Gantry",     lx =  2750.0, ly =     0.0, lz =  145.0, look_yaw =   0.0, pitch =  -6.0 },
    { label = "20_Comp4_Lower_KUKA_Aft",   lx =  2750.0, ly =     0.0, lz = -105.0, look_yaw =   0.0, pitch =  -4.0 },
    { label = "21_Comp4_Lower_KUKA_Fwd",   lx =  3450.0, ly =     0.0, lz = -105.0, look_yaw = 180.0, pitch =  -4.0 },
    { label = "22_Comp4_Lower_LockerClose",lx =  3100.0, ly =   -60.0, lz = -105.0, look_yaw =  65.0, pitch =  -2.0 },

    -- === COMP 5: LIQUID-METAL REACTOR (ZERO BLUE GLOW) (3 angles) ===
    { label = "23_Comp5_Reactor_AftView",  lx =  4680.0, ly =     0.0, lz =  155.0, look_yaw = 180.0, pitch =  -6.0 },
    { label = "24_Comp5_Reactor_FwdView",  lx =  4120.0, ly =   190.0, lz =  145.0, look_yaw =  25.0, pitch = -10.0 },
    { label = "25_Comp5_Reactor_Catwalk",  lx =  4650.0, ly =   195.0, lz =  155.0, look_yaw = 165.0, pitch = -10.0 },

    -- === COMP 6: FLOOD/DRAIN DRY DOCK HANGAR (3 angles) ===
    { label = "26_Comp6_DryDock_Forward",  lx =  5140.0, ly =     0.0, lz =  135.0, look_yaw = 180.0, pitch = -14.0 },
    { label = "27_Comp6_DryDock_AftWell",  lx =  4920.0, ly =     0.0, lz =  145.0, look_yaw =   0.0, pitch = -18.0 },
    { label = "28_Comp6_DryDock_SpareRack",lx =  5180.0, ly =  -110.0, lz =  145.0, look_yaw = -135.0, pitch = -8.0 },
}

function TourShots.run_tour(alfa, spawn_fn, on_complete_fn)
    if alfa.tour_session then return false, "A tour is already active" end
    if (not alfa.sub_actor or not alfa.sub_actor:IsValid()) and spawn_fn then spawn_fn() end
    local mode = spawn_fn and "qa28" or "interactive"
    local session, reason = TourSession.start(alfa, mode, false)
    if not session then return false, reason end
    local idx = 1
    local total = #TourShots.STOPS
    local function move()
        local stop = TourShots.STOPS[idx]
        session:place(stop,local_to_world)
        session:schedule(450,function()
            session:shot("HighResShot 1920x1080")
            print(string.format("[ALFA-705][TOUR] Requested %d/%d: %s", idx,total,stop.label))
            idx=idx+1
            if idx<=total then
                session:schedule(1750,move)
            else
                -- HighResShot is a request for a subsequent rendered frame.
                session:schedule(on_complete_fn and 1800 or 450,function()
                    session:close("28-view tour finished.")
                    if on_complete_fn and session.cleaned and session:has_context() then on_complete_fn() end
                end)
            end
        end)
    end
    if not session:schedule(1500,move) then return false, "Camera timer unavailable" end
    return true
end

function TourShots.toggle(alfa)
    local active = alfa.tour_session
    if active then
        if active.mode ~= "interactive" then return false, "An isolated QA tour is active" end
        active:close("Tour cancelled.")
        return true
    end
    if alfa.pilot and alfa.pilot.active then return false, "Leave the command chair before touring" end
    return TourShots.run_tour(alfa)
end

return TourShots
