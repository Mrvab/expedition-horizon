class_name EcosystemSimulator
extends RefCounted

## EcosystemSimulator (Tier-0 Data-Only Global A-Life)
## Simulates the entire R=3000m Cube-Sphere planet autonomously with ZERO scene-tree
## nodes and ZERO player-following spawning:
## - Drifting spherical weather fronts (rainstorms, blizzards, fog banks, auroras, highs)
## - Persistent settlements (protected minimum garrisons so towns never turn empty)
## - Persistent looter camps + active raid / scavenge parties traveling across the globe
## - Persistent roaming zombie hordes attracted by noise & settlements
## - Persistent wildlife herds, predators, and soaring sky bird flocks
## - Round-robin time-sliced stepping capped by PerformanceMonitor's microsecond budget

const Types = preload("res://scripts/ecosystem/ecosystem_types.gd")
const SpatialHashClass = preload("res://scripts/ecosystem/ecosystem_spatial_hash.gd")
const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")

const PLANET_RADIUS: float = 3000.0
const WATER_LEVEL: float = 14.0
const SIM_STEP_INTERVAL: float = 0.10
const MAX_GROUP_DT: float = 2.0
const MAX_EVENTS: int = 64
const SAFE_SPAWN_RADIUS_M: float = 95.0

const ECO_DENSITY_VERSION: int = 2
const MIN_CITY_GUARDS: int = 3
const MIN_CITY_CITIZENS: int = 3
const MIN_VILLAGE_GUARDS: int = 2
const MIN_VILLAGE_CITIZENS: int = 2

const TARGET_ZOMBIE_HORDES: int = 96
const TARGET_LOOTER_SCOUTS: int = 20
const TARGET_BIRD_FLOCKS: int = 24
const TARGET_WILDLIFE_COUNTS: Array[Dictionary] = [
	{"sp": Types.SpeciesId.DEER, "cnt": 24},
	{"sp": Types.SpeciesId.BOAR, "cnt": 20},
	{"sp": Types.SpeciesId.ELK, "cnt": 18},
	{"sp": Types.SpeciesId.CARIBOU, "cnt": 16},
	{"sp": Types.SpeciesId.WOLF, "cnt": 20},
	{"sp": Types.SpeciesId.COYOTE, "cnt": 20},
]

var density_version: int = ECO_DENSITY_VERSION

var biome_manager: RefCounted = null
var world_seed: int = 42
var sim_time: float = 0.0
var _sim_accum: float = 0.0
var _next_group_id: int = 1
var _dirty_save: bool = false
var last_step_usec: int = 0
var last_step_items: int = 0

var spatial_hash: SpatialHashClass = SpatialHashClass.new()

var weather_cells: Array[Dictionary] = []
var settlements: Dictionary = {}   # settlement_id -> Dictionary
var looter_camps: Dictionary = {}  # camp_id -> Dictionary
var groups: Dictionary = {}        # group_id (int) -> Dictionary
var recent_events: Array[Dictionary] = []

var _group_cursor: int = 0
var _group_ids_cache: PackedInt32Array = PackedInt32Array()
var _group_ids_dirty: bool = true
var _weather_cursor: int = 0
var _settlement_cursor: int = 0
var _camp_cursor: int = 0
var _settlement_keys: Array[String] = []
var _camp_keys: Array[String] = []
var _query_buf: PackedInt32Array = PackedInt32Array()
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _last_day_cache: float = 0.0
var _last_tod_cache: float = 9.5
var _repro_accum: float = 0.0

signal event_logged(ev: Dictionary)

func _init(p_bm: RefCounted = null, p_seed: int = 42) -> void:
	world_seed = p_seed
	biome_manager = p_bm
	_rng.seed = p_seed ^ 0x51A7BEEF

func set_biome_manager(p_bm: RefCounted) -> void:
	biome_manager = p_bm

func is_dirty() -> bool:
	return _dirty_save

func clear_dirty() -> void:
	_dirty_save = false

func _mark_dirty() -> void:
	_dirty_save = true

func _rebuild_id_caches() -> void:
	_group_ids_cache.clear()
	for gid in groups.keys():
		_group_ids_cache.append(int(gid))
	_group_ids_dirty = false

func _format_tod(tod: float) -> String:
	var mins: int = int(fmod(tod + 24.0, 24.0) * 60.0)
	return "%02d:%02d" % [(mins / 60) % 24, mins % 60]

func _log_event(category: String, dir: Vector3, text: String, severity: int = 0) -> void:
	var ev: Dictionary = {
		"world_day": _last_day_cache,
		"time_str": _format_tod(_last_tod_cache),
		"sim_time": sim_time,
		"category": category,
		"dir": dir.normalized(),
		"text": text,
		"severity": severity,
	}
	recent_events.append(ev)
	if recent_events.size() > MAX_EVENTS:
		recent_events.pop_front()
	_mark_dirty()
	event_logged.emit(ev)

func initialize_for_seed(p_bm: RefCounted, p_seed: int, avoid_dir: Vector3 = Vector3.ZERO) -> void:
	biome_manager = p_bm
	world_seed = p_seed
	_rng.seed = p_seed ^ 0x51A7BEEF
	sim_time = 0.0
	_sim_accum = 0.0
	_next_group_id = 1
	_group_cursor = 0
	_weather_cursor = 0
	_settlement_cursor = 0
	_camp_cursor = 0
	weather_cells.clear()
	settlements.clear()
	looter_camps.clear()
	groups.clear()
	recent_events.clear()
	spatial_hash.clear()

	if avoid_dir.length_squared() < 0.01 and biome_manager and biome_manager.has_method("get_scenic_start_location"):
		avoid_dir = biome_manager.get_scenic_start_location().normalized()

	_init_weather_cells()
	_init_settlements()
	_init_looter_camps()
	_init_zombie_hordes(avoid_dir)
	_init_looter_scout_squads(avoid_dir)
	_init_wildlife_herds(avoid_dir)
	_init_bird_flocks()
	density_version = ECO_DENSITY_VERSION
	_rebuild_id_caches()
	_settlement_keys.assign(settlements.keys())
	_camp_keys.assign(looter_camps.keys())
	_log_event("world", avoid_dir if avoid_dir.length_squared() > 0.1 else Vector3.UP, "Autonomous biosphere online (Seed #%d)" % p_seed, 0)
	_dirty_save = true

func _random_land_dir(biome_filter: Array, avoid_dir: Vector3, min_avoid_m: float) -> Vector3:
	for _i in range(60):
		var z: float = _rng.randf_range(-0.96, 0.96)
		var theta: float = _rng.randf() * TAU
		var r: float = sqrt(maxf(0.0, 1.0 - z * z))
		var cand := Vector3(r * cos(theta), z, r * sin(theta)).normalized()
		if avoid_dir.length_squared() > 0.5 and cand.angle_to(avoid_dir) * PLANET_RADIUS < min_avoid_m:
			continue
		if biome_manager == null:
			return cand
		var h: float = biome_manager.get_height_3d(cand)
		if h < WATER_LEVEL + 2.0:
			continue
		var norm: Vector3 = biome_manager.get_normal_3d(cand)
		if norm.dot(cand) < 0.85:
			continue
		if not biome_filter.is_empty():
			var info: Dictionary = biome_manager.get_biome_info_3d(cand)
			var bt: int = int(info.get("type", 0))
			if not (bt in biome_filter):
				continue
		return cand
	return Vector3(0.35, 0.72, 0.59).normalized()

func _random_tangent_dir(unit_dir: Vector3) -> Vector3:
	var arb: Vector3 = Vector3.FORWARD if absf(unit_dir.z) < 0.9 else Vector3.RIGHT
	var t1: Vector3 = arb.slide(unit_dir).normalized()
	var t2: Vector3 = unit_dir.cross(t1).normalized()
	var ang: float = _rng.randf() * TAU
	return (t1 * cos(ang) + t2 * sin(ang)).normalized()

func _init_weather_cells() -> void:
	# 14 moving global weather cells spanning rainstorms, blizzards, fog pockets, aurora bands, and clear highs
	var layout: Array[Dictionary] = [
		{"type": Types.WeatherCellType.RAINSTORM, "cnt": 4, "r_min": 420.0, "r_max": 680.0, "spd": 6.5, "biomes": [0, 1]},
		{"type": Types.WeatherCellType.BLIZZARD, "cnt": 3, "r_min": 380.0, "r_max": 620.0, "spd": 5.8, "biomes": [2, 3]},
		{"type": Types.WeatherCellType.FOG_BANK, "cnt": 3, "r_min": 320.0, "r_max": 520.0, "spd": 3.4, "biomes": [0, 1, 2]},
		{"type": Types.WeatherCellType.AURORA_BAND, "cnt": 2, "r_min": 480.0, "r_max": 760.0, "spd": 2.6, "biomes": [3]},
		{"type": Types.WeatherCellType.CLEAR, "cnt": 2, "r_min": 500.0, "r_max": 780.0, "spd": 4.2, "biomes": []},
	]
	var cid: int = 1
	for row in layout:
		for _k in range(int(row["cnt"])):
			var d: Vector3 = _random_land_dir(row["biomes"], Vector3.ZERO, 0.0)
			var drift: Vector3 = _random_tangent_dir(d)
			var ct: int = int(row["type"])
			weather_cells.append({
				"id": cid,
				"type": ct,
				"dir": d,
				"drift_dir": drift,
				"speed_ms": float(row["spd"]) * _rng.randf_range(0.8, 1.3),
				"radius_m": _rng.randf_range(float(row["r_min"]), float(row["r_max"])),
				"intensity": _rng.randf_range(0.65, 1.0),
				"phase": _rng.randf() * TAU,
				"last_sim_time": 0.0,
				"pinned_timer": 0.0,
				"lightning_enabled": (ct == Types.WeatherCellType.RAINSTORM),
			})
			cid += 1

func _init_settlements() -> void:
	if biome_manager == null or not biome_manager.has_method("get_settlement_clusters"):
		return
	for sc in biome_manager.get_settlement_clusters():
		var sid: String = str(sc.get("id", ""))
		var is_city: bool = (str(sc.get("kind", "village")) == "city")
		var cit_cap: int = 8 if is_city else 5
		var grd_cap: int = 6 if is_city else 3
		settlements[sid] = {
			"id": sid,
			"name": str(sc.get("name", sid)),
			"kind": str(sc.get("kind", "village")),
			"biome": int(sc.get("biome", 0)),
			"dir": (sc.get("dir", Vector3.UP) as Vector3).normalized(),
			"elevation": float(sc.get("elevation", 20.0)),
			"citizens_alive": cit_cap,
			"citizens_cap": cit_cap,
			"min_citizens": MIN_CITY_CITIZENS if is_city else MIN_VILLAGE_CITIZENS,
			"guards_alive": grd_cap,
			"guards_cap": grd_cap,
			"min_guards": MIN_CITY_GUARDS if is_city else MIN_VILLAGE_GUARDS,
			"supplies": 70.0 if is_city else 50.0,
			"morale": 85.0,
			"alert_level": 0.1,
			"defense_integrity": 100.0,
			"tolerance": 100.0,
			"hostile_to_player": false,
			"under_attack_timer": 0.0,
			"patrol_cooldown": _rng.randf_range(22.0, 55.0),
			"trade_cooldown": _rng.randf_range(35.0, 80.0),
			"last_sim_time": 0.0,
		}

func _init_looter_camps() -> void:
	if biome_manager == null or not biome_manager.has_method("get_looter_camps"):
		return
	for cp in biome_manager.get_looter_camps():
		var cid: String = str(cp.get("id", ""))
		looter_camps[cid] = {
			"id": cid,
			"name": str(cp.get("name", cid)),
			"biome": int(cp.get("biome", 0)),
			"dir": (cp.get("dir", Vector3.UP) as Vector3).normalized(),
			"elevation": float(cp.get("elevation", 20.0)),
			"members_alive": 5,
			"members_cap": 5,
			"loot_supplies": 45.0,
			"morale": 78.0,
			"raid_cooldown": _rng.randf_range(22.0, 56.0),
			"scavenge_cooldown": _rng.randf_range(14.0, 38.0),
			"state": "IDLE",
			"last_sim_time": 0.0,
		}

func _init_zombie_hordes(avoid_dir: Vector3, start_idx: int = 0, count_override: int = -1) -> void:
	var horde_count: int = TARGET_ZOMBIE_HORDES if count_override < 0 else count_override
	for i in range(start_idx, start_idx + horde_count):
		var d: Vector3 = _random_land_dir([], avoid_dir, SAFE_SPAWN_RADIUS_M)
		var b_type: int = int(biome_manager.get_biome_info_3d(d).get("type", 0)) if biome_manager else 0
		var sz: int = _rng.randi_range(4, 7)
		var members: Array[Dictionary] = []
		for mi in range(sz):
			var v_idx: int = mi % 3 # Balanced Walker(0)/Runner(1)/Brute(2)
			var m_hp: float = 90.0 if v_idx == 0 else (70.0 if v_idx == 1 else 160.0)
			members.append({
				"id": mi + 1,
				"variant": v_idx,
				"hp": m_hp,
				"max_hp": m_hp,
				"alive": true,
			})
		_create_group({
			"faction": Types.Faction.ZOMBIE,
			"label": "Infected Horde #%d" % (i + 1),
			"species_or_type": "zombie_horde",
			"home_id": "",
			"home_biome": b_type,
			"dir": d,
			"vel_dir": _random_tangent_dir(d),
			"speed_ms": _rng.randf_range(1.7, 2.6),
			"intent": Types.GroupIntent.MIGRATE,
			"intent_timer": _rng.randf_range(12.0, 35.0),
			"target_dir": _random_land_dir([], d, 250.0),
			"members": members,
		})

func _pick_road_or_land_dir(avoid_dir: Vector3, min_avoid_m: float) -> Vector3:
	if biome_manager and biome_manager.get("road_network") != null:
		var rn = biome_manager.road_network
		if "segments" in rn and not (rn.segments as Array).is_empty():
			var segs: Array = rn.segments
			for _t in range(12):
				var seg: Dictionary = segs[_rng.randi() % segs.size()]
				if bool(seg.get("is_bridge", false)):
					continue
				var md: Vector3 = (seg.get("mid_dir", Vector3.UP) as Vector3).normalized()
				if avoid_dir.length_squared() > 0.5 and md.angle_to(avoid_dir) * PLANET_RADIUS < min_avoid_m:
					continue
				var off_d: Vector3 = (md + _random_tangent_dir(md) * (_rng.randf_range(8.0, 48.0) / PLANET_RADIUS)).normalized()
				if float(biome_manager.get_height_3d(off_d)) >= WATER_LEVEL + 2.0:
					return off_d
	return _random_land_dir([], avoid_dir, min_avoid_m)

func _init_looter_scout_squads(avoid_dir: Vector3, start_idx: int = 0, count_override: int = -1) -> void:
	var scout_count: int = TARGET_LOOTER_SCOUTS if count_override < 0 else count_override
	for i in range(start_idx, start_idx + scout_count):
		var d: Vector3 = _pick_road_or_land_dir(avoid_dir, 140.0)
		var b_type: int = int(biome_manager.get_biome_info_3d(d).get("type", 0)) if biome_manager else 0
		var sz: int = _rng.randi_range(2, 3)
		var members: Array[Dictionary] = []
		for mi in range(sz):
			members.append({
				"id": mi + 1,
				"npc_type": 2, # LOOTER
				"weapon_id": 3 if mi == 0 else (4 if mi == 1 else 2),
				"hp": 110.0,
				"max_hp": 110.0,
				"alive": true,
			})
		_create_group({
			"faction": Types.Faction.LOOTER,
			"label": "Road Raiders #%d" % (i + 1),
			"species_or_type": "looter_scout",
			"home_id": "",
			"home_biome": b_type,
			"dir": d,
			"vel_dir": _random_tangent_dir(d),
			"speed_ms": _rng.randf_range(2.9, 3.6),
			"intent": Types.GroupIntent.PATROL,
			"intent_timer": _rng.randf_range(24.0, 58.0),
			"target_dir": _pick_road_or_land_dir(d, 220.0),
			"members": members,
		})

func _init_wildlife_herds(avoid_dir: Vector3, existing_by_sp: Dictionary = {}) -> void:
	for hd in TARGET_WILDLIFE_COUNTS:
		var sp_id: int = int(hd["sp"])
		var need_cnt: int = maxi(0, int(hd["cnt"]) - int(existing_by_sp.get(sp_id, 0)))
		if need_cnt <= 0:
			continue
		var cfg: Dictionary = Types.SPECIES_CONFIG[sp_id]
		var biomes: Array = cfg["biomes"]
		var fac: int = int(cfg["faction"])
		for _i in range(need_cnt):
			var d: Vector3 = _random_land_dir(biomes, avoid_dir, 45.0)
			var sz: int = _rng.randi_range(int(cfg["herd_min"]), int(cfg["herd_max"]))
			var members: Array[Dictionary] = []
			for mi in range(sz):
				var hp_val: float = float(cfg["max_hp"])
				members.append({
					"id": mi + 1,
					"species": sp_id,
					"hp": hp_val,
					"max_hp": hp_val,
					"alive": true,
				})
			_create_group({
				"faction": fac,
				"label": str(cfg["name"]),
				"species_or_type": str(cfg["key"]),
				"species_id": sp_id,
				"home_id": "",
				"home_biome": int(biomes[0]) if not biomes.is_empty() else 0,
				"dir": d,
				"vel_dir": _random_tangent_dir(d),
				"speed_ms": float(cfg["walk_speed"]),
				"intent": Types.GroupIntent.GRAZE if fac == Types.Faction.WILDLIFE_HERBIVORE else Types.GroupIntent.HUNT,
				"intent_timer": _rng.randf_range(10.0, 28.0),
				"target_dir": _random_land_dir(biomes, d, 120.0),
				"hunger": _rng.randf_range(0.15, 0.55),
				"fear": 0.0,
				"members": members,
			})

func _init_bird_flocks(start_idx: int = 0, count_override: int = -1) -> void:
	var flock_cnt: int = TARGET_BIRD_FLOCKS if count_override < 0 else count_override
	for i in range(start_idx, start_idx + flock_cnt):
		var sp_id: int = Types.SpeciesId.BIRD_TERN if (i % 5 >= 3) else Types.SpeciesId.BIRD_HAWK
		var cfg: Dictionary = Types.SPECIES_CONFIG[sp_id]
		var d: Vector3 = _random_land_dir(cfg["biomes"], Vector3.ZERO, 0.0)
		var sz: int = _rng.randi_range(int(cfg["herd_min"]), int(cfg["herd_max"]))
		_create_group({
			"faction": Types.Faction.WILDLIFE_BIRD,
			"label": str(cfg["name"]) + " Flock",
			"species_or_type": str(cfg["key"]),
			"species_id": sp_id,
			"home_id": "",
			"home_biome": 3 if sp_id == Types.SpeciesId.BIRD_TERN else 0,
			"dir": d,
			"vel_dir": _random_tangent_dir(d),
			"speed_ms": float(cfg["walk_speed"]),
			"altitude_m": _rng.randf_range(34.0, 72.0),
			"intent": Types.GroupIntent.MIGRATE,
			"intent_timer": _rng.randf_range(20.0, 50.0),
			"target_dir": _random_tangent_dir(d),
			"members": [{"id": 1, "species": sp_id, "hp": 25.0, "max_hp": 25.0, "alive": true}],
			"flock_count": sz,
		})

func _create_group(spec: Dictionary) -> int:
	var gid: int = _next_group_id
	_next_group_id += 1
	var g: Dictionary = {
		"id": gid,
		"faction": int(spec.get("faction", Types.Faction.ZOMBIE)),
		"label": str(spec.get("label", "Group")),
		"species_or_type": str(spec.get("species_or_type", "unknown")),
		"species_id": int(spec.get("species_id", -1)),
		"home_id": str(spec.get("home_id", "")),
		"home_biome": int(spec.get("home_biome", 0)),
		"target_settlement_id": str(spec.get("target_settlement_id", "")),
		"dir": (spec.get("dir", Vector3.UP) as Vector3).normalized(),
		"vel_dir": (spec.get("vel_dir", Vector3.FORWARD) as Vector3).normalized(),
		"speed_ms": float(spec.get("speed_ms", 2.0)),
		"altitude_m": float(spec.get("altitude_m", 0.0)),
		"intent": int(spec.get("intent", Types.GroupIntent.IDLE)),
		"intent_timer": float(spec.get("intent_timer", 15.0)),
		"target_dir": (spec.get("target_dir", Vector3.UP) as Vector3).normalized(),
		"waypoints": spec.get("waypoints", []),
		"waypoint_idx": 0,
		"members": spec.get("members", []),
		"flock_count": int(spec.get("flock_count", 0)),
		"cargo_supplies": float(spec.get("cargo_supplies", 0.0)),
		"hunger": float(spec.get("hunger", 0.3)),
		"fear": float(spec.get("fear", 0.0)),
		"hydrated": false,
		"last_sim_time": sim_time,
		"cached_elev": 22.0,
		"cached_elev_dir": Vector3.ZERO,
		"combat_cooldown": 0.0,
	}
	if biome_manager:
		g["cached_elev"] = float(biome_manager.get_height_3d(g["dir"]))
		g["cached_elev_dir"] = g["dir"]
	groups[gid] = g
	spatial_hash.insert(gid, g["dir"])
	_group_ids_dirty = true
	return gid

func get_living_member_count(g: Dictionary) -> int:
	if int(g.get("faction", -1)) == Types.Faction.WILDLIFE_BIRD:
		return int(g.get("flock_count", 0))
	var cnt: int = 0
	for m in g.get("members", []):
		if bool((m as Dictionary).get("alive", false)):
			cnt += 1
	return cnt

## Advances Tier-0 simulation round-robin within strict microsecond wall-clock budget.
func step(delta: float, world_day: float, time_of_day: float, budget_usec: int = 250) -> void:
	_last_day_cache = world_day
	_last_tod_cache = time_of_day
	var clamped_dt: float = clampf(delta, 0.0, 0.5)
	_sim_accum += clamped_dt
	if _sim_accum < SIM_STEP_INTERVAL:
		return
	var step_dt: float = minf(_sim_accum, 0.5)
	_sim_accum = 0.0
	sim_time += step_dt

	var t0: int = Time.get_ticks_usec()
	var items_done: int = 0

	if _group_ids_dirty:
		_rebuild_id_caches()

	# 1. Weather cells (small list, update 2-4 cells per tick)
	var wc_n: int = weather_cells.size()
	if wc_n > 0:
		var wc_steps: int = mini(4, wc_n)
		for _i in range(wc_steps):
			var wc: Dictionary = weather_cells[_weather_cursor % wc_n]
			_weather_cursor = (_weather_cursor + 1) % wc_n
			_step_weather_cell(wc)
			items_done += 1

	# 2. Settlements (1-2 per tick)
	var sk_n: int = _settlement_keys.size()
	if sk_n > 0:
		var s_steps: int = mini(2, sk_n)
		for _i in range(s_steps):
			var sid: String = _settlement_keys[_settlement_cursor % sk_n]
			_settlement_cursor = (_settlement_cursor + 1) % sk_n
			_step_settlement(settlements[sid])
			items_done += 1
			if (Time.get_ticks_usec() - t0) >= budget_usec:
				last_step_usec = Time.get_ticks_usec() - t0
				last_step_items = items_done
				return

	# 3. Looter camps (1-2 per tick)
	var ck_n: int = _camp_keys.size()
	if ck_n > 0:
		var c_steps: int = mini(2, ck_n)
		for _i in range(c_steps):
			var cid: String = _camp_keys[_camp_cursor % ck_n]
			_camp_cursor = (_camp_cursor + 1) % ck_n
			_step_looter_camp(looter_camps[cid])
			items_done += 1
			if (Time.get_ticks_usec() - t0) >= budget_usec:
				last_step_usec = Time.get_ticks_usec() - t0
				last_step_items = items_done
				return

	# 4. Roaming groups (round-robin until budget_usec exhausted)
	var g_n: int = _group_ids_cache.size()
	var max_g_per_tick: int = mini(g_n, 14)
	var removed_ids: Array[int] = []
	for _i in range(max_g_per_tick):
		if g_n <= 0:
			break
		if _i > 0 and (Time.get_ticks_usec() - t0) >= budget_usec:
			break
		var gid: int = _group_ids_cache[_group_cursor % g_n]
		_group_cursor = (_group_cursor + 1) % g_n
		if not groups.has(gid):
			continue
		var g: Dictionary = groups[gid]
		var keep: bool = _step_group(g, time_of_day)
		items_done += 1
		if not keep:
			removed_ids.append(gid)
		if (Time.get_ticks_usec() - t0) >= budget_usec:
			break

	for rid in removed_ids:
		_remove_group(rid)

	# 5. Slow ecological recovery check (every ~12s virtual time)
	_repro_accum += step_dt
	if _repro_accum >= 12.0 and (Time.get_ticks_usec() - t0) < budget_usec:
		_repro_accum = 0.0
		_ecological_recovery_tick()

	last_step_usec = Time.get_ticks_usec() - t0
	last_step_items = items_done

func _remove_group(gid: int) -> void:
	groups.erase(gid)
	spatial_hash.remove(gid)
	_group_ids_dirty = true

func _advance_on_sphere(dir: Vector3, tang_dir: Vector3, dist_m: float) -> Dictionary:
	var u: Vector3 = dir.normalized()
	var t: Vector3 = tang_dir.slide(u)
	if t.length_squared() < 1e-6:
		t = _random_tangent_dir(u)
	else:
		t = t.normalized()
	var ang: float = dist_m / PLANET_RADIUS
	var next_dir: Vector3 = (u * cos(ang) + t * sin(ang)).normalized()
	var next_tan: Vector3 = (t * cos(ang) - u * sin(ang)).normalized()
	return {"dir": next_dir, "vel_dir": next_tan}

func _step_weather_cell(wc: Dictionary) -> void:
	var dt: float = clampf(sim_time - float(wc["last_sim_time"]), 0.0, MAX_GROUP_DT)
	wc["last_sim_time"] = sim_time
	if dt <= 0.0:
		return
	var pinned: float = float(wc.get("pinned_timer", 0.0))
	if pinned > 0.0:
		wc["pinned_timer"] = maxf(0.0, pinned - dt)
		return
	var adv: Dictionary = _advance_on_sphere(wc["dir"], wc["drift_dir"], float(wc["speed_ms"]) * dt)
	wc["dir"] = adv["dir"]
	wc["drift_dir"] = adv["vel_dir"]
	# Gentle trade-wind curvature so fronts swirl organically across continents
	var swirl: float = sin(sim_time * 0.04 + float(wc["phase"])) * 0.012 * dt
	wc["drift_dir"] = (wc["drift_dir"] as Vector3).rotated(wc["dir"], swirl).normalized()

## Smoothly blends regional weather cells at unit_dir (used by WeatherSystem & ecology).
func sample_weather_at(unit_dir: Vector3, _elev: float = 20.0, biome_weights: Dictionary = {}) -> Dictionary:
	var u: Vector3 = unit_dir.normalized()
	var rain: float = 0.0
	var snow: float = 0.0
	var fog: float = 0.0
	var aurora: float = 0.0
	var overcast: float = 0.0
	var storm_dark: float = 0.0
	var lightning: bool = false
	var wind_vec: Vector3 = Vector3.ZERO
	var dominant_type: int = Types.WeatherCellType.CLEAR
	var dominant_w: float = 0.0

	var glacier_w: float = float(biome_weights.get("glacier", 0.0))
	var mountain_w: float = float(biome_weights.get("mountain", 0.0))
	var cold_bias: float = clampf(glacier_w * 0.9 + mountain_w * 0.4, 0.0, 1.0)

	for wc in weather_cells:
		var cd: Vector3 = wc["dir"]
		var r_m: float = float(wc["radius_m"])
		var dist_m: float = u.angle_to(cd) * PLANET_RADIUS
		if dist_m >= r_m:
			continue
		var norm_d: float = 1.0 - (dist_m / r_m)
		var w: float = norm_d * norm_d * (3.0 - 2.0 * norm_d) * float(wc["intensity"])
		var ct: int = int(wc["type"])
		wind_vec += (wc["drift_dir"] as Vector3) * (float(wc["speed_ms"]) * w)
		match ct:
			Types.WeatherCellType.RAINSTORM:
				if cold_bias > 0.65:
					snow += w * 0.9
					overcast += w * 0.85
				else:
					rain += w
					overcast += w * 0.88
					storm_dark += w * 0.85
					if w > 0.35 and bool(wc.get("lightning_enabled", true)):
						lightning = true
			Types.WeatherCellType.BLIZZARD:
				snow += w
				overcast += w * 0.92
				storm_dark += w * 0.14
			Types.WeatherCellType.FOG_BANK:
				fog += w
				overcast += w * 0.35
			Types.WeatherCellType.AURORA_BAND:
				aurora += w
			Types.WeatherCellType.CLEAR:
				overcast -= w * 0.5
				rain -= w * 0.6
				snow -= w * 0.6
		if w > dominant_w:
			dominant_w = w
			dominant_type = ct

	rain = clampf(rain, 0.0, 1.0)
	snow = clampf(snow, 0.0, 1.0)
	fog = clampf(fog, 0.0, 1.0)
	aurora = clampf(aurora, 0.0, 1.0)
	overcast = clampf(overcast, 0.0, 1.0)
	storm_dark = clampf(storm_dark, 0.0, 1.0)

	# Derive final dominant weather type
	if snow >= 0.35 and snow >= rain:
		dominant_type = Types.WeatherCellType.BLIZZARD
	elif rain >= 0.30:
		dominant_type = Types.WeatherCellType.RAINSTORM
	elif fog >= 0.35:
		dominant_type = Types.WeatherCellType.FOG_BANK
	elif aurora >= 0.45:
		dominant_type = Types.WeatherCellType.AURORA_BAND
	else:
		dominant_type = Types.WeatherCellType.CLEAR

	return {
		"rain": rain,
		"snow": snow,
		"fog": fog,
		"aurora": aurora,
		"overcast": overcast,
		"storm_darkness": storm_dark,
		"lightning": lightning,
		"wind_vec": wind_vec,
		"dominant_type": dominant_type,
		"dominant_name": str(Types.WEATHER_CELL_NAMES.get(dominant_type, "Clear")),
	}

## User Y-key action: spawns or steers a matching regional weather front right over unit_dir.
## After a brief 6s settle window, the front resumes drifting autonomously on planetary winds.
func steer_or_spawn_weather_front(unit_dir: Vector3, cell_type: int, radius_m: float = 540.0) -> Dictionary:
	var u: Vector3 = unit_dir.normalized()
	if cell_type == Types.WeatherCellType.CLEAR:
		# Push nearby storm/fog fronts gently away so local sky clears naturally
		for wc in weather_cells:
			var ct: int = int(wc["type"])
			if ct in [Types.WeatherCellType.RAINSTORM, Types.WeatherCellType.BLIZZARD, Types.WeatherCellType.FOG_BANK]:
				if u.angle_to(wc["dir"]) * PLANET_RADIUS < float(wc["radius_m"]) * 1.1:
					var push: Vector3 = ((wc["dir"] as Vector3) - u).slide(u).normalized()
					if push.is_zero_approx():
						push = _random_tangent_dir(u)
					wc["dir"] = (u + push * ((float(wc["radius_m"]) * 1.25) / PLANET_RADIUS)).normalized()
					wc["drift_dir"] = push
					wc["pinned_timer"] = 0.0
		_mark_dirty()
		_log_event("weather", u, "Clear high-pressure ridge settled overhead", 0)
		return {}

	var best: Dictionary = {}
	var best_ang: float = INF
	for wc in weather_cells:
		if int(wc["type"]) == cell_type:
			var a: float = u.angle_to(wc["dir"])
			if a < best_ang:
				best_ang = a
				best = wc
	if best.is_empty():
		best = {
			"id": weather_cells.size() + 1,
			"type": cell_type,
			"dir": u,
			"drift_dir": _random_tangent_dir(u),
			"speed_ms": 5.5,
			"radius_m": radius_m,
			"intensity": 0.92,
			"phase": _rng.randf() * TAU,
			"last_sim_time": sim_time,
			"pinned_timer": 6.0,
			"lightning_enabled": (cell_type == Types.WeatherCellType.RAINSTORM),
		}
		weather_cells.append(best)
	else:
		best["dir"] = u
		best["radius_m"] = maxf(float(best["radius_m"]), radius_m)
		best["intensity"] = 0.95
		best["pinned_timer"] = 6.0
		best["last_sim_time"] = sim_time
	_mark_dirty()
	_log_event("weather", u, "%s front arrived overhead" % str(Types.WEATHER_CELL_NAMES.get(cell_type, "Weather")), 0)
	return best

func _step_settlement(s: Dictionary) -> void:
	var dt: float = clampf(sim_time - float(s["last_sim_time"]), 0.0, MAX_GROUP_DT)
	s["last_sim_time"] = sim_time
	if dt <= 0.0:
		return
	var is_city: bool = (str(s["kind"]) == "city")
	s["under_attack_timer"] = maxf(0.0, float(s["under_attack_timer"]) - dt)
	if float(s["under_attack_timer"]) <= 0.0:
		s["alert_level"] = move_toward(float(s["alert_level"]), 0.1, 0.02 * dt)
		s["defense_integrity"] = minf(100.0, float(s["defense_integrity"]) + 0.18 * dt)
		s["supplies"] = minf(100.0, float(s["supplies"]) + (0.08 if is_city else 0.05) * dt)
		s["morale"] = minf(100.0, float(s["morale"]) + 0.12 * dt)

	# Enforce protected minimum garrison invariant
	s["guards_alive"] = maxi(int(s["min_guards"]), int(s["guards_alive"]))
	s["citizens_alive"] = maxi(int(s["min_citizens"]), int(s["citizens_alive"]))

	# Launch guard patrols & inter-settlement trade convoys autonomously
	s["patrol_cooldown"] = float(s["patrol_cooldown"]) - dt
	if float(s["patrol_cooldown"]) <= 0.0:
		s["patrol_cooldown"] = _rng.randf_range(40.0, 75.0)
		if int(s["guards_alive"]) > int(s["min_guards"]) and _count_parties_for_home(str(s["id"])) < 3:
			_launch_settlement_party(s, Types.GroupIntent.PATROL)

	s["trade_cooldown"] = float(s["trade_cooldown"]) - dt
	if float(s["trade_cooldown"]) <= 0.0:
		s["trade_cooldown"] = _rng.randf_range(58.0, 102.0)
		if float(s["supplies"]) >= 45.0 and _count_parties_for_home(str(s["id"])) < 3:
			_launch_settlement_party(s, Types.GroupIntent.TRADE)

func _step_looter_camp(c: Dictionary) -> void:
	var dt: float = clampf(sim_time - float(c["last_sim_time"]), 0.0, MAX_GROUP_DT)
	c["last_sim_time"] = sim_time
	if dt <= 0.0:
		return
	var alive_n: int = int(c["members_alive"])
	if alive_n <= 0:
		c["state"] = "DEPLETED"
		c["raid_cooldown"] = float(c["raid_cooldown"]) - dt
		# Slow camp replenishment over long stretches if left alone
		if float(c["raid_cooldown"]) <= -180.0:
			c["members_alive"] = 2
			c["raid_cooldown"] = 60.0
			c["state"] = "RECOVERING"
			_log_event("looters", c["dir"], "New scavengers moved into %s" % str(c["name"]), 1)
		return

	c["raid_cooldown"] = float(c["raid_cooldown"]) - dt
	c["scavenge_cooldown"] = float(c["scavenge_cooldown"]) - dt
	if float(c["raid_cooldown"]) <= 0.0 and alive_n >= 2 and _count_parties_for_home(str(c["id"])) < 2:
		c["raid_cooldown"] = _rng.randf_range(52.0, 96.0)
		_launch_looter_party(c, Types.GroupIntent.RAID)
	elif float(c["scavenge_cooldown"]) <= 0.0 and alive_n >= 2 and _count_parties_for_home(str(c["id"])) < 2:
		c["scavenge_cooldown"] = _rng.randf_range(34.0, 68.0)
		_launch_looter_party(c, Types.GroupIntent.SCAVENGE)

func _count_parties_for_home(home_id: String) -> int:
	var c: int = 0
	for g in groups.values():
		if str(g.get("home_id", "")) == home_id:
			c += 1
	return c

func _pick_nearest_other_settlement(src_s: Dictionary) -> Dictionary:
	var src_id: String = str(src_s["id"])
	var src_dir: Vector3 = src_s["dir"]
	var best: Dictionary = {}
	var best_a: float = INF
	for sid in settlements.keys():
		if sid == src_id:
			continue
		var cand: Dictionary = settlements[sid]
		var a: float = src_dir.angle_to(cand["dir"])
		if a < best_a:
			best_a = a
			best = cand
	return best

func _pick_nearest_settlement_to(origin_dir: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var best_a: float = INF
	for sid in settlements.keys():
		var cand: Dictionary = settlements[sid]
		var a: float = origin_dir.angle_to(cand["dir"])
		if a < best_a:
			best_a = a
			best = cand
	return best

func _launch_settlement_party(s: Dictionary, intent: int) -> void:
	var dst: Dictionary = _pick_nearest_other_settlement(s)
	var src_dir: Vector3 = s["dir"]
	var tgt_dir: Vector3 = (dst.get("dir", _random_land_dir([], src_dir, 180.0)) as Vector3) if not dst.is_empty() else _random_land_dir([], src_dir, 180.0)
	if intent == Types.GroupIntent.PATROL:
		tgt_dir = (src_dir + _random_tangent_dir(src_dir) * (_rng.randf_range(120.0, 260.0) / PLANET_RADIUS)).normalized()
	var party_sz: int = 2
	var members: Array[Dictionary] = []
	for i in range(party_sz):
		members.append({
			"id": i + 1,
			"npc_type": 1, # HELPER
			"weapon_id": 3 if i == 0 else 2,
			"hp": 135.0,
			"max_hp": 135.0,
			"alive": true,
		})
	var label_str: String = "%s %s" % [str(s["name"]), "Convoy" if intent == Types.GroupIntent.TRADE else "Patrol"]
	_create_group({
		"faction": Types.Faction.SETTLEMENT,
		"label": label_str,
		"species_or_type": "trade_convoy" if intent == Types.GroupIntent.TRADE else "guard_patrol",
		"home_id": str(s["id"]),
		"home_biome": int(s["biome"]),
		"target_settlement_id": str(dst.get("id", "")),
		"dir": (src_dir + _random_tangent_dir(src_dir) * (24.0 / PLANET_RADIUS)).normalized(),
		"vel_dir": (tgt_dir - src_dir).slide(src_dir).normalized(),
		"speed_ms": 3.4 if intent == Types.GroupIntent.TRADE else 2.9,
		"intent": intent,
		"intent_timer": 95.0,
		"target_dir": tgt_dir,
		"members": members,
		"cargo_supplies": 15.0 if intent == Types.GroupIntent.TRADE else 0.0,
	})
	if intent == Types.GroupIntent.TRADE and not dst.is_empty():
		_log_event("settlement", src_dir, "Trade convoy left %s for %s" % [str(s["name"]), str(dst["name"])], 0)

func _launch_looter_party(c: Dictionary, intent: int) -> void:
	var src_dir: Vector3 = c["dir"]
	var target_s: Dictionary = _pick_nearest_settlement_to(src_dir)
	var tgt_dir: Vector3 = (target_s.get("dir", _random_land_dir([], src_dir, 220.0)) as Vector3) if (intent == Types.GroupIntent.RAID and not target_s.is_empty()) else _random_land_dir([], src_dir, 200.0)
	var send_cnt: int = mini(2, maxi(1, int(c["members_alive"]) - 1))
	c["members_alive"] = maxi(1, int(c["members_alive"]) - send_cnt)
	c["state"] = "RAIDING" if intent == Types.GroupIntent.RAID else "SCAVENGING"
	var members: Array[Dictionary] = []
	for i in range(send_cnt):
		members.append({
			"id": i + 1,
			"npc_type": 2, # LOOTER
			"weapon_id": 3 if i == 0 else 4,
			"hp": 110.0,
			"max_hp": 110.0,
			"alive": true,
		})
	_create_group({
		"faction": Types.Faction.LOOTER,
		"label": "%s %s" % [str(c["name"]), "Raiders" if intent == Types.GroupIntent.RAID else "Scavengers"],
		"species_or_type": "looter_raid" if intent == Types.GroupIntent.RAID else "looter_scavenge",
		"home_id": str(c["id"]),
		"home_biome": int(c["biome"]),
		"target_settlement_id": str(target_s.get("id", "")) if intent == Types.GroupIntent.RAID else "",
		"dir": (src_dir + _random_tangent_dir(src_dir) * (22.0 / PLANET_RADIUS)).normalized(),
		"vel_dir": (tgt_dir - src_dir).slide(src_dir).normalized(),
		"speed_ms": 3.5,
		"intent": intent,
		"intent_timer": 120.0,
		"target_dir": tgt_dir,
		"members": members,
	})
	if intent == Types.GroupIntent.RAID and not target_s.is_empty():
		_log_event("looters", src_dir, "Raiders departed %s toward %s" % [str(c["name"]), str(target_s["name"])], 1)

func _step_group(g: Dictionary, time_of_day: float) -> bool:
	var dt: float = clampf(sim_time - float(g["last_sim_time"]), 0.0, MAX_GROUP_DT)
	g["last_sim_time"] = sim_time
	if dt <= 0.0:
		return true

	var fac: int = int(g["faction"])
	if fac != Types.Faction.WILDLIFE_BIRD and get_living_member_count(g) <= 0:
		return false

	# Skip movement/combat simulation while embodied Tier-2 actors control this group
	if bool(g.get("hydrated", false)):
		return true

	var cur_dir: Vector3 = g["dir"]
	var wx: Dictionary = sample_weather_at(cur_dir, float(g["cached_elev"]), {})
	var stormy: bool = float(wx["rain"]) > 0.55 or float(wx["snow"]) > 0.55
	var is_night: bool = (time_of_day < 6.0 or time_of_day > 19.5)

	g["combat_cooldown"] = maxf(0.0, float(g.get("combat_cooldown", 0.0)) - dt)
	g["intent_timer"] = float(g.get("intent_timer", 10.0)) - dt
	g["fear"] = maxf(0.0, float(g.get("fear", 0.0)) - 0.08 * dt)

	# Speed modifiers from weather & time of day
	var spd: float = float(g["speed_ms"])
	if stormy:
		spd *= 0.82
	if fac == Types.Faction.ZOMBIE and is_night:
		spd *= 1.22

	# Birds just glide effortlessly over terrain on great circles
	if fac == Types.Faction.WILDLIFE_BIRD:
		var adv_b: Dictionary = _advance_on_sphere(cur_dir, g["vel_dir"], spd * dt)
		g["dir"] = adv_b["dir"]
		g["vel_dir"] = (adv_b["vel_dir"] as Vector3).rotated(adv_b["dir"], sin(sim_time * 0.2 + float(g["id"])) * 0.06 * dt).normalized()
		spatial_hash.move(int(g["id"]), g["dir"])
		return true

	# Refresh cached elevation only when group moved > 15m
	var old_elev_dir: Vector3 = g.get("cached_elev_dir", Vector3.ZERO)
	if biome_manager and (old_elev_dir.length_squared() < 0.5 or cur_dir.angle_to(old_elev_dir) * PLANET_RADIUS > 15.0):
		g["cached_elev"] = float(biome_manager.get_height_3d(cur_dir))
		g["cached_elev_dir"] = cur_dir

	# Choose / update steering target
	var tgt_dir: Vector3 = g["target_dir"]
	var dist_to_tgt: float = cur_dir.angle_to(tgt_dir) * PLANET_RADIUS
	var intent: int = int(g["intent"])

	if intent == Types.GroupIntent.GRAZE and stormy:
		g["intent"] = Types.GroupIntent.SHELTER
		g["intent_timer"] = 18.0
	elif intent == Types.GroupIntent.SHELTER and not stormy:
		g["intent"] = Types.GroupIntent.GRAZE
		g["intent_timer"] = 20.0

	if dist_to_tgt < 22.0 or float(g["intent_timer"]) <= 0.0:
		var keep_after: bool = _on_group_reached_goal(g)
		if not keep_after:
			return false
		tgt_dir = g["target_dir"]

	var steer: Vector3 = (tgt_dir - cur_dir).slide(cur_dir)
	if steer.length_squared() < 1e-6:
		steer = g["vel_dir"]
	else:
		steer = steer.normalized()

	# Ocean avoidance check (1 step ahead)
	var adv: Dictionary = _advance_on_sphere(cur_dir, steer, spd * dt)
	var cand_dir: Vector3 = adv["dir"]
	if biome_manager and float(biome_manager.get_height_3d(cand_dir)) < WATER_LEVEL + 1.2:
		var alt_tan: Vector3 = steer.rotated(cur_dir, 1.15).normalized()
		adv = _advance_on_sphere(cur_dir, alt_tan, spd * dt)
		g["target_dir"] = (cur_dir + alt_tan * (180.0 / PLANET_RADIUS)).normalized()

	g["dir"] = adv["dir"]
	g["vel_dir"] = adv["vel_dir"]
	spatial_hash.move(int(g["id"]), g["dir"])

	# Off-screen encounter checks (spatial hash O(1), throttled by combat_cooldown)
	if float(g["combat_cooldown"]) <= 0.0:
		_resolve_offscreen_encounters(g, stormy, is_night)
	return get_living_member_count(g) > 0

func _on_group_reached_goal(g: Dictionary) -> bool:
	var fac: int = int(g["faction"])
	var cur_dir: Vector3 = g["dir"]
	var intent: int = int(g["intent"])
	var home_id: String = str(g.get("home_id", ""))

	if fac == Types.Faction.SETTLEMENT:
		if intent == Types.GroupIntent.TRADE:
			var dst_id: String = str(g.get("target_settlement_id", ""))
			if settlements.has(dst_id):
				var dst: Dictionary = settlements[dst_id]
				dst["supplies"] = minf(100.0, float(dst["supplies"]) + float(g.get("cargo_supplies", 12.0)))
				_log_event("settlement", dst["dir"], "Trade convoy delivered supplies to %s" % str(dst["name"]), 0)
			if settlements.has(home_id):
				g["intent"] = Types.GroupIntent.RETURN_HOME
				g["target_dir"] = settlements[home_id]["dir"]
				g["intent_timer"] = 110.0
				return true
			return false
		elif intent == Types.GroupIntent.PATROL and settlements.has(home_id):
			g["intent"] = Types.GroupIntent.RETURN_HOME
			g["target_dir"] = settlements[home_id]["dir"]
			g["intent_timer"] = 90.0
			return true
		elif intent == Types.GroupIntent.RETURN_HOME:
			return false

	if fac == Types.Faction.LOOTER:
		# Autonomous highway / wilderness scout squads (home_id == "") keep roaming forever
		if home_id == "":
			g["intent"] = Types.GroupIntent.PATROL
			g["target_dir"] = _pick_road_or_land_dir(cur_dir, 200.0)
			g["intent_timer"] = _rng.randf_range(28.0, 64.0)
			return true
		if intent == Types.GroupIntent.RAID:
			var tsid: String = str(g.get("target_settlement_id", ""))
			if settlements.has(tsid):
				_resolve_looter_raid_on_settlement(g, settlements[tsid])
			if looter_camps.has(home_id):
				g["intent"] = Types.GroupIntent.RETURN_HOME
				g["target_dir"] = looter_camps[home_id]["dir"]
				g["intent_timer"] = 120.0
				return get_living_member_count(g) > 0
			return false
		elif intent == Types.GroupIntent.SCAVENGE:
			g["cargo_supplies"] = float(g.get("cargo_supplies", 0.0)) + 12.0
			if looter_camps.has(home_id):
				g["intent"] = Types.GroupIntent.RETURN_HOME
				g["target_dir"] = looter_camps[home_id]["dir"]
				g["intent_timer"] = 100.0
				return true
			return false
		elif intent == Types.GroupIntent.RETURN_HOME:
			if looter_camps.has(home_id):
				var camp: Dictionary = looter_camps[home_id]
				camp["members_alive"] = mini(int(camp["members_cap"]), int(camp["members_alive"]) + get_living_member_count(g))
				camp["loot_supplies"] = minf(150.0, float(camp["loot_supplies"]) + float(g.get("cargo_supplies", 0.0)))
				camp["state"] = "IDLE"
				_mark_dirty()
			return false

	# Wildlife & Zombie roaming next waypoint
	if fac == Types.Faction.ZOMBIE:
		if _rng.randf() < 0.25 and not settlements.is_empty():
			var ns: Dictionary = _pick_nearest_settlement_to(cur_dir)
			if not ns.is_empty() and cur_dir.angle_to(ns["dir"]) * PLANET_RADIUS < 650.0:
				g["target_dir"] = ns["dir"]
				g["intent"] = Types.GroupIntent.SIEGE
				g["intent_timer"] = 48.0
				return true
		g["target_dir"] = _random_land_dir([], cur_dir, 140.0)
		g["intent"] = Types.GroupIntent.MIGRATE
		g["intent_timer"] = _rng.randf_range(22.0, 50.0)
		return true

	# Wildlife herbivores & predators
	var sp_id: int = int(g.get("species_id", 0))
	var biomes: Array = Types.SPECIES_CONFIG.get(sp_id, {}).get("biomes", [])
	g["target_dir"] = _random_land_dir(biomes, cur_dir, 90.0)
	g["intent_timer"] = _rng.randf_range(16.0, 38.0)
	g["intent"] = Types.GroupIntent.GRAZE if fac == Types.Faction.WILDLIFE_HERBIVORE else Types.GroupIntent.HUNT
	return true

func _resolve_looter_raid_on_settlement(raiders: Dictionary, s: Dictionary) -> void:
	var r_alive: int = get_living_member_count(raiders)
	if r_alive <= 0:
		return
	s["under_attack_timer"] = 25.0
	s["alert_level"] = 1.0
	var g_alive: int = int(s["guards_alive"])
	var g_power: float = float(g_alive) * 1.35 + float(s["defense_integrity"]) * 0.015
	var r_power: float = float(r_alive) * 1.1
	if r_power > g_power:
		# Successful smash-and-grab raid; garrison still protected above minimum!
		var stolen: float = minf(18.0, float(s["supplies"]))
		s["supplies"] = maxf(0.0, float(s["supplies"]) - stolen)
		s["defense_integrity"] = maxf(0.0, float(s["defense_integrity"]) - 16.0)
		s["morale"] = maxf(20.0, float(s["morale"]) - 12.0)
		raiders["cargo_supplies"] = float(raiders.get("cargo_supplies", 0.0)) + stolen
		if g_alive > int(s["min_guards"]):
			s["guards_alive"] = maxi(int(s["min_guards"]), g_alive - 1)
		_damage_group_random_member(raiders, 28.0)
		_log_event("raid", s["dir"], "Raiders struck %s (-%d supplies)" % [str(s["name"]), int(stolen)], 2)
	else:
		# Guards repel raiders
		_damage_group_random_member(raiders, 65.0)
		s["defense_integrity"] = maxf(0.0, float(s["defense_integrity"]) - 6.0)
		_log_event("raid", s["dir"], "%s guards repelled a looter raid" % str(s["name"]), 1)
	_mark_dirty()

func _resolve_offscreen_encounters(g: Dictionary, stormy: bool, is_night: bool) -> void:
	var gid: int = int(g["id"])
	var g_dir: Vector3 = g["dir"]
	var g_fac: int = int(g["faction"])

	# Check nearby settlements for Zombie Siege
	if g_fac == Types.Faction.ZOMBIE:
		for s in settlements.values():
			if g_dir.angle_to(s["dir"]) * PLANET_RADIUS <= 68.0:
				s["under_attack_timer"] = 20.0
				s["alert_level"] = minf(1.0, float(s["alert_level"]) + 0.35)
				var z_dmg: float = float(get_living_member_count(g)) * (6.0 if is_night else 3.8) * (0.78 if stormy else 1.0)
				s["defense_integrity"] = maxf(0.0, float(s["defense_integrity"]) - z_dmg * 0.45)
				if float(s["defense_integrity"]) <= 15.0 and int(s["guards_alive"]) > int(s["min_guards"]):
					s["guards_alive"] = maxi(int(s["min_guards"]), int(s["guards_alive"]) - 1)
				_damage_group_random_member(g, float(s["guards_alive"]) * 26.0)
				g["combat_cooldown"] = 8.0
				_log_event("zombie", s["dir"], "Zombie horde clashed with %s garrison" % str(s["name"]), 2)
				return

	# Group vs Group via O(1) spatial hash
	var sense_r: float = 55.0 * (0.75 if stormy else 1.0)
	spatial_hash.query_radius(g_dir, sense_r, _query_buf, PLANET_RADIUS)
	for other_id in _query_buf:
		if other_id == gid or not groups.has(other_id):
			continue
		var other: Dictionary = groups[other_id]
		if bool(other.get("hydrated", false)):
			continue
		var o_fac: int = int(other["faction"])
		if not Types.are_factions_hostile(g_fac, o_fac):
			continue
		if get_living_member_count(other) <= 0:
			continue
		# Simple probabilistic skirmish
		if g_fac == Types.Faction.WILDLIFE_PREDATOR and o_fac == Types.Faction.WILDLIFE_HERBIVORE:
			_damage_group_random_member(other, 32.0)
			g["hunger"] = maxf(0.0, float(g.get("hunger", 0.3)) - 0.3)
			other["intent"] = Types.GroupIntent.FLEE
			other["target_dir"] = (other["dir"] + ((other["dir"] as Vector3) - g_dir).normalized() * (140.0 / PLANET_RADIUS)).normalized()
			other["intent_timer"] = 18.0
			g["combat_cooldown"] = 12.0
			_log_event("wildlife", g_dir, "%s hunted %s" % [str(g["label"]), str(other["label"])], 0)
			return
		# Combat clash (Zombies vs Looters / Patrols, Looters vs Patrols)
		var g_str: float = float(get_living_member_count(g)) * (1.3 if g_fac in [Types.Faction.SETTLEMENT, Types.Faction.LOOTER] else 1.0)
		var o_str: float = float(get_living_member_count(other)) * (1.3 if o_fac in [Types.Faction.SETTLEMENT, Types.Faction.LOOTER] else 1.0)
		_damage_group_random_member(other, 28.0 + g_str * 10.0)
		_damage_group_random_member(g, 24.0 + o_str * 9.0)
		g["combat_cooldown"] = 9.0
		other["combat_cooldown"] = 9.0
		_log_event("skirmish", g_dir, "%s skirmished with %s" % [str(g["label"]), str(other["label"])], 1)
		return

func _damage_group_random_member(g: Dictionary, dmg: float) -> void:
	var members: Array = g.get("members", [])
	for m in members:
		var md: Dictionary = m
		if bool(md.get("alive", false)):
			md["hp"] = maxf(0.0, float(md.get("hp", 50.0)) - dmg)
			if float(md["hp"]) <= 0.0:
				md["alive"] = false
			_mark_dirty()
			return

func _ecological_recovery_tick() -> void:
	var z_count: int = 0
	var scout_count: int = 0
	for g in groups.values():
		var f: int = int(g["faction"])
		if f == Types.Faction.ZOMBIE:
			z_count += 1
		elif f == Types.Faction.LOOTER and str(g.get("home_id", "")) == "":
			scout_count += 1
		elif f == Types.Faction.WILDLIFE_HERBIVORE:
			# Gently grow small surviving herds back toward carrying capacity
			var members: Array = g["members"]
			if get_living_member_count(g) > 0 and get_living_member_count(g) < members.size() and _rng.randf() < 0.08:
				for m in members:
					if not bool(m["alive"]):
						m["alive"] = true
						m["hp"] = m["max_hp"]
						_mark_dirty()
						break
	# Replenish guards in supplied settlements up to cap
	for s in settlements.values():
		if float(s["under_attack_timer"]) <= 0.0 and float(s["supplies"]) >= 60.0:
			if int(s["guards_alive"]) < int(s["guards_cap"]) and _rng.randf() < 0.14:
				s["guards_alive"] = int(s["guards_alive"]) + 1
				_mark_dirty()
	# Seed distant replacement hordes & road raider scouts when depleted
	if z_count < 64:
		_init_zombie_hordes(Vector3.ZERO, z_count, 2)
		_mark_dirty()
	if scout_count < 14:
		_init_looter_scout_squads(Vector3.ZERO, scout_count, 1)
		_mark_dirty()

## Gunshots, explosions, and vehicle crashes notify nearby Tier-0 hordes & wildlife.
func report_disturbance(world_pos: Vector3, radius_m: float, _intensity: float = 1.0, kind: String = "gunshot") -> void:
	if world_pos.length_squared() < 1.0:
		return
	var u: Vector3 = world_pos.normalized()
	spatial_hash.query_radius(u, radius_m, _query_buf, PLANET_RADIUS)
	for gid in _query_buf:
		if not groups.has(gid):
			continue
		var g: Dictionary = groups[gid]
		var f: int = int(g["faction"])
		if f == Types.Faction.ZOMBIE:
			g["target_dir"] = u
			g["intent"] = Types.GroupIntent.SIEGE
			g["intent_timer"] = 28.0
		elif f == Types.Faction.WILDLIFE_HERBIVORE:
			var away: Vector3 = ((g["dir"] as Vector3) - u).slide(g["dir"]).normalized()
			if away.is_zero_approx():
				away = _random_tangent_dir(g["dir"])
			g["target_dir"] = ((g["dir"] as Vector3) + away * (160.0 / PLANET_RADIUS)).normalized()
			g["intent"] = Types.GroupIntent.FLEE
			g["fear"] = 1.0
			g["intent_timer"] = 16.0
		elif f == Types.Faction.SETTLEMENT and kind == "explosion":
			var hid: String = str(g.get("home_id", ""))
			if settlements.has(hid):
				settlements[hid]["alert_level"] = minf(1.0, float(settlements[hid]["alert_level"]) + 0.2)

func sync_member_damage(group_id: int, member_id: int, new_hp: float, alive: bool) -> void:
	if not groups.has(group_id):
		return
	var g: Dictionary = groups[group_id]
	for m in g.get("members", []):
		if int(m["id"]) == member_id:
			m["hp"] = maxf(0.0, new_hp)
			m["alive"] = alive
			_mark_dirty()
			return

func sync_group_dehydrate(group_id: int, centroid_dir: Vector3) -> void:
	if not groups.has(group_id):
		return
	var g: Dictionary = groups[group_id]
	g["hydrated"] = false
	if centroid_dir.length_squared() > 0.1:
		g["dir"] = centroid_dir.normalized()
		spatial_hash.move(group_id, g["dir"])
	if get_living_member_count(g) <= 0 and int(g["faction"]) != Types.Faction.WILDLIFE_BIRD:
		_remove_group(group_id)
	_mark_dirty()

func query_groups_in_radius(center_dir: Vector3, radius_m: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	spatial_hash.query_radius(center_dir, radius_m, _query_buf, PLANET_RADIUS)
	for gid in _query_buf:
		if groups.has(gid):
			out.append(groups[gid])
	return out

func get_stats_summary() -> Dictionary:
	var z_g: int = 0
	var w_g: int = 0
	var b_g: int = 0
	var r_g: int = 0
	var c_g: int = 0
	var hyd_g: int = 0
	for g in groups.values():
		if bool(g.get("hydrated", false)):
			hyd_g += 1
		match int(g["faction"]):
			Types.Faction.ZOMBIE: z_g += 1
			Types.Faction.WILDLIFE_HERBIVORE, Types.Faction.WILDLIFE_PREDATOR: w_g += 1
			Types.Faction.WILDLIFE_BIRD: b_g += 1
			Types.Faction.LOOTER: r_g += 1
			Types.Faction.SETTLEMENT: c_g += 1
	return {
		"zombies": z_g,
		"wildlife": w_g,
		"birds": b_g,
		"raids": r_g,
		"convoys": c_g,
		"hydrated_groups": hyd_g,
		"weather_cells": weather_cells.size(),
		"last_step_usec": last_step_usec,
	}

func serialize_state() -> Dictionary:
	var groups_copy: Array[Dictionary] = []
	for g in groups.values():
		var gd: Dictionary = g.duplicate(true)
		gd["hydrated"] = false
		groups_copy.append(gd)
	return {
		"world_seed": world_seed,
		"eco_density_version": density_version,
		"sim_time": sim_time,
		"next_group_id": _next_group_id,
		"weather_cells": weather_cells.duplicate(true),
		"settlements": settlements.duplicate(true),
		"looter_camps": looter_camps.duplicate(true),
		"groups": groups_copy,
		"recent_events": recent_events.duplicate(true),
	}

func deserialize_state(d: Dictionary) -> bool:
	world_seed = int(d.get("world_seed", world_seed))
	density_version = int(d.get("eco_density_version", 1))
	sim_time = float(d.get("sim_time", 0.0))
	_next_group_id = int(d.get("next_group_id", 1))
	weather_cells.clear()
	for wc in d.get("weather_cells", []):
		weather_cells.append(wc)
	settlements = d.get("settlements", {})
	looter_camps = d.get("looter_camps", {})
	groups.clear()
	spatial_hash.clear()
	for g in d.get("groups", []):
		var gd: Dictionary = g
		gd["hydrated"] = false
		var gid: int = int(gd["id"])
		groups[gid] = gd
		spatial_hash.insert(gid, gd["dir"])
	recent_events.clear()
	for ev in d.get("recent_events", []):
		recent_events.append(ev)
	_settlement_keys.assign(settlements.keys())
	_camp_keys.assign(looter_camps.keys())
	_rebuild_id_caches()
	_group_cursor = 0
	_weather_cursor = 0
	_settlement_cursor = 0
	_camp_cursor = 0
	_dirty_save = false
	return true

## Non-destructive migration for older ecosystem saves (v1 -> v2):
## preserves existing settlements/states/world progress while topping up density & new looter camps/scouts.
func upgrade_density_if_needed() -> bool:
	if density_version >= ECO_DENSITY_VERSION:
		return false
	var avoid_dir: Vector3 = biome_manager.get_scenic_start_location().normalized() if (biome_manager and biome_manager.has_method("get_scenic_start_location")) else Vector3.ZERO

	# Upgrade settlement caps & protected garrisons
	for sid in settlements.keys():
		var s: Dictionary = settlements[sid]
		var is_city: bool = (str(s.get("kind", "village")) == "city")
		s["citizens_cap"] = 8 if is_city else 5
		s["guards_cap"] = 6 if is_city else 3
		s["min_citizens"] = MIN_CITY_CITIZENS if is_city else MIN_VILLAGE_CITIZENS
		s["min_guards"] = MIN_CITY_GUARDS if is_city else MIN_VILLAGE_GUARDS
		s["citizens_alive"] = maxi(int(s.get("citizens_alive", 0)), int(s["citizens_cap"]))
		s["guards_alive"] = maxi(int(s.get("guards_alive", 0)), int(s["guards_cap"]))

	# Add any new looter camps and raise existing camp caps
	if biome_manager and biome_manager.has_method("get_looter_camps"):
		for cp in biome_manager.get_looter_camps():
			var cid: String = str(cp.get("id", ""))
			if not looter_camps.has(cid):
				looter_camps[cid] = {
					"id": cid,
					"name": str(cp.get("name", cid)),
					"biome": int(cp.get("biome", 0)),
					"dir": (cp.get("dir", Vector3.UP) as Vector3).normalized(),
					"elevation": float(cp.get("elevation", 20.0)),
					"members_alive": 5,
					"members_cap": 5,
					"loot_supplies": 45.0,
					"morale": 78.0,
					"raid_cooldown": _rng.randf_range(22.0, 56.0),
					"scavenge_cooldown": _rng.randf_range(14.0, 38.0),
					"state": "IDLE",
					"last_sim_time": sim_time,
				}
			else:
				var ec: Dictionary = looter_camps[cid]
				ec["members_cap"] = maxi(int(ec.get("members_cap", 4)), 5)
				if int(ec.get("members_alive", 0)) > 0:
					ec["members_alive"] = maxi(int(ec["members_alive"]), 4)

	# Tally existing groups and top up cleanly
	var z_cnt: int = 0
	var b_cnt: int = 0
	var s_cnt: int = 0
	var sp_counts: Dictionary = {}
	for g in groups.values():
		var f: int = int(g["faction"])
		if f == Types.Faction.ZOMBIE:
			z_cnt += 1
		elif f == Types.Faction.WILDLIFE_BIRD:
			b_cnt += 1
		elif f == Types.Faction.LOOTER and str(g.get("home_id", "")) == "":
			s_cnt += 1
		elif f == Types.Faction.WILDLIFE_HERBIVORE or f == Types.Faction.WILDLIFE_PREDATOR:
			var sp_id: int = int(g.get("species_id", -1))
			sp_counts[sp_id] = int(sp_counts.get(sp_id, 0)) + 1

	if z_cnt < TARGET_ZOMBIE_HORDES:
		_init_zombie_hordes(avoid_dir, z_cnt, TARGET_ZOMBIE_HORDES - z_cnt)
	if s_cnt < TARGET_LOOTER_SCOUTS:
		_init_looter_scout_squads(avoid_dir, s_cnt, TARGET_LOOTER_SCOUTS - s_cnt)
	_init_wildlife_herds(avoid_dir, sp_counts)
	if b_cnt < TARGET_BIRD_FLOCKS:
		_init_bird_flocks(b_cnt, TARGET_BIRD_FLOCKS - b_cnt)

	density_version = ECO_DENSITY_VERSION
	_settlement_keys.assign(settlements.keys())
	_camp_keys.assign(looter_camps.keys())
	_rebuild_id_caches()
	_mark_dirty()
	return true
