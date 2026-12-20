-- Single-pulse WorldStatic range bands from the existing exterior hull probes.
local PilotBridge = require("pilot_bridge")
local GameplayInput = require("gameplay_input")
local Sonar = {}

local SECTORS = {
    {index=1, label="Bow"}, {index=6, label="Aft"},
    {index=4, label="Port"}, {index=5, label="Stbd"},
    {index=7, label="Up"}, {index=8, label="Down"},
}
local NEAR_CM, FAR_CM, HULL_STANDOFF_CM = 2500, 10000, 30

local function pair_owned(alfa,pawn,world)
    local ok, owns = pcall(function()
        local pilot=alfa.pilot
        return pilot.active and not pilot.exiting and pilot:ready_for_helm() and pilot.controller:IsLocalPlayerController()
            and pilot.pawn:GetAddress()==pawn:GetAddress()
            and pilot.controller.Pawn:GetAddress()==pawn:GetAddress()
            and pilot.controller:GetWorld():GetAddress()==world:GetAddress()
            and GameplayInput.hull_in_world(alfa.sub_actor,world)
            and pilot:owns_pilot_pair() and pilot:has_seat_attachment()
    end)
    return ok and owns==true
end

local function read_band(system,maths,world,transform,probe,ignore)
    local function point(reach)
        local offset=HULL_STANDOFF_CM+reach
        return maths:TransformLocation(transform,{
            X=probe.lx+offset*probe.nx,Y=probe.ly+offset*probe.ny,Z=probe.lz+offset*probe.nz,
        })
    end
    local start=point(0)
    local function trace(reach)
        local ok, hit=pcall(function()
            return system:LineTraceSingleForObjects(world,start,point(reach),{0},false,ignore,0,{},true,
                {R=1,G=0,B=0,A=1},{R=0,G=1,B=0,A=1},0)
        end)
        if ok and type(hit)=="boolean" then return hit end
    end
    local far=trace(FAR_CM)
    if far==nil then return "?",false end
    if not far then return "clear",true end
    local near=trace(NEAR_CM)
    if near==nil then return "<=100m",true end
    return near and "<=25m" or "25-100m",true
end

local function sample(alfa,pawn,world)
    local system=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local maths=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    if not (system and system:IsValid() and maths and maths:IsValid()) then return end
    local hull=alfa.sub_actor
    local transform=hull:GetTransform()
    local ignore={hull,pawn}
    local gate=alfa.fx and alfa.fx.upper_d48_actor
    if gate and gate:IsValid() then ignore[#ignore+1]=gate end
    local segments={}
    local valid,clear=0,0
    for _, sector in ipairs(SECTORS) do
        local probe=PilotBridge.HULL_PROBES[sector.index]
        local ok,band,read=pcall(read_band,system,maths,world,transform,probe,ignore)
        if not ok then band="?" end
        if read then valid=valid+1 end
        if band=="clear" then clear=clear+1 end
        segments[#segments+1]=sector.label.." "..band
    end
    if valid==0 then return end
    if clear==#SECTORS then return "SONAR: no echoes within 100m in six directions" end
    return "SONAR: "..table.concat(segments," | ")..(valid<#SECTORS and " (partial)" or "")
end

function Sonar.fire(alfa,pawn,world)
    if not pair_owned(alfa,pawn,world) then return false,"Sonar: take the command seat" end
    if alfa.weapons.sonar_cooldown>0 then return false,"Sonar recharging" end
    if alfa.pms.battery_energy<35 then return false,"Sonar: insufficient battery (35 E)" end
    local sampled,message=pcall(sample,alfa,pawn,world)
    if not sampled or not message then return false,"SONAR: range query unavailable" end
    if not pair_owned(alfa,pawn,world) then return false,"Sonar: command seat no longer held" end
    local fired,reason=alfa.weapons:pulse_active_sonar()
    if not fired then return false,reason end
    return true,message
end

return Sonar
