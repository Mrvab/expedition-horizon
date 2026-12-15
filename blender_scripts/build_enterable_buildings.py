#!/usr/bin/env python3
"""
build_enterable_buildings.py

Headless Blender 5.2.1 LTS asset pipeline for Expedition Horizon:
1. Cleans, scales to human scale, grounds, decimates, texture-compresses, and audits
   free CC-BY/CC0 enterable Sketchfab buildings from scratch/sketchfab_buildings_raw/
   into assets/models/buildings_sketchfab/<id>.glb.
2. Automatically scans interior floor walkability, doorway openings, and ground-floor
   windows via 3D raycasting, adds smooth threshold ramps & foundation skirts, and emits
   assets/models/buildings_sketchfab/buildings_manifest.json + ATTRIBUTION.md.
3. Processes & builds the Player Base-Building & Living Kit GLBs in
   assets/models/base_building/ (doors, window barricades, fortified walls, floors,
   ramps, perimeter spikes, camp bed, mechanic workbench, warm lantern, storage crate)
   + ATTRIBUTION.md.
"""

import json
import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Matrix, Vector

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
RAW_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_buildings_raw")
INDEX_FILE = os.path.join(RAW_DIR, "_downloaded_buildings.json")
OUT_BUILDINGS_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "buildings_sketchfab")
OUT_BASE_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "base_building")

# Curated building normalization specs
BUILDING_SPECS = [
    # --- Village & Rural Homes / Cabins / Shacks ---
    {
        "id": "bldg_wooden_cabin",
        "raw_slug": "wooden_cabin",
        "display_name": "Timber Forest Cabin",
        "roles": ["village"],
        "biomes": ["jungle", "mountain", "glacier"],
        "target_h": 4.1,
        "stories": 1,
        "max_tris": 18000,
        "exclude": ("door_pbr",),
    },
    {
        "id": "bldg_log_cabin",
        "raw_slug": "log_cabin_interior",
        "display_name": "Hearth Log Cabin",
        "roles": ["village"],
        "biomes": ["mountain", "glacier", "jungle"],
        "target_h": 5.25,
        "stories": 1,
        "max_tris": 18000,
        "exclude": (),
    },
    {
        "id": "bldg_worn_shed",
        "raw_slug": "worn_shed",
        "display_name": "Weathered Timber Cottage",
        "roles": ["village"],
        "biomes": ["jungle", "foothills", "mountain", "glacier"],
        "target_h": 4.1,
        "stories": 1,
        "max_tris": 18000,
        "exclude": ("door_exterior", "doorhandle"),
        "glass_names": ("main_glass",),
    },
    {
        "id": "bldg_garden_house",
        "raw_slug": "garden_house_open",
        "display_name": "Open-Porch Wood House",
        "roles": ["village"],
        "biomes": ["jungle", "foothills", "mountain"],
        "target_h": 3.9,
        "stories": 1,
        "max_tris": 16000,
        "exclude": ("flygrid",),
    },
    {
        "id": "bldg_old_house_wooden",
        "raw_slug": "old_house_wooden",
        "display_name": "Rustic Timber Farmhouse",
        "roles": ["village"],
        "biomes": ["mountain", "jungle", "foothills"],
        "target_h": 6.50,
        "stories": 1,
        "max_tris": 18000,
        "exclude": (),
    },
    {
        "id": "bldg_wooden_barn",
        "raw_slug": "old_wooden_barn",
        "display_name": "Settler Wooden Barn",
        "roles": ["village"],
        "biomes": ["foothills", "mountain", "jungle"],
        "target_h": 5.2,
        "stories": 1,
        "max_tris": 18000,
        "exclude": (),
    },
    {
        "id": "bldg_western_house",
        "raw_slug": "western_town_house",
        "display_name": "Canyon Frontier House",
        "roles": ["village", "city"],
        "biomes": ["foothills"],
        "target_h": 4.6,
        "stories": 1,
        "max_tris": 18000,
        "exclude": ("ground_ground",),
    },
    {
        "id": "bldg_arab_desert_house",
        "raw_slug": "arab_house_interior",
        "display_name": "Sandstone Courtyard House",
        "roles": ["village"],
        "biomes": ["foothills"],
        "target_h": 4.4,
        "stories": 1,
        "max_tris": 20000,
        "exclude": ("plane_sand", "plane_water", "quiver_tree", "shrub"),
    },
    {
        "id": "bldg_shanty_1",
        "raw_slug": "shanty_house",
        "display_name": "Corrugated Shanty House",
        "roles": ["village"],
        "biomes": ["jungle", "foothills"],
        "target_h": 4.6,
        "stories": 1,
        "max_tris": 16000,
        "exact_names": {"1ST Building_1ST Building_0"},
        "exclude": (),
    },
    {
        "id": "bldg_shanty_2",
        "raw_slug": "shanty_house",
        "display_name": "Tin-Roof Outpost Shack",
        "roles": ["village"],
        "biomes": ["jungle", "foothills"],
        "target_h": 4.7,
        "stories": 1,
        "max_tris": 16000,
        "exact_names": {"2ND Building_2ND Building_0"},
        "exclude": (),
    },
    {
        "id": "bldg_abandoned_house",
        "raw_slug": "abandoned_house_lp",
        "display_name": "Two-Story Homestead",
        "roles": ["village", "city"],
        "biomes": ["jungle", "foothills", "mountain"],
        "target_h": 7.0,
        "stories": 2,
        "max_tris": 18000,
        "exclude": (),
    },
    {
        "id": "bldg_concrete_shelter",
        "raw_slug": "old_shelter_building",
        "display_name": "Sandstone Field Shelter",
        "roles": ["village", "city"],
        "biomes": ["foothills"],
        "target_h": 4.95,
        "stories": 1,
        "max_tris": 12000,
        "exclude": (),
        "material_kind": "concrete",
    },

    # --- City & Multi-Story / Industrial / Commercial Buildings ---
    {
        "id": "bldg_duplex",
        "raw_slug": "duplex_building",
        "display_name": "Urban Two-Story Duplex",
        "roles": ["city", "village"],
        "biomes": ["jungle", "foothills", "mountain", "glacier"],
        "target_h": 7.0,
        "stories": 2,
        "max_tris": 18000,
        "exclude": (),
    },
    {
        "id": "bldg_western_bank",
        "raw_slug": "western_bank_interior",
        "display_name": "Frontier Bank & Hall",
        "roles": ["city", "village"],
        "biomes": ["foothills"],
        "target_h": 7.2,
        "stories": 2,
        "max_tris": 22000,
        "exclude": (),
    },
    {
        "id": "bldg_concrete_loft",
        "raw_slug": "textured_shell_stairs",
        "display_name": "Two-Story Concrete Loft",
        "roles": ["city"],
        "biomes": ["jungle", "foothills"],
        "target_h": 7.2,
        "stories": 2,
        "max_tris": 18000,
        "exclude": (),
    },
    {
        "id": "bldg_squad_house",
        "raw_slug": "pubg_squad_house",
        "display_name": "Stucco Townhouse",
        "roles": ["city", "village"],
        "biomes": ["jungle", "foothills"],
        "target_h": 7.4,
        "stories": 2,
        "max_tris": 18000,
        "exclude": (),
    },
    {
        "id": "bldg_three_story",
        "raw_slug": "pubg_three_story",
        "display_name": "Three-Story Corner Flats",
        "roles": ["city"],
        "biomes": ["jungle", "foothills", "mountain", "glacier"],
        "target_h": 10.4,
        "stories": 3,
        "max_tris": 22000,
        "exclude": (),
    },
    {
        "id": "bldg_apartment_01",
        "raw_slug": "pubg_apartment_01",
        "display_name": "Metro Apartment Block A",
        "roles": ["city"],
        "biomes": ["jungle", "foothills", "mountain", "glacier"],
        "target_h": 10.6,
        "max_footprint": 22.0,
        "stories": 3,
        "max_tris": 24000,
        "exclude": (),
        "glass_names": ("solid glass",),
    },
    {
        "id": "bldg_apartment_02",
        "raw_slug": "pubg_building_02",
        "display_name": "Metro Apartment Block B",
        "roles": ["city"],
        "biomes": ["jungle", "foothills", "mountain", "glacier"],
        "target_h": 10.4,
        "max_footprint": 22.0,
        "stories": 3,
        "max_tris": 24000,
        "exclude": (),
        "glass_names": ("solid glass",),
    },
    {
        "id": "bldg_panel_house",
        "raw_slug": "panel_house_enterable",
        "display_name": "Arctic Panel Apartment",
        "roles": ["city"],
        "biomes": ["glacier", "mountain"],
        "target_h": 11.4,
        "max_footprint": 20.0,
        "stories": 4,
        "max_tris": 22000,
        "exclude": (),
        "glass_names": ("building_glass",),
    },
    {
        "id": "bldg_warehouse",
        "raw_slug": "warehouse_free",
        "display_name": "Industrial Cargo Warehouse",
        "roles": ["city"],
        "biomes": ["glacier", "foothills", "jungle", "mountain"],
        "target_h": 5.2,
        "max_footprint": 22.0,
        "stories": 1,
        "max_tris": 14000,
        "exclude": (),
        "carve_bay_doors": True,
        "material_kind": "metal",
    },
    {
        "id": "bldg_old_shack",
        "raw_slug": "old_shack",
        "display_name": "Rustic Timber Shack",
        "roles": ["village"],
        "biomes": ["jungle", "foothills", "mountain"],
        "target_h": 4.2,
        "stories": 1,
        "max_tris": 12000,
        "exclude": (),
        "material_kind": "wood",
    },
    {
        "id": "bldg_solo_house",
        "raw_slug": "pubg_solo_house",
        "display_name": "Brick Frontier House",
        "roles": ["village", "city"],
        "biomes": ["foothills", "jungle"],
        "target_h": 4.8,
        "stories": 1,
        "max_tris": 12000,
        "exclude": (),
        "material_kind": "brick",
    },
    {
        "id": "bldg_erangle_house",
        "raw_slug": "pubg_erangle_house",
        "display_name": "Two-Story Brick Residence",
        "roles": ["city", "village"],
        "biomes": ["foothills", "mountain", "jungle"],
        "target_h": 7.2,
        "stories": 2,
        "max_tris": 14000,
        "exclude": (),
        "material_kind": "brick",
    },
    {
        "id": "bldg_bunker_modular",
        "raw_slug": "bunker_modular",
        "display_name": "Reinforced Command Bunker",
        "roles": ["city", "village"],
        "biomes": ["glacier", "mountain"],
        "target_h": 4.8,
        "max_footprint": 20.0,
        "stories": 1,
        "max_tris": 14000,
        "exclude": ("muebles", "silla", "mesa", "gabetero", "escritorio"),
        "material_kind": "concrete",
    },
]


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    col = bpy.data.collections.new("Scene Collection")
    bpy.context.scene.collection.children.link(col)


def compute_bounds(obj):
    pts = [obj.matrix_world @ Vector(v.co) for v in obj.data.vertices]
    if not pts:
        return Vector((0, 0, 0)), Vector((0, 0, 0))
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return mn, mx


def image_has_cutout_alpha(img):
    if not img or img.size[0] == 0 or img.size[1] == 0:
        return False
    arr = np.array(img.pixels[:], dtype=np.float32).reshape((-1, 4))
    trans_ratio = float((arr[:, 3] < 0.90).mean())
    return trans_ratio > 0.02


def compress_images_and_sanitize_materials(max_tex_dim=512, force_double_sided=True):
    has_any_alpha = False
    for img in bpy.data.images:
        if not img or img.size[0] == 0 or img.size[1] == 0:
            continue
        w, h = img.size[0], img.size[1]
        if max(w, h) > max_tex_dim:
            scale = max_tex_dim / float(max(w, h))
            nw = max(64, int(round(w * scale)))
            nh = max(64, int(round(h * scale)))
            try:
                img.scale(nw, nh)
            except Exception:
                pass
        try:
            img.pack()
        except Exception:
            pass

    for mat in bpy.data.materials:
        if not mat:
            continue
        ml = mat.name.lower()
        is_glass = "glass" in ml or "window_pane" in ml
        uses_alpha_cutout = False
        if mat.use_nodes:
            nt = mat.node_tree
            bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if bsdf:
                em_sock = bsdf.inputs.get("Emission Color") or bsdf.inputs.get("Emission")
                bc_sock = bsdf.inputs["Base Color"]
                # Rescue emissive-baked materials (e.g., duplex_building) whose albedo is pure black
                bc_dv = bc_sock.default_value
                bc_lum = 0.299 * bc_dv[0] + 0.587 * bc_dv[1] + 0.114 * bc_dv[2]
                if (not bc_sock.is_linked) and bc_lum < 0.05 and em_sock is not None and em_sock.is_linked:
                    src_node = em_sock.links[0].from_node
                    src_out = em_sock.links[0].from_socket
                    nt.links.new(src_out, bc_sock)
                    for lk in list(em_sock.links):
                        nt.links.remove(lk)
                    if "Emission Strength" in bsdf.inputs:
                        bsdf.inputs["Emission Strength"].default_value = 0.0

                if is_glass:
                    bsdf.inputs["Metallic"].default_value = min(0.15, bsdf.inputs["Metallic"].default_value)
                    bsdf.inputs["Roughness"].default_value = min(0.25, max(0.08, bsdf.inputs["Roughness"].default_value))
                else:
                    bsdf.inputs["Metallic"].default_value = min(0.25, bsdf.inputs["Metallic"].default_value)
                    if not bsdf.inputs["Roughness"].is_linked:
                        bsdf.inputs["Roughness"].default_value = max(0.72, bsdf.inputs["Roughness"].default_value)
                if "Specular IOR Level" in bsdf.inputs:
                    bsdf.inputs["Specular IOR Level"].default_value = 0.85 if is_glass else 0.25
                if bsdf.inputs["Base Color"].is_linked:
                    src = bsdf.inputs["Base Color"].links[0].from_node
                    if src.type == "TEX_IMAGE" and src.image and image_has_cutout_alpha(src.image):
                        uses_alpha_cutout = True
                        has_any_alpha = True
                        if not bsdf.inputs["Alpha"].is_linked:
                            nt.links.new(src.outputs["Alpha"], bsdf.inputs["Alpha"])
                if not uses_alpha_cutout and not is_glass:
                    if bsdf.inputs["Alpha"].is_linked:
                        for lk in list(bsdf.inputs["Alpha"].links):
                            nt.links.remove(lk)
                    bsdf.inputs["Alpha"].default_value = 1.0

                if "emissive" not in ml and "lamp" not in ml and "bulb" not in ml:
                    if "Emission Strength" in bsdf.inputs:
                        bsdf.inputs["Emission Strength"].default_value = 0.0

        if is_glass:
            mat.blend_method = "BLEND"
            mat.use_backface_culling = False
        elif uses_alpha_cutout:
            mat.blend_method = "CLIP"
            if hasattr(mat, "alpha_threshold"):
                mat.alpha_threshold = 0.42
            mat.use_backface_culling = False
        else:
            mat.blend_method = "OPAQUE"
            mat.use_backface_culling = not force_double_sided

    return has_any_alpha


def carve_warehouse_bay_doors(obj):
    """Carves clean 3.2m wide x 3.2m tall bay doorway openings at front (-Y) and rear (+Y) ends."""
    mn, mx = compute_bounds(obj)
    cx = (mn.x + mx.x) * 0.5
    door_half_w = 1.65
    door_max_z = mn.z + 3.25
    y_margin = 1.2

    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.faces.ensure_lookup_table()
    to_delete = []
    for f in bm.faces:
        c = f.calc_center_median()
        if abs(c.x - cx) <= door_half_w and c.z <= door_max_z and c.z >= mn.z + 0.08:
            if c.y <= mn.y + y_margin or c.y >= mx.y - y_margin:
                # Only delete vertical wall faces, keep floor faces
                if abs(f.normal.z) < 0.65:
                    to_delete.append(f)
    if to_delete:
        bmesh.ops.delete(bm, geom=to_delete, context="FACES")
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.update()


def add_threshold_ramps_and_skirt(obj, openings, floor_z, mn, mx):
    """Adds a recessed -0.45m foundation plinth and walkable entry ramps at raised doorways."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)

    mat = bpy.data.materials.get("FoundationPlinthMat")
    if not mat:
        mat = bpy.data.materials.new("FoundationPlinthMat")
        mat.use_nodes = True
        bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
        bsdf.inputs["Base Color"].default_value = (0.24, 0.23, 0.22, 1.0)
        bsdf.inputs["Roughness"].default_value = 0.92
    if "FoundationPlinthMat" not in [m.name for m in obj.data.materials if m]:
        obj.data.materials.append(mat)
    mat_idx = [i for i, m in enumerate(obj.data.materials) if m and m.name == "FoundationPlinthMat"][0]

    # 1. Foundation skirt from z = -1.35 to +0.05 across footprint (inset slightly 0.08m)
    # Deep skirt prevents floating corners on gently sloped terrain-following lots.
    w = max(1.0, (mx.x - mn.x) - 0.16)
    d = max(1.0, (mx.y - mn.y) - 0.16)
    cx = (mn.x + mx.x) * 0.5
    cy = (mn.y + mx.y) * 0.5
    skirt_m = Matrix.Translation(Vector((cx, cy, -0.65))) @ Matrix.Diagonal(Vector((w, d, 1.40, 1.0)))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=skirt_m)
    vset = set(res["verts"])
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx

    # 2. Entry step ramps for raised doorways (floor_z > 0.20m)
    if floor_z > 0.20:
        ramp_h = floor_z + 0.02
        ramp_run = clamp(ramp_h * 2.2, 0.95, 2.2)
        ramp_ang = math.atan2(ramp_h, ramp_run)
        ramp_len = math.hypot(ramp_run, ramp_h)
        for op in openings:
            if op["kind"] != "door":
                continue
            bx, by, bz = op["_blender_pos"]
            nx, ny = op["_blender_out_normal"]
            rw = clamp(op["width"] * 0.92, 1.15, 2.8)
            yaw_b = math.atan2(ny, nx)  # +X aligned to outward normal
            # Center of wedge ramp slightly outside threshold
            mid_x = bx + nx * (ramp_run * 0.50)
            mid_y = by + ny * (ramp_run * 0.50)
            rot_z = Matrix.Rotation(yaw_b, 4, "Z")
            # Build stepped wedge slab from z=-0.05 outside up to z=floor_z at threshold
            steps_n = 4
            for si in range(steps_n):
                frac = (si + 1) / float(steps_n)
                step_h = ramp_h * frac + 0.08
                step_depth = ramp_run / float(steps_n) + 0.08
                off_out = ramp_run * (1.0 - (si + 0.5) / float(steps_n))
                sx = bx + nx * off_out
                sy = by + ny * off_out
                sz_c = (ramp_h * frac) * 0.5 - 0.04
                sm = (
                    Matrix.Translation(Vector((sx, sy, sz_c)))
                    @ rot_z
                    @ Matrix.Diagonal(Vector((step_depth, rw, step_h, 1.0)))
                )
                r2 = bmesh.ops.create_cube(bm, size=1.0, matrix=sm)
                vs2 = set(r2["verts"])
                for f in bm.faces:
                    if all(v in vs2 for v in f.verts):
                        f.material_index = mat_idx

    bm.normal_update()
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.update()


def clamp(v, lo, hi):
    return max(lo, min(hi, v))


def scan_walkable_and_openings(obj):
    mn, mx = compute_bounds(obj)
    sz = mx - mn

    # 1. Sample interior floor points
    grid_n = 11
    walkable_pts = []
    floor_zs = []
    for iy in range(grid_n):
        for ix in range(grid_n):
            px = mn.x + (0.14 + 0.72 * (ix / (grid_n - 1))) * sz.x
            py = mn.y + (0.14 + 0.72 * (iy / (grid_n - 1))) * sz.y
            hit_loc = None
            for z_start in (1.45, 0.95):
                ok, loc, norm, _ = obj.ray_cast(Vector((px, py, z_start)), Vector((0, 0, -1)), distance=z_start + 0.35)
                if ok and abs(norm.z) > 0.65 and loc.z <= 1.25:
                    hit_loc = loc
                    break
            if hit_loc is None:
                continue
            ok_up, loc_up, _, _ = obj.ray_cast(Vector((px, py, hit_loc.z + 0.22)), Vector((0, 0, 1)), distance=14.0)
            headroom = (loc_up.z - hit_loc.z) if ok_up else 10.0
            if headroom >= 2.0:
                walkable_pts.append(Vector((px, py, hit_loc.z)))
                floor_zs.append(hit_loc.z)

    if len(walkable_pts) < 6:
        return [], [], 0.0, (mn, mx)

    floor_zs.sort()
    floor_z = floor_zs[len(floor_zs) // 2]

    # Filter walkable points to ground-floor level (+/- 0.35m of median)
    ground_pts = [p for p in walkable_pts if abs(p.z - floor_z) <= 0.38]
    if not ground_pts:
        ground_pts = walkable_pts

    # 2. Scan perimeter sides (+Y, -Y, +X, -X) for Doorways & Windows
    openings = []
    probe_step = 0.24
    z_knee = floor_z + 0.42
    z_chest = floor_z + 1.22
    z_win = floor_z + 1.48

    sides = [
        ("S", (0.0, -1.0), mn.y - 1.2, sz.y * 0.65, "X"),
        ("N", (0.0, 1.0), mx.y + 1.2, sz.y * 0.65, "X"),
        ("W", (-1.0, 0.0), mn.x - 1.2, sz.x * 0.65, "Y"),
        ("E", (1.0, 0.0), mx.x + 1.2, sz.x * 0.65, "Y"),
    ]

    for side_name, out_n, fixed_coord, probe_depth, sweep_axis in sides:
        lo = (mn.x + 0.45) if sweep_axis == "X" else (mn.y + 0.45)
        hi = (mx.x - 0.45) if sweep_axis == "X" else (mx.y - 0.45)
        in_dir = Vector((-out_n[0], -out_n[1], 0.0))

        u = lo
        door_spans = []
        win_spans = []
        cur_door = []
        cur_win = []

        while u <= hi:
            # Find nearest ground walkable point along/near this slice
            p_base = Vector((u, fixed_coord, 0.0)) if sweep_axis == "X" else Vector((fixed_coord, u, 0.0))

            # Raycast inward at knee, chest, and window heights
            k_hit, k_loc, _, _ = obj.ray_cast(Vector((p_base.x, p_base.y, z_knee)), in_dir, distance=probe_depth)
            c_hit, c_loc, _, _ = obj.ray_cast(Vector((p_base.x, p_base.y, z_chest)), in_dir, distance=probe_depth)
            w_hit, w_loc, _, _ = obj.ray_cast(Vector((p_base.x, p_base.y, z_win)), in_dir, distance=probe_depth)

            # Check if there is an interior floor point behind this probe within 4.5m lateral
            has_floor_behind = any(
                abs((gp.x if sweep_axis == "X" else gp.y) - u) < 1.2
                and ((gp.y if sweep_axis == "X" else gp.x) - fixed_coord) * (-out_n[1] if sweep_axis == "X" else -out_n[0]) > 1.3
                for gp in ground_pts
            )

            # Measure outer wall line along this ray by checking adjacent hits or first hit depth
            k_dist = (k_loc - Vector((p_base.x, p_base.y, z_knee))).length if k_hit else 99.0
            c_dist = (c_loc - Vector((p_base.x, p_base.y, z_chest))).length if c_hit else 99.0
            w_dist = (w_loc - Vector((p_base.x, p_base.y, z_win))).length if w_hit else 99.0

            # Doorway: both knee & chest penetrate significantly deeper than outer wall (>2.6m) into floor zone
            is_door = has_floor_behind and k_dist > 2.45 and c_dist > 2.45
            # Window: knee hits outer wall (<2.25m) while window height penetrates deeper (>k_dist + 0.85m)
            is_win = has_floor_behind and (not is_door) and k_dist < 2.35 and w_dist > k_dist + 0.85

            if is_door:
                cur_door.append((u, min(k_dist, c_dist)))
            else:
                if cur_door:
                    door_spans.append(cur_door)
                    cur_door = []

            if is_win:
                cur_win.append((u, k_dist))
            else:
                if cur_win:
                    win_spans.append(cur_win)
                    cur_win = []

            u += probe_step

        if cur_door:
            door_spans.append(cur_door)
        if cur_win:
            win_spans.append(cur_win)

        # Estimate outer wall coordinate on this side using wall hits
        wall_depths = []
        u_w = lo
        while u_w <= hi:
            pb = Vector((u_w, fixed_coord, 0.0)) if sweep_axis == "X" else Vector((fixed_coord, u_w, 0.0))
            kh, kl, _, _ = obj.ray_cast(Vector((pb.x, pb.y, z_knee)), in_dir, distance=probe_depth)
            if kh:
                wall_depths.append((kl - Vector((pb.x, pb.y, z_knee))).length)
            u_w += 0.35
        wall_depths.sort()
        outer_wall_d = wall_depths[max(0, int(len(wall_depths) * 0.25))] if wall_depths else 1.3

        def _ray_clear(bx_c, by_c, out_vec):
            in_vec = Vector((-out_vec[0], -out_vec[1], 0.0))
            out_w = Vector((out_vec[0], out_vec[1], 0.0))
            lat_vec = Vector((-out_vec[1], out_vec[0], 0.0))
            # Check effective threshold/porch step height (<= 0.28m step; never mistake a window knee-wall for a floor step!)
            step_z = floor_z
            for step_off in (0.0, 0.55, 1.15):
                f_hit, f_loc, _, _ = obj.ray_cast(
                    Vector((bx_c, by_c, floor_z + 1.25)) + out_w * step_off,
                    Vector((0.0, 0.0, -1.0)),
                    distance=1.55,
                )
                if f_hit and f_loc.z > step_z and f_loc.z <= floor_z + 0.28:
                    step_z = f_loc.z
            # Dense 7.4cm vertical grid across capsule body width (±0.34m) rejects slatted/boarded openings.
            z_samples = [step_z + 0.34 + 0.074 * zi for zi in range(21)]
            for lat_off in (-0.34, -0.28, -0.22, -0.16, -0.10, -0.04, 0.0, 0.04, 0.10, 0.16, 0.22, 0.28, 0.34):
                for z_chk in z_samples:
                    p_start = Vector((bx_c, by_c, z_chk)) + out_w * 1.40 + lat_vec * lat_off
                    hit, _, _, _ = obj.ray_cast(p_start, in_vec, distance=2.75)
                    if hit:
                        return False
                    p_rev = Vector((bx_c, by_c, z_chk)) - out_w * 1.35 + lat_vec * lat_off
                    hit_r, _, _, _ = obj.ray_cast(p_rev, out_w, distance=2.75)
                    if hit_r:
                        return False
            return any(
                math.hypot(gp.x - (bx_c - out_vec[0] * 1.25), gp.y - (by_c - out_vec[1] * 1.25)) < 2.35
                for gp in ground_pts
            )

        def _find_clear_u(u_lo, u_hi, out_vec):
            u_mid_c = (u_lo + u_hi) * 0.5
            cands = [u_mid_c]
            steps_c = max(4, int((u_hi - u_lo) / 0.05))
            for k in range(steps_c + 1):
                cands.append(u_lo + (u_hi - u_lo) * (float(k) / float(steps_c)))
            cands.sort(key=lambda val: abs(val - u_mid_c))
            for uc in cands:
                bx_t = uc if sweep_axis == "X" else (fixed_coord - out_n[0] * outer_wall_d)
                by_t = (fixed_coord - out_n[1] * outer_wall_d) if sweep_axis == "X" else uc
                if _ray_clear(bx_t, by_t, out_vec):
                    return uc
            return None

        def record_span(span, kind):
            width = (span[-1][0] - span[0][0]) + probe_step * 0.8
            if kind == "door" and not (0.80 <= width <= 4.2):
                return
            if kind == "window" and not (0.55 <= width <= 3.6):
                return
            u_mid = (span[0][0] + span[-1][0]) * 0.5
            if kind == "door":
                u_best = _find_clear_u(span[0][0], span[-1][0], out_n)
                if u_best is None:
                    return
                u_mid = u_best
            # Place opening right at outer wall line
            bx = u_mid if sweep_axis == "X" else (fixed_coord - out_n[0] * outer_wall_d)
            by = (fixed_coord - out_n[1] * outer_wall_d) if sweep_axis == "X" else u_mid
            bz = floor_z if kind == "door" else (floor_z + 0.95)
            # Godot conversion: (bx, bz, -by), outward normal (out_n[0], -out_n[1])
            gx, gy, gz = bx, bz, -by
            yaw = math.atan2(out_n[0], -out_n[1])
            openings.append({
                "id": f"op_{len(openings)}",
                "kind": kind,
                "local_pos": [round(gx, 3), round(gy, 3), round(gz, 3)],
                "yaw": round(yaw, 4),
                "width": round(min(width, 2.8 if kind == "door" else 2.2), 3),
                "height": 2.25 if kind == "door" else 1.25,
                "_blender_pos": (bx, by, bz),
                "_blender_out_normal": out_n,
            })

        for sp in door_spans:
            record_span(sp, "door")
        for sp in win_spans:
            record_span(sp, "window")

    # Limit to top 8 openings (prioritizing doors first)
    doors = [o for o in openings if o["kind"] == "door"][:4]
    wins = [o for o in openings if o["kind"] == "window"][:4]
    openings = doors + wins

    return ground_pts, openings, floor_z, (mn, mx)


def _nudge_cut_away_from_openings(cut_val, open_coords, lo, hi, min_clear=0.52):
    """Shifts an architectural bisect coordinate slightly away from doorway/window centers."""
    for ov in open_coords:
        if abs(cut_val - ov) < min_clear:
            cand_hi = ov + min_clear
            cand_lo = ov - min_clear
            if cand_hi <= hi - 0.65 and all(abs(cand_hi - o2) >= min_clear * 0.85 for o2 in open_coords):
                return cand_hi
            if cand_lo >= lo + 0.65 and all(abs(cand_lo - o2) >= min_clear * 0.85 for o2 in open_coords):
                return cand_lo
    return clamp(cut_val, lo + 0.60, hi - 0.60)


def _infer_building_material_kind(spec):
    if "material_kind" in spec:
        return spec["material_kind"]
    bid = spec.get("id", "").lower()
    if any(k in bid for k in ("cabin", "wooden", "shed", "garden", "shanty", "barn", "western_house")):
        return "wood"
    if any(k in bid for k in ("arab", "western_bank", "brick", "squad", "abandoned")):
        return "brick"
    if any(k in bid for k in ("warehouse", "metal")):
        return "metal"
    return "concrete"


def partition_building_into_pieces(main_obj, spec, floor_z, openings, mn, mx):
    """
    Pre-fractures main_obj via clean architectural bmesh plane bisections into
    10..28 structural pieces (piece 0 = indestructible foundation + walkable ground floor;
    pieces 1..N-1 = load-bearing ground walls, non-support wall panels, upper floors, roofs)
    and computes the structural support graph for cascading collapse.
    """
    stories = max(1, int(spec.get("stories", 1)))
    mat_kind = _infer_building_material_kind(spec)
    sz = mx - mn

    bm = bmesh.new()
    bm.from_mesh(main_obj.data)
    piece_layer = bm.faces.layers.int.get("piece_id") or bm.faces.layers.int.new("piece_id")
    bm.faces.ensure_lookup_table()

    found_mat_idx = -1
    for idx, m in enumerate(main_obj.data.materials):
        if m and m.name == "FoundationPlinthMat":
            found_mat_idx = idx
            break

    # 1. Architectural cut planes
    z_floor_top = floor_z + 0.16
    span_above_floor = max(1.6, mx.z - floor_z)
    z_roof = mx.z - max(0.88, span_above_floor * (0.26 if stories == 1 else 0.18))
    story_cuts = []
    if stories >= 2:
        usable_h = max(2.0, z_roof - floor_z)
        for st in range(1, stories):
            story_cuts.append(floor_z + usable_h * (float(st) / float(stories)))

    open_x = [op["_blender_pos"][0] for op in openings]
    open_y = [op["_blender_pos"][1] for op in openings]

    x_cuts = []
    if sz.x >= 5.6:
        x_cuts = [
            _nudge_cut_away_from_openings(mn.x + sz.x * 0.34, open_x, mn.x, mx.x),
            _nudge_cut_away_from_openings(mn.x + sz.x * 0.66, open_x, mn.x, mx.x),
        ]
    elif sz.x >= 3.0:
        x_cuts = [_nudge_cut_away_from_openings((mn.x + mx.x) * 0.5, open_x, mn.x, mx.x)]

    y_cuts = []
    if sz.y >= 5.6:
        y_cuts = [
            _nudge_cut_away_from_openings(mn.y + sz.y * 0.34, open_y, mn.y, mx.y),
            _nudge_cut_away_from_openings(mn.y + sz.y * 0.66, open_y, mn.y, mx.y),
        ]
    elif sz.y >= 3.0:
        y_cuts = [_nudge_cut_away_from_openings((mn.y + mx.y) * 0.5, open_y, mn.y, mx.y)]

    x_mid = (mn.x + mx.x) * 0.5
    y_mid = (mn.y + mx.y) * 0.5

    # Bisect only non-foundation geometry along Z, then X, then Y
    bisect_planes = [(Vector((0.0, 0.0, z_floor_top)), Vector((0.0, 0.0, 1.0)))]
    for zc in story_cuts:
        bisect_planes.append((Vector((0.0, 0.0, zc)), Vector((0.0, 0.0, 1.0))))
    bisect_planes.append((Vector((0.0, 0.0, z_roof)), Vector((0.0, 0.0, 1.0))))
    for xc in x_cuts:
        bisect_planes.append((Vector((xc, 0.0, 0.0)), Vector((1.0, 0.0, 0.0))))
    for yc in y_cuts:
        bisect_planes.append((Vector((0.0, yc, 0.0)), Vector((0.0, 1.0, 0.0))))

    for p_co, p_no in bisect_planes:
        bm.faces.ensure_lookup_table()
        sub_faces = [f for f in bm.faces if f.material_index != found_mat_idx]
        if not sub_faces:
            continue
        sub_edges = list({e for f in sub_faces for e in f.edges})
        sub_verts = list({v for f in sub_faces for v in f.verts})
        bmesh.ops.bisect_plane(bm, geom=sub_faces + sub_edges + sub_verts, dist=0.0005, plane_co=p_co, plane_no=p_no)

    bm.faces.ensure_lookup_table()

    # 2. Bucket faces into structural cells
    # Cell key: (kind, story_idx, qx, qy)
    cells = {}
    for f in bm.faces:
        c = f.calc_center_median()
        if f.material_index == found_mat_idx or (c.z <= floor_z + 0.18 and abs(f.normal.z) > 0.70 and c.z >= floor_z - 0.35):
            ck = ("FOUNDATION", 0, 0, 0)
        elif c.z >= z_roof - 0.02:
            rx = 0 if c.x <= x_mid else 1
            ry = 0 if c.y <= y_mid else 1
            ck = ("ROOF", stories, rx, ry)
        else:
            st = 0
            for si, zc in enumerate(story_cuts):
                if c.z >= zc - 0.02:
                    st = si + 1
            # Upper story floor slabs (between story st-1 and st)
            is_upper_floor = False
            if st >= 1 and abs(f.normal.z) > 0.72:
                for zc in story_cuts:
                    if abs(c.z - zc) <= 0.25:
                        is_upper_floor = True
                        break
            if is_upper_floor:
                ck = ("FLOOR", st, 0 if c.x <= x_mid else 1, 0)
            elif stories >= 2:
                # 2x2 structural bays per story to stay cleanly within 28 total pieces
                ck = ("WALL", st, 0 if c.x <= x_mid else 1, 0 if c.y <= y_mid else 1)
            else:
                ix = sum(1 for xc in x_cuts if c.x > xc)
                iy = sum(1 for yc in y_cuts if c.y > yc)
                ck = ("WALL", 0, ix, iy)
        cells.setdefault(ck, []).append(f)

    # Ensure foundation cell exists
    if ("FOUNDATION", 0, 0, 0) not in cells:
        cells[("FOUNDATION", 0, 0, 0)] = []

    def cell_centroid(flist):
        if not flist:
            return Vector((0.0, 0.0, 0.0))
        acc = Vector((0.0, 0.0, 0.0))
        for fl in flist:
            acc += fl.calc_center_median()
        return acc / float(len(flist))

    # 3. Merge tiny slivers (< 14 faces) or cap total pieces <= 28
    def merge_smallest(min_faces=14, max_cells=28):
        while True:
            non_found = [k for k in cells.keys() if k[0] != "FOUNDATION"]
            if not non_found:
                break
            small = [k for k in non_found if len(cells[k]) < min_faces]
            if not small and len(cells) <= max_cells:
                break
            if len(non_found) <= 4:
                break
            victim = min(small if small else non_found, key=lambda k: len(cells[k]))
            v_ctr = cell_centroid(cells[victim])
            # Prefer merging with same kind & story first
            same_grp = [k for k in non_found if k != victim and k[0] == victim[0] and k[1] == victim[1]]
            cands = same_grp if same_grp else [k for k in non_found if k != victim]
            if not cands:
                break
            partner = min(cands, key=lambda k: (cell_centroid(cells[k]) - v_ctr).length)
            cells[partner].extend(cells[victim])
            del cells[victim]

    merge_smallest(min_faces=14, max_cells=28)

    # 4. Order pieces deterministically: piece 0 = FOUNDATION, then walls (story asc), floors, roofs
    ordered_keys = [("FOUNDATION", 0, 0, 0)]
    rest_keys = [k for k in cells.keys() if k[0] != "FOUNDATION"]
    kind_rank = {"WALL": 0, "FLOOR": 1, "ROOF": 2}
    rest_keys.sort(key=lambda k: (k[1], kind_rank.get(k[0], 3), k[2], k[3]))
    ordered_keys.extend(rest_keys[:46])

    # Compute piece metadata & roles
    raw_pieces = []
    for pid, ck in enumerate(ordered_keys):
        flist = cells[ck]
        if not flist and pid > 0:
            continue
        for f in flist:
            f[piece_layer] = pid

        if flist:
            pts = [v.co for f in flist for v in f.verts]
            pmn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
            pmx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
        else:
            pmn = Vector((mn.x, mn.y, mn.z))
            pmx = Vector((mx.x, mx.y, floor_z))

        ctr = (pmn + pmx) * 0.5
        psz = pmx - pmn
        ckind, cst = ck[0], ck[1]
        is_ground_sup = False
        role = "wall"
        destructible = True
        if ckind == "FOUNDATION":
            role = "foundation"
            is_ground_sup = True
            destructible = False
        elif ckind == "ROOF":
            role = "roof"
        elif ckind == "FLOOR":
            role = "floor"
        elif cst == 0 and pmn.z <= floor_z + 0.65 and psz.z >= 1.05:
            role = "support_wall"
            is_ground_sup = True
        else:
            role = "wall"

        raw_pieces.append({
            "piece_id": pid,
            "ck": ck,
            "role": role,
            "story": cst,
            "is_ground_support": is_ground_sup,
            "destructible": destructible,
            "material_kind": mat_kind,
            "b_mn": pmn,
            "b_mx": pmx,
            "b_ctr": ctr,
            "face_count": len(flist),
        })

    # Ensure at least 3 ground-floor walls act as ground supports if any wall pieces exist
    ground_sups = [p for p in raw_pieces if p["piece_id"] > 0 and p["is_ground_support"]]
    if len(ground_sups) < 3:
        st0_walls = [p for p in raw_pieces if p["piece_id"] > 0 and p["story"] == 0 and not p["is_ground_support"]]
        st0_walls.sort(key=lambda p: p["face_count"], reverse=True)
        for p in st0_walls[: (3 - len(ground_sups))]:
            p["is_ground_support"] = True
            p["role"] = "support_wall"

    # 5. Build support graph (support_parents) & HP values
    hp_mult = {"wood": 0.85, "brick": 1.05, "concrete": 1.25, "metal": 1.15}.get(mat_kind, 1.0)
    pieces_manifest = []
    for p in raw_pieces:
        pid = p["piece_id"]
        pmn, pmx, ctr = p["b_mn"], p["b_mx"], p["b_ctr"]
        psz = pmx - pmn
        area_est = clamp(max(psz.x, 0.5) * max(psz.z, 0.5) + max(psz.y, 0.5) * max(psz.z, 0.5), 4.0, 28.0)

        if not p["destructible"]:
            max_hp = 99999.0
            parents = []
        elif p["is_ground_support"]:
            max_hp = round((195.0 + area_est * 5.0) * hp_mult, 1)
            parents = [0]
        else:
            base_hp = 125.0 if p["role"] == "roof" else (140.0 if p["role"] == "floor" else 105.0)
            max_hp = round((base_hp + area_est * 3.2) * hp_mult, 1)
            parents = []
            for q in raw_pieces:
                if q["piece_id"] == pid or q["piece_id"] == 0:
                    continue
                if q["story"] >= p["story"] and p["role"] != "roof":
                    continue
                if p["role"] == "roof" and q["role"] == "roof":
                    continue
                qmn, qmx = q["b_mn"], q["b_mx"]
                if qmx.z >= pmn.z - 0.55 and q["b_ctr"].z < ctr.z - 0.45:
                    # Tight XY AABB overlap (0.24m tolerance) so unsupported wings/corners collapse locally
                    ov_x = (pmn.x - 0.24 <= qmx.x) and (pmx.x + 0.24 >= qmn.x)
                    ov_y = (pmn.y - 0.24 <= qmx.y) and (pmx.y + 0.24 >= qmn.y)
                    if ov_x and ov_y:
                        parents.append(q["piece_id"])
            if not parents:
                lower = [q for q in raw_pieces if q["piece_id"] > 0 and q["b_ctr"].z < ctr.z - 0.05]
                if not lower:
                    lower = [q for q in raw_pieces if q["piece_id"] > 0 and q["is_ground_support"]]
                if lower:
                    nearest_q = min(lower, key=lambda q: (q["b_ctr"] - ctr).length)
                    parents.append(nearest_q["piece_id"])
                else:
                    parents = [0]

        # Convert Blender (x, y, z) -> Godot (x, z, -y)
        g_ctr = [round(ctr.x, 3), round(ctr.z, 3), round(-ctr.y, 3)]
        g_ext = [
            round(max(0.18, psz.x * 0.5), 3),
            round(max(0.18, psz.z * 0.5), 3),
            round(max(0.18, psz.y * 0.5), 3),
        ]
        pieces_manifest.append({
            "piece_id": pid,
            "role": p["role"],
            "story": p["story"],
            "is_ground_support": p["is_ground_support"],
            "destructible": p["destructible"],
            "material_kind": mat_kind,
            "max_hp": max_hp,
            "local_center": g_ctr,
            "half_extents": g_ext,
            "support_parents": parents,
        })

    bm.normal_update()
    bm.to_mesh(main_obj.data)
    bm.free()
    if main_obj.data.uv_layers:
        main_obj.data.uv_layers.active_index = 0
    main_obj.data.update()
    return pieces_manifest


def _linear_to_srgb_u8(c_lin):
    c = clamp(float(c_lin), 0.0, 1.0)
    if c <= 0.0031308:
        s = c * 12.92
    else:
        s = 1.055 * (c ** (1.0 / 2.4)) - 0.055
    return clamp(s, 0.0, 1.0)


def _sample_image_topdown_rgba(img, w_out, h_out):
    """Returns top-down float32 RGBA (h_out, w_out, 4) from a Blender Image."""
    if not img or img.size[0] == 0 or img.size[1] == 0:
        return None
    dup = img.copy()
    try:
        if dup.size[0] != w_out or dup.size[1] != h_out:
            dup.scale(w_out, h_out)
        arr = np.array(dup.pixels[:], dtype=np.float32).reshape((h_out, w_out, 4))
        # Blender stores bottom-to-top; flip to top-down to match glTF/Godot UV orientation
        arr = arr[::-1, :, :].copy()
    finally:
        bpy.data.images.remove(dup)
    return arr


def consolidate_materials_to_atlas(main_obj, bid):
    """
    Packs all opaque materials on main_obj into at most 1 texture-atlased PBR material
    (plus at most 1 cutout material if alpha cutout is used) and encodes UV2:
      UV2.x = (piece_id + 0.5) / 64.0
      UV2.y = 1.0 - ((tile_id + 0.5) / 64.0)  # flipped for glTF V convention
    Returns (atlas_cols, atlas_rows, atlas_pad_uv, has_cutout).
    """
    bm = bmesh.new()
    bm.from_mesh(main_obj.data)
    piece_layer = bm.faces.layers.int.get("piece_id") or bm.faces.layers.int.new("piece_id")
    bm.faces.ensure_lookup_table()
    piece_layer = bm.faces.layers.int.get("piece_id")
    if not bm.loops.layers.uv:
        bm.loops.layers.uv.new("UVMap")
    uv1 = bm.loops.layers.uv[0]
    if len(bm.loops.layers.uv) > 1:
        extra_uvs = list(bm.loops.layers.uv)[1:]
        for f in bm.faces:
            # If UV0 is unmapped (0,0) on a submesh that used a differently-named UV layer, rescue it before stripping
            has_uv0 = any(l[uv1].uv.length_squared > 1e-8 for l in f.loops)
            if not has_uv0:
                for alt_uv in extra_uvs:
                    if any(l[alt_uv].uv.length_squared > 1e-8 for l in f.loops):
                        for l in f.loops:
                            l[uv1].uv = l[alt_uv].uv.copy()
                        break
        while len(bm.loops.layers.uv) > 1:
            bm.loops.layers.uv.remove(bm.loops.layers.uv[-1])
    uv2 = bm.loops.layers.uv.new("UV2")

    mats = list(main_obj.data.materials)
    opaque_slots = []
    cutout_slots = []

    for midx, mat in enumerate(mats):
        if not mat:
            opaque_slots.append((midx, None, (0.65, 0.65, 0.65, 1.0), False))
            continue
        is_cutout = (mat.blend_method == "CLIP")
        img = None
        tint = (1.0, 1.0, 1.0, 1.0)
        if mat.use_nodes:
            bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if bsdf:
                bc = bsdf.inputs["Base Color"]
                if bc.is_linked and bc.links[0].from_node.type == "TEX_IMAGE":
                    img = bc.links[0].from_node.image
                else:
                    dv = bc.default_value
                    tint = (_linear_to_srgb_u8(dv[0]), _linear_to_srgb_u8(dv[1]), _linear_to_srgb_u8(dv[2]), 1.0)
        if is_cutout:
            cutout_slots.append(midx)
        else:
            opaque_slots.append((midx, img, tint, False))

    # Deduplicate identical images / solid colors into atlas tiles
    tile_entries = []
    slot_to_tile = {}
    dedup_key_to_tile = {}

    for midx, img, tint, _ in opaque_slots:
        if img is not None and img.size[0] > 0 and img.size[1] > 0:
            key = ("IMG", img.name)
        else:
            key = ("COL", tuple(round(c, 3) for c in tint))
        if key not in dedup_key_to_tile:
            tid = len(tile_entries)
            dedup_key_to_tile[key] = tid
            tile_entries.append((img, tint))
        slot_to_tile[midx] = dedup_key_to_tile[key]

    n_tiles = max(1, len(tile_entries))
    if n_tiles == 1:
        cols, rows = 1, 1
        tex_w, tex_h = 512, 512
        pad_uv = 0.0
    elif n_tiles <= 4:
        cols, rows = 2, 2
        tex_w, tex_h = 512, 512
        pad_uv = 1.0 / 32.0
    elif n_tiles <= 8:
        cols, rows = 4, 2
        tex_w, tex_h = 1024, 512
        pad_uv = 1.0 / 32.0
    elif n_tiles <= 16:
        cols, rows = 4, 4
        tex_w, tex_h = 1024, 1024
        pad_uv = 1.0 / 32.0
    elif n_tiles <= 32:
        cols, rows = 8, 4
        tex_w, tex_h = 1024, 1024
        pad_uv = 1.0 / 32.0
    else:
        cols, rows = 8, 8
        tex_w, tex_h = 1024, 1024
        pad_uv = 1.0 / 32.0

    # Build atlas image if >1 tiles or if single tile was solid color
    atlas_img = None
    if cols == 1 and rows == 1 and tile_entries[0][0] is not None:
        atlas_img = tile_entries[0][0]
        if max(atlas_img.size[0], atlas_img.size[1]) > 512:
            sc = 512.0 / float(max(atlas_img.size[0], atlas_img.size[1]))
            atlas_img.scale(max(64, int(round(atlas_img.size[0] * sc))), max(64, int(round(atlas_img.size[1] * sc))))
        try:
            atlas_img.pack()
        except Exception:
            pass
    else:
        cell_w = tex_w // cols
        cell_h = tex_h // rows
        pad_x = (cell_w // 32) if cols > 1 else 0
        pad_y = (cell_h // 32) if rows > 1 else 0
        inner_w = cell_w - 2 * pad_x
        inner_h = cell_h - 2 * pad_y

        atlas_arr = np.ones((tex_h, tex_w, 4), dtype=np.float32)
        for tid, (src_img, tint) in enumerate(tile_entries):
            if tid >= cols * rows:
                break
            cx = tid % cols
            cy = tid // cols
            if src_img is not None:
                tile_rgba = _sample_image_topdown_rgba(src_img, inner_w, inner_h)
            else:
                tile_rgba = None
            if tile_rgba is None:
                tile_rgba = np.empty((inner_h, inner_w, 4), dtype=np.float32)
                tile_rgba[:, :, 0] = tint[0]
                tile_rgba[:, :, 1] = tint[1]
                tile_rgba[:, :, 2] = tint[2]
                tile_rgba[:, :, 3] = 1.0
            if pad_x > 0 or pad_y > 0:
                padded = np.pad(tile_rgba, ((pad_y, pad_y), (pad_x, pad_x), (0, 0)), mode="wrap")
            else:
                padded = tile_rgba
            y0 = cy * cell_h
            x0 = cx * cell_w
            atlas_arr[y0 : y0 + cell_h, x0 : x0 + cell_w, :] = padded

        # Flip back to Blender bottom-to-top storage
        atlas_arr = atlas_arr[::-1, :, :]
        atlas_img = bpy.data.images.new(f"{bid}_atlas", width=tex_w, height=tex_h, alpha=False)
        atlas_img.pixels.foreach_set(atlas_arr.ravel())
        atlas_img.pack()

    # Build unified OpaqueAtlasMat
    opaque_mat = bpy.data.materials.new(f"{bid}_OpaqueAtlas")
    opaque_mat.use_nodes = True
    nt = opaque_mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    tex_node = nt.nodes.new("ShaderNodeTexImage")
    tex_node.image = atlas_img
    nt.links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 0.85
    bsdf.inputs["Metallic"].default_value = 0.04
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = 0.22
    opaque_mat.blend_method = "OPAQUE"
    opaque_mat.use_backface_culling = False

    kept_cutout_mat = None
    if cutout_slots:
        kept_cutout_mat = mats[cutout_slots[0]]

    cutout_set = set(cutout_slots)
    for f in bm.faces:
        pid = f[piece_layer] if piece_layer else 0
        if f.material_index in cutout_set and kept_cutout_mat is not None:
            f.material_index = 1
            tid = 0
        else:
            tid = min(slot_to_tile.get(f.material_index, 0), cols * rows - 1)
            f.material_index = 0
        u2 = (float(pid) + 0.5) / 64.0
        v2 = 1.0 - ((float(tid) + 0.5) / 64.0)
        for loop in f.loops:
            loop[uv2].uv = (u2, v2)

    bm.normal_update()
    bm.to_mesh(main_obj.data)
    bm.free()
    if main_obj.data.uv_layers:
        main_obj.data.uv_layers.active_index = 0

    main_obj.data.materials.clear()
    main_obj.data.materials.append(opaque_mat)
    if kept_cutout_mat is not None:
        main_obj.data.materials.append(kept_cutout_mat)

    main_obj.data.update()
    return cols, rows, round(pad_uv, 6), (kept_cutout_mat is not None)


def process_building(spec, raw_index):
    slug = spec["raw_slug"]
    bid = spec["id"]
    if slug not in raw_index.get("buildings", {}):
        print(f"SKIP {bid}: raw slug {slug} missing")
        return None
    rec = raw_index["buildings"][slug]
    raw_path = os.path.join(WORKSPACE_DIR, rec["path"])
    if not os.path.exists(raw_path):
        print(f"SKIP {bid}: missing file {raw_path}")
        return None

    reset_scene()
    bpy.ops.import_scene.gltf(filepath=raw_path)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")

    excl = tuple(spec.get("exclude", ()))
    exact = spec.get("exact_names")
    glass_names = tuple(spec.get("glass_names", ("main_glass", "glass")))

    solid_meshes = []
    glass_meshes = []
    for o in list(bpy.data.objects):
        if o.type != "MESH":
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        nl = o.name.lower()
        if excl and any(ex in nl for ex in excl):
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        if exact is not None and o.name not in exact:
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        if any(gn in nl for gn in glass_names):
            glass_meshes.append(o)
        else:
            solid_meshes.append(o)

    if not solid_meshes:
        print(f"SKIP {bid}: no solid meshes kept")
        return None

    # Apply transforms cleanly
    for o in solid_meshes + glass_meshes:
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Join solid structural meshes
    bpy.ops.object.select_all(action="DESELECT")
    for o in solid_meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = solid_meshes[0]
    if len(solid_meshes) > 1:
        bpy.ops.object.join()
    main_obj = bpy.context.active_object
    main_obj.name = "BuildingStructure"

    glass_obj = None
    if glass_meshes:
        bpy.ops.object.select_all(action="DESELECT")
        for g in glass_meshes:
            g.select_set(True)
        bpy.context.view_layer.objects.active = glass_meshes[0]
        if len(glass_meshes) > 1:
            bpy.ops.object.join()
        glass_obj = bpy.context.active_object
        glass_obj.name = "NoCol_Glass"

    # Scale to human story height and cap excessive footprints
    mn, mx = compute_bounds(main_obj)
    sz = mx - mn
    sf = float(spec["target_h"]) / max(sz.z, 0.001)
    max_fp = float(spec.get("max_footprint", 24.0))
    xy_scale_mod = 1.0
    if max(sz.x * sf, sz.y * sf) > max_fp:
        xy_scale_mod = max_fp / max(sz.x * sf, sz.y * sf)

    scale_vec = Vector((sf * xy_scale_mod, sf * xy_scale_mod, sf))
    for o in ([main_obj, glass_obj] if glass_obj else [main_obj]):
        o.scale = (o.scale.x * scale_vec.x, o.scale.y * scale_vec.y, o.scale.z * scale_vec.z)
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

    # Ground at Z=0 and center X/Y at (0,0)
    mn, mx = compute_bounds(main_obj)
    shift = Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, mn.z))
    for o in ([main_obj, glass_obj] if glass_obj else [main_obj]):
        o.location -= shift
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    if spec.get("carve_bay_doors"):
        carve_warehouse_bay_doors(main_obj)

    # Decimate heavy meshes before scanning
    max_tris = int(spec.get("max_tris", 22000))
    if len(main_obj.data.polygons) > max_tris:
        ratio = max(0.10, float(max_tris) / float(len(main_obj.data.polygons)))
        mod = main_obj.modifiers.new("DecimateBldg", "DECIMATE")
        mod.decimate_type = "COLLAPSE"
        mod.ratio = ratio
        mod.use_collapse_triangulate = True
        bpy.context.view_layer.objects.active = main_obj
        bpy.ops.object.modifier_apply(modifier=mod.name)

    # Audit walkable floor & perimeter doorway/window openings
    walk_pts, openings, floor_z, (mn, mx) = scan_walkable_and_openings(main_obj)
    doors = [o for o in openings if o["kind"] == "door"]
    if len(walk_pts) < 6 or len(doors) < 1:
        print(f"REJECT {bid}: walk={len(walk_pts)} doors={len(doors)} (failed walkability audit)")
        return None

    # Add foundation skirt & smooth porch ramps for raised doorsteps
    add_threshold_ramps_and_skirt(main_obj, openings, floor_z, mn, mx)

    # Compress textures & detect true cutout materials first
    has_alpha = compress_images_and_sanitize_materials(max_tex_dim=512, force_double_sided=True)

    # Structural pre-fracture into 10..28 architectural pieces + support graph
    pieces_manifest = partition_building_into_pieces(main_obj, spec, floor_z, openings, mn, mx)

    # Consolidate opaque materials into 1 atlased draw call + UV2 piece/tile tags
    atlas_cols, atlas_rows, atlas_pad_uv, has_cutout = consolidate_materials_to_atlas(main_obj, bid)
    mat_kind = _infer_building_material_kind(spec)

    # Purge unused materials/images before export so GLB stays compact for Iris Xe
    used_mats = set(m.name for m in main_obj.data.materials if m)
    if glass_obj:
        used_mats.update(m.name for m in glass_obj.data.materials if m)
    for m in list(bpy.data.materials):
        if m.name not in used_mats:
            bpy.data.materials.remove(m, do_unlink=True)
    used_imgs = set()
    for m in bpy.data.materials:
        if m and m.use_nodes:
            for n in m.node_tree.nodes:
                if n.type == "TEX_IMAGE" and n.image:
                    used_imgs.add(n.image.name)
    for im in list(bpy.data.images):
        if im.name not in used_imgs:
            bpy.data.images.remove(im, do_unlink=True)

    if glass_obj and glass_obj.data:
        bm_g = bmesh.new()
        bm_g.from_mesh(glass_obj.data)
        if not bm_g.loops.layers.uv:
            bm_g.loops.layers.uv.new("UVMap")
        if len(bm_g.loops.layers.uv) < 2:
            uv2_g = bm_g.loops.layers.uv.new("UV2")
            for f in bm_g.faces:
                for lp in f.loops:
                    lp[uv2_g].uv = (0.5 / 64.0, 1.0 - 0.5 / 64.0)
        bm_g.to_mesh(glass_obj.data)
        bm_g.free()
        glass_obj.data.update()

    # Export GLB
    out_glb = f"{bid}.glb"
    out_path = os.path.join(OUT_BUILDINGS_DIR, out_glb)
    bpy.ops.object.select_all(action="DESELECT")
    main_obj.select_set(True)
    if glass_obj:
        glass_obj.select_set(True)
    bpy.context.view_layer.objects.active = main_obj
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_attributes=True,
        export_image_format="AUTO" if has_cutout else "JPEG",
        export_image_quality=82,
    )

    mn_f, mx_f = compute_bounds(main_obj)
    fsz = mx_f - mn_f
    file_kb = os.path.getsize(out_path) // 1024

    # Convert interior walkable points & safe bounds to Godot coordinates (gx=bx, gy=bz, gz=-by)
    godot_walk_pts = [[round(p.x, 3), round(p.z, 3), round(-p.y, 3)] for p in walk_pts[:12]]
    clean_openings = []
    for op in openings:
        clean_openings.append({
            "id": op["id"],
            "kind": op["kind"],
            "local_pos": op["local_pos"],
            "yaw": op["yaw"],
            "width": op["width"],
            "height": op["height"],
        })

    # Interior safe AABB (inset slightly from outer walls)
    half_x = round(fsz.x * 0.5, 3)
    half_z = round(fsz.y * 0.5, 3)
    safe_bounds = {
        "min": [round(-half_x * 0.84, 3), round(max(0.0, floor_z - 0.15), 3), round(-half_z * 0.84, 3)],
        "max": [round(half_x * 0.84, 3), round(mx_f.z - 0.2, 3), round(half_z * 0.84, 3)],
    }

    print(
        f"✓ {bid:24s} | {file_kb:4d}KB | tris={len(main_obj.data.polygons):5d} | "
        f"pcs={len(pieces_manifest):2d} | atlas={atlas_cols}x{atlas_rows} | "
        f"doors={len(doors)} wins={len(openings)-len(doors)} | floor_y={floor_z:.2f}m"
    )

    return {
        "id": bid,
        "display_name": spec["display_name"],
        "glb_path": f"res://assets/models/buildings_sketchfab/{out_glb}",
        "roles": spec["roles"],
        "biomes": spec["biomes"],
        "stories": spec["stories"],
        "material_kind": mat_kind,
        "atlas_cols": atlas_cols,
        "atlas_rows": atlas_rows,
        "atlas_pad_uv": atlas_pad_uv,
        "footprint_half_extents": [half_x, half_z],
        "height": round(fsz.z, 3),
        "ground_floor_y": round(floor_z, 3),
        "interior_bounds": safe_bounds,
        "interior_test_points": godot_walk_pts,
        "entry_openings": clean_openings,
        "pieces": pieces_manifest,
        "attribution": {
            "title": rec["name"],
            "author": rec["author"],
            "license": rec["license"],
            "url": rec["url"],
        },
    }


def make_pbr_mat(name, base_rgba, roughness=0.85, metallic=0.05, emission_rgba=None, emission_strength=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = base_rgba
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if emission_rgba is not None and "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = emission_rgba
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


def add_bm_box(bm, mat_idx, center, size, rot_x=0.0, rot_y=0.0, rot_z=0.0):
    m = (
        Matrix.Translation(Vector(center))
        @ Matrix.Rotation(rot_z, 4, "Z")
        @ Matrix.Rotation(rot_y, 4, "Y")
        @ Matrix.Rotation(rot_x, 4, "X")
        @ Matrix.Diagonal(Vector((size[0], size[1], size[2], 1.0)))
    )
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    vs = set(res["verts"])
    for f in bm.faces:
        if all(v in vs for v in f.verts):
            f.material_index = mat_idx


def export_selected_glb(objs, out_path, use_jpeg=True):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_image_format="JPEG" if use_jpeg else "AUTO",
        export_image_quality=86,
    )


def normalize_sketchfab_prop(raw_index, slug, out_name, target_dims=None, target_h=None, exact_names=None, hinge_left=False):
    rec = raw_index.get("props", {}).get(slug)
    if not rec:
        return None
    raw_path = os.path.join(WORKSPACE_DIR, rec["path"])
    if not os.path.exists(raw_path):
        return None

    reset_scene()
    bpy.ops.import_scene.gltf(filepath=raw_path)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")

    kept = []
    for o in list(bpy.data.objects):
        if o.type != "MESH":
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        if exact_names is not None and o.name not in exact_names:
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        kept.append(o)
    if not kept:
        return None

    for o in kept:
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    bpy.ops.object.select_all(action="DESELECT")
    for o in kept:
        o.select_set(True)
    bpy.context.view_layer.objects.active = kept[0]
    if len(kept) > 1:
        bpy.ops.object.join()
    obj = bpy.context.active_object

    mn, mx = compute_bounds(obj)
    sz = mx - mn
    if target_dims is not None:
        sx = target_dims[0] / max(sz.x, 0.001)
        sy = target_dims[1] / max(sz.y, 0.001)
        sz_s = target_dims[2] / max(sz.z, 0.001)
        obj.scale = (obj.scale.x * sx, obj.scale.y * sy, obj.scale.z * sz_s)
    elif target_h is not None:
        sf = target_h / max(sz.z, 0.001)
        obj.scale *= sf
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

    mn, mx = compute_bounds(obj)
    if hinge_left:
        obj.location -= Vector((mn.x, (mn.y + mx.y) * 0.5, mn.z))
    else:
        obj.location -= Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, mn.z))
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    has_alpha = compress_images_and_sanitize_materials(max_tex_dim=512, force_double_sided=True)
    out_path = os.path.join(OUT_BASE_DIR, out_name)
    export_selected_glb([obj], out_path, use_jpeg=not has_alpha)
    mn_f, mx_f = compute_bounds(obj)
    fsz = mx_f - mn_f
    print(f"✓ Base Prop: {out_name:28s} | dims=({fsz.x:.2f},{fsz.y:.2f},{fsz.z:.2f}) | {os.path.getsize(out_path)//1024}KB")
    return rec


def build_procedural_fortification_kit():
    """Creates crisp wood & steel fortification pieces (reinforced door, window barricade, walls, floor, ramp, spikes)."""
    # 1. mod_door_reinforced.glb (Steel armored door leaf pivoted at left X=0, width=1.18m, height=2.22m)
    reset_scene()
    m_steel = make_pbr_mat("SteelPlate", (0.28, 0.32, 0.36, 1.0), roughness=0.52, metallic=0.65)
    m_frame = make_pbr_mat("DarkSteel", (0.14, 0.16, 0.19, 1.0), roughness=0.65, metallic=0.50)
    m_vis = make_pbr_mat("SlitGlass", (0.10, 0.14, 0.18, 1.0), roughness=0.35, metallic=0.2)
    mesh = bpy.data.meshes.new("ReinforcedDoorMesh")
    bm = bmesh.new()
    add_bm_box(bm, 0, (0.59, 0.0, 1.11), (1.18, 0.12, 2.22))
    add_bm_box(bm, 1, (0.59, 0.0, 0.45), (1.10, 0.16, 0.12))
    add_bm_box(bm, 1, (0.59, 0.0, 1.75), (1.10, 0.16, 0.12))
    add_bm_box(bm, 2, (0.59, 0.0, 1.50), (0.48, 0.15, 0.14))
    add_bm_box(bm, 1, (1.05, 0.0, 1.05), (0.08, 0.22, 0.18))
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("DoorLeafReinforced", mesh)
    bpy.context.scene.collection.objects.link(obj)
    for m in (m_steel, m_frame, m_vis):
        mesh.materials.append(m)
    export_selected_glb([obj], os.path.join(OUT_BASE_DIR, "mod_door_reinforced.glb"), use_jpeg=False)

    # 2. mod_window_barricade.glb (Heavy nailed plank barricade covering 1.9m x 1.3m window opening)
    reset_scene()
    m_wood1 = make_pbr_mat("PlankWoodA", (0.48, 0.33, 0.20, 1.0), roughness=0.88, metallic=0.02)
    m_wood2 = make_pbr_mat("PlankWoodB", (0.36, 0.24, 0.14, 1.0), roughness=0.90, metallic=0.02)
    m_iron = make_pbr_mat("BracketIron", (0.18, 0.18, 0.20, 1.0), roughness=0.68, metallic=0.55)
    mesh = bpy.data.meshes.new("WindowBarricadeMesh")
    bm = bmesh.new()
    for iz, ang in [(0.16, 0.04), (0.46, -0.05), (0.76, 0.03), (1.06, -0.04)]:
        add_bm_box(bm, 0 if iz < 0.6 else 1, (0.0, 0.0, iz), (2.05, 0.10, 0.20), rot_y=ang)
    add_bm_box(bm, 1, (-0.74, -0.05, 0.62), (0.14, 0.12, 1.24))
    add_bm_box(bm, 1, (0.74, -0.05, 0.62), (0.14, 0.12, 1.24))
    add_bm_box(bm, 2, (0.0, 0.02, 0.62), (1.88, 0.06, 0.08), rot_y=0.45)
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("WindowBarricade", mesh)
    bpy.context.scene.collection.objects.link(obj)
    for m in (m_wood1, m_wood2, m_iron):
        mesh.materials.append(m)
    export_selected_glb([obj], os.path.join(OUT_BASE_DIR, "mod_window_barricade.glb"), use_jpeg=False)

    # 3. mod_wall_fortified.glb (3.2m x 2.8m timber & steel defensive wall partition)
    reset_scene()
    m_w = make_pbr_mat("WallTimber", (0.45, 0.31, 0.18, 1.0), roughness=0.88, metallic=0.03)
    m_t = make_pbr_mat("WallTrimSteel", (0.22, 0.25, 0.28, 1.0), roughness=0.60, metallic=0.45)
    mesh = bpy.data.meshes.new("FortifiedWallMesh")
    bm = bmesh.new()
    add_bm_box(bm, 1, (0.0, 0.0, 0.14), (3.20, 0.28, 0.28))
    add_bm_box(bm, 0, (0.0, 0.0, 1.44), (3.20, 0.20, 2.34))
    add_bm_box(bm, 1, (-1.48, 0.0, 1.44), (0.22, 0.28, 2.68))
    add_bm_box(bm, 1, (1.48, 0.0, 1.44), (0.22, 0.28, 2.68))
    add_bm_box(bm, 1, (0.0, 0.0, 2.70), (3.20, 0.28, 0.20))
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("WallFortified", mesh)
    bpy.context.scene.collection.objects.link(obj)
    for m in (m_w, m_t):
        mesh.materials.append(m)
    export_selected_glb([obj], os.path.join(OUT_BASE_DIR, "mod_wall_fortified.glb"), use_jpeg=False)

    # 4. mod_wall_window.glb (3.2m x 2.8m fortified firing port wall)
    reset_scene()
    m_w = make_pbr_mat("WallTimber2", (0.46, 0.32, 0.19, 1.0), roughness=0.88, metallic=0.03)
    m_t = make_pbr_mat("WallTrimSteel2", (0.22, 0.25, 0.28, 1.0), roughness=0.60, metallic=0.45)
    mesh = bpy.data.meshes.new("WallWindowMesh")
    bm = bmesh.new()
    add_bm_box(bm, 1, (0.0, 0.0, 0.14), (3.20, 0.28, 0.28))
    add_bm_box(bm, 0, (0.0, 0.0, 0.68), (3.20, 0.20, 0.80))
    add_bm_box(bm, 0, (-1.15, 0.0, 1.65), (0.90, 0.20, 1.15))
    add_bm_box(bm, 0, (1.15, 0.0, 1.65), (0.90, 0.20, 1.15))
    add_bm_box(bm, 0, (0.0, 0.0, 2.45), (3.20, 0.20, 0.48))
    add_bm_box(bm, 1, (0.0, 0.0, 1.10), (1.50, 0.26, 0.10))
    add_bm_box(bm, 1, (0.0, 0.0, 2.72), (3.20, 0.28, 0.20))
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("WallWindow", mesh)
    bpy.context.scene.collection.objects.link(obj)
    for m in (m_w, m_t):
        mesh.materials.append(m)
    export_selected_glb([obj], os.path.join(OUT_BASE_DIR, "mod_wall_window.glb"), use_jpeg=False)

    # 5. mod_floor_deck.glb (3.2m x 3.2m elevated timber/steel floor deck)
    reset_scene()
    m_w = make_pbr_mat("DeckPlank", (0.44, 0.30, 0.18, 1.0), roughness=0.88, metallic=0.02)
    m_t = make_pbr_mat("DeckBeam", (0.20, 0.22, 0.25, 1.0), roughness=0.68, metallic=0.40)
    mesh = bpy.data.meshes.new("FloorDeckMesh")
    bm = bmesh.new()
    add_bm_box(bm, 0, (0.0, 0.0, 0.10), (3.20, 3.20, 0.16))
    for ox in (-1.2, 0.0, 1.2):
        add_bm_box(bm, 1, (ox, 0.0, 0.02), (0.18, 3.16, 0.10))
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("FloorDeck", mesh)
    bpy.context.scene.collection.objects.link(obj)
    for m in (m_w, m_t):
        mesh.materials.append(m)
    export_selected_glb([obj], os.path.join(OUT_BASE_DIR, "mod_floor_deck.glb"), use_jpeg=False)

    # 6. mod_stair_ramp.glb (1.6m wide x 3.2m run x 2.8m rise walkable timber ramp)
    reset_scene()
    m_w = make_pbr_mat("RampPlank", (0.46, 0.32, 0.19, 1.0), roughness=0.88, metallic=0.02)
    m_t = make_pbr_mat("RampRail", (0.24, 0.22, 0.20, 1.0), roughness=0.72, metallic=0.30)
    mesh = bpy.data.meshes.new("StairRampMesh")
    bm = bmesh.new()
    steps = 11
    for i in range(steps):
        yc = -1.6 + (i + 0.5) * (3.2 / steps)
        zc = (i + 0.5) * (2.8 / steps)
        add_bm_box(bm, 0, (0.0, yc, zc - 0.06), (1.60, 0.34, 0.18))
    ang = math.atan2(2.8, 3.2)
    slen = math.hypot(3.2, 2.8)
    for sx in (-0.82, 0.82):
        add_bm_box(bm, 1, (sx, 0.0, 1.40), (0.12, slen, 0.22), rot_x=ang)
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("StairRamp", mesh)
    bpy.context.scene.collection.objects.link(obj)
    for m in (m_w, m_t):
        mesh.materials.append(m)
    export_selected_glb([obj], os.path.join(OUT_BASE_DIR, "mod_stair_ramp.glb"), use_jpeg=False)

    # 7. mod_barrier_spikes.glb (2.8m wide heavy timber & steel anti-zombie spike barricade)
    reset_scene()
    m_w = make_pbr_mat("SpikeTimber", (0.38, 0.26, 0.16, 1.0), roughness=0.90, metallic=0.04)
    m_s = make_pbr_mat("SpikeSteel", (0.36, 0.38, 0.42, 1.0), roughness=0.45, metallic=0.72)
    mesh = bpy.data.meshes.new("SpikeBarrierMesh")
    bm = bmesh.new()
    add_bm_box(bm, 0, (0.0, 0.0, 0.14), (2.80, 0.72, 0.28))
    add_bm_box(bm, 0, (0.0, 0.0, 0.72), (2.80, 0.18, 0.90))
    for ix in (-1.05, -0.52, 0.0, 0.52, 1.05):
        add_bm_box(bm, 1, (ix, 0.32, 0.68), (0.10, 0.10, 1.38), rot_x=-0.52)
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("BarrierSpikes", mesh)
    bpy.context.scene.collection.objects.link(obj)
    for m in (m_w, m_s):
        mesh.materials.append(m)
    export_selected_glb([obj], os.path.join(OUT_BASE_DIR, "mod_barrier_spikes.glb"), use_jpeg=False)

    print("✓ Procedural Fortification Kit (7 modules) built in assets/models/base_building/")


def write_attributions(building_entries, prop_records):
    b_lines = [
        "# Enterable Sketchfab Building Assets Attribution",
        "",
        "All enterable buildings in `assets/models/buildings_sketchfab/` were sourced from Sketchfab under Creative Commons Attribution / CC0 licenses and optimized in Blender 5.2.1 LTS via `blender_scripts/build_enterable_buildings.py`:",
        "",
    ]
    for be in building_entries:
        at = be["attribution"]
        b_lines.append(
            f"- **{be['display_name']} (`{be['id']}.glb`)**: [{at['title']}]({at['url']}) by {at['author']} — {at['license']}"
        )
    with open(os.path.join(OUT_BUILDINGS_DIR, "ATTRIBUTION.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(b_lines) + "\n")

    p_lines = [
        "# Base-Building & Safe-House Living Props Attribution",
        "",
        "Normalized Sketchfab props in `assets/models/base_building/` (processed via `blender_scripts/build_enterable_buildings.py`):",
        "",
    ]
    for out_name, rec in prop_records.items():
        if rec:
            p_lines.append(
                f"- **`{out_name}`**: [{rec['name']}]({rec['url']}) by {rec['author']} — {rec['license']}"
            )
    with open(os.path.join(OUT_BASE_DIR, "ATTRIBUTION.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(p_lines) + "\n")


def main():
    os.makedirs(OUT_BUILDINGS_DIR, exist_ok=True)
    os.makedirs(OUT_BASE_DIR, exist_ok=True)

    with open(INDEX_FILE, "r", encoding="utf-8") as f:
        raw_index = json.load(f)

    print("=== 1. Processing & Walkability-Auditing Enterable Sketchfab Buildings ===")
    manifest = {"buildings": [], "stats": {}}
    for spec in BUILDING_SPECS:
        entry = process_building(spec, raw_index)
        if entry:
            manifest["buildings"].append(entry)

    city_cnt = sum(1 for b in manifest["buildings"] if "city" in b["roles"])
    village_cnt = sum(1 for b in manifest["buildings"] if "village" in b["roles"])
    manifest["stats"] = {
        "total_buildings": len(manifest["buildings"]),
        "city_varieties": city_cnt,
        "village_varieties": village_cnt,
    }
    manifest_path = os.path.join(OUT_BUILDINGS_DIR, "buildings_manifest.json")
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)
    print(f"\nSaved buildings_manifest.json: {len(manifest['buildings'])} validated enterable buildings (city={city_cnt}, village={village_cnt})")

    print("\n=== 2. Processing Sketchfab Base-Building & Living Props ===")
    prop_records = {}
    prop_records["living_bed.glb"] = normalize_sketchfab_prop(
        raw_index, "prop_cot_bed", "living_bed.glb", target_dims=(0.90, 2.15, 0.48)
    )
    prop_records["living_workbench.glb"] = normalize_sketchfab_prop(
        raw_index, "prop_workbench", "living_workbench.glb", target_dims=(0.95, 1.85, 0.92)
    )
    prop_records["living_lantern.glb"] = normalize_sketchfab_prop(
        raw_index, "prop_lantern_lp", "living_lantern.glb", target_h=0.58,
        exact_names={"EuropeanLantern_glass_0", "EuropeanLantern_metall_0"}
    )
    prop_records["living_storage_crate.glb"] = normalize_sketchfab_prop(
        raw_index, "prop_storage_crate", "living_storage_crate.glb", target_dims=(0.92, 0.92, 0.88)
    )
    prop_records["mod_door_wood.glb"] = normalize_sketchfab_prop(
        raw_index, "prop_door_wood", "mod_door_wood.glb", target_dims=(1.18, 0.14, 2.22),
        exact_names={"01_01_0"}, hinge_left=True
    )
    prop_records["mod_barricade_planks.glb"] = normalize_sketchfab_prop(
        raw_index, "prop_barricade_wood", "mod_barricade_planks.glb", target_dims=(1.85, 0.55, 1.35)
    )

    build_procedural_fortification_kit()
    write_attributions(manifest["buildings"], prop_records)
    print("\nDone building enterable Sketchfab building & safe-house asset kits!")


if __name__ == "__main__":
    main()
