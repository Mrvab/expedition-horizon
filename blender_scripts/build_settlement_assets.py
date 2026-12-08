#!/usr/bin/env python3
"""
build_settlement_assets.py

Headless Blender 5.2.1 LTS asset pipeline that:
1. Generates modular low-poly destructible building kit pieces in assets/models/buildings/
   with normalized structural grid metrics (BAY=4.0m, STORY_H=3.2m) and vertex COLOR_0
   channel masks (R=primary/accent, G=crevice AO, B=emissive accent) for
   assets/shaders/building_destructible.gdshader.
2. Normalizes & sanitizes downloaded Sketchfab street/village props from
   scratch/sketchfab_settlement_raw/ into assets/models/settlement_props/
   (with clean Blender procedural fallbacks if any raw prop is missing).
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Matrix

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
RAW_PROPS_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_settlement_raw")
RAW_URBAN_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_urban_raw")
RAW_DEBRIS_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_debris_raw")
OUT_BUILDINGS_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "buildings")
OUT_PROPS_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "settlement_props")
OUT_DEBRIS_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "debris_sketchfab")
ENV_MODELS_DIR = os.path.join(WORKSPACE_DIR, "assets", "models")


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    col = bpy.data.collections.new("Scene Collection")
    bpy.context.scene.collection.children.link(col)


def create_default_building_material():
    mat = bpy.data.materials.new(name="BuildingModularMat")
    mat.use_nodes = True
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (0.72, 0.70, 0.66, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.86
    bsdf.inputs["Metallic"].default_value = 0.04
    return mat


def add_colored_box(bm, color_layer, center, size, color_rgba):
    """Adds an axis-aligned box to bmesh and writes RGBA vertex color directly to its loop color layer."""
    mat = Matrix.Translation(Vector(center)) @ Matrix.Diagonal(Vector((size[0], size[1], size[2], 1.0)))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=mat)
    vert_set = set(res["verts"])
    for f in bm.faces:
        if all(v in vert_set for v in f.verts):
            for loop in f.loops:
                loop[color_layer] = color_rgba


def add_colored_matrix_box(bm, color_layer, xform_mat, color_rgba):
    """Adds a transformed box to bmesh and writes RGBA vertex color directly to its loop color layer."""
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=xform_mat)
    vert_set = set(res["verts"])
    for f in bm.faces:
        if all(v in vert_set for v in f.verts):
            for loop in f.loops:
                loop[color_layer] = color_rgba


def finalize_bmesh_object(bm, obj_name, mat, flat_shade=True):
    mesh = bpy.data.meshes.new(obj_name + "_Mesh")
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(obj_name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    mesh.materials.append(mat)

    if flat_shade:
        for p in mesh.polygons:
            p.use_smooth = False

    return obj


def export_single_obj_glb(obj, out_path):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_attributes=True,
    )
    print(f"✓ Building module: {os.path.relpath(out_path, WORKSPACE_DIR)} | tris={len(obj.data.polygons)}")


def build_column():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, 0.14), (0.56, 0.56, 0.28), (0.0, 0.80, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.60), (0.42, 0.42, 2.64), (1.0, 0.96, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.60), (0.46, 0.14, 2.52), (0.15, 0.85, 0.45, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.60), (0.14, 0.46, 2.52), (0.15, 0.85, 0.45, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 3.06), (0.56, 0.56, 0.28), (0.0, 0.86, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Col_Pillar", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "col_pillar.glb"))


def build_wall_solid():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, 0.14), (4.00, 0.28, 0.28), (0.0, 0.78, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.62), (4.00, 0.22, 2.68), (1.0, 0.96, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.05), (4.00, 0.26, 0.10), (0.1, 0.86, 0.0, 1.0))
    add_colored_box(bm, cl, (-1.35, 0.0, 1.62), (0.14, 0.26, 2.64), (0.2, 0.88, 0.0, 1.0))
    add_colored_box(bm, cl, (1.35, 0.0, 1.62), (0.14, 0.26, 2.64), (0.2, 0.88, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 3.08), (4.00, 0.28, 0.24), (0.0, 0.84, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Wall_Solid", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "wall_solid.glb"))


def build_wall_window():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, 0.14), (4.00, 0.28, 0.28), (0.0, 0.78, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 0.66), (4.00, 0.22, 0.76), (1.0, 0.95, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.07), (2.26, 0.30, 0.10), (0.0, 0.84, 0.0, 1.0))
    add_colored_box(bm, cl, (-1.525, 0.0, 1.74), (0.95, 0.22, 1.36), (1.0, 0.95, 0.0, 1.0))
    add_colored_box(bm, cl, (1.525, 0.0, 1.74), (0.95, 0.22, 1.36), (1.0, 0.95, 0.0, 1.0))
    add_colored_box(bm, cl, (-1.03, 0.0, 1.74), (0.08, 0.26, 1.34), (0.0, 0.78, 0.0, 1.0))
    add_colored_box(bm, cl, (1.03, 0.0, 1.74), (0.08, 0.26, 1.34), (0.0, 0.78, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.74), (0.07, 0.10, 1.32), (0.0, 0.72, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 2.70), (4.00, 0.22, 0.56), (1.0, 0.95, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 2.42), (2.26, 0.28, 0.10), (0.0, 0.82, 0.25, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 3.08), (4.00, 0.28, 0.24), (0.0, 0.84, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Wall_Window", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "wall_window.glb"))


def build_wall_doorway():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (-1.43, 0.0, 0.14), (1.14, 0.28, 0.28), (0.0, 0.78, 0.0, 1.0))
    add_colored_box(bm, cl, (1.43, 0.0, 0.14), (1.14, 0.28, 0.28), (0.0, 0.78, 0.0, 1.0))
    add_colored_box(bm, cl, (-1.43, 0.0, 1.365), (1.14, 0.22, 2.17), (1.0, 0.96, 0.0, 1.0))
    add_colored_box(bm, cl, (1.43, 0.0, 1.365), (1.14, 0.22, 2.17), (1.0, 0.96, 0.0, 1.0))
    add_colored_box(bm, cl, (-0.86, 0.0, 1.225), (0.10, 0.28, 2.45), (0.0, 0.76, 0.0, 1.0))
    add_colored_box(bm, cl, (0.86, 0.0, 1.225), (0.10, 0.28, 2.45), (0.0, 0.76, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 2.50), (1.92, 0.30, 0.14), (0.0, 0.80, 0.35, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 2.77), (4.00, 0.22, 0.42), (1.0, 0.95, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 3.08), (4.00, 0.28, 0.24), (0.0, 0.84, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Wall_Doorway", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "wall_doorway.glb"))


def build_floor_slab():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, -0.11), (4.00, 4.00, 0.22), (1.0, 0.94, 0.0, 1.0))
    for off_y in (-1.2, 0.0, 1.2):
        add_colored_box(bm, cl, (0.0, off_y, -0.25), (3.84, 0.20, 0.12), (0.0, 0.75, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Floor_Slab", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "floor_slab.glb"))


def build_floor_plinth():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, -0.325), (4.16, 4.16, 1.05), (0.0, 0.82, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 0.15), (4.00, 4.00, 0.12), (0.85, 0.96, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Floor_Plinth", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "floor_plinth.glb"))


def build_roof_flat():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, 0.04), (4.24, 4.24, 0.26), (1.0, 0.92, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, -2.02, 0.30), (4.24, 0.20, 0.30), (0.0, 0.84, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 2.02, 0.30), (4.24, 0.20, 0.30), (0.0, 0.84, 0.0, 1.0))
    add_colored_box(bm, cl, (-2.02, 0.0, 0.30), (0.20, 3.84, 0.30), (0.0, 0.84, 0.0, 1.0))
    add_colored_box(bm, cl, (2.02, 0.0, 0.30), (0.20, 3.84, 0.30), (0.0, 0.84, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Roof_Flat", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "roof_flat.glb"))


def build_roof_pitched():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, 0.06), (4.30, 4.30, 0.20), (0.0, 0.82, 0.0, 1.0))
    tiers = [
        (0.32, 4.10, 4.10, 0.34, (0.15, 0.92, 0.0, 1.0)),
        (0.66, 3.15, 3.15, 0.34, (0.15, 0.94, 0.0, 1.0)),
        (1.00, 2.15, 2.15, 0.34, (0.15, 0.96, 0.0, 1.0)),
        (1.30, 1.10, 1.10, 0.28, (0.0, 0.90, 0.0, 1.0)),
    ]
    for zc, wx, wy, hz, col in tiers:
        add_colored_box(bm, cl, (0.0, 0.0, zc), (wx, wy, hz), col)
    obj = finalize_bmesh_object(bm, "Roof_Pitched", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "roof_pitched.glb"))


def build_wall_storefront():
    """Ground-floor commercial facade bay with display glazing bars, apron bulkhead, and projecting awning."""
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    # Low tiled apron bulkhead (solid 0.0..0.78m) + cornice band
    add_colored_box(bm, cl, (-1.40, 0.0, 0.39), (1.20, 0.28, 0.78), (0.0, 0.80, 0.0, 1.0))
    add_colored_box(bm, cl, (1.40, 0.0, 0.39), (1.20, 0.28, 0.78), (0.0, 0.80, 0.0, 1.0))
    # Display showcase piers & framing mullions around open central 1.6m entry
    for px in (-1.92, -0.84, 0.84, 1.92):
        add_colored_box(bm, cl, (px, 0.0, 1.40), (0.16, 0.28, 2.80), (0.0, 0.78, 0.0, 1.0))
    # Upper signage fascia & window mullions
    add_colored_box(bm, cl, (0.0, 0.0, 2.82), (4.00, 0.28, 0.76), (1.0, 0.94, 0.0, 1.0))
    add_colored_box(bm, cl, (-1.38, 0.0, 2.52), (0.94, 0.14, 0.10), (0.0, 0.84, 0.25, 1.0))
    add_colored_box(bm, cl, (1.38, 0.0, 2.52), (0.94, 0.14, 0.10), (0.0, 0.84, 0.25, 1.0))
    # Projecting shop canopy awning on street side (-Y in Blender -> +Z in Godot)
    add_colored_box(bm, cl, (0.0, -0.52, 2.48), (3.92, 0.86, 0.14), (0.0, 0.86, 0.35, 1.0))
    add_colored_box(bm, cl, (0.0, -0.92, 2.38), (3.92, 0.10, 0.18), (0.15, 0.90, 0.40, 1.0))
    # Subtle window pane backing strips so bay reads glazed without blocking doorway
    add_colored_box(bm, cl, (-1.38, 0.04, 1.58), (0.92, 0.06, 1.60), (0.0, 0.65, 0.55, 1.0))
    add_colored_box(bm, cl, (1.38, 0.04, 1.58), (0.92, 0.06, 1.60), (0.0, 0.65, 0.55, 1.0))
    obj = finalize_bmesh_object(bm, "Wall_Storefront", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "wall_storefront.glb"))


def build_wall_recessed_entry():
    """Deep vestibule doorway bay with projecting portico columns & awning hood."""
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    # Recessed side masonry panels & thick portico cheek walls
    add_colored_box(bm, cl, (-1.45, 0.08, 1.28), (1.10, 0.28, 2.56), (1.0, 0.95, 0.0, 1.0))
    add_colored_box(bm, cl, (1.45, 0.08, 1.28), (1.10, 0.28, 2.56), (1.0, 0.95, 0.0, 1.0))
    # Outer portal frame pilasters flanking clear 1.68m doorway
    add_colored_box(bm, cl, (-0.90, -0.26, 1.28), (0.24, 0.68, 2.56), (0.0, 0.78, 0.0, 1.0))
    add_colored_box(bm, cl, (0.90, -0.26, 1.28), (0.24, 0.68, 2.56), (0.0, 0.78, 0.0, 1.0))
    # Transom beam + projecting entry hood
    add_colored_box(bm, cl, (0.0, -0.22, 2.56), (2.28, 0.76, 0.24), (0.0, 0.84, 0.35, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 2.94), (4.00, 0.28, 0.52), (1.0, 0.94, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Wall_Recessed_Entry", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "wall_recessed_entry.glb"))


def build_roof_parapet():
    """Stepped commercial parapet roof slab for civic halls and downtown multi-story blocks."""
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, 0.08), (4.20, 4.20, 0.28), (1.0, 0.92, 0.0, 1.0))
    for edge in (-1.94, 1.94):
        add_colored_box(bm, cl, (0.0, edge, 0.44), (4.24, 0.26, 0.56), (0.0, 0.82, 0.0, 1.0))
        add_colored_box(bm, cl, (edge, 0.0, 0.44), (0.26, 3.68, 0.56), (0.0, 0.82, 0.0, 1.0))
        add_colored_box(bm, cl, (0.0, edge, 0.76), (4.32, 0.34, 0.14), (0.0, 0.88, 0.15, 1.0))
        add_colored_box(bm, cl, (edge, 0.0, 0.76), (0.34, 3.66, 0.14), (0.0, 0.88, 0.15, 1.0))
    obj = finalize_bmesh_object(bm, "Roof_Parapet", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "roof_parapet.glb"))


def build_roof_ac_unit():
    """Destructible commercial HVAC condenser housing with slatted fan louvers."""
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, 0.10), (1.76, 1.36, 0.20), (0.0, 0.78, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 0.58), (1.60, 1.20, 0.78), (1.0, 0.92, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.02), (1.68, 1.28, 0.12), (0.0, 0.84, 0.0, 1.0))
    for gx in (-0.36, 0.36):
        add_colored_box(bm, cl, (gx, 0.0, 1.12), (0.52, 0.52, 0.10), (0.0, 0.72, 0.20, 1.0))
    obj = finalize_bmesh_object(bm, "Roof_AC_Unit", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "roof_ac_unit.glb"))


def build_roof_water_tank():
    """Slatted wooden rooftop water tank on steel trestle legs."""
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    for lx in (-0.65, 0.65):
        for ly in (-0.65, 0.65):
            add_colored_box(bm, cl, (lx, ly, 0.55), (0.16, 0.16, 1.10), (0.0, 0.76, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.12), (1.72, 1.72, 0.14), (0.0, 0.82, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.82), (1.42, 1.42, 1.26), (1.0, 0.92, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.82), (1.50, 1.50, 0.12), (0.0, 0.80, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 2.54), (1.56, 1.56, 0.20), (0.15, 0.90, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 2.74), (0.86, 0.86, 0.22), (0.15, 0.94, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Roof_Water_Tank", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "roof_water_tank.glb"))


def build_roof_comm_mast():
    """Truss rooftop radio mast with parabolic dish and glowing beacon tip."""
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, 0.12), (1.20, 1.20, 0.24), (0.0, 0.78, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.60), (0.22, 0.22, 2.80), (0.0, 0.84, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 1.95), (1.10, 0.14, 0.14), (0.0, 0.82, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.36, 1.35), (0.64, 0.26, 0.64), (1.0, 0.94, 0.0, 1.0))
    add_colored_box(bm, cl, (0.0, 0.0, 3.08), (0.28, 0.28, 0.28), (0.0, 0.92, 0.95, 1.0))
    obj = finalize_bmesh_object(bm, "Roof_Comm_Mast", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "roof_comm_mast.glb"))


def build_roof_thermal_stack():
    """Insulated twin Arctic exhaust stacks with thermal cowl."""
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    add_colored_box(bm, cl, (0.0, 0.0, 0.24), (1.70, 1.15, 0.48), (1.0, 0.92, 0.0, 1.0))
    for sx in (-0.42, 0.42):
        add_colored_box(bm, cl, (sx, 0.0, 1.10), (0.44, 0.44, 1.40), (0.0, 0.80, 0.0, 1.0))
        add_colored_box(bm, cl, (sx, 0.0, 1.84), (0.56, 0.56, 0.16), (0.0, 0.88, 0.65, 1.0))
    obj = finalize_bmesh_object(bm, "Roof_Thermal_Stack", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "roof_thermal_stack.glb"))


def build_stair_ramp():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    steps = 12
    y_start = -1.80
    y_end = 1.80
    step_run = (y_end - y_start) / steps
    step_rise = 3.20 / steps
    for i in range(steps):
        yc = y_start + (i + 0.5) * step_run
        zc = (i + 0.5) * step_rise
        add_colored_box(bm, cl, (0.0, yc, zc - step_rise * 0.15), (1.92, step_run * 1.12, step_rise * 0.85), (0.35 if i % 2 == 0 else 0.55, 0.90, 0.0, 1.0))

    slope_len = math.hypot(y_end - y_start, 3.20)
    slope_ang = math.atan2(3.20, y_end - y_start)
    for sx in (-1.00, 1.00):
        rot_m = Matrix.Translation(Vector((sx, 0.0, 1.60))) @ Matrix.Rotation(slope_ang, 4, "X") @ Matrix.Diagonal(Vector((0.12, slope_len, 0.22, 1.0)))
        add_colored_matrix_box(bm, cl, rot_m, (0.0, 0.78, 0.0, 1.0))
    obj = finalize_bmesh_object(bm, "Stair_Ramp", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "stair_ramp.glb"))


def build_rubble_mound():
    reset_scene()
    mat = create_default_building_material()
    bm = bmesh.new()
    cl = bm.loops.layers.color.new("Col")
    blocks = [
        ((0.0, 0.0, 0.16), (3.4, 3.4, 0.32), (0.0, 0.70, 0.0, 1.0), 0.0),
        ((-0.7, -0.5, 0.36), (1.5, 1.2, 0.36), (0.85, 0.78, 0.0, 1.0), 0.28),
        ((0.8, 0.4, 0.40), (1.4, 1.4, 0.42), (0.4, 0.75, 0.0, 1.0), -0.35),
        ((0.1, -0.8, 0.34), (1.7, 0.9, 0.30), (0.1, 0.72, 0.0, 1.0), 0.14),
        ((-0.5, 0.9, 0.32), (1.3, 1.1, 0.32), (0.9, 0.80, 0.0, 1.0), -0.18),
    ]
    for pos, sz, col, rz in blocks:
        m = Matrix.Translation(Vector(pos)) @ Matrix.Rotation(rz, 4, "Z") @ Matrix.Rotation(rz * 0.25, 4, "Y") @ Matrix.Diagonal(Vector((sz[0], sz[1], sz[2], 1.0)))
        add_colored_matrix_box(bm, cl, m, col)
    obj = finalize_bmesh_object(bm, "Rubble_Mound", mat)
    export_single_obj_glb(obj, os.path.join(OUT_BUILDINGS_DIR, "rubble_mound.glb"))


def sanitize_imported_prop_materials(keep_emission=False, max_tex_dim=256):
    has_alpha = False
    for img in bpy.data.images:
        if not img or img.size[0] == 0 or img.size[1] == 0:
            continue
        w, h = img.size[0], img.size[1]
        if max(w, h) > max_tex_dim:
            sc = max_tex_dim / float(max(w, h))
            nw = max(32, int(round(w * sc)))
            nh = max(32, int(round(h * sc)))
            try:
                img.scale(nw, nh)
            except Exception:
                pass
        try:
            img.pack()
        except Exception:
            pass

    for mat in bpy.data.materials:
        if not mat or not mat.use_nodes:
            continue
        nt = mat.node_tree
        bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
        if not bsdf:
            continue
        bsdf.inputs["Metallic"].default_value = min(0.18, bsdf.inputs["Metallic"].default_value)
        if not bsdf.inputs["Roughness"].is_linked:
            bsdf.inputs["Roughness"].default_value = max(0.72, bsdf.inputs["Roughness"].default_value)
        if not keep_emission and "Emission Strength" in bsdf.inputs:
            bsdf.inputs["Emission Strength"].default_value = 0.0
        # Strip heavy normal/roughness texture bloat on distant/small street props for Iris Xe bandwidth
        for sock_name in ("Normal", "Roughness", "Metallic", "Specular IOR Level"):
            if sock_name in bsdf.inputs and bsdf.inputs[sock_name].is_linked:
                for lk in list(bsdf.inputs[sock_name].links):
                    nt.links.remove(lk)
        if bsdf.inputs["Alpha"].is_linked:
            for lk in list(bsdf.inputs["Alpha"].links):
                nt.links.remove(lk)
        bsdf.inputs["Alpha"].default_value = 1.0
        mat.blend_method = "OPAQUE"
    return has_alpha


def decimate_mesh_to_budget(obj, max_tris):
    if not obj or obj.type != "MESH" or max_tris <= 0:
        return
    cur_tris = len(obj.data.polygons)
    if cur_tris <= max_tris:
        return
    ratio = max(0.08, float(max_tris) / float(cur_tris))
    mod = obj.modifiers.new("DecimateProp", "DECIMATE")
    mod.decimate_type = "COLLAPSE"
    mod.ratio = ratio
    mod.use_collapse_triangulate = True
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod.name)


def process_sketchfab_prop(raw_rel, out_name, target_h=None, target_w=None, exact_names=None, exact_prefixes=None, recluster=False, keep_emission=False, base_dir=None, max_tris=650, max_tex_dim=256, drop_flat_quads=False):
    raw_root = base_dir if base_dir is not None else RAW_PROPS_DIR
    raw_path = os.path.join(raw_root, raw_rel)
    out_path = os.path.join(OUT_PROPS_DIR, out_name)
    if not os.path.exists(raw_path):
        print(f"WARNING: missing raw prop {raw_rel}")
        return False

    reset_scene()
    bpy.ops.import_scene.gltf(filepath=raw_path)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")

    kept = []
    for o in list(bpy.data.objects):
        if o.type != "MESH":
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        if exact_names is not None and o.name not in exact_names:
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        if exact_prefixes is not None and not any(o.name.startswith(pf) for pf in exact_prefixes):
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        kept.append(o)

    if not kept:
        print(f"WARNING: no matching meshes in {raw_rel}")
        return False

    for o in kept:
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    if recluster and len(kept) > 1:
        offsets = [(0.0, 0.0), (0.78, 0.15), (-0.72, 0.35), (0.20, -0.75)]
        for i, o in enumerate(kept):
            pts = [o.matrix_world @ Vector(v.co) for v in o.data.vertices]
            mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
            mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
            ctr = (mn + mx) * 0.5
            ox, oy = offsets[i % len(offsets)]
            o.location -= Vector((ctr.x, ctr.y, mn.z))
            o.location += Vector((ox, oy, 0.0))
            bpy.ops.object.select_all(action="DESELECT")
            o.select_set(True)
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    bpy.ops.object.select_all(action="DESELECT")
    for o in kept:
        o.select_set(True)
    bpy.context.view_layer.objects.active = kept[0]
    if len(kept) > 1:
        bpy.ops.object.join()

    obj = bpy.context.active_object
    if drop_flat_quads:
        # Remove embedded ground-shadow discs/planes (e.g. z-span < 0.04m near base)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.separate(type="LOOSE")
        bpy.ops.object.mode_set(mode="OBJECT")
        parts = [p for p in bpy.data.objects if p.type == "MESH"]
        keep_parts = []
        for p in parts:
            if p.dimensions.z < 0.04 and max(p.dimensions.x, p.dimensions.y) > 0.6:
                bpy.data.objects.remove(p, do_unlink=True)
            else:
                keep_parts.append(p)
        if not keep_parts:
            print(f"WARNING: all parts dropped in {raw_rel}")
            return False
        bpy.ops.object.select_all(action="DESELECT")
        for p in keep_parts:
            p.select_set(True)
        bpy.context.view_layer.objects.active = keep_parts[0]
        if len(keep_parts) > 1:
            bpy.ops.object.join()
        obj = bpy.context.active_object

    pts = [obj.matrix_world @ Vector(v.co) for v in obj.data.vertices]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    sz = mx - mn
    sf = 1.0
    if target_h and sz.z > 0.0001:
        sf = target_h / sz.z
    elif target_w and max(sz.x, sz.y) > 0.0001:
        sf = target_w / max(sz.x, sz.y)
    obj.scale *= sf
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

    pts = [obj.matrix_world @ Vector(v.co) for v in obj.data.vertices]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    obj.location -= Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, mn.z))
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    decimate_mesh_to_budget(obj, max_tris)
    sanitize_imported_prop_materials(keep_emission=keep_emission, max_tex_dim=max_tex_dim)

    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_image_format="JPEG",
        export_image_quality=82,
    )

    pts = [obj.matrix_world @ Vector(v.co) for v in obj.data.vertices]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    fsz = mx - mn
    kb = os.path.getsize(out_path) // 1024
    print(f"✓ Sketchfab prop: {os.path.relpath(out_path, WORKSPACE_DIR)} | {kb}KB | tris={len(obj.data.polygons)} | dims=({fsz.x:.2f},{fsz.y:.2f},{fsz.z:.2f})")
    return True


def _normalize_center_scale_and_export(obj, out_path, max_dim_m=1.0, max_tris=40, max_tex_dim=256, ground_z=False):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    pts = [obj.matrix_world @ Vector(v.co) for v in obj.data.vertices]
    if not pts:
        return
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    sz = mx - mn
    cur_max = max(sz.x, sz.y, sz.z, 0.0001)
    sf = max_dim_m / cur_max
    obj.scale *= sf
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

    pts = [obj.matrix_world @ Vector(v.co) for v in obj.data.vertices]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    ctr = (mn + mx) * 0.5
    if ground_z:
        obj.location -= Vector((ctr.x, ctr.y, mn.z))
    else:
        obj.location -= ctr
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    decimate_mesh_to_budget(obj, max_tris)
    sanitize_imported_prop_materials(keep_emission=False, max_tex_dim=max_tex_dim)

    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_image_format="JPEG",
        export_image_quality=80,
    )
    kb = os.path.getsize(out_path) // 1024
    print(f"✓ Sketchfab debris: {os.path.relpath(out_path, WORKSPACE_DIR)} | {kb}KB | tris={len(obj.data.polygons)}")


def _extract_island_from_glb(raw_path, out_path, island_pick_fn, max_dim_m=1.0, max_tris=36, max_tex_dim=256, separate_loose=True):
    if not os.path.exists(raw_path):
        print(f"WARNING: missing debris source {raw_path}")
        return False
    reset_scene()
    bpy.ops.import_scene.gltf(filepath=raw_path)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
    objs = [o for o in bpy.data.objects if o.type == "MESH"]
    for o in objs:
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    if len(objs) > 1:
        bpy.ops.object.join()

    chosen = bpy.context.active_object
    if separate_loose:
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.separate(type="LOOSE")
        bpy.ops.object.mode_set(mode="OBJECT")
        parts = [o for o in bpy.data.objects if o.type == "MESH"]
        chosen = island_pick_fn(parts)
        if chosen is None:
            return False
        for p in parts:
            if p != chosen:
                bpy.data.objects.remove(p, do_unlink=True)
    _normalize_center_scale_and_export(chosen, out_path, max_dim_m=max_dim_m, max_tris=max_tris, max_tex_dim=max_tex_dim, ground_z=False)
    return True


def build_sketchfab_debris_and_rubble_kit():
    """Builds lightweight Sketchfab-derived rubble mounds and 9 fracture shard archetypes in assets/models/debris_sketchfab/."""
    os.makedirs(OUT_DEBRIS_DIR, exist_ok=True)

    # 1. Sketchfab PBR Rubble Mound (replaces procedural rubble_mound.glb and exports rubble_sketchfab.glb)
    rubble_raw = os.path.join(RAW_DEBRIS_DIR, "rubble_pile_pbr", "rubble_pile_pbr.glb")
    if os.path.exists(rubble_raw):
        reset_scene()
        bpy.ops.import_scene.gltf(filepath=rubble_raw)
        objs = [o for o in bpy.data.objects if o.type == "MESH"]
        bpy.ops.object.select_all(action="SELECT")
        bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
        bpy.context.view_layer.objects.active = objs[0]
        if len(objs) > 1:
            bpy.ops.object.join()
        obj = bpy.context.active_object
        _normalize_center_scale_and_export(
            obj,
            os.path.join(OUT_DEBRIS_DIR, "rubble_sketchfab.glb"),
            max_dim_m=3.8,
            max_tris=420,
            max_tex_dim=512,
            ground_z=True,
        )
        # Also replace legacy rubble_mound.glb with the optimized Sketchfab rubble mound
        import shutil
        shutil.copy2(os.path.join(OUT_DEBRIS_DIR, "rubble_sketchfab.glb"), os.path.join(OUT_BUILDINGS_DIR, "rubble_mound.glb"))

    concrete_raw = os.path.join(RAW_DEBRIS_DIR, "debris_concrete_pack", "debris_concrete_pack.glb")
    planks_raw = os.path.join(RAW_DEBRIS_DIR, "wood_planks_pile", "wood_planks_pile.glb")

    # 2. Concrete slab (largest slab island)
    _extract_island_from_glb(
        concrete_raw,
        os.path.join(OUT_DEBRIS_DIR, "shard_concrete_slab.glb"),
        lambda parts: max(parts, key=lambda p: len(p.data.polygons)) if parts else None,
        max_dim_m=1.0, max_tris=36, max_tex_dim=256,
    )
    # 3. Concrete chunk (mid-sized compact chunk)
    _extract_island_from_glb(
        concrete_raw,
        os.path.join(OUT_DEBRIS_DIR, "shard_concrete_chunk.glb"),
        lambda parts: sorted(parts, key=lambda p: len(p.data.polygons), reverse=True)[min(2, len(parts) - 1)] if parts else None,
        max_dim_m=0.85, max_tris=20, max_tex_dim=256,
    )
    # 4. Brick/masonry cluster (smaller chunk)
    _extract_island_from_glb(
        concrete_raw,
        os.path.join(OUT_DEBRIS_DIR, "shard_brick_cluster.glb"),
        lambda parts: sorted(parts, key=lambda p: len(p.data.polygons), reverse=True)[min(3, len(parts) - 1)] if parts else None,
        max_dim_m=0.80, max_tris=20, max_tex_dim=256,
    )
    # 5. Roof shingle/tile slab (2nd largest concrete/slate slab)
    _extract_island_from_glb(
        concrete_raw,
        os.path.join(OUT_DEBRIS_DIR, "shard_roof_tile.glb"),
        lambda parts: sorted(parts, key=lambda p: len(p.data.polygons), reverse=True)[min(1, len(parts) - 1)] if parts else None,
        max_dim_m=0.95, max_tris=28, max_tex_dim=256,
    )
    # 6. Wood plank shard from Sketchfab Pile of Planks
    _extract_island_from_glb(
        planks_raw,
        os.path.join(OUT_DEBRIS_DIR, "shard_wood_plank.glb"),
        lambda parts: max(parts, key=lambda p: len(p.data.polygons)) if parts else None,
        max_dim_m=1.0, max_tris=28, max_tex_dim=256,
    )
    # 7. Corrugated/painted metal panel from Sketchfab Container (whole joined container panel chunk)
    _extract_island_from_glb(
        os.path.join(OUT_PROPS_DIR, "prop_container.glb"),
        os.path.join(OUT_DEBRIS_DIR, "shard_metal_panel.glb"),
        lambda parts: max(parts, key=lambda p: len(p.data.polygons)) if parts else None,
        max_dim_m=0.85, max_tris=32, max_tex_dim=256, separate_loose=False,
    )
    # 8. Stone chunk from Sketchfab/CC0 scree boulder
    _extract_island_from_glb(
        os.path.join(ENV_MODELS_DIR, "rock_scree_boulder.glb"),
        os.path.join(OUT_DEBRIS_DIR, "shard_stone_chunk.glb"),
        lambda parts: max(parts, key=lambda p: len(p.data.polygons)) if parts else None,
        max_dim_m=0.85, max_tris=42, max_tex_dim=256, separate_loose=False,
    )
    # 9. Ice prism shard from glacier crystal
    _extract_island_from_glb(
        os.path.join(ENV_MODELS_DIR, "glacier_crystal.glb"),
        os.path.join(OUT_DEBRIS_DIR, "shard_ice_prism.glb"),
        lambda parts: max(parts, key=lambda p: len(p.data.polygons)) if parts else None,
        max_dim_m=0.90, max_tris=36, max_tex_dim=256, separate_loose=False,
    )
    # 10. Fallen wood trunk proxy for toppling trees (grounded at Z=0, 1.0m tall)
    fallen_log_path = os.path.join(ENV_MODELS_DIR, "fallen_log.glb")
    if os.path.exists(fallen_log_path):
        reset_scene()
        bpy.ops.import_scene.gltf(filepath=fallen_log_path)
        objs = [o for o in bpy.data.objects if o.type == "MESH"]
        if objs:
            bpy.context.view_layer.objects.active = objs[0]
            if len(objs) > 1:
                bpy.ops.object.select_all(action="SELECT")
                bpy.ops.object.join()
            obj = bpy.context.active_object
            # Orient log vertically along Z to act as falling tree trunk
            obj.rotation_euler = (math.pi * 0.5, 0.0, 0.0)
            _normalize_center_scale_and_export(
                obj,
                os.path.join(OUT_DEBRIS_DIR, "trunk_fallen_wood.glb"),
                max_dim_m=1.0,
                max_tris=96,
                max_tex_dim=256,
                ground_z=True,
            )

    # 11. Jagged translucent glass shard (lightweight stylized prism)
    reset_scene()
    m_glass = bpy.data.materials.new("GlassShardMat")
    m_glass.use_nodes = True
    bsdf = next(n for n in m_glass.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (0.72, 0.88, 0.96, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.14
    bsdf.inputs["Metallic"].default_value = 0.10
    mesh = bpy.data.meshes.new("GlassShardMesh")
    bm = bmesh.new()
    v0 = bm.verts.new((-0.45, -0.02, -0.35))
    v1 = bm.verts.new((0.48, -0.02, -0.15))
    v2 = bm.verts.new((0.08, -0.02, 0.45))
    v3 = bm.verts.new((-0.45, 0.02, -0.35))
    v4 = bm.verts.new((0.48, 0.02, -0.15))
    v5 = bm.verts.new((0.08, 0.02, 0.45))
    bm.faces.new((v0, v2, v1))
    bm.faces.new((v3, v4, v5))
    bm.faces.new((v0, v1, v4, v3))
    bm.faces.new((v1, v2, v5, v4))
    bm.faces.new((v2, v0, v3, v5))
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(m_glass)
    gobj = bpy.data.objects.new("GlassShard", mesh)
    bpy.context.scene.collection.objects.link(gobj)
    export_single_obj_glb(gobj, os.path.join(OUT_DEBRIS_DIR, "shard_glass_pane.glb"))


def main():
    os.makedirs(OUT_BUILDINGS_DIR, exist_ok=True)
    os.makedirs(OUT_PROPS_DIR, exist_ok=True)
    os.makedirs(OUT_DEBRIS_DIR, exist_ok=True)

    print("=== 1. Building Modular Destructible Structural Kit (.glb) ===")
    build_column()
    build_wall_solid()
    build_wall_window()
    build_wall_doorway()
    build_floor_slab()
    build_floor_plinth()
    build_roof_flat()
    build_roof_pitched()
    build_wall_storefront()
    build_wall_recessed_entry()
    build_roof_parapet()
    build_roof_ac_unit()
    build_roof_water_tank()
    build_roof_comm_mast()
    build_roof_thermal_stack()
    build_stair_ramp()
    build_rubble_mound()

    print("\n=== 2. Processing Optimized Sketchfab Settlement & Urban Props (.glb) ===")
    process_sketchfab_prop("street_lamp/street_lamp.glb", "prop_street_lamp.glb", target_h=4.6, keep_emission=True, max_tris=650, max_tex_dim=256)
    process_sketchfab_prop("wooden_bench/wooden_bench.glb", "prop_bench.glb", target_w=2.1, max_tris=650, max_tex_dim=256)
    process_sketchfab_prop("crates_barrels/crates_barrels.glb", "prop_crates.glb", target_w=1.8, exact_names={"Object_4", "Object_10", "Object_20"}, recluster=True, max_tris=400, max_tex_dim=256)
    process_sketchfab_prop("crates_barrels/crates_barrels.glb", "prop_barrels.glb", target_w=1.6, exact_names={"Object_8", "Object_12", "Object_22"}, recluster=True, max_tris=400, max_tex_dim=256)
    process_sketchfab_prop("market_stall/market_stall.glb", "prop_market_stall.glb", target_w=3.4, max_tris=450, max_tex_dim=256)
    process_sketchfab_prop("concrete_barrier/concrete_barrier.glb", "prop_barrier.glb", target_w=2.8, max_tris=500, max_tex_dim=256)

    # Dedicated Sketchfab Explosive Red Barrel
    process_sketchfab_prop(
        "explosive_red_barrel/explosive_red_barrel.glb",
        "prop_barrel_explosive.glb",
        target_h=0.96,
        base_dir=RAW_DEBRIS_DIR,
        max_tris=420,
        max_tex_dim=256,
        drop_flat_quads=True,
    )

    urban_manifest_path = os.path.join(RAW_URBAN_DIR, "_downloaded_urban_props.json")
    if os.path.exists(urban_manifest_path):
        import json
        u_manifest = json.loads(open(urban_manifest_path, "r", encoding="utf-8").read())
        if "pack_city_items" in u_manifest:
            pack_rel = os.path.join("pack_city_items", u_manifest["pack_city_items"].get("file", "pack_city_items.glb"))
            process_sketchfab_prop(pack_rel, "prop_hydrant.glb", target_h=1.05, exact_prefixes=("Fire Hydrant",), base_dir=RAW_URBAN_DIR, max_tris=420, max_tex_dim=256)
            process_sketchfab_prop(pack_rel, "prop_bollard.glb", target_h=1.02, exact_prefixes=("Bollard",), base_dir=RAW_URBAN_DIR, max_tris=380, max_tex_dim=256)
            process_sketchfab_prop(pack_rel, "prop_bin.glb", target_h=1.10, exact_prefixes=("TrashBin",), base_dir=RAW_URBAN_DIR, max_tris=520, max_tex_dim=256)
            process_sketchfab_prop(pack_rel, "prop_dumpster.glb", target_h=1.35, exact_prefixes=("Dumpster",), base_dir=RAW_URBAN_DIR, max_tris=480, max_tex_dim=256)
            process_sketchfab_prop(pack_rel, "prop_fountain.glb", target_h=2.40, exact_prefixes=("Fountain",), base_dir=RAW_URBAN_DIR, max_tris=550, max_tex_dim=256)
            process_sketchfab_prop(pack_rel, "prop_road_sign.glb", target_h=2.85, exact_prefixes=("Sign2",), base_dir=RAW_URBAN_DIR, max_tris=380, max_tex_dim=256)
            process_sketchfab_prop(pack_rel, "prop_beacon_pylon.glb", target_h=3.90, exact_prefixes=("Traffic Light1",), keep_emission=True, base_dir=RAW_URBAN_DIR, max_tris=420, max_tex_dim=256)
            process_sketchfab_prop(pack_rel, "prop_street_lamp_modern.glb", target_h=5.00, exact_prefixes=("Street Lamp",), keep_emission=True, base_dir=RAW_URBAN_DIR, max_tris=520, max_tex_dim=256)
            process_sketchfab_prop(pack_rel, "prop_bus_shelter.glb", target_h=2.70, exact_prefixes=("Phone",), base_dir=RAW_URBAN_DIR, max_tris=420, max_tex_dim=256)
        if "prop_guardrail" in u_manifest:
            process_sketchfab_prop("prop_guardrail/prop_guardrail.glb", "prop_guardrail.glb", target_w=3.8, base_dir=RAW_URBAN_DIR, max_tris=520, max_tex_dim=256)
        if "prop_snow_pole" in u_manifest:
            process_sketchfab_prop("prop_snow_pole/prop_snow_pole.glb", "prop_snow_pole.glb", target_h=2.2, base_dir=RAW_URBAN_DIR, max_tris=360, max_tex_dim=256)
        if "prop_container" in u_manifest:
            process_sketchfab_prop("prop_container/prop_container.glb", "prop_container.glb", target_w=5.8, exact_names={"Cube.006_Red_0", "Cube.007_Red_0", "Cube.008_Red_0"}, base_dir=RAW_URBAN_DIR, max_tris=240, max_tex_dim=256)
            # Match standard 20ft ISO shipping container height/width (~2.37 x 5.80 x 2.43m)
            c_path = os.path.join(OUT_PROPS_DIR, "prop_container.glb")
            if os.path.exists(c_path):
                bpy.ops.wm.read_factory_settings(use_empty=True)
                bpy.ops.import_scene.gltf(filepath=c_path)
                for ob in bpy.context.scene.objects:
                    if ob.type == "MESH":
                        ob.scale = (1.78, 1.0, 2.25)
                bpy.ops.object.select_all(action="SELECT")
                bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
                bpy.ops.export_scene.gltf(filepath=c_path, export_format="GLB", use_selection=True, export_apply=True, export_image_format="JPEG", export_image_quality=82)

    print("\n=== 3. Extracting Sketchfab Rubble & Fracture Debris Kit (.glb) ===")
    build_sketchfab_debris_and_rubble_kit()


if __name__ == "__main__":
    main()
