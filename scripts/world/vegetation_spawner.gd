class_name VegetationSpawner
extends Node3D

## VegetationSpawner
## High-performance procedural biome ecology, geological outcroppings,
## shoreline flora, and canonical exploration landmarks across the Cube-Sphere planet.
##
## Features:
## - Exact 3D barycentric triangle snapping onto spherical terrain chunks (zero floating)
## - Dense jittered grid ecological sampling with 3D cluster noise for natural groves & glades
## - Multi-variant biome trees, ground flora, rocks/cliffs, water lilies, logs, and wind grass
## - Spherical radial-aligned physics colliders for near-player chunks
## - Exact cube-face projection for unique, non-duplicated landmark placement

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const SettlementLayoutClass = preload("res://scripts/world/settlement_layout.gd")

# ------------------------------------------------------------------------------
# 1. Jungle & Rainforest Meshes
# ------------------------------------------------------------------------------
static var mesh_jungle_giant: Mesh
static var mesh_palm: Mesh
static var mesh_palm_bend: Mesh
static var mesh_bush_jungle: Mesh
static var mesh_fern: Mesh
static var mesh_flower_meadow: Mesh
static var mesh_clover: Mesh
static var mesh_mushrooms: Mesh
static var mesh_mossy_rock: Mesh
static var mesh_water_lily: Mesh
static var mesh_fallen_log: Mesh
static var mesh_tree_stump: Mesh

# ------------------------------------------------------------------------------
# 2. Alpine Mountain Meshes
# ------------------------------------------------------------------------------
static var mesh_pine: Mesh
static var mesh_pine_sketchfab: Mesh
static var mesh_pine_detailed: Mesh
static var mesh_pine_round: Mesh
static var mesh_snowy_pine: Mesh
static var mesh_birch: Mesh
static var mesh_mountain_rock: Mesh
static var mesh_scree_boulder: Mesh
static var mesh_cairn: Mesh

# ------------------------------------------------------------------------------
# 3. Glacier & Arctic Meshes
# ------------------------------------------------------------------------------
static var mesh_ice_spire: Mesh
static var mesh_ice_boulder: Mesh
static var mesh_glacier_crystal: Mesh
static var mesh_frost_grass: Mesh
static var mesh_snowdrops: Mesh
static var mesh_coastal_cliff: Mesh

# ------------------------------------------------------------------------------
# 4. Desert Canyon & Foothills Meshes
# ------------------------------------------------------------------------------
static var mesh_savanna_plateau: Mesh
static var mesh_autumn_oak: Mesh
static var mesh_desert_cactus: Mesh
static var mesh_cactus_cluster: Mesh
static var mesh_desert_succulent: Mesh
static var mesh_savanna_thornbush: Mesh
static var mesh_canyon_rock: Mesh
static var mesh_desert_boulder: Mesh
static var mesh_desert_spire: Mesh
static var mesh_camp_tent: Mesh
static var mesh_camp_fence: Mesh
static var mesh_campfire: Mesh

# ------------------------------------------------------------------------------
# 5. Ancient Ruin Accents & Procedural Wind Grass
# ------------------------------------------------------------------------------
static var mesh_ruin_obelisk: Mesh
static var mesh_ruin_column: Mesh
static var mesh_ruin_stone_arch: Mesh
static var mesh_grass_clump: Mesh
static var mat_grass_wind: ShaderMaterial
static var landmark_scenes: Dictionary = {}
static var _landmark_shape_cache: Dictionary = {}

static var meshes_loaded: bool = false
static var enable_legacy_grass_tufts: bool = false

static func get_grass_material() -> ShaderMaterial:
	_setup_grass_tuft_mesh()
	return mat_grass_wind

static func release_cached_resources() -> void:
	mesh_jungle_giant = null
	mesh_palm = null
	mesh_palm_bend = null
	mesh_bush_jungle = null
	mesh_fern = null
	mesh_flower_meadow = null
	mesh_clover = null
	mesh_mushrooms = null
	mesh_mossy_rock = null
	mesh_water_lily = null
	mesh_fallen_log = null
	mesh_tree_stump = null
	mesh_pine = null
	mesh_pine_sketchfab = null
	mesh_pine_detailed = null
	mesh_pine_round = null
	mesh_snowy_pine = null
	mesh_birch = null
	mesh_mountain_rock = null
	mesh_scree_boulder = null
	mesh_cairn = null
	mesh_ice_spire = null
	mesh_ice_boulder = null
	mesh_glacier_crystal = null
	mesh_frost_grass = null
	mesh_snowdrops = null
	mesh_coastal_cliff = null
	mesh_savanna_plateau = null
	mesh_autumn_oak = null
	mesh_desert_cactus = null
	mesh_cactus_cluster = null
	mesh_desert_succulent = null
	mesh_savanna_thornbush = null
	mesh_canyon_rock = null
	mesh_desert_boulder = null
	mesh_desert_spire = null
	mesh_camp_tent = null
	mesh_camp_fence = null
	mesh_campfire = null
	mesh_ruin_obelisk = null
	mesh_ruin_column = null
	mesh_ruin_stone_arch = null
	mesh_grass_clump = null
	mat_grass_wind = null
	landmark_scenes.clear()
	_landmark_shape_cache.clear()
	meshes_loaded = false
	noise_cluster = null

static func preload_assets() -> void:
	_load_meshes()

# ==============================================================================
# MESH LOADING & INITIALIZATION
# ==============================================================================

static func _load_meshes() -> void:
	if meshes_loaded:
		return

	# Jungle & Rainforest
	mesh_jungle_giant = _extract_mesh("res://assets/models/tree_jungle_giant.glb")
	mesh_palm = _extract_mesh("res://assets/models/tree_palm.glb")
	mesh_palm_bend = _extract_mesh("res://assets/models/tree_palm_bend.glb")
	mesh_bush_jungle = _extract_mesh("res://assets/models/bush_jungle.glb")
	mesh_fern = _extract_mesh("res://assets/models/fern_bush.glb")
	mesh_flower_meadow = _extract_mesh("res://assets/models/flower_meadow_cluster.glb")
	mesh_clover = _extract_mesh("res://assets/models/flora_meadow_clover.glb")
	mesh_mushrooms = _extract_mesh("res://assets/models/flora_forest_mushrooms.glb")
	mesh_mossy_rock = _extract_mesh("res://assets/models/rock_mossy.glb")
	mesh_water_lily = _extract_mesh("res://assets/models/water_lily.glb")
	mesh_fallen_log = _extract_mesh("res://assets/models/fallen_log.glb")
	mesh_tree_stump = _extract_mesh("res://assets/models/tree_stump.glb")

	# Alpine Mountain
	mesh_pine = _extract_mesh("res://assets/models/tree_pine_tall.glb")
	mesh_pine_sketchfab = _extract_mesh("res://assets/models/tree_pine_sketchfab.glb")
	mesh_pine_detailed = _extract_mesh("res://assets/models/tree_pine_detailed.glb")
	mesh_pine_round = _extract_mesh("res://assets/models/tree_pine_round.glb")
	mesh_snowy_pine = _extract_mesh("res://assets/models/tree_pine_snowy.glb")
	mesh_birch = _extract_mesh("res://assets/models/tree_deciduous_birch.glb")
	mesh_mountain_rock = _extract_mesh("res://assets/models/rock_mountain_cliff.glb")
	mesh_scree_boulder = _extract_mesh("res://assets/models/rock_scree_boulder.glb")
	mesh_cairn = _extract_mesh("res://assets/models/cairn_stone.glb")

	# Glacier & Arctic
	mesh_ice_spire = _extract_mesh("res://assets/models/ice_spire.glb")
	mesh_ice_boulder = _extract_mesh("res://assets/models/ice_boulder.glb")
	mesh_glacier_crystal = _extract_mesh("res://assets/models/glacier_crystal.glb")
	mesh_frost_grass = _extract_mesh("res://assets/models/flora_tundra_frostgrass.glb")
	mesh_snowdrops = _extract_mesh("res://assets/models/flora_tundra_snowdrops.glb")
	mesh_coastal_cliff = _extract_mesh("res://assets/models/rock_coastal_cliff.glb")

	# Desert Canyon & Foothills
	mesh_savanna_plateau = _extract_mesh("res://assets/models/tree_savanna_plateau.glb")
	mesh_autumn_oak = _extract_mesh("res://assets/models/tree_autumn_oak.glb")
	mesh_desert_cactus = _extract_mesh("res://assets/models/flora_desert_cactus.glb")
	mesh_cactus_cluster = _extract_mesh("res://assets/models/flora_cactus_cluster.glb")
	mesh_desert_succulent = _extract_mesh("res://assets/models/flora_desert_succulent.glb")
	mesh_savanna_thornbush = _extract_mesh("res://assets/models/flora_savanna_thornbush.glb")
	mesh_canyon_rock = _extract_mesh("res://assets/models/rock_canyon_sandstone.glb")
	mesh_desert_boulder = _extract_mesh("res://assets/models/rock_desert_boulder.glb")
	mesh_desert_spire = _extract_mesh("res://assets/models/rock_desert_spire.glb")
	mesh_camp_tent = _extract_mesh("res://assets/models/building_camp_tent.glb")
	mesh_camp_fence = _extract_mesh("res://assets/models/camp_fence.glb")
	mesh_campfire = _extract_mesh("res://assets/models/campfire_stones.glb")

	# Ruin Props
	mesh_ruin_obelisk = _extract_mesh("res://assets/models/ruin_obelisk.glb")
	mesh_ruin_column = _extract_mesh("res://assets/models/ruin_column.glb")
	mesh_ruin_stone_arch = _extract_mesh("res://assets/models/ruin_stone_arch.glb")

	# Pre-load all 16 canonical landmark scenes to eliminate runtime synchronous stalls
	var landmark_paths: Array[String] = [
		"res://assets/models/landmark_firewatch.glb",
		"res://assets/models/landmark_radar.glb",
		"res://assets/models/landmark_pyramid.glb",
		"res://assets/models/forest_riverbank_grove.glb",
		"res://assets/models/landmark_crashed_plane.glb",
		"res://assets/models/landmark_bridge.glb",
		"res://assets/models/landmark_arch.glb",
		"res://assets/models/building_cabin.glb",
		"res://assets/models/building_lodge.glb",
		"res://assets/models/building_outpost.glb",
		"res://assets/models/relic_scrubber_tower.glb",
		"res://assets/models/relic_collapsed_monorail.glb",
		"res://assets/models/relic_flooded_seed_vault.glb",
		"res://assets/models/relic_solar_collector_array.glb",
		"res://assets/models/relic_exodus_launch_cradle.glb",
		"res://assets/models/relic_highway_overpass.glb"
	]
	for lp in landmark_paths:
		if not landmark_scenes.has(lp) and ResourceLoader.exists(lp):
			var scn: PackedScene = load(lp)
			if scn:
				landmark_scenes[lp] = scn

	_setup_grass_tuft_mesh()
	meshes_loaded = true

static func _sanitize_scene_materials(node: Node) -> void:
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D and cur.mesh:
			var m: Mesh = cur.mesh
			for si in range(m.get_surface_count()):
				var mat: Material = m.surface_get_material(si)
				if mat is BaseMaterial3D:
					var bm := mat as BaseMaterial3D
					var arr: Array = m.surface_get_arrays(si)
					var cols = arr[Mesh.ARRAY_COLOR]
					if cols != null and cols.size() > 0 and not ("Bark" in bm.resource_name):
						bm.vertex_color_use_as_albedo = true
		for ch in cur.get_children():
			stack.append(ch)

static func _extract_mesh(path: String) -> Mesh:
	if not ResourceLoader.exists(path):
		return null
	var scene: PackedScene = load(path)
	if not scene:
		return null
	var inst: Node = scene.instantiate()
	_sanitize_scene_materials(inst)
	var mesh: Mesh = _find_first_mesh(inst)
	inst.queue_free()
	return mesh

static func _find_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and node.mesh:
		return node.mesh
	for child in node.get_children():
		var m = _find_first_mesh(child)
		if m:
			return m
	return null

static func _setup_grass_tuft_mesh() -> void:
	if mesh_grass_clump:
		return

	if not mat_grass_wind:
		mat_grass_wind = ShaderMaterial.new()
		mat_grass_wind.shader = load("res://assets/shaders/grass_wind.gdshader")

	var loaded: Mesh = _extract_mesh("res://assets/models/flora_grass_tuft.glb")
	if not loaded:
		push_error("Failed to load Sketchfab grass tuft mesh: res://assets/models/flora_grass_tuft.glb")
		return

	var tex: Texture2D = null
	if loaded.get_surface_count() > 0:
		var src_mat: Material = loaded.surface_get_material(0)
		if src_mat is BaseMaterial3D:
			tex = (src_mat as BaseMaterial3D).albedo_texture
	if tex:
		mat_grass_wind.set_shader_parameter("albedo_tex", tex)

	var dup_mesh: Mesh = loaded.duplicate(true)
	if dup_mesh.get_surface_count() > 0:
		dup_mesh.surface_set_material(0, mat_grass_wind)
	mesh_grass_clump = dup_mesh

# ==============================================================================
# NODE LIFECYCLE & CONTAINERS
# ==============================================================================

var multimesh_instances: Array[MultiMeshInstance3D] = []
var multimeshes_by_key: Dictionary = {}
var grass_mmi: MultiMeshInstance3D = null
var landmark_instances: Array[Node3D] = []
var collision_body: StaticBody3D
var arch_collision_body: StaticBody3D
var _slot_meta: Dictionary = {} # int (slot_idx) -> {pos, gx, gy, kind, refs, grass_idx}
var _slot_colliders: Dictionary = {} # int (slot_idx) -> Array[CollisionShape3D]
var _shape_id_to_slot: Dictionary = {} # int (shape_owner_id) -> int (slot_idx)

func _ready() -> void:
	_load_meshes()

func clear() -> void:
	clear_scatter_only()
	for inst in landmark_instances:
		if is_instance_valid(inst):
			inst.queue_free()
	landmark_instances.clear()

func clear_scatter_only() -> void:
	for mm in multimesh_instances:
		if is_instance_valid(mm):
			mm.queue_free()
	multimesh_instances.clear()
	multimeshes_by_key.clear()
	grass_mmi = null
	_slot_meta.clear()
	_slot_colliders.clear()
	_shape_id_to_slot.clear()

	if is_instance_valid(collision_body):
		collision_body.queue_free()
		collision_body = null
	if is_instance_valid(arch_collision_body):
		arch_collision_body.queue_free()
		arch_collision_body = null

static var noise_cluster: FastNoiseLite = null

static func _get_cluster_noise() -> FastNoiseLite:
	if not noise_cluster:
		noise_cluster = FastNoiseLite.new()
		noise_cluster.seed = 1337
		noise_cluster.frequency = 0.016
		noise_cluster.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	return noise_cluster

## Exact 3D Spherical Triangle Barycentric Snapping:
## Interpolates the true rendered triangle plane inside chunk_verts at normalized (u_ratio, v_ratio) in [0, 1].
static func _sample_spherical_chunk(
	u_ratio: float,
	v_ratio: float,
	c_verts: PackedVector3Array,
	c_norms: PackedVector3Array,
	subs: int
) -> Dictionary:
	var vert_count_per_side: int = subs + 1
	var gx: float = clampf(u_ratio * float(subs), 0.0, float(subs) - 0.001)
	var gz: float = clampf(v_ratio * float(subs), 0.0, float(subs) - 0.001)
	var x0: int = int(floorf(gx))
	var z0: int = int(floorf(gz))
	var fu: float = gx - float(x0)
	var fv: float = gz - float(z0)

	var i0: int = z0 * vert_count_per_side + x0
	var i1: int = i0 + 1
	var i2: int = (z0 + 1) * vert_count_per_side + x0
	var i3: int = i2 + 1

	var p0: Vector3 = c_verts[i0]
	var p1: Vector3 = c_verts[i1]
	var p2: Vector3 = c_verts[i2]
	var p3: Vector3 = c_verts[i3]

	var pos: Vector3
	var norm: Vector3
	# TerrainChunk uses diagonal i1 -> i2 across quads: (i0, i2, i1) and (i1, i2, i3)
	if (fu + fv) <= 1.0:
		pos = p0 + fu * (p1 - p0) + fv * (p2 - p0)
		norm = (c_norms[i0] + fu * (c_norms[i1] - c_norms[i0]) + fv * (c_norms[i2] - c_norms[i0])).normalized()
	else:
		var a: float = 1.0 - fu
		var b: float = 1.0 - fv
		pos = p3 + a * (p2 - p3) + b * (p1 - p3)
		norm = (c_norms[i3] + a * (c_norms[i2] - c_norms[i3]) + b * (c_norms[i1] - c_norms[i3])).normalized()

	if norm.dot(pos) < 0.0:
		norm = - norm
	return {"pos": pos, "normal": norm}

## Builds a strictly right-handed orthonormal 3D basis with Y along target_up
## and rotated by rot_angle around target_up. Determinant is guaranteed +1.0.
static func _align_basis_to(target_up: Vector3, rot_angle: float) -> Basis:
	var fwd_hint: Vector3 = Vector3.FORWARD if absf(target_up.z) < 0.85 else Vector3.RIGHT
	var tangent_fwd: Vector3 = (fwd_hint - target_up * fwd_hint.dot(target_up)).normalized()
	tangent_fwd = tangent_fwd.rotated(target_up, rot_angle).normalized()
	return Basis.looking_at(tangent_fwd, target_up)

static func _make_tree_transform(sphere_dir: Vector3, norm: Vector3, pos: Vector3, rot_y: float, scale_var: float, scale_mult: float, embed_depth: float) -> Transform3D:
	var tree_up: Vector3 = (sphere_dir * 0.90 + norm * 0.10).normalized()
	var b_tree: Basis = _align_basis_to(tree_up, rot_y).scaled(Vector3.ONE * (scale_var * scale_mult))
	var slope_sink: float = clampf(1.0 - clampf(norm.dot(sphere_dir), 0.0, 1.0), 0.0, 0.35) * 0.85
	return Transform3D(b_tree, pos - sphere_dir * ((embed_depth + slope_sink) * scale_var))

static func _make_flora_transform(sphere_dir: Vector3, norm: Vector3, pos: Vector3, rot_y: float, scale_var: float, scale_mult: float, embed_depth: float) -> Transform3D:
	var flora_up: Vector3 = (norm * 0.78 + sphere_dir * 0.22).normalized()
	var b_flora: Basis = _align_basis_to(flora_up, rot_y).scaled(Vector3.ONE * (scale_var * scale_mult))
	var slope_sink: float = clampf(1.0 - clampf(norm.dot(sphere_dir), 0.0, 1.0), 0.0, 0.35) * 0.55
	return Transform3D(b_flora, pos - sphere_dir * ((embed_depth + slope_sink) * scale_var))

static func _make_rock_transform(sphere_dir: Vector3, norm: Vector3, pos: Vector3, rot_y: float, scale_var: float, scale_mult: float, embed_depth: float) -> Transform3D:
	var rock_up: Vector3 = (norm * 0.65 + sphere_dir * 0.35).normalized()
	var b_rock: Basis = _align_basis_to(rock_up, rot_y).scaled(Vector3.ONE * (scale_var * scale_mult))
	var slope_sink: float = clampf(1.0 - clampf(norm.dot(sphere_dir), 0.0, 1.0), 0.0, 0.35) * 1.15
	return Transform3D(b_rock, pos - sphere_dir * ((embed_depth + slope_sink) * scale_var))

static func _hash3(x: float, y: float, z: float) -> float:
	var n: float = sin(x * 12.9898 + y * 78.233 + z * 45.164) * 43758.5453
	return fmod(absf(n), 1.0)

# ==============================================================================
# CUBE-SPHERE EXACT LANDMARK OWNERSHIP
# ==============================================================================

static func _project_dir_to_cube_face(dir: Vector3) -> Dictionary:
	var d: Vector3 = dir.normalized()
	var ax: float = absf(d.x)
	var ay: float = absf(d.y)
	var az: float = absf(d.z)
	if az >= ax and az >= ay:
		if d.z >= 0.0:
			return {"face": 0, "u": d.x / d.z, "v": d.y / d.z}
		return {"face": 1, "u": d.x / d.z, "v": - d.y / d.z}
	elif ax >= ay and ax >= az:
		if d.x >= 0.0:
			return {"face": 2, "u": - d.z / d.x, "v": d.y / d.x}
		return {"face": 3, "u": - d.z / d.x, "v": - d.y / d.x}
	else:
		if d.y >= 0.0:
			return {"face": 4, "u": d.x / d.y, "v": - d.z / d.y}
		return {"face": 5, "u": - d.x / d.y, "v": - d.z / d.y}

static func _get_landmark_asset_spec(l_name: String) -> Dictionary:
	var l_low: String = l_name.to_lower()
	if "firewatch" in l_low:
		return {"path": "res://assets/models/landmark_firewatch.glb", "col_rad": 3.2, "col_h": 19.0}
	elif "radar" in l_low:
		return {"path": "res://assets/models/landmark_radar.glb", "col_rad": 4.5, "col_h": 14.5}
	elif "pyramid" in l_low:
		return {"path": "res://assets/models/landmark_pyramid.glb", "col_rad": 8.5, "col_h": 13.0}
	elif "plane" in l_low:
		return {"path": "res://assets/models/landmark_crashed_plane.glb", "col_rad": 4.0, "col_h": 4.0}
	elif "bridge" in l_low:
		return {"path": "res://assets/models/landmark_bridge.glb", "col_rad": 4.0, "col_h": 6.0}
	elif "arch" in l_low:
		return {"path": "res://assets/models/landmark_arch.glb", "col_rad": 2.8, "col_h": 14.0}
	elif "grove" in l_low or "riverbank" in l_low:
		return {"path": "res://assets/models/forest_riverbank_grove.glb", "col_rad": 5.5, "col_h": 8.0}
	elif "cabin" in l_low:
		return {"path": "res://assets/models/building_cabin.glb", "col_rad": 3.6, "col_h": 6.5}
	elif "lodge" in l_low:
		return {"path": "res://assets/models/building_lodge.glb", "col_rad": 5.0, "col_h": 9.0}
	elif "outpost" in l_low:
		return {"path": "res://assets/models/building_outpost.glb", "col_rad": 3.5, "col_h": 5.2}
	elif "scrubber" in l_low:
		return {"path": "res://assets/models/relic_scrubber_tower.glb", "col_rad": 6.0, "col_h": 28.0}
	elif "monorail" in l_low:
		return {"path": "res://assets/models/relic_collapsed_monorail.glb", "col_rad": 7.0, "col_h": 16.0}
	elif "seed vault" in l_low or "vault" in l_low:
		return {"path": "res://assets/models/relic_flooded_seed_vault.glb", "col_rad": 7.5, "col_h": 9.0}
	elif "solar" in l_low or "collector" in l_low:
		return {"path": "res://assets/models/relic_solar_collector_array.glb", "col_rad": 6.5, "col_h": 11.5}
	elif "exodus" in l_low or "cradle" in l_low:
		return {"path": "res://assets/models/relic_exodus_launch_cradle.glb", "col_rad": 8.0, "col_h": 35.0}
	elif "overpass" in l_low:
		return {"path": "res://assets/models/relic_highway_overpass.glb", "col_rad": 7.5, "col_h": 15.0}
	return {}

static func get_chunk_landmarks_spherical(f_idx: int, cx: int, cy: int, c_per_face: int, biome_mgr: BiomeManagerClass) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var u_step: float = 2.0 / float(c_per_face)
	var u_min: float = -1.0 + float(cx) * u_step
	var u_max: float = u_min + u_step
	var v_min: float = -1.0 + float(cy) * u_step
	var v_max: float = v_min + u_step

	for poi in BiomeManagerClass.PLANET_LANDMARKS:
		var p_dir: Vector3 = (poi["dir"] as Vector3).normalized()
		var proj: Dictionary = _project_dir_to_cube_face(p_dir)
		if proj["face"] != f_idx:
			continue
		var u_l: float = proj["u"]
		var v_l: float = proj["v"]
		var in_u: bool = (u_l >= u_min and (u_l < u_max or (cx == c_per_face - 1 and u_l <= u_max + 0.0001)))
		var in_v: bool = (v_l >= v_min and (v_l < v_max or (cy == c_per_face - 1 and v_l <= v_max + 0.0001)))
		if not (in_u and in_v):
			continue

		var spec: Dictionary = _get_landmark_asset_spec(poi["name"])
		if spec.is_empty():
			continue
		var l_pos: Vector3 = biome_mgr.get_planet_surface_pos(p_dir)
		out.append({
			"name": poi["name"],
			"path": spec["path"],
			"pos": l_pos,
			"dir": p_dir,
			"col_rad": spec["col_rad"],
			"col_h": spec["col_h"]
		})
	return out

# ==============================================================================
# MAIN DENSE ECOLOGICAL POPULATION PIPELINE
# ==============================================================================

static func build_vegetation_data_spherical(
	f_idx: int,
	cx: int,
	cy: int,
	c_per_face: int,
	biome_mgr: BiomeManagerClass,
	chunk_verts: PackedVector3Array,
	chunk_normals: PackedVector3Array,
	subs: int,
	skip_landmarks: bool = false,
	destroyed_veg_bits: PackedByteArray = PackedByteArray()
) -> Dictionary:
	var tree_colliders: Array = []
	var rock_colliders: Array = []

	var jungle_trees: Array[Transform3D] = []
	var palms: Array[Transform3D] = []
	var palms_bend: Array[Transform3D] = []
	var bushes_jungle: Array[Transform3D] = []
	var ferns: Array[Transform3D] = []
	var flower_meadows: Array[Transform3D] = []
	var clovers: Array[Transform3D] = []
	var mushrooms: Array[Transform3D] = []
	var moss_rocks: Array[Transform3D] = []
	var water_lilies: Array[Transform3D] = []
	var fallen_logs: Array[Transform3D] = []
	var tree_stumps: Array[Transform3D] = []

	var pines: Array[Transform3D] = []
	var pines_sketchfab: Array[Transform3D] = []
	var pines_detailed: Array[Transform3D] = []
	var pines_round: Array[Transform3D] = []
	var snowy_pines: Array[Transform3D] = []
	var birches: Array[Transform3D] = []
	var mtn_rocks: Array[Transform3D] = []
	var scree_boulders: Array[Transform3D] = []
	var cairns: Array[Transform3D] = []

	var ice_spires: Array[Transform3D] = []
	var ice_boulders: Array[Transform3D] = []
	var crystals: Array[Transform3D] = []
	var frost_grasses: Array[Transform3D] = []
	var snowdrops: Array[Transform3D] = []
	var coastal_cliffs: Array[Transform3D] = []

	var savanna_plateaus: Array[Transform3D] = []
	var autumn_oaks: Array[Transform3D] = []
	var desert_cacti: Array[Transform3D] = []
	var cactus_clusters: Array[Transform3D] = []
	var succulents: Array[Transform3D] = []
	var thornbushes: Array[Transform3D] = []
	var canyon_rocks: Array[Transform3D] = []
	var desert_boulders: Array[Transform3D] = []
	var desert_spires: Array[Transform3D] = []
	var camp_tents: Array[Transform3D] = []
	var camp_fences: Array[Transform3D] = []
	var campfires: Array[Transform3D] = []

	var ruin_obelisks: Array[Transform3D] = []
	var ruin_columns: Array[Transform3D] = []
	var ruin_stone_arches: Array[Transform3D] = []

	var grass_transforms: Array[Transform3D] = []
	var grass_colors: Array[Color] = []

	var mm_dict: Dictionary = {
		"jungle_giant": jungle_trees,
		"palm": palms,
		"palm_bend": palms_bend,
		"bush_jungle": bushes_jungle,
		"pine": pines,
		"pine_sketchfab": pines_sketchfab,
		"pine_detailed": pines_detailed,
		"pine_round": pines_round,
		"snowy_pine": snowy_pines,
		"birch": birches,
		"savanna_plateau": savanna_plateaus,
		"autumn_oak": autumn_oaks,
		"ice_spire": ice_spires,
		"mossy_rock": moss_rocks,
		"mountain_rock": mtn_rocks,
		"scree_boulder": scree_boulders,
		"cairn": cairns,
		"ice_boulder": ice_boulders,
		"coastal_cliff": coastal_cliffs,
		"desert_cactus": desert_cacti,
		"cactus_cluster": cactus_clusters,
		"canyon_rock": canyon_rocks,
		"desert_boulder": desert_boulders,
		"desert_spire": desert_spires,
		"camp_tent": camp_tents,
		"camp_fence": camp_fences,
		"campfire": campfires,
		"fern": ferns,
		"flower_meadow": flower_meadows,
		"clover": clovers,
		"mushrooms": mushrooms,
		"fallen_log": fallen_logs,
		"tree_stump": tree_stumps,
		"water_lily": water_lilies,
		"glacier_crystal": crystals,
		"frost_grass": frost_grasses,
		"snowdrops": snowdrops,
		"desert_succulent": succulents,
		"savanna_thornbush": thornbushes,
		"ruin_obelisk": ruin_obelisks,
		"ruin_column": ruin_columns,
		"ruin_stone_arch": ruin_stone_arches
	}
	var mm_keys: Array = mm_dict.keys()
	var prev_mm_counts: PackedInt32Array = PackedInt32Array()
	prev_mm_counts.resize(mm_keys.size())
	prev_mm_counts.fill(0)
	var slot_meta: Dictionary = {}
	var has_veg_bitset: bool = (destroyed_veg_bits.size() == 85)

	var landmarks: Array[Dictionary] = []
	if not skip_landmarks:
		landmarks = get_chunk_landmarks_spherical(f_idx, cx, cy, c_per_face, biome_mgr)

	var c_noise: FastNoiseLite = _get_cluster_noise()
	var grid_res: int = 26 # ~11.3m ecological slot spacing on 295m chunk (676 slots)
	var v_side: int = subs + 1
	var half_i: int = subs / 2
	var chunk_center_dir: Vector3 = chunk_verts[half_i * v_side + half_i].normalized()
	var c_ang_r: float = 0.0
	for corner_v in [chunk_verts[0], chunk_verts[subs], chunk_verts[subs * v_side], chunk_verts[v_side * v_side - 1]]:
		c_ang_r = maxf(c_ang_r, chunk_center_dir.angle_to(corner_v.normalized()))
	c_ang_r += 0.015

	var chunk_lmarks: Array[Dictionary] = []
	for poi in BiomeManagerClass.PLANET_LANDMARKS:
		var p_dir: Vector3 = (poi["dir"] as Vector3).normalized()
		var clear_ang: float = float(poi["radius_rad"]) + float(poi.get("blend_rad", 0.012)) * 0.90
		var is_pyr: bool = ("Pyramid" in poi["name"])
		var max_r: float = clear_ang + (0.008 if is_pyr else 0.0)
		if chunk_center_dir.angle_to(p_dir) <= c_ang_r + max_r:
			chunk_lmarks.append({"dir": p_dir, "clear_ang": clear_ang, "is_pyramid": is_pyr})

	var chunk_settlements: Array[Dictionary] = []
	for sc in biome_mgr.settlement_clusters:
		var sc_dir: Vector3 = sc["dir"]
		var clear_ang_s: float = float(sc["clear_radius_m"]) / BiomeManagerClass.PLANET_RADIUS
		if chunk_center_dir.angle_to(sc_dir) <= c_ang_r + clear_ang_s + 0.005:
			chunk_settlements.append(sc)

	var chunk_camps: Array[Dictionary] = []
	if "looter_camps" in biome_mgr:
		for cp in biome_mgr.looter_camps:
			var cp_dir: Vector3 = cp["dir"]
			var clear_ang_c: float = float(cp.get("clear_radius_m", 24.0)) / BiomeManagerClass.PLANET_RADIUS
			if chunk_center_dir.angle_to(cp_dir) <= c_ang_r + clear_ang_c + 0.005:
				chunk_camps.append(cp)

	var rn = biome_mgr.get("road_network") if ("road_network" in biome_mgr) else null
	var chunk_road_segs: Array[Dictionary] = []
	var has_chunk_road_list: bool = false
	if rn != null and rn.has_method("get_segments_for_chunk"):
		chunk_road_segs = rn.get_segments_for_chunk(f_idx, cx, cy, c_per_face)
		has_chunk_road_list = true

	var has_fast_sample: bool = biome_mgr.has_method("sample_base_vertex_3d")
	var dm = biome_mgr.get("destruction_manager")
	var chunk_has_deform: bool = dm != null and (not dm.has_method("has_chunk_deform") or dm.has_chunk_deform(f_idx, cx, cy))

	for gy in range(grid_res):
		for gx in range(grid_res):
			var slot_idx: int = gy * grid_res + gx
			if has_veg_bitset:
				var byte_i: int = slot_idx >> 3
				var bit_m: int = 1 << (slot_idx & 7)
				if (destroyed_veg_bits[byte_i] & bit_m) != 0:
					continue

			var prev_grass_n: int = grass_transforms.size()
			var prev_tcol_n: int = tree_colliders.size()
			var prev_rcol_n: int = rock_colliders.size()

			var seed_u: float = (float(gx) + 0.5) / float(grid_res)
			var seed_v: float = (float(gy) + 0.5) / float(grid_res)
			var cell_hash: float = _hash3(float(f_idx * 100 + cx * 31 + gx), float(cy * 37 + gy), 7.13)
			var j_u: float = clampf(seed_u + (cell_hash - 0.5) * (0.75 / float(grid_res)), 0.01, 0.99)
			var j_v: float = clampf(seed_v + (fmod(cell_hash * 17.3, 1.0) - 0.5) * (0.75 / float(grid_res)), 0.01, 0.99)

			var sample: Dictionary = _sample_spherical_chunk(j_u, j_v, chunk_verts, chunk_normals, subs)
			var norm: Vector3 = sample["normal"]
			var sample_pos: Vector3 = sample["pos"]
			var sphere_dir: Vector3 = sample_pos.normalized()
			var approx_elev: float = sample_pos.length() - BiomeManagerClass.PLANET_RADIUS
			if approx_elev < BiomeManagerClass.WATER_LEVEL - 2.2:
				continue
			var elev: float
			var cached_sv: Dictionary = {}
			if has_fast_sample:
				cached_sv = biome_mgr.sample_base_vertex_3d(sphere_dir)
				var base_h: float = float(cached_sv["base_height"])
				elev = dm.apply_height_deformation(sphere_dir, base_h) if chunk_has_deform else base_h
			else:
				elev = biome_mgr.get_height_3d(sphere_dir)
			var pos: Vector3 = sphere_dir * (BiomeManagerClass.PLANET_RADIUS + elev)

			var rot_y: float = fmod(cell_hash * 29.7, 1.0) * TAU
			var scale_var: float = 0.80 + fmod(cell_hash * 43.1, 0.48)

			# Water lilies in calm shallow tropical water / river lagoons
			if elev >= BiomeManagerClass.WATER_LEVEL - 0.35 and elev <= BiomeManagerClass.WATER_LEVEL + 0.15:
				var w_water: Dictionary = cached_sv["weights"] if not cached_sv.is_empty() else biome_mgr.get_biome_weights_3d(sphere_dir, elev)
				if w_water["jungle"] > 0.38 and fmod(cell_hash * 59.0, 1.0) > 0.62:
					var wl_pos: Vector3 = sphere_dir * (BiomeManagerClass.PLANET_RADIUS + BiomeManagerClass.WATER_LEVEL + 0.04)
					var b_wl: Basis = _align_basis_to(sphere_dir, rot_y).scaled(Vector3.ONE * scale_var * 1.15)
					water_lilies.append(Transform3D(b_wl, wl_pos))
					_record_slot_growth(slot_meta, slot_idx, gx, gy, wl_pos, mm_keys, mm_dict, prev_mm_counts, grass_transforms, prev_grass_n, tree_colliders, prev_tcol_n, rock_colliders, prev_rcol_n)
				continue

			# Skip underwater floor
			if elev < BiomeManagerClass.WATER_LEVEL + 0.18:
				continue

			var slope: float = norm.dot(sphere_dir)
			if slope <= 0.60:
				continue

			# Keep landmark turnaround plazas clear; place ruin pillars near Step Pyramid perimeter
			var near_lmark_clear: bool = false
			var near_pyramid_rim: bool = false
			for poi_c in chunk_lmarks:
				var p_dir: Vector3 = poi_c["dir"]
				var ang: float = sphere_dir.angle_to(p_dir)
				var clear_ang: float = float(poi_c["clear_ang"])
				if ang < clear_ang:
					near_lmark_clear = true
					break
				if bool(poi_c["is_pyramid"]) and ang < clear_ang + 0.008 and ang >= clear_ang:
					near_pyramid_rim = true
			if near_lmark_clear:
				continue

			# Clear roads, sidewalks, plazas & building lots; populate curated biome Parks!
			var in_settlement_blocked: bool = false
			var in_settlement_park: bool = false
			var settlement_park_sd: float = 0.0
			var settlement_biome: int = -1
			var in_settlement_outskirt: bool = false
			for sc in chunk_settlements:
				var sc_dir: Vector3 = sc["dir"]
				if sphere_dir.dot(sc_dir) >= float(sc["min_dot"]):
					var clear_ang_s: float = float(sc["clear_radius_m"]) / BiomeManagerClass.PLANET_RADIUS
					if sphere_dir.angle_to(sc_dir) < clear_ang_s:
						var local_xz: Vector2 = SettlementLayoutClass.dir_to_local_xz(sc, sphere_dir, BiomeManagerClass.PLANET_RADIUS)
						if SettlementLayoutClass.query_lot_overlap(sc, local_xz, 1.55):
							in_settlement_blocked = true
							break
						var zinfo: Dictionary = SettlementLayoutClass.query_local_zone(sc, local_xz)
						var zname: String = str(zinfo["zone"])
						if zname in ["road", "sidewalk", "plaza", "park_path"] or float(zinfo["sidewalk_sd"]) < 0.45 or float(zinfo["plaza_sd"]) < 0.45 or float(zinfo["park_path_sd"]) < 0.35:
							in_settlement_blocked = true
							break
						elif zname == "park":
							if float(zinfo["park_path_sd"]) < 0.85:
								in_settlement_blocked = true
								break
							in_settlement_park = true
							settlement_park_sd = float(zinfo["park_sd"])
							settlement_biome = int(sc["biome"])
							break
						else:
							in_settlement_outskirt = true
			if in_settlement_blocked:
				continue
			var in_looter_camp: bool = false
			for cp in chunk_camps:
				var cp_dir: Vector3 = cp["dir"]
				if sphere_dir.dot(cp_dir) >= float(cp.get("min_dot", 0.99)):
					if sphere_dir.angle_to(cp_dir) * BiomeManagerClass.PLANET_RADIUS < float(cp.get("clear_radius_m", 24.0)) - 2.5:
						in_looter_camp = true
						break
			if in_looter_camp:
				continue
			if not in_settlement_park:
				if has_chunk_road_list:
					if not chunk_road_segs.is_empty():
						var pt_s: Vector3 = sphere_dir * BiomeManagerClass.PLANET_RADIUS
						var on_r: bool = false
						for rseg in chunk_road_segs:
							var rp0: Vector3 = (rseg["p0_dir"] as Vector3) * BiomeManagerClass.PLANET_RADIUS
							var rp1: Vector3 = (rseg["p1_dir"] as Vector3) * BiomeManagerClass.PLANET_RADIUS
							var rsv: Vector3 = rp1 - rp0
							var rlen_sq: float = maxf(rsv.length_squared(), 1e-4)
							var rt: float = clampf((pt_s - rp0).dot(rsv) / rlen_sq, 0.0, 1.0)
							var r_dm: float = pt_s.distance_to(rp0 + rsv * rt)
							if (r_dm - float(rseg["half_width"])) <= 2.2:
								on_r = true
								break
						if on_r:
							continue
				elif rn != null and rn.has_method("query_road_at_dir"):
					var rinfo: Dictionary = rn.query_road_at_dir(sphere_dir, 2.2)
					if bool(rinfo.get("on_road", false)):
						continue

			if near_pyramid_rim and slope > 0.88 and fmod(cell_hash * 71.0, 1.0) > 0.72:
				var r_roll: float = fmod(cell_hash * 19.0, 1.0)
				if r_roll < 0.28:
					var rim_arch_xf: Transform3D = _make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.25)
					ruin_stone_arches.append(rim_arch_xf)
					rock_colliders.append({"arch": true, "xf": rim_arch_xf, "pos": pos, "dir": sphere_dir, "radius": 1.6 * scale_var, "scale": scale_var})
				elif r_roll < 0.64:
					ruin_obelisks.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.15))
				else:
					ruin_columns.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.15))
				_record_slot_growth(slot_meta, slot_idx, gx, gy, pos, mm_keys, mm_dict, prev_mm_counts, grass_transforms, prev_grass_n, tree_colliders, prev_tcol_n, rock_colliders, prev_rcol_n)
				continue

			var weights: Dictionary = cached_sv["weights"] if not cached_sv.is_empty() else biome_mgr.get_biome_weights_3d(sphere_dir, elev)
			var river_f: float = float(cached_sv["river_factor"]) if not cached_sv.is_empty() else biome_mgr.get_river_factor_3d(sphere_dir)
			var moist: float = float(cached_sv["moisture"]) if not cached_sv.is_empty() else biome_mgr.get_moisture_3d(sphere_dir)
			var clus: float = c_noise.get_noise_3dv(pos) * 0.5 + 0.5 # [0..1] grove/meadow clustering
			var sub_rand: float = fmod(cell_hash * 41.0, 1.0)
			var slot_roll: float = fmod(cell_hash * 13.7, 1.0)

			var is_shoreline: bool = (elev < BiomeManagerClass.WATER_LEVEL + 3.2) or (river_f > 0.25 and elev < BiomeManagerClass.WATER_LEVEL + 5.5)

			# Wind-swaying low-poly grass carpet across fertile land below snowline (and manicured parks)
			if ((weights["glacier"] < 0.48 and elev < 66.0) or (in_settlement_park and settlement_biome != 3 and elev < 92.0)) and slope > 0.78:
				if (in_settlement_park and slot_roll > 0.15) or (slot_roll > 0.22 and (weights["jungle"] > 0.25 or moist > -0.25)):
					var g_scale: float = (0.76 + fmod(cell_hash * 17.0, 0.34)) if in_settlement_park else (0.82 + fmod(cell_hash * 17.0, 0.46))
					var b_grass: Basis = _align_basis_to(norm, rot_y + PI * 0.25).scaled(Vector3.ONE * g_scale)
					grass_transforms.append(Transform3D(b_grass, pos - sphere_dir * 0.04))
					if in_settlement_park:
						var p_col := Color(1.0, 0.0, 0.0, 0.0) if settlement_biome == 0 else (Color(0.25, 0.0, 0.0, 0.55) if settlement_biome == 1 else Color(0.25, 0.75, 0.0, 0.0))
						grass_colors.append(p_col)
					else:
						grass_colors.append(Color(weights["jungle"], weights["mountain"], weights["glacier"], weights["foothills"]))

			# Curated biome Park landscaping inside settlement park zones
			if in_settlement_park:
				var settlement_desert_f: float = 0.0
				if settlement_biome == 1:
					settlement_desert_f = BiomeManagerClass.compute_desert_factor(weights, moist, river_f)
				_spawn_settlement_park_slot(
					settlement_biome, settlement_park_sd, settlement_desert_f, cell_hash, slot_roll, sub_rand,
					sphere_dir, norm, pos, rot_y, scale_var, tree_colliders, rock_colliders,
					jungle_trees, palms, palms_bend, bushes_jungle, ferns, flower_meadows, clovers,
					savanna_plateaus, autumn_oaks, birches, desert_cacti, cactus_clusters, succulents,
					pines_detailed, snowy_pines, ice_boulders, crystals, frost_grasses, snowdrops
				)
				_record_slot_growth(slot_meta, slot_idx, gx, gy, pos, mm_keys, mm_dict, prev_mm_counts, grass_transforms, prev_grass_n, tree_colliders, prev_tcol_n, rock_colliders, prev_rcol_n)
				continue

			# Settlement outskirts (urban yards around buildings & streets): keep clean of wild trees/cliffs/boulders while keeping grass & park flora
			if in_settlement_outskirt:
				continue

			# Dispatch by dominant biome
			if weights["glacier"] >= weights["mountain"] and weights["glacier"] >= weights["jungle"] and weights["glacier"] >= weights["foothills"]:
				_spawn_glacier_slot(cell_hash, slot_roll, sub_rand, slope, elev, is_shoreline,
					sphere_dir, norm, pos, rot_y, scale_var, rock_colliders,
					ice_spires, ice_boulders, crystals, coastal_cliffs, frost_grasses, snowdrops)
			elif weights["mountain"] >= weights["jungle"] and weights["mountain"] >= weights["foothills"]:
				_spawn_alpine_slot(cell_hash, slot_roll, sub_rand, clus, slope, elev, is_shoreline,
					sphere_dir, norm, pos, rot_y, scale_var, tree_colliders, rock_colliders,
					pines, pines_sketchfab, pines_detailed, pines_round, snowy_pines, birches, mtn_rocks, scree_boulders,
					cairns, flower_meadows, ferns, fallen_logs, tree_stumps)
			elif weights["jungle"] >= weights["foothills"]:
				_spawn_jungle_slot(cell_hash, slot_roll, sub_rand, clus, slope, elev, is_shoreline, river_f,
					sphere_dir, norm, pos, rot_y, scale_var, tree_colliders, rock_colliders,
					jungle_trees, palms, palms_bend, bushes_jungle, ferns, flower_meadows, clovers,
					mushrooms, moss_rocks, coastal_cliffs, fallen_logs, tree_stumps)
			else:
				var desert_f: float = BiomeManagerClass.compute_desert_factor(weights, moist, river_f)
				_spawn_foothills_slot(cell_hash, slot_roll, sub_rand, clus, slope, elev, moist, river_f, desert_f, is_shoreline,
					sphere_dir, norm, pos, rot_y, scale_var, biome_mgr, tree_colliders, rock_colliders,
					savanna_plateaus, autumn_oaks, birches, palms_bend, desert_cacti, cactus_clusters, succulents, thornbushes,
					canyon_rocks, desert_boulders, desert_spires, coastal_cliffs, flower_meadows, ruin_stone_arches,
					camp_tents, camp_fences, campfires)

			_record_slot_growth(slot_meta, slot_idx, gx, gy, pos, mm_keys, mm_dict, prev_mm_counts, grass_transforms, prev_grass_n, tree_colliders, prev_tcol_n, rock_colliders, prev_rcol_n)

	return {
		"culled": false,
		"landmarks": landmarks,
		"multimeshes": mm_dict,
		"grass_transforms": grass_transforms,
		"grass_colors": grass_colors,
		"tree_colliders": tree_colliders,
		"rock_colliders": rock_colliders,
		"slot_meta": slot_meta,
		"is_near_player": true
	}

static func _classify_prop_kind(key: String) -> String:
	if "ice" in key or "crystal" in key:
		return "ice"
	if "rock" in key or "boulder" in key or "cliff" in key or "cairn" in key or "spire" in key or "ruin" in key or "campfire" in key:
		return "rock"
	if "tree" in key or "palm" in key or "pine" in key or "birch" in key or "oak" in key or "savanna" in key or "jungle_giant" in key or "log" in key or "stump" in key or "fence" in key:
		return "wood"
	return "flora"

static func _record_slot_growth(
	slot_meta: Dictionary,
	slot_idx: int,
	gx: int,
	gy: int,
	pos: Vector3,
	mm_keys: Array,
	mm_dict: Dictionary,
	prev_mm_counts: PackedInt32Array,
	grass_transforms: Array[Transform3D],
	prev_grass_n: int,
	tree_colliders: Array,
	prev_tcol_n: int,
	rock_colliders: Array,
	prev_rcol_n: int
) -> void:
	var refs: Array = []
	var kind: String = "flora"
	for k_i in range(mm_keys.size()):
		var k: String = mm_keys[k_i]
		var arr: Array = mm_dict[k]
		var cur_n: int = arr.size()
		if cur_n > prev_mm_counts[k_i]:
			for idx in range(prev_mm_counts[k_i], cur_n):
				refs.append([k, idx])
			kind = _classify_prop_kind(k)
			prev_mm_counts[k_i] = cur_n
	var g_idx: int = prev_grass_n if grass_transforms.size() > prev_grass_n else -1
	for i in range(prev_tcol_n, tree_colliders.size()):
		tree_colliders[i]["slot"] = slot_idx
	for i in range(prev_rcol_n, rock_colliders.size()):
		rock_colliders[i]["slot"] = slot_idx
	if not refs.is_empty() or g_idx >= 0:
		slot_meta[slot_idx] = {
			"pos": pos,
			"gx": gx,
			"gy": gy,
			"kind": kind,
			"refs": refs,
			"grass_idx": g_idx,
		}

# ==============================================================================
# BIOME SLOT PLACEMENT LOGIC
# ==============================================================================

static func _spawn_settlement_park_slot(
	s_biome: int, park_sd: float, desert_f: float, cell_hash: float, slot_roll: float, sub_rand: float,
	sphere_dir: Vector3, norm: Vector3, pos: Vector3, rot_y: float, scale_var: float,
	tree_colliders: Array, rock_colliders: Array,
	jungle_trees: Array[Transform3D], palms: Array[Transform3D], palms_bend: Array[Transform3D],
	bushes_jungle: Array[Transform3D], ferns: Array[Transform3D], flower_meadows: Array[Transform3D], clovers: Array[Transform3D],
	savanna_plateaus: Array[Transform3D], autumn_oaks: Array[Transform3D], birches: Array[Transform3D],
	desert_cacti: Array[Transform3D], cactus_clusters: Array[Transform3D], succulents: Array[Transform3D],
	pines_detailed: Array[Transform3D], snowy_pines: Array[Transform3D],
	ice_boulders: Array[Transform3D], crystals: Array[Transform3D], frost_grasses: Array[Transform3D], snowdrops: Array[Transform3D]
) -> void:
	var near_edge: bool = (park_sd < -1.1 and park_sd > -3.6)
	var park_scale: float = clampf(scale_var * 0.86, 0.72, 1.08)
	if s_biome == 0: # Jungle Botanical Park
		if near_edge and slot_roll > 0.56:
			if sub_rand < 0.50:
				palms.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.9, 0.25))
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * park_scale, "height": 7.5})
			elif sub_rand < 0.82:
				palms_bend.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.9, 0.25))
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * park_scale, "height": 6.5})
			else:
				var j_s: float = park_scale * 0.68
				jungle_trees.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, j_s, 0.82, 0.30))
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.95 * j_s, "height": 6.5})
		elif slot_roll > 0.24:
			if sub_rand < 0.36:
				flower_meadows.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.92, 0.05))
			elif sub_rand < 0.68:
				bushes_jungle.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.78, 0.08))
			elif sub_rand < 0.88:
				ferns.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.50, 0.05))
			else:
				clovers.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.90, 0.04))
	elif s_biome == 1: # Foothills Oasis (cacti ONLY inside actual Desert settlements!)
		if near_edge and slot_roll > 0.58:
			if sub_rand < 0.55:
				autumn_oaks.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.88, 0.25))
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.52 * park_scale, "height": 6.5})
			else:
				savanna_plateaus.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.86, 0.25))
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.52 * park_scale, "height": 6.5})
		elif slot_roll > 0.28:
			if desert_f >= 0.55:
				if sub_rand < 0.36:
					cactus_clusters.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.90, 0.08))
				elif sub_rand < 0.68:
					succulents.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.80, 0.05))
				else:
					desert_cacti.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.88, 0.10))
			else:
				if sub_rand < 0.45:
					flower_meadows.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.85, 0.05))
				elif sub_rand < 0.78:
					bushes_jungle.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.74, 0.08))
				else:
					clovers.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.86, 0.04))
	elif s_biome == 2: # Mountain Alpine Pine Commons
		if near_edge and slot_roll > 0.56:
			if sub_rand < 0.45:
				pines_detailed.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.9, 0.28))
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.55 * park_scale, "height": 7.0})
			elif sub_rand < 0.78:
				birches.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.92, 0.25))
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * park_scale, "height": 6.0})
			else:
				snowy_pines.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.88, 0.28))
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.55 * park_scale, "height": 7.0})
		elif slot_roll > 0.26:
			if sub_rand < 0.48:
				flower_meadows.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.85, 0.05))
			elif sub_rand < 0.80:
				ferns.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.46, 0.05))
			else:
				clovers.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.85, 0.04))
	else: # Glacier Ice Sculpture & Frost Garden
		if near_edge and slot_roll > 0.58:
			if sub_rand < 0.62:
				crystals.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.85, 0.18))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.95 * park_scale})
			else:
				ice_boulders.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.72, 0.22))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.05 * park_scale})
		elif slot_roll > 0.24:
			if sub_rand < 0.45:
				frost_grasses.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.92, 0.04))
			elif sub_rand < 0.82:
				snowdrops.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.95, 0.04))
			else:
				crystals.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, park_scale, 0.65, 0.15))

static func _spawn_jungle_slot(
	cell_hash: float, slot_roll: float, sub_rand: float, clus: float, slope: float, elev: float,
	is_shoreline: bool, river_f: float,
	sphere_dir: Vector3, norm: Vector3, pos: Vector3, rot_y: float, scale_var: float,
	tree_colliders: Array, rock_colliders: Array,
	jungle_trees: Array[Transform3D], palms: Array[Transform3D], palms_bend: Array[Transform3D],
	bushes_jungle: Array[Transform3D], ferns: Array[Transform3D], flower_meadows: Array[Transform3D],
	clovers: Array[Transform3D], mushrooms: Array[Transform3D], moss_rocks: Array[Transform3D],
	coastal_cliffs: Array[Transform3D], fallen_logs: Array[Transform3D], tree_stumps: Array[Transform3D]
) -> void:
	# Coastal bluffs ONLY near true ocean shoreline; modest embedded mossy rocks inland
	if slope <= 0.84:
		if slot_roll > 0.72:
			var is_ocean_bluff: bool = (elev < BiomeManagerClass.WATER_LEVEL + 3.4 and river_f < 0.25 and slope <= 0.76)
			if is_ocean_bluff and sub_rand < 0.45:
				var tr := _make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.78, 0.85)
				coastal_cliffs.append(tr)
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.35 * scale_var})
			else:
				var tr := _make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.68, 0.36)
				moss_rocks.append(tr)
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.78 * scale_var})
		return

	# Shoreline / riverbanks: palm groves, sparse mossy boulders, ferns, logs
	if is_shoreline:
		if slot_roll > 0.72:
			if sub_rand < 0.55:
				var tr := _make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.30)
				palms_bend.append(tr)
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * scale_var, "height": 7.0})
			else:
				var tr := _make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.30)
				palms.append(tr)
				tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * scale_var, "height": 8.0})
		elif slot_roll > 0.54:
			if sub_rand < 0.22 and slot_roll > 0.78:
				moss_rocks.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.64, 0.32))
			elif sub_rand < 0.70:
				ferns.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.48, 0.05))
			else:
				fallen_logs.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.85, 0.12))
		return

	# Rainforest groves (guided by cluster noise) vs open flower glades
	if clus > 0.44 and slot_roll > 0.74:
		if sub_rand < 0.58:
			var tr := _make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.40)
			jungle_trees.append(tr)
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.1 * scale_var, "height": 9.0})
		elif sub_rand < 0.85:
			var tr := _make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.30)
			palms.append(tr)
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * scale_var, "height": 7.5})
		else:
			var tr := _make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.30)
			palms_bend.append(tr)
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * scale_var, "height": 6.5})
	elif slot_roll > 0.44:
		# Dense tropical understory flora
		if sub_rand < 0.22:
			bushes_jungle.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.82, 0.10))
		elif sub_rand < 0.42:
			ferns.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.48, 0.05))
		elif sub_rand < 0.64:
			flower_meadows.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.85, 0.06))
		elif sub_rand < 0.82:
			clovers.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.90, 0.04))
		elif sub_rand < 0.88:
			mushrooms.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.85, 0.04))
		elif fmod(cell_hash * 89.0, 1.0) < 0.5:
			tree_stumps.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.10))
		else:
			fallen_logs.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.90, 0.14))

static func _spawn_alpine_slot(
	cell_hash: float, slot_roll: float, sub_rand: float, clus: float, slope: float, elev: float,
	is_shoreline: bool,
	sphere_dir: Vector3, norm: Vector3, pos: Vector3, rot_y: float, scale_var: float,
	tree_colliders: Array, rock_colliders: Array,
	pines: Array[Transform3D], pines_sketchfab: Array[Transform3D], pines_detailed: Array[Transform3D], pines_round: Array[Transform3D],
	snowy_pines: Array[Transform3D], birches: Array[Transform3D],
	mtn_rocks: Array[Transform3D], scree_boulders: Array[Transform3D], cairns: Array[Transform3D],
	flower_meadows: Array[Transform3D], ferns: Array[Transform3D],
	fallen_logs: Array[Transform3D], tree_stumps: Array[Transform3D]
) -> void:
	var is_high_snow: bool = (elev > 58.0)

	# Steep mountain slopes -> granite cliffs & scree boulders (natural sparse outcrops)
	if slope <= 0.83:
		if slot_roll > 0.66:
			if slope <= 0.75 and sub_rand < 0.46:
				mtn_rocks.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.76, 0.82))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.3 * scale_var})
			else:
				scree_boulders.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.66, 0.56))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.88 * scale_var})
		return

	# Navigation cairns on high alpine passes
	if is_high_snow and slot_roll > 0.92 and sub_rand < 0.45:
		cairns.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.55, 0.12))
		rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.6 * scale_var})
		return

	# Forested timberline (below 78m)
	if elev < 78.0 and clus > 0.36 and slot_roll > 0.70:
		if is_high_snow:
			snowy_pines.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.35))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.55 * scale_var, "height": 7.5})
		elif sub_rand < 0.28:
			pines_detailed.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.35))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.55 * scale_var, "height": 7.5})
		elif sub_rand < 0.52:
			pines.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.35))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.55 * scale_var, "height": 7.5})
		elif sub_rand < 0.68:
			pines_sketchfab.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.35))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.55 * scale_var, "height": 7.0})
		elif sub_rand < 0.84:
			pines_round.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.35))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.55 * scale_var, "height": 6.5})
		else:
			birches.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.30))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * scale_var, "height": 6.0})
	elif slot_roll > 0.45:
		if is_high_snow:
			# Sparse clustered alpine rock aprons instead of littering smooth snowfields
			if clus > 0.62 and slot_roll > 0.84:
				scree_boulders.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.56, 0.58))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.72 * scale_var})
		elif sub_rand < 0.42:
			flower_meadows.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.78, 0.06))
		elif sub_rand < 0.72:
			ferns.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.45, 0.05))
		elif sub_rand < 0.88:
			tree_stumps.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.95, 0.10))
		else:
			fallen_logs.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.90, 0.12))

static func _spawn_glacier_slot(
	cell_hash: float, slot_roll: float, sub_rand: float, slope: float, elev: float,
	is_shoreline: bool,
	sphere_dir: Vector3, norm: Vector3, pos: Vector3, rot_y: float, scale_var: float,
	rock_colliders: Array,
	ice_spires: Array[Transform3D], ice_boulders: Array[Transform3D], crystals: Array[Transform3D],
	coastal_cliffs: Array[Transform3D], frost_grasses: Array[Transform3D], snowdrops: Array[Transform3D]
) -> void:
	if slope <= 0.82:
		if slot_roll > 0.72:
			if is_shoreline and elev < BiomeManagerClass.WATER_LEVEL + 3.4 and sub_rand < 0.42:
				coastal_cliffs.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.76, 0.82))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.3 * scale_var})
			elif sub_rand < 0.65:
				ice_boulders.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.62, 0.66))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.95 * scale_var})
			else:
				ice_spires.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.82, 0.62))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.15 * scale_var})
		return

	# Keep flat glacier snowfields clean & drivable: rare embedded outcrops and gentle frost flora
	if slot_roll > 0.90:
		if sub_rand < 0.24:
			ice_spires.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.70, 0.58))
			rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.0 * scale_var})
		elif sub_rand < 0.76:
			ice_boulders.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.54, 0.64))
			rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.85 * scale_var})
		else:
			crystals.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.56, 0.30))
	elif slot_roll > 0.46:
		if sub_rand < 0.56:
			frost_grasses.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.90, 0.05))
		elif sub_rand < 0.90:
			snowdrops.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.95, 0.04))
		elif slot_roll > 0.82:
			crystals.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.48, 0.26))

static func _spawn_foothills_slot(
	cell_hash: float, slot_roll: float, sub_rand: float, clus: float, slope: float, elev: float, moist: float,
	river_f: float, desert_f: float, is_shoreline: bool,
	sphere_dir: Vector3, norm: Vector3, pos: Vector3, rot_y: float, scale_var: float, biome_mgr: BiomeManagerClass,
	tree_colliders: Array, rock_colliders: Array,
	savanna_plateaus: Array[Transform3D], autumn_oaks: Array[Transform3D], birches: Array[Transform3D],
	palms_bend: Array[Transform3D], desert_cacti: Array[Transform3D], cactus_clusters: Array[Transform3D], succulents: Array[Transform3D],
	thornbushes: Array[Transform3D], canyon_rocks: Array[Transform3D], desert_boulders: Array[Transform3D], desert_spires: Array[Transform3D],
	coastal_cliffs: Array[Transform3D], flower_meadows: Array[Transform3D], ruin_stone_arches: Array[Transform3D],
	camp_tents: Array[Transform3D], camp_fences: Array[Transform3D], campfires: Array[Transform3D]
) -> void:
	var is_desert: bool = (desert_f >= 0.65)
	var is_arid_rock: bool = (desert_f >= 0.50)

	# Canyon slopes & mesa rims -> stratified sandstone cliffs & spires ONLY in arid desert zones
	if slope <= 0.82:
		if slot_roll > 0.62:
			if is_shoreline and elev < BiomeManagerClass.WATER_LEVEL + 3.4 and river_f < 0.25 and sub_rand < 0.42:
				coastal_cliffs.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.78, 0.82))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.35 * scale_var})
			elif is_arid_rock and slope <= 0.80 and sub_rand < 0.40:
				canyon_rocks.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.76, 0.85))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.3 * scale_var})
			elif is_arid_rock and slope <= 0.80 and sub_rand < 0.64:
				desert_spires.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.72, 0.72))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 1.2 * scale_var})
			else:
				desert_boulders.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.68, 0.52))
				rock_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.90 * scale_var})
		return

	# Occasional explorer bivouac or weathered ruin arch on flat scenic overlook
	if slope > 0.95 and fmod(cell_hash * 97.3, 1.0) > 0.985:
		if sub_rand < 0.32:
			var fh_arch_xf: Transform3D = _make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.25)
			ruin_stone_arches.append(fh_arch_xf)
			rock_colliders.append({"arch": true, "xf": fh_arch_xf, "pos": pos, "dir": sphere_dir, "radius": 1.6 * scale_var, "scale": scale_var})
			return
		camp_tents.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, 1.0, 1.0, 0.08))
		var tangent: Vector3 = _align_basis_to(sphere_dir, rot_y).x * 2.6
		var cf_dir: Vector3 = (pos + tangent).normalized()
		var cf_pos: Vector3 = cf_dir * (BiomeManagerClass.PLANET_RADIUS + biome_mgr.get_height_3d(cf_dir))
		var fn_dir: Vector3 = (pos - tangent * 1.1).normalized()
		var fn_pos: Vector3 = fn_dir * (BiomeManagerClass.PLANET_RADIUS + biome_mgr.get_height_3d(fn_dir))
		campfires.append(_make_rock_transform(cf_dir, norm, cf_pos, rot_y, 1.0, 1.0, 0.06))
		camp_fences.append(_make_rock_transform(fn_dir, norm, fn_pos, rot_y + 0.5, 1.0, 1.0, 0.12))
		return

	if is_shoreline:
		if slot_roll > 0.75:
			palms_bend.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.28))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * scale_var, "height": 7.0})
		elif slot_roll > 0.78:
			desert_boulders.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.62, 0.44))
		return

	# Trees: Savanna flat-top plateau trees, autumn oaks, birches (suppressed inside sandy desert!)
	if not is_desert and clus > 0.42 and slot_roll > 0.79:
		if sub_rand < 0.45:
			savanna_plateaus.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.30))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.55 * scale_var, "height": 7.0})
		elif sub_rand < 0.78:
			autumn_oaks.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.30))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.55 * scale_var, "height": 7.0})
		else:
			birches.append(_make_tree_transform(sphere_dir, norm, pos, rot_y, scale_var, 1.0, 0.30))
			tree_colliders.append({"pos": pos, "dir": sphere_dir, "radius": 0.45 * scale_var, "height": 6.5})
	elif slot_roll > 0.48:
		if is_desert:
			# Cacti & succulents live EXCLUSIVELY inside true sandy desert regions
			if sub_rand < 0.30:
				desert_cacti.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.96, 0.14))
			elif sub_rand < 0.54:
				cactus_clusters.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.94, 0.12))
			elif sub_rand < 0.76:
				succulents.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.78, 0.06))
			elif sub_rand < 0.90:
				thornbushes.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.85, 0.08))
			elif slot_roll > 0.82:
				desert_boulders.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.62, 0.46))
		else:
			# Green savanna / rolling grass foothills: ZERO cacti!
			if sub_rand < 0.55:
				flower_meadows.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.84, 0.06))
			elif sub_rand < 0.85:
				thornbushes.append(_make_flora_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.80, 0.08))
			else:
				# Sparse embedded grassland stones only on steeper pockets
				if slot_roll > 0.88:
					desert_boulders.append(_make_rock_transform(sphere_dir, norm, pos, rot_y, scale_var, 0.54, 0.42))

# ==============================================================================
# MULTIMESH CONFIG & APPLICATION
# ==============================================================================

static func _get_mesh_config(key: String) -> Dictionary:
	# Horizon-matched cull distances (vegetation_distance = 440m) prevent sudden pop-in;
	# directional shadows stay on tall trees/cliffs/spires/ruins while boulders/cacti run shadow=OFF for 60 FPS Iris Xe.
	match key:
		"jungle_giant": return {"mesh": mesh_jungle_giant, "cull": 465.0, "margin": 35.0, "shadow": true}
		"palm": return {"mesh": mesh_palm, "cull": 465.0, "margin": 35.0, "shadow": true}
		"palm_bend": return {"mesh": mesh_palm_bend, "cull": 465.0, "margin": 35.0, "shadow": true}
		"pine": return {"mesh": mesh_pine, "cull": 465.0, "margin": 35.0, "shadow": true}
		"pine_sketchfab": return {"mesh": mesh_pine_sketchfab, "cull": 465.0, "margin": 35.0, "shadow": true}
		"pine_detailed": return {"mesh": mesh_pine_detailed, "cull": 465.0, "margin": 35.0, "shadow": true}
		"pine_round": return {"mesh": mesh_pine_round, "cull": 465.0, "margin": 35.0, "shadow": true}
		"snowy_pine": return {"mesh": mesh_snowy_pine, "cull": 465.0, "margin": 35.0, "shadow": true}
		"birch": return {"mesh": mesh_birch, "cull": 465.0, "margin": 35.0, "shadow": true}
		"savanna_plateau": return {"mesh": mesh_savanna_plateau, "cull": 465.0, "margin": 35.0, "shadow": true}
		"autumn_oak": return {"mesh": mesh_autumn_oak, "cull": 465.0, "margin": 35.0, "shadow": true}
		"ice_spire": return {"mesh": mesh_ice_spire, "cull": 465.0, "margin": 35.0, "shadow": true}
		"mountain_rock": return {"mesh": mesh_mountain_rock, "cull": 465.0, "margin": 35.0, "shadow": true}
		"coastal_cliff": return {"mesh": mesh_coastal_cliff, "cull": 465.0, "margin": 35.0, "shadow": true}
		"canyon_rock": return {"mesh": mesh_canyon_rock, "cull": 465.0, "margin": 35.0, "shadow": true}
		"desert_spire": return {"mesh": mesh_desert_spire, "cull": 465.0, "margin": 35.0, "shadow": true}
		"camp_tent": return {"mesh": mesh_camp_tent, "cull": 465.0, "margin": 35.0, "shadow": true}
		"ruin_obelisk": return {"mesh": mesh_ruin_obelisk, "cull": 465.0, "margin": 35.0, "shadow": true}
		"ruin_column": return {"mesh": mesh_ruin_column, "cull": 465.0, "margin": 35.0, "shadow": true}
		"ruin_stone_arch": return {"mesh": mesh_ruin_stone_arch, "cull": 465.0, "margin": 35.0, "shadow": true}
		"mossy_rock": return {"mesh": mesh_mossy_rock, "cull": 455.0, "margin": 35.0, "shadow": false}
		"scree_boulder": return {"mesh": mesh_scree_boulder, "cull": 455.0, "margin": 35.0, "shadow": false}
		"cairn": return {"mesh": mesh_cairn, "cull": 455.0, "margin": 35.0, "shadow": false}
		"ice_boulder": return {"mesh": mesh_ice_boulder, "cull": 455.0, "margin": 35.0, "shadow": false}
		"desert_cactus": return {"mesh": mesh_desert_cactus, "cull": 455.0, "margin": 35.0, "shadow": false}
		"cactus_cluster": return {"mesh": mesh_cactus_cluster, "cull": 455.0, "margin": 35.0, "shadow": false}
		"desert_boulder": return {"mesh": mesh_desert_boulder, "cull": 455.0, "margin": 35.0, "shadow": false}
		"camp_fence": return {"mesh": mesh_camp_fence, "cull": 455.0, "margin": 35.0, "shadow": false}
		"campfire": return {"mesh": mesh_campfire, "cull": 180.0, "margin": 28.0, "shadow": false}
		"bush_jungle": return {"mesh": mesh_bush_jungle, "cull": 165.0, "margin": 28.0, "shadow": false}
		"fern": return {"mesh": mesh_fern, "cull": 160.0, "margin": 28.0, "shadow": false}
		"flower_meadow": return {"mesh": mesh_flower_meadow, "cull": 155.0, "margin": 28.0, "shadow": false}
		"clover": return {"mesh": mesh_clover, "cull": 145.0, "margin": 28.0, "shadow": false}
		"mushrooms": return {"mesh": mesh_mushrooms, "cull": 140.0, "margin": 28.0, "shadow": false}
		"fallen_log": return {"mesh": mesh_fallen_log, "cull": 185.0, "margin": 28.0, "shadow": false}
		"tree_stump": return {"mesh": mesh_tree_stump, "cull": 185.0, "margin": 28.0, "shadow": false}
		"water_lily": return {"mesh": mesh_water_lily, "cull": 175.0, "margin": 28.0, "shadow": false}
		"glacier_crystal": return {"mesh": mesh_glacier_crystal, "cull": 185.0, "margin": 28.0, "shadow": false}
		"frost_grass": return {"mesh": mesh_frost_grass, "cull": 155.0, "margin": 28.0, "shadow": false}
		"snowdrops": return {"mesh": mesh_snowdrops, "cull": 150.0, "margin": 28.0, "shadow": false}
		"desert_succulent": return {"mesh": mesh_desert_succulent, "cull": 160.0, "margin": 28.0, "shadow": false}
		"savanna_thornbush": return {"mesh": mesh_savanna_thornbush, "cull": 175.0, "margin": 28.0, "shadow": false}
	return {}

func apply_vegetation_data(data: Dictionary, _biome_mgr: BiomeManagerClass = null) -> void:
	_load_meshes()
	if data.is_empty():
		return

	# Instantiate landmarks only if not already instantiated on this chunk
	if landmark_instances.is_empty():
		var lmarks: Array = data.get("landmarks", [])
		for lmark_data in lmarks:
			_instantiate_landmark(lmark_data)

	if data.get("culled", false):
		return

	clear_scatter_only()

	var is_near_player: bool = data.get("is_near_player", true)
	var newly_created_cb: bool = false
	if is_near_player and not collision_body:
		collision_body = StaticBody3D.new()
		collision_body.name = "VegetationColliders"
		newly_created_cb = true

	if collision_body:
		var tree_cols: Array = data.get("tree_colliders", [])
		for tc in tree_cols:
			_add_tree_collider(tc["pos"], tc.get("dir", tc["pos"].normalized()), tc["radius"], tc["height"], int(tc.get("slot", -1)))
		var rock_cols: Array = data.get("rock_colliders", [])
		var newly_created_arch_cb: bool = false
		for rc in rock_cols:
			if bool(rc.get("arch", false)):
				if not arch_collision_body:
					arch_collision_body = StaticBody3D.new()
					arch_collision_body.name = "ArchColliders"
					newly_created_arch_cb = true
				_add_arch_collider(rc["xf"], int(rc.get("slot", -1)))
			else:
				_add_rock_collider(rc["pos"], rc.get("dir", rc["pos"].normalized()), rc["radius"], int(rc.get("slot", -1)))
		if newly_created_arch_cb and is_instance_valid(arch_collision_body):
			add_child(arch_collision_body)
		if newly_created_cb:
			add_child(collision_body)

	_slot_meta = data.get("slot_meta", {}).duplicate(false)

	var mm_dict: Dictionary = data.get("multimeshes", {})
	var ref_remap: Dictionary = {} # key -> Array of [sub_key, local_idx]
	for key in mm_dict.keys():
		var xforms: Array = mm_dict[key]
		if xforms.is_empty():
			continue
		var cfg: Dictionary = _get_mesh_config(key)
		var mesh_res: Mesh = cfg.get("mesh", null)
		if mesh_res == null:
			continue
		var cull_d: float = float(cfg.get("cull", 455.0))
		var margin_d: float = float(cfg.get("margin", 35.0))
		var cast_sh: bool = bool(cfg.get("shadow", false))

		# Split ONLY short-range fading clutter (<= 200m) into 2x2 quadrants so fading stays local;
		# horizon-matched props (455-465m >= vegetation_distance 440m) stay 1 MultiMesh/chunk to cut Iris Xe draw calls.
		if xforms.size() >= 4 and cull_d <= 200.0:
			var sum_p := Vector3.ZERO
			for xf in xforms:
				sum_p += (xf as Transform3D).origin
			var center_p: Vector3 = sum_p / float(xforms.size())
			var c_up: Vector3 = center_p.normalized() if center_p.length_squared() > 1.0 else Vector3.UP
			var arb: Vector3 = Vector3.FORWARD if absf(c_up.z) < 0.9 else Vector3.RIGHT
			var ax1: Vector3 = arb.slide(c_up).normalized()
			var ax2: Vector3 = c_up.cross(ax1).normalized()

			var buckets: Array = [[], [], [], []]
			var key_map: Array = []
			key_map.resize(xforms.size())
			for i in range(xforms.size()):
				var xf: Transform3D = xforms[i]
				var rel: Vector3 = xf.origin - center_p
				var q: int = (1 if rel.dot(ax1) >= 0.0 else 0) + (2 if rel.dot(ax2) >= 0.0 else 0)
				var b_arr: Array = buckets[q]
				var local_idx: int = b_arr.size()
				b_arr.append(xf)
				key_map[i] = ["%s#q%d" % [key, q], local_idx]
			for q in range(4):
				var b_arr: Array = buckets[q]
				if b_arr.is_empty():
					continue
				var typed_q: Array[Transform3D] = []
				for qxf in b_arr:
					typed_q.append(qxf)
				var sub_key: String = "%s#q%d" % [key, q]
				var mmi := _build_multimesh(mesh_res, typed_q, cull_d, cast_sh, margin_d)
				if mmi:
					multimeshes_by_key[sub_key] = mmi
			ref_remap[key] = key_map
		else:
			var typed_xforms: Array[Transform3D] = []
			for xf in xforms:
				typed_xforms.append(xf)
			var mmi := _build_multimesh(mesh_res, typed_xforms, cull_d, cast_sh, margin_d)
			if mmi:
				multimeshes_by_key[key] = mmi

	if not ref_remap.is_empty():
		for s_idx in _slot_meta.keys():
			var info: Dictionary = _slot_meta[s_idx]
			var refs: Array = info.get("refs", [])
			for ri in range(refs.size()):
				var r_pair: Array = refs[ri]
				var rk: String = str(r_pair[0])
				if ref_remap.has(rk):
					var ridx: int = int(r_pair[1])
					var rmap: Array = ref_remap[rk]
					if ridx >= 0 and ridx < rmap.size():
						refs[ri] = rmap[ridx]

	var raw_grass_xforms: Array = data.get("grass_transforms", [])
	var raw_grass_colors: Array = data.get("grass_colors", [])
	if enable_legacy_grass_tufts and not raw_grass_xforms.is_empty():
		var typed_gxforms: Array[Transform3D] = []
		for gx in raw_grass_xforms:
			typed_gxforms.append(gx)
		var typed_gcolors: Array[Color] = []
		for gc in raw_grass_colors:
			typed_gcolors.append(gc)
		grass_mmi = _build_multimesh_with_colors(mesh_grass_clump, typed_gxforms, typed_gcolors, 72.0)

static func _get_landmark_trimesh_specs(path: String, root_inst: Node3D) -> Array:
	if _landmark_shape_cache.has(path):
		return _landmark_shape_cache[path]
	var specs: Array = []
	var stack: Array[Node] = [root_inst]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		for ch in cur.get_children():
			stack.append(ch)
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				var tri_shape: Shape3D = mi.mesh.create_trimesh_shape()
				if tri_shape != null:
					var rel_xf := Transform3D.IDENTITY
					var p_cur: Node = mi
					while p_cur != null and p_cur != root_inst:
						if p_cur is Node3D:
							rel_xf = (p_cur as Node3D).transform * rel_xf
						p_cur = p_cur.get_parent()
					specs.append({"xf": rel_xf, "shape": tri_shape})
	_landmark_shape_cache[path] = specs
	return specs

func _instantiate_landmark(lmark_data: Dictionary) -> void:
	var path: String = lmark_data.get("path", "")
	if path == "":
		return
	var scn: PackedScene = landmark_scenes.get(path)
	if not scn and ResourceLoader.exists(path):
		scn = load(path)
		landmark_scenes[path] = scn
	if not scn:
		return

	var inst: Node3D = scn.instantiate()
	_sanitize_scene_materials(inst)
	var p_dir: Vector3 = (lmark_data.get("dir", Vector3.UP) as Vector3).normalized()
	var pos: Vector3 = lmark_data["pos"]
	var l_basis: Basis = _align_basis_to(p_dir, 0.0)

	if "crashed_plane" in path:
		pos += p_dir * 0.58

	var l_world_xf := Transform3D(l_basis, pos)
	inst.transform = l_world_xf
	add_child(inst)
	landmark_instances.append(inst)

	var l_body := StaticBody3D.new()
	l_body.name = "LandmarkCollider"
	var tri_specs: Array = _get_landmark_trimesh_specs(path, inst)
	if not tri_specs.is_empty():
		for spec in tri_specs:
			var c_shape := CollisionShape3D.new()
			c_shape.shape = spec["shape"]
			c_shape.transform = l_world_xf * (spec["xf"] as Transform3D)
			l_body.add_child(c_shape)
	else:
		var col_rad: float = lmark_data.get("col_rad", 3.0)
		var col_h: float = lmark_data.get("col_h", 6.0)
		var c_shape := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = col_rad
		cyl.height = col_h
		c_shape.shape = cyl
		c_shape.transform = Transform3D(l_basis, pos + p_dir * (col_h * 0.5))
		l_body.add_child(c_shape)
	add_child(l_body)
	landmark_instances.append(l_body)

func _build_multimesh(mesh: Mesh, transforms: Array[Transform3D], cull_distance: float = 455.0, cast_shadows: bool = true, margin_distance: float = 35.0) -> MultiMeshInstance3D:
	if not mesh or transforms.is_empty():
		return null

	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.instance_count = transforms.size()
	mm.mesh = mesh

	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])

	var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = cull_distance
	mmi.visibility_range_end_margin = margin_distance
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(mmi)
	multimesh_instances.append(mmi)
	return mmi

func _build_multimesh_with_colors(mesh: Mesh, transforms: Array[Transform3D], colors: Array[Color], cull_distance: float = 95.0) -> MultiMeshInstance3D:
	if not mesh or transforms.is_empty():
		return null

	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.instance_count = transforms.size()
	mm.mesh = mesh

	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
		if i < colors.size():
			mm.set_instance_color(i, colors[i])

	var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = cull_distance
	mmi.visibility_range_end_margin = 10.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(mmi)
	multimesh_instances.append(mmi)
	return mmi

func _add_tree_collider(pos: Vector3, sphere_dir: Vector3, radius: float, height: float, slot_idx: int = -1) -> void:
	if not collision_body:
		return
	var col: CollisionShape3D = CollisionShape3D.new()
	var cyl: CylinderShape3D = CylinderShape3D.new()
	cyl.radius = clampf(radius * 0.50, 0.30, 0.65)
	cyl.height = height
	col.shape = cyl
	col.transform = Transform3D(_align_basis_to(sphere_dir, 0.0), pos + sphere_dir * (height * 0.5))
	collision_body.add_child(col)
	if slot_idx >= 0:
		if not _slot_colliders.has(slot_idx):
			_slot_colliders[slot_idx] = []
		_slot_colliders[slot_idx].append(col)
		_shape_id_to_slot[col.get_instance_id()] = slot_idx

func _add_arch_collider(arch_xf: Transform3D, slot_idx: int = -1) -> void:
	if not arch_collision_body:
		return
	for sz_sign in [-1.0, 1.0]:
		var pcol := CollisionShape3D.new()
		var pbx := BoxShape3D.new()
		pbx.size = Vector3(1.65, 5.40, 1.60)
		pcol.shape = pbx
		pcol.transform = arch_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 2.70, sz_sign * 2.62))
		arch_collision_body.add_child(pcol)
		if slot_idx >= 0:
			if not _slot_colliders.has(slot_idx):
				_slot_colliders[slot_idx] = []
			_slot_colliders[slot_idx].append(pcol)
			_shape_id_to_slot[pcol.get_instance_id()] = slot_idx
	var top_col := CollisionShape3D.new()
	var top_bx := BoxShape3D.new()
	top_bx.size = Vector3(1.70, 1.40, 6.80)
	top_col.shape = top_bx
	top_col.transform = arch_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 6.75, 0.0))
	arch_collision_body.add_child(top_col)
	if slot_idx >= 0:
		_slot_colliders[slot_idx].append(top_col)
		_shape_id_to_slot[top_col.get_instance_id()] = slot_idx

func _add_rock_collider(pos: Vector3, sphere_dir: Vector3, radius: float, slot_idx: int = -1) -> void:
	if not collision_body:
		return
	var col: CollisionShape3D = CollisionShape3D.new()
	var sphere: SphereShape3D = SphereShape3D.new()
	sphere.radius = clampf(radius * 0.58, 0.38, 0.90)
	col.shape = sphere
	col.transform.origin = pos + sphere_dir * (sphere.radius * 0.38)
	collision_body.add_child(col)
	if slot_idx >= 0:
		if not _slot_colliders.has(slot_idx):
			_slot_colliders[slot_idx] = []
		_slot_colliders[slot_idx].append(col)
		_shape_id_to_slot[col.get_instance_id()] = slot_idx

## Destroys trees, rocks, cacti, and flora inside blast/impact radius and persists destruction bits.
func destroy_cells_in_radius(
	impact_pos: Vector3,
	radius_m: float,
	destruction_mgr: RefCounted,
	face_idx: int,
	cx: int,
	cy: int,
	biome_mgr: RefCounted = null,
	fx_pool: Node = null
) -> Array[Dictionary]:
	var debris: Array[Dictionary] = []
	var to_destroy: Array[int] = []
	var rim_r: float = radius_m + 3.0

	for s_idx in _slot_meta.keys():
		var info: Dictionary = _slot_meta[s_idx]
		var p: Vector3 = info["pos"]
		var d: float = p.distance_to(impact_pos)
		if d <= radius_m:
			to_destroy.append(int(s_idx))

	var resolved_pool: Node = fx_pool
	if resolved_pool == null and is_inside_tree():
		resolved_pool = get_tree().get_first_node_in_group("destruction_fx_pool")

	var fx_left: int = 4
	for s_idx in to_destroy:
		var desc: Dictionary = _destroy_slot_internal(s_idx, destruction_mgr, face_idx, cx, cy, resolved_pool if fx_left > 0 else null, impact_pos)
		if not desc.is_empty():
			debris.append(desc)
			fx_left -= 1

	if biome_mgr != null:
		reground_grass_in_radius(impact_pos, rim_r, biome_mgr)
	return debris

## Destroys the specific tree/rock slot associated with a raycast/shape collider hit.
func destroy_slot_near_point(
	hit_pos: Vector3,
	search_rad: float,
	destruction_mgr: RefCounted,
	face_idx: int,
	cx: int,
	cy: int,
	fx_pool: Node = null
) -> Dictionary:
	var best_slot: int = -1
	var best_d: float = search_rad
	for s_idx in _slot_meta.keys():
		var info: Dictionary = _slot_meta[s_idx]
		var refs: Array = info.get("refs", [])
		if refs.is_empty():
			continue
		var p: Vector3 = info["pos"]
		var d: float = p.distance_to(hit_pos)
		if d <= best_d:
			best_d = d
			best_slot = int(s_idx)
	if best_slot >= 0:
		var resolved_pool: Node = fx_pool
		if resolved_pool == null and is_inside_tree():
			resolved_pool = get_tree().get_first_node_in_group("destruction_fx_pool")
		return _destroy_slot_internal(best_slot, destruction_mgr, face_idx, cx, cy, resolved_pool, hit_pos)
	return {}

func _destroy_slot_internal(
	s_idx: int,
	destruction_mgr: RefCounted,
	face_idx: int,
	cx: int,
	cy: int,
	fx_pool: Node = null,
	impact_pos: Vector3 = Vector3.ZERO
) -> Dictionary:
	if not _slot_meta.has(s_idx):
		return {}
	var info: Dictionary = _slot_meta[s_idx]
	var pos: Vector3 = info["pos"]
	var kind: String = str(info.get("kind", "flora"))
	var refs: Array = info.get("refs", [])
	for r in refs:
		var k: String = str(r[0])
		var idx: int = int(r[1])
		var mmi: MultiMeshInstance3D = multimeshes_by_key.get(k, null)
		if mmi and mmi.multimesh and idx >= 0 and idx < mmi.multimesh.instance_count:
			var hide_xf := Transform3D(Basis().scaled(Vector3(0.0001, 0.0001, 0.0001)), pos - pos.normalized() * 80.0)
			mmi.multimesh.set_instance_transform(idx, hide_xf)

	var g_idx: int = int(info.get("grass_idx", -1))
	if g_idx >= 0 and grass_mmi and grass_mmi.multimesh and g_idx < grass_mmi.multimesh.instance_count:
		var hide_gxf := Transform3D(Basis().scaled(Vector3(0.0001, 0.0001, 0.0001)), pos - pos.normalized() * 80.0)
		grass_mmi.multimesh.set_instance_transform(g_idx, hide_gxf)

	if _slot_colliders.has(s_idx):
		for col in _slot_colliders[s_idx]:
			if is_instance_valid(col):
				(col as CollisionShape3D).disabled = true
				(col as CollisionShape3D).shape = null
		_slot_colliders.erase(s_idx)

	if destruction_mgr != null and destruction_mgr.has_method("mark_veg_cell_destroyed"):
		destruction_mgr.mark_veg_cell_destroyed(face_idx, cx, cy, int(info["gx"]), int(info["gy"]))

	if fx_pool != null and is_instance_valid(fx_pool) and not refs.is_empty():
		var p_up: Vector3 = pos.normalized() if pos.length_squared() > 1.0 else Vector3.UP
		var push_d: Vector3 = (pos - impact_pos).slide(p_up).normalized() if impact_pos != Vector3.ZERO else Vector3.ZERO
		if push_d.length_squared() < 0.05:
			push_d = (p_up.cross(Vector3.RIGHT)).normalized()
			if push_d.length_squared() < 0.05:
				push_d = Vector3.FORWARD
		if kind == "wood" and fx_pool.has_method("spawn_fallen_tree"):
			fx_pool.spawn_fallen_tree(pos, p_up, push_d, 1.0)
			if fx_pool.has_method("spawn_shard_burst"):
				fx_pool.spawn_shard_burst(pos + p_up * 1.1, p_up, 6, "wood", 12.0, Vector2(0.24, 0.55), 0.7)
		elif kind == "ice" and fx_pool.has_method("spawn_shard_burst"):
			fx_pool.spawn_shard_burst(pos + p_up * 0.8, p_up, 8, "ice", 14.0, Vector2(0.26, 0.60), 0.7)
		elif kind == "rock" and fx_pool.has_method("spawn_shard_burst"):
			fx_pool.spawn_shard_burst(pos + p_up * 0.5, p_up, 7, "stone", 13.0, Vector2(0.22, 0.52), 0.65)
		elif fx_pool.has_method("spawn_shard_burst"):
			fx_pool.spawn_shard_burst(pos + p_up * 0.4, p_up, 4, "wood", 10.0, Vector2(0.18, 0.38), 0.5)

	_slot_meta.erase(s_idx)
	if refs.is_empty():
		return {}
	return {"pos": pos, "kind": kind}

func reground_grass_in_radius(impact_pos: Vector3, radius_m: float, biome_mgr: RefCounted) -> void:
	if not grass_mmi or not grass_mmi.multimesh or not biome_mgr or not biome_mgr.has_method("get_height_3d"):
		return
	var mm: MultiMesh = grass_mmi.multimesh
	var pr: float = biome_mgr.PLANET_RADIUS if "PLANET_RADIUS" in biome_mgr else BiomeManagerClass.PLANET_RADIUS
	for s_idx in _slot_meta.keys():
		var info: Dictionary = _slot_meta[s_idx]
		var g_idx: int = int(info.get("grass_idx", -1))
		if g_idx < 0 or g_idx >= mm.instance_count:
			continue
		var p: Vector3 = info["pos"]
		if p.distance_to(impact_pos) <= radius_m:
			var s_dir: Vector3 = p.normalized()
			var new_h: float = biome_mgr.get_height_3d(s_dir)
			var new_pos: Vector3 = s_dir * (pr + new_h - 0.04)
			var xf: Transform3D = mm.get_instance_transform(g_idx)
			xf.origin = new_pos
			mm.set_instance_transform(g_idx, xf)
			info["pos"] = new_pos
