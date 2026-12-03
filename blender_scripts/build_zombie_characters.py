#!/usr/bin/env python3
"""
build_zombie_characters.py

Combines 3 Sketchfab CC-BY zombie character models:
  1. zombie_walker -> .fuse female zombie 1 (Leonardo Carvalho, CC-BY 4.0)
  2. zombie_runner -> Cyber Zombie (owowowsam, CC-BY 4.0)
  3. zombie_brute  -> Zombie Hazmat (LxNazarov, CC-BY 4.0)

with Mixamo zombie walking, running, idle, attacking, hit-reaction, and death
animations stored under scratch/mixamo_zombie_anims/ in Blender 5.2.1 LTS,
normalizes scale/orientation/grounding for Godot 4.7 Forward+, rebuilds clean
packed PBR materials, retargets all Mixamo clips across differing bone counts,
and exports 3 self-contained game-ready GLBs:
  - assets/models/zombies/zombie_walker.glb
  - assets/models/zombies/zombie_runner.glb
  - assets/models/zombies/zombie_brute.glb
"""

import math
import os
import bpy
import numpy as np
from mathutils import Matrix, Vector

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
RAW_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_zombies_raw")
MIXAMO_DIR = os.path.join(WORKSPACE_DIR, "scratch", "mixamo_zombie_anims")
OUT_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "zombies")

ZOMBIE_SPECS = [
    {
        "id": "zombie_walker",
        "armature_name": "WalkerArmature",
        "mesh_name": "WalkerMesh",
        "source": os.path.join(
            RAW_DIR, "fuse_female_zombie", "source", "extracted", "zombie-1-Walking.fbx"
        ),
        "target_height": 1.74,
        "material_mode": "fuse_pbr",
        "tex_dir": os.path.join(RAW_DIR, "fuse_female_zombie", "source", "extracted"),
    },
    {
        "id": "zombie_runner",
        "armature_name": "RunnerArmature",
        "mesh_name": "RunnerMesh",
        "source": os.path.join(
            RAW_DIR, "cyber_zombie", "source", "source", "CyberZombie-Rigged.fbx"
        ),
        "target_height": 1.73,
        "material_mode": "cyber_pbr",
        "tex_dir": os.path.join(RAW_DIR, "cyber_zombie", "source", "textures"),
    },
    {
        "id": "zombie_brute",
        "armature_name": "BruteArmature",
        "mesh_name": "BruteMesh",
        "source": os.path.join(
            RAW_DIR, "zombie_hazmat", "source", "source", "ZombieCompleteAnimations.fbx"
        ),
        "target_height": 1.92,
        "material_mode": "hazmat_pbr",
        "tex_dir": os.path.join(RAW_DIR, "zombie_hazmat", "source", "textures"),
    },
]

ANIM_CLIPS = [
    {
        "name": "Idle",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Idle.fbx"),
        "is_loop": True,
        "strip_root_xy": "center",
        "max_xy_radius": 0.16,
    },
    {
        "name": "Walk",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Walk.fbx"),
        "is_loop": True,
        "strip_root_xy": "ramp",
        "max_xy_radius": 0.20,
    },
    {
        "name": "CreepWalk",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Creep Walk.fbx"),
        "is_loop": True,
        "strip_root_xy": "ramp",
        "max_xy_radius": 0.20,
    },
    {
        "name": "Run",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Run.fbx"),
        "is_loop": True,
        "strip_root_xy": "ramp",
        "max_xy_radius": 0.22,
    },
    {
        "name": "AttackSwipe",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Attack Swipe.fbx"),
        "is_loop": False,
        "strip_root_xy": "center",
        "max_xy_radius": 0.24,
    },
    {
        "name": "AttackOverhead",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Attack Overhead.fbx"),
        "is_loop": False,
        "strip_root_xy": "center",
        "max_xy_radius": 0.24,
    },
    {
        "name": "AttackPunch",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Punching.fbx"),
        "is_loop": False,
        "strip_root_xy": "center",
        "max_xy_radius": 0.24,
    },
    {
        "name": "AttackBite",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Neck Bite.fbx"),
        "is_loop": False,
        "strip_root_xy": "center",
        "max_xy_radius": 0.22,
    },
    {
        "name": "HitReact",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Reaction Hit.fbx"),
        "is_loop": False,
        "strip_root_xy": "center",
        "max_xy_radius": 0.22,
    },
    {
        "name": "Death",
        "fbx": os.path.join(MIXAMO_DIR, "Zombie Death.fbx"),
        "is_loop": False,
        "strip_root_xy": "anchor",
        "max_xy_radius": 0.25,
    },
]


def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = 30
    bpy.context.scene.render.fps_base = 1.0


def canon_bone_key(name: str) -> str:
    low = name.lower()
    if ":" in low:
        low = low.split(":", 1)[1]
    if low.startswith("mixamorig_"):
        low = low[len("mixamorig_"):]
    elif low.startswith("mixamorig"):
        low = low[len("mixamorig"):]
    return low.strip(" _.")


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


def load_image_safe(path: str, colorspace: str = "sRGB", max_dim: int = 1024) -> bpy.types.Image:
    if not os.path.exists(path):
        raise FileNotFoundError(f"Missing texture file: {path}")
    img = bpy.data.images.load(path, check_existing=True)
    try:
        img.colorspace_settings.name = colorspace
    except Exception:
        pass
    if max_dim and max(img.size[0], img.size[1]) > max_dim:
        w, h = img.size[0], img.size[1]
        scale = float(max_dim) / float(max(w, h))
        img.scale(max(64, int(round(w * scale))), max(64, int(round(h * scale))))
    img.pack()
    return img


def build_pbr_material(
    name: str,
    albedo_path: str,
    normal_path: str | None = None,
    roughness_path: str | None = None,
    metallic_path: str | None = None,
    default_roughness: float = 0.72,
    default_metallic: float = 0.0,
    specular_ior: float = 0.30,
    allow_cutout: bool = False,
    max_dim: int = 1024,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nodes = nt.nodes
    links = nt.links
    nodes.clear()

    out_node = nodes.new(type="ShaderNodeOutputMaterial")
    bsdf = nodes.new(type="ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = default_roughness
    bsdf.inputs["Metallic"].default_value = default_metallic
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = specular_ior

    alb_img = load_image_safe(albedo_path, "sRGB", max_dim=max_dim)
    tex_alb = nodes.new(type="ShaderNodeTexImage")
    tex_alb.image = alb_img
    links.new(tex_alb.outputs["Color"], bsdf.inputs["Base Color"])

    uses_cutout = allow_cutout and image_has_cutout_alpha(alb_img)
    if uses_cutout:
        links.new(tex_alb.outputs["Alpha"], bsdf.inputs["Alpha"])
        mat.blend_method = "CLIP"
        if hasattr(mat, "alpha_threshold"):
            mat.alpha_threshold = 0.40
        mat.use_backface_culling = False
    else:
        bsdf.inputs["Alpha"].default_value = 1.0
        mat.blend_method = "OPAQUE"
        mat.use_backface_culling = True

    if normal_path and os.path.exists(normal_path):
        nrm_img = load_image_safe(normal_path, "Non-Color", max_dim=max_dim)
        tex_nrm = nodes.new(type="ShaderNodeTexImage")
        tex_nrm.image = nrm_img
        nrm_map = nodes.new(type="ShaderNodeNormalMap")
        nrm_map.inputs["Strength"].default_value = 0.85
        links.new(tex_nrm.outputs["Color"], nrm_map.inputs["Color"])
        links.new(nrm_map.outputs["Normal"], bsdf.inputs["Normal"])

    if roughness_path and os.path.exists(roughness_path):
        rgh_img = load_image_safe(roughness_path, "Non-Color", max_dim=max_dim)
        tex_rgh = nodes.new(type="ShaderNodeTexImage")
        tex_rgh.image = rgh_img
        links.new(tex_rgh.outputs["Color"], bsdf.inputs["Roughness"])

    if metallic_path and os.path.exists(metallic_path):
        met_img = load_image_safe(metallic_path, "Non-Color", max_dim=max_dim)
        tex_met = nodes.new(type="ShaderNodeTexImage")
        tex_met.image = met_img
        links.new(tex_met.outputs["Color"], bsdf.inputs["Metallic"])

    links.new(bsdf.outputs["BSDF"], out_node.inputs["Surface"])
    return mat


def fix_zombie_materials(mesh_obj: bpy.types.Object, spec: dict) -> None:
    mode = spec["material_mode"]
    tex_dir = spec["tex_dir"]

    if mode == "cyber_pbr":
        mat = build_pbr_material(
            name="CyberZombie_Mat",
            albedo_path=os.path.join(tex_dir, "RobotZombie_D.png"),
            normal_path=os.path.join(tex_dir, "RobotZombie_N.png"),
            default_roughness=0.58,
            default_metallic=0.22,
            specular_ior=0.40,
            allow_cutout=False,
            max_dim=1024,
        )
        if len(mesh_obj.data.materials) == 0:
            mesh_obj.data.materials.append(mat)
        else:
            for idx in range(len(mesh_obj.data.materials)):
                mesh_obj.data.materials[idx] = mat
    elif mode == "hazmat_pbr":
        suit_mat = build_pbr_material(
            name="HazMatSuit_Mat",
            albedo_path=os.path.join(tex_dir, "HazMatSuit_BaseMap.png"),
            normal_path=os.path.join(tex_dir, "HazMatSuit_Normal.png"),
            roughness_path=os.path.join(tex_dir, "HazMatRoughness.png"),
            metallic_path=os.path.join(tex_dir, "HazMatMetallic.png"),
            default_roughness=0.72,
            default_metallic=0.0,
            allow_cutout=False,
            max_dim=1024,
        )
        head_mat = build_pbr_material(
            name="ZombieHead_Mat",
            albedo_path=os.path.join(tex_dir, "ZombieHead_BaseMap.png"),
            normal_path=os.path.join(tex_dir, "HeadNorm.png"),
            roughness_path=os.path.join(tex_dir, "ZombieHead_Roughness.png"),
            default_roughness=0.76,
            default_metallic=0.0,
            allow_cutout=False,
            max_dim=1024,
        )
        for idx, old_m in enumerate(list(mesh_obj.data.materials)):
            if old_m and "head" in old_m.name.lower():
                mesh_obj.data.materials[idx] = head_mat
            else:
                mesh_obj.data.materials[idx] = suit_mat
    elif mode == "fuse_pbr":
        slot_map = {
            "body": ("female-zombie-1_Body_diffuse.png", "female-zombie-1_Body_normal.png", False),
            "bottom": ("female-zombie-1_Bottom_diffuse.png", "female-zombie-1_Bottom_normal.png", False),
            "top": ("female-zombie-1_Top_diffuse.png", "female-zombie-1_Top_normal.png", False),
            "hair": ("female-zombie-1_Hair_diffuse.png", "female-zombie-1_Hair_normal.png", True),
        }
        for idx, old_m in enumerate(list(mesh_obj.data.materials)):
            key = old_m.name.lower().split(".")[0] if old_m else "body"
            if key not in slot_map:
                key = "body"
            diff_fn, norm_fn, cutout = slot_map[key]
            m = build_pbr_material(
                name=f"Walker_{key.capitalize()}_Mat",
                albedo_path=os.path.join(tex_dir, diff_fn),
                normal_path=os.path.join(tex_dir, norm_fn),
                default_roughness=0.74 if key != "hair" else 0.68,
                default_metallic=0.0,
                specular_ior=0.25,
                allow_cutout=cutout,
                max_dim=1024,
            )
            mesh_obj.data.materials[idx] = m


def normalize_zombie(
    arm_obj: bpy.types.Object, mesh_objs: list[bpy.types.Object], target_height: float, mesh_name: str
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

    # Unparent all mesh objects keeping exact world transform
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

    # Measure current world height and uniformly scale to target_height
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

    # Apply transforms cleanly to bake scale & rotation into meters
    for obj in [arm_obj] + mesh_objs:
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Join multi-mesh bodies into a single clean multi-material mesh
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
        # Ensure primary UVMap is active
        uv0 = mesh_obj.data.uv_layers.get("UVMap") or mesh_obj.data.uv_layers[0]
        mesh_obj.data.uv_layers.active = uv0

    # Ensure exactly one ARMATURE modifier pointing to arm_obj
    for mod in list(mesh_obj.modifiers):
        if mod.type == "ARMATURE":
            mesh_obj.modifiers.remove(mod)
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

    # Rotate source Mixamo armature +180 deg around World Z to match +Y Blender forward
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

    # Pass 1: sample world-space delta rotations & hips positions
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
                # Preserve child bone's rest orientation relative to its posed parent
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

    # Drop duplicate loop boundary frame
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

    # Pass 2: strip horizontal drift & keep character grounded inside capsule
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
        f"({len(baked_frames)/30.0:.2f}s @ 30fps) | hips_z=[{min(z_vals):.3f}, {max(z_vals):.3f}] | max_xy={xy_max:.3f}m"
    )
    return dst_action


def build_one_zombie(spec: dict) -> str:
    z_id = spec["id"]
    src_path = spec["source"]
    out_glb = os.path.join(OUT_DIR, f"{z_id}.glb")
    print(f"\n=== Building {z_id} from {os.path.relpath(src_path, WORKSPACE_DIR)} ===")

    reset_scene()
    ext = os.path.splitext(src_path)[1].lower()
    if ext == ".fbx":
        bpy.ops.import_scene.fbx(filepath=src_path)
    elif ext in (".glb", ".gltf"):
        bpy.ops.import_scene.gltf(filepath=src_path)
    else:
        raise RuntimeError(f"Unsupported extension: {ext}")

    arm_dst = next((o for o in bpy.data.objects if o.type == "ARMATURE"), None)
    mesh_objs = [o for o in bpy.data.objects if o.type == "MESH" and len(o.data.vertices) > 0]
    if arm_dst is None or not mesh_objs:
        raise RuntimeError(f"Missing armature or meshes in {src_path}")

    # Remove non-character stray objects (cameras/lights/empties)
    for o in list(bpy.data.objects):
        if o != arm_dst and o not in mesh_objs:
            bpy.data.objects.remove(o, do_unlink=True)

    arm_dst.name = spec["armature_name"]
    mesh_dst = normalize_zombie(arm_dst, mesh_objs, spec["target_height"], spec["mesh_name"])
    fix_zombie_materials(mesh_dst, spec)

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
    print(f"  SUCCESS: Exported {out_glb} ({sz // 1024} KB)")
    return out_glb


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    for spec in ZOMBIE_SPECS:
        build_one_zombie(spec)
    print("\nAll 3 zombie GLBs built successfully!")


if __name__ == "__main__":
    main()
