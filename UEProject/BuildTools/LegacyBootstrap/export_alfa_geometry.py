"""Historical authoring bootstrap for a NEW empty UE project. This is not the
final R6 editor project or the validated full Cook path. Supply the explicitly
opened original ALFA Blender source and ALFA_EXPORT_ROOT directory."""

import json
import math
import os
import re
import sys
import time
import bpy
from mathutils import Vector

EXPORT_ROOT = os.environ["ALFA_EXPORT_ROOT"]
MESH_DIR = os.path.join(EXPORT_ROOT, "Meshes")
PROTO_DIR = os.path.join(MESH_DIR, "Instanced_Prototypes")
TEX_DIR = os.path.join(EXPORT_ROOT, "Textures")
MANIFEST_DIR = os.path.join(EXPORT_ROOT, "Manifest")

INSTANCED_ROOT_COLLECTIONS = {
    "07_Cavities_Instanced",
    "11_Interior_Architecture",
    "12_GapFill_Placed",
}

SKIP_ROOT_COLLECTIONS = {
    "Studio_Rig",
}


def sanitize_name(name: str) -> str:
    return re.sub(r"[^A-Za-z0-9_\-]+", "_", name).strip("_")


def ensure_dirs():
    for d in (EXPORT_ROOT, MESH_DIR, PROTO_DIR, TEX_DIR, MANIFEST_DIR):
        os.makedirs(d, exist_ok=True)


def collect_meshes_recursive(col):
    meshes = [o for o in col.objects if o.type == "MESH" and o.data is not None]
    for ch in col.children:
        meshes.extend(collect_meshes_recursive(ch))
    return meshes


def articulated_parts(asset_name, meshes):
    """Return static frame and independently movable rigid parts in the authored rest pose."""
    bone_name = {
        "SK_Alfa_Watertight_Door": "Door_Leaf",
        "SK_Alfa_Watertight_Door_D24": "Door_Leaf",
        "SK_Alfa_Bow_AirlockOuterHatch": "Hatch_Hinge",
        "SK_Alfa_Airlock_Bow": "TopHatch",
    }.get(asset_name)
    if bone_name is None:
        yield asset_name, meshes, None
        return
    fixed = []
    moving = {}
    for mesh in meshes:
        if asset_name == "SK_Alfa_Airlock_Bow" and "Airlock_OuterBellyHatch" in mesh.name:
            # The separately hinged outer lid owns this aperture.
            continue
        rig = mesh.parent
        if rig and rig.type == "ARMATURE":
            bindings = [mesh.parent_bone] if mesh.parent_type == "BONE" else [group.name for group in mesh.vertex_groups]
            for binding in bindings:
                bone = rig.data.bones.get(binding)
                while bone and bone.name != bone_name:
                    bone = bone.parent
                if bone:
                    break
            else:
                bone = None
            if bone:
                moving.setdefault((rig, bone.name), []).append(mesh)
                continue
        fixed.append(mesh)
    if not moving:
        raise RuntimeError(f"No articulated {bone_name} found for {asset_name}")
    yield asset_name + "_Frame", fixed, None
    for (rig, bone), parts in sorted(moving.items(), key=lambda item: item[0][0].name):
        pivot = rig.matrix_world @ rig.data.bones[bone].head_local
        if asset_name == "SK_Alfa_Watertight_Door":
            prefix = f"X{round(pivot.x * 100):04d}"
        else:
            prefix = asset_name.rsplit("_", 1)[-1]
        yield f"{asset_name}_{prefix}_Leaf", parts, pivot


def recenter_on_hinge(obj, bbox, pivot):
    if pivot is None:
        return [0.0, 0.0, 0.0]
    for vertex in obj.data.vertices:
        vertex.co -= pivot
    for key in ("min_m", "max_m"):
        bbox[key] = [round(value - pivot[i], 4) for i, value in enumerate(bbox[key])]
    return [round(value * 100.0, 3) for value in pivot]


def export_part(asset_name, src_meshes, pivot, folder, temp_col):
    rig_poses = {}
    if pivot is not None:
        for mesh in src_meshes:
            rig = mesh.parent
            if rig not in rig_poses:
                rig_poses[rig] = rig.data.pose_position
                rig.data.pose_position = "REST"
        bpy.context.view_layer.update()
    try:
        joined, polys, mats, bbox = make_joined_temp_mesh(src_meshes, asset_name, temp_col)
    finally:
        for rig, pose in rig_poses.items():
            rig.data.pose_position = pose
        if rig_poses:
            bpy.context.view_layer.update()
    if joined is None:
        raise RuntimeError(f"Failed to export {asset_name}")
    offset = recenter_on_hinge(joined, bbox, pivot)
    fbx_path = os.path.join(folder, f"{asset_name}.fbx")
    export_single_obj_fbx(joined, fbx_path)
    cleanup_temp_obj(joined, temp_col)
    return {
        "fbx": os.path.relpath(fbx_path, EXPORT_ROOT).replace("\\", "/"),
        "source_mesh_count": len(src_meshes),
        "polygons": polys,
        "fbx_bytes": os.path.getsize(fbx_path),
        "materials": mats,
        "bbox": bbox,
    }, offset

def export_packed_textures():
    """Extract all packed images once into Textures/ without mutating the .blend on disk."""
    exported = []
    seen_files = set()
    for img in bpy.data.images:
        if img.source not in {"FILE", "GENERATED"}:
            continue
        if img.size[0] == 0 or img.size[1] == 0:
            continue
        base = sanitize_name(os.path.splitext(os.path.basename(img.name))[0])
        if not base:
            base = f"T_Unnamed_{len(exported):03d}"
        filename = f"{base}.png"
        idx = 1
        while filename.lower() in seen_files:
            filename = f"{base}_{idx}.png"
            idx += 1
        seen_files.add(filename.lower())
        out_path = os.path.join(TEX_DIR, filename)
        try:
            img.filepath_raw = out_path
            img.file_format = "PNG"
            img.save()
            exported.append({
                "blender_name": img.name,
                "file": os.path.relpath(out_path, EXPORT_ROOT).replace("\\", "/"),
                "width": int(img.size[0]),
                "height": int(img.size[1]),
                "colorspace": img.colorspace_settings.name if hasattr(img, "colorspace_settings") else "sRGB",
            })
        except Exception as exc:
            print(f"[WARN] Failed saving texture {img.name}: {exc}")
    return exported


def make_joined_temp_mesh(src_meshes, mesh_name: str, temp_col):
    """Duplicate source meshes (evaluated with modifiers), join into 1 clean mesh object."""
    if not src_meshes:
        return None, 0, [], None

    depsgraph = bpy.context.evaluated_depsgraph_get()
    temp_objs = []
    mat_names = set()

    for src in src_meshes:
        try:
            eval_obj = src.evaluated_get(depsgraph)
            mesh_data = bpy.data.meshes.new_from_object(
                eval_obj, preserve_all_data_layers=True, depsgraph=depsgraph
            )
            if not mesh_data or len(mesh_data.polygons) == 0:
                if mesh_data:
                    bpy.data.meshes.remove(mesh_data)
                continue
            dup = bpy.data.objects.new(f"__tmp_{src.name}", mesh_data)
            dup.matrix_world = src.matrix_world.copy()
            temp_col.objects.link(dup)
            temp_objs.append(dup)
            for m in mesh_data.materials:
                if m:
                    mat_names.add(m.name)
        except Exception as exc:
            print(f"[WARN] Skipping mesh {src.name}: {exc}")

    if not temp_objs:
        return None, 0, [], None

    # Ensure object mode
    if bpy.context.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")

    bpy.ops.object.select_all(action="DESELECT")
    for o in temp_objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = temp_objs[0]

    if len(temp_objs) > 1:
        bpy.ops.object.join()

    joined = bpy.context.view_layer.objects.active
    joined.name = mesh_name
    joined.data.name = mesh_name

    # Apply world transform so geometry is baked cleanly in submarine-local meters
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Compute bounding box in meters & UE5 cm
    bbox_pts = [Vector(c) for c in joined.bound_box]
    min_v = Vector((min(p.x for p in bbox_pts), min(p.y for p in bbox_pts), min(p.z for p in bbox_pts)))
    max_v = Vector((max(p.x for p in bbox_pts), max(p.y for p in bbox_pts), max(p.z for p in bbox_pts)))
    bbox = {
        "min_m": [round(min_v.x, 4), round(min_v.y, 4), round(min_v.z, 4)],
        "max_m": [round(max_v.x, 4), round(max_v.y, 4), round(max_v.z, 4)],
        "size_cm": [
            round((max_v.x - min_v.x) * 100.0, 2),
            round((max_v.y - min_v.y) * 100.0, 2),
            round((max_v.z - min_v.z) * 100.0, 2),
        ],
    }

    poly_count = len(joined.data.polygons)
    return joined, poly_count, sorted(mat_names), bbox


ARTWORK_UV_LAYERS = {
    "Comp6_DryDock_BuildConsole": {
        "M_Alfa_Console_Display_Left": "Display UV",
        "M_Alfa_Console_Display_Right": "Display UV",
        "M_Alfa_Console_Keycaps": "Keycap UV",
    },
    "SM_Alfa_Bridge_SubConsole": {
        "M_Alfa_Bridge_WingWeapons": "Cockpit UV",
        "M_Alfa_Bridge_WingSonar": "Cockpit UV",
    },
    "SM_Alfa_Ammo_Terminal": {
        "M_Alfa_AmmoKeys": "KeyUV",
    },
    "SM_Alfa_Reactor_AftConsole": {
        "M_Alfa_Comp5_ConsoleLegends": "Legend UV",
    },
    "SM_Alfa_Reactor_SphereCore": {
        "M_Alfa_Comp5_ReactorStencil": "Stencil UV",
        "M_Alfa_Comp5_GaugeDial": "Display UV",
    },
    "SK_Alfa_KUKA_Arm6Axis": {
        "M_Comp4_KUKA_StencilledOrange": "Stencil_Developed",
    },
}


def copy_artwork_to_primary_uv(obj, artwork_layers):
    # The game samples these surfaces through UV0. Other slots keep their UVs.
    mesh = obj.data
    primary = mesh.uv_layers[0].uv
    by_slot = {
        idx: mesh.uv_layers[artwork_layers[material.name]].uv
        for idx, material in enumerate(mesh.materials)
        if material and material.name in artwork_layers
    }
    for face in mesh.polygons:
        artwork = by_slot.get(face.material_index)
        if artwork is None:
            continue
        for corner in face.loop_indices:
            primary[corner].vector = artwork[corner].vector


def export_single_obj_fbx(obj, out_path: str):
    artwork_layers = ARTWORK_UV_LAYERS.get(obj.name)
    if artwork_layers:
        copy_artwork_to_primary_uv(obj, artwork_layers)

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj

    bpy.ops.export_scene.fbx(
        filepath=out_path,
        use_selection=True,
        global_scale=1.0,
        apply_unit_scale=True,
        apply_scale_options="FBX_SCALE_NONE",
        use_space_transform=True,
        bake_space_transform=False,
        object_types={"MESH"},
        use_mesh_modifiers=False,  # already evaluated via depsgraph
        mesh_smooth_type="FACE",
        use_tspace=True,
        add_leaf_bones=False,
        bake_anim=False,
        path_mode="AUTO",
        embed_textures=False,
        axis_forward="-Y",
        axis_up="Z",
    )


def cleanup_temp_obj(obj, temp_col):
    if not obj:
        return
    mesh_data = obj.data
    if obj.name in temp_col.objects:
        temp_col.objects.unlink(obj)
    bpy.data.objects.remove(obj, do_unlink=True)
    if mesh_data and mesh_data.users == 0:
        bpy.data.meshes.remove(mesh_data)


def main():
    t0 = time.time()
    ensure_dirs()
    print(f"[UE5Export] Starting modular export to {EXPORT_ROOT}")

    # Create temporary scratch collection for joining
    temp_col = bpy.data.collections.new("__UE5_EXPORT_TEMP__")
    bpy.context.scene.collection.children.link(temp_col)

    manifest = {
        "project": "AlfaSubMod_SN2",
        "source_blend": bpy.data.filepath,
        "blender_version": bpy.app.version_string,
        "target_engine": "Unreal Engine 5.7.4 (Subnautica2 CL-141370)",
        "coordinate_contract": {
            "units": "1 m = 100 cm",
            "up_axis": "+Z",
            "sub_bow_to_stern_x_m": [0.0, 60.0],
        },
        "textures": [],
        "modular_assets": [],
        "instanced_prototypes": [],
        "instanced_placements": [],
    }

    # 1. Extract all packed PBR textures
    print("[UE5Export] Extracting packed textures...")
    manifest["textures"] = export_packed_textures()
    print(f"[UE5Export] Extracted {len(manifest['textures'])} textures.")

    # 2. Export modular compartment/asset collections (1 clean FBX per logical asset)
    scene_root = bpy.context.scene.collection
    unique_proto_cols = {}

    for top_col in scene_root.children:
        if top_col.name == temp_col.name or top_col.name in SKIP_ROOT_COLLECTIONS:
            continue

        if top_col.name in INSTANCED_ROOT_COLLECTIONS:
            # Record every collection instance placement & queue unique prototypes
            for emp in top_col.objects:
                if emp.instance_type == "COLLECTION" and emp.instance_collection is not None:
                    pcol = emp.instance_collection
                    pname = sanitize_name(pcol.name)
                    unique_proto_cols[pname] = pcol
                    loc = emp.matrix_world.to_translation()
                    rot = emp.matrix_world.to_euler("XYZ")
                    scl = emp.matrix_world.to_scale()
                    manifest["instanced_placements"].append({
                        "instance_name": emp.name,
                        "group": top_col.name,
                        "prototype": pname,
                        "location_cm": [round(loc.x * 100.0, 3), round(loc.y * 100.0, 3), round(loc.z * 100.0, 3)],
                        "rotation_deg": [round(math.degrees(rot.x), 3), round(math.degrees(rot.y), 3), round(math.degrees(rot.z), 3)],
                        "scale": [round(scl.x, 4), round(scl.y, 4), round(scl.z, 4)],
                    })
            continue

        cat_dir = os.path.join(MESH_DIR, sanitize_name(top_col.name))
        target_cols = list(top_col.children) if len(top_col.children) > 0 else [top_col]

        for asset_col in target_cols:
            asset_name = sanitize_name(asset_col.name)
            src_meshes = collect_meshes_recursive(asset_col)
            if not src_meshes:
                continue

            for part_name, part_meshes, pivot in articulated_parts(asset_name, src_meshes):
                part, offset = export_part(part_name, part_meshes, pivot, cat_dir, temp_col)
                part.update(asset_name=part_name, category=top_col.name, ue5_location_cm=offset)
                manifest["modular_assets"].append(part)
                print(f"  [MODULAR] {top_col.name}/{part_name}.fbx ({part['polygons']} polys)")

    placements_by_prototype = {}
    for placement in manifest["instanced_placements"]:
        placements_by_prototype.setdefault(placement["prototype"], []).append(placement)
    manifest["instanced_placements"] = []
    for pname, pcol in sorted(unique_proto_cols.items()):
        src_meshes = collect_meshes_recursive(pcol)
        if not src_meshes:
            continue
        for part_name, part_meshes, pivot in articulated_parts(pname, src_meshes):
            part, offset = export_part(part_name, part_meshes, pivot, PROTO_DIR, temp_col)
            part["prototype"] = part_name
            manifest["instanced_prototypes"].append(part)
            for original in placements_by_prototype[pname]:
                placement = dict(original, prototype=part_name)
                if pivot is not None:
                    instance = bpy.data.objects[original["instance_name"]]
                    world_pivot = instance.matrix_world @ (pivot - pcol.instance_offset)
                    placement["location_cm"] = [round(value * 100.0, 3) for value in world_pivot]
                    placement["instance_name"] += "_Leaf"
                manifest["instanced_placements"].append(placement)
            print(f"  [PROTO] Instanced_Prototypes/{part_name}.fbx ({part['polygons']} polys)")
    # Remove temp collection
    bpy.context.scene.collection.children.unlink(temp_col)
    bpy.data.collections.remove(temp_col)

    # Write manifest
    manifest["summary"] = {
        "modular_fbx_count": len(manifest["modular_assets"]),
        "instanced_prototype_count": len(manifest["instanced_prototypes"]),
        "instanced_placement_count": len(manifest["instanced_placements"]),
        "texture_count": len(manifest["textures"]),
        "total_modular_polygons": sum(a["polygons"] for a in manifest["modular_assets"]),
        "elapsed_sec": round(time.time() - t0, 2),
    }

    manifest_path = os.path.join(MANIFEST_DIR, "alfa_sn2_ue5_manifest.json")
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)

    print(f"[UE5Export] DONE in {manifest['summary']['elapsed_sec']}s -> {manifest_path}")
    print(f"[UE5Export] Summary: {json.dumps(manifest['summary'], ensure_ascii=False)}")


if __name__ == "__main__":
    main()
