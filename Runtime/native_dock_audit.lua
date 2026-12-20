local Audit = {}

-- Z is extended above the belly sweep to include the dry-dock well.
local WELL_X_MIN, WELL_X_MAX = 4875, 5365
local WELL_Y_HALF_WIDTH = 220
local WELL_Z_MIN, WELL_Z_MAX = -485, 260

local function finite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function well_contains(record)
    return record.x >= WELL_X_MIN and record.x <= WELL_X_MAX
        and math.abs(record.y) <= WELL_Y_HALF_WIDTH
        and record.z >= WELL_Z_MIN and record.z <= WELL_Z_MAX
end

local function object_name(object)
    return object and object:IsValid() and object:GetFullName() or nil
end

local function native_read(callback)
    local ok, value = pcall(callback)
    if not ok then return nil, false end
    return value, true
end

local function inspect(actor, hull, maths)
    local id = object_name(actor)
    local hull_world = object_name(hull:GetWorld())
    if not id then return end
    local actor_world = object_name(actor:GetWorld())
    assert(hull_world and actor_world, "Native vehicle world unavailable")
    if actor_world ~= hull_world then return end
    local attached_owner, attached_known = native_read(function()
        local component = actor.AttachedToOwner
        return component and component:IsValid() and object_name(component:GetOwner()) or nil
    end)
    local local_position = maths:InverseTransformLocation(hull:GetTransform(), actor:K2_GetActorLocation())
    local x, y, z = local_position.X, local_position.Y, local_position.Z
    assert(finite(x) and finite(y) and finite(z), "Invalid native vehicle position")
    return {
        id = id,
        x = x, y = y, z = z,
        attachment_checked = attached_known,
        attached_to = attached_owner,
        attached_to_alfa = attached_known and attached_owner == object_name(hull),
        chassis = native_read(function() return object_name(actor.CurrentChassis) end),
        health_component = native_read(function() return object_name(actor.HealthSetComponent) end),
        power_inventory = native_read(function() return object_name(actor.PowerInventoryComponent) end),
    }
end

function Audit.sample(hull, maths, find_all)
    local records, observed, errors = {}, {}, 0
    for _, class in ipairs({"SN2Tadpole", "BP_Tadpole_C"}) do
        local ok, actors = pcall(find_all, class)
        if not ok or (actors ~= nil and type(actors) ~= "table") then
            errors = errors + 1
        else
            for _, actor in ipairs(actors or {}) do
                local checked, data = pcall(inspect, actor, hull, maths)
                if not checked then
                    errors = errors + 1
                elseif data and not observed[data.id] then
                    observed[data.id] = true
                    records[#records+1] = data
                end
            end
        end
    end
    table.sort(records, function(a, b) return a.id < b.id end)
    return records, errors
end

local function classify_records(records, errors)
    for _, record in ipairs(records) do
        if record.attached_to_alfa then return "attached", record.id end
    end
    for _, record in ipairs(records) do
        if well_contains(record) then return "occupied", record.id end
    end
    if errors > 0 then return "unverified" end
    return "clear"
end

function Audit.classify_well(hull, maths, find_all)
    if not object_name(hull) or not object_name(hull:GetWorld())
        or not maths or not maths:IsValid() or type(find_all) ~= "function" then
        return "unverified"
    end
    return classify_records(Audit.sample(hull, maths, find_all))
end

function Audit.allow_empty_drain(hull, maths, find_all)
    local phase = Audit.classify_well(hull, maths, find_all)
    if phase == "clear" then return true end
    if phase == "attached" then
        return false, "Native Tadpole attached to this hull. Empty-dock drainage held."
    end
    if phase == "occupied" then
        return false, "Native Tadpole in the dock. Clear the well before draining."
    end
    return false, "Could not verify that the dry dock is clear."
end

function Audit.report(alfa)
    local maths = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local hull = alfa and alfa.sub_actor
    if not hull or not object_name(hull) or not maths or not maths:IsValid() then
        print("[ALFA-QA] NATIVE_DOCK_UNAVAILABLE\n")
        return
    end
    local records, errors = Audit.sample(hull, maths, FindAllOf)
    local verdict, native_id = classify_records(records, errors)
    print(string.format("[ALFA-QA] NATIVE_DOCK_SCAN|actors=%d|errors=%d|well=%s|vehicle=%s\n",
        #records, errors, verdict, native_id or "-"))
    for _, data in ipairs(records) do
        print(string.format(
            "[ALFA-QA] NATIVE_DOCK_ACTOR|id=%s|xyz_cm=%.2f,%.2f,%.2f|attach_read=%s|owner=%s|attached_to_alfa=%s|chassis=%s|health=%s|power=%s\n",
            data.id, data.x, data.y, data.z, tostring(data.attachment_checked), data.attached_to or "-",
            tostring(data.attached_to_alfa), data.chassis or "-", data.health_component or "-", data.power_inventory or "-"))
    end
end

return Audit
