-- Two hull-scoped, shadowless exterior lights. Actual electrical demand is
-- requested before PMS settlement and illumination is applied only after it.
local Lights={}
local CHANNEL='helm_floodlights'
local LOAD=8.0
local INTENSITY=90000.0
local function read(fn)
    local ok,result=pcall(fn)
    if ok then return result end
end
local function id(obj)
    return read(function() if obj and obj:IsValid() then return obj:GetAddress() end end)
end
local function visibility(state,enabled)
    if state.lit==enabled then return true end
    local ok=pcall(function()
        for _,actor in ipairs(state.actors) do
            assert(id(actor), 'floodlight actor invalid')
            local comp=read(function() return actor.SpotLightComponent end) or read(function() return actor.LightComponent end)
            assert(id(comp),'floodlight component invalid')
            comp:SetVisibility(enabled,false)
            assert(comp:IsVisible()==enabled,'floodlight visibility did not read back')
        end
    end)
    if ok then state.lit=enabled end
    return ok
end
function Lights.cleanup(fx)
    local state=fx.helm_light_pair
    fx.helm_light_pair=nil
    if state and fx.alfa.pms and fx.alfa.pms.loads and fx.alfa.pms.loads[CHANNEL]~=nil then fx.alfa.pms:set_load(CHANNEL,0) end
    if not state then return end
    for _,actor in ipairs(state.actors) do
        if id(actor) then
            pcall(function() actor:SetActorHiddenInGame(true) end)
            pcall(function() actor:K2_DestroyActor() end)
        end
    end
end
local function spawn(fx)
    local a=fx.alfa
    local hull=a.sub_actor
    local world=hull:GetWorld()
    local maths=StaticFindObject('/Script/Engine.Default__KismetMathLibrary')
    local class=StaticFindObject('/Script/Engine.SpotLight')
    if not (id(hull) and id(world) and id(maths) and id(class)) then return end
    local state={hull=id(hull),world=id(world),actors={},wanted=false,lit=false}
    fx.helm_light_pair=state
    local ok,err=pcall(function()
        local transform=hull:GetTransform()
        for _,side in ipairs({-1,1}) do
            -- Origin clears the forward endcap; the beams face forward (-X).
            local pos={X=-15,Y=side*105,Z=45}
            local rot={Pitch=-2,Yaw=180+side*4,Roll=0}
            local actor=world:SpawnActor(class,maths:TransformLocation(transform,pos),maths:TransformRotation(transform,rot))
            assert(id(actor),'floodlight spawn failed')
            state.actors[#state.actors+1]=actor
            local light=read(function() return actor.SpotLightComponent end) or read(function() return actor.LightComponent end)
            assert(id(light),'floodlight component unavailable')
            light:SetMobility(2)
            light:SetCastShadows(false)
            light:SetVisibility(false,false)
            light:SetIntensity(INTENSITY)
            light:SetAttenuationRadius(1600.0)
            light:SetInnerConeAngle(15.0)
            light:SetOuterConeAngle(32.0)
            light:SetVolumetricScatteringIntensity(0.0)
            light:SetLightColor({R=.79,G=.91,B=1.0,A=1.0},true)
            assert((light.CastShadows==false or light.CastShadows==0) and light:IsVisible()==false,'shadow/visibility readback failed')
            assert(actor:K2_AttachToActor(hull,FName('None'),1,1,1,false),'floodlight attachment failed')
            assert(id(actor:GetAttachParentActor())==id(hull),'wrong floodlight owner')
        end
    end)
    if not ok then print('[ALFA-HELM-LIGHTS] spawn rejected '..tostring(err));Lights.cleanup(fx);return end
    a.pms.loads[CHANNEL]=a.pms.loads[CHANNEL] or 0
    print('[ALFA-HELM-LIGHTS] two attached shadowless spotlights; demand 8 E/s')
    return state
end
function Lights.toggle(fx)
    local state=fx.helm_light_pair or spawn(fx)
    if not state then return false,'Floodlights unavailable' end
    state.wanted=not state.wanted
    if not state.wanted then
        fx.alfa.pms:set_load(CHANNEL,0)
        if not visibility(state,false) then Lights.cleanup(fx);return false,'Floodlights off not confirmed' end
    end
    return true,state.wanted and 'Floodlights requested (8 E/s)' or 'Floodlights off'
end
function Lights.prepare(fx,dt)
    local state=fx.helm_light_pair
    if not state then return end
    local hull=fx.alfa.sub_actor
    if id(hull)~=state.hull or read(function() return id(hull:GetWorld()) end)~=state.world then Lights.cleanup(fx);return end
    local pms=fx.alfa.pms
    local supplied=state.wanted and pms:can_supply_load(CHANNEL,LOAD,dt)
    pms:set_load(CHANNEL,supplied and LOAD or 0)
    state.supplied=supplied==true
end
function Lights.settle(fx)
    local state=fx.helm_light_pair
    if not state then return end
    local pms=fx.alfa.pms
    local on=state.wanted and state.supplied and not pms.power_depleted
    if not visibility(state,on) then Lights.cleanup(fx) end
end
return Lights


