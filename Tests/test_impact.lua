-- Offline checks using fake local game entities. No engine, system input or files.
local fxmod = require("impact_effects")
local function object(id,fields)
 fields=fields or {}
 function fields:IsValid() return true end
 function fields:GetAddress() return id end
 return fields
end
local w=object(1)
local sub=object(2,{GetWorld=function() return w end})
local ai=object(3,{rate=1,CustomTimeDilation=1,at={X=30,Y=0,Z=0}})
function ai:GetClass()return {GetFullName=function()return "BlueprintGeneratedClass /Game/Blueprints/AI/Agents/Test"end} end
function ai:GetWorld()return w end
function ai:HasAuthority()return true end
function ai:IsPlayerControlled()return self.player==true end
function ai:K2_GetActorLocation()return self.at end
function ai:K2_SetActorLocation(p,sweep)assert(sweep) self.at=p end
local hp=object(4,{hp=1000})
function hp:GetOwner()return ai end
function hp:IsAlive()return self.hp>0 end
function hp:GetHealth()return self.hp end
function hp:SetHealth(h) self.hp=h end
ai.HealthComponent=hp
local c=object(5,{GetOwner=function()return ai end})
local hit={Component=c,ImpactPoint={X=0,Y=0,Z=0}}
local sys={IsStandalone=function()return true end}
function StaticFindObject(path)
 if path:find("KismetSystemLibrary") then return sys end
end
local fx={alfa={pilot={},sub_actor=sub}}
local function impact(kind)
 return fxmod.contact(fx,{actor=sub,kind=kind},hit)
end
assert(impact("VORTEX") and hp.hp==976)
fxmod.tick(fx,.1)
assert(ai.at.X<30)
fxmod.clear(fx)
assert(impact("GAS") and hp.hp==968)
for _=1,10 do fxmod.tick(fx,.5) end
assert(hp.hp==920)
assert(impact("CONCUSSION") and hp.hp==888 and ai.CustomTimeDilation==.15)
fxmod.tick(fx,1.7)
assert(ai.CustomTimeDilation==1)
assert(impact("ARMOR_PIERCING") and hp.hp==768)
ai.player=true
assert(not impact("GAS") and hp.hp==768)
ai.player=false
assert(impact("CONCUSSION"))
ai.CustomTimeDilation=.4
fxmod.clear(fx)
assert(ai.CustomTimeDilation==.4)
print("PASS: four hit effects, player exclusion and external state ownership")
