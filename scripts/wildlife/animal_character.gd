class_name AnimalCharacter
extends CharacterBody3D

## AnimalCharacter
## Lightweight spherical-planet wildlife actor driven by Sketchfab meshes rigged
## with official CC0 Mesh2Motion quadruped skeletons (horse / fox templates).
## Supports grazing, migrating, fleeing threats/vehicles/gunshots, predator hunting,
## weather sheltering, object pooling, and Governor-controlled shadow/animation LOD.

const Types = preload("res://scripts/ecosystem/ecosystem_types.gd")
const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")

enum AIState {
	IDLE,
	GRAZE,
	MIGRATE,
	FLEE,
	HUNT,
	ATTACK,
	SHELTER,
	DEAD,
}

@export var species_id: int = Types.SpeciesId.DEER
@export var turn_speed: float = 6.5
@export var gravity_accel: float = 21.0
@export var ground_accel: float = 14.0
@export var ground_decel: float = 16.0

var group_id: int = -1
var member_id: int = -1
var health: float = 65.0
var max_health: float = 65.0
var ai_state: AIState = AIState.GRAZE
var dead_elapsed: float = 0.0
var facing_dir: Vector3 = Vector3.FORWARD
var eco_target_dir: Vector3 = Vector3.ZERO
var current_anim_name: String = ""

var biome_mgr_ref: RefCounted = null
var wildlife_mgr_ref: Node = null
var zombie_mgr_ref: Node = null
var npc_mgr_ref: Node = null
var player_ref: Node3D = null
var vehicle_ref: Node3D = null
var perf_monitor_ref: Node = null
var weather_ref: Node = null

var _built_species: int = -1
var _state_timer: float = 0.0
var _wander_timer: float = 2.0
var _wander_dir: Vector3 = Vector3.FORWARD
var _attack_cooldown: float = 0.0
var _ground_query_timer: float = 0.0
var _cached_ground_pos: Vector3 = Vector3(999999, 999999, 999999)
var _cached_ground_h: float = 20.0
var _shadow_lod_timer: float = 0.0
var _shadows_enabled: bool = true
var _anim_accum: float = 0.0
var _lod_phase: int = 0
var _dead_settled: bool = false
var _sense_timer: float = 0.0
var _threat_pos: Vector3 = Vector3.ZERO
var _has_threat: bool = false
var _prey_node: Node3D = null

var collision_shape: CollisionShape3D = null
var visual_root: Node3D = null
var model_instance: Node3D = null
var anim_player: AnimationPlayer = null
var _animal_meshes: Array[MeshInstance3D] = []

static var _scene_cache: Dictionary = {}

signal died(animal: Node3D)

static func preload_species_models() -> void:
	for sp_id in Types.SPECIES_CONFIG.keys():
		var cfg: Dictionary = Types.SPECIES_CONFIG[sp_id]
		if int(cfg["faction"]) == Types.Faction.WILDLIFE_BIRD:
			continue
		var path: String = str(cfg["model_path"])
		if not _scene_cache.has(path) and ResourceLoader.exists(path):
			_scene_cache[path] = load(path)

static func release_cached_resources() -> void:
	_scene_cache.clear()

func _ready() -> void:
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.35
	floor_stop_on_slope = true
	floor_constant_speed = true
	safe_margin = 0.02
	max_slides = 3
	collision_layer = 2
	collision_mask = 1
	collision_shape = get_node_or_null("CollisionShape3D") as CollisionShape3D
	visual_root = get_node_or_null("VisualRoot") as Node3D
	_lod_phase = absi(get_instance_id()) & 3

func configure_for_spawn(
	p_species: int,
	p_group_id: int,
	p_member_id: int,
	p_hp: float,
	p_world_pos: Vector3,
	p_face_dir: Vector3,
	p_intent: int = Types.GroupIntent.GRAZE
) -> void:
	species_id = p_species
	group_id = p_group_id
	member_id = p_member_id
	var cfg: Dictionary = Types.SPECIES_CONFIG.get(p_species, Types.SPECIES_CONFIG[Types.SpeciesId.DEER])
	max_health = float(cfg["max_hp"])
	health = clampf(p_hp, 1.0, max_health)
	dead_elapsed = 0.0
	_dead_settled = false
	_state_timer = 0.0
	_wander_timer = randf_range(1.2, 3.5)
	_attack_cooldown = 0.0
	_ground_query_timer = 0.0
	_cached_ground_pos = Vector3(999999, 999999, 999999)
	_shadow_lod_timer = 0.0
	_sense_timer = randf_range(0.05, 0.25)
	_has_threat = false
	_prey_node = null
	_lod_phase = randi() & 3
	velocity = Vector3.ZERO

	if p_intent == Types.GroupIntent.FLEE:
		ai_state = AIState.FLEE
	elif p_intent == Types.GroupIntent.SHELTER:
		ai_state = AIState.SHELTER
	elif p_intent == Types.GroupIntent.HUNT:
		ai_state = AIState.HUNT
	elif p_intent == Types.GroupIntent.MIGRATE:
		ai_state = AIState.MIGRATE
	else:
		ai_state = AIState.GRAZE

	if _built_species != p_species or model_instance == null:
		_build_visual_and_collider(p_species, cfg)
	if collision_shape:
		collision_shape.disabled = false

	var surf_up: Vector3 = p_world_pos.normalized() if p_world_pos.length_squared() > 1.0 else Vector3.UP
	global_position = p_world_pos
	align_to_surface_normal(surf_up, p_face_dir)
	_play_anim("Idle" if ai_state in [AIState.IDLE, AIState.GRAZE, AIState.SHELTER] else "Walk", 0.08, 1.0)
	visible = true
	set_physics_process(true)

func reset_for_pool_spawn(p_species: int, p_group_id: int, p_member_id: int, p_hp: float, p_world_pos: Vector3, p_face_dir: Vector3, p_intent: int = Types.GroupIntent.GRAZE) -> void:
	configure_for_spawn(p_species, p_group_id, p_member_id, p_hp, p_world_pos, p_face_dir, p_intent)

func deactivate_to_pool() -> void:
	group_id = -1
	member_id = -1
	_prey_node = null
	_has_threat = false
	ai_state = AIState.DEAD
	velocity = Vector3.ZERO
	if collision_shape:
		collision_shape.disabled = true
	visible = false
	set_physics_process(false)

func is_alive() -> bool:
	return ai_state != AIState.DEAD

func _build_visual_and_collider(p_species: int, cfg: Dictionary) -> void:
	_built_species = p_species
	if not collision_shape:
		collision_shape = CollisionShape3D.new()
		collision_shape.name = "CollisionShape3D"
		add_child(collision_shape)
	var cap := CapsuleShape3D.new()
	cap.radius = float(cfg["capsule_r"])
	cap.height = float(cfg["capsule_h"])
	collision_shape.shape = cap
	collision_shape.position = Vector3(0.0, float(cfg["capsule_h"]) * 0.5, 0.0)

	if not visual_root:
		visual_root = Node3D.new()
		visual_root.name = "VisualRoot"
		add_child(visual_root)
	for ch in visual_root.get_children():
		ch.queue_free()
	_animal_meshes.clear()
	anim_player = null
	model_instance = null

	var m_path: String = str(cfg["model_path"])
	var scn: PackedScene = _scene_cache.get(m_path)
	if scn == null and ResourceLoader.exists(m_path):
		scn = load(m_path)
		_scene_cache[m_path] = scn

	if scn != null:
		model_instance = scn.instantiate() as Node3D
		# Mesh2Motion skeletons face +Z in glTF/Godot; rotate 180 deg so animal faces -Z forward
		model_instance.rotation_degrees.y = 180.0
		visual_root.add_child(model_instance)
		var stack: Array[Node] = [model_instance]
		while not stack.is_empty():
			var cur: Node = stack.pop_back()
			if cur is MeshInstance3D:
				var mi := cur as MeshInstance3D
				mi.visibility_range_end = 155.0
				mi.visibility_range_end_margin = 14.0
				_animal_meshes.append(mi)
			elif cur is AnimationPlayer and anim_player == null:
				anim_player = cur as AnimationPlayer
			for sub in cur.get_children():
				stack.append(sub)
		if anim_player:
			for an in anim_player.get_animation_list():
				var a: Animation = anim_player.get_animation(an)
				if a and (an in ["Idle", "Walk", "Run", "Eat", "Graze", "Trot"]):
					a.loop_mode = Animation.LOOP_LINEAR
	else:
		# Lightweight fallback silhouette if asset not yet imported
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = cfg.get("proxy_scale", Vector3(0.7, 1.0, 1.5))
		var mat := StandardMaterial3D.new()
		mat.albedo_color = cfg.get("proxy_color", Color(0.6, 0.45, 0.3))
		mat.roughness = 0.9
		bm.material = mat
		mi.mesh = bm
		mi.position = Vector3(0.0, bm.size.y * 0.5, 0.0)
		visual_root.add_child(mi)
		_animal_meshes.append(mi)
		model_instance = mi

func align_to_surface_normal(surf_normal: Vector3, desired_forward: Vector3 = Vector3.ZERO) -> void:
	var local_up: Vector3 = surf_normal.normalized()
	if local_up.is_zero_approx():
		local_up = Vector3.UP
	var fwd: Vector3 = desired_forward if not desired_forward.is_zero_approx() else -global_transform.basis.z
	var f_tang: Vector3 = fwd.slide(local_up)
	if f_tang.length_squared() < 0.001:
		var arb: Vector3 = Vector3.FORWARD if absf(local_up.z) < 0.9 else Vector3.RIGHT
		f_tang = arb.slide(local_up)
	facing_dir = f_tang.normalized()
	var right: Vector3 = facing_dir.cross(local_up).normalized()
	var true_fwd: Vector3 = local_up.cross(right).normalized()
	global_transform.basis = Basis(right, local_up, -true_fwd).orthonormalized()

func apply_hit(damage: float, knockback_impulse: Vector3 = Vector3.ZERO, is_vehicle_hit: bool = false, one_shot: bool = false) -> void:
	if ai_state == AIState.DEAD:
		return
	var eff: float = max_health if one_shot else maxf(0.0, damage)
	health = maxf(0.0, health - eff)
	if knockback_impulse.length_squared() > 0.01:
		velocity += knockback_impulse
	if health <= 0.0:
		ai_state = AIState.DEAD
		dead_elapsed = 0.0
		_play_anim("Death", 0.08, 1.0)
		if collision_shape:
			collision_shape.disabled = true
		died.emit(self)
	elif is_vehicle_hit or int(Types.SPECIES_CONFIG[species_id]["faction"]) == Types.Faction.WILDLIFE_HERBIVORE:
		ai_state = AIState.FLEE
		_state_timer = 0.0
		var up_n: Vector3 = global_position.normalized()
		var away: Vector3 = knockback_impulse.slide(up_n).normalized()
		if not away.is_zero_approx():
			_wander_dir = away
			_has_threat = true
			_threat_pos = global_position - away * 12.0
	if wildlife_mgr_ref and wildlife_mgr_ref.has_method("on_animal_damaged"):
		wildlife_mgr_ref.on_animal_damaged(self)

func spook_from(origin_pos: Vector3) -> void:
	if ai_state == AIState.DEAD:
		return
	if int(Types.SPECIES_CONFIG[species_id]["faction"]) == Types.Faction.WILDLIFE_HERBIVORE:
		ai_state = AIState.FLEE
		_state_timer = 0.0
		_has_threat = true
		_threat_pos = origin_pos

func _play_anim(preferred: String, blend: float = 0.12, speed: float = 1.0) -> void:
	if not anim_player:
		current_anim_name = preferred
		return
	var target_clip: String = preferred
	if not anim_player.has_animation(target_clip):
		for fb in ["Eat", "Graze", "Trot", "Idle", "Walk", "Run"]:
			if anim_player.has_animation(fb):
				target_clip = fb
				break
	if not anim_player.has_animation(target_clip):
		return
	if current_anim_name != target_clip:
		current_anim_name = target_clip
		anim_player.play(target_clip, blend, speed)
	else:
		anim_player.speed_scale = speed

func _get_focus_pos() -> Vector3:
	if player_ref and is_instance_valid(player_ref) and player_ref.get("is_active_on_foot") == true:
		return player_ref.global_position
	if vehicle_ref and is_instance_valid(vehicle_ref):
		return vehicle_ref.global_position
	return global_position

func _physics_process(delta: float) -> void:
	var pos: Vector3 = global_position
	var focus_pos: Vector3 = _get_focus_pos()
	var dist_sq: float = pos.distance_squared_to(focus_pos)

	var shadow_dist: float = 32.0
	var anim_lod_dist: float = 36.0
	if perf_monitor_ref and is_instance_valid(perf_monitor_ref):
		shadow_dist = float(perf_monitor_ref.get_actor_shadow_dist_m())
		anim_lod_dist = float(perf_monitor_ref.get_actor_anim_lod_dist_m())

	_shadow_lod_timer -= delta
	if _shadow_lod_timer <= 0.0:
		_shadow_lod_timer = 0.4
		var want_sh: bool = (shadow_dist > 0.1 and dist_sq <= shadow_dist * shadow_dist)
		if want_sh != _shadows_enabled:
			_shadows_enabled = want_sh
			var mode: int = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if want_sh else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			for mi in _animal_meshes:
				if is_instance_valid(mi):
					mi.cast_shadow = mode

	# Pause AnimationPlayer only when behind camera or very far away (>85m),
	# so animals viewed through a sniper scope NEVER freeze-frame and slide!
	var behind_cam: bool = false
	var cam_dist_sq: float = dist_sq
	var vp := get_viewport() if is_inside_tree() else null
	if vp:
		var cam := vp.get_camera_3d()
		if cam:
			var to_a: Vector3 = pos - cam.global_position
			cam_dist_sq = to_a.length_squared()
			if cam_dist_sq > 18.0 * 18.0:
				behind_cam = (-cam.global_transform.basis.z).dot(to_a.normalized()) < -0.20

	var pause_anim: bool = behind_cam or (cam_dist_sq > 95.0 * 95.0)
	if pause_anim and ai_state != AIState.DEAD:
		if anim_player and anim_player.active:
			anim_player.active = false
	elif anim_player and not anim_player.active:
		anim_player.active = true

	if (behind_cam or dist_sq > anim_lod_dist * anim_lod_dist) and ai_state != AIState.DEAD:
		if (Engine.get_physics_frames() & 3) != _lod_phase:
			return
		delta *= 4.0

	var up_n: Vector3 = pos.normalized() if pos.length_squared() > 1.0 else Vector3.UP
	up_direction = up_n
	_state_timer += delta
	_attack_cooldown = maxf(0.0, _attack_cooldown - delta)
	_ground_query_timer = maxf(0.0, _ground_query_timer - delta)

	if ai_state == AIState.DEAD:
		dead_elapsed += delta
		if _dead_settled:
			return
		var vr: float = velocity.dot(up_n)
		var vt: Vector3 = (velocity - up_n * vr).move_toward(Vector3.ZERO, ground_decel * delta)
		velocity = vt + up_n * (minf(vr, -1.2) if is_on_floor() else vr - gravity_accel * delta)
		move_and_slide()
		if dead_elapsed > 0.6 and is_on_floor() and vt.length_squared() < 0.04:
			_dead_settled = true
		return

	var cfg: Dictionary = Types.SPECIES_CONFIG.get(species_id, Types.SPECIES_CONFIG[Types.SpeciesId.DEER])
	var is_predator: bool = (int(cfg["faction"]) == Types.Faction.WILDLIFE_PREDATOR)
	var sense_r: float = float(cfg["sense_radius"])

	# Periodic threat / prey scan
	_sense_timer -= delta
	if _sense_timer <= 0.0:
		_sense_timer = randf_range(0.28, 0.50)
		_scan_environment(pos, up_n, sense_r, is_predator)

	# Weather shelter bias
	var stormy: bool = false
	if weather_ref and is_instance_valid(weather_ref) and weather_ref.has_method("get_local_rain_intensity"):
		stormy = float(weather_ref.get_local_rain_intensity()) > 0.55 or float(weather_ref.get_local_snow_intensity()) > 0.55

	var desired_vel: Vector3 = Vector3.ZERO
	var desired_face: Vector3 = Vector3.ZERO
	var anim_clip: String = "Idle"
	var anim_spd: float = 1.0

	match ai_state:
		AIState.FLEE:
			if _state_timer > 9.0 and not _has_threat:
				ai_state = AIState.GRAZE
				_state_timer = 0.0
			else:
				var away: Vector3 = (pos - _threat_pos).slide(up_n).normalized() if _has_threat else _wander_dir
				if away.is_zero_approx():
					away = _wander_dir
				desired_vel = away * float(cfg["run_speed"])
				desired_face = away
				anim_clip = "Run"
				anim_spd = 1.25
		AIState.HUNT:
			if _prey_node != null and is_instance_valid(_prey_node) and (not _prey_node.has_method("is_alive") or _prey_node.is_alive()):
				var dvec: Vector3 = (_prey_node.global_position - pos).slide(up_n)
				var dist: float = dvec.length()
				if dist <= float(cfg["attack_range"]) + 0.5 and _attack_cooldown <= 0.0:
					_attack_cooldown = 1.35
					anim_clip = "Bite"
					if _prey_node.has_method("apply_hit"):
						_prey_node.apply_hit(float(cfg["attack_damage"]), dvec.normalized() * 3.5 + up_n * 1.2)
				elif dist < sense_r * 1.4:
					desired_vel = (dvec / maxf(dist, 0.01)) * float(cfg["run_speed"]) * 0.92
					desired_face = dvec.normalized()
					anim_clip = "Run"
				else:
					_prey_node = null
					ai_state = AIState.MIGRATE
			else:
				_prey_node = null
				ai_state = AIState.MIGRATE
				_wander_timer = 2.0
		AIState.SHELTER:
			desired_vel = Vector3.ZERO
			anim_clip = "Idle"
			if not stormy:
				ai_state = AIState.GRAZE
		AIState.MIGRATE:
			if eco_target_dir.length_squared() > 0.5:
				var dir_to: Vector3 = (eco_target_dir - up_n).slide(up_n).normalized()
				if not dir_to.is_zero_approx():
					desired_vel = dir_to * float(cfg["walk_speed"])
					desired_face = dir_to
					anim_clip = "Walk"
			else:
				ai_state = AIState.GRAZE
		_:
			# GRAZE / IDLE
			if stormy:
				ai_state = AIState.SHELTER
			else:
				_wander_timer -= delta
				if _wander_timer <= 0.0:
					_wander_timer = randf_range(2.5, 5.5)
					var ang: float = randf() * TAU
					var arb: Vector3 = Vector3.FORWARD if absf(up_n.z) < 0.9 else Vector3.RIGHT
					var t1: Vector3 = arb.slide(up_n).normalized()
					var t2: Vector3 = up_n.cross(t1).normalized()
					_wander_dir = (t1 * cos(ang) + t2 * sin(ang)).normalized()
					ai_state = AIState.IDLE if ai_state == AIState.GRAZE and randf() < 0.45 else AIState.GRAZE
				if ai_state == AIState.GRAZE:
					desired_vel = _wander_dir * (float(cfg["walk_speed"]) * 0.55)
					desired_face = _wander_dir
					anim_clip = "Walk"
				else:
					desired_vel = Vector3.ZERO
					anim_clip = "Idle"

	# Ocean avoidance
	if biome_mgr_ref and desired_vel.length_squared() > 0.05:
		if _ground_query_timer <= 0.0 or pos.distance_squared_to(_cached_ground_pos) > 4.0:
			_cached_ground_pos = pos
			_cached_ground_h = float(biome_mgr_ref.get_height_3d((pos + desired_vel.normalized() * 4.5).normalized()))
			_ground_query_timer = 0.45
		var w_lvl: float = float(biome_mgr_ref.WATER_LEVEL) if "WATER_LEVEL" in biome_mgr_ref else 14.0
		if _cached_ground_h < w_lvl + 1.0:
			_wander_dir = desired_vel.normalized().rotated(up_n, 1.35)
			desired_vel = _wander_dir * float(cfg["walk_speed"])
			desired_face = _wander_dir

	var v_rad: float = velocity.dot(up_n)
	var v_tan: Vector3 = velocity - up_n * v_rad
	var accel: float = ground_accel if desired_vel.length_squared() > 0.01 else ground_decel
	v_tan = v_tan.move_toward(desired_vel, accel * delta)

	if desired_face.length_squared() > 0.01:
		var ang_diff: float = facing_dir.angle_to(desired_face)
		var step: float = minf(ang_diff, turn_speed * delta)
		if ang_diff > 0.001:
			facing_dir = facing_dir.slerp(desired_face, step / ang_diff).slide(up_n).normalized()
	var r_orth: Vector3 = facing_dir.cross(up_n).normalized()
	var true_f: Vector3 = up_n.cross(r_orth).normalized()
	global_transform.basis = Basis(r_orth, up_n, -true_f).orthonormalized()

	v_rad = minf(v_rad, -1.5) if is_on_floor() else (v_rad - gravity_accel * delta)
	velocity = v_tan + up_n * v_rad
	move_and_slide()
	# Scale locomotion playback speed to actual ground speed so hooves never slide/moonwalk
	var ground_spd: float = v_tan.length()
	if anim_clip == "Walk":
		anim_spd = clampf(ground_spd / 1.15, 0.72, 1.85)
	elif anim_clip == "Run":
		anim_spd = clampf(ground_spd / 4.6, 0.85, 1.75)
	elif anim_clip == "Idle" and ground_spd > 0.35:
		anim_clip = "Walk"
		anim_spd = clampf(ground_spd / 1.15, 0.72, 1.85)
	_play_anim(anim_clip, 0.14, anim_spd)

func _scan_environment(pos: Vector3, up_n: Vector3, sense_r: float, is_predator: bool) -> void:
	_has_threat = false
	# Flee fast approaching vehicle
	if vehicle_ref and is_instance_valid(vehicle_ref):
		var v_spd: float = float(vehicle_ref.get("speed_kmh")) if vehicle_ref.get("speed_kmh") != null else 0.0
		if v_spd > 14.0 and vehicle_ref.global_position.distance_squared_to(pos) < 26.0 * 26.0:
			_has_threat = true
			_threat_pos = vehicle_ref.global_position
			if not is_predator:
				ai_state = AIState.FLEE
				_state_timer = 0.0
				return
	if not is_predator:
		# Herbivores flee nearby player, zombies, and predators
		if player_ref and is_instance_valid(player_ref) and player_ref.get("is_active_on_foot") == true:
			if player_ref.global_position.distance_squared_to(pos) < 15.0 * 15.0:
				_has_threat = true
				_threat_pos = player_ref.global_position
				ai_state = AIState.FLEE
				_state_timer = 0.0
				return
		if zombie_mgr_ref and "zombies" in zombie_mgr_ref:
			for z in zombie_mgr_ref.zombies:
				if is_instance_valid(z) and int(z.ai_state) != 5 and z.global_position.distance_squared_to(pos) < 22.0 * 22.0:
					_has_threat = true
					_threat_pos = z.global_position
					ai_state = AIState.FLEE
					_state_timer = 0.0
					return
	else:
		# Predators hunt nearby herbivores
		if wildlife_mgr_ref and "animals" in wildlife_mgr_ref:
			var best_d: float = sense_r * sense_r
			var best_prey: Node3D = null
			for a in wildlife_mgr_ref.animals:
				if not is_instance_valid(a) or a == self or not a.is_alive():
					continue
				if int(Types.SPECIES_CONFIG[a.species_id]["faction"]) != Types.Faction.WILDLIFE_HERBIVORE:
					continue
				var d2: float = a.global_position.distance_squared_to(pos)
				if d2 < best_d:
					best_d = d2
					best_prey = a
			if best_prey != null:
				_prey_node = best_prey
				ai_state = AIState.HUNT
				_state_timer = 0.0
