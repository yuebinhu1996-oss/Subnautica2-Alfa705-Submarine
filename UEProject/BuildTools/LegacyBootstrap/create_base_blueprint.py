"""Historical authoring bootstrap for a NEW empty UE project. This is not the
final R6 editor project or the validated full Cook path. Supply the explicitly
opened original ALFA Blender source and ALFA_EXPORT_ROOT directory."""

import json
import os
import unreal

EXPORT_ROOT = os.environ["ALFA_EXPORT_ROOT"]
MANIFEST_PATH = os.path.join(EXPORT_ROOT, "Manifest", "alfa_sn2_ue5_manifest.json")
GAME_ROOT = "/Game/Mods/AlfaSubMod"

# Structural meshes that need walkable complex-as-simple collision for interior traversal
WALKABLE_COLLISION_ASSETS = {
    "Alfa_BaseHull",
    "SM_Alfa_Torpedo_Walkway",
    "SM_Alfa_Reactor_Catwalk",
    "Comp6_DryDock_Walkway",
    "Comp6_DryDock_WetWell",
    "SM_Alfa_WallLadder",
    "SM_Alfa_WallLadder_Comp3",
    "SM_Alfa_WallLadder_04",
    "SK_Alfa_Helm_LiftPlatform",
    "SK_Alfa_CommandChair",
    "SM_Alfa_Diag_HoloTable",
    "SK_Alfa_Revolver_Rack",
    "Comp3_AI_ServerRack",
    "SM_Alfa_Helm_Console",
    "SM_Alfa_Bridge_SubConsole",
    "SM_Alfa_LargeScanner_Table",
    "SM_Alfa_Reactor_AftConsole",
    "SK_Alfa_CargoLocker_Unit",
    "Comp6_DryDock_BuildConsole",
    "Comp6_DryDock_ModuleRack",
    "SM_Alfa_ExtCam_Terminal",
    "SM_Alfa_Ammo_Terminal",
    "SM_Alfa_Paint_Terminal",
    "SK_Alfa_Upgrade_Console8",
    "SK_Alfa_Custom_Fabricator",
}


def build_fbx_import_options():
    opts = unreal.FbxImportUI()
    opts.import_mesh = True
    opts.import_textures = False
    opts.import_materials = True
    opts.import_as_skeletal = False
    opts.automated_import_should_detect_type = False
    opts.mesh_type_to_import = unreal.FBXImportType.FBXIT_STATIC_MESH

    sm = opts.static_mesh_import_data
    sm.combine_meshes = True
    sm.generate_lightmap_u_vs = False  # Faster import & Lumen doesn't require baked lightmaps
    sm.auto_generate_collision = False
    sm.convert_scene = True
    sm.convert_scene_unit = True
    sm.normal_import_method = unreal.FBXNormalImportMethod.FBXNIM_IMPORT_NORMALS_AND_TANGENTS
    return opts


def import_textures(tex_entries):
    tasks = []
    dest_path = f"{GAME_ROOT}/Textures"
    for entry in tex_entries:
        src = os.path.join(EXPORT_ROOT, entry["file"].replace("/", os.sep))
        if not os.path.exists(src):
            continue
        asset_name = os.path.splitext(os.path.basename(src))[0]
        if unreal.EditorAssetLibrary.does_asset_exist(f"{dest_path}/{asset_name}"):
            continue
        t = unreal.AssetImportTask()
        t.filename = src
        t.destination_path = dest_path
        t.automated = True
        t.replace_existing = True
        t.save = False
        tasks.append(t)

    if tasks:
        unreal.AssetToolsHelpers.get_asset_tools().import_asset_tasks(tasks)

    for t in tasks:
        asset_name = os.path.splitext(os.path.basename(t.filename))[0]
        obj = unreal.EditorAssetLibrary.load_asset(f"{dest_path}/{asset_name}")
        if not isinstance(obj, unreal.Texture2D):
            continue
        lower = asset_name.lower()
        if any(k in lower for k in ("_n", "normal", "bump")):
            obj.compression_settings = unreal.TextureCompressionSettings.TC_NORMALMAP
            obj.srgb = False
        elif any(k in lower for k in ("_orm", "rough", "metal", "ao", "height", "mask", "amoh")):
            obj.compression_settings = unreal.TextureCompressionSettings.TC_MASKS
            obj.srgb = False
        else:
            obj.srgb = True
        unreal.EditorAssetLibrary.save_loaded_asset(obj)

    unreal.log(f"[ALFA705] Textures ready ({len(tasks)} newly imported) in {dest_path}")


def needs_collision(asset_name):
    return (
        asset_name in WALKABLE_COLLISION_ASSETS
        or asset_name.startswith("SK_Alfa_Watertight_Door_")
        or asset_name.startswith("SK_Alfa_Bow_AirlockOuterHatch_")
    )


def configure_mesh_collision(asset_path, asset_name):
    sm = unreal.EditorAssetLibrary.load_asset(asset_path)
    if not isinstance(sm, unreal.StaticMesh):
        return
    if needs_collision(asset_name):
        body = sm.get_editor_property("body_setup")
        if body:
            body.set_editor_property(
                "collision_trace_flag",
                unreal.CollisionTraceFlag.CTF_USE_COMPLEX_AS_SIMPLE,
            )
        unreal.EditorAssetLibrary.save_loaded_asset(sm)


def import_meshes(entries, is_proto=False):
    opts = build_fbx_import_options()
    tasks = []
    asset_map = {}

    for entry in entries:
        src = os.path.join(EXPORT_ROOT, entry["fbx"].replace("/", os.sep))
        if not os.path.exists(src):
            continue
        if is_proto:
            dest_path = f"{GAME_ROOT}/Meshes/Instanced_Prototypes"
            key = entry["prototype"]
        else:
            dest_path = f"{GAME_ROOT}/Meshes/{entry['category']}"
            key = entry["asset_name"]

        full_asset = f"{dest_path}/{key}"
        asset_map[key] = full_asset
        # Force re-import meshes whose FBX was updated in Blender (set env FORCE_REIMPORT_ALL=1 or check key)
        force_all = os.environ.get("ALFA_FORCE_REIMPORT", "0") == "1"
        if (not force_all) and unreal.EditorAssetLibrary.does_asset_exist(full_asset):
            continue

        t = unreal.AssetImportTask()
        t.filename = src
        t.destination_path = dest_path
        t.destination_name = key
        t.automated = True
        t.replace_existing = True
        t.save = True
        t.options = opts
        tasks.append((t, key, full_asset))

    if tasks:
        unreal.AssetToolsHelpers.get_asset_tools().import_asset_tasks([t for t, _, _ in tasks])

    for _, key, full_asset in tasks:
        configure_mesh_collision(full_asset, key)

    unreal.log(f"[ALFA705] Meshes ready ({len(tasks)} newly imported, {len(asset_map)} total) [{'protos' if is_proto else 'modular'}]")
    return asset_map


def build_submarine_blueprint(manifest, mod_map, proto_map):
    bp_dir = f"{GAME_ROOT}/Blueprints"
    bp_name = "BP_Alfa705_Submarine"
    bp_path = f"{bp_dir}/{bp_name}"

    if unreal.EditorAssetLibrary.does_asset_exist(bp_path):
        raise RuntimeError("Historical bootstrap requires an empty Blueprint path; use a separate UE source project")

    factory = unreal.BlueprintFactory()
    factory.set_editor_property("parent_class", unreal.Actor)
    bp = unreal.AssetToolsHelpers.get_asset_tools().create_asset(bp_name, bp_dir, unreal.Blueprint, factory)
    if not bp:
        unreal.log_error("[ALFA705] Failed to create BP_Alfa705_Submarine!")
        return None

    sds = unreal.get_engine_subsystem(unreal.SubobjectDataSubsystem)
    root_handles = sds.k2_gather_subobject_data_for_blueprint(bp)
    if not root_handles:
        unreal.log_error("[ALFA705] Could not gather root subobject handle!")
        return None
    root_handle = root_handles[0]

    # Add explicit SceneComponent root so all meshes attach cleanly with movable mobility
    add_root_params = unreal.AddNewSubobjectParams(
        parent_handle=root_handle,
        new_class=unreal.SceneComponent,
        blueprint_context=bp,
    )
    scene_root_handle, fail_reason = sds.add_new_subobject(add_root_params)
    if not scene_root_handle:
        unreal.log_warning(f"[ALFA705] SceneComponent add fallback: {fail_reason}")
        scene_root_handle = root_handle

    added_count = 0

    def attach_static_mesh(mesh_asset_path, loc_vec, rot_val, scale_vec, enable_collision):
        nonlocal added_count
        sm = unreal.EditorAssetLibrary.load_asset(mesh_asset_path)
        if not sm:
            return
        params = unreal.AddNewSubobjectParams(
            parent_handle=scene_root_handle,
            new_class=unreal.StaticMeshComponent,
            blueprint_context=bp,
        )
        sub_handle, err = sds.add_new_subobject(params)
        if not sub_handle:
            unreal.log_warning(f"[ALFA705] Failed adding component for {mesh_asset_path}: {err}")
            return
        sub_data = sds.k2_find_subobject_data_from_handle(sub_handle)
        comp = unreal.SubobjectDataBlueprintFunctionLibrary.get_object_for_blueprint(sub_data, bp)
        if comp:
            comp.set_static_mesh(sm)
            comp.set_editor_property("mobility", unreal.ComponentMobility.MOVABLE)
            comp.set_editor_property("relative_location", loc_vec)
            comp.set_editor_property("relative_rotation", rot_val)
            comp.set_editor_property("relative_scale3d", scale_vec)
            if enable_collision:
                comp.set_collision_profile_name("BlockAll")
            else:
                comp.set_collision_profile_name("NoCollision")
            added_count += 1

    # 1. Attach all 57 modular compartment meshes at (0,0,0)
    for entry in manifest.get("modular_assets", []):
        key = entry["asset_name"]
        asset_path = mod_map.get(key)
        if asset_path:
            lx, ly, lz = entry.get("ue5_location_cm", (0.0, 0.0, 0.0))
            attach_static_mesh(
                asset_path,
                unreal.Vector(lx, -ly, lz),
                unreal.Rotator(0.0, 0.0, 0.0),
                unreal.Vector(1.0, 1.0, 1.0),
                enable_collision=needs_collision(key),
            )

    # 2. Attach all 91 instanced placements at exact cm transforms
    for inst in manifest.get("instanced_placements", []):
        proto_path = proto_map.get(inst["prototype"])
        if not proto_path:
            continue
        lx, ly, lz = inst["location_cm"]
        rx, ry, rz = inst["rotation_deg"]
        sx, sy, sz = inst["scale"]
        attach_static_mesh(
            proto_path,
            unreal.Vector(lx, -ly, lz),
            unreal.Rotator(rx, -ry, -rz),
            unreal.Vector(sx, sy, sz),
            enable_collision=needs_collision(inst["prototype"]),
        )

    unreal.BlueprintEditorLibrary.compile_blueprint(bp)
    unreal.EditorAssetLibrary.save_loaded_asset(bp)
    unreal.log(f"[ALFA705] Built & compiled {bp_path} with {added_count} StaticMeshComponents!")
    return bp


def build_staging_map(bp):
    map_path = f"{GAME_ROOT}/Maps/L_Alfa705_Staging"
    level_sub = unreal.get_editor_subsystem(unreal.LevelEditorSubsystem)
    level_sub.new_level(map_path)

    if bp:
        actor_sub = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)
        actor_sub.spawn_actor_from_object(bp, unreal.Vector(0.0, 0.0, 0.0), unreal.Rotator(0.0, 0.0, 0.0))

    level_sub.save_current_level()
    unreal.log(f"[ALFA705] Saved staging map: {map_path}")


def main():
    if not os.path.exists(MANIFEST_PATH):
        unreal.log_error(f"[ALFA705] Manifest not found: {MANIFEST_PATH}")
        return
    with open(MANIFEST_PATH, "r", encoding="utf-8") as f:
        manifest = json.load(f)

    import_textures(manifest.get("textures", []))
    mod_map = import_meshes(manifest.get("modular_assets", []), is_proto=False)
    proto_map = import_meshes(manifest.get("instanced_prototypes", []), is_proto=True)
    bp = build_submarine_blueprint(manifest, mod_map, proto_map)
    build_staging_map(bp)
    unreal.log("[ALFA705] === ALL UE 5.7.4 IMPORT & BLUEPRINT ASSEMBLY COMPLETE ===")


if __name__ == "__main__":
    main()
