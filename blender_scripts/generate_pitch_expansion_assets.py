"""
generate_pitch_expansion_assets.py
Procedurally models and exports the expansion landmarks, road infrastructure,
and the new Trail Scout ATV vehicle for Expedition Horizon using Blender 5.2.1 LTS.
"""

import bpy
import bmesh
import math
import os
from mathutils import Vector, Euler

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
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    if bpy.context.selected_objects:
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
    print(f"Successfully exported: {filepath}")

# ==============================================================================
# 1. BOREAS FIREWATCH LOOKOUT TOWER
# ==============================================================================
def create_firewatch_tower():
    reset_scene()
    mat_wood = create_material("TowerTimber", (0.35, 0.22, 0.12, 1.0), roughness=0.88, metallic=0.05)
    mat_walls = create_material("CabinWood", (0.55, 0.38, 0.22, 1.0), roughness=0.8)
    mat_roof = create_material("CabinRoof", (0.22, 0.25, 0.28, 1.0), roughness=0.6, metallic=0.3)
    mat_glass = create_material("CabinGlass", (0.3, 0.6, 0.8, 1.0), roughness=0.1, metallic=0.85)
    mat_spotlight = create_material("SpotlightGlow", (1.0, 0.95, 0.8, 1.0), roughness=0.1, emission_color=(1.0, 0.95, 0.8, 1.0), emission_strength=12.0)

    tower_h = 16.0
    half_w = 2.2

    # 4 Timber Stilt Legs
    for sx in [-1, 1]:
        for sy in [-1, 1]:
            bpy.ops.mesh.primitive_cylinder_add(radius=0.22, depth=tower_h, location=(sx * half_w, sy * half_w, tower_h / 2.0))
            leg = bpy.context.active_object
            leg.data.materials.append(mat_wood)

    # Cross Bracing Beams at 3 height levels
    for zh in [4.5, 9.0, 13.5]:
        for sx in [-1, 1]:
            bpy.ops.mesh.primitive_cube_add(size=1.0, location=(sx * half_w, 0, zh))
            beam = bpy.context.active_object
            beam.scale = (0.2, half_w * 2.0, 0.15)
            beam.data.materials.append(mat_wood)
        for sy in [-1, 1]:
            bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, sy * half_w, zh))
            beam = bpy.context.active_object
            beam.scale = (half_w * 2.0, 0.2, 0.15)
            beam.data.materials.append(mat_wood)

    # Observation Deck Platform
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, tower_h))
    deck = bpy.context.active_object
    deck.scale = (7.0, 7.0, 0.35)
    deck.data.materials.append(mat_wood)

    # Wraparound Deck Railings
    for sx in [-1, 1]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(sx * 3.4, 0, tower_h + 0.6))
        rail = bpy.context.active_object
        rail.scale = (0.1, 6.8, 0.1)
        rail.data.materials.append(mat_wood)
    for sy in [-1, 1]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, sy * 3.4, tower_h + 0.6))
        rail = bpy.context.active_object
        rail.scale = (6.8, 0.1, 0.1)
        rail.data.materials.append(mat_wood)

    # Lookout Cabin
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, tower_h + 1.6))
    cabin = bpy.context.active_object
    cabin.scale = (4.4, 4.4, 2.6)
    cabin.data.materials.append(mat_walls)

    # Panoramic Windows on 4 sides
    for sx in [-1, 1]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(sx * 2.22, 0, tower_h + 1.8))
        win = bpy.context.active_object
        win.scale = (0.08, 3.6, 1.2)
        win.data.materials.append(mat_glass)
    for sy in [-1, 1]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, sy * 2.22, tower_h + 1.8))
        win = bpy.context.active_object
        win.scale = (3.6, 0.08, 1.2)
        win.data.materials.append(mat_glass)

    # Overhanging Pitched Roof
    bpy.ops.mesh.primitive_cone_add(vertices=4, radius1=4.2, depth=1.6, location=(0, 0, tower_h + 3.6))
    roof = bpy.context.active_object
    roof.rotation_euler = Euler((0, 0, math.radians(45)), 'XYZ')
    roof.scale = (1.0, 1.0, 1.0)
    roof.data.materials.append(mat_roof)

    # Roof Searchlight / Weather Anemometer
    bpy.ops.mesh.primitive_cylinder_add(radius=0.35, depth=0.5, location=(0, 0, tower_h + 4.6), rotation=(math.radians(90), 0, 0))
    spot = bpy.context.active_object
    spot.data.materials.append(mat_spotlight)

    finalize_and_export("landmark_firewatch.glb", "Landmark_Firewatch")

# ==============================================================================
# 2. DEEP-RANGE RADAR OBSERVATORY
# ==============================================================================
def create_radar_observatory():
    reset_scene()
    mat_concrete = create_material("RadarConcrete", (0.5, 0.52, 0.54, 1.0), roughness=0.9, metallic=0.1)
    mat_dish = create_material("RadarWhiteDish", (0.85, 0.88, 0.92, 1.0), roughness=0.4, metallic=0.7)
    mat_frame = create_material("RadarSteelFrame", (0.2, 0.22, 0.25, 1.0), roughness=0.5, metallic=0.85)
    mat_glow = create_material("RadarTerminalGlow", (0.2, 0.9, 1.0, 1.0), roughness=0.1, emission_color=(0.2, 0.9, 1.0, 1.0), emission_strength=8.0)

    # Hexagonal Concrete Foundation Base
    bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=5.5, depth=1.5, location=(0, 0, 0.75))
    base = bpy.context.active_object
    base.data.materials.append(mat_concrete)

    # Control Operations Bunker
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 2.2))
    bunker = bpy.context.active_object
    bunker.scale = (4.0, 4.0, 1.6)
    bunker.data.materials.append(mat_concrete)

    # Glowing Terminal Display
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -2.05, 2.2))
    screen = bpy.context.active_object
    screen.scale = (1.8, 0.1, 0.8)
    screen.data.materials.append(mat_glow)

    # Pedestal Turret
    bpy.ops.mesh.primitive_cylinder_add(vertices=12, radius=1.2, depth=3.0, location=(0, 0, 4.2))
    pedestal = bpy.context.active_object
    pedestal.data.materials.append(mat_frame)

    # Parabolic Dish - Hemisphere bowl (angled at 40 degrees towards sky)
    dish_loc = Vector((0, 0.8, 7.5))
    bpy.ops.mesh.primitive_uv_sphere_add(radius=4.5, location=dish_loc)
    dish = bpy.context.active_object
    dish.rotation_euler = Euler((math.radians(-42), 0, 0), 'XYZ')
    dish.scale = (1.0, 0.35, 1.0)
    dish.data.materials.append(mat_dish)

    # Feed Horn Receiver Boom
    bpy.ops.mesh.primitive_cylinder_add(radius=0.15, depth=3.5, location=(0, -0.6, 8.8), rotation=(math.radians(48), 0, 0))
    boom = bpy.context.active_object
    boom.data.materials.append(mat_frame)

    # Receiver Tip Beacon
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.4, location=(0, -1.8, 10.0))
    tip = bpy.context.active_object
    tip.data.materials.append(mat_glow)

    finalize_and_export("landmark_radar.glb", "Landmark_Radar")

# ==============================================================================
# 3. OVERGROWN STEP PYRAMID RUINS
# ==============================================================================
def create_step_pyramid():
    reset_scene()
    mat_stone = create_material("AncientPyramidStone", (0.38, 0.36, 0.32, 1.0), roughness=0.92, metallic=0.05)
    mat_moss = create_material("PyramidOvergrowth", (0.16, 0.42, 0.14, 1.0), roughness=0.85)
    mat_gold_relic = create_material("RelicGold", (0.95, 0.78, 0.22, 1.0), roughness=0.25, metallic=0.9, emission_color=(0.95, 0.78, 0.22, 1.0), emission_strength=4.0)

    # 3 Stepped Tiers
    tiers = [
        (18.0, 18.0, 3.0, 1.5),
        (13.0, 13.0, 3.0, 4.5),
        (8.5, 8.5, 3.0, 7.5)
    ]
    for w, l, h, z in tiers:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, z))
        t = bpy.context.active_object
        t.scale = (w, l, h)
        t.data.materials.append(mat_stone)

    # Summit Shrine Pavilion
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 9.8))
    shrine = bpy.context.active_object
    shrine.scale = (4.5, 4.5, 1.6)
    shrine.data.materials.append(mat_stone)

    # Golden Relic Altar
    bpy.ops.mesh.primitive_cylinder_add(vertices=8, radius=0.6, depth=1.2, location=(0, 0, 11.0))
    altar = bpy.context.active_object
    altar.data.materials.append(mat_gold_relic)

    # Central Stone Ramp / Staircase on Front (-Y side)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -7.0, 4.5), rotation=(math.radians(28), 0, 0))
    ramp = bpy.context.active_object
    ramp.scale = (3.5, 14.5, 0.8)
    ramp.data.materials.append(mat_stone)

    # Moss Patches on steps
    for sign_x in [-1, 1]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(sign_x * 5.2, 3.0, 3.1))
        m1 = bpy.context.active_object
        m1.scale = (3.0, 3.0, 0.15)
        m1.data.materials.append(mat_moss)

    finalize_and_export("landmark_pyramid.glb", "Landmark_Pyramid")

# ==============================================================================
# 4. CRASHED EXPEDITION BUSH PLANE
# ==============================================================================
def create_crashed_plane():
    reset_scene()
    mat_fuselage = create_material("PlaneAlloy", (0.82, 0.84, 0.86, 1.0), roughness=0.35, metallic=0.75)
    mat_stripes = create_material("PlaneStripe", (0.85, 0.22, 0.12, 1.0), roughness=0.4, metallic=0.3)
    mat_glass = create_material("PlaneGlass", (0.15, 0.25, 0.35, 1.0), roughness=0.1, metallic=0.9)
    mat_engine = create_material("PlaneEngine", (0.18, 0.18, 0.2, 1.0), roughness=0.7, metallic=0.9)
    mat_vines = create_material("JungleVines", (0.12, 0.38, 0.12, 1.0), roughness=0.85)

    # Fuselage (Cylinder laid down on side, slightly tilted into the dirt)
    bpy.ops.mesh.primitive_cylinder_add(vertices=12, radius=1.1, depth=9.0, location=(0, 0, 1.1), rotation=(math.radians(98), math.radians(12), math.radians(15)))
    fuselage = bpy.context.active_object
    fuselage.data.materials.append(mat_fuselage)

    # Wings (Left and Right)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(-3.8, 0.2, 1.8), rotation=(math.radians(10), math.radians(8), math.radians(15)))
    wing_l = bpy.context.active_object
    wing_l.scale = (6.5, 2.2, 0.18)
    wing_l.data.materials.append(mat_stripes)

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(3.8, -0.2, 0.9), rotation=(math.radians(18), math.radians(-14), math.radians(15)))
    wing_r = bpy.context.active_object
    wing_r.scale = (6.5, 2.2, 0.18)
    wing_r.data.materials.append(mat_stripes)

    # Tail Fin
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.8, 3.8, 2.4), rotation=(math.radians(-25), 0, math.radians(15)))
    tail = bpy.context.active_object
    tail.scale = (0.15, 1.8, 2.2)
    tail.data.materials.append(mat_stripes)

    # Engine Cowlings & Bent Propellers
    for sign_x in [-1, 1]:
        bpy.ops.mesh.primitive_cylinder_add(vertices=10, radius=0.6, depth=1.8, location=(sign_x * 2.6, -1.0, 1.3), rotation=(math.radians(90), 0, 0))
        eng = bpy.context.active_object
        eng.data.materials.append(mat_engine)

    # Cockpit Glass
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(-0.1, -3.2, 1.6), rotation=(math.radians(45), 0, math.radians(15)))
    glass = bpy.context.active_object
    glass.scale = (1.4, 1.0, 0.6)
    glass.data.materials.append(mat_glass)

    # Overgrown Vines wrapped around fuselage
    for i in range(4):
        bpy.ops.mesh.primitive_torus_add(major_radius=1.2, minor_radius=0.1, location=(0, -2.0 + i * 1.5, 1.1), rotation=(0, math.radians(90), math.radians(15)))
        vine = bpy.context.active_object
        vine.data.materials.append(mat_vines)

    finalize_and_export("landmark_crashed_plane.glb", "Landmark_Crashed_Plane")

# ==============================================================================
# 5. ROAD INFRASTRUCTURE: GUARDRAIL & REFLECTIVE SIGNS
# ==============================================================================
def create_road_guardrail():
    reset_scene()
    mat_wood = create_material("RailWood", (0.42, 0.28, 0.18, 1.0), roughness=0.85)
    mat_reflector = create_material("ReflectorStripe", (0.9, 0.1, 0.1, 1.0), roughness=0.2, emission_color=(0.9, 0.1, 0.1, 1.0), emission_strength=4.0)

    # 3 Sturdy Support Posts
    for x in [-2.5, 0.0, 2.5]:
        bpy.ops.mesh.primitive_cylinder_add(vertices=8, radius=0.14, depth=1.6, location=(x, 0, 0.8))
        post = bpy.context.active_object
        post.data.materials.append(mat_wood)

    # Horizontal Barrier Beam (6m long)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 1.1))
    beam = bpy.context.active_object
    beam.scale = (5.8, 0.16, 0.42)
    beam.data.materials.append(mat_wood)

    # Red Reflective Strips on ends
    for x in [-2.2, 2.2]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(x, -0.09, 1.1))
        strip = bpy.context.active_object
        strip.scale = (0.35, 0.04, 0.25)
        strip.data.materials.append(mat_reflector)

    finalize_and_export("road_guardrail.glb", "Road_Guardrail")

def create_road_sign_arrow():
    reset_scene()
    mat_metal = create_material("SignMetal", (0.3, 0.32, 0.35, 1.0), roughness=0.6, metallic=0.8)
    mat_board = create_material("SignYellow", (0.95, 0.78, 0.08, 1.0), roughness=0.3, metallic=0.2)
    mat_chevron = create_material("SignBlack", (0.05, 0.05, 0.05, 1.0), roughness=0.5)

    # Post
    bpy.ops.mesh.primitive_cylinder_add(vertices=8, radius=0.08, depth=2.4, location=(0, 0, 1.2))
    post = bpy.context.active_object
    post.data.materials.append(mat_metal)

    # Diamond / Rectangular Caution Arrow Board
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -0.05, 1.9))
    board = bpy.context.active_object
    board.scale = (1.2, 0.05, 0.8)
    board.data.materials.append(mat_board)

    # Chevron Arrow Indicator
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -0.08, 1.9), rotation=(0, 0, math.radians(45)))
    arrow = bpy.context.active_object
    arrow.scale = (0.45, 0.02, 0.45)
    arrow.data.materials.append(mat_chevron)

    finalize_and_export("road_sign_arrow.glb", "Road_Sign_Arrow")

def create_road_sign_distance():
    reset_scene()
    mat_post = create_material("SignPostWood", (0.4, 0.26, 0.16, 1.0), roughness=0.85)
    mat_plank = create_material("SignPlank", (0.85, 0.82, 0.75, 1.0), roughness=0.6)
    mat_text = create_material("SignTextGreen", (0.08, 0.35, 0.14, 1.0), roughness=0.5)

    # Vertical Post
    bpy.ops.mesh.primitive_cylinder_add(vertices=8, radius=0.1, depth=2.2, location=(0, 0, 1.1))
    post = bpy.context.active_object
    post.data.materials.append(mat_post)

    # Direction Plank 1 (Top)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.3, 0, 1.8))
    p1 = bpy.context.active_object
    p1.scale = (1.5, 0.08, 0.32)
    p1.data.materials.append(mat_plank)

    # Direction Plank 2 (Bottom, opposite angle)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(-0.3, 0, 1.35))
    p2 = bpy.context.active_object
    p2.scale = (1.5, 0.08, 0.32)
    p2.data.materials.append(mat_text)

    finalize_and_export("road_sign_distance.glb", "Road_Sign_Distance")

# ==============================================================================
# 6. EXPEDITION VEHICLE 4: TRAIL SCOUT ATV / QUAD BIKE
# ==============================================================================
def create_trail_scout_atv():
    reset_scene()
    mat_chassis = create_material("ATVFrame", (0.1, 0.12, 0.14, 1.0), roughness=0.6, metallic=0.85)
    mat_body = create_material("ATVBody", (0.05, 0.65, 0.85, 1.0), roughness=0.25, metallic=0.6) # Cyan / Electric Blue
    mat_seat = create_material("ATVSeat", (0.12, 0.12, 0.12, 1.0), roughness=0.9, metallic=0.0) # Leather seat
    mat_metal = create_material("ATVMetal", (0.6, 0.65, 0.7, 1.0), roughness=0.35, metallic=0.9)
    mat_lights = create_material("ATVLight", (1.0, 0.98, 0.8, 1.0), roughness=0.1, emission_color=(1.0, 0.98, 0.8, 1.0), emission_strength=7.0)
    mat_taillight = create_material("ATVTaillight", (0.95, 0.05, 0.05, 1.0), roughness=0.2, emission_color=(0.95, 0.05, 0.05, 1.0), emission_strength=5.0)

    # Steel Tubular Chassis
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0.45))
    frame = bpy.context.active_object
    frame.scale = (0.9, 2.2, 0.28)
    frame.data.materials.append(mat_chassis)

    # Main Body Fenders (Aggressive angular sport ATV)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0.75))
    body = bpy.context.active_object
    body.scale = (1.4, 2.3, 0.35)
    body.data.materials.append(mat_body)

    # Front Hood Nosecone (-Y is Front!)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -0.85, 0.88), rotation=(math.radians(-18), 0, 0))
    hood = bpy.context.active_object
    hood.scale = (0.95, 0.85, 0.3)
    hood.data.materials.append(mat_body)

    # Leather Saddle Seat
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0.15, 0.98))
    seat = bpy.context.active_object
    seat.scale = (0.55, 1.25, 0.22)
    seat.data.materials.append(mat_seat)

    # Handlebars & Stem
    bpy.ops.mesh.primitive_cylinder_add(radius=0.04, depth=0.55, location=(0, -0.5, 1.15), rotation=(math.radians(22), 0, 0))
    stem = bpy.context.active_object
    stem.data.materials.append(mat_chassis)

    bpy.ops.mesh.primitive_cylinder_add(radius=0.035, depth=1.1, location=(0, -0.4, 1.35), rotation=(0, math.radians(90), 0))
    bar = bpy.context.active_object
    bar.data.materials.append(mat_chassis)

    # Front Metal Bullbar / Winch Mount
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, -1.25, 0.55))
    bumper = bpy.context.active_object
    bumper.scale = (1.2, 0.15, 0.3)
    bumper.data.materials.append(mat_metal)

    # Front Twin Headlights
    for sx in [-0.35, 0.35]:
        bpy.ops.mesh.primitive_cylinder_add(radius=0.12, depth=0.2, location=(sx, -1.28, 0.8), rotation=(math.radians(90), 0, 0))
        lamp = bpy.context.active_object
        lamp.data.materials.append(mat_lights)

    # Rear Cargo Rack (+Y is Rear)
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 1.05, 0.92))
    rack = bpy.context.active_object
    rack.scale = (1.1, 0.65, 0.1)
    rack.data.materials.append(mat_metal)

    # Rear Brake Lights
    for sx in [-0.4, 0.4]:
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(sx, 1.2, 0.8))
        tl = bpy.context.active_object
        tl.scale = (0.18, 0.05, 0.12)
        tl.data.materials.append(mat_taillight)

    finalize_and_export("atv_scout.glb", "ATV_Scout")

def create_wheel_atv():
    reset_scene()
    mat_rubber = create_material("ATVRubber", (0.08, 0.08, 0.08, 1.0), roughness=0.85)
    mat_rim = create_material("ATVRim", (0.85, 0.85, 0.9, 1.0), roughness=0.25, metallic=0.85)

    # Knobby Quad Tire (Radius 0.36, Width 0.32)
    bpy.ops.mesh.primitive_cylinder_add(vertices=16, radius=0.36, depth=0.32, location=(0, 0, 0), rotation=(0, math.radians(90), 0))
    tire = bpy.context.active_object
    tire.data.materials.append(mat_rubber)

    # Rim
    bpy.ops.mesh.primitive_cylinder_add(vertices=16, radius=0.22, depth=0.34, location=(0, 0, 0), rotation=(0, math.radians(90), 0))
    rim = bpy.context.active_object
    rim.data.materials.append(mat_rim)

    finalize_and_export("wheel_atv.glb", "Wheel_ATV")

if __name__ == "__main__":
    print("=== MODELING EXPEDITION HORIZON EXPANSION ASSETS ===")
    create_firewatch_tower()
    create_radar_observatory()
    create_step_pyramid()
    create_crashed_plane()
    create_road_guardrail()
    create_road_sign_arrow()
    create_road_sign_distance()
    create_trail_scout_atv()
    create_wheel_atv()
    print("=== ALL EXPANSION ASSETS CREATED SUCCESSFULLY! ===")
