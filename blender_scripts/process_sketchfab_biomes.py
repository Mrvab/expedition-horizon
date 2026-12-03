#!/usr/bin/env python3
"""
process_sketchfab_biomes.py

Production Blender 5.2.1 LTS processing pipeline for downloaded Sketchfab
biome & landmark models stored under scratch/sketchfab_biomes_raw/.

Features:
- Extracts single hero objects or specific named subsets from multi-asset Showcase packs
  (excluding author ground/water planes).
- Recenters scattered multi-cluster tufts (e.g. flowers_pack_2) into tight patches.
- Enforces matte PBR calibration (Metallic=0.0 on matte geometry, Roughness 0.86-0.90;
  crisp low roughness on arctic ice/crystal).
- Distinguishes true alpha-cutout foliage (blend_method='CLIP', backface culling off) from
  solid textures that carry unused alpha channels (unlinks Alpha & forces 'OPAQUE' to
  prevent depth-sorting glitches in Godot Forward+).
- Centers horizontal X/Y at origin, snaps min Z to 0.0, scales to planetary meters,
  applies flat low-poly shading where appropriate, and exports GLBs to assets/models/.
"""

import os
import json
import bpy
import numpy as np
from mathutils import Vector

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
RAW_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_biomes_raw")
OUT_DIR = os.path.join(WORKSPACE_DIR, "assets", "models")


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    col = bpy.data.collections.new("Scene Collection")
    bpy.context.scene.collection.children.link(col)


def image_has_cutout_alpha(img):
    if not img or img.size[0] == 0 or img.size[1] == 0:
        return False
    arr = np.array(img.pixels[:], dtype=np.float32).reshape((-1, 4))
    trans_ratio = float((arr[:, 3] < 0.90).mean())
    return trans_ratio > 0.02


def sanitize_materials(is_ice=False, keep_flat_foliage_bright=False):
    for mat in bpy.data.materials:
        if not mat:
            continue
        is_glass = "glass" in mat.name.lower()
        uses_alpha_cutout = False

        if mat.use_nodes:
            nt = mat.node_tree
            bsdf = next((n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED'), None)
            if bsdf:
                bsdf.inputs['Metallic'].default_value = 0.05 if is_ice else 0.0
                if is_ice:
                    bsdf.inputs['Roughness'].default_value = 0.24
                elif is_glass:
                    bsdf.inputs['Roughness'].default_value = 0.14
                    bsdf.inputs['Base Color'].default_value = (0.12, 0.20, 0.26, 1.0)
                else:
                    # Only bump roughness if no roughness map is linked
                    if not bsdf.inputs['Roughness'].is_linked:
                        bsdf.inputs['Roughness'].default_value = max(0.84, bsdf.inputs['Roughness'].default_value)

                if 'Specular IOR Level' in bsdf.inputs:
                    bsdf.inputs['Specular IOR Level'].default_value = 0.45 if is_ice else 0.18

                # Inspect Base Color texture for real cutout alpha
                if bsdf.inputs['Base Color'].is_linked:
                    src_node = bsdf.inputs['Base Color'].links[0].from_node
                    if src_node.type == 'TEX_IMAGE' and src_node.image:
                        if image_has_cutout_alpha(src_node.image):
                            uses_alpha_cutout = True
                            if not bsdf.inputs['Alpha'].is_linked:
                                nt.links.new(src_node.outputs['Alpha'], bsdf.inputs['Alpha'])
                        if keep_flat_foliage_bright:
                            # Mild lift if cutout margins appear dark in mipmaps
                            pass

                if not uses_alpha_cutout and bsdf.inputs['Alpha'].is_linked:
                    for lk in list(bsdf.inputs['Alpha'].links):
                        nt.links.remove(lk)
                if not uses_alpha_cutout:
                    bsdf.inputs['Alpha'].default_value = 1.0

                if not is_ice and 'Emission Strength' in bsdf.inputs:
                    bsdf.inputs['Emission Strength'].default_value = 0.0
                    if 'Emission Color' in bsdf.inputs and bsdf.inputs['Emission Color'].is_linked:
                        for lk in list(bsdf.inputs['Emission Color'].links):
                            nt.links.remove(lk)

        if uses_alpha_cutout:
            mat.blend_method = 'CLIP'
            if hasattr(mat, 'alpha_threshold'):
                mat.alpha_threshold = 0.42
            mat.use_backface_culling = False
        else:
            mat.blend_method = 'OPAQUE'
            mat.use_backface_culling = not keep_flat_foliage_bright


def compute_bounds(obj):
    pts = [obj.matrix_world @ Vector(v.co) for v in obj.data.vertices]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return mn, mx


def tint_material_texture(mat_name_sub, rgb_mult=(1.0, 1.0, 1.0), rgb_add=(0.0, 0.0, 0.0)):
    for mat in bpy.data.materials:
        if not mat or not mat.use_nodes:
            continue
        if mat_name_sub.lower() not in mat.name.lower():
            continue
        bsdf = next((n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'), None)
        if bsdf and bsdf.inputs['Base Color'].is_linked:
            src = bsdf.inputs['Base Color'].links[0].from_node
            if src.type == 'TEX_IMAGE' and src.image and src.image.size[0] > 0:
                arr = np.array(src.image.pixels[:], dtype=np.float32).reshape((-1, 4))
                arr[:, 0] = np.clip(arr[:, 0] * rgb_mult[0] + rgb_add[0], 0.0, 1.0)
                arr[:, 1] = np.clip(arr[:, 1] * rgb_mult[1] + rgb_add[1], 0.0, 1.0)
                arr[:, 2] = np.clip(arr[:, 2] * rgb_mult[2] + rgb_add[2], 0.0, 1.0)
                src.image.pixels.foreach_set(arr.ravel())
                src.image.pack()


def process_spec(
    raw_rel,
    out_glb,
    target_h=None,
    target_w=None,
    exact_names=None,
    prefix_match=None,
    exclude_substrings=("ground", "water", "plane_0", "backdrop", "floor"),
    recluster_subs=False,
    decimate_tris=None,
    flat_shade=True,
    is_ice=False,
    is_foliage=False,
    rot_euler_deg=None,
    clip_min_z=None,
    remap_material=None,
    tint_mat=None,
):
    raw_path = os.path.join(RAW_DIR, raw_rel)
    if not os.path.exists(raw_path):
        print(f"SKIP missing {raw_rel}")
        return False

    reset_scene()
    bpy.ops.import_scene.gltf(filepath=raw_path)

    # Detach parenting preserving world transforms
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')

    # Filter meshes cleanly
    kept = []
    for o in list(bpy.data.objects):
        if o.type != 'MESH':
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        nl = o.name.lower()
        if exclude_substrings and any(ex in nl for ex in exclude_substrings):
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        if exact_names is not None and o.name not in exact_names:
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        if prefix_match is not None and not o.name.startswith(prefix_match):
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        kept.append(o)

    if not kept:
        print(f"WARNING {raw_rel} -> {out_glb}: no meshes matched filters!")
        return False

    # Apply existing world transforms per mesh
    for o in kept:
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.select_all(action='DESELECT')
        o.select_set(True)
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Optionally re-cluster disconnected tufts (like flowers_pack_2) to origin
    if recluster_subs and len(kept) > 1:
        offsets = [(0.0, 0.0), (0.32, -0.24), (-0.28, 0.22), (-0.20, -0.32), (0.25, 0.28)]
        # Find reference scale from first tuft
        mn0, mx0 = compute_bounds(kept[0])
        base_span = max(0.001, (mx0 - mn0).z)
        for idx, o in enumerate(kept):
            mn, mx = compute_bounds(o)
            ctr = (mn + mx) * 0.5
            ox, oy = offsets[idx % len(offsets)]
            o.location -= Vector((ctr.x, ctr.y, mn.z))
            o.location += Vector((ox * base_span, oy * base_span, 0.0))
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.select_all(action='DESELECT')
            o.select_set(True)
            bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    # Join selected objects into single GPU-instanced mesh
    bpy.ops.object.select_all(action='DESELECT')
    for o in kept:
        o.select_set(True)
    bpy.context.view_layer.objects.active = kept[0]
    if len(kept) > 1:
        bpy.ops.object.join()

    obj = bpy.context.active_object
    if rot_euler_deg:
        import math
        obj.rotation_euler = (
            math.radians(rot_euler_deg[0]),
            math.radians(rot_euler_deg[1]),
            math.radians(rot_euler_deg[2]),
        )
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=False)

    if decimate_tris and len(obj.data.polygons) > decimate_tris:
        ratio = max(0.05, float(decimate_tris) / float(len(obj.data.polygons)))
        mod = obj.modifiers.new(name="DecimateSketchfab", type='DECIMATE')
        mod.decimate_type = 'COLLAPSE'
        mod.ratio = ratio
        mod.use_collapse_triangulate = True
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=mod.name)

    if clip_min_z is not None:
        for v in obj.data.vertices:
            if v.co.z < clip_min_z:
                v.co.z = clip_min_z

    if remap_material is not None:
        old_name, new_name = remap_material
        new_mat = bpy.data.materials.get(new_name)
        if new_mat and obj.data.materials:
            for idx, m in enumerate(obj.data.materials):
                if m and m.name == old_name:
                    obj.data.materials[idx] = new_mat

    mn, mx = compute_bounds(obj)
    sz = mx - mn
    sf = 1.0
    if target_h and sz.z > 0.0001:
        sf = target_h / sz.z
    elif target_w and max(sz.x, sz.y) > 0.0001:
        sf = target_w / max(sz.x, sz.y)

    obj.scale *= sf
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

    mn, mx = compute_bounds(obj)
    obj.location -= Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, mn.z))
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    if flat_shade:
        bpy.ops.object.shade_flat()

    sanitize_materials(is_ice=is_ice, keep_flat_foliage_bright=is_foliage)
    if tint_mat is not None:
        sub, mult, add = tint_mat
        tint_material_texture(sub, mult, add)

    out_path = os.path.join(OUT_DIR, out_glb)
    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format='GLB',
        use_selection=True,
        export_apply=True,
    )
    mn, mx = compute_bounds(obj)
    fsz = mx - mn
    print(f"✓ Exported {out_glb:30s} | tris={len(obj.data.polygons):5d} | dims=({fsz.x:.2f},{fsz.y:.2f},{fsz.z:.2f}) | z_min={mn.z:.3f}")
    return True


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    print("\n=== Processing Authenticated Sketchfab Biome & Landmark Models ===")

    specs = [
        # --- Landmarks & Structural Relics ---
        dict(raw_rel="watch_tower/watch_tower.glb", out_glb="landmark_firewatch.glb", target_h=19.2, exclude_substrings=(), flat_shade=False),
        dict(raw_rel="wooden_log_cabin/wooden_log_cabin.glb", out_glb="building_cabin.glb", target_h=6.5, exclude_substrings=(), flat_shade=False),
        dict(raw_rel="snowy_chalet_cabin/snowy_chalet_cabin.glb", out_glb="building_lodge.glb", target_h=8.8, exclude_substrings=(), decimate_tris=9000, flat_shade=False),
        dict(raw_rel="stone_bridge/stone_bridge.glb", out_glb="landmark_bridge.glb", target_w=14.0, exclude_substrings=(), flat_shade=True),
        dict(raw_rel="stone_arch/stone_arch.glb", out_glb="ruin_stone_arch.glb", target_h=7.5, exclude_substrings=(), flat_shade=True),

        # --- Alpine Trees ---
        dict(raw_rel="pine_trees_pack/pine_trees_pack.glb", out_glb="tree_pine_tall.glb", target_h=18.0,
             exact_names={"Tree_Pine_T2_Tree_Pine_0"}, flat_shade=False, is_foliage=True),
        dict(raw_rel="pine_trees_pack/pine_trees_pack.glb", out_glb="tree_pine_sketchfab.glb", target_h=14.5,
             exact_names={"Tree_Pine_T1_Tree_Pine_0"}, flat_shade=False, is_foliage=True),
        dict(raw_rel="pine_trees_pack/pine_trees_pack.glb", out_glb="tree_pine_detailed.glb", target_h=12.5,
             exact_names={"Tree_Pine_T3_Tree_Pine_0"}, flat_shade=False, is_foliage=True),
        dict(raw_rel="snowy_pine_ps1/snowy_pine_ps1.glb", out_glb="tree_pine_round.glb", target_h=11.0,
             exact_names={"Tree_Pine_Snowy_T1_Tree_Pine_Snowy_0"}, flat_shade=False, is_foliage=True),
        dict(raw_rel="snowy_pine_ps1/snowy_pine_ps1.glb", out_glb="tree_pine_snowy.glb", target_h=16.5,
             exact_names={"Tree_Pine_Snowy_T2_Tree_Pine_Snowy_0"}, flat_shade=False, is_foliage=True),
        dict(raw_rel="birch_trees_pack/birch_trees_pack.glb", out_glb="tree_deciduous_birch.glb", target_h=11.0,
             exact_names={"Tree_Birch_T1_Tree_Birch_0"}, flat_shade=False, is_foliage=True),

        # --- Tropical Canopy, Palms & Understory Flora ---
        dict(raw_rel="tropical_huge_tree/tropical_huge_tree.glb", out_glb="tree_jungle_giant.glb", target_h=14.0,
             flat_shade=True, is_foliage=True),
        dict(raw_rel="low_poly_palms_pack/low_poly_palms_pack.glb", out_glb="tree_palm.glb", target_h=11.2,
             prefix_match="Palm 1", exclude_substrings=("plane_0", "ground"), flat_shade=False, is_foliage=True),
        dict(raw_rel="low_poly_palms_pack/low_poly_palms_pack.glb", out_glb="tree_palm_bend.glb", target_h=9.6,
             prefix_match="Palm 4", exclude_substrings=("plane_0", "ground"), flat_shade=False, is_foliage=True),
        dict(raw_rel="bush_lemed/bush_lemed.glb", out_glb="bush_jungle.glb", target_h=1.25,
             flat_shade=False, is_foliage=True),
        dict(raw_rel="low_poly_fern/low_poly_fern.glb", out_glb="fern_bush.glb", target_h=1.40,
             flat_shade=False, is_foliage=True),
        dict(raw_rel="low_poly_mushroom/low_poly_mushroom.glb", out_glb="flora_forest_mushrooms.glb", target_h=0.85,
             flat_shade=True),
        dict(raw_rel="flowers_pack_2/flowers_pack_2.glb", out_glb="flower_meadow_cluster.glb", target_h=1.15,
             exclude_substrings=(), recluster_subs=True, flat_shade=False, is_foliage=True),
        dict(raw_rel="clover_grass/clover_grass.glb", out_glb="flora_meadow_clover.glb", target_w=1.20,
             flat_shade=False, is_foliage=True),
        dict(raw_rel="grass_pack_lp/grass_pack_lp.glb", out_glb="flora_grass_tuft.glb", target_h=0.58,
             exact_names={"green-material.001"}, flat_shade=False, is_foliage=True),
        dict(raw_rel="water_lily_mariia/water_lily_mariia.glb", out_glb="water_lily.glb", target_w=2.4,
             exclude_substrings=(), flat_shade=False, is_foliage=True, clip_min_z=-0.04),
        dict(raw_rel="log_and_stump/log_and_stump.glb", out_glb="fallen_log.glb", target_w=3.0,
             exact_names={"Object_13"}, flat_shade=True, is_foliage=True),
        dict(raw_rel="log_and_stump/log_and_stump.glb", out_glb="tree_stump.glb", target_w=1.8,
             exact_names={"Object_9"}, flat_shade=True, is_foliage=True),

        # --- Savanna, Foothills & Desert Flora ---
        dict(raw_rel="savanna_tree_euc/savanna_tree_euc.glb", out_glb="tree_savanna_plateau.glb", target_h=11.0,
             flat_shade=True, is_foliage=False),
        dict(raw_rel="stylized_lowpoly_trees/stylized_lowpoly_trees.glb", out_glb="tree_autumn_oak.glb", target_h=9.5,
             exact_names={"0", "Cube.006_tree body_0"}, flat_shade=True, is_foliage=False),
        dict(raw_rel="cactus/cactus.glb", out_glb="flora_desert_cactus.glb", target_h=2.2, flat_shade=False),
        dict(raw_rel="cactus_pack/cactus_pack.glb", out_glb="flora_cactus_cluster.glb", target_h=1.6,
             prefix_match="cactus_5", flat_shade=False),
        dict(raw_rel="agave_plant/agave_plant.glb", out_glb="flora_desert_succulent.glb", target_h=0.85,
             flat_shade=True, is_foliage=False),
        dict(raw_rel="dry_bush_marishka/dry_bush_marishka.glb", out_glb="flora_savanna_thornbush.glb", target_h=1.35,
             exact_names={"Object_4"}, flat_shade=True, is_foliage=False),
        dict(raw_rel="canyon_desert_block/canyon_desert_block.glb", out_glb="rock_canyon_sandstone.glb", target_h=5.0, flat_shade=True),
        dict(raw_rel="white_sandstone/white_sandstone.glb", out_glb="rock_desert_spire.glb", target_h=6.2, flat_shade=True),

        # --- Mountain & Alpine Rocks ---
        dict(raw_rel="rock_consul/rock_consul.glb", out_glb="rock_scree_boulder.glb", target_w=3.0, flat_shade=True),
        dict(raw_rel="realistic_lowpoly_rocks/realistic_lowpoly_rocks.glb", out_glb="rock_mountain_cliff.glb", target_h=5.4,
             exact_names={"SM_LittleRock_04_M_LittleRock_04_0"}, decimate_tris=520, flat_shade=True),

        # --- Arctic Glacier, Crystal & Tundra Flora ---
        dict(raw_rel="iceberg/iceberg.glb", out_glb="ice_boulder.glb", target_w=4.2,
             exact_names={"iceberg.002_iceberg_0"}, flat_shade=True, is_ice=True),
        dict(raw_rel="crystal_gameready/crystal_gameready.glb", out_glb="glacier_crystal.glb", target_h=3.0,
             flat_shade=True, is_ice=True),
        dict(raw_rel="grass_pack_lp/grass_pack_lp.glb", out_glb="flora_tundra_frostgrass.glb", target_h=0.68,
             exact_names={"mid-material.001"}, flat_shade=False, is_foliage=True),
        dict(raw_rel="snowdrop_pack_lolipop/scene.gltf", out_glb="flora_tundra_snowdrops.glb", target_h=0.62,
             exact_names={"snowdrop_group_3_LOD1_Snowdrop_2048_0"}, flat_shade=False, is_foliage=True,
             remap_material=("Snowdrop_2048", "Snowdrop_512")),
    ]

    ok = 0
    for s in specs:
        if process_spec(**s):
            ok += 1
    print(f"\nDone. Exported {ok}/{len(specs)} Sketchfab biome/landmark GLBs to {OUT_DIR}.")


if __name__ == "__main__":
    main()
