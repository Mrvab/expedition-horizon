class_name EcosystemHydrator
extends Node

## EcosystemHydrator (Tier-0 <-> Tier-2 Bridge)
## Strictly obeys the non-player-following invariant: NEVER fabricates new enemies,
## looters, or wildlife around the player. Only hydrates groups that ALREADY exist
## inside EcosystemSimulator within HYDRATE_RADIUS_M, enforcing joint actor caps
## from PerformanceMonitor and max 1 actor spawn per frame.

const Types = preload("res://scripts/ecosystem/ecosystem_types.gd")
const PLANET_RADIUS: float = 3000.0
const HYDRATE_RADIUS_M: float = 145.0
const DEHYDRATE_RADIUS_M: float = 185.0
const SCAN_INTERVAL: float = 0.22

var ecosystem_sim: RefCounted = null
var biome_manager: RefCounted = null
var perf_monitor: Node = null
var zombie_manager: Node = null
var npc_manager: Node = null
var wildlife_manager: Node = null
var focus_node: Node3D = null

var _scan_accum: float = 0.25
var _hydrated_group_ids: Dictionary = {} # group_id -> faction
var _pending_spawns: Array[Dictionary] = []

func set_refs(
	sim: RefCounted,
	bm: RefCounted,
	pm: Node,
	zm: Node,
	nm: Node,
	wm: Node,
	target: Node3D
) -> void:
	ecosystem_sim = sim
	biome_manager = bm
	perf_monitor = pm
	zombie_manager = zm
	npc_manager = nm
	wildlife_manager = wm
	focus_node = target

func set_focus_node(target: Node3D) -> void:
	focus_node = target

func _process(delta: float) -> void:
	if ecosystem_sim == null or focus_node == null or not is_instance_valid(focus_node):
		return

	var frame_start_us: int = Time.get_ticks_usec()
	_scan_accum += delta
	if _scan_accum >= SCAN_INTERVAL:
		_scan_accum = 0.0
		reconcile_bubble()

	# Strictly max 1 actor hydration per frame, skipped if frame is already busy
	if not _pending_spawns.is_empty():
		var can_spawn: bool = true
		if perf_monitor and is_instance_valid(perf_monitor) and perf_monitor.has_method("can_hydrate_this_frame"):
			can_spawn = perf_monitor.can_hydrate_this_frame(frame_start_us)
		if can_spawn:
			_process_one_pending_spawn()

func reconcile_bubble(force_immediate: bool = false) -> void:
	if ecosystem_sim == null or focus_node == null or not is_instance_valid(focus_node):
		return
	var f_dir: Vector3 = focus_node.global_position.normalized()
	if f_dir.length_squared() < 0.1:
		return

	var max_total: int = 18
	var max_z: int = 9
	var max_n: int = 10
	var max_a: int = 7
	if perf_monitor and is_instance_valid(perf_monitor):
		max_total = int(perf_monitor.get_max_total_actors())
		max_z = int(perf_monitor.get_max_zombies())
		max_n = int(perf_monitor.get_max_npcs())
		max_a = int(perf_monitor.get_max_animals())

	# 1. Dehydrate groups beyond hysteresis radius
	var to_dehydrate: Array[int] = []
	for gid_v in _hydrated_group_ids.keys():
		var gid: int = int(gid_v)
		if not ecosystem_sim.groups.has(gid):
			to_dehydrate.append(gid)
			continue
		var g: Dictionary = ecosystem_sim.groups[gid]
		var dist_m: float = f_dir.angle_to(g["dir"]) * PLANET_RADIUS
		if dist_m > DEHYDRATE_RADIUS_M:
			to_dehydrate.append(gid)
	for gid in to_dehydrate:
		_dehydrate_group(gid)

	# 2. Query candidates already inside HYDRATE_RADIUS_M and prioritize combat/raiding + nearest
	var cands: Array[Dictionary] = ecosystem_sim.query_groups_in_radius(f_dir, HYDRATE_RADIUS_M)
	cands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa: float = f_dir.angle_to(a["dir"]) * PLANET_RADIUS - (42.0 if int(a["intent"]) in [Types.GroupIntent.RAID, Types.GroupIntent.SIEGE] else 0.0)
		var pb: float = f_dir.angle_to(b["dir"]) * PLANET_RADIUS - (42.0 if int(b["intent"]) in [Types.GroupIntent.RAID, Types.GroupIntent.SIEGE] else 0.0)
		return pa < pb
	)

	var cur_z: int = _count_zombies()
	var cur_n: int = _count_npcs()
	var cur_a: int = _count_animals()
	var cur_total: int = cur_z + cur_n + cur_a + _pending_spawns.size()

	for g in cands:
		var gid: int = int(g["id"])
		var fac: int = int(g["faction"])
		if fac == Types.Faction.WILDLIFE_BIRD:
			continue
		if _hydrated_group_ids.has(gid) or bool(g.get("hydrated", false)):
			continue
		var living_members: Array[Dictionary] = []
		for m in g.get("members", []):
			if bool((m as Dictionary).get("alive", false)):
				living_members.append(m)
		if living_members.is_empty():
			continue

		var need: int = living_members.size()
		var avail_total: int = max_total - cur_total
		if avail_total <= 0:
			continue
		var avail_fac: int = 0
		match fac:
			Types.Faction.ZOMBIE:
				avail_fac = max_z - cur_z
			Types.Faction.SETTLEMENT, Types.Faction.LOOTER:
				avail_fac = max_n - cur_n
			Types.Faction.WILDLIFE_HERBIVORE, Types.Faction.WILDLIFE_PREDATOR:
				avail_fac = max_a - cur_a
			_:
				continue
		var take_n: int = mini(need, mini(avail_total, avail_fac))
		if take_n <= 0:
			continue
		match fac:
			Types.Faction.ZOMBIE:
				cur_z += take_n
			Types.Faction.SETTLEMENT, Types.Faction.LOOTER:
				cur_n += take_n
			Types.Faction.WILDLIFE_HERBIVORE, Types.Faction.WILDLIFE_PREDATOR:
				cur_a += take_n
		cur_total += take_n
		g["hydrated"] = true
		_hydrated_group_ids[gid] = fac
		for idx in range(take_n):
			_pending_spawns.append({
				"group_id": gid,
				"faction": fac,
				"member": living_members[idx],
				"member_idx": idx,
				"group_dir": g["dir"],
				"vel_dir": g["vel_dir"],
				"target_dir": g["target_dir"],
				"intent": int(g["intent"]),
				"home_id": str(g.get("home_id", "")),
				"label": str(g.get("label", "")),
			})

	if force_immediate:
		while not _pending_spawns.is_empty():
			_process_one_pending_spawn()

func _process_one_pending_spawn() -> void:
	if _pending_spawns.is_empty():
		return
	var job: Dictionary = _pending_spawns.pop_front()
	var gid: int = int(job["group_id"])
	if not _hydrated_group_ids.has(gid):
		return
	var fac: int = int(job["faction"])
	var g_dir: Vector3 = job["group_dir"]
	var m_idx: int = int(job["member_idx"])
	var arb: Vector3 = Vector3.FORWARD if absf(g_dir.z) < 0.9 else Vector3.RIGHT
	var t1: Vector3 = arb.slide(g_dir).normalized()
	var t2: Vector3 = g_dir.cross(t1).normalized()
	var ang: float = float(m_idx) * 2.15
	var rad: float = 1.6 + float(m_idx % 3) * 1.45
	var off_dir: Vector3 = (g_dir + (t1 * cos(ang) + t2 * sin(ang)) * (rad / PLANET_RADIUS)).normalized()
	var h: float = float(biome_manager.get_height_3d(off_dir)) if biome_manager else 20.0
	var w_pos: Vector3 = off_dir * (PLANET_RADIUS + h) + off_dir * 0.08
	var face_d: Vector3 = job["vel_dir"]
	var mem: Dictionary = job["member"]

	match fac:
		Types.Faction.ZOMBIE:
			if zombie_manager and zombie_manager.has_method("spawn_hydrated_zombie"):
				zombie_manager.spawn_hydrated_zombie(
					gid, int(mem["id"]), int(mem.get("variant", 0)), float(mem.get("hp", 90.0)), w_pos, face_d, job["target_dir"]
				)
		Types.Faction.WILDLIFE_HERBIVORE, Types.Faction.WILDLIFE_PREDATOR:
			if wildlife_manager and wildlife_manager.has_method("spawn_hydrated_animal"):
				wildlife_manager.spawn_hydrated_animal(
					int(mem.get("species", Types.SpeciesId.DEER)), gid, int(mem["id"]), float(mem.get("hp", 65.0)), w_pos, face_d, int(job["intent"]), job["target_dir"]
				)
		Types.Faction.SETTLEMENT, Types.Faction.LOOTER:
			if npc_manager and npc_manager.has_method("spawn_hydrated_party_member"):
				npc_manager.spawn_hydrated_party_member(
					gid, int(mem["id"]), int(mem.get("npc_type", 1 if fac == Types.Faction.SETTLEMENT else 2)),
					int(mem.get("weapon_id", 3)), float(mem.get("hp", 110.0)), w_pos,
					str(job["home_id"]), str(job["label"]), job["target_dir"]
				)

func _dehydrate_group(gid: int) -> void:
	var fac: int = int(_hydrated_group_ids.get(gid, -1))
	_hydrated_group_ids.erase(gid)
	for i in range(_pending_spawns.size() - 1, -1, -1):
		if int(_pending_spawns[i]["group_id"]) == gid:
			_pending_spawns.remove_at(i)
	var centroid := Vector3.ZERO
	match fac:
		Types.Faction.ZOMBIE:
			if zombie_manager and zombie_manager.has_method("dehydrate_group"):
				centroid = zombie_manager.dehydrate_group(gid)
		Types.Faction.WILDLIFE_HERBIVORE, Types.Faction.WILDLIFE_PREDATOR:
			if wildlife_manager and wildlife_manager.has_method("dehydrate_group"):
				centroid = wildlife_manager.dehydrate_group(gid)
		Types.Faction.SETTLEMENT, Types.Faction.LOOTER:
			if npc_manager and npc_manager.has_method("dehydrate_group"):
				centroid = npc_manager.dehydrate_group(gid)
	if ecosystem_sim:
		ecosystem_sim.sync_group_dehydrate(gid, centroid)

func _count_zombies() -> int:
	return zombie_manager.zombies.size() if (zombie_manager and "zombies" in zombie_manager) else 0

func _count_npcs() -> int:
	return npc_manager.npcs.size() if (npc_manager and "npcs" in npc_manager) else 0

func _count_animals() -> int:
	return wildlife_manager.animals.size() if (wildlife_manager and "animals" in wildlife_manager) else 0

func get_actor_counts() -> Dictionary:
	var z: int = _count_zombies()
	var n: int = _count_npcs()
	var a: int = _count_animals()
	return {"zombies": z, "npcs": n, "animals": a, "total": z + n + a, "pending": _pending_spawns.size()}

func clear_all() -> void:
	_hydrated_group_ids.clear()
	_pending_spawns.clear()
