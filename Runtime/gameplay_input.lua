local GameplayInput = {}
local PLAYER_CLASS = "/Script/Subnautica2.SN2PlayerCharacter"
local LOBBY_WORLD = "/Game/Maps/L_ClientLobby.L_ClientLobby"

function GameplayInput.local_player(find_all, allow_lobby)
    local searched, controllers = pcall(find_all, "PlayerController")
    if not searched or type(controllers) ~= "table" then return nil end
    for _, controller in ipairs(controllers) do
        local checked, player_pawn, player_world = pcall(function()
            if not controller:IsValid() or not controller:IsLocalPlayerController() then return nil end
            local pawn = controller.Pawn
            if not pawn or not pawn:IsValid() then return nil end
            local world, pawn_world = controller:GetWorld(), pawn:GetWorld()
            if not world or not world:IsValid() or not pawn_world or not pawn_world:IsValid() then return nil end
            local world_name = world:GetFullName()
            if type(world_name) ~= "string" or world_name == "" or pawn_world:GetFullName() ~= world_name then
                return nil
            end
            local lobby = world_name:find(LOBBY_WORLD,1,true)
            if lobby then
                if allow_lobby == true then return pawn, world end
                return nil
            end
            local player_class = StaticFindObject(PLAYER_CLASS)
            if player_class and player_class:IsValid() and pawn:IsA(player_class) then
                return pawn, world
            end
        end)
        if checked and player_pawn then return player_pawn, player_world, controller end
    end
end

function GameplayInput.allows(find_all, allow_lobby)
    return GameplayInput.local_player(find_all, allow_lobby) ~= nil
end

local engine_keys={
    UP_ARROW="Up", DOWN_ARROW="Down", LEFT_ARROW="Left", RIGHT_ARROW="Right",
    PAGE_UP="PageUp", PAGE_DOWN="PageDown", LEFT_SHIFT="LeftShift", BACKSPACE="BackSpace",
    ONE="One", TWO="Two", THREE="Three",
}
local hull_optional={F6=true,F7=true,F11=true}

function GameplayInput.hull_in_world(hull,world)
    local ok,matched=pcall(function()
        if not hull or not hull:IsValid() or not world or not world:IsValid() then return false end
        local hull_world=hull:GetWorld()
        if not hull_world or not hull_world:IsValid() or hull_world:GetFullName()~=world:GetFullName() then return false end
        if type(hull_world.GetAddress)=="function" and type(world.GetAddress)=="function" then
            return hull_world:GetAddress()==world:GetAddress()
        end
        return true
    end)
    return ok and matched==true
end

local function readable(fn)
    local ok,value=pcall(fn)
    if ok then return value end
end

function GameplayInput.can_simulate_hull(hull,world)
    if not GameplayInput.hull_in_world(hull,world) then return false end
    local world_name=readable(function() return world:GetFullName() end)
    if type(world_name)~="string" or world_name=="" or world_name:find(LOBBY_WORLD,1,true) then return false end
    if readable(function() return hull:IsActorBeingDestroyed() end)==true then return false end
    local gameplay=readable(function() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end)
    return readable(function() return gameplay:IsGamePaused(world) end)~=true
end

local function native_ui_blocks(controller,world)
    if readable(function() return controller:IsLookInputIgnored() end)==true then return true end
    local gameplay=readable(function() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end)
    if readable(function() return gameplay:IsGamePaused(world) end)==true then return true end
    -- Shipping returns the normal HUD in some WindowManager layers.
    -- These two live modal widgets consume gameplay even if PlayerInput sees the key.
    local statics=readable(function() return StaticFindObject("/Script/Subnautica2.Default__SN2Statics") end)
    local manager=readable(function() return statics:GetWindowManager(controller) end)
    local modal=readable(function() return manager:GetActiveWidget(3) end)
    local active_name=readable(function()
        if modal:IsValid() and modal:IsActivated() and modal:IsVisible() then return modal:GetFullName() end
    end)
    local class_name=active_name and active_name:match("^([^ ]+) ")
    if class_name=="WBP_PDAScreen_C" or class_name=="WBP_BuilderScreen_C" or class_name=="WBP_BaseScannerStationScreenModal_C" then
        return "modal "..active_name
    end
    return false
end

-- Strict native UI eligibility for consumers that only observe the helm.
function GameplayInput.helm_ui_clear(controller, world)
    local gameplay=readable(function() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end)
    return readable(function() return gameplay:IsGamePaused(world) end)==false
        and readable(function() return controller:IsLookInputIgnored() end)==false
        and not native_ui_blocks(controller,world)
end

local helm_keys = {"W", "S", "D", "A", "E", "Q", "SpaceBar", "C"}

-- This module's native companion only checks the game's own foreground window.
-- Missing/unreadable bridge fails closed; engine key levels alone can stay down
-- after Windows moves focus and the engine never gets the real keyup.
local function load_helm_symbol(symbol)
    local info=debug and debug.getinfo and debug.getinfo(1,"S")
    local source=info and info.source
    local folder=type(source)=="string" and source:match("^@(.*[\\/])[^\\/]+$")
    if not folder and package.searchpath then
        local path=package.searchpath("gameplay_input",package.path)
        folder=path and path:match("^(.*[\\/])[^\\/]+$")
    end
    if not folder or type(package.loadlib)~="function" then return nil end
    return package.loadlib(folder.."alfa705_focus.dll",symbol)
end

local loaded,helm_foreground=pcall(load_helm_symbol,"alfa705_is_foreground")
if not loaded or type(helm_foreground)~="function" then
    helm_foreground=nil
    print("[ALFA-705][HELM] Native foreground check unavailable; helm input suspended.")
else
    print("[ALFA-705][HELM] Native foreground check loaded.")
end

function GameplayInput.helm_is_foreground()
    if not helm_foreground then return false end
    local ok,affirmed=pcall(helm_foreground,true)
    return ok and affirmed==true
end

local focus_neutral, focus_keys
if helm_foreground then
    focus_neutral=readable(function() return load_helm_symbol("alfa705_helm_neutral") end)
    if type(focus_neutral)=="function" then
        focus_keys={}
        for i,key in ipairs(helm_keys) do
            local reader=readable(function() return load_helm_symbol("alfa705_helm_"..key) end)
            if type(reader)~="function" then focus_keys=nil; break end
            focus_keys[i]=reader
        end
    end
end

local function physical_helm_read(reader)
    local ok,value=pcall(reader,false,true)
    if ok and type(value)=="boolean" then return value end
end

-- The viewport routes gameplay keys to native PlayerInput; do not borrow the
-- raw UE4SS hotkey state when menus, the console, or another window consume input.
local function helm_axes(values)
    return {
        forward=values[1]-values[2], yaw=values[3]-values[4],
        strafe=values[5]-values[6], vertical=values[7]-values[8],
    }
end

function GameplayInput.held_helm_axes(pilot, hull, world, with_edges)
    local foreground=GameplayInput.helm_is_foreground()
    local ok, axes, any, sample = pcall(function()
        local seat, controller = pilot.seat, pilot.controller
        if not (pilot.active and not pilot.exiting and seat and seat.committed
            and pilot:ready_for_helm() and pilot:owns_pilot_pair() and pilot:has_seat_attachment()
            and GameplayInput.hull_in_world(hull, world) and controller:IsValid()
            and controller:IsLocalPlayerController()
            and controller:GetWorld():GetAddress() == world:GetAddress()
            and controller.Pawn:GetAddress() == seat.pawn:GetAddress()) then
            pilot.helm_focus=nil
            return
        end
        local focus=pilot.helm_focus
        if focus_keys then
            -- Seat is a Lua table. Keep only its identity string so a retired
            -- seat, pawn or its native attachments are never held alive here.
            local seat_id=tostring(seat)
            if focus and focus.seat_id~=seat_id then pilot.helm_focus,focus=nil,nil end
            if not foreground then
                if not focus or focus.stale then
                    pilot.helm_focus={seat_id=seat_id}
                end
                return
            end
        elseif not foreground then
            return
        end
        local gameplay = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        if gameplay:IsGamePaused(world) ~= false or controller:IsLookInputIgnored() ~= false
            or native_ui_blocks(controller, world) then return end
        local rearming=focus and not focus.stale
        if rearming and physical_helm_read(focus_neutral)~=true then return end
        local stale=focus and (focus.stale or {})
        local next_stale=stale and {}

        -- UE 5.7 Console::BeginState_Typing/Open and GameViewportClient::LostFocus
        -- flush PlayerInput. Console keyboard events are consumed before PlayerInput.

        local values, down = {}, false
        local sample
        if with_edges then
            local clock=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
            local now=clock:GetGameTimeInSeconds(world)
            if type(now)~="number" or now~=now or now<0 or now==math.huge then return end
            sample={pressed={},released={},levels=values,now=now,key=table.concat({
                world:GetAddress(),hull:GetAddress(),controller:GetAddress(),seat.pawn:GetAddress(),
            },":")}
        end
        for index, key_name in ipairs(helm_keys) do
            local key={ KeyName=FName(key_name) }
            local pressed=controller:IsInputKeyDown(key)
            if type(pressed)~="boolean" then return end
            local rise,fall
            if sample then
                rise,fall=controller:WasInputKeyJustPressed(key),controller:WasInputKeyJustReleased(key)
                if type(rise)~="boolean" or type(fall)~="boolean" then return end
            end
            if rearming then
                next_stale[index]=pressed or nil
                pressed,rise,fall=false,false,false
            elseif stale and stale[index] then
                local physical=physical_helm_read(focus_keys[index])
                if physical==nil then return end
                next_stale[index]=pressed or nil
                pressed=pressed and physical
                if sample and not physical then
                    -- Old engine edges can survive a focus transition. Only a
                    -- positively read physical state can reopen this stale lane.
                    rise=false
                    fall=pilot.helm_pulse~=nil and pilot.helm_pulse.levels[index]==1
                end
            end
            values[index]=pressed and 1 or 0
            down=down or pressed
            if sample then
                sample.pressed[index],sample.released[index]=rise,fall
                sample.has_edge=sample.has_edge or rise or fall
            end
        end
        if focus then
            pilot.helm_focus=next(next_stale) and {seat_id=focus.seat_id,stale=next_stale} or nil
            if rearming then pilot.helm_wait_for_release=false end
        end
        return helm_axes(values),down,sample
    end)
    if ok then return axes, any, sample end
end

-- Match the physics hitch limit and use only a fresh native input window.
local helm_max_interval=0.125

function GameplayInput.reset_helm_pulse(pilot)
    pilot.helm_pulse=nil
end

function GameplayInput.sample_helm_pulse(pilot,hull,world)
    local held,any,sample=GameplayInput.held_helm_axes(pilot,hull,world,true)
    if not sample then
        GameplayInput.reset_helm_pulse(pilot)
        return
    end
    local previous=pilot.helm_pulse
    if not previous or sample.key~=previous.key then
        sample.seconds={0,0,0,0,0,0,0,0}
        sample.start=sample.now
        pilot.helm_pulse=sample
        if previous then return end
        return held,any or sample.has_edge
    end
    local dt=sample.now-previous.now
    if dt<0 or sample.now-previous.start>helm_max_interval then
        GameplayInput.reset_helm_pulse(pilot)
        return
    end
    -- Gameplay viewport loss/console flush can clear levels without a native
    -- release. Drop the entire pending window instead of replaying it.
    for i,level in ipairs(sample.levels) do
        if previous.levels[i]==1 and level==0 and not sample.released[i] then
            GameplayInput.reset_helm_pulse(pilot)
            return
        end
    end
    if dt>0 then
        for i,level in ipairs(sample.levels) do
            local prior=previous.levels[i]
            local fraction=(prior+level)*0.5
            if prior==0 and level==0 and sample.pressed[i] and sample.released[i] then
                fraction=0.5
            end
            previous.seconds[i]=previous.seconds[i]+dt*fraction
        end
        sample.seconds,sample.start=previous.seconds,previous.start
        pilot.helm_pulse=sample
    end
    return held,any or sample.has_edge
end

function GameplayInput.consume_helm_pulse(pilot,held,any,dt)
    local pulse=pilot.helm_pulse
    if not held or not pulse or dt<=0 then return held,any end
    local span=pulse.now-pulse.start
    if span<=0 then return held,any end
    local means={}
    for i,seconds in ipairs(pulse.seconds) do
        means[i]=math.min(1,seconds/span)
        any=any or seconds>0
        pulse.seconds[i]=0
    end
    pulse.start=pulse.now
    return helm_axes(means),any
end

-- Seat-local Enhanced Input reservation for helm controls shared with stock gameplay.
local HELM_KEYS = {"Q","E","F","X","LeftMouseButton",engine_keys.ONE,engine_keys.TWO,engine_keys.THREE}
local HELM_KEY_SET = {}
for _,key in ipairs(HELM_KEYS) do HELM_KEY_SET[key]=true end
local HELM_PRIORITY, RF_TRANSIENT = 100, 0x40
local reservation

local function reflected_object(object)
    if readable(function() return object:IsValid() end)==true then return object end
    local wrapped=readable(function() return object:get() end)
    if readable(function() return wrapped:IsValid() end)==true then return wrapped end
end

local function identity(object)
    local instance=reflected_object(object)
    local address=instance and readable(function() return instance:GetAddress() end)
    if address and address~=0 then return address end
end

local function mapping_key(mapping)
    local value=readable(function() return mapping.Key.KeyName end)
    if type(value)=="string" then return value end
    return readable(function() return value:ToString() end)
        or readable(function() return value:get():ToString() end)
end

local function mapping_count(array)
    return readable(function() return array:GetArrayNum() end) or readable(function() return #array end)
end

local function mapping_row(array,index)
    return readable(function()
        local row=array[index]
        if row.Key~=nil then return row end
    end) or readable(function() return array[index]:get() end)
end

local function owns_only_helm_mappings(array,sink_id,click_id,declared)
    local count=mapping_count(array)
    local expected=#HELM_KEYS
    if type(count)~="number" or count<expected or count>512 or (declared and count~=expected) then return false end
    local found, count_owned={},0
    for index=1,count do
        local row=mapping_row(array,index)
        local key=mapping_key(row)
        if not key then return false end
        if HELM_KEY_SET[key] then
            local required=key=="LeftMouseButton" and click_id or sink_id
            if found[key] or identity(readable(function() return row.Action end))~=required then return false end
            found[key]=true
            count_owned=count_owned+1
        end
    end
    return count_owned==expected
end

local function mode_options()
    return {bIgnoreAllPressedKeysUntilRelease=true,bForceImmediately=true,bNotifyUserSettings=false}
end

local function local_input_subsystem(controller)
    if not (identity(controller) and controller:IsLocalPlayerController()) then return end
    local player=identity(controller.Player)
    if not player or not identity(controller.PlayerInput) then return end
    local library=StaticFindObject("/Script/Engine.Default__SubsystemBlueprintLibrary")
    local class=StaticFindObject("/Script/EnhancedInput.EnhancedInputLocalPlayerSubsystem")
    if not identity(library) or not identity(class) then return end
    local subsystem=reflected_object(library:GetLocalPlayerSubSystemFromPlayerController(controller,class))
    if identity(subsystem) and identity(subsystem:GetOuter())==player then return subsystem,player end
end

local function mapping_status(subsystem,context)
    local out={}
    local applied,priority=subsystem:HasMappingContext(context,out)
    return applied,priority or out.OutFoundPriority or out[1]
end

local function resolve_reservation_owner(find_all,entry)
    local controllers=readable(function() return find_all("PlayerController") end)
    if type(controllers)~="table" then return end
    for _,controller in ipairs(controllers) do
        local match=readable(function()
            if identity(controller.Player)~=entry.player then return end
            local subsystem,player=local_input_subsystem(controller)
            if player==entry.player and identity(subsystem)==entry.subsystem then return subsystem end
        end)
        if match then return match end
    end
end

function GameplayInput.release_helm_keys(find_all,token)
    local entry=reservation
    if not entry or (token and entry.token~=token) then return true end
    if identity(entry.context)~=entry.context_id then
        reservation=nil
        return true
    end
    -- A new local PlayerController may own the same LocalPlayer subsystem after
    -- travel. Reacquire its current wrapper; never inspect a retired Pawn/World.
    local subsystem=resolve_reservation_owner(find_all,entry)
    if not subsystem then return false end
    local removed=readable(function()
        if mapping_status(subsystem,entry.context)~=false then
            subsystem:RemoveMappingContext(entry.context,mode_options())
        end
        return mapping_status(subsystem,entry.context)==false
    end)
    if removed~=true then return false end
    reservation=nil
    print("[ALFA-705][HELM INPUT] Q/E/F/X reservation released")
    return true
end

local function committed_helm(pilot,hull,world)
    local seat=pilot and pilot.seat
    if not (pilot and pilot.active and seat and seat.committed and seat.input_token
        and GameplayInput.hull_in_world(hull,world)) then return end
    local controller,pawn=pilot.controller,seat.pawn
    local world_id,pawn_id=identity(world),identity(pawn)
    if not (world_id and pawn_id and identity(controller) and controller:IsLocalPlayerController()
        and identity(controller.Pawn)==pawn_id and identity(controller:GetWorld())==world_id
        and identity(pawn:GetWorld())==world_id and pilot:owns_pilot_pair() and pilot:has_seat_attachment()) then return end
    -- Keep the context through the real F leave press while the chair is still
    -- attached. On final release the native rebuild ignores still-held keys.
    if not seat.leaving and native_ui_blocks(controller,world) then return end
    return seat,controller
end

local function install_helm_keys(seat,controller,world)
    assert(type(StaticConstructObject)=="function","UObject constructor unavailable")
    local subsystem,player=local_input_subsystem(controller)
    local context_class=StaticFindObject("/Script/EnhancedInput.InputMappingContext")
    local action_class=StaticFindObject("/Script/EnhancedInput.InputAction")
    assert(identity(subsystem) and identity(context_class) and identity(action_class),"Enhanced Input unavailable")
    local context=StaticConstructObject(context_class,subsystem,FName("None"),RF_TRANSIENT,0)
    assert(identity(context) and identity(context:GetOuter())==identity(subsystem),"input context construction failed")
    local sink=StaticConstructObject(action_class,context,FName("None"),RF_TRANSIENT,0)
    assert(identity(sink) and identity(sink:GetOuter())==identity(context),"input action construction failed")
    local click=StaticConstructObject(action_class,context,FName("None"),RF_TRANSIENT,0)
    assert(identity(click) and identity(click:GetOuter())==identity(context),"helm click action construction failed")
    assert(identity(click)~=identity(sink),"helm click action must be distinct")
    sink.bConsumeInput=true
    click.bConsumeInput=true
    click.ValueType=0
    assert(sink.bConsumeInput==true and sink.bConsumesActionAndAxisMappings==false
        and click.bConsumeInput==true and click.bConsumesActionAndAxisMappings==false,"invalid input consumption")
    for _,key in ipairs(HELM_KEYS) do
        context:MapKey(key=="LeftMouseButton" and click or sink,{KeyName=FName(key)})
    end
    local sink_id,click_id=identity(sink),identity(click)
    assert(owns_only_helm_mappings(context.DefaultKeyMappings.Mappings,sink_id,click_id,true),"helm key declaration readback failed")
    assert(mapping_status(subsystem,context)==false,"unexpected pre-existing input registration")
    reservation={token=seat.input_token,world=identity(world),player=player,subsystem=identity(subsystem),
        context=context,context_id=identity(context),sink_id=sink_id,click_action=click,click_id=click_id}
    subsystem:AddMappingContext(context,HELM_PRIORITY,mode_options())
    local applied,priority=mapping_status(subsystem,context)
    assert(applied==true and priority==HELM_PRIORITY
        and owns_only_helm_mappings(controller.PlayerInput.EnhancedActionMappings,sink_id,click_id,false),"effective helm key mapping unavailable")
    reservation.verified=true
    print("[ALFA-705][HELM INPUT] Q/E/F/X reserved for local helm priority="..HELM_PRIORITY.." keys="..table.concat(HELM_KEYS,","))
end

function GameplayInput.refresh_helm_keys(find_all,pilot,hull,world)
    if not reservation and not (pilot and pilot.active) then return end
    -- Release a different world before looking at the old seat or Pawn.
    if reservation and reservation.world~=identity(world) then
        if not GameplayInput.release_helm_keys(find_all) then return end
        if not (pilot and pilot.active) then return end
    end
    local checked,seat,controller=pcall(committed_helm,pilot,hull,world)
    if not checked then seat,controller=nil,nil end
    if reservation then
        if reservation.verified and seat and seat.input_token==reservation.token
            and identity(readable(function() return controller.Player end))==reservation.player then return end
        if not GameplayInput.release_helm_keys(find_all) then return end
    end
    if not seat or seat.helm_keys_failed then return end
    local ok,detail=pcall(install_helm_keys,seat,controller,world)
    if not ok then
        seat.helm_keys_failed=true
        GameplayInput.release_helm_keys(find_all,seat.input_token)
        print("[ALFA-705][HELM INPUT] Q/E/F/X reservation unavailable: "..tostring(detail))
    end
end

function GameplayInput.ready_reserved_helm(pilot,hull,pawn,world)
    local ok,ready=pcall(function()
        if not reservation or not reservation.verified or not pilot or pilot.exiting then return false end
        local seat,controller=committed_helm(pilot,hull,world)
        local pawn_id=identity(pawn)
        return seat and pawn_id and identity(seat.pawn)==pawn_id and not seat.leaving
            and pilot:ready_for_helm() and reservation.token==seat.input_token
            and reservation.world==identity(world) and reservation.player==identity(controller.Player)
            and owns_only_helm_mappings(controller.PlayerInput.EnhancedActionMappings,reservation.sink_id,reservation.click_id,false)
    end)
    return ok and ready==true
end

-- Read only the dedicated, current helm click action. The raw key is still
-- sampled, and this native action event shares the same strict activation gates.
function GameplayInput.native_helm_click_event(pilot,hull,pawn,world)
    local entry=reservation
    if not (entry and entry.verified and pilot and pilot.seat and entry.token==pilot.seat.input_token
        and entry.world==identity(world) and identity(entry.click_action)==entry.click_id
        and identity(pilot.controller) and identity(pilot.controller.Pawn)==identity(pawn)) then return end
    local ok,event=pcall(function()
        local map=pilot.controller.PlayerInput.ActionInstanceData
        local instance=readable(function() return map:Find(entry.click_action) end)
        instance=readable(function() return instance:get() end) or instance
        if not instance then
            local count=readable(function() return #map end)
            if type(count)~="number" or count>512 then return end
            map:ForEach(function(key,value)
                if identity(readable(function() return key:get() end) or key)==entry.click_id then
                    instance=readable(function() return value:get() end) or value
                    return true
                end
            end)
        end
        if identity(readable(function() return instance.SourceAction end))~=entry.click_id then return end
        local value=instance.TriggerEvent
        if type(value)~="number" then value=readable(function() return value:get() end) end
        if type(value)=="number" and (value==0 or value==1 or value==2 or value==4 or value==8 or value==16) then return value end
    end)
    if ok then return event,entry.click_id end
end

function GameplayInput.native_helm_click_action(pilot,hull,pawn,world)
    if not GameplayInput.ready_reserved_helm(pilot,hull,pawn,world) then return end
    local entry=reservation
    local subsystem=local_input_subsystem(pilot.controller)
    if identity(subsystem)==entry.subsystem and identity(entry.click_action)==entry.click_id then
        return entry.click_action,subsystem
    end
end

function GameplayInput.hotkey_context(find_all,key_name,hull,prior)
    local pawn,world,controller=GameplayInput.local_player(find_all,key_name=="F6")
    if not controller or (not hull_optional[key_name] and not GameplayInput.hull_in_world(hull,world)) then
        return nil
    end

    local lobby_spawn=key_name=="F6" and readable(function() return world:GetFullName():find(LOBBY_WORLD,1,true) end)
    if not lobby_spawn and native_ui_blocks(controller,world) then return nil end

    local identity=readable(function()
        return {p=pawn:GetAddress(), w=world:GetAddress(), c=controller:GetAddress(), hull=hull}
    end)
    if prior and (not identity or prior.p~=identity.p or prior.w~=identity.w
        or prior.c~=identity.c or prior.hull~=identity.hull) then return nil end

    -- UE4SS's virtual-key callback also sees keys consumed by the viewport console.
    local accepted=readable(function()
        local key={KeyName=FName(engine_keys[key_name] or key_name)}
        return controller:WasInputKeyJustPressed(key)==true
            or (not prior and controller:IsInputKeyDown(key)==true)
    end)
    if accepted==true then return pawn,world end
    if accepted==false and not prior and identity and identity.p and identity.w and identity.c then
        return nil,nil,identity
    end
end

return GameplayInput

