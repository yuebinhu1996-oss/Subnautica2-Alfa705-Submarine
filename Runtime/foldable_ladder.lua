local Fold = {}
local MAX_STEP = .05
local RATE = 1.7

local function dist2(position, x)
    return (position.X-x)^2+position.Y^2
end

function Fold.approach(position, hold)
    if not position then return false end
    local radius=hold and 184 or 145
    return (position.Z>=30 and position.Z<=215 and dist2(position,1760)<=radius^2)
        or (position.Z>=352 and position.Z<=568 and dist2(position,1815)<=radius^2)
end

function Fold.new()
    return {progress=0,near=false,absence=0,ready=false,confirmed=false}
end

function Fold.command(state, dt, near, occupied)
    state.near=near==true
    if state.near or occupied then
        state.absence=0
    else
        state.absence=math.min(.65,state.absence+dt)
    end
    local open=state.near or occupied or (state.absence<.6 and state.progress>0)
    local delta=math.min(dt,MAX_STEP)*RATE
    if open then return math.min(2,state.progress+delta) end
    return math.max(0,state.progress-delta)
end

function Fold.pose(progress, hinge)
    local pitch=90*math.max(0,1-progress)
    local slide=101.5*(1-math.max(0,progress-1))
    local radians=math.rad(pitch)
    return {Pitch=pitch,Yaw=180,Roll=0},
        {X=hinge.X+slide*math.sin(radians),Y=hinge.Y,Z=hinge.Z+slide*math.cos(radians)}
end

local function matches(a,b,tolerance)
    return math.abs((a-b+180)%360-180)<=tolerance
end

local function angle_matches(got,want)
    if math.abs(got.Pitch-90)<.45 and math.abs(want.Pitch-90)<.45 then
        return matches(got.Yaw-got.Roll,want.Yaw-want.Roll,.45)
    end
    return (matches(got.Pitch,want.Pitch,.45) and matches(got.Yaw,want.Yaw,.45)
        and matches(got.Roll,want.Roll,.45)) or
       (matches(got.Pitch,180-want.Pitch,.45) and matches(got.Yaw,want.Yaw+180,.45)
        and matches(got.Roll,want.Roll+180,.45))
end

local function near_location(got,want)
    return (got.X-want.X)^2+(got.Y-want.Y)^2+(got.Z-want.Z)^2<=.09
end

local function set_collision(component, enabled)
    if component:GetCollisionEnabled()~=enabled then component:SetCollisionEnabled(enabled) end
    return component:GetCollisionEnabled()==enabled
end

local function apply_pose(upper,lower,hinge,progress)
    local orientation,position=Fold.pose(progress,hinge)
    if not angle_matches(upper.RelativeRotation,orientation) then
        upper:K2_SetRelativeRotation(orientation,false,{},true)
    end
    if not angle_matches(lower.RelativeRotation,orientation) then
        lower:K2_SetRelativeRotation(orientation,false,{},true)
    end
    if not near_location(lower.RelativeLocation,position) then
        lower:K2_SetRelativeLocation(position,false,{},true)
    end
    return near_location(upper.RelativeLocation,hinge) and near_location(lower.RelativeLocation,position)
        and angle_matches(upper.RelativeRotation,orientation) and angle_matches(lower.RelativeRotation,orientation)
end

function Fold.apply(state, next_progress)
    local upper,lower=state.upper,state.lower
    if not (upper and lower and upper:IsValid() and lower:IsValid()) then
        state.confirmed=false
        state.ready=false
        return false
    end
    local ok,confirmed=pcall(function()
        if next_progress==state.progress and state.confirmed then
            local orientation,position=Fold.pose(next_progress,state.hinge)
            local correct=angle_matches(upper.RelativeRotation,orientation) and angle_matches(lower.RelativeRotation,orientation)
                and near_location(upper.RelativeLocation,state.hinge) and near_location(lower.RelativeLocation,position)
            local wanted=state.ready and correct and 3 or 0
            local a=set_collision(upper,wanted)
            local b=set_collision(lower,wanted)
            if not (a and b) then
                set_collision(upper,0)
                set_collision(lower,0)
            end
            return correct and a and b
        end
        -- Both colliders must be disabled before any part changes pose.
        local a=set_collision(upper,0)
        local b=set_collision(lower,0)
        if not (a and b and apply_pose(upper,lower,state.hinge,next_progress)) then return false end
        if next_progress==2 then
            a=set_collision(upper,3)
            b=set_collision(lower,3)
            if not (a and b) then
                set_collision(upper,0)
                set_collision(lower,0)
                return false
            end
        end
        return true
    end)
    state.confirmed=ok and confirmed==true
    state.ready=state.confirmed and next_progress==2
    if state.confirmed then state.progress=next_progress end
    return state.confirmed
end

return Fold


