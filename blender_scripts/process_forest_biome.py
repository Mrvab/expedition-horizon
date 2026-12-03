"""
process_forest_biome.py
Processes the Sketchfab 'Low Poly Forest' (by mikeW, CC-BY 4.0) into optimized game assets
for Expedition Horizon in Godot 4.7 Forward+.
1. forest_riverbank_grove.glb: High-impact scenic diorama featuring blooming flower meadows,
   rocky riverbank, multi-tiered evergreen and deciduous trees, and faceted water.
2. flower_meadow_cluster.glb: Instanced ground-cover blooming flower patch for lowlands/riverbanks.
"""

import bpy
import os
import math
from mathutils import Vector, Matrix

INPUT_FILE = "/home/mino/Downloads/low_poly_forest.glb"
OUTPUT_DIR = os.path.abspath("assets/models")
os.makedirs(OUTPUT_DIR, exist_ok=True)

def process_scenic_grove():
    print("\n--- Processing Scenic Forest Grove Landmark ---")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=INPUT_FILE)

    # Scale by 4.0 so trees reach 10-12m natural exploration scale
    SCALE_FACTOR = 4.0
    for obj in bpy.context.scene.objects:
        if not obj.parent:
            obj.scale = Vector((SCALE_FACTOR, SCALE_FACTOR, SCALE_FACTOR))
    bpy.context.view_layer.update()

    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    # Ensure all meshes have flat shading
    for obj in bpy.context.scene.objects:
        if obj.type == 'MESH':
            bpy.context.view_layer.objects.active = obj
            bpy.ops.object.shade_flat()

    output_path = os.path.join(OUTPUT_DIR, "forest_riverbank_grove.glb")
    print(f"Exporting scenic grove -> {output_path}")
    bpy.ops.export_scene.gltf(
        filepath=output_path,
        export_format='GLB',
        use_selection=False,
        export_apply=True
    )
    print("✓ Successfully exported forest_riverbank_grove.glb")

def process_meadow_patch():
    print("\n--- Processing Meadow Flower Patch ---")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=INPUT_FILE)

    # Select only petal/flower meshes
    petal_objects = [o for o in bpy.data.objects if o.type == 'MESH' and ('petal_a' in o.name or 'petal_b' in o.name)]
    
    # Keep only the first petal cluster
    keep_petals = petal_objects[:2] if len(petal_objects) >= 2 else petal_objects
    
    # Delete everything else
    for o in list(bpy.data.objects):
        if o not in keep_petals and o.type == 'MESH':
            bpy.data.objects.remove(o, do_unlink=True)
        elif o.type == 'EMPTY':
            bpy.data.objects.remove(o, do_unlink=True)

    bpy.ops.object.select_all(action='SELECT')
    if bpy.context.selected_objects:
        bpy.context.view_layer.objects.active = bpy.context.selected_objects[0]
        if len(bpy.context.selected_objects) > 1:
            bpy.ops.object.join()
        
        main_patch = bpy.context.active_object
        main_patch.name = "FlowerMeadowPatch"
        
        # Center origin
        bpy.ops.object.origin_set(type='ORIGIN_GEOMETRY', center='BOUNDS')
        main_patch.location = Vector((0, 0, 0))
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        bpy.ops.object.shade_flat()

        output_path = os.path.join(OUTPUT_DIR, "flower_meadow_cluster.glb")
        print(f"Exporting flower meadow patch -> {output_path}")
        bpy.ops.export_scene.gltf(
            filepath=output_path,
            export_format='GLB',
            use_selection=True,
            export_apply=True
        )
        print("✓ Successfully exported flower_meadow_cluster.glb")

if __name__ == "__main__":
    process_scenic_grove()
    process_meadow_patch()
