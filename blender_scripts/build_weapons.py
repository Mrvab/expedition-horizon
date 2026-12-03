#!/usr/bin/env python3
"""
build_weapons.py

Processes the 6 downloaded CC-BY Sketchfab weapon models into clean, static,
single-mesh multi-material GLBs under assets/models/weapons/:
  - fire_axe.glb       (Melee)
  - pistol_m1911.glb   (Pistol)
  - rifle_ak74.glb     (Assault Rifle)
  - shotgun_spas12.glb (Shotgun)
  - sniper_l118a1.glb  (Sniper Rifle - One Shot)
  - explosive_rpg7.glb (Explosive Launcher - One Shot)

Canonical Godot export space (via Blender export_yup=True):
  - Origin (0, 0, 0) = Right-hand palm grip center
  - Guns: Barrel muzzle points toward -Z in Godot (+Y in Blender), top sight toward +Y (+Z in Blender)
  - Melee (Fire Axe): Handle extends toward +Y in Godot (+Z in Blender), blade faces -Z (+Y in Blender)
"""

import json
import math
import os
import bpy
from mathutils import Matrix, Vector

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
RAW_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_weapons_raw")
OUT_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "weapons")

WEAPON_SPECS = [
    {
        "id": "fire_axe",
        "source": os.path.join(RAW_DIR, "fire_axe_alt", "glb", "fire_axe_alt.glb"),
        "kind": "melee",
        "target_length": 0.80,
        # Raw fire_axe_alt: handle at +X (+0.21), axe head at -X (-0.22), cutting edge at -Y
        # Center of grip slice around x=0.16 is y=-0.0033, z=0.019.
        # Rotate +90 deg around Y so -X (head) -> +Z (up), +X (butt) -> -Z (down),
        # and rotate 180 deg around Z so cutting edge (-Y) -> +Y (forward in Blender -> -Z in Godot)
        "rot_euler": (0.0, math.pi * 0.5, math.pi),
        "raw_grip": (0.16, -0.0033, 0.019),
        "pbr_mode": "textured",
    },
    {
        "id": "pistol_m1911",
        "source": os.path.join(RAW_DIR, "pistol_m1911", "glb", "pistol_m1911.glb"),
        "kind": "gun",
        "target_length": 0.24,
        # Raw guns point +X forward, +Z up -> rotate +90 deg around Z so +X -> +Y (Blender fwd -> Godot -Z)
        "rot_euler": (0.0, 0.0, math.pi * 0.5),
        "raw_grip": (-285.0, 0.0, -35.0),
        "pbr_mode": "gun_solid",
    },
    {
        "id": "rifle_ak74",
        "source": os.path.join(RAW_DIR, "rifle_ak74", "glb", "rifle_ak74.glb"),
        "kind": "gun",
        "target_length": 0.90,
        "rot_euler": (0.0, 0.0, math.pi * 0.5),
        "raw_grip": (-172.0, 0.0, -38.0),
        "pbr_mode": "gun_solid",
    },
    {
        "id": "shotgun_spas12",
        "source": os.path.join(RAW_DIR, "shotgun_spas12", "glb", "shotgun_spas12.glb"),
        "kind": "gun",
        "target_length": 0.96,
        "rot_euler": (0.0, 0.0, math.pi * 0.5),
        "raw_grip": (-0.325, 0.0, -0.040),
        "pbr_mode": "gun_solid",
    },
    {
        "id": "sniper_l118a1",
        "source": os.path.join(RAW_DIR, "sniper_l118a1", "glb", "sniper_l118a1.glb"),
        "kind": "gun",
        "target_length": 1.16,
        "rot_euler": (0.0, 0.0, math.pi * 0.5),
        "raw_grip": (-118.0, 0.0, 5.0),
        "pbr_mode": "gun_solid",
    },
    {
        "id": "explosive_rpg7",
        "source": os.path.join(RAW_DIR, "explosive_rpg7", "glb", "explosive_rpg7.glb"),
        "kind": "gun",
        "target_length": 1.28,
        "rot_euler": (0.0, 0.0, math.pi * 0.5),
        "raw_grip": (-0.038, 0.0, -0.045),
        "pbr_mode": "gun_solid",
    },
]


def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def bake_and_join_meshes(spec: dict) -> bpy.types.Object:
    # Remove non-mesh stray objects (cameras, lights) and stray Icosphere
    for o in list(bpy.data.objects):
        if o.type in ("CAMERA", "LIGHT"):
            bpy.data.objects.remove(o, do_unlink=True)
        elif o.type == "MESH" and (
            o.name.startswith("Icosphere")
            or (len(o.data.vertices) == 42 and len(o.data.materials) == 0)
        ):
            bpy.data.objects.remove(o, do_unlink=True)

    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()

    baked_objs: list[bpy.types.Object] = []
    for o in list(bpy.data.objects):
        if o.type != "MESH" or len(o.data.vertices) == 0:
            continue
        eo = o.evaluated_get(dg)
        new_mesh = bpy.data.meshes.new_from_object(eo, preserve_all_data_layers=True, depsgraph=dg)
        new_obj = bpy.data.objects.new(o.name + "_Baked", new_mesh)
        bpy.context.scene.collection.objects.link(new_obj)
        new_obj.matrix_world = o.matrix_world.copy()
        baked_objs.append(new_obj)

    # Delete all original imported objects (empties, armatures, old skinned meshes)
    for o in list(bpy.data.objects):
        if o not in baked_objs:
            bpy.data.objects.remove(o, do_unlink=True)

    # Apply world transforms to each baked mesh
    for o in baked_objs:
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    if len(baked_objs) > 1:
        for o in baked_objs:
            if o.data.uv_layers:
                o.data.uv_layers[0].name = "UVMap"
                o.data.uv_layers.active = o.data.uv_layers[0]
        bpy.ops.object.select_all(action="DESELECT")
        for o in baked_objs:
            o.select_set(True)
        bpy.context.view_layer.objects.active = baked_objs[0]
        bpy.ops.object.join()
        mesh_obj = bpy.context.view_layer.objects.active
    else:
        mesh_obj = baked_objs[0]

    mesh_obj.name = f"{spec['id']}_Mesh"
    return mesh_obj


WEAPON_MAT_OVERRIDES = {
    "pistol_m1911": {
        "Material.001": ((0.76, 0.78, 0.80, 1.0), 0.84, 0.24),   # Brushed stainless trigger/barrel/sights
        "Material.002": ((0.72, 0.74, 0.76, 1.0), 0.82, 0.26),   # Hammer & controls
        "Material.003": ((0.94, 0.96, 0.92, 1.0), 0.15, 0.22),   # Crisp sight contrast dot
        "Material.007": ((0.24, 0.13, 0.08, 1.0), 0.05, 0.56),   # Warm walnut grip panels
        "material_0":   ((0.15, 0.16, 0.18, 1.0), 0.72, 0.34),   # Blued steel slide
        "Material.004": ((0.11, 0.115, 0.125, 1.0), 0.54, 0.46), # Parkerized frame
        "Material.005": ((0.17, 0.175, 0.19, 1.0), 0.65, 0.38),  # Grip safety / slide stop
        "Material.006": ((0.09, 0.09, 0.095, 1.0), 0.45, 0.50),  # Trigger / magazine base
        "Material.008": ((0.20, 0.21, 0.22, 1.0), 0.70, 0.35),   # Barrel / bushing
        "Material.009": ((0.14, 0.14, 0.15, 1.0), 0.58, 0.40),   # Frame pins
    },
    "rifle_ak74": {
        "material_0":   ((0.40, 0.16, 0.075, 1.0), 0.05, 0.38),  # Bakelite 5.45 magazine
        "Material.008": ((0.28, 0.15, 0.078, 1.0), 0.04, 0.56),  # Laminated wood handguard & buttstock
        "Material.007": ((0.18, 0.09, 0.075, 1.0), 0.06, 0.48),  # Plum/bakelite pistol grip
        "Material.014": ((0.48, 0.50, 0.53, 1.0), 0.84, 0.26),   # Brushed steel bolt/accent
        "Material.015": ((0.64, 0.66, 0.68, 1.0), 0.82, 0.24),   # Steel sight/latch pin
        "Material.016": ((0.44, 0.46, 0.49, 1.0), 0.85, 0.28),   # Steel bolt carrier / selector
        "Material":     ((0.12, 0.125, 0.135, 1.0), 0.72, 0.38), # Stamped steel receiver
        "Material.005": ((0.10, 0.105, 0.115, 1.0), 0.65, 0.42), # Barrel / gas tube
        "Material.006": ((0.085, 0.09, 0.098, 1.0), 0.68, 0.40), # Front sight block & muzzle brake
        "Material.010": ((0.14, 0.145, 0.155, 1.0), 0.70, 0.36), # Ribbed dust cover
        "Material.012": ((0.20, 0.21, 0.225, 1.0), 0.76, 0.34),  # Charging handle / rear sight leaf
    },
    "shotgun_spas12": {
        "Material":     ((0.145, 0.155, 0.17, 1.0), 0.72, 0.36), # Perforated heatshield & upper shroud
        "Material.001": ((0.085, 0.088, 0.095, 1.0), 0.10, 0.62),# Matte polymer pump forend & pistol grip
        "Material.002": ((0.17, 0.18, 0.195, 1.0), 0.68, 0.40),  # Folding steel stock & hook
        "Material.003": ((0.36, 0.38, 0.41, 1.0), 0.82, 0.28),   # Brushed steel bolt, rear/front sight & rails
        "Material.004": ((0.07, 0.072, 0.078, 1.0), 0.15, 0.72), # Rubber buttpad & dark pins
        "Material.005": ((0.12, 0.125, 0.135, 1.0), 0.70, 0.38), # Magazine tube & clamp
        "Material.006": ((0.11, 0.115, 0.125, 1.0), 0.75, 0.34), # Heavy barrel & muzzle crown
    },
    "sniper_l118a1": {
        "Material.003": ((0.14, 0.195, 0.11, 1.0), 0.06, 0.58),  # Iconic L118A1 OD Green polymer chassis
        "Material.019": ((0.18, 0.58, 0.72, 1.0), 0.25, 0.06),   # Coated sapphire-cyan optic lenses
        "Material.004": ((0.085, 0.088, 0.095, 1.0), 0.14, 0.64),# Cheekpiece / stock housing
        "Material.008": ((0.065, 0.068, 0.072, 1.0), 0.05, 0.78),# Rubber recoil pad & grip inlay
        "Material.009": ((0.14, 0.148, 0.16, 1.0), 0.78, 0.32),  # Fluted steel barrel & action
        "Material.010": ((0.18, 0.19, 0.205, 1.0), 0.76, 0.34),  # Muzzle brake
        "Material.018": ((0.10, 0.105, 0.115, 1.0), 0.62, 0.34), # Anodized scope tube
        "Material.021": ((0.13, 0.135, 0.145, 1.0), 0.68, 0.36), # Scope mounts & rings
        "Material.022": ((0.22, 0.23, 0.25, 1.0), 0.78, 0.30),   # Scope turrets & parallax knob
        "Material":     ((0.22, 0.16, 0.08, 1.0), 0.45, 0.42),   # Brass/tan magazine accent
    },
    "explosive_rpg7": {
        "Material.006": ((0.155, 0.20, 0.10, 1.0), 0.22, 0.46),  # Olive-drab PG-7V rocket warhead
        "Material.003": ((0.27, 0.145, 0.078, 1.0), 0.04, 0.58), # Laminated wood heatshield
        "Material.004": ((0.19, 0.105, 0.065, 1.0), 0.06, 0.54), # Wood/bakelite trigger & fore grips
        "Material":     ((0.15, 0.16, 0.175, 1.0), 0.72, 0.38),  # Gunmetal launch tube & venturi bell
        "Material.001": ((0.22, 0.23, 0.245, 1.0), 0.78, 0.32),  # Clamps & sight pins
        "Material.002": ((0.125, 0.13, 0.142, 1.0), 0.68, 0.40), # Trigger frame & front/rear sight housings
        "Material.005": ((0.17, 0.18, 0.195, 1.0), 0.70, 0.36),  # Rocket booster tail & fins
        "Material.009": ((0.24, 0.25, 0.265, 1.0), 0.76, 0.30),  # Sight ladder blade
        "Root":         ((0.46, 0.48, 0.50, 1.0), 0.80, 0.28),   # Brushed steel collar accent
    },
}


def tune_materials(mesh_obj: bpy.types.Object, spec: dict) -> None:
    pbr_mode = spec["pbr_mode"]
    if pbr_mode == "textured":
        # Pack images cleanly & ensure balanced roughness for axe head/handle
        for img in bpy.data.images:
            if not img.packed_file and img.filepath:
                try:
                    img.pack()
                except Exception:
                    pass
        for mat in mesh_obj.data.materials:
            if not mat or not mat.node_tree:
                continue
            mat.use_backface_culling = True
            for n in mat.node_tree.nodes:
                if n.type == "BSDF_PRINCIPLED":
                    if "Specular IOR Level" in n.inputs:
                        n.inputs["Specular IOR Level"].default_value = 0.52
                    n.inputs["Roughness"].default_value = 0.48
        return

    overrides = WEAPON_MAT_OVERRIDES.get(spec["id"], {})
    for mat in mesh_obj.data.materials:
        if not mat or not mat.node_tree:
            continue
        mat.use_backface_culling = True
        for n in mat.node_tree.nodes:
            if n.type == "BSDF_PRINCIPLED":
                if mat.name in overrides:
                    rgba, met, rough = overrides[mat.name]
                    n.inputs["Base Color"].default_value = rgba
                    n.inputs["Metallic"].default_value = met
                    n.inputs["Roughness"].default_value = rough
                    mat.diffuse_color = rgba
                    if "Specular IOR Level" in n.inputs:
                        n.inputs["Specular IOR Level"].default_value = 0.52
                    continue

                bc = list(n.inputs["Base Color"].default_value)
                r, g, b, a = bc[0], bc[1], bc[2], bc[3]
                lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                is_cyan_lens = (b > r * 1.3 and g > r * 1.2)
                is_wood_or_olive = (abs(r - g) > 0.012 or abs(g - b) > 0.012) and not is_cyan_lens

                if lum < 0.06 and not is_cyan_lens:
                    boost = 0.11 / max(lum, 0.015)
                    boost = min(boost, 3.6)
                    r = min(0.28, r * boost + 0.03)
                    g = min(0.28, g * boost + 0.03)
                    b = min(0.28, b * boost + 0.03)
                    n.inputs["Base Color"].default_value = (r, g, b, a)
                elif lum > 0.75:
                    n.inputs["Base Color"].default_value = (0.62, 0.64, 0.66, a)

                mat.diffuse_color = tuple(n.inputs["Base Color"].default_value)
                if is_cyan_lens:
                    n.inputs["Metallic"].default_value = 0.25
                    n.inputs["Roughness"].default_value = 0.08
                elif is_wood_or_olive:
                    n.inputs["Metallic"].default_value = 0.06
                    n.inputs["Roughness"].default_value = 0.58
                else:
                    n.inputs["Metallic"].default_value = 0.62
                    n.inputs["Roughness"].default_value = 0.36
                if "Specular IOR Level" in n.inputs:
                    n.inputs["Specular IOR Level"].default_value = 0.50


def normalize_weapon(mesh_obj: bpy.types.Object, spec: dict) -> dict:
    # Measure raw world-space bounds along X (longest dimension before rotation)
    xs = [v.co.x for v in mesh_obj.data.vertices]
    raw_len = max(xs) - min(xs)
    scale_factor = spec["target_length"] / max(raw_len, 1e-4)

    # Shift raw_grip to origin, scale uniformly, then rotate to canonical orientation
    gx, gy, gz = spec["raw_grip"]
    mesh_obj.location = (-gx, -gy, -gz)
    bpy.context.view_layer.update()
    bpy.ops.object.select_all(action="DESELECT")
    mesh_obj.select_set(True)
    bpy.context.view_layer.objects.active = mesh_obj
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    mesh_obj.scale = (scale_factor, scale_factor, scale_factor)
    mesh_obj.rotation_euler = spec["rot_euler"]
    bpy.context.view_layer.update()
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    # Compute final bounds in Blender and Godot space
    pts = [v.co for v in mesh_obj.data.vertices]
    bx = [p.x for p in pts]
    by = [p.y for p in pts]
    bz = [p.z for p in pts]

    # In Godot (export_yup=True): (gx, gy, gz) = (bx, bz, -by)
    # For guns: muzzle is at max(by) (which becomes min_z = -max(by) in Godot)
    muzzle_blender = Vector((0.0, max(by), 0.0))
    if spec["kind"] == "gun":
        # Measure barrel bore centerline at the very front 4% of gun (excluding rear sight blocks)
        front_thresh = max(by) - (max(by) - min(by)) * 0.04
        front_vs = [p for p in pts if p.y >= front_thresh]
        if front_vs:
            muzzle_blender.x = (min(p.x for p in front_vs) + max(p.x for p in front_vs)) * 0.5
            muzzle_blender.z = (min(p.z for p in front_vs) + max(p.z for p in front_vs)) * 0.5
    else:
        # Melee blade center
        top_vs = [p for p in pts if p.z >= max(bz) - 0.12]
        if top_vs:
            muzzle_blender = Vector((
                sum(p.x for p in top_vs) / len(top_vs),
                max(p.y for p in top_vs),
                sum(p.z for p in top_vs) / len(top_vs),
            ))

    muzzle_godot = (
        round(muzzle_blender.x, 4),
        round(muzzle_blender.z, 4),
        round(-muzzle_blender.y, 4),
    )

    # Measure top sight elevation in front/rear halves for ADS sightline alignment
    rear_sight_godot = None
    front_sight_godot = None
    if spec["kind"] == "gun":
        gun_len = max(by) - min(by)
        rear_top = [p for p in pts if (min(by) + gun_len * 0.12) <= p.y <= (min(by) + gun_len * 0.60)]
        front_top = [p for p in pts if p.y >= (max(by) - gun_len * 0.25)]
        if rear_top:
            rz = max(p.z for p in rear_top)
            rx_pts = [p.x for p in rear_top if p.z >= rz - 0.012]
            ry_pts = [p.y for p in rear_top if p.z >= rz - 0.012]
            rear_sight_godot = (
                round(sum(rx_pts) / len(rx_pts), 4),
                round(rz, 4),
                round(-(sum(ry_pts) / len(ry_pts)), 4),
            )
        if front_top:
            fz = max(p.z for p in front_top)
            fx_pts = [p.x for p in front_top if p.z >= fz - 0.012]
            fy_pts = [p.y for p in front_top if p.z >= fz - 0.012]
            front_sight_godot = (
                round(sum(fx_pts) / len(fx_pts), 4),
                round(fz, 4),
                round(-(sum(fy_pts) / len(fy_pts)), 4),
            )

    return {
        "id": spec["id"],
        "kind": spec["kind"],
        "verts": len(mesh_obj.data.vertices),
        "blender_dims": (round(max(bx) - min(bx), 3), round(max(by) - min(by), 3), round(max(bz) - min(bz), 3)),
        "muzzle_offset_godot": muzzle_godot,
        "rear_sight_godot": rear_sight_godot,
        "front_sight_godot": front_sight_godot,
    }


def build_one(spec: dict) -> dict:
    reset_scene()
    bpy.ops.import_scene.gltf(filepath=spec["source"])
    mesh_obj = bake_and_join_meshes(spec)
    tune_materials(mesh_obj, spec)
    info = normalize_weapon(mesh_obj, spec)

    for col in (bpy.data.meshes, bpy.data.materials, bpy.data.images, bpy.data.armatures):
        for blk in list(col):
            if blk.users == 0:
                col.remove(blk)

    out_glb = os.path.join(OUT_DIR, f"{spec['id']}.glb")
    bpy.ops.object.select_all(action="DESELECT")
    mesh_obj.select_set(True)
    bpy.context.view_layer.objects.active = mesh_obj
    bpy.ops.export_scene.gltf(
        filepath=out_glb,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_animations=False,
    )
    info["glb_bytes"] = os.path.getsize(out_glb)
    print(f"Built {spec['id']:16s} -> {out_glb} ({info['glb_bytes']//1024}KB) | dims={info['blender_dims']} | muzzle_godot={info['muzzle_offset_godot']}")
    return info


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    manifest = {}
    for spec in WEAPON_SPECS:
        manifest[spec["id"]] = build_one(spec)
    with open(os.path.join(OUT_DIR, "weapons_manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)
    print("All 6 weapons built successfully!")


if __name__ == "__main__":
    main()

