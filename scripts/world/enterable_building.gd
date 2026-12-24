class_name EnterableBuilding
extends Node3D

## EnterableBuilding
## Curated Sketchfab pre-fractured & texture-atlased enterable buildings for
## Cities and Villages:
## - Single-pass PBR+damage shader (`building_sketchfab_destructible/cutout.gdshader`)
##   with GPU UV2 piece-id masking (zero material_overlay, zero 27-tap Voronoi loops).
## - Cached per-piece ConcavePolygonShape3D colliders (`PieceCol_0`..`N-1`) so
##   destroying a wall/window/roof creates real walkable/shootable openings immediately.
## - Manifest structural support graph (`support_parents`) with BFS connectivity
##   check and staggered multi-tick cascading collapse into Sketchfab rubble.
## - Preserves full Safe-House interior walkability, opening sockets, and ZSTD save state.

const MANIFEST_PATH: String = "res://assets/models/buildings_sketchfab/buildings_manifest.json"
const SHADER_OPAQUE: Shader = preload("res://assets/shaders/building_sketchfab_destructible.gdshader")
const SHADER_CUTOUT: Shader = preload("res://assets/shaders/building_sketchfab_cutout.gdshader")
const DestructionNoiseAtlasClass = preload("res://scripts/systems/destruction_noise_atlas.gd")
const RUBBLE_SCENE_PATH: String = "res://assets/models/debris_sketchfab/rubble_sketchfab.glb"
const RUBBLE_FALLBACK_PATH: String = "res://assets/models/building_pieces/rubble_mound.glb"

const BIOME_WEATHER_COLORS: Dictionary = {
	0: Color(0.24, 0.23, 0.21, 0.06), # Wasteland dust
	1: Color(0.56, 0.44, 0.28, 0.10), # Desert sand
	2: Color(0.18, 0.36, 0.16, 0.14), # Jungle moss skirt
	3: Color(0.32, 0.34, 0.37, 0.12), # Mountain lichen/slate
	4: Color(0.84, 0.92, 1.00, 0.24), # Glacier frost/snow
}

static var _manifest_loaded: bool = false
static var _manifest_data: Dictionary = {}
static var _specs_by_id: Dictionary = {}
static var _cached_scenes: Dictionary = {}        # glb_path -> PackedScene
static var _converted_meshes: Dictionary = {}     # spec_id -> Array[Dictionary] ({node_name, xform, mesh})
static var _shader_mats_by_spec: Dictionary = {}  # spec_id -> Array[ShaderMaterial]
static var _piece_trimesh_cache: Dictionary = {}  # spec_id -> Dictionary(piece_id -> ConcavePolygonShape3D)
static var _trimesh_cache: Dictionary = {}        # spec_id -> ConcavePolygonShape3D (piece 0 / legacy compat)
static var _rubble_scene: PackedScene = null
static var _rubble_loaded: bool = false
static var _white_tex: ImageTexture = null
static var _fallback_prewarm_mat: ShaderMaterial = null

static func release_cached_resources() -> void:
	_manifest_loaded = false
	_manifest_data.clear()
	_specs_by_id.clear()
	_cached_scenes.clear()
	_converted_meshes.clear()
	_shader_mats_by_spec.clear()
	_piece_trimesh_cache.clear()
	_trimesh_cache.clear()
	_rubble_scene = null
	_rubble_loaded = false
	_white_tex = null
	_fallback_prewarm_mat = null

var building_id: String = ""
var cluster_id: String = ""
var biome_type: int = 0
var settlement_kind: String = "village"
var spec: Dictionary = {}
var spec_id: String = ""
var material_kind: String = "wood"
var display_name: String = "Building"
var stories: int = 1

var half_extents: Vector2 = Vector2(3.5, 3.5)
var footprint_radius: float = 5.0
var building_height: float = 4.5
var ground_floor_y: float = 0.25
var interior_aabb_min: Vector3 = Vector3(-2.5, 0.0, -2.5)
var interior_aabb_max: Vector3 = Vector3(2.5, 3.5, 2.5)
var interior_test_points: Array[Vector3] = []

# Interactive sockets: [{id, kind, local_pos, local_yaw_deg, width, height, occupied_module}]
var opening_sockets: Array[Dictionary] = []
var mounted_modules: Array[Node] = []

var building_body: StaticBody3D = null
var _visual_root: Node3D = null
var _solid_meshes: Array[MeshInstance3D] = []
var _glass_meshes: Array[MeshInstance3D] = []
var _rubble_nodes: Array[Node3D] = []

# Pre-fractured structural piece table (aligned with buildings_manifest.json pieces)
var pieces: Array[Dictionary] = []
var _piece_by_id: Dictionary = {}        # piece_id: int -> Dictionary
var _col_by_piece_id: Dictionary = {}    # piece_id: int -> CollisionShape3D
var _broken_bits_lo: int = 0
var _broken_bits_hi: int = 0
var _damaged_bits_lo: int = 0
var _damaged_bits_hi: int = 0
var _heavy_dmg_bits_lo: int = 0
var _heavy_dmg_bits_hi: int = 0
var _flash_piece_id: int = -1
var _flash_timer: float = 0.0
var _collapse_queue: Array[Dictionary] = []

var hp: float = 650.0
var max_hp: float = 650.0
var glass_broken: bool = false
var is_collapsed: bool = false

var _biome_weather_vec: Vector4 = Vector4(0.24, 0.23, 0.21, 0.06)
var _setup_done: bool = false

var destruction_mgr_ref = null
var weapon_fx_ref = null
var destruction_fx_pool_ref = null
var audio_manager_ref = null
var zombie_manager_ref = null
var camera_ref = null

signal shelter_state_changed(building: EnterableBuilding, status: Dictionary)
signal building_collapsed(building: EnterableBuilding)

static func _get_white_tex() -> ImageTexture:
	if _white_tex == null:
		var img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		_white_tex = ImageTexture.create_from_image(img)
	return _white_tex

static func preload_manifest_and_assets() -> void:
	if not _manifest_loaded:
		_manifest_loaded = true
		if FileAccess.file_exists(MANIFEST_PATH):
			var f := FileAccess.open(MANIFEST_PATH, FileAccess.READ)
			if f:
				var parsed = JSON.parse_string(f.get_as_text())
				f.close()
				if parsed is Dictionary:
					_manifest_data = parsed
					for b_dict in _manifest_data.get("buildings", []):
						if b_dict is Dictionary:
							var bid: String = str(b_dict.get("id", ""))
							if not bid.is_empty():
								_specs_by_id[bid] = b_dict
	if not _rubble_loaded:
		_rubble_loaded = true
		if ResourceLoader.exists(RUBBLE_SCENE_PATH):
			_rubble_scene = load(RUBBLE_SCENE_PATH) as PackedScene
		elif ResourceLoader.exists(RUBBLE_FALLBACK_PATH):
			_rubble_scene = load(RUBBLE_FALLBACK_PATH) as PackedScene

static func get_manifest_data() -> Dictionary:
	preload_manifest_and_assets()
	return _manifest_data

static func get_all_catalog_specs() -> Array[Dictionary]:
	preload_manifest_and_assets()
	var out: Array[Dictionary] = []
	for b in _manifest_data.get("buildings", []):
		if b is Dictionary:
			out.append(b)
	return out

static func get_spec_by_id(id: String) -> Dictionary:
	preload_manifest_and_assets()
	return _specs_by_id.get(id, {})

static func get_specs_for_settlement(kind: String, biome_name: String) -> Array[Dictionary]:
	preload_manifest_and_assets()
	var exact: Array[Dictionary] = []
	var role_only: Array[Dictionary] = []
	for b in _manifest_data.get("buildings", []):
		if not (b is Dictionary):
			continue
		var roles: Array = b.get("roles", [])
		var biomes: Array = b.get("biomes", [])
		if roles.has(kind):
			role_only.append(b)
			if biomes.has(biome_name):
				exact.append(b)
	if not exact.is_empty():
		return exact
	if not role_only.is_empty():
		return role_only
	return get_all_catalog_specs()

static func is_scene_cached(glb_path: String) -> bool:
	return _cached_scenes.has(glb_path)

static func get_cached_scene(glb_path: String) -> PackedScene:
	return _cached_scenes.get(glb_path, null)

static func cache_loaded_scene(glb_path: String, scn: PackedScene) -> void:
	if scn != null and not glb_path.is_empty():
		_cached_scenes[glb_path] = scn

static func is_trimesh_cached(b_spec_id: String) -> bool:
	return _piece_trimesh_cache.has(b_spec_id) or _trimesh_cache.has(b_spec_id)

static func get_cached_trimesh(b_spec_id: String) -> ConcavePolygonShape3D:
	return _trimesh_cache.get(b_spec_id, null)

static func get_cached_piece_trimeshes(b_spec_id: String) -> Dictionary:
	return _piece_trimesh_cache.get(b_spec_id, {})

static func cache_piece_trimeshes(b_spec_id: String, map: Dictionary) -> void:
	if b_spec_id.is_empty() or map.is_empty():
		return
	_piece_trimesh_cache[b_spec_id] = map
	if map.has(0) and map[0] is ConcavePolygonShape3D:
		_trimesh_cache[b_spec_id] = map[0]

static func cache_trimesh(b_spec_id: String, shape_or_map) -> void:
	if b_spec_id.is_empty() or shape_or_map == null:
		return
	if shape_or_map is Dictionary:
		cache_piece_trimeshes(b_spec_id, shape_or_map)
	elif shape_or_map is ConcavePolygonShape3D:
		_trimesh_cache[b_spec_id] = shape_or_map

static func _get_node_rel_xform(node: Node3D, root: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != root:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf

static func collect_scene_mesh_refs(scn: PackedScene) -> Array[Dictionary]:
	var refs: Array[Dictionary] = []
	if scn == null:
		return refs
	var inst := scn.instantiate()
	if inst == null:
		return refs
	_collect_mesh_refs_recursive(inst, inst, refs)
	inst.free()
	return refs

static func _collect_mesh_refs_recursive(node: Node, root: Node, refs: Array[Dictionary]) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var n_lower: String = mi.name.to_lower()
			if not ("glass" in n_lower or "windowpane" in n_lower):
				refs.append({"mesh": mi.mesh, "xf": _get_node_rel_xform(mi, root)})
	for ch in node.get_children():
		_collect_mesh_refs_recursive(ch, root, refs)

## Thread-safe triangle extraction into per-piece PackedVector3Arrays (no SceneTree access).
## Only Piece 0 (foundation) and ground/first-story walls keep concave doorway trimeshes;
## roofs, upper floors, and high stories use O(1) BoxShape3Ds to keep GodotPhysics3D fast.
static func extract_piece_faces_from_refs(mesh_refs: Array, spec_dict: Dictionary = {}) -> Dictionary:
	var use_trimesh: PackedByteArray = PackedByteArray()
	use_trimesh.resize(48)
	if spec_dict.is_empty():
		use_trimesh.fill(1)
	else:
		use_trimesh.fill(0)
		use_trimesh[0] = 1
		var max_st_trimesh: int = 0 if int(spec_dict.get("stories", 1)) >= 3 else 1
		for p_d in spec_dict.get("pieces", []):
			if p_d is Dictionary:
				var pid_k: int = clampi(int(p_d.get("piece_id", 0)), 0, 47)
				var role_s: String = str(p_d.get("role", ""))
				var st_i: int = int(p_d.get("story", 0))
				if pid_k == 0 or (role_s in ["support_wall", "wall"] and st_i <= max_st_trimesh):
					use_trimesh[pid_k] = 1

	var buckets: Array[PackedVector3Array] = []
	buckets.resize(48)
	for bi in range(48):
		buckets[bi] = PackedVector3Array()

	for mr in mesh_refs:
		var src_mesh: Mesh = mr["mesh"]
		var xf: Transform3D = mr["xf"]
		var sc_det: float = xf.basis.determinant()
		for s_idx in range(src_mesh.get_surface_count()):
			var arrays: Array = src_mesh.surface_get_arrays(s_idx)
			if arrays.size() <= Mesh.ARRAY_VERTEX:
				continue
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			if verts.is_empty():
				continue
			var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2] if (arrays.size() > Mesh.ARRAY_TEX_UV2 and arrays[Mesh.ARRAY_TEX_UV2] is PackedVector2Array) else PackedVector2Array()
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if (arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] is PackedInt32Array) else PackedInt32Array()

			if not indices.is_empty():
				for k in range(0, indices.size() - 2, 3):
					var i0: int = indices[k]
					var i1: int = indices[k + 1]
					var i2: int = indices[k + 2]
					var pid: int = clampi(int(floor(uv2[i0].x * 64.0 + 0.1)), 0, 47) if i0 < uv2.size() else 0
					if use_trimesh[pid] == 0:
						continue
					var v0: Vector3 = xf * verts[i0]
					var v1: Vector3 = xf * verts[i1]
					var v2: Vector3 = xf * verts[i2]
					# Drop microscopic trim/bolt triangles on heavy meshes to keep GodotPhysics3D BVHs lean
					var area2_sq: float = (v1 - v0).cross(v2 - v0).length_squared()
					if pid > 0 and area2_sq < (0.01 if verts.size() > 3600 else 0.0025):
						continue
					if pid == 0 and verts.size() > 2400 and area2_sq < 0.0016:
						continue
					if sc_det >= 0.0:
						buckets[pid].push_back(v0)
						buckets[pid].push_back(v1)
						buckets[pid].push_back(v2)
					else:
						buckets[pid].push_back(v0)
						buckets[pid].push_back(v2)
						buckets[pid].push_back(v1)
			else:
				for k in range(0, verts.size() - 2, 3):
					var pid_s: int = clampi(int(floor(uv2[k].x * 64.0 + 0.1)), 0, 47) if k < uv2.size() else 0
					if use_trimesh[pid_s] == 0:
						continue
					var sv0: Vector3 = xf * verts[k]
					var sv1: Vector3 = xf * verts[k + 1]
					var sv2: Vector3 = xf * verts[k + 2]
					var s_area2_sq: float = (sv1 - sv0).cross(sv2 - sv0).length_squared()
					if pid_s > 0 and s_area2_sq < (0.01 if verts.size() > 3600 else 0.0025):
						continue
					if pid_s == 0 and verts.size() > 2400 and s_area2_sq < 0.0016:
						continue
					if sc_det >= 0.0:
						buckets[pid_s].push_back(sv0)
						buckets[pid_s].push_back(sv1)
						buckets[pid_s].push_back(sv2)
					else:
						buckets[pid_s].push_back(sv0)
						buckets[pid_s].push_back(sv2)
						buckets[pid_s].push_back(sv1)

	var out: Dictionary = {}
	for pid in range(48):
		if not buckets[pid].is_empty():
			out[pid] = buckets[pid]
	return out

static func extract_piece_faces_from_scene(scn: PackedScene, spec_dict: Dictionary = {}) -> Dictionary:
	return extract_piece_faces_from_refs(collect_scene_mesh_refs(scn), spec_dict)

static func extract_collision_faces_from_scene(scn: PackedScene) -> PackedVector3Array:
	var combined := PackedVector3Array()
	var fmap: Dictionary = extract_piece_faces_from_scene(scn)
	for arr in fmap.values():
		combined.append_array(arr as PackedVector3Array)
	return combined

static func build_piece_trimesh_map(faces_by_piece: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for pid_v in faces_by_piece.keys():
		var pid: int = int(pid_v)
		var faces: PackedVector3Array = faces_by_piece[pid_v]
		if faces.size() < 3:
			continue
		var sh := ConcavePolygonShape3D.new()
		sh.backface_collision = true
		sh.set_faces(faces)
		out[pid] = sh
	return out

static func _make_slab_faces(center: Vector3, he: Vector3) -> PackedVector3Array:
	var minp: Vector3 = center - he
	var maxp: Vector3 = center + he
	var c000 := Vector3(minp.x, minp.y, minp.z)
	var c100 := Vector3(maxp.x, minp.y, minp.z)
	var c010 := Vector3(minp.x, maxp.y, minp.z)
	var c110 := Vector3(maxp.x, maxp.y, minp.z)
	var c001 := Vector3(minp.x, minp.y, maxp.z)
	var c101 := Vector3(maxp.x, minp.y, maxp.z)
	var c011 := Vector3(minp.x, maxp.y, maxp.z)
	var c111 := Vector3(maxp.x, maxp.y, maxp.z)
	return PackedVector3Array([
		c010, c110, c111, c010, c111, c011, # top
		c000, c101, c100, c000, c001, c101, # bottom
		c001, c101, c111, c001, c111, c011, # +z
		c000, c110, c100, c000, c010, c110, # -z
		c100, c110, c111, c100, c111, c101, # +x
		c000, c001, c011, c000, c011, c010, # -x
	])

static func _create_shader_mat_from_orig(orig_mat: Material, spec_dict: Dictionary) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	var is_cutout: bool = false
	var alb_tex: Texture2D = _get_white_tex()
	var tint := Color.WHITE
	var rough: float = 0.85
	var metal: float = 0.04
	var em_tint := Color(0.0, 0.0, 0.0)
	var em_str: float = 0.0

	if orig_mat is BaseMaterial3D:
		var bm := orig_mat as BaseMaterial3D
		if bm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR or bm.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA:
			is_cutout = true
		var m_name: String = bm.resource_name.to_lower()
		if "cut" in m_name or "foliage" in m_name or "wire" in m_name:
			is_cutout = true
		if bm.albedo_texture != null:
			alb_tex = bm.albedo_texture
		tint = bm.albedo_color
		rough = bm.roughness
		metal = bm.metallic
		if bm.emission_enabled:
			em_tint = bm.emission
			em_str = bm.emission_energy_multiplier

	sm.shader = SHADER_CUTOUT if is_cutout else SHADER_OPAQUE
	if is_cutout:
		sm.set_shader_parameter("alpha_scissor", 0.42)
	sm.set_shader_parameter("albedo_tex", alb_tex)
	sm.set_shader_parameter("detail_noise_tex", DestructionNoiseAtlasClass.get_texture())
	sm.set_shader_parameter("albedo_tint", tint)
	sm.set_shader_parameter("roughness_val", rough)
	sm.set_shader_parameter("metallic_val", metal)
	sm.set_shader_parameter("emission_tint", em_tint)
	sm.set_shader_parameter("emission_strength", em_str)

	var a_cols: int = int(spec_dict.get("atlas_cols", 1))
	var a_rows: int = int(spec_dict.get("atlas_rows", 1))
	var a_pad: float = float(spec_dict.get("atlas_pad_uv", 0.03125))
	if alb_tex == _get_white_tex():
		a_cols = 1
		a_rows = 1
	sm.set_shader_parameter("atlas_cols", maxi(1, a_cols))
	sm.set_shader_parameter("atlas_rows", maxi(1, a_rows))
	sm.set_shader_parameter("atlas_pad_uv", a_pad)
	return sm

static func are_visuals_cached(b_spec_id: String) -> bool:
	return _converted_meshes.has(b_spec_id)

static func prepare_visuals_only(b_spec_id: String, glb_path: String, spec_dict: Dictionary) -> void:
	if _converted_meshes.has(b_spec_id):
		return
	var scn: PackedScene = _cached_scenes.get(glb_path, null)
	if scn == null and ResourceLoader.exists(glb_path):
		scn = load(glb_path) as PackedScene
		if scn != null:
			_cached_scenes[glb_path] = scn
	if scn == null:
		return
	var inst := scn.instantiate()
	if inst == null:
		return
	var entries: Array[Dictionary] = []
	var mat_list: Array[ShaderMaterial] = []
	var mat_map: Dictionary = {}
	_extract_converted_meshes_recursive(inst, inst, spec_dict, entries, mat_map, mat_list)
	_converted_meshes[b_spec_id] = entries
	_shader_mats_by_spec[b_spec_id] = mat_list
	inst.free()

static func _prepare_archetype_visual_and_pieces(b_spec_id: String, glb_path: String, spec_dict: Dictionary) -> void:
	if _converted_meshes.has(b_spec_id) and _piece_trimesh_cache.has(b_spec_id):
		return
	var scn: PackedScene = _cached_scenes.get(glb_path, null)
	if scn == null and ResourceLoader.exists(glb_path):
		scn = load(glb_path) as PackedScene
		if scn != null:
			_cached_scenes[glb_path] = scn
	if scn == null:
		return

	var inst := scn.instantiate()
	if inst == null:
		return

	if not _converted_meshes.has(b_spec_id):
		var entries: Array[Dictionary] = []
		var mat_list: Array[ShaderMaterial] = []
		var mat_map: Dictionary = {}
		_extract_converted_meshes_recursive(inst, inst, spec_dict, entries, mat_map, mat_list)
		_converted_meshes[b_spec_id] = entries
		_shader_mats_by_spec[b_spec_id] = mat_list

	if not _piece_trimesh_cache.has(b_spec_id):
		var mrefs: Array[Dictionary] = []
		_collect_mesh_refs_recursive(inst, inst, mrefs)
		var faces_by_piece: Dictionary = extract_piece_faces_from_refs(mrefs, spec_dict)
		var t_map: Dictionary = build_piece_trimesh_map(faces_by_piece)
		# Guarantee piece 0 foundation always has valid ConcavePolygonShape3D >= 12 face verts
		if not t_map.has(0) or (t_map[0] as ConcavePolygonShape3D).get_faces().size() < 12:
			var fp: Array = spec_dict.get("footprint_half_extents", [3.5, 3.5])
			var f_pad := _make_slab_faces(Vector3(0.0, 0.15, 0.0), Vector3(float(fp[0]), 0.18, float(fp[1])))
			var p0_sh := ConcavePolygonShape3D.new()
			p0_sh.backface_collision = true
			p0_sh.set_faces(f_pad)
			t_map[0] = p0_sh
		cache_piece_trimeshes(b_spec_id, t_map)

	inst.free()

static func _extract_converted_meshes_recursive(
	node: Node,
	root: Node,
	spec_dict: Dictionary,
	entries: Array[Dictionary],
	mat_map: Dictionary,
	mat_list: Array[ShaderMaterial]
) -> void:
	if node is MeshInstance3D:
		var orig_mi := node as MeshInstance3D
		if orig_mi.mesh != null:
			var n_lower: String = orig_mi.name.to_lower()
			var is_glass: bool = ("glass" in n_lower or "windowpane" in n_lower)
			var rel_xf: Transform3D = _get_node_rel_xform(orig_mi, root)
			var src_mesh: Mesh = orig_mi.mesh
			if is_glass:
				entries.append({
					"mesh": src_mesh,
					"xform": rel_xf,
					"is_glass": true,
					"cast_shadow": false,
				})
			else:
				var conv_mesh: Mesh = src_mesh.duplicate(false) as Mesh
				if conv_mesh != null:
					for s_idx in range(conv_mesh.get_surface_count()):
						var orig_mat: Material = orig_mi.get_active_material(s_idx)
						if orig_mat == null:
							orig_mat = src_mesh.surface_get_material(s_idx)
						var mat_key: String = str(orig_mat.get_rid().get_id()) if orig_mat != null else "default_white"
						var sm: ShaderMaterial
						if mat_map.has(mat_key):
							sm = mat_map[mat_key]
						else:
							sm = _create_shader_mat_from_orig(orig_mat, spec_dict)
							mat_map[mat_key] = sm
							mat_list.append(sm)
						conv_mesh.surface_set_material(s_idx, sm)

					if conv_mesh.get_surface_count() > 0:
						entries.append({
							"mesh": conv_mesh,
							"xform": rel_xf,
							"is_glass": false,
							"cast_shadow": true,
						})
	for ch in node.get_children():
		_extract_converted_meshes_recursive(ch, root, spec_dict, entries, mat_map, mat_list)

static func get_prewarm_items() -> Array[Dictionary]:
	preload_manifest_and_assets()
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var mat_op := ShaderMaterial.new()
	mat_op.shader = SHADER_OPAQUE
	mat_op.set_shader_parameter("albedo_tex", _get_white_tex())
	mat_op.set_shader_parameter("detail_noise_tex", DestructionNoiseAtlasClass.get_texture())
	var mat_cut := ShaderMaterial.new()
	mat_cut.shader = SHADER_CUTOUT
	mat_cut.set_shader_parameter("albedo_tex", _get_white_tex())
	mat_cut.set_shader_parameter("detail_noise_tex", DestructionNoiseAtlasClass.get_texture())
	return [
		{"mesh": box, "mat": mat_op},
		{"mesh": box, "mat": mat_cut},
	]

static func _get_damage_overlay_mat() -> ShaderMaterial:
	if _fallback_prewarm_mat == null:
		_fallback_prewarm_mat = ShaderMaterial.new()
		_fallback_prewarm_mat.shader = SHADER_OPAQUE
		_fallback_prewarm_mat.set_shader_parameter("albedo_tex", _get_white_tex())
		_fallback_prewarm_mat.set_shader_parameter("detail_noise_tex", DestructionNoiseAtlasClass.get_texture())
	return _fallback_prewarm_mat

func setup_building(
	p_building_id: String,
	p_cluster_id: String,
	p_biome_type: int,
	p_settlement_kind: String,
	cat_spec: Dictionary,
	p_dm = null,
	p_wfx = null,
	p_audio = null,
	p_zm = null,
	p_cam = null
) -> void:
	preload_manifest_and_assets()
	building_id = p_building_id
	cluster_id = p_cluster_id
	biome_type = p_biome_type
	settlement_kind = p_settlement_kind
	spec = cat_spec
	spec_id = str(cat_spec.get("id", "bldg_wooden_cabin"))
	display_name = str(cat_spec.get("display_name", "Building"))
	material_kind = str(cat_spec.get("material_kind", "wood"))
	stories = int(cat_spec.get("stories", 1))
	destruction_mgr_ref = p_dm
	weapon_fx_ref = p_wfx
	audio_manager_ref = p_audio
	zombie_manager_ref = p_zm
	camera_ref = p_cam
	if weapon_fx_ref != null and weapon_fx_ref.has_method("_ensure_fx_pool"):
		destruction_fx_pool_ref = weapon_fx_ref._ensure_fx_pool()

	var fp_arr: Array = cat_spec.get("footprint_half_extents", [3.5, 3.5])
	half_extents = Vector2(float(fp_arr[0]), float(fp_arr[1]))
	footprint_radius = half_extents.length()
	building_height = float(cat_spec.get("height", 4.5))
	ground_floor_y = float(cat_spec.get("ground_floor_y", 0.25))

	var ib: Dictionary = cat_spec.get("interior_bounds", {})
	var ib_min: Array = ib.get("min", [-half_extents.x * 0.72, 0.0, -half_extents.y * 0.72])
	var ib_max: Array = ib.get("max", [half_extents.x * 0.72, building_height * 0.78, half_extents.y * 0.72])
	interior_aabb_min = Vector3(float(ib_min[0]), float(ib_min[1]), float(ib_min[2]))
	interior_aabb_max = Vector3(float(ib_max[0]), float(ib_max[1]), float(ib_max[2]))

	interior_test_points.clear()
	for pt_arr in cat_spec.get("interior_test_points", []):
		if pt_arr is Array and pt_arr.size() >= 3:
			interior_test_points.append(Vector3(float(pt_arr[0]), float(pt_arr[1]), float(pt_arr[2])))

	opening_sockets.clear()
	var ops_src: Array = cat_spec.get("entry_openings", cat_spec.get("opening_sockets", []))
	for op in ops_src:
		if op is Dictionary:
			var pos_a: Array = op.get("local_pos", [0.0, ground_floor_y + 1.0, half_extents.y])
			var yaw_rad: float = float(op.get("yaw", deg_to_rad(float(op.get("local_yaw_deg", 0.0)))))
			opening_sockets.append({
				"idx": opening_sockets.size(),
				"id": str(op.get("id", "op_%d" % opening_sockets.size())),
				"kind": str(op.get("kind", "door")),
				"local_pos": Vector3(float(pos_a[0]), float(pos_a[1]), float(pos_a[2])),
				"yaw": yaw_rad,
				"width": float(op.get("width", 1.25)),
				"height": float(op.get("height", 2.2)),
				"occupied_module": null,
			})

	var glb_path: String = str(cat_spec.get("glb_path", ""))
	_prepare_archetype_visual_and_pieces(spec_id, glb_path, cat_spec)

	_init_pieces_from_spec(cat_spec)

	var bc: Color = BIOME_WEATHER_COLORS.get(biome_type, BIOME_WEATHER_COLORS[0])
	_biome_weather_vec = Vector4(bc.r, bc.g, bc.b, bc.a)

	_build_visuals_and_physics()
	_restore_persisted_state()
	_sync_all_shader_uniforms()
	_setup_done = true
	set_process(false)

func _init_pieces_from_spec(cat_spec: Dictionary) -> void:
	pieces.clear()
	_piece_by_id.clear()
	var sum_hp: float = 0.0
	var raw_pieces: Array = cat_spec.get("pieces", [])
	if raw_pieces.is_empty():
		raw_pieces = [{
			"piece_id": 0,
			"role": "foundation",
			"story": 0,
			"is_ground_support": true,
			"destructible": false,
			"material_kind": material_kind,
			"max_hp": 99999.0,
			"local_center": [0.0, 0.2, 0.0],
			"half_extents": [half_extents.x, 0.25, half_extents.y],
			"support_parents": [],
		}]

	for p_dict in raw_pieces:
		if not (p_dict is Dictionary):
			continue
		var pid: int = clampi(int(p_dict.get("piece_id", 0)), 0, 47)
		var is_dest: bool = bool(p_dict.get("destructible", pid > 0))
		var raw_p_hp: float = float(p_dict.get("max_hp", 160.0))
		var tuned_hp: float = 99999.0 if not is_dest else clampf(raw_p_hp, 85.0, 265.0)
		var lc: Array = p_dict.get("local_center", [0.0, 1.5, 0.0])
		var he: Array = p_dict.get("half_extents", [1.5, 1.5, 1.5])
		var parents: Array[int] = []
		for par_id in p_dict.get("support_parents", []):
			parents.append(int(par_id))
		var rec := {
			"piece_id": pid,
			"role": str(p_dict.get("role", "wall")),
			"story": int(p_dict.get("story", 0)),
			"is_ground_support": bool(p_dict.get("is_ground_support", false)),
			"destructible": is_dest,
			"material_kind": str(p_dict.get("material_kind", material_kind)),
			"max_hp": tuned_hp,
			"hp": tuned_hp,
			"local_center": Vector3(float(lc[0]), float(lc[1]), float(lc[2])),
			"half_extents": Vector3(float(he[0]), float(he[1]), float(he[2])),
			"support_parents": parents,
			"broken": false,
		}
		pieces.append(rec)
		_piece_by_id[pid] = rec
		if is_dest:
			sum_hp += tuned_hp

	max_hp = maxf(240.0, sum_hp)
	hp = max_hp
	_broken_bits_lo = 0
	_broken_bits_hi = 0
	_damaged_bits_lo = 0
	_damaged_bits_hi = 0
	_heavy_dmg_bits_lo = 0
	_heavy_dmg_bits_hi = 0

func _build_visuals_and_physics() -> void:
	_solid_meshes.clear()
	_glass_meshes.clear()
	_col_by_piece_id.clear()

	building_body = StaticBody3D.new()
	building_body.name = "BuildingBody"
	building_body.collision_layer = 1
	building_body.collision_mask = 3
	building_body.set_meta("building_ref", self)
	building_body.set_meta("enterable_building_ref", self)
	building_body.set_meta("building_id", building_id)
	add_child(building_body)

	var t_map: Dictionary = _piece_trimesh_cache.get(spec_id, {})
	# Sort piece IDs so PieceCol_0 (foundation) is ALWAYS child(0) of building_body
	var sorted_pids: Array[int] = []
	for pid in _piece_by_id.keys():
		sorted_pids.append(int(pid))
	sorted_pids.sort()

	for pid in sorted_pids:
		var col := CollisionShape3D.new()
		col.name = "PieceCol_%d" % pid
		col.set_meta("piece_id", pid)
		if t_map.has(pid) and t_map[pid] is ConcavePolygonShape3D:
			col.shape = t_map[pid]
		else:
			var p_rec: Dictionary = _piece_by_id[pid]
			var box := BoxShape3D.new()
			var p_he: Vector3 = p_rec["half_extents"]
			box.size = Vector3(maxf(0.3, p_he.x * 2.0), maxf(0.3, p_he.y * 2.0), maxf(0.3, p_he.z * 2.0))
			col.shape = box
			col.position = p_rec["local_center"]
		building_body.add_child(col)
		_col_by_piece_id[pid] = col

	# Visual meshes referencing shared pre-converted ArrayMesh + cached ShaderMaterials
	_visual_root = Node3D.new()
	_visual_root.name = "VisualRoot"
	add_child(_visual_root)

	var vis_entries: Array = _converted_meshes.get(spec_id, [])
	for i in range(vis_entries.size()):
		var ve: Dictionary = vis_entries[i]
		var mi := MeshInstance3D.new()
		mi.name = "GlassMesh_%d" % i if bool(ve["is_glass"]) else "BuildingMesh_%d" % i
		mi.mesh = ve["mesh"]
		mi.transform = ve["xform"]
		mi.visibility_range_end = 360.0
		mi.visibility_range_end_margin = 20.0
		if bool(ve["is_glass"]):
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_glass_meshes.append(mi)
		else:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			_solid_meshes.append(mi)
		_visual_root.add_child(mi)

func _set_bit(pid: int, flag: bool, lo_hi: Array[int]) -> void:
	if pid < 0 or pid >= 48:
		return
	if pid < 24:
		var m_lo: int = 1 << pid
		lo_hi[0] = (lo_hi[0] | m_lo) if flag else (lo_hi[0] & (~m_lo))
	else:
		var m_hi: int = 1 << (pid - 24)
		lo_hi[1] = (lo_hi[1] | m_hi) if flag else (lo_hi[1] & (~m_hi))

func _rebuild_bitmasks() -> void:
	var b_lohi: Array[int] = [0, 0]
	var d_lohi: Array[int] = [0, 0]
	var h_lohi: Array[int] = [0, 0]
	for p_rec in pieces:
		var pid: int = int(p_rec["piece_id"])
		if bool(p_rec["broken"]):
			_set_bit(pid, true, b_lohi)
		elif bool(p_rec["destructible"]):
			var r: float = float(p_rec["hp"]) / maxf(1.0, float(p_rec["max_hp"]))
			if r < 0.38:
				_set_bit(pid, true, h_lohi)
			elif r < 0.76:
				_set_bit(pid, true, d_lohi)
	_broken_bits_lo = b_lohi[0]
	_broken_bits_hi = b_lohi[1]
	_damaged_bits_lo = d_lohi[0]
	_damaged_bits_hi = d_lohi[1]
	_heavy_dmg_bits_lo = h_lohi[0]
	_heavy_dmg_bits_hi = h_lohi[1]

func _sync_all_shader_uniforms() -> void:
	_rebuild_bitmasks()
	var fl_amt: float = clampf(_flash_timer / 0.18, 0.0, 1.0)
	for mi in _solid_meshes:
		if not is_instance_valid(mi):
			continue
		mi.set_instance_shader_parameter("broken_bits_lo", _broken_bits_lo)
		mi.set_instance_shader_parameter("broken_bits_hi", _broken_bits_hi)
		mi.set_instance_shader_parameter("damaged_bits_lo", _damaged_bits_lo)
		mi.set_instance_shader_parameter("damaged_bits_hi", _damaged_bits_hi)
		mi.set_instance_shader_parameter("heavy_dmg_bits_lo", _heavy_dmg_bits_lo)
		mi.set_instance_shader_parameter("heavy_dmg_bits_hi", _heavy_dmg_bits_hi)
		mi.set_instance_shader_parameter("flash_piece_id", _flash_piece_id)
		mi.set_instance_shader_parameter("hit_flash", fl_amt)
		mi.set_instance_shader_parameter("biome_weather", _biome_weather_vec)

func _recompute_total_hp() -> void:
	var rem: float = 0.0
	for p_rec in pieces:
		if bool(p_rec["destructible"]) and not bool(p_rec["broken"]):
			rem += maxf(0.0, float(p_rec["hp"]))
	hp = rem

func _restore_persisted_state() -> void:
	if destruction_mgr_ref == null or not destruction_mgr_ref.has_method("get_building_destruction_state"):
		return
	var state: Dictionary = destruction_mgr_ref.get_building_destruction_state(building_id)
	if state.is_empty():
		return

	if bool(state.get("collapsed", false)):
		_set_collapsed_immediate(true)
		return

	glass_broken = bool(state.get("glass_broken", false))
	if glass_broken:
		for gm in _glass_meshes:
			if is_instance_valid(gm):
				gm.visible = false

	var brk_arr: Array = state.get("broken_indices", [])
	for pid_v in brk_arr:
		var pid: int = int(pid_v)
		if _piece_by_id.has(pid):
			var p_rec: Dictionary = _piece_by_id[pid]
			p_rec["broken"] = true
			p_rec["hp"] = 0.0
			if _col_by_piece_id.has(pid):
				var col: CollisionShape3D = _col_by_piece_id[pid]
				if is_instance_valid(col):
					col.disabled = true

	_recompute_total_hp()
	var saved_ratio: float = float(state.get("hp_ratio", -1.0))
	if saved_ratio >= 0.0 and saved_ratio < 0.999:
		hp = minf(hp, max_hp * clampf(saved_ratio, 0.0, 1.0))
		if brk_arr.is_empty():
			# Apply proportional surface damage across intact walls when partial HP was persisted
			for p_rec in pieces:
				if bool(p_rec["destructible"]) and not bool(p_rec["broken"]):
					p_rec["hp"] = float(p_rec["max_hp"]) * clampf(saved_ratio, 0.05, 1.0)

func _process(delta: float) -> void:
	if _flash_timer > 0.0:
		_flash_timer = maxf(0.0, _flash_timer - delta)
		var fl_amt: float = clampf(_flash_timer / 0.18, 0.0, 1.0)
		for mi in _solid_meshes:
			if is_instance_valid(mi):
				mi.set_instance_shader_parameter("hit_flash", fl_amt)

	if not _collapse_queue.is_empty():
		var batch: int = 3
		var fx_pool = _get_fx_pool()
		if fx_pool != null and fx_pool.perf_monitor_ref != null and fx_pool.perf_monitor_ref.has_method("get_collapse_pieces_per_tick"):
			batch = maxi(1, int(fx_pool.perf_monitor_ref.get_collapse_pieces_per_tick()))
		for _i in range(mini(batch, _collapse_queue.size())):
			var q_item: Dictionary = _collapse_queue.pop_front()
			var q_pid: int = int(q_item["pid"])
			var q_dir: Vector3 = q_item["dir"]
			var p_rec: Dictionary = _piece_by_id.get(q_pid, {})
			if not p_rec.is_empty() and not bool(p_rec["broken"]):
				_break_piece_internal(q_pid, q_dir, true)
		_recompute_total_hp()
		_sync_all_shader_uniforms()
		_check_structural_stability(Vector3.ZERO, false)

	if _flash_timer <= 0.0 and _collapse_queue.is_empty():
		set_process(false)

func _get_fx_pool():
	if destruction_fx_pool_ref != null and is_instance_valid(destruction_fx_pool_ref):
		return destruction_fx_pool_ref
	if weapon_fx_ref != null and is_instance_valid(weapon_fx_ref) and weapon_fx_ref.has_method("_ensure_fx_pool"):
		destruction_fx_pool_ref = weapon_fx_ref._ensure_fx_pool()
	return destruction_fx_pool_ref

func resolve_piece_index_from_shape(shape_idx: int) -> int:
	if not is_instance_valid(building_body) or shape_idx < 0:
		return -1
	var owner_id: int = building_body.shape_find_owner(shape_idx)
	if owner_id < 0:
		return -1
	var owner_obj: Object = building_body.shape_owner_get_owner(owner_id)
	if owner_obj != null and owner_obj.has_meta("piece_id"):
		return int(owner_obj.get_meta("piece_id"))
	return -1

func _find_nearest_alive_piece(hit_pos: Vector3, allow_foundation: bool = false) -> int:
	var best_pid: int = -1
	var best_d2: float = 1e12
	for p_rec in pieces:
		if bool(p_rec["broken"]):
			continue
		if not allow_foundation and not bool(p_rec["destructible"]):
			continue
		var w_c: Vector3 = global_transform * (p_rec["local_center"] as Vector3)
		var d2: float = w_c.distance_squared_to(hit_pos)
		if d2 < best_d2:
			best_d2 = d2
			best_pid = int(p_rec["piece_id"])
	return best_pid

func apply_piece_damage(
	piece_idx: int,
	raw_damage: float,
	hit_pos: Vector3,
	source_kind: String = "rifle"
) -> Dictionary:
	if is_collapsed:
		return {"hit": false, "collapsed": true}

	var pid: int = piece_idx
	if not _piece_by_id.has(pid) or bool(_piece_by_id[pid]["broken"]) or not bool(_piece_by_id[pid]["destructible"]):
		pid = _find_nearest_alive_piece(hit_pos, false)
	if pid < 0:
		return {"hit": false, "collapsed": is_collapsed}

	var mult: float = 1.0
	match source_kind:
		"melee":
			mult = 1.15
		"rpg":
			mult = 1.40
		"vehicle":
			mult = 1.18
		"barrel":
			mult = 1.35

	var dmg: float = maxf(2.0, raw_damage * mult)
	var p_rec: Dictionary = _piece_by_id[pid]
	p_rec["hp"] = maxf(0.0, float(p_rec["hp"]) - dmg)
	var piece_broke: bool = float(p_rec["hp"]) <= 0.0

	_recompute_total_hp()
	_flash_piece_id = pid
	_flash_timer = 0.18
	set_process(true)

	var p_up: Vector3 = global_transform.basis.y.normalized()
	var impact_dir: Vector3 = ((global_transform * (p_rec["local_center"] as Vector3)) - hit_pos).normalized()
	if impact_dir.length_squared() < 0.05:
		impact_dir = p_up

	if not glass_broken:
		glass_broken = true
		for gm in _glass_meshes:
			if is_instance_valid(gm):
				gm.visible = false
		_spawn_piece_shards(hit_pos, "glass", 5)

	if piece_broke:
		_break_piece_internal(pid, impact_dir, true)
		_queue_unsupported_pieces(impact_dir)
		_check_structural_stability(impact_dir, true)
	else:
		_spawn_piece_shards(hit_pos, str(p_rec.get("material_kind", material_kind)), 4)

	_recompute_total_hp()
	_sync_all_shader_uniforms()

	if not is_collapsed and destruction_mgr_ref != null and destruction_mgr_ref.has_method("mark_building_damage_state"):
		destruction_mgr_ref.mark_building_damage_state(building_id, clampf(hp / maxf(1.0, max_hp), 0.0, 1.0), glass_broken)

	return {
		"hit": true,
		"building": self,
		"piece_id": pid,
		"piece_broken": piece_broke,
		"hp": hp,
		"max_hp": max_hp,
		"collapsed": is_collapsed,
		"glass_broken": glass_broken,
		"material_kind": str(p_rec.get("material_kind", material_kind)),
	}

func apply_damage(raw_damage: float, hit_pos: Vector3, source_kind: String = "rifle") -> Dictionary:
	var pid: int = _find_nearest_alive_piece(hit_pos, false)
	if pid < 0:
		return {"hit": false, "collapsed": is_collapsed}
	return apply_piece_damage(pid, raw_damage, hit_pos, source_kind)

func apply_explosion_damage(impact_pos: Vector3, blast_radius: float, base_damage: float) -> Dictionary:
	if is_collapsed:
		return {"hit": false, "collapsed": true}

	var eff_rad: float = maxf(4.0, blast_radius)
	var hit_any: bool = false
	var any_broke: bool = false
	var broken_pids: Array[int] = []
	var blast_dir_fallback: Vector3 = (global_position - impact_pos).normalized()

	for p_rec in pieces:
		if not bool(p_rec["destructible"]) or bool(p_rec["broken"]):
			continue
		var w_c: Vector3 = global_transform * (p_rec["local_center"] as Vector3)
		var p_he: Vector3 = p_rec["half_extents"]
		var reach: float = maxf(p_he.x, maxf(p_he.y, p_he.z)) * 0.65
		var dist: float = maxf(0.0, w_c.distance_to(impact_pos) - reach)
		if dist > eff_rad:
			continue
		hit_any = true
		var falloff: float = clampf(1.0 - (dist / eff_rad) * 0.72, 0.22, 1.0)
		var d_amt: float = base_damage * falloff * 1.15
		p_rec["hp"] = maxf(0.0, float(p_rec["hp"]) - d_amt)
		if float(p_rec["hp"]) <= 0.0:
			broken_pids.append(int(p_rec["piece_id"]))
			any_broke = true

	if not hit_any:
		return {"hit": false, "collapsed": false}

	if not glass_broken:
		glass_broken = true
		for gm in _glass_meshes:
			if is_instance_valid(gm):
				gm.visible = false

	_flash_piece_id = 99
	_flash_timer = 0.18
	set_process(true)

	for pid in broken_pids:
		var p_r: Dictionary = _piece_by_id[pid]
		var w_p: Vector3 = global_transform * (p_r["local_center"] as Vector3)
		var dir_v: Vector3 = (w_p - impact_pos).normalized()
		if dir_v.length_squared() < 0.05:
			dir_v = blast_dir_fallback
		_break_piece_internal(pid, dir_v, true)

	if any_broke:
		_queue_unsupported_pieces(blast_dir_fallback)
		_check_structural_stability(blast_dir_fallback, true)

	if not is_collapsed:
		_spawn_piece_shards(impact_pos, material_kind, 10)

	_recompute_total_hp()
	_sync_all_shader_uniforms()

	if not is_collapsed and destruction_mgr_ref != null and destruction_mgr_ref.has_method("mark_building_damage_state"):
		destruction_mgr_ref.mark_building_damage_state(building_id, clampf(hp / maxf(1.0, max_hp), 0.0, 1.0), glass_broken)

	return {
		"hit": true,
		"building": self,
		"hp": hp,
		"max_hp": max_hp,
		"collapsed": is_collapsed,
		"glass_broken": glass_broken,
		"broken_count": broken_pids.size(),
	}

func apply_vehicle_impact_at(impact_pos: Vector3, speed_kmh: float, dv_mag: float) -> Dictionary:
	if is_collapsed:
		return {"hit": false, "collapsed": true}
	var kinetic_dmg: float = clampf(speed_kmh * 2.1 + dv_mag * 8.5, 18.0, 420.0)
	var targets: Array[Dictionary] = []
	for p_rec in pieces:
		if not bool(p_rec["destructible"]) or bool(p_rec["broken"]):
			continue
		var w_c: Vector3 = global_transform * (p_rec["local_center"] as Vector3)
		var p_he: Vector3 = p_rec["half_extents"]
		var reach: float = maxf(p_he.x, p_he.z) * 0.65
		var d: float = maxf(0.0, w_c.distance_to(impact_pos) - reach)
		if d <= 3.6:
			targets.append({"pid": int(p_rec["piece_id"]), "d": d})
	targets.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))

	if targets.is_empty():
		return apply_damage(kinetic_dmg, impact_pos, "vehicle")

	var res := {}
	var max_hits: int = mini(2, targets.size())
	for i in range(max_hits):
		var scale_f: float = 1.0 if i == 0 else 0.55
		res = apply_piece_damage(int(targets[i]["pid"]), kinetic_dmg * scale_f, impact_pos, "vehicle")
		if is_collapsed:
			break
	return res

func _break_piece_internal(pid: int, impact_dir: Vector3, spawn_fx: bool) -> void:
	if not _piece_by_id.has(pid):
		return
	var p_rec: Dictionary = _piece_by_id[pid]
	if bool(p_rec["broken"]):
		return
	p_rec["broken"] = true
	p_rec["hp"] = 0.0

	if _col_by_piece_id.has(pid):
		var col: CollisionShape3D = _col_by_piece_id[pid]
		if is_instance_valid(col):
			col.disabled = true

	if destruction_mgr_ref != null and destruction_mgr_ref.has_method("mark_building_piece_broken"):
		destruction_mgr_ref.mark_building_piece_broken(building_id, pid)

	if spawn_fx and pid > 0:
		var w_pos: Vector3 = global_transform * (p_rec["local_center"] as Vector3)
		var p_up: Vector3 = global_transform.basis.y.normalized()
		var fx_pool = _get_fx_pool()
		if fx_pool != null:
			var push_d: Vector3 = impact_dir.normalized() if impact_dir.length_squared() > 0.05 else p_up
			var lin_v: Vector3 = push_d * randf_range(5.0, 10.5) + p_up * randf_range(2.0, 5.5)
			var ang_v := Vector3(randf_range(-4.5, 4.5), randf_range(-4.5, 4.5), randf_range(-4.5, 4.5))
			var p_he: Vector3 = p_rec["half_extents"]
			fx_pool.spawn_building_piece_debris(
				Transform3D(global_transform.basis, w_pos),
				p_he,
				str(p_rec.get("material_kind", material_kind)),
				str(p_rec.get("role", "wall")),
				lin_v,
				ang_v,
				3.8
			)
			_spawn_piece_shards(w_pos, str(p_rec.get("material_kind", material_kind)), 6)

func _spawn_piece_shards(world_pos: Vector3, mk: String, count: int) -> void:
	var fx_pool = _get_fx_pool()
	var p_up: Vector3 = global_transform.basis.y.normalized()
	if fx_pool != null:
		fx_pool.spawn_shard_burst(world_pos, p_up, count, mk, 13.0, Vector2(0.24, 0.56), 0.9)
	elif weapon_fx_ref != null and weapon_fx_ref.has_method("spawn_debris_burst"):
		weapon_fx_ref.spawn_debris_burst(world_pos, p_up, count, Color(0.55, 0.48, 0.40), 12.0, Vector2(0.16, 0.40))

func _queue_unsupported_pieces(impact_dir: Vector3) -> void:
	# Multi-pass connectivity from piece 0 (foundation) and surviving ground supports
	var supported: Dictionary = {}
	for p_rec in pieces:
		var pid: int = int(p_rec["piece_id"])
		if not bool(p_rec["broken"]) and (pid == 0 or int(p_rec["story"]) == 0):
			supported[pid] = true

	var changed: bool = true
	while changed:
		changed = false
		for p_rec in pieces:
			var pid: int = int(p_rec["piece_id"])
			if bool(p_rec["broken"]) or supported.has(pid):
				continue
			var parents: Array = p_rec["support_parents"]
			if parents.is_empty():
				if int(p_rec["story"]) == 0:
					supported[pid] = true
					changed = true
				continue
			var alive_pars: int = 0
			for par_id in parents:
				var p_int: int = int(par_id)
				if supported.has(p_int) and _piece_by_id.has(p_int) and not bool(_piece_by_id[p_int]["broken"]):
					alive_pars += 1
			var min_needed: int = 1 if parents.size() <= 1 else maxi(1, int(ceil(float(parents.size()) * 0.30)))
			if alive_pars >= min_needed:
				supported[pid] = true
				changed = true

	var queued_ids: Dictionary = {}
	for q_it in _collapse_queue:
		queued_ids[int(q_it["pid"])] = true

	for p_rec in pieces:
		var pid: int = int(p_rec["piece_id"])
		if bool(p_rec["destructible"]) and not bool(p_rec["broken"]) and not supported.has(pid) and not queued_ids.has(pid):
			_collapse_queue.append({"pid": pid, "dir": impact_dir})
			queued_ids[pid] = true

func _check_structural_stability(impact_dir: Vector3, allow_full_collapse: bool) -> void:
	if is_collapsed:
		return
	var total_sup: int = 0
	var alive_sup: int = 0
	for p_rec in pieces:
		if bool(p_rec["is_ground_support"]) and bool(p_rec["destructible"]):
			total_sup += 1
			if not bool(p_rec["broken"]):
				alive_sup += 1
	var rem_ratio: float = hp / maxf(1.0, max_hp)
	var sup_lost: bool = (total_sup > 0 and float(alive_sup) / float(total_sup) < 0.28)
	if allow_full_collapse and (sup_lost or rem_ratio < 0.24):
		_trigger_structural_collapse(impact_dir)

func _trigger_structural_collapse(impact_dir: Vector3) -> void:
	if is_collapsed:
		return
	is_collapsed = true
	hp = 0.0
	glass_broken = true
	_collapse_queue.clear()

	# Spawn dynamic debris slabs for a bounded subset of surviving pieces
	var spawn_cap: int = 4
	var fx_pool = _get_fx_pool()
	if fx_pool != null and fx_pool.perf_monitor_ref != null and fx_pool.perf_monitor_ref.has_method("get_max_active_rigids"):
		spawn_cap = clampi(int(fx_pool.perf_monitor_ref.get_max_active_rigids()) / 3, 2, 5)

	var spawned: int = 0
	for p_rec in pieces:
		var pid: int = int(p_rec["piece_id"])
		var do_fx: bool = (pid > 0 and not bool(p_rec["broken"]) and spawned < spawn_cap)
		if do_fx:
			spawned += 1
		p_rec["broken"] = true
		p_rec["hp"] = 0.0
		if _col_by_piece_id.has(pid):
			var col: CollisionShape3D = _col_by_piece_id[pid]
			if is_instance_valid(col):
				col.disabled = true
		if do_fx:
			var w_pos: Vector3 = global_transform * (p_rec["local_center"] as Vector3)
			var p_up: Vector3 = global_transform.basis.y.normalized()
			var outward: Vector3 = (w_pos - global_position).slide(p_up).normalized()
			if outward.length_squared() < 0.05:
				outward = impact_dir.normalized() if impact_dir.length_squared() > 0.05 else Vector3.FORWARD
			var vel: Vector3 = outward * randf_range(5.0, 11.0) + p_up * randf_range(3.0, 7.5)
			var ang := Vector3(randf_range(-4.0, 4.0), randf_range(-4.0, 4.0), randf_range(-4.0, 4.0))
			if fx_pool != null:
				fx_pool.spawn_building_piece_debris(
					Transform3D(global_transform.basis, w_pos),
					p_rec["half_extents"],
					str(p_rec.get("material_kind", material_kind)),
					str(p_rec.get("role", "wall")),
					vel,
					ang,
					4.2
				)

	if fx_pool != null:
		fx_pool.spawn_shard_burst(
			global_position + global_transform.basis.y * 1.4,
			global_transform.basis.y.normalized(),
			14,
			material_kind,
			16.0,
			Vector2(0.32, 0.72),
			maxf(half_extents.x, half_extents.y) * 0.75
		)

	_set_collapsed_immediate(false)

	# Break mounted Safe-House modules
	var copy_mods: Array[Node] = mounted_modules.duplicate()
	mounted_modules.clear()
	for mod in copy_mods:
		if is_instance_valid(mod) and mod.has_method("apply_damage"):
			mod.apply_damage(9999.0, "collapse", global_position)

	if weapon_fx_ref != null and weapon_fx_ref.has_method("spawn_explosion"):
		weapon_fx_ref.spawn_explosion(global_position + global_transform.basis.y * 1.4, maxf(half_extents.x, half_extents.y) * 1.35)
	if camera_ref != null and camera_ref.has_method("add_trauma"):
		var cam_d: float = camera_ref.global_position.distance_to(global_position)
		if cam_d < 85.0:
			camera_ref.add_trauma(clampf(1.0 - cam_d / 85.0, 0.15, 0.72))
	if audio_manager_ref != null and audio_manager_ref.has_method("play_collapse_rumble_sfx"):
		audio_manager_ref.play_collapse_rumble_sfx(global_position)
	if zombie_manager_ref != null and zombie_manager_ref.has_method("alert_sound_at"):
		zombie_manager_ref.alert_sound_at(global_position, 92.0)

	if destruction_mgr_ref != null and destruction_mgr_ref.has_method("mark_building_collapsed"):
		destruction_mgr_ref.mark_building_collapsed(building_id)

	shelter_state_changed.emit(self, get_shelter_status())
	building_collapsed.emit(self)

func _set_collapsed_immediate(_quiet: bool) -> void:
	is_collapsed = true
	hp = 0.0
	glass_broken = true
	for p_rec in pieces:
		p_rec["broken"] = true
		p_rec["hp"] = 0.0
	for col in _col_by_piece_id.values():
		if is_instance_valid(col):
			col.disabled = true
	for mi in _solid_meshes:
		if is_instance_valid(mi):
			mi.visible = false
	for gm in _glass_meshes:
		if is_instance_valid(gm):
			gm.visible = false
	_spawn_rubble_ruins()

func _spawn_rubble_ruins() -> void:
	if not _rubble_nodes.is_empty():
		return
	preload_manifest_and_assets()
	if _rubble_scene == null:
		return
	var num_mounds: int = maxi(2, mini(4, int(ceil((half_extents.x * half_extents.y) / 14.0))))
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(building_id)
	for i in range(num_mounds):
		var mound := _rubble_scene.instantiate() as Node3D
		if mound == null:
			continue
		var ox: float = rng.randf_range(-half_extents.x * 0.48, half_extents.x * 0.48)
		var oz: float = rng.randf_range(-half_extents.y * 0.48, half_extents.y * 0.48)
		mound.position = Vector3(ox, 0.02, oz)
		mound.rotation.y = rng.randf_range(0.0, TAU)
		var sc: float = rng.randf_range(0.85, 1.30)
		mound.scale = Vector3(sc, sc * rng.randf_range(0.75, 1.1), sc)
		for mn in mound.find_children("*", "MeshInstance3D", true, false):
			(mn as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if mound is MeshInstance3D:
			(mound as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mound)
		_rubble_nodes.append(mound)

# ==============================================================================
# SAFE-HOUSE SHELTER / OPENING SOCKETS / WALKABILITY CONTRACT
# ==============================================================================

func register_module(mod: Node, socket_idx: int = -1) -> void:
	if mod == null or not is_instance_valid(mod):
		return
	if not mounted_modules.has(mod):
		mounted_modules.append(mod)
	if socket_idx >= 0 and socket_idx < opening_sockets.size():
		opening_sockets[socket_idx]["occupied_module"] = mod
	notify_shelter_changed()

func unregister_module(mod: Node) -> void:
	mounted_modules.erase(mod)
	for s in opening_sockets:
		if s.get("occupied_module") == mod:
			s["occupied_module"] = null
	notify_shelter_changed()

func notify_shelter_changed() -> void:
	shelter_state_changed.emit(self, get_shelter_status())

func get_opening_sockets() -> Array[Dictionary]:
	return opening_sockets

func get_opening_world_transform(socket_idx: int) -> Transform3D:
	if socket_idx < 0 or socket_idx >= opening_sockets.size():
		return global_transform
	var s: Dictionary = opening_sockets[socket_idx]
	var local_b := Basis(Vector3.UP, float(s.get("yaw", 0.0)))
	var local_xf := Transform3D(local_b, s["local_pos"] as Vector3)
	return global_transform * local_xf

func find_nearest_opening_socket(world_pos: Vector3, allowed_kinds: Array = [], max_dist: float = 2.4) -> Dictionary:
	if is_collapsed:
		return {}
	var best_idx: int = -1
	var best_d: float = max_dist
	for i in range(opening_sockets.size()):
		var s: Dictionary = opening_sockets[i]
		if not allowed_kinds.is_empty() and not allowed_kinds.has(str(s.get("kind", ""))):
			continue
		var occ = s.get("occupied_module")
		if occ != null and is_instance_valid(occ) and not bool(occ.get("is_broken")):
			continue
		var wx: Transform3D = get_opening_world_transform(i)
		var d: float = wx.origin.distance_to(world_pos)
		if d <= best_d:
			best_d = d
			best_idx = i
	if best_idx < 0:
		return {}
	return {
		"socket_idx": best_idx,
		"socket": opening_sockets[best_idx],
		"world_transform": get_opening_world_transform(best_idx),
		"distance": best_d,
	}

func get_shelter_status() -> Dictionary:
	var total_ops: int = opening_sockets.size()
	var sealed_ops: int = 0
	var locked_doors: int = 0
	var has_bed: bool = false
	var has_workbench: bool = false
	var has_light: bool = false
	var breached_walls: int = 0

	for p_rec in pieces:
		if bool(p_rec["destructible"]) and bool(p_rec["broken"]):
			breached_walls += 1

	for s in opening_sockets:
		var s_world: Vector3 = to_global(s["local_pos"] as Vector3)
		var mod = s.get("occupied_module")
		var covered: bool = false
		if mod != null and is_instance_valid(mod) and not bool(mod.get("is_broken")):
			covered = bool(mod.is_blocking_entry()) if mod.has_method("is_blocking_entry") else true
			if bool(mod.get("is_locked")):
				locked_doors += 1
		if not covered:
			for m in mounted_modules:
				if m == null or not is_instance_valid(m) or bool(m.get("is_broken")):
					continue
				if m.has_method("is_blocking_entry") and bool(m.is_blocking_entry()):
					if (m as Node3D).global_position.distance_to(s_world) <= 1.35:
						covered = true
						break
		if covered:
			sealed_ops += 1

	for mod in mounted_modules:
		if mod == null or not is_instance_valid(mod) or bool(mod.get("is_broken")):
			continue
		match str(mod.get("module_id")):
			"living_bed":
				has_bed = true
			"living_workbench":
				has_workbench = true
			"living_lantern":
				has_light = true

	var intact: bool = not is_collapsed and breached_walls == 0 and (hp > max_hp * 0.28)
	var is_sealed: bool = intact and ((total_ops == 0) or (sealed_ops >= total_ops))
	return {
		"building_id": building_id,
		"display_name": display_name,
		"intact": intact,
		"is_collapsed": is_collapsed,
		"is_sealed": is_sealed,
		"sealed": is_sealed,
		"sealed_openings": sealed_ops,
		"covered_openings": sealed_ops,
		"total_openings": total_ops,
		"breached_pieces": breached_walls,
		"locked_doors": locked_doors,
		"has_bed": has_bed,
		"has_workbench": has_workbench,
		"has_light": has_light,
		"has_lantern": has_light,
		"is_claimed_safehouse": has_bed and not is_collapsed,
		"is_secured": is_sealed and has_bed,
		"hp": hp,
		"max_hp": max_hp,
	}

func is_point_inside_footprint(world_pos: Vector3, margin: float = 0.0) -> bool:
	var max_r: float = footprint_radius + margin + 1.5
	if global_position.distance_squared_to(world_pos) > max_r * max_r:
		return false
	var lp: Vector3 = global_transform.affine_inverse() * world_pos
	return (
		absf(lp.x) <= half_extents.x + margin
		and absf(lp.z) <= half_extents.y + margin
		and lp.y >= -1.2
		and lp.y <= building_height + 1.5
	)

func is_point_inside_interior(world_pos: Vector3, margin: float = 0.25) -> bool:
	if is_collapsed:
		return false
	var max_r: float = footprint_radius + margin + 1.5
	if global_position.distance_squared_to(world_pos) > max_r * max_r:
		return false
	var lp: Vector3 = global_transform.affine_inverse() * world_pos
	return (
		lp.x >= interior_aabb_min.x - margin and lp.x <= interior_aabb_max.x + margin
		and lp.y >= interior_aabb_min.y - 0.6 and lp.y <= interior_aabb_max.y + margin
		and lp.z >= interior_aabb_min.z - margin and lp.z <= interior_aabb_max.z + margin
	)

func get_world_test_points() -> Array[Vector3]:
	var pts: Array[Vector3] = []
	for lp in interior_test_points:
		pts.append(global_transform * lp)
	return pts

func set_biome_weather(tint_strength: Vector4) -> void:
	_biome_weather_vec = tint_strength
	for mi in _solid_meshes:
		if is_instance_valid(mi):
			mi.set_instance_shader_parameter("biome_weather", _biome_weather_vec)
