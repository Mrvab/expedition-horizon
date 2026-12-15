class_name SettlementManager
extends Node3D

## SettlementManager
## Streams biome-matched Cities (8 curated Sketchfab EnterableBuildings) and
## Villages (5 curated Sketchfab EnterableBuildings) across the procedural
## spherical planet, dressing avenues and plazas with prop kits while routing
## damage and Safe-House building callbacks to BaseBuildManager.

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const SettlementLayoutClass = preload("res://scripts/world/settlement_layout.gd")
const EnterableBuildingClass = preload("res://scripts/world/enterable_building.gd")
const DestructibleBuildingClass = preload("res://scripts/world/destructible_building.gd")
const AudioManagerClass = preload("res://scripts/systems/audio_manager.gd")

const PLANET_RADIUS: float = 3000.0
const STREAM_IN_DIST_M: float = 520.0
const UNLOAD_DIST_M: float = 660.0
const LOAD_BUDGET_USEC: int = 800

const BIOME_KEYS: Dictionary = {
	BiomeManagerClass.BiomeType.JUNGLE: "jungle",
	BiomeManagerClass.BiomeType.FOOTHILLS: "foothills",
	BiomeManagerClass.BiomeType.MOUNTAIN: "mountain",
	BiomeManagerClass.BiomeType.GLACIER: "glacier",
}

const STREET_PROP_PATHS: Dictionary = {
	"lamp": "res://assets/models/settlement_props/prop_street_lamp.glb",
	"lamp_modern": "res://assets/models/settlement_props/prop_street_lamp_modern.glb",
	"bench": "res://assets/models/settlement_props/prop_bench.glb",
	"crates": "res://assets/models/settlement_props/prop_crates.glb",
	"barrels": "res://assets/models/settlement_props/prop_barrels.glb",
	"stall": "res://assets/models/settlement_props/prop_market_stall.glb",
	"barrier": "res://assets/models/settlement_props/prop_barrier.glb",
	"hydrant": "res://assets/models/settlement_props/prop_hydrant.glb",
	"bollard": "res://assets/models/settlement_props/prop_bollard.glb",
	"bin": "res://assets/models/settlement_props/prop_bin.glb",
	"dumpster": "res://assets/models/settlement_props/prop_dumpster.glb",
	"fountain": "res://assets/models/settlement_props/prop_fountain.glb",
	"road_sign": "res://assets/models/settlement_props/prop_road_sign.glb",
	"beacon_pylon": "res://assets/models/settlement_props/prop_beacon_pylon.glb",
	"bus_shelter": "res://assets/models/settlement_props/prop_bus_shelter.glb",
	"guardrail": "res://assets/models/settlement_props/prop_guardrail.glb",
	"snow_pole": "res://assets/models/settlement_props/prop_snow_pole.glb",
	"barrel_explosive": "res://assets/models/settlement_props/prop_barrel_explosive.glb",
	"container": "res://assets/models/settlement_props/prop_container.glb",
	"arch": "res://assets/models/ruin_stone_arch.glb",
	"campfire": "res://assets/models/campfire_stones.glb",
	"crystal": "res://assets/models/glacier_crystal.glb",
	"camp_raider_tent": "res://assets/models/camps/camp_raider_tent.glb",
	"camp_stylized_tent": "res://assets/models/camps/camp_stylized_tent.glb",
	"camp_watchtower": "res://assets/models/camps/camp_watchtower.glb",
	"camp_fire_pit": "res://assets/models/camps/camp_fire_pit.glb",
	"camp_palisade": "res://assets/models/camps/camp_palisade.glb",
	"camp_barricade": "res://assets/models/camps/camp_barricade.glb",
	"camp_woodpile": "res://assets/models/camps/camp_woodpile.glb",
	"camp_table": "res://assets/models/camps/camp_table.glb",
}

const MULTIMESH_PROP_TYPES: Array[String] = [
	"lamp", "lamp_modern", "bollard", "bin", "dumpster", "hydrant", "bench",
	"barrier", "crates", "barrels", "barrel_explosive", "guardrail", "snow_pole", "beacon_pylon",
	"road_sign", "container",
]

static var _prop_scene_cache: Dictionary = {}
static var _prop_mesh_cache: Dictionary = {} # ptype -> {"mesh": Mesh, "rel_xf": Transform3D}
static var _bridge_mat_cache: StandardMaterial3D = null

static func release_cached_resources() -> void:
	_prop_scene_cache.clear()
	_prop_mesh_cache.clear()
	_bridge_mat_cache = null

var biome_manager: BiomeManagerClass = null
var destruction_manager = null
var weapon_fx_ref: Node = null
var zombie_mgr_ref: Node = null
var npc_mgr_ref: Node = null
var audio_mgr_ref: Node = null
var base_build_mgr_ref: Node = null
var camera_ref: Node = null
var destruction_fx_pool_ref: Node = null
var _barrel_chain_depth: int = 0

## cluster_id -> {"spec": c_spec, "node": Node3D, "buildings": Array[Node3D], "props": Array[Dictionary]}
var active_clusters: Dictionary = {}
var active_camps: Dictionary = {} # camp_id -> {"spec": Dictionary, "node": Node3D, "props": Array[Dictionary], "patrol_points": Array[Vector3]}
var active_roadside: Dictionary = {} # anchor_id -> {"spec": Dictionary, "node": Node3D, "props": Array[Dictionary]}
var active_bridges: Dictionary = {}  # bridge_id -> {"spec": Dictionary, "node": Node3D}
var _active_buildings: Array[Node3D] = []
var _building_by_id: Dictionary = {} # building_id -> Node3D (EnterableBuilding or DestructibleBuilding)
var _pending_jobs: Array[Dictionary] = []
var _building_jobs: Dictionary = {} # cluster_id -> job dict
var _camp_jobs: Dictionary = {} # camp_id -> staggered camp spawn job dict
var _last_notified_cluster_id: String = ""
var _last_notified_camp_id: String = ""
var _last_stream_check_us: int = 0
var _last_stream_check_pos: Vector3 = Vector3.ZERO

const _NO_SHADOW_PROPS: Array[String] = [
	"bin", "bollard", "hydrant", "bench", "crates", "barrels", "barrel_explosive",
	"guardrail", "snow_pole", "road_sign", "beacon_pylon", "barrier",
	"camp_table", "camp_woodpile", "camp_fire_pit", "camp_barricade"
]

func _configure_loose_prop_visuals(inst: Node3D, ptype: String, vis_end: float = 260.0) -> void:
	if inst == null:
		return
	var no_sh: bool = (ptype in _NO_SHADOW_PROPS)
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			mi.visibility_range_end = vis_end
			mi.visibility_range_end_margin = 16.0
			if no_sh:
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for ch in cur.get_children():
			stack.append(ch)

signal cluster_entered(cluster_spec: Dictionary)
signal cluster_loaded(cluster_id: String, buildings: Array)
signal cluster_unloading(cluster_id: String)
signal camp_entered(camp_spec: Dictionary)
signal camp_loaded(camp_id: String, camp_entry: Dictionary)
signal camp_unloading(camp_id: String)
signal building_collapsed_in_world(building: Node, cluster_spec: Dictionary)

func _ready() -> void:
	EnterableBuildingClass.preload_manifest_and_assets()
	DestructibleBuildingClass.preload_assets()

static func preload_assets() -> void:
	EnterableBuildingClass.preload_manifest_and_assets()
	DestructibleBuildingClass.preload_assets()

func setup_refs(
	p_biome: BiomeManagerClass,
	p_destruction,
	p_wfx: Node = null,
	p_audio: Node = null,
	p_zm: Node = null,
	p_cam_or_bbm: Node = null,
	p_bbm: Node = null
) -> void:
	biome_manager = p_biome
	destruction_manager = p_destruction
	if p_wfx != null:
		weapon_fx_ref = p_wfx
	if p_audio != null:
		audio_mgr_ref = p_audio
	if p_zm != null:
		zombie_mgr_ref = p_zm
	if p_bbm != null:
		base_build_mgr_ref = p_bbm
		if p_cam_or_bbm != null and not p_cam_or_bbm.has_method("on_building_streamed"):
			camera_ref = p_cam_or_bbm
	elif p_cam_or_bbm != null:
		if p_cam_or_bbm.has_method("on_building_streamed"):
			base_build_mgr_ref = p_cam_or_bbm
		else:
			camera_ref = p_cam_or_bbm
	EnterableBuildingClass.preload_manifest_and_assets()
	DestructibleBuildingClass.preload_assets()

func set_npc_manager(nm: Node) -> void:
	npc_mgr_ref = nm

func get_active_camps() -> Dictionary:
	return active_camps

func clear_all() -> void:
	for job in _pending_jobs:
		var tri_j: Dictionary = job.get("tri_job", {})
		var tid: int = int(tri_j.get("tid", -1))
		if tid >= 0:
			WorkerThreadPool.wait_for_task_completion(tid)
		var jc_node: Node3D = job.get("node", null)
		if is_instance_valid(jc_node):
			jc_node.queue_free()
	for cj in _camp_jobs.values():
		var cn_node: Node3D = (cj as Dictionary).get("node", null)
		if is_instance_valid(cn_node):
			cn_node.queue_free()
	_camp_jobs.clear()
	_last_stream_check_us = 0
	_last_stream_check_pos = Vector3.ZERO
	for cid in active_clusters.keys():
		_notify_cluster_unload(cid)
		var entry: Dictionary = active_clusters[cid]
		var c_node: Node3D = entry.get("node", null)
		if is_instance_valid(c_node):
			c_node.queue_free()
	for camp_id in active_camps.keys():
		camp_unloading.emit(camp_id)
		var cp_node: Node3D = active_camps[camp_id].get("node", null)
		if is_instance_valid(cp_node):
			cp_node.queue_free()
	for rid in active_roadside.keys():
		var r_node: Node3D = active_roadside[rid].get("node", null)
		if is_instance_valid(r_node):
			r_node.queue_free()
	for brid in active_bridges.keys():
		var br_node: Node3D = active_bridges[brid].get("node", null)
		if is_instance_valid(br_node):
			br_node.queue_free()
	active_clusters.clear()
	active_camps.clear()
	active_roadside.clear()
	active_bridges.clear()
	_active_buildings.clear()
	_building_by_id.clear()
	_pending_jobs.clear()
	_building_jobs.clear()
	_last_notified_cluster_id = ""
	_last_notified_camp_id = ""
	if destruction_manager != null and destruction_manager.has_method("clear_building_pads"):
		destruction_manager.clear_building_pads()

func _notify_cluster_unload(cluster_id: String) -> void:
	cluster_unloading.emit(cluster_id)
	if base_build_mgr_ref and is_instance_valid(base_build_mgr_ref) and base_build_mgr_ref.has_method("on_cluster_unloading"):
		base_build_mgr_ref.on_cluster_unloading(cluster_id)

func update_streaming(player_pos: Vector3, force_sync: bool = false) -> void:
	if biome_manager == null:
		return
	var start_usec: int = Time.get_ticks_usec()
	if not force_sync and _pending_jobs.is_empty() and _camp_jobs.is_empty():
		if _last_stream_check_us > 0 and (start_usec - _last_stream_check_us) < 250000 and player_pos.distance_squared_to(_last_stream_check_pos) <= 16.0:
			return
	_last_stream_check_us = start_usec
	_last_stream_check_pos = player_pos

	var p_dir: Vector3 = player_pos.normalized()
	if p_dir.length_squared() < 0.01:
		p_dir = Vector3.UP

	# Check cluster entry notification
	var cur_cluster: Dictionary = biome_manager.get_settlement_at_dir(p_dir, 14.0)
	if not cur_cluster.is_empty():
		var cur_cid: String = str(cur_cluster.get("id", ""))
		if cur_cid != "" and cur_cid != _last_notified_cluster_id:
			_last_notified_cluster_id = cur_cid
			cluster_entered.emit(cur_cluster)
	elif _last_notified_cluster_id != "":
		var prev_spec: Dictionary = {}
		if active_clusters.has(_last_notified_cluster_id):
			prev_spec = active_clusters[_last_notified_cluster_id].get("spec", {})
		var prev_dir: Vector3 = prev_spec.get("dir", Vector3.ZERO)
		var clear_r: float = float(prev_spec.get("clear_radius_m", 48.0)) + 28.0
		if prev_dir.length_squared() < 0.5 or p_dir.distance_to(prev_dir) * PLANET_RADIUS > clear_r:
			_last_notified_cluster_id = ""

	# Unload distant clusters
	var to_unload: Array[String] = []
	for cid in active_clusters.keys():
		var c_spec: Dictionary = active_clusters[cid]["spec"]
		var c_dir: Vector3 = (c_spec["dir"] as Vector3).normalized()
		var dist_m: float = c_dir.distance_to(p_dir) * PLANET_RADIUS
		if dist_m > UNLOAD_DIST_M:
			to_unload.append(cid)
	for cid in to_unload:
		_unload_cluster(cid)

	# Queue nearby unloaded clusters
	var specs: Array[Dictionary] = biome_manager.get_settlement_clusters()
	for s_spec in specs:
		var cid: String = str(s_spec["id"])
		if active_clusters.has(cid) or _building_jobs.has(cid):
			continue
		var c_dir: Vector3 = (s_spec["dir"] as Vector3).normalized()
		var dist_m: float = c_dir.distance_to(p_dir) * PLANET_RADIUS
		if dist_m <= STREAM_IN_DIST_M:
			var job := _create_cluster_job(s_spec, player_pos)
			_building_jobs[cid] = job
			_pending_jobs.append(job)

	_update_roadside_and_bridge_streaming(p_dir, start_usec, force_sync)
	_update_looter_camp_streaming(p_dir, start_usec, force_sync)

	if _pending_jobs.is_empty():
		return

	while not _pending_jobs.is_empty():
		var job: Dictionary = _pending_jobs[0]
		var finished: bool = _step_cluster_job(job, start_usec, force_sync)
		if finished:
			_pending_jobs.pop_front()
			var cid_done: String = str(job["spec"]["id"])
			_building_jobs.erase(cid_done)
			_finalize_cluster_job(job)
		if not force_sync and (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC:
			break

func _unload_cluster(cid: String) -> void:
	if not active_clusters.has(cid):
		return
	_notify_cluster_unload(cid)
	var entry: Dictionary = active_clusters[cid]
	var b_arr: Array = entry.get("buildings", [])
	for b in b_arr:
		if is_instance_valid(b):
			var bid: String = b.building_id
			_building_by_id.erase(bid)
			_active_buildings.erase(b)
			if destruction_manager != null and destruction_manager.has_method("unregister_building_pad"):
				destruction_manager.unregister_building_pad(bid)
	var c_node: Node3D = entry.get("node", null)
	if is_instance_valid(c_node):
		c_node.queue_free()
	active_clusters.erase(cid)

func _create_cluster_job(c_spec: Dictionary, player_pos: Vector3 = Vector3.ZERO) -> Dictionary:
	var cid: String = str(c_spec["id"])
	var c_dir: Vector3 = (c_spec["dir"] as Vector3).normalized()
	var c_basis: Basis
	if c_spec.has("right_vec") and c_spec.has("fwd_vec"):
		c_basis = Basis(c_spec["right_vec"], c_dir, c_spec["fwd_vec"]).orthonormalized()
	else:
		c_basis = _tangent_basis(c_dir)
	var c_surface: Vector3 = biome_manager.get_planet_surface_pos(c_dir)

	var c_node := Node3D.new()
	c_node.name = "Cluster_%s" % cid
	add_child(c_node)
	c_node.global_transform = Transform3D(c_basis, c_surface)

	var rng := RandomNumberGenerator.new()
	rng.seed = int(c_spec.get("seed", cid.hash())) ^ (int(biome_manager.world_seed) * 73856093)

	var placements: Array[Dictionary] = []
	var pre_lots: Array = c_spec.get("planned_lots", [])
	if pre_lots.is_empty():
		placements = SettlementLayoutClass.build_cluster_lot_plan(c_spec, biome_manager.world_seed)
	else:
		for item in pre_lots:
			placements.append(item)

	# Prioritize skyline towers/downtown landmarks & lots closest to player while keeping invariant lot_idx IDs
	var local_p2: Vector2 = Vector2.ZERO
	if player_pos.length_squared() > 1.0:
		var rel_v: Vector3 = player_pos - c_surface
		local_p2 = Vector2(rel_v.dot(c_basis.x), rel_v.dot(c_basis.z))
	placements.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var sa: Dictionary = a.get("spec", {})
		var sb: Dictionary = b.get("spec", {})
		var ha: float = float(sa.get("stories", 1)) * 18.0 + (22.0 if str(a.get("district", "")) == "downtown" else 0.0)
		var hb: float = float(sb.get("stories", 1)) * 18.0 + (22.0 if str(b.get("district", "")) == "downtown" else 0.0)
		var da: float = (a["pos"] as Vector2).distance_to(local_p2) - ha
		var db: float = (b["pos"] as Vector2).distance_to(local_p2) - hb
		return da < db
	)

	var empty_buildings: Array[Node3D] = []
	var empty_props: Array[Dictionary] = []
	var prop_slots: Array[Dictionary] = SettlementLayoutClass.build_prop_slots(c_spec, placements, rng)
	return {
		"spec": c_spec,
		"node": c_node,
		"basis": c_basis,
		"c_dir": c_dir,
		"placements": placements,
		"next_idx": 0,
		"buildings": empty_buildings,
		"props": empty_props,
		"prop_slots": prop_slots,
		"prop_idx": 0,
		"props_done": false,
		"mm_batches_ready": false,
		"mm_batches": {},
		"props_body": null,
		"rng": rng,
	}

func _select_varied_building_specs(pool: Array[Dictionary], count: int, rng: RandomNumberGenerator, salt: int) -> Array[Dictionary]:
	if pool.is_empty():
		return []
	var candidates: Array[Dictionary] = pool.duplicate()
	# Deterministic Fisher-Yates shuffle + rotation so different clusters showcase all 20 models
	for i in range(candidates.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp = candidates[i]
		candidates[i] = candidates[j]
		candidates[j] = tmp

	var start_shift: int = absi(salt) % candidates.size()
	var out: Array[Dictionary] = []
	for k in range(count):
		out.append(candidates[(start_shift + k) % candidates.size()])
	return out

static func _primary_door_local_yaw(cat_spec: Dictionary) -> float:
	var raw_ops: Array = cat_spec.get("entry_openings", [])
	for op in raw_ops:
		if str(op.get("kind", "")) == "door":
			return float(op.get("yaw", 0.0))
	if not raw_ops.is_empty():
		return float(raw_ops[0].get("yaw", 0.0))
	return 0.0

static func _rotated_aabb_half_extents(cat_spec: Dictionary, rot_y: float) -> Vector2:
	var fp: Array = cat_spec.get("footprint_half_extents", [4.0, 4.0])
	var hx: float = float(fp[0])
	var hz: float = float(fp[1])
	var c: float = absf(cos(rot_y))
	var s: float = absf(sin(rot_y))
	return Vector2(hx * c + hz * s, hx * s + hz * c)

static func _aabb_overlaps(a_pos: Vector2, a_ext: Vector2, b_pos: Vector2, b_ext: Vector2, margin: float) -> bool:
	return (
		absf(a_pos.x - b_pos.x) < (a_ext.x + b_ext.x + margin)
		and absf(a_pos.y - b_pos.y) < (a_ext.y + b_ext.y + margin)
	)

func _plan_city_layout(specs: Array[Dictionary], rng: RandomNumberGenerator) -> Array[Dictionary]:
	# 4 quadrants around cross avenues (avenues occupy |x| <= 7.5 and |z| <= 7.5).
	# Each quadrant takes 2 buildings with non-overlapping rotated AABBs within 59m plateau.
	var placements: Array[Dictionary] = []
	var placed_boxes: Array[Dictionary] = []
	var quadrants: Array[Vector2i] = [
		Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1),
		Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1),
	]
	var max_plateau_r: float = 60.5
	var ave_clear: float = 9.4

	for idx in range(specs.size()):
		var cat: Dictionary = specs[idx]
		var q: Vector2i = quadrants[idx % quadrants.size()]
		var sx: float = float(q.x)
		var sz: float = float(q.y)
		var door_yaw: float = _primary_door_local_yaw(cat)
		var is_first_in_q: bool = (idx < 4)

		# Face N-S avenue (-sx, 0) or E-W avenue (0, -sz)
		var candidate_modes: Array = ["ns", "ew"] if is_first_in_q else ["ew", "ns"]
		var chosen: Dictionary = {}
		var best_dist: float = 1e9

		for mode in candidate_modes:
			var target_dir: Vector3 = Vector3(-sx, 0.0, 0.0) if mode == "ns" else Vector3(0.0, 0.0, -sz)
			var rot_y: float = atan2(target_dir.x, target_dir.z) - door_yaw
			var ext: Vector2 = _rotated_aabb_half_extents(cat, rot_y)

			for shift_step in range(8):
				var ox: float = 0.0
				var oz: float = 0.0
				if mode == "ns":
					ox = sx * (ave_clear + ext.x + rng.randf_range(0.2, 1.4))
					oz = sz * (ave_clear + ext.y + 1.5 + float(shift_step) * 5.2)
				else:
					ox = sx * (ave_clear + ext.x + 1.5 + float(shift_step) * 5.2)
					oz = sz * (ave_clear + ext.y + rng.randf_range(0.2, 1.4))

				var c_pos := Vector2(ox, oz)
				var corner_r: float = Vector2(absf(ox) + ext.x, absf(oz) + ext.y).length()
				if corner_r > max_plateau_r:
					continue

				var hits: bool = false
				for pb in placed_boxes:
					if _aabb_overlaps(c_pos, ext, pb["pos"], pb["ext"], 3.2):
						hits = true
						break
				if not hits:
					var d_origin: float = c_pos.length()
					if d_origin < best_dist:
						best_dist = d_origin
						chosen = {
							"spec": cat,
							"ox": ox,
							"oz": oz,
							"rot_y": rot_y,
							"ext": ext,
						}
					break

		if chosen.is_empty():
			# Fallback safe corner position with margin search
			var fallback_yaw: float = atan2(-sx, -sz) - door_yaw
			var ext_fb: Vector2 = _rotated_aabb_half_extents(cat, fallback_yaw)
			var d_rad: float = 28.0 + float(idx) * 3.0
			chosen = {
				"spec": cat,
				"ox": sx * d_rad * 0.707,
				"oz": sz * d_rad * 0.707,
				"rot_y": fallback_yaw,
				"ext": ext_fb,
			}

		placed_boxes.append({"pos": Vector2(chosen["ox"], chosen["oz"]), "ext": chosen["ext"]})
		placements.append(chosen)

	return placements

func _plan_village_layout(specs: Array[Dictionary], rng: RandomNumberGenerator) -> Array[Dictionary]:
	# Ring around a 7.0m plaza inside 39.0m clear / 40.5m flat plateau.
	var placements: Array[Dictionary] = []
	var placed_boxes: Array[Dictionary] = []
	var n: int = maxi(1, specs.size())
	var base_phase: float = rng.randf_range(0.0, TAU)
	var max_plateau_r: float = 36.8

	for idx in range(specs.size()):
		var cat: Dictionary = specs[idx]
		var door_yaw: float = _primary_door_local_yaw(cat)
		var base_ang: float = base_phase + (float(idx) / float(n)) * TAU
		var chosen: Dictionary = {}

		for ang_try in [0.0, 0.22, -0.22, 0.45, -0.45]:
			var ang: float = base_ang + ang_try
			# Door points inward toward (0,0) plaza center
			var inward := Vector3(-cos(ang), 0.0, -sin(ang))
			var rot_y: float = atan2(inward.x, inward.z) - door_yaw
			var ext: Vector2 = _rotated_aabb_half_extents(cat, rot_y)
			var radial_extent: float = maxf(ext.x, ext.y)

			for r_step in range(7):
				var rad: float = 11.2 + radial_extent + float(r_step) * 2.1
				var ox: float = cos(ang) * rad
				var oz: float = sin(ang) * rad
				var c_pos := Vector2(ox, oz)
				var corner_r: float = Vector2(absf(ox) + ext.x, absf(oz) + ext.y).length()
				if corner_r > max_plateau_r:
					continue
				var hits: bool = false
				for pb in placed_boxes:
					if _aabb_overlaps(c_pos, ext, pb["pos"], pb["ext"], 2.8):
						hits = true
						break
				if not hits:
					chosen = {
						"spec": cat,
						"ox": ox,
						"oz": oz,
						"rot_y": rot_y,
						"ext": ext,
					}
					break
			if not chosen.is_empty():
				break

		if chosen.is_empty():
			var ang: float = base_ang
			var inward := Vector3(-cos(ang), 0.0, -sin(ang))
			var rot_y: float = atan2(inward.x, inward.z) - door_yaw
			var ext: Vector2 = _rotated_aabb_half_extents(cat, rot_y)
			var rad: float = 18.0
			chosen = {
				"spec": cat,
				"ox": cos(ang) * rad,
				"oz": sin(ang) * rad,
				"rot_y": rot_y,
				"ext": ext,
			}

		placed_boxes.append({"pos": Vector2(chosen["ox"], chosen["oz"]), "ext": chosen["ext"]})
		placements.append(chosen)

	return placements

func _ensure_scene_ready_for_path(glb_path: String, force_sync: bool) -> bool:
	if glb_path.is_empty():
		return true
	if EnterableBuildingClass.is_scene_cached(glb_path):
		return true
	if force_sync:
		if ResourceLoader.exists(glb_path):
			EnterableBuildingClass.cache_loaded_scene(glb_path, load(glb_path) as PackedScene)
		return true
	var st: ResourceLoader.ThreadLoadStatus = ResourceLoader.load_threaded_get_status(glb_path)
	if st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		if ResourceLoader.exists(glb_path):
			ResourceLoader.load_threaded_request(glb_path)
		return false
	if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return false
	if st == ResourceLoader.THREAD_LOAD_LOADED:
		var res := ResourceLoader.load_threaded_get(glb_path) as PackedScene
		if res != null:
			EnterableBuildingClass.cache_loaded_scene(glb_path, res)
		return true
	return true

func _ensure_props_ready(force_sync: bool, start_usec: int = 0) -> bool:
	for k in STREET_PROP_PATHS.keys():
		if _prop_scene_cache.has(k):
			continue
		var path: String = STREET_PROP_PATHS[k]
		if not ResourceLoader.exists(path):
			continue
		if force_sync:
			_prop_scene_cache[k] = load(path)
		else:
			var st := ResourceLoader.load_threaded_get_status(path)
			if st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				ResourceLoader.load_threaded_request(path)
				return false
			elif st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				return false
			elif st == ResourceLoader.THREAD_LOAD_LOADED:
				_prop_scene_cache[k] = ResourceLoader.load_threaded_get(path)
				if start_usec > 0 and (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC:
					return false
	return true

func _extract_prop_mesh_info(ptype: String) -> Dictionary:
	if _prop_mesh_cache.has(ptype):
		return _prop_mesh_cache[ptype]
	var scn: PackedScene = _prop_scene_cache.get(ptype, null)
	if scn == null:
		return {}
	var inst := scn.instantiate() as Node3D
	if not inst:
		return {}
	var mesh_nodes: Array[Node] = inst.find_children("*", "MeshInstance3D", true, false)
	if inst is MeshInstance3D:
		mesh_nodes.append(inst)
	var out: Dictionary = {}
	if mesh_nodes.size() == 1 and (mesh_nodes[0] as MeshInstance3D).mesh != null:
		var mi := mesh_nodes[0] as MeshInstance3D
		var xf := Transform3D.IDENTITY
		var cur: Node = mi
		while cur != null and cur != inst:
			if cur is Node3D:
				xf = (cur as Node3D).transform * xf
			cur = cur.get_parent()
		var p_mat: Material = mi.get_active_material(0)
		if p_mat == null and mi.mesh.get_surface_count() > 0:
			p_mat = mi.mesh.surface_get_material(0)
		out = {"mesh": mi.mesh, "rel_xf": xf, "mat": p_mat}
	inst.queue_free()
	_prop_mesh_cache[ptype] = out
	return out

func _init_cluster_mm_batches(job: Dictionary) -> void:
	if bool(job.get("mm_batches_ready", false)):
		return
	job["mm_batches_ready"] = true
	var c_node: Node3D = job["node"]
	var prop_slots: Array[Dictionary] = job.get("prop_slots", [])
	var props_out: Array[Dictionary] = job["props"]

	var pb := StaticBody3D.new()
	pb.name = "ClusterPropsBody"
	pb.collision_layer = 1
	pb.collision_mask = 0
	pb.set_meta("settlement_prop_batch", props_out)
	c_node.add_child(pb)
	job["props_body"] = pb

	var counts: Dictionary = {}
	for ps in prop_slots:
		var ptype: String = str(ps["type"])
		if not (ptype in MULTIMESH_PROP_TYPES):
			continue
		var minfo: Dictionary = _extract_prop_mesh_info(ptype)
		if minfo.is_empty():
			continue
		counts[ptype] = int(counts.get(ptype, 0)) + 1

	var batches: Dictionary = {}
	var zero_xf := Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3.ZERO)
	for ptype in counts.keys():
		var cnt: int = int(counts[ptype])
		var minfo: Dictionary = _extract_prop_mesh_info(ptype)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.instance_count = cnt
		mm.mesh = minfo["mesh"]
		for ii in range(cnt):
			mm.set_instance_transform(ii, zero_xf)
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "PropBatch_%s" % ptype
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if (ptype in _NO_SHADOW_PROPS) else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mmi.visibility_range_end = 260.0
		mmi.visibility_range_end_margin = 16.0
		mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		c_node.add_child(mmi)
		batches[ptype] = {"mm": mm, "mmi": mmi, "next_i": 0, "rel_xf": minfo["rel_xf"]}
	job["mm_batches"] = batches

func _step_cluster_props(job: Dictionary, start_usec: int, force_sync: bool) -> bool:
	_init_cluster_mm_batches(job)
	var c_node: Node3D = job["node"]
	var c_basis: Basis = job["basis"]
	var c_dir: Vector3 = job["c_dir"]
	var prop_slots: Array[Dictionary] = job.get("prop_slots", [])
	var props_out: Array[Dictionary] = job["props"]
	var mm_batches: Dictionary = job.get("mm_batches", {})
	var pb: StaticBody3D = job.get("props_body", null)
	var p_idx: int = int(job.get("prop_idx", 0))
	var spawned_here: int = 0
	while p_idx < prop_slots.size():
		if not force_sync and spawned_here >= 6:
			job["prop_idx"] = p_idx
			return false
		var ps: Dictionary = prop_slots[p_idx]
		p_idx += 1
		_spawn_single_cluster_prop(c_node, c_basis, c_dir, ps, props_out, mm_batches, pb)
		spawned_here += 1
		if not force_sync and (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC:
			job["prop_idx"] = p_idx
			return false
	job["prop_idx"] = p_idx
	return true

func _step_cluster_job(job: Dictionary, start_usec: int, force_sync: bool) -> bool:
	var placements: Array[Dictionary] = job["placements"]
	var c_spec: Dictionary = job["spec"]
	var cid: String = str(c_spec["id"])
	var kind: String = str(c_spec.get("kind", "village"))
	var b_type: int = int(c_spec.get("biome", BiomeManagerClass.BiomeType.FOOTHILLS))
	var c_node: Node3D = job["node"]
	var c_basis: Basis = job["basis"]
	var c_dir: Vector3 = job["c_dir"]

	if not bool(job["props_done"]):
		if not _ensure_props_ready(force_sync, start_usec):
			return false
		var p_finished: bool = _step_cluster_props(job, start_usec, force_sync)
		if not p_finished:
			return false
		job["props_done"] = true
		if not force_sync:
			return false

	var built_any_this_tick: bool = false
	while int(job["next_idx"]) < placements.size():
		if built_any_this_tick and not force_sync:
			return false
		var idx: int = int(job["next_idx"])
		var p: Dictionary = placements[idx]
		var b_kind: String = str(p.get("bldg_kind", "enterable"))
		var b_cat: Dictionary = p["spec"]
		if b_kind == "enterable":
			var glb_p: String = str(b_cat.get("glb_path", ""))
			var sp_id: String = str(b_cat.get("id", ""))
			if not _ensure_scene_ready_for_path(glb_p, force_sync):
				return false
			if not force_sync and (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC:
				return false
			if not force_sync and not EnterableBuildingClass.is_trimesh_cached(sp_id):
				if not _ensure_trimesh_ready_async(job, sp_id, glb_p):
					return false
				if (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC:
					return false
			if not force_sync and not EnterableBuildingClass.are_visuals_cached(sp_id):
				EnterableBuildingClass.prepare_visuals_only(sp_id, glb_p, b_cat)
				if (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC:
					return false
		job["next_idx"] = idx + 1
		var lot_id_idx: int = int(p.get("lot_idx", idx))
		var b_node: Node3D = _spawn_single_building(cid, lot_id_idx, b_type, kind, c_spec, c_node, c_basis, c_dir, p)
		if b_node != null:
			(job["buildings"] as Array[Node3D]).append(b_node)
		built_any_this_tick = true
		if not force_sync and (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC:
			return false

	return true

func _ensure_trimesh_ready_async(job: Dictionary, sp_id: String, glb_p: String) -> bool:
	if EnterableBuildingClass.is_trimesh_cached(sp_id):
		return true
	var tri_job: Dictionary = job.get("tri_job", {})
	if tri_job.is_empty() or str(tri_job.get("spec_id", "")) != sp_id:
		var scn: PackedScene = EnterableBuildingClass.get_cached_scene(glb_p)
		if scn == null:
			scn = ResourceLoader.load(glb_p) as PackedScene
		var refs: Array = EnterableBuildingClass.collect_scene_mesh_refs(scn)
		if refs.is_empty():
			return true
		var state := {"spec_id": sp_id, "refs": refs, "spec": EnterableBuildingClass.get_spec_by_id(sp_id), "shapes_map": {}}
		var tid: int = WorkerThreadPool.add_task(func():
			var faces_map: Dictionary = EnterableBuildingClass.extract_piece_faces_from_refs(state["refs"], state["spec"])
			state["shapes_map"] = EnterableBuildingClass.build_piece_trimesh_map(faces_map)
		)
		state["tid"] = tid
		job["tri_job"] = state
		return false
	var tid_cur: int = int(tri_job.get("tid", -1))
	if tid_cur >= 0 and not WorkerThreadPool.is_task_completed(tid_cur):
		return false
	if tid_cur >= 0:
		WorkerThreadPool.wait_for_task_completion(tid_cur)
	var ready_map: Dictionary = tri_job.get("shapes_map", {})
	if not ready_map.is_empty():
		EnterableBuildingClass.cache_piece_trimeshes(sp_id, ready_map)
	job.erase("tri_job")
	return true

func _spawn_single_building(
	cid: String,
	idx: int,
	b_type: int,
	kind: String,
	c_spec: Dictionary,
	c_node: Node3D,
	c_basis: Basis,
	c_dir: Vector3,
	p: Dictionary
) -> Node3D:
	var ox: float = float(p["ox"])
	var oz: float = float(p["oz"])
	var rot_y: float = float(p["rot_y"])
	var ext: Vector2 = p["ext"]
	var raw_ext: Vector2 = p.get("raw_ext", ext)
	var b_kind: String = str(p.get("bldg_kind", "enterable"))
	var cat_spec: Dictionary = p["spec"]

	var center_offset: Vector3 = c_basis.x * ox + c_basis.z * oz
	var b_dir: Vector3 = (c_dir * PLANET_RADIUS + center_offset).normalized()

	# Seat foundation cleanly onto the locally graded lot pad without sinking door thresholds
	var center_r: float = biome_manager.get_planet_surface_pos(b_dir).length()
	var min_r: float = center_r
	var corner_offsets: Array[Vector2] = [
		Vector2(-ext.x * 0.72, -ext.y * 0.72),
		Vector2(ext.x * 0.72, -ext.y * 0.72),
		Vector2(-ext.x * 0.72, ext.y * 0.72),
		Vector2(ext.x * 0.72, ext.y * 0.72),
	]
	for co in corner_offsets:
		var cd: Vector3 = (b_dir * PLANET_RADIUS + c_basis.x * co.x + c_basis.z * co.y).normalized()
		var cr: float = biome_manager.get_planet_surface_pos(cd).length()
		if cr < min_r:
			min_r = cr

	var b_pos: Vector3 = b_dir * (clampf(center_r, min_r, min_r + 0.08) - 0.012)
	var b_up: Vector3 = b_dir
	var local_fwd: Vector3 = (c_basis.z - b_up * c_basis.z.dot(b_up)).normalized()
	if local_fwd.length_squared() < 0.01:
		local_fwd = (c_basis.x - b_up * c_basis.x.dot(b_up)).normalized()
	var b_right: Vector3 = b_up.cross(local_fwd).normalized()
	local_fwd = b_right.cross(b_up).normalized()
	var aligned_basis := Basis(b_right, b_up, local_fwd).rotated(b_up, rot_y)

	var bid: String = "%s_b%d" % [cid, idx]
	var building: Node3D
	if b_kind == "modular":
		var mod_b := DestructibleBuildingClass.new()
		mod_b.name = "Building_%s" % bid
		c_node.add_child(mod_b)
		mod_b.global_transform = Transform3D(aligned_basis, b_pos)
		var mod_spec := cat_spec.duplicate()
		mod_spec["building_id"] = bid
		mod_spec["cluster_id"] = cid
		mod_spec["biome_type"] = b_type
		mod_spec["settlement_kind"] = kind
		mod_spec["district"] = str(p.get("district", "residential"))
		mod_b.setup_building(mod_spec, destruction_manager, weapon_fx_ref, audio_mgr_ref, zombie_mgr_ref, camera_ref)
		building = mod_b
	else:
		var ent_b := EnterableBuildingClass.new()
		ent_b.name = "Building_%s" % bid
		c_node.add_child(ent_b)
		ent_b.global_transform = Transform3D(aligned_basis, b_pos)
		ent_b.setup_building(bid, cid, b_type, kind, cat_spec, destruction_manager, weapon_fx_ref, audio_mgr_ref, zombie_mgr_ref, camera_ref)
		building = ent_b

	building.building_collapsed.connect(func(b_ref):
		building_collapsed_in_world.emit(b_ref, c_spec)
	)

	var collapsed_already: bool = bool(building.get("is_collapsed"))
	if not collapsed_already and destruction_manager != null and destruction_manager.has_method("register_building_pad"):
		destruction_manager.register_building_pad(bid, b_dir, raw_ext, aligned_basis.x, aligned_basis.z, 0.65)

	_active_buildings.append(building)
	_building_by_id[bid] = building
	return building

func _prop_box_spec(ptype: String) -> Array:
	match ptype:
		"lamp", "lamp_modern":
			return [Vector3(0.45, 4.2, 0.45), Vector3(0.0, 2.1, 0.0)]
		"stall":
			return [Vector3(2.34, 2.64, 3.40), Vector3(0.0, 1.32, 0.0)]
		"bench":
			return [Vector3(1.8, 0.9, 0.8), Vector3(0.0, 0.45, 0.0)]
		"arch":
			return [Vector3(1.78, 7.50, 6.89), Vector3(0.0, 3.75, 0.0)]
		"crystal":
			return [Vector3(2.05, 2.95, 2.05), Vector3(0.0, 1.475, 0.0)]
		"campfire":
			return [Vector3(1.38, 0.24, 1.32), Vector3(0.0, 0.12, 0.0)]
		"crates":
			return [Vector3(1.80, 0.58, 1.02), Vector3(0.0, 0.29, 0.0)]
		"barrels":
			return [Vector3(1.60, 0.57, 0.77), Vector3(0.0, 0.285, 0.0)]
		"bollard":
			return [Vector3(0.36, 1.0, 0.36), Vector3(0.0, 0.50, 0.0)]
		"hydrant":
			return [Vector3(0.55, 1.05, 0.55), Vector3(0.0, 0.52, 0.0)]
		"barrel_explosive":
			return [Vector3(0.75, 1.05, 0.75), Vector3(0.0, 0.52, 0.0)]
		"bin":
			return [Vector3(0.95, 1.10, 0.95), Vector3(0.0, 0.55, 0.0)]
		"dumpster":
			return [Vector3(1.80, 1.35, 1.00), Vector3(0.0, 0.68, 0.0)]
		"fountain":
			return [Vector3(3.40, 2.20, 3.40), Vector3(0.0, 1.10, 0.0)]
		"road_sign", "snow_pole":
			return [Vector3(0.65, 2.40, 0.45), Vector3(0.0, 1.20, 0.0)]
		"beacon_pylon":
			return [Vector3(0.55, 3.80, 0.55), Vector3(0.0, 1.90, 0.0)]
		"bus_shelter":
			return [Vector3(1.10, 2.60, 1.00), Vector3(0.0, 1.30, 0.0)]
		"guardrail":
			return [Vector3(3.80, 0.90, 0.35), Vector3(0.0, 0.45, 0.0)]
		"barrier":
			return [Vector3(2.80, 0.85, 0.50), Vector3(0.0, 0.42, 0.0)]
		"container":
			return [Vector3(2.37, 2.43, 5.80), Vector3(0.0, 1.215, 0.0)]
		"camp_raider_tent":
			return [Vector3(5.94, 2.05, 2.67), Vector3(0.0, 1.025, 0.0)]
		"camp_stylized_tent":
			return [Vector3(2.63, 2.55, 3.53), Vector3(0.0, 1.275, 0.0)]
		"camp_watchtower":
			return [Vector3(3.40, 6.75, 3.10), Vector3(0.0, 3.375, 0.0)]
		"camp_fire_pit":
			return [Vector3(1.85, 1.75, 1.85), Vector3(0.0, 0.875, 0.0)]
		"camp_palisade":
			return [Vector3(3.21, 2.35, 0.48), Vector3(0.0, 1.175, 0.0)]
		"camp_barricade":
			return [Vector3(1.57, 1.45, 1.14), Vector3(0.0, 0.725, 0.0)]
		"camp_woodpile":
			return [Vector3(1.25, 0.80, 0.93), Vector3(0.0, 0.40, 0.0)]
		"camp_table":
			return [Vector3(2.12, 0.85, 0.65), Vector3(0.0, 0.425, 0.0)]
		_:
			return [Vector3(1.2, 1.2, 1.2), Vector3(0.0, 0.6, 0.0)]

func _spawn_single_cluster_prop(
	c_node: Node3D,
	c_basis: Basis,
	c_dir: Vector3,
	ps: Dictionary,
	props_out: Array[Dictionary],
	mm_batches: Dictionary = {},
	props_body: StaticBody3D = null
) -> void:
	var pt2 := Vector2(float(ps["x"]), float(ps["z"]))
	var ptype: String = str(ps["type"])
	var p_dir: Vector3 = (c_dir * PLANET_RADIUS + c_basis.x * pt2.x + c_basis.z * pt2.y).normalized()
	var p_surf: Vector3 = biome_manager.get_planet_surface_pos(p_dir)
	var p_norm: Vector3 = p_dir
	var p_fwd: Vector3 = (c_basis.z - p_norm * c_basis.z.dot(p_norm)).normalized()
	var p_right: Vector3 = p_norm.cross(p_fwd).normalized()
	var p_basis := Basis(p_right, p_norm, p_right.cross(p_norm).normalized()).rotated(p_norm, float(ps["yaw"]))
	var world_xf := Transform3D(p_basis, p_surf)
	var b_spec: Array = _prop_box_spec(ptype)
	var hp_val: float = 260.0 if ptype == "container" else (110.0 if ptype in ["arch", "crystal", "fountain", "barrier"] else (28.0 if ptype == "barrel_explosive" else 45.0))

	if mm_batches.has(ptype) and props_body != null and is_instance_valid(props_body):
		var batch: Dictionary = mm_batches[ptype]
		var mm: MultiMesh = batch["mm"]
		var mm_i: int = int(batch["next_i"])
		if mm_i < mm.instance_count:
			batch["next_i"] = mm_i + 1
			var prop_world_xf: Transform3D = world_xf * (batch["rel_xf"] as Transform3D)
			var rel_to_c: Transform3D = c_node.global_transform.affine_inverse() * prop_world_xf
			mm.set_instance_transform(mm_i, rel_to_c)
			var col := CollisionShape3D.new()
			var bx := BoxShape3D.new()
			bx.size = b_spec[0]
			col.shape = bx
			var col_local_to_c: Transform3D = c_node.global_transform.affine_inverse() * Transform3D(p_basis, p_surf + p_basis * (b_spec[1] as Vector3))
			col.transform = col_local_to_c
			var prop_idx: int = props_out.size()
			col.set_meta("prop_idx", prop_idx)
			props_body.add_child(col)
			props_out.append({
				"type": ptype,
				"node": null,
				"mm": mm,
				"mm_idx": mm_i,
				"col": col,
				"body": props_body,
				"pos": p_surf,
				"xf": prop_world_xf,
				"box_spec": b_spec,
				"hp": hp_val,
				"broken": false,
			})
			return

	var scn: PackedScene = _prop_scene_cache.get(ptype, null)
	if scn == null:
		return
	var inst := scn.instantiate() as Node3D
	if inst:
		c_node.add_child(inst)
		inst.global_transform = world_xf
		if ptype == "arch":
			inst.scale = Vector3.ONE * 0.72
		elif ptype == "crystal":
			inst.scale = Vector3.ONE * 0.85
		_configure_loose_prop_visuals(inst, ptype)
		var prop_rec: Dictionary = {
			"type": ptype,
			"node": inst,
			"pos": p_surf,
			"xf": inst.global_transform,
			"box_spec": b_spec,
			"hp": hp_val,
			"broken": false,
			"body": null,
		}
		_attach_prop_collider(inst, ptype, prop_rec)
		props_out.append(prop_rec)

func _attach_prop_collider(prop_root: Node3D, ptype: String, prop_rec: Dictionary) -> void:
	if prop_root == null:
		return
	var sb := StaticBody3D.new()
	sb.name = "SettlementPropBody"
	sb.collision_layer = 1
	sb.collision_mask = 0
	sb.set_meta("settlement_prop_ref", prop_rec)
	if ptype == "arch":
		# Dual pillar + overhead lintel colliders so players & vehicles pass cleanly beneath the arch
		for sz_sign in [-1.0, 1.0]:
			var pcol := CollisionShape3D.new()
			var pbx := BoxShape3D.new()
			pbx.size = Vector3(1.65, 5.40, 1.60)
			pcol.position = Vector3(0.0, 2.70, sz_sign * 2.62)
			pcol.shape = pbx
			sb.add_child(pcol)
			if not prop_rec.has("col"):
				prop_rec["col"] = pcol
		var top_col := CollisionShape3D.new()
		var top_bx := BoxShape3D.new()
		top_bx.size = Vector3(1.70, 1.40, 6.80)
		top_col.position = Vector3(0.0, 6.75, 0.0)
		top_col.shape = top_bx
		sb.add_child(top_col)
		prop_root.add_child(sb)
		prop_rec["body"] = sb
		return
	var b_spec: Array = _prop_box_spec(ptype)
	var col := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = b_spec[0]
	col.position = b_spec[1]
	col.shape = bx
	sb.add_child(col)
	prop_root.add_child(sb)
	prop_rec["body"] = sb
	prop_rec["col"] = col

func _update_roadside_and_bridge_streaming(p_dir: Vector3, start_usec: int, force_sync: bool) -> void:
	if biome_manager == null or not ("road_network" in biome_manager) or biome_manager.road_network == null:
		return
	var rn = biome_manager.road_network

	# Unload distant roadside anchors
	for rid in active_roadside.keys():
		var rdir: Vector3 = active_roadside[rid]["spec"]["dir"]
		if rdir.distance_to(p_dir) * PLANET_RADIUS > UNLOAD_DIST_M:
			var rnode: Node3D = active_roadside[rid]["node"]
			if is_instance_valid(rnode):
				rnode.queue_free()
			active_roadside.erase(rid)

	# Unload distant bridge decks
	for brid in active_bridges.keys():
		var b_mid: Vector3 = active_bridges[brid]["mid_dir"]
		if b_mid.distance_to(p_dir) * PLANET_RADIUS > UNLOAD_DIST_M + 80.0:
			var bnode: Node3D = active_bridges[brid]["node"]
			if is_instance_valid(bnode):
				bnode.queue_free()
			active_bridges.erase(brid)

	if not _ensure_props_ready(force_sync, start_usec):
		return

	# Stream nearby sparse roadside furniture anchors
	var rs_spawned: int = 0
	for anc in rn.get_roadside_clusters():
		var aid: String = str(anc["id"])
		if active_roadside.has(aid):
			continue
		var adir: Vector3 = anc["dir"]
		if adir.distance_to(p_dir) * PLANET_RADIUS <= STREAM_IN_DIST_M:
			_spawn_roadside_anchor(anc)
			rs_spawned += 1
			if not force_sync and (rs_spawned >= 2 or (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC):
				break

	# Stream deep-water causeway bridges strictly over deep water spans (> 1.5m below WATER_LEVEL)
	for br in rn.get_bridge_decks():
		var bid: String = str(br["id"])
		if active_bridges.has(bid):
			continue
		var segs: Array = br.get("segments", [])
		if segs.is_empty():
			continue
		var mid_seg: Dictionary = segs[segs.size() / 2]
		var b_mid: Vector3 = mid_seg["mid_dir"]
		if b_mid.distance_to(p_dir) * PLANET_RADIUS <= STREAM_IN_DIST_M + 40.0:
			_spawn_bridge_deck(br, b_mid)
			if not force_sync and (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC:
				break

func _spawn_roadside_anchor(anc: Dictionary) -> void:
	var aid: String = str(anc["id"])
	var kind: String = str(anc.get("kind", "sign"))
	var c_dir: Vector3 = (anc["dir"] as Vector3).normalized()
	var tan_v: Vector3 = (anc["tangent"] as Vector3).normalized()
	var r_v: Vector3 = (anc["right"] as Vector3).normalized()
	var surf: Vector3 = biome_manager.get_planet_surface_pos(c_dir)
	var a_basis := Basis(r_v, c_dir, r_v.cross(c_dir).normalized()).orthonormalized()

	var node := Node3D.new()
	node.name = "Roadside_%s" % aid
	add_child(node)
	node.global_transform = Transform3D(a_basis, surf)

	var props_out: Array[Dictionary] = []
	var offsets: Array[Dictionary] = []
	var yaw_face_road: float = atan2((-r_v).dot(a_basis.x), (-r_v).dot(a_basis.z))
	if kind == "guardrail":
		offsets = [
			{"type": "guardrail", "off": -tan_v * 3.8, "yaw": yaw_face_road},
			{"type": "guardrail", "off": Vector3.ZERO, "yaw": yaw_face_road},
			{"type": "guardrail", "off": tan_v * 3.8, "yaw": yaw_face_road},
			{"type": "snow_pole", "off": tan_v * 6.0, "yaw": yaw_face_road},
		]
	elif kind == "snow_pole":
		offsets = [
			{"type": "snow_pole", "off": -tan_v * 8.0, "yaw": yaw_face_road},
			{"type": "snow_pole", "off": tan_v * 8.0, "yaw": yaw_face_road},
		]
	elif kind == "beacon":
		offsets = [
			{"type": "beacon_pylon", "off": Vector3.ZERO, "yaw": yaw_face_road},
			{"type": "snow_pole", "off": -tan_v * 6.0, "yaw": yaw_face_road},
			{"type": "snow_pole", "off": tan_v * 6.0, "yaw": yaw_face_road},
		]
	elif kind == "pullout":
		offsets = [
			{"type": "road_sign", "off": -tan_v * 2.5, "yaw": yaw_face_road},
			{"type": "barrier", "off": tan_v * 2.5 + r_v * 1.4, "yaw": yaw_face_road},
			{"type": "crates", "off": r_v * 2.4, "yaw": 0.4},
		]
	else:
		offsets = [{"type": "road_sign", "off": Vector3.ZERO, "yaw": yaw_face_road}]

	for od in offsets:
		var pt_dir: Vector3 = (surf + (od["off"] as Vector3)).normalized()
		var p_surf: Vector3 = biome_manager.get_planet_surface_pos(pt_dir)
		var ptype: String = str(od["type"])
		var scn: PackedScene = _prop_scene_cache.get(ptype, null)
		if scn == null:
			continue
		var inst := scn.instantiate() as Node3D
		if inst:
			node.add_child(inst)
			inst.global_transform = Transform3D(a_basis.rotated(c_dir, float(od["yaw"])), p_surf)
			_configure_loose_prop_visuals(inst, ptype)
			var prec := {"type": ptype, "node": inst, "pos": p_surf, "xf": inst.global_transform, "box_spec": _prop_box_spec(ptype), "hp": 45.0, "broken": false, "body": null}
			_attach_prop_collider(inst, ptype, prec)
			props_out.append(prec)

	active_roadside[aid] = {"spec": anc, "node": node, "props": props_out}

static func _get_bridge_mat() -> StandardMaterial3D:
	if _bridge_mat_cache == null:
		_bridge_mat_cache = StandardMaterial3D.new()
		_bridge_mat_cache.albedo_color = Color(0.28, 0.29, 0.31)
		_bridge_mat_cache.roughness = 0.88
		_bridge_mat_cache.metallic = 0.08
	return _bridge_mat_cache

func _spawn_bridge_deck(br: Dictionary, b_mid: Vector3) -> void:
	var bid: String = str(br["id"])
	var segs: Array = br.get("segments", [])
	var node := Node3D.new()
	node.name = "Bridge_%s" % bid
	add_child(node)
	node.global_position = b_mid * (PLANET_RADIUS + BiomeManagerClass.WATER_LEVEL + 1.5)
	var bmat := _get_bridge_mat()

	var sb := StaticBody3D.new()
	sb.name = "BridgeDeckBody"
	sb.collision_layer = 1
	sb.collision_mask = 0
	node.add_child(sb)

	for s_i in range(segs.size()):
		var seg: Dictionary = segs[s_i]
		var p0_w: Vector3 = (seg["p0_dir"] as Vector3) * (PLANET_RADIUS + float(seg["h0"]))
		var p1_w: Vector3 = (seg["p1_dir"] as Vector3) * (PLANET_RADIUS + float(seg["h1"]))
		var mid_w: Vector3 = (p0_w + p1_w) * 0.5
		var up_w: Vector3 = mid_w.normalized()
		var fwd_w: Vector3 = (p1_w - p0_w).normalized()
		var rgt_w: Vector3 = fwd_w.cross(up_w).normalized()
		fwd_w = up_w.cross(rgt_w).normalized()
		var span_len: float = p0_w.distance_to(p1_w) + 0.6
		var width: float = float(seg.get("half_width", 5.0)) * 2.1

		var deck_bx := BoxMesh.new()
		deck_bx.size = Vector3(width, 0.65, span_len)
		var deck_mi := MeshInstance3D.new()
		deck_mi.mesh = deck_bx
		deck_mi.material_override = bmat
		node.add_child(deck_mi)
		deck_mi.global_transform = Transform3D(Basis(rgt_w, up_w, fwd_w), mid_w - up_w * 0.34)

		var col := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = Vector3(width, 0.65, span_len)
		col.shape = sh
		sb.add_child(col)
		col.global_transform = deck_mi.global_transform

		# Low wheel kerbs & periodic bridge piers
		for sx in [-1.0, 1.0]:
			var kerb_bx := BoxMesh.new()
			kerb_bx.size = Vector3(0.45, 0.55, span_len)
			var kerb_mi := MeshInstance3D.new()
			kerb_mi.mesh = kerb_bx
			kerb_mi.material_override = bmat
			node.add_child(kerb_mi)
			kerb_mi.global_transform = Transform3D(Basis(rgt_w, up_w, fwd_w), mid_w + rgt_w * sx * (width * 0.5 - 0.22) + up_w * 0.22)
		if s_i % 2 == 0:
			var pier_bx := BoxMesh.new()
			pier_bx.size = Vector3(0.95, 7.5, 0.95)
			var pier_mi := MeshInstance3D.new()
			pier_mi.mesh = pier_bx
			pier_mi.material_override = bmat
			node.add_child(pier_mi)
			pier_mi.global_transform = Transform3D(Basis(rgt_w, up_w, fwd_w), mid_w - up_w * 4.0)

	active_bridges[bid] = {"spec": br, "mid_dir": b_mid, "node": node}

func _finalize_cluster_job(job: Dictionary) -> void:
	var c_spec: Dictionary = job["spec"]
	var cid: String = str(c_spec["id"])
	var c_node: Node3D = job["node"]
	var b_arr: Array[Node3D] = job["buildings"]
	active_clusters[cid] = {
		"spec": c_spec,
		"node": c_node,
		"buildings": b_arr,
		"props": job.get("props", []),
	}
	for b in b_arr:
		if is_instance_valid(b) and base_build_mgr_ref and is_instance_valid(base_build_mgr_ref):
			if base_build_mgr_ref.has_method("on_building_streamed"):
				base_build_mgr_ref.on_building_streamed(b)
	if base_build_mgr_ref and is_instance_valid(base_build_mgr_ref) and base_build_mgr_ref.has_method("on_cluster_streamed"):
		base_build_mgr_ref.on_cluster_streamed(cid)
	cluster_loaded.emit(cid, b_arr)

func _tangent_basis(up_dir: Vector3) -> Basis:
	var ref_z := Vector3(0.0, 0.0, 1.0)
	if absf(up_dir.dot(ref_z)) > 0.92:
		ref_z = Vector3(1.0, 0.0, 0.0)
	var right: Vector3 = up_dir.cross(ref_z).normalized()
	var fwd: Vector3 = right.cross(up_dir).normalized()
	return Basis(right, up_dir, fwd)

func get_active_buildings() -> Array[Node3D]:
	return _active_buildings

func get_active_building_count() -> int:
	return _active_buildings.size()

func get_building_by_id(building_id: String) -> Node3D:
	var b = _building_by_id.get(building_id, null)
	if b != null and is_instance_valid(b):
		return b
	return null

func get_nearest_building(world_pos: Vector3, max_dist: float = 48.0) -> Node3D:
	var best: Node3D = null
	var best_d_sq: float = max_dist * max_dist
	for b in _active_buildings:
		if not is_instance_valid(b):
			continue
		var d_sq: float = b.global_position.distance_squared_to(world_pos)
		if d_sq < best_d_sq:
			best_d_sq = d_sq
			best = b
	return best

func get_building_containing_point(world_pos: Vector3, interior_only: bool = false, margin: float = 1.6) -> Node3D:
	for b in _active_buildings:
		if not is_instance_valid(b):
			continue
		if interior_only:
			if b.is_point_inside_interior(world_pos, margin):
				return b
		else:
			if b.is_point_inside_footprint(world_pos, margin):
				return b
	return null

func is_point_inside_building_footprint(world_pos: Vector3, margin: float = 1.6) -> bool:
	return get_building_containing_point(world_pos, false, margin) != null

func is_point_inside_building_interior(world_pos: Vector3, margin: float = 0.15) -> bool:
	return get_building_containing_point(world_pos, true, margin) != null

func _get_fx_pool():
	if destruction_fx_pool_ref != null and is_instance_valid(destruction_fx_pool_ref):
		return destruction_fx_pool_ref
	if weapon_fx_ref != null and is_instance_valid(weapon_fx_ref) and weapon_fx_ref.has_method("_ensure_fx_pool"):
		destruction_fx_pool_ref = weapon_fx_ref._ensure_fx_pool()
	return destruction_fx_pool_ref

func _prop_material_archetype(ptype: String) -> String:
	if ptype == "crystal":
		return "ice"
	if ptype in ["arch", "fountain", "barrier", "camp_fire_pit"]:
		return "stone"
	if ptype in ["crates", "bench", "stall", "camp_raider_tent", "camp_stylized_tent", "camp_watchtower", "camp_palisade", "camp_barricade", "camp_woodpile", "camp_table"]:
		return "wood"
	return "metal"

func _update_looter_camp_streaming(p_dir: Vector3, start_usec: int, force_sync: bool) -> void:
	if biome_manager == null or not biome_manager.has_method("get_looter_camps"):
		return
	var cur_camp: Dictionary = biome_manager.get_looter_camp_at_dir(p_dir, 8.0)
	if not cur_camp.is_empty():
		var cur_cp_id: String = str(cur_camp.get("id", ""))
		if cur_cp_id != "" and cur_cp_id != _last_notified_camp_id:
			_last_notified_camp_id = cur_cp_id
			camp_entered.emit(cur_camp)
	elif _last_notified_camp_id != "":
		if active_camps.has(_last_notified_camp_id):
			var prev_spec: Dictionary = active_camps[_last_notified_camp_id].get("spec", {})
			var prev_dir: Vector3 = prev_spec.get("dir", Vector3.ZERO)
			var clear_r: float = float(prev_spec.get("clear_radius_m", 24.0)) + 16.0
			if prev_dir.length_squared() < 0.5 or p_dir.distance_to(prev_dir) * PLANET_RADIUS > clear_r:
				_last_notified_camp_id = ""
		else:
			_last_notified_camp_id = ""

	# Unload distant looter camps & cancel aborted camp jobs
	for jcid in _camp_jobs.keys():
		var j_spec: Dictionary = _camp_jobs[jcid]["spec"]
		var j_dir: Vector3 = (j_spec["dir"] as Vector3).normalized()
		if j_dir.distance_to(p_dir) * PLANET_RADIUS > UNLOAD_DIST_M:
			var jnode: Node3D = _camp_jobs[jcid].get("node", null)
			if is_instance_valid(jnode):
				jnode.queue_free()
			_camp_jobs.erase(jcid)
	for camp_id in active_camps.keys():
		var cp_spec: Dictionary = active_camps[camp_id]["spec"]
		var cp_dir: Vector3 = (cp_spec["dir"] as Vector3).normalized()
		if cp_dir.distance_to(p_dir) * PLANET_RADIUS > UNLOAD_DIST_M:
			camp_unloading.emit(camp_id)
			var cp_node: Node3D = active_camps[camp_id].get("node", null)
			if is_instance_valid(cp_node):
				cp_node.queue_free()
			active_camps.erase(camp_id)

	if not _ensure_props_ready(force_sync, start_usec):
		return

	if force_sync:
		for jcid in _camp_jobs.keys():
			_step_camp_job(_camp_jobs[jcid], start_usec, true)
		_camp_jobs.clear()

	for camp_spec in biome_manager.get_looter_camps():
		var camp_id: String = str(camp_spec.get("id", ""))
		if camp_id == "" or active_camps.has(camp_id) or _camp_jobs.has(camp_id):
			continue
		var cp_dir: Vector3 = (camp_spec["dir"] as Vector3).normalized()
		if cp_dir.distance_to(p_dir) * PLANET_RADIUS <= STREAM_IN_DIST_M:
			var cjob := _create_camp_job(camp_spec)
			if force_sync:
				_step_camp_job(cjob, start_usec, true)
			else:
				_camp_jobs[camp_id] = cjob
				break

	if not force_sync and not _camp_jobs.is_empty():
		var jkeys: Array = _camp_jobs.keys()
		var first_id: String = str(jkeys[0])
		if _step_camp_job(_camp_jobs[first_id], start_usec, false):
			_camp_jobs.erase(first_id)

func _create_camp_job(camp_spec: Dictionary) -> Dictionary:
	var camp_id: String = str(camp_spec["id"])
	var c_dir: Vector3 = (camp_spec["dir"] as Vector3).normalized()
	var c_basis: Basis
	if camp_spec.has("right_vec") and camp_spec.has("fwd_vec"):
		c_basis = Basis(camp_spec["right_vec"], c_dir, camp_spec["fwd_vec"]).orthonormalized()
	else:
		c_basis = _tangent_basis(c_dir)
	var surf: Vector3 = biome_manager.get_planet_surface_pos(c_dir)

	var camp_node := Node3D.new()
	camp_node.name = "LooterCamp_%s" % camp_id
	add_child(camp_node)
	camp_node.global_transform = Transform3D(c_basis, surf)

	var rng := RandomNumberGenerator.new()
	rng.seed = int(camp_spec.get("seed", camp_id.hash())) ^ (int(biome_manager.world_seed) * 2654435761)
	var props_out: Array[Dictionary] = []

	var items: Array[Dictionary] = [
		{"type": "camp_fire_pit", "x": 0.0, "z": 0.0, "yaw": rng.randf_range(0.0, TAU), "hp": 360.0, "sink": 0.04},
		{"type": "camp_watchtower", "x": 0.0, "z": -12.6, "yaw": 0.0, "hp": 420.0, "sink": 0.14},
		{"type": "camp_raider_tent", "x": -9.2, "z": -3.2, "yaw": 1.15, "hp": 240.0, "sink": 0.08},
		{"type": "camp_stylized_tent", "x": 9.4, "z": -2.4, "yaw": -1.35, "hp": 240.0, "sink": 0.08},
		{"type": "camp_raider_tent", "x": -7.8, "z": 7.6, "yaw": 2.35, "hp": 240.0, "sink": 0.08},
		{"type": "camp_table", "x": 3.4, "z": 3.2, "yaw": -0.65, "hp": 65.0, "sink": 0.02},
		{"type": "camp_woodpile", "x": -2.8, "z": 2.6, "yaw": 0.42, "hp": 70.0, "sink": 0.02},
		{"type": "crates", "x": 5.2, "z": 4.4, "yaw": 0.85, "hp": 50.0, "sink": 0.02},
		{"type": "barrels", "x": -5.6, "z": 1.8, "yaw": -0.5, "hp": 55.0, "sink": 0.02},
		{"type": "barrel_explosive", "x": 6.4, "z": -7.5, "yaw": 0.2, "hp": 26.0, "sink": 0.02},
		{"type": "barrel_explosive", "x": -6.8, "z": -8.2, "yaw": 1.1, "hp": 26.0, "sink": 0.02},
	]
	for ring_ang_deg in [35.0, 75.0, 115.0, 245.0, 285.0, 325.0]:
		var rad_a: float = deg_to_rad(ring_ang_deg)
		var r_m: float = 15.2
		var px: float = sin(rad_a) * r_m
		var pz: float = cos(rad_a) * r_m
		var wall_type: String = "camp_palisade" if (int(ring_ang_deg) % 2 == 1 and absf(ring_ang_deg - 180.0) > 40.0) else "camp_barricade"
		items.append({
			"type": wall_type,
			"x": px,
			"z": pz,
			"yaw": rad_a + PI,
			"hp": 180.0 if wall_type == "camp_palisade" else 115.0,
			"sink": 0.10,
		})
	return {
		"camp_id": camp_id,
		"spec": camp_spec,
		"c_dir": c_dir,
		"c_basis": c_basis,
		"surf": surf,
		"node": camp_node,
		"props": props_out,
		"items": items,
		"next_idx": 0,
	}

func _step_camp_job(cjob: Dictionary, start_usec: int, force_sync: bool) -> bool:
	var camp_id: String = str(cjob["camp_id"])
	var camp_spec: Dictionary = cjob["spec"]
	var c_dir: Vector3 = cjob["c_dir"]
	var c_basis: Basis = cjob["c_basis"]
	var surf: Vector3 = cjob["surf"]
	var camp_node: Node3D = cjob["node"]
	var props_out: Array[Dictionary] = cjob["props"]
	var items: Array = cjob["items"]
	var idx: int = int(cjob["next_idx"])
	var spawned_here: int = 0
	while idx < items.size():
		if not force_sync and (spawned_here >= 4 or (spawned_here >= 1 and (Time.get_ticks_usec() - start_usec) >= LOAD_BUDGET_USEC)):
			cjob["next_idx"] = idx
			return false
		var it: Dictionary = items[idx]
		idx += 1
		var ptype: String = str(it["type"])
		var scn: PackedScene = _prop_scene_cache.get(ptype, null)
		if scn == null:
			continue
		var px: float = float(it["x"])
		var pz: float = float(it["z"])
		var p_dir: Vector3 = (c_dir * PLANET_RADIUS + c_basis.x * px + c_basis.z * pz).normalized()
		var p_surf: Vector3 = biome_manager.get_planet_surface_pos(p_dir) - p_dir * float(it.get("sink", 0.04))
		var p_norm: Vector3 = p_dir
		var p_fwd: Vector3 = (c_basis.z - p_norm * c_basis.z.dot(p_norm)).normalized()
		var p_right: Vector3 = p_norm.cross(p_fwd).normalized()
		var p_basis := Basis(p_right, p_norm, p_right.cross(p_norm).normalized()).rotated(p_norm, float(it.get("yaw", 0.0)))
		var world_xf := Transform3D(p_basis, p_surf)
		var inst := scn.instantiate() as Node3D
		if inst == null:
			continue
		camp_node.add_child(inst)
		inst.global_transform = world_xf
		_configure_loose_prop_visuals(inst, ptype)
		var b_spec: Array = _prop_box_spec(ptype)
		var prop_rec: Dictionary = {
			"type": ptype,
			"node": inst,
			"pos": p_surf,
			"xf": inst.global_transform,
			"box_spec": b_spec,
			"hp": float(it.get("hp", 120.0)),
			"broken": false,
			"body": null,
		}
		_attach_prop_collider(inst, ptype, prop_rec)
		props_out.append(prop_rec)
		if ptype == "camp_fire_pit":
			var fire_light := OmniLight3D.new()
			fire_light.name = "CampfireLight"
			fire_light.position = Vector3(0.0, 0.55, 0.0)
			fire_light.light_color = Color(1.0, 0.54, 0.20)
			fire_light.light_energy = 2.8
			fire_light.omni_range = 16.0
			fire_light.omni_attenuation = 1.4
			inst.add_child(fire_light)
			var ember_mi := MeshInstance3D.new()
			var ember_sph := SphereMesh.new()
			ember_sph.radius = 0.24
			ember_sph.height = 0.22
			ember_mi.mesh = ember_sph
			ember_mi.position = Vector3(0.0, 0.16, 0.0)
			ember_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var ember_mat := StandardMaterial3D.new()
			ember_mat.albedo_color = Color(1.0, 0.38, 0.08)
			ember_mat.emission_enabled = true
			ember_mat.emission = Color(1.0, 0.45, 0.10)
			ember_mat.emission_energy_multiplier = 3.8
			ember_mi.material_override = ember_mat
			inst.add_child(ember_mi)
		spawned_here += 1

	cjob["next_idx"] = idx
	if idx < items.size():
		return false

	var patrol_pts: Array[Vector3] = []
	for p_ang in [0.0, 1.25, 2.51, 3.77, 5.02]:
		var pr_m: float = 6.2 if int(p_ang * 10.0) % 2 == 0 else 10.8
		var gx: float = cos(p_ang) * pr_m
		var gz: float = sin(p_ang) * pr_m
		var g_dir: Vector3 = (c_dir * PLANET_RADIUS + c_basis.x * gx + c_basis.z * gz).normalized()
		patrol_pts.append(biome_manager.get_planet_surface_pos(g_dir) + g_dir * 0.06)

	var entry: Dictionary = {
		"spec": camp_spec,
		"node": camp_node,
		"props": props_out,
		"patrol_points": patrol_pts,
		"center_pos": surf,
		"dir": c_dir,
	}
	active_camps[camp_id] = entry
	camp_loaded.emit(camp_id, entry)
	return true

func _spawn_looter_camp(camp_spec: Dictionary) -> void:
	var cjob := _create_camp_job(camp_spec)
	_step_camp_job(cjob, Time.get_ticks_usec(), true)

func _damage_settlement_prop(prop_rec: Dictionary, raw_dmg: float, hit_pos: Vector3, imp_speed: float = 10.0) -> Dictionary:
	if bool(prop_rec.get("broken", false)):
		return {"hit": false}
	var cur_hp: float = float(prop_rec.get("hp", 45.0)) - raw_dmg
	prop_rec["hp"] = cur_hp
	if cur_hp <= 0.0:
		prop_rec["broken"] = true
		var pnode: Node3D = prop_rec.get("node", null)
		if pnode != null and is_instance_valid(pnode):
			pnode.visible = false
		var mm: MultiMesh = prop_rec.get("mm", null)
		if mm != null and is_instance_valid(mm):
			var mm_idx: int = int(prop_rec.get("mm_idx", -1))
			if mm_idx >= 0 and mm_idx < mm.instance_count:
				mm.set_instance_transform(mm_idx, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3.ZERO))
		var pcol: CollisionShape3D = prop_rec.get("col", null)
		if pcol != null and is_instance_valid(pcol):
			pcol.disabled = true
			pcol.shape = null
		var pbody: StaticBody3D = prop_rec.get("body", null)
		if pnode != null and is_instance_valid(pbody):
			pbody.collision_layer = 0
			for ch in pbody.get_children():
				if ch is CollisionShape3D:
					(ch as CollisionShape3D).disabled = true

		var ptype: String = str(prop_rec.get("type", "crates"))
		var p_pos: Vector3 = prop_rec.get("pos", hit_pos)
		var p_up: Vector3 = p_pos.normalized() if p_pos.length_squared() > 1.0 else Vector3.UP
		var push_dir: Vector3 = (p_pos - hit_pos).slide(p_up).normalized()
		if push_dir.length_squared() < 0.05:
			push_dir = (p_pos.cross(Vector3.RIGHT)).normalized()
			if push_dir.length_squared() < 0.05:
				push_dir = Vector3.FORWARD

		var fx_pool = _get_fx_pool()
		if fx_pool != null:
			var minfo: Dictionary = _extract_prop_mesh_info(ptype)
			if not minfo.is_empty() and ptype not in ["arch", "crystal", "fountain", "camp_watchtower", "camp_raider_tent", "camp_stylized_tent", "camp_fire_pit", "camp_palisade"]:
				var p_xf: Transform3D = prop_rec.get("xf", Transform3D(Basis.IDENTITY, p_pos))
				var b_sp: Array = prop_rec.get("box_spec", _prop_box_spec(ptype))
				var half_ex: Vector3 = (b_sp[0] as Vector3) * 0.5
				var col_off: Vector3 = b_sp[1]
				var v_boost: float = clampf(imp_speed * 0.72, 5.5, 16.0)
				var lin_v: Vector3 = push_dir * v_boost + p_up * randf_range(2.8, 7.2)
				if ptype == "barrel_explosive":
					lin_v += p_up * 8.0
				var ang_v: Vector3 = p_up.cross(push_dir) * randf_range(4.2, 8.8) + Vector3(randf_range(-2.2, 2.2), randf_range(-2.2, 2.2), randf_range(-2.2, 2.2))
				fx_pool.spawn_dynamic_rigid(
					minfo.get("mesh", null),
					p_xf,
					half_ex,
					lin_v,
					ang_v,
					26.0 if ptype != "container" else 140.0,
					minfo.get("mat", null),
					4.0,
					col_off
				)
			var mk: String = _prop_material_archetype(ptype)
			fx_pool.spawn_shard_burst(p_pos + p_up * 0.45, p_up, 8, mk, 13.0, Vector2(0.20, 0.48), 0.7)
		elif weapon_fx_ref and is_instance_valid(weapon_fx_ref) and weapon_fx_ref.has_method("spawn_debris_burst"):
			var col_f := Color(0.55, 0.80, 0.95) if ptype == "crystal" else (Color(0.52, 0.36, 0.22) if ptype in ["bench", "stall", "crates"] else Color(0.45, 0.48, 0.52))
			weapon_fx_ref.spawn_debris_burst(hit_pos, p_up, 8, col_f, 11.0, Vector2(0.12, 0.30))

		if ptype == "barrel_explosive" and _barrel_chain_depth < 3:
			_barrel_chain_depth += 1
			if weapon_fx_ref and is_instance_valid(weapon_fx_ref) and weapon_fx_ref.has_method("spawn_explosion"):
				weapon_fx_ref.spawn_explosion(p_pos + p_up * 0.55, 8.5)
			if audio_mgr_ref and is_instance_valid(audio_mgr_ref) and audio_mgr_ref.has_method("play_explosion_sfx"):
				audio_mgr_ref.play_explosion_sfx(p_pos)
			if zombie_mgr_ref and is_instance_valid(zombie_mgr_ref) and zombie_mgr_ref.has_method("apply_explosion_damage"):
				zombie_mgr_ref.apply_explosion_damage(p_pos, 9.0, 260.0)
			if npc_mgr_ref and is_instance_valid(npc_mgr_ref) and npc_mgr_ref.has_method("apply_explosion_damage"):
				npc_mgr_ref.apply_explosion_damage(p_pos, 9.0, 260.0)
			apply_explosion_damage(p_pos, 9.0, 260.0)
			_barrel_chain_depth = maxi(0, _barrel_chain_depth - 1)

		return {"hit": true, "broken": true, "hit_prop": true, "collapsed": false, "type": ptype, "mass_tier": ("heavy" if ptype in ["container", "arch", "fountain"] else "light")}
	return {"hit": true, "broken": false, "hit_prop": true, "collapsed": false}

func damage_building_hit(
	collider: Object,
	shape_idx: int,
	hit_pos: Vector3,
	raw_damage: float,
	source_kind: String
) -> Dictionary:
	if collider == null:
		return {"hit": false}

	# 1. Player-placed fortification / living modules
	if collider.has_meta("buildable_module_ref"):
		var mod = collider.get_meta("buildable_module_ref")
		if mod != null and is_instance_valid(mod) and mod.has_method("apply_damage"):
			var res: Dictionary = mod.apply_damage(raw_damage, source_kind, hit_pos)
			res["hit"] = true
			res["hit_module"] = true
			res["collapsed"] = false
			return res

	# 2. Destructible street, park & batched MultiMesh props
	if collider.has_meta("settlement_prop_batch"):
		var p_arr: Array = collider.get_meta("settlement_prop_batch")
		var sb := collider as StaticBody3D
		if sb != null:
			var oid: int = sb.shape_find_owner(shape_idx)
			var owner_obj := sb.shape_owner_get_owner(oid)
			if owner_obj and owner_obj.has_meta("prop_idx"):
				var pid: int = int(owner_obj.get_meta("prop_idx"))
				if pid >= 0 and pid < p_arr.size():
					return _damage_settlement_prop(p_arr[pid], raw_damage, hit_pos)
	if collider.has_meta("settlement_prop_ref"):
		var prop_rec: Dictionary = collider.get_meta("settlement_prop_ref")
		return _damage_settlement_prop(prop_rec, raw_damage, hit_pos)

	# 3. Modular DestructibleBuilding piece-by-piece destruction
	if collider.has_meta("building_ref"):
		var b_obj = collider.get_meta("building_ref")
		if b_obj is DestructibleBuildingClass and is_instance_valid(b_obj):
			var pidx: int = b_obj.resolve_piece_index_from_shape(shape_idx)
			if pidx >= 0:
				return b_obj.apply_piece_damage(pidx, raw_damage, hit_pos, source_kind)
		elif b_obj is EnterableBuildingClass and is_instance_valid(b_obj):
			var eb_pidx: int = b_obj.resolve_piece_index_from_shape(shape_idx)
			if eb_pidx >= 0:
				return b_obj.apply_piece_damage(eb_pidx, raw_damage, hit_pos, source_kind)
			return b_obj.apply_damage(raw_damage, hit_pos, source_kind)

	# 4. Curated EnterableBuilding destruction fallback via enterable_building_ref
	if collider.has_meta("enterable_building_ref"):
		var eb = collider.get_meta("enterable_building_ref")
		if eb != null and is_instance_valid(eb):
			if eb.has_method("resolve_piece_index_from_shape"):
				var eb_p2: int = eb.resolve_piece_index_from_shape(shape_idx)
				if eb_p2 >= 0 and eb.has_method("apply_piece_damage"):
					return eb.apply_piece_damage(eb_p2, raw_damage, hit_pos, source_kind)
			if eb.has_method("apply_damage"):
				return eb.apply_damage(raw_damage, hit_pos, source_kind)

	return {"hit": false}

func apply_explosion_damage(impact_pos: Vector3, blast_radius: float, base_damage: float = 420.0) -> Dictionary:
	var modules_hit: int = 0
	var modules_broken: int = 0
	if base_build_mgr_ref and is_instance_valid(base_build_mgr_ref) and base_build_mgr_ref.has_method("apply_radial_damage"):
		var m_res: Dictionary = base_build_mgr_ref.apply_radial_damage(impact_pos, blast_radius, base_damage, "explosion")
		modules_hit = int(m_res.get("hit_count", 0))
		modules_broken = int(m_res.get("broken_count", 0))

	var pieces_broken: int = modules_broken
	var collapsed_cnt: int = 0
	var b_hits: int = 0

	for b in _active_buildings.duplicate():
		if not is_instance_valid(b):
			continue
		if b.global_position.distance_to(impact_pos) > float(b.footprint_radius) + blast_radius + 4.5:
			continue
		if b is DestructibleBuildingClass:
			var db_res: Dictionary = (b as DestructibleBuildingClass).apply_explosion_damage(impact_pos, blast_radius, base_damage)
			if int(db_res.get("pieces_hit", 0)) > 0:
				b_hits += 1
			pieces_broken += int(db_res.get("pieces_broken", 0))
			if bool(db_res.get("collapsed", false)):
				collapsed_cnt += 1
		elif b is EnterableBuildingClass:
			var eb_res: Dictionary = (b as EnterableBuildingClass).apply_explosion_damage(impact_pos, blast_radius, base_damage)
			if bool(eb_res.get("hit", false)):
				b_hits += 1
			if bool(eb_res.get("collapsed", false)):
				collapsed_cnt += 1
				pieces_broken += 1

	for cid in active_clusters.keys():
		var props: Array = active_clusters[cid].get("props", [])
		for pr in props:
			if bool(pr.get("broken", false)):
				continue
			var pr_pos: Vector3 = pr.get("pos", Vector3.ZERO)
			if pr_pos.length_squared() > 1.0 and pr_pos.distance_to(impact_pos) <= blast_radius + 1.5:
				var pres: Dictionary = _damage_settlement_prop(pr, base_damage, pr_pos)
				if bool(pres.get("broken", false)):
					pieces_broken += 1
	for rid in active_roadside.keys():
		for pr in active_roadside[rid].get("props", []):
			if bool(pr.get("broken", false)):
				continue
			var pr_pos: Vector3 = pr.get("pos", Vector3.ZERO)
			if pr_pos.length_squared() > 1.0 and pr_pos.distance_to(impact_pos) <= blast_radius + 1.5:
				var pres: Dictionary = _damage_settlement_prop(pr, base_damage, pr_pos)
				if bool(pres.get("broken", false)):
					pieces_broken += 1
	for cpid in active_camps.keys():
		for pr in active_camps[cpid].get("props", []):
			if bool(pr.get("broken", false)):
				continue
			var pr_pos: Vector3 = pr.get("pos", Vector3.ZERO)
			if pr_pos.length_squared() > 1.0 and pr_pos.distance_to(impact_pos) <= blast_radius + 1.5:
				var pres: Dictionary = _damage_settlement_prop(pr, base_damage, pr_pos)
				if bool(pres.get("broken", false)):
					pieces_broken += 1

	return {
		"hit": (modules_hit > 0 or b_hits > 0 or pieces_broken > 0),
		"modules_hit": modules_hit,
		"modules_broken": modules_broken,
		"buildings_hit": b_hits,
		"broken_pieces": pieces_broken,
		"collapsed_buildings": collapsed_cnt,
	}

func apply_vehicle_impact(impact_pos: Vector3, speed_kmh: float, dv_mag: float) -> Dictionary:
	if speed_kmh < 20.0 or dv_mag < 2.8:
		return {"hit": false, "broken_pieces": 0, "collapsed": false}
	var dmg: float = clampf((speed_kmh - 14.0) * 4.2 + dv_mag * 10.0, 35.0, 360.0)
	var hit_any: bool = false
	var broken_cnt: int = 0
	var collapsed_any: bool = false

	if base_build_mgr_ref and is_instance_valid(base_build_mgr_ref) and base_build_mgr_ref.has_method("apply_radial_damage"):
		var m_res: Dictionary = base_build_mgr_ref.apply_radial_damage(impact_pos, 2.5, dmg, "vehicle")
		if int(m_res.get("hit_count", 0)) > 0:
			hit_any = true
		broken_cnt += int(m_res.get("broken_count", 0))

	for b in _active_buildings.duplicate():
		if not is_instance_valid(b):
			continue
		if b.global_position.distance_to(impact_pos) > float(b.footprint_radius) + 3.8:
			continue
		if b is DestructibleBuildingClass:
			var dr: Dictionary = (b as DestructibleBuildingClass).apply_vehicle_impact_at(impact_pos, speed_kmh, dv_mag)
			if bool(dr.get("hit", false)):
				hit_any = true
			broken_cnt += int(dr.get("broken_pieces", 0))
			if bool(dr.get("collapsed", false)):
				collapsed_any = true
		elif b is EnterableBuildingClass:
			var eb := b as EnterableBuildingClass
			if eb.is_point_inside_footprint(impact_pos, 2.4):
				var er: Dictionary = eb.apply_vehicle_impact_at(impact_pos, speed_kmh, dv_mag)
				if bool(er.get("hit", false)):
					hit_any = true
				if bool(er.get("piece_broken", false)):
					broken_cnt += 1
				if bool(er.get("collapsed", false)):
					collapsed_any = true
					broken_cnt += 1

	var light_smash_cnt: int = 0
	for cid in active_clusters.keys():
		var props: Array = active_clusters[cid].get("props", [])
		for pr in props:
			if bool(pr.get("broken", false)):
				continue
			var pr_pos: Vector3 = pr.get("pos", Vector3.ZERO)
			if pr_pos.length_squared() > 1.0 and pr_pos.distance_to(impact_pos) <= 2.8:
				var pres: Dictionary = _damage_settlement_prop(pr, dmg, impact_pos, speed_kmh * 0.28)
				if bool(pres.get("hit", false)):
					hit_any = true
				if bool(pres.get("broken", false)):
					broken_cnt += 1
					if str(pres.get("mass_tier", "light")) == "light":
						light_smash_cnt += 1
	for rid in active_roadside.keys():
		for pr in active_roadside[rid].get("props", []):
			if bool(pr.get("broken", false)):
				continue
			var pr_pos: Vector3 = pr.get("pos", Vector3.ZERO)
			if pr_pos.length_squared() > 1.0 and pr_pos.distance_to(impact_pos) <= 2.8:
				var pres: Dictionary = _damage_settlement_prop(pr, dmg, impact_pos, speed_kmh * 0.28)
				if bool(pres.get("hit", false)):
					hit_any = true
				if bool(pres.get("broken", false)):
					broken_cnt += 1
					if str(pres.get("mass_tier", "light")) == "light":
						light_smash_cnt += 1
	for cpid in active_camps.keys():
		for pr in active_camps[cpid].get("props", []):
			if bool(pr.get("broken", false)):
				continue
			var pr_pos: Vector3 = pr.get("pos", Vector3.ZERO)
			if pr_pos.length_squared() > 1.0 and pr_pos.distance_to(impact_pos) <= 2.8:
				var pres: Dictionary = _damage_settlement_prop(pr, dmg, impact_pos, speed_kmh * 0.28)
				if bool(pres.get("hit", false)):
					hit_any = true
				if bool(pres.get("broken", false)):
					broken_cnt += 1
					if str(pres.get("mass_tier", "light")) == "light":
						light_smash_cnt += 1

	return {
		"hit": hit_any,
		"broken_pieces": broken_cnt,
		"collapsed": collapsed_any,
		"light_props_smashed": light_smash_cnt,
	}
