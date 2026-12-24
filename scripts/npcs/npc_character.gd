class_name NPCCharacter
extends CharacterBody3D

## NPCCharacter
## Spherical-planet humanoid NPC supporting 3 behavioral archetypes:
## - NEUTRAL: peaceful townsfolk; ignore player unless attacked; fight zombies/looters.
## - HELPER: settlement defenders; avoid conflict with player until tolerance hits 0; fight zombies/looters.
## - LOOTER: camp raiders across all biomes; hostile on sight to player, zombies, neutrals, and helpers.

enum NPCType {
	NEUTRAL,
	HELPER,
	LOOTER
}

enum AIState {
	IDLE,
	PATROL,
	AVOID_CONFLICT,
	CHASE,
	ATTACK,
	HIT_STUN,
	DEAD
}

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const WeaponCatalogClass = preload("res://scripts/weapons/weapon_catalog.gd")
const WeaponPoseModifierClass = preload("res://scripts/weapons/weapon_pose_modifier.gd")

const MODEL_PATHS: Dictionary = {
	"neutral_man": "res://assets/models/npcs/npc_neutral.glb",
	"neutral_woman": "res://assets/models/npcs/npc_neutral_woman.glb",
	"helper": "res://assets/models/npcs/npc_helper.glb",
	"looter": "res://assets/models/npcs/npc_looter.glb",
	"looter_variant": "res://assets/models/npcs/npc_looter_variant.glb",
}

const TYPE_CONFIGS: Dictionary = {
	NPCType.NEUTRAL: {
		"id": "neutral",
		"display_name": "Town Resident",
		"max_health": 95.0,
		"patrol_speed": 1.65,
		"combat_speed": 3.45,
		"retreat_speed": 3.80,
		"detection_radius": 38.0,
		"lose_interest_radius": 58.0,
		"firearm_range": 42.0,
		"melee_range": 2.15,
		"capsule_radius": 0.34,
		"capsule_height": 1.74,
	},
	NPCType.HELPER: {
		"id": "helper",
		"display_name": "Settlement Guard",
		"max_health": 135.0,
		"patrol_speed": 1.85,
		"combat_speed": 4.25,
		"retreat_speed": 3.60,
		"detection_radius": 46.0,
		"lose_interest_radius": 68.0,
		"firearm_range": 52.0,
		"melee_range": 2.25,
		"capsule_radius": 0.35,
		"capsule_height": 1.78,
	},
	NPCType.LOOTER: {
		"id": "looter",
		"display_name": "Camp Looter",
		"max_health": 110.0,
		"patrol_speed": 1.75,
		"combat_speed": 4.45,
		"retreat_speed": 3.90,
		"detection_radius": 48.0,
		"lose_interest_radius": 72.0,
		"firearm_range": 50.0,
		"melee_range": 2.20,
		"capsule_radius": 0.35,
		"capsule_height": 1.76,
	},
}

const LOOPING_ANIMS: Array[String] = ["Idle", "Walk", "Run", "MeleeIdle", "PistolIdle", "RifleIdle"]
const ONESHOT_ANIMS: Array[String] = [
	"MeleeAttackH", "MeleeAttackD", "PistolShoot", "RifleShootRapid", "RifleReload", "HitReact", "Death"
]

static var _npc_scene_cache: Dictionary = {}
static var _weapon_scene_cache: Dictionary = {}

static func preload_npc_models() -> void:
	for key in MODEL_PATHS.keys():
		var path: String = MODEL_PATHS[key]
		if not _npc_scene_cache.has(path) and ResourceLoader.exists(path):
			_npc_scene_cache[path] = load(path)
	for wid in [
		WeaponCatalogClass.WeaponId.FIRE_AXE,
		WeaponCatalogClass.WeaponId.PISTOL_M1911,
		WeaponCatalogClass.WeaponId.RIFLE_AK74,
		WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12,
	]:
		var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(wid)
		var m_path: String = str(cfg.get("model_path", ""))
		if m_path != "" and not _weapon_scene_cache.has(m_path) and ResourceLoader.exists(m_path):
			_weapon_scene_cache[m_path] = load(m_path)

static func release_cached_resources() -> void:
	_npc_scene_cache.clear()
	_weapon_scene_cache.clear()

@export var npc_type: NPCType = NPCType.NEUTRAL
@export var turn_speed: float = 8.5
@export var gravity_accel: float = 21.0
@export var ground_accel: float = 18.0
@export var ground_decel: float = 20.0

var home_id: String = ""
var home_name: String = ""
var model_key: String = "neutral_man"
var spawn_anchor_dir: Vector3 = Vector3.UP
var patrol_points: Array[Vector3] = []
var equipped_weapon_id: int = WeaponCatalogClass.WeaponId.PISTOL_M1911

var biome_mgr_ref: RefCounted = null
var npc_mgr_ref: Node = null
var zombie_mgr_ref: Node = null
var wildlife_mgr_ref: Node = null
var perf_monitor_ref: Node = null
var group_id: int = -1
var member_id: int = -1
var eco_target_dir: Vector3 = Vector3.ZERO
var player_ref: Node3D = null
var vehicle_ref: Node3D = null
var weapon_fx_ref: Node = null
var audio_mgr_ref: Node = null

var ai_state: AIState = AIState.IDLE
var ai_paused: bool = false
var health: float = 95.0
var max_health: float = 95.0
var dead_elapsed: float = 0.0
var facing_dir: Vector3 = Vector3.FORWARD
var current_anim_name: String = ""
var current_target: Node3D = null

var _hostile_to_player: bool = false
var _local_tolerance: float = 100.0
var _avoid_conflict_timer: float = 0.0
var _patrol_index: int = 0
var _patrol_dir: Vector3 = Vector3.FORWARD
var _state_timer: float = 0.0
var _wander_timer: float = 1.6
var _attack_cooldown_timer: float = 0.0
var _attack_clip_duration: float = 0.65
var _attack_hit_applied: bool = false
var _attack_index: int = 0
var _los_check_timer: float = 0.0
var _cached_los_clear: bool = true
var _pending_attack_target: Node3D = null
var _strafe_sign: float = 1.0
var _rng_seed_val: int = 1
var _stun_cooldown: float = 0.0

var collision_shape: CollisionShape3D = null
var visual_root: Node3D = null
var model_instance: Node3D = null
var anim_player: AnimationPlayer = null
var skeleton: Skeleton3D = null
var weapon_pose_modifier: WeaponPoseModifierClass = null
var weapon_attachment: BoneAttachment3D = null
var _target_resolve_timer: float = 0.0
var _ground_query_timer: float = 0.0
var _cached_ground_pos: Vector3 = Vector3(999999, 999999, 999999)
var _cached_ground_h: float = 0.0
var _dead_settled: bool = false
var _lod_phase: int = 0
var _avoid_water_timer: float = 0.0
var _avoid_water_pos: Vector3 = Vector3(999999, 999999, 999999)
var _avoid_water_in_dir: Vector3 = Vector3.ZERO
var _avoid_water_out_dir: Vector3 = Vector3.ZERO
var _npc_meshes: Array[MeshInstance3D] = []
var _shadow_lod_timer: float = 0.0
var _shadows_enabled: bool = true
var palm_anchor: Node3D = null
var weapon_mount: Node3D = null
var muzzle_marker: Marker3D = null
var _weapon_nodes: Dictionary = {}

signal state_changed(new_state: int)
signal npc_attacked(target: Node3D, damage: float)
signal died(npc: Node3D)

func _ready() -> void:
	collision_layer = 2
	collision_mask = 1
	max_slides = 4
	floor_stop_on_slope = true
	floor_max_angle = deg_to_rad(52.0)
	collision_shape = get_node_or_null("CollisionShape3D") as CollisionShape3D
	visual_root = get_node_or_null("VisualRoot") as Node3D

func configure(
	p_type: NPCType,
	p_model_key: String,
	p_weapon_id: int,
	p_home_id: String,
	p_home_name: String,
	p_anchor_dir: Vector3,
	p_patrol: Array[Vector3] = [],
	p_seed: int = 1
) -> void:
	npc_type = p_type
	model_key = p_model_key
	equipped_weapon_id = p_weapon_id
	home_id = p_home_id
	home_name = p_home_name
	spawn_anchor_dir = p_anchor_dir.normalized()
	patrol_points = p_patrol.duplicate()
	_rng_seed_val = p_seed
	_lod_phase = absi(p_seed) & 1
	_strafe_sign = 1.0 if (p_seed % 2 == 0) else -1.0

	var cfg: Dictionary = TYPE_CONFIGS[npc_type]
	max_health = float(cfg["max_health"])
	health = max_health
	ai_state = AIState.IDLE
	dead_elapsed = 0.0
	_state_timer = 0.0
	_wander_timer = randf_range(0.6, 2.2)
	_attack_cooldown_timer = randf_range(0.05, 0.35)
	_hostile_to_player = (npc_type == NPCType.LOOTER)
	_local_tolerance = 100.0
	_avoid_conflict_timer = 0.0
	current_target = null
	_dead_settled = false
	_target_resolve_timer = 0.0
	_ground_query_timer = 0.0
	_cached_ground_pos = Vector3(999999, 999999, 999999)
	_avoid_water_timer = 0.0
	_avoid_water_pos = Vector3(999999, 999999, 999999)
	_shadow_lod_timer = 0.0
	velocity = Vector3.ZERO

	_ensure_collision_shape(float(cfg["capsule_radius"]), float(cfg["capsule_height"]))
	var m_path: String = str(MODEL_PATHS.get(model_key, MODEL_PATHS["neutral_man"]))
	if model_instance == null or str(get_meta("_built_model_key", "")) != model_key:
		set_meta("_built_model_key", model_key)
		_ensure_visual_model(m_path)
		_configure_animations()
		_setup_weapon_system(equipped_weapon_id)
	_equip_npc_weapon(equipped_weapon_id)
	_play_animation("Idle", 0.0, 1.0, true)
	visible = true
	set_physics_process(true)

func deactivate_to_pool() -> void:
	current_target = null
	_pending_attack_target = null
	ai_state = AIState.DEAD
	velocity = Vector3.ZERO
	if collision_shape:
		collision_shape.disabled = true
	visible = false
	set_physics_process(false)

func _ensure_collision_shape(rad: float, h: float) -> void:
	if not collision_shape:
		collision_shape = CollisionShape3D.new()
		collision_shape.name = "CollisionShape3D"
		add_child(collision_shape)
	var cap: CapsuleShape3D = collision_shape.shape as CapsuleShape3D
	if cap == null:
		cap = CapsuleShape3D.new()
		collision_shape.shape = cap
	cap.radius = rad
	cap.height = h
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

	var scn: PackedScene = _npc_scene_cache.get(model_path)
	if not scn and ResourceLoader.exists(model_path):
		scn = load(model_path)
		_npc_scene_cache[model_path] = scn

	model_instance = null
	_npc_meshes.clear()
	_shadows_enabled = true
	if scn:
		model_instance = scn.instantiate() as Node3D
		model_instance.name = "NPCModel"
		visual_root.add_child(model_instance)
		anim_player = model_instance.find_child("AnimationPlayer", true, false) as AnimationPlayer
		skeleton = model_instance.find_child("Skeleton3D", true, false) as Skeleton3D
		for c in model_instance.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			mi.visibility_range_end = 155.0
			mi.visibility_range_end_margin = 10.0
			_npc_meshes.append(mi)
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

func _setup_weapon_system(initial_weapon_id: int = -1) -> void:
	for wid_k in _weapon_nodes.keys():
		var old_w = _weapon_nodes[wid_k]
		if is_instance_valid(old_w):
			old_w.queue_free()
	_weapon_nodes.clear()
	if not skeleton:
		weapon_pose_modifier = null
		weapon_attachment = null
		return

	weapon_pose_modifier = WeaponPoseModifierClass.new()
	weapon_pose_modifier.name = "WeaponPoseModifier"
	weapon_pose_modifier.preferred_process_mode = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_IDLE
	skeleton.add_child(weapon_pose_modifier)
	weapon_pose_modifier.setup(skeleton, anim_player)

	weapon_attachment = BoneAttachment3D.new()
	weapon_attachment.name = "RightHandWeaponAttachment"
	weapon_attachment.bone_name = "mixamorig_RightHand"
	skeleton.add_child(weapon_attachment)

	palm_anchor = Node3D.new()
	palm_anchor.name = "RightHandPalmAnchor"
	palm_anchor.transform = WeaponPoseModifierClass.get_palm_anchor_transform()
	weapon_attachment.add_child(palm_anchor)

	weapon_mount = Node3D.new()
	weapon_mount.name = "WeaponMount"
	palm_anchor.add_child(weapon_mount)

	muzzle_marker = Marker3D.new()
	muzzle_marker.name = "MuzzleMarker"
	weapon_mount.add_child(muzzle_marker)

	if initial_weapon_id >= 0 and initial_weapon_id != WeaponCatalogClass.WeaponId.UNARMED:
		_ensure_npc_weapon_node(initial_weapon_id)

func _ensure_npc_weapon_node(wid: int) -> void:
	if _weapon_nodes.has(wid) and is_instance_valid(_weapon_nodes[wid]):
		return
	if not weapon_mount:
		return
	var wcfg: Dictionary = WeaponCatalogClass.get_weapon_config(wid)
	var m_path: String = str(wcfg.get("model_path", ""))
	if m_path == "":
		return
	var scn: PackedScene = _weapon_scene_cache.get(m_path)
	if not scn and ResourceLoader.exists(m_path):
		scn = load(m_path)
		_weapon_scene_cache[m_path] = scn
	if scn:
		var inst := scn.instantiate() as Node3D
		inst.name = "NPCWeapon_%s" % str(wcfg["key"])
		inst.visible = false
		for ch in inst.find_children("*", "MeshInstance3D", true, false):
			var wmi := ch as MeshInstance3D
			wmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			wmi.visibility_range_end = 155.0
			wmi.visibility_range_end_margin = 10.0
		weapon_mount.add_child(inst)
		_weapon_nodes[wid] = inst

func _resolve_npc_clip(preferred: String, fallback: String) -> String:
	if anim_player and preferred != "" and anim_player.has_animation(preferred):
		return preferred
	if anim_player and fallback != "" and anim_player.has_animation(fallback):
		return fallback
	return "Idle"

func _equip_npc_weapon(weapon_id: int) -> void:
	equipped_weapon_id = weapon_id
	if weapon_id != WeaponCatalogClass.WeaponId.UNARMED:
		_ensure_npc_weapon_node(weapon_id)
	var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(weapon_id)
	for wid_v in _weapon_nodes.keys():
		var wn: Node3D = _weapon_nodes[int(wid_v)]
		if is_instance_valid(wn):
			wn.visible = (int(wid_v) == weapon_id)
	if weapon_mount:
		weapon_mount.position = cfg.get("grip_offset", Vector3.ZERO)
		weapon_mount.rotation_degrees = cfg.get("grip_rot_deg", Vector3.ZERO)
	if muzzle_marker:
		muzzle_marker.position = cfg.get("muzzle_offset", Vector3(0.0, 0.08, -0.35))
	if weapon_pose_modifier:
		if weapon_id == WeaponCatalogClass.WeaponId.UNARMED:
			weapon_pose_modifier.clear_weapon(0.1)
		else:
			var raw_idle: String = str(cfg.get("idle_anim", "PistolIdle"))
			var use_idle: String = _resolve_npc_clip(raw_idle, "RifleIdle" if "Shotgun" in raw_idle else "PistolIdle")
			weapon_pose_modifier.set_weapon_alignment_config(
				weapon_mount.transform if weapon_mount else Transform3D.IDENTITY,
				cfg.get("foregrip_offset", Vector3.ZERO),
				bool(cfg.get("use_left_hand_ik", false)),
				str(cfg.get("kind", "")) == "melee",
				str(cfg.get("finger_curl_preset", "")),
				str(cfg.get("reload_style", "")),
				cfg.get("reload_port_offset", Vector3(0.0, -0.07, -0.16))
			)
			weapon_pose_modifier.set_weapon_idle(use_idle, 0.10, true)
			weapon_pose_modifier.target_upper_weight = 1.0 if npc_type == NPCType.LOOTER else 0.0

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

func get_type_id() -> String:
	return str(TYPE_CONFIGS[npc_type]["id"])

func get_display_name() -> String:
	return str(TYPE_CONFIGS[npc_type]["display_name"])

func is_alive() -> bool:
	return ai_state != AIState.DEAD

func get_tolerance() -> float:
	if npc_type != NPCType.HELPER:
		return 0.0 if _hostile_to_player else 100.0
	if npc_mgr_ref and is_instance_valid(npc_mgr_ref) and npc_mgr_ref.has_method("get_settlement_tolerance"):
		return float(npc_mgr_ref.get_settlement_tolerance(home_id))
	return _local_tolerance

func is_hostile_to_player() -> bool:
	if npc_type == NPCType.LOOTER:
		return true
	if npc_type == NPCType.NEUTRAL:
		return _hostile_to_player
	return _hostile_to_player or get_tolerance() <= 0.0

func is_hostile_to_npc(other: Node3D) -> bool:
	if other == null or not is_instance_valid(other) or other == self:
		return false
	if not ("npc_type" in other):
		return false
	if other.has_method("is_alive") and not other.is_alive():
		return false
	var other_t: int = int(other.get("npc_type"))
	if npc_type == NPCType.LOOTER:
		return other_t != NPCType.LOOTER
	return other_t == NPCType.LOOTER

func on_provoked_by_player(amount: float, is_direct_hit: bool = false) -> void:
	if ai_state == AIState.DEAD:
		return
	if npc_type == NPCType.LOOTER:
		_hostile_to_player = true
		return
	if npc_type == NPCType.NEUTRAL:
		if is_direct_hit or amount >= 25.0:
			_hostile_to_player = true
			if npc_mgr_ref and is_instance_valid(npc_mgr_ref) and npc_mgr_ref.has_method("alert_settlement_neutral_attacked"):
				npc_mgr_ref.alert_settlement_neutral_attacked(home_id, global_position)
		return

	# Helper NPC: avoid conflict while tolerance remains (> 0); attack once tolerance hits 0
	var tol: float = 100.0
	if npc_mgr_ref and is_instance_valid(npc_mgr_ref) and npc_mgr_ref.has_method("reduce_settlement_tolerance"):
		tol = float(npc_mgr_ref.reduce_settlement_tolerance(home_id, amount, home_name))
	else:
		_local_tolerance = maxf(0.0, _local_tolerance - amount)
		tol = _local_tolerance

	if tol <= 0.0:
		_hostile_to_player = true
		_avoid_conflict_timer = 0.0
		if ai_state == AIState.AVOID_CONFLICT:
			ai_state = AIState.CHASE
			_state_timer = 0.0
			state_changed.emit(ai_state)
	elif tol < 90.0:
		_avoid_conflict_timer = 4.2
		if ai_state in [AIState.IDLE, AIState.PATROL]:
			ai_state = AIState.AVOID_CONFLICT
			_state_timer = 0.0
			state_changed.emit(ai_state)

func take_damage(amount: float, knockback_dir: Vector3 = Vector3.ZERO, attacker: Node = null) -> void:
	var imp: Vector3 = knockback_dir.normalized() * 5.2 if knockback_dir.length_squared() > 0.01 else Vector3.ZERO
	apply_hit(amount, imp, false, false, attacker)

func apply_hit(
	damage: float,
	knockback_impulse: Vector3,
	_is_vehicle_hit: bool = false,
	is_one_shot: bool = false,
	attacker: Node = null
) -> void:
	if ai_state == AIState.DEAD:
		return
	if attacker != null and is_instance_valid(attacker):
		if attacker == player_ref or (attacker is PlayerCharacter):
			var prov_amt: float = 48.0 if damage >= 25.0 else 32.0
			on_provoked_by_player(prov_amt, true)
		elif attacker is Node3D and "npc_type" in attacker:
			current_target = attacker as Node3D

	if is_one_shot:
		health = 0.0
	else:
		health = maxf(0.0, health - damage)
	velocity += knockback_impulse

	if health <= 0.0:
		_enter_dead_state()
	else:
		if audio_mgr_ref and audio_mgr_ref.has_method("play_npc_hit_sfx"):
			audio_mgr_ref.play_npc_hit_sfx(global_position)
		if _is_vehicle_hit or damage >= 48.0 or _stun_cooldown <= 0.0:
			_stun_cooldown = 1.4
			ai_state = AIState.HIT_STUN
			_state_timer = 0.0
			_attack_hit_applied = true
			_play_animation("HitReact", 0.06, 1.15, true)
			state_changed.emit(ai_state)

func _enter_dead_state() -> void:
	ai_state = AIState.DEAD
	_state_timer = 0.0
	dead_elapsed = 0.0
	if collision_shape:
		collision_shape.disabled = true
	if weapon_pose_modifier:
		weapon_pose_modifier.clear_weapon(0.05)
	_play_animation("Death", 0.08, 1.08, true)
	if audio_mgr_ref and audio_mgr_ref.has_method("play_npc_death_sfx"):
		audio_mgr_ref.play_npc_death_sfx(global_position)
	state_changed.emit(ai_state)
	died.emit(self)

func _is_target_living_combatant(node: Node3D) -> bool:
	if node == null or not is_instance_valid(node) or node == self:
		return false
	if node == player_ref:
		if node.get("is_active_on_foot") != true:
			return false
		if "current_health" in node and float(node.current_health) <= 0.0:
			return false
		return is_hostile_to_player()
	if node == vehicle_ref:
		if player_ref and player_ref.get("is_active_on_foot") == false:
			return is_hostile_to_player()
		return false
	if "ai_state" in node and "variant" in node:
		# ZombieCharacter
		return int(node.get("ai_state")) != 5 # ZombieCharacter.AIState.DEAD
	if "npc_type" in node:
		return is_hostile_to_npc(node)
	return false

func _resolve_active_target() -> Node3D:
	var cfg: Dictionary = TYPE_CONFIGS[npc_type]
	var max_r: float = float(cfg["lose_interest_radius"])
	var pos: Vector3 = global_position
	var best: Node3D = null
	var best_score: float = INF

	# 1. Hostile Zombie targets (ALL NPCs fight zombies!)
	if zombie_mgr_ref and is_instance_valid(zombie_mgr_ref) and "zombies" in zombie_mgr_ref:
		for z in zombie_mgr_ref.zombies:
			if not is_instance_valid(z) or int(z.ai_state) == 5:
				continue
			var d: float = pos.distance_to(z.global_position)
			if d <= max_r and d < best_score:
				best_score = d
				best = z

	# 2. Other hostile NPCs (Looters attack Neutrals/Helpers; Neutrals/Helpers fight Looters)
	if npc_mgr_ref and is_instance_valid(npc_mgr_ref) and "npcs" in npc_mgr_ref:
		var max_r_sq: float = max_r * max_r
		for other in npc_mgr_ref.npcs:
			if not is_instance_valid(other) or not other.is_alive():
				continue
			if not is_hostile_to_npc(other):
				continue
			var d_sq: float = pos.distance_squared_to(other.global_position)
			if d_sq <= max_r_sq:
				var d: float = sqrt(d_sq)
				if d < best_score:
					best_score = d
					best = other

	# 3. Player (if hostile based on NPC behavior type)
	if is_hostile_to_player():
		if player_ref and is_instance_valid(player_ref) and player_ref.get("is_active_on_foot") == true:
			var p_hp: float = float(player_ref.get("current_health")) if "current_health" in player_ref else 100.0
			if p_hp > 0.0:
				var dp: float = pos.distance_to(player_ref.global_position)
				if dp <= max_r and (dp * 0.92) < best_score:
					best_score = dp * 0.92
					best = player_ref
		elif vehicle_ref and is_instance_valid(vehicle_ref):
			if not player_ref or player_ref.get("is_active_on_foot") != true:
				var dv: float = pos.distance_to(vehicle_ref.global_position)
				if dv <= max_r and dv < best_score:
					best_score = dv
					best = vehicle_ref

	return best

func _is_firearm_equipped() -> bool:
	var wcfg: Dictionary = WeaponCatalogClass.get_weapon_config(equipped_weapon_id)
	return str(wcfg.get("kind", "melee")) == "hitscan"

func _get_combat_range(is_vehicle_target: bool) -> float:
	var cfg: Dictionary = TYPE_CONFIGS[npc_type]
	if _is_firearm_equipped():
		var wcfg: Dictionary = WeaponCatalogClass.get_weapon_config(equipped_weapon_id)
		var base_r: float = minf(float(cfg["firearm_range"]), float(wcfg.get("range", 45.0)) * 0.65)
		return base_r + (6.0 if is_vehicle_target else 0.0)
	return float(cfg["melee_range"]) + (1.2 if is_vehicle_target else 0.0)

func _get_focus_position() -> Vector3:
	if player_ref and is_instance_valid(player_ref) and player_ref.get("is_active_on_foot") == true:
		return player_ref.global_position
	if vehicle_ref and is_instance_valid(vehicle_ref):
		return vehicle_ref.global_position
	if player_ref and is_instance_valid(player_ref):
		return player_ref.global_position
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
			for mi in _npc_meshes:
				if is_instance_valid(mi):
					mi.cast_shadow = s_mode
	var anim_lod_lim: float = float(perf_monitor_ref.get_actor_anim_lod_dist_m()) if (perf_monitor_ref and is_instance_valid(perf_monitor_ref) and perf_monitor_ref.has_method("get_actor_anim_lod_dist_m")) else 45.0
	var behind_cam: bool = false
	if dist_focus_sq > 18.0 * 18.0 and is_inside_tree():
		var vp := get_viewport()
		var cam := vp.get_camera_3d() if vp else null
		if cam:
			behind_cam = (-cam.global_transform.basis.z).dot((pos - cam.global_position).normalized()) < -0.25
	if weapon_pose_modifier:
		var neutral_resting: bool = (npc_type == NPCType.NEUTRAL and ai_state in [AIState.IDLE, AIState.PATROL])
		var want_wpm: bool = (not neutral_resting) and (not behind_cam) and (dist_focus_sq <= minf(34.0, anim_lod_lim) * minf(34.0, anim_lod_lim)) and ai_state != AIState.DEAD
		if weapon_pose_modifier.active != want_wpm:
			weapon_pose_modifier.active = want_wpm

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
	_los_check_timer = maxf(0.0, _los_check_timer - delta)
	_avoid_conflict_timer = maxf(0.0, _avoid_conflict_timer - delta)
	_target_resolve_timer = maxf(0.0, _target_resolve_timer - delta)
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
		v_radial = minf(v_radial, -1.2) if on_ground else (v_radial - gravity_accel * delta)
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

	var cfg: Dictionary = TYPE_CONFIGS[npc_type]
	if _target_resolve_timer <= 0.0 or (current_target != null and not is_instance_valid(current_target)):
		_target_resolve_timer = randf_range(0.16, 0.24)
		current_target = _resolve_active_target()
	var dist_to_target: float = INF
	var dir_to_target: Vector3 = Vector3.ZERO
	if current_target and is_instance_valid(current_target):
		var tang_vec: Vector3 = (current_target.global_position - pos).slide(planet_up)
		dist_to_target = tang_vec.length()
		if dist_to_target > 0.01:
			dir_to_target = tang_vec / dist_to_target

	var is_veh: bool = (current_target != null and current_target == vehicle_ref)
	var combat_range: float = _get_combat_range(is_veh)
	var det_r: float = float(cfg["detection_radius"])
	var lose_r: float = float(cfg["lose_interest_radius"])
	var has_los: bool = false
	if current_target and dist_to_target <= combat_range + 4.0:
		has_los = _check_line_of_sight(current_target)

	# Helper avoidance behavior: if Helper tolerance is worn down (>0 but <90) and no combat target overrides
	var player_near_avoid: bool = (
		npc_type == NPCType.HELPER
		and not is_hostile_to_player()
		and _avoid_conflict_timer > 0.0
		and current_target == null
		and player_ref != null
		and is_instance_valid(player_ref)
		and pos.distance_to(player_ref.global_position) < 28.0
	)

	match ai_state:
		AIState.HIT_STUN:
			if _state_timer >= 0.45:
				if current_target and dist_to_target <= lose_r:
					ai_state = AIState.CHASE
				elif player_near_avoid:
					ai_state = AIState.AVOID_CONFLICT
				else:
					ai_state = AIState.IDLE
				_state_timer = 0.0
				state_changed.emit(ai_state)
		AIState.AVOID_CONFLICT:
			if current_target != null:
				ai_state = AIState.CHASE
				_state_timer = 0.0
				state_changed.emit(ai_state)
			elif is_hostile_to_player() and player_ref and is_instance_valid(player_ref):
				ai_state = AIState.CHASE
				_state_timer = 0.0
				state_changed.emit(ai_state)
			elif not player_near_avoid:
				ai_state = AIState.PATROL
				_state_timer = 0.0
				state_changed.emit(ai_state)
		AIState.ATTACK:
			if dist_to_target > 0.05:
				facing_dir = _rotate_toward_tangent(facing_dir, dir_to_target, planet_up, turn_speed * 1.5, delta)
			var trigger_t: float = 0.04 if _is_firearm_equipped() else (_attack_clip_duration * 0.40)
			if not _attack_hit_applied and _state_timer >= trigger_t:
				_attack_hit_applied = true
				var atk_target: Node3D = current_target if (current_target and is_instance_valid(current_target)) else _pending_attack_target
				if atk_target and _is_target_living_combatant(atk_target):
					if _is_firearm_equipped():
						_deliver_firearm_shot(atk_target)
					else:
						var d_atk: float = (atk_target.global_position - pos).slide(planet_up).length()
						if d_atk <= combat_range + 0.75:
							_deliver_melee_hit(atk_target)
			if _state_timer >= _attack_clip_duration:
				if current_target and dist_to_target <= lose_r:
					ai_state = AIState.CHASE
				else:
					ai_state = AIState.IDLE
				_state_timer = 0.0
				state_changed.emit(ai_state)
		AIState.CHASE:
			if not current_target or dist_to_target > lose_r:
				ai_state = AIState.AVOID_CONFLICT if player_near_avoid else AIState.IDLE
				_state_timer = 0.0
				state_changed.emit(ai_state)
			elif dist_to_target <= combat_range and _attack_cooldown_timer <= 0.0 and (not _is_firearm_equipped() or has_los):
				_start_attack(current_target)
		AIState.IDLE, AIState.PATROL:
			if current_target and dist_to_target <= det_r:
				ai_state = AIState.CHASE
				_state_timer = 0.0
				state_changed.emit(ai_state)
			elif player_near_avoid:
				ai_state = AIState.AVOID_CONFLICT
				_state_timer = 0.0
				state_changed.emit(ai_state)
			else:
				_wander_timer -= delta
				if _wander_timer <= 0.0:
					if ai_state == AIState.IDLE:
						_pick_patrol_direction(planet_up)
						ai_state = AIState.PATROL
						_wander_timer = randf_range(2.2, 4.4)
					else:
						ai_state = AIState.IDLE
						_wander_timer = randf_range(1.4, 3.0)
					_state_timer = 0.0
					state_changed.emit(ai_state)

	# Upper-body weapon readiness blend (Neutrals relax weapon on idle/patrol; Guards & Looters carry ready)
	if weapon_pose_modifier:
		var want_ready: bool = (ai_state in [AIState.CHASE, AIState.ATTACK, AIState.AVOID_CONFLICT]) or (npc_type != NPCType.NEUTRAL)
		weapon_pose_modifier.target_upper_weight = 1.0 if want_ready else 0.0
		weapon_pose_modifier.walk_move_speed = v_tang.length()
		if current_target and is_instance_valid(current_target) and ai_state in [AIState.CHASE, AIState.ATTACK]:
			var aim_from: Vector3 = pos + planet_up * 1.42
			var aim_to: Vector3 = current_target.global_position + planet_up * 1.05
			var aim_v: Vector3 = (aim_to - aim_from).normalized()
			weapon_pose_modifier.aim_pitch_rad = clampf(asin(clampf(aim_v.dot(planet_up), -0.6, 0.6)), -0.45, 0.45)
		else:
			weapon_pose_modifier.aim_pitch_rad = 0.0

	# Locomotion target velocity
	var desired_tang_vel := Vector3.ZERO
	if ai_state == AIState.AVOID_CONFLICT and player_ref and is_instance_valid(player_ref):
		var away_p: Vector3 = (pos - player_ref.global_position).slide(planet_up)
		if away_p.length_squared() > 0.01:
			var move_d: Vector3 = away_p.normalized().rotated(planet_up, _strafe_sign * 0.45)
			move_d = _avoid_water_direction(pos, move_d, planet_up, planet_r, water_r, has_terrain_query)
			desired_tang_vel = move_d * float(cfg["retreat_speed"])
			facing_dir = _rotate_toward_tangent(facing_dir, -away_p.normalized(), planet_up, turn_speed, delta)
	elif ai_state == AIState.CHASE and current_target:
		facing_dir = _rotate_toward_tangent(facing_dir, dir_to_target, planet_up, turn_speed * 1.25, delta)
		if _is_firearm_equipped():
			var ideal_dist: float = clampf(combat_range * 0.56, 11.0, 22.0)
			var move_d := Vector3.ZERO
			var spd_m: float = float(cfg["patrol_speed"]) * 0.85
			if dist_to_target > ideal_dist + 2.5 or not has_los:
				move_d = dir_to_target
				spd_m = float(cfg["combat_speed"])
			elif dist_to_target < ideal_dist - 4.5:
				# Cautious backpedal slower than Zombie chase speed so melee predators remain dangerous
				move_d = (-dir_to_target + facing_dir.cross(planet_up) * _strafe_sign * 0.65).normalized()
				spd_m = float(cfg["patrol_speed"]) * 0.72
			else:
				move_d = (facing_dir.cross(planet_up) * _strafe_sign).normalized()
				spd_m = float(cfg["patrol_speed"]) * 1.15
			move_d = _avoid_water_direction(pos, move_d, planet_up, planet_r, water_r, has_terrain_query)
			desired_tang_vel = move_d * spd_m
		else:
			if dist_to_target > combat_range * 0.72:
				var move_d: Vector3 = _avoid_water_direction(pos, dir_to_target, planet_up, planet_r, water_r, has_terrain_query)
				desired_tang_vel = move_d * float(cfg["combat_speed"])
	elif ai_state == AIState.PATROL:
		var pat_d: Vector3 = _avoid_water_direction(pos, _patrol_dir, planet_up, planet_r, water_r, has_terrain_query)
		_patrol_dir = pat_d
		desired_tang_vel = pat_d * float(cfg["patrol_speed"])
		facing_dir = _rotate_toward_tangent(facing_dir, pat_d, planet_up, turn_speed * 0.72, delta)

	if ai_state == AIState.IDLE and on_ground and desired_tang_vel.length_squared() < 0.001 and v_tang.length_squared() < 0.002:
		v_tang = Vector3.ZERO
		v_radial = minf(v_radial, -1.2)
		velocity = planet_up * v_radial
	else:
		var accel_rate: float = ground_accel if desired_tang_vel.length_squared() > 0.05 else ground_decel
		v_tang = v_tang.move_toward(desired_tang_vel, accel_rate * delta)
		v_radial = minf(v_radial, -1.2) if on_ground else (v_radial - gravity_accel * delta)
		velocity = v_tang + planet_up * v_radial
		move_and_slide()

	_clamp_to_terrain(planet_r, has_terrain_query)

	var post_up: Vector3 = global_position.normalized() if global_position.length_squared() > 1.0 else planet_up
	align_to_surface_normal(post_up, facing_dir)
	_update_locomotion_animation(v_tang.length())

func _start_attack(target: Node3D) -> void:
	_pending_attack_target = target
	var wcfg: Dictionary = WeaponCatalogClass.get_weapon_config(equipped_weapon_id)
	if _is_firearm_equipped():
		var fire_anim_list: Array = wcfg.get("attack_anims", ["PistolShoot"])
		var pref_anim: String = str(fire_anim_list[0])
		var chosen_fire: String = _resolve_npc_clip(pref_anim, "RifleShootRapid" if "Shotgun" in pref_anim else "PistolShoot")
		_attack_clip_duration = clampf(float(wcfg.get("cooldown", 0.35)), 0.24, 0.75)
		var ai_cooldown: float = maxf(float(wcfg.get("cooldown", 0.35)) * 2.2, 0.38 if equipped_weapon_id == WeaponCatalogClass.WeaponId.RIFLE_AK74 else 0.78)
		_attack_cooldown_timer = ai_cooldown + randf_range(0.0, 0.24)
		_attack_hit_applied = false
		ai_state = AIState.ATTACK
		_state_timer = 0.0
		if weapon_pose_modifier:
			weapon_pose_modifier.play_oneshot(chosen_fire, 1.05, 0.03, _attack_clip_duration)
		_play_animation("Idle", 0.10, 1.0, false)
	else:
		var melee_choices: Array = ["MeleeAttackH", "MeleeAttackD"]
		var chosen_m: String = _resolve_npc_clip(str(melee_choices[_attack_index % melee_choices.size()]), "MeleeAttackH")
		_attack_index += 1
		_attack_clip_duration = 0.72
		if anim_player and anim_player.has_animation(chosen_m):
			var ma: Animation = anim_player.get_animation(chosen_m)
			if ma:
				_attack_clip_duration = maxf(0.45, ma.length / 1.2)
		_attack_cooldown_timer = float(wcfg.get("cooldown", 0.72)) * 1.45
		_attack_hit_applied = false
		ai_state = AIState.ATTACK
		_state_timer = 0.0
		if weapon_pose_modifier:
			weapon_pose_modifier.play_oneshot(chosen_m, 1.2, 0.04, _attack_clip_duration)
		_play_animation(chosen_m, 0.08, 1.2, true)
	state_changed.emit(ai_state)

func _deliver_melee_hit(target: Node3D) -> void:
	var wcfg: Dictionary = WeaponCatalogClass.get_weapon_config(equipped_weapon_id)
	var base_dmg: float = float(wcfg.get("damage", 40.0))
	var is_pl: bool = (target == player_ref or target is PlayerCharacter)
	var dmg: float = 16.0 if is_pl else clampf(base_dmg * 0.55, 28.0, 52.0)
	var up_n: Vector3 = global_position.normalized()
	var dir_to: Vector3 = (target.global_position - global_position).slide(up_n).normalized()
	npc_attacked.emit(target, dmg)
	if audio_mgr_ref and audio_mgr_ref.has_method("play_npc_weapon_fire_sfx"):
		audio_mgr_ref.play_npc_weapon_fire_sfx("fire_axe", global_position)
	if target.has_method("apply_hit") and target != player_ref:
		target.apply_hit(dmg, dir_to * 8.0, false, false)
	elif target.has_method("take_damage"):
		target.take_damage(dmg, dir_to)

func _deliver_firearm_shot(target: Node3D) -> void:
	if not is_inside_tree():
		return
	var wcfg: Dictionary = WeaponCatalogClass.get_weapon_config(equipped_weapon_id)
	var up_n: Vector3 = global_position.normalized() if global_position.length_squared() > 1.0 else Vector3.UP
	var muzzle_pos: Vector3 = muzzle_marker.global_position if (muzzle_marker and is_instance_valid(muzzle_marker)) else (global_position + up_n * 1.45 + facing_dir * 0.65)
	var aim_offset_h: float = 1.15 if (target != vehicle_ref) else 0.75
	var aim_pt: Vector3 = target.global_position + up_n * aim_offset_h
	var aim_dir: Vector3 = (aim_pt - muzzle_pos).normalized()
	if aim_dir.is_zero_approx():
		aim_dir = facing_dir

	var tracer_col: Color = wcfg.get("tracer_color", Color(1.0, 0.80, 0.30))
	if weapon_fx_ref and is_instance_valid(weapon_fx_ref) and weapon_fx_ref.has_method("spawn_muzzle_flash"):
		weapon_fx_ref.spawn_muzzle_flash(muzzle_pos, aim_dir, tracer_col, 0.75)
	if audio_mgr_ref and audio_mgr_ref.has_method("play_npc_weapon_fire_sfx"):
		audio_mgr_ref.play_npc_weapon_fire_sfx(str(wcfg.get("key", "pistol_m1911")), muzzle_pos)

	var pellets: int = mini(4, int(wcfg.get("pellets", 1)))
	var base_spread_deg: float = float(wcfg.get("spread_deg", 1.0)) * 0.75 + (1.1 if target == player_ref else 0.5)
	var spread_rad: float = deg_to_rad(base_spread_deg)
	var range_m: float = _get_combat_range(target == vehicle_ref) + 12.0
	var space := get_world_3d().direct_space_state
	var is_pl: bool = (target == player_ref or target is PlayerCharacter)
	var raw_dmg: float = float(wcfg.get("damage", 32.0))
	var dmg: float = (9.5 if equipped_weapon_id != WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12 else 3.5) if is_pl else clampf(raw_dmg * 0.48 / float(pellets), 9.0, 26.0)

	var hit_logged: bool = false
	for _p in range(pellets):
		var r_right: Vector3 = aim_dir.cross(up_n)
		if r_right.length_squared() < 0.01:
			r_right = aim_dir.cross(Vector3.RIGHT)
		r_right = r_right.normalized()
		var r_up: Vector3 = r_right.cross(aim_dir).normalized()
		var s_dir: Vector3 = (aim_dir + r_right * randf_range(-spread_rad, spread_rad) + r_up * randf_range(-spread_rad * 0.65, spread_rad * 0.65)).normalized()

		var end_pt: Vector3 = muzzle_pos + s_dir * range_m
		if space != null:
			var q := PhysicsRayQueryParameters3D.create(muzzle_pos, end_pt, 3)
			q.exclude = [get_rid()]
			var res := space.intersect_ray(q)
			if not res.is_empty():
				end_pt = res["position"]
				var col_obj = res.get("collider")
				var col_n: Vector3 = res.get("normal", -s_dir)
				if col_obj == player_ref or (col_obj is PlayerCharacter):
					if col_obj.has_method("take_damage"):
						col_obj.take_damage(dmg, s_dir)
					hit_logged = true
				elif col_obj != null and ("ai_state" in col_obj) and ("variant" in col_obj):
					# ZombieCharacter
					if col_obj.has_method("apply_hit"):
						col_obj.apply_hit(dmg, s_dir * 1.4, false, false)
					if weapon_fx_ref and weapon_fx_ref.has_method("spawn_impact_burst"):
						weapon_fx_ref.spawn_impact_burst(end_pt, Color(0.62, 0.08, 0.08), 0.24)
					hit_logged = true
				elif col_obj != null and ("npc_type" in col_obj) and is_hostile_to_npc(col_obj as Node3D):
					if col_obj.has_method("apply_hit"):
						(col_obj as Node3D).apply_hit(dmg, s_dir * 4.0, false, false, self)
					if weapon_fx_ref and weapon_fx_ref.has_method("spawn_impact_burst"):
						weapon_fx_ref.spawn_impact_burst(end_pt, Color(0.68, 0.10, 0.10), 0.22)
					hit_logged = true
				elif col_obj == vehicle_ref and vehicle_ref is RigidBody3D:
					(vehicle_ref as RigidBody3D).apply_central_impulse(s_dir * 45.0)
					if weapon_fx_ref and weapon_fx_ref.has_method("spawn_impact_burst"):
						weapon_fx_ref.spawn_impact_burst(end_pt, Color(1.0, 0.72, 0.25), 0.22)
					hit_logged = true
				elif weapon_fx_ref and weapon_fx_ref.has_method("spawn_impact_burst"):
					weapon_fx_ref.spawn_impact_burst(end_pt + col_n * 0.03, Color(0.85, 0.78, 0.62), 0.18)

		if weapon_fx_ref and is_instance_valid(weapon_fx_ref) and weapon_fx_ref.has_method("spawn_tracer"):
			weapon_fx_ref.spawn_tracer(muzzle_pos, end_pt, tracer_col, 0.018, 0.075)

	if hit_logged:
		npc_attacked.emit(target, dmg)

func _check_line_of_sight(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target) or not is_inside_tree():
		return false
	if _los_check_timer > 0.0:
		return _cached_los_clear
	_los_check_timer = 0.22
	var space := get_world_3d().direct_space_state
	if space == null:
		_cached_los_clear = true
		return true
	var up_n: Vector3 = global_position.normalized() if global_position.length_squared() > 1.0 else Vector3.UP
	var eye_p: Vector3 = global_position + up_n * 1.48
	var t_p: Vector3 = target.global_position + up_n * 1.05
	var q := PhysicsRayQueryParameters3D.create(eye_p, t_p, 1)
	var ex: Array[RID] = [get_rid()]
	if target is CollisionObject3D:
		ex.append((target as CollisionObject3D).get_rid())
	q.exclude = ex
	var res := space.intersect_ray(q)
	_cached_los_clear = res.is_empty()
	return _cached_los_clear

func _pick_patrol_direction(planet_up: Vector3) -> void:
	if eco_target_dir.length_squared() > 0.5:
		var to_eco: Vector3 = (eco_target_dir - planet_up).slide(planet_up)
		if to_eco.length() > 0.01:
			_patrol_dir = to_eco.normalized()
			return
	if not patrol_points.is_empty():
		var pt: Vector3 = patrol_points[_patrol_index % patrol_points.size()]
		_patrol_index += 1
		var to_pt: Vector3 = (pt - global_position).slide(planet_up)
		if to_pt.length() > 1.5:
			_patrol_dir = to_pt.normalized()
			return
	var to_anchor: Vector3 = (spawn_anchor_dir - planet_up).slide(planet_up)
	if to_anchor.length() > 0.008:
		_patrol_dir = to_anchor.normalized()
		return
	var base_d: Vector3 = facing_dir.slide(planet_up).normalized()
	if base_d.is_zero_approx():
		var arb: Vector3 = Vector3.FORWARD if absf(planet_up.z) < 0.9 else Vector3.RIGHT
		base_d = arb.slide(planet_up).normalized()
	_patrol_dir = base_d.rotated(planet_up, randf_range(-1.8, 1.8)).normalized()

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
	var probe_r: float = planet_r + biome_mgr_ref.get_height_3d((pos + desired_dir * 3.0).normalized())
	if probe_r >= water_r + 0.45:
		_avoid_water_out_dir = desired_dir
		return desired_dir
	var left_c: Vector3 = desired_dir.rotated(planet_up, 1.35).normalized()
	if planet_r + biome_mgr_ref.get_height_3d((pos + left_c * 3.0).normalized()) >= water_r + 0.45:
		_avoid_water_out_dir = left_c
		return left_c
	var right_c: Vector3 = desired_dir.rotated(planet_up, -1.35).normalized()
	if planet_r + biome_mgr_ref.get_height_3d((pos + right_c * 3.0).normalized()) >= water_r + 0.45:
		_avoid_water_out_dir = right_c
		return right_c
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
	return c.rotated(planet_up, clampf(ang, -rate * delta, rate * delta)).normalized()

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

func _update_locomotion_animation(horiz_speed: float) -> void:
	if not anim_player:
		return
	if ai_state in [AIState.ATTACK, AIState.HIT_STUN, AIState.DEAD]:
		return
	if horiz_speed > 2.9:
		_play_animation("Run", 0.14, clampf(horiz_speed / 4.2, 0.80, 1.35), false)
	elif horiz_speed > 0.25:
		_play_animation("Walk", 0.16, clampf(horiz_speed / 1.55, 0.78, 1.35), false)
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
