class_name ZombieManager
extends Node3D

## ZombieManager
## Streams and coordinates the 3 Sketchfab + Mixamo zombie archetypes across the
## 3000m spherical planet, handling balanced spawns, vehicle ramming impacts,
## player dash/melee knockdowns, and distant recycling.

const ZombieCharacterClass = preload("res://scripts/enemies/zombie_character.gd")
const ZombieScene: PackedScene = preload("res://scenes/enemies/zombie_character.tscn")
const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")

@export var max_active_zombies: int = 15
@export var min_spawn_dist: float = 34.0
@export var max_spawn_dist: float = 105.0
@export var despawn_dist: float = 165.0
@export var corpse_linger_seconds: float = 5.0

var biome_manager: RefCounted = null
var player_character: Node3D = null
var active_vehicle: Node3D = null
var day_night: Node = null
var audio_manager: Node = null
var hud: Node = null
var vehicle_camera: Node = null
var world_streamer_ref: Node = null
var npc_manager: Node = null
var is_on_foot: bool = true

var zombies: Array[ZombieCharacterClass] = []
var total_defeated: int = 0
var _spawn_timer: float = 0.8
var _dash_hit_cooldowns: Dictionary = {}

signal zombie_defeated(total_count: int, variant_name: String)

static func preload_assets() -> void:
	ZombieCharacterClass.preload_variant_models()

func _ready() -> void:
	ZombieCharacterClass.preload_variant_models()

func set_context(
	bm: RefCounted,
	pc: Node3D,
	veh: Node3D,
	dn: Node = null,
	am: Node = null,
	hud_node: Node = null,
	cam: Node = null
) -> void:
	biome_manager = bm
	player_character = pc
	active_vehicle = veh
	day_night = dn
	audio_manager = am
	hud = hud_node
	vehicle_camera = cam

	for z in zombies:
		if is_instance_valid(z):
			z.set_biome_manager(bm)
			z.target_node = pc
			z.vehicle_target = veh
			z.audio_mgr_ref = am
			z.npc_mgr_ref = npc_manager

func set_npc_manager(nm: Node) -> void:
	npc_manager = nm
	for z in zombies:
		if is_instance_valid(z):
			z.npc_mgr_ref = nm

func set_active_vehicle(veh: Node3D) -> void:
	active_vehicle = veh
	for z in zombies:
		if is_instance_valid(z):
			z.vehicle_target = veh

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

func _is_night_time() -> bool:
	if day_night and "time_of_day" in day_night:
		var tod: float = float(day_night.time_of_day)
		return tod < 6.0 or tod > 19.5
	return false

func _physics_process(delta: float) -> void:
	_prune_dash_cooldowns(delta)
	_check_vehicle_impacts()
	_check_player_dash_impacts()

	_spawn_timer -= delta
	if _spawn_timer <= 0.0:
		_spawn_timer = 0.65
		_maintain_population()

func _prune_dash_cooldowns(delta: float) -> void:
	var expired: Array = []
	for k in _dash_hit_cooldowns.keys():
		var rem: float = float(_dash_hit_cooldowns[k]) - delta
		if rem <= 0.0:
			expired.append(k)
		else:
			_dash_hit_cooldowns[k] = rem
	for k in expired:
		_dash_hit_cooldowns.erase(k)

func _check_vehicle_impacts() -> void:
	if not active_vehicle or not is_instance_valid(active_vehicle):
		return
	var car_speed: float = float(active_vehicle.get("speed_kmh")) if active_vehicle.get("speed_kmh") != null else 0.0
	if car_speed < 16.0:
		return

	var car_pos: Vector3 = active_vehicle.global_position
	var car_basis_inv: Basis = active_vehicle.global_transform.basis.inverse()
	var car_vel: Vector3 = active_vehicle.linear_velocity if "linear_velocity" in active_vehicle else Vector3.ZERO
	var p_up: Vector3 = car_pos.normalized() if car_pos.length_squared() > 1.0 else Vector3.UP

	for z in zombies:
		if not is_instance_valid(z) or z.ai_state == ZombieCharacterClass.AIState.DEAD:
			continue
		if z.global_position.distance_squared_to(car_pos) > 12.0:
			continue
		var local_p: Vector3 = car_basis_inv * (z.global_position - car_pos)
		if absf(local_p.x) <= 1.25 and absf(local_p.z) <= 2.55 and absf(local_p.y) <= 2.2:
			var push_dir: Vector3 = car_vel.slide(p_up).normalized()
			if push_dir.is_zero_approx():
				push_dir = (z.global_position - car_pos).slide(p_up).normalized()
			var impulse: Vector3 = push_dir * clampf(car_speed * 0.35, 7.0, 22.0) + p_up * clampf(car_speed * 0.14, 3.5, 9.0)
			z.apply_hit(car_speed * 2.6, impulse, true)
			if audio_manager and audio_manager.has_method("play_zombie_hit_sfx"):
				audio_manager.play_zombie_hit_sfx(int(z.variant), z.global_position)
			if car_speed > 18.0 and audio_manager and audio_manager.has_method("play_vehicle_crash_sfx"):
				audio_manager.play_vehicle_crash_sfx(car_speed * 0.25, z.global_position)
			if vehicle_camera and "shake_trauma" in vehicle_camera:
				vehicle_camera.shake_trauma = minf(vehicle_camera.shake_trauma + 0.28, 1.0)

func _check_player_dash_impacts() -> void:
	if not is_on_foot or not player_character or not is_instance_valid(player_character):
		return
	if not bool(player_character.get("is_dashing")):
		return
	var p_pos: Vector3 = player_character.global_position
	var p_up: Vector3 = p_pos.normalized() if p_pos.length_squared() > 1.0 else Vector3.UP
	var p_fwd: Vector3 = (-player_character.global_transform.basis.z).slide(p_up).normalized()

	for z in zombies:
		if not is_instance_valid(z) or z.ai_state == ZombieCharacterClass.AIState.DEAD:
			continue
		var zid: int = z.get_instance_id()
		if _dash_hit_cooldowns.has(zid):
			continue
		if z.global_position.distance_to(p_pos) <= 1.75:
			_dash_hit_cooldowns[zid] = 0.45
			var away: Vector3 = (z.global_position - p_pos).slide(p_up).normalized()
			if away.is_zero_approx():
				away = p_fwd
			z.apply_hit(45.0, away * 10.5 + p_up * 3.8, false)
			if audio_manager and audio_manager.has_method("play_zombie_hit_sfx"):
				audio_manager.play_zombie_hit_sfx(int(z.variant), z.global_position)

func perform_player_shove(origin_pos: Vector3, forward_dir: Vector3, planet_up: Vector3) -> int:
	return perform_melee_attack(origin_pos, forward_dir, planet_up, 55.0, 2.75, -0.05, 11.0, false)

func perform_melee_attack(
	origin_pos: Vector3,
	forward_dir: Vector3,
	planet_up: Vector3,
	damage: float,
	attack_range: float = 3.2,
	arc_dot: float = -0.15,
	knockback: float = 13.0,
	one_shot: bool = false
) -> int:
	var hits: int = 0
	var fwd: Vector3 = forward_dir.slide(planet_up).normalized()
	if fwd.is_zero_approx():
		fwd = Vector3.FORWARD
	for z in zombies:
		if not is_instance_valid(z) or z.ai_state == ZombieCharacterClass.AIState.DEAD:
			continue
		var delta_t: Vector3 = (z.global_position - origin_pos).slide(planet_up)
		var dist: float = delta_t.length()
		if dist <= attack_range:
			var dir_n: Vector3 = delta_t / dist if dist > 0.05 else fwd
			if dist < 0.95 or fwd.dot(dir_n) >= arc_dot:
				z.apply_hit(damage, dir_n * knockback + planet_up * 3.8, false, one_shot)
				hits += 1
	if hits > 0 and audio_manager:
		if audio_manager.has_method("play_melee_hit_sfx"):
			audio_manager.play_melee_hit_sfx(origin_pos)
		if audio_manager.has_method("play_zombie_hit_sfx"):
			audio_manager.play_zombie_hit_sfx(0, origin_pos)
	return hits

func apply_projectile_hit(
	z: ZombieCharacterClass,
	hit_pos: Vector3,
	shot_dir: Vector3,
	damage: float,
	knockback: float,
	one_shot: bool = false,
	allow_headshot: bool = true
) -> Dictionary:
	if not z or not is_instance_valid(z) or z.ai_state == ZombieCharacterClass.AIState.DEAD:
		return {"hit": false, "killed": false, "headshot": false, "damage": 0.0}
	var z_up: Vector3 = z.global_position.normalized() if z.global_position.length_squared() > 1.0 else Vector3.UP
	var local_h: float = (hit_pos - z.global_position).dot(z_up)
	var cfg: Dictionary = ZombieCharacterClass.VARIANT_CONFIGS[z.variant]
	var z_h: float = float(cfg["capsule_height"])
	var is_headshot: bool = allow_headshot and (local_h >= z_h * 0.68)
	var final_dmg: float = damage * (1.85 if is_headshot else 1.0)
	var push_dir: Vector3 = shot_dir.slide(z_up).normalized()
	if push_dir.is_zero_approx():
		push_dir = (z.global_position - hit_pos).slide(z_up).normalized()
	var impulse: Vector3 = push_dir * knockback + z_up * (4.2 if one_shot else 2.2)
	z.apply_hit(final_dmg, impulse, false, one_shot)
	if audio_manager and audio_manager.has_method("play_zombie_hit_sfx"):
		audio_manager.play_zombie_hit_sfx(int(z.variant), hit_pos)
	return {
		"hit": true,
		"killed": z.ai_state == ZombieCharacterClass.AIState.DEAD,
		"headshot": is_headshot,
		"damage": final_dmg,
	}

func clear_safehouse_perimeter(center_pos: Vector3, radius_m: float = 42.0) -> int:
	var cleared: int = 0
	for i in range(zombies.size() - 1, -1, -1):
		var z := zombies[i]
		if not is_instance_valid(z):
			zombies.remove_at(i)
			continue
		if z.global_position.distance_to(center_pos) <= radius_m:
			zombies.remove_at(i)
			z.queue_free()
			cleared += 1
	return cleared

func apply_explosion_damage(
	impact_pos: Vector3,
	blast_radius: float,
	damage: float,
	knockback: float,
	one_shot: bool = true
) -> int:
	var hits: int = 0
	var p_up: Vector3 = impact_pos.normalized() if impact_pos.length_squared() > 1.0 else Vector3.UP
	for z in zombies:
		if not is_instance_valid(z) or z.ai_state == ZombieCharacterClass.AIState.DEAD:
			continue
		var z_up: Vector3 = z.global_position.normalized() if z.global_position.length_squared() > 1.0 else Vector3.UP
		var torso_pos: Vector3 = z.global_position + z_up * 0.95
		var dist: float = minf(z.global_position.distance_to(impact_pos), torso_pos.distance_to(impact_pos))
		if dist <= blast_radius:
			var away: Vector3 = (torso_pos - impact_pos).slide(z_up).normalized()
			if away.is_zero_approx():
				away = (-z.global_transform.basis.z).slide(z_up).normalized()
			var falloff: float = clampf(1.0 - (dist / maxf(blast_radius, 0.1)) * 0.45, 0.45, 1.0)
			var impulse: Vector3 = away * (knockback * falloff) + z_up * (7.5 * falloff)
			z.apply_hit(damage, impulse, false, one_shot)
			hits += 1
	if active_vehicle and is_instance_valid(active_vehicle) and active_vehicle is RigidBody3D:
		var v_dist: float = active_vehicle.global_position.distance_to(impact_pos)
		if v_dist <= blast_radius * 1.15:
			var v_away: Vector3 = (active_vehicle.global_position - impact_pos).slide(p_up).normalized()
			if not v_away.is_zero_approx():
				var v_scale: float = clampf(1.0 - v_dist / (blast_radius * 1.15), 0.15, 1.0)
				(active_vehicle as RigidBody3D).apply_central_impulse((v_away * 1400.0 + p_up * 650.0) * v_scale)
	if hits > 0 and audio_manager and audio_manager.has_method("play_zombie_hit_sfx"):
		audio_manager.play_zombie_hit_sfx(0, impact_pos)
	return hits

func _maintain_population() -> void:
	var focus: Node3D = _get_focus_node()
	if not focus or not is_instance_valid(focus) or not biome_manager:
		return

	var focus_pos: Vector3 = focus.global_position
	var night_flag: bool = _is_night_time()

	# Recycle dead corpses & distant zombies
	for i in range(zombies.size() - 1, -1, -1):
		var z: ZombieCharacterClass = zombies[i]
		if not is_instance_valid(z):
			zombies.remove_at(i)
			continue
		z.is_night_alert = night_flag
		var dist: float = z.global_position.distance_to(focus_pos)
		if (z.ai_state == ZombieCharacterClass.AIState.DEAD and z.dead_elapsed >= corpse_linger_seconds) or dist > despawn_dist:
			z.queue_free()
			zombies.remove_at(i)

	if zombies.size() >= max_active_zombies:
		return

	# Spawn up to 2 per cycle so startup never spikes frame time
	var to_spawn: int = mini(2, max_active_zombies - zombies.size())
	for _s in range(to_spawn):
		var next_variant: ZombieCharacterClass.ZombieVariant = _pick_balanced_variant()
		if not _try_spawn_around_focus(focus_pos, next_variant):
			break

func _pick_balanced_variant() -> ZombieCharacterClass.ZombieVariant:
	var counts: Dictionary = {
		ZombieCharacterClass.ZombieVariant.WALKER: 0,
		ZombieCharacterClass.ZombieVariant.RUNNER: 0,
		ZombieCharacterClass.ZombieVariant.BRUTE: 0,
	}
	for z in zombies:
		if is_instance_valid(z) and z.ai_state != ZombieCharacterClass.AIState.DEAD:
			counts[z.variant] = int(counts.get(z.variant, 0)) + 1

	var best_v: int = ZombieCharacterClass.ZombieVariant.WALKER
	var best_c: int = 9999
	for v_k in [
		ZombieCharacterClass.ZombieVariant.WALKER,
		ZombieCharacterClass.ZombieVariant.RUNNER,
		ZombieCharacterClass.ZombieVariant.BRUTE,
	]:
		var c: int = int(counts[v_k])
		if c < best_c:
			best_c = c
			best_v = v_k
	return best_v as ZombieCharacterClass.ZombieVariant

func _try_spawn_around_focus(focus_pos: Vector3, variant: ZombieCharacterClass.ZombieVariant) -> bool:
	var p_up: Vector3 = focus_pos.normalized() if focus_pos.length_squared() > 1.0 else Vector3.UP
	var arb: Vector3 = Vector3.FORWARD if absf(p_up.z) < 0.9 else Vector3.RIGHT
	var t1: Vector3 = arb.slide(p_up).normalized()
	var t2: Vector3 = p_up.cross(t1).normalized()
	var planet_r: float = biome_manager.PLANET_RADIUS if "PLANET_RADIUS" in biome_manager else BiomeManagerClass.PLANET_RADIUS
	var water_lvl: float = biome_manager.WATER_LEVEL if "WATER_LEVEL" in biome_manager else BiomeManagerClass.WATER_LEVEL

	for _attempt in range(10):
		var ang: float = randf() * TAU
		var dist: float = randf_range(min_spawn_dist, max_spawn_dist)
		var off: Vector3 = (t1 * cos(ang) + t2 * sin(ang)) * dist
		var cand_dir: Vector3 = (focus_pos + off).normalized()
		var h: float = biome_manager.get_height_3d(cand_dir)
		if h < water_lvl + 1.5:
			continue
		var norm: Vector3 = biome_manager.get_normal_3d(cand_dir)
		if norm.dot(cand_dir) < 0.88:
			continue
		var world_pos: Vector3 = cand_dir * (planet_r + h) + cand_dir * 0.05
		if _is_excluded_spawn_zone(cand_dir):
			continue
		if player_character and is_instance_valid(player_character) and world_pos.distance_to(player_character.global_position) < 28.0:
			continue
		if active_vehicle and is_instance_valid(active_vehicle) and world_pos.distance_to(active_vehicle.global_position) < 24.0:
			continue
		if world_streamer_ref and is_instance_valid(world_streamer_ref) and world_streamer_ref.get("settlement_manager") != null:
			var sm_z = world_streamer_ref.settlement_manager
			if sm_z.is_point_inside_building_footprint(world_pos, 2.2):
				continue
			if sm_z.get("base_build_mgr_ref") != null and is_instance_valid(sm_z.base_build_mgr_ref):
				var sh_info: Dictionary = sm_z.base_build_mgr_ref.get_claimed_safehouse_spawn()
				if bool(sh_info.get("valid", false)):
					var sh_pos: Vector3 = sh_info.get("pos", Vector3.ZERO)
					if world_pos.distance_to(sh_pos) < 22.0:
						continue
		var face_dir: Vector3 = (focus_pos - world_pos).slide(cand_dir).normalized()
		spawn_zombie_at(variant, world_pos, face_dir)
		return true
	return false

func spawn_zombie_at(
	variant: ZombieCharacterClass.ZombieVariant,
	world_pos: Vector3,
	face_dir: Vector3 = Vector3.FORWARD
) -> ZombieCharacterClass:
	var z: ZombieCharacterClass = ZombieScene.instantiate() as ZombieCharacterClass
	z.variant = variant
	z.name = "Zombie_%s_%d" % [z.get_variant_id(), zombies.size()]
	add_child(z)

	var surf_dir: Vector3 = world_pos.normalized() if world_pos.length_squared() > 1.0 else Vector3.UP
	z.global_position = world_pos
	z.spawn_anchor_dir = surf_dir
	z.align_to_surface_normal(surf_dir, face_dir)
	z.set_biome_manager(biome_manager)
	z.target_node = player_character
	z.vehicle_target = active_vehicle
	z.audio_mgr_ref = audio_manager
	z.npc_mgr_ref = npc_manager
	z.is_night_alert = _is_night_time()

	z.died.connect(_on_zombie_died)
	zombies.append(z)
	return z

func _on_zombie_died(z: Node3D) -> void:
	total_defeated += 1
	var v_name: String = z.get_display_name() if z.has_method("get_display_name") else "Zombie"
	zombie_defeated.emit(total_defeated, v_name)
	if hud and hud.has_method("update_zombie_stats"):
		hud.update_zombie_stats(total_defeated)

func _is_excluded_spawn_zone(cand_dir: Vector3) -> bool:
	for poi in BiomeManagerClass.PLANET_LANDMARKS:
		var p_dir: Vector3 = (poi["dir"] as Vector3).normalized()
		if cand_dir.angle_to(p_dir) < float(poi["radius_rad"]) + 0.004:
			return true
	if biome_manager and biome_manager.get("road_network") != null:
		var rq: Dictionary = biome_manager.road_network.query_road_at_dir(cand_dir, 2.2)
		if bool(rq.get("on_road", false)):
			return true
	if biome_manager and biome_manager.has_method("get_looter_camps"):
		for cp in biome_manager.get_looter_camps():
			var cp_dir: Vector3 = cp["dir"]
			var cp_rad: float = (float(cp.get("radius_m", 16.5)) + 7.5) / BiomeManagerClass.PLANET_RADIUS
			if cand_dir.angle_to(cp_dir) < cp_rad:
				return true
	return false

func reground_all_zombies() -> void:
	if not biome_manager or not biome_manager.has_method("get_planet_surface_pos"):
		return
	var rn = biome_manager.get("road_network")
	var planet_r: float = biome_manager.PLANET_RADIUS if "PLANET_RADIUS" in biome_manager else BiomeManagerClass.PLANET_RADIUS
	var water_lvl: float = biome_manager.WATER_LEVEL if "WATER_LEVEL" in biome_manager else BiomeManagerClass.WATER_LEVEL
	for z in zombies:
		if not is_instance_valid(z):
			continue
		var d: Vector3 = z.global_position.normalized() if z.global_position.length_squared() > 1.0 else Vector3.UP
		if rn != null:
			var rq: Dictionary = rn.query_road_at_dir(d, 2.0)
			if bool(rq.get("on_road", false)) and bool(rq.get("is_bridge", false)):
				z.global_position = d * (planet_r + water_lvl + 1.65)
				z.velocity = Vector3.ZERO
				continue
		var surf: Vector3 = biome_manager.get_planet_surface_pos(d)
		z.global_position = surf + d * 0.06
		z.velocity = Vector3.ZERO

func clear_all_zombies() -> void:
	for z in zombies:
		if is_instance_valid(z):
			z.queue_free()
	zombies.clear()
	_dash_hit_cooldowns.clear()
	_spawn_timer = 0.8
