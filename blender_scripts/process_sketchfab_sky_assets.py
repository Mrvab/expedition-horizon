#!/usr/bin/env python3
"""
process_sketchfab_sky_assets.py

Processes curated Sketchfab sky & celestial assets into game-ready .glb files
for Expedition Horizon in Godot 4.7 Forward+:
1. Clouds from Sketchfab:
   - jesus397 "Low poly clouds" (CC-BY, UID: f653f67c8ea34b7b8f3dae162b7fff0f)
   - Mahdi.G "Low-Poly Clouds pack" (CC-BY, UID: 2298341e0585451e83aa2a363f5949bf)
   Normalized so:
   - Center of bounding box is (0, 0, 0)
   - Longest horizontal axis is X (14.0m), depth is Y, vertical up is +Z (Godot +Y)
   - Flat low-poly facet shading applied
2. Celestial Moon from Sketchfab:
   - FoxVenture "Low Poly Moon" (CC-BY, UID: d671eb35d2244c8cb98d06b4948d9937)
   Normalized so:
   - All 7 crater/highland sub-meshes joined into one mesh
   - Centered at (0, 0, 0), normalized to 2.0m diameter (radius 1.0m)
   - Material Base Colors baked into vertex colors (`Col`) while keeping PBR materials
"""

import bpy
import os
import shutil
import math
from mathutils import Vector, Matrix

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
RAW_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_sky_raw")
OUT_SKY_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "sky")
OUT_MODELS_DIR = os.path.join(WORKSPACE_DIR, "assets", "models")

os.makedirs(OUT_SKY_DIR, exist_ok=True)


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    col = bpy.data.collections.new("Scene Collection")
    bpy.context.scene.collection.children.link(col)


def compute_world_bounds(obj):
    bb = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    mn = Vector((min(v.x for v in bb), min(v.y for v in bb), min(v.z for v in bb)))
    mx = Vector((max(v.x for v in bb), max(v.y for v in bb), max(v.z for v in bb)))
    return mn, mx


def process_cloud(src_glb, obj_name, out_filename, y_thickness_mult=1.0, target_width=14.0):
    reset_scene()
    bpy.ops.import_scene.gltf(filepath=os.path.join(RAW_DIR, src_glb))

    target = bpy.data.objects.get(obj_name)
    if not target:
        raise RuntimeError(f"Mesh {obj_name} not found in {src_glb}")

    for o in list(bpy.context.scene.objects):
        if o != target:
            bpy.data.objects.remove(o, do_unlink=True)

    bpy.context.view_layer.objects.active = target
    bpy.ops.object.select_all(action='DESELECT')
    target.select_set(True)
    bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    target.rotation_mode = 'XYZ'
    bpy.context.view_layer.update()

    # Auto-orient longest horizontal span along X (depth along Y, height along Z)
    mn, mx = compute_world_bounds(target)
    sz = mx - mn
    if sz.y > sz.x:
        target.rotation_euler = (0.0, 0.0, math.radians(90.0))
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=False)
        bpy.context.view_layer.update()

    # Center bounding box at origin
    mn, mx = compute_world_bounds(target)
    target.location -= (mn + mx) * 0.5
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
    bpy.context.view_layer.update()

    # Thicken depth axis (Y) for wall-diorama clouds so they read volumetrically from below
    if abs(y_thickness_mult - 1.0) > 0.01:
        target.scale.y *= y_thickness_mult
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        bpy.context.view_layer.update()

    # Ensure Z (height) is flatter than X (width)
    mn, mx = compute_world_bounds(target)
    sz = mx - mn
    if sz.z > sz.x * 0.50:
        target.scale.z *= (sz.x * 0.44) / max(0.01, sz.z)
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        bpy.context.view_layer.update()

    # Uniformly normalize horizontal span (X) to target_width
    mn, mx = compute_world_bounds(target)
    cur_x = max(0.01, mx.x - mn.x)
    s = target_width / cur_x
    target.scale *= s
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    bpy.context.view_layer.update()

    # Re-center exactly at (0, 0, 0)
    mn, mx = compute_world_bounds(target)
    target.location -= (mn + mx) * 0.5
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
    bpy.context.view_layer.update()

    bpy.ops.object.shade_flat()
    target.name = os.path.splitext(out_filename)[0]

    out_path = os.path.join(OUT_SKY_DIR, out_filename)
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format='GLB',
        use_selection=True,
        export_apply=True
    )
    mn, mx = compute_world_bounds(target)
    sz = mx - mn
    print(f"✓ Exported {out_filename}: verts={len(target.data.vertices)}, dims=({sz.x:.2f}, {sz.y:.2f}, {sz.z:.2f})")
    return out_path


def process_moon():
    reset_scene()
    bpy.ops.import_scene.gltf(filepath=os.path.join(RAW_DIR, "foxventure_moon.glb"))

    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if not meshes:
        raise RuntimeError("No meshes found in foxventure_moon.glb")

    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')
    for o in list(bpy.context.scene.objects):
        if o.type != 'MESH':
            bpy.data.objects.remove(o, do_unlink=True)

    bpy.ops.object.select_all(action='DESELECT')
    for m in meshes:
        m.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.join()

    moon = bpy.context.active_object
    moon.name = "SketchfabLowPolyMoon"
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Center at (0, 0, 0) and scale to diameter 2.0m (unit radius 1.0m)
    mn, mx = compute_world_bounds(moon)
    moon.location -= (mn + mx) * 0.5
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    mn, mx = compute_world_bounds(moon)
    max_dim = max(mx.x - mn.x, mx.y - mn.y, mx.z - mn.z)
    scale_f = 2.0 / max(0.01, max_dim)
    moon.scale *= scale_f
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

    bpy.ops.object.shade_flat()

    # Bake each material slot's Base Color into vertex color attribute `Col` for custom sky shader use
    mesh_data = moon.data
    mat_colors = []
    for mat in mesh_data.materials:
        col = (0.45, 0.50, 0.62, 1.0)
        if mat and mat.use_nodes:
            bsdf = next((n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'), None)
            if bsdf and 'Base Color' in bsdf.inputs:
                c = bsdf.inputs['Base Color'].default_value
                col = (float(c[0]), float(c[1]), float(c[2]), 1.0)
        mat_colors.append(col)

    color_attr = mesh_data.color_attributes.new(name="Col", type='BYTE_COLOR', domain='CORNER')
    for poly in mesh_data.polygons:
        c = mat_colors[poly.material_index] if poly.material_index < len(mat_colors) else (0.45, 0.50, 0.62, 1.0)
        for loop_idx in poly.loop_indices:
            color_attr.data[loop_idx].color = c

    # Assign unified vertex-colored material so Blender exports COLOR_0 cleanly into single-surface GLB
    unified_mat = bpy.data.materials.new(name="MoonCraterMat")
    unified_mat.use_nodes = True
    nt = unified_mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED')
    vcol_node = nt.nodes.new('ShaderNodeVertexColor')
    vcol_node.layer_name = "Col"
    nt.links.new(vcol_node.outputs['Color'], bsdf.inputs['Base Color'])
    bsdf.inputs['Roughness'].default_value = 0.92
    mesh_data.materials.clear()
    mesh_data.materials.append(unified_mat)

    out_path = os.path.join(OUT_SKY_DIR, "moon_lowpoly.glb")
    bpy.ops.object.select_all(action='DESELECT')
    moon.select_set(True)
    bpy.context.view_layer.objects.active = moon
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format='GLB',
        use_selection=True,
        export_apply=True
    )
    mn, mx = compute_world_bounds(moon)
    sz = mx - mn
    print(f"✓ Exported moon_lowpoly.glb: verts={len(mesh_data.vertices)}, mats={len(mesh_data.materials)}, dims=({sz.x:.2f}, {sz.y:.2f}, {sz.z:.2f})")


def main():
    print("=== Processing Sketchfab Sky & Celestial Assets ===")
    cumulus_a = process_cloud("jesus397_clouds.glb", "Object_8", "cloud_cumulus_a.glb", y_thickness_mult=1.95, target_width=14.0)
    process_cloud("jesus397_clouds.glb", "Object_6", "cloud_cumulus_b.glb", y_thickness_mult=1.95, target_width=14.0)
    process_cloud("jesus397_clouds.glb", "Object_4", "cloud_cumulus_c.glb", y_thickness_mult=1.85, target_width=14.0)
    process_cloud("mahdi_clouds_pack.glb", "Object_8", "cloud_cumulus_d.glb", y_thickness_mult=2.8, target_width=14.0)
    process_cloud("mahdi_clouds_pack.glb", "Object_16", "cloud_stratus_a.glb", y_thickness_mult=2.8, target_width=15.5)
    process_cloud("jesus397_clouds.glb", "Object_10", "cloud_stratus_b.glb", y_thickness_mult=2.1, target_width=15.0)
    process_cloud("mahdi_clouds_pack.glb", "Object_18", "cloud_storm_anvil.glb", y_thickness_mult=2.7, target_width=15.0)

    # Also upgrade legacy assets/models/cloud_cluster.glb to the Sketchfab cumulus cluster
    shutil.copy2(cumulus_a, os.path.join(OUT_MODELS_DIR, "cloud_cluster.glb"))
    print("✓ Upgraded assets/models/cloud_cluster.glb from Sketchfab cloud_cumulus_a.glb")

    process_moon()
    print("=== Sketchfab Sky Assets Processing Complete ===")


if __name__ == "__main__":
    main()
