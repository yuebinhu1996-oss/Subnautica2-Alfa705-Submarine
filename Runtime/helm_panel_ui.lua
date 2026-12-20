-- Gaze picking uses the authored display plane and texture tile rectangles.
-- The lift's live console transform contributes vertical travel to the plane.
local Helm={}
local Input=require('gameplay_input')
local ActiveSonar=require('sonar_active')
local ReactorMonitor=require('reactor_monitor')
local Lights=require('helm_lights')
local RearPIP=require('rear_pip')
local function read(fn)
    local ok,result=pcall(fn)
    if ok then return result end
end
local function id(o)
    return read(function() if o and o:IsValid() then return o:GetAddress() end end)
end
local function xyz(v) return {X=v.X,Y=v.Y,Z=v.Z} end
local function dot(a,b) return a.X*b.X+a.Y*b.Y+a.Z*b.Z end
local function diff(a,b) return {X=a.X-b.X,Y=a.Y-b.Y,Z=a.Z-b.Z} end
local function add(a,b,s) return {X=a.X+b.X*s,Y=a.Y+b.Y*s,Z=a.Z+b.Z*s} end
-- R4 optical surface centers, authored hull-local centimeters at the boarding height.
local panels={
    {center={X=269.4974,Y=61.0539,Z=107.5791},width=49.8498,height=39.7800,side='left',cols=3,tw=304,th=172,actions={'power','boost','lights','gear1','gear2','gear3','bow','sail','stern'}},
    {center={X=278.2941,Y=-70.8520,Z=107.5795},width=54.0540,height=39.7800,side='right',cols=2,tw=464,th=203,actions={'sonar','silent','shield','decoy','payload','depth'}},
}
local names={power='Engine power',boost='Supercavitation',lights='Floodlights',gear1='Speed 1',gear2='Speed 2',gear3='Speed 3',bow='Bow camera',sail='Sail camera',stern='Stern camera',sonar='Active sonar',silent='Silent run',shield='Conformal shield',decoy='VLS decoy',payload='Torpedo payload',depth='Depth hold'}
local chinese_names={power='推进供电',boost='超空泡加速',lights='艏部探照灯',gear1='低速档',gear2='巡航档',gear3='全速档',bow='艇艏摄像机',sail='帆罩摄像机',stern='艇艉摄像机',sonar='主动声呐',silent='静默航行',shield='能量护盾',decoy='诱饵发射',payload='鱼雷类型',depth='定深控制'}
local function chinese()
    local api=StaticFindObject('/Script/Engine.Default__KismetInternationalizationLibrary')
    local raw=read(function() return api:GetCurrentLanguage() end)
    local value=type(raw)=='string' and raw or read(function() return raw:ToString() end)
    return type(value)=='string' and value:lower():sub(1,2)=='zh'
end
local function visible_tile(world,pawn,mathlib,transform,location,point,console)
    local tr=StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
    if not id(tr) then return false end
    local origin=mathlib:TransformLocation(transform,location)
    local destination=mathlib:TransformLocation(transform,point)
    local hit,colour={}, {R=0,G=0,B=0,A=0}
    local blocked=tr:LineTraceSingle(world,origin,destination,0,false,{pawn},0,hit,true,colour,colour,0)
    if blocked==false then return true end
    if blocked~=true then return false end
    local component=hit.Component
    if not id(component) then component=read(function() return component:get() end) or read(function() return component:Get() end) end
    return id(component)==id(console)
end
local function pick_target(fx,pawn,world,pc)
    local a=fx.alfa
    local pilot=a.pilot
    if not (pilot and pilot.active and pilot:ready_for_helm() and pilot.seat and id(pilot.seat.pawn)==id(pawn)
        and Input.hull_in_world(a.sub_actor,world) and Input.helm_ui_clear(pc,world)
        and read(function() return id(pc:GetViewTarget()) end)==id(pawn)
        and pilot:owns_pilot_pair() and pilot:has_seat_attachment()) then return end
    local mathlib=StaticFindObject('/Script/Engine.Default__KismetMathLibrary')
    local console=pilot.platform and pilot.platform.console
    if not id(mathlib) or not id(console) then return end
    local transform=a.sub_actor:GetTransform()
    local location=mathlib:InverseTransformLocation(transform,xyz(pc.PlayerCameraManager:GetCameraLocation()))
    local rotation=pc.PlayerCameraManager:GetCameraRotation()
    local pitch,yaw=math.rad(rotation.Pitch),math.rad(rotation.Yaw)
    local direction=mathlib:InverseTransformDirection(transform,{X=math.cos(pitch)*math.cos(yaw),Y=math.cos(pitch)*math.sin(yaw),Z=math.sin(pitch)})
    local offset=-pilot.platform.travel_cm
    local normal={X=.60182,Y=0,Z=.79864}
    local up={X=-.79864,Y=0,Z=.60182}
    local denom=dot(direction,normal)
    if denom>=-.05 then return end
    for _,panel in ipairs(panels) do
        local center=add(panel.center,{X=0,Y=0,Z=1},offset)
        local distance=dot(diff(center,location),normal)/denom
        if distance>0 and distance<250 then
            local point=add(location,direction,distance)
            local relative=diff(point,center)
            -- In the cockpit, screen-right is -Y in hull coordinates.
            local u=.5-relative.Y/panel.width
            local v=.5-dot(relative,up)/panel.height
            if u>=0 and u<=1 and v>=0 and v<=1 then
                local x,y=u*1024,v*768
                for i,action in ipairs(panel.actions) do
                    local col,row=(i-1)%panel.cols,math.floor((i-1)/panel.cols)
                    local left,top=32+col*(panel.tw+16),73+row*(panel.th+12)
                    if x>=left and x<=left+panel.tw and y>=top and y<=top+panel.th
                        and visible_tile(world,pawn,mathlib,transform,location,point,console) then
                        return action,names[action],distance
                    end
                end
            end
        end
    end
end
function Helm.target(fx,pawn,world,pc)
    if not Input.helm_is_foreground() then return end
    return pick_target(fx,pawn,world,pc)
end
-- Offscreen QA can verify the same geometry/visibility with the actual camera,
-- without weakening the production foreground gate or triggering any action.
function Helm.inspect_target(fx,pawn,world,pc)
    if not require('qa_mode').enabled() then return end
    return pick_target(fx,pawn,world,pc)
end
function Helm.hover(fx)
    local pawn,world,pc=Input.local_player(FindAllOf,false)
    if not pc then return false end
    local ok,code,title,dist=pcall(Helm.target,fx,pawn,world,pc)
    if ok and code then
        local localized=chinese()
        fx.alfa.hud:set_hover_prompt(localized and chinese_names[code] or title,localized and '[F] 操作｜移开准星后 F 离座' or '[F] Activate | Look away + F to exit',dist)
        return true
    end
    return false
end
-- All action implementations are shared by physical production input and the
-- isolated independent QA action. Neither source can skip the seat lease.
local function apply_action(fx,pawn,world,pc,action)
    local a=fx.alfa
    if not Input.ready_reserved_helm(a.pilot,a.sub_actor,pawn,world) then return false,'Controls not ready' end
    local gear=tonumber(action:match('gear([123])'))
    if gear then return true,'Speed '..a.propulsion:set_gear(gear) end
    if action=='power' then
        fx.helm_engine_off=not fx.helm_engine_off
        if fx.helm_engine_off then
            Input.reset_helm_pulse(a.pilot)
            a.pilot:suspend_helm_input()
            a.pilot:release_hover_hold()
            a.propulsion:stop_helm_boost(true)
        end
        return true,fx.helm_engine_off and 'Engine power off' or 'Engine power on'
    elseif action=='boost' then
        if fx.helm_engine_off or a.propulsion.input.forward<=0 then return false,'Hold forward to engage supercavitation' end
        return a.propulsion:trigger_supercavitation(true),'Supercavitation requested'
    elseif action=='lights' then return Lights.toggle(fx)
    elseif action=='sonar' then return ActiveSonar.fire(a,pawn,world)
    elseif action=='silent' then
        a.pms:toggle_silent_running();return true,ReactorMonitor.silent_notice(a.pms:get_telemetry())
    elseif action=='shield' then
        return true,a.weapons:toggle_shield() and 'Shield active' or 'Shield offline'
    elseif action=='decoy' then
        local ok,count=a.weapons:launch_vls_decoy()
        if ok then fx:spawn_projectile('VLS_DECOY') end
        return ok,ok and ('VLS decoys left '..count) or tostring(count)
    elseif action=='payload' then return true,'Selected '..a.weapons:cycle_torpedo_type()
    elseif action=='depth' then
        if fx.helm_engine_off then return false,'Engine power is off' end
        return a.pilot:toggle_hover_hold()
    else
        local camera=({bow=1,sail=2,stern=3})[action]
        if camera then
            return RearPIP.select(a,camera)
        end
    end
    return false,'Control unavailable'
end

function Helm.activate(fx,pawn,world,pc)
    local action=read(function() return Helm.target(fx,pawn,world,pc) end)
    if not action then return nil end
    return apply_action(fx,pawn,world,pc,action)
end

-- QA has a separate, unbound native InputAction. It never changes the real
-- OS/engine focus predicate or routes through the physical LMB activation gate.
-- The native action's identity, current engine state and read-only gaze all
-- have to agree before the shared action implementation is exercised.
local qa_sessions=setmetatable({},{__mode='k'})
local qa_allowed={gear1=true,gear2=true,gear3=true,payload=true,power=true,silent=true,shield=true,depth=true,lights=true,bow=true,sail=true,stern=true}
local function isolated_qa()
    if not require('qa_mode').enabled() or Input.helm_is_foreground() then return false end
    local lib=StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
    local raw=read(function() return lib:GetCommandLine() end)
    local command=type(raw)=='string' and raw or read(function() return raw:ToString() end)
    return type(command)=='string' and (' '..command:lower()..' '):find('%s%-renderoffscreen%s')~=nil
end
-- Read-only optical target for the independent QA positioning helper.
function Helm.qa_tile_center(action,travel_cm)
    if not isolated_qa() or not qa_allowed[action] or type(travel_cm)~='number' then return end
    for _,panel in ipairs(panels) do
        for i,code in ipairs(panel.actions) do
            if code==action then
                local col,row=(i-1)%panel.cols,math.floor((i-1)/panel.cols)
                local u=(32+col*(panel.tw+16)+panel.tw/2)/1024
                local v=(73+row*(panel.th+12)+panel.th/2)/768
                local up=(.5-v)*panel.height
                return {X=panel.center.X-.79864*up,
                    Y=panel.center.Y+(.5-u)*panel.width,
                    Z=panel.center.Z-travel_cm+.60182*up}
            end
        end
    end
end
local function unwrap(o)
    return read(function() return o:get() end) or o
end
local function native_action_event(pc,action)
    local map=read(function() return pc.PlayerInput.ActionInstanceData end)
    local instance=read(function() return map:Find(action) end)
    instance=unwrap(instance)
    if not instance then
        local count=read(function() return #map end)
        if type(count)~='number' or count>512 then return end
        local ok=pcall(function()
            map:ForEach(function(key,value)
                if id(unwrap(key))==id(action) then instance=unwrap(value);return true end
            end)
        end)
        if not ok then return end
    end
    if id(unwrap(read(function() return instance.SourceAction end)))~=id(action) then return end
    local value=read(function()return instance.TriggerEvent end)
    if type(value)~='number' then value=read(function()return value:get()end) end
    if value==0 or value==1 or value==2 or value==4 or value==8 or value==16 then return value end
end
local function action_unmapped(pc,action)
    local mappings=read(function()return pc.PlayerInput.EnhancedActionMappings end)
    local count=read(function()return mappings:GetArrayNum()end) or read(function()return #mappings end)
    if type(count)~='number' or count<1 or count>512 then return false end
    for i=1,count do
        local row=unwrap(read(function()return mappings[i]end))
        local bound=unwrap(read(function()return row.Action end))
        if not id(bound) or id(bound)==id(action) then return false end
    end
    return true
end
local function qa_context(s)
    if not s or not isolated_qa() then return end
    local a=s.fx.alfa
    local pawn,world,pc=Input.local_player(FindAllOf,false)
    if not (id(pc)==s.pc and id(pawn)==s.pawn and id(world)==s.world and id(a.sub_actor)==s.hull
        and a.pilot.seat==s.seat and id(pc.PlayerInput)==s.player_input and id(s.action)==s.action_id
        and Input.ready_reserved_helm(a.pilot,a.sub_actor,pawn,world)) then return end
    local production=Input.native_helm_click_action(a.pilot,a.sub_actor,pawn,world)
    if not id(production) or id(production)==s.action_id or not action_unmapped(pc,s.action) then return end
    local key={KeyName=FName('LeftMouseButton')}
    if read(function()return pc:IsInputKeyDown(key)end)~=false
        or read(function()return pc:WasInputKeyJustPressed(key)end)~=false then return end
    local production_event=Input.native_helm_click_event(a.pilot,a.sub_actor,pawn,world)
    if production_event~=nil and production_event~=0 and production_event~=8 and production_event~=16 then return end
    return pawn,world,pc
end
function Helm.qa_begin(fx,pawn,world,pc,action,expected)
    if not qa_allowed[expected] or not isolated_qa() or not id(action) then return nil,'QA action unavailable' end
    local a=fx.alfa
    if not (id(pc) and id(pawn) and id(world) and id(a.sub_actor) and a.pilot.seat and id(pc.PlayerInput)) then return nil,'QA owner unavailable' end
    local class=StaticFindObject('/Script/EnhancedInput.InputAction')
    if not id(class) or read(function()return action:IsA(class)end)~=true
        or id(read(function()return action:GetOuter()end))~=id(pc.PlayerInput)
        or read(function()return action.bConsumeInput end)~=false
        or read(function()return action.ValueType end)~=0 then return nil,'QA action identity invalid' end
    local session={fx=fx,seat=a.pilot.seat,pc=id(pc),pawn=id(pawn),world=id(world),hull=id(a.sub_actor),
        player_input=id(pc.PlayerInput),action=action,action_id=id(action),expected=expected}
    if not qa_context(session) or pick_target(fx,pawn,world,pc)~=expected then return nil,'QA physical gaze/owner not verified' end
    local handle={}
    qa_sessions[handle]=session
    return handle
end
function Helm.qa_event(handle)
    local session=qa_sessions[handle]
    local _,_,pc=qa_context(session)
    if not pc then return nil,'QA context unavailable' end
    return native_action_event(pc,session.action),nil
end
function Helm.qa_dispatch(handle)
    local session=qa_sessions[handle]
    if not session or session.consumed then return false,'QA action already used or invalid' end
    local pawn,world,pc=qa_context(session)
    if not pc then return false,'QA context unavailable' end
    local event=native_action_event(pc,session.action)
    if event~=1 and event~=2 and event~=4 then return false,'QA native action not active' end
    local action=pick_target(session.fx,pawn,world,pc)
    if action~=session.expected then return false,'QA optical gaze changed' end
    session.consumed=true
    return apply_action(session.fx,pawn,world,pc,action)
end
function Helm.qa_finish(handle)
    qa_sessions[handle]=nil
end
return Helm





