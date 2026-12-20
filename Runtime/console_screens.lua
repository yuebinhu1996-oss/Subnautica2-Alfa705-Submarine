-- Live readouts occupy audited screen faces; source textures remain as the panel artwork.
local Screens = {}
local HullNameplates = require("hull_nameplates")
local ReactorMonitor = require("reactor_monitor")
local Diagnostics = require("station_diagnostics")
local StationVisuals = require("station_visuals")
local Clearance = require("helm_clearance")

local panels = {
    {"helm_console","helm_speed",269.4974,61.0539,107.5791,0.60182,0,0.79864,5.1},
    {"helm_console","helm_power",269.4974,61.0539,107.5791,0.60182,0,0.79864,5.1},
    {"bridge_subconsole","weapons",465.583,-139.755,106.861,0.48411,-0.21554,0.84805,2.7},
    {"bridge_subconsole","weapons",450.453,-173.739,106.861,0.48411,-0.21554,0.84805,2.7},
    {"bridge_subconsole","scanner",465.583,139.755,106.861,0.48411,0.21554,0.84805,2.7},
    {"bridge_subconsole","scanner",450.453,173.739,106.861,0.48411,0.21554,0.84805,2.7},
    {"paint_terminal","paint",786.9,-205,147.4,-1,0,0,3.3},
    {"diag_holotable","diagnostics",742,155,97.35,0,0,1,2.2},
    -- Static face already carries labels; detailed state lives in the terminal.
    -- {"ammo_terminal","weapons",912.96,-202.647,142.055,-0.31245,0.85845,0.40674,3.1},
    {"ai_serverrack","ai",2345.719,-192.416,-123.137,-0.49513,0.8576,-0.13917,3.1},
    {"upgrade_console8","upgrades",1715,262.8,-75.6,0,-0.98481,-0.17365,4.1},
    {"dna_cryobay","dna",2060.6,231.1,-114.6,-0.40673,-0.91355,0,3.1},
    {"custom_fabricator","fabrication",2065.153,-227.636,-113.4,-0.61566,0.78801,0,3.1},
    {"logistics_masterterm","logistics",2490,234.81,-115.795,0,-0.96126,0.27564,4.6},
    {"reactor_aftconsole","reactor",4675.525,-155,115.703,0.87462,0,0.48482,2.5},
    {"reactor_radmonitor","dosimetry",4022.1,-305,137.9,0.99255,0,-0.12187,1.9},
    {"drydock_buildconsole","dock_build",5388.027,19.499,107.757,0.92865,0,0.37096,2.5},
    {"drydock_buildconsole","dock_water",5388.027,-19.501,107.757,0.92865,0,0.37096,2.5},
}
for _,panel in ipairs(panels) do require("layout").panel(panel) end


-- Keep the two telemetry rows above the port display, clear of its printed controls.
-- Distances follow the display's upward tangent in centimetres.
local helm_row_cm = {helm_speed=27, helm_power=34.5}
local function helm_power_color(value)
    if value:find("LOW",1,true)==1 then return {R=255,G=192,B=78,A=255} end
    if value=="BAT 0%" then return {R=255,G=112,B=105,A=255} end
    if value=="BAT N/A" then return {R=180,G=195,B=205,A=255} end
    return {R=236,G=251,B=255,A=255}
end
local function helm_battery(power)
    local soc=type(power)=="table" and power.battery_soc_pct
    if type(soc)~="number" or soc~=soc or soc<0 or soc>100 then return "BAT N/A" end
    if soc==0 then return "BAT 0%" end
    if soc<1 then return "LOW <1%" end
    if soc<=10 then return string.format("LOW %.0f%%",soc) end
    if soc>99 and soc<100 then return "BAT >99%" end
    return string.format("BAT %.0f%%",soc)
end

function Screens.readouts(alfa)
    local power = alfa.pms:get_telemetry()
    local helm = alfa.propulsion:get_telemetry()
    local ammo = alfa.weapons:get_telemetry()
    local cargo = alfa.logistics:get_telemetry()
    local dock = alfa.drydock:get_telemetry()
    local tactical = alfa.tactical
    local installed = 0
    for i=1,8 do
        if tactical.upgrade_slots[i] then installed=installed+1 end
    end
    local speed = helm.vel_cms
    local build = alfa.drydock:vehicle_build_readout()
    if dock.docked_vehicle then
        build = string.format("CHARGE %.0f%%",dock.docked_charge_pct)
    end
    local reactor = ReactorMonitor.aft_readout(power)
    return {
        helm_speed=string.format("G%d  %.1f M/S",helm.gear,math.sqrt(speed.X^2+speed.Y^2+speed.Z^2)/100),
        helm_power=helm_battery(power),
        weapons=string.format("%s  %d/%d",ammo.selected_type,ammo.selected_count,ammo.total_torpedoes),
        scanner=tactical:scanner_readout(),
        paint="SHIP " .. HullNameplates.current(alfa.fx),
        diagnostics=Diagnostics.readout(alfa.fx and alfa.fx.diagnostics_page, power, dock),
        power=string.format("BAT %.0f%% / LOAD %.0f E/S",power.battery_soc_pct,power.total_load_es),
        ai=string.format("BAT %.0f%% / %s",power.battery_soc_pct,tactical:scanner_readout()),
        upgrades=string.format("MODULES %d/8",installed),
        dna=string.format("DNA SAMPLES %d",cargo.dna_samples),
        fabrication=alfa.logistics:queue_line(false),
        logistics=string.format("ALFA STOCK %d / %d JOBS",cargo.total_stored_items,cargo.active_jobs),
        reactor=reactor,
        dosimetry=ReactorMonitor.readout(alfa.fx and alfa.fx.reactor_monitor_page,power,alfa.pms.fuel_rod_max),
        dock_build=build,
        dock_water=string.format("WATER %.0f%%",dock.water_level*100),
    }
end

local function valid(object)
    return object and object:IsValid()
end

-- Dedicated non-interactive readout above the port propulsion display.
local clearance_pos={X=255.12,Y=53.05,Z=104.20}
local clearance_rot={Pitch=25,Yaw=0,Roll=0}
local function destroy_clearance(fx)
    local panel=fx.helm_clearance_panel
    fx.helm_clearance_panel=nil
    if not panel or not panel.actor then return end
    pcall(function()
        if valid(panel.actor) then panel.actor:SetActorHiddenInGame(true) end
    end)
    pcall(function()
        if valid(panel.actor) then panel.actor:K2_DestroyActor() end
    end)
end

local function owned_front_capture(alfa,state)
    local ok,matches=pcall(function()
        local hull,camera,target=alfa.sub_actor,alfa.ar_capture_actor,alfa.ar_render_target
        return valid(hull) and hull:GetAddress()==state.hull and hull:GetWorld():GetAddress()==state.world
            and valid(camera) and camera:GetWorld():GetAddress()==state.world
            and camera:GetAttachParentActor():GetAddress()==state.hull
            and valid(target) and valid(camera.CaptureComponent2D)
            and camera.CaptureComponent2D.TextureTarget:GetAddress()==target:GetAddress()
    end)
    return ok and matches==true
end

local function sync_clearance(fx,state,text)
    local panel=fx.helm_clearance_panel
    if panel and (not state or panel.seat~=state.seat or panel.world~=state.world or panel.hull~=state.hull) then
        destroy_clearance(fx)
        panel=nil
    end
    if not state then return end
    if not fx.helm_clearance_available then state.display="unavailable";return end
    if not owned_front_capture(fx.alfa,state) then
        if panel then destroy_clearance(fx) end
        state.display="capture-unverified"
        return
    end
    if not panel then
        panel={seat=state.seat,world=state.world,hull=state.hull}
        fx.helm_clearance_panel=panel
        local ok=pcall(function()
            local hull=fx.alfa.sub_actor
            local class=StaticFindObject("/Script/Engine.TextRenderActor")
            local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
            if not (valid(hull) and valid(class) and valid(mathlib)) then error("clearance class unavailable") end
            local frame=hull:GetTransform()
            local actor=hull:GetWorld():SpawnActor(class,mathlib:TransformLocation(frame,clearance_pos),
                mathlib:TransformRotation(frame,clearance_rot))
            panel.actor=actor
            assert(valid(actor),"clearance actor unavailable")
            actor:SetActorHiddenInGame(true)
            actor:SetActorEnableCollision(false)
            local display=actor.TextRender
            assert(valid(display),"clearance text unavailable")
            assert(display:GetOwner():GetAddress()==actor:GetAddress(),"clearance text has foreign owner")
            display:SetHiddenInSceneCapture(true)
            local hidden,main=display.bHiddenInSceneCapture,display.bRenderInMainPass
            assert((hidden==true or hidden==1) and (main==true or main==1),
                "clearance capture-only exclusion failed readback")
            display:SetMobility(2)
            display:SetWorldSize(5)
            display:SetHorizontalAlignment(1)
            display:SetTextRenderColor({R=220,G=248,B=255,A=255})
            assert(actor:K2_AttachToActor(hull,FName("None"),1,1,1,false),"clearance attach failed")
            actor:K2_SetActorRelativeLocation(clearance_pos,false,{},true)
            actor:K2_SetActorRelativeRotation(clearance_rot,false,{},true)
            local at=mathlib:InverseTransformLocation(frame,actor:K2_GetActorLocation())
            local front=mathlib:InverseTransformDirection(frame,actor:GetActorForwardVector())
            local up=mathlib:InverseTransformDirection(frame,actor:GetActorUpVector())
            assert(math.abs(at.X-clearance_pos.X)<0.75 and math.abs(at.Y-clearance_pos.Y)<0.75
                and math.abs(at.Z-clearance_pos.Z)<0.75 and front.X>0.90 and front.Z>0.41
                and math.abs(front.Y)<0.015 and up.Z>0.90 and math.abs(up.Y)<0.015,
                "clearance actor pose failed readback")
        end)
        if not ok then
            destroy_clearance(fx)
            panel.actor=nil
            panel.failed=true
            fx.helm_clearance_panel=panel
        end
    end
    if panel.failed then state.display="unavailable";return end

    local value=type(state.line1)=="string" and type(state.line2)=="string" and state.line1.."\n"..state.line2
    if value and value~=panel.last then
        panel.fit,panel.size=false,nil
        local ok=pcall(function()
            local actor=panel.actor
            actor:SetActorHiddenInGame(true)
            local display=actor.TextRender
            display:K2_SetText(text(value))
            local dimensions=display:GetTextLocalSize()
            local y,z=dimensions.Y,dimensions.Z
            if type(y)~="number" or type(z)~="number" then return end
            panel.size=("%.2f,%.2f"):format(y,z)
            if y>0 and y<=52 and z>0 and z<=13 then
                actor:SetActorHiddenInGame(false)
                panel.fit=true
            end
        end)
        if not ok then panel.fit=false end
        panel.last=value
    elseif not value and panel.last then
        pcall(function() panel.actor:SetActorHiddenInGame(true) end)
        panel.fit,panel.last,panel.size=false,nil,nil
    end
    state.fit,state.size=panel.fit==true,panel.size
    state.display=state.fit and "shown" or "hidden"
end

function Screens.cleanup(fx)
    StationVisuals.cleanup(fx)
    destroy_clearance(fx)
    fx.helm_clearance_available=nil
    for _, panel in ipairs(fx.live_console_screens or {}) do
        pcall(function()
            if valid(panel.actor) then panel.actor:K2_DestroyActor() end
        end)
    end
    fx.live_console_screens, fx.live_console_elapsed = {}, 0
    fx.reactor_monitor_page = nil
    fx.helm_clearance = nil
end

-- Positions are in each moving leaf's own centimetre frame. Sampled from the
-- authored Door Stencil UV centre; 0.8 cm stand-off clears the curved skin.
local door_marks = {
    {side="port",label="06-P / DRY DOCK",pos={X=277.00,Y=95.273,Z=9.399},
        normal={X=-.1824,Y=.2908,Z=.9392},up={X=0,Y=-.9553,Z=.2958}},
    {side="starboard",label="06-S / DRY DOCK",pos={X=351.00,Y=-99.273,Z=23.175},
        normal={X=-.1921,Y=-.2910,Z=.9372},up={X=0,Y=-.9550,Z=-.2966}},
}

-- The fine dark shadow is separate so the native foreground glyph remains sharp.
-- Both actors follow the same moving parent and are excluded from scene captures.
local function shadow_point(p,n,u)
    local right={X=u.Y*n.Z-u.Z*n.Y,Y=u.Z*n.X-u.X*n.Z,Z=u.X*n.Y-u.Y*n.X}
    return {X=p.X-.10*n.X-.42*u.X+.42*right.X,
            Y=p.Y-.10*n.Y-.42*u.Y+.42*right.Y,
            Z=p.Z-.10*n.Z-.42*u.Z+.42*right.Z}
end

local function mount_shadow(fx,sub,world,class,parent,component,key,p,rot,size,value,text,primary)
    local actor
    local ok, err=pcall(function()
        actor=world:SpawnActor(class,sub:K2_GetActorLocation(),sub:K2_GetActorRotation())
        assert(valid(actor),"shadow spawn")
        actor:SetActorHiddenInGame(true)
        actor:SetActorEnableCollision(false)
        local display=actor.TextRender
        assert(valid(display),"shadow text")
        display:SetMobility(2)
        display:SetHiddenInSceneCapture(true)
        display:SetWorldSize(size)
        display:SetHorizontalAlignment(1)
        display:SetVerticalAlignment(1)
        display:SetTextRenderColor({R=12,G=18,B=24,A=255})
        display:K2_SetText(text(value))
        if component then
            assert(actor:K2_AttachToComponent(parent,FName("None"),1,1,1,false),"shadow attach")
        else
            assert(actor:K2_AttachToActor(parent,FName("None"),1,1,1,false),"shadow attach")
        end
        actor:K2_SetActorRelativeLocation(p,false,{},true)
        actor:K2_SetActorRelativeRotation(rot,false,{},true)
        local at=display.RelativeLocation
        assert(math.abs(at.X-p.X)<.3 and math.abs(at.Y-p.Y)<.3 and math.abs(at.Z-p.Z)<.3,"shadow pose")
        if value~="" then actor:SetActorHiddenInGame(false) end
        table.insert(fx.live_console_screens,{actor=actor,key=key,shadow=true,primary=primary})
    end)
    if not ok then
        if actor then pcall(function() actor:SetActorHiddenInGame(true);actor:K2_DestroyActor() end) end
        print("[ALFA-CONSOLE] "..key.." shadow: "..tostring(err))
    end
end

local function mount_door_marks(fx,sub,world,class,mathlib,text)
    local dock=fx.covers and fx.covers.dock
    if not dock then return end
    for _,mark in ipairs(door_marks) do
        local actor
        local ok,reason=pcall(function()
            local leaf=dock[mark.side] and dock[mark.side].comp
            if not valid(leaf) or leaf:GetOwner():GetAddress()~=sub:GetAddress() then return end
            local n,p=mark.normal,mark.pos
            local point={X=p.X+.8*n.X,Y=p.Y+.8*n.Y,Z=p.Z+.8*n.Z}
            actor=world:SpawnActor(class,sub:K2_GetActorLocation(),sub:K2_GetActorRotation())
            assert(valid(actor),"label spawn")
            actor:SetActorHiddenInGame(true)
            actor:SetActorEnableCollision(false)
            local display=actor.TextRender
            display:SetMobility(2)
            display:SetHiddenInSceneCapture(true)
            display:SetWorldSize(4.8)
            display:SetHorizontalAlignment(1)
            display:SetVerticalAlignment(1)
            display:SetTextRenderColor({R=238,G=249,B=252,A=255})
            local value=mark.label.."\nMAX 1200M\nDRAIN 4.0s"
            display:K2_SetText(text(value))
            assert(actor:K2_AttachToComponent(leaf,FName("None"),1,1,1,false),"door attachment")
            actor:K2_SetActorRelativeLocation(point,false,{},true)
            local rot=mathlib:MakeRotFromXZ(n,mark.up)
            actor:K2_SetActorRelativeRotation(rot,false,{},true)
            local font_size
            for _,cm in ipairs({4.8,4.2,3.6}) do
                display:SetWorldSize(cm)
                local size=display:GetTextLocalSize()
                -- Reserve space for the half-centimetre shadow offset.
                if size.Y>0 and size.Y<=46.8 and size.Z>0 and size.Z<=22.8 then
                    font_size=cm
                    break
                end
            end
            assert(font_size,"label dimensions")
            local at=display.RelativeLocation
            assert(math.abs(at.X-point.X)<.3 and math.abs(at.Y-point.Y)<.3 and math.abs(at.Z-point.Z)<.3,
                "door label local transform")
            actor:SetActorHiddenInGame(false)
            local key="dock_mark_"..mark.side
            table.insert(fx.live_console_screens,{actor=actor,key=key})
            mount_shadow(fx,sub,world,class,leaf,true,key.."_shadow",
                shadow_point(point,n,mark.up),rot,font_size,value,text,nil)
            print("[ALFA-CONSOLE] "..key.." font_cm="..font_size)
        end)
        if not ok then
            if actor then pcall(function() actor:K2_DestroyActor() end) end
            print("[ALFA-CONSOLE] "..mark.side.." door mark: "..tostring(reason))
        end
    end
end


function Screens.bind(fx, sub, asset_names, text)
    if not valid(sub) then return end
    local world = sub:GetWorld()
    local class = StaticFindObject("/Script/Engine.TextRenderActor")
    local mathlib = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    if not (valid(world) and valid(class) and valid(mathlib)) then return end
    StationVisuals.bind(fx,sub,asset_names,text)
    fx.helm_clearance_available=asset_names.helm_console==true
    mount_door_marks(fx,sub,world,class,mathlib,text)
    local transform = sub:GetTransform()
    for _, def in ipairs(panels) do
        if asset_names[def[1]] then
            local actor
            local ok, err = pcall(function()
                local normal={X=def[6],Y=def[7],Z=def[8]}
                local up=math.abs(normal.Z)>0.995 and {X=-1,Y=0,Z=0} or {X=0,Y=0,Z=1}
                local pitch = normal.X*up.X + normal.Y*up.Y + normal.Z*up.Z
                local tangent={X=up.X-pitch*normal.X,Y=up.Y-pitch*normal.Y,Z=up.Z-pitch*normal.Z}
                local length=math.sqrt(tangent.X^2+tangent.Y^2+tangent.Z^2)
                local reactor_aft=def[1]=="reactor_aftconsole"
                local down_cm=reactor_aft and 7.7 or 4
                local row=helm_row_cm[def[2]]
                if row then down_cm=-row end
                -- The reactor readout sits in the lower-right dark field of the original display art.
                local right_cm=reactor_aft and 26.3 or 0
                local pos={
                    X=def[3]+normal.X-tangent.X/length*down_cm,
                    Y=def[4]+normal.Y-tangent.Y/length*down_cm-right_cm,
                    Z=def[5]+normal.Z-tangent.Z/length*down_cm,
                }
                local rot=mathlib:MakeRotFromXZ(normal,reactor_aft and tangent or up)
                actor=world:SpawnActor(class,mathlib:TransformLocation(transform,pos),
                    mathlib:TransformRotation(transform,rot))
                assert(valid(actor),"TextRenderActor unavailable")
                local display=actor.TextRender
                assert(valid(display),"TextRenderComponent unavailable")
                display:SetMobility(2)
                display:SetWorldSize(def[9])
                display:SetHorizontalAlignment(1)
                display:SetTextRenderColor((def[2]=="reactor" or def[2]=="dosimetry") and {R=255,G=195,B=115,A=255} or {R=220,G=248,B=255,A=255})
                display:K2_SetText(text(""))
                assert(actor:K2_AttachToActor(sub,FName("None"),1,1,1,false),"display attach failed")
                if row then
                    -- Explicit local pose avoids the native SpawnActor rotator ambiguity.
                    -- PilotBridge mounts this actor and the console on the same lift deck.
                    display:SetHiddenInSceneCapture(true)
                    display:SetVerticalAlignment(1)
                    actor:K2_SetActorRelativeLocation(pos,false,{},true)
                    actor:K2_SetActorRelativeRotation({Pitch=53.0,Yaw=0.0,Roll=0.0},false,{},true)
                    local actual=mathlib:InverseTransformLocation(transform,actor:K2_GetActorLocation())
                    local front=mathlib:InverseTransformDirection(transform,actor:GetActorForwardVector())
                    local upright=mathlib:InverseTransformDirection(transform,actor:GetActorUpVector())
                    assert(math.abs(actual.X-pos.X)<0.75 and math.abs(actual.Y-pos.Y)<0.75
                        and math.abs(actual.Z-pos.Z)<0.75 and math.abs(front.X-normal.X)<0.02
                        and math.abs(front.Y)<0.02 and math.abs(front.Z-normal.Z)<0.02
                        and upright.X < -0.78 and math.abs(upright.Y)<0.02 and upright.Z>0.58,
                        "helm readout pose mismatch")
                    print(string.format("[ALFA-CONSOLE] Helm %s surface pos=%.2f,%.2f,%.2f normal=%.3f,%.3f,%.3f",
                        def[2],actual.X,actual.Y,actual.Z,front.X,front.Y,front.Z))
                end
                if reactor_aft then
                    -- Solve the surface pose on the attached actor as in the game comparison.
                    local rect_up={X=-normal.Z,Y=0,Z=normal.X}
                    local world_rot=mathlib:TransformRotation(transform,mathlib:MakeRotFromXZ(normal,rect_up))
                    actor:K2_SetActorLocationAndRotation(mathlib:TransformLocation(transform,pos),world_rot,false,{},true)
                end
                if def[2] == "diagnostics" then
                    -- The horizontal screen is read from the forward aisle.
                    actor:K2_SetActorRelativeLocation({X=732.0,Y=155.0,Z=98.35},false,{},true)
                    actor:K2_SetActorRelativeRotation({Pitch=90.0,Yaw=180.0,Roll=0.0},false,{},true)
                    local n = mathlib:InverseTransformDirection(transform,actor:GetActorForwardVector())
                    local u = mathlib:InverseTransformDirection(transform,actor:GetActorUpVector())
                    assert(n.Z > 0.999 and u.X > 0.999,"diagnostic character plane does not match the screen")
                    print(string.format("[ALFA-CONSOLE] Diagnostic surface confirmed at 732,155,98.35: normal_z=%.3f text_up_x=%.3f",n.Z,u.X))
                end
                local panel={actor=actor,key=def[2]}
                table.insert(fx.live_console_screens,panel)
                if row then
                    local rect_up={X=-normal.Z,Y=0,Z=normal.X}
                    mount_shadow(fx,sub,world,class,sub,false,def[2],
                        shadow_point(pos,normal,rect_up),{Pitch=53,Yaw=0,Roll=0},def[9],"",text,panel)
                end
            end)
            if not ok then
                if actor then pcall(function() actor:K2_DestroyActor() end) end
                print("[ALFA-CONSOLE] " .. def[1] .. ": " .. tostring(err))
            end
        end
    end
end

function Screens.tick(fx, dt, text)
    StationVisuals.tick(fx,dt)
    if not fx.live_console_screens or #fx.live_console_screens==0 then return end
    fx.live_console_elapsed=(fx.live_console_elapsed or 0)+dt
    if fx.live_console_elapsed<0.25 then return end
    fx.live_console_elapsed=0
    local ready,current=pcall(Screens.readouts,fx.alfa)
    if not ready then
        if not fx.live_console_reported then
            print("[ALFA-CONSOLE] readout unavailable: " .. tostring(current))
            fx.live_console_reported=true
        end
        current={}
    else
        fx.live_console_reported=false
    end
    if fx.helm_clearance_panel then destroy_clearance(fx) end
    fx.helm_clearance=nil
    local scanner_ok, scanner = pcall(function() return fx.alfa.tactical:scanner_readout() end)
    if not scanner_ok then scanner = "SONAR NO DATA" end
    for _, panel in ipairs(fx.live_console_screens) do
        local value = current[panel.key]
        if panel.key == "scanner" then
            value = scanner
        elseif panel.key == "helm_speed" and not ready then
            value="G-  -- M/S"
        elseif panel.key == "helm_power" and not ready then
            local ok, power=pcall(function() return fx.alfa.pms:get_telemetry() end)
            value=ok and helm_battery(power) or "BAT N/A"
        elseif panel.key == "ai" and not ready then
            local ok, soc = pcall(function() return fx.alfa.pms:get_telemetry().battery_soc_pct end)
            local battery = ok and type(soc) == "number" and string.format("BAT %.0f%%",soc) or "BAT N/A"
            value = battery .. " / " .. scanner
        end
        if value and panel.key=="helm_power" and not panel.shadow and panel.color_last~=value then
            -- A failed styling call must never suppress a valid power reading.
            local color_ok=pcall(function()
                assert(valid(panel.actor) and valid(panel.actor.TextRender),"power text unavailable")
                panel.actor.TextRender:SetTextRenderColor(helm_power_color(value))
            end)
            if color_ok then panel.color_last=value end
        end
        if panel.shadow and panel.primary and panel.primary.last~=value then
            pcall(function() panel.actor:SetActorHiddenInGame(true) end)
            panel.last=nil
        elseif value and value~=panel.last then
            local ok, applied=pcall(function()
                if not valid(panel.actor) then return end
                local display=panel.actor.TextRender
                if not valid(display) then return false end
                display:K2_SetText(text(value))
                if panel.shadow then panel.actor:SetActorHiddenInGame(false) end
                return true
            end)
            if ok and applied then panel.last=value end
        end
    end
end

function Screens.note_asset(found, mesh_name)
    for _, def in ipairs(panels) do
        if mesh_name:find(def[1],1,true) then found[def[1]]=true end
    end
end

return Screens






