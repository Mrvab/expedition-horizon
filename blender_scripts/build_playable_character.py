#!/usr/bin/env python3
"""
build_playable_character.py

Combines the Sketchfab Mechanic character (CC-BY by 00amza / Hamza Sajid)
with 4 Mixamo movement animations (Breathing Idle, Walking, Standard Run, Jump)
in Blender 5.2.1 LTS, normalizes scale/orientation/grounding for Godot 4.7,
fixes the 1024x512 albedo texture, retargets all 65 Mixamo bones cleanly,
and exports a single game-ready GLB:
    assets/models/player/mechanic_character.glb
"""

import math
import os
import bpy
from mathutils import Matrix, Vector

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
CHAR_FBX = os.path.join(
    WORKSPACE_DIR, "scratch", "sketchfab_character", "unzipped", "source", "Mechanic.fbx"
)
CHAR_TEX = os.path.join(
    WORKSPACE_DIR, "scratch", "sketchfab_character", "unzipped", "textures", "Mechanic.jpeg"
)
MIXAMO_DIR = os.path.join(WORKSPACE_DIR, "scratch", "mixamo_anims")
WEAPON_MIXAMO_DIR = os.path.join(WORKSPACE_DIR, "scratch", "mixamo_weapon_anims")
OUT_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "player")
OUT_GLB = os.path.join(OUT_DIR, "mechanic_character.glb")

ANIM_CLIPS = [
    {
        "name": "Idle",
        "fbx": os.path.join(MIXAMO_DIR, "Breathing Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
    },
    {
        "name": "Walk",
        "fbx": os.path.join(MIXAMO_DIR, "Walking.fbx"),
        "is_loop": True,
        "strip_root_xy": "ramp",
    },
    {
        "name": "Run",
        "fbx": os.path.join(MIXAMO_DIR, "Standard Run.fbx"),
        "is_loop": True,
        "strip_root_xy": "ramp",
    },
    {
        # Takeoff-trimmed Jump clip (legacy name compatibility + standing jump)
        "name": "Jump",
        "fbx": os.path.join(MIXAMO_DIR, "Jumping Up Action Idle.fbx"),
        "is_loop": False,
        "trim_start": 16,
        "trim_end": 26,
        "strip_root_xy": "anchor",
        "max_hips_z_delta": 0.14,
    },
    {
        # Immediate zero-windup takeoff into mid-air tuck
        "name": "JumpStart",
        "fbx": os.path.join(MIXAMO_DIR, "Jumping Up Blend.fbx"),
        "is_loop": False,
        "trim_start": 1,
        "trim_end": 8,
        "strip_root_xy": "anchor",
        "max_hips_z_delta": 0.10,
    },
    {
        # Seamless mid-air falling loop
        "name": "FallLoop",
        "fbx": os.path.join(MIXAMO_DIR, "Falling Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "anchor",
    },
    {
        # Touchdown-aligned landing compression & quick recovery
        "name": "JumpLand",
        "fbx": os.path.join(MIXAMO_DIR, "Falling To Landing.fbx"),
        "is_loop": False,
        "trim_start": 9,
        "trim_end": 27,
        "strip_root_xy": "anchor",
    },
    {
        # High-impact forward roll recovery from steep cliff drops
        "name": "HardLandRoll",
        "fbx": os.path.join(MIXAMO_DIR, "Falling To Roll.fbx"),
        "is_loop": False,
        "trim_start": 2,
        "trim_end": 45,
        "strip_root_xy": "anchor",
    },
    {
        # Zero-windup athletic running jump (trimmed at plant & drive frame)
        "name": "RunningJump",
        "fbx": os.path.join(MIXAMO_DIR, "Running Jump.fbx"),
        "is_loop": False,
        "trim_start": 1,
        "trim_end": 19,
        "strip_root_xy": "anchor",
        "max_hips_z_delta": 0.14,
    },
    {
        # High-cadence athletic sprint burst for Ground & Air Dash
        "name": "Dash",
        "fbx": os.path.join(MIXAMO_DIR, "Sprint.fbx"),
        "is_loop": True,
        "strip_root_xy": "ramp",
    },
    {
        # Slide phase 1: snappy entry drop from sprint into low slide
        "name": "SlideIn",
        "fbx": os.path.join(MIXAMO_DIR, "Running Slide.fbx"),
        "is_loop": False,
        "trim_start": 3,
        "trim_end": 12,
        "strip_root_xy": "anchor",
    },
    {
        # Slide phase 2: loopable low slide hold for flat & downhill surfing
        "name": "SlideHold",
        "fbx": os.path.join(MIXAMO_DIR, "Running Slide.fbx"),
        "is_loop": True,
        "ping_pong": True,
        "trim_start": 12,
        "trim_end": 22,
        "strip_root_xy": "anchor",
    },
    {
        # Slide phase 3: stand-up recovery into sprint/idle
        "name": "SlideOut",
        "fbx": os.path.join(MIXAMO_DIR, "Running Slide.fbx"),
        "is_loop": False,
        "trim_start": 23,
        "trim_end": 43,
        "strip_root_xy": "anchor",
    },
    {
        "name": "CrouchIdle",
        "fbx": os.path.join(MIXAMO_DIR, "Crouching Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
    },
    {
        "name": "CrouchWalk",
        "fbx": os.path.join(MIXAMO_DIR, "Crouched Walking.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
    },
    # -------------------------------------------------------------------------
    # Mixamo Melee & Firearm Weapon Combat Clips
    # -------------------------------------------------------------------------
    {
        "name": "MeleeIdle",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Standing Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
        "pose_style": "melee_guard",
    },
    {
        "name": "MeleeAttackH",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Standing Melee Attack Horizontal.fbx"),
        "is_loop": False,
        "trim_start": 14,
        "trim_end": 58,
        "strip_root_xy": "anchor",
    },
    {
        "name": "MeleeAttackD",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Standing Melee Attack Downward.fbx"),
        "is_loop": False,
        "trim_start": 12,
        "trim_end": 54,
        "strip_root_xy": "anchor",
    },
    {
        "name": "PistolIdle",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Pistol Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
    },
    {
        "name": "PistolShoot",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Shooting.fbx"),
        "is_loop": False,
        "trim_start": 5,
        "trim_end": 28,
        "strip_root_xy": "anchor",
    },
    {
        "name": "RifleIdle",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Rifle Aiming Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
    },
    {
        "name": "RifleShootRapid",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Firing Rifle.fbx"),
        "is_loop": False,
        "strip_root_xy": "anchor",
    },
    {
        "name": "ShotgunIdle",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Rifle Aiming Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
    },
    {
        "name": "ShotgunShoot",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Gunplay.fbx"),
        "is_loop": False,
        "trim_start": 4,
        "trim_end": 17,
        "strip_root_xy": "anchor",
    },
    {
        "name": "SniperIdle",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Rifle Aiming Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
    },
    {
        "name": "SniperShoot",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Gunplay.fbx"),
        "is_loop": False,
        "trim_start": 4,
        "trim_end": 17,
        "strip_root_xy": "anchor",
    },
    {
        "name": "ExplosiveIdle",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Rifle Aiming Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
        "pose_style": "rpg_shoulder",
    },
    {
        "name": "ExplosiveShoot",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Gunplay.fbx"),
        "is_loop": False,
        "trim_start": 4,
        "trim_end": 16,
        "strip_root_xy": "anchor",
        "pose_style": "rpg_shoulder",
    },
    {
        "name": "RifleReload",
        "fbx": os.path.join(WEAPON_MIXAMO_DIR, "Rifle Aiming Idle.fbx"),
        "is_loop": False,
        "trim_start": 1,
        "trim_end": 41,
        "strip_root_xy": "anchor",
        "pose_style": "clean_reload",
    },
]


def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = 30
    bpy.context.scene.render.fps_base = 1.0


def topological_bone_names(arm_obj: bpy.types.Object) -> list[str]:
    ordered: list[str] = []
    visited: set[str] = set()

    def visit(bone: bpy.types.Bone) -> None:
        if bone.name in visited:
            return
        if bone.parent is not None:
            visit(bone.parent)
        visited.add(bone.name)
        ordered.append(bone.name)

    for b in arm_obj.data.bones:
        visit(b)
    return ordered


def normalize_character(arm_obj: bpy.types.Object, mesh_obj: bpy.types.Object) -> None:
    if arm_obj.animation_data:
        arm_obj.animation_data_clear()

    for pb in arm_obj.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.rotation_euler = (0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)
    bpy.context.view_layer.update()

    # Unparent mesh keeping world transform, rotate both +180 deg around Z
    # so character faces +Y in Blender (-> -Z forward in Godot).
    bpy.ops.object.select_all(action="DESELECT")
    mesh_obj.select_set(True)
    bpy.context.view_layer.objects.active = mesh_obj
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")

    arm_obj.rotation_euler.z += math.pi
    mesh_obj.rotation_euler.z += math.pi
    bpy.context.view_layer.update()

    # Apply transforms independently to bake 0.01 scale & rotation into real meters
    for obj in (arm_obj, mesh_obj):
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Re-parent mesh cleanly to armature
    mesh_obj.parent = arm_obj
    mesh_obj.matrix_parent_inverse = arm_obj.matrix_world.inverted()
    bpy.context.view_layer.update()

    # Snap exact ground contact (min_z == 0) and center X/Y via vertex/bone shift if needed
    bb = [mesh_obj.matrix_world @ Vector(c) for c in mesh_obj.bound_box]
    min_z = min(v.z for v in bb)
    cx = (min(v.x for v in bb) + max(v.x for v in bb)) * 0.5
    if abs(min_z) > 1e-4 or abs(cx) > 1e-4:
        offset = Vector((-cx, 0.0, -min_z))
        arm_obj.location += offset
        bpy.context.view_layer.update()
        # Apply location to armature & mesh independently
        bpy.ops.object.select_all(action="DESELECT")
        mesh_obj.select_set(True)
        bpy.context.view_layer.objects.active = mesh_obj
        bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
        for obj in (arm_obj, mesh_obj):
            bpy.ops.object.select_all(action="DESELECT")
            obj.select_set(True)
            bpy.context.view_layer.objects.active = obj
            bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
        mesh_obj.parent = arm_obj
        mesh_obj.matrix_parent_inverse = arm_obj.matrix_world.inverted()
        bpy.context.view_layer.update()


def fix_character_material(mesh_obj: bpy.types.Object) -> None:
    if not os.path.exists(CHAR_TEX):
        raise FileNotFoundError(f"Missing character texture: {CHAR_TEX}")

    img = bpy.data.images.load(CHAR_TEX, check_existing=True)
    img.name = "Mechanic_Albedo"
    img.pack()

    mat = bpy.data.materials.new(name="Mechanic_Mat")
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    nodes.clear()

    out_node = nodes.new(type="ShaderNodeOutputMaterial")
    bsdf = nodes.new(type="ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.78
    bsdf.inputs["Metallic"].default_value = 0.0
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = 0.25

    tex_node = nodes.new(type="ShaderNodeTexImage")
    tex_node.image = img

    links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])
    links.new(bsdf.outputs["BSDF"], out_node.inputs["Surface"])

    mesh_obj.data.materials.clear()
    mesh_obj.data.materials.append(mat)


def retarget_mixamo_clip(
    arm_dst: bpy.types.Object,
    mesh_dst: bpy.types.Object,
    dst_bones_topo: list[str],
    dst_rest_world: dict[str, Matrix],
    dst_rest_local: dict[str, Matrix],
    dst_rest_hips_pos: Vector,
    clip_cfg: dict,
) -> bpy.types.Action:
    clip_name: str = clip_cfg["name"]
    fbx_path: str = clip_cfg["fbx"]
    is_loop: bool = bool(clip_cfg.get("is_loop", False))
    ping_pong: bool = bool(clip_cfg.get("ping_pong", False))
    strip_mode: str = clip_cfg.get("strip_root_xy", "none")
    max_hips_z_delta = clip_cfg.get("max_hips_z_delta", None)

    before_objs = set(bpy.data.objects)
    before_actions = set(bpy.data.actions)

    bpy.ops.import_scene.fbx(filepath=fbx_path)
    new_objs = [o for o in bpy.data.objects if o not in before_objs]
    new_actions = [a for a in bpy.data.actions if a not in before_actions]

    arm_src = next((o for o in new_objs if o.type == "ARMATURE"), None)
    if arm_src is None:
        raise RuntimeError(f"No armature found in Mixamo FBX: {fbx_path}")

    # Remove imported Mixamo skin meshes immediately
    for o in new_objs:
        if o != arm_src:
            bpy.data.objects.remove(o, do_unlink=True)

    # Rotate source armature +180 deg around Z to match +Y forward facing
    arm_src.rotation_euler.z += math.pi
    bpy.context.view_layer.update()

    src_action = arm_src.animation_data.action if arm_src.animation_data else None
    if src_action is None and new_actions:
        src_action = new_actions[0]
    if src_action is None:
        raise RuntimeError(f"No animation action found in {fbx_path}")

    raw_start = int(round(src_action.frame_range[0]))
    raw_end = int(round(src_action.frame_range[1]))
    f_start = max(raw_start, int(clip_cfg.get("trim_start", raw_start)))
    f_end = min(raw_end, int(clip_cfg.get("trim_end", raw_end)))
    frame_indices = list(range(f_start, f_end + 1))

    src_rest_world: dict[str, Matrix] = {}
    for b in arm_src.data.bones:
        src_rest_world[b.name] = (arm_src.matrix_world @ b.matrix_local).to_3x3().normalized()
    src_rest_hips_pos = arm_src.matrix_world @ arm_src.data.bones["mixamorig:Hips"].head_local
    hips_scale = dst_rest_hips_pos.z / max(src_rest_hips_pos.z, 0.001)

    dst_action = bpy.data.actions.new(name=clip_name)
    if not arm_dst.animation_data:
        arm_dst.animation_data_create()
    arm_dst.animation_data.action = dst_action
    if hasattr(dst_action, "slots") and len(dst_action.slots) == 0:
        slot = dst_action.slots.new(id_type="OBJECT", name="Armature")
        arm_dst.animation_data.action_slot = slot

    # Pass 1: sample rotations & raw hips positions across selected frame range
    raw_frames: list[tuple[Vector, Matrix, dict[str, tuple[Vector, any]]]] = []
    for f in frame_indices:
        bpy.context.scene.frame_set(f)
        bpy.context.view_layer.update()

        target_arm_mats: dict[str, Matrix] = {}
        child_pose_data: dict[str, tuple[Vector, any]] = {}
        hips_head_raw = dst_rest_hips_pos.copy()
        hips_r_target = dst_rest_world["mixamorig:Hips"]

        for b_name in dst_bones_topo:
            src_pb = arm_src.pose.bones.get(b_name)
            dst_b = arm_dst.data.bones[b_name]

            if src_pb is not None and b_name in src_rest_world:
                R_src_pose = (arm_src.matrix_world @ src_pb.matrix).to_3x3().normalized()
                delta_world = R_src_pose @ src_rest_world[b_name].inverted()
                R_dst_target = (delta_world @ dst_rest_world[b_name]).normalized()
            else:
                R_dst_target = dst_rest_world[b_name]

            if dst_b.parent is None:
                if src_pb is not None:
                    src_hips_world = arm_src.matrix_world @ src_pb.head
                    delta_hips = (src_hips_world - src_rest_hips_pos) * hips_scale
                    hips_head_raw = dst_rest_hips_pos + delta_hips
                hips_r_target = R_dst_target
                target_arm_mats[b_name] = Matrix.Translation(hips_head_raw) @ R_dst_target.to_4x4()
            else:
                parent_M = target_arm_mats[dst_b.parent.name]
                parent_rest_M = parent_M @ dst_rest_local[b_name]
                bone_head = parent_rest_M.to_translation()
                M_target = Matrix.Translation(bone_head) @ R_dst_target.to_4x4()
                M_basis = parent_rest_M.inverted() @ M_target
                quat = M_basis.to_quaternion().normalized()
                target_arm_mats[b_name] = M_target
                child_pose_data[b_name] = (Vector((0.0, 0.0, 0.0)), quat)

        raw_frames.append((hips_head_raw, hips_r_target, child_pose_data))

    pose_style: str = str(clip_cfg.get("pose_style", ""))
    if pose_style != "":
        from mathutils import Quaternion as MQuat

        def _apply_world_rot_chain(
            pose_dict: dict[str, tuple[Vector, any]],
            start_bone: str,
            rot_delta: Matrix,
        ) -> None:
            # Rebuild world rotations in topological order, rotate start_bone & descendants, recompute local quats
            w_mats: dict[str, Matrix] = {}
            for bn in dst_bones_topo:
                db = arm_dst.data.bones[bn]
                if db.parent is None:
                    w_mats[bn] = Matrix.Translation(dst_rest_hips_pos) @ hips_r_target_cur.to_4x4()
                else:
                    p_m = w_mats[db.parent.name]
                    p_rest = p_m @ dst_rest_local[bn]
                    _, lq = pose_dict[bn]
                    w_mats[bn] = p_rest @ lq.to_matrix().to_4x4()

            # Check ancestry
            def _is_descendant_or_self(bn: str, root_bn: str) -> bool:
                cur = arm_dst.data.bones[bn]
                while cur is not None:
                    if cur.name == root_bn:
                        return True
                    cur = cur.parent
                return False

            for bn in dst_bones_topo:
                if bn == "mixamorig:Hips":
                    continue
                if _is_descendant_or_self(bn, start_bone):
                    w_mats[bn] = Matrix.Translation(w_mats[bn].to_translation()) @ (rot_delta @ w_mats[bn].to_3x3()).to_4x4()

            # Recompute local quats for modified chain (keeping child heads connected)
            new_w: dict[str, Matrix] = {}
            for bn in dst_bones_topo:
                db = arm_dst.data.bones[bn]
                if db.parent is None:
                    new_w[bn] = w_mats[bn]
                else:
                    p_rest = new_w[db.parent.name] @ dst_rest_local[bn]
                    if _is_descendant_or_self(bn, start_bone):
                        r_target = w_mats[bn].to_3x3().normalized()
                        m_target = Matrix.Translation(p_rest.to_translation()) @ r_target.to_4x4()
                        m_basis = p_rest.inverted() @ m_target
                        pose_dict[bn] = (Vector((0.0, 0.0, 0.0)), m_basis.to_quaternion().normalized())
                        new_w[bn] = m_target
                    else:
                        _, lq = pose_dict[bn]
                        new_w[bn] = p_rest @ lq.to_matrix().to_4x4()

        for rf_idx in range(len(raw_frames)):
            h_raw, hips_r_target_cur, c_data = raw_frames[rf_idx]
            if pose_style == "melee_guard":
                r_arm_d = MQuat(Vector((0.0, 0.0, 1.0)), math.radians(12.0)).to_matrix() @ MQuat(Vector((1.0, 0.0, 0.0)), math.radians(34.0)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:RightArm", r_arm_d)
                r_fore_d = MQuat(Vector((1.0, 0.0, 0.0)), math.radians(46.0)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:RightForeArm", r_fore_d)
                r_hand_d = MQuat(Vector((0.0, 1.0, 0.0)), math.radians(-16.0)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:RightHand", r_hand_d)
            elif pose_style == "rpg_shoulder":
                # Lift right shoulder/arm cleanly outward (+X right) and slightly up so RPG tube rests right on top of shoulder
                r_sh_d = MQuat(Vector((0.0, 1.0, 0.0)), math.radians(-5.0)).to_matrix() @ MQuat(Vector((0.0, 0.0, 1.0)), math.radians(-8.0)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:RightShoulder", r_sh_d)
                r_arm_d = MQuat(Vector((0.0, 0.0, 1.0)), math.radians(-14.0)).to_matrix() @ MQuat(Vector((1.0, 0.0, 0.0)), math.radians(10.0)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:RightArm", r_arm_d)
                r_fore_d = MQuat(Vector((1.0, 0.0, 0.0)), math.radians(6.0)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:RightForeArm", r_fore_d)
                head_d = MQuat(Vector((0.0, 1.0, 0.0)), math.radians(-5.0)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:Neck", head_d)
            elif pose_style == "clean_reload":
                p = float(rf_idx) / max(1.0, float(len(raw_frames) - 1))
                # Smooth bell curve 0->1->0 across reload duration
                hold_env = math.sin(math.pi * min(1.0, max(0.0, p)))
                # Subtle natural torso/neck glance down + slight weapon cant clear of chest & head
                sp2_d = MQuat(Vector((0.0, 0.0, 1.0)), math.radians(-6.0 * hold_env)).to_matrix() @ MQuat(Vector((1.0, 0.0, 0.0)), math.radians(5.0 * hold_env)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:Spine2", sp2_d)
                neck_d = MQuat(Vector((1.0, 0.0, 0.0)), math.radians(10.0 * hold_env)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:Neck", neck_d)
                # Keep right arm comfortably lowered/tucked in front of chest (no head clipping)
                r_arm_d = MQuat(Vector((0.0, 0.0, 1.0)), math.radians(10.0 * hold_env)).to_matrix() @ MQuat(Vector((1.0, 0.0, 0.0)), math.radians(-12.0 * hold_env)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:RightArm", r_arm_d)
                # Left arm drops to waist pouch (p~0.24), lifts mag into receiver (p~0.55), returns cleanly (p~1.0)
                if p < 0.25:
                    t_sub = math.sin((p / 0.25) * math.pi * 0.5)
                    l_drop = t_sub
                    l_mag = 0.0
                elif p < 0.58:
                    t_sub = (p - 0.25) / 0.33
                    l_drop = 1.0 - t_sub
                    l_mag = math.sin(t_sub * math.pi * 0.5)
                elif p < 0.82:
                    t_sub = (p - 0.58) / 0.24
                    l_drop = 0.0
                    l_mag = 1.0 - 0.5 * t_sub
                else:
                    t_sub = (p - 0.82) / 0.18
                    l_drop = 0.0
                    l_mag = 0.5 * (1.0 - t_sub)
                l_arm_d = (
                    MQuat(Vector((0.0, 0.0, 1.0)), math.radians(-26.0 * l_drop - 10.0 * l_mag)).to_matrix()
                    @ MQuat(Vector((1.0, 0.0, 0.0)), math.radians(-38.0 * l_drop - 8.0 * l_mag)).to_matrix()
                )
                _apply_world_rot_chain(c_data, "mixamorig:LeftArm", l_arm_d)
                l_fore_d = MQuat(Vector((1.0, 0.0, 0.0)), math.radians(-22.0 * l_drop + 16.0 * l_mag)).to_matrix()
                _apply_world_rot_chain(c_data, "mixamorig:LeftForeArm", l_fore_d)

    # Preserve exact boundary frame on loops when keyed from frame 0 so t=0 and t=length match seamlessly
    if is_loop and not ping_pong and len(raw_frames) > 2:
        q0_h = raw_frames[0][1].to_quaternion()
        qn_h = raw_frames[-1][1].to_quaternion()
        q0_l = raw_frames[0][2]["mixamorig:LeftUpLeg"][1]
        qn_l = raw_frames[-1][2]["mixamorig:LeftUpLeg"][1]
        if (
            q0_h.rotation_difference(qn_h).angle >= 0.04
            or q0_l.rotation_difference(qn_l).angle >= 0.04
        ):
            raw_frames.append(raw_frames[0])

    # Pass 2: normalize horizontal root motion (X/Y) & optional vertical climb clamp
    n_frames = len(raw_frames)
    hips_heads: list[Vector] = [rf[0].copy() for rf in raw_frames]

    if strip_mode == "anchor":
        for h in hips_heads:
            h.x = dst_rest_hips_pos.x
            h.y = dst_rest_hips_pos.y
    elif strip_mode == "center" and n_frames > 0:
        mean_x = sum(h.x for h in hips_heads) / n_frames
        mean_y = sum(h.y for h in hips_heads) / n_frames
        for h in hips_heads:
            h.x = h.x - mean_x + dst_rest_hips_pos.x
            h.y = h.y - mean_y + dst_rest_hips_pos.y
    elif strip_mode == "ramp" and n_frames > 1:
        # Remove monotonic linear stride drift while keeping cyclic hip bounce
        h0_x, h0_y = hips_heads[0].x, hips_heads[0].y
        h1_x, h1_y = hips_heads[-1].x, hips_heads[-1].y
        # Estimate end velocity step for seamless loop wrap
        if n_frames > 2:
            step_x = (h1_x - h0_x) / float(n_frames - 1)
            step_y = (h1_y - h0_y) / float(n_frames - 1)
        else:
            step_x, step_y = 0.0, 0.0
        detrended = []
        for idx, h in enumerate(hips_heads):
            detrended.append((h.x - (h0_x + step_x * idx), h.y - (h0_y + step_y * idx)))
        mean_dx = sum(p[0] for p in detrended) / n_frames
        mean_dy = sum(p[1] for p in detrended) / n_frames
        for idx, h in enumerate(hips_heads):
            h.x = detrended[idx][0] - mean_dx + dst_rest_hips_pos.x
            h.y = detrended[idx][1] - mean_dy + dst_rest_hips_pos.y

    if max_hips_z_delta is not None and n_frames > 0:
        peak_up = max((h.z - dst_rest_hips_pos.z) for h in hips_heads)
        if peak_up > max_hips_z_delta and peak_up > 1e-4:
            z_scale = max_hips_z_delta / peak_up
            for h in hips_heads:
                if h.z > dst_rest_hips_pos.z:
                    h.z = dst_rest_hips_pos.z + (h.z - dst_rest_hips_pos.z) * z_scale

    # Assemble baked frames (with optional ping-pong return for cyclic holds like SlideHold)
    baked_entries = []
    for idx in range(n_frames):
        baked_entries.append((hips_heads[idx], raw_frames[idx][1], raw_frames[idx][2]))
    if ping_pong and n_frames > 2:
        for idx in range(n_frames - 2, 0, -1):
            baked_entries.append((hips_heads[idx], raw_frames[idx][1], raw_frames[idx][2]))

    baked_frames: list[tuple[int, dict[str, tuple[Vector, any]]]] = []
    for out_idx, (h_pos, h_rot, child_data) in enumerate(baked_entries, start=0):
        M_target = Matrix.Translation(h_pos) @ h_rot.to_4x4()
        M_basis = dst_rest_local["mixamorig:Hips"].inverted() @ M_target
        loc = M_basis.to_translation()
        quat = M_basis.to_quaternion().normalized()
        pose_dict = dict(child_data)
        pose_dict["mixamorig:Hips"] = (loc, quat)
        baked_frames.append((out_idx, pose_dict))

    depsgraph = bpy.context.evaluated_depsgraph_get()
    # Apply pose, clamp lowest deformed mesh vertex above ground (z >= 0.005m), and keyframe
    for out_idx, frame_pose_data in baked_frames:
        bpy.context.scene.frame_set(out_idx)
        for b_name in dst_bones_topo:
            dst_pb = arm_dst.pose.bones[b_name]
            dst_pb.rotation_mode = "QUATERNION"
            loc, quat = frame_pose_data[b_name]
            dst_pb.location = loc
            dst_pb.rotation_quaternion = quat
            dst_pb.scale = (1.0, 1.0, 1.0)

        bpy.context.view_layer.update()
        eval_obj = mesh_dst.evaluated_get(depsgraph)
        me_eval = eval_obj.to_mesh()
        mw = eval_obj.matrix_world
        min_v_z = min((mw @ v.co).z for v in me_eval.vertices)
        eval_obj.to_mesh_clear()

        if min_v_z < 0.004:
            lift_z = 0.004 - min_v_z
            h_pos_adj, h_rot_adj, _ = baked_entries[out_idx]
            h_pos_adj.z += lift_z
            M_target_adj = Matrix.Translation(h_pos_adj) @ h_rot_adj.to_4x4()
            M_basis_adj = dst_rest_local["mixamorig:Hips"].inverted() @ M_target_adj
            arm_dst.pose.bones["mixamorig:Hips"].location = M_basis_adj.to_translation()
            bpy.context.view_layer.update()

        for b_name in dst_bones_topo:
            dst_pb = arm_dst.pose.bones[b_name]
            if b_name == "mixamorig:Hips":
                dst_pb.keyframe_insert(data_path="location", frame=out_idx)
            dst_pb.keyframe_insert(data_path="rotation_quaternion", frame=out_idx)

    # Remove source armature & orphaned source action/data
    bpy.data.objects.remove(arm_src, do_unlink=True)
    for a in new_actions:
        if a != dst_action and a.users == 0:
            bpy.data.actions.remove(a)

    # Reset arm_dst pose back to rest before next clip
    for pb in arm_dst.pose.bones:
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)
    arm_dst.animation_data.action = None
    bpy.context.view_layer.update()

    z_vals = [h.z for h, _, _ in baked_entries]
    xy_max = max((math.hypot(h.x, h.y) for h, _, _ in baked_entries), default=0.0)
    print(
        f"  Retargeted '{clip_name}': {len(baked_frames)} frames "
        f"({len(baked_frames)/30.0:.2f}s @ 30fps) | hips_z=[{min(z_vals):.3f}, {max(z_vals):.3f}] | max_xy={xy_max:.3f}m"
    )
    return dst_action


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    reset_scene()

    print("1. Importing Sketchfab Mechanic FBX...")
    bpy.ops.import_scene.fbx(filepath=CHAR_FBX)
    arm_dst = next((o for o in bpy.data.objects if o.type == "ARMATURE"), None)
    mesh_dst = next((o for o in bpy.data.objects if o.type == "MESH"), None)
    if arm_dst is None or mesh_dst is None:
        raise RuntimeError("Mechanic.fbx missing Armature or Mesh")

    arm_dst.name = "MechanicArmature"
    mesh_dst.name = "MechanicMesh"

    print("2. Normalizing Armature & Mesh (1m scale, +Y forward, Z=0 ground)...")
    normalize_character(arm_dst, mesh_dst)

    print("3. Rebinding 1024x512 Mechanic albedo texture...")
    fix_character_material(mesh_dst)

    # Clear unused initial actions
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)

    dst_bones_topo = topological_bone_names(arm_dst)
    dst_rest_world: dict[str, Matrix] = {}
    dst_rest_local: dict[str, Matrix] = {}
    for b_name in dst_bones_topo:
        b = arm_dst.data.bones[b_name]
        dst_rest_world[b_name] = b.matrix_local.to_3x3().normalized()
        if b.parent is None:
            dst_rest_local[b_name] = b.matrix_local.copy()
        else:
            dst_rest_local[b_name] = b.parent.matrix_local.inverted() @ b.matrix_local
    dst_rest_hips_pos = arm_dst.data.bones["mixamorig:Hips"].head_local.copy()

    print(f"4. Retargeting {len(ANIM_CLIPS)} Mixamo movement animations...")
    retargeted_actions: list[tuple[str, bpy.types.Action]] = []
    for clip_cfg in ANIM_CLIPS:
        act = retarget_mixamo_clip(
            arm_dst,
            mesh_dst,
            dst_bones_topo,
            dst_rest_world,
            dst_rest_local,
            dst_rest_hips_pos,
            clip_cfg,
        )
        retargeted_actions.append((clip_cfg["name"], act))

    # Push all 4 actions onto NLA tracks on MechanicArmature
    if not arm_dst.animation_data:
        arm_dst.animation_data_create()
    arm_dst.animation_data.action = None
    for track in list(arm_dst.animation_data.nla_tracks):
        arm_dst.animation_data.nla_tracks.remove(track)

    for clip_name, act in retargeted_actions:
        track = arm_dst.animation_data.nla_tracks.new()
        track.name = clip_name
        strip = track.strips.new(clip_name, 0, act)
        strip.name = clip_name
        track.mute = False

    max_end = max(int(round(act.frame_range[1])) for _, act in retargeted_actions)
    bpy.context.scene.frame_start = 0
    bpy.context.scene.frame_end = max_end

    # Purge unused orphan data
    for block_col in (bpy.data.meshes, bpy.data.materials, bpy.data.images, bpy.data.armatures):
        for blk in list(block_col):
            if blk.users == 0:
                block_col.remove(blk)

    print(f"5. Exporting game-ready GLB -> {OUT_GLB} ...")
    bpy.ops.object.select_all(action="DESELECT")
    arm_dst.select_set(True)
    mesh_dst.select_set(True)
    bpy.context.view_layer.objects.active = arm_dst

    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_nla_strips=True,
        export_frame_range=False,
        export_force_sampling=True,
        export_def_bones=False,
    )
    print(f"SUCCESS: Exported {OUT_GLB} ({os.path.getsize(OUT_GLB)} bytes)")


if __name__ == "__main__":
    main()
