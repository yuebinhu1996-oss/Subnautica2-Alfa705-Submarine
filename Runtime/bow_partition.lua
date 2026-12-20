-- R4 lower bow doorway. Mesh, scale, response and finish come from D16 lower.
local Door={}
function Door.cleanup(fx)
 local a=fx.bow_partition
 if a and a:IsValid() then a:SetActorEnableCollision(false);a:K2_DestroyActor() end
 fx.bow_partition=nil
end
function Door.bind(fx,sub)
 local src
 for _,d in ipairs(fx.doors) do
  if d.split_leaf and math.abs(d.base_loc.X-1615.5)<3 and d.base_loc.Z<0 then src=d;break end
 end
 assert(src,"D16 lower donor unavailable")
 local w=sub:GetWorld()
 local a=w:SpawnActor(StaticFindObject("/Script/Engine.StaticMeshActor"),sub:K2_GetActorLocation(),sub:K2_GetActorRotation())
 assert(a and a:IsValid(),"lower bulkhead actor")
 fx.bow_partition=a
 local c=a.StaticMeshComponent
 c:SetMobility(2)
 c:SetCollisionEnabled(0)
 assert(c:SetStaticMesh(src.comp.StaticMesh),"lower door mesh")
 for i=0,src.comp:GetNumMaterials()-1 do c:SetMaterial(i,src.comp:GetMaterial(i)) end
 assert(a:K2_AttachToActor(sub,FName("None"),1,1,1,false),"lower door attachment")
 local p={X=src.base_loc.X-800,Y=src.base_loc.Y,Z=src.base_loc.Z}
 c:K2_SetRelativeLocation(p,false,{},true)
 c:K2_SetRelativeRotation(src.base_rot,false,{},true)
 c:SetRelativeScale3D(src.comp.RelativeScale3D)
 c:SetCastShadow(false)
 c:SetCollisionObjectType(src.comp:GetCollisionObjectType())
 c:SetCollisionResponseToAllChannels(0)
 for i=0,7 do c:SetCollisionResponseToChannel(i,src.comp:GetCollisionResponseToChannel(i)) end
 c:SetCollisionEnabled(src.comp:GetCollisionEnabled())
 assert(c:GetCollisionResponseToChannel(2)==2,"door must block pawn")
 local pos=c.RelativeLocation
 assert(math.abs(pos.X-815.5)<3 and math.abs(pos.Z+211)<3,"incorrect lower door placement")
 local entry={comp=c,base_loc=p,base_rot=src.base_rot,center_local={X=800,Y=0,Z=-145},lx=800,
 approach={X=800,Y=0,Z=-145},is_open=false,cur_angle=0,target_angle=0,is_bh56=false,
 split_leaf=true,is_upper56=false,is_merged_multi=false}
 table.insert(fx.doors,entry)
 print("[ALFA-D08] D16 lower mesh active, pawn blocking, X="..p.X)
end
return Door
