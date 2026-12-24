import os
import math
import shutil
import bpy
import bmesh
from mathutils import Vector, Euler, Matrix

MODELS_DIR = "/home/mino/gamePro/driveopenworld/assets/models"
BACKUP_DIR = "/home/mino/gamePro/driveopenworld/scratch/orig_props_backup"
OUT_CHK_EDITED = "/home/mino/gamePro/driveopenworld/scratch/biome_props_check.png"
OUT_CHK_FLORA = "/home/mino/gamePro/driveopenworld/scratch/wild_flora_audit.png"


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def backup_original(filename):
    os.makedirs(BACKUP_DIR, exist_ok=True)
    src = os.path.join(MODELS_DIR, filename)
    dst = os.path.join(BACKUP_DIR, filename)
    if os.path.exists(src) and not os.path.exists(dst):
        shutil.copy2(src, dst)
    return dst if os.path.exists(dst) else src


def get_single_mesh_object():
    objs = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if not objs:
        raise RuntimeError("No mesh objects imported!")
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    if len(objs) > 1:
        bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return obj


def compute_bounds(obj):
    pts = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return mn, mx


def center_and_ground(obj, target_h=None):
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    mn, mx = compute_bounds(obj)
    sz = mx - mn
    if target_h is not None and sz.z > 1e-4:
        sf = target_h / sz.z
        obj.scale *= sf
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        mn, mx = compute_bounds(obj)
    obj.location -= Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, mn.z))
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
    return compute_bounds(obj)


def export_glb(obj, out_name):
    out_path = os.path.join(MODELS_DIR, out_name)
    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format='GLB',
        use_selection=True,
        export_apply=True,
        export_texcoords=True,
        export_normals=True,
        export_materials='EXPORT',
    )
    mn, mx = compute_bounds(obj)
    sz = mx - mn
    print(f"Exported {out_name:28s} | tris={len(obj.data.polygons):4d} | dims=({sz.x:.2f},{sz.y:.2f},{sz.z:.2f}) | z_min={mn.z:.3f}")


def get_base_color_image(obj):
    for mat in obj.data.materials:
        if mat and mat.use_nodes:
            for n in mat.node_tree.nodes:
                if n.type == 'BSDF_PRINCIPLED':
                    inp = n.inputs.get('Base Color')
                    if inp and inp.is_linked:
                        src = inp.links[0].from_node
                        if src.type == 'TEX_IMAGE' and src.image:
                            return src.image
    return None


def regrade_image_pixels(img, mode):
    w, h = img.size
    px = list(img.pixels[:])
    n_px = w * h
    if mode == "granite":
        # Compute mean lum on RGB to lift charcoal (~0.19) to weathered alpine granite (~0.55)
        lum_sum = 0.0
        for i in range(n_px):
            r, g, b = px[i * 4], px[i * 4 + 1], px[i * 4 + 2]
            lum_sum += 0.299 * r + 0.587 * g + 0.114 * b
        mean_l = max(0.05, lum_sum / max(1, n_px))
        # Target slightly brighter cool slate grey (~0.54 sRGB-ish -> linear ~0.26..0.55 depending on Blender colorspace)
        # Note: Blender image.pixels is linear or sRGB depending on colorspace; check mean!
        target_l = 0.54
        gain = min(4.2, target_l / mean_l)
        for i in range(n_px):
            r, g, b = px[i * 4], px[i * 4 + 1], px[i * 4 + 2]
            l = 0.299 * r + 0.587 * g + 0.114 * b
            # Desaturate slightly & shift cool slate grey with crisp rock contrast
            c_r = (l * 0.55 + r * 0.45) * gain * 0.96
            c_g = (l * 0.55 + g * 0.45) * gain * 0.99
            c_b = (l * 0.55 + b * 0.45) * gain * 1.04
            px[i * 4] = min(0.92, max(0.18, c_r))
            px[i * 4 + 1] = min(0.94, max(0.20, c_g))
            px[i * 4 + 2] = min(0.96, max(0.22, c_b))
        print(f"  regrade granite: mean_l={mean_l:.3f} -> gain={gain:.2f}")
    elif mode == "slate_cliff":
        lum_sum = 0.0
        for i in range(n_px):
            r, g, b = px[i * 4], px[i * 4 + 1], px[i * 4 + 2]
            lum_sum += 0.299 * r + 0.587 * g + 0.114 * b
        mean_l = max(0.05, lum_sum / max(1, n_px))
        target_l = 0.50
        gain = min(3.8, target_l / mean_l)
        for i in range(n_px):
            r, g, b = px[i * 4], px[i * 4 + 1], px[i * 4 + 2]
            l = 0.299 * r + 0.587 * g + 0.114 * b
            # Remove brownish-green cast so alpine rock matches terrain granite cleanly
            c_r = (l * 0.72 + r * 0.28) * gain * 0.96
            c_g = (l * 0.72 + g * 0.28) * gain * 0.99
            c_b = (l * 0.72 + b * 0.28) * gain * 1.05
            px[i * 4] = min(0.88, max(0.16, c_r))
            px[i * 4 + 1] = min(0.90, max(0.18, c_g))
            px[i * 4 + 2] = min(0.94, max(0.21, c_b))
        print(f"  regrade slate_cliff: mean_l={mean_l:.3f} -> gain={gain:.2f}")
    elif mode == "ice_fill":
        filled = 0
        for i in range(n_px):
            r, g, b = px[i * 4], px[i * 4 + 1], px[i * 4 + 2]
            if r < 0.06 and g < 0.06 and b < 0.06:
                px[i * 4] = 0.68
                px[i * 4 + 1] = 0.84
                px[i * 4 + 2] = 0.94
                filled += 1
            else:
                # Gently lift overly grey ice toward pale sunlit glacier cyan-white
                px[i * 4] = min(0.96, r * 0.92 + 0.08)
                px[i * 4 + 1] = min(0.98, g * 0.96 + 0.06)
                px[i * 4 + 2] = min(1.00, b * 1.00 + 0.05)
        print(f"  regrade ice_fill: filled {filled}/{n_px} black border px")
    img.pixels.foreach_set(px)
    img.pack()


def fix_cactus():
    print("\n[1/5] Stripping pot & soil disc from flora_desert_cactus.glb...")
    src = backup_original("flora_desert_cactus.glb")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=src)
    obj = get_single_mesh_object()

    # Check UV islands: in Blender UV v=0 is bottom, v=1 is top; pot+soil occupy the top ~31% of atlas (v > 0.69)
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    uv_layer = bm.loops.layers.uv.active
    if uv_layer is None:
        raise RuntimeError("Cactus has no UV layer!")

    to_delete = []
    pot_z_max = -1e9
    cac_z_min = 1e9
    for f in bm.faces:
        avg_v = sum(loop[uv_layer].uv.y for loop in f.loops) / len(f.loops)
        zs = [v.co.z for v in f.verts]
        if avg_v > 0.69:
            to_delete.append(f)
            pot_z_max = max(pot_z_max, max(zs))
        else:
            cac_z_min = min(cac_z_min, min(zs))
    print(f"  faces={len(bm.faces)}, pot_faces(v>0.69)={len(to_delete)}, pot_z_max={pot_z_max:.3f}, cactus_z_min={cac_z_min:.3f}")
    bmesh.ops.delete(bm, geom=to_delete, context='FACES')
    # Also clean orphan verts
    orphan_verts = [v for v in bm.verts if not v.link_faces]
    if orphan_verts:
        bmesh.ops.delete(bm, geom=orphan_verts, context='VERTS')
    bm.to_mesh(obj.data)
    bm.free()
    obj.data.update()

    # Slightly flatten/seal bottom stem if needed & decimate gently for Iris Xe
    if len(obj.data.polygons) > 850:
        dec = obj.modifiers.new("DecimateCactus", 'DECIMATE')
        dec.ratio = 680.0 / len(obj.data.polygons)
        bpy.ops.object.modifier_apply(modifier=dec.name)

    # Ensure roughness looks matte/organic and slightly brighten cactus green
    for mat in obj.data.materials:
        if mat and mat.use_nodes:
            for n in mat.node_tree.nodes:
                if n.type == 'BSDF_PRINCIPLED':
                    n.inputs['Roughness'].default_value = 0.85
                    if 'Specular IOR Level' in n.inputs:
                        n.inputs['Specular IOR Level'].default_value = 0.15

    center_and_ground(obj, target_h=2.45)
    export_glb(obj, "flora_desert_cactus.glb")


def build_glacial_serac():
    print("\n[2/5] Rebuilding ice_spire.glb into low grounded snow-dusted glacial serac...")
    backup_original("ice_spire.glb")
    clear_scene()

    # Build a natural fractured multi-block glacial serac shelf (3.9m tall, ~4.1m wide base)
    # composed of overlapping beveled angular ice slabs sloping organically into the snow!
    slabs = [
        # (loc, scale, rot_deg)
        ((0.0, 0.0, 1.55), (1.35, 0.95, 2.05), (6.0, -10.0, 14.0)),
        ((-0.92, 0.25, 1.05), (1.15, 0.85, 1.38), (-8.0, -14.0, -24.0)),
        ((0.95, -0.22, 0.92), (1.05, 0.92, 1.18), (9.0, 12.0, 32.0)),
        ((0.12, 0.58, 0.72), (1.28, 0.72, 0.96), (-14.0, 4.0, 8.0)),
    ]
    parts = []
    for idx, (loc, scl, rot_d) in enumerate(slabs):
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1.0, location=loc)
        p = bpy.context.active_object
        # Stretch & flatten top into terraced glacier serac strata, widen base!
        for v in p.data.vertices:
            z = v.co.z
            # Taper slightly at top, flare base wide so it feels firmly rooted
            w_fac = 1.28 if z < 0.0 else max(0.32, 1.0 - z * 0.62)
            # Subtle angular ridge jitter (deterministic)
            h_jit = 0.88 + 0.22 * math.sin(v.co.x * 3.7 + idx * 1.9 + v.co.y * 2.9)
            v.co.x *= scl[0] * w_fac * h_jit
            v.co.y *= scl[1] * w_fac * (0.9 + 0.18 * math.cos(v.co.z * 4.1 + idx))
            if z < -0.25:
                v.co.z = -0.35 * scl[2]
            else:
                v.co.z *= scl[2] * (0.92 + 0.14 * math.sin(v.co.x * 2.2 - idx))
        p.rotation_euler = Euler(tuple(math.radians(a) for a in rot_d), 'XYZ')
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        parts.append(p)

    bpy.ops.object.select_all(action='DESELECT')
    for p in parts:
        p.select_set(True)
    bpy.context.view_layer.objects.active = parts[0]
    bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    obj.name = "Glacial_Serac"
    bpy.ops.object.shade_flat()

    # Materials matching terrain_biome.gdshader glacier palette
    mat_ice = bpy.data.materials.new("GlacialCore")
    mat_ice.use_nodes = True
    bsdf_i = mat_ice.node_tree.nodes.get("Principled BSDF")
    bsdf_i.inputs["Base Color"].default_value = (0.52, 0.77, 0.92, 1.0)
    bsdf_i.inputs["Roughness"].default_value = 0.36
    if "Specular IOR Level" in bsdf_i.inputs:
        bsdf_i.inputs["Specular IOR Level"].default_value = 0.55

    mat_snow = bpy.data.materials.new("GlacialFrost")
    mat_snow.use_nodes = True
    bsdf_s = mat_snow.node_tree.nodes.get("Principled BSDF")
    bsdf_s.inputs["Base Color"].default_value = (0.91, 0.95, 0.99, 1.0)
    bsdf_s.inputs["Roughness"].default_value = 0.80

    obj.data.materials.clear()
    obj.data.materials.append(mat_ice)
    obj.data.materials.append(mat_snow)

    # Assign snow material to upward-facing faces for crisp snow-dusted serac ledges
    for poly in obj.data.polygons:
        if poly.normal.z > 0.42 and poly.center.z > 0.35:
            poly.material_index = 1
        else:
            poly.material_index = 0

    center_and_ground(obj, target_h=4.15)
    export_glb(obj, "ice_spire.glb")


def fix_textured_asset(filename, mode, sidecar_png=None, roughness=0.88):
    print(f"\n[Regrading] {filename} ({mode})...")
    src = backup_original(filename)
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=src)
    obj = get_single_mesh_object()
    img = get_base_color_image(obj)
    if img is not None:
        regrade_image_pixels(img, mode)
        if sidecar_png:
            out_img_path = os.path.join(MODELS_DIR, sidecar_png)
            if os.path.exists(out_img_path):
                img.filepath_raw = out_img_path
                img.file_format = 'JPEG' if sidecar_png.endswith('.jpg') else 'PNG'
                img.save()
                print(f"  updated sidecar {sidecar_png}")
    for mat in obj.data.materials:
        if mat and mat.use_nodes:
            for n in mat.node_tree.nodes:
                if n.type == 'BSDF_PRINCIPLED':
                    n.inputs['Roughness'].default_value = roughness
    center_and_ground(obj)
    export_glb(obj, filename)


def render_contact_sheet(asset_names, out_path, title_cols=4):
    clear_scene()
    scene = bpy.context.scene
    scene.render.engine = 'BLENDER_EEVEE'
    scene.render.resolution_x = 1280
    scene.render.resolution_y = 720 if len(asset_names) > 5 else 480
    scene.world = bpy.data.worlds.new("AuditWorld")
    scene.world.use_nodes = True
    bg = scene.world.node_tree.nodes.get("Background")
    bg.inputs[0].default_value = (0.72, 0.78, 0.85, 1.0)
    bg.inputs[1].default_value = 0.9

    # Sun + fill light
    bpy.ops.object.light_add(type='SUN', location=(8, -10, 14))
    sun = bpy.context.active_object
    sun.data.energy = 3.2
    sun.rotation_euler = Euler((math.radians(48), 0, math.radians(32)), 'XYZ')

    spacing = 4.6
    cols = min(title_cols, len(asset_names))
    rows = math.ceil(len(asset_names) / cols)

    for idx, fname in enumerate(asset_names):
        path = os.path.join(MODELS_DIR, fname)
        if not os.path.exists(path):
            continue
        bpy.ops.import_scene.gltf(filepath=path)
        imported = [o for o in bpy.context.selected_objects if o.type == 'MESH']
        if not imported:
            continue
        bpy.context.view_layer.objects.active = imported[0]
        if len(imported) > 1:
            bpy.ops.object.join()
        obj = bpy.context.view_layer.objects.active
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        mn, mx = compute_bounds(obj)
        sz = mx - mn
        max_dim = max(sz.x, sz.y, sz.z, 0.01)
        sf = 2.6 / max_dim
        obj.scale *= sf
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        mn, mx = compute_bounds(obj)
        r = idx // cols
        c = idx % cols
        gx = (c - (cols - 1) * 0.5) * spacing
        gy = ((rows - 1) * 0.5 - r) * spacing
        obj.location = Vector((gx - (mn.x + mx.x) * 0.5, gy - (mn.y + mx.y) * 0.5, -mn.z))

    # Neutral light grey floor
    bpy.ops.mesh.primitive_plane_add(size=60.0, location=(0, 0, -0.02))
    fl = bpy.context.active_object
    fm = bpy.data.materials.new("Floor")
    fm.use_nodes = True
    fm.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value = (0.58, 0.64, 0.70, 1.0)
    fl.data.materials.append(fm)

    # Angled camera framing whole grid
    cam_dist = max(cols, rows) * spacing * 0.95 + 6.5
    bpy.ops.object.camera_add(location=(0.0, -cam_dist * 1.15, cam_dist * 0.52))
    cam = bpy.context.active_object
    direction = Vector((0.0, 0.0, 0.9)) - cam.location
    cam.rotation_euler = direction.to_track_quat('-Z', 'Y').to_euler()
    cam.data.lens = 35
    scene.camera = cam

    scene.render.filepath = out_path
    bpy.ops.render.render(write_still=True)
    print(f"Rendered contact sheet: {out_path}")


def main():
    fix_cactus()
    build_glacial_serac()
    fix_textured_asset("ice_boulder.glb", "ice_fill", "ice_boulder_Image_2.png", roughness=0.40)
    fix_textured_asset("rock_scree_boulder.glb", "granite", "rock_scree_boulder_Image_0.jpg", roughness=0.90)
    fix_textured_asset("rock_mountain_cliff.glb", "slate_cliff", "rock_mountain_cliff_Image_9.png", roughness=0.88)

    render_contact_sheet([
        "flora_desert_cactus.glb",
        "ice_spire.glb",
        "ice_boulder.glb",
        "rock_scree_boulder.glb",
        "rock_mountain_cliff.glb",
    ], OUT_CHK_EDITED, title_cols=5)

    render_contact_sheet([
        "flora_cactus_cluster.glb",
        "flora_desert_succulent.glb",
        "flower_meadow_cluster.glb",
        "flora_meadow_clover.glb",
        "bush_jungle.glb",
        "fern_bush.glb",
        "flora_tundra_frostgrass.glb",
        "flora_tundra_snowdrops.glb",
    ], OUT_CHK_FLORA, title_cols=4)


if __name__ == "__main__":
    main()
