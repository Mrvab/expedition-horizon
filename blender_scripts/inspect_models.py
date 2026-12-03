import bpy
import mathutils
import os

raw_dirs = ['defender_4x4', 'stratos_rally', 'vintage_pickup']

for name in raw_dirs:
    bpy.ops.wm.read_homefile(use_empty=True)
    gltf_path = os.path.join('scratch/sketchfab_raw', name, 'scene.gltf')
    bpy.ops.import_scene.gltf(filepath=gltf_path)
    print(f'==============================')
    print(f'INSPECTING {name}:')
    print(f'==============================')
    objs = [o for o in bpy.data.objects]
    mesh_objs = [o for o in objs if o.type == 'MESH']
    print(f'Total objects: {len(objs)}, Meshes: {len(mesh_objs)}')
    
    min_c = [float('inf')]*3
    max_c = [float('-inf')]*3
    for o in mesh_objs:
        for corner in o.bound_box:
            world_c = o.matrix_world @ mathutils.Vector(corner)
            for i in range(3):
                min_c[i] = min(min_c[i], world_c[i])
                max_c[i] = max(max_c[i], world_c[i])
    dims = [max_c[i] - min_c[i] for i in range(3)]
    print(f'Overall bounds: X={dims[0]:.2f}, Y={dims[1]:.2f}, Z={dims[2]:.2f}')
    print(f'Min: {[round(x, 2) for x in min_c]}')
    print(f'Max: {[round(x, 2) for x in max_c]}')
    print('Mesh objects detail:')
    for o in mesh_objs:
        o_min = [float('inf')]*3
        o_max = [float('-inf')]*3
        for corner in o.bound_box:
            world_c = o.matrix_world @ mathutils.Vector(corner)
            for i in range(3):
                o_min[i] = min(o_min[i], world_c[i])
                o_max[i] = max(o_max[i], world_c[i])
        o_dims = [round(o_max[i] - o_min[i], 2) for i in range(3)]
        o_center = [round((o_min[i] + o_max[i])*0.5, 2) for i in range(3)]
        print(f'  - {o.name}: Dims={o_dims}, Center={o_center}')

