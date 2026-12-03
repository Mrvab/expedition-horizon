import bpy

# Clear existing objects
bpy.ops.wm.read_factory_settings(use_empty=True)

# Create a test cube
bpy.ops.mesh.primitive_cube_add(size=2.0, location=(0, 0, 1.0))
obj = bpy.context.active_object
obj.name = "TestCube"

# Create material
mat = bpy.data.materials.new(name="TestMat")
mat.use_nodes = True
bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
bsdf.inputs['Base Color'].default_value = (0.8, 0.2, 0.2, 1.0)
bsdf.inputs['Roughness'].default_value = 0.4
obj.data.materials.append(mat)

# Export glTF
output_path = "/home/mino/gamePro/driveopenworld/assets/models/test_cube.glb"
bpy.ops.export_scene.gltf(filepath=output_path, export_format='GLB')
print("Exported successfully to:", output_path)
