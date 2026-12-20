-- Local ALFA helm pose lease. Native animation graph remains installed.
-- Only the montage created for this occupied ALFA seat is ever stopped.
local Pose={}
local ok_ue,UEHelpers=pcall(require,"UEHelpers")
local BASE="/Game/Art/Animation/Characters/Humanoids/Base/Animations/"
local HAUL=BASE.."Vehicles/HAUL/AS_PCore_HAUL_Idle_Seat_L"
local CHAIR=BASE.."Non-Locomotion_Animation/Sitting_Laying/"
local SIT=CHAIR.."AS_PCore_sit_chair_lab_a"
local NATIVE_MONTAGE=CHAIR.."AM_PCore_sit_chair_lab_a"
local function log(s) print("[ALFA-HELM-POSE] "..s) end
local function valid(o)
    local ok,v=pcall(function() return o and o:IsValid() end)
    return ok and v==true
end
local function same(a,b)
    if not valid(a) or not valid(b) then return false end
    local ok,v=pcall(function() return a:GetAddress()==b:GetAddress() end)
    return ok and v
end
local function exact(o)
    return valid(o) and tostring(o:GetFullName()) or ""
end
local function number(v)
    return type(v)=="number" and v==v and math.abs(v)<math.huge
end
local function off(v) return v==false or v==0 end
local function count(a)
    if not a then return nil end
    return type(a.GetArrayNum)=="function" and a:GetArrayNum() or #a
end
local function unwrap(v)
    local ok,o=pcall(function() return v:get() end)
    return ok and o or v
end
local function fname(s)
    if ok_ue and UEHelpers and type(UEHelpers.FindOrAddFName)=="function" then
        local ok,n=pcall(UEHelpers.FindOrAddFName,s)
        if ok and n then return n end
    end
    return FName(s)
end
local function load_exact(pkg,kind)
    local asset_name=pkg:match("/([^/]+)$")
    local path=pkg.."."..asset_name
    local asset=StaticFindObject(path)
    if exact(asset):lower()==(kind.." "..path):lower() then return asset end
    local registry=StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    if not valid(registry) then return nil end
    local ok,loaded=pcall(function()
        return registry:GetAsset({PackageName=fname(pkg),AssetName=fname(asset_name)})
    end)
    if ok and exact(loaded):lower()==(kind.." "..path):lower() then return loaded end
end
local function mathlib()
    return StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
end
local function time(p)
    local system=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    return system:GetGameTimeInSeconds(p.world)
end
local function is_local_pair(p)
    return valid(p.pawn) and valid(p.controller) and valid(p.world)
        and p.controller:IsLocalPlayerController() and same(p.controller.Pawn,p.pawn)
        and same(p.controller:GetWorld(),p.world) and same(p.pawn:GetWorld(),p.world)
end
local function rig_owned(p)
    return is_local_pair(p) and valid(p.body) and valid(p.anim)
        and same(p.body:GetOwner(),p.pawn) and same(p.body:GetAnimInstance(),p.anim)
        and same(p.anim:GetOwningActor(),p.pawn)
end
local function still_seated(seat,p)
    return rig_owned(p) and valid(p.hull) and same(p.hull:GetWorld(),p.world)
        and same(p.pawn:GetAttachParentActor(),p.hull)
        and valid(seat.movement) and seat.movement.MovementMode==0
end
local aliases={
    hip={"pelvis","hips","hip"},
    thigh_l={"thigh_l","upperleg_l","LeftUpLeg","L_Thigh"},
    knee_l={"calf_l","lowerleg_l","LeftLeg","L_Calf"},
    ankle_l={"foot_l","ankle_l","LeftFoot","L_Foot"},
    thigh_r={"thigh_r","upperleg_r","RightUpLeg","R_Thigh"},
    knee_r={"calf_r","lowerleg_r","RightLeg","R_Calf"},
    ankle_r={"foot_r","ankle_r","RightFoot","R_Foot"},
}
local function resolve_bones(body)
    local names={}
    for role,choices in pairs(aliases) do
        for _,choice in ipairs(choices) do
            local f=fname(choice)
            if body:GetBoneIndex(f)>=0 then names[role]=f;break end
        end
        if not names[role] then return nil,"bone unavailable: "..role end
    end
    return names
end
local function bone_sample(p)
    local points={}
    local frame=p.hull:GetTransform()
    local lib=mathlib()
    for role,bone in pairs(p.bones) do
        local w=p.body:GetSocketLocation(bone)
        local v=lib:InverseTransformLocation(frame,w)
        if not (number(v.X) and number(v.Y) and number(v.Z)) then return nil end
        points[role]={X=v.X,Y=v.Y,Z=v.Z}
    end
    return points
end
local function subtract(a,b)
    return {X=a.X-b.X,Y=a.Y-b.Y,Z=a.Z-b.Z}
end
local function magnitude(v)
    return math.sqrt(v.X*v.X+v.Y*v.Y+v.Z*v.Z)
end
local function knee_angle(hip,knee,ankle)
    local a,b=subtract(hip,knee),subtract(ankle,knee)
    local al,bl=magnitude(a),magnitude(b)
    if al<15 or al>75 or bl<15 or bl>75 then return nil end
    local c=(a.X*b.X+a.Y*b.Y+a.Z*b.Z)/(al*bl)
    return math.deg(math.acos(math.max(-1,math.min(1,c))))
end
local function seated_shape(b)
    if not b then return false end
    local left=knee_angle(b.thigh_l,b.knee_l,b.ankle_l)
    local right=knee_angle(b.thigh_r,b.knee_r,b.ankle_r)
    if not left or not right then return false end
    local forward_l=b.thigh_l.X-b.knee_l.X
    local forward_r=b.thigh_r.X-b.knee_r.X
    -- Bent knees, thighs extending toward the bow (hull local -X).
    return left>=35 and left<=138 and right>=35 and right<=138
        and forward_l>12 and forward_r>12,left,right
end
local function active_montage(p)
    return p.anim:GetCurrentActiveMontage()
end
local function owned_montage(p)
    return valid(p.montage) and p.anim:Montage_IsActive(p.montage)==true
end
local function clean_sequence(a,skeleton)
    return valid(a) and exact(a):match("^AnimSequence /Game/")
        and same(a.Skeleton,skeleton) and off(a.bEnableRootMotion)
        and a.AdditiveAnimType==0 and count(a.Notifies)==0
end

local function build_options(p)
    local source=load_exact(NATIVE_MONTAGE,"AnimMontage")
    assert(valid(source) and same(source.Skeleton,p.skeleton),"original sitting slot unavailable")
    local tracks=source.SlotAnimTracks
    local slots,seen={},{}
    local n=count(tracks)
    assert(n and n>0,"sitting montage has no native slot")
    for i=1,n do
        local track=unwrap(tracks[i])
        local slot_name=unwrap(track.SlotName):ToString()
        if slot_name and slot_name~="" and slot_name~="None" and not seen[slot_name] then
            slots[#slots+1]=slot_name
            seen[slot_name]=true
        end
    end
    local options={}
    for _,pkg in ipairs({HAUL,SIT}) do
        local asset=load_exact(pkg,"AnimSequence")
        local safe,usable=pcall(clean_sequence,asset,p.skeleton)
        log("asset="..exact(asset).." eligible="..tostring(usable))
        if valid(asset) then pcall(function()log("flags root="..tostring(asset.bEnableRootMotion).." additive="..tostring(asset.AdditiveAnimType).." notify="..tostring(count(asset.Notifies)))end) end
        if safe and usable then
            local length=asset:GetPlayLength()
            if number(length) and length>.015 and length<60 then
                for _,slot in ipairs(slots) do
                    options[#options+1]={asset=asset,slot=slot,length=length}
                end
            end
        else
            log("Skipping unauditable root/additive/notify sequence "..pkg)
        end
    end
    return options
end
local function stop_owned(p)
    if not valid(p.montage) then return true end
    if not rig_owned(p) then p.montage=nil;return true end
    if p.anim:Montage_IsActive(p.montage) then
        p.anim:Montage_Stop(.15,p.montage)
    end
    -- Keep the ref for retry/adoption checks during the native blend-out.
    return true
end
local function play_option(p,index)
    local option=p.options[index]
    if not option then return false end
    local active=active_montage(p)
    -- Never interrupt a native tool, locomotion, character or vehicle montage.
    if valid(active) and not same(active,p.montage) then return false,"foreign montage" end
    if valid(p.montage) then stop_owned(p) end
    local loops=math.max(1,math.min(120,math.ceil(12/option.length)))
    local start=math.min(option.length*.35,option.length-.008)
    local montage=p.anim:PlaySlotAnimationAsDynamicMontage(option.asset,fname(option.slot),.16,.15,1,loops,-1,start)
    if not valid(montage) then
        -- Some reflection builds omit the return wrapper. Adopt only an
        -- unambiguously new dynamic montage with our exact animation source.
        local current=active_montage(p)
        if valid(current) and not same(current,active)
            and current:IsDynamicMontage() and same(current:GetFirstAnimReference(),option.asset) then
            montage=current
        end
    end
    if not valid(montage) then return false,"dynamic montage unavailable" end
    p.montage=montage
    if not montage:IsDynamicMontage() or not same(montage:GetFirstAnimReference(),option.asset) then
        -- Never stop an instance not identified as ours.
        p.montage=nil
        return false,"dynamic montage identity failed"
    end
    p.index=index
    p.started=time(p)
    p.last_sample=nil
    p.good_samples=0
    p.bad_since=nil
    log("playing "..exact(option.asset).." slot="..option.slot)
    return true
end
local function try_next(p)
    for i=(p.index or 0)+1,#p.options do
        p.index=i
        local ok,played,reason=pcall(play_option,p,i)
        if ok and played then return true end
        if reason=="foreign montage" then return false end
        log("slot request unavailable: "..tostring(ok and reason or played))
    end
    return false
end
local function rotation(p,target)
    p.pawn:K2_SetActorRotation(target,true)
    local actual=p.pawn:K2_GetActorRotation()
    return math.abs((actual.Yaw-target.Yaw+180)%360-180)<1.0
end

function Pose.start(seat,hull,controller)
    local p={pawn=seat.pawn,controller=controller,hull=hull}
    seat.helm_pose=p
    local ok,reason=pcall(function()
        p.world=p.pawn:GetWorld()
        local component=p.pawn.BPC_CharacterAnimationComponent
        assert(valid(component) and not valid(component.PlayerDriver),"native driver already owns animation")
        p.body=component.CharacterSkeletalMesh
        p.anim=valid(p.body) and p.body:GetAnimInstance()
        assert(still_seated(seat,p),"local seated rig unavailable")
        assert(not valid(active_montage(p)),"native animation is active")
        p.skeleton=p.body:GetSkeletalMeshAsset().Skeleton
        assert(valid(p.skeleton),"character skeleton unavailable")
        local bones,bone_detail=resolve_bones(p.body)
        p.bones=bones
        assert(p.bones,bone_detail)
        p.options=build_options(p)
        assert(#p.options>0,"no compatible rootless native seated animation/slot")
        local yaw_flag=p.pawn.bUseControllerRotationYaw
        assert(yaw_flag==true or yaw_flag==false or yaw_flag==1 or yaw_flag==0,"body rotation ownership unavailable")
        p.original_yaw_flag=yaw_flag
        local original=p.pawn:K2_GetActorRotation()
        p.original_rotation={Pitch=original.Pitch,Yaw=original.Yaw,Roll=original.Roll}
        p.orientation_leased=true
        p.pawn.bUseControllerRotationYaw=false
        assert(off(p.pawn.bUseControllerRotationYaw),"could not reserve seated body yaw")
        local rot=mathlib():TransformRotation(hull:GetTransform(),{Pitch=0,Yaw=180,Roll=0})
        assert(rotation(p,rot),"body forward facing unavailable")
        assert(try_next(p),"native seated montage request failed")
    end)
    if not ok then
        log("degraded: "..tostring(reason))
        return false
    end
    return true
end

local function align(seat,p,b)
    local travel=seat.lift and seat.lift.travel_cm or 0
    local hip={X=392,Y=0,Z=70.6-travel}
    local d=subtract(hip,b.hip)
    log(string.format("fit hip=%.1f,%.1f,%.1f correction=%.1f,%.1f,%.1f ankle=%.1f,%.1f,%.1f",
        b.hip.X,b.hip.Y,b.hip.Z,d.X,d.Y,d.Z,b.ankle_l.X,b.ankle_l.Y,b.ankle_l.Z))
    if math.abs(d.X)>45 or math.abs(d.Y)>22 or math.abs(d.Z)>86 then return false end
    local lib=mathlib()
    local t=p.hull:GetTransform()
    local at=lib:InverseTransformLocation(t,p.pawn:K2_GetActorLocation())
    local target={X=at.X+d.X,Y=at.Y+d.Y,Z=at.Z+d.Z}
    local half=p.pawn.CapsuleComponent:GetScaledCapsuleHalfHeight()
    if not number(half) or target.Z<60-travel or half<53 or target.X<350 or target.X>440 or math.abs(target.Y)>25 then return false end
    local deck=6.4-travel
    for _,role in ipairs({"ankle_l","ankle_r"}) do
        local foot=b[role]
        local z=foot.Z+d.Z
        if z<deck-3 or z>deck+55 or foot.X+d.X<295 or foot.X+d.X>410 or math.abs(foot.Y+d.Y)>42 then
            return false
        end
    end
    local c=p.pawn.CapsuleComponent
    p.height=c:GetUnscaledCapsuleHalfHeight()
    seat.original_half=half
    c:SetCapsuleHalfHeight(51*p.height/half,true)
    if math.abs(c:GetScaledCapsuleHalfHeight()-51)>0.5 then return false end
    p.position_leased=true
    local goal=lib:TransformLocation(t,target)
    p.pawn:K2_SetActorLocation(goal,false,{},true)
    local actual=lib:InverseTransformLocation(t,p.pawn:K2_GetActorLocation())
    if magnitude(subtract(actual,target))>1.5 then return false end
    p.aligned=true
    return true
end
local function sample_update(seat,p)
    if not still_seated(seat,p) then return "failed","seat/rig ownership changed" end
    local active=active_montage(p)
    if valid(active) and not same(active,p.montage) then return "failed","another animation took ownership" end
    local now=time(p)
    if not number(now) or now<p.started then return "failed","world clock changed" end
    if not owned_montage(p) then
        if p.verified then
            -- A finite idle montage naturally ends; renew only our exact clip
            -- while this ALFA seat remains occupied.
            if play_option(p,p.index) then return "pending" end
            return "failed","native idle renewal unavailable"
        end
        if try_next(p) then return "pending" end
        return "failed","all compatible animations ended without a seated pose"
    end
    if now-p.started<.22 or (p.last_sample and now-p.last_sample<.07) then return "pending" end
    p.last_sample=now
    local b=bone_sample(p)
    local bent,left,right=seated_shape(b)
    if bent then
        p.bad_since=nil
        p.good_samples=p.good_samples+1
        if p.good_samples<2 then return "pending" end
        if not p.aligned then
            if not align(seat,p,b) then return "failed","seated bone pose could not fit the chair" end
            return "pending"
        end
        local expected_z=70.6-(seat.lift and seat.lift.travel_cm or 0)
        -- The native first-person rig translates the mesh when looking down.
        -- Follow the measured pelvis only within this seat's local envelope.
        local delta={X=392-b.hip.X,Y=-b.hip.Y,Z=expected_z-b.hip.Z}
        if magnitude(delta)>3.5 then
            local lib=mathlib()
            local frame=p.hull:GetTransform()
            local here=lib:InverseTransformLocation(frame,p.pawn:K2_GetActorLocation())
            local goal={X=here.X+delta.X,Y=here.Y+delta.Y,Z=here.Z+delta.Z}
            local height=goal.Z+(seat.lift and seat.lift.travel_cm or 0)
            if height<59 or height>98 or goal.X<375 or goal.X>449 or math.abs(goal.Y)>36 or magnitude(delta)>45 then
                p.bad_fit=p.bad_fit or now
                if now-p.bad_fit<.5 then return "pending" end
                return "failed","pelvis outside seat envelope"
            end
            p.pawn:K2_SetActorLocation(lib:TransformLocation(frame,goal),false,{},true)
            return "pending"
        end
        p.bad_fit=nil
        if not p.verified then
            log(string.format("verified actual bones knees=%.1f/%.1f pelvis=%.1f,%.1f,%.1f",
                left,right,b.hip.X,b.hip.Y,b.hip.Z))
            p.verified=true
        end
        return "ready"
    end
    p.good_samples=0
    p.bad_since=p.bad_since or now
    if p.verified and now-p.bad_since>.50 then return "failed","seated knee pose lost" end
    if not p.verified and now-p.started>1.4 then
        if not p.aligned and try_next(p) then return "pending" end
        return "failed","no full-body seated bone motion in native slot"
    end
    return "pending"
end
function Pose.update(seat)
    local p=seat.helm_pose
    if not p then return "failed","pose not allocated" end
    local ok,status,detail=pcall(sample_update,seat,p)
    if not ok then detail=status;status="failed" end
    if status=="failed" then log("degraded: "..tostring(detail)) end
    return status,detail
end

-- Fallback=true restores the previous standing seat anchor. During normal
-- disembark the caller has already chosen an exit location, so never move it.
function Pose.stop(seat,fallback)
    local p=seat and seat.helm_pose
    if not p then return true end
    local ok_m=pcall(stop_owned,p)
    if ok_m then p.montage=nil end
    local ok_restore=pcall(function()
        if not is_local_pair(p) then return end
        local parent=p.pawn:GetAttachParentActor()
        -- A native vehicle or different owner has priority over the ALFA lease.
        if valid(parent) and not same(parent,p.hull) then return end
        if fallback and p.position_leased and same(parent,p.hull) then
            local travel=seat.lift and seat.lift.travel_cm or 0
            local goal=mathlib():TransformLocation(p.hull:GetTransform(),{X=392,Y=0,Z=135-travel})
            p.pawn:K2_SetActorLocation(goal,false,{},true)
            local at=p.pawn:K2_GetActorLocation()
            assert(magnitude(subtract(at,goal))<1.5,"standing anchor restore failed")
            p.position_leased=false
        end
        if p.height then
            local c=p.pawn.CapsuleComponent
            c:SetCapsuleHalfHeight(p.height,true)
            assert(math.abs(c:GetUnscaledCapsuleHalfHeight()-p.height)<.1,"capsule restoration")
            p.height=nil
            seat.original_half=nil
        end
        if p.orientation_leased then
            local target=p.original_rotation
            if seat.committed then
                local view=p.controller:GetControlRotation()
                if number(view.Yaw) then target={Pitch=0,Yaw=view.Yaw,Roll=0} end
            end
            if target then assert(rotation(p,target),"body yaw restore failed") end
            if off(p.pawn.bUseControllerRotationYaw) then
                p.pawn.bUseControllerRotationYaw=p.original_yaw_flag==true or p.original_yaw_flag==1
            end
            p.orientation_leased=false
        end
    end)
    if ok_m and ok_restore then seat.helm_pose=nil;return true end
    return false
end
return Pose