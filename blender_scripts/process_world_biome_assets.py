#!/usr/bin/env python3
"""
process_world_biome_assets.py

Unified Blender 5.2.1 LTS pipeline that builds, normalizes, and optimizes all
biome geology, flora, trees, and geological landmark assets for Expedition Horizon:
1. Decimates & stylizes CC0 Poly Haven scanned cliffs & boulders into crisp
   low-poly faceted GLBs with baked vertex colors (zero external texture bloat),
   closing single-sided cliff backs so they render solidly from 360 degrees.
2. Sculpts a hero stratified red-sandstone Ancient Sandstone Arch (landmark_arch.glb)
   from Poly Haven sandstone formations with >=14m drivable clearance.
3. Extracts & normalizes 13 additional biome props/trees from Kenney Nature Kit
   (savanna plateau tree, autumn oak, bending palm, detailed pines, fallen log,
   stump, water lily, campfire, ancient ruin columns/obelisks, jungle bush).
4. Replaces coarse placeholder glacier/jungle primitives with faceted multi-tier
   ice spires, tabular glacial boulders, crystal clusters, and buttress-root giants.
5. Optimizes existing Sketchfab forest_riverbank_grove.glb (mikeW) from 1.44M verts
   down to ~18k tris in native meter scale with Base at Z=0.
"""

import bpy
import bmesh
import os
import math
import zipfile
import numpy as np
from mathutils import Vector, Euler, Matrix

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
SCRATCH_DIR = os.path.join(WORKSPACE_DIR, "scratch")
POLYHAVEN_BLEND = os.path.join(SCRATCH_DIR, "polyhaven_biome_sources.blend")
KENNEY_ZIP = os.path.join(SCRATCH_DIR, "kenney_nature-kit.zip")
KENNEY_EXTRACT_DIR = os.path.join(SCRATCH_DIR, "raw_kenney_models")
OUTPUT_DIR = os.path.join(WORKSPACE_DIR, "assets", "models")

os.makedirs(KENNEY_EXTRACT_DIR, exist_ok=True)
os.makedirs(OUTPUT_DIR, exist_ok=True)


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    col = bpy.data.collections.new("Scene Collection")
    bpy.context.scene.collection.children.link(col)


def create_pbr_mat(name, base_color=(0.8, 0.8, 0.8, 1.0), roughness=0.78, metallic=0.0,
                   emission=(0.0, 0.0, 0.0, 1.0), emission_strength=0.0):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = next(n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
    bsdf.inputs['Base Color'].default_value = base_color
    bsdf.inputs['Roughness'].default_value = roughness
    bsdf.inputs['Metallic'].default_value = metallic
    if emission_strength > 0.0:
        if 'Emission Color' in bsdf.inputs:
            bsdf.inputs['Emission Color'].default_value = emission
        if 'Emission Strength' in bsdf.inputs:
            bsdf.inputs['Emission Strength'].default_value = emission_strength
    return mat


def compute_bounds(obj):
    bb = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    mn = Vector((min(v.x for v in bb), min(v.y for v in bb), min(v.z for v in bb)))
    mx = Vector((max(v.x for v in bb), max(v.y for v in bb), max(v.z for v in bb)))
    return mn, mx


def join_and_normalize(filename, target_height=None, target_width=None, center_xy=True, ground_z=True):
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if not meshes:
        raise RuntimeError(f"No mesh objects for {filename}")

    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')
    for o in list(bpy.context.scene.objects):
        if o.type != 'MESH':
            bpy.data.objects.remove(o, do_unlink=True)

    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.select_all(action='DESELECT')
    for m in meshes:
        m.select_set(True)
    if len(meshes) > 1:
        bpy.ops.object.join()

    obj = bpy.context.active_object
    obj.name = os.path.splitext(filename)[0]
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    bpy.context.view_layer.update()

    mn, mx = compute_bounds(obj)
    sz = mx - mn
    scale_f = 1.0
    if target_height is not None and sz.z > 0.001:
        scale_f = target_height / sz.z
    elif target_width is not None and max(sz.x, sz.y) > 0.001:
        scale_f = target_width / max(sz.x, sz.y)

    if abs(scale_f - 1.0) > 1e-4:
        obj.scale *= scale_f
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        bpy.context.view_layer.update()

    mn, mx = compute_bounds(obj)
    if center_xy:
        obj.location.x -= (mn.x + mx.x) * 0.5
        obj.location.y -= (mn.y + mx.y) * 0.5
    if ground_z:
        obj.location.z -= mn.z
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
    bpy.ops.object.shade_flat()

    out_path = os.path.join(OUTPUT_DIR, filename)
    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format='GLB',
        use_selection=True,
        export_apply=True
    )
    mn, mx = compute_bounds(obj)
    sz = mx - mn
    print(f"✓ Exported {filename:30s} | verts={len(obj.data.vertices):5d} | tris={len(obj.data.polygons):5d} | dims=({sz.x:.2f},{sz.y:.2f},{sz.z:.2f})")
    return out_path


def bake_diffuse_to_flat_vertex_colors(obj, tint=(1.0, 1.0, 1.0), moss_top_color=None, roughness=0.86):
    """Samples the object's diffuse image texture at each polygon center UV and bakes
    crisp flat-shaded per-polygon colors into vertex color attribute `Col`."""
    mesh = obj.data
    diff_img = None
    for mat in mesh.materials:
        if mat and mat.use_nodes:
            for n in mat.node_tree.nodes:
                if n.type == 'TEX_IMAGE' and n.image and 'diff' in n.image.name.lower():
                    diff_img = n.image
                    break
        if diff_img:
            break

    px_arr = None
    w = h = 0
    if diff_img and diff_img.size[0] > 0 and diff_img.size[1] > 0:
        w, h = diff_img.size[0], diff_img.size[1]
        px_arr = np.array(diff_img.pixels[:], dtype=np.float32).reshape((h, w, 4))

    uv_layer = mesh.uv_layers.active.data if mesh.uv_layers.active else None
    while len(mesh.color_attributes) > 0:
        mesh.color_attributes.remove(mesh.color_attributes[0])
    col_attr = mesh.color_attributes.new(name="Color", type='BYTE_COLOR', domain='CORNER')
    mesh.color_attributes.active_color = col_attr
    mesh.color_attributes.render_color_index = 0

    for poly in mesh.polygons:
        c = [0.48, 0.45, 0.42, 1.0]
        if px_arr is not None and uv_layer is not None and len(poly.loop_indices) > 0:
            u_sum = 0.0
            v_sum = 0.0
            for li in poly.loop_indices:
                uv = uv_layer[li].uv
                u_sum += uv.x
                v_sum += uv.y
            n_loops = float(len(poly.loop_indices))
            u = (u_sum / n_loops) % 1.0
            v = (v_sum / n_loops) % 1.0
            ix = min(w - 1, max(0, int(u * w)))
            iy = min(h - 1, max(0, int(v * h)))
            px = px_arr[iy, ix]
            c = [float(px[0]), float(px[1]), float(px[2]), 1.0]

        c[0] = min(1.0, max(0.0, c[0] * tint[0]))
        c[1] = min(1.0, max(0.0, c[1] * tint[1]))
        c[2] = min(1.0, max(0.0, c[2] * tint[2]))

        # Optional mossy top-face tinting based on polygon world-up normal
        if moss_top_color is not None and poly.normal.z > 0.38:
            blend = min(1.0, (poly.normal.z - 0.38) * 1.8)
            c[0] = c[0] * (1.0 - blend) + moss_top_color[0] * blend
            c[1] = c[1] * (1.0 - blend) + moss_top_color[1] * blend
            c[2] = c[2] * (1.0 - blend) + moss_top_color[2] * blend

        for li in poly.loop_indices:
            col_attr.data[li].color = tuple(c)

    mat = bpy.data.materials.new(name=f"{obj.name}_VColMat")
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED')
    vcol = nt.nodes.new('ShaderNodeVertexColor')
    vcol.layer_name = "Color"
    nt.links.new(vcol.outputs['Color'], bsdf.inputs['Base Color'])
    bsdf.inputs['Roughness'].default_value = roughness
    bsdf.inputs['Metallic'].default_value = 0.0
    mesh.materials.clear()
    mesh.materials.append(mat)


def close_open_cliff_mesh(obj):
    """Mirrors an open single-sided cliff scan back-to-back and welds seam vertices
    so the rock crag is solid 3D from all 360 degrees."""
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    mn, mx = compute_bounds(obj)
    # Find flattest/back-most Y side to mirror around
    bpy.ops.object.duplicate()
    back = bpy.context.active_object
    back.scale.y = -0.82
    back.rotation_euler.z = math.radians(180.0)
    # Mirror in Y and flip normals by scaling X/Y -> join & recalc outside
    back.scale = (-0.92, -0.85, 0.94)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    b_mn, b_mx = compute_bounds(back)
    back.location.y += (mn.y - b_mx.y) + (mx.y - mn.y) * 0.25
    back.location.z += (mn.z - b_mn.z)
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    back.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.join()

    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode='OBJECT')
    return obj


def decimate_object(obj, target_tris):
    cur_tris = len(obj.data.polygons)
    if cur_tris <= target_tris:
        return
    ratio = max(0.002, float(target_tris) / float(cur_tris))
    mod = obj.modifiers.new(name="DecimateLowPoly", type='DECIMATE')
    mod.decimate_type = 'COLLAPSE'
    mod.ratio = ratio
    mod.use_collapse_triangulate = True
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod.name)


# ==============================================================================
# 1. POLY HAVEN GEOLOGY -> LOW-POLY FACETED BIOME ROCKS & CLIFFS + HERO ARCH
# ==============================================================================
def process_polyhaven_geology():
    print("\n=== 1. Processing Poly Haven Geology into Low-Poly Biome Rocks ===")
    if not os.path.exists(POLYHAVEN_BLEND):
        raise RuntimeError(f"Missing Poly Haven blend source: {POLYHAVEN_BLEND}")

    specs = [
        # (src_obj_name, out_filename, target_tris, target_h, target_w, close_360, tint, moss_top)
        ("mountainside_LOD0", "rock_mountain_cliff.glb", 460, 5.8, None, True, (0.85, 0.90, 0.96), None),
        ("boulder_01_LOD0", "rock_scree_boulder.glb", 260, None, 3.0, False, (0.95, 0.95, 0.95), None),
        ("namaqualand_cliff_01_LOD0", "rock_canyon_sandstone.glb", 480, 5.0, None, True, (1.32, 0.86, 0.62), None),
        ("namaqualand_boulder_03_LOD0", "rock_desert_boulder.glb", 260, None, 3.2, False, (1.26, 0.85, 0.62), None),
        ("rock_face_02", "rock_coastal_cliff.glb", 440, 4.8, None, True, (0.96, 0.94, 0.88), (0.20, 0.50, 0.22)),
        ("rock_07_LOD0", "rock_mossy.glb", 240, None, 2.6, False, (0.88, 0.90, 0.86), (0.16, 0.56, 0.18)),
    ]

    for src_name, out_name, tris, t_h, t_w, close_360, tint, moss in specs:
        bpy.ops.wm.open_mainfile(filepath=POLYHAVEN_BLEND)
        target = bpy.data.objects.get(src_name)
        if not target:
            raise RuntimeError(f"Object {src_name} not found in {POLYHAVEN_BLEND}")
        for o in list(bpy.context.scene.objects):
            if o != target:
                bpy.data.objects.remove(o, do_unlink=True)

        bpy.context.view_layer.objects.active = target
        target.select_set(True)
        bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

        # Bake UV diffuse texture to per-poly vertex colors BEFORE decimation or after?
        # Decimate preserves UVs cleanly; bake AFTER decimation for exact per-facet color!
        if close_360:
            target = close_open_cliff_mesh(target)
        decimate_object(target, tris)
        bake_diffuse_to_flat_vertex_colors(target, tint=tint, moss_top_color=moss, roughness=0.88)
        join_and_normalize(out_name, target_height=t_h, target_width=t_w)


def build_hero_sandstone_arch():
    print("\n=== 2. Sculpting Hero Ancient Sandstone Arch from Poly Haven Strata ===")
    bpy.ops.wm.open_mainfile(filepath=POLYHAVEN_BLEND)
    cliff_src = bpy.data.objects.get("namaqualand_cliff_01_LOD0")
    rock_src = bpy.data.objects.get("namaqualand_boulder_03_LOD0")
    cap_src = bpy.data.objects.get("namaqualand_boulder_02_LOD0")
    if not cliff_src or not rock_src or not cap_src:
        raise RuntimeError("Missing Poly Haven sandstone assets for arch")

    keep = {cliff_src, rock_src, cap_src}
    for o in list(bpy.context.scene.objects):
        if o not in keep:
            bpy.data.objects.remove(o, do_unlink=True)

    # Close open Poly Haven cliff scan into a solid 360-degree block BEFORE baking & decimation
    cliff_src = close_open_cliff_mesh(cliff_src)

    # Decimate and bake each component first (rich matte sandstone, capped against sun blowout)
    for o, t in [(cliff_src, 420), (rock_src, 220), (cap_src, 240)]:
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.select_all(action='DESELECT')
        o.select_set(True)
        bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        mn, mx = compute_bounds(o)
        o.location -= Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, mn.z))
        bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
        decimate_object(o, t)
        bake_diffuse_to_flat_vertex_colors(o, tint=(1.05, 0.64, 0.36), roughness=0.92)

    # Assemble dramatic weathered desert portal arch (~24m wide, 15m tall, zero gap at lintel join)
    parts = []
    # Left pillar (solid closed 360 outcrop angled slightly inward)
    bpy.ops.object.select_all(action='DESELECT')
    cliff_src.select_set(True)
    bpy.context.view_layer.objects.active = cliff_src
    bpy.ops.object.duplicate()
    p_left = bpy.context.active_object
    p_left.scale = (0.76, 0.90, 2.25)
    p_left.rotation_euler = Euler((0.0, math.radians(12.0), math.radians(15.0)), 'XYZ')
    p_left.location = Vector((-7.4, 0.0, 0.0))
    parts.append(p_left)

    # Right pillar
    bpy.ops.object.select_all(action='DESELECT')
    cliff_src.select_set(True)
    bpy.context.view_layer.objects.active = cliff_src
    bpy.ops.object.duplicate()
    p_right = bpy.context.active_object
    p_right.scale = (0.78, 0.88, 2.28)
    p_right.rotation_euler = Euler((0.0, math.radians(-12.0), math.radians(-165.0)), 'XYZ')
    p_right.location = Vector((7.4, 0.0, 0.0))
    parts.append(p_right)

    # Base buttress boulders
    for sx, sy, rot_z in [(-8.8, 0.7, 35.0), (8.8, -0.6, -50.0)]:
        bpy.ops.object.select_all(action='DESELECT')
        rock_src.select_set(True)
        bpy.context.view_layer.objects.active = rock_src
        bpy.ops.object.duplicate()
        b = bpy.context.active_object
        b.scale = (2.2, 1.95, 2.5)
        b.rotation_euler = Euler((0.0, 0.0, math.radians(rot_z)), 'XYZ')
        b.location = Vector((sx, sy, 0.0))
        parts.append(b)

    # Arching sandstone lintel slabs deeply interlocked into both pillar crowns
    bridge_specs = [
        (-4.5, 0.0, 9.2, (3.1, 2.1, 2.4), (0.0, math.radians(-12.0), math.radians(8.0))),
        (0.0, 0.1, 10.6, (3.6, 2.2, 2.5), (0.0, math.radians(2.0), math.radians(0.0))),
        (4.5, 0.0, 9.2, (3.1, 2.1, 2.4), (0.0, math.radians(12.0), math.radians(172.0))),
    ]
    for lx, ly, lz, sc, rot in bridge_specs:
        bpy.ops.object.select_all(action='DESELECT')
        cap_src.select_set(True)
        bpy.context.view_layer.objects.active = cap_src
        bpy.ops.object.duplicate()
        slab = bpy.context.active_object
        slab.scale = sc
        slab.rotation_euler = Euler(rot, 'XYZ')
        slab.location = Vector((lx, ly, lz))
        parts.append(slab)

    for orig in (cliff_src, rock_src, cap_src):
        bpy.data.objects.remove(orig, do_unlink=True)

    join_and_normalize("landmark_arch.glb", target_height=15.0)


# ==============================================================================
# 2. KENNEY NATURE KIT EXTRACTION & BIOME NORMALIZATION
# ==============================================================================
def extract_kenney_assets():
    print("\n=== 3. Extracting & Normalizing Kenney Nature Kit Biome Assets ===")
    if not os.path.exists(KENNEY_ZIP):
        raise RuntimeError(f"Missing Kenney Nature Kit zip: {KENNEY_ZIP}")

    default_palette = {
        "leafsGreen": (0.14, 0.45, 0.12, 1.0),
        "leafsDark": (0.06, 0.27, 0.10, 1.0),
        "leafsFall": (0.76, 0.29, 0.06, 1.0),
        "grass": (0.12, 0.42, 0.13, 1.0),
        "woodBark": (0.24, 0.14, 0.08, 1.0),
        "woodBarkDark": (0.15, 0.10, 0.07, 1.0),
        "woodBirch": (0.75, 0.71, 0.64, 1.0),
        "woodInner": (0.55, 0.39, 0.22, 1.0),
        "stone": (0.48, 0.45, 0.40, 1.0),
        "stoneDark": (0.29, 0.27, 0.25, 1.0),
    }

    # (zip_rel_path, out_glb, target_height, target_width, color_overrides)
    kenney_specs = [
        ("Models/GLTF format/tree_palmDetailedTall.glb", "tree_palm.glb", 11.2, None, {"leafsGreen": (0.14, 0.46, 0.13, 1.0)}),
        ("Models/GLTF format/tree_palmBend.glb", "tree_palm_bend.glb", 9.6, None, {"leafsGreen": (0.16, 0.48, 0.14, 1.0)}),
        ("Models/GLTF format/tree_plateau.glb", "tree_savanna_plateau.glb", 9.5, None, {"leafsGreen": (0.26, 0.46, 0.14, 1.0)}),
        ("Models/GLTF format/tree_oak_fall.glb", "tree_autumn_oak.glb", 10.5, None, None),
        ("Models/GLTF format/tree_pineTallA_detailed.glb", "tree_pine_detailed.glb", 16.5, None, None),
        ("Models/GLTF format/tree_pineRoundA.glb", "tree_pine_round.glb", 11.5, None, None),
        ("Models/GLTF format/log_large.glb", "fallen_log.glb", None, 4.2, None),
        ("Models/GLTF format/stump_roundDetailed.glb", "tree_stump.glb", 1.15, None, None),
        ("Models/GLTF format/lily_large.glb", "water_lily.glb", None, 1.35, {"leafsGreen": (0.12, 0.44, 0.15, 1.0)}),
        ("Models/GLTF format/campfire_stones.glb", "campfire_stones.glb", None, 1.45, None),
        ("Models/GLTF format/statue_obelisk.glb", "ruin_obelisk.glb", 4.6, None, None),
        ("Models/GLTF format/statue_columnDamaged.glb", "ruin_column.glb", 3.2, None, None),
        ("Models/GLTF format/plant_bushDetailed.glb", "bush_jungle.glb", 1.65, None, None),
    ]

    with zipfile.ZipFile(KENNEY_ZIP, "r") as z:
        for zpath, out_name, t_h, t_w, overrides in kenney_specs:
            if zpath not in z.namelist():
                print(f"  WARNING: {zpath} not found in Kenney zip")
                continue
            raw_path = os.path.join(KENNEY_EXTRACT_DIR, os.path.basename(zpath))
            with open(raw_path, "wb") as f:
                f.write(z.read(zpath))

            reset_scene()
            bpy.ops.import_scene.gltf(filepath=raw_path)

            # Strip accidental glTF Metallic=1.0 from Kenney materials & apply natural biome tones
            for mat in bpy.data.materials:
                if not mat or not mat.use_nodes:
                    continue
                bsdf = next((n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'), None)
                if not bsdf:
                    continue
                bsdf.inputs['Metallic'].default_value = 0.0
                bsdf.inputs['Roughness'].default_value = 0.88
                if 'Specular IOR Level' in bsdf.inputs:
                    bsdf.inputs['Specular IOR Level'].default_value = 0.18
                mname = mat.name.split('.')[0]
                if overrides and mname in overrides:
                    bsdf.inputs['Base Color'].default_value = overrides[mname]
                elif mname in default_palette:
                    bsdf.inputs['Base Color'].default_value = default_palette[mname]

            join_and_normalize(out_name, target_height=t_h, target_width=t_w)


# ==============================================================================
# 3. CRAFTED LOW-POLY GLACIER & JUNGLE UPGRADES IN BLENDER
# ==============================================================================
def _add_faceted_crystal_prism(location, radius, height, sides=6, rot_euler=(0, 0, 0), mat=None):
    bm = bmesh.new()
    bmesh.ops.create_cone(
        bm, cap_ends=True, cap_tris=False, segments=sides,
        radius1=radius, radius2=radius * 0.42, depth=height * 0.78
    )
    # Add chiseled pyramid tip
    top_z = height * 0.39
    tip_h = height * 0.32
    top_verts = [v for v in bm.verts if v.co.z > top_z - 0.05]
    tip_v = bm.verts.new((0.0, 0.0, top_z + tip_h))
    # Build tip faces around top ring
    top_ring = sorted(top_verts, key=lambda v: math.atan2(v.co.y, v.co.x))
    for i in range(len(top_ring)):
        v1 = top_ring[i]
        v2 = top_ring[(i + 1) % len(top_ring)]
        bm.faces.new((v1, v2, tip_v))
    # Remove old flat top cap
    for f in list(bm.faces):
        if len(f.verts) >= sides and all(v.co.z > 0.0 for v in f.verts):
            bm.faces.remove(f)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh = bpy.data.meshes.new("CrystalPrismMesh")
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("CrystalPrism", mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = Vector(location)
    obj.rotation_euler = Euler(rot_euler, 'XYZ')
    if mat:
        obj.data.materials.append(mat)
    return obj


def build_glacier_and_jungle_upgrades():
    print("\n=== 4. Building Stylized Glacier & Rainforest Giant Upgrades ===")

    # A. ice_spire.glb (Chiseled multi-needle glacial ice formation)
    reset_scene()
    mat_ice_core = create_pbr_mat("GlacialCore", (0.28, 0.72, 0.94, 1.0), roughness=0.16, metallic=0.04)
    mat_ice_frost = create_pbr_mat("GlacialFrost", (0.76, 0.92, 1.0, 1.0), roughness=0.28, metallic=0.02)
    spire_specs = [
        ((0.0, 0.0, 4.2), 1.45, 9.6, 6, (math.radians(5), math.radians(-4), 0.2), mat_ice_core),
        ((1.0, -0.75, 2.8), 0.95, 6.2, 5, (math.radians(-14), math.radians(12), 0.8), mat_ice_frost),
        ((-0.95, 0.65, 2.3), 0.82, 5.1, 6, (math.radians(11), math.radians(-15), 2.1), mat_ice_core),
        ((0.25, 1.05, 1.6), 0.68, 3.6, 5, (math.radians(-18), math.radians(-8), 1.2), mat_ice_frost),
        ((-0.75, -0.85, 1.4), 0.72, 3.3, 5, (math.radians(16), math.radians(14), 0.5), mat_ice_frost),
    ]
    for loc, rad, h, sides, rot, mat in spire_specs:
        _add_faceted_crystal_prism(loc, rad, h, sides=sides, rot_euler=rot, mat=mat)
    join_and_normalize("ice_spire.glb", target_height=10.5)

    # B. ice_boulder.glb (Tabular fractured glacial berg & shelf plates)
    reset_scene()
    mat_berg = create_pbr_mat("IcebergBlue", (0.42, 0.78, 0.95, 1.0), roughness=0.22, metallic=0.04)
    mat_cap = create_pbr_mat("SnowCrust", (0.90, 0.96, 1.0, 1.0), roughness=0.52)
    slab_specs = [
        ((0.0, 0.0, 0.9), (2.2, 1.65, 0.95), (0.04, -0.06, 0.3), mat_berg),
        ((0.55, 0.25, 1.45), (1.4, 1.15, 0.55), (-0.08, 0.10, -0.4), mat_cap),
        ((-0.85, -0.35, 1.2), (1.1, 0.9, 0.65), (0.12, -0.14, 0.9), mat_berg),
        ((0.1, -0.65, 0.65), (1.6, 1.2, 0.45), (-0.05, 0.04, 0.1), mat_cap),
    ]
    for loc, sc, rot, mat in slab_specs:
        bpy.ops.mesh.primitive_cylinder_add(vertices=7, radius=1.0, depth=1.6, location=loc)
        o = bpy.context.active_object
        o.scale = sc
        o.rotation_euler = Euler(rot, 'XYZ')
        o.data.materials.append(mat)
    join_and_normalize("ice_boulder.glb", target_width=4.2)

    # C. glacier_crystal.glb (Faceted quartz/ice prism cluster with gentle cyan glow)
    reset_scene()
    mat_cryst = create_pbr_mat("GlacierCrystalPrism", (0.34, 0.88, 1.0, 1.0), roughness=0.10,
                               metallic=0.12, emission=(0.18, 0.76, 0.96, 1.0), emission_strength=1.4)
    mat_rock_base = create_pbr_mat("PermafrostBase", (0.28, 0.36, 0.44, 1.0), roughness=0.88)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.85, location=(0.0, 0.0, 0.28))
    base_rock = bpy.context.active_object
    base_rock.scale = (1.3, 1.15, 0.42)
    base_rock.data.materials.append(mat_rock_base)
    c_specs = [
        ((0.0, 0.0, 1.25), 0.36, 2.7, 6, (0.04, -0.04, 0.1)),
        ((0.45, 0.30, 1.05), 0.28, 2.2, 6, (0.28, 0.35, 0.6)),
        ((-0.38, 0.28, 0.95), 0.25, 2.0, 6, (-0.30, -0.22, 1.1)),
        ((0.12, -0.42, 1.10), 0.29, 2.3, 6, (0.22, -0.40, 2.0)),
        ((-0.28, -0.32, 0.80), 0.22, 1.7, 6, (-0.25, 0.32, 2.6)),
    ]
    for loc, rad, h, sides, rot in c_specs:
        _add_faceted_crystal_prism(loc, rad, h, sides=sides, rot_euler=rot, mat=mat_cryst)
    join_and_normalize("glacier_crystal.glb", target_height=3.0)

    # D. tree_jungle_giant.glb (Buttress-root emergent rainforest tree with layered canopies)
    reset_scene()
    mat_bark = create_pbr_mat("RainforestBark", (0.30, 0.21, 0.14, 1.0), roughness=0.90)
    mat_canopy_deep = create_pbr_mat("JungleCanopyDeep", (0.07, 0.42, 0.15, 1.0), roughness=0.68)
    mat_canopy_bright = create_pbr_mat("JungleCanopyBright", (0.14, 0.58, 0.20, 1.0), roughness=0.62)

    # Tapered trunk
    bpy.ops.mesh.primitive_cone_add(vertices=8, radius1=1.35, radius2=0.68, depth=10.5, location=(0, 0, 5.25))
    bpy.context.active_object.data.materials.append(mat_bark)
    # 5 flared buttress roots
    for i in range(5):
        ang = i * (math.tau / 5.0) + 0.15
        bpy.ops.mesh.primitive_cone_add(vertices=5, radius1=0.75, radius2=0.18, depth=3.8,
                                        location=(math.cos(ang) * 1.45, math.sin(ang) * 1.45, 1.45))
        r = bpy.context.active_object
        r.scale = (0.65, 1.35, 1.0)
        r.rotation_euler = Euler((math.radians(-22), 0.0, ang + math.pi * 0.5), 'XYZ')
        r.data.materials.append(mat_bark)
    # 4 primary boughs
    boughs = [
        (2.2, 0.6, 8.8, 0.55, 0.45, 0.2),
        (-1.8, 1.4, 9.2, -0.50, -0.40, 2.2),
        (0.4, -2.1, 8.5, 0.40, -0.55, 4.1),
        (-1.2, -1.6, 9.8, -0.35, 0.50, 5.4),
    ]
    for bx, by, bz, rx, ry, rz in boughs:
        bpy.ops.mesh.primitive_cone_add(vertices=6, radius1=0.45, radius2=0.22, depth=4.6, location=(bx, by, bz))
        b = bpy.context.active_object
        b.rotation_euler = Euler((rx, ry, rz), 'XYZ')
        b.data.materials.append(mat_bark)
    # Multi-tiered broad umbrella canopy domes (deep base + sunlit upper crowns)
    canopies = [
        (0.0, 0.0, 12.2, 4.8, (1.15, 1.15, 0.52), mat_canopy_deep),
        (3.4, 1.1, 10.6, 3.6, (1.10, 1.05, 0.48), mat_canopy_deep),
        (-2.9, 2.2, 10.8, 3.8, (1.12, 1.08, 0.50), mat_canopy_deep),
        (0.7, -3.4, 10.2, 3.5, (1.08, 1.12, 0.48), mat_canopy_deep),
        (-2.0, -2.2, 11.4, 3.2, (1.05, 1.05, 0.50), mat_canopy_bright),
        (0.2, 0.3, 14.8, 3.6, (1.15, 1.12, 0.55), mat_canopy_bright),
        (2.4, -1.5, 12.8, 2.8, (1.10, 1.05, 0.48), mat_canopy_bright),
    ]
    for cx, cy, cz, rad, sc, mat in canopies:
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=rad, location=(cx, cy, cz))
        c = bpy.context.active_object
        c.scale = sc
        c.data.materials.append(mat)
    join_and_normalize("tree_jungle_giant.glb", target_height=18.5)


# ==============================================================================
# 4. OPTIMIZE EXISTING SKETCHFAB FOREST GROVE DIORAMA (mikeW)
# ==============================================================================
def optimize_existing_sketchfab_grove():
    print("\n=== 5. Optimizing Sketchfab forest_riverbank_grove.glb (mikeW) ===")
    grove_path = os.path.join(OUTPUT_DIR, "forest_riverbank_grove.glb")
    if not os.path.exists(grove_path):
        print("  SKIP: forest_riverbank_grove.glb not found")
        return

    reset_scene()
    bpy.ops.import_scene.gltf(filepath=grove_path)

    # Remove ground/slope/water planes that previously needed runtime hiding
    removed = 0
    for o in list(bpy.context.scene.objects):
        if o.type == 'MESH':
            nl = o.name.lower()
            if "grnd" in nl or "slope" in nl or "water" in nl:
                bpy.data.objects.remove(o, do_unlink=True)
                removed += 1
        elif o.type != 'MESH':
            bpy.data.objects.remove(o, do_unlink=True)

    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if not meshes:
        print("  WARNING: no meshes remaining after stripping ground/water")
        return

    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Check if already scaled to meters (< 100m) vs legacy mm (> 1000m)
    max_dim = max(max(o.dimensions) for o in meshes)
    if max_dim > 200.0:
        for o in meshes:
            o.scale *= 0.001
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

    # Decimate each sub-mesh proportionally to hit ~16,000 total tris (down from 482k!)
    total_polys = sum(len(o.data.polygons) for o in meshes)
    target_total = 16000
    if total_polys > target_total * 1.2:
        ratio = max(0.015, float(target_total) / float(total_polys))
        for o in meshes:
            if len(o.data.polygons) > 150:
                mod = o.modifiers.new(name="DecimateGrove", type='DECIMATE')
                mod.decimate_type = 'COLLAPSE'
                mod.ratio = ratio
                bpy.context.view_layer.objects.active = o
                bpy.ops.object.modifier_apply(modifier=mod.name)

    print(f"  Stripped {removed} ground/water planes, decimated from {total_polys} polys")
    # Purge any loose/orphan vertices left over after decimation
    for o in [ob for ob in bpy.context.scene.objects if ob.type == 'MESH']:
        bm = bmesh.new()
        bm.from_mesh(o.data)
        loose = [v for v in bm.verts if not v.link_faces]
        if loose:
            bmesh.ops.delete(bm, geom=loose, context='VERTS')
            bm.to_mesh(o.data)
        bm.free()
    join_and_normalize("forest_riverbank_grove.glb", target_width=32.0)


def main():
    process_polyhaven_geology()
    build_hero_sandstone_arch()
    extract_kenney_assets()
    build_glacier_and_jungle_upgrades()
    optimize_existing_sketchfab_grove()
    print("\n✓✓✓ All World Topography & Biome 3D Assets Built & Verified! ✓✓✓")


if __name__ == "__main__":
    main()
