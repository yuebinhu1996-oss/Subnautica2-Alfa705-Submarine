-- ALFA single-player hit resolution. Balance values are game units.
local Effects={}
local function get(f) local ok,v=pcall(f);if ok then return v end end
local function id(o) return get(function()if o and o:IsValid() then return o:GetAddress() end end) end
local function obj(o) if id(o) then return o end; return get(function()return o:get()end) end
local function point(v) return {X=v.X,Y=v.Y,Z=v.Z} end
local function owner(hit)
 local c=obj(hit.Component)
 return c and get(function()return c:GetOwner()end)
end
local function target(o,w)
 if not id(o) or id(o:GetWorld())~=id(w) or not o:HasAuthority() then return end
 local cls=o:GetClass():GetFullName()
 if not cls:find("/Game/Blueprints/AI/Agents/",1,true) then return end
 if get(function()return o:IsPlayerControlled()end)~=false then return end
 local hp=obj(get(function()return o.HealthComponent end)) or obj(get(function()return o.HealthSetComponent end))
 if id(hp) and id(hp:GetOwner())==id(o) and hp:IsAlive() and hp:GetHealth()>0 then return hp end
end
local function hurt(fx,o,hp,amount,kind,hit)
 local before=hp:GetHealth()
 local src=fx.alfa.pilot.pawn
 if hit and id(src) then
  pcall(function() src.UWEAbilitySystemComponent:UWEApplyDamage(amount,{TagName=FName("ReceivedDamage.Physical")},o,hit,{}) end)
 end
 if not id(hp) then return end
 local after=hp:GetHealth()
 local route="native"
 if after==before then
  -- Some stock AI ignore the generic ability event. Use the owned set
  -- only in a local game; never write character properties or remote actors.
  hp:SetHealth(math.max(0,before-amount))
  after=hp:GetHealth()
  route="health-set"
 end
 print("[ALFA-IMPACT] "..kind.." target="..tostring(id(o)).." hp="..before.."->"..after.." route="..route)
 return after<before
end
local function release(r)
 if r.slow and id(r.actor)==r.key and get(function()return math.abs(r.actor.CustomTimeDilation-r.slow)<.0001 end) then
  r.actor.CustomTimeDilation=r.previous
  print("[ALFA-IMPACT] recovered "..r.key.." rate="..r.actor.CustomTimeDilation)
 end
end
function Effects.clear(fx)
 for _,r in pairs(fx.hits or {}) do pcall(release,r) end
 fx.hits=nil
end
local function mark(fx,o,kind,center)
 local k=id(o)
 if not k then return end
 fx.hits=fx.hits or {}
 local key=tostring(k)..kind
 local r=fx.hits[key] or {actor=o,key=k}
 r.kind,r.center,r.elapsed,r.pulses=kind,center,0,0
 r.duration=kind=="GAS" and 4.1 or kind=="VORTEX" and 2.2 or 1.6
 if kind=="CONCUSSION" and not r.slow then
  r.previous=o.CustomTimeDilation
  if math.abs(r.previous-1)<.0001 then
   r.slow=.15;o.CustomTimeDilation=r.slow
   print("[ALFA-IMPACT] stagger "..k.." rate="..o.CustomTimeDilation)
  end
 end
 fx.hits[key]=r
end
function Effects.tick(fx,dt)
 if not fx.hits then return end
 for k,r in pairs(fx.hits) do
  local ok,done=pcall(function()
   local o=r.actor
   if id(o)~=r.key then return true end
   local hp=target(o,fx.alfa.sub_actor:GetWorld())
   if not hp then return true end
   r.elapsed=r.elapsed+dt
   if r.kind=="GAS" then
    while r.pulses<4 and r.elapsed>=r.pulses+1 do
     r.pulses=r.pulses+1
     hurt(fx,o,hp,12,"GAS_TICK")
    end
   elseif r.kind=="VORTEX" then
    local at=o:K2_GetActorLocation()
    local dx,dy,dz=r.center.X-at.X,r.center.Y-at.Y,r.center.Z-at.Z
    local d=math.sqrt(dx*dx+dy*dy+dz*dz)
    if d>2 and d<1400 then
     local step=math.min(1,dt*2)
     local hit={}
     o:K2_SetActorLocation({X=at.X+step*(dx-.32*dy),Y=at.Y+step*(dy+.32*dx),Z=at.Z+step*dz},true,hit,false)
     if r.pulses==0 then print("[ALFA-IMPACT] vortex "..r.key.." swept="..tostring(o:K2_GetActorLocation().X-at.X));r.pulses=1 end
    end
   end
   return r.elapsed>=r.duration
  end)
  if not ok or done then pcall(release,r);fx.hits[k]=nil end
 end
end
function Effects.contact(fx,p,hit)
 local w=p.actor:GetWorld()
 local sys=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
 if not sys:IsStandalone(w) then return false end
 local direct=owner(hit)
 local at=point(hit.ImpactPoint)
 local kind=p.kind
 local affected=0
 local function apply(o,is_direct)
  local hp=target(o,w)
  if not hp then return end
  local amount=({ARMOR_PIERCING=120,CONCUSSION=32,VORTEX=24,GAS=8})[kind]
  if not amount then return end
  local changed=hurt(fx,o,hp,amount,kind,is_direct and hit or nil)
  if changed then affected=affected+1 end
  if kind~="ARMOR_PIERCING" and id(hp) and hp:IsAlive() then mark(fx,o,kind,at) end
 end
 if id(direct) then apply(direct,true) end
 if kind=="VORTEX" or kind=="GAS" then
  local nearby={}
  local klass=StaticFindObject("/Script/UWEAI.UWEAIPawn")
  local color={R=0,G=0,B=0,A=0}
  if id(klass) then
   sys:SphereOverlapActors(w,at,550,{0,1,2,3,4,5},klass,{p.actor,fx.alfa.sub_actor},nearby)
   local seen={}
   for i=1,math.min(32,#nearby) do
    local a=obj(nearby[i]);local aid=id(a)
    if aid and aid~=id(direct) and not seen[aid] then
     seen[aid]=true
     if not sys:LineTraceSingle(w,at,a:K2_GetActorLocation(),0,false,{a,p.actor},0,{},true,color,color,0) then apply(a,false) end
    end
   end
  end
 end
 return affected>0
end
return Effects
