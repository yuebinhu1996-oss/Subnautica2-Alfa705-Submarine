local addr=0
local function object(n,w,f)
 local o=f or {};addr=addr+1;local a=addr;o.alive=true;o.at={X=0,Y=0,Z=0};o.rot={Pitch=0,Yaw=0,Roll=0}
 function o:IsValid() return self.alive end
 function o:GetAddress() return a end
 function o:GetFullName() return n end
 function o:GetWorld() return w end
 function o:K2_GetActorLocation() return self.at end
 function o:K2_GetActorRotation() return self.rot end
 function o:GetAttachParentActor() return self.parent end
 function o:K2_SetActorLocationAndRotation(p,r) self.at=p;self.rot=r;return true end
 function o:K2_AttachToActor(parent) self.parent=parent;return true end
 function o:K2_DetachFromActor() self.parent=nil end
 function o:GetTransform() return {Translation=self.at,Rotation=self.rot} end
 return o
end
local w=object("World L_Main")
local gi=object("GameInstance")
local mode=object("mode",w)
function mode:GetClass() return object("BlueprintGeneratedClass /Game/BP_SN2WorldGameMode_CreativeMode.BP_SN2WorldGameMode_CreativeMode_C") end
w.AuthorityGameMode=mode;w.GameState={CurrentGameModeAlias="Creative"}
local function guid(n) return {A=n,B=2,C=3,D=4} end
local save=object("Save")
save.MetaData={SaveId=guid(1)}
local save_sub=object("SaveSubsystem",w,{SaveContext={ActiveSave=save}})
function save_sub:GetOuter()return gi end
local hull=object("ALFA",w);hull.at={X=1000,Y=2000,Z=3000}
local pawn=object("Pawn",w);pawn.at={X=4110,Y=2000,Z=3102}
local floor=object("floor",w)
function floor:GetOwner()return hull end
pawn.CharacterMovement={MovementMode=1,CurrentFloor={HitResult={Component=floor}}}
local pc=object("PC",w,{Pawn=pawn})
local builder=object("BUILDER",w)
function builder:IsA()return true end
pawn.ToolbarComponent=object("toolbar",w,{NumSlots=1})
function pawn.ToolbarComponent:IsSlotEquipped()return true end
function pawn.ToolbarComponent:GetActorInSlot()return builder end
package.preload.gameplay_input=function()return {local_player=function()return pawn,w,pc end}end
FName=function(x)return x end
local room_class=object("BlueprintGeneratedClass /Game/Blueprints/BaseBuilding/BP_RoomInitialPiece.BP_RoomInitialPiece_C")
local spawner_class=object("BlueprintGeneratedClass /Game/Blueprints/BaseBuilding/BP_BigSubBaseSpawner.BP_BigSubBaseSpawner_C")
local rooms,spawners,proxies={},{},{}
local prior=object("unowned room",w,{BaseNetworkGUID=guid(90),TotalCells=245});prior.at={X=0,Y=0,Z=0};rooms[1]=prior
function prior:GetClass()return room_class end
local comp,volume,newbase,newspawner
local spawn_count=0
local gs=object("GameplayStatics")
function gs:GetGameInstance()return gi end
function gs:BeginDeferredActorSpawnFromClass(_,class,t)
 spawn_count=spawn_count+1
 newspawner=object("stock spawner",w);newspawner.at=t.Translation
 function newspawner:GetClass()return spawner_class end
 spawners[#spawners+1]=newspawner;return newspawner
end
function gs:FinishSpawningActor(spawner,t)
 newbase=object("new native room",w,{BaseNetworkGUID=guid(77),TotalCells=245,ShouldHaveAirVolumes=true});newbase.at=t.Translation
 function newbase:GetClass()return room_class end
 rooms[#rooms+1]=newbase
 local proxy=object("proxy",w,{OwnerGuid=guid(77)})
 function proxy:GetBase()return newbase end
 local function primitive(n,cls)
  local c=object(n,w,{collision=3,visible=true,pawn=2})
  function c:GetOwner()return proxy end
  function c:GetClass()return object(cls)end
  function c:GetCollisionEnabled()return self.collision end
  function c:SetCollisionEnabled(x)self.collision=x end
  function c:SetVisibility(x) self.visible=x end
  function c:IsVisible()return self.visible end
  function c:SetCollisionResponseToChannel(ch,x)assert(ch==2);self.pawn=x end
  function c:GetCollisionResponseToChannel(ch)assert(ch==2);return self.pawn end
  return c
 end
 comp=primitive("collider","Class Mesh");volume=primitive("air","Class StaticMeshVolumeComponent");volume.RelativeLocation={X=0,Y=0,Z=120};volume.RelativeScale3D={X=1,Y=1,Z=1}
 function proxy:K2_GetComponentsByClass()return {comp,volume} end
 proxies[1]=proxy
end
local sys=object("System")
local mode_standalone=true
local staging_trace={}
function sys:IsStandalone()return mode_standalone end
function sys:BoxTraceSingleForObjects(w,p,q,ext,rot,types,complex) staging_trace[#staging_trace+1]=complex;return false end
function sys:GetProjectSavedDirectory()return "workshop_mock/Saved" end
function sys:Conv_ClassToSoftClassReference(x)return x end
function sys:SetSoftClassPropertyByName(o,k,x)o[k]=x end
local mathlib=object("Math")
function mathlib:TransformLocation(t,v)return {X=t.Translation.X+v.X,Y=t.Translation.Y+v.Y,Z=t.Translation.Z+v.Z} end
function mathlib:InverseTransformLocation(t,v)return {X=v.X-t.Translation.X,Y=v.Y-t.Translation.Y,Z=v.Z-t.Translation.Z} end
function StaticFindObject(p)
 if p=="/Script/Engine.Default__GameplayStatics" then return gs end
 if p=="/Script/Engine.Default__KismetSystemLibrary" then return sys end
 if p=="/Script/Engine.Default__KismetMathLibrary" then return mathlib end
 if p:find("BP_RoomInitialPiece",1,true) then return room_class end
 if p:find("BP_BigSubBaseSpawner",1,true) then return spawner_class end
 return object(p)
end
function FindAllOf(key)
 if key=="UWESaveGameSubsystem" then return {save_sub} end
 if key=="BP_RoomInitialPiece_C" or key=="UWESculpturalBaseActor" then return rooms end
 if key=="BP_BigSubBaseSpawner_C" then return spawners end
 if key=="UWESculpturalBaseProxy" then return proxies end
 return {}
end
local W=require("workshop")
local a={sub_actor=hull,pilot={active=false}}
assert(W.save_id(w)=="1_2_3_4")
for i=1,7 do W.tick(a,.5) end
assert(spawn_count==1,"must create one room")
assert(a.workshop.guid=="77_2_3_4")
assert(newbase.parent==hull and newspawner.parent==hull)
assert(newbase.ShouldHaveAirVolumes==true and volume.collision==0 and comp.collision==3 and comp.pawn==0)
assert(staging_trace[1]==false and staging_trace[2]==true,"both simple/complex clearance")
assert(prior.parent==nil and prior.at.X==0)
assert(W.before_hull_retire(a))
assert(newbase.parent==nil and newspawner.parent==nil)
hull=object("New hull",w);hull.at={X=9000,Y=9000,Z=3000};a.sub_actor=hull
W.tick(a,.5)
assert(newbase.parent==hull and newspawner.parent==hull and spawn_count==1)
assert(W.before_hull_retire(a))
newspawner.alive=false;spawners={}
W.reset_world(a)
hull=object("Cold reload hull",w);hull.at={X=13000,Y=9000,Z=3000};a.sub_actor=hull
W.tick(a,.5)
assert(newbase.parent==hull and a.workshop.spawner==nil and spawn_count==1)
assert(W.before_hull_retire(a) and newbase.parent==nil)
-- The same marked native GUID can be recovered even if the SaveId is temporarily unreadable.
save.MetaData.SaveId=nil
W.reset_world(a)
hull=object("Fallback hull",w);hull.at={X=17000,Y=9000,Z=3000};a.sub_actor=hull
W.tick(a,.5)
assert(newbase.parent==hull and spawn_count==1)
assert(W.before_hull_retire(a))
W.reset_world(a)
mode_standalone=false;save.MetaData.SaveId=guid(2)
W.tick(a,.5);assert(spawn_count==1,"multiplayer gate")
mode_standalone=true;w.GameState.CurrentGameModeAlias="Survival";W.tick(a,.5);assert(spawn_count==1,"survival gate")
-- Native attach failure leaves the owned base at its old world position.
w.GameState.CurrentGameModeAlias="Creative";save.MetaData.SaveId=guid(1)
local oldpos=newbase.at
local original_attach=newbase.K2_AttachToActor
function newbase:K2_AttachToActor() return false end
hull=object("Failed replacement",w);hull.at={X=24000,Y=9000,Z=3000};a.sub_actor=hull
W.tick(a,.5);assert(newbase.parent==nil and newbase.at.X==oldpos.X and spawn_count==1)
newbase.K2_AttachToActor=original_attach
W.tick(a,.5);assert(newbase.parent==hull and spawn_count==1)
-- Existing but invalid journal must never initiate another native room.
assert(W.before_hull_retire(a));W.reset_world(a);save.MetaData.SaveId=guid(3)
local f=assert(io.open("workshop_mock/Saved/ALFA705Workshop_Save_3_2_3_4.state","wb"));f:write("invalid-edge");f:close()
W.tick(a,.5);assert(spawn_count==1)
print("Workshop identity, native snapshot, staging dual trace, no player-base writes, owned rebind, selective air isolation and Creative singleplayer gate PASS")

