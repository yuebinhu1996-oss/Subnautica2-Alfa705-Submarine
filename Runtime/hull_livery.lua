local QA = require("qa_mode")
local PreferenceTrace = require("hull_preference_trace")
-- Only the active OuterShellReceiver exterior material belongs to this control.
local Livery = {}
local function checkpoint(step, ...)
    if not QA.enabled() then return end
    local fields = {"[ALFA-705][LIVERY]", step}
    for i = 1, select("#", ...) do fields[#fields+1] = tostring(select(i, ...)) end
    print(table.concat(fields, " ") .. "\n")
end

local helpers_ok, Helpers = pcall(require, "UEHelpers")
local function parameter_name(value)
    if helpers_ok and Helpers and type(Helpers.FindOrAddFName) == "function" then
        local ok, result = pcall(Helpers.FindOrAddFName, value)
        if ok and result then return result end
    end
    return FName(value)
end

local RECIPES = {
    {name="FACTORY", texture="T_Alfa_OuterAnechoic_Atlas_BCM_VT"},
    {name="DEEP TEAL", texture="T_Alfa_OuterAnechoic_Atlas_BCM_Teal_VT"},
    {name="BRONZE", texture="T_Alfa_OuterAnechoic_Atlas_BCM_Bronze_VT"},
}
local CHANNELS = {
    {"BCM BaseColor|Metallic Map", "BCM"},
    {"NRH Normal|Roughness|Height Map", "PackedNRH"},
    {"OAES Opacity|AO|Emissive|SubSurface Map", "PackedOAES"},
}
local TEXTURE_PREFIX = "t_alfa_outeranechoic_atlas_"

local function read(callback)
    local ok, result = pcall(callback)
    if ok then return result end
end

local function identity(object)
    return read(function()
        if object and object:IsValid() then return object:GetFullName() end
    end)
end

local function resolve(object)
    if identity(object) then return object end
    local value = read(function() return object:get() end) or read(function() return object:Get() end)
    if identity(value) then return value end
end

local function count(array)
    return read(function() return array:GetArrayNum() end) or #array
end

local function load_variant(short_name)
    local package_name = "/Game/Mods/AlfaSubMod/Textures/" .. short_name
    local object_path = package_name .. "." .. short_name
    local texture = resolve(StaticFindObject(object_path))
    if not texture then
        local registry = resolve(StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers"))
        if registry then
            texture = resolve(registry:GetAsset({
                PackageName=parameter_name(package_name), AssetName=parameter_name(short_name)
            }))
        end
    end
    local name = identity(texture)
    if not name or name:sub(-#object_path) ~= object_path or not texture.VirtualTextureStreaming then
        checkpoint("variant-unavailable", object_path)
        return nil
    end
    checkpoint("variant-loaded", name)
    return texture
end

local function parameter_info(i)
    return {Name=parameter_name(CHANNELS[i][1]),Association=0,Index=0}
end

local function try_texture(state, selected)
    local step = "receiver"
    local function reject(reason, ...)
        if QA.enabled() then
            checkpoint("switch-rejected", selected, reason, ...)
        else
            print("[ALFA-705][LIVERY] texture switch failed at " .. reason .. "\n")
        end
        return false
    end
    local ok, result = pcall(function()
        local mesh = resolve(state.mesh)
        if not mesh then return reject("receiver-unavailable", state.mesh_name) end
        step = "current-material"
        local mid = resolve(mesh:GetMaterial(state.slot))
        local current_mid = identity(mid)
        if current_mid ~= state.mid_name then return reject("material-changed", current_mid, state.mid_name) end
        step = "untouched-textures"
        for i=2, #CHANNELS do
            local actual = identity(resolve(mid:K2_GetTextureParameterValueByInfo(parameter_info(i))))
            if actual ~= state.original_names[i] then
                return reject("original-channel-changed", CHANNELS[i][2], actual, state.original_names[i])
            end
        end
        step = "load-target"
        local info = parameter_info(1)
        local candidate = load_variant(RECIPES[selected].texture)
        if not candidate then return reject("target-not-found", RECIPES[selected].texture) end
        local desired = identity(candidate)
        step = "set-bcm"
        mid:SetTextureParameterValueByInfo(info,candidate)
        step = "read-bcm"
        local actual = identity(resolve(mid:K2_GetTextureParameterValueByInfo(info)))
        if actual ~= desired then return reject("readback-mismatch", actual, desired) end
        checkpoint("switch-readback", selected, actual)
        return true
    end)
    if not ok then return reject(step, result) end
    return result == true
end

local function find_receiver(hull)
    local class = StaticFindObject("/Script/Engine.StaticMeshComponent")
    if not identity(class) then checkpoint("component-class-unavailable"); return end
    local all = hull:K2_GetComponentsByClass(class)
    local receiver
    if QA.enabled() then checkpoint("component-count", count(all)) end
    for i=1,count(all) do
        local mesh = resolve(all[i])
        local asset = mesh and identity(resolve(mesh.StaticMesh))
        if asset and asset:lower():match("%.sm_alfa_outershellreceiver$") then
            if receiver then checkpoint("duplicate-receiver"); return end
            receiver = mesh
        end
    end
    if not receiver then checkpoint("receiver-not-found"); return end
    local slots, slot = receiver:GetMaterialSlotNames()
    if QA.enabled() then checkpoint("receiver", identity(receiver), "slots", count(slots)) end
    for i=1,count(slots) do
        local value = slots[i]
        local name = type(value)=="string" and value
            or read(function() return value:ToString() end)
            or read(function() return value:get():ToString() end)
            or read(function() return value:Get():ToString() end)
        if name and name:lower()=="m_hull_exterior" then
            if slot~=nil then checkpoint("duplicate-exterior-slot"); return end
            slot=i-1
        end
    end
    if slot==nil then checkpoint("exterior-slot-not-found"); return end
    local mid = resolve(receiver:GetMaterial(slot))
    if QA.enabled() then checkpoint("material", slot, identity(mid), "parent", mid and identity(resolve(mid.Parent))) end
    if not identity(mid) or not identity(resolve(mid.Parent)) or
        not identity(resolve(mid.Parent)):lower():match("%.mi_fabricator$") then return end
    local names = {}
    for i, channel in ipairs(CHANNELS) do
        local info = parameter_info(i)
        local texture = resolve(mid:K2_GetTextureParameterValueByInfo(info))
        local existing = identity(texture)
        if QA.enabled() then checkpoint("texture", channel[2], existing, texture and texture.VirtualTextureStreaming) end
        if not existing or not texture.VirtualTextureStreaming or
            not existing:lower():match("%."..TEXTURE_PREFIX..channel[2]:lower().."_vt$") then return end
        names[i] = existing
    end
    local teal = load_variant(RECIPES[2].texture)
    local bronze = load_variant(RECIPES[3].texture)
    if not teal or not bronze then return end
    return {mesh=receiver,mesh_name=identity(receiver),slot=slot,mid_name=identity(mid),
        original_names=names,selected=1}
end

-- This is a mod-owned cosmetic preference in the per-launch UE Saved root.
local function preference_root()
    return PreferenceTrace.root("Paint")
end

local function load_slot(path, slot)
    local file, _, errno = PreferenceTrace.open("Paint", path..slot..".pref","rb")
    if not file then return nil,errno==2 end
    local raw=file:read(80)
    if not file:close() then return nil,false end
    if not raw then return nil,true end
    local revision,selected,footer=raw:match("^ALFA705%-PAINT%-1\n([1-9][0-9]*)\n([1-3])\n([0-9:]+)\n$")
    if revision and #revision<=9 and footer==revision..":"..selected then
        return {revision=tonumber(revision),selected=tonumber(selected),slot=slot},true
    end
    return nil,true
end

local function last_saved(path)
    local a, ok_a=load_slot(path,1)
    local b, ok_b=load_slot(path,2)
    if b and (not a or b.revision>a.revision) then return b,ok_a and ok_b end
    return a,ok_a and ok_b
end

local function commit(selected)
    local path=preference_root()
    if not path then return false end
    return read(function()
        local old,readable=last_saved(path)
        if not readable then return false end
        local next_slot=old and 3-old.slot or 1
        local revision=old and old.revision+1 or 1
        if revision>999999999 then return false end
        local file=PreferenceTrace.open("Paint", path..next_slot..".pref","wb")
        if not file then return false end
        local written=file:write(string.format("ALFA705-PAINT-1\n%d\n%d\n%d:%d\n",revision,selected,revision,selected))
        local closed=file:close()
        local actual=written and closed and load_slot(path,next_slot)
        if actual and actual.revision==revision and actual.selected==selected then return true end
        -- Only the attempted alternate record is removed. The previous winning slot is intact.
        os.remove(path..next_slot..".pref")
        return false
    end)==true
end

function Livery.bind(fx,hull)
    local ok, state = pcall(find_receiver, hull)
    if not ok or not state then
        if QA.enabled() then checkpoint(ok and "bind-rejected" or "bind-exception", state)
        else print("[ALFA-705][LIVERY] exterior paint material unavailable\n") end
        return false
    end
    checkpoint("bind-accepted")
    fx.hull_livery=state
    local path=preference_root()
    local saved=path and read(function() return last_saved(path) end)
    if saved and saved.selected~=1 then
        if try_texture(state,saved.selected) then
            state.selected=saved.selected
            print("[ALFA-705][LIVERY] restored " .. RECIPES[state.selected].name)
        elseif not try_texture(state,1) then
            fx.hull_livery=nil
            print("[ALFA-705][LIVERY] Restore and BCM rollback did not read back")
            return false
        end
    end
    return true
end

function Livery.cleanup(fx)
    local state=fx.hull_livery
    if state and state.selected~=1 then try_texture(state,1) end
    fx.hull_livery=nil
end

function Livery.cycle(fx)
    local state=fx.hull_livery
    if not state then return false,"Hull colour unavailable" end
    local previous=state.selected
    local selected=previous%#RECIPES+1
    local texture_ok = try_texture(state,selected)
    local saved = texture_ok and commit(selected)
    checkpoint("cycle", selected, "texture", texture_ok, "save", saved)
    if saved then
        state.selected=selected
        print("[ALFA-705][LIVERY] exterior BCM texture and save read back: "..RECIPES[selected].name)
        return true,"Hull colour "..RECIPES[selected].name
    end
    if not try_texture(state,previous) then
        fx.hull_livery=nil
        return false,"Hull colour rollback could not be verified"
    end
    return false,"Hull colour unchanged. Material or preference could not be verified."
end

return Livery
