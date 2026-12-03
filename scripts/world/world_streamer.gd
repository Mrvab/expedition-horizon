class_name WorldStreamer
extends Node3D

## WorldStreamer
## Manages continuous spherical planet streaming on a high-resolution Cube-Sphere.
## Features:
## - 16x16 chunks per face (~295m chunks) x 24 subdivisions = ~12.2m crisp low-poly terrain facets
## - Point gravity Area3D centered at Vector3.ZERO
## - Horizon-radius chunk loading & far-chunk unloading for full planetary circumnavigation
## - Asynchronous background chunk & vegetation generation via WorkerThreadPool
## - Dynamic proximity physics collision & vegetation LOD management

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const TerrainChunkClass = preload("res://scripts/world/terrain_chunk.gd")
const VegetationSpawnerClass = preload("res://scripts/world/vegetation_spawner.gd")

class SphericalChunkWorkerTask:
	var face: int
	var cx: int
	var cy: int
	var c_per_face: int
	var subs: int
	var biome_mgr: BiomeManagerClass
	var need_col: bool
	var need_veg: bool
	var result_data: Dictionary = {}

	func _init(f: int, x: int, y: int, cpf: int, sb: int, bm: BiomeManagerClass, col: bool, veg: bool) -> void:
		face = f
		cx = x
		cy = y
		c_per_face = cpf
		subs = sb
		biome_mgr = bm
		need_col = col
		need_veg = veg

	func run() -> void:
		result_data = TerrainChunkClass.build_chunk_data(face, cx, cy, c_per_face, subs, biome_mgr, need_veg, true)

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
	var veg_data: Dictionary = {}

	func _init(k: Vector3i, c_per_face_val: int, sb: int, bm: BiomeManagerClass, v: PackedVector3Array, n: PackedVector3Array) -> void:
		key = k
		face = k.x
		cx = k.y
		cy = k.z
		c_per_face = c_per_face_val
		subs = sb
		biome_mgr = bm
		verts = v
		normals = n

	func run() -> void:
		veg_data = VegetationSpawnerClass.build_vegetation_data_spherical(
			face, cx, cy, c_per_face, biome_mgr, verts, normals, subs, true
		)

@export var chunks_per_face: int = 16 # 6 faces * 256 = 1536 sectors (~295m wide each)
@export var chunk_subdivisions: int = 24 # ~12.2m vertex spacing
@export var collision_distance: float = 780.0
@export var vegetation_distance: float = 680.0
@export var vegetation_unload_distance: float = 960.0
@export var horizon_cull_distance: float = 2500.0
@export var unload_distance: float = 3100.0
@export var max_chunks_per_frame: int = 4
@export var max_concurrent_workers: int = 4

var biome_manager: BiomeManagerClass
var target_node: Node3D

var loaded_chunks: Dictionary = {} # Vector3i(face, cx, cy) -> TerrainChunk
var generation_queue: Array[Vector3i] = []
var active_tasks: Dictionary = {} # int (task_id) -> SphericalChunkWorkerTask
var active_coords: Dictionary = {} # Vector3i -> bool
var completed_queue: Array[SphericalChunkWorkerTask] = []

var veg_active_tasks: Dictionary = {} # int -> VegUpgradeWorkerTask
var veg_active_coords: Dictionary = {} # Vector3i -> bool
var veg_completed_queue: Array[VegUpgradeWorkerTask] = []

var gravity_area: Area3D
var ocean_sphere: MeshInstance3D

signal chunk_loaded(coord: Vector3i)
signal biome_changed(new_biome_name: String, weights: Dictionary)

var last_reported_biome: int = -1
var _last_stream_pos: Vector3 = Vector3.ZERO
var _has_streamed_once: bool = false

func _init() -> void:
	if not biome_manager:
		biome_manager = BiomeManagerClass.new(42)

func _ready() -> void:
	if not biome_manager:
		biome_manager = BiomeManagerClass.new(42)
	_setup_gravity_area()
	_setup_ocean_sphere()

func _exit_tree() -> void:
	for tid in active_tasks.keys():
		WorkerThreadPool.wait_for_task_completion(tid)
	for tid in veg_active_tasks.keys():
		WorkerThreadPool.wait_for_task_completion(tid)
	active_tasks.clear()
	active_coords.clear()
	completed_queue.clear()
	veg_active_tasks.clear()
	veg_active_coords.clear()
	veg_completed_queue.clear()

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
	s_mesh.radial_segments = 160
	s_mesh.rings = 80

	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = load("res://assets/shaders/water.gdshader")
	s_mesh.material = mat

	ocean_sphere.mesh = s_mesh
	ocean_sphere.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ocean_sphere)

func set_target(target: Node3D) -> void:
	target_node = target
	update_streaming(loaded_chunks.is_empty())

func _process(_delta: float) -> void:
	if not target_node or not is_instance_valid(target_node):
		return

	var p_pos: Vector3 = target_node.global_position
	var p_dir: Vector3 = p_pos.normalized()

	# Periodically refresh streaming queue as vehicle travels across the globe
	if not _has_streamed_once or p_pos.distance_squared_to(_last_stream_pos) > 150.0 * 150.0:
		update_streaming(false)

	# 1. Process chunk & vegetation generation queues
	_process_generation_queue()
	_process_veg_upgrade_queue()

	# 2. Dynamic proximity collision, vegetation LOD, horizon culling & far unloading
	var col_dist_sq: float = collision_distance * collision_distance
	var veg_dist_sq: float = vegetation_distance * vegetation_distance
	var veg_unload_sq: float = vegetation_unload_distance * vegetation_unload_distance
	var cull_dist_sq: float = horizon_cull_distance * horizon_cull_distance
	var unload_dist_sq: float = unload_distance * unload_distance

	var to_unload: Array[Vector3i] = []
	for key in loaded_chunks.keys():
		var ch: TerrainChunkClass = loaded_chunks[key]
		var d_sq: float = ch.chunk_center_world.distance_squared_to(p_pos)

		if d_sq > unload_dist_sq:
			to_unload.append(key)
			continue

		# Collision LOD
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
					var vtask := VegUpgradeWorkerTask.new(key, chunks_per_face, chunk_subdivisions, biome_manager, ch.cached_verts, ch.cached_normals)
					veg_active_coords[key] = true
					var vtid: int = WorkerThreadPool.add_task(vtask.run)
					veg_active_tasks[vtid] = vtask
		elif d_sq > veg_unload_sq:
			if ch.has_vegetation:
				ch.clear_vegetation_keep_landmarks()

		# Horizon culling
		ch.visible = (d_sq <= cull_dist_sq)

	for ukey in to_unload:
		var uch: TerrainChunkClass = loaded_chunks[ukey]
		uch.clear()
		uch.queue_free()
		loaded_chunks.erase(ukey)

	# 3. Biome notification check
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

func _process_generation_queue() -> void:
	var done_ids: Array = []
	for tid in active_tasks.keys():
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
			var task: SphericalChunkWorkerTask = active_tasks[tid]
			done_ids.append(tid)
			var key := Vector3i(task.face, task.cx, task.cy)
			active_coords.erase(key)
			if not loaded_chunks.has(key):
				completed_queue.append(task)

	for tid in done_ids:
		active_tasks.erase(tid)

	var commits: int = 0
	while not completed_queue.is_empty() and commits < max_chunks_per_frame:
		var task: SphericalChunkWorkerTask = completed_queue.pop_front()
		var key := Vector3i(task.face, task.cx, task.cy)
		if not loaded_chunks.has(key):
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
			var need_veg: bool = (dist_est <= vegetation_distance)
			var task := SphericalChunkWorkerTask.new(coord.x, coord.y, coord.z, chunks_per_face, chunk_subdivisions, biome_manager, need_col, need_veg)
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
	while not veg_completed_queue.is_empty() and applied < 2:
		var task: VegUpgradeWorkerTask = veg_completed_queue.pop_front()
		if loaded_chunks.has(task.key):
			var ch: TerrainChunkClass = loaded_chunks[task.key]
			ch.apply_vegetation_only(task.veg_data)
		applied += 1

func _commit_chunk(coord: Vector3i, data: Dictionary, need_col: bool) -> void:
	var chunk: TerrainChunkClass = TerrainChunkClass.new(coord.x, coord.y, coord.z, chunks_per_face, chunk_subdivisions)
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

	var data: Dictionary = TerrainChunkClass.build_chunk_data(coord.x, coord.y, coord.z, chunks_per_face, chunk_subdivisions, biome_manager, need_veg, true)
	_commit_chunk(coord, data, need_col)

## Query height at world direction / position
func get_height_at(x: float, z: float) -> float:
	return biome_manager.get_height(x, z)

## Query normal at world direction / position
func get_normal_at(x: float, z: float) -> Vector3:
	return biome_manager.get_normal(x, z)
