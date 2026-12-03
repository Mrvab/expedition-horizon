"""Extract 3 Sketchfab muscle cars cleanly into Body + 4 Wheel GLBs with zero car modification."""

import json
import math
import os
import bpy
import mathutils

SRC_DIR = os.path.abspath("scratch/muscle_candidates")
OUT_DIR = os.path.abspath("assets/models/vehicles")
os.makedirs(OUT_DIR, exist_ok=True)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def compute_objects_world_bbox(objs):
    min_co = [1e9, 1e9, 1e9]
    max_co = [-1e9, -1e9, -1e9]
    for o in objs:
        if o.type != "MESH":
            continue
        mw = o.matrix_world
        for v in o.data.vertices:
            wc = mw @ v.co
            for i in range(3):
                if wc[i] < min_co[i]:
                    min_co[i] = wc[i]
                if wc[i] > max_co[i]:
                    max_co[i] = wc[i]
    return min_co, max_co


def apply_rigid_world_transform(rot_z_deg: float):
    """Apply uniform rigid rotation around Z and ground-zero tire bottom at Z=0 (no scaling or deformation)."""
    bpy.context.view_layer.update()
    meshes = [o for o in bpy.data.objects if o.type == "MESH"]
    all_min, _ = compute_objects_world_bbox(meshes)
    z_shift = -all_min[2]  # Wait: check per-car tire min Z instead of arbitrary shadow/body parts!
    # Find minimum Z across ALL meshes first, or let caller shift by tire bottom
    rot_mat = mathutils.Matrix.Rotation(math.radians(rot_z_deg), 4, "Z")

    # Apply world transforms to roots only so parent-child relationships stay intact during rotation,
    # OR wrap everything under a single empty, rotate/shift, then apply or export cleanly!
    root_empty = bpy.data.objects.new("AlignRoot", None)
    bpy.context.scene.collection.objects.link(root_empty)
    top_objs = [o for o in bpy.data.objects if o.parent is None and o != root_empty]
    for o in top_objs:
        o.parent = root_empty
    root_empty.matrix_world = rot_mat
    bpy.context.view_layer.update()
    return root_empty


def bl_to_godot(v):
    """Blender (X, Y, Z) -> glTF/Godot (X, Z, -Y)."""
    return [round(v[0], 5), round(v[2], 5), round(-v[1], 5)]


def export_subset(objs, filepath, translate_bl=None):
    """Export specific mesh objects (plus their data/materials) to GLB with optional translation."""
    # Unhide all first and deselect all
    bpy.ops.object.select_all(action="DESELECT")

    # Save parent/location or duplicate clean copies into a temporary collection?
    # Better: hide unrelated mesh objects AND only select `objs` with use_selection=True!
    # Wait: if `objs` are rotated via `AlignRoot`, translating them individually in world space works cleanly!
    saved_locs = {}
    for o in objs:
        o.select_set(True)
        if translate_bl is not None:
            saved_locs[o] = o.matrix_world.translation.copy()
            # Move in world space
            mw = o.matrix_world.copy()
            mw.translation += mathutils.Vector(translate_bl)
            # Clear parent temporarily with transform kept so translation is exact
            o["__orig_parent"] = o.parent
            o["__orig_mw"] = [list(r) for r in o.matrix_world]
            o.parent = None
            o.matrix_world = mw

    bpy.context.view_layer.update()
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format="GLB",
        use_selection=True,
        export_apply=False,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_yup=True,
    )

    # Restore if needed
    for o in objs:
        if translate_bl is not None and "__orig_mw" in o:
            o.parent = o["__orig_parent"]
            o.matrix_world = mathutils.Matrix(o["__orig_mw"])
            del o["__orig_parent"]
            del o["__orig_mw"]
        o.select_set(False)
    bpy.context.view_layer.update()


def process_car(spec):
    clear_scene()
    src_path = os.path.join(SRC_DIR, spec["file"])
    bpy.ops.import_scene.gltf(filepath=src_path)
    bpy.context.view_layer.update()

    # Step 1: Rotate rigid car root around Z so Front faces +Y_bl (Godot -Z) and Left faces -X_bl (Godot -X)
    root_empty = apply_rigid_world_transform(spec["rot_z_deg"])

    # Step 2: Classify meshes into FL, FR, RL, RR wheels vs Body (including suspension, calipers, glass, interior)
    all_meshes = [o for o in bpy.data.objects if o.type == "MESH"]
    wheel_groups = {"FL": [], "FR": [], "RL": [], "RR": []}
    body_meshes = []

    for o in all_meshes:
        matched = False
        tag = f"{o.name} {o.parent.name if o.parent else ''}"
        for wkey, patterns in spec["wheels"].items():
            if any(p in tag for p in patterns):
                wheel_groups[wkey].append(o)
                matched = True
                break
        if not matched:
            body_meshes.append(o)

    # Assert every wheel corner matched!
    for wkey, wlist in wheel_groups.items():
        assert len(wlist) > 0, f"{spec['id']} missing meshes for wheel {wkey}!"

    # Step 3: Compute lowest Z of ALL 4 tires combined and shift whole car so lowest tire point rests at Z=0
    all_wheel_meshes = [m for wlist in wheel_groups.values() for m in wlist]
    w_min, _ = compute_objects_world_bbox(all_wheel_meshes)
    z_ground_shift = -w_min[2]
    root_empty.location.z += z_ground_shift
    bpy.context.view_layer.update()

    # Measure aligned full-car bounds (exact original dimensions preserved!)
    full_min, full_max = compute_objects_world_bbox(all_meshes)
    car_out_dir = os.path.join(OUT_DIR, spec["id"])
    os.makedirs(car_out_dir, exist_ok=True)

    # Measure each wheel corner's EXACT tire cylinder center, radius, and width in aligned coordinates!
    wheel_meta = {}
    for wkey, wlist in wheel_groups.items():
        # Prefer pure tyre mesh if present (in Shelby where rim/rotor have smaller diameter or slight lateral offset)
        tire_candidates = [m for m in wlist if "tyre" in (m.name + (m.parent.name if m.parent else "")).lower() or "tire" in (m.name + (m.parent.name if m.parent else "")).lower() or "wheel" in m.name.lower() or "whell" in m.name.lower()]
        ref_list = tire_candidates if tire_candidates else wlist
        mn, mx = compute_objects_world_bbox(ref_list)
        wmn, wmx = compute_objects_world_bbox(wlist)
        # Axle center in Blender space: use ref_list Y/Z center (exact circle axis) and overall X center (or ref X center)
        ctr_bl = [
            0.5 * (wmn[0] + wmx[0]),
            0.5 * (mn[1] + mx[1]),
            0.5 * (mn[2] + mx[2]),
        ]
        radius = 0.25 * ((mx[1] - mn[1]) + (mx[2] - mn[2]))  # avg of Y and Z tire outer diameters / 2
        width = wmx[0] - wmn[0]

        wheel_path = os.path.join(car_out_dir, f"wheel_{wkey.lower()}.glb")
        # Export wheel translated by -ctr_bl so mesh rotates cleanly around its own (0,0,0) axle!
        export_subset(wlist, wheel_path, translate_bl=[-ctr_bl[0], -ctr_bl[1], -ctr_bl[2]])
        wheel_meta[wkey] = {
            "center_godot": bl_to_godot(ctr_bl),
            "radius": round(radius, 4),
            "width": round(width, 4),
            "tire_min_y_godot": round(mn[2], 5),
            "glb": f"res://assets/models/vehicles/{spec['id']}/wheel_{wkey.lower()}.glb",
        }

    # Export unmodified Body GLB anchored at exact world origin (0,0,0) -> ground bottom at Y=0!
    body_path = os.path.join(car_out_dir, "body.glb")
    export_subset(body_meshes, body_path, translate_bl=[0.0, 0.0, 0.0])

    # Compute glass & body AABB for collision box sizing (excluding extreme antennae/mirrors/spoilers only via tight body bbox check)
    body_min, body_max = compute_objects_world_bbox(body_meshes)

    result = {
        "id": spec["id"],
        "display_name": spec["display_name"],
        "body_glb": f"res://assets/models/vehicles/{spec['id']}/body.glb",
        "full_size_godot": [
            round(full_max[0] - full_min[0], 4),
            round(full_max[2] - full_min[2], 4),
            round(full_max[1] - full_min[1], 4),
        ],
        "full_min_godot": bl_to_godot([full_min[0], full_max[1], full_min[2]]),
        "full_max_godot": bl_to_godot([full_max[0], full_min[1], full_max[2]]),
        "body_min_godot": [round(body_min[0], 4), round(body_min[2], 4), round(-body_max[1], 4)],
        "body_max_godot": [round(body_max[0], 4), round(body_max[2], 4), round(-body_min[1], 4)],
        "wheels": wheel_meta,
        "z_ground_shift_applied_m": round(z_ground_shift, 5),
    }
    print("EXPORTED:", json.dumps(result, indent=2))
    return result


SPECS = [
    {
        "id": "firebird_trans_am_71",
        "display_name": "1971 Pontiac Firebird Trans Am 455",
        "file": "phoenix_455_71.glb",
        "rot_z_deg": 90.0,
        "wheels": {
            "FL": ["WheelStock_FL"],
            "FR": ["WheelStock_FR"],
            "RL": ["WheelStock_RL"],
            "RR": ["WheelStock_RR"],
        },
    },
    {
        "id": "dodge_charger_69",
        "display_name": "1969 Dodge Charger R/T",
        "file": "duke_69.glb",
        "rot_z_deg": 90.0,
        "wheels": {
            "FL": ["WhellStock_FL"],
            "FR": ["WhellStock_FR"],
            "RL": ["WhellStock_RL"],
            "RR": ["WhellStock_RR"],
        },
    },
    {
        "id": "shelby_gt500_67",
        "display_name": "1967 Shelby GT500",
        "file": "shelby_67_outpiston.glb",
        "rot_z_deg": 180.0,
        "wheels": {
            # Remember: Before 180° rot, Shelby +X_bl was Left and -Y_bl was Front!
            # So FL = Object_68 (TYRE_32), Object_46 (WHEEL_21), Object_56 (ROTOR_26)
            "FL": ["LOD_A_TYRE_mm_tyre_32", "LOD_A_WHEEL_mm_wheel_21", "LOD_A_ROTOR_mm_rotor_26"],
            # FR = Object_8 (TYRE.003_2), Object_12 (WHEEL.003_4), Object_10 (ROTOR.003_3)
            "FR": ["LOD_A_TYRE_mm_tyre.003_2", "LOD_A_WHEEL_mm_wheel.003_4", "LOD_A_ROTOR_mm_rotor.003_3"],
            # RL = Object_28 (TYRE.001_12), Object_32 (WHEEL.001_14), Object_30 (ROTOR.001_13)
            "RL": ["LOD_A_TYRE_mm_tyre.001_12", "LOD_A_WHEEL_mm_wheel.001_14", "LOD_A_ROTOR_mm_rotor.001_13"],
            # RR = Object_18 (TYRE.002_7), Object_14 (WHEEL.002_5), Object_16 (ROTOR.002_6)
            "RR": ["LOD_A_TYRE_mm_tyre.002_7", "LOD_A_WHEEL_mm_wheel.002_5", "LOD_A_ROTOR_mm_rotor.002_6"],
        },
    },
]

if __name__ == "__main__":
    specs_out = {}
    for s in SPECS:
        specs_out[s["id"]] = process_car(s)
    manifest_path = os.path.join(OUT_DIR, "muscle_specs.json")
    with open(manifest_path, "w") as f:
        json.dump(specs_out, f, indent=2)
    print("WROTE MANIFEST:", manifest_path)
