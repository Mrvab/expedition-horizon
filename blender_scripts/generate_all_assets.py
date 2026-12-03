"""
generate_all_assets.py
Comprehensive Blender 5.2.1 automation script to procedurally model,
texture, and export all 3D assets for Expedition Horizon.
Ensures perfect transforms, correct forward axes (-Y in Blender -> -Z in Godot),
and rich PBR materials.
"""

import bpy
import bmesh
import math
import os
from mathutils import Vector, Matrix, Euler

OUTPUT_DIR = "/home/mino/gamePro/driveopenworld/assets/models"
os.makedirs(OUTPUT_DIR, exist_ok=True)

def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if not bpy.data.collections:
        col = bpy.data.collections.new("Scene Collection")
        bpy.context.scene.collection.children.link(col)

def create_material(name, base_color=(0.8, 0.8, 0.8, 1.0), roughness=0.5, metallic=0.0, emission_color=(0, 0, 0, 1), emission_strength=0.0):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    bsdf = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs['Base Color'].default_value = base_color
    bsdf.inputs['Roughness'].default_value = roughness
    bsdf.inputs['Metallic'].default_value = metallic
    
    if emission_strength > 0:
        if 'Emission Color' in bsdf.inputs:
            bsdf.inputs['Emission Color'].default_value = emission_color
        elif 'Emission' in bsdf.inputs:
            bsdf.inputs['Emission'].default_value = emission_color
        if 'Emission Strength' in bsdf.inputs:
            bsdf.inputs['Emission Strength'].default_value = emission_strength
            
    return mat

def finalize_and_export(filename, main_object_name):
    # Apply all transforms across all scene objects so geometry is 100% unwarped
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    # Join into single object
    active_obj = bpy.context.selected_objects[0]
    bpy.context.view_layer.objects.active = active_obj
    bpy.ops.object.join()
    active_obj.name = main_object_name

    filepath = os.path.join(OUTPUT_DIR, filename)
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format='GLB',
        use_selection=False,
        export_apply=True
    )
    print(f"Exported: {filepath}")

# ==============================================================================
# 1. EXPEDITION TRUCK 4x4
# (Front is -Y, Rear is +Y, Up is +Z)
# ==============================================================================
def create_expedition_truck():
    reset_scene()
    
    mat_body = create_material("TruckBody", (0.88, 0.44, 0.12, 1.0), roughness=0.25, metallic=0.55) # Ochre Expedition Orange
    mat_chassis = create_material("TruckChassis", (0.12, 0.12, 0.14, 1.0), roughness=0.75, metallic=0.85) # Rugged dark steel
    mat_glass = create_material("TruckGlass", (0.12, 0.2, 0.28, 1.0), roughness=0.08, metallic=0.92) # Tinted glass
    mat_rack = create_material("TruckRack", (0.1, 0.1, 0.1, 1.0), roughness=0.6, metallic=0.5)
    mat_headlight = create_material("TruckHeadlight", (1.0, 0.98, 0.85, 1.0), roughness=0.1, emission_color=(1.0, 0.98, 0.85, 1.0), emission_strength=6.0)
    mat_taillight = create_material("TruckTaillight", (0.95, 0.05, 0.05, 1.0), roughness=0.2, emission_color=(1.0, 0.05, 0.05, 1.0), emission_strength=5.0)
    mat_gear = create_material("TruckGear", (0.22, 0.38, 0.24, 1.0), roughness=0.5, metallic=0.2)
    mat_can = create_material("JerryCan", (0.8, 0.12, 0.12, 1.0), roughness=0.35, metallic=0.3)

    # Lower Chassis Frame
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0.45))
    chassis = bpy.context.active_object
    chassis.scale = (1.8, 4.4, 0.3)
    chassis.data.materials.append(mat_chassis)

    # Main Body Tub / Lower Shell
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0.75))
    body = bpy.context.active_object
    body.scale = (2.1, 4.5, 0.45)
    body.data.materials.append(mat_body)

    # Front Engine Hood (-Y is Front!)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -1.3, 1.05))
    hood = bpy.context.active_object
    hood.scale = (1.95, 1.7, 0.38)
    hood.data.materials.append(mat_body)

    # Cabin / Passenger Cockpit
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0.2, 1.35))
    cabin = bpy.context.active_object
    cabin.scale = (1.9, 1.9, 0.75)
    cabin.data.materials.append(mat_body)

    # Windshield (slanted forward towards -Y)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -0.72, 1.38), rotation=(math.radians(-25), 0, 0))
    windshield = bpy.context.active_object
    windshield.scale = (1.75, 0.08, 0.68)
    windshield.data.materials.append(mat_glass)

    # Side Windows
    for sign_x in [-1, 1]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(sign_x * 0.96, 0.2, 1.4))
        win = bpy.context.active_object
        win.scale = (0.05, 1.6, 0.5)
        win.data.materials.append(mat_glass)

    # Rear Window (+Y is Rear)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 1.14, 1.4))
    r_win = bpy.context.active_object
    r_win.scale = (1.6, 0.05, 0.5)
    r_win.data.materials.append(mat_glass)

    # Rear Cargo Bed
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 1.65, 0.95))
    bed = bpy.context.active_object
    bed.scale = (1.95, 1.2, 0.35)
    bed.data.materials.append(mat_body)

    # Front Bullbar / Grille Guard (at -Y front)
    bpy.ops.mesh.primitive_cylinder_add(radius=0.06, depth=2.0, location=(0, -2.25, 0.75), rotation=(0, math.radians(90), 0))
    bar1 = bpy.context.active_object
    bar1.data.materials.append(mat_chassis)

    bpy.ops.mesh.primitive_cylinder_add(radius=0.05, depth=1.7, location=(0, -2.22, 1.0), rotation=(0, math.radians(90), 0))
    bar2 = bpy.context.active_object
    bar2.data.materials.append(mat_chassis)

    for sign_x in [-1, 1]:
        bpy.ops.mesh.primitive_cylinder_add(radius=0.05, depth=0.6, location=(sign_x * 0.75, -2.23, 0.85))
        upright = bpy.context.active_object
        upright.data.materials.append(mat_chassis)

    # Front Headlights (at -Y front)
    for sign_x in [-1, 1]:
        bpy.ops.mesh.primitive_cylinder_add(radius=0.18, depth=0.1, location=(sign_x * 0.75, -2.2, 0.9), rotation=(math.radians(90), 0, 0))
        hl = bpy.context.active_object
        hl.data.materials.append(mat_headlight)

    # Rear Taillights (at +Y rear)
    for sign_x in [-1, 1]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(sign_x * 0.85, 2.22, 0.9))
        tl = bpy.context.active_object
        tl.scale = (0.24, 0.08, 0.16)
        tl.data.materials.append(mat_taillight)

    # Roof Rack (on top of cabin)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0.2, 1.78))
    rack = bpy.context.active_object
    rack.scale = (1.7, 1.8, 0.08)
    rack.data.materials.append(mat_rack)

    # Roof Gear Boxes & Jerry Cans
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(-0.4, 0.4, 1.98))
    box1 = bpy.context.active_object
    box1.scale = (0.6, 0.8, 0.32)
    box1.data.materials.append(mat_gear)

    for i in range(2):
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.4, 0.2 - i * 0.38, 1.98))
        jerry = bpy.context.active_object
        jerry.scale = (0.3, 0.24, 0.36)
        jerry.data.materials.append(mat_can)

    # Rear Mounted Spare Tire (at +Y rear)
    bpy.ops.mesh.primitive_cylinder_add(radius=0.45, depth=0.28, location=(0, 2.32, 1.05), rotation=(math.radians(90), 0, 0))
    spare = bpy.context.active_object
    spare.data.materials.append(mat_chassis)

    finalize_and_export("expedition_truck.glb", "ExpeditionTruck_Body")

# ==============================================================================
# 2. OFFROAD WHEEL
# (Cylinder along X axis, rolling forward/back)
# ==============================================================================
def create_offroad_wheel():
    reset_scene()
    
    mat_tire = create_material("TireRubber", (0.07, 0.07, 0.08, 1.0), roughness=0.85, metallic=0.08)
    mat_rim = create_material("RimAlloy", (0.82, 0.82, 0.84, 1.0), roughness=0.28, metallic=0.92)
    mat_hub = create_material("HubCap", (0.9, 0.45, 0.1, 1.0), roughness=0.35, metallic=0.5)

    # Outer Tire Cylinder (along X)
    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=0.48, depth=0.38, location=(0, 0, 0), rotation=(0, math.radians(90), 0))
    tire = bpy.context.active_object
    tire.data.materials.append(mat_tire)

    # Inner Rim
    bpy.ops.mesh.primitive_cylinder_add(vertices=20, radius=0.32, depth=0.40, location=(0, 0, 0), rotation=(0, math.radians(90), 0))
    rim = bpy.context.active_object
    rim.data.materials.append(mat_rim)

    # 5 Spokes
    for i in range(5):
        ang = i * (2 * math.pi / 5)
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.19, math.cos(ang) * 0.18, math.sin(ang) * 0.18), rotation=(ang, 0, 0))
        spoke = bpy.context.active_object
        spoke.scale = (0.06, 0.08, 0.24)
        spoke.data.materials.append(mat_rim)

    # Center Hub Cap
    bpy.ops.mesh.primitive_cylinder_add(vertices=16, radius=0.11, depth=0.42, location=(0, 0, 0), rotation=(0, math.radians(90), 0))
    hub = bpy.context.active_object
    hub.data.materials.append(mat_hub)

    finalize_and_export("wheel_offroad.glb", "Wheel_Offroad")

# ==============================================================================
# 3. RALLY BUGGY & WHEEL
# ==============================================================================
def create_rally_buggy():
    reset_scene()

    mat_chassis = create_material("BuggyChassis", (0.05, 0.72, 0.95, 1.0), roughness=0.2, metallic=0.75) # Electric Cyan
    mat_cage = create_material("BuggyCage", (0.1, 0.1, 0.12, 1.0), roughness=0.4, metallic=0.85)
    mat_engine = create_material("BuggyEngine", (0.75, 0.75, 0.8, 1.0), roughness=0.25, metallic=0.95) # Chrome
    mat_lights = create_material("BuggyLight", (1.0, 1.0, 0.5, 1.0), roughness=0.1, emission_color=(1.0, 1.0, 0.4, 1.0), emission_strength=7.0)

    # Lower Aerodynamic Tub
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0.4))
    tub = bpy.context.active_object
    tub.scale = (1.5, 3.8, 0.35)
    tub.data.materials.append(mat_chassis)

    # Front Tapered Nose (-Y is Front!)
    bpy.ops.mesh.primitive_cone_add(vertices=4, radius1=0.8, depth=1.6, location=(0, -1.9, 0.45), rotation=(math.radians(-90), 0, math.radians(45)))
    nose = bpy.context.active_object
    nose.scale = (1.0, 0.35, 1.0)
    nose.data.materials.append(mat_chassis)

    # Roll Cage Bars
    for sign_x in [-1, 1]:
        bpy.ops.mesh.primitive_cylinder_add(radius=0.045, depth=2.2, location=(sign_x * 0.6, 0.1, 1.05), rotation=(math.radians(-35), 0, 0))
        cage_bar = bpy.context.active_object
        cage_bar.data.materials.append(mat_cage)

        bpy.ops.mesh.primitive_cylinder_add(radius=0.045, depth=1.8, location=(sign_x * 0.6, 0.6, 0.9), rotation=(math.radians(30), 0, 0))
        rear_bar = bpy.context.active_object
        rear_bar.data.materials.append(mat_cage)

    # Roof Crossbars
    bpy.ops.mesh.primitive_cylinder_add(radius=0.045, depth=1.2, location=(0, -0.2, 1.45), rotation=(0, math.radians(90), 0))
    roof1 = bpy.context.active_object
    roof1.data.materials.append(mat_cage)

    bpy.ops.mesh.primitive_cylinder_add(radius=0.045, depth=1.2, location=(0, 0.6, 1.3), rotation=(0, math.radians(90), 0))
    roof2 = bpy.context.active_object
    roof2.data.materials.append(mat_cage)

    # Rear Aerodynamic Wing (at +Y rear)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 1.7, 1.3), rotation=(math.radians(10), 0, 0))
    wing = bpy.context.active_object
    wing.scale = (1.7, 0.45, 0.06)
    wing.data.materials.append(mat_chassis)

    # Exposed Rear Engine Block
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 1.25, 0.65))
    engine = bpy.context.active_object
    engine.scale = (0.85, 0.95, 0.5)
    engine.data.materials.append(mat_engine)

    # Twin Exhausts
    for sign_x in [-1, 1]:
        bpy.ops.mesh.primitive_cylinder_add(radius=0.05, depth=0.7, location=(sign_x * 0.28, 1.8, 0.75), rotation=(math.radians(-45), 0, 0))
        exhaust = bpy.context.active_object
        exhaust.data.materials.append(mat_engine)

    # Roof Rally Light Bar (facing -Y front)
    for i in [-0.35, -0.12, 0.12, 0.35]:
        bpy.ops.mesh.primitive_cylinder_add(radius=0.09, depth=0.08, location=(i, -0.25, 1.55), rotation=(math.radians(90), 0, 0))
        light = bpy.context.active_object
        light.data.materials.append(mat_lights)

    finalize_and_export("rally_buggy.glb", "RallyBuggy_Body")

def create_rally_wheel():
    reset_scene()
    mat_tire = create_material("TireRubber", (0.07, 0.07, 0.08, 1.0), roughness=0.85, metallic=0.08)
    mat_rim = create_material("RimAlloy", (0.95, 0.95, 0.96, 1.0), roughness=0.22, metallic=0.92)

    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=0.42, depth=0.34, location=(0, 0, 0), rotation=(0, math.radians(90), 0))
    tire = bpy.context.active_object
    tire.data.materials.append(mat_tire)

    bpy.ops.mesh.primitive_cylinder_add(vertices=20, radius=0.29, depth=0.36, location=(0, 0, 0), rotation=(0, math.radians(90), 0))
    rim = bpy.context.active_object
    rim.data.materials.append(mat_rim)

    finalize_and_export("wheel_rally.glb", "Wheel_Rally")

# ==============================================================================
# 4. ARCTIC ROVER & WHEEL
# ==============================================================================
def create_arctic_rover():
    reset_scene()

    mat_body = create_material("RoverBody", (0.92, 0.94, 0.97, 1.0), roughness=0.25, metallic=0.45) # Arctic Ice White
    mat_stripe = create_material("RoverStripe", (0.0, 0.52, 0.92, 1.0), roughness=0.3, metallic=0.65) # Polar Blue
    mat_glass = create_material("RoverGlass", (0.1, 0.25, 0.35, 1.0), roughness=0.08, metallic=0.95)
    mat_metal = create_material("RoverMetal", (0.2, 0.22, 0.26, 1.0), roughness=0.5, metallic=0.9)
    mat_beacon = create_material("RoverBeacon", (1.0, 0.65, 0.0, 1.0), roughness=0.1, emission_color=(1.0, 0.65, 0.0, 1.0), emission_strength=8.0)

    # Armored Heavy Hull
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0.6))
    hull = bpy.context.active_object
    hull.scale = (2.3, 4.8, 0.65)
    hull.data.materials.append(mat_body)

    # High Cockpit Cabin (-Y is Front!)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -0.6, 1.4))
    cabin = bpy.context.active_object
    cabin.scale = (2.0, 2.4, 0.9)
    cabin.data.materials.append(mat_body)

    # Panoramic Windshield
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -1.8, 1.45), rotation=(math.radians(-20), 0, 0))
    windshield = bpy.context.active_object
    windshield.scale = (1.9, 0.1, 0.8)
    windshield.data.materials.append(mat_glass)

    # Accent Stripe
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0.4, 0.98))
    stripe = bpy.context.active_object
    stripe.scale = (2.32, 3.8, 0.16)
    stripe.data.materials.append(mat_stripe)

    # Rear Exploration Lab Module (+Y is Rear)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 1.4, 1.35))
    lab = bpy.context.active_object
    lab.scale = (2.1, 1.7, 0.85)
    lab.data.materials.append(mat_body)

    # Roof Warning Beacon Bar
    for i in [-0.55, 0.55]:
        bpy.ops.mesh.primitive_cylinder_add(radius=0.11, depth=0.14, location=(i, -0.6, 1.95))
        beacon = bpy.context.active_object
        beacon.data.materials.append(mat_beacon)

    # Dual Antennas at Rear
    for i in [-0.8, 0.8]:
        bpy.ops.mesh.primitive_cylinder_add(radius=0.02, depth=1.7, location=(i, 1.9, 1.9), rotation=(math.radians(15), 0, 0))
        ant = bpy.context.active_object
        ant.data.materials.append(mat_metal)

    # Front Wedge Snow Plow (at -Y front)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -2.5, 0.48), rotation=(math.radians(-15), 0, 0))
    plow = bpy.context.active_object
    plow.scale = (2.4, 0.22, 0.55)
    plow.data.materials.append(mat_metal)

    finalize_and_export("arctic_rover.glb", "ArcticRover_Body")

def create_arctic_wheel():
    reset_scene()
    mat_tire = create_material("TireRubber", (0.06, 0.06, 0.08, 1.0), roughness=0.9, metallic=0.08)
    mat_rim = create_material("RimAlloy", (0.32, 0.42, 0.52, 1.0), roughness=0.28, metallic=0.85)
    mat_chains = create_material("Chains", (0.85, 0.88, 0.92, 1.0), roughness=0.2, metallic=0.95)

    # Massive Balloon Tire
    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=0.55, depth=0.48, location=(0, 0, 0), rotation=(0, math.radians(90), 0))
    tire = bpy.context.active_object
    tire.data.materials.append(mat_tire)

    bpy.ops.mesh.primitive_cylinder_add(vertices=20, radius=0.36, depth=0.50, location=(0, 0, 0), rotation=(0, math.radians(90), 0))
    rim = bpy.context.active_object
    rim.data.materials.append(mat_rim)

    # Tire Chains
    for angle_deg in range(0, 360, 45):
        rad = math.radians(angle_deg)
        bpy.ops.mesh.primitive_cylinder_add(radius=0.02, depth=0.51, location=(0, math.cos(rad) * 0.54, math.sin(rad) * 0.54), rotation=(0, math.radians(90), 0))
        chain = bpy.context.active_object
        chain.data.materials.append(mat_chains)

    finalize_and_export("wheel_arctic.glb", "Wheel_Arctic")

# ==============================================================================
# 5. JUNGLE VEGETATION
# ==============================================================================
def create_palm_tree():
    reset_scene()
    mat_trunk = create_material("PalmTrunk", (0.38, 0.24, 0.14, 1.0), roughness=0.85)
    mat_leaves = create_material("PalmLeaves", (0.1, 0.58, 0.16, 1.0), roughness=0.45)
    mat_coconut = create_material("Coconut", (0.22, 0.13, 0.07, 1.0), roughness=0.7)

    cur_loc = Vector((0, 0, 0))
    height_step = 1.0
    for s in range(6):
        cur_loc = Vector((math.sin(s * 0.4) * 0.14 * (s + 1), 0, (s + 0.5) * height_step))
        radius = 0.36 - (s * 0.03)
        bpy.ops.mesh.primitive_cylinder_add(radius=radius, depth=height_step * 1.05, location=cur_loc, rotation=(0, math.radians(s * 3.5), 0))
        seg = bpy.context.active_object
        seg.data.materials.append(mat_trunk)

    top_pos = cur_loc + Vector((0, 0, height_step * 0.5))

    for i in range(10):
        angle = i * (2 * math.pi / 10)
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=top_pos)
        frond = bpy.context.active_object
        frond.scale = (0.35, 2.5, 0.04)
        frond.rotation_euler = Euler((math.radians(35), math.radians(10), angle), 'XYZ')
        frond.location = top_pos + Vector((math.cos(angle) * 1.1, math.sin(angle) * 1.1, -0.4))
        frond.data.materials.append(mat_leaves)

    for i in range(3):
        c_angle = i * (2 * math.pi / 3)
        bpy.ops.mesh.primitive_uv_sphere_add(radius=0.18, location=top_pos + Vector((math.cos(c_angle) * 0.3, math.sin(c_angle) * 0.3, -0.2)))
        coco = bpy.context.active_object
        coco.data.materials.append(mat_coconut)

    finalize_and_export("tree_palm.glb", "Tree_Palm")

def create_jungle_giant_tree():
    reset_scene()
    mat_bark = create_material("JungleBark", (0.28, 0.18, 0.12, 1.0), roughness=0.9)
    mat_canopy = create_material("JungleCanopy", (0.08, 0.44, 0.14, 1.0), roughness=0.6)

    bpy.ops.mesh.primitive_cylinder_add(vertices=12, radius=1.1, depth=6.0, location=(0, 0, 3.0))
    trunk = bpy.context.active_object
    trunk.data.materials.append(mat_bark)

    for i in range(4):
        ang = i * (math.pi / 2)
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(math.cos(ang) * 1.5, math.sin(ang) * 1.5, 1.0), rotation=(0, math.radians(25), ang))
        root = bpy.context.active_object
        root.scale = (0.4, 1.8, 1.4)
        root.data.materials.append(mat_bark)

    canopy_offsets = [
        (0, 0, 6.8, 3.2),
        (2.0, 1.2, 6.2, 2.5),
        (-1.8, 1.5, 6.0, 2.6),
        (0.5, -2.2, 5.8, 2.7),
        (0, 0, 8.5, 2.4)
    ]
    for x, y, z, rad in canopy_offsets:
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=rad, location=(x, y, z))
        leaf = bpy.context.active_object
        leaf.scale = (1.1, 1.1, 0.65)
        leaf.data.materials.append(mat_canopy)

    finalize_and_export("tree_jungle_giant.glb", "Tree_Jungle_Giant")

def create_fern_bush():
    reset_scene()
    mat_fern = create_material("FernLeaves", (0.12, 0.62, 0.18, 1.0), roughness=0.5)

    for i in range(8):
        ang = i * (2 * math.pi / 8)
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0))
        frond = bpy.context.active_object
        frond.scale = (0.24, 1.25, 0.02)
        frond.rotation_euler = Euler((math.radians(40), 0, ang), 'XYZ')
        frond.location = Vector((math.cos(ang) * 0.6, math.sin(ang) * 0.6, 0.35))
        frond.data.materials.append(mat_fern)

    finalize_and_export("fern_bush.glb", "Fern_Bush")

def create_mossy_rock():
    reset_scene()
    mat_rock = create_material("MossyRock", (0.35, 0.36, 0.32, 1.0), roughness=0.85, metallic=0.1)
    mat_moss = create_material("MossCap", (0.18, 0.5, 0.12, 1.0), roughness=0.9)

    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=1.4, location=(0, 0, 0.8))
    rock = bpy.context.active_object
    rock.scale = (1.5, 1.2, 0.8)
    rock.data.materials.append(mat_rock)

    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=1.2, location=(0.1, 0.1, 1.25))
    moss = bpy.context.active_object
    moss.scale = (1.3, 1.0, 0.4)
    moss.data.materials.append(mat_moss)

    finalize_and_export("rock_mossy.glb", "Rock_Mossy")

# ==============================================================================
# 6. MOUNTAIN VEGETATION
# ==============================================================================
def create_pine_tree():
    reset_scene()
    mat_bark = create_material("PineBark", (0.24, 0.16, 0.1, 1.0), roughness=0.9)
    mat_needles = create_material("PineNeedles", (0.07, 0.3, 0.12, 1.0), roughness=0.6)

    bpy.ops.mesh.primitive_cylinder_add(vertices=10, radius=0.35, depth=7.0, location=(0, 0, 3.5))
    trunk = bpy.context.active_object
    trunk.data.materials.append(mat_bark)

    tiers = [
        (2.4, 2.6, 2.0),
        (3.8, 2.2, 1.9),
        (5.1, 1.8, 1.8),
        (6.3, 1.4, 1.7),
        (7.4, 0.9, 1.5)
    ]
    for z, r, h in tiers:
        bpy.ops.mesh.primitive_cone_add(vertices=8, radius1=r, depth=h, location=(0, 0, z))
        tier = bpy.context.active_object
        tier.data.materials.append(mat_needles)

    finalize_and_export("tree_pine_tall.glb", "Tree_Pine_Tall")

def create_snowy_pine_tree():
    reset_scene()
    mat_bark = create_material("PineBark", (0.2, 0.14, 0.1, 1.0), roughness=0.9)
    mat_needles = create_material("PineNeedlesSnow", (0.08, 0.24, 0.14, 1.0), roughness=0.6)
    mat_snow = create_material("PineSnowCap", (0.92, 0.95, 0.98, 1.0), roughness=0.35, metallic=0.1)

    bpy.ops.mesh.primitive_cylinder_add(vertices=10, radius=0.32, depth=6.5, location=(0, 0, 3.25))
    trunk = bpy.context.active_object
    trunk.data.materials.append(mat_bark)

    tiers = [
        (2.2, 2.4, 1.8),
        (3.5, 2.0, 1.7),
        (4.7, 1.6, 1.6),
        (5.8, 1.2, 1.5),
        (6.8, 0.7, 1.4)
    ]
    for z, r, h in tiers:
        bpy.ops.mesh.primitive_cone_add(vertices=8, radius1=r, depth=h, location=(0, 0, z))
        tier = bpy.context.active_object
        tier.data.materials.append(mat_needles)

        bpy.ops.mesh.primitive_cone_add(vertices=8, radius1=r * 0.95, depth=h * 0.35, location=(0, 0, z + h * 0.25))
        snow_cap = bpy.context.active_object
        snow_cap.data.materials.append(mat_snow)

    finalize_and_export("tree_pine_snowy.glb", "Tree_Pine_Snowy")

def create_mountain_cliff_rock():
    reset_scene()
    mat_cliff = create_material("MountainGranite", (0.42, 0.42, 0.44, 1.0), roughness=0.8, metallic=0.2)

    bpy.ops.mesh.primitive_cube_add(size=2.0, location=(0, 0, 1.0))
    rock = bpy.context.active_object
    rock.scale = (1.4, 2.2, 1.8)
    rock.rotation_euler = Euler((math.radians(15), math.radians(25), math.radians(10)), 'XYZ')
    rock.data.materials.append(mat_cliff)

    bpy.ops.mesh.primitive_cube_add(size=1.5, location=(0.8, 0.5, 1.4), rotation=(math.radians(-20), math.radians(10), math.radians(45)))
    shard = bpy.context.active_object
    shard.data.materials.append(mat_cliff)

    finalize_and_export("rock_mountain_cliff.glb", "Rock_Mountain_Cliff")

def create_cairn_stone():
    reset_scene()
    mat_stone = create_material("CairnStone", (0.5, 0.48, 0.45, 1.0), roughness=0.75, metallic=0.1)

    radii = [0.65, 0.48, 0.34, 0.22]
    curr_z = 0.0
    for r in radii:
        h = r * 0.7
        curr_z += h
        bpy.ops.mesh.primitive_cylinder_add(vertices=10, radius=r, depth=h * 1.6, location=(0, 0, curr_z))
        stone = bpy.context.active_object
        stone.rotation_euler = Euler((math.radians(5), math.radians(-4), math.radians(15)), 'XYZ')
        stone.data.materials.append(mat_stone)
        curr_z += h

    finalize_and_export("cairn_stone.glb", "Cairn_Stone")

# ==============================================================================
# 7. GLACIER & ICE ASSETS
# ==============================================================================
def create_ice_spire():
    reset_scene()
    mat_ice = create_material("GlacierIce", (0.65, 0.88, 0.98, 1.0), roughness=0.15, metallic=0.1, emission_color=(0.5, 0.85, 1.0, 1.0), emission_strength=1.5)

    bpy.ops.mesh.primitive_cone_add(vertices=6, radius1=1.2, depth=7.0, location=(0, 0, 3.5))
    spire = bpy.context.active_object
    spire.rotation_euler = Euler((math.radians(6), math.radians(-4), 0), 'XYZ')
    spire.data.materials.append(mat_ice)

    bpy.ops.mesh.primitive_cone_add(vertices=5, radius1=0.7, depth=4.2, location=(0.8, -0.6, 2.1))
    sub = bpy.context.active_object
    sub.rotation_euler = Euler((math.radians(-12), math.radians(10), 0), 'XYZ')
    sub.data.materials.append(mat_ice)

    finalize_and_export("ice_spire.glb", "Ice_Spire")

def create_ice_boulder():
    reset_scene()
    mat_ice = create_material("GlacierChunk", (0.55, 0.82, 0.95, 1.0), roughness=0.2, metallic=0.1)

    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=1.5, location=(0, 0, 1.0))
    chunk = bpy.context.active_object
    chunk.scale = (1.6, 1.3, 0.9)
    chunk.data.materials.append(mat_ice)

    finalize_and_export("ice_boulder.glb", "Ice_Boulder")

def create_glacier_crystal():
    reset_scene()
    mat_crystal = create_material("CrystalGlow", (0.4, 0.85, 1.0, 1.0), roughness=0.1, metallic=0.2, emission_color=(0.3, 0.9, 1.0, 1.0), emission_strength=3.0)

    offsets = [
        (0, 0, 1.2, 0.35, 2.4, 0, 0),
        (0.4, 0.3, 0.9, 0.25, 1.8, 15, 20),
        (-0.35, 0.25, 0.8, 0.22, 1.6, -18, -10),
        (0.1, -0.4, 1.0, 0.28, 2.0, 10, -25),
        (-0.25, -0.3, 0.7, 0.18, 1.4, -15, 15),
    ]
    for x, y, z, rad, depth, rx, ry in offsets:
        bpy.ops.mesh.primitive_cone_add(vertices=6, radius1=rad, depth=depth, location=(x, y, z))
        c = bpy.context.active_object
        c.rotation_euler = Euler((math.radians(rx), math.radians(ry), 0), 'XYZ')
        c.data.materials.append(mat_crystal)

    finalize_and_export("glacier_crystal.glb", "Glacier_Crystal")

# ==============================================================================
# 8. LANDMARKS
# ==============================================================================
def create_landmark_arch():
    reset_scene()
    mat_arch = create_material("AncientStone", (0.45, 0.42, 0.38, 1.0), roughness=0.85, metallic=0.1)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(-5.0, 0, 4.0))
    p1 = bpy.context.active_object
    p1.scale = (2.2, 3.0, 8.0)
    p1.data.materials.append(mat_arch)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(5.0, 0, 4.0))
    p2 = bpy.context.active_object
    p2.scale = (2.2, 3.0, 8.0)
    p2.data.materials.append(mat_arch)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 8.5))
    beam = bpy.context.active_object
    beam.scale = (12.2, 3.2, 2.0)
    beam.data.materials.append(mat_arch)

    finalize_and_export("landmark_arch.glb", "Landmark_Arch")

def create_landmark_tower():
    reset_scene()
    mat_metal = create_material("TowerMetal", (0.25, 0.27, 0.3, 1.0), roughness=0.6, metallic=0.85)
    mat_beacon = create_material("TowerBeacon", (1.0, 0.1, 0.1, 1.0), roughness=0.1, emission_color=(1.0, 0.1, 0.1, 1.0), emission_strength=10.0)

    height = 14.0
    for sign_x in [-1, 1]:
        for sign_y in [-1, 1]:
            bpy.ops.mesh.primitive_cylinder_add(radius=0.12, depth=height, location=(sign_x * 1.5, sign_y * 1.5, height / 2))
            leg = bpy.context.active_object
            leg.data.materials.append(mat_metal)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, height))
    deck = bpy.context.active_object
    deck.scale = (4.0, 4.0, 0.4)
    deck.data.materials.append(mat_metal)

    bpy.ops.mesh.primitive_cylinder_add(radius=0.08, depth=5.0, location=(0, 0, height + 2.5))
    mast = bpy.context.active_object
    mast.data.materials.append(mat_metal)

    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.35, location=(0, 0, height + 5.2))
    beacon = bpy.context.active_object
    beacon.data.materials.append(mat_beacon)

    finalize_and_export("landmark_tower.glb", "Landmark_Tower")

def create_landmark_bridge():
    reset_scene()
    mat_wood = create_material("BridgeWood", (0.38, 0.25, 0.15, 1.0), roughness=0.85)
    mat_rope = create_material("BridgeRope", (0.5, 0.45, 0.35, 1.0), roughness=0.9)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0.2))
    deck = bpy.context.active_object
    deck.scale = (4.2, 12.0, 0.3)
    deck.data.materials.append(mat_wood)

    for sign_x in [-1, 1]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(sign_x * 2.1, 0, 1.0))
        rail = bpy.context.active_object
        rail.scale = (0.15, 12.0, 0.2)
        rail.data.materials.append(mat_rope)

        for y in range(-5, 6, 2):
            bpy.ops.mesh.primitive_cylinder_add(radius=0.08, depth=1.4, location=(sign_x * 2.1, y, 0.7))
            post = bpy.context.active_object
            post.data.materials.append(mat_wood)

    finalize_and_export("landmark_bridge.glb", "Landmark_Bridge")

if __name__ == "__main__":
    print("=== REBUILDING ALL BLENDER ASSETS WITH PERFECT ALIGNMENT ===")
    create_expedition_truck()
    create_offroad_wheel()
    create_rally_buggy()
    create_rally_wheel()
    create_arctic_rover()
    create_arctic_wheel()
    create_palm_tree()
    create_jungle_giant_tree()
    create_fern_bush()
    create_mossy_rock()
    create_pine_tree()
    create_snowy_pine_tree()
    create_mountain_cliff_rock()
    create_cairn_stone()
    create_ice_spire()
    create_ice_boulder()
    create_glacier_crystal()
    create_landmark_arch()
    create_landmark_tower()
    create_landmark_bridge()
    print("=== ALL ASSETS REBUILT & EXPORTED ===")
