-- The separated stages share the load without moving the fixed well or the occupant directly.
local PilotLift = {}
PilotLift.__index = PilotLift

function PilotLift.new(stroke_cm, duration, write_stages)
    assert(stroke_cm > 0 and duration > 0)
    return setmetatable({
        stroke_cm=stroke_cm, duration=duration, write_stages=write_stages,
        travel_cm=0, target_cm=0, elapsed=0, animation_duration=0,
    }, PilotLift)
end

function PilotLift:move_to(lowered)
    local target = lowered and self.stroke_cm or 0
    if self.target_cm == target then return end
    self.start_cm, self.target_cm = self.travel_cm, target
    self.elapsed = 0
    -- Preserve a minimum travel time when reversing close to an endpoint.
    self.animation_duration = self.duration * math.max(0.2, math.abs(target-self.start_cm)/self.stroke_cm)
end

function PilotLift:tick(dt)
    if self.target_cm == self.travel_cm or dt <= 0 then return true end
    local elapsed = math.min(self.animation_duration, self.elapsed + dt)
    local t = elapsed / self.animation_duration
    local ease = t*t*t * (10 + t*(-15 + 6*t))
    local travel = elapsed==self.animation_duration and self.target_cm
        or self.start_cm + (self.target_cm-self.start_cm) * ease
    local ok, written = pcall(self.write_stages, -travel/2, -travel)
    if not ok or written ~= true then return false end
    self.elapsed, self.travel_cm = elapsed, travel
    return true
end

function PilotLift:at_boarding_height()
    return self.travel_cm == 0 and self.target_cm == 0
end

function PilotLift:at_piloting_height()
    return self.travel_cm == self.stroke_cm and self.target_cm == self.stroke_cm
end

local function name(object)
    return object and object:IsValid() and object:GetFullName() or nil
end

local function read_location(component)
    local location = component.RelativeLocation
    return {X=location.X,Y=location.Y,Z=location.Z}
end

local function write_location(component, location, offset)
    component:K2_SetRelativeLocation({X=location.X,Y=location.Y,Z=location.Z+offset}, false, {}, true)
    local actual = component.RelativeLocation
    return math.abs(actual.Z-location.Z-offset)<0.03
end

local function move_pair(stage, deck, origin_stage, origin_deck, middle_z, deck_z)
    local previous_stage, previous_deck = read_location(stage), read_location(deck)
    local applied, confirmed = pcall(function()
        return write_location(stage,origin_stage,middle_z) and write_location(deck,origin_deck,deck_z)
    end)
    if applied and confirmed then return true end
    pcall(write_location,stage,previous_stage,0)
    pcall(write_location,deck,previous_deck,0)
    return false
end

local mesh_role = {
    SM_Alfa_Helm_LiftFixedBase="base",
    SM_Alfa_Helm_LiftIntermediateStage="stage",
    SM_Alfa_Helm_LiftMovingDeck="deck",
    SK_Alfa_CommandChair="chair",
    SM_Alfa_Helm_Console="console",
}

function PilotLift.bind(hull, stroke_cm, duration)
    local cls = StaticFindObject("/Script/Engine.StaticMeshComponent")
    local components = hull:K2_GetComponentsByClass(cls)
    local count = type(components.GetArrayNum)=="function" and components:GetArrayNum() or #components
    local parts = {}
    for index=1,count do
        local entry = components[index]
        local ok, component = pcall(function() return entry:get() end)
        if not ok then component = entry end
        local mesh = name(component.StaticMesh)
        local role = mesh_role[mesh and mesh:match("%.([^%.]+)$")]
        if role then
            assert(not parts[role], "ambiguous lift component "..role)
            parts[role] = component
        end
    end
    assert(parts.base and parts.stage and parts.deck and parts.chair and parts.console, "split helm lift assets unavailable")
    local parent = name(parts.deck:GetAttachParent())
    assert(parent and name(parts.stage:GetAttachParent())==parent,
        "lift stage and deck must use the same hull-local basis")
    assert(parts.stage.Mobility==2 and parts.deck.Mobility==2, "lift stages must be movable")
    local stage_pos, deck_pos = read_location(parts.stage), read_location(parts.deck)
    local lift = PilotLift.new(stroke_cm,duration,function(middle_z,deck_z)
        return move_pair(parts.stage,parts.deck,stage_pos,deck_pos,middle_z,deck_z)
    end)
    lift.deck, lift.base, lift.stage = parts.deck, parts.base, parts.stage
    lift.chair, lift.console = parts.chair, parts.console
    local deck_name = name(parts.deck)
    local mounted = {}
    local ready, reason = pcall(function()
        for _, component in ipairs({parts.chair,parts.console}) do
            local previous = component:GetAttachParent()
            assert(name(previous), "mounted helm component has no stable parent")
            if name(previous)~=deck_name then
                mounted[#mounted+1] = {component=component,previous=previous}
                component:K2_AttachToComponent(parts.deck,FName("None"),1,1,1,false)
                assert(name(component:GetAttachParent())==deck_name, "helm equipment did not attach to deck")
            end
        end
    end)
    if not ready then
        for _, mount in ipairs(mounted) do
            pcall(function() mount.component:K2_AttachToComponent(mount.previous,FName("None"),1,1,1,false) end)
        end
        error(reason)
    end
    return lift
end
function PilotLift:carry_pawn(pawn)
    if not self:at_boarding_height() or not name(self.deck) then return false end
    local parent = pawn.RootComponent:GetAttachParent()
    if not name(parent) then return false end
    local deck_name = name(self.deck)
    local accepted, attached = pcall(function()
        pawn:K2_AttachToComponent(self.deck,FName("None"),1,1,1,false)
        return name(pawn.RootComponent:GetAttachParent())==deck_name
    end)
    if accepted and attached then return true end
    pcall(function() pawn:K2_AttachToComponent(parent,FName("None"),1,1,1,false) end)
    return false
end

function PilotLift:disembark()
    self:move_to(false)
end
return PilotLift