-- One non-saving native compass marker for the currently spawned ALFA-705.
local LocalController = require("local_controller")
local Marker = {}
Marker.__index = Marker

local POLL_S = 0.5
local MOVE_CM = 300
local LIFETIME_S = 90
local REFRESH_S = 85
local MARKER_NAME = "ALFA-705"
local NAME_RETRY_S = 2
local COLOR = {R = 0.05, G = 0.72, B = 0.85, A = 1}

local function valid(object)
    local ok, result = pcall(function() return object and object:IsValid() end)
    return ok and result == true
end

local function key(object)
    if not valid(object) then return nil end
    local ok, name = pcall(function() return object:GetFullName() end)
    if ok and name and name ~= "" then return tostring(name) end
    return nil
end

local function has_guid(g)
    return type(g.A) == "number" and type(g.B) == "number" and
        type(g.C) == "number" and type(g.D) == "number" and
        (g.A ~= 0 or g.B ~= 0 or g.C ~= 0 or g.D ~= 0)
end

local function registration(record)
    if not valid(record.system) then return false end
    local ok, result = pcall(function() return record.system:IsPingIDAlreadyRegistered(record.guid) end)
    if ok and type(result) == "boolean" then return result end
    return nil
end

local function world_has_hull(hull)
    local hull_key = key(hull)
    if not hull_key then return false end
    local ok, present = pcall(function()
        local world, class = hull:GetWorld(), hull:GetClass()
        if not (valid(world) and valid(class)) then return nil end
        local statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        if not valid(statics) then return nil end
        local actors = {}
        statics:GetAllActorsOfClass(world, class, actors)
        local count = type(actors.GetArrayNum) == "function" and actors:GetArrayNum() or #actors
        for i = 1, count do
            local raw = actors[i]
            local read, actor = pcall(function() return raw:get() end)
            if key((read and actor) or raw) == hull_key then return true end
        end
        return false
    end)
    if ok then return present end
    return nil
end

local function local_controller()
    return LocalController.current()
end

local function aboard(hull, pawn)
    local ok, point = pcall(function()
        local maths = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
        if not valid(maths) then return nil end
        return maths:InverseTransformLocation(hull:GetTransform(), pawn:K2_GetActorLocation())
    end)
    if not ok or not point then return nil end
    -- Use the pressure-hull bounds from PilotBridge:is_point_inside_hull in local centimeters.
    return point.X >= 0 and point.X <= 6000 and point.Y*point.Y + point.Z*point.Z <= 385*385
end

local function raw_ping_name(record)
    local ok, display = pcall(function()
        local entries = record.system.ActivePings
        local count = type(entries.GetArrayNum) == "function" and entries:GetArrayNum() or #entries
        for i = 1, count do
            local raw = entries[i]
            local read, value = pcall(function() return raw:get() end)
            local entry = read and value or raw
            local id = entry.UniqueID
            local g = record.guid
            if id and id.A == g.A and id.B == g.B and id.C == g.C and id.D == g.D then
                return entry.DisplayName:ToString()
            end
        end
    end)
    if ok then return display end
end

local function publish_name(record)
    local ok, title = pcall(function()
        local text = StaticFindObject("/Script/Engine.Default__KismetTextLibrary")
        return text:Conv_StringToText(MARKER_NAME)
    end)
    if not ok or not title then return nil end
    -- BeaconPingData can allocate a native numbered name during AddPing.
    pcall(function() record.system:SetPingOriginalName(record.guid, title) end)
    pcall(function() record.system:SetPingDisplayName(record.guid, title) end)
    return raw_ping_name(record)
end

local function view(hull, pc)
    if not valid(hull) or not valid(pc) then return nil end
    local ok, pawn, world = pcall(function() return pc.Pawn, pc:GetWorld() end)
    if not ok or not valid(world) or not valid(pawn) then return nil end
    local projected, target = pcall(function()
        local world_key = key(world)
        local hull_key = key(hull)
        local pawn_key = key(pawn)
        if not (world_key and hull_key and pawn_key)
            or world_key ~= key(hull:GetWorld()) or world_key ~= key(pawn:GetWorld())
            or world_key:find("L_ClientLobby", 1, true) then
            return nil
        end
        local p = hull:K2_GetActorLocation()
        return {world = world, world_key = world_key, hull = hull, hull_key = hull_key,
            pawn = pawn, pawn_key = pawn_key, aboard = aboard(hull, pawn), pos = {X = p.X, Y = p.Y, Z = p.Z}}
    end)
    return projected and target or nil
end

function Marker.new(announce)
    return setmetatable({elapsed = POLL_S, current = nil, unidentified = {}, status = nil, announce = announce}, Marker)
end

function Marker:registered(record)
    if not record.name_confirmed and (record.next_name_attempt == nil or record.age >= record.next_name_attempt) then
        record.next_name_attempt = record.age + NAME_RETRY_S
        record.name_seen = publish_name(record)
        record.name_confirmed = record.name_seen == MARKER_NAME
        if record.name_confirmed then
            print("[ALFA-705][Compass] Native GUID display name confirmed: " .. MARKER_NAME)
        end
    end
    self:report(not record.name_confirmed
        and ("Native display name not confirmed (readback=" .. tostring(record.name_seen) .. ").") or nil)
    local announced = self.last_announced
    if self.announce and (not announced or announced.hull ~= record.hull_key or announced.world ~= record.world_key) then
        self.last_announced = {hull = record.hull_key, world = record.world_key}
        pcall(self.announce)
    end
    return true
end

function Marker:report(status)
    if self.status ~= status then
        self.status = status
        if status then print("[ALFA-705][Compass] " .. status) end
    end
end

function Marker:clear()
    local record = self.current
    if not record then return true end
    record.retiring = true
    local registered = registration(record)
    if registered ~= false then
        pcall(function() record.system:RemovePing(record.guid) end)
        registered = registration(record)
    end
    if registered == false then
        self.current = nil
        self:report(nil)
        return true
    end
    self:report("Previous marker still registered or unreadable; removal will be retried.")
    return false
end

function Marker:add(target)
    local okay, system, data, title = pcall(function()
        local statics = StaticFindObject("/Script/UWEPingSystem.Default__UWEPingSystemStatics")
        local text = StaticFindObject("/Script/Engine.Default__KismetTextLibrary")
        if not (valid(statics) and valid(text)) then return nil end
        local native = statics:GetPingSystemComponent(target.world)
        if not valid(native) or not valid(native.BeaconPingData) then return nil end
        return native, native.BeaconPingData, text:Conv_StringToText(MARKER_NAME)
    end)
    if not okay or not valid(system) or not title then
        self:report("Native compass marker is not ready.")
        return false
    end

    local guid = {}
    local added = pcall(function()
        -- bShouldSave is false. The engine supplies the GUID for this live registration.
        system:AddPing(target.pos, title, data, LIFETIME_S, target.pawn, target.hull, guid, false, true, COLOR, false)
    end)
    if not has_guid(guid) then
        -- AddPing may have registered before an out-parameter failure. Do not issue a second add.
        self.unidentified[target.world_key] = system
        self:report("Native marker did not return a GUID; refresh is suspended for this world.")
        return false
    end
    self.current = {system = system, guid = guid, hull_key = target.hull_key,
        pawn_key = target.pawn_key, world_key = target.world_key, pos = target.pos, age = 0, retiring = not added}
    if not added then
        self:clear()
        return false
    end
    local registered = registration(self.current)
    return registered == true and self:registered(self.current) or false
end

local function changed(record, target)
    local dx, dy, dz = record.pos.X-target.pos.X, record.pos.Y-target.pos.Y, record.pos.Z-target.pos.Z
    return dx*dx+dy*dy+dz*dz >= MOVE_CM*MOVE_CM
        or record.age >= REFRESH_S
        or record.world_key ~= target.world_key
        or record.hull_key ~= target.hull_key
        or record.pawn_key ~= target.pawn_key
end

function Marker:tick(dt, hull, preferred_controller)
    if self.current then self.current.age = self.current.age + dt end
    self.elapsed = self.elapsed + dt
    if self.elapsed < POLL_S then return false end
    self.elapsed = 0
    local pc = preferred_controller or local_controller()
    local record = self.current
    if record and pc then
        local read, world_key = pcall(function() return key(pc:GetWorld()) end)
        if read and world_key and world_key ~= record.world_key then
            if not self:clear() then return false end
            record = nil
        end
    end
    local member = world_has_hull(hull)
    local target = view(hull, pc)
    for world_key, system in pairs(self.unidentified) do
        if not valid(system) then self.unidentified[world_key] = nil end
    end
    if target and target.aboard == true then
        self:clear()
        return false
    end
    if member == false then
        self:clear()
        return false
    end
    if member == nil then
        if record and (record.retiring or (target and target.world_key ~= record.world_key)) then
            self:clear()
        end
        self:report("Hull world membership could not be verified; marker creation is suspended.")
        return false
    end
    if record then
        -- A respawn can briefly leave the same world without a possessed pawn.
        if not target and not record.retiring and key(hull) == record.hull_key then
            local ok, world = pcall(function() return pc and pc:GetWorld() end)
            if ok and (not world or key(world) == record.world_key) and registration(record) == true then
                return self:registered(record)
            end
        end
        if record.retiring or not target or changed(record, target) then
            if not self:clear() then return false end
        else
            local registered = registration(record)
            if registered ~= false then return registered == true and self:registered(record) or false end
            self.current = nil
        end
    end
    if not target then return false end
    if self.unidentified[target.world_key] then
        return false
    end
    return self:add(target)
end

return Marker

