class_name TerrainChunk
extends Node3D

## TerrainChunk
## Procedurally generates a seamless spherical heightmap mesh, faceted local water surface,
## physics collider, and biome vegetation for a sector of the Cube-Sphere planet.
## Supports 3 adaptive LODs (MACRO_COARSE 24x24, MACRO_MEDIUM 48x48, SUBTILED 8x8 micro-tiles)
## with power-of-2 boundary edge stitching and persistent destruction deformation overlays.

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const SettlementLayoutClass = preload("res://scripts/world/settlement_layout.gd")
const VegetationSpawnerClass = preload("res://scripts/world/vegetation_spawner.gd")
const PlanetDestructionClass = preload("res://scripts/world/planet_destruction_manager.gd")

enum LODMode {
	MACRO_COARSE,
	MACRO_MEDIUM,
	SUBTILED
}

const SUBTILES_PER_SIDE: int = 8
const SUBTILE_MAX_SUBS: int = 48

class SubTileData:
	extends RefCounted
	var sx: int = 0
	var sy: int = 0
	var mesh_inst: MeshInstance3D = null
	var col_shape: CollisionShape3D = null
	var deform_mat: ShaderMaterial = null
	var deform_img: Image = null
	var deform_tex: ImageTexture = null
	var trail_img: Image = null
	var trail_tex: ImageTexture = null
	var has_trail_tex: bool = false

	var base_ready: bool = false
	var base_subs: int = 0
	var base_dirs: PackedVector3Array = PackedVector3Array()
	var base_heights: PackedFloat32Array = PackedFloat32Array()
	var base_colors: PackedColorArray = PackedColorArray()
	var base_uvs: PackedVector2Array = PackedVector2Array()
	var base_uvs2: PackedVector2Array = PackedVector2Array()

	var current_subs: int = 0
	var planned_subs: int = 0
	var last_edge_segs: Vector4i = Vector4i(-1, -1, -1, -1)
	var col_active: bool = false
	var center_world: Vector3 = Vector3.ZERO
	var cached_verts: PackedVector3Array = PackedVector3Array()
	var cached_indices: PackedInt32Array = PackedInt32Array()
	var has_water_dip: bool = false
	var max_abs_delta: float = 0.0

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
var subtiles_container: Node3D
var subtiles_col_body: StaticBody3D

var cached_verts: PackedVector3Array
var cached_normals: PackedVector3Array
var cached_indices: PackedInt32Array
var collision_active: bool = false
var has_vegetation: bool = false
var chunk_center_world: Vector3 = Vector3.ZERO

var lod_mode: LODMode = LODMode.MACRO_COARSE
var subtiles: Dictionary = {} # Vector2i(sx, sy) -> SubTileData
var subtiles_visible: bool = false
var has_water_surface: bool = false
var has_zone_mask: bool = false
var zone_mask_tex: ImageTexture = null
var zone_meta_tex: ImageTexture = null
var zone_mask_bytes: PackedByteArray = PackedByteArray()
var chunk_uv_min: Vector2 = Vector2.ZERO
var chunk_uv_span: Vector2 = Vector2(0.125, 0.125)
var chunk_zone_mat: ShaderMaterial = null

const ZONE_MASK_RES: int = 128

static var terrain_shader_mat: ShaderMaterial
static var water_shader_mat: ShaderMaterial
static var _fallback_zero_tex: ImageTexture
static var _active_deform_mats: Array[ShaderMaterial] = []
static var _active_zone_mats: Array[ShaderMaterial] = []
static var _current_wetness: float = 0.0

static func release_cached_resources() -> void:
	terrain_shader_mat = null
	water_shader_mat = null
	_fallback_zero_tex = null
	_active_deform_mats.clear()
	_active_zone_mats.clear()

static func set_settlement_shader_data(_clusters: Array[Dictionary]) -> void:
	pass

static func _get_fallback_zone_tex() -> ImageTexture:
	if _fallback_zero_tex == null:
		var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		img.set_pixel(0, 0, Color(0.0, 0.0, 0.0, 0.0))
		_fallback_zero_tex = ImageTexture.create_from_image(img)
	return _fallback_zero_tex

static func _get_material() -> ShaderMaterial:
	if not terrain_shader_mat:
		terrain_shader_mat = ShaderMaterial.new()
		terrain_shader_mat.shader = load("res://assets/shaders/terrain_biome.gdshader")
		terrain_shader_mat.set_shader_parameter("planet_radius", BiomeManagerClass.PLANET_RADIUS)
		terrain_shader_mat.set_shader_parameter("water_level", BiomeManagerClass.WATER_LEVEL)
		terrain_shader_mat.set_shader_parameter("has_deform_tex", false)
		terrain_shader_mat.set_shader_parameter("has_trail_tex", false)
		terrain_shader_mat.set_shader_parameter("has_zone_mask", false)
		terrain_shader_mat.set_shader_parameter("zone_mask_tex", _get_fallback_zone_tex())
		terrain_shader_mat.set_shader_parameter("zone_meta_tex", _get_fallback_zone_tex())
		terrain_shader_mat.set_shader_parameter("wetness_factor", _current_wetness)
	return terrain_shader_mat

func _get_chunk_material() -> ShaderMaterial:
	if has_zone_mask and chunk_zone_mat != null:
		return chunk_zone_mat
	return _get_material()

func _apply_zone_params_to_mat(mat: ShaderMaterial) -> void:
	if not mat:
		return
	if has_zone_mask and zone_mask_tex != null and zone_meta_tex != null:
		mat.set_shader_parameter("has_zone_mask", true)
		mat.set_shader_parameter("zone_mask_tex", zone_mask_tex)
		mat.set_shader_parameter("zone_meta_tex", zone_meta_tex)
		mat.set_shader_parameter("chunk_uv_min", chunk_uv_min)
		mat.set_shader_parameter("chunk_uv_span", chunk_uv_span)
	else:
		mat.set_shader_parameter("has_zone_mask", false)
		mat.set_shader_parameter("zone_mask_tex", _get_fallback_zone_tex())
		mat.set_shader_parameter("zone_meta_tex", _get_fallback_zone_tex())

func _create_subtile_deform_material(u_min: float, v_min: float, uv_span: float, tex: Texture2D, trail_t: Texture2D = null) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = _get_material().shader
	mat.set_shader_parameter("planet_radius", BiomeManagerClass.PLANET_RADIUS)
	mat.set_shader_parameter("water_level", BiomeManagerClass.WATER_LEVEL)
	mat.set_shader_parameter("wetness_factor", _current_wetness)
	mat.set_shader_parameter("has_deform_tex", tex != null)
	if tex != null:
		mat.set_shader_parameter("deform_tex", tex)
	mat.set_shader_parameter("has_trail_tex", trail_t != null)
	if trail_t != null:
		mat.set_shader_parameter("trail_tex", trail_t)
	mat.set_shader_parameter("tile_uv_min", Vector2(u_min, v_min))
	mat.set_shader_parameter("tile_uv_span", Vector2(uv_span, uv_span))
	_apply_zone_params_to_mat(mat)
	_active_deform_mats.append(mat)
	return mat

func apply_subtile_trail_tex(sx: int, sy: int, rgba_bytes: PackedByteArray) -> void:
	var st: SubTileData = subtiles.get(Vector2i(sx, sy), null)
	if st == null or not is_instance_valid(st.mesh_inst):
		return
	if rgba_bytes.size() == PlanetDestructionClass.TEX_BYTE_LEN:
		if st.trail_img == null:
			st.trail_img = Image.create_from_data(PlanetDestructionClass.TEX_RES, PlanetDestructionClass.TEX_RES, false, Image.FORMAT_RGBA8, rgba_bytes)
			st.trail_tex = ImageTexture.create_from_image(st.trail_img)
		else:
			st.trail_img.set_data(PlanetDestructionClass.TEX_RES, PlanetDestructionClass.TEX_RES, false, Image.FORMAT_RGBA8, rgba_bytes)
			st.trail_tex.update(st.trail_img)
		st.has_trail_tex = true
		if st.deform_mat == null:
			var c_span: float = 2.0 / float(chunks_per_face)
			var t_span: float = c_span / float(SUBTILES_PER_SIDE)
			var u0: float = -1.0 + float(chunk_cx) * c_span + float(sx) * t_span
			var v0: float = -1.0 + float(chunk_cy) * c_span + float(sy) * t_span
			st.deform_mat = _create_subtile_deform_material(u0, v0, t_span, st.deform_tex, st.trail_tex)
		else:
			st.deform_mat.set_shader_parameter("has_trail_tex", true)
			st.deform_mat.set_shader_parameter("trail_tex", st.trail_tex)
		st.mesh_inst.material_override = st.deform_mat
	else:
		st.has_trail_tex = false
		if st.deform_mat != null:
			if st.deform_tex != null:
				st.deform_mat.set_shader_parameter("has_trail_tex", false)
			else:
				_active_deform_mats.erase(st.deform_mat)
				st.deform_mat = null
				st.mesh_inst.material_override = _get_chunk_material()

static func set_wetness_factor(wet: float) -> void:
	_current_wetness = wet
	var base_mat := _get_material()
	if base_mat:
		base_mat.set_shader_parameter("wetness_factor", wet)
	for arr in [_active_deform_mats, _active_zone_mats]:
		for i in range(arr.size() - 1, -1, -1):
			var m: ShaderMaterial = arr[i]
			if is_instance_valid(m):
				m.set_shader_parameter("wetness_factor", wet)
			else:
				arr.remove_at(i)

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
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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

	subtiles_container = Node3D.new()
	subtiles_container.name = "SubTiles"
	subtiles_container.visible = false
	add_child(subtiles_container)

	subtiles_col_body = StaticBody3D.new()
	subtiles_col_body.name = "SubTilesCollider"
	subtiles_container.add_child(subtiles_col_body)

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

static func _sample_snapshot_delta(
	u_val: float,
	v_val: float,
	u_min: float,
	v_min: float,
	c_span: float,
	deform_snapshot: Dictionary
) -> float:
	if deform_snapshot.is_empty():
		return 0.0
	var st_dict: Dictionary = deform_snapshot.get("subtiles", {})
	if st_dict.is_empty():
		return 0.0
	var tile_span: float = c_span / float(SUBTILES_PER_SIDE)
	var rel_u: float = clampf((u_val - u_min) / tile_span, 0.0, float(SUBTILES_PER_SIDE) - 0.0001)
	var rel_v: float = clampf((v_val - v_min) / tile_span, 0.0, float(SUBTILES_PER_SIDE) - 0.0001)
	var sx: int = clampi(int(floor(rel_u)), 0, SUBTILES_PER_SIDE - 1)
	var sy: int = clampi(int(floor(rel_v)), 0, SUBTILES_PER_SIDE - 1)
	var st_entry: Dictionary = st_dict.get(Vector2i(sx, sy), {})
	if st_entry.is_empty() or not bool(st_entry.get("has_height", false)):
		return 0.0
	var h_arr: PackedFloat32Array = st_entry["height_delta"]
	var lu: float = rel_u - float(sx)
	var lv: float = rel_v - float(sy)
	return PlanetDestructionClass.sample_tile_height_delta_bilinear(h_arr, lu, lv)

static func _compute_normals_and_indices(
	verts: PackedVector3Array,
	subs: int,
	normals_out: PackedVector3Array,
	indices_out: PackedInt32Array
) -> void:
	var vert_count_per_side: int = subs + 1
	normals_out.resize(verts.size())
	for iv in range(vert_count_per_side):
		var iv_prev: int = maxi(0, iv - 1) * vert_count_per_side
		var iv_next: int = mini(vert_count_per_side - 1, iv + 1) * vert_count_per_side
		var iv_cur: int = iv * vert_count_per_side
		for iu in range(vert_count_per_side):
			var iu_prev: int = maxi(0, iu - 1)
			var iu_next: int = mini(vert_count_per_side - 1, iu + 1)
			var index: int = iv_cur + iu
			var tan_u: Vector3 = verts[iv_cur + iu_next] - verts[iv_cur + iu_prev]
			var tan_v: Vector3 = verts[iv_next + iu] - verts[iv_prev + iu]
			var n: Vector3 = tan_u.cross(tan_v).normalized()
			if n.dot(verts[index]) < 0.0:
				n = -n
			normals_out[index] = n

	indices_out.resize(subs * subs * 6)
	var idx: int = 0
	for iv in range(subs):
		for iu in range(subs):
			var i0: int = iv * vert_count_per_side + iu
			var i1: int = i0 + 1
			var i2: int = (iv + 1) * vert_count_per_side + iu
			var i3: int = i2 + 1
			var test_n: Vector3 = (verts[i1] - verts[i0]).cross(verts[i2] - verts[i0])
			if test_n.dot(verts[i0]) >= 0.0:
				indices_out[idx] = i0
				indices_out[idx + 1] = i2
				indices_out[idx + 2] = i1
				indices_out[idx + 3] = i1
				indices_out[idx + 4] = i2
				indices_out[idx + 5] = i3
			else:
				indices_out[idx] = i0
				indices_out[idx + 1] = i1
				indices_out[idx + 2] = i2
				indices_out[idx + 3] = i1
				indices_out[idx + 4] = i3
				indices_out[idx + 5] = i2
			idx += 6

## Pure thread-safe data generation for a Cube-Sphere macro chunk
static func build_chunk_data(
	f_idx: int,
	cx: int,
	cy: int,
	c_per_face: int,
	subs: int,
	biome_mgr: BiomeManagerClass,
	is_near_player: bool,
	build_landmarks: bool = true,
	deform_snapshot: Dictionary = {}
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
	var custom0: PackedFloat32Array = PackedFloat32Array()
	var indices: PackedInt32Array = PackedInt32Array()

	verts.resize(total_verts)
	normals.resize(total_verts)
	colors.resize(total_verts)
	uvs.resize(total_verts)
	uvs2.resize(total_verts)
	custom0.resize(total_verts * 2)

	var center_u: float = (u_min + u_max) * 0.5
	var center_v: float = (v_min + v_max) * 0.5
	var center_cube: Vector3 = get_cube_point(f_idx, center_u, center_v)
	var center_dir: Vector3 = center_cube.normalized()
	var center_base_h: float = biome_mgr.get_base_height_3d(center_dir) if biome_mgr.has_method("get_base_height_3d") else biome_mgr.get_height_3d(center_dir)
	var center_delta: float = _sample_snapshot_delta(center_u, center_v, u_min, v_min, u_step_span, deform_snapshot)
	var center_h: float = clampf(center_base_h + center_delta, PlanetDestructionClass.BEDROCK_ELEVATION, PlanetDestructionClass.MAX_TERRAIN_ELEVATION) if not deform_snapshot.is_empty() else biome_mgr.get_height_3d(center_dir)
	var chunk_center: Vector3 = center_dir * (BiomeManagerClass.PLANET_RADIUS + center_h)

	var has_water: bool = false
	var use_snapshot: bool = not deform_snapshot.is_empty()
	var has_base_h: bool = biome_mgr.has_method("get_base_height_3d")
	var has_fast_sample: bool = biome_mgr.has_method("sample_base_vertex_3d")
	var dm = biome_mgr.get("destruction_manager")
	var chunk_has_deform: bool = dm != null and (not dm.has_method("has_chunk_deform") or dm.has_chunk_deform(f_idx, cx, cy))

	# Pass 1: Spherical vertex positions, biome weights, river/moisture metadata, deform delta
	for iv in range(vert_count_per_side):
		var v_ratio: float = float(iv) / float(subs)
		var v_val: float = lerpf(v_min, v_max, v_ratio)

		for iu in range(vert_count_per_side):
			var u_ratio: float = float(iu) / float(subs)
			var u_val: float = lerpf(u_min, u_max, u_ratio)
			var index: int = iv * vert_count_per_side + iu

			var cube_p: Vector3 = get_cube_point(f_idx, u_val, v_val)
			var sphere_dir: Vector3 = cube_p.normalized()

			var h: float
			var delta: float = 0.0
			var w: Dictionary
			var river_f: float
			var moist: float
			if has_fast_sample:
				var sv: Dictionary = biome_mgr.sample_base_vertex_3d(sphere_dir)
				var base_h: float = float(sv["base_height"])
				if use_snapshot:
					delta = _sample_snapshot_delta(u_val, v_val, u_min, v_min, u_step_span, deform_snapshot)
					h = clampf(base_h + delta, PlanetDestructionClass.BEDROCK_ELEVATION, PlanetDestructionClass.MAX_TERRAIN_ELEVATION)
				elif chunk_has_deform:
					h = dm.apply_height_deformation(sphere_dir, base_h)
					delta = h - base_h
				else:
					h = base_h
				w = sv["weights"]
				river_f = float(sv["river_factor"])
				moist = float(sv["moisture"])
			else:
				if use_snapshot and has_base_h:
					var base_h2: float = biome_mgr.get_base_height_3d(sphere_dir)
					delta = _sample_snapshot_delta(u_val, v_val, u_min, v_min, u_step_span, deform_snapshot)
					h = clampf(base_h2 + delta, PlanetDestructionClass.BEDROCK_ELEVATION, PlanetDestructionClass.MAX_TERRAIN_ELEVATION)
				else:
					h = biome_mgr.get_height_3d(sphere_dir)
					if has_base_h:
						delta = h - biome_mgr.get_base_height_3d(sphere_dir)
				w = biome_mgr.get_biome_weights_3d(sphere_dir, h)
				river_f = biome_mgr.get_river_factor_3d(sphere_dir)
				moist = biome_mgr.get_moisture_3d(sphere_dir)

			if h < BiomeManagerClass.WATER_LEVEL + 0.65:
				has_water = true

			var vert_pos: Vector3 = sphere_dir * (BiomeManagerClass.PLANET_RADIUS + h)

			verts[index] = vert_pos
			uvs[index] = Vector2(u_val * 4.0, v_val * 4.0)
			colors[index] = Color(w["jungle"], w["mountain"], w["glacier"], w["foothills"])
			uvs2[index] = Vector2(river_f, moist)
			custom0[index * 2] = delta
			custom0[index * 2 + 1] = 0.0

	# Pass 2 & 3: Normals and Triangles
	_compute_normals_and_indices(verts, subs, normals, indices)

	# Pass 4: Local Faceted Water Mesh if this chunk intersects WATER_LEVEL
	var water_data: Dictionary = {}
	if has_water:
		water_data = _build_water_surface_data(f_idx, u_min, u_max, v_min, v_max, maxi(8, mini(24, subs / 2)), verts, subs)

	# Pass 5: Vegetation & Landmark Data
	var destroyed_veg: PackedByteArray = deform_snapshot.get("destroyed_veg_bits", PackedByteArray())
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
			false,
			destroyed_veg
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

	var zone_data: Dictionary = {}
	if build_landmarks:
		zone_data = _build_chunk_zone_mask_data(f_idx, cx, cy, c_per_face, u_min, u_max, v_min, v_max, center_dir, biome_mgr)

	return {
		"face": f_idx,
		"cx": cx,
		"cy": cy,
		"subs": subs,
		"chunk_center": chunk_center,
		"verts": verts,
		"normals": normals,
		"colors": colors,
		"uvs": uvs,
		"uvs2": uvs2,
		"custom0": custom0,
		"indices": indices,
		"has_water": has_water,
		"water_data": water_data,
		"veg_data": veg_data,
		"zone_data": zone_data,
		"is_near_player": is_near_player
	}

static func _project_dir_onto_face_uv(dir: Vector3, f_idx: int) -> Vector2:
	var eps: float = 0.08
	match f_idx:
		0:
			if dir.z > eps: return Vector2(dir.x / dir.z, dir.y / dir.z)
		1:
			if -dir.z > eps: return Vector2(dir.x / dir.z, -dir.y / dir.z)
		2:
			if dir.x > eps: return Vector2(-dir.z / dir.x, dir.y / dir.x)
		3:
			if -dir.x > eps: return Vector2(-dir.z / dir.x, -dir.y / dir.x)
		4:
			if dir.y > eps: return Vector2(dir.x / dir.y, -dir.z / dir.y)
		5:
			if -dir.y > eps: return Vector2(-dir.x / dir.y, -dir.z / dir.y)
	return Vector2(999.0, 999.0)

static func _encode_sdf_byte(sd_m: float) -> int:
	return clampi(int(round((0.5 - sd_m / 12.0) * 254.0)), 0, 254)

static func _build_chunk_zone_mask_data(
	f_idx: int,
	cx: int,
	cy: int,
	c_per_face: int,
	u_min: float,
	u_max: float,
	v_min: float,
	v_max: float,
	center_dir: Vector3,
	biome_mgr: BiomeManagerClass
) -> Dictionary:
	var planet_r: float = BiomeManagerClass.PLANET_RADIUS
	var max_corner_m: float = 0.0
	for cu in [u_min, u_max]:
		for cv in [v_min, v_max]:
			var cd: Vector3 = get_cube_point(f_idx, cu, cv).normalized()
			max_corner_m = maxf(max_corner_m, center_dir.angle_to(cd) * planet_r)

	var hit_settlements: Array[Dictionary] = []
	for s in biome_mgr.settlement_clusters:
		var s_dir: Vector3 = s["dir"]
		var s_r_m: float = float(s.get("clear_radius_m", 66.0)) + 16.0
		if center_dir.angle_to(s_dir) * planet_r <= max_corner_m + s_r_m:
			hit_settlements.append(s)

	var hit_road_segs: Array = []
	var rn = biome_mgr.get("road_network") if ("road_network" in biome_mgr) else null
	if rn != null and rn.has_method("get_segments_for_chunk"):
		hit_road_segs = rn.get_segments_for_chunk(f_idx, cx, cy, c_per_face)

	if hit_settlements.is_empty() and hit_road_segs.is_empty():
		return {"has_zone_mask": false, "uv_min": Vector2(u_min, v_min), "uv_span": Vector2(u_max - u_min, v_max - v_min)}

	var res: int = ZONE_MASK_RES
	var total: int = res * res
	var u_span: float = u_max - u_min
	var v_span: float = v_max - v_min
	var inv_res_m1: float = 1.0 / float(res - 1)

	var road_sdfs := PackedFloat32Array()
	road_sdfs.resize(total)
	road_sdfs.fill(6.0)
	var walk_sdfs := PackedFloat32Array()
	walk_sdfs.resize(total)
	walk_sdfs.fill(6.0)
	var park_sdfs := PackedFloat32Array()
	park_sdfs.resize(total)
	park_sdfs.fill(6.0)
	var dash_vals := PackedFloat32Array()
	dash_vals.resize(total)
	dash_vals.fill(0.5)

	var meta_bytes := PackedByteArray()
	meta_bytes.resize(total * 4)
	meta_bytes.fill(0)

	var dir_cache := PackedVector3Array()
	dir_cache.resize(total)
	var dir_valid := PackedByteArray()
	dir_valid.resize(total)
	dir_valid.fill(0)

	# 1. Bake intersecting highway segments first (so city entry gates cleanly blend over approaches)
	for seg_v in hit_road_segs:
		var seg: Dictionary = seg_v
		var p0: Vector3 = seg["p0_dir"]
		var p1: Vector3 = seg["p1_dir"]
		var hw: float = float(seg.get("half_width", 4.2))
		var r_cls: float = float(seg.get("road_class", 0.75))
		var s0_m: float = float(seg.get("s0_m", 0.0))
		var s1_m: float = float(seg.get("s1_m", 0.0))
		var uv0: Vector2 = _project_dir_onto_face_uv(p0, f_idx)
		var uv1: Vector2 = _project_dir_onto_face_uv(p1, f_idx)
		var pad_uv: float = (hw + 9.0) / (planet_r * 0.36)
		var px_lo: int = 0
		var px_hi: int = res - 1
		var py_lo: int = 0
		var py_hi: int = res - 1
		if uv0.x < 900.0 and uv1.x < 900.0:
			var blo_u: float = minf(uv0.x, uv1.x) - pad_uv
			var bhi_u: float = maxf(uv0.x, uv1.x) + pad_uv
			var blo_v: float = minf(uv0.y, uv1.y) - pad_uv
			var bhi_v: float = maxf(uv0.y, uv1.y) + pad_uv
			px_lo = clampi(int(floor(((blo_u - u_min) / u_span) * float(res - 1))), 0, res - 1)
			px_hi = clampi(int(ceil(((bhi_u - u_min) / u_span) * float(res - 1))), 0, res - 1)
			py_lo = clampi(int(floor(((blo_v - v_min) / v_span) * float(res - 1))), 0, res - 1)
			py_hi = clampi(int(ceil(((bhi_v - v_min) / v_span) * float(res - 1))), 0, res - 1)

		var p0_s: Vector3 = p0 * planet_r
		var p1_s: Vector3 = p1 * planet_r
		var seg_d: Vector3 = p1_s - p0_s
		var seg_len_sq: float = maxf(seg_d.length_squared(), 1e-4)

		for py in range(py_lo, py_hi + 1):
			var vv: float = v_min + float(py) * inv_res_m1 * v_span
			var row_off: int = py * res
			for px in range(px_lo, px_hi + 1):
				var idx: int = row_off + px
				var sd_dir: Vector3
				if dir_valid[idx] != 0:
					sd_dir = dir_cache[idx]
				else:
					var uu: float = u_min + float(px) * inv_res_m1 * u_span
					sd_dir = get_cube_point(f_idx, uu, vv).normalized()
					dir_cache[idx] = sd_dir
					dir_valid[idx] = 1
				var pt_s: Vector3 = sd_dir * planet_r
				var t_seg: float = clampf((pt_s - p0_s).dot(seg_d) / seg_len_sq, 0.0, 1.0)
				var d_m: float = pt_s.distance_to(p0_s + seg_d * t_seg)
				var r_sd: float = d_m - hw
				if r_sd < road_sdfs[idx]:
					road_sdfs[idx] = r_sd
					var s_m: float = lerpf(s0_m, s1_m, t_seg)
					dash_vals[idx] = 0.5 + 0.5 * cos(s_m * TAU / 8.0)
					var m_off: int = idx * 4
					meta_bytes[m_off] = clampi(int(round(r_cls * 255.0)), 0, 255)
					meta_bytes[m_off + 2] = clampi(int(round((hw / 8.0) * 255.0)), 0, 255)

	# 2. Bake intersecting settlement urban layouts
	for s in hit_settlements:
		var s_dir: Vector3 = s["dir"]
		var s_clear_m: float = float(s.get("clear_radius_m", 66.0)) + 10.0
		var s_clear_sq: float = s_clear_m * s_clear_m
		var cuv: Vector2 = _project_dir_onto_face_uv(s_dir, f_idx)
		var px_lo: int = 0
		var px_hi: int = res - 1
		var py_lo: int = 0
		var py_hi: int = res - 1
		if cuv.x < 900.0:
			var rad_uv: float = (s_clear_m + 6.0) / (planet_r * 0.36)
			px_lo = clampi(int(floor(((cuv.x - rad_uv - u_min) / u_span) * float(res - 1))), 0, res - 1)
			px_hi = clampi(int(ceil(((cuv.x + rad_uv - u_min) / u_span) * float(res - 1))), 0, res - 1)
			py_lo = clampi(int(floor(((cuv.y - rad_uv - v_min) / v_span) * float(res - 1))), 0, res - 1)
			py_hi = clampi(int(ceil(((cuv.y + rad_uv - v_min) / v_span) * float(res - 1))), 0, res - 1)

		for py in range(py_lo, py_hi + 1):
			var vv: float = v_min + float(py) * inv_res_m1 * v_span
			var row_off: int = py * res
			for px in range(px_lo, px_hi + 1):
				var idx: int = row_off + px
				var sd_dir: Vector3
				if dir_valid[idx] != 0:
					sd_dir = dir_cache[idx]
				else:
					var uu: float = u_min + float(px) * inv_res_m1 * u_span
					sd_dir = get_cube_point(f_idx, uu, vv).normalized()
					dir_cache[idx] = sd_dir
					dir_valid[idx] = 1
				var local_xz: Vector2 = SettlementLayoutClass.dir_to_local_xz(s, sd_dir, planet_r)
				if local_xz.length_squared() > s_clear_sq:
					continue
				var zinfo: Dictionary = SettlementLayoutClass.query_local_zone(s, local_xz)
				var r_sd: float = float(zinfo["road_sd"])
				var sw_sd: float = float(zinfo["sidewalk_sd"])
				var pl_sd: float = float(zinfo["plaza_sd"])
				var pp_sd: float = float(zinfo["park_path_sd"])
				var pk_sd: float = float(zinfo["park_sd"])
				var w_sd: float = minf(sw_sd, minf(pl_sd, pp_sd))

				if r_sd < road_sdfs[idx]:
					road_sdfs[idx] = r_sd
					dash_vals[idx] = 0.5 + 0.5 * cos(float(zinfo.get("dash_s", 0.0)) * TAU / 8.0)
				if w_sd < walk_sdfs[idx]:
					walk_sdfs[idx] = w_sd
				if pk_sd < park_sdfs[idx]:
					park_sdfs[idx] = pk_sd

				var m_off: int = idx * 4
				var r_cls: float = float(zinfo.get("road_class", 0.5))
				var r_hw: float = float(zinfo.get("road_hw", 0.0))
				var is_cw: bool = bool(zinfo.get("crosswalk", false))
				var walk_sub: float = 0.25
				if is_cw and r_sd < 0.35:
					walk_sub = 1.0
				elif pl_sd <= pp_sd and pl_sd <= sw_sd:
					walk_sub = 0.75
				elif pp_sd <= sw_sd:
					walk_sub = 0.50
				if r_sd <= road_sdfs[idx] + 0.05:
					meta_bytes[m_off] = clampi(int(round(r_cls * 255.0)), 0, 255)
					meta_bytes[m_off + 2] = clampi(int(round((r_hw / 8.0) * 255.0)), 0, 255)
				meta_bytes[m_off + 1] = clampi(int(round(walk_sub * 255.0)), 0, 255)
				meta_bytes[m_off + 3] = 255

	var mask_bytes := PackedByteArray()
	mask_bytes.resize(total * 4)
	for i in range(total):
		var b_off: int = i * 4
		mask_bytes[b_off] = _encode_sdf_byte(road_sdfs[i])
		mask_bytes[b_off + 1] = _encode_sdf_byte(walk_sdfs[i])
		mask_bytes[b_off + 2] = _encode_sdf_byte(park_sdfs[i])
		mask_bytes[b_off + 3] = clampi(int(round(dash_vals[i] * 255.0)), 0, 255)

	return {
		"has_zone_mask": true,
		"res": res,
		"mask_bytes": mask_bytes,
		"meta_bytes": meta_bytes,
		"uv_min": Vector2(u_min, v_min),
		"uv_span": Vector2(u_span, v_span),
	}

## Thread-safe base-height/biome grid builder for a single ~37m micro-tile (base_subs = 24 or 48).
static func build_subtile_base_data(
	f_idx: int,
	cx: int,
	cy: int,
	sx: int,
	sy: int,
	c_per_face: int,
	biome_mgr: BiomeManagerClass,
	base_subs: int = 48
) -> Dictionary:
	var c_span: float = 2.0 / float(c_per_face)
	var t_span: float = c_span / float(SUBTILES_PER_SIDE)
	var u0: float = -1.0 + float(cx) * c_span + float(sx) * t_span
	var v0: float = -1.0 + float(cy) * c_span + float(sy) * t_span
	var side: int = base_subs + 1
	var total: int = side * side

	var dirs := PackedVector3Array()
	var heights := PackedFloat32Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var uvs2 := PackedVector2Array()
	dirs.resize(total)
	heights.resize(total)
	colors.resize(total)
	uvs.resize(total)
	uvs2.resize(total)

	var has_base_h: bool = biome_mgr.has_method("get_base_height_3d")
	var has_fast_sample: bool = biome_mgr.has_method("sample_base_vertex_3d")

	for iv in range(side):
		var vv: float = v0 + (float(iv) / float(base_subs)) * t_span
		for iu in range(side):
			var uu: float = u0 + (float(iu) / float(base_subs)) * t_span
			var idx: int = iv * side + iu
			var s_dir: Vector3 = get_cube_point(f_idx, uu, vv).normalized()
			var bh: float
			var w: Dictionary
			var rf: float
			var moist: float
			if has_fast_sample:
				var sv: Dictionary = biome_mgr.sample_base_vertex_3d(s_dir)
				bh = float(sv["base_height"])
				w = sv["weights"]
				rf = float(sv["river_factor"])
				moist = float(sv["moisture"])
			else:
				bh = biome_mgr.get_base_height_3d(s_dir) if has_base_h else biome_mgr.get_height_3d(s_dir)
				w = biome_mgr.get_biome_weights_3d(s_dir, bh)
				rf = biome_mgr.get_river_factor_3d(s_dir)
				moist = biome_mgr.get_moisture_3d(s_dir)

			dirs[idx] = s_dir
			heights[idx] = bh
			colors[idx] = Color(w["jungle"], w["mountain"], w["glacier"], w["foothills"])
			uvs[idx] = Vector2(uu * 4.0, vv * 4.0)
			uvs2[idx] = Vector2(rf, moist)

	var c_dir: Vector3 = get_cube_point(f_idx, u0 + t_span * 0.5, v0 + t_span * 0.5).normalized()
	var c_bh: float = biome_mgr.get_base_height_3d(c_dir) if has_base_h else biome_mgr.get_height_3d(c_dir)
	var center_w: Vector3 = c_dir * (BiomeManagerClass.PLANET_RADIUS + c_bh)

	return {
		"sx": sx,
		"sy": sy,
		"base_subs": base_subs,
		"center_world": center_w,
		"dirs": dirs,
		"heights": heights,
		"colors": colors,
		"uvs": uvs,
		"uvs2": uvs2,
	}

static func _build_water_surface_data(f_idx: int, u_min: float, u_max: float, v_min: float, v_max: float, w_subs: int, terrain_verts: PackedVector3Array = PackedVector3Array(), terrain_subs: int = 0) -> Dictionary:
	var w_r: float = BiomeManagerClass.PLANET_RADIUS + BiomeManagerClass.WATER_LEVEL
	var side: int = w_subs + 1
	var total: int = side * side
	var w_verts := PackedVector3Array()
	var w_norms := PackedVector3Array()
	var w_uvs := PackedVector2Array()
	var w_colors := PackedColorArray()
	var w_idx := PackedInt32Array()
	w_verts.resize(total)
	w_norms.resize(total)
	w_uvs.resize(total)
	w_colors.resize(total)
	w_idx.resize(w_subs * w_subs * 6)

	var has_terrain_grid: bool = terrain_subs > 0 and terrain_verts.size() == (terrain_subs + 1) * (terrain_subs + 1)
	var t_side: int = terrain_subs + 1
	var water_elev: float = BiomeManagerClass.PLANET_RADIUS + BiomeManagerClass.WATER_LEVEL

	for iv in range(side):
		var v_ratio: float = float(iv) / float(w_subs)
		var v_val: float = lerpf(v_min, v_max, v_ratio)
		for iu in range(side):
			var u_ratio: float = float(iu) / float(w_subs)
			var u_val: float = lerpf(u_min, u_max, u_ratio)
			var i: int = iv * side + iu
			var s_dir: Vector3 = get_cube_point(f_idx, u_val, v_val).normalized()
			w_verts[i] = s_dir * w_r
			w_norms[i] = s_dir
			w_uvs[i] = Vector2(u_val * 8.0, v_val * 8.0)
			var depth_n: float = 1.0
			if has_terrain_grid:
				var fu: float = u_ratio * float(terrain_subs)
				var fv: float = v_ratio * float(terrain_subs)
				var iu0: int = clampi(int(floor(fu)), 0, terrain_subs - 1)
				var iv0: int = clampi(int(floor(fv)), 0, terrain_subs - 1)
				var tu: float = fu - float(iu0)
				var tv: float = fv - float(iv0)
				var r00: float = terrain_verts[iv0 * t_side + iu0].length()
				var r10: float = terrain_verts[iv0 * t_side + iu0 + 1].length()
				var r01: float = terrain_verts[(iv0 + 1) * t_side + iu0].length()
				var r11: float = terrain_verts[(iv0 + 1) * t_side + iu0 + 1].length()
				var t_r: float = lerpf(lerpf(r00, r10, tu), lerpf(r01, r11, tu), tv)
				depth_n = clampf((water_elev - t_r) / 6.0, 0.0, 1.0)
			w_colors[i] = Color(depth_n, 0.0, 0.0, 1.0)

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
		"colors": w_colors,
		"indices": w_idx
	}

static func _make_array_mesh(
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	uvs: PackedVector2Array,
	uvs2: PackedVector2Array,
	colors: PackedColorArray,
	custom0: PackedFloat32Array,
	indices: PackedInt32Array
) -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uvs2
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var flags: int = 0
	if custom0.size() == verts.size() * 2:
		arrays[Mesh.ARRAY_CUSTOM0] = custom0
		flags = Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	return mesh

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
	subdivisions = int(data.get("subs", subdivisions))
	lod_mode = LODMode.MACRO_MEDIUM if subdivisions >= 48 else LODMode.MACRO_COARSE

	var z_data: Dictionary = data.get("zone_data", {})
	if not z_data.is_empty():
		_apply_zone_data(z_data)

	var custom0: PackedFloat32Array = data.get("custom0", PackedFloat32Array())
	mesh_instance.mesh = _make_array_mesh(verts, normals, data["uvs"], data["uvs2"], data["colors"], custom0, indices)
	mesh_instance.material_override = _get_chunk_material()

	var w_data: Dictionary = data.get("water_data", {})
	if not w_data.is_empty():
		_apply_water_data(w_data)
	else:
		water_mesh_instance.mesh = null
		water_mesh_instance.visible = false
		has_water_surface = false

	if enable_collision and not subtiles_visible:
		build_collision()

	var veg_data: Dictionary = data.get("veg_data", {})
	if veg_spawner and not veg_data.is_empty():
		veg_spawner.apply_vegetation_data(veg_data)
		has_vegetation = not veg_data.get("culled", false)

func _apply_zone_data(z_data: Dictionary) -> void:
	has_zone_mask = bool(z_data.get("has_zone_mask", false))
	chunk_uv_min = z_data.get("uv_min", Vector2.ZERO)
	chunk_uv_span = z_data.get("uv_span", Vector2(0.125, 0.125))
	if not has_zone_mask:
		if chunk_zone_mat != null:
			_active_zone_mats.erase(chunk_zone_mat)
		chunk_zone_mat = null
		zone_mask_tex = null
		zone_meta_tex = null
		zone_mask_bytes = PackedByteArray()
		return
	var res: int = int(z_data.get("res", ZONE_MASK_RES))
	var m_bytes: PackedByteArray = z_data.get("mask_bytes", PackedByteArray())
	var meta_bytes: PackedByteArray = z_data.get("meta_bytes", PackedByteArray())
	if m_bytes.size() != res * res * 4 or meta_bytes.size() != res * res * 4:
		has_zone_mask = false
		zone_mask_bytes = PackedByteArray()
		return
	zone_mask_bytes = m_bytes
	var mask_img := Image.create_from_data(res, res, false, Image.FORMAT_RGBA8, m_bytes)
	var meta_img := Image.create_from_data(res, res, false, Image.FORMAT_RGBA8, meta_bytes)
	zone_mask_tex = ImageTexture.create_from_image(mask_img)
	zone_meta_tex = ImageTexture.create_from_image(meta_img)
	if chunk_zone_mat == null:
		chunk_zone_mat = ShaderMaterial.new()
		chunk_zone_mat.shader = _get_material().shader
		chunk_zone_mat.set_shader_parameter("planet_radius", BiomeManagerClass.PLANET_RADIUS)
		chunk_zone_mat.set_shader_parameter("water_level", BiomeManagerClass.WATER_LEVEL)
		chunk_zone_mat.set_shader_parameter("has_deform_tex", false)
		chunk_zone_mat.set_shader_parameter("has_trail_tex", false)
		chunk_zone_mat.set_shader_parameter("wetness_factor", _current_wetness)
		_active_zone_mats.append(chunk_zone_mat)
	_apply_zone_params_to_mat(chunk_zone_mat)
	for st in subtiles.values():
		var std: SubTileData = st
		if std.deform_mat != null:
			_apply_zone_params_to_mat(std.deform_mat)
		elif std.mesh_inst != null:
			std.mesh_inst.material_override = _get_chunk_material()

func _apply_water_data(w_data: Dictionary) -> void:
	var w_arrays: Array = []
	w_arrays.resize(Mesh.ARRAY_MAX)
	w_arrays[Mesh.ARRAY_VERTEX] = w_data["verts"]
	w_arrays[Mesh.ARRAY_NORMAL] = w_data["normals"]
	w_arrays[Mesh.ARRAY_TEX_UV] = w_data["uvs"]
	if w_data.has("colors"):
		w_arrays[Mesh.ARRAY_COLOR] = w_data["colors"]
	w_arrays[Mesh.ARRAY_INDEX] = w_data["indices"]
	var w_mesh := ArrayMesh.new()
	w_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, w_arrays)
	water_mesh_instance.mesh = w_mesh
	water_mesh_instance.visible = true
	has_water_surface = true

## Ensures chunk-local water surface exists when a crater dips below WATER_LEVEL + 0.65
func ensure_water_mesh() -> void:
	if has_water_surface:
		return
	_setup_nodes()
	var u_step: float = 2.0 / float(chunks_per_face)
	var u_min: float = -1.0 + float(chunk_cx) * u_step
	var v_min: float = -1.0 + float(chunk_cy) * u_step
	var w_data: Dictionary = _build_water_surface_data(face_index, u_min, u_min + u_step, v_min, v_min + u_step, 16, cached_verts, subdivisions)
	_apply_water_data(w_data)

func apply_macro_mesh_only(data: Dictionary, enable_collision: bool) -> void:
	_setup_nodes()
	cached_verts = data["verts"]
	cached_normals = data["normals"]
	cached_indices = data["indices"]
	chunk_center_world = data.get("chunk_center", chunk_center_world)
	subdivisions = int(data.get("subs", subdivisions))
	var custom0: PackedFloat32Array = data.get("custom0", PackedFloat32Array())
	mesh_instance.mesh = _make_array_mesh(cached_verts, cached_normals, data["uvs"], data["uvs2"], data["colors"], custom0, cached_indices)
	var w_data: Dictionary = data.get("water_data", {})
	if not w_data.is_empty():
		_apply_water_data(w_data)
	if enable_collision and not subtiles_visible:
		collision_active = false
		build_collision()

func apply_vegetation_only(veg_data: Dictionary) -> void:
	if veg_spawner and not veg_data.is_empty():
		veg_spawner.apply_vegetation_data(veg_data)
		has_vegetation = not veg_data.get("culled", false)

func clear_vegetation_keep_landmarks() -> void:
	if veg_spawner:
		veg_spawner.clear_scatter_only()
	has_vegetation = false

func has_collision() -> bool:
	if subtiles_visible:
		for st in subtiles.values():
			if (st as SubTileData).col_active:
				return true
		return false
	return collision_active

func build_collision() -> void:
	if subtiles_visible:
		return
	if collision_active:
		return
	if cached_verts.size() > 0 and cached_indices.size() > 0:
		if not collision_shape:
			collision_shape = CollisionShape3D.new()
			collision_shape.name = "CollisionShape"
			static_body.add_child(collision_shape)
		var faces: PackedVector3Array
		if subdivisions >= 48 and (subdivisions % 2) == 0:
			faces = _extract_strided_col_faces(cached_verts, subdivisions, 2)
		else:
			faces = PackedVector3Array()
			faces.resize(cached_indices.size())
			for i in range(cached_indices.size()):
				faces[i] = cached_verts[cached_indices[i]]

		var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		shape.backface_collision = false
		collision_shape.shape = shape
	collision_active = true

func remove_collision() -> void:
	if subtiles_visible:
		for st in subtiles.values():
			var std: SubTileData = st
			if std.col_active and std.col_shape:
				std.col_shape.shape = null
			std.col_active = false
	if not collision_active:
		return
	if collision_shape:
		collision_shape.shape = null
	collision_active = false

# ==============================================================================
# ADAPTIVE 8x8 SUB-TILE MANAGEMENT & SEAMLESS LOD STITCHING
# ==============================================================================

func get_subtile_center_approx(sx: int, sy: int) -> Vector3:
	var s_key := Vector2i(sx, sy)
	if subtiles.has(s_key):
		var st: SubTileData = subtiles[s_key]
		if st.center_world != Vector3.ZERO:
			return st.center_world
	var c_span: float = 2.0 / float(chunks_per_face)
	var t_span: float = c_span / float(SUBTILES_PER_SIDE)
	var u_c: float = -1.0 + float(chunk_cx) * c_span + (float(sx) + 0.5) * t_span
	var v_c: float = -1.0 + float(chunk_cy) * c_span + (float(sy) + 0.5) * t_span
	return get_cube_point(face_index, u_c, v_c).normalized() * (BiomeManagerClass.PLANET_RADIUS + 20.0)

func has_all_subtiles_ready() -> bool:
	if subtiles.size() < SUBTILES_PER_SIDE * SUBTILES_PER_SIDE:
		return false
	for st in subtiles.values():
		if not (st as SubTileData).base_ready:
			return false
	return true

func get_or_create_subtile(sx: int, sy: int) -> SubTileData:
	_setup_nodes()
	var s_key := Vector2i(sx, sy)
	if subtiles.has(s_key):
		return subtiles[s_key]
	var st := SubTileData.new()
	st.sx = sx
	st.sy = sy
	st.mesh_inst = MeshInstance3D.new()
	st.mesh_inst.name = "SubMesh_%d_%d" % [sx, sy]
	st.mesh_inst.material_override = _get_chunk_material()
	st.mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	subtiles_container.add_child(st.mesh_inst)

	st.col_shape = CollisionShape3D.new()
	st.col_shape.name = "SubShape_%d_%d" % [sx, sy]
	st.col_shape.disabled = not subtiles_visible
	subtiles_col_body.add_child(st.col_shape)

	subtiles[s_key] = st
	return st

func apply_subtile_base_data(base_dict: Dictionary) -> void:
	var sx: int = int(base_dict["sx"])
	var sy: int = int(base_dict["sy"])
	var st: SubTileData = get_or_create_subtile(sx, sy)
	st.base_subs = int(base_dict["base_subs"])
	st.center_world = base_dict["center_world"]
	st.base_dirs = base_dict["dirs"]
	st.base_heights = base_dict["heights"]
	st.base_colors = base_dict["colors"]
	st.base_uvs = base_dict["uvs"]
	st.base_uvs2 = base_dict["uvs2"]
	st.base_ready = true

func set_subtiled_visible(enabled: bool) -> void:
	_setup_nodes()
	if subtiles_visible == enabled:
		return
	subtiles_visible = enabled
	if enabled:
		lod_mode = LODMode.SUBTILED
		mesh_instance.visible = false
		if collision_shape:
			collision_shape.shape = null
		collision_active = false
		subtiles_container.visible = true
		for st in subtiles.values():
			var std_en: SubTileData = st
			if std_en.col_shape:
				std_en.col_shape.disabled = not std_en.col_active
	else:
		subtiles_container.visible = false
		for st in subtiles.values():
			var std: SubTileData = st
			if std.col_shape:
				std.col_shape.disabled = true
				std.col_shape.shape = null
			std.col_active = false
		mesh_instance.visible = true

func free_subtiles() -> void:
	set_subtiled_visible(false)
	for st in subtiles.values():
		var std: SubTileData = st
		if is_instance_valid(std.mesh_inst):
			std.mesh_inst.queue_free()
		if is_instance_valid(std.col_shape):
			std.col_shape.queue_free()
		if std.deform_mat != null:
			_active_deform_mats.erase(std.deform_mat)
		std.deform_mat = null
		std.deform_tex = null
		std.deform_img = null
		std.trail_tex = null
		std.trail_img = null
		std.has_trail_tex = false
	subtiles.clear()

func get_subtile_edge_segs(sx: int, sy: int, allow_planned: bool = false) -> int:
	if subtiles_visible or allow_planned:
		var st: SubTileData = subtiles.get(Vector2i(sx, sy), null)
		if st != null:
			if st.planned_subs > 0:
				return st.planned_subs
			if st.current_subs > 0:
				return st.current_subs
	return maxi(3, subdivisions / SUBTILES_PER_SIDE)

## Rebuilds a single sub-tile mesh, surface deformation texture, and/or physics collider
## with zero-T-junction power-of-2 boundary edge stitching.
func rebuild_subtile(
	sx: int,
	sy: int,
	target_subs: int,
	edge_segs: Vector4i,
	deform_snap: Dictionary,
	build_col: bool,
	update_tex: bool,
	update_mesh: bool,
	allow_col_rebuild: bool = true
) -> void:
	var st: SubTileData = subtiles.get(Vector2i(sx, sy), null)
	if st == null or not st.base_ready:
		return

	var eff_subs: int = mini(target_subs, st.base_subs)
	if eff_subs < 6:
		eff_subs = mini(6, st.base_subs)

	# 1. Update 128x128 surface deformation texture if dirty or newly masked
	if update_tex or (deform_snap.get("has_mask", false) and st.deform_mat == null):
		var has_mask: bool = bool(deform_snap.get("has_mask", false))
		if has_mask:
			var m_bytes: PackedByteArray = deform_snap["surface_mask"]
			if m_bytes.size() == PlanetDestructionClass.TEX_BYTE_LEN:
				if st.deform_img == null:
					st.deform_img = Image.create_from_data(PlanetDestructionClass.TEX_RES, PlanetDestructionClass.TEX_RES, false, Image.FORMAT_RGBA8, m_bytes)
					st.deform_tex = ImageTexture.create_from_image(st.deform_img)
				else:
					st.deform_img.set_data(PlanetDestructionClass.TEX_RES, PlanetDestructionClass.TEX_RES, false, Image.FORMAT_RGBA8, m_bytes)
					st.deform_tex.update(st.deform_img)
				if st.deform_mat == null:
					var c_span: float = 2.0 / float(chunks_per_face)
					var t_span: float = c_span / float(SUBTILES_PER_SIDE)
					var u0: float = -1.0 + float(chunk_cx) * c_span + float(sx) * t_span
					var v0: float = -1.0 + float(chunk_cy) * c_span + float(sy) * t_span
					st.deform_mat = _create_subtile_deform_material(u0, v0, t_span, st.deform_tex, st.trail_tex if st.has_trail_tex else null)
				else:
					st.deform_mat.set_shader_parameter("has_deform_tex", true)
					st.deform_mat.set_shader_parameter("deform_tex", st.deform_tex)
				st.mesh_inst.material_override = st.deform_mat
		elif st.deform_mat != null:
			if st.has_trail_tex and st.trail_tex != null:
				st.deform_mat.set_shader_parameter("has_deform_tex", false)
			else:
				_active_deform_mats.erase(st.deform_mat)
				st.deform_mat = null
				st.mesh_inst.material_override = _get_chunk_material()

	# 2. Rebuild mesh geometry if LOD, edge stitching, or height deltas changed
	if update_mesh or st.current_subs != eff_subs or st.last_edge_segs != edge_segs:
		var base_stride: int = maxi(1, st.base_subs / eff_subs)
		var base_side: int = st.base_subs + 1
		var side: int = eff_subs + 1
		var total: int = side * side

		var verts := PackedVector3Array()
		var normals := PackedVector3Array()
		var colors := PackedColorArray()
		var uvs := PackedVector2Array()
		var uvs2 := PackedVector2Array()
		var custom0 := PackedFloat32Array()
		var indices := PackedInt32Array()
		verts.resize(total)
		colors.resize(total)
		uvs.resize(total)
		uvs2.resize(total)
		custom0.resize(total * 2)

		var has_h: bool = bool(deform_snap.get("has_height", false))
		var h_arr: PackedFloat32Array = deform_snap.get("height_delta", PackedFloat32Array())
		var d_stride: int = maxi(1, PlanetDestructionClass.TILE_SUBS / eff_subs)
		var d_side: int = PlanetDestructionClass.TILE_VERT_SIDE
		var dipped_water: bool = false
		var max_d: float = 0.0

		for iv in range(side):
			var biv: int = iv * base_stride
			var div: int = iv * d_stride
			for iu in range(side):
				var biu: int = iu * base_stride
				var b_idx: int = biv * base_side + biu
				var idx: int = iv * side + iu

				var delta: float = 0.0
				if has_h and h_arr.size() == PlanetDestructionClass.TILE_VERT_COUNT:
					delta = h_arr[div * d_side + iu * d_stride]
					var ad: float = absf(delta)
					if ad > max_d:
						max_d = ad

				var h: float = clampf(st.base_heights[b_idx] + delta, PlanetDestructionClass.BEDROCK_ELEVATION, PlanetDestructionClass.MAX_TERRAIN_ELEVATION)
				if h < BiomeManagerClass.WATER_LEVEL + 0.65:
					dipped_water = true

				verts[idx] = st.base_dirs[b_idx] * (BiomeManagerClass.PLANET_RADIUS + h)
				colors[idx] = st.base_colors[b_idx]
				uvs[idx] = st.base_uvs[b_idx]
				uvs2[idx] = st.base_uvs2[b_idx]
				custom0[idx * 2] = delta
				custom0[idx * 2 + 1] = 0.0

		st.max_abs_delta = max_d
		# Power-of-2 boundary edge stitching to eliminate T-junctions across LOD steps
		_stitch_tile_edges(verts, colors, uvs2, custom0, eff_subs, edge_segs)

		_compute_normals_and_indices(verts, eff_subs, normals, indices)
		st.mesh_inst.mesh = _make_array_mesh(verts, normals, uvs, uvs2, colors, custom0, indices)
		st.cached_verts = verts
		st.cached_indices = indices
		st.current_subs = eff_subs
		st.planned_subs = eff_subs
		st.last_edge_segs = edge_segs
		st.has_water_dip = dipped_water
		if dipped_water and not has_water_surface:
			ensure_water_mesh()

	# 3. Rebuild ConcavePolygonShape3D collision (backface_collision = false)
	# Tiered resolution: 12x12 strided (~3.08m quads, ~0.13ms BVH) when intact, 24x24 for shallow ruts (0.04-0.22m),
	# and full resolution (up to 48x48) only for deep craters (>= 0.22m).
	var has_h_col: bool = bool(deform_snap.get("has_height", false))
	var target_col_subs: int = st.current_subs
	if not has_h_col or st.max_abs_delta < 0.04:
		target_col_subs = 12
	elif st.max_abs_delta < 0.22:
		target_col_subs = 24
	if build_col:
		if not st.col_active or st.col_shape.shape == null or (allow_col_rebuild and update_mesh):
			if st.cached_verts.size() > 0 and st.cached_indices.size() > 0:
				var faces: PackedVector3Array
				if target_col_subs < st.current_subs and (st.current_subs % target_col_subs) == 0:
					var col_stride: int = st.current_subs / target_col_subs
					faces = _extract_strided_col_faces(st.cached_verts, st.current_subs, col_stride)
				else:
					faces = PackedVector3Array()
					faces.resize(st.cached_indices.size())
					for i in range(st.cached_indices.size()):
						faces[i] = st.cached_verts[st.cached_indices[i]]
				var shape := ConcavePolygonShape3D.new()
				shape.set_faces(faces)
				shape.backface_collision = false
				st.col_shape.shape = shape
				st.col_shape.disabled = not subtiles_visible
				st.col_active = true
	else:
		if st.col_active:
			st.col_shape.disabled = true
			st.col_shape.shape = null
			st.col_active = false

static func _extract_strided_col_faces(verts: PackedVector3Array, subs: int, stride: int) -> PackedVector3Array:
	var v_side: int = subs + 1
	var col_subs: int = subs / stride
	var faces := PackedVector3Array()
	faces.resize(col_subs * col_subs * 6)
	var ptr: int = 0
	for iv_c in range(col_subs):
		var iv0: int = iv_c * stride
		var iv1: int = iv0 + stride
		for iu_c in range(col_subs):
			var iu0: int = iu_c * stride
			var iu1: int = iu0 + stride
			var i0: int = iv0 * v_side + iu0
			var i1: int = iv0 * v_side + iu1
			var i2: int = iv1 * v_side + iu0
			var i3: int = iv1 * v_side + iu1
			var test_n: Vector3 = (verts[i1] - verts[i0]).cross(verts[i2] - verts[i0])
			if test_n.dot(verts[i0]) >= 0.0:
				faces[ptr] = verts[i0]
				faces[ptr + 1] = verts[i2]
				faces[ptr + 2] = verts[i1]
				faces[ptr + 3] = verts[i1]
				faces[ptr + 4] = verts[i2]
				faces[ptr + 5] = verts[i3]
			else:
				faces[ptr] = verts[i0]
				faces[ptr + 1] = verts[i1]
				faces[ptr + 2] = verts[i2]
				faces[ptr + 3] = verts[i1]
				faces[ptr + 4] = verts[i3]
				faces[ptr + 5] = verts[i2]
			ptr += 6
	return faces

static func _stitch_tile_edges(
	verts: PackedVector3Array,
	colors: PackedColorArray,
	uvs2: PackedVector2Array,
	custom0: PackedFloat32Array,
	subs: int,
	edge_segs: Vector4i
) -> void:
	var side: int = subs + 1
	# Left edge (iu = 0)
	if edge_segs.x > 0 and subs > edge_segs.x and (subs % edge_segs.x) == 0:
		var k: int = subs / edge_segs.x
		for iv in range(1, subs):
			var rem: int = iv % k
			if rem != 0:
				var iv0: int = iv - rem
				var iv1: int = iv0 + k
				var t: float = float(rem) / float(k)
				var idx: int = iv * side
				var i0: int = iv0 * side
				var i1: int = iv1 * side
				verts[idx] = verts[i0].lerp(verts[i1], t)
				colors[idx] = colors[i0].lerp(colors[i1], t)
				uvs2[idx] = uvs2[i0].lerp(uvs2[i1], t)
				custom0[idx * 2] = lerpf(custom0[i0 * 2], custom0[i1 * 2], t)

	# Right edge (iu = subs)
	if edge_segs.y > 0 and subs > edge_segs.y and (subs % edge_segs.y) == 0:
		var k: int = subs / edge_segs.y
		for iv in range(1, subs):
			var rem: int = iv % k
			if rem != 0:
				var iv0: int = iv - rem
				var iv1: int = iv0 + k
				var t: float = float(rem) / float(k)
				var idx: int = iv * side + subs
				var i0: int = iv0 * side + subs
				var i1: int = iv1 * side + subs
				verts[idx] = verts[i0].lerp(verts[i1], t)
				colors[idx] = colors[i0].lerp(colors[i1], t)
				uvs2[idx] = uvs2[i0].lerp(uvs2[i1], t)
				custom0[idx * 2] = lerpf(custom0[i0 * 2], custom0[i1 * 2], t)

	# Down edge (iv = 0)
	if edge_segs.z > 0 and subs > edge_segs.z and (subs % edge_segs.z) == 0:
		var k: int = subs / edge_segs.z
		for iu in range(1, subs):
			var rem: int = iu % k
			if rem != 0:
				var iu0: int = iu - rem
				var iu1: int = iu0 + k
				var t: float = float(rem) / float(k)
				verts[iu] = verts[iu0].lerp(verts[iu1], t)
				colors[iu] = colors[iu0].lerp(colors[iu1], t)
				uvs2[iu] = uvs2[iu0].lerp(uvs2[iu1], t)
				custom0[iu * 2] = lerpf(custom0[iu0 * 2], custom0[iu1 * 2], t)

	# Up edge (iv = subs)
	if edge_segs.w > 0 and subs > edge_segs.w and (subs % edge_segs.w) == 0:
		var k: int = subs / edge_segs.w
		var row_off: int = subs * side
		for iu in range(1, subs):
			var rem: int = iu % k
			if rem != 0:
				var iu0: int = iu - rem
				var iu1: int = iu0 + k
				var t: float = float(rem) / float(k)
				var idx: int = row_off + iu
				var i0: int = row_off + iu0
				var i1: int = row_off + iu1
				verts[idx] = verts[i0].lerp(verts[i1], t)
				colors[idx] = colors[i0].lerp(colors[i1], t)
				uvs2[idx] = uvs2[i0].lerp(uvs2[i1], t)
				custom0[idx * 2] = lerpf(custom0[i0 * 2], custom0[i1 * 2], t)

func _exit_tree() -> void:
	clear()

func clear() -> void:
	remove_collision()
	free_subtiles()
	has_zone_mask = false
	zone_mask_tex = null
	zone_meta_tex = null
	zone_mask_bytes = PackedByteArray()
	if chunk_zone_mat != null:
		_active_zone_mats.erase(chunk_zone_mat)
	chunk_zone_mat = null
	cached_verts = PackedVector3Array()
	cached_normals = PackedVector3Array()
	cached_indices = PackedInt32Array()
	has_vegetation = false
	has_water_surface = false
	if mesh_instance:
		mesh_instance.mesh = null
	if water_mesh_instance:
		water_mesh_instance.mesh = null
		water_mesh_instance.visible = false
	if collision_shape:
		collision_shape.shape = null
	if veg_spawner:
		veg_spawner.clear()
