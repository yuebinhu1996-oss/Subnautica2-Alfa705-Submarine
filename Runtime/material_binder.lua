-- ALFA-705 Native Subnautica 2 PBR Material Binder + Original Blender UV Texture Restorer (v7)
-- 1. Restores all UV0-mapped original Blender UTexture2D assets (UI screens, 44 KUKA barcode labels,
--    bilingual warning signs, keypads, gauges, torpedo wraps, stencils, nameplates) via SN2's clean
--    SlateUI shader (MI_UI_WidgetComponent_Opaque_OneSided_NoExposure).
-- 2. Excludes Blender Object-projected architectural materials (which have no scaled UV0 in FBX) from
--    SlateUI and maps them to clean, non-splotchy native Subnautica 2 PBR materials:
--      * Floors (M_SN2_FloorHex_Upward)         -> MI_Base_Floor (no stretched stripes!)
--      * Interior Ceramic Walls & Bulkheads     -> MI_Blockout_GreyLight_Matte_01b (no titanium camo!)
--      * Ceilings (M_SN2_CeilingMatte)          -> MI_Blockout_RockGrey_Matte_01a (clean matte slate!)
--      * Comp 1 AR Spherical Display & Holos    -> MI_Alterra_Emissive_Fresnel_Blue_01 / M_SonicWaves_HoloUI
--      * Exterior Titanium Hull & Metals        -> MI_Titanium_01a
--      * Comp 5 脴4.0m Reactor (ZERO BLUE GLOW)  -> MI_Blockout_PlasticBlack_Shiny_01a + warm amber only
-- 3. Classifies every remaining non-textured slot strictly by its exact Blender material name and
--    original Blender PBR values (BaseColor RGB, Metallic, Emissive), never overriding interior slots.

local MaterialBinder = {}
local ok_bm, BlenderMatMap = pcall(require, "blender_material_map")
if not ok_bm or type(BlenderMatMap) ~= "table" then
    BlenderMatMap = {}
end
local ok_ueh, UEHelpers = pcall(require, "UEHelpers")

-- Build normalized lookup (Blender '.' often becomes '_' in UE5 slot names)
local NormMatMap = {}
for k, v in pairs(BlenderMatMap) do
    NormMatMap[k] = v
    NormMatMap[string.lower(k)] = v
    local san = string.gsub(k, "[^%w_%-]", "_")
    NormMatMap[san] = v
    NormMatMap[string.lower(san)] = v
end

-- Architectural materials kept on LIT SN2 PBR (NEVER Unlit SlateUI!).
-- FIX C3: Include m_hull_interiorbulkhead & m_alfa_sn2_ceramicwhite* here so bentry.bc_tex NEVER
-- forces curved inner hull walls onto Unlit SlateUI (blinding flat white)!
local OBJECT_COORD_MATERIALS = {
    ["m_sn2_floorhex_upward"] = true,
    ["m_alfa_comp6_wetgratetitanium"] = true,
    ["m_alfa_wovenupholstery"] = true,
    ["m_alfa_powercellinsulatedcap"] = true,
    ["m_alfa_powercellpaintedshell"] = true,
    ["m_hull_interiorbulkhead"] = true,
    ["m_alfa_sn2_ceramicwhite"] = true,
    ["m_alfa_sn2_ceramicwhite.005"] = true,
    ["m_alfa_sn2_ceramicwhite_005"] = true,
}

-- Direct cooked Albedo textures for kickplates & acoustic perforated ceilings!
-- NOTE (C3 Fix): Curved inner hull walls (m_hull_interiorbulkhead / m_alfa_sn2_ceramicwhite*) MUST use
-- LIT Lumen PBR (NOT Unlit SlateUI!) so they receive real 2700K/6000K shadows & never turn blinding flat white!
local BAKED_ARCH_TEXTURES = {
    ["m_alfa_bulkhead_kickplate"]   = "bulkhead_stripe_albedo",
    ["m_alfa_acoustictitanium"]     = "ceiling_perf_albedo",
}

local TextureCache = {}
local MIDCache = {}
MaterialBinder.ar_dome_mids = {}

local function safe_name(obj)
    if not obj then return "" end
    local ok, valid = pcall(function() return obj:IsValid() end)
    if not ok or not valid then return "" end
    local ok2, n = pcall(function() return obj:GetFullName() end)
    return ok2 and tostring(n) or ""
end

local function fname_to_str(fn)
    if not fn then return "" end
    local ok_g, inner = pcall(function() return fn:get() end)
    local target = (ok_g and inner) or fn
    local ok, s = pcall(function() return target:ToString() end)
    if ok and s then return tostring(s) end
    return tostring(target)
end

local function make_fname(s)
    if ok_ueh and UEHelpers and type(UEHelpers.FindOrAddFName) == "function" then
        local ok, fn = pcall(function() return UEHelpers.FindOrAddFName(s) end)
        if ok and fn then return fn end
    end
    return FName(s)
end

local function load_cooked_texture(tex_name)
    if not tex_name or tex_name == "" then return nil end
    local cached = TextureCache[tex_name]
    if cached == false then return nil end
    if cached ~= nil then
        -- Guard against UE5 GC invalidating cached UTexture2D across level transitions (L_ClientLobby -> L_Main)!
        local ok_v, valid = pcall(function() return cached:IsValid() end)
        if ok_v and valid then
            return cached
        end
        TextureCache[tex_name] = nil
    end

    local pkg = "/Game/Mods/AlfaSubMod/Textures/" .. tex_name
    local full = pkg .. "." .. tex_name
    local tex = StaticFindObject(full)
    if not tex or not tex:IsValid() then
        local ok_ar, loaded = pcall(function()
            local arh = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
            if arh and arh:IsValid() then
                return arh:GetAsset({
                    ["PackageName"] = make_fname(pkg),
                    ["AssetName"]   = make_fname(tex_name),
                })
            end
            return nil
        end)
        if ok_ar and loaded and loaded:IsValid() then
            tex = loaded
        else
            tex = nil
        end
    end

    TextureCache[tex_name] = tex or false
    return tex
end

local function find_best_material(candidates, patterns, exclude_patterns)
    for _, pat in ipairs(patterns) do
        local lp = string.lower(pat)
        for _, item in ipairs(candidates) do
            if string.find(item.lower, lp, 1, true) then
                local bad = false
                if exclude_patterns then
                    for _, ex in ipairs(exclude_patterns) do
                        if string.find(item.lower, ex, 1, true) then
                            bad = true
                            break
                        end
                    end
                end
                if not bad then
                    return item.obj, item.name
                end
            end
        end
    end
    return nil, nil
end

local function find_exact_mat(paths)
    for _, p in ipairs(paths) do
        local obj = StaticFindObject(p)
        if obj and obj:IsValid() then
            return obj
        end
    end
    return nil
end

function MaterialBinder.discover_sn2_palette()
    -- FAST O(1) Direct StaticFindObject lookups (ZERO 50,000-object FindAllOf stall in L_Main!)
    local palette = {
        interior_white = find_exact_mat({
            "/Game/Materials/Environment/Blockout/MI_Blockout_GreyLight_Matte_01b.MI_Blockout_GreyLight_Matte_01b",
            "/Game/Art/Environment/Set/Alterra/Materials/MI_Alterra_Trimsheet_01.MI_Alterra_Trimsheet_01",
        }),
        floor_hex = find_exact_mat({
            "/Game/Art/Bases/Materials/MI_Base_Floor.MI_Base_Floor",
            "/Game/Materials/Environment/Blockout/MI_Blockout_RockGrey_Matte_01a.MI_Blockout_RockGrey_Matte_01a",
        }),
        ceiling_matte = find_exact_mat({
            "/Game/Materials/Environment/Blockout/MI_Blockout_RockGrey_Matte_01a.MI_Blockout_RockGrey_Matte_01a",
            "/Game/Materials/Environment/Blockout/MI_Blockout_PlasticBlack_Shiny_01a.MI_Blockout_PlasticBlack_Shiny_01a",
        }),
        hull_dark = find_exact_mat({
            "/Game/Art/Materials/Metals/MI_Titanium_01a.MI_Titanium_01a",
            "/Game/Materials/Environment/Blockout/MI_Blockout_RockGrey_Matte_01a.MI_Blockout_RockGrey_Matte_01a",
        }),
        reactor_dark = find_exact_mat({
            "/Game/Materials/Environment/Blockout/MI_Blockout_PlasticBlack_Shiny_01a.MI_Blockout_PlasticBlack_Shiny_01a",
            "/Game/Materials/Environment/Blockout/MI_Blockout_RockGrey_Matte_01a.MI_Blockout_RockGrey_Matte_01a",
        }),
        orange_kuka = find_exact_mat({
            "/Game/Materials/Environment/Blockout/MI_Blockout_PlasticYellow_Shiny_01a.MI_Blockout_PlasticYellow_Shiny_01a",
        }),
        glass = find_exact_mat({
            "/Game/Art/Bases/Materials/MI_BaseBuilding_Glass.MI_BaseBuilding_Glass",
            "/Game/Art/Vehicles/Tadpole/Materials/MI_Glass_Tadpole_Interior.MI_Glass_Tadpole_Interior",
        }),
        ar_dome = find_exact_mat({
            "/Game/Art/Environment/Set/Alterra/Materials/MI_Alterra_Emissive_Fresnel_Blue_01.MI_Alterra_Emissive_Fresnel_Blue_01",
        }),
        holo_cyan = find_exact_mat({
            "/Game/UI/Materials_test/Glitch/M_SonicWaves_HoloUI.M_SonicWaves_HoloUI",
            "/Game/Art/Environment/Set/Alterra/Materials/MI_Alterra_Emissive_Fresnel_Blue_01.MI_Alterra_Emissive_Fresnel_Blue_01",
        }),
        emissive_white = find_exact_mat({
            "/Game/Art/Bases/Materials/MI_BaseBuilding_PoweredEmissive_OverheadLights.MI_BaseBuilding_PoweredEmissive_OverheadLights",
            "/Game/Materials/Environment/Blockout/MI_Blockout_BaseLightingStrip_02.MI_Blockout_BaseLightingStrip_02",
        }),
        emissive_amber = find_exact_mat({
            "/Game/Materials/Environment/Blockout/MI_Blockout_Emissive_Yellow_01a.MI_Blockout_Emissive_Yellow_01a",
        }),
        emissive_cyan = find_exact_mat({
            "/Game/Art/Environment/Set/Alterra/Materials/MI_Alterra_Emissive_Blue_01.MI_Alterra_Emissive_Blue_01",
        }),
        emissive_red = find_exact_mat({
            "/Game/Art/Environment/Set/Alterra/Materials/MI_Alterra_Emissive_Red_01.MI_Alterra_Emissive_Red_01",
            "/Game/Materials/Environment/Blockout/MI_Blockout_Emissive_Red_01a.MI_Blockout_Emissive_Red_01a",
        }),
        emissive_green = find_exact_mat({
            "/Game/Materials/Environment/Blockout/MI_Blockout_Emissive_Green_01a.MI_Blockout_Emissive_Green_01a",
        }),
        slate_mi = find_exact_mat({
            "/Game/UI/Materials/MI_UI_WidgetComponent_Opaque_OneSided_NoExposure.MI_UI_WidgetComponent_Opaque_OneSided_NoExposure",
            "/Engine/EngineMaterials/Widget3DPassThrough_Opaque.Widget3DPassThrough_Opaque",
        }),
    }

    -- Only if key materials weren't found via O(1) paths, do a bounded scan
    if not palette.interior_white or not palette.floor_hex or not palette.slate_mi then
        local candidates = {}
        local function collect(class_name)
            local ok, list = pcall(function() return FindAllOf(class_name) end)
            if not ok or not list then return end
            local limit = math.min(#list, 4000)
            for i = 1, limit do
                local obj = list[i]
                local name = safe_name(obj)
                if name ~= "" and string.find(name, "/Game/", 1, true) and not string.find(name, "AlfaSubMod", 1, true) then
                    table.insert(candidates, { obj = obj, name = name, lower = string.lower(name) })
                end
            end
        end
        collect("MaterialInstanceConstant")
        local solid_ex = { "emissive", "decal", "vfx", "/ui/", "lensflare", "splash", "fabricationfx", "masked", "water", "ocean", "grunge" }
        palette.interior_white = palette.interior_white or find_best_material(candidates, { "mi_blockout_greylight_matte_01b", "mi_axum_plastic_01a" }, solid_ex)
        palette.floor_hex = palette.floor_hex or find_best_material(candidates, { "mi_base_floor", "mi_blockout_rockgrey_matte_01a" }, solid_ex)
        palette.ceiling_matte = palette.ceiling_matte or find_best_material(candidates, { "mi_blockout_rockgrey_matte_01a" }, solid_ex)
        palette.hull_dark = palette.hull_dark or find_best_material(candidates, { "mi_titanium_01a", "titanium" }, solid_ex)
        palette.reactor_dark = palette.reactor_dark or find_best_material(candidates, { "mi_blockout_plasticblack_shiny_01a" }, solid_ex)
        palette.orange_kuka = palette.orange_kuka or find_best_material(candidates, { "mi_blockout_plasticyellow_shiny_01a" }, { "decal", "vfx", "/ui/" })
        palette.glass = palette.glass or find_best_material(candidates, { "mi_basebuilding_glass", "mi_glass_tadpole_interior" }, { "decal", "impact" })
        palette.ar_dome = palette.ar_dome or find_best_material(candidates, { "mi_alterra_emissive_fresnel_blue_01" })
        palette.holo_cyan = palette.holo_cyan or find_best_material(candidates, { "m_sonicwaves_holoui", "mi_alterra_emissive_fresnel_blue_01" })
        palette.emissive_white = palette.emissive_white or find_best_material(candidates, { "mi_basebuilding_poweredemissive_overheadlights" })
        palette.emissive_amber = palette.emissive_amber or find_best_material(candidates, { "mi_blockout_emissive_yellow_01a" })
        palette.emissive_cyan = palette.emissive_cyan or find_best_material(candidates, { "mi_alterra_emissive_blue_01" })
        palette.emissive_red = palette.emissive_red or find_best_material(candidates, { "mi_alterra_emissive_red_01" })
        palette.emissive_green = palette.emissive_green or find_best_material(candidates, { "mi_blockout_emissive_green_01a" })
        palette.slate_mi = palette.slate_mi or find_best_material(candidates, { "mi_ui_widgetcomponent_opaque_onesided_noexposure", "mi_ui_widgetcomponent_opaque" })
    end

    local fallback = palette.interior_white or palette.hull_dark or StaticFindObject("/Engine/EngineMaterials/WorldGridMaterial.WorldGridMaterial")
    for _, k in ipairs({
        "interior_white", "floor_hex", "ceiling_matte", "hull_dark", "reactor_dark", "orange_kuka",
        "glass", "ar_dome", "holo_cyan", "emissive_white", "emissive_amber", "emissive_cyan", "emissive_red", "emissive_green"
    }) do
        if not palette[k] then palette[k] = fallback end
    end

    print(string.format("[ALFA-705] MaterialBinder v8 (L_Main Fast O(1)) ready! White=%s | Floor=%s | Slate=%s",
        safe_name(palette.interior_white), safe_name(palette.floor_hex), safe_name(palette.slate_mi)))
    return palette
end

local function lookup_blender_mat(slot_name)
    if not slot_name or slot_name == "" then return nil end
    local e = NormMatMap[slot_name] or NormMatMap[string.lower(slot_name)]
    if e then return e end
    local san = string.lower(string.gsub(slot_name, "[^%w_%-]", "_"))
    return NormMatMap[san]
end

local function get_or_build_uv_mid(comp, slot_idx, slot_name, bentry, palette, is_comp5, has_battery_atlas)
    local sl = string.lower(slot_name)
    -- This atlas uses UV1 plus clipping and a per-side tile transform.
    -- SlateUI samples the entire atlas on UV0. Use lit paint and a leaf-local
    -- marking on the split doors only; the warning chevrons are geometry.
    if sl=="m_alfa_comp6_door_port" or sl=="m_alfa_comp6_door_starboard" then
        local asset=safe_name(comp.StaticMesh):lower():match("%.([^%.]+)$")
        if (asset=="comp6_drydock_wetwell_port_leaf" and sl=="m_alfa_comp6_door_port")
            or (asset=="comp6_drydock_wetwell_starboard_leaf" and sl=="m_alfa_comp6_door_starboard") then
            return nil
        end
    end
    -- Skip Object/Box-projected architectural materials & curved inner hull walls (MUST use LIT Lumen PBR!)
    if not has_battery_atlas and (OBJECT_COORD_MATERIALS[sl]
        or string.find(sl, "interiorbulkhead", 1, true)
        or string.find(sl, "ceramicwhite", 1, true)
        or string.find(sl, "ceramicpanel", 1, true))
    then
        return nil
    end

    local cache_key = slot_name .. (is_comp5 and "|C5" or "")
    local cached = MIDCache[cache_key]
    if cached and cached:IsValid() then
        return cached
    end

    local main_tex_name = BAKED_ARCH_TEXTURES[sl] or (bentry and (bentry.bc_tex or bentry.em_tex)) or nil
    -- Dedicated panoramic 270-deg AR dome (will be upgraded to LIVE SceneCapture2D RenderTarget by ARLiveCapture!)
    local is_ar_dome = string.find(sl, "ar_dome", 1, true) ~= nil
    if is_ar_dome then
        main_tex_name = "T_Alfa_Comp1_AR_Panoramic"
    end
    if not main_tex_name or not palette.slate_mi then
        return nil
    end

    local t = load_cooked_texture(main_tex_name)
    if not t then return nil end

    local ok_m, mid = pcall(function()
        return comp:CreateDynamicMaterialInstance(slot_idx, palette.slate_mi, make_fname("None"))
    end)
    if not ok_m or not mid or not mid:IsValid() then
        return nil
    end

    local ok_s = pcall(function() mid:SetTextureParameterValue(FName("SlateUI"), t) end)
    if ok_s then
        MIDCache[cache_key] = mid
        if is_ar_dome then
            table.insert(MaterialBinder.ar_dome_mids, mid)
        end
        return mid
    end
    return nil
end

-- The stock opaque Blockout parent exposes tint and roughness to live instances.
-- Limit this path to audited finishes whose source values are in the Blender map.
local FINISH_RESTORE = {
    comp3_ai_serverrack = {
        m_alfa_ai_beadblasttitanium = true,
        m_alfa_ai_beadblasttungsten = true,
        m_alfa_ai_beadblastalum = true,
        m_alfa_ai_goldcontacts = true,
    },
    sk_alfa_cargolocker_unit = {
        m_comp4_beadblasttitanium = true,
        m_comp4_locker_satinalloy = true,
        m_comp4_locker_safetyamber = true,
        m_comp4_marinepolymercharcoal = true,
        m_comp4_marinepolymerslate = true,
        m_comp4_powdercoattitanium = true,
        m_comp4_satinalloy = true,
        m_comp4_vulcanizedepdm = true,
    },
    sk_alfa_commandchair = {
        m_alfa_anodizedalum_001 = true,
        m_alfa_brushedtungsten_001 = true,
        m_alfa_darktitanium_001 = true,
        m_alfa_mattepolymer = true,
        m_alfa_safetyamber_001 = true,
        m_alfa_satinslate_001 = true,
    },
    sm_alfa_helm_console = {
        m_alfa_anodizedalum_001 = true,
        m_alfa_brushedtungsten_001 = true,
        m_alfa_darktitanium_001 = true,
        m_alfa_oxidered = true,
        m_alfa_safetyamber_001 = true,
    },
    sm_alfa_reactor_spherecore = {
        m_alfa_comp5_beadblastedtitanium = true,
        m_alfa_comp5_darkbeadblastedtitanium = true,
        m_alfa_comp5_recesspolymer = true,
        m_alfa_comp5_satinsafetyamber = true,
        m_alfa_comp5_slateceramicpolymer = true,
        m_alfa_comp5_thermalceramicpolymer = true,
        m_alfa_comp5_uniformsatinalloy = true,
        m_alfa_comp5_vulcanizedepdm = true,
    },
    sm_alfa_reactor_frustummount = {
        m_alfa_comp5_beadblastedtitanium = true,
        m_alfa_comp5_darkbeadblastedtitanium = true,
        m_alfa_comp5_recesspolymer = true,
        m_alfa_comp5_satinsafetyamber = true,
        m_alfa_comp5_uniformsatinalloy = true,
        m_alfa_comp5_vulcanizedepdm = true,
    },
    sm_alfa_reactor_aftconsole = {
        m_alfa_comp5_beadblastedtitanium = true,
        m_alfa_comp5_darkbeadblastedtitanium = true,
        m_alfa_comp5_legendplaque = true,
        m_alfa_comp5_powdercoatedtitanium = true,
        m_alfa_comp5_recesspolymer = true,
        m_alfa_comp5_satinsafetyamber = true,
        m_alfa_comp5_slateceramicpolymer = true,
        m_alfa_comp5_uniformsatinalloy = true,
        m_alfa_comp5_vulcanizedepdm = true,
        m_alfa_comp5_warmwhiteink = true,
    },
    comp6_dock_clamparms = {
        m_alfa_hydraulichose_braided = true,
        m_alfa_mattepolymer_005 = true,
        m_alfa_sn2_marineceramicpolymer_001 = true,
        m_alfa_sn2_powdertitanium_001 = true,
        m_alfa_sn2_satinsafetyamber_001 = true,
        m_alfa_sn2_satintungsten_001 = true,
        m_alfa_sn2_slatepolymer_001 = true,
        m_alfa_sn2_vulcanizedepdm_001 = true,
    },
    comp6_drydock_walkway = {
        m_alfa_deck_antislip_003 = true,
        m_alfa_sn2_beadblastalloy = true,
        m_alfa_sn2_powdertitanium = true,
        m_alfa_sn2_satinsafetyamber = true,
        m_alfa_sn2_satintungsten = true,
        m_alfa_sn2_slatepolymer = true,
    },
    comp6_drydock_pumpgrates = {
        m_alfa_comp6_wetgratetitanium = true,
        m_alfa_deck_antislip_damp = true,
        m_alfa_sn2_beadblastalloy = true,
        m_alfa_sn2_powdertitanium = true,
        m_alfa_sn2_satinsafetyamber = true,
        m_alfa_sn2_satintungsten = true,
    },
    comp6_drydock_wetwell = {
        m_alfa_deck_antislip_damp = true,
        m_alfa_sn2_powdertitanium = true,
        m_alfa_sn2_satintungsten = true,
        m_alfa_sn2_vulcanizedepdm = true,
    },
    comp6_drydock_wetwell_port_leaf = {
        m_alfa_comp6_door_port = true,
        m_alfa_comp6_proposalb_anechoicelastomer = true,
        m_alfa_sn2_powdertitanium = true,
        m_alfa_sn2_satinsafetyamber = true,
        m_alfa_sn2_satintungsten = true,
        m_alfa_sn2_vulcanizedepdm = true,
    },
    comp6_drydock_wetwell_starboard_leaf = {
        m_alfa_comp6_door_starboard = true,
        m_alfa_comp6_proposalb_anechoicelastomer = true,
        m_alfa_sn2_powdertitanium = true,
        m_alfa_sn2_satinsafetyamber = true,
        m_alfa_sn2_satintungsten = true,
    },
    -- Virtual hull textures win first. Use the source finish only when absent.
    sm_alfa_outershellreceiver = {m_hull_exterior=true},
    sm_alfa_helm_liftmovingdeck = {
        m_alfa_deck_antislip = true,
    },
    sk_alfa_helm_liftplatform = {
        m_alfa_deck_antislip = true,
    },
    sm_alfa_torpedo_walkway = {
        m_alfa_deck_antislip_002 = true,
    },
    sm_alfa_heavytorpedo = {
        m_alfa_warhead_ap = true,
        m_alfa_warhead_chem = true,
        m_alfa_warhead_concuss = true,
        m_alfa_warhead_vortex = true,
    },
    sk_alfa_torpedo_breech = {
        m_alfa_warhead_ap = true,
    },
    sm_alfa_firesuppress_unit = {
        m_alfa_oxidered_001 = true,
    },
    sm_alfa_emergency_fireextinguisher = {
        m_alfa_p1_marineoxidecrimson = true,
    },
    comp6_drydock_buildconsole = {
        m_alfa_sn2_powdertitanium = true,
        m_alfa_sn2_marineceramicpolymer = true,
        m_alfa_sn2_slatepolymer = true,
        m_alfa_sn2_vulcanizedepdm = true,
        m_alfa_sn2_beadblastalloy = true,
        m_alfa_sn2_satintungsten = true,
        m_alfa_sn2_satinsafetyamber = true,
        m_alfa_console_display = true,
    },
    sk_alfa_kuka_arm6axis = {
        m_comp4_cattech = true,
        m_comp4_litamber = true,
        m_comp4_kuka_machinedcaps = true,
        m_comp4_beadblasttitanium = true,
        m_comp4_satinalloy = true,
        m_comp4_kuka_castorange = true,
        m_comp4_kuka_stencilledorange = true,
        m_comp4_kuka_sealcontactwear = true,
        m_comp4_marinepolymerslate = true,
        m_comp4_marinepolymercharcoal = true,
        m_comp4_safetyamber = true,
        m_comp4_powdercoattitanium = true,
        m_comp4_vulcanizedepdm = true,
        m_comp4_sn2_ceramicpolymer = true,
    },
    sm_alfa_logistics_gantry = {
        m_comp4_safetyamber = true,
        m_comp4_powdercoattitanium = true,
        m_comp4_vulcanizedepdm = true,
    },
    sm_alfa_reactor_catwalk = {
        m_alfa_comp5_satinsafetyamber = true,
        m_alfa_comp5_beadblastedtitanium = true,
        m_alfa_comp5_darkbeadblastedtitanium = true,
        m_alfa_comp5_epdmantislip = true,
        m_alfa_comp5_powdercoatedtitanium = true,
        m_alfa_comp5_uniformsatinalloy = true,
    },
}

local function get_or_build_lit_finish(comp, slot_index, mesh_lower, slot_name, entry, palette)
    local asset = mesh_lower:match("%.([^%.]+)$")
    local slots = FINISH_RESTORE[asset]
    local name = string.lower(slot_name):gsub("%.", "_")
    if not (slots and slots[name] and entry and entry.bc and entry.rough) then return nil end

    local parent = palette.ceiling_matte
    if not safe_name(parent):lower():find("mi_blockout_rockgrey_matte_01a", 1, true) then
        return nil
    end
    local key = "lit:" .. name
    local cached = MIDCache[key]
    if cached and cached:IsValid() then return cached end
    local rgb = entry.bc
    local ok, finish = pcall(function()
        local mid = comp:CreateDynamicMaterialInstance(slot_index, parent, make_fname("None"))
        if not (mid and mid:IsValid()) then return nil end
        local tint, roughness = make_fname("BaseColor Tint"), make_fname("Roughness")
        mid:SetVectorParameterValue(tint, { R = rgb[1], G = rgb[2], B = rgb[3], A = 1.0 })
        mid:SetScalarParameterValue(roughness, entry.rough)
        local actual_rgb = mid:K2_GetVectorParameterValue(tint)
        local actual_roughness = mid:K2_GetScalarParameterValue(roughness)
        if math.abs(actual_rgb.R-rgb[1]) > .001 or math.abs(actual_rgb.G-rgb[2]) > .001
                or math.abs(actual_rgb.B-rgb[3]) > .001
                or math.abs(actual_roughness-entry.rough) > .001 then return nil end
        return mid
    end)
    if not ok or not finish then
        print("[ALFA-PBR] Tint/roughness readback failed for " .. slot_name)
        return nil
    end
    MIDCache[key] = finish
    return finish
end

local ORIGINAL_PACKED_LAYERS = {
    m_sn2_floorhex_upward = "FloorHex",
    m_alfa_acoustictitanium = "AcousticCeiling",
    m_alfa_bulkhead_kickplate = "KickPlate",
}
local PACKED_CHANNELS = {
    { parameter = "BCM BaseColor|Metallic Map", suffix = "BCM" },
    { parameter = "NRH Normal|Roughness|Height Map", suffix = "PackedNRH" },
    { parameter = "OAES Opacity|AO|Emissive|SubSurface Map", suffix = "PackedOAES" },
}

local function get_or_build_packed_layer(comp, slot_index, name, palette)
    local layer = ORIGINAL_PACKED_LAYERS[name:lower()]
    local parent = palette.floor_hex
    if not layer or not safe_name(parent):lower():find(".mi_base_floor", 1, true) then return nil end
    local key = "packed:" .. layer
    local cached = MIDCache[key]
    if cached and cached:IsValid() then return cached end

    local textures = {}
    for i, channel in ipairs(PACKED_CHANNELS) do
        textures[i] = load_cooked_texture("T_Alfa_Original_" .. layer .. "_" .. channel.suffix)
        if not textures[i] then return nil end
    end
    local ok, packed = pcall(function()
        local mid = comp:CreateDynamicMaterialInstance(slot_index, parent, make_fname("None"))
        if not (mid and mid:IsValid()) then return nil end
        for i, channel in ipairs(PACKED_CHANNELS) do
            local parameter = make_fname(channel.parameter)
            mid:SetTextureParameterValue(parameter, textures[i])
            if safe_name(mid:K2_GetTextureParameterValue(parameter)) ~= safe_name(textures[i]) then
                return nil
            end
        end
        return mid
    end)
    if not ok or not packed then
        print("[ALFA-PBR] Packed channel readback failed for " .. name)
        return nil
    end
    MIDCache[key] = packed
    return packed
end

local NATIVE_VIRTUAL_FINISHES = {
    sm_alfa_keel_batteryarray = {
        M_Alfa_PowerCellPaintedShell = { "portable", "BatteryPaint" },
        M_Alfa_PowerCellInsulatedCap = { "portable", "BatteryCap" },
    },
    sk_alfa_commandchair = { M_Alfa_WovenUpholstery = { "portable", "Seat" } },
    sm_alfa_bridge_subconsole = { M_Alfa_WovenUpholstery = { "portable", "Seat" } },
    sm_alfa_interiorreceiver = {
        M_Hull_InteriorBulkhead = { "architecture", "MainWall" },
        M_SN2_FloorHex_Upward = { "architecture", "FloorHex" },
    },
    sm_alfa_interior_ceiling_soffit = { M_Alfa_AcousticTitanium = { "architecture", "AcousticCeiling" } },
    sm_alfa_interior_wallpanel_curved = { M_Alfa_Bulkhead_KickPlate = { "architecture", "KickPlate" } },
    sm_alfa_outershellreceiver = { M_Hull_Exterior = { "exterior", "OuterAnechoic_Atlas" } },
}
local NATIVE_VIRTUAL_FAMILIES = {
    portable = {
        parent = "/Game/Art/Bases/BasePieces/InteriorBuildables/Biobed/Materials/MI_Biobed_Padding.MI_Biobed_Padding",
        prefix = "T_Alfa_Original_",
        channels = {
            { parameter = "BCM BaseColor|Metallic Map", suffix = "BCM" },
            { parameter = "NRH Normal|Roughness|Height Map", suffix = "NRH" },
        },
    },
    architecture = {
        parent = "/Game/Art/Bases/Materials/MI_Base_Floor.MI_Base_Floor",
        prefix = "T_Alfa_Original_",
        channels = PACKED_CHANNELS,
    },
    exterior = {
        parent = "/Game/Art/Bases/BasePieces/InteriorBuildables/Fabricator/Materials/MI_Fabricator.MI_Fabricator",
        prefix = "T_Alfa_",
        channels = PACKED_CHANNELS,
    },
}

local function get_or_build_native_virtual_finish(comp, slot_index, mesh_name, slot_name)
    local routes = NATIVE_VIRTUAL_FINISHES[mesh_name]
    local route = routes and routes[slot_name]
    if not route then return nil end

    local family = NATIVE_VIRTUAL_FAMILIES[route[1]]
    local parent = StaticFindObject(family.parent)
    if not (parent and parent:IsValid()) then return nil end

    local bindings = {}
    for _, channel in ipairs(family.channels) do
        local texture = load_cooked_texture(family.prefix .. route[2] .. "_" .. channel.suffix .. "_VT")
        if not (texture and texture.VirtualTextureStreaming) then return nil end
        bindings[#bindings+1] = {
            info = { Name = make_fname(channel.parameter), Association = 0, Index = 0 },
            texture = texture,
        }
    end

    local previous = comp:GetMaterial(slot_index)
    local ok, material = pcall(function()
        local mid = comp:CreateDynamicMaterialInstance(slot_index, parent, make_fname("None"))
        if not (mid and mid:IsValid()) then return nil end
        for _, binding in ipairs(bindings) do
            local active = mid:K2_GetTextureParameterValueByInfo(binding.info)
            if not (active and active:IsValid()) then return nil end
            mid:SetTextureParameterValueByInfo(binding.info, binding.texture)
            local chosen = mid:K2_GetTextureParameterValueByInfo(binding.info)
            if safe_name(chosen) ~= safe_name(binding.texture) then return nil end
        end
        return mid
    end)
    if not ok or not material then
        comp:SetMaterial(slot_index, previous)
        print("[ALFA-PBR] Native virtual finish readback failed for " .. mesh_name .. "/" .. slot_name)
        return nil
    end
    return material
end

-- The radar globe has an authored view-angle-dependent alpha. Use the native
-- glass shader with its verified opacity range, not the opaque material classifier.
local function bind_radar_globe(comp, index, palette)
    local parent = palette.glass
    if not (parent and parent:IsValid()) then
        print("[ALFA-PBR] Radar globe glass unavailable; retaining previous slot")
        return
    end

    -- The Tadpole glass is a transparent fallback, but its parameters have not
    -- been audited for this purpose. Apply only the profile to the known parent.
    if not safe_name(parent):lower():match("%.mi_basebuilding_glass$") then
        comp:SetMaterial(index, parent)
        print("[ALFA-PBR] Radar globe using native glass fallback")
        return
    end
    local ok, material = pcall(function()
        local mid = comp:CreateDynamicMaterialInstance(index, parent, make_fname("None"))
        assert(mid and mid:IsValid(), "radar glass MID unavailable")
        local function scalar(name, value)
            local key = make_fname(name)
            mid:SetScalarParameterValue(key, value)
            local actual = mid:K2_GetScalarParameterValue(key)
            assert(type(actual) == "number" and math.abs(actual - value) < .002, name)
        end
        local tint = make_fname("BaseColor")
        mid:SetVectorParameterValue(tint, {R=.20,G=.72,B=.98,A=1})
        local actual = mid:K2_GetVectorParameterValue(tint)
        assert(actual and math.abs(actual.R-.20)<.002 and math.abs(actual.G-.72)<.002
               and math.abs(actual.B-.98)<.002, "radar tint readback")
        scalar("Opacity Min", .008)
        scalar("Opacity Max", .11)
        scalar("Roughness_Min", .08)
        scalar("Roughness_Max", .13)
        scalar("IOR_Front", 1)
        scalar("IOR_Side", 1)
        return mid
    end)
    if ok and material then
        comp:SetMaterial(index, material)
        print("[ALFA-PBR] Radar globe glass profile verified")
    else
        comp:SetMaterial(index, parent)
        print("[ALFA-PBR] Radar globe profile failed; native glass fallback: " .. tostring(material))
    end
end

local function pick_pbr_mat(mesh_lower, slot_lower, bentry, palette, is_comp5)
    local asset = mesh_lower:match("%.([^%.]+)$")
    local audited = FINISH_RESTORE[asset]
    local slot_key = slot_lower:gsub("%.", "_")
    if audited and audited[slot_key] and bentry and bentry.bc and not bentry.em
        and (asset:find("sm_alfa_reactor_", 1, true) == 1 or asset:find("comp6_", 1, true) == 1) then
        local r, g, b = bentry.bc[1], bentry.bc[2], bentry.bc[3]
        local luma = 0.299 * r + 0.587 * g + 0.114 * b
        if r > .55 and g < .4 and b < .22 then return palette.orange_kuka end
        if luma < .10 then return palette.reactor_dark end
        if (bentry.met or 0) >= .55 then return palette.hull_dark end
        if luma > .48 then return palette.interior_white end
        return palette.ceiling_matte
    end
    if ((mesh_lower:match("%.sk_alfa_helm_liftplatform$") or mesh_lower:match("%.sm_alfa_helm_liftmovingdeck$")) and slot_lower == "m_alfa_deck_antislip")
        or (mesh_lower:match("%.sm_alfa_torpedo_walkway$") and slot_lower:gsub("%.", "_") == "m_alfa_deck_antislip_002") then
        return palette.ceiling_matte
    end
    -- 1. Comp 1 AR Spherical Display & Holograms (highest priority!)
    if string.find(slot_lower, "ar_dome", 1, true) then
        return palette.ar_dome
    end
    if string.find(slot_lower, "holo", 1, true) or string.find(slot_lower, "projection", 1, true) or string.find(slot_lower, "laserbeam", 1, true) then
        if is_comp5 or string.find(slot_lower, "amber", 1, true) then
            return palette.emissive_amber
        end
        return palette.holo_cyan
    end

    -- 2. Floors & Anti-Slip Decks
    if string.find(slot_lower, "floorhex", 1, true) or string.find(slot_lower, "deck_antislip", 1, true) or string.find(slot_lower, "floor", 1, true) then
        return palette.floor_hex
    end

    -- 3. Ceilings & Acoustic Overhead Panels
    if string.find(slot_lower, "ceiling", 1, true) or string.find(slot_lower, "acoustic", 1, true) then
        return palette.ceiling_matte
    end

    -- 4. Glass / Transparent Optics
    if slot_lower == "m_comp4_chutepolycarbonate"
        and mesh_lower:match("%.sk_alfa_logistics_chutein$")
        and safe_name(palette.glass):lower():match("%.mi_basebuilding_glass$") then
        return palette.glass
    end
    if string.find(slot_lower, "glass", 1, true) or string.find(slot_lower, "clear", 1, true) or string.find(slot_lower, "optic", 1, true) then
        return palette.glass
    end

    -- 5. Interior Walls / Bulkheads / Panels (LIT Lumen PBR! Comp 5 uses dark industrial slate, NOT white!)
    if string.find(slot_lower, "interiorbulkhead", 1, true)
        or string.find(slot_lower, "ceramicwhite", 1, true)
        or string.find(slot_lower, "ceramicpolymer", 1, true)
        or string.find(slot_lower, "ceramicpanels", 1, true)
        or string.find(slot_lower, "white", 1, true) then
        if is_comp5 then
            return palette.ceiling_matte
        end
        return palette.interior_white
    end

    -- 6. Comp 5 Reactor STRICT ZERO-BLUE-GLOW rule
    if is_comp5 then
        if string.find(slot_lower, "amber", 1, true) or string.find(slot_lower, "emissive", 1, true) or string.find(slot_lower, "glow", 1, true) then
            return palette.emissive_amber
        end
        if bentry and bentry.em then
            return palette.emissive_amber
        end
        return palette.reactor_dark
    end

    -- 7. Emissives classified by Blender emission color
    if bentry and bentry.em then
        local er, eg, eb = bentry.em[1], bentry.em[2], bentry.em[3]
        if er > 0.6 and eg > 0.6 and eb > 0.6 then
            return palette.emissive_white
        elseif er > eb * 1.5 and eg > eb * 1.1 then
            return palette.emissive_amber
        elseif er > eg * 1.6 and er > eb * 1.6 then
            return palette.emissive_red
        elseif eg > er * 1.5 and eg > eb * 1.5 then
            return palette.emissive_green
        else
            return palette.emissive_cyan
        end
    end
    local scoped_asset = mesh_lower:match("%.([^%.]+)$")
    local comp4_machine = scoped_asset == "sk_alfa_kuka_arm6axis" or scoped_asset == "sm_alfa_logistics_gantry"
    if not comp4_machine and (string.find(slot_lower, "amber", 1, true) or string.find(slot_lower, "safetyamber", 1, true)) then
        return palette.orange_kuka
    end
    if string.find(slot_lower, "emissive", 1, true) or string.find(slot_lower, "chamberlight", 1, true) or string.find(slot_lower, "lightstrip", 1, true) then
        return palette.emissive_white
    end

    if comp4_machine then
        if bentry and (bentry.met or 0) >= 0.55 then
            return palette.hull_dark
        end
        if slot_lower == "m_comp4_kuka_castorange" or slot_lower == "m_comp4_kuka_stencilledorange" then
            return palette.orange_kuka
        end
        if bentry and bentry.bc then
            return palette.ceiling_matte
        end
    end

    -- 8. Industrial Yellow / Orange (KUKA, cranes, clamp arms)
    if string.find(slot_lower, "yellow", 1, true) or string.find(slot_lower, "orange", 1, true) or string.find(slot_lower, "kuka", 1, true)
        or string.find(mesh_lower, "kuka", 1, true) or string.find(mesh_lower, "crane", 1, true) or string.find(mesh_lower, "clamp", 1, true) then
        return palette.orange_kuka
    end

    -- 9. Exact Blender PBR color/metallic classification for all remaining slots!
    if bentry and bentry.bc then
        local r, g, b = bentry.bc[1], bentry.bc[2], bentry.bc[3]
        local met = bentry.met or 0.0
        local luma = 0.299 * r + 0.587 * g + 0.114 * b
        if met >= 0.55 then
            if luma < 0.12 then
                return palette.reactor_dark
            end
            return palette.hull_dark
        else
            if r > 0.55 and g > 0.30 and b < 0.22 then
                return palette.orange_kuka
            elseif luma >= 0.48 then
                return palette.interior_white
            elseif luma >= 0.16 then
                return palette.ceiling_matte
            else
                return palette.reactor_dark
            end
        end
    end

    -- 10. Final keyword fallback
    if string.find(slot_lower, "hull_exterior", 1, true) or string.find(slot_lower, "titanium", 1, true) or string.find(slot_lower, "tungsten", 1, true) then
        return palette.hull_dark
    end
    if string.find(slot_lower, "rubber", 1, true) or string.find(slot_lower, "epdm", 1, true) or string.find(slot_lower, "dark", 1, true) then
        return palette.reactor_dark
    end
    return palette.interior_white
end

-- Flight meshes use the exact material slots of their stowed counterpart.
function MaterialBinder.apply_flight(c,hull,asset)
    local key=asset:gsub("_Projectile$",""):lower()
    local cls=StaticFindObject("/Script/Engine.StaticMeshComponent")
    local components=hull:K2_GetComponentsByClass(cls)
    local source={}
    local function norm(v) return fname_to_str(v):lower():gsub("%.","_") end
    for i=1,#components do
        local ok,part=pcall(function()return components[i]:get()end)
        if not ok or not part then part=components[i] end
        if part and part:IsValid() and part.StaticMesh and part.StaticMesh:IsValid()
            and safe_name(part.StaticMesh):lower():match("%.([^%.]+)$")==key then
            local slots=part:GetMaterialSlotNames()
            for j=0,part:GetNumMaterials()-1 do source[norm(slots[j+1])]=part:GetMaterial(j) end
            break
        end
    end
    local count=0
    local slots=c:GetMaterialSlotNames()
    local palette
    for j=0,c:GetNumMaterials()-1 do
        local slot=norm(slots[j+1])
        local mat=source[slot]
        if not (mat and mat:IsValid()) then
            palette=palette or MaterialBinder.discover_sn2_palette()
            mat=pick_pbr_mat(key,slot,lookup_blender_mat(fname_to_str(slots[j+1])),palette,false)
        end
        if mat and mat:IsValid() then c:SetMaterial(j,mat);count=count+1 end
    end
    return count
end

function MaterialBinder.apply_to_submarine(sub_actor, walkable_set)
    if not sub_actor or not sub_actor:IsValid() then return 0, 0 end
    MIDCache = {}
    MaterialBinder.ar_dome_mids = {}
    local palette = MaterialBinder.discover_sn2_palette()

    pcall(function() sub_actor:SetActorEnableCollision(true) end)

    local total = 0
    local coll_enabled = 0
    local coll_failed = 0
    local coll_failed = 0
    local restored_tex_slots = 0
    local restored_finish_slots = 0
    local restored_packed_slots = 0
    local restored_native_virtual_slots = 0
    local total_slots = 0

    local function process_comp(c)
        if not c then return end
        local ok_v, valid = pcall(function() return c:IsValid() end)
        if not ok_v or not valid then return end
        total = total + 1
        local mesh_name = ""
        pcall(function()
            local sm = c.StaticMesh
            if sm and sm:IsValid() then mesh_name = safe_name(sm) end
        end)
        local lower = string.lower(mesh_name)
        for key in pairs(require("layout").offsets) do
            if lower:find(key,1,true) then
                require("layout").apply_component(c,key)
                print("[ALFA-R4] moved "..key)
                break
            end
        end
        -- Affect only the submarine's render meshes.
        pcall(function() c:SetCastShadow(false) end)
        pcall(function() c:SetVisibleInRayTracing(false) end)
        local is_comp5 = string.find(lower, "reactor", 1, true) ~= nil

        pcall(function()
            c:SetVisibility(true, true)
            local slot_names = {}
            local ok_sn, sn_arr = pcall(function() return c:GetMaterialSlotNames() end)
            if ok_sn and sn_arr then
                local sn_n = (type(sn_arr.GetArrayNum) == "function") and sn_arr:GetArrayNum() or #sn_arr
                for i = 1, sn_n do
                    slot_names[i - 1] = fname_to_str(sn_arr[i])
                end
            end

            local num_mats = c:GetNumMaterials()
            for m = 0, num_mats - 1 do
                total_slots = total_slots + 1
                local sname = slot_names[m] or ""
                if lower:find("comp6_drydock_walkway",1,true) and m==0 and sname:lower():find("deck_antislip",1,true) then
                    sname="M_SN2_FloorHex_Upward"
                    print("[ALFA-R4] C6 deck uses hull FloorHex")
                end
                local bentry = lookup_blender_mat(sname)
                local mesh_asset = lower:match("%.([^%.]+)$")
                if mesh_asset == "sm_alfa_helm_console" and sname:lower() == "m_alfa_radarfresnel" then
                    bind_radar_globe(c, m, palette)
                else
                    local virtual_finish = get_or_build_native_virtual_finish(c, m, mesh_asset, sname)
                    local mid = virtual_finish or get_or_build_packed_layer(c, m, sname, palette)
                    if virtual_finish then
                        restored_native_virtual_slots = restored_native_virtual_slots + 1
                    elseif mid then
                        restored_packed_slots = restored_packed_slots + 1
                    elseif bentry then
                        local has_battery_atlas = mesh_asset=="sm_alfa_keel_batteryarray"
                            and (sname=="M_Alfa_PowerCellPaintedShell" or sname=="M_Alfa_PowerCellInsulatedCap")
                        mid = get_or_build_uv_mid(c, m, sname, bentry, palette, is_comp5, has_battery_atlas)
                        if mid then restored_tex_slots = restored_tex_slots + 1 end
                    end
                    if lower:match("%.([^%.]+)$") == "sm_alfa_lifesupport_o2"
                        and sname == "M_Alfa_O2_BioCore" and palette.emissive_amber then
                        local core = c:CreateDynamicMaterialInstance(m, palette.emissive_amber, FName("None"))
                        if core and core:IsValid() then
                            local color = { R = 0.10, G = 0.48, B = 0.56, A = 1 }
                            core:SetVectorParameterValue(FName("EmissiveColor"), color)
                            core:SetVectorParameterValue(FName("BaseColor Tint"), color)
                            core:SetScalarParameterValue(FName("EmissiveSurfaceStrength"), 1.15)
                            mid = core
                        end
                    end
                    if mid then
                        c:SetMaterial(m, mid)
                    else
                        local finish = get_or_build_lit_finish(c, m, lower, sname, bentry, palette)
                        if finish then
                            c:SetMaterial(m, finish)
                            restored_finish_slots = restored_finish_slots + 1
                        else
                            local pbr = pick_pbr_mat(lower, string.lower(sname), bentry, palette, is_comp5)
                            c:SetMaterial(m, pbr)
                        end
                    end
                end
            end
        end)

        local want_coll = false
        for _, kw in ipairs(walkable_set) do
            if string.find(lower, kw, 1, true) then
                want_coll = true
                break
            end
        end
        local cover_dog=lower:find("comp6_drydock_wetwell_dog_",1,true)
        local fold_rail=lower:find("sail_accessladder_upper",1,true) or lower:find("sail_accessladder_lower",1,true)
        local asset_name=lower:match("%.([^%.]+)$")
        local render_receiver=asset_name=="sm_alfa_outershellreceiver" or asset_name=="sm_alfa_interiorreceiver"
        if asset_name=="sm_alfa_helm_liftintermediatestage" then
            -- Retain component identity for the lift solver, not the exposed hardware.
            c:SetVisibility(false,false)
            c:SetHiddenInGame(true,false)
            c:SetCollisionEnabled(0)
            assert(not c:IsVisible() and c:GetCollisionEnabled()==0,"helm hardware removal")
            print("[ALFA-R4] lift hardware removed "..asset_name)
        elseif render_receiver then
            local configured,clear=pcall(function()
                if c:GetCollisionEnabled()~=0 then c:SetCollisionEnabled(0) end
                return c:GetCollisionEnabled()==0
            end)
            if not configured or not clear then
                coll_failed=coll_failed+1
                print("[ALFA-705][COLLISION] Render-only receiver could not be cleared: "..mesh_name)
            end
        elseif want_coll and not cover_dog and not fold_rail then
            local configured, active = pcall(function()
                c:SetCollisionObjectType(0) -- WorldStatic
                c:SetCollisionResponseToAllChannels(2) -- Block
                c:SetCollisionEnabled(3) -- QueryAndPhysics
                return c:GetCollisionObjectType() == 0 and c:GetCollisionEnabled() == 3
                    and c:GetCollisionResponseToChannel(2) == 2 -- Pawn
            end)
            if configured and active then
                coll_enabled = coll_enabled + 1
            else
                coll_failed = coll_failed + 1
                print("[ALFA-705][COLLISION] Structural collision setup failed for " .. mesh_name .. ": " .. tostring(active))
            end
        end
    end

    -- FAST O(148) component query on sub_actor ONLY (NEVER FindAllOf on 100,000+ L_Main ocean StaticMeshComponents!)
    local sm_cls = StaticFindObject("/Script/Engine.StaticMeshComponent")
    local ok_c, comps = pcall(function() return sub_actor:K2_GetComponentsByClass(sm_cls) end)
    if ok_c and comps then
        local n = (type(comps.GetArrayNum) == "function") and comps:GetArrayNum() or #comps
        for i = 1, n do
            local raw = comps[i]
            if raw then
                local ok_g, inner = pcall(function() return raw:get() end)
                process_comp((ok_g and inner) or raw)
            end
        end
    end

    local tex_loaded = 0
    for _, v in pairs(TextureCache) do
        if v then tex_loaded = tex_loaded + 1 end
    end
    print(string.format("[ALFA-705] MaterialBinder v7: %d components (%d configured colliders, %d failures), %d/%d UV0 slots restored with original textures (%d unique), rest classified by exact Blender PBR!",
        total, coll_enabled, coll_failed, restored_tex_slots, total_slots, tex_loaded))
    print(string.format("[ALFA-PBR] Restored lit Blender tint and roughness in %d slots, packed PBR in %d slots",
        restored_finish_slots, restored_packed_slots))
    print(string.format("[ALFA-PBR] Bound %d original native virtual texture slots", restored_native_virtual_slots))
    return total, coll_enabled
end

return MaterialBinder





