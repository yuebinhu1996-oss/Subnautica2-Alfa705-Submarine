-- Original SN2 scanner electronics mounted to ALFA's authored C3 table.
-- Lazy bind after hull commit, native filter/UI/points, PMS-controlled power.
-- Uses the actual shipped BP_ScannerStation_C, never creates fake scan results.
local LocalController=require("local_controller")
local Modal=require("native_scanner_modal")
local Terrain=require("scanner_terrain")
local Native={}
local PATH="/Game/Prototyping/BaseBuilding/ScannerStation/BP_ScannerStation.BP_ScannerStation_C"
local NATIVE="/Script/Subnautica2.SN2BaseScannerStation"
local LOAD="native_scanner"
local ACTIVE_LOAD_MIN=12
local RETRY_S=3
local function read(f)
    local ok,value=pcall(f)
    if ok then return value end
end
local function address(o)
    return read(function()if o and o:IsValid() then return o:GetAddress() end end)
end
local function unwrap(o)
    if address(o) then return o end
    local v=read(function() return o:get() end) or read(function() return o:Get() end)
    if address(v) then return v end
end
local function valid(o)return address(o)~=nil end
local function same(a,b)return valid(a) and address(a)==address(b) end
local function world_is(o,w)return valid(w) and same(read(function() return o:GetWorld() end),w) end
local function name(o)return read(function()return o:GetFullName()end) or "-" end
local function vector(v)return read(function()return string.format("%.2f,%.2f,%.2f",v.X,v.Y,v.Z)end) or "?" end
local function log(s) print("[ALFA-NATIVE-SCANNER] "..s.."\n") end
local function list(raw)
    if type(raw)=="table" then return raw end
    local count=read(function()return raw:GetArrayNum()end)
    if type(count)~="number" then return end
    local result={}
    for i=1,count do result[i]=raw[i] end
    return result
end
local function load_class()
    local cls=StaticFindObject(PATH)
    if valid(cls) then return cls end
    local ok,helper=pcall(require,"UEHelpers")
    local registry=StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    if not ok or not valid(registry) then return end
    local pkg,asset=PATH:match("^(.+)%.([%w_]+)$")
    for _,name_value in ipairs({asset,asset:sub(1,-3)}) do
        local loaded=read(function()
            return registry:GetAsset({PackageName=helper.FindOrAddFName(pkg),AssetName=helper.FindOrAddFName(name_value)})
        end)
        cls=StaticFindObject(PATH)
        if valid(cls) then return cls end
        local generated=unwrap(read(function()return loaded.GeneratedClass end))
        if valid(generated) then return generated end
        if valid(loaded) and name(loaded):match("^BlueprintGeneratedClass ") then return loaded end
    end
end
local function owns(state)
    return state and world_is(state.station,state.world) and world_is(state.hull,state.world)
        and same(read(function() return state.station:GetAttachParentActor() end),state.hull)
        and address(state.station)==state.station_id
end
local function current(fx)
    local hull=fx and fx.alfa and fx.alfa.sub_actor
    if not valid(hull) then return end
    local pc,pawn,world=LocalController.pawn(hull)
    if not (valid(pc) and world_is(hull,world) and world_is(pawn,world)) then return end
    return hull,world,pc,pawn
end
local function power_channel(fx,value)
    local pms=fx and fx.alfa and fx.alfa.pms
    if not pms or type(pms.loads)~="table" then return end
    if pms.loads[LOAD]==nil then pms.loads[LOAD]=0 end
    pms:set_load(LOAD,value)
end
local function set_power(state,on)
    if not owns(state) then return false end
    local native_power=read(function()return state.appliance.IsPowered end)
    local override=read(function()return state.appliance.OverridePower end)
    if state.powered==on and override==on and (native_power==on or (not on and state.native_power_mismatch)) then
        return true
    end
    local ok,err=pcall(function()
        -- An attached ALFA has no native base grid. Only PMS is authoritative.
        state.appliance.OverridePower=on
        state.appliance:SetIsPowered(on)
        state.station:OnPowerStateChanged(on)
        local screen,points=state.station.ScreenInteraction,state.station.Points
        local actual=state.appliance.IsPowered
        if on then
            assert(actual==true,"native appliance did not accept PMS power")
            screen:SetCollisionEnabled(state.screen_collision)
            if state.powered_points_collision and state.powered_points_collision>0 and points:GetCollisionEnabled()==0 then
                points:SetCollisionEnabled(state.powered_points_collision)
            end
            local current=points:GetCollisionEnabled()
            if current>0 then state.powered_points_collision=current end
            points:SetVisibility(true,false)
            state.native_power_mismatch=false
        else
            if valid(read(function()return state.station.ScreenWidget end)) then state.station:CloseUI() end
            Modal.close(state.manual_modal);state.manual_modal=nil
            -- Creative may globally override native IsPowered even after its
            -- local override is cleared. In that case retain the furniture,
            -- report the native state, and lock all UI/point interaction.
            screen:SetCollisionEnabled(0)
            points:SetCollisionEnabled(0)
            points:SetVisibility(false,false)
            state.native_power_mismatch=actual~=false
        end
        state.powered=on
        log("power="..tostring(on).." override="..tostring(state.appliance.OverridePower)..
            " native="..tostring(actual).." native_mismatch="..tostring(state.native_power_mismatch))
    end)
    if not ok then log("power bridge failure: "..tostring(err)) end
    return ok
end
local function get_existing(world,hull,cls)
    local statics=StaticFindObject("/Script/Engine.Default__GameplayStatics")
    if not valid(statics) then return nil,"NATIVE_CENSUS_UNAVAILABLE" end
    local known={}
    local confirmed=pcall(function()statics:GetAllActorsOfClass(world,hull:GetClass(),known)end)
    local found=0
    if confirmed then for _,o in pairs(known) do if same(unwrap(o),hull) then found=found+1 end end end
    if found~=1 then return nil,"NATIVE_CENSUS_POSITIVE_CONTROL_FAILED" end
    local actors={}
    local ok=pcall(function()statics:GetAllActorsOfClass(world,cls,actors)end)
    if not ok then return nil,"STATION_CENSUS_FAILED" end
    local owned={}
    for _,raw in pairs(actors) do
        local actor=unwrap(raw)
        if not world_is(actor,world) then return nil,"STATION_CENSUS_INVALID_MEMBER" end
        if same(read(function()return actor:GetAttachParentActor()end),hull) then owned[#owned+1]=actor end
    end
    return owned
end
local function configure_visuals(state)
    -- Mount the complete original scanner at the centered C3 floor anchor.
    -- Keep all stock meshes, interaction collision, display and point cloud.
    local station,hull=state.station,state.hull
    local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local transform=hull:GetTransform()
    station:K2_SetActorRelativeLocation({X=2000,Y=0,Z=-253},false,{},true)
    station:K2_SetActorRelativeRotation({Pitch=0,Yaw=0,Roll=0},false,{},true)
    local actual=mathlib:InverseTransformLocation(transform,station:K2_GetActorLocation())
    assert(math.abs(actual.X-2000)<2 and math.abs(actual.Y)<2 and math.abs(actual.Z+253)<2,"native scanner floor pose")
    local screen=station.ScreenInteraction
    local points=station.Points
    points:SetVisibility(false,false)
    log("original scanner root="..vector(actual)..
        " screen_local="..vector(mathlib:InverseTransformLocation(transform,screen:K2_GetComponentLocation()))..
        " point_cloud_local="..vector(mathlib:InverseTransformLocation(transform,points:K2_GetComponentLocation()))..
        " point_cloud_radius="..tostring(station.PointCloudRadius)..
        " screen_collision="..tostring(screen:GetCollisionEnabled()))
end
local function hide_legacy_table(state)
    local class=StaticFindObject("/Script/Engine.StaticMeshComponent")
    local components=list(state.hull:K2_GetComponentsByClass(class)) or {}
    state.legacy_meshes={}
    for _,raw in ipairs(components) do
        local component=unwrap(raw)
        if valid(component) and same(component:GetOwner(),state.hull) then
            local mesh=name(read(function()return component.StaticMesh end)):lower()
            if mesh:find("largescanner_table",1,true) then
                local previous={comp=component,visible=read(function()return component:IsVisible()end),
                    collision=read(function()return component:GetCollisionEnabled()end)}
                assert(type(previous.visible)=="boolean" and type(previous.collision)=="number","legacy scanner state readback")
                component:SetVisibility(false,false)
                component:SetCollisionEnabled(0)
                state.legacy_meshes[#state.legacy_meshes+1]=previous
            end
        end
    end
    log("retired legacy table meshes="..#state.legacy_meshes)
end
local function restore_legacy_table(state)
    for _,entry in ipairs(state.legacy_meshes or {}) do
        local component=entry.comp
        if valid(component) and same(read(function()return component:GetOwner()end),state.hull) then
            pcall(function()component:SetVisibility(entry.visible,false);component:SetCollisionEnabled(entry.collision)end)
        end
    end
end
local function bind(fx,hull,world,pc)
    local cls,native=load_class(),StaticFindObject(NATIVE)
    local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    if not (valid(cls) and valid(native) and valid(mathlib)) then return nil,"ORIGINAL_SCANNER_CLASS_UNAVAILABLE" end
    local interact=unwrap(read(function()return pc.BaseScannerInteractionComponent end))
    if not valid(interact) or not same(interact:GetOwner(),pc) then return nil,"NATIVE_PLAYER_SCANNER_API_UNAVAILABLE" end
    local existing,why=get_existing(world,hull,cls)
    if not existing then return nil,why end
    if #existing>1 then return nil,"MULTIPLE_NATURAL_SCANNERS_ON_HULL" end
    local station=existing[1]
    local spawned=station==nil
    local staged
    local ok,result=pcall(function()
        if not station then
            local transform=hull:GetTransform()
            station=world:SpawnActor(cls,mathlib:TransformLocation(transform,{X=2000,Y=0,Z=-253}),
                mathlib:TransformRotation(transform,{Pitch=0,Yaw=0,Roll=0}))
            assert(valid(station) and station:IsA(native),"native scanner spawn/type")
            local scene=StaticFindObject("/Script/Engine.SceneComponent")
            local comp=list(station:K2_GetComponentsByClass(scene)) or {}
            for _,raw in ipairs(comp) do
                local item=unwrap(raw)
                if valid(item) and same(item:GetOwner(),station) then item:SetMobility(2) end
            end
            station.RootComponent:SetMobility(2)
            assert(station:K2_AttachToActor(hull,FName("None"),1,1,1,false),"native scanner attach")
            station:K2_SetActorRelativeRotation({Pitch=0,Yaw=0,Roll=0},false,{},true)
            station:K2_SetActorRelativeLocation({X=2000,Y=0,Z=-253},false,{},true)
        end
        assert(world_is(station,world) and station:IsA(native),"same world native scanner")
        local appliance=station.PoweredApplianceComponent
        assert(valid(appliance) and valid(station.ScreenInteraction) and valid(station.Points),"required native scanner ports")
        local state={station=station,station_id=address(station),world=world,hull=hull,appliance=appliance,
            initial_override=appliance.OverridePower,powered=nil,terrain_elapsed=0,
            station_full_name=name(station),world_id=address(world),lease_verified=true,
            screen_collision=station.ScreenInteraction:GetCollisionEnabled()}
        assert(owns(state),"native scanner parent readback")
        staged=state
        configure_visuals(state)
        hide_legacy_table(state)
        log("bound station="..name(station).." owned_hull="..name(hull))
        return state
    end)
    if not ok then
        if staged then restore_legacy_table(staged) end
        if spawned and valid(station) then pcall(function()station:K2_DestroyActor()end) end
        return nil,tostring(result)
    end
    return result
end

-- Call after TacticalOps.prepare_scanner and other demands, before PMS.tick.
-- A separate channel prevents native standby from falsely satisfying the
-- R4 tactical sonar's separate 12 E/s allocation.
-- A station may be detached by an original proxy-world transition. The
-- module retains a positive lease with exact identity/world/name, and a
-- replacement waits until the retired actor is absent from the native world.
local function retirement_ready(fx,dt)
    local retired=fx.native_scanner_retiring
    if not retired then return true end
    if not valid(retired.station) then fx.native_scanner_retiring=nil;return true end
    if address(retired.station)~=retired.id or name(retired.station)~=retired.name or
        not world_is(retired.station,retired.world) then
        fx.native_scanner_retiring=nil
        return true
    end
    local cls=read(function()return retired.station:GetClass()end)
    local statics=StaticFindObject("/Script/Engine.Default__GameplayStatics")
    if not valid(cls) or not valid(statics) then return false end
    local census={}
    local checked=pcall(function()statics:GetAllActorsOfClass(retired.world,cls,census)end)
    if not checked then return false end
    local present=false
    for _,raw in pairs(census) do
        if address(unwrap(raw))==retired.id then present=true;break end
    end
    if not present then
        -- The native array's zero is attributable only once the native
        -- actor is being destroyed; otherwise defer an ambiguous census.
        if read(function()return retired.station:IsActorBeingDestroyed()end)==true then
            fx.native_scanner_retiring=nil
            return true
        end
    end
    retired.elapsed=(retired.elapsed or 0)+dt
    if present and retired.elapsed>=1 and not retired.retried then
        retired.retried=true
        pcall(function()retired.station:K2_DestroyActor()end)
    end
    return false
end
function Native.prepare(fx,dt)
    if not fx or not fx.alfa or not fx.alfa.pms or type(dt)~="number" or dt<=0 then return end
    local state=fx.native_scanner
    if state and not owns(state) then
        Native.cleanup(fx)
        state=nil
    end
    if not state then
        power_channel(fx,0)
        if not retirement_ready(fx,dt) then return end
        fx.native_scanner_wait=math.max(0,(fx.native_scanner_wait or 0)-dt)
        if fx.native_scanner_wait>0 then return end
        local hull,world,pc=current(fx)
        if not hull then return end
        local scope=address(hull)
        if fx.native_scanner_attempt_hull~=scope then
            fx.native_scanner_attempt_hull=scope
            fx.native_scanner_attempts=0
        end
        if (fx.native_scanner_attempts or 0)>=3 then return end
        fx.native_scanner_attempts=(fx.native_scanner_attempts or 0)+1
        local ok,result,reason=pcall(bind,fx,hull,world,pc)
        if not ok or not result then
            log("bind deferred "..tostring(ok and reason or result))
            fx.native_scanner_wait=RETRY_S
            return
        end
        state=result
        fx.native_scanner=state
    end
    local drain=read(function()return state.appliance.ContinuousPowerDrain end)
    if type(drain)~="number" or drain~=drain or drain<0 or drain==math.huge then drain=0 end
    local active=valid(read(function()return state.station.ActiveFilter end))
    local required=active and math.max(drain,ACTIVE_LOAD_MIN) or drain
    state.scan_active=active
    state.terrain_elapsed=(state.terrain_elapsed or 0)+dt
    state.modal_grace=math.max(0,(state.modal_grace or 0)-dt)
    local pms=fx.alfa.pms
    if pms.loads[LOAD]==nil then pms.loads[LOAD]=0 end
    state.supplied=pms:can_supply_load(LOAD,required,dt)
    power_channel(fx,state.supplied and required or 0)
end

-- Call after PMS.tick and before world FX. Avoid updating native power unless
-- its actual serviceable state changed (also correct stock sim drift).
local function service_terrain(state)
    if not state.powered or not state.scan_active then
        state.terrain_cells,state.terrain_work,state.terrain_origin=nil,nil,nil
        state.terrain_version=0
        state.terrain_elapsed=0
        return
    end
    if state.terrain_elapsed<1 then return end
    state.terrain_elapsed=0
    local origin=state.hull:K2_GetActorLocation()
    local work=state.terrain_work
    if not work then
        work={row=-2,cells={},origin=origin,transform=state.hull:GetTransform()}
        state.terrain_work=work
    end
    local ok,row=pcall(Terrain.sample,state.hull,work.origin,work.row,work.transform)
    if not ok or not row then
        state.terrain_work,state.terrain_cells,state.terrain_origin=nil,nil,nil
        return
    end
    for _,cell in ipairs(row) do work.cells[#work.cells+1]=cell end
    work.row=work.row+1
    if work.row>2 then
        state.terrain_cells,state.terrain_origin=work.cells,work.origin
        state.terrain_version=(state.terrain_version or 0)+1
        state.terrain_work=nil
        local hits=0
        for _,cell in ipairs(work.cells) do if cell.depth then hits=hits+1 end end
        log("terrain version="..state.terrain_version.." hits="..hits.."/"..#work.cells)
    end
end
function Native.settle(fx)
    local state=fx and fx.native_scanner
    if not owns(state) then return end
    if state.manual_modal then
        local pc=LocalController.current(state.hull)
        local expired=not same(pc,state.manual_modal.pc)
        if not expired then
            local range=read(function()return pc.InteractComp.UWEMaxHoverTargetMeters end)
            local player=read(function()return pc.Pawn:K2_GetActorLocation()end)
            local screen=read(function()return state.station.ScreenInteraction:K2_GetComponentLocation()end)
            if type(range)=="number" and range>0 and player and screen then
                expired=(player.X-screen.X)^2+(player.Y-screen.Y)^2+(player.Z-screen.Z)^2>(range*100)^2
            end
        end
        if expired or ((state.modal_grace or 0)<=0 and not Modal.is_open(state.manual_modal)) then
            Modal.close(state.manual_modal);state.manual_modal=nil
        end
    end
    local powered=state.supplied==true and not fx.alfa.pms.power_depleted
    if not set_power(state,powered) then
        power_channel(fx,0)
        Native.cleanup(fx)
        return
    end
    local ok,err=pcall(service_terrain,state)
    if not ok then log("terrain deferred: "..tostring(err)) end
end

function Native.map(fx)
    local state=fx and fx.native_scanner
    if not owns(state) then return nil end
    return {powered=state.powered==true and state.scan_active==true,cells=state.terrain_cells,
        origin=state.terrain_origin,version=state.terrain_version}
end

function Native.active(fx)return owns(fx and fx.native_scanner) end
function Native.screen_open(fx)
    local state=fx and fx.native_scanner
    if not owns(state) then return false end
    local original=unwrap(read(function()return state.station.ScreenWidget end))
    local active=valid(original) and read(function()return original:IsActivated()end)==true
    return active or Modal.is_open(state.manual_modal)
end
-- Main raw F should let the game's original input path invoke the actual
-- native scanner when it already owns the hover. No additional F dispatch.
local function native_hover_kind(fx,pc)
    local state=fx and fx.native_scanner
    if not owns(state) then return end
    pc=pc or LocalController.current(state.hull)
    if not valid(pc) or not world_is(pc,state.world) then return end
    local interact=unwrap(read(function()return pc.InteractComp end))
    if not valid(interact) or not same(interact:GetOwner(),pc) then return end
    local info=read(function()return interact:GetHoverTarget()end)
    if not info then
        local subsystem=unwrap(read(function()return FindFirstOf("UWEInteractSubsystem")end))
        if world_is(subsystem,state.world) then info=read(function()return subsystem.HoverTarget end) end
    end
    local target=unwrap(read(function()return info.Actor end))
    local component=unwrap(read(function()return info.HitResult.Component end))
    if not same(target,state.station) then return end
    local available=read(function()return info.IsInteractable end)==true
    if same(component,state.station.ScreenInteraction) then return "screen",available end
    if same(component,state.station.Points) then return "point",available end
end
function Native.owns_native_hover(fx,pc)return native_hover_kind(fx,pc)~=nil end
-- Call once on the player's real F edge. The native action gets first chance;
-- only an exact original scanner screen hover can request the tested CommonUI
-- fallback if that native input leaves the modal closed.
function Native.request_modal(fx,pc)
    local state=fx and fx.native_scanner
    if not owns(state) or not state.powered then return false end
    local kind,available=native_hover_kind(fx,pc)
    if kind~="screen" or not available then return false end
    if state.modal_pending or Native.screen_open(fx) then return true end
    if type(ExecuteInGameThreadWithDelay)~="function" then return true end
    state.modal_pending=true
    ExecuteInGameThreadWithDelay(150,function()
        state.modal_pending=false
        if fx.native_scanner~=state or not owns(state) or not state.powered or Native.screen_open(fx) then return end
        local current=LocalController.current(state.hull)
        local kind_now,available_now=native_hover_kind(fx,current)
        if not same(current,pc) or kind_now~="screen" or not available_now then return end
        local lease,reason=Modal.open(state.station,current,"VIEWMODEL")
        if lease then state.manual_modal=lease;state.modal_grace=.6;log("native modal pushed with VIEWMODEL context")
        else log("native modal fallback deferred: "..tostring(reason)) end
    end)
    return true
end
function Native.readout(fx)
    local state=fx and fx.native_scanner
    if not owns(state) then return nil end
    local filter=unwrap(read(function()return state.station.ActiveFilter end))
    local label=filter and name(filter):match("DA_(.-)_ScannerStationFilter") or "SELECT FILTER"
    local points=list(read(function()return state.station.ActivePoints end))
    if not state.powered then return "SCANNER POWER OFF" end
    return "NATIVE SCANNER\n"..label.."\n"..tostring(points and #points or "?").." POINTS"
end
function Native.cleanup(fx)
    if not fx then return end
    local state=fx.native_scanner
    if state then power_channel(fx,0) end
    fx.native_scanner=nil
    fx.native_scanner_wait=nil
    if not state or not valid(state.station) then return end
    if state.lease_verified~=true or address(state.station)~=state.station_id
        or name(state.station)~=state.station_full_name
        or address(state.world)~=state.world_id or not world_is(state.station,state.world) then
        log("skip station cleanup without exact previously leased identity/world")
        return
    end
    if not owns(state) then log("cleaning detached station via verified instance lease") end
    Modal.close(state.manual_modal);state.manual_modal=nil
    pcall(function()state.station:CloseUI()end)
    pcall(function()
        state.appliance.OverridePower=false
        state.appliance:SetIsPowered(false)
        state.station:OnPowerStateChanged(false)
    end)
    pcall(function()state.station:SetActorEnableCollision(false);state.station:SetActorHiddenInGame(true)end)
    local ok,err=pcall(function()state.station:K2_DestroyActor()end)
    restore_legacy_table(state)
    if valid(state.station) then
        fx.native_scanner_retiring={station=state.station,id=state.station_id,name=state.station_full_name,world=state.world}
    end
    log("retired station="..tostring(state.station_id).." invoked="..tostring(ok).." error="..tostring(ok and "-" or err))
end
return Native










