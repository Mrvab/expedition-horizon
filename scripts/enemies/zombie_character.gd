class_name ZombieCharacter
extends CharacterBody3D

## ZombieCharacter
## Spherical-planet zombie enemy with 3 Sketchfab archetypes (Walker, Runner, Brute)
## driven by Mixamo Idle, Walking, Running, Attacking, Hit-Reaction, and Death clips.

enum ZombieVariant {
	WALKER,
	RUNNER,
	BRUTE
}

enum AIState {
	IDLE,
	WANDER,
	CHASE,
	ATTACK,
	HIT_STUN,
	DEAD
}

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")

const VARIANT_CONFIGS: Dictionary = {
	ZombieVariant.WALKER: {
		"id": "walker",
		"display_name": "Infected Walker",
		"model_path": "res://assets/models/zombies/zombie_walker.glb",
		"max_health": 90.0,
		"patrol_speed": 1.35,
		"chase_speed": 2.55,
		"patrol_anim": "CreepWalk",
		"chase_anim": "Walk",
		"attack_anims": ["AttackSwipe", "AttackBite"],
		"attack_damage": 14.0,
		"attack_range": 2.05,
		"attack_cooldown": 1.45,
		"capsule_radius": 0.34,
		"capsule_height": 1.74,
	},
	ZombieVariant.RUNNER: {
		"id": "runner",
		"display_name": "Cyber Stalker",
		"model_path": "res://assets/models/zombies/zombie_runner.glb",
		"max_health": 70.0,
		"patrol_speed": 1.75,
		"chase_speed": 5.35,
		"patrol_anim": "Walk",
		"chase_anim": "Run",
		"attack_anims": ["AttackPunch", "AttackSwipe"],
		"attack_damage": 11.0,
		"attack_range": 2.05,
		"attack_cooldown": 1.05,
		"capsule_radius": 0.33,
		"capsule_height": 1.73,
	},
	ZombieVariant.BRUTE: {
		"id": "brute",
		"display_name": "Hazmat Brute",
		"model_path": "res://assets/models/zombies/zombie_brute.glb",
		"max_health": 160.0,
		"patrol_speed": 1.30,
		"chase_speed": 2.95,
		"patrol_anim": "Walk",
		"chase_anim": "Walk",
		"attack_anims": ["AttackOverhead", "AttackPunch"],
		"attack_damage": 22.0,
		"attack_range": 2.30,
		"attack_cooldown": 1.75,
		"capsule_radius": 0.42,
		"capsule_height": 1.92,
	},
}

const LOOPING_ANIMS: Array[String] = ["Idle", "Walk", "CreepWalk", "Run"]
const ONESHOT_ANIMS: Array[String] = [
	"AttackSwipe", "AttackOverhead", "AttackPunch", "AttackBite", "HitReact", "Death"
]

@export var variant: ZombieVariant = ZombieVariant.WALKER
@export var detection_radius: float = 42.0
@export var lose_interest_radius: float = 65.0
@export var turn_speed: float = 7.5
@export var gravity_accel: float = 21.0
@export var ground_accel: float = 16.0
@export var ground_decel: float = 18.0

var biome_mgr_ref: RefCounted = null
var target_node: Node3D = null
var vehicle_target: Node3D = null
var audio_mgr_ref: Node = null
var npc_mgr_ref: Node = null
var wildlife_mgr_ref: Node = null
var perf_monitor_ref: Node = null
var weather_ref: Node = null
var group_id: int = -1
var member_id: int = -1
var eco_target_dir: Vector3 = Vector3.ZERO

var ai_state: AIState = AIState.IDLE
var _siege_cooldown: float = 0.0
var _los_check_timer: float = 0.0
var _cached_los_clear: bool = true
var health: float = 90.0
var max_health: float = 90.0
var current_anim_name: String = "Idle"
var facing_dir: Vector3 = Vector3.FORWARD
var spawn_anchor_dir: Vector3 = Vector3.UP
var is_night_alert: bool = false
var dead_elapsed: float = 0.0
var ai_paused: bool = false

var _state_timer: float = 0.0
var _wander_timer: float = 1.5
var _wander_dir: Vector3 = Vector3.FORWARD
var _attack_cooldown_timer: float = 0.0
var _attack_clip_name: String = "AttackSwipe"
var _attack_clip_duration: float = 1.1
var _attack_hit_applied: bool = false
var _attack_index: int = 0
var _groan_timer: float = 3.0
var _stun_cooldown: float = 0.0

var visual_root: Node3D = null
var model_instance: Node3D = null
var anim_player: AnimationPlayer = null
var skeleton: Skeleton3D = null
var collision_shape: CollisionShape3D = null
var _built_variant: int = -1
var _target_resolve_timer: float = 0.0
var _cached_target: Node3D = null
var _siege_ray_timer: float = 0.0
var _ground_query_timer: float = 0.0
var _cached_ground_pos: Vector3 = Vector3(999999, 999999, 999999)
var _cached_ground_h: float = 0.0
var _dead_settled: bool = false
var _lod_phase: int = 0
var _avoid_water_timer: float = 0.0
var _avoid_water_pos: Vector3 = Vector3(999999, 999999, 999999)
var _avoid_water_in_dir: Vector3 = Vector3.ZERO
var _avoid_water_out_dir: Vector3 = Vector3.ZERO
var _zombie_meshes: Array[MeshInstance3D] = []
var _shadow_lod_timer: float = 0.0
var _shadows_enabled: bool = true

static var _scene_cache: Dictionary = {}

signal state_changed(new_state: int)
signal attack_started(anim_name: String)
signal attack_hit(target: Node3D, damage: float)
signal died(zombie: Node3D)

static func preload_variant_models() -> void:
	for v_key in VARIANT_CONFIGS.keys():
		var path: String = VARIANT_CONFIGS[v_key]["model_path"]
		if not _scene_cache.has(path) and ResourceLoader.exists(path):
			_scene_cache[path] = load(path)

static func release_cached_resources() -> void:
	_scene_cache.clear()

func setup_variant(v: ZombieVariant) -> void:
	variant = v
	if is_node_ready() and _built_variant != int(v):
		_apply_variant_config()

func _ready() -> void:
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.35
	floor_stop_on_slope = true
	floor_constant_speed = true
	safe_margin = 0.02
	max_slides = 4
	collision_layer = 2
	collision_mask = 1
	_lod_phase = absi(get_instance_id()) & 1

	_apply_variant_config()
	_wander_timer = randf_range(0.6, 2.8)
	_groan_timer = randf_range(2.5, 8.0)
	_target_resolve_timer = 0.0

func reset_for_pool_spawn(v: ZombieVariant, world_pos: Vector3, face_dir: Vector3) -> void:
	variant = v
	group_id = -1
	member_id = -1
	eco_target_dir = Vector3.ZERO
	ai_paused = false
	_dead_settled = false
	_cached_target = null
	_target_resolve_timer = 0.0
	_siege_cooldown = 0.0
	_siege_ray_timer = 0.0
	_los_check_timer = 0.0
	_cached_los_clear = true
	_stun_cooldown = 0.0
	_attack_hit_applied = false
	_cached_ground_pos = Vector3(999999, 999999, 999999)
	_ground_query_timer = 0.0
	_avoid_water_timer = 0.0
	_avoid_water_pos = Vector3(999999, 999999, 999999)
	_shadow_lod_timer = 0.0
	_lod_phase = randi() & 1
	velocity = Vector3.ZERO
	if _built_variant != int(v):
		_apply_variant_config()
	else:
		var cfg: Dictionary = VARIANT_CONFIGS[variant]
		max_health = float(cfg["max_health"])
		health = max_health
		ai_state = AIState.IDLE
		dead_elapsed = 0.0
		_state_timer = 0.0
		_attack_cooldown_timer = 0.0
		if collision_shape:
			collision_shape.disabled = false
		_play_animation("Idle", 0.0, 1.0, true)
	var surf_dir: Vector3 = world_pos.normalized() if world_pos.length_squared() > 1.0 else Vector3.UP
	global_position = world_pos
	spawn_anchor_dir = surf_dir
	align_to_surface_normal(surf_dir, face_dir)
	visible = true
	set_physics_process(true)

func deactivate_to_pool() -> void:
	_cached_target = null
	ai_state = AIState.DEAD
	velocity = Vector3.ZERO
	if collision_shape:
		collision_shape.disabled = true
	visible = false
	set_physics_process(false)

func _apply_variant_config() -> void:
	var cfg: Dictionary = VARIANT_CONFIGS[variant]
	_built_variant = int(variant)
	max_health = float(cfg["max_health"])
	health = max_health
	ai_state = AIState.IDLE
	dead_elapsed = 0.0
	_state_timer = 0.0
	_attack_cooldown_timer = 0.0

	_ensure_collision_shape(float(cfg["capsule_radius"]), float(cfg["capsule_height"]))
	_ensure_visual_model(str(cfg["model_path"]))
	_configure_animations()
	_play_animation("Idle", 0.0, 1.0, true)

func _ensure_collision_shape(rad: float, h: float) -> void:
	collision_shape = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if not collision_shape:
		collision_shape = CollisionShape3D.new()
		collision_shape.name = "CollisionShape3D"
		add_child(collision_shape)
	var cap := CapsuleShape3D.new()
	cap.radius = rad
	cap.height = h
	collision_shape.shape = cap
	collision_shape.position = Vector3(0.0, h * 0.5, 0.0)
	collision_shape.disabled = false

func _ensure_visual_model(model_path: String) -> void:
	visual_root = get_node_or_null("VisualRoot") as Node3D
	if not visual_root:
		visual_root = Node3D.new()
		visual_root.name = "VisualRoot"
		add_child(visual_root)

	for child in visual_root.get_children():
		child.queue_free()

	var scn: PackedScene = _scene_cache.get(model_path)
	if not scn and ResourceLoader.exists(model_path):
		scn = load(model_path)
		_scene_cache[model_path] = scn

	model_instance = null
	_zombie_meshes.clear()
	_shadows_enabled = true
	if scn:
		model_instance = scn.instantiate() as Node3D
		model_instance.name = "ZombieModel"
		visual_root.add_child(model_instance)
		anim_player = model_instance.find_child("AnimationPlayer", true, false) as AnimationPlayer
		skeleton = model_instance.find_child("Skeleton3D", true, false) as Skeleton3D
		for c in model_instance.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			mi.visibility_range_end = 155.0
			mi.visibility_range_end_margin = 10.0
			_zombie_meshes.append(mi)
	else:
		anim_player = null
		skeleton = null

func _configure_animations() -> void:
	if not anim_player:
		return
	anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE

	for anim_name in LOOPING_ANIMS:
		if anim_player.has_animation(anim_name):
			var anim: Animation = anim_player.get_animation(anim_name)
			if anim:
				anim.loop_mode = Animation.LOOP_LINEAR

	for anim_name in ONESHOT_ANIMS:
		if anim_player.has_animation(anim_name):
			var anim: Animation = anim_player.get_animation(anim_name)
			if anim:
				anim.loop_mode = Animation.LOOP_NONE

func get_animation_player() -> AnimationPlayer:
	return anim_player

func get_skeleton() -> Skeleton3D:
	return skeleton

func get_variant_id() -> String:
	return str(VARIANT_CONFIGS[variant]["id"])

func get_display_name() -> String:
	return str(VARIANT_CONFIGS[variant]["display_name"])

func set_biome_manager(bm: RefCounted) -> void:
	biome_mgr_ref = bm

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

func apply_hit(damage: float, knockback_impulse: Vector3, _is_vehicle_hit: bool = false, is_one_shot: bool = false) -> void:
	if ai_state == AIState.DEAD:
		return
	if is_one_shot:
		health = 0.0
	else:
		health = maxf(0.0, health - damage)
	velocity += knockback_impulse
	if health <= 0.0:
		_enter_dead_state()
	elif _is_vehicle_hit or damage >= 48.0 or (_stun_cooldown <= 0.0 and (ai_state != AIState.ATTACK or damage >= 34.0)):
		_stun_cooldown = 1.8
		if not _attack_hit_applied:
			_attack_cooldown_timer = minf(_attack_cooldown_timer, 0.65)
		ai_state = AIState.HIT_STUN
		_state_timer = 0.0
		_attack_hit_applied = true
		_play_animation("HitReact", 0.06, 1.15, true)
		state_changed.emit(ai_state)

func force_attack_now(target: Node3D = null) -> void:
	if ai_state == AIState.DEAD:
		return
	if target:
		target_node = target
	_start_attack()

func _enter_dead_state() -> void:
	ai_state = AIState.DEAD
	_state_timer = 0.0
	dead_elapsed = 0.0
	if collision_shape:
		collision_shape.disabled = true
	_play_animation("Death", 0.08, 1.10, true)
	if audio_mgr_ref and audio_mgr_ref.has_method("play_zombie_death_sfx"):
		audio_mgr_ref.play_zombie_death_sfx(int(variant), global_position)
	state_changed.emit(ai_state)
	died.emit(self)

func _start_attack() -> void:
	var cfg: Dictionary = VARIANT_CONFIGS[variant]
	var choices: Array = cfg["attack_anims"]
	var chosen: String = str(choices[_attack_index % choices.size()])
	_attack_index += 1
	if anim_player and not anim_player.has_animation(chosen):
		chosen = "AttackSwipe" if anim_player.has_animation("AttackSwipe") else "Idle"

	_attack_clip_name = chosen
	_attack_clip_duration = 1.1
	if anim_player and anim_player.has_animation(chosen):
		var a: Animation = anim_player.get_animation(chosen)
		if a:
			_attack_clip_duration = maxf(0.45, a.length / 1.15)
	_attack_hit_applied = false
	_attack_cooldown_timer = float(cfg["attack_cooldown"])
	ai_state = AIState.ATTACK
	_state_timer = 0.0
	_play_animation(chosen, 0.08, 1.15, true)
	state_changed.emit(ai_state)
	attack_started.emit(chosen)
	if audio_mgr_ref and audio_mgr_ref.has_method("play_zombie_attack_sfx"):
		audio_mgr_ref.play_zombie_attack_sfx(int(variant), global_position)

func _get_focus_position() -> Vector3:
	if target_node and is_instance_valid(target_node) and target_node.get("is_active_on_foot") == true:
		return target_node.global_position
	if vehicle_target and is_instance_valid(vehicle_target):
		return vehicle_target.global_position
	if target_node and is_instance_valid(target_node):
		return target_node.global_position
	return global_position

func _physics_process(delta: float) -> void:
	var pos: Vector3 = global_position
	var dist_focus_sq: float = pos.distance_squared_to(_get_focus_position())

	_shadow_lod_timer -= delta
	if _shadow_lod_timer <= 0.0:
		_shadow_lod_timer = 0.35
		var shadow_lim: float = float(perf_monitor_ref.get_actor_shadow_dist_m()) if (perf_monitor_ref and is_instance_valid(perf_monitor_ref) and perf_monitor_ref.has_method("get_actor_shadow_dist_m")) else 50.0
		var want_shadows: bool = (shadow_lim > 0.1 and dist_focus_sq <= shadow_lim * shadow_lim)
		if want_shadows != _shadows_enabled:
			_shadows_enabled = want_shadows
			var s_mode: int = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if want_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			for mi in _zombie_meshes:
				if is_instance_valid(mi):
					mi.cast_shadow = s_mode

	var anim_lod_lim: float = float(perf_monitor_ref.get_actor_anim_lod_dist_m()) if (perf_monitor_ref and is_instance_valid(perf_monitor_ref) and perf_monitor_ref.has_method("get_actor_anim_lod_dist_m")) else 45.0
	var behind_cam: bool = false
	if dist_focus_sq > 18.0 * 18.0 and is_inside_tree():
		var vp := get_viewport()
		var cam := vp.get_camera_3d() if vp else null
		if cam:
			behind_cam = (-cam.global_transform.basis.z).dot((pos - cam.global_position).normalized()) < -0.25

	if (behind_cam or dist_focus_sq > anim_lod_lim * anim_lod_lim) and not (ai_state in [AIState.ATTACK, AIState.HIT_STUN, AIState.DEAD]):
		if anim_player and anim_player.active:
			anim_player.active = false
		if (Engine.get_physics_frames() & 3) != (_lod_phase & 3):
			return
		delta *= 4.0
	elif anim_player and not anim_player.active:
		anim_player.active = true

	var planet_up: Vector3 = pos.normalized() if pos.length_squared() > 1.0 else Vector3.UP
	up_direction = planet_up

	_state_timer += delta
	_attack_cooldown_timer = maxf(0.0, _attack_cooldown_timer - delta)
	_stun_cooldown = maxf(0.0, _stun_cooldown - delta)
	_target_resolve_timer = maxf(0.0, _target_resolve_timer - delta)
	_siege_ray_timer = maxf(0.0, _siege_ray_timer - delta)
	_ground_query_timer = maxf(0.0, _ground_query_timer - delta)
	_avoid_water_timer = maxf(0.0, _avoid_water_timer - delta)

	if ai_state == AIState.DEAD:
		dead_elapsed += delta
		if _dead_settled:
			return

	var planet_r: float = BiomeManagerClass.PLANET_RADIUS
	var water_r: float = planet_r + BiomeManagerClass.WATER_LEVEL
	var ground_r: float = 0.0
	var has_terrain_query: bool = false
	if biome_mgr_ref:
		if "PLANET_RADIUS" in biome_mgr_ref:
			planet_r = biome_mgr_ref.PLANET_RADIUS
		if "WATER_LEVEL" in biome_mgr_ref:
			water_r = planet_r + biome_mgr_ref.WATER_LEVEL
		if biome_mgr_ref.has_method("get_height_3d"):
			if _ground_query_timer <= 0.0 or pos.distance_squared_to(_cached_ground_pos) > 0.64:
				_cached_ground_pos = pos
				_cached_ground_h = biome_mgr_ref.get_height_3d(planet_up)
				_ground_query_timer = 0.25
			ground_r = planet_r + _cached_ground_h
			has_terrain_query = true

	var v_radial: float = velocity.dot(planet_up)
	var v_tang: Vector3 = velocity - planet_up * v_radial
	var cur_r: float = pos.length()
	var on_ground: bool = is_on_floor() or (has_terrain_query and cur_r <= ground_r + 0.25 and v_radial <= 0.3)

	if ai_state == AIState.DEAD:
		if dead_elapsed > 0.35 and on_ground and v_tang.length_squared() < 0.04:
			velocity = Vector3.ZERO
			_dead_settled = true
			return
		v_tang = v_tang.move_toward(Vector3.ZERO, ground_decel * delta)
		if on_ground:
			v_radial = minf(v_radial, -1.2)
		else:
			v_radial -= gravity_accel * delta
		velocity = v_tang + planet_up * v_radial
		move_and_slide()
		_clamp_to_terrain(planet_r, has_terrain_query)
		return

	if ai_paused:
		v_tang = v_tang.move_toward(Vector3.ZERO, ground_decel * delta)
		v_radial = minf(v_radial, -1.2) if on_ground else (v_radial - gravity_accel * delta)
		velocity = v_tang + planet_up * v_radial
		move_and_slide()
		_clamp_to_terrain(planet_r, has_terrain_query)
		return

	var cfg: Dictionary = VARIANT_CONFIGS[variant]
	if _target_resolve_timer <= 0.0 or (_cached_target != null and not is_instance_valid(_cached_target)):
		_target_resolve_timer = randf_range(0.16, 0.24)
		_cached_target = _resolve_active_target()
	var active_target: Node3D = _cached_target
	if _siege_cooldown > 0.0:
		_siege_cooldown = maxf(0.0, _siege_cooldown - delta)
	if _los_check_timer > 0.0:
		_los_check_timer = maxf(0.0, _los_check_timer - delta)
	var dist_to_target: float = INF
	var dir_to_target: Vector3 = Vector3.ZERO
	if active_target and is_instance_valid(active_target):
		var delta_vec: Vector3 = active_target.global_position - pos
		var tang_vec: Vector3 = delta_vec.slide(planet_up)
		dist_to_target = tang_vec.length()
		if dist_to_target > 0.01:
			dir_to_target = tang_vec / dist_to_target

	var storm_mask: float = 1.0
	if weather_ref and is_instance_valid(weather_ref) and weather_ref.has_method("get_local_rain_intensity"):
		if float(weather_ref.get_local_rain_intensity()) > 0.50 or float(weather_ref.get_local_snow_intensity()) > 0.50:
			storm_mask = 0.75
	var effective_detect: float = detection_radius * (1.28 if is_night_alert else 1.0) * storm_mask
	var is_vehicle_focus: bool = (active_target != null and active_target == vehicle_target)
	var eff_attack_range: float = float(cfg["attack_range"]) + (1.25 if is_vehicle_focus else 0.0)

	# State transitions
	match ai_state:
		AIState.HIT_STUN:
			if _state_timer >= 0.55:
				ai_state = AIState.CHASE if (active_target and dist_to_target <= lose_interest_radius) else AIState.IDLE
				_state_timer = 0.0
				state_changed.emit(ai_state)
		AIState.ATTACK:
			if dist_to_target > 0.05:
				facing_dir = _rotate_toward_tangent(facing_dir, dir_to_target, planet_up, turn_speed * 1.4, delta)
			var hit_time: float = _attack_clip_duration * 0.42
			if not _attack_hit_applied and _state_timer >= hit_time:
				_attack_hit_applied = true
				if active_target and is_instance_valid(active_target) and dist_to_target <= eff_attack_range + 0.70:
					var f_dot: float = facing_dir.dot(dir_to_target) if dist_to_target > 0.05 else 1.0
					if f_dot > -0.25:
						_deliver_melee_hit(active_target, float(cfg["attack_damage"]), dir_to_target)
			if _state_timer >= _attack_clip_duration:
				if active_target and dist_to_target <= lose_interest_radius:
					ai_state = AIState.CHASE
				else:
					ai_state = AIState.IDLE
				_state_timer = 0.0
				state_changed.emit(ai_state)
		AIState.CHASE:
			if not active_target or dist_to_target > lose_interest_radius:
				ai_state = AIState.IDLE
				_state_timer = 0.0
				state_changed.emit(ai_state)
			elif dist_to_target <= eff_attack_range and _attack_cooldown_timer <= 0.0:
				_start_attack()
		AIState.IDLE, AIState.WANDER:
			if active_target and dist_to_target <= effective_detect:
				ai_state = AIState.CHASE
				_state_timer = 0.0
				state_changed.emit(ai_state)
			else:
				_wander_timer -= delta
				if _wander_timer <= 0.0:
					if ai_state == AIState.IDLE:
						ai_state = AIState.WANDER
						_wander_timer = randf_range(2.2, 4.2)
						_pick_wander_direction(planet_up)
					else:
						ai_state = AIState.IDLE
						_wander_timer = randf_range(1.4, 3.0)
					_state_timer = 0.0
					state_changed.emit(ai_state)

	# Ambient zombie groan when chasing nearby
	if ai_state == AIState.CHASE:
		_groan_timer -= delta
		if _groan_timer <= 0.0:
			_groan_timer = randf_range(4.5, 9.5)
			if audio_mgr_ref and audio_mgr_ref.has_method("play_zombie_groan_sfx") and dist_to_target < 32.0:
				audio_mgr_ref.play_zombie_groan_sfx(int(variant), global_position)

	# Desired movement velocity & facing
	var desired_vel: Vector3 = Vector3.ZERO
	var desired_face: Vector3 = Vector3.ZERO
	match ai_state:
		AIState.CHASE:
			if dist_to_target > eff_attack_range * 0.72 and dir_to_target.length_squared() > 0.01:
				var move_d: Vector3 = _avoid_water_direction(pos, dir_to_target, planet_up, planet_r, water_r, has_terrain_query)
				desired_vel = move_d * float(cfg["chase_speed"])
				desired_face = move_d
			elif dir_to_target.length_squared() > 0.01:
				desired_face = dir_to_target
		AIState.WANDER:
			var w_dir: Vector3 = _avoid_water_direction(pos, _wander_dir, planet_up, planet_r, water_r, has_terrain_query)
			_wander_dir = w_dir
			desired_vel = w_dir * float(cfg["patrol_speed"])
			desired_face = w_dir
		AIState.ATTACK:
			# Subtle forward lunge early in swing
			if _state_timer < _attack_clip_duration * 0.35 and dist_to_target > 1.1 and dir_to_target.length_squared() > 0.01:
				desired_vel = dir_to_target * 1.4
		_:
			desired_vel = Vector3.ZERO

	if ai_state == AIState.HIT_STUN:
		v_tang = v_tang.move_toward(Vector3.ZERO, ground_decel * 0.55 * delta)
	else:
		var rate: float = ground_accel if desired_vel.length_squared() > 0.01 else ground_decel
		v_tang = v_tang.move_toward(desired_vel, rate * delta)

	if desired_face.length_squared() > 0.01:
		facing_dir = _rotate_toward_tangent(facing_dir, desired_face, planet_up, turn_speed, delta)
	else:
		facing_dir = facing_dir.slide(planet_up).normalized()
		if facing_dir.is_zero_approx():
			facing_dir = (-global_transform.basis.z).slide(planet_up).normalized()

	var r_orth: Vector3 = facing_dir.cross(planet_up).normalized()
	var true_fwd: Vector3 = planet_up.cross(r_orth).normalized()
	global_transform.basis = Basis(r_orth, planet_up, -true_fwd).orthonormalized()

	if on_ground:
		v_radial = minf(v_radial, -1.5)
	else:
		v_radial -= gravity_accel * delta

	var did_slide: bool = false
	if ai_state == AIState.IDLE and on_ground and desired_vel.length_squared() < 0.001 and v_tang.length_squared() < 0.002:
		v_tang = Vector3.ZERO
		velocity = planet_up * v_radial
	else:
		velocity = v_tang + planet_up * v_radial
		move_and_slide()
		did_slide = true
	if did_slide and ai_state in [AIState.CHASE, AIState.ATTACK] and _siege_cooldown <= 0.0:
		_check_barricade_siege(delta, cfg)
	_clamp_to_terrain(planet_r, has_terrain_query)
	_update_locomotion_animation(v_tang.length(), cfg)

func _check_barricade_siege(_delta: float, cfg: Dictionary) -> void:
	if _siege_cooldown > 0.0 or not is_inside_tree():
		return
	var target_mod = null
	var hit_point: Vector3 = global_position
	var hit_dir: Vector3 = (-global_transform.basis.z).normalized()
	var slide_count: int = get_slide_collision_count()
	for idx in range(slide_count):
		var col := get_slide_collision(idx)
		if col == null:
			continue
		var collider := col.get_collider()
		if collider != null and collider.has_meta("buildable_module_ref"):
			var cand = collider.get_meta("buildable_module_ref")
			if cand != null and is_instance_valid(cand) and not bool(cand.get("is_broken")):
				target_mod = cand
				hit_point = col.get_position()
				break

	if target_mod == null and _siege_ray_timer <= 0.0:
		var should_raycast: bool = (slide_count > 0)
		if not should_raycast and target_node and is_instance_valid(target_node):
			var ws_n = target_node.get("world_streamer_ref")
			var sm = ws_n.get("settlement_manager") if (ws_n and is_instance_valid(ws_n)) else null
			if sm != null and sm.has_method("get_nearest_building"):
				should_raycast = (sm.get_nearest_building(global_position, 12.0) != null)
		if should_raycast:
			_siege_ray_timer = 0.25
			var space := get_world_3d().direct_space_state
			if space != null:
				var up_n: Vector3 = global_position.normalized()
				var eye_p: Vector3 = global_position + up_n * 0.78
				var fwd_d: Vector3 = (-global_transform.basis.z - up_n * (-global_transform.basis.z).dot(up_n)).normalized()
				if fwd_d.length_squared() > 0.1:
					var q := PhysicsRayQueryParameters3D.create(eye_p, eye_p + fwd_d * 1.65, 1)
					q.exclude = [get_rid()]
					var r_hit := space.intersect_ray(q)
					if not r_hit.is_empty():
						var rc = r_hit.get("collider")
						if rc != null and rc.has_meta("buildable_module_ref"):
							var cand2 = rc.get_meta("buildable_module_ref")
							if cand2 != null and is_instance_valid(cand2) and not bool(cand2.get("is_broken")):
								target_mod = cand2
								hit_point = r_hit.get("position", eye_p)

	if target_mod == null:
		return

	if target_mod.has_method("get_thorns_damage"):
		var thorns: float = float(target_mod.get_thorns_damage())
		if thorns > 0.0:
			_siege_cooldown = 0.85
			apply_hit(thorns, -hit_dir * 6.0, false, false)

	if target_mod.has_method("is_blocking_entry") and bool(target_mod.is_blocking_entry()):
		_siege_cooldown = maxf(_siege_cooldown, float(cfg.get("attack_cooldown", 1.15)))
		if target_mod.has_method("apply_damage"):
			target_mod.apply_damage(float(cfg.get("attack_damage", 16.0)), "zombie", hit_point)

func _is_target_hidden_behind_walls(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target) or not is_inside_tree():
		return false
	var dist_m: float = global_position.distance_to(target.global_position)
	if dist_m <= 8.5:
		return false
	if _los_check_timer > 0.0:
		return not _cached_los_clear
	_los_check_timer = 0.35
	var ws_n = target.get("world_streamer_ref")
	var sm = ws_n.get("settlement_manager") if (ws_n and is_instance_valid(ws_n)) else null
	if sm == null or not sm.is_point_inside_building_interior(target.global_position + target.global_position.normalized() * 0.9, 0.25):
		_cached_los_clear = true
		return false
	var space := get_world_3d().direct_space_state
	if space == null:
		_cached_los_clear = true
		return false
	var z_eye: Vector3 = global_position + global_position.normalized() * 1.45
	var t_chest: Vector3 = target.global_position + target.global_position.normalized() * 1.15
	var q := PhysicsRayQueryParameters3D.create(z_eye, t_chest, 1)
	var excludes: Array[RID] = [get_rid()]
	if target is CollisionObject3D:
		excludes.append((target as CollisionObject3D).get_rid())
	q.exclude = excludes
	var hit := space.intersect_ray(q)
	_cached_los_clear = hit.is_empty()
	return not _cached_los_clear

func _resolve_active_target() -> Node3D:
	var best: Node3D = null
	var best_dist: float = INF
	var pos: Vector3 = global_position

	if target_node and is_instance_valid(target_node) and target_node.get("is_active_on_foot") == true:
		var hidden_p: bool = (ai_state == AIState.IDLE or ai_state == AIState.WANDER) and _is_target_hidden_behind_walls(target_node)
		if not hidden_p:
			var p_hp: float = float(target_node.get("current_health")) if "current_health" in target_node else 100.0
			if p_hp > 0.0:
				best = target_node
				best_dist = pos.distance_to(target_node.global_position)
	elif vehicle_target and is_instance_valid(vehicle_target):
		best = vehicle_target
		best_dist = pos.distance_to(vehicle_target.global_position)
	elif target_node and is_instance_valid(target_node):
		best = target_node
		best_dist = pos.distance_to(target_node.global_position)

	if npc_mgr_ref and is_instance_valid(npc_mgr_ref) and "npcs" in npc_mgr_ref:
		var best_sq: float = minf(best_dist, lose_interest_radius)
		best_sq *= best_sq
		for npc in npc_mgr_ref.npcs:
			if not is_instance_valid(npc) or not npc.is_alive():
				continue
			var d_sq: float = pos.distance_squared_to(npc.global_position)
			if d_sq <= best_sq:
				best_sq = d_sq
				best_dist = sqrt(d_sq)
				best = npc

	if wildlife_mgr_ref and is_instance_valid(wildlife_mgr_ref) and "animals" in wildlife_mgr_ref:
		var best_w_sq: float = minf(best_dist, lose_interest_radius * 0.75)
		best_w_sq *= best_w_sq
		for ani in wildlife_mgr_ref.animals:
			if not is_instance_valid(ani) or not ani.is_alive():
				continue
			var wd_sq: float = pos.distance_squared_to(ani.global_position)
			if wd_sq <= best_w_sq:
				best_w_sq = wd_sq
				best_dist = sqrt(wd_sq)
				best = ani

	return best

func _deliver_melee_hit(target: Node3D, dmg: float, dir_to_target: Vector3) -> void:
	attack_hit.emit(target, dmg)
	if target.has_method("take_damage"):
		target.take_damage(dmg, dir_to_target)
	elif target is RigidBody3D:
		var rb := target as RigidBody3D
		rb.apply_central_impulse(dir_to_target * (dmg * 18.0))
		if audio_mgr_ref and audio_mgr_ref.has_method("play_zombie_hit_sfx"):
			audio_mgr_ref.play_zombie_hit_sfx(int(variant), global_position)

func _pick_wander_direction(planet_up: Vector3) -> void:
	if eco_target_dir.length_squared() > 0.5:
		var to_eco: Vector3 = (eco_target_dir - planet_up).slide(planet_up)
		if to_eco.length() > 0.008:
			_wander_dir = to_eco.normalized()
			return
	var to_anchor: Vector3 = (spawn_anchor_dir - planet_up).slide(planet_up)
	var base_dir: Vector3 = facing_dir.slide(planet_up).normalized()
	if base_dir.is_zero_approx():
		var arb: Vector3 = Vector3.FORWARD if absf(planet_up.z) < 0.9 else Vector3.RIGHT
		base_dir = arb.slide(planet_up).normalized()
	if to_anchor.length() > 0.008:
		_wander_dir = to_anchor.normalized()
	else:
		_wander_dir = base_dir.rotated(planet_up, randf_range(-1.9, 1.9)).normalized()

func _avoid_water_direction(
	pos: Vector3,
	desired_dir: Vector3,
	planet_up: Vector3,
	planet_r: float,
	water_r: float,
	has_terrain: bool
) -> Vector3:
	if not has_terrain or not biome_mgr_ref:
		return desired_dir
	if _avoid_water_timer > 0.0 and pos.distance_squared_to(_avoid_water_pos) <= 2.25 and desired_dir.dot(_avoid_water_in_dir) >= 0.85:
		return _avoid_water_out_dir
	_avoid_water_timer = 0.28
	_avoid_water_pos = pos
	_avoid_water_in_dir = desired_dir
	var probe_dir: Vector3 = (pos + desired_dir * 3.2).normalized()
	var probe_r: float = planet_r + biome_mgr_ref.get_height_3d(probe_dir)
	if probe_r >= water_r + 0.35:
		_avoid_water_out_dir = desired_dir
		return desired_dir
	var left_cand: Vector3 = desired_dir.rotated(planet_up, 1.35).normalized()
	if planet_r + biome_mgr_ref.get_height_3d((pos + left_cand * 3.2).normalized()) >= water_r + 0.35:
		_avoid_water_out_dir = left_cand
		return left_cand
	var right_cand: Vector3 = desired_dir.rotated(planet_up, -1.35).normalized()
	if planet_r + biome_mgr_ref.get_height_3d((pos + right_cand * 3.2).normalized()) >= water_r + 0.35:
		_avoid_water_out_dir = right_cand
		return right_cand
	_avoid_water_out_dir = -desired_dir
	return _avoid_water_out_dir

func _rotate_toward_tangent(cur_dir: Vector3, target_dir: Vector3, planet_up: Vector3, rate: float, delta: float) -> Vector3:
	var c: Vector3 = cur_dir.slide(planet_up)
	if c.length_squared() < 0.001:
		return target_dir.slide(planet_up).normalized()
	c = c.normalized()
	var t: Vector3 = target_dir.slide(planet_up)
	if t.length_squared() < 0.001:
		return c
	t = t.normalized()
	var ang: float = c.signed_angle_to(t, planet_up)
	var step: float = clampf(ang, -rate * delta, rate * delta)
	return c.rotated(planet_up, step).normalized()

func _clamp_to_terrain(planet_r: float, has_terrain_query: bool) -> void:
	if not has_terrain_query or not biome_mgr_ref:
		return
	var post_pos: Vector3 = global_position
	if is_on_floor() and post_pos.length() >= planet_r + _cached_ground_h - 0.1:
		return
	var post_up: Vector3 = post_pos.normalized() if post_pos.length_squared() > 1.0 else Vector3.UP
	var post_h: float = _cached_ground_h
	if post_pos.distance_squared_to(_cached_ground_pos) > 0.64:
		_cached_ground_pos = post_pos
		post_h = biome_mgr_ref.get_height_3d(post_up)
		_cached_ground_h = post_h
		_ground_query_timer = 0.25
	var post_ground_r: float = planet_r + post_h
	if post_pos.length() < post_ground_r:
		global_position = post_up * post_ground_r
		var rad_v: float = velocity.dot(post_up)
		if rad_v < 0.0:
			velocity -= post_up * rad_v

func _update_locomotion_animation(horiz_speed: float, cfg: Dictionary) -> void:
	if not anim_player:
		return
	if ai_state in [AIState.ATTACK, AIState.HIT_STUN, AIState.DEAD]:
		return

	if ai_state == AIState.CHASE and horiz_speed > 0.35:
		var c_anim: String = str(cfg["chase_anim"])
		var ref_spd: float = 4.4 if c_anim == "Run" else 2.2
		var spd_scale: float = clampf(horiz_speed / ref_spd, 0.78, 1.40)
		_play_animation(c_anim, 0.14, spd_scale, false)
	elif horiz_speed > 0.25:
		var p_anim: String = str(cfg["patrol_anim"])
		var p_scale: float = clampf(horiz_speed / 1.45, 0.75, 1.30)
		_play_animation(p_anim, 0.16, p_scale, false)
	else:
		_play_animation("Idle", 0.20, 1.0, false)

func _play_animation(anim_name: String, blend: float, custom_speed: float, force_restart: bool = false) -> void:
	if not anim_player or not anim_player.has_animation(anim_name):
		return
	if force_restart or current_anim_name != anim_name or not anim_player.is_playing():
		current_anim_name = anim_name
		anim_player.play(anim_name, blend, custom_speed)
		if force_restart:
			anim_player.seek(0.0, true)
			anim_player.advance(0.0)
	else:
		anim_player.speed_scale = custom_speed
