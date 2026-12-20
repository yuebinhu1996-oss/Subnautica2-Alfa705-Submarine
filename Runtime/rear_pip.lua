local function read(f) local ok,v=pcall(f); if ok then return v end end
local function id(o) return read(function()if o and o:IsValid() then local a=o:GetAddress(); if a~=0 then return a end end end) end
local function name(o) return read(function()if id(o) then return o:GetFullName() end end) end
local function members(kind)
    local r=read(function()return FindAllOf(kind)end)
    return type(r)=="table" and r or {}
end
local function belongs(a,w) return id(w)~=nil and id(read(function()return a:GetWorld()end))==id(w) end
local function proof(hull,front)
    local mesh_cls=StaticFindObject("/Script/Engine.StaticMeshComponent")
    if not id(mesh_cls) then return end
    local comp=hull:K2_GetComponentsByClass(mesh_cls)
    local n=read(function()return comp:GetArrayNum()end) or #comp
    local saved={}
    for i=1,n do
        local c=comp[i]
        if not id(c) then local raw=c;c=read(function()return raw:get()end) end
        local asset=name(read(function()return c.StaticMesh end))
        local short=asset and asset:lower():match("%.([^%.]+)$")
        local slot=({alfa_basehull=15,sm_alfa_interiorreceiver=9})[short]
        if slot then
            if saved[short] then return end
            local mat=c:GetMaterial(slot)
            local p=mat and mat.Parent
            local rt=mat and mat:K2_GetTextureParameterValue(FName("SlateUI"))
            if not id(mat) or not id(p) or id(rt)~=id(front) then return end
            saved[short]={mid=id(mat),parent=id(p),rt=id(rt)}
            saved.parent=p
        end
    end
    local a,b=saved.alfa_basehull,saved.sm_alfa_interiorreceiver
    if not a or not b or a.mid~=b.mid or a.parent~=b.parent then return end
    local correct="/Game/UI/Materials/MI_UI_WidgetComponent_Opaque_OneSided_NoExposure.MI_UI_WidgetComponent_Opaque_OneSided_NoExposure"
    local p=name(saved.parent)
    if not p or p:sub(-#correct)~=correct then return end
    return saved
end
local function same_slots(a,b)
    return a and b and a.alfa_basehull.mid==b.alfa_basehull.mid
        and a.sm_alfa_interiorreceiver.mid==b.sm_alfa_interiorreceiver.mid
        and a.alfa_basehull.rt==b.alfa_basehull.rt and a.sm_alfa_interiorreceiver.rt==b.sm_alfa_interiorreceiver.rt
end
local RearPIP={}
local EXPECTED_VIEW=16/9
local PERIOD,LOAD=.1,3
local PATH="/Game/Mods/AlfaSubMod/QA/SM_Alfa_QA_RearPIP_X257"
local LEAF="SM_Alfa_QA_RearPIP_X257"
local STERN={X=6200,Y=0,Z=95}
local feeds={
    [1]={name='BOW',position={X=-180,Y=0,Z=110},rotation={Pitch=-5,Yaw=180,Roll=0}},
    [2]={name='SAIL',position={X=1815,Y=0,Z=700},rotation={Pitch=-10,Yaw=180,Roll=0}},
    [3]={name='STERN',position=STERN,rotation={Pitch=-5,Yaw=0,Roll=0}},
}
local ZERO={X=0,Y=0,Z=0}

local function report(text)
    print("[ALFA-705][REAR PIP] "..text)
end

local function release(state)
    if id(state.overlay) then
        pcall(function()state.overlay:SetActorHiddenInGame(true)end)
        pcall(function()state.overlay:K2_DestroyActor()end)
    end
    if id(state.camera) then pcall(function()state.camera:K2_DestroyActor()end) end
    if id(state.rt) and id(state.krl) then pcall(function()state.krl:ReleaseRenderTarget2D(state.rt)end) end
end

function RearPIP.stop(alfa,world,dispose)
    if dispose then alfa.helm_camera_selection=nil end
    if alfa.tactical then alfa.tactical:set_rear_pip(false) end
    local state=alfa.rear_pip
    if not state then return end
    local wid=id(world)
    if not wid or wid~=state.world or name(world)~=state.world_name then
        if wid then alfa.rear_pip=nil end
        return
    end
    if state.visible then
        local hidden=read(function()
            state.overlay:SetActorHiddenInGame(true)
            return state.overlay.bHidden
        end)
        if hidden~=true and hidden~=1 then dispose=true end
        state.visible=false
        report("off")
    end
    state.elapsed=PERIOD
    if dispose then
        release(state)
        alfa.rear_pip=nil
    end
end

function RearPIP.retire(alfa)
    alfa.helm_camera_selection=nil
    alfa.rear_pip=nil
    alfa.rear_pip_failed_hull=nil
    if alfa.tactical then alfa.tactical:set_rear_pip(false) end
end

local function owns_ready(alfa,world)
    local pilot=alfa.pilot
    local seat=pilot and pilot.seat
    local pc=pilot and pilot.controller
    if not (seat and seat.committed and pilot.active and not pilot.exiting and (not pilot.helm_wait_for_release or alfa.helm_camera_selection ~= nil)
        and pilot:ready_for_helm() and pilot:owns_pilot_pair() and pilot:has_seat_attachment()
        and belongs(pc,world) and pc:IsLocalPlayerController()
        and id(seat.pawn) and id(pc.Pawn)==id(seat.pawn) and belongs(seat.pawn,world)
        and belongs(alfa.sub_actor,world)) then return end
    return pilot,seat,pc
end

local function fits(pc)
    local fov=pc.PlayerCameraManager:GetFOVAngle()
    -- Narrower and wider native views share the fitted X257 mesh only on its validated aspect.
    if type(fov)~="number" or fov<79.95 or fov>110.05 then return false end
    local ui=StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    if not id(ui) then return false end
    local size=ui:GetViewportSize(pc)
    return size and type(size.X)=="number" and type(size.Y)=="number"
        and size.X>0 and size.Y>0 and math.abs(size.X/size.Y-EXPECTED_VIEW)<.02
end

local function translated(maths,hull,point)
    return maths:TransformLocation(hull:GetTransform(),point)
end

local function attach(actor,hull,position,rotation)
    assert(actor:K2_AttachToActor(hull,FName("None"),1,1,1,false),"attach failed")
    actor:K2_SetActorRelativeLocation(position,false,{},true)
    actor:K2_SetActorRelativeRotation(rotation,false,{},true)
    assert(id(actor:GetAttachParentActor())==id(hull),"native parent mismatch")
end

local function setup(state,alfa,hull,world)
    local front=alfa.ar_render_target
    local original=proof(hull,front)
    assert(id(front) and original,"native stock AR slots unavailable")
    local mesh=StaticFindObject(PATH.."."..LEAF)
    if not id(mesh) then
        local helpers=StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
        assert(id(helpers),"overlay asset helper unavailable")
        mesh=helpers:GetAsset({PackageName=FName(PATH),AssetName=FName(LEAF)})
    end
    local mesh_name=name(mesh)
    local exact=PATH.."."..LEAF
    assert(mesh_name and mesh_name:sub(-#exact)==exact,"cooked curved overlay missing")
    local maths=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local capture_class=StaticFindObject("/Script/Engine.SceneCapture2D")
    local mesh_actor_class=StaticFindObject("/Script/Engine.StaticMeshActor")
    local krl=StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    assert(id(maths) and id(capture_class) and id(mesh_actor_class) and id(krl),"native rear resources unavailable")
    state.krl=krl
    local rt=krl:CreateRenderTarget2D(world,640,480,3,{R=0,G=0,B=0,A=1},false,false)
    local manual=alfa.fx and alfa.fx.console_capture
    assert(id(rt) and id(rt)~=id(front) and (not manual or id(rt)~=id(manual.rt)) and rt.SizeX==640 and rt.SizeY==480,
        "independent rear RT unavailable")
    state.rt=rt

    local camera=world:SpawnActor(capture_class,translated(maths,hull,STERN),hull:K2_GetActorRotation())
    state.camera=camera
    assert(belongs(camera,world),"rear camera world mismatch")
    local capture=camera.CaptureComponent2D
    capture:SetMobility(2)
    capture.bCaptureEveryFrame,capture.bCaptureOnMovement=false,false
    capture.TextureTarget,capture.CaptureSource=rt,2
    capture.FOVAngle,capture.MaxViewDistanceOverride=85,25000
    capture.bAlwaysPersistRenderingState=true
    attach(camera,hull,STERN,{Pitch=-5,Yaw=0,Roll=0})
    assert(id(capture.TextureTarget)==id(rt) and capture.CaptureSource==2
        and capture.bCaptureEveryFrame==false and capture.bCaptureOnMovement==false,"rear capture configuration not confirmed")
    local transform=hull:GetTransform()
    local placed=maths:InverseTransformLocation(transform,capture:K2_GetComponentLocation())
    local facing=maths:InverseTransformDirection(transform,capture:GetForwardVector())
    assert(math.abs(placed.X-STERN.X)+math.abs(placed.Y-STERN.Y)+math.abs(placed.Z-STERN.Z)<2
        and facing.X>.98 and math.abs(facing.Y)<.02 and facing.Z<-.05,"rear scene pose not confirmed")
    state.capture=capture
    state.camera_index=3

    local overlay=world:SpawnActor(mesh_actor_class,hull:K2_GetActorLocation(),hull:K2_GetActorRotation())
    state.overlay=overlay
    assert(belongs(overlay,world),"overlay actor world mismatch")
    overlay:SetActorHiddenInGame(true)
    overlay:SetActorEnableCollision(false)
    local comp=overlay.StaticMeshComponent
    comp:SetMobility(2)
    comp:SetCollisionEnabled(0)
    comp:SetGenerateOverlapEvents(false)
    comp:SetCastShadow(false)
    comp:SetHiddenInSceneCapture(true)
    assert(comp:SetStaticMesh(mesh),"curved overlay mesh assign failed")
    local eye_delta={X=20.76,Y=0,Z=-34.0} -- clear raised starboard display
    attach(overlay,hull,eye_delta,{Pitch=0,Yaw=0,Roll=0})
    local at=comp.RelativeLocation
    local rot=comp.RelativeRotation
    local scale=comp.RelativeScale3D
    assert(math.abs(at.X-eye_delta.X)+math.abs(at.Y)+math.abs(at.Z-eye_delta.Z)<.06
        and math.abs(rot.Pitch)+math.abs(rot.Yaw)+math.abs(rot.Roll)<.06
        and math.abs(scale.X-1)+math.abs(scale.Y-1)+math.abs(scale.Z-1)<.005,"overlay transform not confirmed")
    local hidden,shadow=comp.bHiddenInSceneCapture,comp.CastShadow
    assert(comp:GetNumMaterials()==1 and (hidden==true or hidden==1) and (shadow==false or shadow==0)
        and comp:GetCollisionEnabled()==0 and comp:GetGenerateOverlapEvents()==false
        and overlay:GetActorEnableCollision()==false,"overlay nonphysical capture exclusion unreadable")
    local mid=comp:CreateDynamicMaterialInstance(0,original.parent,FName("None"))
    assert(id(mid) and id(mid)~=original.alfa_basehull.mid and id(comp:GetMaterial(0))==id(mid),"new stock rear MID unavailable")
    local slate=FName("SlateUI")
    mid:SetTextureParameterValue(slate,rt)
    assert(id(mid:K2_GetTextureParameterValue(slate))==id(rt) and same_slots(original,proof(hull,front)),
        "rear attach changed original SlateUI")
    state.elapsed=PERIOD
end

-- The automatic reversing view shares the existing RT and overlay with manual
-- bow/sail/stern views. Selection creates no extra per-frame capture object.
function RearPIP.select(alfa,index)
    if not feeds[index] then return false,'Camera unavailable' end
    local seat=alfa.pilot and alfa.pilot.seat
    if not seat then return false,'Take the command seat first' end
    if alfa.helm_camera_selection and alfa.helm_camera_selection.index==index and alfa.helm_camera_selection.seat==seat then
        alfa.helm_camera_selection=nil
        return true,'Exterior camera off'
    end
    alfa.helm_camera_selection={index=index,seat=seat,hull=id(alfa.sub_actor)}
    return true,feeds[index].name..' camera requested'
end

local function position_feed(state,hull,index)
    if state.camera_index==index then return true end
    local feed=feeds[index]
    if not feed then return false end
    local ok=pcall(function()
        state.overlay:SetActorHiddenInGame(true)
        state.visible=false
        attach(state.camera,hull,feed.position,feed.rotation)
        local maths=StaticFindObject('/Script/Engine.Default__KismetMathLibrary')
        local pose=maths:InverseTransformLocation(hull:GetTransform(),state.capture:K2_GetComponentLocation())
        local facing=maths:InverseTransformDirection(hull:GetTransform(),state.capture:GetForwardVector())
        assert(math.abs(pose.X-feed.position.X)+math.abs(pose.Y-feed.position.Y)+math.abs(pose.Z-feed.position.Z)<2,
            'manual camera position did not read back')
        assert((index==3 and facing.X>.96 or index~=3 and facing.X<-.96) and math.abs(facing.Y)<.02,
            'manual camera orientation did not read back')
        state.camera_index=index
        state.elapsed=PERIOD
        report('selected '..feed.name)
    end)
    return ok
end

function RearPIP.prepare(alfa,world,axes,dt)
    local matched,pilot,seat,pc=pcall(owns_ready,alfa,world)
    local hull=alfa.sub_actor
    local state=alfa.rear_pip
    if not matched or not pilot or (state and (state.seat~=seat or state.hull~=id(hull))) then
        return RearPIP.stop(alfa,world,true)
    end
    local manual=alfa.helm_camera_selection
    if manual and (manual.seat~=seat or manual.hull~=id(hull)) then
        alfa.helm_camera_selection=nil
        manual=nil
    end
    local selected=(not pilot.helm_wait_for_release and axes and axes.forward<0) and 3 or (manual and manual.index)
    if not selected or dt<=0 or alfa.pms.power_depleted
        or not alfa.pms:can_supply_load("ext_cameras",LOAD,dt)
        or read(function()return fits(pc)end)~=true then
        return RearPIP.stop(alfa,world,false)
    end
    local hull_id=id(hull)
    if alfa.rear_pip_failed_hull==hull_id then return end
    if not state then
        state={world=id(world),world_name=name(world),seat=seat,hull=hull_id,elapsed=PERIOD}
        alfa.rear_pip=state
        local ok,err=pcall(setup,state,alfa,hull,world)
        if not ok then
            RearPIP.stop(alfa,world,true)
            alfa.rear_pip_failed_hull=hull_id
            report("unavailable: "..tostring(err))
            return
        end
    end
    if not position_feed(state,hull,selected) then
        RearPIP.stop(alfa,world,true)
        report('camera pose rejected')
        return
    end
    alfa.tactical:set_rear_pip(true)
end

function RearPIP.render(alfa,world,dt)
    local state=alfa.rear_pip
    if not state or not alfa.tactical.rear_pip_active then return end
    if alfa.pms.power_depleted or id(world)~=state.world then return RearPIP.stop(alfa,world,false) end
    state.elapsed=state.elapsed+dt
    if state.elapsed<PERIOD then return end
    state.elapsed=state.visible and math.min(state.elapsed-PERIOD,PERIOD*.5) or 0
    local rendered,err=pcall(function()
        assert(id(state.overlay) and id(state.capture) and id(state.capture.TextureTarget)==id(state.rt),"rear capture lost")
        state.capture:CaptureScene()
        state.captures=(state.captures or 0)+1
        if not state.visible then
            state.overlay:SetActorHiddenInGame(false)
            local hidden=state.overlay.bHidden
            assert(hidden==false or hidden==0,"native rear overlay could not show")
            state.visible=true
            report("on | source=2 | hz<=10 | rear=640x480 | feed="..feeds[state.camera_index].name)
        end
    end)
    if not rendered then
        alfa.rear_pip_failed_hull=state.hull
        RearPIP.stop(alfa,world,true)
        report("capture aborted: "..tostring(err))
    end
end
return RearPIP
