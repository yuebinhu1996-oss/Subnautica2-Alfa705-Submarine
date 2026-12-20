-- ALFA native workshop. One independently created native room per save.
-- Preserve the R5 journal format and filenames for already saved workshops.
-- All mutations are restricted to the exact BaseNetworkGUID owned by this mod.
local Workshop={}
local Input=require("gameplay_input")
local ROOM="/Game/Blueprints/BaseBuilding/BP_RoomInitialPiece.BP_RoomInitialPiece_C"
local SPAWNER="/Game/Blueprints/BaseBuilding/BP_BigSubBaseSpawner.BP_BigSubBaseSpawner_C"
local ROOM_NAME="BP_RoomInitialPiece_C"
local SPAWNER_NAME="BP_BigSubBaseSpawner_C"
local ANCHOR={X=3110,Y=0,Z=155}
local VERSION="ALFA705_WORKSHOP_R5"
local function read(fn,...)
 local ok,a,b=pcall(fn,...)
 if ok then return a,b end
end
local function address(o)
 return read(function() if o and o:IsValid() then return o:GetAddress() end end)
end
local function valid(o)
 local a=address(o)
 return type(a)=="number" and a~=0
end
local function unwrap(o)
 if valid(o) then return o end
 local v=read(function() return o:get() end) or read(function() return o:Get() end)
 if valid(v) then return v end
end
local function name(o)
 return read(function() if valid(o) then return o:GetFullName() end end) or "-"
end
local function same(a,b)
 a,b=unwrap(a),unwrap(b)
 return valid(a) and valid(b) and address(a)==address(b) and name(a)==name(b)
end
local function world_of(a) return unwrap(read(function() return a:GetWorld() end)) end
local function in_world(a,w) return same(world_of(a),w) end
local function class_is(a,expected)
 return valid(a) and name(read(function() return a:GetClass() end))==expected
end
local function actors(class,w)
 local path=class==ROOM_NAME and ROOM or class==SPAWNER_NAME and SPAWNER
  or class=="UWESculpturalBaseActor" and "/Script/UWESculpturalBase.UWESculpturalBaseActor"
  or class=="UWESculpturalBaseProxy" and "/Script/UWESculpturalBase.UWESculpturalBaseProxy"
 local cls=path and read(StaticFindObject,path)
 local out,seen={},{}
 local function collect(a)
  if type(a)~="table" then return false end
  for _,item in ipairs(a) do
   local o=unwrap(item)
   if in_world(o,w) then
    local key=address(o)
    if not seen[key] then out[#out+1]=o;seen[key]=true end
   end
  end
  return true
 end
 local native=false
 if valid(cls) then
  local a={}
  local ok,result=pcall(function()
   return StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetAllActorsOfClass(w,cls,a)
  end)
  if ok then
   native=collect(a)
   collect(result)
  end
 end
 local found=read(FindAllOf,class)
 local fallback=collect(found)
 -- Never synchronously load a stock Blueprint merely to look for owned
 -- rooms on an ordinary tick. Creation explicitly loads both stock classes
 -- before the authoritative pre-spawn census.
 if not native and not fallback then
  if path and not valid(cls) then return {} end
  return nil
 end
 return out
end
local function filekey(g)
 return read(function()
  local a,b,c,d=g.A,g.B,g.C,g.D
  for _,n in ipairs({a,b,c,d}) do
   if type(n)~="number" or n%1~=0 or n < -2147483648 or n > 4294967295 then return nil end
  end
  if a==0 and b==0 and c==0 and d==0 then return nil end
  return string.format("%.0f_%.0f_%.0f_%.0f",a,b,c,d)
 end)
end
local function validkey(x)
 if type(x)~="string" or #x>48 then return false end
 local a,b,c,d=x:match("^(%-?%d+)_(%-?%d+)_(%-?%d+)_(%-?%d+)$")
 if not a then return false end
 local nonzero=false
 for _,part in ipairs({a,b,c,d}) do
  local n=tonumber(part)
  if not n or n%1~=0 or n < -2147483648 or n>4294967295 or string.format("%.0f",n)~=part then return false end
  if n~=0 then nonzero=true end
 end
 return nonzero
end
local function basekey(a)
 return read(function() return filekey(a.BaseNetworkGUID) end)
end
local function notify(s,msg)
 if s.last_message==msg then return end
 s.last_message=msg
 print("[ALFA-705][WORKSHOP] "..msg.."\n")
end
local function statics()
 return StaticFindObject("/Script/Engine.Default__GameplayStatics"),
        StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"),
        StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
end
local function save_root()
 local _,sys=statics()
 local value=read(function() return sys:GetProjectSavedDirectory() end)
 local p=type(value)=="string" and value or read(function() return value:ToString() end)
 if type(p)~="string" or p=="" or #p>1024 or p:find("%z") then return end
 p=p:gsub("\\","/"):gsub("/+$","")
 if p:lower()~="saved" and not p:lower():match("/saved$") then return end
 -- Validate the engine's actual Unicode directory, rather than accepting a
 -- narrow CRT path which might resolve to a different location.
 local paths=read(StaticFindObject,"/Script/Engine.Default__BlueprintPathsLibrary")
 if valid(paths) and read(function() return paths:DirectoryExists(p) end)==false then return end
 return p.."/ALFA705Workshop_"
end
local function native_file_exists(path)
 local paths=read(StaticFindObject,"/Script/Engine.Default__BlueprintPathsLibrary")
 if valid(paths) then return read(function() return paths:FileExists(path) end) end
end
local function read_file(path)
 local f,_,err=io.open(path,"rb")
 if not f then
  if native_file_exists(path)==true then return nil,"unreadable" end
  return nil,err==2 and "absent" or "unreadable"
 end
 local b=f:read(256)
 local overflow=f:read(1)
 f:close()
 if overflow or type(b)~="string" then return nil,"invalid" end
 return b
end
local function write_file(path,mode,body)
 local f,msg=io.open(path,mode)
 if not f then print("[WORKSHOP] "..tostring(msg));return false end
 local wrote=f:write(body)
 local flushed=f:flush()
 local closed=f:close()
 return wrote and flushed and closed and true or false
end
local function save_marker(root,save)
 if not validkey(save) then return root.."Unknown.state" end
 return root.."Save_"..save..".state"
end
local function owner_marker(root,guid)
 return root.."Base_"..guid..".state"
end
local function read_owner(root,guid)
 if not validkey(guid) then return false,"invalid" end
 local b,err=read_file(owner_marker(root,guid))
 if not b then return false,err end
 local key=b:match("^"..VERSION.."|OWNED|([%w_%-]+)|"..guid:gsub("%-","%%-").."\n$")
 if not key or (key~="UNKNOWN" and not validkey(key)) then return false,"invalid" end
 return true,key
end
local function journal(root,save)
 local path=save_marker(root,save)
 local b,err=read_file(path)
 if not b then return err,nil,path end
 local key=save or "UNKNOWN"
 local prefix=VERSION.."|PENDING|"..key.."\n"
 if b==prefix then return "pending",nil,path end
 if b:sub(1,#prefix)~=prefix then return "invalid",nil,path end
 local rest=b:sub(#prefix+1)
 local guid=rest:match("^"..VERSION.."|BASE|([%d_%-]+)\n$")
 if validkey(guid) then return "owned",guid,path end
 return "invalid",nil,path
end
local function reserve(path,save)
 local existing,status=read_file(path)
 if existing or status~="absent" then return false end
 return write_file(path,"wb",VERSION.."|PENDING|"..(save or "UNKNOWN").."\n")
end
local function save_guid(root,guid,save,path)
 local current,current_guid=journal(root,save)
 if current=="owned" then return current_guid==guid end
 if current~="pending" then return false end
 local owned,status=read_owner(root,guid)
 if not owned then
  if status~="absent" then return false end
  if not write_file(owner_marker(root,guid),"wb",VERSION.."|OWNED|"..(save or "UNKNOWN").."|"..guid.."\n") then return false end
  if not read_owner(root,guid) then return false end
 end
 if not write_file(path,"ab",VERSION.."|BASE|"..guid.."\n") then return false end
 local state,actual=journal(root,save)
 return state=="owned" and actual==guid
end
function Workshop.save_id(world)
 local gs=StaticFindObject("/Script/Engine.Default__GameplayStatics")
 local gi=unwrap(read(function() return gs:GetGameInstance(world) end))
 if not valid(gi) then return nil end
 local selected
 local all=read(FindAllOf,"UWESaveGameSubsystem")
 if type(all)~="table" then return nil end
 for _,item in ipairs(all) do
  local sub=unwrap(item)
  if valid(sub) and same(read(function() return sub:GetOuter() end),gi) then
   if selected then return nil end
   selected=sub
  end
 end
 if not selected then return nil end
 return read(function() return filekey(selected.SaveContext.ActiveSave.MetaData.SaveId) end)
end
local function standalone(w)
 local _,sys=statics()
 return read(function() return sys:IsStandalone(w) end)==true
end
local function creative(w)
 local raw=read(function() return w.GameState.CurrentGameModeAlias end)
 local alias=type(raw)=="string" and raw or read(function() return raw:ToString() end)
 local mode=read(function() return w.AuthorityGameMode:GetClass() end)
 return alias=="Creative" and name(mode):match("[%. ]BP_SN2WorldGameMode_CreativeMode_C$")~=nil
end
local function equipped_builder(pawn)
 local bar=unwrap(read(function() return pawn.ToolbarComponent end))
 local n=read(function() return bar.NumSlots end)
 local cls=StaticFindObject("/Script/Subnautica2.SN2BuilderTool")
 if type(n)~="number" or n<1 or n>32 or not valid(cls) then return false end
 for i=0,n-1 do
  if read(function() return bar:IsSlotEquipped(i) end)==true then
   local tool=unwrap(read(function() return bar:GetActorInSlot(i) end))
   if valid(tool) and read(function() return tool:IsA(cls) end)==true then return true end
  end
 end
 return false
end
local function at_c4(alfa,pawn,hull)
 if alfa.pilot and (alfa.pilot.active or alfa.pilot.seat) then return false end
 if read(function() return pawn.CharacterMovement.MovementMode end)~=1 then return false end
 local support=unwrap(read(function() return pawn.CharacterMovement.CurrentFloor.HitResult.Component end))
 if not same(read(function() return support:GetOwner() end),hull) then return false end
 local _,_,mathlib=statics()
 local p=read(function() return mathlib:InverseTransformLocation(hull:GetTransform(),pawn:K2_GetActorLocation()) end)
 return p and p.X>=2450 and p.X<=3950 and math.abs(p.Y)<=300 and p.Z>=50 and p.Z<=205 and equipped_builder(pawn)
end
local function target(hull)
 local _,_,mathlib=statics()
 return read(function()
  local f=hull:GetTransform()
  local p=mathlib:TransformLocation(f,ANCHOR)
  return p,hull:K2_GetActorRotation()
 end)
end
local function near(a,b,cm)
 return read(function() return (a.X-b.X)^2+(a.Y-b.Y)^2+(a.Z-b.Z)^2 <= cm*cm end)==true
end
local function owned_room(w,guid,root)
 local entries=actors(ROOM_NAME,w)
 if not entries then return nil,"room census unavailable" end
 local found
 for _,base in ipairs(entries) do
  if basekey(base)==guid then
   if found then return nil,"duplicate native BaseNetworkGUID" end
   found=base
  end
 end
 if found and read_owner(root,guid) then return found end
 return nil,"marked room has not loaded"
end
local function matching_owned(w,root)
 local list=actors(ROOM_NAME,w)
 if not list then return nil,"room census unavailable" end
 local matched
 for _,base in ipairs(list) do
  local guid=basekey(base)
  if guid then
   local owned,status=read_owner(root,guid)
   if owned then
    if matched then return nil,"multiple owned rooms in active world" end
    matched=guid
   elseif status~="absent" then
    return nil,"workshop owner marker unreadable for a live native room"
   end
  end
 end
 return matched
end
local function associated_spawner(w,base,guid,known)
 if in_world(known,w) and class_is(known,"BlueprintGeneratedClass "..SPAWNER) then
  local actual=unwrap(read(function() return known.SculpturalBaseActor end))
  local key=basekey(known)
  if (not actual or same(actual,base)) and (not key or key==guid) then return known end
  return nil,"tracked native spawner relationship changed"
 end
 local items=actors(SPAWNER_NAME,w)
 if not items then return nil,"spawner census unavailable" end
 local found
 for _,spawner in ipairs(items) do
  local same_guid=basekey(spawner)==guid
  local actual=unwrap(read(function() return spawner.SculpturalBaseActor end))
  -- Both identities must agree if the native actor field is readable.
  if same_guid and ((not valid(actual)) or same(actual,base)) then
   if found then return nil,"duplicate native workshop spawner" end
   found=spawner
  elseif same(actual,base) then
   return nil,"spawner GUID mismatch"
  end
 end
 return found,found and nil or "marked spawner not loaded"
end
local function proxies(w,base)
 local list=actors("UWESculpturalBaseProxy",w)
 if not list then return nil end
 local result={}
 for _,p in ipairs(list) do
  local owner=unwrap(read(function() return p:GetBase() end))
  if same(owner,base) and basekey(base)==filekey(read(function() return p.OwnerGuid end)) then
   result[#result+1]=p
  end
 end
 return result
end
local function apply_proxy(w,base,list)
 list=list or proxies(w,base)
 if not list or #list==0 then return false,"registered proxy unavailable" end
 local primitive=StaticFindObject("/Script/Engine.PrimitiveComponent")
 if not valid(primitive) then return false,"primitive class unavailable" end
 local count=0
 for _,proxy in ipairs(list) do
  if not in_world(proxy,w) or not same(read(function() return proxy:GetBase() end),base)
      or basekey(base)~=filekey(read(function() return proxy.OwnerGuid end)) then
   return false,"proxy cache invalid"
  end
  local ok=pcall(function()
   local comps=proxy:K2_GetComponentsByClass(primitive)
   local n=type(comps.GetArrayNum)=="function" and comps:GetArrayNum() or #comps
   for i=1,n do
    local c=unwrap(comps[i])
    assert(valid(c) and same(c:GetOwner(),proxy),"proxy component owner mismatch")
    local collision=c:GetCollisionEnabled()
    if read(function() return c:IsVisible() end)~=false then c:SetVisibility(false,false) end
    if name(c:GetClass()):find("Volume",1,true) then
     local p=c.RelativeLocation
     -- Keep wall/foot slices for native construction, not exterior roof air.
     if p.Z>100 then
      if collision~=0 then c:SetCollisionEnabled(0) end
      assert(c:GetCollisionEnabled()==0,"upper native volume not disabled")
     end
     if math.abs(p.Z)<2 and math.abs(p.Y)>250 then
      local sc=c.RelativeScale3D
      if math.abs(sc.Z)>.68 then c:SetRelativeScale3D({X=sc.X,Y=sc.Y,Z=sc.Z>0 and .68 or -.68}) end
      assert(math.abs(c.RelativeScale3D.Z)<=.681,"side native volume scale did not read back")
     end
    else
     if c:GetCollisionResponseToChannel(2)~=0 then c:SetCollisionResponseToChannel(2,0) end
     assert(c:GetCollisionResponseToChannel(2)==0 and c:GetCollisionEnabled()==collision,"proxy collision changed")
    end
    if read(function() return c:IsVisible() end)==true then error("proxy still visible") end
    count=count+1
   end
  end)
  if not ok then return false,"proxy hide/ignore readback failed" end
 end
 return count>0,count
end
local function vacant(w,base,pos)
 local rooms=actors("UWESculpturalBaseActor",w)
 if not rooms then return false end
 for _,room in ipairs(rooms) do
  if not same(room,base) then
   local loc=read(function() return room:K2_GetActorLocation() end)
   if not loc or near(loc,pos,800) then return false end
  end
 end
 return true
end
local function parent(a) return unwrap(read(function() return a:GetAttachParentActor() end)) end
local function aligned(a,pos,rot)
 local r=read(function() return a:K2_GetActorRotation() end)
 local function delta(x,y) return math.abs((x-y+180)%360-180) end
 return near(read(function() return a:K2_GetActorLocation() end),pos,3)
  and read(function()
   return delta(r.Yaw,rot.Yaw)<1 and delta(r.Pitch,rot.Pitch)<1 and delta(r.Roll,rot.Roll)<1
  end)==true
end
local function attach(a,hull,pos,rot,previous)
 local prior=parent(a)
 if same(prior,hull) and aligned(a,pos,rot) then return true end
 if valid(prior) and not same(prior,previous) and not same(prior,hull) then return false end
 local old_pos=read(function() return a:K2_GetActorLocation() end)
 local old_rot=read(function() return a:K2_GetActorRotation() end)
 if not old_pos or not old_rot then return false end
 local ok=pcall(function()
  -- First obtain the native parent link at the existing safe position, then
  -- move the verified room. Never leave a failed unattached shell on the deck.
  if not same(prior,hull) then
   assert(a:K2_AttachToActor(hull,FName("None"),1,1,1,false),"attach rejected")
   assert(same(parent(a),hull),"attachment readback missing")
  end
  a:K2_SetActorLocationAndRotation(pos,rot,false,{},true)
 end)
 if ok and same(parent(a),hull) and aligned(a,pos,rot) then return true end
 pcall(function()
  a:K2_SetActorLocationAndRotation(old_pos,old_rot,false,{},true)
  if not same(parent(a),prior) then
   if valid(prior) then a:K2_AttachToActor(prior,FName("None"),1,1,1,false)
   elseif valid(parent(a)) then a:K2_DetachFromActor(1,1,1) end
  end
 end)
 return false
end
local function refresh_proxies(s,w,base,force)
 local version=read(function() return base.Version end)
 local updated=read(function() return base.LastUpdatedVersion end)
 s.proxy_elapsed=(s.proxy_elapsed or 0)+.5
 if force or not s.proxies or s.proxy_elapsed>=3 or version~=s.proxy_version or updated~=s.proxy_updated then
  s.proxies=proxies(w,base)
  s.proxy_elapsed=0;s.proxy_version=version;s.proxy_updated=updated
 end
 local ok,result=apply_proxy(w,base,s.proxies)
 if not ok then s.proxies=nil end
 return ok,result
end
local function bind(s,w,hull,base,spawner)
 if not valid(base) then return false,"wait for matching native base" end
 local pos,rot=target(hull)
 if not pos or not rot then return false,"hull transform unavailable" end
 if not aligned(base,pos,rot) and not vacant(w,base,pos) then return false,"target overlaps another player's base" end
 local sanitized,why=refresh_proxies(s,w,base,true)
 if not sanitized then return false,why end
 local previous=s.hull
 if not attach(base,hull,pos,rot,previous) then return false,"base attachment readback failed" end
 -- The native generator spawner may not survive reload. Move it only when
 -- its association is independently proven; never guess by position.
 local verified_spawner=nil
 if in_world(spawner,w) then
  if same(parent(spawner),base) or attach(spawner,hull,pos,rot,previous) then
   verified_spawner=spawner
  end
 end
 s.base,s.spawner,s.hull=base,verified_spawner,hull
 local ok,count=refresh_proxies(s,w,base,true)
 if not ok then return false,count end
 return true,count,valid(verified_spawner)
end
local function class_load(path,pkg,asset)
 local cls=unwrap(read(StaticFindObject,path))
 if cls and name(cls)==("BlueprintGeneratedClass "..path) then return cls end
 local ok,value=pcall(function()
  local helpers=require("UEHelpers")
  local arh=StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
  return arh:GetAsset({PackageName=helpers.FindOrAddFName(pkg),AssetName=helpers.FindOrAddFName(asset)})
 end)
 if ok then
  cls=unwrap(value)
  if cls and name(cls)==("BlueprintGeneratedClass "..path) then return cls end
 end
end
local function create(s,w,hull,root,save,path)
-- Before creating, verify exact stock classes. No artificial dungeon or proxy.
 local cls=class_load(SPAWNER,"/Game/Blueprints/BaseBuilding/BP_BigSubBaseSpawner",SPAWNER_NAME)
 local room=class_load(ROOM,"/Game/Blueprints/BaseBuilding/BP_RoomInitialPiece",ROOM_NAME)
 if not cls or not room then return false,"stock Blueprint classes unavailable" end
 local p=target(hull)
 if not p or not vacant(w,nil,p) then return false,"existing native base occupies workshop site" end
 -- A freshly created stock shell briefly blocks Pawn until its proxy exists.
 -- Stage in clear water, verify the new GUID, then fit it to the occupied deck.
 local _,tr,maths=statics()
 local pose=hull:GetTransform()
 local staging
 local zero={R=0,G=0,B=0,A=0}
 for _,dy in ipairs({1400,-1400,2200,-2200}) do
  local at=maths:TransformLocation(pose,{X=3110,Y=dy,Z=-250})
  local clear=true
  for _,complex in ipairs({false,true}) do
   local ok,blocked=pcall(function()
    return tr:BoxTraceSingleForObjects(w,at,{X=at.X,Y=at.Y,Z=at.Z+1},{X=610,Y=570,Z=270},hull:K2_GetActorRotation(),{0,1,2,3,4},complex,{},0,{},true,zero,zero,0)
   end)
   if not ok or blocked~=false then clear=false;break end
  end
  if clear and vacant(w,nil,at) then staging=at;break end
 end
 if not staging then return false,"clear water required beside hull" end
 p=staging
 local prior=actors(ROOM_NAME,w)
 local prior_spawners=actors(SPAWNER_NAME,w)
 if not prior or not prior_spawners then return false,"initial room/spawner census unavailable" end
 local old,old_actors,old_spawners={},{},{}
 for _,a in ipairs(prior) do local k=basekey(a);if not k then return false,"unreadable pre-existing base identity" end;old[k]=true;old_actors[address(a)]=true end
 for _,a in ipairs(prior_spawners) do old_spawners[address(a)]=true end
 local gate=root.."EverCreated.state"
 local oldgate,gateerr=read_file(gate)
 if not save and (oldgate or gateerr~="absent") then return false,"current SaveId unavailable; creation locked to prevent a duplicate" end
 if not oldgate and (gateerr~="absent" or not write_file(gate,"wb",VERSION.."|EVER_CREATED\n")) then return false,"cannot write global creation guard" end
 if not reserve(path,save) then return false,"cannot write creation journal" end
 s.pending={prior=old,prior_actors=old_actors,prior_spawners=old_spawners,position=p,path=path,save=save,root=root}
 local gs,sys,mathlib=statics()
 local ok,err=pcall(function()
  local t=hull:GetTransform()
  t.Translation=p
  local made=gs:BeginDeferredActorSpawnFromClass(w,cls,t,1,nil,1)
  assert(valid(made) and class_is(made,"BlueprintGeneratedClass "..SPAWNER),"stock spawner not created")
  s.pending.spawner=made
  local soft=sys:Conv_ClassToSoftClassReference(room)
  sys:SetSoftClassPropertyByName(made,FName("InitialPieceActorClass"),soft)
  gs:FinishSpawningActor(made,t,1)
 end)
 if not ok then return false,"native creation pending: "..tostring(err) end
 return true,"waiting for native room registration"
end
local function finalize_pending(s,w)
 local p=s.pending;if not p then return nil end
 local spawner=p.spawner
 if not in_world(spawner,w) or p.prior_spawners[address(spawner)] or not class_is(spawner,"BlueprintGeneratedClass "..SPAWNER) then
  return nil,"creation journal pending without unique newly spawned spawner"
 end
 if not near(read(function() return spawner:K2_GetActorLocation() end),p.position,25) then
  return nil,"new spawner left its intended position"
 end
 local existing=actors(ROOM_NAME,w);if not existing then return nil,"native room census unavailable" end
 local candidates={}
 for _,a in ipairs(existing) do
  local guid=basekey(a)
  local n=read(function() return a.TotalCells end)
  if guid and not p.prior[guid] and not p.prior_actors[address(a)] and
      class_is(a,"BlueprintGeneratedClass "..ROOM) and type(n)=="number" and n>0 and
      near(read(function() return a:K2_GetActorLocation() end),p.position,25) then
   candidates[#candidates+1]={base=a,guid=guid}
  end
 end
 if #candidates~=1 then return nil,"new native base snapshot has "..#candidates.." matching candidates" end
 local base,guid=candidates[1].base,candidates[1].guid
 local actual=unwrap(read(function() return spawner.SculpturalBaseActor end))
 local spawner_guid=basekey(spawner)
 if (valid(actual) and not same(actual,base)) or (spawner_guid and spawner_guid~=guid) then
  return nil,"new native spawner-to-base readback conflicts with delta"
 end
 local matches=0
 for _,r in ipairs(existing) do if basekey(r)==guid then matches=matches+1 end end
 if matches~=1 then return nil,"new room GUID not unique" end
 -- Two independent game-thread snapshots must identify the same new actor
 -- before a fallback to the snapshot difference can own it.
 if p.candidate_guid~=guid or p.candidate_address~=address(base) then
  p.candidate_guid,p.candidate_address=guid,address(base)
  return nil,"new workshop candidate observed; waiting for second snapshot"
 end
 if not save_guid(p.root,guid,p.save,p.path) then return nil,"cannot commit workshop identity" end
 s.guid,s.spawner=guid,spawner;s.pending=nil
 return base
end
function Workshop.tick(alfa,dt)
 local s=alfa.workshop
 if not s then s={elapsed=.5};alfa.workshop=s end
 s.elapsed=s.elapsed+math.max(0,math.min(1,tonumber(dt) or 0))
 if s.elapsed<.5 then return end
 s.elapsed=0
 local pawn,w,pc=Input.local_player(FindAllOf,false)
 local hull=alfa.sub_actor
 if not valid(w) or not valid(pawn) or not in_world(hull,w) then return end
 local wk=address(w)
 local state_id=address(read(function() return w.GameState end))
 if s.world_key and (s.world_key~=wk or s.game_state_key~=state_id) then
  s.pending,s.base,s.spawner,s.hull,s.guid,s.last_message,s.proxies=nil,nil,nil,nil,nil,nil,nil
 end
 s.world_key=wk;s.game_state_key=state_id
 if not standalone(w) or not creative(w) then return end
 -- Ownership of the current-world reference was already proven against the
 -- durable marker. Keep steady-state work in memory.
 if s.guid and in_world(s.base,w) and basekey(s.base)==s.guid then
  if same(parent(s.base),hull) then
   local ok,result=refresh_proxies(s,w,s.base,false)
   if not ok then notify(s,result) end
   return
  end
  local spawn=associated_spawner(w,s.base,s.guid,s.spawner)
  local ok,result,gen=bind(s,w,hull,s.base,spawn)
  if ok then notify(s,"native workshop "..s.guid.." attached; proxy parts="..tostring(result).."; generator spawner attached="..tostring(gen))
  else notify(s,result) end
  return
 end
 local root=save_root();if not root then notify(s,"Saved directory unavailable");return end
 local save=Workshop.save_id(w)
 local state,guid,path=journal(root,save)
 if s.pending then
  local made,reason=finalize_pending(s,w)
  if not made then notify(s,reason);return end
  state,guid,path=journal(root,save)
 end
 if state=="absent" then
  local known,reason=matching_owned(w,root)
  if reason then notify(s,reason);return end
  if known then
   if not reserve(path,save) or not save_guid(root,known,save,path) then notify(s,"cannot link saved workshop marker");return end
   state,guid="owned",known
  elseif at_c4(alfa,pawn,hull) then
   local ok,why=create(s,w,hull,root,save,path);notify(s,why)
   return
  else return end
 elseif state=="pending" then
  -- If an interruption occurred after writing the individual owned marker,
  -- a uniquely loaded exact GUID may safely complete the pending journal.
  local known,why=matching_owned(w,root)
  if not known then notify(s,why or "workshop creation journal pending; no duplicate creation");return end
  local ok,key=read_owner(root,known)
  if not ok or (key~=(save or "UNKNOWN")) then notify(s,"pending journal not matched to its workshop");return end
  if not save_guid(root,known,save,path) then notify(s,"cannot complete pending marker");return end
  state,guid="owned",known
 elseif state~="owned" then notify(s,"workshop marker invalid; creation disabled");return end
 s.guid=guid
 local base,why=owned_room(w,guid,root)
 if not base then notify(s,why);return end
 local spawn=associated_spawner(w,base,guid,s.spawner)
 local ok,result,gen=bind(s,w,hull,base,spawn)
 if ok then notify(s,"native workshop "..guid.." attached; proxy parts="..tostring(result).."; generator spawner attached="..tostring(gen))
 else notify(s,result) end
end
-- Call only after F6 candidate has been prepared and before actual old hull destruction.
-- False must veto retirement until the native workshop can be detached without deleting it.
function Workshop.before_hull_retire(alfa)
 local s=alfa.workshop
 if not s or not s.guid or s.pending then return true end
 local hull=s.hull or alfa.sub_actor
 local world=world_of(hull)
 if not valid(world) then return true end
 local base=s.base
 if not in_world(base,world) or basekey(base)~=s.guid then
  local root=save_root()
  base=root and owned_room(world,s.guid,root)
 end
 -- With no live owned native room exposed there is nothing proven to be
 -- attached to the retiring hull. Do not veto a new hull.
 if not in_world(base,world) then return true end
 local spawner=associated_spawner(world,base,s.guid,s.spawner)
 local attached={base}
 if valid(spawner) then attached[#attached+1]=spawner end
 for _,actor in ipairs(attached) do
  if same(parent(actor),hull) then
   local ok=pcall(function() actor:K2_DetachFromActor(1,1,1) end)
   if not ok or valid(parent(actor)) then return false end
  elseif same(actor,base) and valid(parent(actor)) then return false end
 end
 s.hull=nil;s.proxies=nil
 return true
end
function Workshop.reset_world(alfa)
 alfa.workshop=nil
end
-- The room itself must not veto spawning its own submarine after a reload.
-- Do not exempt the rest of the world's structures, terrain, or occupants.
function Workshop.clearance_members(world)
 local root=save_root()
 if not root or not standalone(world) or not creative(world) then return {} end
 local save=Workshop.save_id(world)
 local state,guid=journal(root,save)
 if state~="owned" then
  if state~="absent" or save then return {} end
  guid=matching_owned(world,root)
  if not guid then return {} end
 end
 local b=owned_room(world,guid,root)
 if not valid(b) then return {} end
 local result={b}
 for _,p in ipairs(proxies(world,b) or {}) do result[#result+1]=p end
 local spawner=associated_spawner(world,b,guid)
 if valid(spawner) then result[#result+1]=spawner end
 local attached={}
 local ok=pcall(function() b:GetAttachedActors(attached,true,false) end)
 if not ok then return result end
 for _,a in ipairs(attached) do
  local obj=unwrap(a)
  if valid(obj) and in_world(obj,world) and same(parent(obj),b) and
    (name(obj):match("^BP_Fabricator_C ") or name(obj):match("^BP_Locker_Floor_C ")) then
   result[#result+1]=obj
  end
 end
 return result
end
return Workshop



