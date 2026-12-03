class_name TerrainChunk
extends Node3D

## TerrainChunk
## Procedurally generates a seamless spherical heightmap mesh, faceted local water surface,
## physics collider, and biome vegetation for a sector of the Cube-Sphere planet.
## Completely thread-safe and runs concurrently on WorkerThreadPool.

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const VegetationSpawnerClass = preload("res://scripts/world/vegetation_spawner.gd")

# Chunk coordinates on Cube-Sphere
var face_index: int = 0
var chunk_cx: int = 0
var chunk_cy: int = 0
var chunks_per_face: int = 16
var subdivisions: int = 24

var mesh_instance: MeshInstance3D
var water_mesh_instance: MeshInstance3D
var static_body: StaticBody3D
var collision_shape: CollisionShape3D
var veg_spawner: VegetationSpawner

var cached_verts: PackedVector3Array
var cached_normals: PackedVector3Array
var cached_indices: PackedInt32Array
var collision_active: bool = false
var has_vegetation: bool = false
var chunk_center_world: Vector3 = Vector3.ZERO

static var terrain_shader_mat: ShaderMaterial
static var water_shader_mat: ShaderMaterial

static func _get_material() -> ShaderMaterial:
	if not terrain_shader_mat:
		terrain_shader_mat = ShaderMaterial.new()
		terrain_shader_mat.shader = load("res://assets/shaders/terrain_biome.gdshader")
		terrain_shader_mat.set_shader_parameter("planet_radius", BiomeManagerClass.PLANET_RADIUS)
		terrain_shader_mat.set_shader_parameter("water_level", BiomeManagerClass.WATER_LEVEL)
	return terrain_shader_mat

static func _get_water_material() -> ShaderMaterial:
	if not water_shader_mat:
		water_shader_mat = ShaderMaterial.new()
		water_shader_mat.shader = load("res://assets/shaders/water.gdshader")
	return water_shader_mat

func _init(f_idx: int = 0, c_x: int = 0, c_y: int = 0, c_per_face: int = 16, subs: int = 24) -> void:
	face_index = f_idx
	chunk_cx = c_x
	chunk_cy = c_y
	chunks_per_face = c_per_face
	subdivisions = subs

func _setup_nodes() -> void:
	if mesh_instance:
		return
	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "TerrainMesh"
	mesh_instance.material_override = _get_material()
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mesh_instance)

	water_mesh_instance = MeshInstance3D.new()
	water_mesh_instance.name = "WaterMesh"
	water_mesh_instance.material_override = _get_water_material()
	water_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water_mesh_instance)

	static_body = StaticBody3D.new()
	static_body.name = "TerrainCollider"
	add_child(static_body)

	collision_shape = CollisionShape3D.new()
	collision_shape.name = "CollisionShape"
	static_body.add_child(collision_shape)

	if not veg_spawner:
		veg_spawner = VegetationSpawner.new()
		veg_spawner.name = "VegetationSpawner"
		add_child(veg_spawner)

func _ready() -> void:
	_setup_nodes()

## Maps local face coordinate (u, v) in [-1, 1] to 3D cube point
static func get_cube_point(f_idx: int, u: float, v: float) -> Vector3:
	match f_idx:
		0: return Vector3(u, v, 1.0)        # +Z (Front)
		1: return Vector3(-u, v, -1.0)      # -Z (Back)
		2: return Vector3(1.0, v, -u)       # +X (Right)
		3: return Vector3(-1.0, v, u)       # -X (Left)
		4: return Vector3(u, 1.0, -v)       # +Y (North Pole)
		5: return Vector3(u, -1.0, v)       # -Y (South Pole)
	return Vector3(u, v, 1.0)

## Pure thread-safe data generation for a Cube-Sphere chunk
static func build_chunk_data(
	f_idx: int,
	cx: int,
	cy: int,
	c_per_face: int,
	subs: int,
	biome_mgr: BiomeManagerClass,
	is_near_player: bool,
	build_landmarks: bool = true
) -> Dictionary:
	var u_step_span: float = 2.0 / float(c_per_face)
	var v_step_span: float = 2.0 / float(c_per_face)

	var u_min: float = -1.0 + float(cx) * u_step_span
	var u_max: float = u_min + u_step_span
	var v_min: float = -1.0 + float(cy) * v_step_span
	var v_max: float = v_min + v_step_span

	var vert_count_per_side: int = subs + 1
	var total_verts: int = vert_count_per_side * vert_count_per_side

	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var uvs: PackedVector2Array = PackedVector2Array()
	var uvs2: PackedVector2Array = PackedVector2Array()
	var indices: PackedInt32Array = PackedInt32Array()

	verts.resize(total_verts)
	normals.resize(total_verts)
	colors.resize(total_verts)
	uvs.resize(total_verts)
	uvs2.resize(total_verts)

	var center_u: float = (u_min + u_max) * 0.5
	var center_v: float = (v_min + v_max) * 0.5
	var center_cube: Vector3 = get_cube_point(f_idx, center_u, center_v)
	var center_dir: Vector3 = center_cube.normalized()
	var chunk_center: Vector3 = center_dir * (BiomeManagerClass.PLANET_RADIUS + biome_mgr.get_height_3d(center_dir))

	var has_water: bool = false

	# Pass 1: Spherical vertex positions, biome weights, river/moisture metadata
	for iv in range(vert_count_per_side):
		var v_ratio: float = float(iv) / float(subs)
		var v_val: float = lerpf(v_min, v_max, v_ratio)

		for iu in range(vert_count_per_side):
			var u_ratio: float = float(iu) / float(subs)
			var u_val: float = lerpf(u_min, u_max, u_ratio)
			var index: int = iv * vert_count_per_side + iu

			var cube_p: Vector3 = get_cube_point(f_idx, u_val, v_val)
			var sphere_dir: Vector3 = cube_p.normalized()

			var h: float = biome_mgr.get_height_3d(sphere_dir)
			if h < BiomeManagerClass.WATER_LEVEL + 0.65:
				has_water = true

			var w: Dictionary = biome_mgr.get_biome_weights_3d(sphere_dir, h)
			var river_f: float = biome_mgr.get_river_factor_3d(sphere_dir)
			var moist: float = biome_mgr.get_moisture_3d(sphere_dir)
			var vert_pos: Vector3 = sphere_dir * (BiomeManagerClass.PLANET_RADIUS + h)

			verts[index] = vert_pos
			uvs[index] = Vector2(u_val * 4.0, v_val * 4.0)
			colors[index] = Color(w["jungle"], w["mountain"], w["glacier"], w["foothills"])
			uvs2[index] = Vector2(river_f, moist)

	# Pass 2: Normals via spherical tangent grid
	for iv in range(vert_count_per_side):
		var iv_prev: int = maxi(0, iv - 1) * vert_count_per_side
		var iv_next: int = mini(vert_count_per_side - 1, iv + 1) * vert_count_per_side
		var iv_cur: int = iv * vert_count_per_side

		for iu in range(vert_count_per_side):
			var iu_prev: int = maxi(0, iu - 1)
			var iu_next: int = mini(vert_count_per_side - 1, iu + 1)
			var index: int = iv_cur + iu

			var p_l: Vector3 = verts[iv_cur + iu_prev]
			var p_r: Vector3 = verts[iv_cur + iu_next]
			var p_d: Vector3 = verts[iv_prev + iu]
			var p_u: Vector3 = verts[iv_next + iu]

			var tan_u: Vector3 = p_r - p_l
			var tan_v: Vector3 = p_u - p_d
			var n: Vector3 = tan_u.cross(tan_v).normalized()

			if n.dot(verts[index]) < 0.0:
				n = -n
			normals[index] = n

	# Pass 3: Triangles (outward facing winding for physics & rendering)
	indices.resize(subs * subs * 6)
	var idx: int = 0
	for iv in range(subs):
		for iu in range(subs):
			var i0: int = iv * vert_count_per_side + iu
			var i1: int = i0 + 1
			var i2: int = (iv + 1) * vert_count_per_side + iu
			var i3: int = i2 + 1

			var test_n: Vector3 = (verts[i1] - verts[i0]).cross(verts[i2] - verts[i0])
			if test_n.dot(verts[i0]) >= 0.0:
				indices[idx] = i0
				indices[idx + 1] = i2
				indices[idx + 2] = i1
				indices[idx + 3] = i1
				indices[idx + 4] = i2
				indices[idx + 5] = i3
			else:
				indices[idx] = i0
				indices[idx + 1] = i1
				indices[idx + 2] = i2
				indices[idx + 3] = i1
				indices[idx + 4] = i3
				indices[idx + 5] = i2

			idx += 6

	# Pass 4: Local Faceted Water Mesh if this chunk intersects WATER_LEVEL
	var water_data: Dictionary = {}
	if has_water:
		water_data = _build_water_surface_data(f_idx, u_min, u_max, v_min, v_max, maxi(8, subs / 2))

	# Pass 5: Vegetation & Landmark Data
	var veg_data: Dictionary = {}
	if is_near_player:
		veg_data = VegetationSpawnerClass.build_vegetation_data_spherical(
			f_idx,
			cx,
			cy,
			c_per_face,
			biome_mgr,
			verts,
			normals,
			subs,
			false
		)
	elif build_landmarks:
		var lmarks: Array = VegetationSpawnerClass.get_chunk_landmarks_spherical(
			f_idx, cx, cy, c_per_face, biome_mgr
		)
		if not lmarks.is_empty():
			veg_data = {
				"culled": true,
				"landmarks": lmarks,
				"is_near_player": false
			}

	return {
		"face": f_idx,
		"cx": cx,
		"cy": cy,
		"chunk_center": chunk_center,
		"verts": verts,
		"normals": normals,
		"colors": colors,
		"uvs": uvs,
		"uvs2": uvs2,
		"indices": indices,
		"has_water": has_water,
		"water_data": water_data,
		"veg_data": veg_data,
		"is_near_player": is_near_player
	}

static func _build_water_surface_data(f_idx: int, u_min: float, u_max: float, v_min: float, v_max: float, w_subs: int) -> Dictionary:
	var w_r: float = BiomeManagerClass.PLANET_RADIUS + BiomeManagerClass.WATER_LEVEL
	var side: int = w_subs + 1
	var total: int = side * side
	var w_verts := PackedVector3Array()
	var w_norms := PackedVector3Array()
	var w_uvs := PackedVector2Array()
	var w_idx := PackedInt32Array()
	w_verts.resize(total)
	w_norms.resize(total)
	w_uvs.resize(total)
	w_idx.resize(w_subs * w_subs * 6)

	for iv in range(side):
		var v_val: float = lerpf(v_min, v_max, float(iv) / float(w_subs))
		for iu in range(side):
			var u_val: float = lerpf(u_min, u_max, float(iu) / float(w_subs))
			var i: int = iv * side + iu
			var s_dir: Vector3 = get_cube_point(f_idx, u_val, v_val).normalized()
			w_verts[i] = s_dir * w_r
			w_norms[i] = s_dir
			w_uvs[i] = Vector2(u_val * 8.0, v_val * 8.0)

	var ptr: int = 0
	for iv in range(w_subs):
		for iu in range(w_subs):
			var i0: int = iv * side + iu
			var i1: int = i0 + 1
			var i2: int = (iv + 1) * side + iu
			var i3: int = i2 + 1
			var tn: Vector3 = (w_verts[i1] - w_verts[i0]).cross(w_verts[i2] - w_verts[i0])
			if tn.dot(w_verts[i0]) >= 0.0:
				w_idx[ptr] = i0; w_idx[ptr + 1] = i2; w_idx[ptr + 2] = i1
				w_idx[ptr + 3] = i1; w_idx[ptr + 4] = i2; w_idx[ptr + 5] = i3
			else:
				w_idx[ptr] = i0; w_idx[ptr + 1] = i1; w_idx[ptr + 2] = i2
				w_idx[ptr + 3] = i1; w_idx[ptr + 4] = i3; w_idx[ptr + 5] = i2
			ptr += 6

	return {
		"verts": w_verts,
		"normals": w_norms,
		"uvs": w_uvs,
		"indices": w_idx
	}

## Applies pre-computed chunk data to SceneTree
func apply_chunk_data(data: Dictionary, enable_collision: bool = true) -> void:
	_setup_nodes()

	var verts: PackedVector3Array = data["verts"]
	var normals: PackedVector3Array = data["normals"]
	var indices: PackedInt32Array = data["indices"]
	cached_verts = verts
	cached_normals = normals
	cached_indices = indices
	chunk_center_world = data.get("chunk_center", Vector3.ZERO)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = data["uvs"]
	arrays[Mesh.ARRAY_TEX_UV2] = data["uvs2"]
	arrays[Mesh.ARRAY_COLOR] = data["colors"]
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh_instance.mesh = mesh

	var w_data: Dictionary = data.get("water_data", {})
	if not w_data.is_empty():
		var w_arrays: Array = []
		w_arrays.resize(Mesh.ARRAY_MAX)
		w_arrays[Mesh.ARRAY_VERTEX] = w_data["verts"]
		w_arrays[Mesh.ARRAY_NORMAL] = w_data["normals"]
		w_arrays[Mesh.ARRAY_TEX_UV] = w_data["uvs"]
		w_arrays[Mesh.ARRAY_INDEX] = w_data["indices"]
		var w_mesh := ArrayMesh.new()
		w_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, w_arrays)
		water_mesh_instance.mesh = w_mesh
		water_mesh_instance.visible = true
	else:
		water_mesh_instance.mesh = null
		water_mesh_instance.visible = false

	if enable_collision:
		build_collision()

	var veg_data: Dictionary = data.get("veg_data", {})
	if veg_spawner and not veg_data.is_empty():
		veg_spawner.apply_vegetation_data(veg_data)
		has_vegetation = not veg_data.get("culled", false)

func apply_vegetation_only(veg_data: Dictionary) -> void:
	if veg_spawner and not veg_data.is_empty():
		veg_spawner.apply_vegetation_data(veg_data)
		has_vegetation = not veg_data.get("culled", false)

func clear_vegetation_keep_landmarks() -> void:
	if veg_spawner:
		veg_spawner.clear_scatter_only()
	has_vegetation = false

func has_collision() -> bool:
	return collision_active

func build_collision() -> void:
	if collision_active:
		return
	if cached_verts.size() > 0 and cached_indices.size() > 0:
		if not collision_shape:
			collision_shape = CollisionShape3D.new()
			collision_shape.name = "CollisionShape"
			static_body.add_child(collision_shape)
		var faces: PackedVector3Array = PackedVector3Array()
		faces.resize(cached_indices.size())
		for i in range(cached_indices.size()):
			faces[i] = cached_verts[cached_indices[i]]

		var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		shape.backface_collision = false
		collision_shape.shape = shape
	collision_active = true

func remove_collision() -> void:
	if not collision_active:
		return
	if collision_shape:
		collision_shape.shape = null
	collision_active = false

func clear() -> void:
	remove_collision()
	cached_verts = PackedVector3Array()
	cached_normals = PackedVector3Array()
	cached_indices = PackedInt32Array()
	has_vegetation = false
	if mesh_instance:
		mesh_instance.mesh = null
	if water_mesh_instance:
		water_mesh_instance.mesh = null
	if collision_shape:
		collision_shape.shape = null
	if veg_spawner:
		veg_spawner.clear()
