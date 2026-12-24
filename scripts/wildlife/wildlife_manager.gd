class_name WildlifeManager
extends Node3D

## WildlifeManager
## Manages pooled Mesh2Motion-rigged AnimalCharacter actors hydrated strictly from
## Tier-0 EcosystemSimulator (never spawns around the player unprompted).
## Routes vehicle ramming, projectile/melee/explosion damage, and syncs HP/deaths back to Tier 0.

const Types = preload("res://scripts/ecosystem/ecosystem_types.gd")
const AnimalCharacterClass = preload("res://scripts/wildlife/animal_character.gd")
const AnimalScene: PackedScene = preload("res://scenes/wildlife/animal_character.tscn")

const MAX_ANIMAL_POOL: int = 14
const CORPSE_LINGER_SECONDS: float = 6.0

var biome_manager: RefCounted = null
var ecosystem_sim: RefCounted = null
var player_character: Node3D = null
var active_vehicle: Node3D = null
var zombie_manager: Node = null
var npc_manager: Node = null
var perf_monitor: Node = null
var weather_system: Node = null

var animals: Array[AnimalCharacterClass] = []
var _animal_pool: Array[AnimalCharacterClass] = []
var _reap_accum: float = 0.0

static func preload_assets() -> void:
	AnimalCharacterClass.preload_species_models()

static func release_cached_resources() -> void:
	AnimalCharacterClass.release_cached_resources()

func _ready() -> void:
	AnimalCharacterClass.preload_species_models()

func set_context(
	bm: RefCounted,
	eco_sim: RefCounted,
	pc: Node3D,
	veh: Node3D,
	zm: Node = null,
	nm: Node = null,
	pm: Node = null,
	wx: Node = null
) -> void:
	biome_manager = bm
	ecosystem_sim = eco_sim
	player_character = pc
	active_vehicle = veh
	zombie_manager = zm
	npc_manager = nm
	perf_monitor = pm
	weather_system = wx
	for a in animals:
		if is_instance_valid(a):
			_wire_animal(a)

func _wire_animal(a: AnimalCharacterClass) -> void:
	a.biome_mgr_ref = biome_manager
	a.wildlife_mgr_ref = self
	a.zombie_mgr_ref = zombie_manager
	a.npc_mgr_ref = npc_manager
	a.player_ref = player_character
	a.vehicle_ref = active_vehicle
	a.perf_monitor_ref = perf_monitor
	a.weather_ref = weather_system

func set_active_vehicle(veh: Node3D) -> void:
	active_vehicle = veh
	for a in animals:
		if is_instance_valid(a):
			a.vehicle_ref = veh

func _physics_process(delta: float) -> void:
	_check_vehicle_impacts()
	_reap_accum += delta
	if _reap_accum >= 0.8:
		_reap_accum = 0.0
		for i in range(animals.size() - 1, -1, -1):
			var a: AnimalCharacterClass = animals[i]
			if not is_instance_valid(a):
				animals.remove_at(i)
				continue
			if a.ai_state == AnimalCharacterClass.AIState.DEAD and a.dead_elapsed >= CORPSE_LINGER_SECONDS:
				animals.remove_at(i)
				_recycle_animal(a)

func _acquire_from_pool(species_id: int) -> AnimalCharacterClass:
	for i in range(_animal_pool.size() - 1, -1, -1):
		var cand: AnimalCharacterClass = _animal_pool[i]
		if not is_instance_valid(cand):
			_animal_pool.remove_at(i)
			continue
		if cand._built_species == species_id:
			_animal_pool.remove_at(i)
			return cand
	if not _animal_pool.is_empty():
		var fb: AnimalCharacterClass = _animal_pool.pop_back()
		if is_instance_valid(fb):
			return fb
	return null

func _recycle_animal(a: AnimalCharacterClass) -> void:
	if a == null or not is_instance_valid(a):
		return
	if _animal_pool.size() >= MAX_ANIMAL_POOL:
		a.queue_free()
		return
	a.deactivate_to_pool()
	_animal_pool.append(a)

func spawn_hydrated_animal(
	species_id: int,
	group_id: int,
	member_id: int,
	hp: float,
	world_pos: Vector3,
	face_dir: Vector3,
	intent: int = Types.GroupIntent.GRAZE,
	p_eco_target_dir: Vector3 = Vector3.ZERO
) -> AnimalCharacterClass:
	var a: AnimalCharacterClass = _acquire_from_pool(species_id)
	if a == null:
		a = AnimalScene.instantiate() as AnimalCharacterClass
		if a == null:
			return null
		add_child(a)
		a.died.connect(_on_animal_died)
	_wire_animal(a)
	a.reset_for_pool_spawn(species_id, group_id, member_id, hp, world_pos, face_dir, intent)
	a.eco_target_dir = p_eco_target_dir
	animals.append(a)
	return a

func dehydrate_group(group_id: int) -> Vector3:
	var sum_dir := Vector3.ZERO
	var count: int = 0
	for i in range(animals.size() - 1, -1, -1):
		var a: AnimalCharacterClass = animals[i]
		if not is_instance_valid(a):
			animals.remove_at(i)
			continue
		if a.group_id != group_id:
			continue
		if a.is_alive():
			sum_dir += a.global_position.normalized()
			count += 1
			if ecosystem_sim:
				ecosystem_sim.sync_member_damage(group_id, a.member_id, a.health, true)
		animals.remove_at(i)
		_recycle_animal(a)
	return (sum_dir / float(count)).normalized() if count > 0 else Vector3.ZERO

func on_animal_damaged(a: AnimalCharacterClass) -> void:
	if ecosystem_sim and a.group_id > 0:
		ecosystem_sim.sync_member_damage(a.group_id, a.member_id, a.health, a.is_alive())

func _on_animal_died(a: Node3D) -> void:
	var ac := a as AnimalCharacterClass
	if ac and ecosystem_sim and ac.group_id > 0:
		ecosystem_sim.sync_member_damage(ac.group_id, ac.member_id, 0.0, false)

func _check_vehicle_impacts() -> void:
	if not active_vehicle or not is_instance_valid(active_vehicle):
		return
	var car_speed: float = float(active_vehicle.get("speed_kmh")) if active_vehicle.get("speed_kmh") != null else 0.0
	if car_speed < 18.0:
		return
	var car_pos: Vector3 = active_vehicle.global_position
	var car_vel: Vector3 = active_vehicle.linear_velocity if "linear_velocity" in active_vehicle else Vector3.ZERO
	var up_n: Vector3 = car_pos.normalized() if car_pos.length_squared() > 1.0 else Vector3.UP
	for a in animals:
		if not is_instance_valid(a) or not a.is_alive():
			continue
		if a.global_position.distance_squared_to(car_pos) > 7.5:
			continue
		var push: Vector3 = car_vel.slide(up_n).normalized()
		if push.is_zero_approx():
			push = (a.global_position - car_pos).slide(up_n).normalized()
		a.apply_hit(car_speed * 2.2, push * clampf(car_speed * 0.3, 6.0, 18.0) + up_n * 3.8, true)

func apply_explosion_damage(impact_pos: Vector3, blast_radius: float, damage: float, knockback: float = 12.0) -> int:
	var hits: int = 0
	for a in animals:
		if not is_instance_valid(a) or not a.is_alive():
			continue
		var dist: float = a.global_position.distance_to(impact_pos)
		if dist <= blast_radius:
			var up_n: Vector3 = a.global_position.normalized()
			var away: Vector3 = (a.global_position - impact_pos).slide(up_n).normalized()
			a.apply_hit(damage, away * knockback + up_n * 5.0, false, true)
			hits += 1
		elif dist <= blast_radius * 4.0:
			a.spook_from(impact_pos)
	return hits

func spook_near(origin_pos: Vector3, radius_m: float) -> void:
	var r2: float = radius_m * radius_m
	for a in animals:
		if is_instance_valid(a) and a.is_alive() and a.global_position.distance_squared_to(origin_pos) <= r2:
			a.spook_from(origin_pos)

func get_living_count() -> int:
	var c: int = 0
	for a in animals:
		if is_instance_valid(a) and a.is_alive():
			c += 1
	return c

func clear_all() -> void:
	for a in animals:
		if is_instance_valid(a):
			a.queue_free()
	animals.clear()
	for a in _animal_pool:
		if is_instance_valid(a):
			a.queue_free()
	_animal_pool.clear()
