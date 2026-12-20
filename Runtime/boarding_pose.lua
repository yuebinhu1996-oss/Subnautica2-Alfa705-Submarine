-- Optional verified cosmetic montage. Native capsule sweeps remain the sole translation owner.
local Pose = {}

local function valid(object)
    return object and object:IsValid()
end

local function exact(object)
    return valid(object) and tostring(object:GetFullName()) or ""
end

local function unwrap(value)
    local ok,inner=pcall(function() return value:get() end)
    return ok and inner or value
end

local function count(array)
    if not array then return 0 end
    return type(array.GetArrayNum)=="function" and array:GetArrayNum() or #array
end

local function rootless(montage)
    if montage.bEnableRootMotionTranslation~=false or montage.bEnableRootMotionRotation~=false then
        return false
    end
    local tracks=montage.SlotAnimTracks
    local total=0
    for i=1,count(tracks) do
        local track=unwrap(tracks[i])
        local segments=track.AnimTrack.AnimSegments
        for j=1,count(segments) do
            local sequence=unwrap(segments[j]).AnimReference
            if not valid(sequence) or not exact(sequence):match("^AnimSequence ") or sequence.bEnableRootMotion~=false then
                return false
            end
            total=total+1
        end
    end
    return total>0
end

function Pose.stop(state)
    local pose=state.boarding_pose
    if not pose then return end
    state.boarding_pose=nil
    pcall(function()
        if valid(pose.anim) and valid(pose.montage) and pose.anim:Montage_IsActive(pose.montage) then
            pose.anim:Montage_Stop(.12,pose.montage)
        end
    end)
    state.boarding_pose_result=pose.advances>=2 and "advanced" or "no-clock-evidence"
end

function Pose.update(fx,state)
    if (state.station~="EXT_BOW" and state.station~="INT_EXIT1") or #state.hatches<2 or state.index~=2 then
        return
    end
    local settings=fx.verified_bow_montages
    local profile=settings and settings[state.station]
    if not profile then return end
    if not state.boarding_pose_checked then
        state.boarding_pose_checked=true
        local ok,failure=pcall(function()
            assert(type(profile.evidence)=="string" and profile.evidence~="","verified original evidence required")
            assert(type(profile.path)=="string" and profile.path:match("^/Game/[^%s]+%.[^%s]+$"),"invalid asset path")
            assert(type(profile.anim_class)=="string" and profile.anim_class~="","verified animation graph required")
            local body=state.pawn.BPC_CharacterAnimationComponent.CharacterSkeletalMesh
            local anim=valid(body) and body:GetAnimInstance()
            assert(valid(anim) and exact(anim:GetClass())==profile.anim_class,"character animation graph differs from evidence")
            assert(not valid(anim:GetCurrentActiveMontage()),"another montage owns the animation graph")
            local montage=StaticFindObject(profile.path)
            assert(exact(montage)=="AnimMontage "..profile.path,"original montage not loaded")
            assert(rootless(montage),"root motion present or could not be excluded")
            local duration=anim:Montage_Play(montage,1,0,0,false)
            assert(type(duration)=="number" and duration>0,"native montage rejected")
            state.boarding_pose={anim=anim,montage=montage,position=0,advances=0}
        end)
        if not ok then
            state.boarding_pose_result="not-started"
            print("[ALFA-BOARDING-POSE] "..tostring(failure))
        end
    end
    local pose=state.boarding_pose
    if not pose then return end
    local ok,playing,position=pcall(function()
        return pose.anim:Montage_IsPlaying(pose.montage),pose.anim:Montage_GetPosition(pose.montage)
    end)
    if ok and playing and type(position)=="number" and position>pose.position+.007 then
        pose.advances=pose.advances+1
        pose.position=position
    end
end

return Pose
