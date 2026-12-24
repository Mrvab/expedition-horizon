class_name NPCManager
extends Node3D

## NPCManager
## Streams and coordinates the 3 humanoid NPC archetypes across settlements and biome camps:
## - Cities & Villages: Neutral citizens + Helper guards (per-settlement tolerance meter)
## - Biome Looter Camps: Aggressive Looters across Jungle, Foothills, Mountain, and Glacier
## Handles mutual target queries, player/vehicle/explosion damage routing, and population lifecycle.

const NPCCharacterClass = preload("res://scripts/npcs/npc_character.gd")
const NPCScene: PackedScene = preload("res://scenes/npcs/npc_character.tscn")
const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const SettlementLayoutClass = preload("res://scripts/world/settlement_layout.gd")
const WeaponCatalogClass = preload("res://scripts/weapons/weapon_catalog.gd")

const STREAM_SPAWN_RADIUS_M: float = 235.0
const DESPAWN_RADIUS_M: float = 290.0
const CORPSE_LINGER_SECONDS: float = 6.5

var biome_manager: RefCounted = null
var player_character: Node3D = null
var active_vehicle: Node3D = null
var settlement_manager: Node = null
var zombie_manager: Node = null
var weapon_fx_ref: Node = null
var audio_manager: Node = null
var hud: Node = null
var vehicle_camera: Node = null
var world_streamer_ref: Node = null
var ecosystem_sim: RefCounted = null
var wildlife_manager: Node = null
var perf_monitor: Node = null
var autonomous_mode: bool = false
var is_on_foot: bool = true

var npcs: Array[NPCCharacterClass] = []
var settlement_tolerances: Dictionary = {} # settlement_id -> {"tolerance": float, "cooldown": float, "warned_stage": int, "hostile": bool, "name": String}
var _populated_clusters: Dictionary = {} # cluster_id -> true
var _populated_camps: Dictionary = {} # camp_id -> true
var _cleared_camp_respawn_timers: Dictionary = {} # camp_id -> float cooldown
var _dash_hit_cooldowns: Dictionary = {}
var _last_grass_pos: Dictionary = {} # instance_id -> Vector3
var _reconcile_timer: float = 0.25
var _shot_provoke_cooldown: float = 0.0
var _npc_pool: Array[NPCCharacterClass] = []
var _pending_npc_spawns: Array[Dictionary] = []
const MAX_NPC_POOL: int = 24

signal npc_defeated(npc: Node3D, type_id: String)
signal helper_tolerance_changed(settlement_id: String, tolerance: float, is_hostile: bool)

static func preload_assets() -> void:
	NPCCharacterClass.preload_npc_models()

func _ready() -> void:
	NPCCharacterClass.preload_npc_models()

func set_context(
	bm: RefCounted,
	pc: Node3D,
	veh: Node3D,
	sm: Node = null,
	zm: Node = null,
	wfx: Node = null,
	am: Node = null,
	hud_node: Node = null,
	cam: Node = null
) -> void:
	biome_manager = bm
	player_character = pc
	active_vehicle = veh
	settlement_manager = sm
	zombie_manager = zm
	weapon_fx_ref = wfx
	audio_manager = am
	hud = hud_node
	vehicle_camera = cam

	for npc in npcs:
		if is_instance_valid(npc):
			_wire_npc_refs(npc)

	if settlement_manager and is_instance_valid(settlement_manager):
		if settlement_manager.has_signal("cluster_unloading") and not settlement_manager.cluster_unloading.is_connected(_on_cluster_unloading):
			settlement_manager.cluster_unloading.connect(_on_cluster_unloading)
		if settlement_manager.has_signal("camp_unloading") and not settlement_manager.camp_unloading.is_connected(_on_camp_unloading):
			settlement_manager.camp_unloading.connect(_on_camp_unloading)

func _wire_npc_refs(npc: NPCCharacterClass) -> void:
	npc.set_biome_manager(biome_manager)
	npc.npc_mgr_ref = self
	npc.zombie_mgr_ref = zombie_manager
	npc.wildlife_mgr_ref = wildlife_manager
	npc.perf_monitor_ref = perf_monitor
	npc.player_ref = player_character
	npc.vehicle_ref = active_vehicle
	npc.weapon_fx_ref = weapon_fx_ref
	npc.audio_mgr_ref = audio_manager

func set_ecosystem_refs(eco_sim: RefCounted, wm: Node, pm: Node, enable_autonomous: bool = true) -> void:
	ecosystem_sim = eco_sim
	wildlife_manager = wm
	perf_monitor = pm
	autonomous_mode = enable_autonomous
	for npc in npcs:
		if is_instance_valid(npc):
			npc.wildlife_mgr_ref = wm
			npc.perf_monitor_ref = pm

func set_active_vehicle(veh: Node3D) -> void:
	active_vehicle = veh
	for npc in npcs:
		if is_instance_valid(npc):
			npc.vehicle_ref = veh

func set_zombie_manager(zm: Node) -> void:
	zombie_manager = zm
	for npc in npcs:
		if is_instance_valid(npc):
			npc.zombie_mgr_ref = zm

func set_world_streamer(ws: Node) -> void:
	world_streamer_ref = ws

func set_control_mode(on_foot: bool) -> void:
	is_on_foot = on_foot

func _get_focus_node() -> Node3D:
	if is_on_foot and player_character and is_instance_valid(player_character):
		return player_character
	if active_vehicle and is_instance_valid(active_vehicle):
		return active_vehicle
	return player_character

func _physics_process(delta: float) -> void:
	_shot_provoke_cooldown = maxf(0.0, _shot_provoke_cooldown - delta)
	_prune_cooldowns(delta)
	_update_tolerance_recovery(delta)
	_check_vehicle_impacts()
	_check_player_dash_impacts()
	_stamp_npc_grass_trails()

	_reconcile_timer -= delta
	if _reconcile_timer <= 0.0:
		_reconcile_timer = 0.65
		reconcile_population(false)
	if not _pending_npc_spawns.is_empty():
		_process_pending_npc_spawns(1)

func _stamp_npc_grass_trails() -> void:
	if not world_streamer_ref or not is_instance_valid(world_streamer_ref) or not world_streamer_ref.has_method("stamp_grass_trail"):
		return
	for n in npcs:
		if not is_instance_valid(n) or not n.is_alive():
			continue
		if not n.is_on_floor():
			continue
		var nid: int = n.get_instance_id()
		var pos: Vector3 = n.global_position
		if not _last_grass_pos.has(nid):
			_last_grass_pos[nid] = pos
			continue
		var prev: Vector3 = _last_grass_pos[nid]
		var d_sq: float = pos.distance_squared_to(prev)
		if d_sq > 25.0:
			_last_grass_pos[nid] = pos
			continue
		if d_sq < 0.55 * 0.55:
			continue
		world_streamer_ref.stamp_grass_trail(prev, pos, 0.32, 0.68, 0.08)
		_last_grass_pos[nid] = pos

func _prune_cooldowns(delta: float) -> void:
	for k in _dash_hit_cooldowns.keys():
		_dash_hit_cooldowns[k] = float(_dash_hit_cooldowns[k]) - delta
		if float(_dash_hit_cooldowns[k]) <= 0.0:
			_dash_hit_cooldowns.erase(k)
	for cid in _cleared_camp_respawn_timers.keys():
		_cleared_camp_respawn_timers[cid] = float(_cleared_camp_respawn_timers[cid]) - delta
		if float(_cleared_camp_respawn_timers[cid]) <= 0.0:
			_cleared_camp_respawn_timers.erase(cid)

func _update_tolerance_recovery(delta: float) -> void:
	var focus: Node3D = _get_focus_node()
	var focus_pos: Vector3 = focus.global_position if (focus and is_instance_valid(focus)) else Vector3.ZERO
	for sid in settlement_tolerances.keys():
		var st: Dictionary = settlement_tolerances[sid]
		st["cooldown"] = maxf(0.0, float(st.get("cooldown", 0.0)) - delta)
		if float(st["cooldown"]) <= 0.0 and float(st.get("tolerance", 100.0)) < 100.0:
			var new_tol: float = minf(100.0, float(st["tolerance"]) + 4.5 * delta)
			st["tolerance"] = new_tol
			if new_tol > 78.0:
				st["warned_stage"] = 0
			elif new_tol > 38.0:
				st["warned_stage"] = mini(int(st.get("warned_stage", 0)), 1)
			if bool(st.get("hostile", false)) and new_tol >= 65.0:
				# Pacify town Helpers if player left and tolerance cooled down
				var any_close: bool = false
				if focus_pos.length_squared() > 1.0:
					for n in npcs:
						if is_instance_valid(n) and n.home_id == sid and n.global_position.distance_to(focus_pos) < 85.0:
							any_close = true
							break
				if not any_close:
					st["hostile"] = false
					for n in npcs:
						if is_instance_valid(n) and n.home_id == sid and n.npc_type == NPCCharacterClass.NPCType.HELPER:
							n._hostile_to_player = false

func reconcile_population(force_immediate: bool = false) -> void:
	var focus: Node3D = _get_focus_node()
	if not focus or not is_instance_valid(focus) or not biome_manager or not settlement_manager:
		return
	var focus_pos: Vector3 = focus.global_position

	# Recycle corpses & distant NPCs
	for i in range(npcs.size() - 1, -1, -1):
		var npc: NPCCharacterClass = npcs[i]
		if not is_instance_valid(npc):
			npcs.remove_at(i)
			continue
		var dist: float = npc.global_position.distance_to(focus_pos)
		if (npc.ai_state == NPCCharacterClass.AIState.DEAD and npc.dead_elapsed >= CORPSE_LINGER_SECONDS) or dist > DESPAWN_RADIUS_M:
			if dist > DESPAWN_RADIUS_M and npc.home_id != "":
				_populated_clusters.erase(npc.home_id)
				_populated_camps.erase(npc.home_id)
				_purge_pending_for_home(npc.home_id)
			_last_grass_pos.erase(npc.get_instance_id())
			_recycle_npc(npc)
			npcs.remove_at(i)

	# 1. Populate loaded settlements (Cities & Villages -> Neutral + Helper NPCs)
	if "active_clusters" in settlement_manager:
		for cid in settlement_manager.active_clusters.keys():
			var c_entry: Dictionary = settlement_manager.active_clusters[cid]
			var c_spec: Dictionary = c_entry.get("spec", {})
			var c_dir: Vector3 = (c_spec.get("dir", Vector3.UP) as Vector3).normalized()
			var c_surf: Vector3 = c_dir * (biome_manager.PLANET_RADIUS + float(c_spec.get("elevation", 20.0)))
			var d_m: float = c_surf.distance_to(focus_pos)
			if not force_immediate and d_m > STREAM_SPAWN_RADIUS_M:
				continue
			if not _populated_clusters.has(cid):
				_populate_settlement(c_spec, force_immediate)
				_populated_clusters[cid] = true

	# 2. Populate loaded Looter Camps across biomes (Jungle, Foothills, Mountain, Glacier -> Looters)
	if "active_camps" in settlement_manager:
		for camp_id in settlement_manager.active_camps.keys():
			if _cleared_camp_respawn_timers.has(camp_id):
				continue
			var cp_entry: Dictionary = settlement_manager.active_camps[camp_id]
			var cp_center: Vector3 = cp_entry.get("center_pos", Vector3.ZERO)
			var d_m: float = cp_center.distance_to(focus_pos) if cp_center.length_squared() > 1.0 else INF
			if not force_immediate and d_m > STREAM_SPAWN_RADIUS_M:
				continue
			if not _populated_camps.has(camp_id):
				_populate_looter_camp(cp_entry, force_immediate)
				_populated_camps[camp_id] = true

	if force_immediate and not _pending_npc_spawns.is_empty():
		_process_pending_npc_spawns(_pending_npc_spawns.size())

func _populate_settlement(cluster_spec: Dictionary, force_immediate: bool = true) -> void:
	var cid: String = str(cluster_spec.get("id", ""))
	var cname: String = str(cluster_spec.get("name", "Settlement"))
	var is_city: bool = (str(cluster_spec.get("kind", "village")) == "city")
	var neutral_cnt: int = 8 if is_city else 5
	var helper_cnt: int = 6 if is_city else 3
	if autonomous_mode and ecosystem_sim and ecosystem_sim.settlements.has(cid):
		var s_eco: Dictionary = ecosystem_sim.settlements[cid]
		neutral_cnt = int(s_eco.get("citizens_alive", neutral_cnt))
		helper_cnt = int(s_eco.get("guards_alive", helper_cnt))
	if perf_monitor and is_instance_valid(perf_monitor) and perf_monitor.has_method("get_max_npcs"):
		var cap_n: int = int(perf_monitor.get_max_npcs())
		if neutral_cnt + helper_cnt > cap_n:
			helper_cnt = mini(helper_cnt, maxi(1, cap_n / 2))
			neutral_cnt = maxi(0, cap_n - helper_cnt)

	var rng := RandomNumberGenerator.new()
	rng.seed = int(cluster_spec.get("seed", cid.hash())) ^ 48271

	var spawn_spots: Array[Vector3] = _find_settlement_spawn_spots(cluster_spec, neutral_cnt + helper_cnt, rng)
	if spawn_spots.is_empty():
		return

	var spot_idx: int = 0
	var neutral_models: Array[String] = ["neutral_man", "neutral_woman"]
	var neutral_weapons: Array[int] = [WeaponCatalogClass.WeaponId.PISTOL_M1911, WeaponCatalogClass.WeaponId.FIRE_AXE]
	for ni in range(neutral_cnt):
		var sp_pos: Vector3 = spawn_spots[spot_idx % spawn_spots.size()]
		spot_idx += 1
		var m_key: String = neutral_models[ni % neutral_models.size()]
		var w_id: int = neutral_weapons[ni % neutral_weapons.size()]
		var pat: Array[Vector3] = [
			spawn_spots[(spot_idx + 0) % spawn_spots.size()],
			spawn_spots[(spot_idx + 1) % spawn_spots.size()],
		]
		if force_immediate:
			spawn_npc(NPCCharacterClass.NPCType.NEUTRAL, sp_pos, w_id, m_key, cid, cname, pat, rng.randi())
		else:
			_pending_npc_spawns.append({
				"type": NPCCharacterClass.NPCType.NEUTRAL,
				"pos": sp_pos,
				"weapon_id": w_id,
				"model_key": m_key,
				"home_id": cid,
				"home_name": cname,
				"patrol": pat,
				"seed": rng.randi(),
				"hostile": false,
			})

	var helper_weapons: Array[int] = [WeaponCatalogClass.WeaponId.RIFLE_AK74, WeaponCatalogClass.WeaponId.PISTOL_M1911]
	var settled_hostile: bool = is_settlement_hostile(cid)
	for hi in range(helper_cnt):
		var sp_pos: Vector3 = spawn_spots[spot_idx % spawn_spots.size()]
		spot_idx += 1
		var w_id: int = helper_weapons[hi % helper_weapons.size()]
		var pat: Array[Vector3] = [
			spawn_spots[(spot_idx + 0) % spawn_spots.size()],
			spawn_spots[(spot_idx + 2) % spawn_spots.size()],
		]
		if force_immediate:
			var npc: NPCCharacterClass = spawn_npc(NPCCharacterClass.NPCType.HELPER, sp_pos, w_id, "helper", cid, cname, pat, rng.randi())
			if npc != null and settled_hostile:
				npc._hostile_to_player = true
		else:
			_pending_npc_spawns.append({
				"type": NPCCharacterClass.NPCType.HELPER,
				"pos": sp_pos,
				"weapon_id": w_id,
				"model_key": "helper",
				"home_id": cid,
				"home_name": cname,
				"patrol": pat,
				"seed": rng.randi(),
				"hostile": settled_hostile,
			})

func _find_settlement_spawn_spots(cluster_spec: Dictionary, desired: int, rng: RandomNumberGenerator) -> Array[Vector3]:
	var spots: Array[Vector3] = []
	var clear_r: float = float(cluster_spec.get("clear_radius_m", 44.0)) - 6.0
	var min_r: float = 5.5
	var max_r: float = maxf(18.0, clear_r)
	var p_rad: float = biome_manager.PLANET_RADIUS if "PLANET_RADIUS" in biome_manager else BiomeManagerClass.PLANET_RADIUS
	var w_lvl: float = biome_manager.WATER_LEVEL if "WATER_LEVEL" in biome_manager else BiomeManagerClass.WATER_LEVEL

	for _attempt in range(desired * 10):
		if spots.size() >= desired + 3:
			break
		var ang: float = rng.randf() * TAU
		var r_m: float = rng.randf_range(min_r, max_r)
		var lxz := Vector2(cos(ang) * r_m, sin(ang) * r_m)
		if SettlementLayoutClass.query_lot_overlap(cluster_spec, lxz, 2.2):
			continue
		var zinfo: Dictionary = SettlementLayoutClass.query_local_zone(cluster_spec, lxz)
		var zname: String = str(zinfo.get("zone", "none"))
		if zname not in ["plaza", "sidewalk", "road", "park", "park_path", "lot_apron"]:
			continue
		var cand_dir: Vector3 = SettlementLayoutClass.local_xz_to_dir(cluster_spec, lxz, p_rad)
		var h: float = biome_manager.get_height_3d(cand_dir)
		if h < w_lvl + 1.8:
			continue
		var world_pos: Vector3 = cand_dir * (p_rad + h) + cand_dir * 0.08
		if settlement_manager.has_method("is_point_inside_building_footprint") and settlement_manager.is_point_inside_building_footprint(world_pos, 1.4):
			continue
		var too_close: bool = false
		for existing in spots:
			if existing.distance_to(world_pos) < 4.5:
				too_close = true
				break
		if not too_close:
			spots.append(world_pos)
	return spots

func _populate_looter_camp(camp_entry: Dictionary, force_immediate: bool = true) -> void:
	var camp_spec: Dictionary = camp_entry.get("spec", {})
	var camp_id: String = str(camp_spec.get("id", ""))
	var camp_name: String = str(camp_spec.get("name", "Looter Camp"))
	var patrol_pts: Array = camp_entry.get("patrol_points", [])
	if patrol_pts.is_empty():
		var c_pos: Vector3 = camp_entry.get("center_pos", Vector3.ZERO)
		if c_pos.length_squared() > 1.0:
			patrol_pts = [c_pos + Vector3(4.0, 0.0, 0.0), c_pos + Vector3(-4.0, 0.0, 4.0)]
	if patrol_pts.is_empty():
		return

	var typed_patrol: Array[Vector3] = []
	for pt in patrol_pts:
		typed_patrol.append(pt as Vector3)

	var rng := RandomNumberGenerator.new()
	rng.seed = int(camp_spec.get("seed", camp_id.hash())) ^ 91373
	var models: Array[String] = ["looter", "looter_variant", "looter", "looter_variant"]
	var weapons: Array[int] = [
		WeaponCatalogClass.WeaponId.RIFLE_AK74,
		WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12,
		WeaponCatalogClass.WeaponId.PISTOL_M1911,
		WeaponCatalogClass.WeaponId.RIFLE_AK74,
	]
	var looter_target_cnt: int = 5
	if autonomous_mode and ecosystem_sim and ecosystem_sim.looter_camps.has(camp_id):
		looter_target_cnt = int(ecosystem_sim.looter_camps[camp_id].get("members_alive", 5))
	if perf_monitor and is_instance_valid(perf_monitor) and perf_monitor.has_method("get_max_npcs"):
		looter_target_cnt = mini(looter_target_cnt, int(perf_monitor.get_max_npcs()))
	for li in range(looter_target_cnt):
		var sp_pos: Vector3 = typed_patrol[li % typed_patrol.size()]
		var offset: Vector3 = (camp_entry["spec"]["right_vec"] as Vector3) * rng.randf_range(-1.4, 1.4) + (camp_entry["spec"]["fwd_vec"] as Vector3) * rng.randf_range(-1.4, 1.4)
		var p_up: Vector3 = sp_pos.normalized()
		var adj_dir: Vector3 = (sp_pos + offset).normalized()
		var h: float = biome_manager.get_height_3d(adj_dir) if biome_manager else 20.0
		var p_rad: float = biome_manager.PLANET_RADIUS if biome_manager else BiomeManagerClass.PLANET_RADIUS
		var g_pos: Vector3 = adj_dir * (p_rad + h) + adj_dir * 0.08
		if g_pos.distance_to(camp_entry.get("center_pos", g_pos)) < 2.1:
			g_pos = sp_pos + p_up * 0.08
		if force_immediate:
			spawn_npc(
				NPCCharacterClass.NPCType.LOOTER,
				g_pos,
				weapons[li % weapons.size()],
				models[li % models.size()],
				camp_id,
				camp_name,
				typed_patrol,
				rng.randi()
			)
		else:
			_pending_npc_spawns.append({
				"type": NPCCharacterClass.NPCType.LOOTER,
				"pos": g_pos,
				"weapon_id": weapons[li % weapons.size()],
				"model_key": models[li % models.size()],
				"home_id": camp_id,
				"home_name": camp_name,
				"patrol": typed_patrol,
				"seed": rng.randi(),
				"hostile": true,
			})

func _acquire_npc_from_pool(model_key: String) -> NPCCharacterClass:
	for i in range(_npc_pool.size() - 1, -1, -1):
		var cand: NPCCharacterClass = _npc_pool[i]
		if not is_instance_valid(cand):
			_npc_pool.remove_at(i)
			continue
		if str(cand.get_meta("_built_model_key", "")) == model_key:
			_npc_pool.remove_at(i)
			return cand
	while not _npc_pool.is_empty():
		var fallback: NPCCharacterClass = _npc_pool.pop_back()
		if is_instance_valid(fallback):
			return fallback
	return null

func _recycle_npc(npc: NPCCharacterClass) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	_dash_hit_cooldowns.erase(npc.get_instance_id())
	if _npc_pool.size() >= MAX_NPC_POOL:
		npc.queue_free()
		return
	npc.deactivate_to_pool()
	_npc_pool.append(npc)

func _purge_pending_for_home(home_id_val: String) -> void:
	for i in range(_pending_npc_spawns.size() - 1, -1, -1):
		if str(_pending_npc_spawns[i].get("home_id", "")) == home_id_val:
			_pending_npc_spawns.remove_at(i)

func _process_pending_npc_spawns(budget: int) -> void:
	var spawned: int = 0
	while not _pending_npc_spawns.is_empty() and spawned < budget:
		var job: Dictionary = _pending_npc_spawns.pop_front()
		var npc: NPCCharacterClass = spawn_npc(
			int(job["type"]) as NPCCharacterClass.NPCType,
			job["pos"] as Vector3,
			int(job["weapon_id"]),
			str(job["model_key"]),
			str(job["home_id"]),
			str(job["home_name"]),
			job["patrol"] as Array[Vector3],
			int(job["seed"])
		)
		if npc != null and bool(job.get("hostile", false)):
			npc._hostile_to_player = true
		spawned += 1

func spawn_npc(
	p_type: NPCCharacterClass.NPCType,
	world_pos: Vector3,
	p_weapon_id: int = -1,
	p_model_key: String = "",
	p_home_id: String = "",
	p_home_name: String = "",
	p_patrol: Array[Vector3] = [],
	p_seed: int = 1
) -> NPCCharacterClass:
	var use_model: String = p_model_key
	if use_model == "":
		match p_type:
			NPCCharacterClass.NPCType.NEUTRAL:
				use_model = "neutral_man" if (p_seed % 2 == 0) else "neutral_woman"
			NPCCharacterClass.NPCType.HELPER:
				use_model = "helper"
			NPCCharacterClass.NPCType.LOOTER:
				use_model = "looter" if (p_seed % 2 == 0) else "looter_variant"

	var use_weapon: int = p_weapon_id
	if use_weapon < 0:
		match p_type:
			NPCCharacterClass.NPCType.NEUTRAL:
				use_weapon = WeaponCatalogClass.WeaponId.PISTOL_M1911
			NPCCharacterClass.NPCType.HELPER:
				use_weapon = WeaponCatalogClass.WeaponId.RIFLE_AK74
			NPCCharacterClass.NPCType.LOOTER:
				use_weapon = WeaponCatalogClass.WeaponId.RIFLE_AK74

	var npc: NPCCharacterClass = _acquire_npc_from_pool(use_model)
	var from_pool: bool = (npc != null)
	if npc == null:
		npc = NPCScene.instantiate() as NPCCharacterClass
		if not npc:
			return null
		add_child(npc)
		npc.died.connect(_on_npc_died)
	elif not npc.died.is_connected(_on_npc_died):
		npc.died.connect(_on_npc_died)

	_wire_npc_refs(npc)
	var surf_up: Vector3 = world_pos.normalized() if world_pos.length_squared() > 1.0 else Vector3.UP
	npc.global_position = world_pos
	npc.align_to_surface_normal(surf_up)
	npc.configure(p_type, use_model, use_weapon, p_home_id, p_home_name, surf_up, p_patrol, p_seed)
	npcs.append(npc)
	return npc

func spawn_hydrated_party_member(
	p_group_id: int,
	p_member_id: int,
	p_type_idx: int,
	p_weapon_id: int,
	p_hp: float,
	world_pos: Vector3,
	p_home_id: String,
	p_home_name: String,
	p_eco_target_dir: Vector3 = Vector3.ZERO
) -> NPCCharacterClass:
	var t_enum: NPCCharacterClass.NPCType = clampi(p_type_idx, 0, 2) as NPCCharacterClass.NPCType
	var npc: NPCCharacterClass = spawn_npc(t_enum, world_pos, p_weapon_id, "", p_home_id, p_home_name, [], p_group_id * 31 + p_member_id)
	if npc:
		npc.group_id = p_group_id
		npc.member_id = p_member_id
		npc.eco_target_dir = p_eco_target_dir
		npc.health = clampf(p_hp, 1.0, npc.max_health)
	return npc

func dehydrate_group(p_group_id: int) -> Vector3:
	var sum_dir := Vector3.ZERO
	var count: int = 0
	for i in range(npcs.size() - 1, -1, -1):
		var n: NPCCharacterClass = npcs[i]
		if not is_instance_valid(n):
			npcs.remove_at(i)
			continue
		if n.group_id != p_group_id:
			continue
		if n.is_alive():
			sum_dir += n.global_position.normalized()
			count += 1
			if ecosystem_sim:
				ecosystem_sim.sync_member_damage(p_group_id, n.member_id, n.health, true)
		elif ecosystem_sim:
			ecosystem_sim.sync_member_damage(p_group_id, n.member_id, 0.0, false)
		npcs.remove_at(i)
		_recycle_npc(n)
	return (sum_dir / float(count)).normalized() if count > 0 else Vector3.ZERO

func _on_npc_died(npc: Node3D) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	var npc_c := npc as NPCCharacterClass
	if ecosystem_sim and npc_c.group_id > 0:
		ecosystem_sim.sync_member_damage(npc_c.group_id, npc_c.member_id, 0.0, false)
	elif ecosystem_sim and npc_c.home_id != "":
		if npc_c.npc_type == NPCCharacterClass.NPCType.LOOTER and ecosystem_sim.looter_camps.has(npc_c.home_id):
			var c_eco: Dictionary = ecosystem_sim.looter_camps[npc_c.home_id]
			c_eco["members_alive"] = maxi(0, int(c_eco["members_alive"]) - 1)
		elif ecosystem_sim.settlements.has(npc_c.home_id):
			var s_eco: Dictionary = ecosystem_sim.settlements[npc_c.home_id]
			if npc_c.npc_type == NPCCharacterClass.NPCType.HELPER:
				s_eco["guards_alive"] = maxi(int(s_eco["min_guards"]), int(s_eco["guards_alive"]) - 1)
			elif npc_c.npc_type == NPCCharacterClass.NPCType.NEUTRAL:
				s_eco["citizens_alive"] = maxi(int(s_eco["min_citizens"]), int(s_eco["citizens_alive"]) - 1)
	npc_defeated.emit(npc, npc_c.get_type_id())
	if npc_c.npc_type == NPCCharacterClass.NPCType.LOOTER and npc_c.home_id != "" and npc_c.group_id <= 0:
		var alive_in_camp: int = 0
		for n in npcs:
			if is_instance_valid(n) and n != npc_c and n.home_id == npc_c.home_id and n.is_alive():
				alive_in_camp += 1
		if alive_in_camp == 0:
			_cleared_camp_respawn_timers[npc_c.home_id] = 95.0
			if hud and hud.has_method("show_npc_alert"):
				hud.show_npc_alert("Raider Camp Cleared", "All looters neutralized at %s" % npc_c.home_name, Color(0.45, 0.92, 0.62))

func _on_cluster_unloading(cluster_id: String) -> void:
	_populated_clusters.erase(cluster_id)
	_purge_pending_for_home(cluster_id)
	for i in range(npcs.size() - 1, -1, -1):
		var n: NPCCharacterClass = npcs[i]
		if not is_instance_valid(n):
			npcs.remove_at(i)
			continue
		if n.home_id == cluster_id:
			_recycle_npc(n)
			npcs.remove_at(i)

func _on_camp_unloading(camp_id: String) -> void:
	_populated_camps.erase(camp_id)
	_purge_pending_for_home(camp_id)
	for i in range(npcs.size() - 1, -1, -1):
		var n: NPCCharacterClass = npcs[i]
		if not is_instance_valid(n):
			npcs.remove_at(i)
			continue
		if n.home_id == camp_id:
			_recycle_npc(n)
			npcs.remove_at(i)

func get_settlement_tolerance(settlement_id: String) -> float:
	if settlement_id == "" or not settlement_tolerances.has(settlement_id):
		return 100.0
	return float(settlement_tolerances[settlement_id].get("tolerance", 100.0))

func is_settlement_hostile(settlement_id: String) -> bool:
	if settlement_id == "" or not settlement_tolerances.has(settlement_id):
		return false
	return bool(settlement_tolerances[settlement_id].get("hostile", false))

func reduce_settlement_tolerance(settlement_id: String, amount: float, home_name: String = "") -> float:
	if settlement_id == "":
		return 100.0
	if not settlement_tolerances.has(settlement_id):
		settlement_tolerances[settlement_id] = {
			"tolerance": 100.0,
			"cooldown": 0.0,
			"warned_stage": 0,
			"hostile": false,
			"name": home_name if home_name != "" else settlement_id,
		}
	var st: Dictionary = settlement_tolerances[settlement_id]
	var prev_tol: float = float(st["tolerance"])
	var new_tol: float = maxf(0.0, prev_tol - maxf(0.0, amount))
	st["tolerance"] = new_tol
	st["cooldown"] = 6.5
	var s_name: String = str(st.get("name", home_name if home_name != "" else "Settlement"))
	var stage: int = int(st.get("warned_stage", 0))

	if new_tol <= 0.0:
		if not bool(st["hostile"]):
			st["hostile"] = true
			st["warned_stage"] = 3
			for n in npcs:
				if is_instance_valid(n) and n.home_id == settlement_id and n.npc_type == NPCCharacterClass.NPCType.HELPER:
					n._hostile_to_player = true
			if hud and hud.has_method("show_npc_alert"):
				hud.show_npc_alert("Tolerance Exceeded!", "%s Helpers are now attacking!" % s_name, Color(1.0, 0.34, 0.28))
	elif new_tol <= 35.0 and stage < 2:
		st["warned_stage"] = 2
		if hud and hud.has_method("show_npc_alert"):
			hud.show_npc_alert("Final Warning (%d%% Tolerance)" % int(roundf(new_tol)), "%s guards are backing away—stand down!" % s_name, Color(1.0, 0.56, 0.22))
	elif new_tol <= 78.0 and stage < 1:
		st["warned_stage"] = 1
		if hud and hud.has_method("show_npc_alert"):
			hud.show_npc_alert("Helpers Avoiding Conflict (%d%% Tolerance)" % int(roundf(new_tol)), "Hold your fire inside %s" % s_name, Color(0.98, 0.86, 0.35))

	helper_tolerance_changed.emit(settlement_id, new_tol, bool(st["hostile"]))
	return new_tol

func alert_settlement_neutral_attacked(settlement_id: String, pos: Vector3) -> void:
	for n in npcs:
		if not is_instance_valid(n) or not n.is_alive():
			continue
		if n.npc_type == NPCCharacterClass.NPCType.NEUTRAL and (n.home_id == settlement_id or n.global_position.distance_to(pos) <= 38.0):
			n._hostile_to_player = true
	if settlement_id != "":
		reduce_settlement_tolerance(settlement_id, 52.0)

func notify_player_shot_near(hit_pos: Vector3, shooter_pos: Vector3) -> void:
	if _shot_provoke_cooldown > 0.0:
		return
	# Don't penalize player shots fired in defense against Zombies or Looters nearby
	if zombie_manager and is_instance_valid(zombie_manager) and "zombies" in zombie_manager:
		for z in zombie_manager.zombies:
			if is_instance_valid(z) and int(z.ai_state) != 5:
				if z.global_position.distance_to(hit_pos) < 16.0 or z.global_position.distance_to(shooter_pos) < 22.0:
					return
	for n in npcs:
		if is_instance_valid(n) and n.is_alive() and n.npc_type == NPCCharacterClass.NPCType.LOOTER:
			if n.global_position.distance_to(hit_pos) < 18.0 or n.global_position.distance_to(shooter_pos) < 26.0:
				return

	for n in npcs:
		if not is_instance_valid(n) or not n.is_alive():
			continue
		if n.npc_type == NPCCharacterClass.NPCType.HELPER:
			if n.global_position.distance_to(shooter_pos) <= 22.0 or n.global_position.distance_to(hit_pos) <= 9.0:
				_shot_provoke_cooldown = 0.85
				n.on_provoked_by_player(12.0, false)
				return

func notify_player_damaged_settlement(settlement_id: String, pos: Vector3, amount: float = 16.0) -> void:
	if settlement_id == "":
		return
	for n in npcs:
		if is_instance_valid(n) and n.is_alive() and n.npc_type == NPCCharacterClass.NPCType.HELPER and n.home_id == settlement_id:
			if n.global_position.distance_to(pos) <= 65.0:
				n.on_provoked_by_player(amount, false)
				return

func get_living_npcs_near(pos: Vector3, radius_m: float) -> Array[NPCCharacterClass]:
	var out: Array[NPCCharacterClass] = []
	for npc in npcs:
		if is_instance_valid(npc) and npc.is_alive():
			if npc.global_position.distance_to(pos) <= radius_m:
				out.append(npc)
	return out

func get_living_npc_count(type_filter: int = -1) -> int:
	var c: int = 0
	for n in npcs:
		if is_instance_valid(n) and n.is_alive():
			if type_filter < 0 or int(n.npc_type) == type_filter:
				c += 1
	return c

func apply_projectile_hit(
	npc: NPCCharacterClass,
	hit_pos: Vector3,
	shot_dir: Vector3,
	damage: float,
	knockback: float,
	one_shot: bool = false,
	allow_headshot: bool = true,
	shooter: Node = null
) -> Dictionary:
	if not npc or not is_instance_valid(npc) or npc.ai_state == NPCCharacterClass.AIState.DEAD:
		return {"hit": false, "killed": false, "headshot": false, "damage": 0.0}

	var up_n: Vector3 = npc.global_position.normalized() if npc.global_position.length_squared() > 1.0 else Vector3.UP
	var n_head: Vector3 = npc.global_position + up_n * 1.48
	var is_headshot: bool = allow_headshot and hit_pos.distance_to(n_head) <= 0.34
	var final_dmg: float = damage * (1.75 if is_headshot else 1.0)
	var imp: Vector3 = shot_dir.slide(up_n).normalized() * knockback + up_n * (4.0 if one_shot else 1.6)
	npc.apply_hit(final_dmg, imp, false, one_shot, shooter if shooter else player_character)
	return {
		"hit": true,
		"killed": (npc.ai_state == NPCCharacterClass.AIState.DEAD),
		"headshot": is_headshot,
		"damage": final_dmg,
		"npc_type": int(npc.npc_type),
	}

func perform_melee_attack(
	origin_pos: Vector3,
	forward_dir: Vector3,
	planet_up: Vector3,
	damage: float,
	attack_range: float = 3.2,
	arc_dot: float = -0.15,
	knockback: float = 13.0,
	one_shot: bool = false,
	attacker: Node = null
) -> int:
	var fwd_flat: Vector3 = forward_dir.slide(planet_up).normalized()
	if fwd_flat.is_zero_approx():
		return 0

	var hits: int = 0
	for n in npcs:
		if not is_instance_valid(n) or not n.is_alive():
			continue
		var dvec: Vector3 = n.global_position - origin_pos
		var dflat: Vector3 = dvec.slide(planet_up)
		var dist: float = dflat.length()
		if dist > attack_range + 0.45 or absf(dvec.dot(planet_up)) > 2.4:
			continue
		var dir_to: Vector3 = dflat / maxf(dist, 0.001)
		if dist > 0.95 and fwd_flat.dot(dir_to) < arc_dot:
			continue
		var imp: Vector3 = dir_to * knockback + planet_up * 2.4
		n.apply_hit(damage, imp, false, one_shot, attacker if attacker else player_character)
		hits += 1
	if hits > 0 and audio_manager and audio_manager.has_method("play_melee_hit_sfx"):
		audio_manager.play_melee_hit_sfx(origin_pos)
	return hits

func perform_player_shove(
	origin_pos: Vector3,
	forward_dir: Vector3,
	planet_up: Vector3,
	attacker: Node = null
) -> int:
	return perform_melee_attack(origin_pos, forward_dir, planet_up, 20.0, 2.75, -0.05, 11.0, false, attacker)

func apply_explosion_damage(
	impact_pos: Vector3,
	blast_radius: float,
	damage: float,
	knockback: float = 13.0,
	one_shot: bool = false,
	attacker: Node = null
) -> int:
	var hits: int = 0
	for n in npcs:
		if not is_instance_valid(n) or not n.is_alive():
			continue
		var n_up: Vector3 = n.global_position.normalized() if n.global_position.length_squared() > 1.0 else Vector3.UP
		var torso_pos: Vector3 = n.global_position + n_up * 0.95
		var dist: float = minf(n.global_position.distance_to(impact_pos), torso_pos.distance_to(impact_pos))
		if dist <= blast_radius:
			var away: Vector3 = (torso_pos - impact_pos).slide(n_up).normalized()
			if away.is_zero_approx():
				away = (-n.global_transform.basis.z).slide(n_up).normalized()
			var falloff: float = clampf(1.0 - (dist / maxf(blast_radius, 0.1)) * 0.45, 0.45, 1.0)
			var imp: Vector3 = away * (knockback * falloff) + n_up * (7.2 * falloff)
			n.apply_hit(damage, imp, false, one_shot, attacker if attacker else player_character)
			hits += 1
	return hits

func _check_vehicle_impacts() -> void:
	if not active_vehicle or not is_instance_valid(active_vehicle):
		return
	var v_vel: Vector3 = Vector3.ZERO
	if "linear_velocity" in active_vehicle:
		v_vel = active_vehicle.linear_velocity
	var speed_kmh: float = v_vel.length() * 3.6
	if speed_kmh < 18.0:
		return

	var v_pos: Vector3 = active_vehicle.global_position
	for n in npcs:
		if not is_instance_valid(n) or not n.is_alive():
			continue
		var d: float = n.global_position.distance_to(v_pos)
		if d <= 2.45:
			var up_n: Vector3 = n.global_position.normalized()
			var knock_dir: Vector3 = v_vel.slide(up_n).normalized()
			if knock_dir.is_zero_approx():
				knock_dir = (n.global_position - v_pos).slide(up_n).normalized()
			var impact_dmg: float = clampf((speed_kmh - 14.0) * 3.5, 42.0, 220.0)
			var imp: Vector3 = knock_dir * clampf(speed_kmh * 0.36, 9.0, 24.0) + up_n * 5.0
			n.apply_hit(impact_dmg, imp, true, speed_kmh >= 36.0, player_character)
			if active_vehicle is RigidBody3D:
				(active_vehicle as RigidBody3D).apply_central_impulse(-knock_dir * 85.0)
			if vehicle_camera and vehicle_camera.has_method("trigger_impact_shake"):
				vehicle_camera.trigger_impact_shake(clampf(speed_kmh / 95.0, 0.18, 0.65))

func _check_player_dash_impacts() -> void:
	if not is_on_foot or not player_character or not is_instance_valid(player_character):
		return
	if not bool(player_character.get("is_dashing")):
		return
	var p_pos: Vector3 = player_character.global_position
	var p_up: Vector3 = p_pos.normalized()
	for n in npcs:
		if not is_instance_valid(n) or not n.is_alive():
			continue
		var nid: int = n.get_instance_id()
		if _dash_hit_cooldowns.has(nid):
			continue
		if n.global_position.distance_to(p_pos) <= 1.75:
			_dash_hit_cooldowns[nid] = 0.55
			var away: Vector3 = (n.global_position - p_pos).slide(p_up).normalized()
			if away.is_zero_approx():
				away = (-player_character.global_transform.basis.z).slide(p_up).normalized()
			n.apply_hit(45.0, away * 12.0 + p_up * 3.5, false, false, player_character)
			if hud and hud.has_method("show_hitmarker"):
				hud.show_hitmarker(n.ai_state == NPCCharacterClass.AIState.DEAD)

func get_total_npcs() -> int:
	return npcs.size()

func clear_all() -> void:
	for n in npcs:
		if is_instance_valid(n):
			n.queue_free()
	npcs.clear()
	for pn in _npc_pool:
		if is_instance_valid(pn):
			pn.queue_free()
	_npc_pool.clear()
	_pending_npc_spawns.clear()
	settlement_tolerances.clear()
	_populated_clusters.clear()
	_populated_camps.clear()
	_cleared_camp_respawn_timers.clear()
	_dash_hit_cooldowns.clear()
	_last_grass_pos.clear()
