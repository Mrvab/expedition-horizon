"""
generate_lowpoly_world_assets.py
Generates clean, stunning, flat-shaded low-poly assets for Expedition Horizon
using Blender 5.2.1 LTS.
All models have shade_flat, optimized polygon counts, rich harmonious palettes,
and accurate orientation for Godot (Front is -Z in Godot, -Y in Blender).
"""

import bpy
import bmesh
import math
import os
import random
from mathutils import Vector, Matrix, Euler

OUTPUT_DIR = os.path.abspath("assets/models")
os.makedirs(OUTPUT_DIR, exist_ok=True)

def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if not bpy.data.collections:
        col = bpy.data.collections.new("Scene Collection")
        bpy.context.scene.collection.children.link(col)

def create_mat(name, color, roughness=0.85, metallic=0.0, emission=None, emission_strength=1.0):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs['Base Color'].default_value = color
    bsdf.inputs['Roughness'].default_value = roughness
    bsdf.inputs['Metallic'].default_value = metallic
    if emission:
        if 'Emission Color' in bsdf.inputs:
            bsdf.inputs['Emission Color'].default_value = emission
        elif 'Emission' in bsdf.inputs:
            bsdf.inputs['Emission'].default_value = emission
        if 'Emission Strength' in bsdf.inputs:
            bsdf.inputs['Emission Strength'].default_value = emission_strength
    return mat

def finalize_and_export(filename, object_name):
    # Ensure all objects are flat shaded (iconic low poly aesthetic)
    for obj in bpy.context.scene.objects:
        if obj.type == 'MESH':
            bpy.context.view_layer.objects.active = obj
            bpy.ops.object.shade_flat()

    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    
    if len(bpy.context.selected_objects) > 1:
        bpy.context.view_layer.objects.active = bpy.context.selected_objects[0]
        bpy.ops.object.join()
        
    main_obj = bpy.context.active_object
    main_obj.name = object_name
    
    # Ensure flat shading after join
    bpy.ops.object.shade_flat()

    filepath = os.path.join(OUTPUT_DIR, filename)
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format='GLB',
        use_selection=False,
        export_apply=True
    )
    print(f"Exported: {filepath}")

# ==============================================================================
# 1. LOW-POLY ALPINE PINE TREE
# ==============================================================================
def create_lowpoly_pine():
    reset_scene()
    mat_trunk = create_mat("PineTrunk", (0.32, 0.22, 0.14, 1.0), roughness=0.9)
    mat_foliage = create_mat("PineFoliage", (0.16, 0.45, 0.22, 1.0), roughness=0.75) # Rich alpine forest green

    # Trunk (6-sided cylinder)
    bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=0.32, depth=7.5, location=(0, 0, 3.75))
    trunk = bpy.context.active_object
    trunk.data.materials.append(mat_trunk)

    # Foliage tiers (staggered 7-sided cones with slight random yaw for organic faceted silhouette)
    tiers = [
        (2.6, 2.5, 2.2, 0.0),
        (4.0, 2.1, 2.0, 0.4),
        (5.3, 1.7, 1.8, 0.8),
        (6.5, 1.3, 1.6, 0.2),
        (7.6, 0.8, 1.5, 0.6)
    ]
    for z, r, h, yaw in tiers:
        bpy.ops.mesh.primitive_cone_add(vertices=7, radius1=r, depth=h, location=(0, 0, z), rotation=(0, 0, yaw))
        cone = bpy.context.active_object
        cone.data.materials.append(mat_foliage)

    finalize_and_export("tree_pine_tall.glb", "Tree_Pine_Tall")

# ==============================================================================
# 2. LOW-POLY SNOWY ALPINE PINE TREE
# ==============================================================================
def create_lowpoly_snowy_pine():
    reset_scene()
    mat_trunk = create_mat("PineTrunk", (0.28, 0.20, 0.14, 1.0), roughness=0.9)
    mat_foliage = create_mat("PineFoliageDark", (0.12, 0.35, 0.20, 1.0), roughness=0.75)
    mat_snow = create_mat("PineSnow", (0.92, 0.95, 0.98, 1.0), roughness=0.4)

    bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=0.32, depth=7.5, location=(0, 0, 3.75))
    trunk = bpy.context.active_object
    trunk.data.materials.append(mat_trunk)

    tiers = [
        (2.6, 2.5, 2.2, 0.0),
        (4.0, 2.1, 2.0, 0.4),
        (5.3, 1.7, 1.8, 0.8),
        (6.5, 1.3, 1.6, 0.2),
        (7.6, 0.8, 1.5, 0.6)
    ]
    for z, r, h, yaw in tiers:
        # Green foliage layer
        bpy.ops.mesh.primitive_cone_add(vertices=7, radius1=r, depth=h, location=(0, 0, z), rotation=(0, 0, yaw))
        cone = bpy.context.active_object
        cone.data.materials.append(mat_foliage)

        # Faceted snow cap on top of each tier
        bpy.ops.mesh.primitive_cone_add(vertices=7, radius1=r * 0.95, depth=h * 0.42, location=(0, 0, z + h * 0.28), rotation=(0, 0, yaw + 0.15))
        snow = bpy.context.active_object
        snow.data.materials.append(mat_snow)

    finalize_and_export("tree_pine_snowy.glb", "Tree_Pine_Snowy")

# ==============================================================================
# 3. LOW-POLY TROPICAL PALM TREE
# ==============================================================================
def create_lowpoly_palm():
    reset_scene()
    mat_trunk = create_mat("PalmTrunk", (0.48, 0.35, 0.22, 1.0), roughness=0.85)
    mat_leaves = create_mat("PalmFrond", (0.22, 0.62, 0.18, 1.0), roughness=0.6)
    mat_coconut = create_mat("Coconut", (0.32, 0.20, 0.12, 1.0), roughness=0.8)

    # Curved segmented trunk (6 segments, 5-sided cylinders)
    cur_loc = Vector((0, 0, 0))
    height_step = 1.05
    for s in range(6):
        curve_x = math.sin(s * 0.35) * 0.18 * (s + 0.8)
        cur_loc = Vector((curve_x, 0, (s + 0.5) * height_step))
        radius = 0.38 - (s * 0.035)
        bpy.ops.mesh.primitive_cylinder_add(vertices=5, radius=radius, depth=height_step * 1.08, location=cur_loc, rotation=(0, math.radians(s * 4.5), 0))
        seg = bpy.context.active_object
        seg.data.materials.append(mat_trunk)

    top_pos = cur_loc + Vector((0, 0, height_step * 0.5))

    # Low-poly stylized palm fronds (folded angular leaf slabs)
    num_fronds = 8
    for i in range(num_fronds):
        angle = i * (2 * math.pi / num_fronds)
        droop = math.radians(28 + (i % 2) * 10)
        
        # Frond spine / stem
        frond_dir = Vector((math.cos(angle), math.sin(angle), 0))
        leaf_center = top_pos + frond_dir * 1.3 - Vector((0, 0, 0.45))
        
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=leaf_center)
        frond = bpy.context.active_object
        frond.scale = (0.42, 2.4, 0.05)
        frond.rotation_euler = Euler((droop * math.sin(angle), -droop * math.cos(angle), angle), 'XYZ')
        frond.data.materials.append(mat_leaves)

    # Cluster of coconuts
    for i in range(3):
        c_ang = i * (2 * math.pi / 3) + 0.3
        c_pos = top_pos + Vector((math.cos(c_ang) * 0.28, math.sin(c_ang) * 0.28, -0.22))
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.20, location=c_pos)
        coco = bpy.context.active_object
        coco.data.materials.append(mat_coconut)

    finalize_and_export("tree_palm.glb", "Tree_Palm")

# ==============================================================================
# 4. LOW-POLY JUNGLE GIANT CANOPY TREE
# ==============================================================================
def create_lowpoly_jungle_giant():
    reset_scene()
    mat_bark = create_mat("JungleBark", (0.36, 0.25, 0.16, 1.0), roughness=0.9)
    mat_foliage_top = create_mat("JungleCanopyLight", (0.28, 0.65, 0.20, 1.0), roughness=0.7)
    mat_foliage_bot = create_mat("JungleCanopyDark", (0.16, 0.48, 0.16, 1.0), roughness=0.75)

    # Sturdy faceted trunk (7-sided)
    bpy.ops.mesh.primitive_cylinder_add(vertices=7, radius=1.05, depth=6.5, location=(0, 0, 3.25))
    trunk = bpy.context.active_object
    trunk.data.materials.append(mat_bark)

    # Buttress roots (4 low-poly angled wedges)
    for i in range(4):
        ang = i * (math.pi / 2) + 0.3
        root_pos = Vector((math.cos(ang) * 1.4, math.sin(ang) * 1.4, 1.0))
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=root_pos, rotation=(0, math.radians(24), ang))
        root = bpy.context.active_object
        root.scale = (0.45, 1.9, 1.6)
        root.data.materials.append(mat_bark)

    # Multi-domed faceted foliage cloud clumps (subdivision 1 icospheres = glorious low-poly facets!)
    canopy_clusters = [
        (0.0, 0.0, 7.2, 3.4, mat_foliage_top),
        (2.2, 1.0, 6.4, 2.6, mat_foliage_bot),
        (-2.0, 1.3, 6.2, 2.7, mat_foliage_top),
        (0.6, -2.4, 6.0, 2.8, mat_foliage_bot),
        (-1.2, -1.8, 6.8, 2.3, mat_foliage_top),
        (0.0, 0.0, 9.2, 2.4, mat_foliage_top)
    ]
    for x, y, z, rad, m in canopy_clusters:
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=rad, location=(x, y, z))
        dome = bpy.context.active_object
        dome.scale = (1.1, 1.1, 0.72)
        dome.data.materials.append(m)

    finalize_and_export("tree_jungle_giant.glb", "Tree_Jungle_Giant")

# ==============================================================================
# 5. LOW-POLY BUSH & FERN
# ==============================================================================
def create_lowpoly_fern_bush():
    reset_scene()
    mat_fern = create_mat("FernGreen", (0.26, 0.68, 0.22, 1.0), roughness=0.6)
    mat_flower = create_mat("FernFlower", (0.95, 0.42, 0.28, 1.0), roughness=0.5)

    # Clustered low-poly faceted fern fronds radiating from base
    num_fronds = 7
    for i in range(num_fronds):
        ang = i * (2 * math.pi / num_fronds)
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(math.cos(ang) * 0.75, math.sin(ang) * 0.75, 0.45))
        frond = bpy.context.active_object
        frond.scale = (0.28, 1.4, 0.06)
        frond.rotation_euler = Euler((math.radians(35) * math.sin(ang), -math.radians(35) * math.cos(ang), ang), 'XYZ')
        frond.data.materials.append(mat_fern)

    # Central low-poly foliage puff
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.65, location=(0, 0, 0.5))
    center = bpy.context.active_object
    center.scale = (1.0, 1.0, 0.7)
    center.data.materials.append(mat_fern)

    # Colorful tropical flower bud
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.22, location=(0, 0, 0.95))
    flower = bpy.context.active_object
    flower.data.materials.append(mat_flower)

    finalize_and_export("fern_bush.glb", "Fern_Bush")

# ==============================================================================
# 6. LOW-POLY BOULDERS & ROCKS (MOSSY & MOUNTAIN)
# ==============================================================================
def create_lowpoly_rocks():
    # A. Mossy Lowland Boulder
    reset_scene()
    mat_rock = create_mat("MossyRockStone", (0.42, 0.40, 0.38, 1.0), roughness=0.88)
    mat_moss = create_mat("MossTop", (0.28, 0.58, 0.20, 1.0), roughness=0.85)

    # Main rock: icosphere subdivision 1 (20 triangular facets!)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1.6, location=(0, 0, 1.0))
    rock = bpy.context.active_object
    rock.scale = (1.3, 1.7, 1.1)
    rock.rotation_euler = Euler((0.3, 0.4, 0.2), 'XYZ')
    rock.data.materials.append(mat_rock)

    # Side rock chunk
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1.0, location=(1.1, 0.6, 0.7))
    shard = bpy.context.active_object
    shard.scale = (1.2, 1.0, 0.8)
    shard.data.materials.append(mat_rock)

    # Stylized moss cap facet
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1.3, location=(0.1, 0.1, 1.45))
    moss = bpy.context.active_object
    moss.scale = (1.1, 1.4, 0.45)
    moss.data.materials.append(mat_moss)

    finalize_and_export("rock_mossy.glb", "Rock_Mossy")

    # B. Sharp Mountain Granite Rock
    reset_scene()
    mat_granite = create_mat("GraniteSlate", (0.45, 0.48, 0.52, 1.0), roughness=0.85)
    mat_dark_shale = create_mat("ShaleDark", (0.30, 0.32, 0.36, 1.0), roughness=0.90)

    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1.8, location=(0, 0, 1.2))
    mtn = bpy.context.active_object
    mtn.scale = (1.4, 2.2, 1.3)
    mtn.rotation_euler = Euler((math.radians(22), math.radians(35), math.radians(15)), 'XYZ')
    mtn.data.materials.append(mat_granite)

    bpy.ops.mesh.primitive_cube_add(size=1.8, location=(0.9, 0.5, 1.5), rotation=(0.4, -0.3, 0.8))
    shard2 = bpy.context.active_object
    shard2.scale = (0.9, 1.3, 1.1)
    shard2.data.materials.append(mat_dark_shale)

    finalize_and_export("rock_mountain_cliff.glb", "Rock_Mountain_Cliff")

    # C. Cairn Trail Stones
    reset_scene()
    mat_cairn = create_mat("CairnStone", (0.52, 0.50, 0.46, 1.0), roughness=0.8)
    radii = [(0.65, 0.35), (0.48, 0.70), (0.36, 1.0), (0.24, 1.25)]
    for r, z in radii:
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=r, location=(0, 0, z))
        st = bpy.context.active_object
        st.scale = (1.2, 1.1, 0.55)
        st.rotation_euler = Euler((0.1 * z, 0.3 * z, 0.5 * z), 'XYZ')
        st.data.materials.append(mat_cairn)

    finalize_and_export("cairn_stone.glb", "Cairn_Stone")

# ==============================================================================
# 7. LOW-POLY GLACIAL ICE MONOLITHS & CRYSTALS
# ==============================================================================
def create_lowpoly_ice_assets():
    # A. Ice Spire
    reset_scene()
    mat_ice = create_mat("GlacierIce", (0.35, 0.75, 0.95, 1.0), roughness=0.25, metallic=0.08)
    mat_core = create_mat("IceDeep", (0.18, 0.55, 0.82, 1.0), roughness=0.20, metallic=0.05)

    bpy.ops.mesh.primitive_cone_add(vertices=5, radius1=1.4, depth=5.5, location=(0, 0, 2.75))
    spire = bpy.context.active_object
    spire.rotation_euler = Euler((math.radians(8), math.radians(12), 0.4), 'XYZ')
    spire.data.materials.append(mat_ice)

    bpy.ops.mesh.primitive_cone_add(vertices=5, radius1=0.8, depth=3.8, location=(0.7, 0.4, 1.9))
    side_spire = bpy.context.active_object
    side_spire.rotation_euler = Euler((math.radians(-15), math.radians(20), 0.8), 'XYZ')
    side_spire.data.materials.append(mat_core)

    finalize_and_export("ice_spire.glb", "Ice_Spire")

    # B. Ice Boulder
    reset_scene()
    mat_ice_b = create_mat("GlacierIce", (0.35, 0.75, 0.95, 1.0), roughness=0.25, metallic=0.08)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1.6, location=(0, 0, 1.1))
    ice_boulder = bpy.context.active_object
    ice_boulder.scale = (1.4, 1.2, 0.9)
    ice_boulder.rotation_euler = Euler((0.4, -0.5, 0.2), 'XYZ')
    ice_boulder.data.materials.append(mat_ice_b)

    finalize_and_export("ice_boulder.glb", "Ice_Boulder")

    # C. Glacier Crystal
    reset_scene()
    mat_ice_c = create_mat("GlacierIce", (0.35, 0.75, 0.95, 1.0), roughness=0.25, metallic=0.08)
    bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=0.6, depth=3.2, location=(0, 0, 1.6))
    cryst = bpy.context.active_object
    cryst.scale = (1.0, 1.0, 1.0)
    cryst.data.materials.append(mat_ice_c)

    bpy.ops.mesh.primitive_cone_add(vertices=6, radius1=0.6, depth=1.2, location=(0, 0, 3.8))
    c_top = bpy.context.active_object
    c_top.data.materials.append(mat_ice_c)

    finalize_and_export("glacier_crystal.glb", "Glacier_Crystal")

# ==============================================================================
# 8. LOW-POLY DRIFTING CLOUDS
# ==============================================================================
def create_lowpoly_clouds():
    reset_scene()
    mat_cloud = create_mat("CloudWhite", (0.96, 0.98, 1.0, 1.0), roughness=0.85)

    # Cluster of puffy low-poly icospheres
    cloud_puffs = [
        (0.0, 0.0, 0.0, 4.2),
        (3.0, 0.8, -0.4, 3.4),
        (-3.2, -0.6, 0.2, 3.2),
        (1.5, -2.0, -0.2, 2.8),
        (-1.8, 1.8, -0.3, 2.7),
        (4.8, -0.5, -0.8, 2.2),
        (-4.6, 0.4, -0.7, 2.4),
        (0.0, 0.0, 1.6, 3.0)
    ]
    for x, y, z, rad in cloud_puffs:
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=rad, location=(x, y, z))
        puff = bpy.context.active_object
        puff.scale = (1.2, 1.1, 0.65) # Flattened bottoms like real cumulus clouds!
        puff.data.materials.append(mat_cloud)

    finalize_and_export("cloud_cluster.glb", "Cloud_Cluster")

# ==============================================================================
# 9. LOW-POLY ROADSIDE INFRASTRUCTURE (Guardrail, Signs)
# ==============================================================================
def create_lowpoly_infrastructure():
    # A. Rustic Log Guardrail
    reset_scene()
    mat_wood = create_mat("GuardrailLog", (0.45, 0.30, 0.18, 1.0), roughness=0.9)
    mat_metal = create_mat("GuardrailBolt", (0.25, 0.26, 0.28, 1.0), roughness=0.6, metallic=0.7)

    # 2 Vertical posts (5-sided cylinders)
    bpy.ops.mesh.primitive_cylinder_add(vertices=5, radius=0.14, depth=1.4, location=(-1.4, 0, 0.7))
    p1 = bpy.context.active_object
    p1.data.materials.append(mat_wood)

    bpy.ops.mesh.primitive_cylinder_add(vertices=5, radius=0.14, depth=1.4, location=(1.4, 0, 0.7))
    p2 = bpy.context.active_object
    p2.data.materials.append(mat_wood)

    # Horizontal beam
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0.95))
    beam = bpy.context.active_object
    beam.scale = (3.4, 0.22, 0.35)
    beam.data.materials.append(mat_wood)

    finalize_and_export("road_guardrail.glb", "Road_Guardrail")

    # B. Road Warning Arrow Sign
    reset_scene()
    mat_post = create_mat("SignPost", (0.42, 0.32, 0.22, 1.0), roughness=0.9)
    mat_board = create_mat("SignYellow", (0.95, 0.75, 0.12, 1.0), roughness=0.6)
    mat_arrow = create_mat("SignBlack", (0.12, 0.12, 0.14, 1.0), roughness=0.7)

    bpy.ops.mesh.primitive_cylinder_add(vertices=5, radius=0.08, depth=2.0, location=(0, 0, 1.0))
    post = bpy.context.active_object
    post.data.materials.append(mat_post)

    # Diamond board
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0.08, 1.7), rotation=(0, 0, math.radians(45)))
    board = bpy.context.active_object
    board.scale = (0.7, 0.7, 0.06)
    board.data.materials.append(mat_board)

    # Arrow glyph
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0.12, 1.7), rotation=(0, 0, math.radians(45)))
    arrow = bpy.context.active_object
    arrow.scale = (0.35, 0.35, 0.065)
    arrow.data.materials.append(mat_arrow)

    finalize_and_export("road_sign_arrow.glb", "Road_Sign_Arrow")

if __name__ == "__main__":
    print("=== Generating Low-Poly Nature, Rocks, and World Assets ===")
    create_lowpoly_pine()
    create_lowpoly_snowy_pine()
    create_lowpoly_palm()
    create_lowpoly_jungle_giant()
    create_lowpoly_fern_bush()
    create_lowpoly_rocks()
    create_lowpoly_ice_assets()
    create_lowpoly_clouds()
    create_lowpoly_infrastructure()
    print("=== Low-Poly World Assets Generation Complete ===")
