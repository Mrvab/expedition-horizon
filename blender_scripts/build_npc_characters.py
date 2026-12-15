#!/usr/bin/env python3
"""
build_npc_characters.py

Builds 5 game-ready, Mixamo-animated NPC GLBs from verified CC-BY 4.0 Sketchfab
models downloaded under scratch/sketchfab_npcs_raw/:
  - assets/models/npcs/npc_neutral.glb        (.Fuse Civilian 1)
  - assets/models/npcs/npc_neutral_woman.glb  (.Fuse Woman 1)
  - assets/models/npcs/npc_helper.glb         (Security Guard Peacekeeper)
  - assets/models/npcs/npc_looter.glb         (Low Poly Punk Raider)
  - assets/models/npcs/npc_looter_variant.glb (Low Poly Outlaw / Prisoner)

Features:
  - Strips Sketchfab _rootJoint / Icosphere dummy bone shapes
  - Renames all humanoid skeleton bones to canonical mixamorig_* names so
    Godot WeaponPoseModifier & BoneAttachment3D attach Sketchfab weapons cleanly
  - Normalizes A-pose arms to clean T-pose before Mixamo retargeting
  - Decimates overly dense meshes while keeping silhouette & UV skins crisp
  - Sanitizes packed PBR materials (OPAQUE vs CLIP cutout, matte roughness)
  - Retargets 13 Mixamo locomotion, weapon, hit-reaction & death clips
  - Generates assets/models/npcs/ATTRIBUTION.md
"""

import json
import math
import os
import re
import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
RAW_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_npcs_raw")
MIXAMO_LOCO_DIR = os.path.join(WORKSPACE_DIR, "scratch", "mixamo_anims")
MIXAMO_WEAPON_DIR = os.path.join(WORKSPACE_DIR, "scratch", "mixamo_weapon_anims")
MIXAMO_ZOMBIE_DIR = os.path.join(WORKSPACE_DIR, "scratch", "mixamo_zombie_anims")
OUT_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "npcs")

NPC_SPECS = [
    {
        "id": "npc_neutral",
        "slug": "neutral_fuse_civilian1",
        "role": "Neutral Settler (Male)",
        "armature_name": "NeutralArmature",
        "mesh_name": "NeutralMesh",
        "target_height": 1.76,
        "max_tris": 10000,
    },
    {
        "id": "npc_neutral_woman",
        "slug": "neutral_fuse_woman1",
        "role": "Neutral Settler (Female)",
        "armature_name": "NeutralWomanArmature",
        "mesh_name": "NeutralWomanMesh",
        "target_height": 1.70,
        "max_tris": 10000,
    },
    {
        "id": "npc_helper",
        "slug": "helper_security_guard",
        "role": "Helper Peacekeeper",
        "armature_name": "HelperArmature",
        "mesh_name": "HelperMesh",
        "target_height": 1.79,
        "max_tris": 10000,
    },
    {
        "id": "npc_looter",
        "slug": "looter_punk",
        "role": "Looter Raider",
        "armature_name": "LooterArmature",
        "mesh_name": "LooterMesh",
        "target_height": 1.78,
        "max_tris": 10000,
    },
    {
        "id": "npc_looter_variant",
        "slug": "looter_hostage",
        "role": "Looter Scavenger",
        "armature_name": "LooterVarArmature",
        "mesh_name": "LooterVarMesh",
        "target_height": 1.76,
        "max_tris": 6000,
    },
]

ANIM_CLIPS = [
    {
        "name": "Idle",
        "fbx": os.path.join(MIXAMO_LOCO_DIR, "Breathing Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
        "max_xy_radius": 0.14,
    },
    {
        "name": "Walk",
        "fbx": os.path.join(MIXAMO_LOCO_DIR, "Walking.fbx"),
        "is_loop": True,
        "strip_root_xy": "ramp",
        "max_xy_radius": 0.18,
    },
    {
        "name": "Run",
        "fbx": os.path.join(MIXAMO_LOCO_DIR, "Standard Run.fbx"),
        "is_loop": True,
        "strip_root_xy": "ramp",
        "max_xy_radius": 0.20,
    },
    {
        "name": "MeleeIdle",
        "fbx": os.path.join(MIXAMO_WEAPON_DIR, "Standing Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
        "max_xy_radius": 0.14,
    },
    {
        "name": "MeleeAttackH",
        "fbx": os.path.join(MIXAMO_WEAPON_DIR, "Standing Melee Attack Horizontal.fbx"),
        "is_loop": False,
        "trim_start": 14,
        "trim_end": 58,
        "strip_root_xy": "anchor",
        "max_xy_radius": 0.22,
    },
    {
        "name": "MeleeAttackD",
        "fbx": os.path.join(MIXAMO_WEAPON_DIR, "Standing Melee Attack Downward.fbx"),
        "is_loop": False,
        "trim_start": 12,
        "trim_end": 54,
        "strip_root_xy": "anchor",
        "max_xy_radius": 0.22,
    },
    {
        "name": "PistolIdle",
        "fbx": os.path.join(MIXAMO_WEAPON_DIR, "Pistol Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
        "max_xy_radius": 0.14,
    },
    {
        "name": "PistolShoot",
        "fbx": os.path.join(MIXAMO_WEAPON_DIR, "Shooting.fbx"),
        "is_loop": False,
        "trim_start": 5,
        "trim_end": 28,
        "strip_root_xy": "anchor",
        "max_xy_radius": 0.18,
    },
    {
        "name": "RifleIdle",
        "fbx": os.path.join(MIXAMO_WEAPON_DIR, "Rifle Aiming Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
        "max_xy_radius": 0.14,
    },
    {
        "name": "RifleShootRapid",
        "fbx": os.path.join(MIXAMO_WEAPON_DIR, "Firing Rifle.fbx"),
        "is_loop": False,
        "strip_root_xy": "anchor",
        "max_xy_radius": 0.18,
    },
    {
        "name": "RifleReload",
        "fbx": os.path.join(MIXAMO_WEAPON_DIR, "Rifle Aiming Idle.fbx"),
        "is_loop": False,
        "trim_start": 1,
        "trim_end": 41,
        "strip_root_xy": "anchor",
        "max_xy_radius": 0.14,
    },
    {
        "name": "HitReact",
        "fbx": os.path.join(MIXAMO_ZOMBIE_DIR, "Zombie Reaction Hit.fbx"),
        "is_loop": False,
        "strip_root_xy": "center",
        "max_xy_radius": 0.22,
    },
    {
        "name": "Death",
        "fbx": os.path.join(MIXAMO_ZOMBIE_DIR, "Zombie Death.fbx"),
        "is_loop": False,
        "strip_root_xy": "anchor",
        "max_xy_radius": 0.25,
    },
]

# Canonical Mixamo bone casing map for Godot WeaponPoseModifier compatibility
MIXAMO_CASING = {
    "hips": "Hips",
    "spine": "Spine",
    "spine1": "Spine1",
    "spine2": "Spine2",
    "neck": "Neck",
    "head": "Head",
    "headtop_end": "HeadTop_End",
    "leftshoulder": "LeftShoulder",
    "leftarm": "LeftArm",
    "leftforearm": "LeftForeArm",
    "lefthand": "LeftHand",
    "rightshoulder": "RightShoulder",
    "rightarm": "RightArm",
    "rightforearm": "RightForeArm",
    "righthand": "RightHand",
    "leftupleg": "LeftUpLeg",
    "leftleg": "LeftLeg",
    "leftfoot": "LeftFoot",
    "lefttoebase": "LeftToeBase",
    "lefttoe_end": "LeftToe_End",
    "rightupleg": "RightUpLeg",
    "rightleg": "RightLeg",
    "rightfoot": "RightFoot",
    "righttoebase": "RightToeBase",
    "righttoe_end": "RightToe_End",
}
for side in ("Left", "Right"):
    for finger in ("Thumb", "Index", "Middle", "Ring", "Pinky"):
        for idx in ("1", "2", "3", "4"):
            k = f"{side.lower()}hand{finger.lower()}{idx}"
            MIXAMO_CASING[k] = f"{side}Hand{finger}{idx}"


def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = 30
    bpy.context.scene.render.fps_base = 1.0


def strip_sketchfab_bone_name(name: str) -> str:
    s = name
    if ":" in s:
        s = s.split(":", 1)[1]
    if s.lower().startswith("mixamorig_"):
        s = s[len("mixamorig_"):]
    elif s.lower().startswith("mixamorig"):
        s = s[len("mixamorig"):]
    s = re.sub(r"_\d+$", "", s)
    return s.strip(" _.")


def canon_bone_key(name: str) -> str:
    return strip_sketchfab_bone_name(name).lower()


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


def image_has_cutout_alpha(img: bpy.types.Image) -> bool:
    if not img or img.size[0] == 0 or img.size[1] == 0:
        return False
    arr = np.array(img.pixels[:], dtype=np.float32).reshape((-1, 4))
    trans_ratio = float((arr[:, 3] < 0.90).mean())
    return trans_ratio > 0.02


def sanitize_packed_materials(mesh_obj: bpy.types.Object) -> None:
    seen_imgs: set[str] = set()
    for mat in mesh_obj.data.materials:
        if not mat or not mat.use_nodes:
            continue
        nt = mat.node_tree
        bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
        if not bsdf:
            continue

        is_hair_or_fur = any(
            k in mat.name.lower() for k in ("hair", "beard", "moustache", "lash", "brow", "fur")
        )
        is_glass = "glass" in mat.name.lower()

        if "Metallic" in bsdf.inputs and not bsdf.inputs["Metallic"].is_linked:
            bsdf.inputs["Metallic"].default_value = min(0.15, bsdf.inputs["Metallic"].default_value)
        if "Roughness" in bsdf.inputs and not bsdf.inputs["Roughness"].is_linked:
            bsdf.inputs["Roughness"].default_value = (
                0.20 if is_glass else max(0.72, bsdf.inputs["Roughness"].default_value)
            )
        if "Specular IOR Level" in bsdf.inputs:
            bsdf.inputs["Specular IOR Level"].default_value = 0.25

        for node in nt.nodes:
            if node.type == "TEX_IMAGE" and node.image:
                img = node.image
                if img.name not in seen_imgs:
                    seen_imgs.add(img.name)
                    if max(img.size[0], img.size[1]) > 1024:
                        w, h = img.size[0], img.size[1]
                        sc = 1024.0 / float(max(w, h))
                        img.scale(max(64, int(round(w * sc))), max(64, int(round(h * sc))))
                    img.pack()

        uses_cutout = False
        if is_hair_or_fur and bsdf.inputs["Base Color"].is_linked:
            src_node = bsdf.inputs["Base Color"].links[0].from_node
            if src_node.type == "TEX_IMAGE" and src_node.image:
                if image_has_cutout_alpha(src_node.image):
                    uses_cutout = True
                    if not bsdf.inputs["Alpha"].is_linked:
                        nt.links.new(src_node.outputs["Alpha"], bsdf.inputs["Alpha"])

        if uses_cutout:
            mat.blend_method = "CLIP"
            if hasattr(mat, "alpha_threshold"):
                mat.alpha_threshold = 0.40
            mat.use_backface_culling = False
        else:
            if "Alpha" in bsdf.inputs and bsdf.inputs["Alpha"].is_linked:
                for lk in list(bsdf.inputs["Alpha"].links):
                    nt.links.remove(lk)
            if "Alpha" in bsdf.inputs:
                bsdf.inputs["Alpha"].default_value = 1.0
            mat.blend_method = "OPAQUE"
            mat.use_backface_culling = True


def clean_and_canonicalize_armature(
    arm_obj: bpy.types.Object, mesh_objs: list[bpy.types.Object]
) -> None:
    # Remove Sketchfab _rootJoint dummy bone and rename bones to mixamorig_<Name>
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    ebones = arm_obj.data.edit_bones
    rj = ebones.get("_rootJoint")
    if rj is not None:
        for eb in ebones:
            if eb.parent == rj:
                eb.parent = None
        ebones.remove(rj)
    bpy.ops.object.mode_set(mode="OBJECT")

    rename_map: dict[str, str] = {}
    used_names: set[str] = set()
    for b in arm_obj.data.bones:
        key = canon_bone_key(b.name)
        nice = MIXAMO_CASING.get(key)
        if nice:
            cand = f"mixamorig_{nice}"
        else:
            stripped = strip_sketchfab_bone_name(b.name)
            cand = f"mixamorig_{stripped}" if stripped else b.name
        if cand in used_names:
            idx = 1
            while f"{cand}_{idx}" in used_names:
                idx += 1
            cand = f"{cand}_{idx}"
        used_names.add(cand)
        rename_map[b.name] = cand

    for old_n, new_n in rename_map.items():
        if old_n != new_n:
            b = arm_obj.data.bones.get(old_n)
            if b:
                b.name = new_n
            for m in mesh_objs:
                vg = m.vertex_groups.get(old_n)
                if vg:
                    vg.name = new_n


def normalize_a_pose_to_t_pose(
    arm_obj: bpy.types.Object, mesh_objs: list[bpy.types.Object]
) -> None:
    """If a character was authored in an A-pose (arms angled downward), rotate its
    arms cleanly to horizontal T-pose and bake the rest pose + vertex deformation
    so Mixamo weapon & locomotion retargeting matches T-pose clips identically."""
    bpy.context.view_layer.update()
    l_arm = arm_obj.data.bones.get("mixamorig_LeftArm")
    l_fore = arm_obj.data.bones.get("mixamorig_LeftForeArm")
    r_arm = arm_obj.data.bones.get("mixamorig_RightArm")
    r_fore = arm_obj.data.bones.get("mixamorig_RightForeArm")
    if not (l_arm and l_fore and r_arm and r_fore):
        return

    l_vec = (arm_obj.matrix_world @ l_fore.head_local) - (arm_obj.matrix_world @ l_arm.head_local)
    if l_vec.length < 1e-4:
        return
    # After +180 Z rotation, character faces +Y and LeftArm points along -X (or +X before rotation).
    # Measure vertical droop angle from horizontal XY plane.
    horiz_len = math.hypot(l_vec.x, l_vec.y)
    droop_angle = math.atan2(-l_vec.z, max(horiz_len, 1e-5))
    if abs(droop_angle) < math.radians(15.0):
        return

    print(f"    Normalizing A-pose arms (droop={math.degrees(droop_angle):.1f} deg) to T-pose...")

    def swing_arm_to_horizontal(arm_name: str, fore_name: str) -> None:
        b_arm = arm_obj.data.bones.get(arm_name)
        b_fore = arm_obj.data.bones.get(fore_name)
        pb_arm = arm_obj.pose.bones.get(arm_name)
        if not (b_arm and b_fore and pb_arm):
            return
        p0 = (arm_obj.matrix_world @ b_arm.head_local)
        p1 = (arm_obj.matrix_world @ b_fore.head_local)
        cur_dir = (p1 - p0).normalized()
        tgt_dir = Vector((cur_dir.x, cur_dir.y, 0.0)).normalized()
        if tgt_dir.length < 1e-4:
            return
        q_world = cur_dir.rotation_difference(tgt_dir)
        arm_R = arm_obj.matrix_world.to_3x3().normalized()
        q_arm = (arm_R.inverted() @ q_world.to_matrix() @ arm_R).to_quaternion().normalized()
        bone_rest_R = pb_arm.bone.matrix_local.to_3x3().normalized()
        q_local = (bone_rest_R.inverted() @ q_arm.to_matrix() @ bone_rest_R).to_quaternion().normalized()
        pb_arm.rotation_mode = "QUATERNION"
        pb_arm.rotation_quaternion = q_local

    swing_arm_to_horizontal("mixamorig_LeftArm", "mixamorig_LeftForeArm")
    swing_arm_to_horizontal("mixamorig_RightArm", "mixamorig_RightForeArm")
    bpy.context.view_layer.update()

    # Bake posed vertex positions into meshes, then apply pose as rest pose
    for m in mesh_objs:
        bpy.ops.object.select_all(action="DESELECT")
        m.select_set(True)
        bpy.context.view_layer.objects.active = m
        for mod in list(m.modifiers):
            if mod.type == "ARMATURE":
                bpy.ops.object.modifier_apply(modifier=mod.name)

    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")
    bpy.ops.pose.armature_apply(selected=False)
    bpy.ops.object.mode_set(mode="OBJECT")

    for m in mesh_objs:
        mod = m.modifiers.new(name="Armature", type="ARMATURE")
        mod.object = arm_obj
        mod.use_vertex_groups = True


def normalize_npc(
    arm_obj: bpy.types.Object,
    mesh_objs: list[bpy.types.Object],
    target_height: float,
    mesh_name: str,
    max_tris: int,
) -> bpy.types.Object:
    if arm_obj.animation_data:
        arm_obj.animation_data_clear()

    for pb in arm_obj.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.rotation_euler = (0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)
    bpy.context.view_layer.update()

    for m in mesh_objs:
        bpy.ops.object.select_all(action="DESELECT")
        m.select_set(True)
        bpy.context.view_layer.objects.active = m
        bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")

    # Rotate +180 deg around World Z so character faces +Y in Blender (-> -Z forward in Godot)
    rot_z = Matrix.Rotation(math.pi, 4, "Z")
    arm_obj.matrix_world = rot_z @ arm_obj.matrix_world
    for m in mesh_objs:
        m.matrix_world = rot_z @ m.matrix_world
    bpy.context.view_layer.update()

    # Scale uniformly to target height in meters
    all_pts = [m.matrix_world @ Vector(c) for m in mesh_objs for c in m.bound_box]
    cur_min_z = min(v.z for v in all_pts)
    cur_max_z = max(v.z for v in all_pts)
    cur_h = max(cur_max_z - cur_min_z, 1e-4)
    h_scale = target_height / cur_h
    scale_mat = Matrix.Scale(h_scale, 4)
    arm_obj.matrix_world = scale_mat @ arm_obj.matrix_world
    for m in mesh_objs:
        m.matrix_world = scale_mat @ m.matrix_world
    bpy.context.view_layer.update()

    for obj in [arm_obj] + mesh_objs:
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    clean_and_canonicalize_armature(arm_obj, mesh_objs)
    normalize_a_pose_to_t_pose(arm_obj, mesh_objs)

    # Join multi-part meshes cleanly into one skinned multi-material mesh
    if len(mesh_objs) > 1:
        for m in mesh_objs:
            if m.data.uv_layers:
                m.data.uv_layers[0].name = "UVMap"
                m.data.uv_layers.active = m.data.uv_layers[0]
        bpy.ops.object.select_all(action="DESELECT")
        for m in mesh_objs:
            m.select_set(True)
        bpy.context.view_layer.objects.active = mesh_objs[0]
        bpy.ops.object.join()
        mesh_obj = bpy.context.view_layer.objects.active
    else:
        mesh_obj = mesh_objs[0]

    mesh_obj.name = mesh_name
    if len(mesh_obj.data.uv_layers) > 1:
        uv0 = mesh_obj.data.uv_layers.get("UVMap") or mesh_obj.data.uv_layers[0]
        mesh_obj.data.uv_layers.active = uv0

    # Remove old Armature modifiers before decimation so modifier stack stays clean
    for mod in list(mesh_obj.modifiers):
        if mod.type == "ARMATURE":
            mesh_obj.modifiers.remove(mod)

    # Gentle decimation only if poly count exceeds budget
    poly_count = len(mesh_obj.data.polygons)
    if max_tris and poly_count > max_tris:
        ratio = max(0.30, float(max_tris) / float(poly_count))
        dec = mesh_obj.modifiers.new(name="DecimateNPC", type="DECIMATE")
        dec.decimate_type = "COLLAPSE"
        dec.ratio = ratio
        dec.use_collapse_triangulate = True
        bpy.ops.object.select_all(action="DESELECT")
        mesh_obj.select_set(True)
        bpy.context.view_layer.objects.active = mesh_obj
        bpy.ops.object.modifier_apply(modifier=dec.name)

    arm_mod = mesh_obj.modifiers.new(name="Armature", type="ARMATURE")
    arm_mod.object = arm_obj
    arm_mod.use_vertex_groups = True

    mesh_obj.parent = arm_obj
    mesh_obj.matrix_parent_inverse = arm_obj.matrix_world.inverted()
    bpy.context.view_layer.update()

    # Center X/Y and snap ground contact (min_z == 0.0)
    bb = [mesh_obj.matrix_world @ Vector(c) for c in mesh_obj.bound_box]
    min_z = min(v.z for v in bb)
    cx = (min(v.x for v in bb) + max(v.x for v in bb)) * 0.5
    cy = (min(v.y for v in bb) + max(v.y for v in bb)) * 0.5
    if abs(min_z) > 1e-4 or abs(cx) > 1e-4 or abs(cy) > 1e-4:
        offset = Vector((-cx, -cy, -min_z))
        bpy.ops.object.select_all(action="DESELECT")
        mesh_obj.select_set(True)
        bpy.context.view_layer.objects.active = mesh_obj
        bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
        arm_obj.location += offset
        mesh_obj.location += offset
        bpy.context.view_layer.update()
        for obj in (arm_obj, mesh_obj):
            bpy.ops.object.select_all(action="DESELECT")
            obj.select_set(True)
            bpy.context.view_layer.objects.active = obj
            bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
        mesh_obj.parent = arm_obj
        mesh_obj.matrix_parent_inverse = arm_obj.matrix_world.inverted()
        bpy.context.view_layer.update()

    sanitize_packed_materials(mesh_obj)
    return mesh_obj


def retarget_mixamo_clip(
    arm_dst: bpy.types.Object,
    mesh_dst: bpy.types.Object,
    dst_bones_topo: list[str],
    dst_rest_world: dict[str, Matrix],
    dst_rest_local: dict[str, Matrix],
    dst_hips_name: str,
    dst_rest_hips_pos: Vector,
    clip_cfg: dict,
) -> bpy.types.Action:
    clip_name: str = clip_cfg["name"]
    fbx_path: str = clip_cfg["fbx"]
    is_loop: bool = bool(clip_cfg.get("is_loop", False))
    strip_mode: str = clip_cfg.get("strip_root_xy", "center")
    max_xy_radius = clip_cfg.get("max_xy_radius", None)

    if not os.path.exists(fbx_path):
        raise FileNotFoundError(f"Missing Mixamo animation FBX: {fbx_path}")

    before_objs = set(bpy.data.objects)
    before_actions = set(bpy.data.actions)

    bpy.ops.import_scene.fbx(filepath=fbx_path)
    new_objs = [o for o in bpy.data.objects if o not in before_objs]
    new_actions = [a for a in bpy.data.actions if a not in before_actions]

    arm_src = next((o for o in new_objs if o.type == "ARMATURE"), None)
    if arm_src is None:
        raise RuntimeError(f"No armature found in Mixamo FBX: {fbx_path}")

    for o in new_objs:
        if o != arm_src:
            bpy.data.objects.remove(o, do_unlink=True)

    arm_src.matrix_world = Matrix.Rotation(math.pi, 4, "Z") @ arm_src.matrix_world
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

    src_by_canon: dict[str, str] = {canon_bone_key(b.name): b.name for b in arm_src.data.bones}
    src_rest_world: dict[str, Matrix] = {}
    for b in arm_src.data.bones:
        src_rest_world[b.name] = (arm_src.matrix_world @ b.matrix_local).to_3x3().normalized()

    src_hips_name = src_by_canon["hips"]
    src_rest_hips_pos = arm_src.matrix_world @ arm_src.data.bones[src_hips_name].head_local
    hips_scale = dst_rest_hips_pos.z / max(src_rest_hips_pos.z, 0.001)

    dst_action = bpy.data.actions.new(name=clip_name)
    if not arm_dst.animation_data:
        arm_dst.animation_data_create()
    arm_dst.animation_data.action = dst_action
    if hasattr(dst_action, "slots") and len(dst_action.slots) == 0:
        slot = dst_action.slots.new(id_type="OBJECT", name="Armature")
        arm_dst.animation_data.action_slot = slot

    dst_left_upleg = next(
        (b for b in dst_bones_topo if canon_bone_key(b) == "leftupleg"),
        dst_bones_topo[0],
    )

    raw_frames: list[tuple[Vector, Matrix, dict[str, tuple[Vector, any]]]] = []
    for f in frame_indices:
        bpy.context.scene.frame_set(f)
        bpy.context.view_layer.update()

        target_arm_mats: dict[str, Matrix] = {}
        child_pose_data: dict[str, tuple[Vector, any]] = {}
        hips_head_raw = dst_rest_hips_pos.copy()
        hips_r_target = dst_rest_world[dst_hips_name]

        for b_name in dst_bones_topo:
            dst_b = arm_dst.data.bones[b_name]
            src_name = src_by_canon.get(canon_bone_key(b_name))
            src_pb = arm_src.pose.bones.get(src_name) if src_name else None

            if src_pb is not None and src_name in src_rest_world:
                R_src_pose = (arm_src.matrix_world @ src_pb.matrix).to_3x3().normalized()
                delta_world = R_src_pose @ src_rest_world[src_name].inverted()
                R_dst_target = (delta_world @ dst_rest_world[b_name]).normalized()
            else:
                if dst_b.parent is not None:
                    parent_R = target_arm_mats[dst_b.parent.name].to_3x3().normalized()
                    local_R = dst_rest_local[b_name].to_3x3().normalized()
                    R_dst_target = (parent_R @ local_R).normalized()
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

    if is_loop and len(raw_frames) > 2:
        q0_h = raw_frames[0][1].to_quaternion()
        qn_h = raw_frames[-1][1].to_quaternion()
        q0_l = raw_frames[0][2][dst_left_upleg][1]
        qn_l = raw_frames[-1][2][dst_left_upleg][1]
        if (
            q0_h.rotation_difference(qn_h).angle < 0.05
            and q0_l.rotation_difference(qn_l).angle < 0.05
        ):
            raw_frames.pop()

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
        h0_x, h0_y = hips_heads[0].x, hips_heads[0].y
        h1_x, h1_y = hips_heads[-1].x, hips_heads[-1].y
        step_x = (h1_x - h0_x) / float(n_frames - 1) if n_frames > 2 else 0.0
        step_y = (h1_y - h0_y) / float(n_frames - 1) if n_frames > 2 else 0.0
        detrended = [
            (h.x - (h0_x + step_x * idx), h.y - (h0_y + step_y * idx))
            for idx, h in enumerate(hips_heads)
        ]
        mean_dx = sum(p[0] for p in detrended) / n_frames
        mean_dy = sum(p[1] for p in detrended) / n_frames
        for idx, h in enumerate(hips_heads):
            h.x = detrended[idx][0] - mean_dx + dst_rest_hips_pos.x
            h.y = detrended[idx][1] - mean_dy + dst_rest_hips_pos.y

    if max_xy_radius is not None:
        for h in hips_heads:
            dx = h.x - dst_rest_hips_pos.x
            dy = h.y - dst_rest_hips_pos.y
            rad = math.hypot(dx, dy)
            if rad > max_xy_radius and rad > 1e-5:
                s = max_xy_radius / rad
                h.x = dst_rest_hips_pos.x + dx * s
                h.y = dst_rest_hips_pos.y + dy * s

    baked_entries = [(hips_heads[i], raw_frames[i][1], raw_frames[i][2]) for i in range(n_frames)]
    baked_frames: list[tuple[int, dict[str, tuple[Vector, any]]]] = []
    for out_idx, (h_pos, h_rot, child_data) in enumerate(baked_entries, start=1):
        M_target = Matrix.Translation(h_pos) @ h_rot.to_4x4()
        M_basis = dst_rest_local[dst_hips_name].inverted() @ M_target
        loc = M_basis.to_translation()
        quat = M_basis.to_quaternion().normalized()
        pose_dict = dict(child_data)
        pose_dict[dst_hips_name] = (loc, quat)
        baked_frames.append((out_idx, pose_dict))

    depsgraph = bpy.context.evaluated_depsgraph_get()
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
            h_pos_adj, h_rot_adj, _ = baked_entries[out_idx - 1]
            h_pos_adj.z += lift_z
            M_target_adj = Matrix.Translation(h_pos_adj) @ h_rot_adj.to_4x4()
            M_basis_adj = dst_rest_local[dst_hips_name].inverted() @ M_target_adj
            arm_dst.pose.bones[dst_hips_name].location = M_basis_adj.to_translation()
            bpy.context.view_layer.update()

        for b_name in dst_bones_topo:
            dst_pb = arm_dst.pose.bones[b_name]
            if b_name == dst_hips_name:
                dst_pb.keyframe_insert(data_path="location", frame=out_idx)
            dst_pb.keyframe_insert(data_path="rotation_quaternion", frame=out_idx)

    bpy.data.objects.remove(arm_src, do_unlink=True)
    for a in new_actions:
        if a != dst_action and a.users == 0:
            bpy.data.actions.remove(a)

    for pb in arm_dst.pose.bones:
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)
    arm_dst.animation_data.action = None
    bpy.context.view_layer.update()

    z_vals = [h.z for h, _, _ in baked_entries]
    xy_max = max((math.hypot(h.x, h.y) for h, _, _ in baked_entries), default=0.0)
    print(
        f"    Retargeted '{clip_name}': {len(baked_frames)} frames "
        f"| hips_z=[{min(z_vals):.3f}, {max(z_vals):.3f}] | max_xy={xy_max:.3f}m"
    )
    return dst_action


def build_one_npc(spec: dict) -> dict:
    npc_id = spec["id"]
    slug = spec["slug"]
    src_path = os.path.join(RAW_DIR, slug, "extracted", f"{slug}.glb")
    meta_path = os.path.join(RAW_DIR, slug, "metadata.json")
    out_glb = os.path.join(OUT_DIR, f"{npc_id}.glb")
    print(f"\n=== Building {npc_id} from {slug} ===")

    reset_scene()
    bpy.ops.import_scene.gltf(filepath=src_path)

    arm_dst = next((o for o in bpy.data.objects if o.type == "ARMATURE"), None)
    # Exclude Sketchfab bone-shape Icosphere helper meshes
    mesh_objs = [
        o for o in bpy.data.objects
        if o.type == "MESH"
        and len(o.data.vertices) > 0
        and not o.name.lower().startswith("icosphere")
        and (len(o.vertex_groups) > 0 or any(m.type == "ARMATURE" for m in o.modifiers))
    ]
    if arm_dst is None or not mesh_objs:
        raise RuntimeError(f"Missing armature or skinned meshes in {src_path}")

    for o in list(bpy.data.objects):
        if o != arm_dst and o not in mesh_objs:
            bpy.data.objects.remove(o, do_unlink=True)

    arm_dst.name = spec["armature_name"]
    mesh_dst = normalize_npc(
        arm_dst, mesh_objs, spec["target_height"], spec["mesh_name"], spec["max_tris"]
    )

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

    dst_hips_name = next((b for b in dst_bones_topo if canon_bone_key(b) == "hips"), dst_bones_topo[0])
    dst_rest_hips_pos = arm_dst.data.bones[dst_hips_name].head_local.copy()

    retargeted_actions: list[tuple[str, bpy.types.Action]] = []
    for clip_cfg in ANIM_CLIPS:
        act = retarget_mixamo_clip(
            arm_dst,
            mesh_dst,
            dst_bones_topo,
            dst_rest_world,
            dst_rest_local,
            dst_hips_name,
            dst_rest_hips_pos,
            clip_cfg,
        )
        retargeted_actions.append((clip_cfg["name"], act))

    if not arm_dst.animation_data:
        arm_dst.animation_data_create()
    arm_dst.animation_data.action = None
    for track in list(arm_dst.animation_data.nla_tracks):
        arm_dst.animation_data.nla_tracks.remove(track)

    for clip_name, act in retargeted_actions:
        track = arm_dst.animation_data.nla_tracks.new()
        track.name = clip_name
        strip = track.strips.new(clip_name, 1, act)
        strip.name = clip_name
        track.mute = False

    max_end = max(int(round(act.frame_range[1])) for _, act in retargeted_actions)
    bpy.context.scene.frame_start = 1
    bpy.context.scene.frame_end = max_end

    for block_col in (bpy.data.meshes, bpy.data.materials, bpy.data.images, bpy.data.armatures):
        for blk in list(block_col):
            if blk.users == 0:
                block_col.remove(blk)

    bpy.ops.object.select_all(action="DESELECT")
    arm_dst.select_set(True)
    mesh_dst.select_set(True)
    bpy.context.view_layer.objects.active = arm_dst

    bpy.ops.export_scene.gltf(
        filepath=out_glb,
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
    sz = os.path.getsize(out_glb)
    verts = len(mesh_dst.data.vertices)
    tris = len(mesh_dst.data.polygons)
    print(f"  SUCCESS: Exported {out_glb} ({sz // 1024} KB, {verts} verts, {tris} tris, {len(dst_bones_topo)} bones)")

    meta = {}
    if os.path.exists(meta_path):
        with open(meta_path, "r", encoding="utf-8") as mf:
            meta = json.load(mf)
    return {
        "id": npc_id,
        "role": spec["role"],
        "verts": verts,
        "tris": tris,
        "height": spec["target_height"],
        "bones": len(dst_bones_topo),
        "meta": meta,
    }


def write_attribution(records: list[dict]) -> None:
    attr_path = os.path.join(OUT_DIR, "ATTRIBUTION.md")
    lines = [
        "# NPC Character Assets Attribution\n\n",
        "All NPC character models in `assets/models/npcs/` were sourced from Sketchfab under Creative Commons Attribution 4.0 (CC-BY 4.0) licenses, retargeted with Mixamo locomotion and weapon animations in Blender 5.2.1 LTS via `blender_scripts/build_npc_characters.py`:\n\n",
    ]
    for rec in records:
        m = rec["meta"]
        name = m.get("name", rec["id"])
        url = m.get("viewer_url", "")
        author = m.get("author", "Unknown")
        lic = m.get("license_label", "CC Attribution")
        lines.append(
            f"- **{rec['role']} (`{rec['id']}.glb`)**: [{name}]({url}) by {author} — {lic} ({rec['verts']} verts, {rec['bones']} bones, {rec['height']:.2f}m)\n"
        )
    lines.append(
        "\n- **Animations:** Retargeted from Adobe Mixamo (`Breathing Idle`, `Walking`, `Standard Run`, `Standing Idle`, `Standing Melee Attack Horizontal`, `Standing Melee Attack Downward`, `Pistol Idle`, `Shooting`, `Rifle Aiming Idle`, `Firing Rifle`, `Reaction Hit`, `Death`) in Blender 5.2.1 LTS.\n"
    )
    with open(attr_path, "w", encoding="utf-8") as f:
        f.writelines(lines)
    print(f"Wrote {attr_path}")


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    records = []
    for spec in NPC_SPECS:
        records.append(build_one_npc(spec))
    write_attribution(records)
    print("\nAll 5 NPC GLBs built successfully!")


if __name__ == "__main__":
    main()
