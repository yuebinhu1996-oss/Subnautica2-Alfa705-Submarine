-- Resolve the current native local controller without FindAllOf's Lua table
-- construction, and without storing any controller/world UObject across frames.
local LocalController = {}
local function read(fn)
    local ok,value=pcall(fn)
    if ok then return value end
end
local function valid(o)
    return read(function() return o and o:IsValid() end)==true
end
local function same(a,b)
    return valid(a) and valid(b) and read(function() return a:GetAddress()==b:GetAddress() end)==true
end
local function world_of(object)
    if not valid(object) then return end
    local world=read(function() return object:GetWorld() end)
    if valid(world) then return world end
    local full=read(function() return object:GetFullName() end)
    if type(full)=="string" and full:match("^World ") then return object end
end
local function accepted(pc,required)
    if not valid(pc) or read(function() return pc:IsLocalPlayerController() end)~=true then return end
    local world=world_of(pc)
    if not valid(world) or (required and not same(world,required)) then return end
    return pc,world
end
local function statics()
    return read(function() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end)
end
function LocalController.current(context)
    -- For transition-sensitive callers that supply an older hull/world, query
    -- the current native GameInstance and compare against that requested world.
    local required
    if context~=nil then
        required=world_of(context)
        if not valid(required) then return end
    end
    local native=statics()
    local instance=read(function() return FindFirstOf("GameInstance") end)
    if valid(native) and valid(instance) then
        local pc=read(function() return native:GetPlayerController(instance,0) end)
        local current,world=accepted(pc,required)
        if current then return current,world end
        -- A present current PC in a different world must not be supplanted by
        -- a controller from the retired hull's world.
        if accepted(pc,nil) then return end
    end
    if valid(native) and valid(context) then
        local pc=read(function() return native:GetPlayerController(context,0) end)
        local current,world=accepted(pc,required)
        if current then return current,world end
    end
    -- The scalar UE4SS lookup does not construct an array/table of controllers.
    -- Reject nonlocal or mismatched-world results; do not pick a remote player.
    return accepted(read(function() return FindFirstOf("PlayerController") end),required)
end
function LocalController.pawn(context)
    local pc,world=LocalController.current(context)
    if not valid(pc) then return end
    local pawn=read(function() return pc.Pawn end)
    if valid(pawn) and same(world_of(pawn),world) then return pc,pawn,world end
end

-- Door safety is different from local-player UI. Preserve the complete list of
-- same-world controllers (including remote possessed pawns) with Unreal's
-- world-scoped API, rather than the UE4SS global FindAllOf table constructor.
function LocalController.in_world(context)
    local world=world_of(context)
    local native=statics()
    local class=read(function() return StaticFindObject("/Script/Engine.PlayerController") end)
    if not (valid(world) and valid(native) and valid(class)) then return end
    local ok,list=pcall(function()
        local actors={}
        native:GetAllActorsOfClass(world,class,actors)
        local count=type(actors.GetArrayNum)=="function" and actors:GetArrayNum() or #actors
        local found={}
        for index=1,count do
            local raw=actors[index]
            local pc=read(function() return raw:get() end) or raw
            if not valid(pc) or not same(world_of(pc),world) then return nil end
            found[#found+1]=pc
        end
        return found
    end)
    if ok and type(list)=="table" and #list>0 then return list end
    -- Absence/ambiguous query remains fail-closed for a moving bulkhead.
end
return LocalController
