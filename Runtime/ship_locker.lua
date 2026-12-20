-- Single native inventory per single-player world, shared by intake and hub.
-- No Lua item mirror. Never select a player's built BP_Locker.
local Locker={}
local function valid(x) return x and x:IsValid() end
local function same(x,y) return valid(x) and valid(y) and x:GetAddress()==y:GetAddress() end
local function host(world,cls)
 local arr={}
 StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetAllActorsOfClass(world,cls,arr)
 local found
 for i=1,#arr do
  local a=arr[i]
  local ok,obj=pcall(function() return a:get() end)
  if ok then a=obj end
  if valid(a) and same(a:GetClass(),cls) and same(a:GetWorld(),world) then
   local scale=a:GetActorScale3D()
   if math.abs(scale.X-.705)<.0001 and math.abs(scale.Y-.705)<.0001 and math.abs(scale.Z-.705)<.0001 then
    assert(not found,"ambiguous ALFA warehouse")
    found=a
   end
  end
 end
 return found
end
function Locker.find(world)
 return host(world,StaticFindObject("/Script/Subnautica2.SN2Locker"))
end
local function ensure(fx,pawn)
 local hull=fx.alfa.sub_actor
 local world=pawn:GetWorld()
 assert(same(world,hull:GetWorld()) and pawn:HasAuthority(),"local authority required")
 local cls=StaticFindObject("/Script/Subnautica2.SN2Locker")
 local a=host(world,cls)
 if not valid(a) then
  -- The vanilla save restores the inventory storage even when its dynamic
  -- shell was not recreated. Only adopt a unique, unowned ALFA-format row.
  local stat=StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local stores={}
  stat:GetAllActorsOfClass(world,StaticFindObject("/Script/UWEInventory.UWEInventoryStorage"),stores)
  local prior
  assert(#stores>0,"waiting for native inventory storage")
  for i=1,#stores do
   local s=stores[i]
   local wrapped,o=pcall(function() return s:get() end)
   if wrapped then s=o end
   assert(valid(s) and same(s:GetWorld(),world),"ambiguous storage world")
   local rows=s.StorageContainers
   for j=1,rows:GetArrayNum() do
    local row=rows[j]
    if row.MaxItems==36 and same(row.InventoryClass,cls) then
     assert(not prior and row.InventoryId>0,"ambiguous warehouse inventory")
     local owner=row.Actor:get()
     assert(not valid(owner),"warehouse in use")
     prior=row.InventoryId
    end
   end
  end
  local t=pawn:GetTransform()
  a=stat:BeginDeferredActorSpawnFromClass(world,cls,t,1,nil,1)
  assert(valid(a),"native locker unavailable")
  a.Inventory.MaxItems=36
  if prior then a.Inventory.InventoryId=prior end
  stat:FinishSpawningActor(a,t,1)
  assert(not prior or a.Inventory.InventoryId==prior,"warehouse registration changed")
  print("[ALFA-LOCKER] restored="..tostring(prior))
  a:SetActorScale3D({X=.705,Y=.705,Z=.705})

 end
 a:SetActorEnableCollision(false)
 a:SetActorHiddenInGame(false)
 a:K2_SetActorLocation(pawn:K2_GetActorLocation(),false,{},true)
 local inv=a.Inventory
 assert(valid(inv) and same(inv:GetOwner(),a) and valid(a.InventoryInteraction),"unbound storage")
 print("[ALFA-LOCKER] id="..inv.InventoryId.." capacity="..inv.MaxItems.." owner="..a:GetAddress())
 return a
end
function Locker.open(fx,pawn)
 local ok,msg=pcall(function()
  local a=ensure(fx,pawn)
  local pc=pawn:GetController()
  assert(same(pc.Pawn,pawn) and pc:IsLocalPlayerController(),"local pawn required")
  assert(a.Inventory.InventoryId>0 and a.Inventory.MaxItems>0 and pawn.InventoryComponent.InventoryId~=a.Inventory.InventoryId,"not ready")
  require("terminal_ui").close(fx)
  local id=pawn:GetAddress()
  local h=fx.alfa.sub_actor:GetAddress()
  ExecuteInGameThreadWithDelay(420,function()
   if valid(pc) and valid(pc.Pawn) and pc.Pawn:GetAddress()==id and valid(a) and valid(fx.alfa.sub_actor) and fx.alfa.sub_actor:GetAddress()==h and require("gameplay_input").helm_ui_clear(pc,pawn:GetWorld()) then
    pc.MyHUD.PdaViewModel:ShowPDAWithInventories(pawn.InventoryComponent,a.Inventory,a.InventoryInteraction)
    print("[ALFA-LOCKER] PDA requested")
   end
  end)
 end)
 if not ok then print("[ALFA-LOCKER] "..tostring(msg)) end
 return ok,ok and "" or "仓库尚未就绪"
end
return Locker
