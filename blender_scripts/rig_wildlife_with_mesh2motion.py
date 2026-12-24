import bpy
import math
import os
import mathutils

RAW_SK_DIR = "/home/mino/gamePro/driveopenworld/scratch/wildlife_raw/sketchfab"
RAW_M2M_DIR = "/home/mino/gamePro/driveopenworld/scratch/wildlife_raw/m2m"
OUT_DIR = "/home/mino/gamePro/driveopenworld/assets/models/wildlife"
CHK_DIR = "/home/mino/gamePro/driveopenworld/scratch/wildlife_check"
os.makedirs(OUT_DIR, exist_ok=True)
os.makedirs(CHK_DIR, exist_ok=True)

# Note: yaw_deg rotates the raw Sketchfab mesh around +Z so its HEAD faces -Y (matching Mesh2Motion!)
# and its feet sit at Z=0. We verify every animal visually in CHK_DIR contact sheets!
SPECS = [
    {
        "name": "deer",
        "rig": "horse",
        "yaw_deg": 90.0,
        "target_height": 1.45,
        "torso_top_frac": 0.68, # Exclude antlers when fitting spine height
        "keep": None,
        "anims": [("Idle", "idle.glb"), ("Walk", "walk.glb"), ("Run", "run.glb"), ("Eat", "eating.glb"), ("Death", "death.glb")],
    },
    {
        "name": "elk",
        "rig": "horse",
        "yaw_deg": 0.0,
        "target_height": 1.85,
        "torso_top_frac": 0.64,
        "keep": None,
        "anims": [("Idle", "idle.glb"), ("Walk", "walk.glb"), ("Run", "run.glb"), ("Eat", "eating.glb"), ("Death", "death.glb")],
    },
    {
        "name": "caribou",
        "rig": "horse",
        "yaw_deg": 180.0,
        "target_height": 1.65,
        "torso_top_frac": 0.62,
        "keep": None,
        "anims": [("Idle", "idle.glb"), ("Walk", "walk.glb"), ("Run", "run.glb"), ("Eat", "eating.glb"), ("Death", "death.glb")],
    },
    {
        "name": "boar",
        "rig": "fox",
        "yaw_deg": -61.0,
        "target_height": 0.92,
        "torso_top_frac": 0.90,
        "keep": None,
        "anims": [("Idle", "idle.glb"), ("Walk", "walk.glb"), ("Run", "run.glb"), ("Bite", "bite.glb"), ("Death", "death.glb")],
    },
    {
        "name": "wolf",
        "rig": "fox",
        "yaw_deg": -90.0,
        "target_height": 1.02,
        "torso_top_frac": 0.78,
        "keep": None,
        "anims": [("Idle", "idle.glb"), ("Walk", "walk.glb"), ("Run", "run.glb"), ("Bite", "bite.glb"), ("Death", "death.glb")],
    },
    {
        "name": "coyote",
        "rig": "fox",
        "yaw_deg": 0.0,
        "target_height": 0.85,
        "torso_top_frac": 0.78,
        "keep": ["Fox_by_vladhad22@gmail.com_0"],
        "anims": [("Idle", "idle.glb"), ("Walk", "walk.glb"), ("Run", "run.glb"), ("Bite", "bite.glb"), ("Death", "death.glb")],
    },
    {
        "name": "bird_hawk",
        "rig": "bird",
        "yaw_deg": 0.0,
        "target_height": 0.55,
        "torso_top_frac": 1.0,
        "keep": ["Object_7"],
        "anims": [("Flap", "flap.glb"), ("Glide", "glide.glb"), ("Idle", "idle.glb"), ("Death", "death.glb")],
    },
    {
        "name": "bird_tern",
        "rig": "bird",
        "yaw_deg": 0.0,
        "target_height": 0.45,
        "torso_top_frac": 1.0,
        "keep": ["Cube_0"],
        "anims": [("Flap", "flap.glb"), ("Glide", "glide.glb"), ("Idle", "idle.glb"), ("Death", "death.glb")],
    },
]


def iter_fcurves(action):
    if hasattr(action, "fcurves"):
        for fc in action.fcurves:
            yield fc
        return
    for layer in getattr(action, "layers", []):
        for strip in getattr(layer, "strips", []):
            for slot in getattr(action, "slots", []):
                bag = strip.channelbag(slot) if hasattr(strip, "channelbag") else None
                if bag and hasattr(bag, "fcurves"):
                    for fc in bag.fcurves:
                        yield fc


def mesh_verts_world(obj):
    mw = obj.matrix_world
    return [mw @ v.co for v in obj.data.vertices]


def bounds_of(pts):
    mn = mathutils.Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = mathutils.Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return mn, mx


def point_to_segment_dist(p, a, b):
    ab = b - a
    denom = ab.dot(ab)
    if denom < 1e-8:
        return (p - a).length
    t = max(0.0, min(1.0, (p - a).dot(ab) / denom))
    return (p - (a + ab * t)).length


def normalize_materials(mesh_obj):
    for mat in mesh_obj.data.materials:
        if not mat:
            continue
        if getattr(mat, "node_tree", None):
            for node in mat.node_tree.nodes:
                if node.type == 'BSDF_PRINCIPLED':
                    node.inputs['Metallic'].default_value = 0.0
                    if 'Roughness' in node.inputs and not node.inputs['Roughness'].is_linked:
                        node.inputs['Roughness'].default_value = max(0.75, node.inputs['Roughness'].default_value)


def measure_quadruped_anatomy(pts, torso_top_frac):
    mn, mx = bounds_of(pts)
    sz = mx - mn
    # Separate leg region (bottom 22% of total height)
    leg_z_cut = mn.z + sz.z * 0.22
    leg_pts = [p for p in pts if p.z <= leg_z_cut]
    if len(leg_pts) < 8:
        leg_pts = [p for p in pts if p.z <= mn.z + sz.z * 0.35]
    # Split front (-Y) vs back (+Y) legs by median Y of leg points
    mid_leg_y = (min(p.y for p in leg_pts) + max(p.y for p in leg_pts)) * 0.5
    front_legs = [p for p in leg_pts if p.y < mid_leg_y]
    back_legs = [p for p in leg_pts if p.y >= mid_leg_y]
    if not front_legs:
        front_legs = leg_pts
    if not back_legs:
        back_legs = leg_pts

    front_y = sum(p.y for p in front_legs) / len(front_legs)
    back_y = sum(p.y for p in back_legs) / len(back_legs)
    leg_x_half = max(0.08, sum(abs(p.x) for p in leg_pts) / len(leg_pts))

    # Measure torso back height (excluding tall antlers / ears!)
    mid_body = [p for p in pts if front_y * 0.75 <= p.y <= back_y * 0.75]
    if not mid_body:
        mid_body = pts
    back_z = max(p.z for p in mid_body)
    back_z = min(back_z, mn.z + sz.z * torso_top_frac)
    belly_z = min(p.z for p in mid_body if abs(p.x) <= leg_x_half * 0.65) if any(abs(p.x) <= leg_x_half * 0.65 for p in mid_body) else (back_z * 0.45)
    # Guard belly_z in realistic range (leg length is typically 40-65% of back height)
    belly_z = max(back_z * 0.34, min(belly_z, back_z * 0.66))

    # Head/neck region at front (-Y)
    head_zone = [p for p in pts if p.y <= front_y - sz.y * 0.05 and p.z >= belly_z * 0.85]
    if head_zone:
        head_y = min(p.y for p in head_zone)
    else:
        head_y = mn.y

    return {
        "mn": mn,
        "mx": mx,
        "sz": sz,
        "front_y": front_y,
        "back_y": back_y,
        "mid_leg_y": (front_y + back_y) * 0.5,
        "leg_x_half": leg_x_half,
        "belly_z": belly_z,
        "back_z": back_z,
        "head_y": head_y,
    }


def fit_m2m_armature_to_quadruped(arm_obj, rig_type, anat):
    # Canonical Mesh2Motion coordinates before reshaping
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm_obj.data.edit_bones

    # Measure M2M front leg foot, back leg foot, spine back Z, hip X
    if rig_type == "horse":
        m_fl = eb["front_leg_leaf_l"].head.copy()
        m_bl = eb["back_leg_leaf_l"].head.copy()
        m_hips_z = eb["hips"].head.z
        m_sp4_z = eb["spine_4"].head.z
    else:
        m_fl = eb["front_leg_tip_l"].head.copy()
        m_bl = eb["back_leg_tip_l"].head.copy()
        m_hips_z = eb["hips"].head.z
        m_sp4_z = eb["spine_3"].head.z

    m_mid_y = (m_fl.y + m_bl.y) * 0.5
    m_leg_span_y = max(0.2, m_bl.y - m_fl.y)
    m_leg_x = max(0.08, abs(m_fl.x + m_bl.x) * 0.5)
    m_spine_z = max(0.4, (m_hips_z + m_sp4_z) * 0.5)

    # Target animal coordinates
    a_leg_span_y = max(0.25, anat["back_y"] - anat["front_y"])
    a_mid_y = anat["mid_leg_y"]
    # Keep spine bone comfortably inside torso (82% of back height)
    a_spine_z = max(0.32, anat["back_z"] * 0.84)

    sx = anat["leg_x_half"] / m_leg_x
    sy = a_leg_span_y / m_leg_span_y
    sz = a_spine_z / m_spine_z
    # Keep sx sane so ribcage doesn't squash/explode
    sx = max(0.55, min(sx, 2.2))

    # Map every bone head & tail cleanly axis-aligned while keeping hooves at Z=0
    for b in eb:
        for attr in ("head", "tail"):
            p = getattr(b, attr)
            if b.name.lower() == "root":
                continue
            p.x = p.x * sx
            p.y = (p.y - m_mid_y) * sy + a_mid_y
            p.z = max(0.0, p.z * sz)

    bpy.ops.object.mode_set(mode='OBJECT')
    bpy.context.view_layer.update()
    return (sx, sy, sz)


def assign_anatomical_quadruped_weights(mesh_obj, arm_obj, anat):
    # Clear existing vertex groups
    mesh_obj.vertex_groups.clear()
    bones = list(arm_obj.data.bones)
    groups = {b.name: mesh_obj.vertex_groups.new(name=b.name) for b in bones}

    # Build anatomical bone pools
    front_l, front_r = [], []
    back_l, back_r = [], []
    spine_bones, head_bones, tail_bones = [], [], []
    for b in bones:
        nl = b.name.lower()
        if nl == "root" or "leaf" in nl or "tip" in nl or "ribcage" in nl:
            continue
        seg = (b.name, arm_obj.matrix_world @ b.head_local, arm_obj.matrix_world @ b.tail_local)
        if nl.startswith("front_leg") or nl.startswith("front_scapula") or nl.startswith("front_humerus"):
            if nl.endswith("_l"):
                front_l.append(seg)
            elif nl.endswith("_r"):
                front_r.append(seg)
        elif nl.startswith("back_leg"):
            if nl.endswith("_l"):
                back_l.append(seg)
            elif nl.endswith("_r"):
                back_r.append(seg)
        elif nl.startswith("tail"):
            tail_bones.append(seg)
        elif any(k in nl for k in ("head", "nose", "jaw", "ear", "neck", "spine_5", "spine_6")):
            head_bones.append(seg)
        elif nl.startswith("spine") or nl == "hips":
            spine_bones.append(seg)

    # Fallback safety if bone naming differs
    head_main = arm_obj.data.bones.get("head")
    head_name = head_main.name if head_main else (head_bones[0][0] if head_bones else "hips")

    mid_y = anat["mid_leg_y"]
    belly_z = anat["belly_z"]
    back_z = anat["back_z"]
    front_y = anat["front_y"]
    back_y = anat["back_y"]
    leg_z_strict = belly_z * 1.06
    head_y_cut = front_y - anat["sz"].y * 0.04
    tail_y_cut = back_y + anat["sz"].y * 0.14

    def _bind_pool(vi, wp, pool, rigid=False):
        if not pool:
            groups[head_name].add([vi], 1.0, 'REPLACE')
            return
        dists = [(point_to_segment_dist(wp, a, b), bn) for bn, a, b in pool]
        dists.sort(key=lambda x: x[0])
        if rigid or len(dists) == 1:
            groups[dists[0][1]].add([vi], 1.0, 'REPLACE')
            return
        top = dists[:3]
        raw_w = [1.0 / max(d * d, 1e-5) for d, _ in top]
        s = sum(raw_w)
        for (d, bn), w in zip(top, raw_w):
            nw = w / s
            if nw >= 0.05:
                groups[bn].add([vi], nw, 'REPLACE')

    # Include hips/pelvis/scapula inside upper-leg pools so thighs bend smoothly into the torso
    hips_seg = next((s for s in spine_bones if s[0] == "hips"), None)
    front_sp_seg = spine_bones[-1] if spine_bones else None
    front_l_full = front_l + ([front_sp_seg] if front_sp_seg else [])
    front_r_full = front_r + ([front_sp_seg] if front_sp_seg else [])
    back_l_full = back_l + ([hips_seg] if hips_seg else [])
    back_r_full = back_r + ([hips_seg] if hips_seg else [])

    leg_span = max(0.25, back_y - front_y)
    # Continuous anatomical column bounds (NO sharp horizontal belly_z tear line!)
    front_col_y = front_y + leg_span * 0.27
    back_col_y = back_y - leg_span * 0.27
    shoulder_z = back_z * 0.88

    mw = mesh_obj.matrix_world
    for v in mesh_obj.data.vertices:
        wp = mw @ v.co
        # 1. Antlers / top of head rigidly bound to 'head' so antlers never twist
        if wp.z > back_z * 1.02 and wp.y < mid_y:
            groups[head_name].add([v.index], 1.0, 'REPLACE')
        # 2. Tail strictly bound to tail bones
        elif wp.y > tail_y_cut and tail_bones and wp.z > belly_z * 0.9:
            _bind_pool(v.index, wp, tail_bones)
        # 3. Head / neck region
        elif wp.y < head_y_cut and wp.z >= belly_z * 0.72:
            _bind_pool(v.index, wp, head_bones)
        # 4. Full continuous front legs (hoof -> shin -> knee -> shoulder)
        elif wp.z < shoulder_z and wp.y < front_col_y and abs(wp.x) > 0.01:
            _bind_pool(v.index, wp, front_l_full if wp.x >= 0.0 else front_r_full)
        # 5. Full continuous hind legs (hoof -> hock -> thigh -> hip)
        elif wp.z < shoulder_z and wp.y > back_col_y and abs(wp.x) > 0.01:
            _bind_pool(v.index, wp, back_l_full if wp.x >= 0.0 else back_r_full)
        # 6. Lower hanging leg vertices anywhere below belly
        elif wp.z < belly_z * 0.95:
            if wp.y < mid_y:
                _bind_pool(v.index, wp, front_l_full if wp.x >= 0.0 else front_r_full)
            else:
                _bind_pool(v.index, wp, back_l_full if wp.x >= 0.0 else back_r_full)
        # 7. Torso / back
        else:
            _bind_pool(v.index, wp, spine_bones)


def assign_bird_weights(mesh_obj, arm_obj):
    mesh_obj.vertex_groups.clear()
    bones = [b for b in arm_obj.data.bones if b.name.lower() != "root"]
    groups = {b.name: mesh_obj.vertex_groups.new(name=b.name) for b in bones}
    segs = [(b.name, arm_obj.matrix_world @ b.head_local, arm_obj.matrix_world @ b.tail_local) for b in bones]
    mw = mesh_obj.matrix_world
    for v in mesh_obj.data.vertices:
        wp = mw @ v.co
        dists = []
        for bname, a, b in segs:
            nl = bname.lower()
            # Mirror isolation for left/right wings!
            if wp.x > 0.05 and ("_r" in nl or "right" in nl):
                continue
            if wp.x < -0.05 and ("_l" in nl or "left" in nl):
                continue
            dists.append((point_to_segment_dist(wp, a, b), bname))
        dists.sort(key=lambda x: x[0])
        if dists:
            d0, n0 = dists[0]
            if len(dists) >= 2:
                d1, n1 = dists[1]
                w0 = 1.0 / max(d0 ** 3, 1e-6)
                w1 = 1.0 / max(d1 ** 3, 1e-6)
                s = w0 + w1
                groups[n0].add([v.index], w0 / s, 'REPLACE')
                if w1 / s > 0.12:
                    groups[n1].add([v.index], w1 / s, 'REPLACE')
            else:
                groups[n0].add([v.index], 1.0, 'REPLACE')


def render_side_check(name, rig, arm_obj, anim_name, frame_num, out_png):
    scene = bpy.context.scene
    scene.render.engine = 'BLENDER_WORKBENCH'
    scene.display.shading.light = 'STUDIO'
    scene.display.shading.color_type = 'MATERIAL'
    scene.render.resolution_x = 512
    scene.render.resolution_y = 384
    scene.render.image_settings.file_format = 'PNG'

    cam_data = bpy.data.cameras.new("ChkCam")
    cam_data.type = 'ORTHO'
    cam_data.ortho_scale = 2.6 if rig != "bird" else 2.2
    cam_obj = bpy.data.objects.new("ChkCam", cam_data)
    scene.collection.objects.link(cam_obj)
    # Camera on +X looking toward -X: animal head (-Y) appears on the RIGHT!
    cam_obj.location = (5.0, 0.0, 0.85 if rig != "bird" else 0.35)
    cam_obj.rotation_euler = (math.radians(90.0), 0.0, math.radians(90.0))
    scene.camera = cam_obj

    scene.frame_set(frame_num)
    bpy.context.view_layer.update()
    scene.render.filepath = out_png
    bpy.ops.render.render(write_still=True)

    bpy.data.objects.remove(cam_obj, do_unlink=True)
    bpy.data.cameras.remove(cam_data)


def process_spec(spec):
    name = spec["name"]
    rig = spec["rig"]
    sk_path = os.path.join(RAW_SK_DIR, f"{name}.glb")
    m2m_rig_dir = os.path.join(RAW_M2M_DIR, rig)
    m2m_skel_path = os.path.join(m2m_rig_dir, "skeleton.glb")
    out_path = os.path.join(OUT_DIR, f"animal_{name}.glb")

    print(f"\n=== PROCESSING v2 {name} (rig={rig}, yaw={spec['yaw_deg']}) ===")
    bpy.ops.wm.read_factory_settings(use_empty=True)

    # 1. Import Sketchfab animal & strip helper/diorama objects
    bpy.ops.import_scene.gltf(filepath=sk_path)
    keep_list = spec["keep"]
    meshes = []
    for o in list(bpy.data.objects):
        if o.type == 'MESH':
            if o.name == 'Icosphere' or (keep_list and o.name not in keep_list):
                bpy.data.objects.remove(o, do_unlink=True)
            else:
                meshes.append(o)
        elif o.type == 'ARMATURE':
            bpy.data.objects.remove(o, do_unlink=True)
    for o in list(bpy.data.objects):
        if o.type == 'EMPTY':
            bpy.data.objects.remove(o, do_unlink=True)
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)

    # Bake each mesh's world transform directly into its vertices (zero parent surprises!)
    for m in meshes:
        mw = m.matrix_world.copy()
        m.parent = None
        m.matrix_world = mathutils.Matrix.Identity(4)
        for v in m.data.vertices:
            v.co = mw @ v.co
        m.data.update()

    bpy.ops.object.select_all(action='DESELECT')
    for m in meshes:
        m.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    animal_mesh = bpy.context.view_layer.objects.active
    animal_mesh.name = f"Animal_{name}"

    if len(animal_mesh.data.polygons) > 2200:
        dec = animal_mesh.modifiers.new(name="IrisXeDecimate", type='DECIMATE')
        dec.ratio = 1800.0 / float(len(animal_mesh.data.polygons))
        bpy.ops.object.modifier_apply(modifier=dec.name)

    normalize_materials(animal_mesh)

    # Rotate vertices directly around +Z by yaw_deg so HEAD faces -Y
    rot_m = mathutils.Matrix.Rotation(math.radians(spec["yaw_deg"]), 4, 'Z')
    for v in animal_mesh.data.vertices:
        v.co = rot_m @ v.co
    animal_mesh.data.update()

    # Ground at Z=0, center X/Y, scale to target_height directly in vertex coords
    pts = [v.co.copy() for v in animal_mesh.data.vertices]
    mn, mx = bounds_of(pts)
    sz = mx - mn
    cx = (mn.x + mx.x) * 0.5
    cy = (mn.y + mx.y) * 0.5
    s_f = spec["target_height"] / max(sz.z, 1e-4)
    for v in animal_mesh.data.vertices:
        v.co = mathutils.Vector(((v.co.x - cx) * s_f, (v.co.y - cy) * s_f, (v.co.z - mn.z) * s_f))
    animal_mesh.data.update()

    pts = [v.co.copy() for v in animal_mesh.data.vertices]
    mn, mx = bounds_of(pts)
    sz = mx - mn
    if rig != "bird":
        assert sz.y > sz.x * 1.05, f"{name} is sideways after yaw={spec['yaw_deg']}! sz=({sz.x:.2f},{sz.y:.2f},{sz.z:.2f})"
    print(f"  Aligned verts: sz=({sz.x:.2f}, {sz.y:.2f}, {sz.z:.2f}), minZ={mn.z:.3f}")

    # 2. Import official CC0 Mesh2Motion skeleton & reshape anatomically!
    before_objs = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=m2m_skel_path)
    m2m_arm = None
    for o in [obj for obj in bpy.data.objects if obj not in before_objs]:
        if o.type == 'ARMATURE':
            m2m_arm = o
        elif o.type == 'MESH':
            bpy.data.objects.remove(o, do_unlink=True)
    m2m_arm.name = f"Armature_{name}"

    if rig != "bird":
        anat = measure_quadruped_anatomy(pts, spec["torso_top_frac"])
        scales = fit_m2m_armature_to_quadruped(m2m_arm, rig, anat)
        print(f"  Anatomy: front_y={anat['front_y']:+.2f} back_y={anat['back_y']:+.2f} belly_z={anat['belly_z']:.2f} back_z={anat['back_z']:.2f} | scales=({scales[0]:.2f},{scales[1]:.2f},{scales[2]:.2f})")
        assign_anatomical_quadruped_weights(animal_mesh, m2m_arm, anat)
    else:
        # Fit bird uniformly by wingspan
        arm_pts = [m2m_arm.matrix_world @ b.head_local for b in m2m_arm.data.bones if b.name.lower() != "root"]
        amn, amx = bounds_of(arm_pts)
        asz = amx - amn
        fit_s = sz.x / max(asz.x, 1e-4)
        scales = (fit_s, fit_s, fit_s)
        ac = (amn + amx) * 0.5
        mc = (mn + mx) * 0.5
        bpy.context.view_layer.objects.active = m2m_arm
        bpy.ops.object.mode_set(mode='EDIT')
        for b in m2m_arm.data.edit_bones:
            if b.name.lower() == "root":
                continue
            for attr in ("head", "tail"):
                p = getattr(b, attr)
                p.x = (p.x - ac.x) * fit_s + mc.x
                p.y = (p.y - ac.y) * fit_s + mc.y
                p.z = max(0.0, (p.z - amn.z) * fit_s + mn.z)
        bpy.ops.object.mode_set(mode='OBJECT')
        assign_bird_weights(animal_mesh, m2m_arm)

    # Bind mesh to armature with ARMATURE modifier (preserving our exact clean weights!)
    animal_mesh.parent = m2m_arm
    mod = animal_mesh.modifiers.new(name="Armature", type='ARMATURE')
    mod.object = m2m_arm

    # 3. Import official CC0 Mesh2Motion animation clips & scale hips/root location keys cleanly
    if not m2m_arm.animation_data:
        m2m_arm.animation_data_create()
    idle_act = None
    walk_act = None
    for clip_name, fname in spec["anims"]:
        apath = os.path.join(m2m_rig_dir, "animations", fname)
        if not os.path.exists(apath):
            continue
        b_objs = set(bpy.data.objects)
        b_acts = set(bpy.data.actions)
        bpy.ops.import_scene.gltf(filepath=apath)
        n_acts = [a for a in bpy.data.actions if a not in b_acts]
        for o in list(bpy.data.objects):
            if o not in b_objs:
                bpy.data.objects.remove(o, do_unlink=True)
        if not n_acts:
            continue
        act = n_acts[0]
        act.name = clip_name
        # Keep bone rotations verbatim; scale root/hips location offsets proportionally to vertical/leg scale!
        avg_loc_s = (scales[1] + scales[2]) * 0.5
        for fc in iter_fcurves(act):
            if fc.data_path.endswith(".location"):
                # Blender local bone Y is usually along the bone, use conservative uniform scale so hops never clip ground
                for kp in fc.keyframe_points:
                    kp.co[1] *= avg_loc_s
                    kp.handle_left[1] *= avg_loc_s
                    kp.handle_right[1] *= avg_loc_s
        track = m2m_arm.animation_data.nla_tracks.new()
        track.name = clip_name
        f_start = int(max(1, act.frame_range[0]))
        strip = track.strips.new(clip_name, f_start, act)
        strip.name = clip_name
        # Mute tracks so they don't blend on top of each other during export preview; NLA_TRACKS exports every unmuted-by-strip track!
        track.mute = True
        if clip_name in ("Idle", "Glide"):
            idle_act = act
        if clip_name in ("Walk", "Flap"):
            walk_act = act
        print(f"  + M2M anim '{clip_name}' ({int(act.frame_range[1]-act.frame_range[0])}f)")

    # Render side-view verification PNGs BEFORE export (Idle frame 1 & Walk/Flap mid-stride!)
    if idle_act:
        m2m_arm.animation_data.action = idle_act
        render_side_check(name, rig, m2m_arm, idle_act.name, 1, os.path.join(CHK_DIR, f"{name}_idle.png"))
    if walk_act:
        m2m_arm.animation_data.action = walk_act
        mid_f = int((walk_act.frame_range[0] + walk_act.frame_range[1]) * 0.5)
        render_side_check(name, rig, m2m_arm, walk_act.name, mid_f, os.path.join(CHK_DIR, f"{name}_walk.png"))

    # Restore Idle/unmuted for export using ACTIONS mode (unmuting tracks cleanly for NLA_TRACKS export)
    m2m_arm.animation_data.action = None
    for t in m2m_arm.animation_data.nla_tracks:
        t.mute = False
    # Place timeline at frame 1 with Idle soloed so default rest frame is Idle (not Death!)
    bpy.context.scene.frame_set(1)

    bpy.ops.object.select_all(action='DESELECT')
    m2m_arm.select_set(True)
    animal_mesh.select_set(True)
    bpy.context.view_layer.objects.active = m2m_arm
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format='GLB',
        use_selection=True,
        export_yup=True,
        export_animations=True,
        export_animation_mode='NLA_TRACKS',
        export_skins=True,
        export_materials='EXPORT',
        export_draco_mesh_compression_enable=False,
    )
    print(f"  EXPORTED -> {out_path} ({os.path.getsize(out_path)//1024} KB)")


for s in SPECS:
    process_spec(s)
print("\nALL 8 WILDLIFE ANIMALS RE-RIGGED v2 & CONTACT SHEETS RENDERED!")
