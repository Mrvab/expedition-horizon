"""
build_all_lowpoly_environment_assets.py
Comprehensive Blender 5.2.1 script to generate and export all low-poly environment assets
for Expedition Horizon:
- Trees: Tall Alpine Pine, Snowy Alpine Fir, Deciduous Birch, Tropical Palm, Rainforest Giant
- Rocks: Mountain Cliff Crag, Scree Boulder, River Mossy Rock, Glacier Ice Boulder, Glacier Ice Spire, Glowing Crystal, Trail Cairn, Canyon Sandstone Block
- Plants & Foliage: Multi-stem Fern, Flower Meadow Daisies, Clover Patch, Forest Toadstools, Desert Flowering Cactus, Desert Succulent, Savanna Thornbush, Tundra Frost Grass, Tundra Snowdrops
- Buildings & Landmarks: Log Cabin, Expedition Outpost, Mountain Lodge, Campsite Tent, Firewatch Lookout Tower, Observatory Radar, Stepped Pyramid Ruins, Crashed Bush Plane, Timber Bridge, Sandstone Arch
- Roadside Decor: Steel Guardrail, Curve Arrow Sign, Distance Sign, Camp Fence
"""

import bpy
import bmesh
import math
import os
import shutil
from mathutils import Vector, Matrix, Euler

OUTPUT_DIR = os.path.abspath("assets/models")
os.makedirs(OUTPUT_DIR, exist_ok=True)

SOURCE_FLORA = "/home/mino/gamePro/3dGames/3dopenworlddesignitr1/assets/flora"
SOURCE_TREES = "/home/mino/gamePro/3dGames/binuralBeats/assets"
SOURCE_BUILDINGS = "/home/mino/gamePro/3dGames/itdepends/godot_project/assets/models"
SOURCE_KENNEY = os.path.abspath("scratch/kenney_racing_kit/Models/GLTF format")

def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if not bpy.data.collections:
        col = bpy.data.collections.new("Scene Collection")
        bpy.context.scene.collection.children.link(col)

def create_pbr_material(name, base_color=(0.8, 0.8, 0.8, 1.0), roughness=0.7, metallic=0.0, emission=(0, 0, 0, 1), emission_strength=0.0):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs['Base Color'].default_value = base_color
    bsdf.inputs['Roughness'].default_value = roughness
    bsdf.inputs['Metallic'].default_value = metallic
    if emission_strength > 0:
        if 'Emission Color' in bsdf.inputs:
            bsdf.inputs['Emission Color'].default_value = emission
        elif 'Emission' in bsdf.inputs:
            bsdf.inputs['Emission'].default_value = emission
        if 'Emission Strength' in bsdf.inputs:
            bsdf.inputs['Emission Strength'].default_value = emission_strength
    return mat

def ground_and_finalize(filename, target_height=None, target_width=None, shade_flat=True):
    mesh_objs = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if not mesh_objs:
        print(f"Error: No mesh objects found for {filename}")
        return

    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    # Calculate bounding box
    min_z = 1e9
    max_z = -1e9
    max_dim_xy = 0.0
    for o in mesh_objs:
        for c in o.bound_box:
            world_c = o.matrix_world @ Vector(c)
            min_z = min(min_z, world_c.z)
            max_z = max(max_z, world_c.z)
            max_dim_xy = max(max_dim_xy, abs(world_c.x), abs(world_c.y))

    cur_h = max(0.01, max_z - min_z)

    # Scale if target_height specified
    scale_factor = 1.0
    if target_height is not None:
        scale_factor = target_height / cur_h
    elif target_width is not None and max_dim_xy > 0:
        scale_factor = target_width / (max_dim_xy * 2.0)

    if abs(scale_factor - 1.0) > 0.001:
        for o in bpy.context.scene.objects:
            if not o.parent:
                o.scale *= scale_factor
        bpy.ops.object.select_all(action='SELECT')
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    # Ground model so bottom is exactly at Z = 0
    min_z = 1e9
    for o in [o for o in bpy.context.scene.objects if o.type == 'MESH']:
        for c in o.bound_box:
            world_c = o.matrix_world @ Vector(c)
            min_z = min(min_z, world_c.z)

    for o in bpy.context.scene.objects:
        if not o.parent:
            o.location.z -= min_z
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    # Join all mesh objects into a single unified mesh so Godot MultiMesh gets the complete model
    remaining_meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if len(remaining_meshes) > 1:
        bpy.context.view_layer.objects.active = remaining_meshes[0]
        bpy.ops.object.select_all(action='DESELECT')
        for o in remaining_meshes:
            o.select_set(True)
        bpy.ops.object.join()

    # Ensure flat shading for low-poly look
    if shade_flat:
        for o in [o for o in bpy.context.scene.objects if o.type == 'MESH']:
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.shade_flat()

    output_path = os.path.join(OUTPUT_DIR, filename)
    bpy.ops.export_scene.gltf(
        filepath=output_path,
        export_format='GLB',
        use_selection=False,
        export_apply=True
    )
    print(f"✓ Exported {filename} -> {output_path}")

# ==============================================================================
# 1. ALPINE TREES
# ==============================================================================
def export_pine_tall():
    reset_scene()
    src = os.path.join(SOURCE_TREES, "models/pine_tall.glb")
    bpy.ops.import_scene.gltf(filepath=src)
    for mat in bpy.data.materials:
        if 'needles' in mat.name.lower():
            bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if bsdf:
                bsdf.inputs['Base Color'].default_value = (0.09, 0.35, 0.16, 1.0)
                bsdf.inputs['Roughness'].default_value = 0.65
        elif 'bark' in mat.name.lower():
            bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if bsdf:
                bsdf.inputs['Base Color'].default_value = (0.24, 0.16, 0.10, 1.0)
                bsdf.inputs['Roughness'].default_value = 0.90
    ground_and_finalize("tree_pine_tall.glb", target_height=18.0)

def export_pine_snowy():
    reset_scene()
    src = os.path.join(SOURCE_TREES, "models/fir_medium.glb")
    bpy.ops.import_scene.gltf(filepath=src)
    for mat in bpy.data.materials:
        if 'needles' in mat.name.lower():
            bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if bsdf:
                bsdf.inputs['Base Color'].default_value = (0.16, 0.32, 0.24, 1.0)
                bsdf.inputs['Roughness'].default_value = 0.50
        elif 'bark' in mat.name.lower():
            bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if bsdf:
                bsdf.inputs['Base Color'].default_value = (0.18, 0.14, 0.11, 1.0)
                bsdf.inputs['Roughness'].default_value = 0.90

    mat_snow = create_pbr_material("AlpineSnow", (0.94, 0.96, 0.99, 1.0), roughness=0.35, metallic=0.05)
    snow_tiers = [
        (4.2, 3.8, 0.6),
        (7.0, 3.0, 0.6),
        (9.6, 2.2, 0.5),
        (12.0, 1.5, 0.5),
        (14.2, 0.8, 0.4)
    ]
    for z, rad, h in snow_tiers:
        bpy.ops.mesh.primitive_cone_add(vertices=8, radius1=rad, depth=h, location=(0, 0, z))
        c = bpy.context.active_object
        c.data.materials.append(mat_snow)

    ground_and_finalize("tree_pine_snowy.glb", target_height=15.0)

def export_deciduous_birch():
    reset_scene()
    src = os.path.join(SOURCE_KENNEY, "treeLarge.glb")
    bpy.ops.import_scene.gltf(filepath=src)
    for mat in bpy.data.materials:
        if 'grass' in mat.name.lower() or 'leaves' in mat.name.lower():
            bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if bsdf:
                bsdf.inputs['Base Color'].default_value = (0.32, 0.68, 0.14, 1.0)
                bsdf.inputs['Roughness'].default_value = 0.60
        elif 'bark' in mat.name.lower():
            bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if bsdf:
                bsdf.inputs['Base Color'].default_value = (0.85, 0.82, 0.76, 1.0)
                bsdf.inputs['Roughness'].default_value = 0.75
    ground_and_finalize("tree_deciduous_birch.glb", target_height=11.0)

# ==============================================================================
# 2. TROPICAL & JUNGLE TREES
# ==============================================================================
def create_lowpoly_palm():
    reset_scene()
    mat_trunk = create_pbr_material("PalmTrunk", (0.42, 0.30, 0.18, 1.0), roughness=0.85)
    mat_leaves = create_pbr_material("PalmFrond", (0.12, 0.65, 0.18, 1.0), roughness=0.55)
    mat_coconut = create_pbr_material("Coconut", (0.28, 0.18, 0.08, 1.0), roughness=0.8)

    segments = 8
    cur_pos = Vector((0, 0, 0))
    for s in range(segments):
        t = float(s) / float(segments)
        lean_x = math.sin(t * 1.5) * 1.4
        seg_h = 1.25
        z_pos = s * seg_h + seg_h * 0.5
        rad = 0.52 - t * 0.22

        bpy.ops.mesh.primitive_cylinder_add(vertices=7, radius=rad, depth=seg_h * 1.05, location=(lean_x, 0, z_pos))
        cyl = bpy.context.active_object
        cyl.rotation_euler = Euler((0, math.radians(t * 12.0), 0), 'XYZ')
        cyl.data.materials.append(mat_trunk)
        cur_pos = Vector((lean_x, 0, z_pos + seg_h * 0.5))

    num_fronds = 9
    for i in range(num_fronds):
        ang = i * (math.tau / num_fronds)
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0))
        frond = bpy.context.active_object
        frond.scale = (0.42, 3.4, 0.06)
        frond.rotation_euler = Euler((math.radians(38), math.radians(12), ang), 'XYZ')
        frond.location = cur_pos + Vector((math.cos(ang) * 1.5, math.sin(ang) * 1.5, -0.6))
        frond.data.materials.append(mat_leaves)

    for i in range(5):
        ang = i * (math.tau / 5) + 0.35
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0))
        frond = bpy.context.active_object
        frond.scale = (0.35, 2.5, 0.05)
        frond.rotation_euler = Euler((math.radians(18), math.radians(8), ang), 'XYZ')
        frond.location = cur_pos + Vector((math.cos(ang) * 0.9, math.sin(ang) * 0.9, 0.4))
        frond.data.materials.append(mat_leaves)

    for i in range(4):
        c_ang = i * (math.tau / 4) + 0.2
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.24, location=cur_pos + Vector((math.cos(c_ang) * 0.35, math.sin(c_ang) * 0.35, -0.2)))
        coco = bpy.context.active_object
        coco.data.materials.append(mat_coconut)

    ground_and_finalize("tree_palm.glb", target_height=10.5)

def create_lowpoly_jungle_giant():
    reset_scene()
    mat_bark = create_pbr_material("JungleBark", (0.28, 0.20, 0.14, 1.0), roughness=0.88)
    mat_canopy = create_pbr_material("JungleCanopy", (0.08, 0.46, 0.16, 1.0), roughness=0.60)

    bpy.ops.mesh.primitive_cylinder_add(vertices=10, radius=1.35, depth=9.0, location=(0, 0, 4.5))
    trunk = bpy.context.active_object
    trunk.data.materials.append(mat_bark)

    for i in range(4):
        ang = i * (math.pi / 2) + 0.2
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(math.cos(ang) * 1.8, math.sin(ang) * 1.8, 1.4), rotation=(0, math.radians(24), ang))
        root = bpy.context.active_object
        root.scale = (0.5, 2.2, 2.8)
        root.data.materials.append(mat_bark)

    branch_offsets = [
        (math.radians(35), math.radians(10), 0.0, Vector((1.8, 0.6, 8.0))),
        (math.radians(30), math.radians(-15), 2.1, Vector((-1.6, 1.2, 8.2))),
        (math.radians(25), math.radians(20), 4.2, Vector((0.2, -1.9, 7.8))),
    ]
    for rx, ry, rz, loc in branch_offsets:
        bpy.ops.mesh.primitive_cylinder_add(vertices=7, radius=0.65, depth=4.2, location=loc, rotation=(rx, ry, rz))
        b = bpy.context.active_object
        b.data.materials.append(mat_bark)

    canopy_clusters = [
        (0.0, 0.0, 11.2, 4.6, 1.2, 0.65),
        (3.2, 1.2, 9.8, 3.8, 1.1, 0.60),
        (-2.8, 2.0, 9.5, 4.0, 1.15, 0.55),
        (0.8, -3.2, 9.2, 3.6, 1.05, 0.60),
        (-1.5, -2.4, 8.8, 3.2, 1.1, 0.58),
        (0.0, 0.0, 13.8, 3.2, 1.0, 0.70),
    ]
    for x, y, z, rad, sx, sz in canopy_clusters:
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=rad, location=(x, y, z))
        dome = bpy.context.active_object
        dome.scale = (sx, sx, sz)
        dome.data.materials.append(mat_canopy)

    ground_and_finalize("tree_jungle_giant.glb", target_height=18.5)

# ==============================================================================
# 3. ROCKS & GEOLOGY
# ==============================================================================
def export_mountain_cliff_rock():
    reset_scene()
    src = os.path.join(SOURCE_TREES, "rocks/rock 4.obj")
    bpy.ops.wm.obj_import(filepath=src)
    mat_granite = create_pbr_material("AlpineGranite", (0.38, 0.38, 0.40, 1.0), roughness=0.82, metallic=0.15)
    for o in bpy.context.scene.objects:
        if o.type == 'MESH':
            o.data.materials.clear()
            o.data.materials.append(mat_granite)
    ground_and_finalize("rock_mountain_cliff.glb", target_height=5.2)

def export_scree_boulder():
    reset_scene()
    src = os.path.join(SOURCE_TREES, "rocks/rock 2.obj")
    bpy.ops.wm.obj_import(filepath=src)
    mat_scree = create_pbr_material("ScreeRock", (0.45, 0.44, 0.42, 1.0), roughness=0.85, metallic=0.1)
    for o in bpy.context.scene.objects:
        if o.type == 'MESH':
            o.data.materials.clear()
            o.data.materials.append(mat_scree)
    ground_and_finalize("rock_scree_boulder.glb", target_width=3.2)

def export_mossy_river_rock():
    reset_scene()
    src = os.path.join(SOURCE_TREES, "models/lake_rock.glb")
    bpy.ops.import_scene.gltf(filepath=src)
    mat_rock = create_pbr_material("MossyRiverRock", (0.32, 0.34, 0.30, 1.0), roughness=0.75, metallic=0.08)
    mat_moss = create_pbr_material("RiverMossCap", (0.16, 0.48, 0.14, 1.0), roughness=0.92)

    for o in bpy.context.scene.objects:
        if o.type == 'MESH':
            o.data.materials.clear()
            o.data.materials.append(mat_rock)

    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=1.2, location=(0.1, 0.1, 0.75))
    moss = bpy.context.active_object
    moss.scale = (1.5, 1.2, 0.35)
    moss.data.materials.append(mat_moss)

    ground_and_finalize("rock_mossy.glb", target_width=2.8)

def export_canyon_sandstone_rock():
    reset_scene()
    src = os.path.join(SOURCE_TREES, "rocks/rock 3.obj")
    bpy.ops.wm.obj_import(filepath=src)
    mat_sandstone = create_pbr_material("CanyonRedRock", (0.76, 0.44, 0.26, 1.0), roughness=0.88, metallic=0.05)
    for o in bpy.context.scene.objects:
        if o.type == 'MESH':
            o.data.materials.clear()
            o.data.materials.append(mat_sandstone)
    ground_and_finalize("rock_canyon_sandstone.glb", target_height=4.5)

def export_trail_cairn():
    reset_scene()
    src = os.path.join(SOURCE_TREES, "rocks/rock.obj")
    mat_cairn = create_pbr_material("CairnGranite", (0.48, 0.46, 0.44, 1.0), roughness=0.85, metallic=0.1)

    radii = [0.95, 0.72, 0.52, 0.32]
    cur_z = 0.0
    for i, r in enumerate(radii):
        bpy.ops.wm.obj_import(filepath=src)
        stone = bpy.context.selected_objects[0]
        stone.data.materials.clear()
        stone.data.materials.append(mat_cairn)
        h = r * 0.75
        cur_z += h * 0.5
        stone.location = Vector((0, 0, cur_z))
        stone.scale = Vector((r, r * 0.85, h))
        stone.rotation_euler = Euler((math.radians(i * 37), math.radians(i * 23), math.radians(i * 71)), 'XYZ')
        cur_z += h * 0.5

    ground_and_finalize("cairn_stone.glb", target_height=2.2)

def create_glacier_ice_spire():
    reset_scene()
    mat_ice = create_pbr_material("GlacialIce", (0.55, 0.86, 0.98, 1.0), roughness=0.12, metallic=0.08, emission=(0.4, 0.82, 1.0, 1.0), emission_strength=1.8)

    bpy.ops.mesh.primitive_cone_add(vertices=6, radius1=1.4, depth=9.5, location=(0, 0, 4.75))
    spire1 = bpy.context.active_object
    spire1.rotation_euler = Euler((math.radians(5), math.radians(-4), 0), 'XYZ')
    spire1.data.materials.append(mat_ice)

    bpy.ops.mesh.primitive_cone_add(vertices=5, radius1=0.85, depth=5.8, location=(0.9, -0.7, 2.9))
    spire2 = bpy.context.active_object
    spire2.rotation_euler = Euler((math.radians(-14), math.radians(11), 0), 'XYZ')
    spire2.data.materials.append(mat_ice)

    bpy.ops.mesh.primitive_cone_add(vertices=5, radius1=0.6, depth=3.8, location=(-0.8, 0.6, 1.9))
    spire3 = bpy.context.active_object
    spire3.rotation_euler = Euler((math.radians(12), math.radians(-12), math.radians(45)), 'XYZ')
    spire3.data.materials.append(mat_ice)

    ground_and_finalize("ice_spire.glb", target_height=10.0)

def create_glacier_ice_boulder():
    reset_scene()
    mat_ice = create_pbr_material("GlacierChunk", (0.48, 0.80, 0.95, 1.0), roughness=0.18, metallic=0.05)

    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=1.8, location=(0, 0, 1.2))
    boulder = bpy.context.active_object
    boulder.scale = (1.8, 1.4, 0.95)
    boulder.data.materials.append(mat_ice)

    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1.2, location=(0.6, 0.4, 1.5))
    shelf = bpy.context.active_object
    shelf.scale = (1.2, 0.9, 0.45)
    shelf.data.materials.append(mat_ice)

    ground_and_finalize("ice_boulder.glb", target_width=3.6)

def create_glacier_crystal():
    reset_scene()
    mat_crystal = create_pbr_material("CrystalPrism", (0.35, 0.88, 1.0, 1.0), roughness=0.08, metallic=0.15, emission=(0.3, 0.9, 1.0, 1.0), emission_strength=3.5)

    offsets = [
        (0.0, 0.0, 1.4, 0.38, 2.8, 0, 0),
        (0.5, 0.35, 1.1, 0.28, 2.2, 16, 22),
        (-0.4, 0.3, 1.0, 0.25, 2.0, -18, -12),
        (0.15, -0.45, 1.2, 0.30, 2.4, 12, -26),
        (-0.3, -0.35, 0.85, 0.22, 1.7, -16, 18),
    ]
    for x, y, z, rad, depth, rx, ry in offsets:
        bpy.ops.mesh.primitive_cone_add(vertices=6, radius1=rad, depth=depth, location=(x, y, z))
        c = bpy.context.active_object
        c.rotation_euler = Euler((math.radians(rx), math.radians(ry), 0), 'XYZ')
        c.data.materials.append(mat_crystal)

    ground_and_finalize("glacier_crystal.glb", target_height=3.0)

# ==============================================================================
# 4. FLORA & GROUND PLANTS
# ==============================================================================
def copy_and_tune_flora(src_name, dst_name, target_dim=1.0):
    reset_scene()
    src = os.path.join(SOURCE_FLORA, src_name)
    bpy.ops.import_scene.gltf(filepath=src)
    ground_and_finalize(dst_name, target_height=target_dim)

# ==============================================================================
# 5. BUILDINGS & ARCHITECTURE
# ==============================================================================
def export_cabin():
    reset_scene()
    src = os.path.join(SOURCE_BUILDINGS, "building_house.glb")
    bpy.ops.import_scene.gltf(filepath=src)
    ground_and_finalize("building_cabin.glb", target_height=6.5)

def export_outpost():
    reset_scene()
    src = os.path.join(SOURCE_BUILDINGS, "building_market.glb")
    bpy.ops.import_scene.gltf(filepath=src)
    ground_and_finalize("building_outpost.glb", target_height=5.2)

def export_lodge():
    reset_scene()
    src = os.path.join(SOURCE_BUILDINGS, "building_tavern.glb")
    bpy.ops.import_scene.gltf(filepath=src)
    ground_and_finalize("building_lodge.glb", target_height=9.0)

def export_camp_tent():
    reset_scene()
    src = os.path.join(SOURCE_KENNEY, "tent.glb")
    bpy.ops.import_scene.gltf(filepath=src)
    for mat in bpy.data.materials:
        bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
        if bsdf:
            bsdf.inputs['Base Color'].default_value = (0.88, 0.44, 0.12, 1.0)
            bsdf.inputs['Roughness'].default_value = 0.70
    ground_and_finalize("building_camp_tent.glb", target_height=2.4)

def export_camp_fence():
    reset_scene()
    src = os.path.join(SOURCE_KENNEY, "fenceStraight.glb")
    bpy.ops.import_scene.gltf(filepath=src)
    for mat in bpy.data.materials:
        bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
        if bsdf:
            bsdf.inputs['Base Color'].default_value = (0.45, 0.35, 0.25, 1.0)
            bsdf.inputs['Roughness'].default_value = 0.85
    ground_and_finalize("camp_fence.glb", target_height=1.2)

# ==============================================================================
# 6. UPGRADED LANDMARKS
# ==============================================================================
def create_firewatch_tower():
    reset_scene()
    mat_wood = create_pbr_material("TowerTimber", (0.35, 0.24, 0.16, 1.0), roughness=0.88)
    mat_metal = create_pbr_material("TowerSteel", (0.22, 0.24, 0.26, 1.0), roughness=0.6, metallic=0.8)
    mat_glass = create_pbr_material("ObservationGlass", (0.12, 0.25, 0.35, 1.0), roughness=0.08, metallic=0.92)
    mat_roof = create_pbr_material("CabinRoof", (0.18, 0.32, 0.22, 1.0), roughness=0.65)

    H = 16.0
    for sx in [-1, 1]:
        for sy in [-1, 1]:
            b_x = sx * 2.8
            b_y = sy * 2.8
            t_x = sx * 2.0
            t_y = sy * 2.0
            bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=0.22, depth=H, location=((b_x + t_x) * 0.5, (b_y + t_y) * 0.5, H * 0.5))
            leg = bpy.context.active_object
            leg.data.materials.append(mat_wood)

    brace_levels = [4.0, 8.0, 12.0]
    for bz in brace_levels:
        t = bz / H
        w = (2.8 * (1.0 - t) + 2.0 * t) * 2.0
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, bz))
        frame = bpy.context.active_object
        frame.scale = (w, w, 0.25)
        frame.data.materials.append(mat_wood)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 15.2))
    deck = bpy.context.active_object
    deck.scale = (5.6, 5.6, 0.35)
    deck.data.materials.append(mat_wood)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 16.6))
    cab = bpy.context.active_object
    cab.scale = (4.0, 4.0, 2.4)
    cab.data.materials.append(mat_wood)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 16.9))
    win = bpy.context.active_object
    win.scale = (4.15, 4.15, 1.2)
    win.data.materials.append(mat_glass)

    bpy.ops.mesh.primitive_cone_add(vertices=4, radius1=3.5, depth=1.6, location=(0, 0, 18.5))
    roof = bpy.context.active_object
    roof.rotation_euler = Euler((0, 0, math.radians(45)), 'XYZ')
    roof.data.materials.append(mat_roof)

    ground_and_finalize("landmark_firewatch.glb", target_height=19.0)

def create_observatory_radar():
    reset_scene()
    mat_white = create_pbr_material("DomeWhite", (0.88, 0.90, 0.92, 1.0), roughness=0.35, metallic=0.15)
    mat_steel = create_pbr_material("RadarSteel", (0.28, 0.30, 0.34, 1.0), roughness=0.55, metallic=0.85)
    mat_beacon = create_pbr_material("RedBeacon", (1.0, 0.1, 0.1, 1.0), roughness=0.1, emission=(1.0, 0.1, 0.1, 1.0), emission_strength=8.0)

    bpy.ops.mesh.primitive_cylinder_add(vertices=8, radius=5.5, depth=4.0, location=(0, 0, 2.0))
    bunker = bpy.context.active_object
    bunker.data.materials.append(mat_white)

    bpy.ops.mesh.primitive_cylinder_add(vertices=12, radius=1.8, depth=2.5, location=(0, 0, 5.25))
    neck = bpy.context.active_object
    neck.data.materials.append(mat_steel)

    bpy.ops.mesh.primitive_cone_add(vertices=16, radius1=6.0, radius2=1.2, depth=2.4, location=(0, 0, 8.5))
    dish = bpy.context.active_object
    dish.rotation_euler = Euler((math.radians(35), math.radians(15), 0), 'XYZ')
    dish.data.materials.append(mat_white)

    bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=0.15, depth=3.2, location=(0.8, -1.2, 9.6))
    horn = bpy.context.active_object
    horn.rotation_euler = Euler((math.radians(35), math.radians(15), 0), 'XYZ')
    horn.data.materials.append(mat_steel)

    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.3, location=(1.2, -1.8, 10.8))
    beacon = bpy.context.active_object
    beacon.data.materials.append(mat_beacon)

    ground_and_finalize("landmark_radar.glb", target_height=14.5)

def create_temple_pyramid():
    reset_scene()
    mat_ancient = create_pbr_material("AncientBasalt", (0.34, 0.32, 0.28, 1.0), roughness=0.90)
    mat_moss = create_pbr_material("TempleOvergrowth", (0.16, 0.44, 0.14, 1.0), roughness=0.85)

    tiers = [
        (18.0, 2.5, 1.25),
        (14.0, 2.5, 3.75),
        (10.0, 2.5, 6.25),
        (6.5, 2.5, 8.75)
    ]
    for w, h, z in tiers:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, z))
        t = bpy.context.active_object
        t.scale = (w, w, h)
        t.data.materials.append(mat_ancient)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 11.2))
    shrine = bpy.context.active_object
    shrine.scale = (4.2, 4.2, 2.4)
    shrine.data.materials.append(mat_ancient)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -2.15, 10.8))
    door = bpy.context.active_object
    door.scale = (1.6, 0.4, 2.0)
    mat_void = create_pbr_material("TempleVoid", (0.05, 0.05, 0.05, 1.0), roughness=0.95)
    door.data.materials.append(mat_void)

    moss_locs = [(7.0, 7.0, 2.6), (-7.0, 6.0, 2.6), (5.0, -5.0, 5.1), (-4.0, 4.0, 7.6)]
    for mx, my, mz in moss_locs:
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1.4, location=(mx, my, mz))
        m = bpy.context.active_object
        m.scale = (1.3, 1.1, 0.4)
        m.data.materials.append(mat_moss)

    ground_and_finalize("landmark_pyramid.glb", target_height=13.0)

def create_natural_stone_arch():
    reset_scene()
    mat_sandstone = create_pbr_material("CanyonSandstone", (0.78, 0.46, 0.28, 1.0), roughness=0.88)

    bpy.ops.mesh.primitive_cylinder_add(vertices=7, radius=2.6, depth=11.0, location=(-7.2, 0, 5.5))
    p1 = bpy.context.active_object
    p1.rotation_euler = Euler((math.radians(4), math.radians(-5), math.radians(8)), 'XYZ')
    p1.data.materials.append(mat_sandstone)

    bpy.ops.mesh.primitive_cylinder_add(vertices=7, radius=2.6, depth=11.0, location=(7.2, 0, 5.5))
    p2 = bpy.context.active_object
    p2.rotation_euler = Euler((math.radians(-3), math.radians(6), math.radians(-7)), 'XYZ')
    p2.data.materials.append(mat_sandstone)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 11.2))
    lintel = bpy.context.active_object
    lintel.scale = (18.5, 4.2, 2.8)
    lintel.data.materials.append(mat_sandstone)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 13.0))
    crown = bpy.context.active_object
    crown.scale = (13.5, 3.2, 1.8)
    crown.data.materials.append(mat_sandstone)

    ground_and_finalize("landmark_arch.glb", target_height=14.0)

def main():
    print("=== Processing All Low-Poly Environment Assets ===")

    # Alpine Trees & Mountain Rocks
    export_pine_tall()
    export_pine_snowy()
    export_deciduous_birch()
    export_mountain_cliff_rock()
    export_scree_boulder()
    export_mossy_river_rock()
    export_canyon_sandstone_rock()
    export_trail_cairn()

    # Jungle Trees & Foliage
    create_lowpoly_palm()
    create_lowpoly_jungle_giant()

    # Glaciers
    create_glacier_ice_spire()
    create_glacier_ice_boulder()
    create_glacier_crystal()

    # Flora & Ground Plants
    copy_and_tune_flora("flora_forest_ferncluster.glb", "fern_bush.glb", target_dim=1.4)
    copy_and_tune_flora("flora_meadow_daisycluster.glb", "flower_meadow_cluster.glb", target_dim=1.2)
    copy_and_tune_flora("flora_meadow_cloverpatch.glb", "flora_meadow_clover.glb", target_dim=0.9)
    copy_and_tune_flora("flora_forest_toadstoolmushrooms.glb", "flora_forest_mushrooms.glb", target_dim=0.8)
    copy_and_tune_flora("flora_desert_floweringcactus.glb", "flora_desert_cactus.glb", target_dim=1.3)
    copy_and_tune_flora("flora_desert_succulentrosette.glb", "flora_desert_succulent.glb", target_dim=0.75)
    copy_and_tune_flora("flora_savanna_thornbush.glb", "flora_savanna_thornbush.glb", target_dim=1.6)
    copy_and_tune_flora("flora_tundra_frostgrass.glb", "flora_tundra_frostgrass.glb", target_dim=1.0)
    copy_and_tune_flora("flora_tundra_snowdropcluster.glb", "flora_tundra_snowdrops.glb", target_dim=0.8)
    copy_and_tune_flora("flora_forest_mosspillow.glb", "flora_moss_pillow.glb", target_dim=1.2)

    # Buildings & Campsite
    export_cabin()
    export_outpost()
    export_lodge()
    export_camp_tent()
    export_camp_fence()

    # Upgraded Landmarks
    create_firewatch_tower()
    create_observatory_radar()
    create_temple_pyramid()
    create_natural_stone_arch()

    print("\n✓✓✓ All Low-Poly Environment Assets Processed Successfully! ✓✓✓")

if __name__ == "__main__":
    main()
