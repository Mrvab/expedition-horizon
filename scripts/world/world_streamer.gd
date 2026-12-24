class_name WorldStreamer
extends Node3D

## WorldStreamer
## Manages continuous spherical planet streaming on a multi-LOD Cube-Sphere.
## Features:
## - 16x16 macro-chunks per face (~295m) with dynamic 8x8 sub-tile refinement (~37m)
## - Sub-meter (~0.77m) local terrain mesh + ConcavePolygonShape3D for craters & tire ruts
## - Point gravity Area3D centered at Vector3.ZERO
## - Horizon-radius chunk loading & far-chunk unloading for full planetary circumnavigation
## - Asynchronous background chunk, vegetation, and sub-tile generation via WorkerThreadPool
## - Frame-budgeted texture, mesh, collision, and disk auto-save updates for smooth 60 FPS on Iris Xe

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const TerrainChunkClass = preload("res://scripts/world/terrain_chunk.gd")
const VegetationSpawnerClass = preload("res://scripts/world/vegetation_spawner.gd")
const PlanetDestructionClass = preload("res://scripts/world/planet_destruction_manager.gd")
const SettlementManagerClass = preload("res://scripts/world/settlement_manager.gd")
const GrassTrailManagerClass = preload("res://scripts/world/grass_trail_manager.gd")
const LushGrassSystemClass = preload("res://scripts/world/lush_grass_system.gd")

class SphericalChunkWorkerTask:
	var face: int
	var cx: int
	var cy: int
	var c_per_face: int
	var subs: int
	var biome_mgr: BiomeManagerClass
	var need_col: bool
	var need_veg: bool
	var deform_snapshot: Dictionary
	var is_macro_rebuild: bool = false
	var result_data: Dictionary = {}

	func _init(f: int, x: int, y: int, cpf: int, sb: int, bm: BiomeManagerClass, col: bool, veg: bool, snap: Dictionary = {}, macro_rebuild: bool = false) -> void:
		face = f
		cx = x
		cy = y
		c_per_face = cpf
		subs = sb
		biome_mgr = bm
		need_col = col
		need_veg = veg
		deform_snapshot = snap
		is_macro_rebuild = macro_rebuild

	func run() -> void:
		result_data = TerrainChunkClass.build_chunk_data(face, cx, cy, c_per_face, subs, biome_mgr, need_veg, not is_macro_rebuild, deform_snapshot)

class VegUpgradeWorkerTask:
	var key: Vector3i
	var face: int
	var cx: int
	var cy: int
	var c_per_face: int
	var subs: int
	var biome_mgr: BiomeManagerClass
	var verts: PackedVector3Array
	var normals: PackedVector3Array
	var destroyed_veg: PackedByteArray
	var veg_data: Dictionary = {}

	func _init(k: Vector3i, c_per_face_val: int, sb: int, bm: BiomeManagerClass, v: PackedVector3Array, n: PackedVector3Array, dv: PackedByteArray = PackedByteArray()) -> void:
		key = k
		face = k.x
		cx = k.y
		cy = k.z
		c_per_face = c_per_face_val
		subs = sb
		biome_mgr = bm
		verts = v
		normals = n
		destroyed_veg = dv

	func run() -> void:
		veg_data = VegetationSpawnerClass.build_vegetation_data_spherical(
			face, cx, cy, c_per_face, biome_mgr, verts, normals, subs, true, destroyed_veg
		)

class SubTileBatchWorkerTask:
	var key: Vector3i
	var face: int
	var cx: int
	var cy: int
	var c_per_face: int
	var biome_mgr: BiomeManagerClass
	var tiles_to_build: Array[Vector3i] = [] # Vector3i(sx, sy, base_subs)
	var results: Array[Dictionary] = []

	func _init(k: Vector3i, cpf: int, bm: BiomeManagerClass, list: Array[Vector3i]) -> void:
		key = k
		face = k.x
		cx = k.y
		cy = k.z
		c_per_face = cpf
		biome_mgr = bm
		tiles_to_build = list

	func run() -> void:
		for item in tiles_to_build:
			var d: Dictionary = TerrainChunkClass.build_subtile_base_data(
				face, cx, cy, item.x, item.y, c_per_face, biome_mgr, item.z
			)
			results.append(d)

@export var chunks_per_face: int = 16 # 6 faces * 256 = 1536 sectors (~295m wide each)
@export var chunk_subdivisions: int = 24 # ~12.2m vertex spacing for far chunks
@export var detail_distance: float = 210.0
@export var subtile_unload_distance: float = 270.0
@export var subtile_high_distance: float = 56.0
@export var subtile_mid_distance: float = 120.0
@export var subtile_collision_distance: float = 96.0
@export var collision_distance: float = 280.0
@export var vegetation_distance: float = 440.0
@export var vegetation_unload_distance: float = 580.0
@export var horizon_cull_distance: float = 1950.0
@export var unload_distance: float = 2450.0
@export var max_chunks_per_frame: int = 1
@export var max_concurrent_workers: int = 4

var biome_manager: BiomeManagerClass
var destruction_manager: PlanetDestructionClass
var grass_trail_manager: GrassTrailManagerClass
var lush_grass_system: LushGrassSystemClass
var day_night_ref: Node = null
var weather_ref: Node = null
var target_node: Node3D
var _pending_trail_tex_tiles: Dictionary = {} # Vector4i -> true
var _pending_evicted_trail_tiles: Dictionary = {} # Vector4i -> true

var loaded_chunks: Dictionary = {} # Vector3i(face, cx, cy) -> TerrainChunk
var generation_queue: Array[Vector3i] = []
var active_tasks: Dictionary = {} # int (task_id) -> SphericalChunkWorkerTask
var active_coords: Dictionary = {} # Vector3i -> bool
var completed_queue: Array[SphericalChunkWorkerTask] = []

var veg_active_tasks: Dictionary = {} # int -> VegUpgradeWorkerTask
var veg_active_coords: Dictionary = {} # Vector3i -> bool
var veg_completed_queue: Array[VegUpgradeWorkerTask] = []

var subtile_active_tasks: Dictionary = {} # int -> SubTileBatchWorkerTask
var subtile_active_chunks: Dictionary = {} # Vector3i -> bool
var subtile_active_tiles: Dictionary = {} # Vector4i(face, cx, cy, sx*8+sy) -> bool
var subtile_completed_queue: Array[SubTileBatchWorkerTask] = []
var _preparing_subtile_chunks: Dictionary = {} # Vector3i -> int (0..63 staged prep cursor)

var _pending_tex_tiles: Dictionary = {} # Vector4i -> true
var _pending_mesh_tiles: Dictionary = {} # Vector4i -> true
var _pending_col_tiles: Dictionary = {} # Vector4i -> true
var _pending_macro_rebuilds: Dictionary = {} # Vector3i -> true
var _col_update_accum: float = 0.0
var _autosave_accum: float = 0.0
var _lod_refresh_accum: float = 0.0
var _biome_check_accum: float = 0.25
var _last_biome_query_pos: Vector3 = Vector3.ZERO
var _defer_bg_streaming_ticks: int = 0

var gravity_area: Area3D
var ocean_sphere: MeshInstance3D
var settlement_manager: SettlementManagerClass
var destruction_fx_pool_ref: Node = null
var ecosystem_sim_ref: RefCounted = null
var ecosystem_persistence_ref: RefCounted = null
var _eco_save_accum: float = 0.0

signal chunk_loaded(coord: Vector3i)
signal biome_changed(new_biome_name: String, weights: Dictionary)
signal terrain_deformed(world_pos: Vector3, radius_m: float)

var last_reported_biome: int = -1
var _last_stream_pos: Vector3 = Vector3.ZERO
var _has_streamed_once: bool = false

func _init() -> void:
	if not destruction_manager:
		destruction_manager = PlanetDestructionClass.new(42, "user://planet_save", false)
	if not grass_trail_manager:
		grass_trail_manager = GrassTrailManagerClass.new(42, "user://planet_save", false)
	if not biome_manager:
		biome_manager = BiomeManagerClass.new(42)
	biome_manager.set_destruction_manager(destruction_manager)

func load_persisted_world(p_save_dir: String = "user://planet_save") -> int:
	destruction_manager.save_dir = p_save_dir
	destruction_manager.persistence_enabled = true
	var loaded_seed: int = destruction_manager.load_world_state()
	grass_trail_manager.save_dir = p_save_dir
	grass_trail_manager.persistence_enabled = true
	grass_trail_manager.load_world_state(loaded_seed)
	if biome_manager.world_seed != loaded_seed:
		biome_manager.set_seed(loaded_seed)
	biome_manager.set_destruction_manager(destruction_manager)
	TerrainChunkClass.set_settlement_shader_data(biome_manager.get_settlement_clusters())
	return loaded_seed

func _ready() -> void:
	if not biome_manager:
		biome_manager = BiomeManagerClass.new(42)
	if biome_manager.destruction_manager == null and destruction_manager != null:
		biome_manager.set_destruction_manager(destruction_manager)
	TerrainChunkClass.set_settlement_shader_data(biome_manager.get_settlement_clusters())
	_setup_gravity_area()
	_setup_ocean_sphere()
	_setup_settlement_manager()
	_setup_lush_grass_system()

func _setup_lush_grass_system() -> void:
	if lush_grass_system:
		return
	lush_grass_system = LushGrassSystemClass.new()
	lush_grass_system.name = "LushGrassSystem"
	lush_grass_system.setup_refs(self, biome_manager, grass_trail_manager)
	add_child(lush_grass_system)

func set_runtime_refs(dn: Node, ws_weather: Node, pm: Node, pc: Node3D, veh: Node3D) -> void:
	day_night_ref = dn
	weather_ref = ws_weather
	if lush_grass_system:
		lush_grass_system.set_runtime_refs(dn, ws_weather, pm, pc, veh)

func get_current_world_day() -> float:
	if day_night_ref != null and day_night_ref.has_method("get_world_day"):
		return float(day_night_ref.get_world_day())
	return destruction_manager.get_world_day() if destruction_manager != null else 0.0

func _is_rain_active() -> bool:
	if weather_ref == null:
		return false
	if weather_ref.has_method("get_local_rain_intensity"):
		return float(weather_ref.get_local_rain_intensity()) > 0.25
	return int(weather_ref.get("current_weather")) == 1

func stamp_grass_trail(prev_pos: Vector3, cur_pos: Vector3, half_width_m: float, trample_target: float, wear_add: float) -> void:
	if grass_trail_manager == null:
		return
	var rain_mult: float = grass_trail_manager.rain_growth_multiplier if _is_rain_active() else 1.0
	grass_trail_manager.stamp_grass_segment(prev_pos, cur_pos, half_width_m, trample_target, wear_add, get_current_world_day(), biome_manager, rain_mult)

func stamp_grass_blast(world_pos: Vector3, radius_m: float) -> void:
	if grass_trail_manager == null:
		return
	grass_trail_manager.stamp_grass_blast(world_pos, radius_m, get_current_world_day())

func stamp_grass_spawn_clear(world_pos: Vector3, half_ext_x: float, half_ext_z: float, fwd: Vector3, right: Vector3) -> void:
	if grass_trail_manager == null:
		return
	grass_trail_manager.stamp_spawn_clear(world_pos, half_ext_x, half_ext_z, fwd, right, get_current_world_day(), biome_manager)

func _exit_tree() -> void:
	_wait_all_workers()
	if destruction_manager and destruction_manager.persistence_enabled:
		destruction_manager.set_world_day(get_current_world_day())
		destruction_manager.flush_all_dirty()
	if grass_trail_manager and grass_trail_manager.persistence_enabled:
		grass_trail_manager.flush_all_dirty()

func _wait_all_workers() -> void:
	for tid in active_tasks.keys():
		WorkerThreadPool.wait_for_task_completion(tid)
	for tid in veg_active_tasks.keys():
		WorkerThreadPool.wait_for_task_completion(tid)
	for tid in subtile_active_tasks.keys():
		WorkerThreadPool.wait_for_task_completion(tid)
	active_tasks.clear()
	active_coords.clear()
	completed_queue.clear()
	veg_active_tasks.clear()
	veg_active_coords.clear()
	veg_completed_queue.clear()
	subtile_active_tasks.clear()
	subtile_active_chunks.clear()
	subtile_active_tiles.clear()
	subtile_completed_queue.clear()
	_preparing_subtile_chunks.clear()

func _setup_gravity_area() -> void:
	if gravity_area:
		return
	gravity_area = Area3D.new()
	gravity_area.name = "PlanetGravityArea"
	gravity_area.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	gravity_area.gravity_point = true
	gravity_area.gravity_point_center = Vector3.ZERO
	gravity_area.gravity_direction = Vector3.ZERO
	gravity_area.gravity = 9.806
	gravity_area.priority = 10

	var col = CollisionShape3D.new()
	col.name = "GravityBox"
	var box = BoxShape3D.new()
	box.size = Vector3(25000, 25000, 25000)
	col.shape = box
	gravity_area.add_child(col)
	add_child(gravity_area)

func _setup_ocean_sphere() -> void:
	if ocean_sphere:
		return
	ocean_sphere = MeshInstance3D.new()
	ocean_sphere.name = "GlobalOceanSphere"

	# Distant horizon backdrop sphere recessed slightly below local chunk water meshes to prevent Z-fighting
	var s_mesh: SphereMesh = SphereMesh.new()
	s_mesh.radius = BiomeManagerClass.PLANET_RADIUS + BiomeManagerClass.WATER_LEVEL - 0.35
	s_mesh.height = s_mesh.radius * 2.0
	s_mesh.radial_segments = 80
	s_mesh.rings = 40

	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = load("res://assets/shaders/water.gdshader")
	s_mesh.material = mat

	ocean_sphere.mesh = s_mesh
	ocean_sphere.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ocean_sphere)

func _setup_settlement_manager() -> void:
	if settlement_manager:
		return
	settlement_manager = SettlementManagerClass.new()
	settlement_manager.name = "SettlementManager"
	settlement_manager.destruction_fx_pool_ref = destruction_fx_pool_ref
	settlement_manager.setup_refs(biome_manager, destruction_manager)
	add_child(settlement_manager)

func set_target(target: Node3D) -> void:
	target_node = target
	if biome_manager and biome_manager.destruction_manager == null and destruction_manager != null:
		biome_manager.set_destruction_manager(destruction_manager)
	update_streaming(loaded_chunks.is_empty())

func _process(delta: float) -> void:
	if not target_node or not is_instance_valid(target_node):
		return

	var p_pos: Vector3 = target_node.global_position
	var p_dir: Vector3 = p_pos.normalized()

	# Periodically refresh streaming queue as vehicle travels across the globe
	if not _has_streamed_once or p_pos.distance_squared_to(_last_stream_pos) > 150.0 * 150.0:
		update_streaming(false)

	# 1. Process chunk, vegetation, and sub-tile generation queues under unified 2.8ms frame budget
	var work_start_us: int = Time.get_ticks_usec()
	if _defer_bg_streaming_ticks > 0:
		_defer_bg_streaming_ticks -= 1
	else:
		_process_generation_queue()
		if (Time.get_ticks_usec() - work_start_us) < 2000:
			_process_veg_upgrade_queue()
		_process_subtile_worker_queue()
		if (Time.get_ticks_usec() - work_start_us) < 2800:
			_process_subtile_preparing_queue(p_pos, work_start_us)

	# 2. Consume destruction dirty notifications and apply budgeted updates
	_pull_destruction_dirty_updates()
	_process_budgeted_deform_updates(delta, p_pos, work_start_us)

	# 3. Dynamic proximity collision, vegetation LOD, sub-tile LOD, horizon culling & far unloading
	var col_dist_sq: float = collision_distance * collision_distance
	var veg_dist_sq: float = vegetation_distance * vegetation_distance
	var veg_unload_sq: float = vegetation_unload_distance * vegetation_unload_distance
	var cull_dist_sq: float = horizon_cull_distance * horizon_cull_distance
	var unload_dist_sq: float = unload_distance * unload_distance
	var detail_dist_sq: float = detail_distance * detail_distance
	var subtile_unload_sq: float = subtile_unload_distance * subtile_unload_distance

	_lod_refresh_accum += delta
	var do_subtile_lod_pass: bool = (_lod_refresh_accum >= 0.08)
	if do_subtile_lod_pass:
		_lod_refresh_accum = 0.0

	var to_unload: Array[Vector3i] = []
	var water_cull_sq: float = 650.0 * 650.0
	for key in loaded_chunks.keys():
		var ch: TerrainChunkClass = loaded_chunks[key]
		var d_sq: float = ch.chunk_center_world.distance_squared_to(p_pos)

		if d_sq > unload_dist_sq:
			to_unload.append(key)
			continue

		# Sub-tile high-res LOD activation / deactivation
		if d_sq <= detail_dist_sq:
			if ch.lod_mode != TerrainChunkClass.LODMode.SUBTILED:
				_request_chunk_subtile_expansion(key, ch, p_pos)
			elif do_subtile_lod_pass:
				_update_chunk_subtiles_lod(key, ch, p_pos)
		elif d_sq > subtile_unload_sq and (ch.lod_mode == TerrainChunkClass.LODMode.SUBTILED or _preparing_subtile_chunks.has(key)):
			_preparing_subtile_chunks.erase(key)
			ch.free_subtiles()
			var max_d: float = destruction_manager.get_macro_chunk_max_delta(ch.face_index, ch.chunk_cx, ch.chunk_cy) if destruction_manager else 0.0
			ch.lod_mode = TerrainChunkClass.LODMode.MACRO_MEDIUM if max_d > 0.2 else TerrainChunkClass.LODMode.MACRO_COARSE

		# Collision LOD (for macro mode; sub-tiled chunks manage fine per-tile collision directly)
		if ch.lod_mode != TerrainChunkClass.LODMode.SUBTILED:
			if d_sq <= col_dist_sq:
				if not ch.has_collision():
					ch.build_collision()
			else:
				if ch.has_collision():
					ch.remove_collision()

		# Vegetation LOD upgrade / unload
		if d_sq <= veg_dist_sq:
			if not ch.has_vegetation and not veg_active_coords.has(key) and veg_active_tasks.size() < 2:
				if not ch.cached_verts.is_empty():
					var snap_v: PackedByteArray = PackedByteArray()
					if destruction_manager:
						var s_dict: Dictionary = destruction_manager.get_chunk_snapshot(ch.face_index, ch.chunk_cx, ch.chunk_cy)
						snap_v = s_dict.get("destroyed_veg_bits", PackedByteArray())
					var vtask := VegUpgradeWorkerTask.new(key, chunks_per_face, ch.subdivisions, biome_manager, ch.cached_verts, ch.cached_normals, snap_v)
					veg_active_coords[key] = true
					var vtid: int = WorkerThreadPool.add_task(vtask.run)
					veg_active_tasks[vtid] = vtask
		elif d_sq > veg_unload_sq:
			if ch.has_vegetation:
				ch.clear_vegetation_keep_landmarks()

		# Horizon culling & chunk water culling beyond 650m (GlobalOceanSphere covers horizon)
		var is_vis: bool = (d_sq <= cull_dist_sq)
		ch.visible = is_vis
		if ch.water_mesh_instance:
			ch.water_mesh_instance.visible = (ch.has_water_surface and is_vis and d_sq <= water_cull_sq)

	for ukey in to_unload:
		_preparing_subtile_chunks.erase(ukey)
		var uch: TerrainChunkClass = loaded_chunks[ukey]
		uch.clear()
		uch.queue_free()
		loaded_chunks.erase(ukey)

	# 4. Stream Cities & Villages with Destructible Buildings
	if settlement_manager:
		settlement_manager.update_streaming(p_pos, false)

	# 4b. Update Lush Grass System, lazy multi-day trail regrowth, and budgeted GPU trail uploads
	var now_day: float = get_current_world_day()
	var is_raining: bool = _is_rain_active()
	var rain_mult: float = grass_trail_manager.rain_growth_multiplier if (grass_trail_manager and is_raining) else 1.0
	if lush_grass_system:
		lush_grass_system.update_frame(delta, p_pos, now_day, rain_mult)
		if grass_trail_manager:
			grass_trail_manager.tick_visible_regrowth(delta, lush_grass_system.get_active_tile_keys(), now_day, is_raining)
	_flush_dirty_grass_trail_textures(now_day, rain_mult, 4)

	# 5. Incremental disk persistence (amortized, zero frame spikes)
	if destruction_manager and destruction_manager.persistence_enabled:
		_autosave_accum += delta
		if _autosave_accum >= 1.5:
			_autosave_accum = 0.0
			destruction_manager.set_world_day(now_day)
			destruction_manager.save_dirty_chunks(2)
			if grass_trail_manager and grass_trail_manager.persistence_enabled:
				grass_trail_manager.save_dirty_chunks(2)
	if ecosystem_persistence_ref != null and ecosystem_sim_ref != null and ecosystem_sim_ref.is_dirty():
		_eco_save_accum += delta
		if _eco_save_accum >= 15.0:
			_eco_save_accum = 0.0
			ecosystem_sim_ref.clear_dirty()
			ecosystem_persistence_ref.save_async(ecosystem_sim_ref)

	# 5. Biome notification check (throttled to 4 Hz or >3m move)
	_biome_check_accum += delta
	if last_reported_biome == -1 or _biome_check_accum >= 0.25 or p_pos.distance_squared_to(_last_biome_query_pos) > 9.0:
		_biome_check_accum = 0.0
		_last_biome_query_pos = p_pos
		var current_biome_type: int = biome_manager.get_primary_biome_3d(p_dir)
		if current_biome_type != last_reported_biome:
			last_reported_biome = current_biome_type
			var info: Dictionary = biome_manager.get_biome_info_3d(p_dir)
			biome_changed.emit(info["name"], info["weights"])

## Prepares and prioritizes Cube-Sphere chunks within horizon distance
func update_streaming(immediate: bool = false) -> void:
	if not is_inside_tree() or not target_node:
		return

	var p_pos: Vector3 = target_node.global_position
	var p_dir: Vector3 = p_pos.normalized()
	_last_stream_pos = p_pos
	_has_streamed_once = true

	var max_chord_dist: float = horizon_cull_distance + 350.0
	var min_dot: float = 1.0 - (max_chord_dist * max_chord_dist) / (2.0 * BiomeManagerClass.PLANET_RADIUS * BiomeManagerClass.PLANET_RADIUS)
	var u_step: float = 2.0 / float(chunks_per_face)

	var candidates: Array[Dictionary] = []
	for f in range(6):
		for cy in range(chunks_per_face):
			for cx in range(chunks_per_face):
				var key := Vector3i(f, cx, cy)
				if loaded_chunks.has(key) or active_coords.has(key):
					continue
				var c_dir: Vector3 = TerrainChunkClass.get_cube_point(f, -1.0 + (float(cx) + 0.5) * u_step, -1.0 + (float(cy) + 0.5) * u_step).normalized()
				var d_dot: float = c_dir.dot(p_dir)
				if d_dot >= min_dot:
					candidates.append({"key": key, "dot": d_dot})

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["dot"] > b["dot"]
	)

	generation_queue.clear()
	for entry in candidates:
		generation_queue.append(entry["key"])

	if immediate:
		var immediate_limit: int = 16
		var count: int = 0
		while not generation_queue.is_empty() and count < immediate_limit:
			var c: Vector3i = generation_queue.pop_front()
			_generate_chunk_immediate(c)
			count += 1

		# Expand nearest macro chunk(s) & ensure nearby vegetation immediately so local ground & props are ready at frame 1
		for key in loaded_chunks.keys():
			var ch: TerrainChunkClass = loaded_chunks[key]
			var d_imm: float = ch.chunk_center_world.distance_to(p_pos)
			if d_imm <= 210.0 and not ch.subtiles_visible:
				_expand_chunk_subtiles_immediate(key, ch, p_pos)
			if d_imm <= minf(vegetation_distance, 340.0) and not ch.has_vegetation and not ch.cached_verts.is_empty():
				var snap_v := PackedByteArray()
				if destruction_manager:
					var s_dict: Dictionary = destruction_manager.get_chunk_snapshot(ch.face_index, ch.chunk_cx, ch.chunk_cy)
					snap_v = s_dict.get("destroyed_veg_bits", PackedByteArray())
				var vdata := VegetationSpawnerClass.build_vegetation_data_spherical(
					ch.face_index, ch.chunk_cx, ch.chunk_cy, chunks_per_face, biome_manager, ch.cached_verts, ch.cached_normals, ch.subdivisions, false, snap_v
				)
				ch.apply_vegetation_only(vdata)
		if settlement_manager:
			settlement_manager.update_streaming(p_pos, true)
		if lush_grass_system:
			lush_grass_system.force_reconcile(p_pos, true)

func _macro_subs_for_chunk(coord: Vector3i, _dist_est: float) -> int:
	if destruction_manager and destruction_manager.get_macro_chunk_max_delta(coord.x, coord.y, coord.z) > 0.2:
		return 48
	return chunk_subdivisions

func _process_generation_queue() -> void:
	var done_ids: Array = []
	for tid in active_tasks.keys():
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
			var task: SphericalChunkWorkerTask = active_tasks[tid]
			done_ids.append(tid)
			var key := Vector3i(task.face, task.cx, task.cy)
			active_coords.erase(key)
			if task.is_macro_rebuild or not loaded_chunks.has(key):
				completed_queue.append(task)

	for tid in done_ids:
		active_tasks.erase(tid)

	var commits: int = 0
	while not completed_queue.is_empty() and commits < max_chunks_per_frame:
		var task: SphericalChunkWorkerTask = completed_queue.pop_front()
		var key := Vector3i(task.face, task.cx, task.cy)
		if task.is_macro_rebuild:
			var rch: TerrainChunkClass = loaded_chunks.get(key, null)
			if rch != null and rch.lod_mode != TerrainChunkClass.LODMode.SUBTILED:
				rch.apply_macro_mesh_only(task.result_data, rch.has_collision())
			commits += 1
		elif not loaded_chunks.has(key):
			_commit_chunk(key, task.result_data, task.need_col)
			commits += 1

	var p_pos: Vector3 = target_node.global_position if (target_node and is_instance_valid(target_node)) else Vector3.ZERO
	var u_step: float = 2.0 / float(chunks_per_face)
	while active_tasks.size() < max_concurrent_workers and not generation_queue.is_empty():
		var coord: Vector3i = generation_queue.pop_front()
		if not loaded_chunks.has(coord) and not active_coords.has(coord):
			var center_dir: Vector3 = TerrainChunkClass.get_cube_point(coord.x, -1.0 + (float(coord.y) + 0.5) * u_step, -1.0 + (float(coord.z) + 0.5) * u_step).normalized()
			var est_pos: Vector3 = center_dir * BiomeManagerClass.PLANET_RADIUS
			var dist_est: float = est_pos.distance_to(p_pos)
			var need_col: bool = (dist_est <= collision_distance)
			# Defer async vegetation instantiation to VegUpgradeWorkerTask so chunk commits stay fast
			var need_veg: bool = false
			var subs: int = _macro_subs_for_chunk(coord, dist_est)
			var snap: Dictionary = destruction_manager.get_chunk_snapshot(coord.x, coord.y, coord.z) if destruction_manager else {}
			var task := SphericalChunkWorkerTask.new(coord.x, coord.y, coord.z, chunks_per_face, subs, biome_manager, need_col, need_veg, snap)
			active_coords[coord] = true
			var tid: int = WorkerThreadPool.add_task(task.run)
			active_tasks[tid] = task

func _process_veg_upgrade_queue() -> void:
	var done_ids: Array = []
	for tid in veg_active_tasks.keys():
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
			var task: VegUpgradeWorkerTask = veg_active_tasks[tid]
			done_ids.append(tid)
			veg_active_coords.erase(task.key)
			veg_completed_queue.append(task)
	for tid in done_ids:
		veg_active_tasks.erase(tid)

	var applied: int = 0
	while not veg_completed_queue.is_empty() and applied < 1:
		var task: VegUpgradeWorkerTask = veg_completed_queue.pop_front()
		if loaded_chunks.has(task.key):
			var ch: TerrainChunkClass = loaded_chunks[task.key]
			ch.apply_vegetation_only(task.veg_data)
		applied += 1

func _desired_subtile_subs(dist: float, has_deform: bool) -> int:
	if has_deform or dist <= subtile_high_distance:
		return 48
	if dist <= subtile_mid_distance:
		return 24
	if dist <= 200.0:
		return 12
	return 6

func _request_chunk_subtile_expansion(key: Vector3i, ch: TerrainChunkClass, focus_pos: Vector3) -> void:
	if subtile_active_chunks.has(key) or _preparing_subtile_chunks.has(key):
		return
	# Throttle sub-tile worker tasks so horizon macro-chunk streaming is never starved
	if subtile_active_tasks.size() >= 2 or generation_queue.size() > 16:
		return
	subtile_active_chunks[key] = true
	var snap: Dictionary = destruction_manager.get_chunk_snapshot(key.x, key.y, key.z) if destruction_manager else {}
	var st_snap: Dictionary = snap.get("subtiles", {})

	# Dispatch 2 half-chunk batches (32 subtiles each) to keep WorkerThreadPool balanced
	for hy in range(2):
		var list: Array[Vector3i] = []
		for sy in range(hy * 4, hy * 4 + 4):
			for sx in range(8):
				var d: float = ch.get_subtile_center_approx(sx, sy).distance_to(focus_pos)
				var has_def: bool = st_snap.has(Vector2i(sx, sy))
				var base_s: int = _desired_subtile_subs(d, has_def)
				list.append(Vector3i(sx, sy, base_s))
		var task := SubTileBatchWorkerTask.new(key, chunks_per_face, biome_manager, list)
		var tid: int = WorkerThreadPool.add_task(task.run)
		subtile_active_tasks[tid] = task

func _expand_chunk_subtiles_immediate(key: Vector3i, ch: TerrainChunkClass, focus_pos: Vector3) -> void:
	var snap: Dictionary = destruction_manager.get_chunk_snapshot(key.x, key.y, key.z) if destruction_manager else {}
	var st_snap: Dictionary = snap.get("subtiles", {})
	for sy in range(TerrainChunkClass.SUBTILES_PER_SIDE):
		for sx in range(TerrainChunkClass.SUBTILES_PER_SIDE):
			var d: float = ch.get_subtile_center_approx(sx, sy).distance_to(focus_pos)
			var has_def: bool = st_snap.has(Vector2i(sx, sy))
			var base_s: int = _desired_subtile_subs(d, has_def)
			var bdata: Dictionary = TerrainChunkClass.build_subtile_base_data(
				key.x, key.y, key.z, sx, sy, chunks_per_face, biome_manager, base_s
			)
			ch.apply_subtile_base_data(bdata)
	ch.set_subtiled_visible(true)
	_rebuild_all_subtiles_for_chunk(key, ch, focus_pos)

func _process_subtile_worker_queue() -> void:
	var done_ids: Array = []
	for tid in subtile_active_tasks.keys():
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
			var task: SubTileBatchWorkerTask = subtile_active_tasks[tid]
			done_ids.append(tid)
			subtile_completed_queue.append(task)
	for tid in done_ids:
		subtile_active_tasks.erase(tid)

	var applied_batches: int = 0
	var focus_pos: Vector3 = target_node.global_position if (target_node and is_instance_valid(target_node)) else Vector3.ZERO
	while not subtile_completed_queue.is_empty() and applied_batches < 2:
		var task: SubTileBatchWorkerTask = subtile_completed_queue.pop_front()
		if loaded_chunks.has(task.key):
			var ch: TerrainChunkClass = loaded_chunks[task.key]
			for res in task.results:
				ch.apply_subtile_base_data(res)
				var tk := Vector4i(task.key.x, task.key.y, task.key.z, int(res["sx"]) * 8 + int(res["sy"]))
				subtile_active_tiles.erase(tk)
				if ch.subtiles_visible:
					_pending_mesh_tiles[tk] = true
			if not ch.subtiles_visible and not _preparing_subtile_chunks.has(task.key) and ch.has_all_subtiles_ready():
				subtile_active_chunks.erase(task.key)
				if ch.chunk_center_world.distance_to(focus_pos) <= subtile_unload_distance:
					_plan_chunk_subtile_lods(task.key, ch, focus_pos)
					_preparing_subtile_chunks[task.key] = 0
				else:
					ch.free_subtiles()
		else:
			subtile_active_chunks.erase(task.key)
			_preparing_subtile_chunks.erase(task.key)
		applied_batches += 1

## Builds async subtile meshes (<= 1 high-res or <= 2 mid/low per frame) and BVH colliders (<= 1/frame) closest to focus_pos first
## while keeping macro mesh & collision active so driving never hits a multi-collider stall or missing underfoot collider.
func _process_subtile_preparing_queue(focus_pos: Vector3, work_start_us: int = 0) -> void:
	if _preparing_subtile_chunks.is_empty():
		return
	if work_start_us == 0:
		work_start_us = Time.get_ticks_usec()
	var budget_us: int = 2800
	var mesh_budget: int = 2
	var col_budget: int = 1
	var ran_any: bool = false
	var checked_keys: Dictionary = {}
	while mesh_budget > 0 and checked_keys.size() < _preparing_subtile_chunks.size():
		if ran_any and (Time.get_ticks_usec() - work_start_us) >= budget_us:
			break
		var key: Vector3i = Vector3i(-1, -1, -1)
		var best_d_sq: float = 1e30
		for k in _preparing_subtile_chunks.keys():
			if checked_keys.has(k):
				continue
			var chk_c: TerrainChunkClass = loaded_chunks.get(k, null)
			var c_d_sq: float = chk_c.chunk_center_world.distance_squared_to(focus_pos) if chk_c != null else 1e18
			if c_d_sq < best_d_sq:
				best_d_sq = c_d_sq
				key = k
		if key.x == -1:
			break
		checked_keys[key] = true
		var ch: TerrainChunkClass = loaded_chunks.get(key, null)
		if ch == null or ch.subtiles_visible:
			_preparing_subtile_chunks.erase(key)
			continue
		if ch.chunk_center_world.distance_to(focus_pos) > subtile_unload_distance:
			_preparing_subtile_chunks.erase(key)
			ch.free_subtiles()
			continue
		var entry = _preparing_subtile_chunks[key]
		var pending_arr: Array[int]
		if entry is Dictionary and entry.has("pending"):
			pending_arr = entry["pending"]
		else:
			var indices: Array[int] = []
			for i in range(64):
				indices.append(i)
			indices.sort_custom(func(a: int, b: int) -> bool:
				var sta: TerrainChunkClass.SubTileData = ch.subtiles.get(Vector2i(a % 8, a / 8), null)
				var stb: TerrainChunkClass.SubTileData = ch.subtiles.get(Vector2i(b % 8, b / 8), null)
				var da: float = sta.center_world.distance_squared_to(focus_pos) if sta != null else 1e18
				var db: float = stb.center_world.distance_squared_to(focus_pos) if stb != null else 1e18
				return da < db
			)
			var start_cur: int = int(entry) if not (entry is Dictionary) else int(entry.get("cursor", 0))
			pending_arr = indices.slice(start_cur)
		var idx: int = 0
		var time_exceeded: bool = false
		while idx < pending_arr.size() and mesh_budget > 0:
			if ran_any and (Time.get_ticks_usec() - work_start_us) >= budget_us:
				time_exceeded = true
				break
			var tile_idx: int = pending_arr[idx]
			var sx: int = tile_idx % 8
			var sy: int = tile_idx / 8
			var st: TerrainChunkClass.SubTileData = ch.subtiles.get(Vector2i(sx, sy), null)
			if st == null or not st.base_ready:
				pending_arr.remove_at(idx)
				continue
			var d: float = st.center_world.distance_to(focus_pos)
			var need_col: bool = (d <= subtile_collision_distance)
			if need_col and col_budget <= 0:
				idx += 1
				continue
			var snap: Dictionary = destruction_manager.get_subtile_snapshot(key.x, key.y, key.z, sx, sy) if destruction_manager else {}
			var target_s: int = _desired_subtile_subs(d, not snap.is_empty())
			var edge_segs: Vector4i = _get_subtile_edge_segs(key.x, key.y, key.z, sx, sy)
			ch.rebuild_subtile(sx, sy, target_s, edge_segs, snap, need_col, not snap.is_empty(), true)
			_bind_existing_trail_to_subtile(ch, key.x, key.y, key.z, sx, sy)
			mesh_budget -= (2 if target_s >= 48 else 1)
			ran_any = true
			if need_col:
				col_budget -= 1
			pending_arr.remove_at(idx)
		if pending_arr.is_empty():
			_preparing_subtile_chunks.erase(key)
			ch.set_subtiled_visible(true)
			_mark_chunk_border_neighbors_dirty(key)
		else:
			_preparing_subtile_chunks[key] = {"pending": pending_arr}
		if time_exceeded:
			break

func _plan_chunk_subtile_lods(key: Vector3i, ch: TerrainChunkClass, focus_pos: Vector3) -> void:
	for sy in range(8):
		for sx in range(8):
			var st: TerrainChunkClass.SubTileData = ch.subtiles.get(Vector2i(sx, sy), null)
			if st == null or not st.base_ready:
				continue
			var d: float = st.center_world.distance_to(focus_pos)
			var snap: Dictionary = destruction_manager.get_subtile_snapshot(key.x, key.y, key.z, sx, sy) if destruction_manager else {}
			var target_s: int = mini(_desired_subtile_subs(d, not snap.is_empty()), st.base_subs)
			st.planned_subs = maxi(6, target_s)

func _rebuild_all_subtiles_for_chunk(key: Vector3i, ch: TerrainChunkClass, focus_pos: Vector3) -> void:
	_plan_chunk_subtile_lods(key, ch, focus_pos)
	for sy in range(8):
		for sx in range(8):
			var st: TerrainChunkClass.SubTileData = ch.subtiles.get(Vector2i(sx, sy), null)
			if st == null or not st.base_ready:
				continue
			var d: float = st.center_world.distance_to(focus_pos)
			var snap: Dictionary = destruction_manager.get_subtile_snapshot(key.x, key.y, key.z, sx, sy) if destruction_manager else {}
			var target_s: int = _desired_subtile_subs(d, not snap.is_empty())
			var edge_segs: Vector4i = _get_subtile_edge_segs(key.x, key.y, key.z, sx, sy)
			var need_col: bool = (d <= subtile_collision_distance)
			ch.rebuild_subtile(sx, sy, target_s, edge_segs, snap, need_col, not snap.is_empty(), true)
			_bind_existing_trail_to_subtile(ch, key.x, key.y, key.z, sx, sy)
	# Re-stitch adjacent macro/subtiled chunks along shared borders
	_mark_chunk_border_neighbors_dirty(key)

func _update_chunk_subtiles_lod(key: Vector3i, ch: TerrainChunkClass, focus_pos: Vector3) -> void:
	var upgrades: Array[Vector3i] = []
	for sy in range(8):
		for sx in range(8):
			var st: TerrainChunkClass.SubTileData = ch.subtiles.get(Vector2i(sx, sy), null)
			if st == null or not st.base_ready:
				continue
			var d: float = st.center_world.distance_to(focus_pos)
			var target_s: int = _desired_subtile_subs(d, st.deform_mat != null)
			var tk := Vector4i(key.x, key.y, key.z, sx * 8 + sy)
			var eff_t: int = mini(target_s, st.base_subs)
			st.planned_subs = maxi(6, eff_t)
			if target_s > st.base_subs and not subtile_active_tiles.has(tk) and subtile_active_tasks.size() < 3:
				upgrades.append(Vector3i(sx, sy, target_s))
				subtile_active_tiles[tk] = true
			elif st.current_subs != eff_t:
				_pending_mesh_tiles[tk] = true
				for dn in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
					var nb: Dictionary = _get_neighbor_tile_coord(key.x, key.y, key.z, sx, sy, dn.x, dn.y)
					var nb_k := Vector3i(int(nb["face"]), int(nb["cx"]), int(nb["cy"]))
					var nb_ch: TerrainChunkClass = loaded_chunks.get(nb_k, null)
					if nb_ch != null and nb_ch.subtiles_visible:
						_pending_mesh_tiles[Vector4i(nb_k.x, nb_k.y, nb_k.z, int(nb["sx"]) * 8 + int(nb["sy"]))] = true
			var want_col: bool = (d <= subtile_collision_distance)
			if want_col != st.col_active:
				_pending_col_tiles[tk] = true

	if not upgrades.is_empty():
		var task := SubTileBatchWorkerTask.new(key, chunks_per_face, biome_manager, upgrades)
		var tid: int = WorkerThreadPool.add_task(task.run)
		subtile_active_tasks[tid] = task

func _get_neighbor_tile_coord(f_idx: int, cx: int, cy: int, sx: int, sy: int, dx: int, dy: int) -> Dictionary:
	var tx: int = cx * 8 + sx + dx
	var ty: int = cy * 8 + sy + dy
	if tx >= 0 and tx < 128 and ty >= 0 and ty < 128:
		return {"face": f_idx, "cx": tx / 8, "cy": ty / 8, "sx": tx % 8, "sy": ty % 8}
	var c_span: float = 2.0 / float(chunks_per_face)
	var t_span: float = c_span / 8.0
	var u_mid: float = -1.0 + float(cx) * c_span + (float(sx) + 0.5 + float(dx) * 0.55) * t_span
	var v_mid: float = -1.0 + float(cy) * c_span + (float(sy) + 0.5 + float(dy) * 0.55) * t_span
	var n_dir: Vector3 = TerrainChunkClass.get_cube_point(f_idx, u_mid, v_mid).normalized()
	var proj: Dictionary = PlanetDestructionClass.project_dir_to_cube_face(n_dir)
	var tc: Dictionary = PlanetDestructionClass.uv_to_tile_coords(float(proj["u"]), float(proj["v"]))
	return {"face": int(proj["face"]), "cx": int(tc["cx"]), "cy": int(tc["cy"]), "sx": int(tc["sx"]), "sy": int(tc["sy"])}

func _get_subtile_edge_segs(f_idx: int, cx: int, cy: int, sx: int, sy: int) -> Vector4i:
	var dirs: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]
	var segs: Array[int] = [48, 48, 48, 48]
	for i in range(4):
		var n: Dictionary = _get_neighbor_tile_coord(f_idx, cx, cy, sx, sy, dirs[i].x, dirs[i].y)
		var n_key := Vector3i(int(n["face"]), int(n["cx"]), int(n["cy"]))
		var n_ch: TerrainChunkClass = loaded_chunks.get(n_key, null)
		if n_ch != null:
			segs[i] = n_ch.get_subtile_edge_segs(int(n["sx"]), int(n["sy"]), n_ch.subtiles_visible or _preparing_subtile_chunks.has(n_key))
		else:
			segs[i] = 3
	return Vector4i(segs[0], segs[1], segs[2], segs[3])

func _mark_chunk_border_neighbors_dirty(key: Vector3i) -> void:
	for s_i in range(8):
		for d in [
			[0, s_i, -1, 0],
			[7, s_i, 1, 0],
			[s_i, 0, 0, -1],
			[s_i, 7, 0, 1]
		]:
			var n: Dictionary = _get_neighbor_tile_coord(key.x, key.y, key.z, d[0], d[1], d[2], d[3])
			var n_key := Vector3i(int(n["face"]), int(n["cx"]), int(n["cy"]))
			var n_ch: TerrainChunkClass = loaded_chunks.get(n_key, null)
			if n_ch != null and n_ch.subtiles_visible:
				_pending_mesh_tiles[Vector4i(n_key.x, n_key.y, n_key.z, int(n["sx"]) * 8 + int(n["sy"]))] = true

func _pull_destruction_dirty_updates() -> void:
	if not destruction_manager:
		return
	var dirty: Dictionary = destruction_manager.consume_dirty_updates()
	for tk in dirty["tex"]:
		_pending_tex_tiles[tk] = true
	for tk in dirty["mesh"]:
		_pending_mesh_tiles[tk] = true
	for tk in dirty["col"]:
		_pending_col_tiles[tk] = true
	for ck in dirty["macro"]:
		_pending_macro_rebuilds[ck] = true

func _process_budgeted_deform_updates(delta: float, focus_pos: Vector3, work_start_us: int = 0) -> void:
	var budget_us: int = 2800
	if work_start_us == 0:
		work_start_us = Time.get_ticks_usec()
	# 1. Texture updates (<= 4 per frame, respects work budget)
	if not _pending_tex_tiles.is_empty() and (Time.get_ticks_usec() - work_start_us) < budget_us:
		var t_count: int = 0
		var t_keys: Array = _pending_tex_tiles.keys()
		for tk in t_keys:
			if t_count >= 4 or (t_count >= 1 and (Time.get_ticks_usec() - work_start_us) >= budget_us):
				break
			_pending_tex_tiles.erase(tk)
			var c_key := Vector3i(tk.x, tk.y, tk.z)
			var ch: TerrainChunkClass = loaded_chunks.get(c_key, null)
			if ch != null and ch.subtiles_visible:
				var sx: int = tk.w / 8
				var sy: int = tk.w % 8
				var snap: Dictionary = destruction_manager.get_subtile_snapshot(tk.x, tk.y, tk.z, sx, sy)
				var st: TerrainChunkClass.SubTileData = ch.subtiles.get(Vector2i(sx, sy), null)
				if st != null and st.base_ready:
					var edge_segs: Vector4i = _get_subtile_edge_segs(tk.x, tk.y, tk.z, sx, sy)
					ch.rebuild_subtile(sx, sy, st.current_subs if st.current_subs > 0 else st.base_subs, edge_segs, snap, st.col_active, true, false)
			t_count += 1

	# 2. Visual mesh updates (up to 2 per frame within 2.8ms work budget so LOD/border re-stitches finish promptly without spikes)
	if not _pending_mesh_tiles.is_empty() and (Time.get_ticks_usec() - work_start_us) < budget_us:
		var m_count: int = 0
		var m_keys: Array = _pending_mesh_tiles.keys()
		for tk in m_keys:
			if m_count >= 2 or (m_count >= 1 and (Time.get_ticks_usec() - work_start_us) >= budget_us):
				break
			_pending_mesh_tiles.erase(tk)
			var c_key := Vector3i(tk.x, tk.y, tk.z)
			var ch: TerrainChunkClass = loaded_chunks.get(c_key, null)
			if ch != null and ch.subtiles_visible:
				var sx: int = tk.w / 8
				var sy: int = tk.w % 8
				var st: TerrainChunkClass.SubTileData = ch.subtiles.get(Vector2i(sx, sy), null)
				if st != null and st.base_ready:
					var d: float = st.center_world.distance_to(focus_pos)
					var snap: Dictionary = destruction_manager.get_subtile_snapshot(tk.x, tk.y, tk.z, sx, sy)
					var target_s: int = _desired_subtile_subs(d, not snap.is_empty())
					if target_s > st.base_subs and not subtile_active_tiles.has(tk) and subtile_active_tasks.size() < 2:
						subtile_active_tiles[tk] = true
						var utask := SubTileBatchWorkerTask.new(c_key, chunks_per_face, biome_manager, [Vector3i(sx, sy, target_s)])
						var utid: int = WorkerThreadPool.add_task(utask.run)
						subtile_active_tasks[utid] = utask
						continue
					var edge_segs: Vector4i = _get_subtile_edge_segs(tk.x, tk.y, tk.z, sx, sy)
					var want_col: bool = (d <= subtile_collision_distance)
					var prev_s: int = st.current_subs
					ch.rebuild_subtile(sx, sy, target_s, edge_segs, snap, want_col, false, true, false)
					if st.current_subs != prev_s:
						for dn in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
							var nb: Dictionary = _get_neighbor_tile_coord(tk.x, tk.y, tk.z, sx, sy, dn.x, dn.y)
							var nb_k := Vector3i(int(nb["face"]), int(nb["cx"]), int(nb["cy"]))
							var nb_ch: TerrainChunkClass = loaded_chunks.get(nb_k, null)
							if nb_ch != null and nb_ch.subtiles_visible:
								_pending_mesh_tiles[Vector4i(nb_k.x, nb_k.y, nb_k.z, int(nb["sx"]) * 8 + int(nb["sy"]))] = true
			m_count += 1

	# 3. Physics collider updates prioritized by closest distance to player/vehicle
	_col_update_accum += delta
	if _col_update_accum >= 0.02 and not _pending_col_tiles.is_empty() and (Time.get_ticks_usec() - work_start_us) < budget_us:
		_col_update_accum = 0.0
		var best_tk: Vector4i = Vector4i.ZERO
		var best_d_sq: float = 1e20
		var has_best: bool = false
		for cand_tk in _pending_col_tiles.keys():
			var c_chk: TerrainChunkClass = loaded_chunks.get(Vector3i(cand_tk.x, cand_tk.y, cand_tk.z), null)
			if c_chk == null:
				_pending_col_tiles.erase(cand_tk)
				continue
			var cst: TerrainChunkClass.SubTileData = c_chk.subtiles.get(Vector2i(cand_tk.w / 8, cand_tk.w % 8), null)
			if cst == null:
				_pending_col_tiles.erase(cand_tk)
				continue
			var d_sq_c: float = cst.center_world.distance_squared_to(focus_pos)
			if d_sq_c < best_d_sq:
				best_d_sq = d_sq_c
				best_tk = cand_tk
				has_best = true
		if has_best:
			_pending_col_tiles.erase(best_tk)
			var c_key := Vector3i(best_tk.x, best_tk.y, best_tk.z)
			var ch: TerrainChunkClass = loaded_chunks.get(c_key, null)
			if ch != null and ch.subtiles_visible:
				var sx: int = best_tk.w / 8
				var sy: int = best_tk.w % 8
				var st: TerrainChunkClass.SubTileData = ch.subtiles.get(Vector2i(sx, sy), null)
				if st != null and st.base_ready:
					var d: float = st.center_world.distance_to(focus_pos)
					var want_col: bool = (d <= subtile_collision_distance)
					var snap: Dictionary = destruction_manager.get_subtile_snapshot(best_tk.x, best_tk.y, best_tk.z, sx, sy)
					var edge_segs: Vector4i = _get_subtile_edge_segs(best_tk.x, best_tk.y, best_tk.z, sx, sy)
					var target_s: int = _desired_subtile_subs(d, not snap.is_empty())
					ch.rebuild_subtile(sx, sy, target_s, edge_segs, snap, want_col, false, false)

	# 4. Distant macro chunk updates (dispatched asynchronously via WorkerThreadPool)
	if not _pending_macro_rebuilds.is_empty() and active_tasks.size() < max_concurrent_workers + 1:
		var mk_list: Array = _pending_macro_rebuilds.keys()
		var c_key: Vector3i = mk_list[0]
		_pending_macro_rebuilds.erase(c_key)
		var ch: TerrainChunkClass = loaded_chunks.get(c_key, null)
		if ch != null and ch.lod_mode != TerrainChunkClass.LODMode.SUBTILED and not active_coords.has(c_key):
			var snap_m: Dictionary = destruction_manager.get_chunk_snapshot(c_key.x, c_key.y, c_key.z) if destruction_manager else {}
			var target_subs_m: int = 36 if (destruction_manager and destruction_manager.get_macro_chunk_max_delta(c_key.x, c_key.y, c_key.z) > 0.2) else ch.subdivisions
			var mtask := SphericalChunkWorkerTask.new(c_key.x, c_key.y, c_key.z, chunks_per_face, target_subs_m, biome_manager, ch.has_collision(), false, snap_m, true)
			active_coords[c_key] = true
			var mtid: int = WorkerThreadPool.add_task(mtask.run)
			active_tasks[mtid] = mtask

func _rebuild_macro_chunk_now(c_key: Vector3i, ch: TerrainChunkClass) -> void:
	var snap: Dictionary = destruction_manager.get_chunk_snapshot(c_key.x, c_key.y, c_key.z) if destruction_manager else {}
	var target_subs: int = 36 if (destruction_manager and destruction_manager.get_macro_chunk_max_delta(c_key.x, c_key.y, c_key.z) > 0.2) else ch.subdivisions
	var data: Dictionary = TerrainChunkClass.build_chunk_data(c_key.x, c_key.y, c_key.z, chunks_per_face, target_subs, biome_manager, false, false, snap)
	ch.apply_macro_mesh_only(data, ch.has_collision())

## Immediately updates all affected sub-tiles and distant macro-chunks after an explosion or heavy impact.
func apply_immediate_deform_result(deform_res: Dictionary) -> void:
	if deform_res.is_empty() or not destruction_manager:
		return
	_defer_bg_streaming_ticks = 2
	# Clear duplicates from pending queues for tiles we rebuild right now
	var focus_pos: Vector3 = target_node.global_position if (target_node and is_instance_valid(target_node)) else Vector3.ZERO
	var sub_list: Array = deform_res.get("affected_subtiles", []).duplicate()
	var chk_list: Array = deform_res.get("affected_chunks", [])
	if sub_list.size() > 1:
		sub_list.sort_custom(func(a_var, b_var) -> bool:
			var a_tk: Vector4i = a_var
			var b_tk: Vector4i = b_var
			var a_ch: TerrainChunkClass = loaded_chunks.get(Vector3i(a_tk.x, a_tk.y, a_tk.z), null)
			var b_ch: TerrainChunkClass = loaded_chunks.get(Vector3i(b_tk.x, b_tk.y, b_tk.z), null)
			var a_d: float = a_ch.get_subtile_center_approx(a_tk.w / 8, a_tk.w % 8).distance_squared_to(focus_pos) if a_ch != null else 1e30
			var b_d: float = b_ch.get_subtile_center_approx(b_tk.w / 8, b_tk.w % 8).distance_squared_to(focus_pos) if b_ch != null else 1e30
			return a_d < b_d
		)
	var imm_mesh_budget: int = 1
	var col_imm_budget: int = 1

	for tk_var in sub_list:
		var tk: Vector4i = tk_var
		var c_key := Vector3i(tk.x, tk.y, tk.z)
		var ch: TerrainChunkClass = loaded_chunks.get(c_key, null)
		if ch == null:
			_pending_tex_tiles.erase(tk)
			_pending_mesh_tiles.erase(tk)
			_pending_col_tiles.erase(tk)
			continue
		if not ch.subtiles_visible:
			_pending_tex_tiles.erase(tk)
			_pending_mesh_tiles.erase(tk)
			_pending_col_tiles.erase(tk)
			if ch.chunk_center_world.distance_to(focus_pos) <= detail_distance * 1.15:
				_request_chunk_subtile_expansion(c_key, ch, focus_pos)
			continue
		var sx: int = tk.w / 8
		var sy: int = tk.w % 8
		var st: TerrainChunkClass.SubTileData = ch.get_or_create_subtile(sx, sy)
		if not st.base_ready:
			_pending_tex_tiles.erase(tk)
			_pending_mesh_tiles.erase(tk)
			_pending_col_tiles.erase(tk)
			# Not ready yet: queue async worker build instead of stalling main thread
			if not subtile_active_tiles.has(tk) and subtile_active_tasks.size() < 3:
				subtile_active_tiles[tk] = true
				var btask := SubTileBatchWorkerTask.new(c_key, chunks_per_face, biome_manager, [Vector3i(sx, sy, 48)])
				var btid: int = WorkerThreadPool.add_task(btask.run)
				subtile_active_tasks[btid] = btask
			continue
		if st.base_subs < 48 and not subtile_active_tiles.has(tk) and subtile_active_tasks.size() < 3:
			subtile_active_tiles[tk] = true
			var utask_imm := SubTileBatchWorkerTask.new(c_key, chunks_per_face, biome_manager, [Vector3i(sx, sy, 48)])
			var utid_imm: int = WorkerThreadPool.add_task(utask_imm.run)
			subtile_active_tasks[utid_imm] = utask_imm
		var want_col: bool = (st.center_world.distance_to(focus_pos) <= subtile_collision_distance)
		if imm_mesh_budget <= 0:
			_pending_tex_tiles[tk] = true
			_pending_mesh_tiles[tk] = true
			if want_col:
				_pending_col_tiles[tk] = true
			continue
		_pending_tex_tiles.erase(tk)
		_pending_mesh_tiles.erase(tk)
		_pending_col_tiles.erase(tk)
		imm_mesh_budget -= 1
		var imm_subs: int = st.base_subs
		var snap: Dictionary = destruction_manager.get_subtile_snapshot(tk.x, tk.y, tk.z, sx, sy)
		var edge_segs: Vector4i = _get_subtile_edge_segs(tk.x, tk.y, tk.z, sx, sy)
		var build_col_now: bool = want_col and col_imm_budget > 0
		if build_col_now:
			col_imm_budget -= 1
		elif want_col:
			_pending_col_tiles[tk] = true
		ch.rebuild_subtile(sx, sy, imm_subs, edge_segs, snap, build_col_now, true, true)
		# Re-stitch immediate neighbors around the updated tile
		for d in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			var n: Dictionary = _get_neighbor_tile_coord(tk.x, tk.y, tk.z, sx, sy, d.x, d.y)
			var n_key := Vector3i(int(n["face"]), int(n["cx"]), int(n["cy"]))
			var n_ch: TerrainChunkClass = loaded_chunks.get(n_key, null)
			if n_ch != null and n_ch.subtiles_visible:
				_pending_mesh_tiles[Vector4i(n_key.x, n_key.y, n_key.z, int(n["sx"]) * 8 + int(n["sy"]))] = true

	for ck_var in chk_list:
		var ck: Vector3i = ck_var
		var ch: TerrainChunkClass = loaded_chunks.get(ck, null)
		if ch != null and not ch.subtiles_visible:
			_pending_macro_rebuilds[ck] = true

## Destroys trees, rocks, cacti & flora inside blast radius across loaded chunks and returns debris descriptors.
func destroy_vegetation_in_radius(world_pos: Vector3, radius_m: float) -> Array[Dictionary]:
	var all_debris: Array[Dictionary] = []
	for key in loaded_chunks.keys():
		var ch: TerrainChunkClass = loaded_chunks[key]
		if ch.chunk_center_world.distance_to(world_pos) > radius_m + 340.0:
			continue
		if ch.veg_spawner:
			var d_list: Array[Dictionary] = ch.veg_spawner.destroy_cells_in_radius(
				world_pos, radius_m, destruction_manager, ch.face_index, ch.chunk_cx, ch.chunk_cy, biome_manager, destruction_fx_pool_ref
			)
			for item in d_list:
				all_debris.append(item)
	return all_debris

## Destroys a single tree/rock collider slot hit by gunfire or melee axe.
func destroy_vegetation_at_point(world_pos: Vector3, search_rad: float = 2.0) -> Dictionary:
	for key in loaded_chunks.keys():
		var ch: TerrainChunkClass = loaded_chunks[key]
		if ch.chunk_center_world.distance_to(world_pos) > 340.0:
			continue
		if ch.veg_spawner:
			var res: Dictionary = ch.veg_spawner.destroy_slot_near_point(
				world_pos, search_rad, destruction_manager, ch.face_index, ch.chunk_cx, ch.chunk_cy, destruction_fx_pool_ref
			)
			if not res.is_empty():
				return res
	return {}

func _bind_existing_trail_to_subtile(ch: TerrainChunkClass, f_idx: int, cx: int, cy: int, sx: int, sy: int) -> void:
	if grass_trail_manager == null or not grass_trail_manager.has_tile(f_idx, cx, cy, sx, sy):
		return
	var rain_mult: float = grass_trail_manager.rain_growth_multiplier if _is_rain_active() else 1.0
	var rgba: PackedByteArray = grass_trail_manager.get_tile_rgba(f_idx, cx, cy, sx, sy, get_current_world_day(), rain_mult)
	if rgba.size() == GrassTrailManagerClass.TEX_BYTE_LEN:
		ch.apply_subtile_trail_tex(sx, sy, rgba)

func _flush_dirty_grass_trail_textures(now_day: float, rain_mult: float, max_uploads: int) -> void:
	if grass_trail_manager == null:
		return
	var updates: Dictionary = grass_trail_manager.consume_dirty_tex_updates()
	for tk_d in updates["dirty"]:
		_pending_evicted_trail_tiles.erase(tk_d)
		_pending_trail_tex_tiles[tk_d] = true
	for tk_e in updates["evicted"]:
		_pending_trail_tex_tiles.erase(tk_e)
		_pending_evicted_trail_tiles[tk_e] = true

	var done: int = 0
	for tk_ev in _pending_evicted_trail_tiles.keys().duplicate():
		if done >= max_uploads:
			break
		_pending_evicted_trail_tiles.erase(tk_ev)
		var empty_buf := PackedByteArray()
		if lush_grass_system:
			lush_grass_system.apply_trail_tex_update(tk_ev, empty_buf)
		var ech: TerrainChunkClass = loaded_chunks.get(Vector3i(tk_ev.x, tk_ev.y, tk_ev.z), null)
		if ech != null and ech.subtiles_visible:
			ech.apply_subtile_trail_tex(tk_ev.w / 8, tk_ev.w % 8, empty_buf)
		done += 1

	for tk in _pending_trail_tex_tiles.keys().duplicate():
		if done >= max_uploads:
			break
		_pending_trail_tex_tiles.erase(tk)
		var sx: int = tk.w / 8
		var sy: int = tk.w % 8
		var rgba: PackedByteArray = grass_trail_manager.get_tile_rgba(tk.x, tk.y, tk.z, sx, sy, now_day, rain_mult)
		if lush_grass_system:
			lush_grass_system.apply_trail_tex_update(tk, rgba)
		var ch: TerrainChunkClass = loaded_chunks.get(Vector3i(tk.x, tk.y, tk.z), null)
		if ch != null and ch.subtiles_visible:
			ch.apply_subtile_trail_tex(sx, sy, rgba)
		done += 1

## Regenerates the current planet by clearing all deformations and rebuilding loaded chunks cleanly.
func regenerate_current_planet() -> void:
	_wait_all_workers()
	_pending_tex_tiles.clear()
	_pending_mesh_tiles.clear()
	_pending_col_tiles.clear()
	_pending_macro_rebuilds.clear()
	_pending_trail_tex_tiles.clear()
	_pending_evicted_trail_tiles.clear()
	if destruction_manager:
		destruction_manager.clear_all_deformations(biome_manager.world_seed)
	if grass_trail_manager:
		grass_trail_manager.clear_all(biome_manager.world_seed)
	if lush_grass_system:
		lush_grass_system.clear_all()
	if day_night_ref and day_night_ref.has_method("set_world_day"):
		day_night_ref.set_world_day(0.0)
	if settlement_manager:
		settlement_manager.clear_all()

	var p_pos: Vector3 = target_node.global_position if (target_node and is_instance_valid(target_node)) else Vector3.ZERO
	var keys: Array = loaded_chunks.keys()
	for key in keys:
		var ch: TerrainChunkClass = loaded_chunks[key]
		var was_col: bool = ch.has_collision() or ch.subtiles_visible
		var was_veg: bool = ch.has_vegetation
		ch.clear()
		var c_key: Vector3i = key
		var d_est: float = ch.chunk_center_world.distance_to(p_pos)
		var subs: int = _macro_subs_for_chunk(c_key, d_est)
		var data: Dictionary = TerrainChunkClass.build_chunk_data(c_key.x, c_key.y, c_key.z, chunks_per_face, subs, biome_manager, was_veg, true, {})
		ch.apply_chunk_data(data, was_col)
		if ch.chunk_center_world.distance_to(p_pos) <= 225.0:
			_expand_chunk_subtiles_immediate(c_key, ch, p_pos)
		elif ch.chunk_center_world.distance_to(p_pos) <= detail_distance:
			_request_chunk_subtile_expansion(c_key, ch, p_pos)
	if settlement_manager:
		settlement_manager.update_streaming(p_pos, true)
	if lush_grass_system:
		lush_grass_system.force_reconcile(p_pos, true)

## Clears all chunks and regenerates the entire planet with a new random seed.
func reset_world_for_new_seed(new_seed: int) -> void:
	_wait_all_workers()
	generation_queue.clear()
	_pending_tex_tiles.clear()
	_pending_mesh_tiles.clear()
	_pending_col_tiles.clear()
	_pending_macro_rebuilds.clear()
	_pending_trail_tex_tiles.clear()
	_pending_evicted_trail_tiles.clear()
	_has_streamed_once = false
	last_reported_biome = -1
	if settlement_manager:
		settlement_manager.clear_all()

	for key in loaded_chunks.keys():
		var ch: TerrainChunkClass = loaded_chunks[key]
		ch.clear()
		ch.queue_free()
	loaded_chunks.clear()

	if destruction_manager:
		destruction_manager.clear_all_deformations(new_seed)
	if grass_trail_manager:
		grass_trail_manager.clear_all(new_seed)
	if lush_grass_system:
		lush_grass_system.clear_all()
	if day_night_ref and day_night_ref.has_method("set_world_day"):
		day_night_ref.set_world_day(0.0)
	if biome_manager:
		biome_manager.set_seed(new_seed)
		biome_manager.set_destruction_manager(destruction_manager)
		TerrainChunkClass.set_settlement_shader_data(biome_manager.get_settlement_clusters())
	if settlement_manager:
		settlement_manager.biome_manager = biome_manager
		settlement_manager.destruction_manager = destruction_manager

func _commit_chunk(coord: Vector3i, data: Dictionary, need_col: bool) -> void:
	var chunk: TerrainChunkClass = TerrainChunkClass.new(coord.x, coord.y, coord.z, chunks_per_face, int(data.get("subs", chunk_subdivisions)))
	chunk.name = "Chunk_%d_%d_%d" % [coord.x, coord.y, coord.z]
	add_child(chunk)
	chunk.apply_chunk_data(data, need_col)
	loaded_chunks[coord] = chunk
	chunk_loaded.emit(coord)

func _generate_chunk_immediate(coord: Vector3i) -> void:
	var p_pos: Vector3 = target_node.global_position if (target_node and is_instance_valid(target_node)) else Vector3.ZERO
	var u_step: float = 2.0 / float(chunks_per_face)
	var center_dir: Vector3 = TerrainChunkClass.get_cube_point(coord.x, -1.0 + (float(coord.y) + 0.5) * u_step, -1.0 + (float(coord.z) + 0.5) * u_step).normalized()
	var est_pos: Vector3 = center_dir * BiomeManagerClass.PLANET_RADIUS
	var dist_est: float = est_pos.distance_to(p_pos)
	var need_col: bool = (dist_est <= collision_distance)
	var need_veg: bool = (dist_est <= vegetation_distance)
	var subs: int = _macro_subs_for_chunk(coord, dist_est)
	var snap: Dictionary = destruction_manager.get_chunk_snapshot(coord.x, coord.y, coord.z) if destruction_manager else {}

	var data: Dictionary = TerrainChunkClass.build_chunk_data(coord.x, coord.y, coord.z, chunks_per_face, subs, biome_manager, need_veg, true, snap)
	_commit_chunk(coord, data, need_col)

## Query height at world direction / position
func get_height_at(x: float, z: float) -> float:
	return biome_manager.get_height(x, z)

## Query normal at world direction / position
func get_normal_at(x: float, z: float) -> Vector3:
	return biome_manager.get_normal(x, z)
