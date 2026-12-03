#!/usr/bin/env python3
"""
download_and_prep_cc0_assets.py

Automated CC0 Low-Poly 3D Asset Pipeline for Expedition Horizon (Phase 4).
1. Downloads free unauthenticated CC0 low-poly model packs from Kenney.nl.
2. Extracts specific biome flora, trees, boulders, fences, signs, and cacti.
3. Uses Blender 5.2.1 LTS headless to:
   - Recenter origins on X/Y (0, 0)
   - Ground base exactly at Z = 0
   - Join all sub-meshes into a single unified Mesh (ensuring Godot MultiMesh receives the complete model)
   - Apply clean flat facet shading
   - Export sanitized .glb assets to res://assets/models/environment/
"""

import os
import sys
import json
import zipfile
import subprocess
import urllib.request

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
SCRATCH_DIR = os.path.join(WORKSPACE_DIR, "scratch")
RAW_MODELS_DIR = os.path.join(SCRATCH_DIR, "raw_kenney_models")
OUTPUT_ENV_DIR = os.path.join(WORKSPACE_DIR, "assets", "models", "environment")
BLENDER_BIN = os.path.join(WORKSPACE_DIR, "blender-5.2.1-linux-x64", "blender-5.2.1-linux-x64", "blender")

KENNEY_NATURE_ZIP_URL = "https://kenney.nl/media/pages/assets/nature-kit/37ac38a37b-1677698939/kenney_nature-kit.zip"
ZIP_CACHE_PATH = os.path.join(SCRATCH_DIR, "kenney_nature-kit.zip")

# Mapping of target environment asset name -> (source_path_in_zip, target_height_m)
ASSET_MAPPINGS = {
    # Alpine & Temperate Trees
    "tree_pine_tall.glb": ("Models/GLTF format/tree_pineTallA.glb", 7.5),
    "tree_pine_snowy.glb": ("Models/GLTF format/tree_pineDefaultA.glb", 6.0),
    "tree_deciduous_birch.glb": ("Models/GLTF format/tree_default.glb", 5.5),
    
    # Jungle & Desert Foliage
    "tree_palm.glb": ("Models/GLTF format/tree_palmTall.glb", 6.8),
    "tree_jungle_giant.glb": ("Models/GLTF format/tree_detailed.glb", 8.5),
    "flora_desert_cactus.glb": ("Models/GLTF format/cactus_tall.glb", 2.6),
    "flora_desert_succulent.glb": ("Models/GLTF format/cactus_short.glb", 1.0),
    "fern_bush.glb": ("Models/GLTF format/plant_bush.glb", 1.2),
    
    # Rocks & Boulders
    "rock_mountain_cliff.glb": ("Models/GLTF format/rock_largeA.glb", 3.2),
    "rock_scree_boulder.glb": ("Models/GLTF format/rock_tallA.glb", 2.6),
    "rock_mossy.glb": ("Models/GLTF format/rock_largeB.glb", 2.2),
    "rock_canyon_sandstone.glb": ("Models/GLTF format/rock_largeD.glb", 2.8),
    
    # Infrastructure & Camp Decor
    "camp_fence.glb": ("Models/GLTF format/fence_simple.glb", 1.2),
    "road_sign_arrow.glb": ("Models/GLTF format/sign.glb", 1.8),
}

BLENDER_PROCESS_SCRIPT = """
import bpy
import sys
import os
from mathutils import Vector

def process_model(in_path, out_path, target_height):
    # 1. Reset Scene
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if not bpy.data.collections:
        col = bpy.data.collections.new("Scene Collection")
        bpy.context.scene.collection.children.link(col)

    # 2. Import glTF/GLB
    bpy.ops.import_scene.gltf(filepath=in_path)

    # 3. Gather mesh objects
    mesh_objs = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if not mesh_objs:
        print(f"ERROR: No mesh objects found in {in_path}")
        return False

    # Clear parent hierarchies to avoid nested transform skewing
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # 4. Join all meshes into a single unified mesh
    bpy.context.view_layer.objects.active = mesh_objs[0]
    for o in mesh_objs:
        o.select_set(True)
    bpy.ops.object.join()

    unified_obj = bpy.context.active_object
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # 5. Measure Bounding Box in World Coordinates
    min_x, max_x = 1e9, -1e9
    min_y, max_y = 1e9, -1e9
    min_z, max_z = 1e9, -1e9

    for c in unified_obj.bound_box:
        world_c = unified_obj.matrix_world @ Vector(c)
        min_x = min(min_x, world_c.x)
        max_x = max(max_x, world_c.x)
        min_y = min(min_y, world_c.y)
        max_y = max(max_y, world_c.y)
        min_z = min(min_z, world_c.z)
        max_z = max(max_z, world_c.z)

    # 6. Center X and Y origins exactly at (0, 0)
    center_x = (min_x + max_x) * 0.5
    center_y = (min_y + max_y) * 0.5
    unified_obj.location.x -= center_x
    unified_obj.location.y -= center_y

    # 7. Ground base exactly at Z = 0
    unified_obj.location.z -= min_z
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    # 8. Scale to target height if specified
    cur_h = max(0.01, max_z - min_z)
    if target_height is not None and target_height > 0:
        scale_f = target_height / cur_h
        unified_obj.scale = (scale_f, scale_f, scale_f)
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

    # Re-ground after scaling to ensure base remains at Z = 0.0
    min_z_scaled = min((unified_obj.matrix_world @ Vector(c)).z for c in unified_obj.bound_box)
    unified_obj.location.z -= min_z_scaled
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    # 9. Set flat shading for stylized low-poly aesthetic
    bpy.ops.object.shade_flat()

    # 10. Export sanitized glTF binary
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format='GLB',
        use_selection=True,
        export_apply=True,
        export_yup=True
    )
    print(f"SUCCESS: Processed {os.path.basename(out_path)} (H={target_height}m)")
    return True

if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:]
    in_file = args[0]
    out_file = args[1]
    target_h = float(args[2]) if len(args) > 2 else 0.0
    process_model(in_file, out_file, target_h)
"""

def download_file(url, dest_path):
    print(f"Downloading CC0 asset pack from: {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (ExpeditionHorizon Asset Pipeline)"})
    with urllib.request.urlopen(req) as resp, open(dest_path, "wb") as out_f:
        total = int(resp.headers.get("Content-Length", 0))
        downloaded = 0
        chunk_size = 64 * 1024
        while True:
            chunk = resp.read(chunk_size)
            if not chunk:
                break
            out_f.write(chunk)
            downloaded += len(chunk)
            if total > 0:
                percent = (downloaded / total) * 100
                sys.stdout.write(f"\r  Progress: {downloaded}/{total} bytes ({percent:.1f}%)")
                sys.stdout.flush()
    print("\nDownload complete.")

def main():
    os.makedirs(SCRATCH_DIR, exist_ok=True)
    os.makedirs(RAW_MODELS_DIR, exist_ok=True)
    os.makedirs(OUTPUT_ENV_DIR, exist_ok=True)

    # Step 1: Download or use cached Kenney nature kit zip
    if not os.path.exists(ZIP_CACHE_PATH) or os.path.getsize(ZIP_CACHE_PATH) < 1000000:
        download_file(KENNEY_NATURE_ZIP_URL, ZIP_CACHE_PATH)
    else:
        print(f"Using cached CC0 nature pack: {ZIP_CACHE_PATH}")

    # Step 2: Extract required models
    print("\nExtracting target models from CC0 pack...")
    with zipfile.ZipFile(ZIP_CACHE_PATH, "r") as z:
        for out_name, (zip_path, _) in ASSET_MAPPINGS.items():
            if zip_path in z.namelist():
                extracted_path = os.path.join(RAW_MODELS_DIR, os.path.basename(zip_path))
                with open(extracted_path, "wb") as f:
                    f.write(z.read(zip_path))
                print(f"  Extracted: {zip_path} -> {extracted_path}")
            else:
                print(f"  WARNING: {zip_path} not found in zip archive!")

    # Step 3: Write temporary Blender processing script
    blender_script_path = os.path.join(SCRATCH_DIR, "_blender_ground_and_join.py")
    with open(blender_script_path, "w") as f:
        f.write(BLENDER_PROCESS_SCRIPT)

    # Step 4: Process each model through Blender 5.2.1 LTS
    print(f"\nProcessing assets with Blender: {BLENDER_BIN}")
    processed_count = 0
    manifest = {}

    for out_name, (zip_path, target_h) in ASSET_MAPPINGS.items():
        raw_glb = os.path.join(RAW_MODELS_DIR, os.path.basename(zip_path))
        if not os.path.exists(raw_glb):
            print(f"Skipping {out_name}, missing raw file: {raw_glb}")
            continue

        out_glb = os.path.join(OUTPUT_ENV_DIR, out_name)
        cmd = [
            BLENDER_BIN,
            "-b",
            "-P", blender_script_path,
            "--",
            raw_glb,
            out_glb,
            str(target_h)
        ]

        res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if res.returncode == 0 and os.path.exists(out_glb):
            processed_count += 1
            file_sz = os.path.getsize(out_glb)
            manifest[out_name] = {
                "source": zip_path,
                "target_height_m": target_h,
                "output_path": os.path.relpath(out_glb, WORKSPACE_DIR),
                "size_bytes": file_sz,
                "grounded_base": "Z=0.0",
                "centered_xy": "(0, 0)"
            }
            print(f"  ✓ [{processed_count}/{len(ASSET_MAPPINGS)}] {out_name} ({file_sz} bytes, H={target_h}m)")
        else:
            print(f"  ❌ FAILED to process {out_name}:")
            print(res.stderr[:300])

    # Save manifest
    manifest_path = os.path.join(OUTPUT_ENV_DIR, "cc0_environment_manifest.json")
    with open(manifest_path, "w") as f:
        json.dump(manifest, f, indent=2)

    print(f"\nPipeline finished. {processed_count}/{len(ASSET_MAPPINGS)} CC0 environment models installed in {OUTPUT_ENV_DIR}")
    print(f"Manifest written to: {manifest_path}")

if __name__ == "__main__":
    main()
