#!/usr/bin/env python3
"""
Builds normalized, game-ready camp prop .glb assets from raw Sketchfab CC-BY downloads
and writes assets/models/camps/ATTRIBUTION.md.

Usage:
  blender -b --python blender_scripts/build_camp_assets.py
"""

import json
import os
import bpy
from mathutils import Vector

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
RAW_ROOT = os.path.join(REPO_ROOT, "scratch", "sketchfab_camps_raw")
OUT_DIR = os.path.join(REPO_ROOT, "assets", "models", "camps")

os.makedirs(OUT_DIR, exist_ok=True)


CAMP_EXPORTS = [
    {
        "source_key": "camp_jungle_tent",
        "out_name": "camp_raider_tent.glb",
        "include_prefixes": None,  # include all meshes
        "target_height": 2.05,
        "target_xy_max": None,
        "sink_z": 0.0,
    },
    {
        "source_key": "camp_stylized_tent",
        "out_name": "camp_stylized_tent.glb",
        "include_prefixes": None,
        "target_height": 2.55,
        "target_xy_max": None,
        "sink_z": 0.0,
    },
    {
        "source_key": "camp_watchtower",
        "out_name": "camp_watchtower.glb",
        "include_prefixes": None,
        "target_height": 6.80,
        "target_xy_max": None,
        "sink_z": 0.0,
    },
    {
        "source_key": "camp_fire",
        "out_name": "camp_fire_pit.glb",
        "include_prefixes": None,
        "target_height": 1.90,
        "target_xy_max": None,
        "sink_z": 0.0,
    },
    {
        "source_key": "camp_lowpoly_kit",
        "out_name": "camp_palisade.glb",
        "include_prefixes": ["WallA_001"],
        "target_height": 2.35,
        "target_xy_max": None,
        "sink_z": 0.0,
    },
    {
        "source_key": "camp_lowpoly_kit",
        "out_name": "camp_barricade.glb",
        "include_prefixes": ["WallC_001"],
        "target_height": 1.45,
        "target_xy_max": None,
        "sink_z": 0.0,
    },
    {
        "source_key": "camp_lowpoly_kit",
        "out_name": "camp_woodpile.glb",
        "include_prefixes": ["WoodPileA_001"],
        "target_height": 0.80,
        "target_xy_max": None,
        "sink_z": 0.0,
    },
    {
        "source_key": "camp_lowpoly_kit",
        "out_name": "camp_table.glb",
        "include_prefixes": ["TableA_001"],
        "target_height": 0.85,
        "target_xy_max": None,
        "sink_z": 0.0,
    },
]


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def match_prefixes(name: str, prefixes):
    if prefixes is None:
        return True
    for p in prefixes:
        if name.startswith(p):
            return True
    return False


def compute_bounds(meshes):
    mn = Vector((1e12, 1e12, 1e12))
    mx = Vector((-1e12, -1e12, -1e12))
    for obj in meshes:
        for corner in obj.bound_box:
            wc = obj.matrix_world @ Vector(corner)
            mn.x = min(mn.x, wc.x)
            mn.y = min(mn.y, wc.y)
            mn.z = min(mn.z, wc.z)
            mx.x = max(mx.x, wc.x)
            mx.y = max(mx.y, wc.y)
            mx.z = max(mx.z, wc.z)
    return mn, mx


def sanitize_materials():
    # Ensure materials export cleanly with Principled BSDF & valid roughness bounds
    for mat in bpy.data.materials:
        if not mat or not mat.node_tree:
            continue
        for node in mat.node_tree.nodes:
            if node.type == "BSDF_PRINCIPLED":
                # Keep existing maps, clamp overly mirror-like default roughness if unmapped
                rough_inp = node.inputs.get("Roughness")
                if rough_inp and not rough_inp.is_linked and rough_inp.default_value < 0.25:
                    rough_inp.default_value = 0.72


def build_asset(spec):
    source_key = spec["source_key"]
    out_name = spec["out_name"]
    in_path = os.path.join(RAW_ROOT, source_key, "extracted", f"{source_key}.glb")
    if not os.path.exists(in_path):
        raise FileNotFoundError(f"Missing raw GLB: {in_path}")

    clear_scene()
    bpy.ops.import_scene.gltf(filepath=in_path)

    all_objs = list(bpy.data.objects)
    kept_meshes = []
    for obj in all_objs:
        if obj.type == "MESH" and match_prefixes(obj.name, spec["include_prefixes"]):
            kept_meshes.append(obj)

    if not kept_meshes:
        raise RuntimeError(f"No matching meshes found for {out_name} in {source_key}")

    # Unparent kept meshes while preserving world transform
    bpy.ops.object.select_all(action="DESELECT")
    for obj in kept_meshes:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = kept_meshes[0]
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")

    # Delete unwanted objects (empties, lights, filtered kit pieces)
    kept_set = set(kept_meshes)
    for obj in list(bpy.data.objects):
        if obj not in kept_set:
            bpy.data.objects.remove(obj, do_unlink=True)

    # Apply transforms cleanly first so bound_box is exact in world space
    bpy.context.view_layer.update()
    bpy.ops.object.select_all(action="SELECT")
    bpy.context.view_layer.objects.active = kept_meshes[0]
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    bpy.context.view_layer.update()

    mn, mx = compute_bounds(kept_meshes)
    size = mx - mn
    if size.z < 1e-6:
        raise RuntimeError(f"Degenerate bounds height on {out_name}: {size}")

    scale_factor = 1.0
    if spec["target_height"] is not None:
        scale_factor = float(spec["target_height"]) / float(size.z)
    elif spec["target_xy_max"] is not None:
        scale_factor = float(spec["target_xy_max"]) / max(float(size.x), float(size.y), 1e-6)

    cx = 0.5 * (mn.x + mx.x)
    cy = 0.5 * (mn.y + mx.y)
    min_z = mn.z

    # Center XY at origin, shift minZ -> -sink_z, apply uniform scale
    sink_z = float(spec.get("sink_z", 0.0))
    for obj in kept_meshes:
        for v in obj.data.vertices:
            v.co.x = (v.co.x - cx) * scale_factor
            v.co.y = (v.co.y - cy) * scale_factor
            v.co.z = (v.co.z - min_z) * scale_factor - sink_z
        obj.data.update()

    bpy.context.view_layer.update()
    mn2, mx2 = compute_bounds(kept_meshes)
    sz2 = mx2 - mn2

    sanitize_materials()
    for _ in range(3):
        bpy.ops.outliner.orphans_purge(do_local_ids=True, do_linked_ids=True, do_recursive=True)

    out_path = os.path.join(OUT_DIR, out_name)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_yup=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_texcoords=True,
        export_normals=True,
    )
    print(
        f"[CampBuild] Exported {out_name} <- {source_key} | "
        f"meshes={len(kept_meshes)} | size=({sz2.x:.2f}, {sz2.y:.2f}, {sz2.z:.2f})m | "
        f"minZ={mn2.z:.3f}m"
    )
    return (sz2.x, sz2.y, sz2.z)


def write_attribution(exported_sources):
    attr_path = os.path.join(OUT_DIR, "ATTRIBUTION.md")
    lines = [
        "# Camp Prop & Fortification Assets Attribution",
        "",
        "All camp assets below were sourced from Sketchfab under open-source-compatible licenses",
        "(CC-BY 4.0) and normalized (metric scale, origin-centered, Y-up GLB) via `blender_scripts/build_camp_assets.py`.",
        "",
        "| Output Asset | Source Title | Author | License | Sketchfab URL |",
        "|---|---|---|---|---|",
    ]
    for spec in CAMP_EXPORTS:
        src = spec["source_key"]
        meta_path = os.path.join(RAW_ROOT, src, "metadata.json")
        with open(meta_path, "r", encoding="utf-8") as f:
            meta = json.load(f)
        title = meta.get("name", src)
        author = meta.get("display_name") or meta.get("author") or "Unknown"
        lic = meta.get("license_label") or "CC Attribution"
        lic_url = meta.get("license_url") or "https://creativecommons.org/licenses/by/4.0/"
        url = meta.get("viewer_url") or ""
        lines.append(
            f"| `{spec['out_name']}` | {title} | {author} | [{lic}]({lic_url}) | {url} |"
        )
    lines.append("")
    with open(attr_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    print(f"[CampBuild] Wrote {attr_path}")


def main():
    used_sources = set()
    for spec in CAMP_EXPORTS:
        build_asset(spec)
        used_sources.add(spec["source_key"])
    write_attribution(used_sources)
    print("[CampBuild] Done exporting all camp assets!")


if __name__ == "__main__":
    main()
