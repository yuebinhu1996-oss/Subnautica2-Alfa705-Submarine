-- Pair with the X=155 cm projected-UV Alfa_BaseHull Cook.
local ARLiveCapture = {}
local USE_REFERENCE_EYE = true
local EYE = {X=409.66,Y=0.0,Z=94.87}
local LOCAL_ROTATION = {Pitch=-18.0,Yaw=180.0,Roll=0.0}
local HFOV = 132.0
local WIDTH, HEIGHT = 1600, 1200

local function read(fn)
    local ok,value=pcall(fn)
    if ok then return value end
end

local function id(object)
    return read(function()
        if object and object:IsValid() then return object:GetFullName() end
    end)
end

local function resolved(object)
    if id(object) then return object end
    local reference = read(function() return object:get() end) or read(function() return object:Get() end)
    if id(reference) then return reference end
end

local function array_count(array)
    return read(function() return array:GetArrayNum() end) or read(function() return #array end)
end

local function fname_text(value)
    local function to_string(item)
        return item and read(function() return item:ToString() end)
    end
    return to_string(value) or to_string(read(function() return value:get() end))
        or to_string(read(function() return value:Get() end)) or tostring(value)
end

local function ship_capture_targets(sub,material)
    local class=StaticFindObject("/Script/Engine.StaticMeshComponent")
    local owners,attached={sub},{}
    if pcall(function() sub:GetAttachedActors(attached,true,true) end) then
        for i=1,(array_count(attached) or 0) do
            local owner=resolved(attached[i])
            if owner then owners[#owners+1]=owner end
        end
    end
    local material_id=id(material)
    local targets,seen={},{}
    local base_count,receiver_count,outer_count,receiver_bound=0,0,0,false
    for i=1,(array_count(owners) or 0) do
        local owner=resolved(owners[i])
        local components=owner and read(function() return owner:K2_GetComponentsByClass(class) end)
        for j=1,(array_count(components) or 0) do
            local mesh=resolved(components[j])
            local name=id(mesh)
            if name and not seen[name] then
                seen[name]=true
                local asset=id(read(function() return mesh.StaticMesh end)) or "<unavailable>"
                local leaf=asset:lower():match("%.([^%.]+)$")
                local role
                if leaf=="alfa_basehull" then
                    role="BaseHull"
                    base_count=base_count+1
                elseif leaf=="sm_alfa_interiorreceiver" then
                    role="InteriorReceiver"
                    receiver_count=receiver_count+1
                elseif leaf=="sm_alfa_outershellreceiver" and id(owner)==id(sub) then
                    role="OuterShellReceiver"
                    outer_count=outer_count+1
                end
                local slots=read(function() return mesh:GetMaterialSlotNames() end)
                local count=read(function() return mesh:GetNumMaterials() end) or array_count(slots) or 0
                local ar_slots, bound={},false
                for index=0,count-1 do
                    local slot=fname_text(slots and slots[index+1])
                    local same_mid=id(read(function() return mesh:GetMaterial(index) end))==material_id
                    if same_mid or slot:lower():find("comp1_ar_dome",1,true) then
                        ar_slots[#ar_slots+1]=tostring(index)..":"..slot
                    end
                    if same_mid then bound=true end
                end
                if role=="InteriorReceiver" and bound then receiver_bound=true end
                if role or #ar_slots>0 then
                    targets[#targets+1]={component=mesh,owner=owner,name=name,asset=asset,
                        role=role or "OtherAR",slots=table.concat(ar_slots,","),bound=bound}
                    print(string.format("[ALFA-705][AR] target role=%s component=%s asset=%s ar_slots=%s active_mid=%s collision=%s",
                        role or "OtherAR",name,asset,table.concat(ar_slots,","),tostring(bound),
                        tostring((read(function() return mesh:GetCollisionEnabled() end)))))
                end
            end
        end
    end
    assert(base_count==1 and receiver_count==1 and outer_count==1,
        string.format("497 hull target count differs: BaseHull=%d InteriorReceiver=%d OuterShellReceiver=%d",base_count,receiver_count,outer_count))
    assert(receiver_bound,"497 InteriorReceiver does not use the bound live AR MID")
    return targets
end

local function capture_position()
    if USE_REFERENCE_EYE then return EYE end
    -- Use the same optical axis and intrinsics. Only move the origin outside the nose.
    local bow_x=-180.0
    return {X=bow_x,Y=0.0,Z=EYE.Z+(EYE.X-bow_x)*math.tan(math.rad(LOCAL_ROTATION.Pitch))}
end

local function vector(value)
    return {X=value.X,Y=value.Y,Z=value.Z}
end

local function rotator(value)
    return {Pitch=value.Pitch,Yaw=value.Yaw,Roll=value.Roll}
end

local function angle_error(actual, expected)
    local dot=actual.X*expected.X+actual.Y*expected.Y+actual.Z*expected.Z
    local magnitude=math.sqrt(actual.X^2+actual.Y^2+actual.Z^2)
    assert(magnitude>0,"capture direction has zero length")
    return math.deg(math.acos(math.max(-1,math.min(1,dot/magnitude))))
end

local function verify_capture_pose(component,mathlib,transform,local_position,phase)
    local actual_pos=mathlib:InverseTransformLocation(transform,vector(component:K2_GetComponentLocation()))
    local forward=mathlib:InverseTransformDirection(transform,vector(component:GetForwardVector()))
    local up=mathlib:InverseTransformDirection(transform,vector(component:GetUpVector()))
    local pitch,yaw=math.rad(LOCAL_ROTATION.Pitch),math.rad(LOCAL_ROTATION.Yaw)
    local cp,sp,cy,sy=math.cos(pitch),math.sin(pitch),math.cos(yaw),math.sin(yaw)
    local expected_forward={X=cp*cy,Y=cp*sy,Z=sp}
    local expected_up={X=-sp*cy,Y=-sp*sy,Z=cp}
    local forward_error,up_error=angle_error(forward,expected_forward),angle_error(up,expected_up)
    local position_error=math.sqrt((actual_pos.X-local_position.X)^2+(actual_pos.Y-local_position.Y)^2
        +(actual_pos.Z-local_position.Z)^2)
    local atan2=math.atan2 or math.atan
    local actual_pitch=math.deg(atan2(forward.Z,math.sqrt(forward.X^2+forward.Y^2)))
    local actual_yaw=math.deg(atan2(forward.Y,forward.X))
    local world_rotation=component:K2_GetComponentRotation()
    print(string.format("[ALFA-705][AR] X257 native pose phase=%s eye_cm=%.2f,%.2f,%.2f local_yaw=%.3f pitch=%.3f world_pitch=%.3f position_error_cm=%.4f forward_error_deg=%.4f up_error_deg=%.4f",
        phase,actual_pos.X,actual_pos.Y,actual_pos.Z,actual_yaw,actual_pitch,world_rotation.Pitch,
        position_error,forward_error,up_error))
    assert(position_error<=0.20 and forward_error<=0.10 and up_error<=0.10,
        "native projection pose does not match the X257 UV reference")
end

local function actor_names_from(array)
    local seen={}
    local count=array_count(array)
    for i=1,(count or 0) do
        local object=resolved(array[i])
        if object then seen[id(object)]=true end
    end
    return seen,count
end

local function targets_hidden(targets,component_names,owner_names,method)
    local all=true
    for _,entry in ipairs(targets) do
        local hidden=component_names[entry.name]==true or owner_names[id(entry.owner)]==true
        all=all and hidden
        print(string.format("[ALFA-705][AR] hidden role=%s component=%s via=%s confirmed=%s",
            entry.role,entry.name,method,tostring(hidden)))
    end
    return all
end

local function isolate_geometry(component,alfa,sub,pawn,targets)
    local actors,known={},{}
    local function add(actor)
        local name=id(actor)
        if name and not known[name] then
            actors[#actors+1]=actor
            known[name]=true
        end
    end
    add(sub)
    add(pawn)
    for _,entry in ipairs(targets) do add(entry.owner) end
    if id(pawn) then
        local attached={}
        if pcall(function() pawn:GetAttachedActors(attached,true,true) end) then
            for i=1,(array_count(attached) or 0) do add(resolved(attached[i])) end
        end
    end
    if alfa.fx then
        for _,item in ipairs(alfa.fx.prompt_actors or {}) do add(item.actor) end
        for _,item in ipairs(alfa.fx.live_console_screens or {}) do add(item.actor) end
        add(alfa.fx.comp6_water_plane)
    end

    local hidden_names,hidden_count
    local components_ok,components_error=pcall(function()
        for _,actor in ipairs(actors) do component:HideActorComponents(actor,true) end
        for _,entry in ipairs(targets) do component:HideComponent(entry.component) end
        hidden_names,hidden_count=actor_names_from(component.HiddenComponents)
    end)
    if not components_ok then print("[ALFA-705][AR] component hiding unavailable: "..tostring(components_error)) end
    if components_ok and targets_hidden(targets,hidden_names,{},"HiddenComponents") then
        print("[ALFA-705][AR] AR render targets isolated with HiddenComponents count="..tostring(hidden_count))
        return
    end

    local actor_names=read(function()
        component.HiddenActors=actors
        return actor_names_from(component.HiddenActors)
    end) or {}
    assert(targets_hidden(targets,hidden_names or {},actor_names,"HiddenActors+HiddenComponents"),
        "self-capture isolation could not be verified for all AR render targets")
end

local function flag_active(component,name)
    local flags=component:GetShowFlagSettings()
    for i=1,(array_count(flags) or 0) do
        local raw=flags[i]
        local flag=read(function() if raw.ShowFlagName~=nil then return raw end end)
            or read(function() return raw:get() end)
        local value=flag and read(function() return flag.ShowFlagName end)
        local flag_name=read(function() return value:ToString() end) or tostring(value)
        if flag_name==name then return flag.Enabled end
    end
end

local function configure_scene_flags(component)
    -- Native PointLights and SpotLights are not UPrimitiveComponents. Exclude them
    -- from this capture rather than altering any light used by the player's view.
    component:SetShowFlagSettings({
        {ShowFlagName=FString("PointLights"),Enabled=false},
        {ShowFlagName=FString("SpotLights"),Enabled=true},
        {ShowFlagName=FString("AntiAliasing"),Enabled=true},
        {ShowFlagName=FString("TemporalAA"),Enabled=true},
    })
    local point=read(function() return flag_active(component,"PointLights") end)
    local spot=read(function() return flag_active(component,"SpotLights") end)
    print(string.format("[ALFA-705][AR] private point_lights=%s spot_lights=%s temporal_history=%s",
        tostring(point),tostring(spot),tostring(component.bAlwaysPersistRenderingState)))
    assert(point==false and spot==true,"fill isolation and exterior spot visibility did not read back as disabled")
end

local function release_target(rendering, texture)
    if id(rendering) and id(texture) then pcall(function() rendering:ReleaseRenderTarget2D(texture) end) end
end

function ARLiveCapture.cleanup(alfa)
    local camera,texture=alfa.ar_capture_actor,alfa.ar_render_target
    alfa.ar_capture_actor,alfa.ar_render_target,alfa.ar_low_light=nil,nil,nil
    if id(camera) then pcall(function() camera:K2_DestroyActor() end) end
    if id(texture) then
        local rendering=StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        release_target(rendering,texture)
    end
end

function ARLiveCapture.setup(alfa,world,sub_actor,sub_loc,yaw_deg,ar_dome_mids,pawn)
    ARLiveCapture.cleanup(alfa)
    if not (id(world) and id(sub_actor)) then return false,"invalid world or sub" end
    local material=ar_dome_mids and #ar_dome_mids==1 and ar_dome_mids[1]
    if not id(material) then return false,"expected one X257 AR Dome MID" end

    local cls=StaticFindObject("/Script/Engine.SceneCapture2D")
    local rendering=StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    if not (id(cls) and id(rendering) and id(mathlib)) then return false,"missing engine classes" end

    local camera,texture,original,parameter
    local ok,reason=pcall(function()
        parameter=FName("SlateUI")
        original=material:K2_GetTextureParameterValue(parameter)
        assert(id(original),"AR MID original SlateUI texture unavailable")
        -- Ask the native allocator for the complete mip chain at full size.
        texture=rendering:CreateRenderTarget2D(world,WIDTH,HEIGHT,3,{R=.02,G=.08,B=.14,A=1},true,false)
        assert(id(texture),"target allocation failed")
        -- Reflected sampler requests are logged separately from GPU sampling.
        local sampler_ok,sampler_error=pcall(function()
            texture.AddressX,texture.AddressY=1,1
            texture.MipsAddressU,texture.MipsAddressV=1,1
            texture.Filter,texture.MipsSamplerFilter=2,2
        end)
        if not sampler_ok then print("[ALFA-705][AR] sampler request failed: "..tostring(sampler_error)) end
        assert(texture.SizeX==WIDTH and texture.SizeY==HEIGHT,"render-target aspect or size differs")

        local transform=sub_actor:GetTransform()
        local local_position=capture_position()
        local position=mathlib:TransformLocation(transform,local_position)
        camera=world:SpawnActor(cls,position,{Pitch=0.0,Yaw=0.0,Roll=0.0})
        assert(id(camera),"capture actor unavailable")
        local component=camera.CaptureComponent2D
        assert(id(component),"capture component unavailable")
        component:SetMobility(2)
        assert(camera:K2_AttachToActor(sub_actor,FName("None"),1,1,1,false),"capture attach failed")
        -- Apply plain Lua XYZ/rotator tables after attachment. Shipping observed
        -- a horizontal capture when relying on the spawn rotation alone.
        camera:K2_SetActorRelativeLocation(vector(local_position),false,{},true)
        camera:K2_SetActorRelativeRotation(rotator(LOCAL_ROTATION),false,{},true)
        verify_capture_pose(component,mathlib,transform,local_position,"after_relative_write")
        component.ProjectionType,component.FOVAngle=0,HFOV
        component.bUseCustomProjectionMatrix,component.Overscan=false,0.0
        component.TextureTarget,component.CaptureSource=texture,2
        component.bCaptureEveryFrame,component.bCaptureOnMovement=true,false
        component.bAlwaysPersistRenderingState=true
        local taa=read(function() component.bForceTAA=true;return component.bForceTAA end)
        component.MaxViewDistanceOverride=-1.0

        local targets=ship_capture_targets(sub_actor,material)
        local hide_ok,hide_error=pcall(isolate_geometry,component,alfa,sub_actor,pawn,targets)
        local flags_ok,flags_error=pcall(configure_scene_flags,component)
        if not hide_ok then print("[ALFA-705][AR] hide failed: "..tostring(hide_error)) end
        if not flags_ok then print("[ALFA-705][AR] capture flags unavailable: "..tostring(flags_error)) end
        assert(not USE_REFERENCE_EYE or (hide_ok and flags_ok),"inner projection isolation unavailable; use external-origin variant")
        verify_capture_pose(component,mathlib,transform,local_position,"before_material_bind")
        material:SetTextureParameterValue(parameter,texture)
        assert(id(material:K2_GetTextureParameterValue(parameter))==id(texture),"AR texture bind readback differs")
        print(string.format("[ALFA-705][AR] X257 source=%s eye_cm=%.2f,%.2f,%.2f local_yaw=%.1f pitch=%.1f FOV=%.1f RT=%dx%d format=%s mip=%s filter=%s TAA=%s",
            USE_REFERENCE_EYE and "reference-eye" or "external-axis",local_position.X,local_position.Y,local_position.Z,
            LOCAL_ROTATION.Yaw,LOCAL_ROTATION.Pitch,component.FOVAngle,texture.SizeX,texture.SizeY,
            tostring(texture.RenderTargetFormat),tostring(texture.bAutoGenerateMips),tostring(texture.Filter),tostring(taa)))
    end)
    if not ok then
        if id(original) and parameter then pcall(function() material:SetTextureParameterValue(parameter,original) end) end
        if id(camera) then pcall(function() camera:K2_DestroyActor() end) end
        release_target(rendering,texture)
        print("[ALFA-705][AR] X257 projection unavailable: "..tostring(reason))
        return false,tostring(reason)
    end
    alfa.ar_capture_actor,alfa.ar_render_target=camera,texture
    return true,"ok"
end

local SATURATION_AXES = {"X", "Y", "Z", "W"}

local function override_flag(value)
    assert(type(value)=="boolean" or value==0 or value==1, "AR post-process override unavailable")
    return value==true or value==1
end

local function read_grade(component)
    local settings=component.PostProcessSettings
    local vector=settings.ColorSaturation
    local saturation={X=vector.X,Y=vector.Y,Z=vector.Z,W=vector.W}
    local bias,weight=settings.AutoExposureBias,component.PostProcessBlendWeight
    for _,axis in ipairs(SATURATION_AXES) do
        assert(type(saturation[axis])=="number" and math.abs(saturation[axis])<1000, "AR saturation unavailable")
    end
    assert(type(bias)=="number" and math.abs(bias)<1000 and type(weight)=="number"
        and weight>=0 and weight<=1, "AR exposure unavailable")
    return {bias=bias, bias_override=override_flag(settings.bOverride_AutoExposureBias),weight=weight,
        saturation=saturation, saturation_override=override_flag(settings.bOverride_ColorSaturation)}
end

local function saturation_matches(a,b)
    if a.saturation_override~=b.saturation_override then return false end
    for _,axis in ipairs(SATURATION_AXES) do
        if math.abs(a.saturation[axis]-b.saturation[axis])>1e-5 then return false end
    end
    return true
end

local function grade_matches(a,b)
    return a.bias_override==b.bias_override and math.abs(a.bias-b.bias)<1e-5
        and math.abs(a.weight-b.weight)<1e-5 and saturation_matches(a,b)
end

local function write_grade(component,desired)
    local before=read_grade(component)
    if grade_matches(before,desired) then return true end
    local settings=component.PostProcessSettings
    if not saturation_matches(before,desired) then
        local vector=settings.ColorSaturation
        for _,axis in ipairs(SATURATION_AXES) do vector[axis]=desired.saturation[axis] end
        local current=settings.ColorSaturation
        for _,axis in ipairs(SATURATION_AXES) do
            if math.abs(current[axis]-desired.saturation[axis])>1e-5 then
                settings.ColorSaturation=vector
                break
            end
        end
        settings.bOverride_ColorSaturation=desired.saturation_override
    end
    settings.AutoExposureBias=desired.bias
    settings.bOverride_AutoExposureBias=desired.bias_override
    local after=read_grade(component)
    if math.abs(after.bias-desired.bias)>1e-5 or after.bias_override~=desired.bias_override
        or not saturation_matches(after,desired) then
        component.PostProcessSettings=settings
    end
    component.PostProcessBlendWeight=desired.weight
    return grade_matches(read_grade(component),desired)
end

local function address(object)
    return read(function()
        if object and object:IsValid() then
            local value=object:GetAddress()
            if type(value)=="number" and value~=0 then return value end
        end
    end)
end

local function owned_forward_camera(alfa,world)
    local camera=alfa.ar_capture_actor
    local world_id=address(world)
    if not (address(camera) and world_id and address(camera:GetWorld())==world_id) then return end
    local component=camera.CaptureComponent2D
    local texture_id=address(alfa.ar_render_target)
    local component_id=address(component)
    if component_id and texture_id and address(component.TextureTarget)==texture_id then
        return {component=component,component_id=component_id,texture_id=texture_id,world_id=world_id}
    end
end

local function same_camera(mode,owner)
    return owner and mode.component_id==owner.component_id
        and mode.texture_id==owner.texture_id and mode.world_id==owner.world_id
end

-- Native twilight can have daylight=0. Require agreement with the native clock
-- and actual Night phase before enabling even a numerically neutral override.
local NIGHT_START_MINUTE = 21*60+15
local NIGHT_END_MINUTE = 2*60+20
local NIGHT_ABSOLUTE_BIAS = 4.25
local NIGHT_SATURATION_W = 0
local CHECK_SECONDS = .4

local function night_clock(world)
    local time=world.GameState.TimeOfDayComponent
    if not address(time) then return false end
    local fraction=time:GetTimeOfDayFraction()
    local daylight=time:GetNormalizedDaylight()
    local phase=time:GetDayPhase()
    if type(fraction)~="number" or not (fraction>=0 and fraction<1)
        or type(daylight)~="number" or not (daylight>=0 and daylight<=.001)
        or phase~=1 then return false end
    local minute=fraction*1440
    return minute>=NIGHT_START_MINUTE or minute<NIGHT_END_MINUTE
end

local function player_ready(alfa,world)
    local pilot=alfa.pilot
    return pilot and pilot.active and not pilot.exiting and pilot:ready_for_helm()
        and pilot:owns_pilot_pair() and pilot:has_seat_attachment()
        and address(pilot.controller:GetWorld())==address(world) and address(world)~=nil
end

local function restore_grade(component,mode)
    if not mode.touched then return true end
    local ok,confirmed=pcall(write_grade,component,mode.baseline)
    if not (ok and confirmed) then return false end
    mode.touched=false
    print("[ALFA-705][AR] Helm grade baseline restored")
    return true
end

function ARLiveCapture.tick_helm_low_light(alfa,world,dt)
    local mode=alfa.ar_low_light
    if not mode then return end
    local world_id=address(world)
    if not world_id then return end
    if world_id~=mode.world_id then
        alfa.ar_low_light=nil
        return
    end
    local ready=read(function() return player_ready(alfa,world) end)
    if not ready then mode.armed=false end
    mode.elapsed=mode.elapsed+dt
    if mode.armed and mode.elapsed<CHECK_SECONDS then return end
    mode.elapsed=0
    local owner=read(function() return owned_forward_camera(alfa,world) end)
    if not same_camera(mode,owner) then return end
    if not mode.armed then
        if restore_grade(owner.component,mode) then alfa.ar_low_light=nil end
        return
    end
    local night=read(function() return owner.component.CaptureSource==2 and night_clock(world) end)
    if not night then
        mode.confirmed=false
        if not restore_grade(owner.component,mode) then mode.armed=false end
        return
    end
    if mode.touched then return end
    if not mode.confirmed then mode.confirmed=true;return end
    local original=mode.baseline.saturation
    local desired={
        bias=NIGHT_ABSOLUTE_BIAS,bias_override=true,weight=mode.baseline.weight,
        saturation={X=original.X,Y=original.Y,Z=original.Z,W=NIGHT_SATURATION_W},
        saturation_override=true,
    }
    mode.touched=true
    local ok,matched=pcall(write_grade,owner.component,desired)
    if not (ok and matched) then
        mode.armed=false
        local restored=restore_grade(owner.component,mode)
        print("[ALFA-705][AR] Helm grade failed, baseline verified="..tostring(restored))
        if restored then alfa.ar_low_light=nil end
        return
    end
    print(("[ALFA-705][AR] Helm grade applied: bias %.3f sat %.3f source 2"):format(
        NIGHT_ABSOLUTE_BIAS,NIGHT_SATURATION_W))
end

function ARLiveCapture.toggle_helm_low_light(alfa,world)
    local unavailable="AR low-light view unavailable"
    if not read(function() return player_ready(alfa,world) end) then return false,unavailable end
    local owner=read(function() return owned_forward_camera(alfa,world) end)
    if not owner then return false,unavailable end
    local mode=alfa.ar_low_light
    if mode then
        if not same_camera(mode,owner) then return false,unavailable end
        mode.armed=false
        if not restore_grade(owner.component,mode) then return false,unavailable end
        alfa.ar_low_light=nil
        return true,"AR low-light view OFF"
    end
    if read(function() return owner.component.CaptureSource end)~=2 then return false,unavailable end
    local baseline=read(function() return read_grade(owner.component) end)
    if not baseline or baseline.weight<.99 then return false,unavailable end
    alfa.ar_low_light={armed=true,elapsed=0,baseline=baseline,world_id=owner.world_id,
        component_id=owner.component_id,texture_id=owner.texture_id}
    return true,"AR low-light view armed for night"
end

return ARLiveCapture
