class_name PlayerCharacter
extends CharacterBody3D

## PlayerCharacter
## Playable third-person character for Expedition Horizon on the 3000m spherical planet.
## Features phase-synchronized Mixamo locomotion (Idle, Walk, Run, JumpStart, FallLoop,
## JumpLand, HardLandRoll, RunningJump, Dash, SlideIn/Hold/Out, CrouchIdle/Walk),
## asymmetric variable-height jumping, ground/air dashing, slope-boosted sliding,
## spherical planet gravity/alignment, water wading, and seamless vehicle enter/exit.

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const WeaponCatalogClass = preload("res://scripts/weapons/weapon_catalog.gd")
const WeaponPoseModifierClass = preload("res://scripts/weapons/weapon_pose_modifier.gd")
const ZombieCharacterClass = preload("res://scripts/enemies/zombie_character.gd")
const NPCCharacterClass = preload("res://scripts/npcs/npc_character.gd")
const CHARACTER_MODEL_PATH: String = "res://assets/models/player/mechanic_character.glb"

## Duck-type identifier used by VehicleCamera and GameHUD.
const is_player_character: bool = true

enum MoveState {
	GROUNDED,
	JUMP_TAKEOFF,
	RUNNING_JUMP,
	FALLING,
	LANDING,
	HARD_LAND_ROLL,
	DASH,
	SLIDE_IN,
	SLIDE_HOLD,
	SLIDE_OUT,
	CROUCH
}

const LOOPING_ANIMS: Array[String] = [
	"Idle",
	"Walk",
	"Run",
	"FallLoop",
	"Dash",
	"SlideHold",
	"CrouchIdle",
	"CrouchWalk",
	"MeleeIdle",
	"PistolIdle",
	"RifleIdle",
	"ShotgunIdle",
	"SniperIdle",
	"ExplosiveIdle"
]

const ONESHOT_ANIMS: Array[String] = [
	"Jump",
	"JumpStart",
	"JumpLand",
	"HardLandRoll",
	"RunningJump",
	"SlideIn",
	"SlideOut",
	"MeleeAttackH",
	"MeleeAttackD",
	"PistolShoot",
	"RifleShootRapid",
	"ShotgunShoot",
	"SniperShoot",
	"ExplosiveShoot",
	"RifleReload"
]

@export_group("Character Identity")
@export var character_name: String = "Expedition Mechanic"
@export var vehicle_name: String = "Expedition Mechanic (On Foot)"

@export_group("Locomotion")
@export var walk_speed: float = 1.85
@export var run_speed: float = 6.95
@export var crouch_speed: float = 1.85
@export var water_wade_speed: float = 1.65
@export var turn_smoothness: float = 13.5
@export var ground_accel: float = 30.0
@export var ground_decel: float = 36.0
@export var air_accel: float = 13.0
@export var top_speed_kmh: float = 28.0

@export_group("Jump & Gravity")
@export var jump_speed: float = 8.4
@export var running_jump_speed: float = 8.9
@export var running_jump_boost: float = 1.6
@export var gravity_accel: float = 21.0
@export var fall_gravity_mult: float = 1.45
@export var low_jump_gravity_mult: float = 1.85
@export var apex_gravity_mult: float = 0.65
@export var hard_land_impact_speed: float = 13.5

@export_group("Dash")
@export var dash_speed: float = 19.0
@export var dash_duration: float = 0.25
@export var dash_cooldown: float = 0.85
@export var max_air_dashes: int = 1
@export var dash_end_preserve_speed: float = 10.5

@export_group("Slide & Crouch")
@export var slide_min_trigger_speed: float = 4.2
@export var slide_initial_speed: float = 12.2
@export var slide_max_speed: float = 18.0
@export var slide_min_duration: float = 0.20
@export var slide_max_flat_duration: float = 0.48
@export var slide_flat_friction: float = 10.5
@export var slide_slope_accel: float = 20.0
@export var slide_end_speed_threshold: float = 3.4
@export var slide_jump_boost: float = 1.4
@export var standing_capsule_height: float = 1.76
@export var crouch_capsule_height: float = 0.98

@export_group("Survival & Combat")
@export var max_health: float = 100.0
@export var hurt_invuln_duration: float = 0.65
@export var health_regen_delay: float = 5.5
@export var health_regen_rate: float = 8.0

# Runtime state (kept compatible with VehicleCamera, HUD, WorldStreamer, ExpeditionMap)
var move_state: MoveState = MoveState.GROUNDED
var current_health: float = 100.0
var speed_kmh: float = 0.0
var current_forward_vel: float = 0.0
var current_steer: float = 0.0
var current_rpm: float = 0.0
var engine_load: float = 0.0
var current_gear: int = 1
var current_track_surface: int = 1
var is_sprinting: bool = false
var is_boosting: bool = false
var is_drifting: bool = false
var is_in_air: bool = false
var is_in_water: bool = false
var is_dashing: bool = false
var is_sliding: bool = false
var is_crouching: bool = false
var is_running_jump: bool = false
var dash_cooldown_remaining: float = 0.0
var air_dashes_remaining: int = 1
var current_anim_name: String = "Idle"

var controls_enabled: bool = true
var combat_input_enabled: bool = true
var is_active_on_foot: bool = true
var biome_mgr_ref: RefCounted = null
var zombie_mgr_ref: Node = null
var npc_mgr_ref: Node = null
var audio_mgr_ref: Node = null
var hud_ref: Node = null
var weapon_fx_ref: Node3D = null
var camera_ref: Node = null
var world_streamer_ref: Node = null
var _prev_slide_pos: Vector3 = Vector3.ZERO
var _last_grass_stamp_pos: Vector3 = Vector3.ZERO

# Weapon & combat runtime state
var current_weapon_id: int = WeaponCatalogClass.WeaponId.PISTOL_M1911
var is_sniper_equipped: bool = false
var is_aiming: bool = false
var is_reloading: bool = false
var weapon_ammo: Dictionary = {}
var base_build_mgr_ref: Node = null
var day_night_ref: Node = null
var is_inside_building: bool = false
var is_inside_safehouse: bool = false
var _sniper_fp_hidden: bool = false
var _interior_fp_hidden: bool = false
var _cached_terrain_pos: Vector3 = Vector3(999999, 999999, 999999)
var _cached_terrain_h: float = 0.0
var _terrain_q_timer: float = 0.0
var _last_biome_q_pos: Vector3 = Vector3(999999, 999999, 999999)
var _cached_aim_point: Vector3 = Vector3.ZERO
var _last_aim_origin: Vector3 = Vector3(999999, 999999, 999999)
var _aim_cache_timer: float = 0.0
var _stand_cap: CapsuleShape3D = null
var _stand_query: PhysicsShapeQueryParameters3D = null
var _step_k_col: KinematicCollision3D = null

func set_base_build_refs(p_bbm: Node, p_dn: Node = null, _p_zm: Node = null, _p_hud: Node = null) -> void:
	base_build_mgr_ref = p_bbm
	day_night_ref = p_dn

func resupply_all_ammo(_mags: int = 2) -> void:
	for wid in WeaponCatalogClass.SLOT_ORDER:
		var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(wid)
		var ms: int = int(cfg.get("mag_size", 0))
		if ms > 0:
			weapon_ammo[wid] = ms
	var cur_cfg: Dictionary = WeaponCatalogClass.get_weapon_config(current_weapon_id)
	weapon_changed.emit(current_weapon_id, int(weapon_ammo.get(current_weapon_id, 0)), int(cur_cfg.get("mag_size", 0)))

func set_first_person_interior_hidden(hidden: bool) -> void:
	_interior_fp_hidden = hidden
	_apply_combined_fp_visibility()

func _apply_combined_fp_visibility() -> void:
	var hide_body: bool = _sniper_hidden or _interior_fp_hidden
	if visual_root and is_instance_valid(visual_root):
		visual_root.visible = not hide_body

func _get_camera_aim_ray() -> Dictionary:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		var up: Vector3 = global_position.normalized()
		return {"origin": global_position + up * 1.45, "dir": (-global_transform.basis.z).normalized()}
	var vp_sz: Vector2 = get_viewport().get_visible_rect().size * 0.5
	var origin: Vector3 = cam.project_ray_origin(vp_sz)
	var dir: Vector3 = cam.project_ray_normal(vp_sz).normalized()
	return {"origin": origin, "dir": dir}

func _try_build_mode_input(event: InputEvent) -> bool:
	if not is_active_on_foot or base_build_mgr_ref == null:
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_B:
			var now_bm: bool = base_build_mgr_ref.toggle_build_mode()
			if now_bm:
				set_sniper_first_person_hidden(false)
			get_viewport().set_input_as_handled()
			return true
		if event.keycode == KEY_Q:
			var ray_q: Dictionary = _get_camera_aim_ray()
			var res_q: Dictionary = base_build_mgr_ref.toggle_lock_aimed(ray_q["origin"], ray_q["dir"], global_position)
			if bool(res_q.get("handled", false)):
				get_viewport().set_input_as_handled()
				return true

	var bm_on: bool = bool(base_build_mgr_ref.get("build_mode_active"))
	if not bm_on:
		return false

	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1: base_build_mgr_ref.select_blueprint_slot(0); get_viewport().set_input_as_handled(); return true
			KEY_2: base_build_mgr_ref.select_blueprint_slot(1); get_viewport().set_input_as_handled(); return true
			KEY_3: base_build_mgr_ref.select_blueprint_slot(2); get_viewport().set_input_as_handled(); return true
			KEY_4: base_build_mgr_ref.select_blueprint_slot(3); get_viewport().set_input_as_handled(); return true
			KEY_5: base_build_mgr_ref.select_blueprint_slot(4); get_viewport().set_input_as_handled(); return true
			KEY_6: base_build_mgr_ref.select_blueprint_slot(5); get_viewport().set_input_as_handled(); return true
			KEY_7: base_build_mgr_ref.select_blueprint_slot(6); get_viewport().set_input_as_handled(); return true
			KEY_8: base_build_mgr_ref.select_blueprint_slot(7); get_viewport().set_input_as_handled(); return true
			KEY_9: base_build_mgr_ref.select_blueprint_slot(8); get_viewport().set_input_as_handled(); return true
			KEY_0: base_build_mgr_ref.select_blueprint_slot(9); get_viewport().set_input_as_handled(); return true
			KEY_R:
				base_build_mgr_ref.rotate_blueprint()
				get_viewport().set_input_as_handled()
				return true
			KEY_BRACKETLEFT:
				base_build_mgr_ref.cycle_blueprint(-1)
				get_viewport().set_input_as_handled()
				return true
			KEY_BRACKETRIGHT:
				base_build_mgr_ref.cycle_blueprint(1)
				get_viewport().set_input_as_handled()
				return true
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			base_build_mgr_ref.cycle_blueprint(-1)
			get_viewport().set_input_as_handled()
			return true
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			base_build_mgr_ref.cycle_blueprint(1)
			get_viewport().set_input_as_handled()
			return true
		elif event.button_index == MOUSE_BUTTON_LEFT:
			var ray_l: Dictionary = _get_camera_aim_ray()
			base_build_mgr_ref.try_place_or_repair(ray_l["origin"], ray_l["dir"], global_position)
			get_viewport().set_input_as_handled()
			return true
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			var ray_r: Dictionary = _get_camera_aim_ray()
			base_build_mgr_ref.try_dismantle_aimed(ray_r["origin"], ray_r["dir"])
			get_viewport().set_input_as_handled()
			return true
	return false
var _reload_timer: float = 0.0
var _reload_duration: float = 1.1
var _auto_reload_delay: float = 0.0
var _fire_buffer_timer: float = 0.0
var _aim_hold_timer: float = 0.0
var _melee_pending_hit: bool = false
var _melee_hit_timer: float = 0.0
var _melee_attack_index: int = 0
var _melee_hit_dir: Vector3 = Vector3.FORWARD
var _melee_aim_dir: Vector3 = Vector3.ZERO
var _prev_lmb_down: bool = false
var _prev_rmb_down: bool = false
var _z_aim_toggled: bool = false
var _synthetic_aim_dir: Vector3 = Vector3.ZERO
var _sniper_hidden: bool = false

var weapon_attachment: BoneAttachment3D = null
var palm_anchor: Node3D = null
var weapon_mount: Node3D = null
var muzzle_marker: Marker3D = null
var foregrip_marker: Marker3D = null
var weapon_models: Dictionary = {}
var weapon_pose_modifier: WeaponPoseModifierClass = null

var facing_dir: Vector3 = Vector3.FORWARD
var _air_time: float = 0.0
var _was_grounded: bool = true
var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _force_airborne_timer: float = 0.0
var _state_timer: float = 0.0
var _max_fall_speed: float = 0.0
var _dash_dir: Vector3 = Vector3.FORWARD
var _is_air_dash: bool = false
var _slide_dir: Vector3 = Vector3.FORWARD
var _prev_loco_anim_name: String = ""
var _prev_loco_anim_pos: float = 0.0
var _visual_pitch: float = 0.0
var _visual_roll: float = 0.0
var _is_capsule_crouched: bool = false
var _hurt_invuln_timer: float = 0.0
var _regen_delay_timer: float = 0.0
var _attack_cooldown: float = 0.0

# Synthetic input state for automated testing
var _synthetic_mode: bool = false
var _syn_forward: float = 0.0
var _syn_strafe: float = 0.0
var _syn_sprint: bool = false
var _syn_jump: bool = false
var _syn_jump_held: bool = false
var _syn_dash: bool = false
var _syn_slide: bool = false
var _syn_slide_held: bool = false

# Scene nodes
var visual_root: Node3D = null
var model_instance: Node3D = null
var anim_player: AnimationPlayer = null
var skeleton: Skeleton3D = null
var collision_shape: CollisionShape3D = null

signal stats_updated(speed: float, rpm: float, gear: int, is_drift: bool)
signal vehicle_landed(impact_speed: float, air_time: float)
signal animation_changed(anim_name: String)
signal dash_started(is_air_dash: bool)
signal slide_started()
signal jump_started(is_running_jump: bool)
signal footstep_triggered(is_running: bool)
signal health_changed(current_hp: float, max_hp: float)
signal damaged(amount: float, current_hp: float, max_hp: float)
signal player_downed()
signal attack_triggered()
signal weapon_changed(weapon_id: int, ammo: int, mag_size: int)
signal weapon_fired(weapon_id: int, anim_name: String)

func _ready() -> void:
	floor_max_angle = deg_to_rad(52.0)
	floor_snap_length = 0.35
	floor_stop_on_slope = true
	floor_constant_speed = true
	safe_margin = 0.02
	current_health = max_health

	_ensure_collision_shape()
	_ensure_character_visuals()
	_configure_animations()
	_setup_weapon_system()
	_play_animation("Idle", 0.0, 1.0, true)
	equip_weapon(WeaponCatalogClass.WeaponId.PISTOL_M1911, true)

func _ensure_collision_shape() -> void:
	collision_shape = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if not collision_shape:
		collision_shape = CollisionShape3D.new()
		collision_shape.name = "CollisionShape3D"
		var cap := CapsuleShape3D.new()
		cap.radius = 0.34
		cap.height = standing_capsule_height
		collision_shape.shape = cap
		collision_shape.position = Vector3(0.0, standing_capsule_height * 0.5, 0.0)
		add_child(collision_shape)

func _ensure_character_visuals() -> void:
	visual_root = get_node_or_null("VisualRoot") as Node3D
	if not visual_root:
		visual_root = Node3D.new()
		visual_root.name = "VisualRoot"
		add_child(visual_root)

	model_instance = visual_root.get_node_or_null("CharacterModel") as Node3D
	if not model_instance and ResourceLoader.exists(CHARACTER_MODEL_PATH):
		var scn: PackedScene = load(CHARACTER_MODEL_PATH)
		if scn:
			model_instance = scn.instantiate() as Node3D
			model_instance.name = "CharacterModel"
			visual_root.add_child(model_instance)

	if model_instance:
		anim_player = model_instance.find_child("AnimationPlayer", true, false) as AnimationPlayer
		skeleton = model_instance.find_child("Skeleton3D", true, false) as Skeleton3D
		for c in model_instance.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

func _configure_animations() -> void:
	if not anim_player:
		return
	# Lock skeleton updates to the exact 60Hz physics timeline so jump/dash/slide
	# poses apply in lockstep with CharacterBody3D displacement.
	anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS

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

func set_biome_manager(bm: RefCounted) -> void:
	biome_mgr_ref = bm

func set_zombie_manager(zm: Node) -> void:
	zombie_mgr_ref = zm

func set_npc_manager(nm: Node) -> void:
	npc_mgr_ref = nm

func set_audio_manager(am: Node) -> void:
	audio_mgr_ref = am

func set_hud(hud_node: Node) -> void:
	hud_ref = hud_node
	_sync_weapon_hud()

func set_weapon_fx(fx_node: Node3D) -> void:
	weapon_fx_ref = fx_node

func set_camera_ref(cam_node: Node) -> void:
	camera_ref = cam_node

func set_world_streamer(ws: Node) -> void:
	world_streamer_ref = ws

func _get_destruction_manager() -> RefCounted:
	if biome_mgr_ref and "destruction_manager" in biome_mgr_ref:
		return biome_mgr_ref.destruction_manager
	return null

func set_sniper_first_person_hidden(hidden: bool) -> void:
	if _sniper_hidden == hidden:
		return
	_sniper_hidden = hidden
	_apply_combined_fp_visibility()

func _setup_weapon_system() -> void:
	for cfg in WeaponCatalogClass.get_all_slot_configs():
		var wid: int = int(cfg["id"])
		weapon_ammo[wid] = int(cfg.get("mag_size", 0))

	if not skeleton:
		return

	weapon_pose_modifier = WeaponPoseModifierClass.new()
	weapon_pose_modifier.name = "WeaponPoseModifier"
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

	foregrip_marker = Marker3D.new()
	foregrip_marker.name = "ForegripMarker"
	weapon_mount.add_child(foregrip_marker)

	for cfg in WeaponCatalogClass.get_all_slot_configs():
		var wid: int = int(cfg["id"])
		var m_path: String = str(cfg.get("model_path", ""))
		if m_path != "" and ResourceLoader.exists(m_path):
			var scn: PackedScene = load(m_path)
			if scn:
				var inst := scn.instantiate() as Node3D
				inst.name = "WeaponModel_" + str(cfg["key"])
				inst.visible = false
				for c in inst.find_children("*", "MeshInstance3D", true, false):
					var mi := c as MeshInstance3D
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				weapon_mount.add_child(inst)
				weapon_models[wid] = inst

func equip_weapon(weapon_id: int, silent: bool = false) -> void:
	if not WeaponCatalogClass.get_weapon_config(weapon_id).has("id"):
		return
	current_weapon_id = weapon_id
	is_sniper_equipped = (weapon_id == WeaponCatalogClass.WeaponId.SNIPER_L118A1)
	if weapon_id == WeaponCatalogClass.WeaponId.UNARMED:
		_z_aim_toggled = false
		is_aiming = false
	if not is_sniper_equipped or not is_aiming:
		set_sniper_first_person_hidden(false)
	is_reloading = false
	_reload_timer = 0.0
	_auto_reload_delay = 0.0
	_melee_pending_hit = false

	var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(weapon_id)
	for wid_var in weapon_models.keys():
		var wid: int = int(wid_var)
		var node: Node3D = weapon_models[wid]
		if is_instance_valid(node):
			node.visible = (wid == weapon_id)

	if weapon_mount:
		var g_off: Vector3 = cfg.get("grip_offset", Vector3.ZERO)
		var g_rot: Vector3 = cfg.get("grip_rot_deg", Vector3.ZERO)
		weapon_mount.position = g_off
		weapon_mount.rotation_degrees = g_rot
	if muzzle_marker:
		muzzle_marker.position = cfg.get("muzzle_offset", Vector3(0.0, 0.08, -0.3))
	if foregrip_marker:
		foregrip_marker.position = cfg.get("foregrip_offset", Vector3.ZERO)

	if weapon_pose_modifier:
		if weapon_id == WeaponCatalogClass.WeaponId.UNARMED:
			weapon_pose_modifier.clear_weapon(0.14)
		else:
			weapon_pose_modifier.set_weapon_alignment_config(
				weapon_mount.transform if weapon_mount else Transform3D.IDENTITY,
				cfg.get("foregrip_offset", Vector3.ZERO),
				bool(cfg.get("use_left_hand_ik", false)),
				str(cfg.get("kind", "")) == "melee",
				str(cfg.get("finger_curl_preset", "")),
				str(cfg.get("reload_style", "")),
				cfg.get("reload_port_offset", Vector3(0.0, -0.07, -0.16))
			)
			weapon_pose_modifier.set_weapon_idle(str(cfg.get("idle_anim", "")), 0.12, true)

	if not silent and audio_mgr_ref and audio_mgr_ref.has_method("play_weapon_equip_sfx"):
		audio_mgr_ref.play_weapon_equip_sfx()

	weapon_changed.emit(weapon_id, int(weapon_ammo.get(weapon_id, 0)), int(cfg.get("mag_size", 0)))
	_sync_weapon_hud()

func cycle_weapon(step: int) -> void:
	var order: Array[int] = WeaponCatalogClass.SLOT_ORDER
	if order.is_empty():
		return
	var cur_idx: int = order.find(current_weapon_id)
	var next_idx: int = 0 if cur_idx < 0 else posmod(cur_idx + step, order.size())
	equip_weapon(order[next_idx])

func get_equipped_weapon_id() -> int:
	return current_weapon_id

func get_equipped_weapon_config() -> Dictionary:
	return WeaponCatalogClass.get_weapon_config(current_weapon_id)

func get_weapon_model_node(weapon_id: int) -> Node3D:
	return weapon_models.get(weapon_id, null) as Node3D

func get_weapon_pose_modifier() -> WeaponPoseModifierClass:
	return weapon_pose_modifier

func get_weapon_muzzle_world_pos() -> Vector3:
	if muzzle_marker and is_instance_valid(muzzle_marker) and muzzle_marker.is_inside_tree():
		return muzzle_marker.global_position
	var p_up: Vector3 = global_position.normalized() if global_position.length_squared() > 1.0 else Vector3.UP
	return global_position + p_up * 1.35 + facing_dir * 0.6

func get_foregrip_world_pos() -> Vector3:
	if foregrip_marker and is_instance_valid(foregrip_marker) and foregrip_marker.is_inside_tree():
		return foregrip_marker.global_position
	return global_position

func _sync_weapon_hud() -> void:
	if hud_ref and hud_ref.has_method("update_weapon_status"):
		var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(current_weapon_id)
		var mag_sz: int = int(cfg.get("mag_size", 0))
		var cur_ammo: int = int(weapon_ammo.get(current_weapon_id, 0))
		hud_ref.update_weapon_status(current_weapon_id, cur_ammo, mag_sz, is_reloading, is_aiming)

func take_damage(amount: float, _knockback_dir: Vector3 = Vector3.ZERO) -> void:
	if not is_active_on_foot or _hurt_invuln_timer > 0.0 or is_dashing:
		return
	current_health = maxf(0.0, current_health - amount)
	_hurt_invuln_timer = hurt_invuln_duration
	_regen_delay_timer = health_regen_delay
	damaged.emit(amount, current_health, max_health)
	health_changed.emit(current_health, max_health)
	if current_health <= 0.0:
		player_downed.emit()

func restore_full_health() -> void:
	current_health = max_health
	_hurt_invuln_timer = 1.0
	_regen_delay_timer = 0.0
	health_changed.emit(current_health, max_health)

func set_on_foot_active(active: bool) -> void:
	is_active_on_foot = active
	controls_enabled = active
	visible = active
	set_physics_process(active)
	if collision_shape:
		collision_shape.disabled = not active
	if active:
		collision_layer = 1
		collision_mask = 3
		_reset_movement_state()
		_play_animation("Idle", 0.05, 1.0, true)
		equip_weapon(current_weapon_id, true)
	else:
		is_aiming = false
		set_sniper_first_person_hidden(false)
		collision_layer = 0
		collision_mask = 0
		velocity = Vector3.ZERO
		_reset_movement_state()
		if weapon_pose_modifier:
			weapon_pose_modifier.clear_weapon(0.0)

func _reset_movement_state() -> void:
	move_state = MoveState.GROUNDED
	speed_kmh = 0.0
	current_forward_vel = 0.0
	is_sprinting = false
	is_boosting = false
	is_drifting = false
	is_dashing = false
	is_sliding = false
	is_crouching = false
	is_running_jump = false
	_air_time = 0.0
	_was_grounded = true
	_coyote_timer = 0.0
	_jump_buffer_timer = 0.0
	_force_airborne_timer = 0.0
	_state_timer = 0.0
	_max_fall_speed = 0.0
	_aim_hold_timer = 0.0
	_z_aim_toggled = false
	_prev_rmb_down = false
	_prev_lmb_down = false
	_melee_pending_hit = false
	is_reloading = false
	_reload_timer = 0.0
	_auto_reload_delay = 0.0
	dash_cooldown_remaining = 0.0
	air_dashes_remaining = max_air_dashes
	floor_snap_length = 0.35
	_set_crouch_capsule(false)
	if visual_root:
		visual_root.rotation = Vector3.ZERO
		_visual_pitch = 0.0
		_visual_roll = 0.0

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

func set_synthetic_input(
	forward: float,
	strafe: float,
	sprint: bool = false,
	jump: bool = false,
	dash: bool = false,
	slide: bool = false,
	jump_held: bool = true,
	slide_held: bool = false
) -> void:
	_synthetic_mode = true
	_syn_forward = clampf(forward, -1.0, 1.0)
	_syn_strafe = clampf(strafe, -1.0, 1.0)
	_syn_sprint = sprint
	_syn_jump = jump
	_syn_jump_held = jump_held or jump
	_syn_dash = dash
	_syn_slide = slide
	_syn_slide_held = slide_held or slide

func clear_synthetic_input() -> void:
	_synthetic_mode = false
	_syn_forward = 0.0
	_syn_strafe = 0.0
	_syn_sprint = false
	_syn_jump = false
	_syn_jump_held = false
	_syn_dash = false
	_syn_slide = false
	_syn_slide_held = false

func get_animation_player() -> AnimationPlayer:
	return anim_player

func get_skeleton() -> Skeleton3D:
	return skeleton

func _set_crouch_capsule(crouched: bool) -> void:
	if _is_capsule_crouched == crouched or not collision_shape:
		return
	var cap := collision_shape.shape as CapsuleShape3D
	if not cap:
		return
	_is_capsule_crouched = crouched
	var target_h: float = crouch_capsule_height if crouched else standing_capsule_height
	cap.height = target_h
	collision_shape.position.y = target_h * 0.5

func _can_stand_up() -> bool:
	if not is_inside_tree() or not _is_capsule_crouched:
		return true
	var world := get_world_3d()
	if not world:
		return true
	var space_state: PhysicsDirectSpaceState3D = world.direct_space_state
	if not space_state:
		return true
	var planet_up: Vector3 = global_position.normalized() if global_position.length_squared() > 1.0 else Vector3.UP
	if _stand_cap == null:
		_stand_cap = CapsuleShape3D.new()
		_stand_cap.radius = 0.28
	_stand_cap.height = standing_capsule_height - 0.16
	if _stand_query == null:
		_stand_query = PhysicsShapeQueryParameters3D.new()
		_stand_query.shape = _stand_cap
		_stand_query.collision_mask = 1
		_stand_query.exclude = [get_rid()]
	_stand_query.transform = Transform3D(global_transform.basis, global_position + planet_up * (standing_capsule_height * 0.5 + 0.08))
	var hits: Array[Dictionary] = space_state.intersect_shape(_stand_query, 1)
	return hits.is_empty()

func _query_terrain_normal(planet_up: Vector3) -> Vector3:
	if is_on_floor():
		return get_floor_normal()
	if biome_mgr_ref and biome_mgr_ref.has_method("get_normal_3d"):
		return biome_mgr_ref.get_normal_3d(planet_up)
	return planet_up

func _unhandled_input(event: InputEvent) -> void:
	if _try_build_mode_input(event):
		return
	if not is_active_on_foot or not controls_enabled or not combat_input_enabled or _synthetic_mode:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		var kc: int = event.keycode
		match kc:
			KEY_1:
				equip_weapon(WeaponCatalogClass.WeaponId.FIRE_AXE)
			KEY_2:
				equip_weapon(WeaponCatalogClass.WeaponId.PISTOL_M1911)
			KEY_3:
				equip_weapon(WeaponCatalogClass.WeaponId.RIFLE_AK74)
			KEY_4:
				equip_weapon(WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12)
			KEY_5:
				equip_weapon(WeaponCatalogClass.WeaponId.SNIPER_L118A1)
			KEY_6:
				equip_weapon(WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7)
			KEY_0, KEY_X:
				equip_weapon(WeaponCatalogClass.WeaponId.UNARMED)
			KEY_Z:
				_z_aim_toggled = not is_aiming
				set_aiming(_z_aim_toggled)
			KEY_R:
				start_reload()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			cycle_weapon(-1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			cycle_weapon(1)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			var block_click: bool = camera_ref != null and camera_ref.has_method("should_block_combat_mouse") and bool(camera_ref.should_block_combat_mouse())
			if not block_click:
				_fire_buffer_timer = 0.12
	if event.is_action_pressed("player_attack"):
		_fire_buffer_timer = 0.12

func set_aiming(aim_on: bool) -> void:
	if current_weapon_id == WeaponCatalogClass.WeaponId.UNARMED:
		aim_on = false
		_z_aim_toggled = false
	is_aiming = aim_on
	if not is_aiming or not is_sniper_equipped:
		set_sniper_first_person_hidden(false)
	_sync_weapon_hud()

func start_reload() -> bool:
	var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(current_weapon_id)
	var mag_sz: int = int(cfg.get("mag_size", 0))
	if mag_sz <= 0 or is_reloading:
		return false
	if int(weapon_ammo.get(current_weapon_id, 0)) >= mag_sz:
		return false
	if is_aiming:
		_z_aim_toggled = false
		set_aiming(false)
	is_reloading = true
	_auto_reload_delay = 0.0
	_fire_buffer_timer = 0.0
	_reload_duration = maxf(0.25, float(cfg.get("reload_time", 1.1)))
	_reload_timer = _reload_duration
	var r_anim: String = str(cfg.get("reload_anim", ""))
	var idle_a: String = str(cfg.get("idle_anim", ""))
	if weapon_pose_modifier and r_anim != "" and r_anim != idle_a:
		var anim_len: float = anim_player.get_animation(r_anim).length if (anim_player and anim_player.has_animation(r_anim)) else 1.333
		weapon_pose_modifier.play_oneshot(r_anim, anim_len / _reload_duration, 0.08, _reload_duration)
	if audio_mgr_ref and audio_mgr_ref.has_method("play_reload_sfx"):
		audio_mgr_ref.play_reload_sfx(str(cfg.get("key", "")))
	_sync_weapon_hud()
	return true

func fire_weapon_synthetic(aim_dir: Vector3 = Vector3.ZERO) -> bool:
	_synthetic_aim_dir = aim_dir.normalized() if aim_dir.length_squared() > 0.001 else Vector3.ZERO
	var fired: bool = _try_fire_weapon()
	_synthetic_aim_dir = Vector3.ZERO
	return fired

func _physics_process(delta: float) -> void:
	if not is_active_on_foot:
		return

	var pos: Vector3 = global_position
	var planet_up: Vector3 = pos.normalized() if pos.length_squared() > 1.0 else Vector3.UP
	up_direction = planet_up

	_state_timer += delta
	dash_cooldown_remaining = maxf(0.0, dash_cooldown_remaining - delta)
	_force_airborne_timer = maxf(0.0, _force_airborne_timer - delta)
	_hurt_invuln_timer = maxf(0.0, _hurt_invuln_timer - delta)
	_attack_cooldown = maxf(0.0, _attack_cooldown - delta)
	_aim_hold_timer = maxf(0.0, _aim_hold_timer - delta)
	_fire_buffer_timer = maxf(0.0, _fire_buffer_timer - delta)

	if _auto_reload_delay > 0.0 and not is_reloading:
		_auto_reload_delay -= delta
		if _auto_reload_delay <= 0.0:
			_auto_reload_delay = 0.0
			var cfg_auto: Dictionary = WeaponCatalogClass.get_weapon_config(current_weapon_id)
			var mag_auto: int = int(cfg_auto.get("mag_size", 0))
			if mag_auto > 0 and int(weapon_ammo.get(current_weapon_id, 0)) <= 0:
				start_reload()

	if is_reloading:
		_reload_timer -= delta
		if _reload_timer <= 0.0:
			is_reloading = false
			var cfg_r: Dictionary = WeaponCatalogClass.get_weapon_config(current_weapon_id)
			weapon_ammo[current_weapon_id] = int(cfg_r.get("mag_size", 0))
			_sync_weapon_hud()

	if _melee_pending_hit:
		_melee_hit_timer -= delta
		if _melee_hit_timer <= 0.0:
			_melee_pending_hit = false
			_apply_melee_cleave(pos, _melee_hit_dir, planet_up)
			_melee_aim_dir = Vector3.ZERO

	if _regen_delay_timer > 0.0:
		_regen_delay_timer = maxf(0.0, _regen_delay_timer - delta)
	elif current_health < max_health:
		var regen_mult: float = 3.0 if is_inside_safehouse else (1.5 if is_inside_building else 1.0)
		current_health = minf(max_health, current_health + health_regen_rate * regen_mult * delta)
		health_changed.emit(current_health, max_health)
	if base_build_mgr_ref and is_instance_valid(base_build_mgr_ref) and is_active_on_foot and bool(base_build_mgr_ref.get("build_mode_active")):
		var ray_p: Dictionary = _get_camera_aim_ray()
		base_build_mgr_ref.update_preview(ray_p["origin"], ray_p["dir"], global_position)

	if controls_enabled and combat_input_enabled and not _synthetic_mode:
		var block_mouse: bool = camera_ref != null and camera_ref.has_method("should_block_combat_mouse") and bool(camera_ref.should_block_combat_mouse())
		var rmb_down: bool = Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) and not block_mouse
		if rmb_down and not _prev_rmb_down:
			_z_aim_toggled = false
			set_aiming(true)
		elif not rmb_down and _prev_rmb_down:
			_z_aim_toggled = false
			set_aiming(false)
		_prev_rmb_down = rmb_down

		var lmb_down: bool = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not block_mouse
		var lmb_just_pressed: bool = lmb_down and not _prev_lmb_down
		_prev_lmb_down = lmb_down
		var atk_just: bool = Input.is_action_just_pressed("player_attack") or lmb_just_pressed
		var atk_held: bool = Input.is_action_pressed("player_attack") or lmb_down
		var cfg_atk: Dictionary = WeaponCatalogClass.get_weapon_config(current_weapon_id)
		var wants_fire: bool = atk_held if bool(cfg_atk.get("auto_fire", false)) else (atk_just or _fire_buffer_timer > 0.0)
		if wants_fire and _attack_cooldown <= 0.0:
			_fire_buffer_timer = 0.0
			_try_fire_weapon()
	else:
		_prev_lmb_down = false
		_prev_rmb_down = false
		_fire_buffer_timer = 0.0

	# 1. Gather player or synthetic movement input
	var fwd_in: float = 0.0
	var strafe_in: float = 0.0
	var sprint_in: bool = false
	var jump_pressed: bool = false
	var jump_held: bool = false
	var dash_pressed: bool = false
	var slide_pressed: bool = false
	var slide_held: bool = false

	if _synthetic_mode:
		fwd_in = _syn_forward
		strafe_in = _syn_strafe
		sprint_in = _syn_sprint
		jump_pressed = _syn_jump
		jump_held = _syn_jump_held
		dash_pressed = _syn_dash
		slide_pressed = _syn_slide
		slide_held = _syn_slide_held
		_syn_jump = false
		_syn_dash = false
		_syn_slide = false
	elif controls_enabled:
		fwd_in = Input.get_action_strength("drive_forward") - Input.get_action_strength("drive_reverse")
		strafe_in = Input.get_action_strength("steer_right") - Input.get_action_strength("steer_left")
		sprint_in = Input.is_action_pressed("boost")
		jump_pressed = Input.is_action_just_pressed("handbrake")
		jump_held = Input.is_action_pressed("handbrake")
		dash_pressed = Input.is_action_just_pressed("player_dash")
		slide_pressed = Input.is_action_just_pressed("player_slide")
		slide_held = Input.is_action_pressed("player_slide")
	if is_aiming:
		sprint_in = false

	# 2. Compute camera-relative tangent movement vector on sphere
	var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	var ref_fwd: Vector3 = (-cam.global_transform.basis.z) if cam else (-global_transform.basis.z)
	var cam_fwd: Vector3 = ref_fwd.slide(planet_up)
	if cam_fwd.length_squared() < 0.001:
		cam_fwd = (-global_transform.basis.z).slide(planet_up)
	if cam_fwd.length_squared() < 0.001:
		var arb := Vector3.FORWARD if absf(planet_up.z) < 0.9 else Vector3.RIGHT
		cam_fwd = arb.slide(planet_up)
	cam_fwd = cam_fwd.normalized()
	var cam_right: Vector3 = cam_fwd.cross(planet_up).normalized()

	var move_dir: Vector3 = cam_fwd * fwd_in + cam_right * strafe_in
	if move_dir.length() > 1.0:
		move_dir = move_dir.normalized()

	# 3. Query spherical ground height & water level (spatially & temporally cached)
	_terrain_q_timer = maxf(0.0, _terrain_q_timer - delta)
	_aim_cache_timer = maxf(0.0, _aim_cache_timer - delta)
	var cur_pos: Vector3 = global_position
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
			if _terrain_q_timer <= 0.0 or _cached_terrain_pos.distance_squared_to(cur_pos) > 0.20:
				_cached_terrain_h = biome_mgr_ref.get_height_3d(planet_up)
				_cached_terrain_pos = cur_pos
				_terrain_q_timer = 0.20
			ground_r = planet_r + _cached_terrain_h
			has_terrain_query = true

	var cur_r: float = cur_pos.length()
	is_in_water = has_terrain_query and (cur_r < water_r - 0.65)
	if biome_mgr_ref and _last_biome_q_pos.distance_squared_to(cur_pos) > 4.0 and biome_mgr_ref.has_method("get_biome_weights_3d"):
		_last_biome_q_pos = cur_pos
		var bw: Dictionary = biome_mgr_ref.get_biome_weights_3d(planet_up, _cached_terrain_h) if biome_mgr_ref is BiomeManagerClass else biome_mgr_ref.get_biome_weights_3d(planet_up)
		if float(bw.get("glacier", 0.0)) > 0.30:
			current_track_surface = 3
		elif float(bw.get("jungle", 0.0)) > 0.40:
			current_track_surface = 0
		elif float(bw.get("mountain", 0.0)) > 0.40:
			current_track_surface = 2
		else:
			current_track_surface = 1

	# 4. Split velocity into radial (gravity/jump) and tangential (ground/air)
	var v_radial: float = velocity.dot(planet_up)
	var v_tang: Vector3 = velocity - planet_up * v_radial
	var horiz_speed: float = v_tang.length()

	var on_ground: bool = false
	if _force_airborne_timer <= 0.0:
		on_ground = is_on_floor()
		if not on_ground and has_terrain_query and cur_r <= ground_r + 0.32 and v_radial <= 0.3:
			on_ground = true

	if on_ground:
		_coyote_timer = 0.15
		air_dashes_remaining = max_air_dashes
		if v_radial <= 0.0 and _force_airborne_timer <= 0.0:
			floor_snap_length = 0.35
	else:
		_coyote_timer = maxf(0.0, _coyote_timer - delta)

	if jump_pressed:
		_jump_buffer_timer = 0.15
	else:
		_jump_buffer_timer = maxf(0.0, _jump_buffer_timer - delta)

	# 5. State machine transitions (Dash, Slide, Crouch, Jump, Falling)
	var in_slide: bool = move_state in [MoveState.SLIDE_IN, MoveState.SLIDE_HOLD, MoveState.SLIDE_OUT]

	# 5a. Dash trigger (Ground or 1x Air Dash)
	if dash_pressed and dash_cooldown_remaining <= 0.0 and not is_in_water and move_state != MoveState.DASH:
		var can_dash: bool = on_ground or air_dashes_remaining > 0
		if can_dash:
			if in_slide or move_state == MoveState.CROUCH or move_state == MoveState.HARD_LAND_ROLL:
				if _can_stand_up():
					_set_crouch_capsule(false)
			_dash_dir = move_dir.normalized() if move_dir.length_squared() > 0.01 else facing_dir.slide(planet_up).normalized()
			if _dash_dir.length_squared() < 0.001:
				_dash_dir = cam_fwd
			facing_dir = _dash_dir
			_is_air_dash = not on_ground
			if _is_air_dash:
				air_dashes_remaining = maxi(0, air_dashes_remaining - 1)
				v_radial = maxf(v_radial, 1.8)
				floor_snap_length = 0.0
				_force_airborne_timer = 0.08
			else:
				v_radial = minf(v_radial, -1.5)
			v_tang = _dash_dir * dash_speed
			dash_cooldown_remaining = dash_cooldown
			move_state = MoveState.DASH
			_state_timer = 0.0
			_play_animation("Dash", 0.04, 1.45, true)
			dash_started.emit(_is_air_dash)

	# 5b. Slide / Crouch trigger
	if slide_pressed and not is_in_water and move_state != MoveState.DASH:
		if move_state in [MoveState.GROUNDED, MoveState.LANDING] and on_ground:
			if horiz_speed >= slide_min_trigger_speed or (sprint_in and move_dir.length_squared() > 0.04):
				_start_slide(v_tang, move_dir, planet_up)
				v_tang = _slide_dir * clampf(maxf(horiz_speed * 1.18, slide_initial_speed), slide_initial_speed, slide_max_speed)
			else:
				move_state = MoveState.CROUCH
				_state_timer = 0.0
				_set_crouch_capsule(true)
		elif move_state == MoveState.CROUCH:
			if _can_stand_up():
				_set_crouch_capsule(false)
				move_state = MoveState.GROUNDED
				_state_timer = 0.0

	# Refresh in_slide after potential slide/dash transitions
	in_slide = move_state in [MoveState.SLIDE_IN, MoveState.SLIDE_HOLD, MoveState.SLIDE_OUT]

	# 5c. Jump trigger (supports Standing Jump, Running Jump, Dash-Jump, Slide-Jump)
	if _jump_buffer_timer > 0.0 and (_coyote_timer > 0.0 or in_slide or move_state == MoveState.CROUCH):
		var can_jump_now: bool = _coyote_timer > 0.0
		if (in_slide or move_state == MoveState.CROUCH) and not _can_stand_up():
			can_jump_now = false
		if can_jump_now:
			var wants_running_jump: bool = is_sprinting or horiz_speed > 5.5 or move_state == MoveState.DASH or in_slide
			_set_crouch_capsule(false)
			floor_snap_length = 0.0
			_force_airborne_timer = 0.12
			_coyote_timer = 0.0
			_jump_buffer_timer = 0.0
			on_ground = false

			v_radial = running_jump_speed if wants_running_jump else jump_speed
			if in_slide:
				var boost_spd: float = clampf(horiz_speed + slide_jump_boost, run_speed * 1.05, slide_max_speed)
				var j_dir: Vector3 = move_dir.normalized() if move_dir.length_squared() > 0.05 else _slide_dir
				v_tang = j_dir * boost_spd
			elif wants_running_jump and move_dir.length_squared() > 0.04:
				var target_rj_spd: float = clampf(maxf(horiz_speed + running_jump_boost, run_speed * 1.05), run_speed, dash_speed * 0.85)
				v_tang = move_dir.normalized() * target_rj_spd

			is_running_jump = wants_running_jump
			move_state = MoveState.RUNNING_JUMP if wants_running_jump else MoveState.JUMP_TAKEOFF
			_state_timer = 0.0
			_max_fall_speed = 0.0
			var jump_clip: String = "RunningJump" if (wants_running_jump and anim_player and anim_player.has_animation("RunningJump")) else "JumpStart"
			if anim_player and not anim_player.has_animation(jump_clip):
				jump_clip = "Jump"
			_play_animation(jump_clip, 0.03, 1.0, true)
			jump_started.emit(wants_running_jump)

	# 5d. Update active state physics & transitions
	in_slide = move_state in [MoveState.SLIDE_IN, MoveState.SLIDE_HOLD, MoveState.SLIDE_OUT]
	is_sprinting = false

	match move_state:
		MoveState.DASH:
			if move_dir.length_squared() > 0.04:
				var steer_dir: Vector3 = _dash_dir.lerp(move_dir.normalized(), clampf(3.0 * delta, 0.0, 1.0)).normalized()
				_dash_dir = steer_dir
			v_tang = _dash_dir * dash_speed
			if not _is_air_dash and on_ground:
				v_radial = minf(v_radial, -1.5)
			else:
				v_radial = move_toward(v_radial, 0.0, 8.0 * delta)
			if slide_pressed and on_ground:
				_start_slide(v_tang, move_dir, planet_up)
				v_tang = _slide_dir * clampf(dash_speed * 0.85, slide_initial_speed, slide_max_speed)
			elif _state_timer >= dash_duration:
				var exit_spd: float = dash_end_preserve_speed if move_dir.length_squared() > 0.04 else run_speed * 0.72
				v_tang = _dash_dir * exit_spd
				move_state = MoveState.GROUNDED if on_ground else MoveState.FALLING
				_state_timer = 0.0

		MoveState.SLIDE_IN, MoveState.SLIDE_HOLD, MoveState.SLIDE_OUT:
			var surf_n: Vector3 = _query_terrain_normal(planet_up)
			var downhill_factor: float = surf_n.dot(_slide_dir)
			if absf(strafe_in) > 0.05 or move_dir.length_squared() > 0.04:
				var target_sdir: Vector3 = move_dir.normalized() if move_dir.length_squared() > 0.04 else _slide_dir
				var ang: float = _slide_dir.signed_angle_to(target_sdir, planet_up)
				_slide_dir = _slide_dir.rotated(planet_up, clampf(ang, -1.8 * delta, 1.8 * delta)).normalized()
			facing_dir = _slide_dir

			var cur_s_spd: float = v_tang.length()
			if downhill_factor > 0.08:
				cur_s_spd += slide_slope_accel * downhill_factor * delta
			else:
				cur_s_spd -= slide_flat_friction * (1.0 - clampf(downhill_factor * 2.5, 0.0, 0.75)) * delta
			cur_s_spd = clampf(cur_s_spd, 0.0, slide_max_speed)
			v_tang = _slide_dir * cur_s_spd

			if on_ground:
				v_radial = minf(v_radial, -1.8)
				var dm_s: RefCounted = _get_destruction_manager()
				if dm_s != null:
					if _prev_slide_pos == Vector3.ZERO or _prev_slide_pos.distance_to(global_position) > 5.0:
						_prev_slide_pos = global_position
					elif _prev_slide_pos.distance_to(global_position) >= 0.45:
						dm_s.stamp_tire_segment(_prev_slide_pos, global_position, 0.24, 0.012, 0.004, 0.08, 0.36, biome_mgr_ref)
						_prev_slide_pos = global_position
			else:
				v_radial -= gravity_accel * delta

			if is_in_water:
				_set_crouch_capsule(false)
				move_state = MoveState.GROUNDED
				_state_timer = 0.0
			elif move_state == MoveState.SLIDE_IN and _state_timer >= 0.24:
				move_state = MoveState.SLIDE_HOLD
				_state_timer = 0.0
			elif move_state == MoveState.SLIDE_HOLD:
				var on_steep_downhill: bool = downhill_factor > 0.14 and cur_s_spd > 4.6
				var keep_holding: bool = _state_timer < slide_min_duration or on_steep_downhill or (slide_held and cur_s_spd > slide_end_speed_threshold and _state_timer < 1.1)
				if not keep_holding or cur_s_spd <= slide_end_speed_threshold or (_state_timer >= slide_max_flat_duration and not on_steep_downhill and not slide_held):
					if slide_held or not _can_stand_up():
						move_state = MoveState.CROUCH
						_state_timer = 0.0
					else:
						_set_crouch_capsule(false)
						move_state = MoveState.SLIDE_OUT
						_state_timer = 0.0
			elif move_state == MoveState.SLIDE_OUT:
				v_tang = v_tang.move_toward(move_dir * (run_speed if sprint_in else walk_speed), ground_accel * delta)
				if _state_timer >= 0.34 or (move_dir.length_squared() > 0.04 and _state_timer >= 0.18):
					move_state = MoveState.GROUNDED
					_state_timer = 0.0

		MoveState.HARD_LAND_ROLL:
			var roll_spd: float = move_toward(v_tang.length(), 0.0, 7.5 * delta)
			var roll_dir: Vector3 = v_tang.normalized() if v_tang.length_squared() > 0.01 else facing_dir.slide(planet_up).normalized()
			v_tang = roll_dir * roll_spd
			v_radial = minf(v_radial, -1.5) if on_ground else (v_radial - gravity_accel * fall_gravity_mult * delta)
			if _state_timer >= 0.85 or (move_dir.length_squared() > 0.05 and _state_timer >= 0.52 and _can_stand_up()):
				_set_crouch_capsule(false)
				move_state = MoveState.GROUNDED if on_ground else MoveState.FALLING
				_state_timer = 0.0

		MoveState.CROUCH:
			var target_c: Vector3 = move_dir * (water_wade_speed if is_in_water else crouch_speed)
			var c_rate: float = ground_accel if move_dir.length_squared() > 0.01 else ground_decel
			v_tang = v_tang.move_toward(target_c, c_rate * delta)
			if on_ground:
				v_radial = minf(v_radial, -1.5)
			else:
				move_state = MoveState.FALLING
				_state_timer = 0.0
				_set_crouch_capsule(false)
			if sprint_in and move_dir.length_squared() > 0.1 and v_tang.length() >= crouch_speed * 0.85 and _can_stand_up():
				_set_crouch_capsule(false)
				move_state = MoveState.GROUNDED
				_state_timer = 0.0

		MoveState.JUMP_TAKEOFF, MoveState.RUNNING_JUMP, MoveState.FALLING:
			if is_in_water and cur_r < water_r - 0.95:
				var float_err: float = (water_r - 0.90) - cur_r
				v_radial = move_toward(v_radial, clampf(float_err * 4.0, -2.0, 3.0), 18.0 * delta)
			else:
				var g_mult: float = 1.0
				if v_radial < 0.0:
					g_mult = fall_gravity_mult
				elif not jump_held and v_radial > 0.8:
					g_mult = low_jump_gravity_mult
				elif absf(v_radial) < 1.35:
					g_mult = apex_gravity_mult
				v_radial -= gravity_accel * g_mult * delta
			_max_fall_speed = maxf(_max_fall_speed, -v_radial)

			var air_target_spd: float = run_speed if (sprint_in or is_running_jump) else walk_speed
			air_target_spd = maxf(air_target_spd, horiz_speed) if (move_dir.length_squared() > 0.04 and move_dir.normalized().dot(v_tang.normalized() if horiz_speed > 0.1 else move_dir.normalized()) > 0.5) else air_target_spd
			var air_target: Vector3 = move_dir * air_target_spd
			v_tang = v_tang.move_toward(air_target, air_accel * delta)

			if move_state == MoveState.JUMP_TAKEOFF and _state_timer >= 0.22:
				move_state = MoveState.FALLING
				_state_timer = 0.0
			elif move_state == MoveState.RUNNING_JUMP and _state_timer >= 0.52:
				move_state = MoveState.FALLING
				_state_timer = 0.0

		_: # GROUNDED or LANDING
			is_sprinting = sprint_in and move_dir.length_squared() > 0.04 and not is_in_water
			var target_spd: float = water_wade_speed if is_in_water else (run_speed if is_sprinting else walk_speed)
			var target_tang: Vector3 = move_dir * target_spd
			var accel_rate: float = (ground_accel if move_dir.length_squared() > 0.01 else ground_decel) if on_ground else air_accel
			v_tang = v_tang.move_toward(target_tang, accel_rate * delta)

			if on_ground:
				v_radial = minf(v_radial, -1.5)
				if move_state == MoveState.LANDING:
					if _state_timer >= 0.34 or (move_dir.length_squared() > 0.05 and _state_timer >= 0.14):
						move_state = MoveState.GROUNDED
						_state_timer = 0.0
			else:
				if is_in_water and cur_r < water_r - 0.95:
					var float_err_w: float = (water_r - 0.90) - cur_r
					v_radial = move_toward(v_radial, clampf(float_err_w * 4.0, -2.0, 3.0), 18.0 * delta)
				else:
					v_radial -= gravity_accel * fall_gravity_mult * delta
					_max_fall_speed = maxf(_max_fall_speed, -v_radial)
					if _air_time > 0.10:
						move_state = MoveState.FALLING
						_state_timer = 0.0

	# 6. Rotate character smoothly toward facing/movement direction
	var f_tang: Vector3 = facing_dir.slide(planet_up)
	if f_tang.length_squared() < 0.001:
		f_tang = cam_fwd
	else:
		f_tang = f_tang.normalized()

	var armed_aim_default: bool = (current_weapon_id != WeaponCatalogClass.WeaponId.UNARMED) and not is_sprinting
	var desired_face: Vector3 = Vector3.ZERO
	if move_state == MoveState.DASH:
		desired_face = _dash_dir
	elif move_state in [MoveState.SLIDE_IN, MoveState.SLIDE_HOLD]:
		desired_face = _slide_dir
	elif is_aiming or _aim_hold_timer > 0.0 or armed_aim_default:
		desired_face = cam_fwd
	elif move_dir.length_squared() > 0.005:
		desired_face = move_dir.normalized()

	if desired_face.length_squared() > 0.005:
		var t_rate: float = turn_smoothness * (2.4 if (is_aiming or _aim_hold_timer > 0.0) else (1.8 if (move_state == MoveState.DASH or armed_aim_default) else 1.0))
		var signed_ang: float = f_tang.signed_angle_to(desired_face, planet_up)
		var step_ang: float = clampf(signed_ang, -t_rate * delta, t_rate * delta)
		facing_dir = f_tang.rotated(planet_up, step_ang).normalized()
	else:
		facing_dir = f_tang

	var r_orth: Vector3 = facing_dir.cross(planet_up).normalized()
	var true_fwd: Vector3 = planet_up.cross(r_orth).normalized()
	global_transform.basis = Basis(r_orth, planet_up, -true_fwd).orthonormalized()

	# 7. Integrate character body physics with automatic curb/stair step-climbing
	if is_on_floor() and not is_crouching and not is_sliding:
		move_with_step(v_tang + planet_up * v_radial, delta, planet_up, 0.36)
	else:
		velocity = v_tang + planet_up * v_radial
		move_and_slide()

	# 8. Prevent terrain fall-through during async chunk streaming or steep drops
	var post_pos: Vector3 = global_position
	var post_up: Vector3 = post_pos.normalized() if post_pos.length_squared() > 1.0 else Vector3.UP
	var post_ground_r: float = ground_r
	var clamped_to_ground: bool = false
	if has_terrain_query:
		if post_pos.distance_squared_to(_cached_terrain_pos) > 0.02:
			_cached_terrain_h = biome_mgr_ref.get_height_3d(post_up)
			_cached_terrain_pos = post_pos
		post_ground_r = planet_r + _cached_terrain_h
		if post_pos.length() < post_ground_r:
			global_position = post_up * post_ground_r
			var rad_v: float = velocity.dot(post_up)
			if rad_v < 0.0:
				velocity -= post_up * rad_v
			_cached_terrain_pos = global_position
			clamped_to_ground = true

	# 9. Update post-move kinematic flags, landing detection & animations
	var final_up: Vector3 = post_up
	var final_rad_v: float = velocity.dot(final_up)
	var final_tang: Vector3 = velocity - final_up * final_rad_v
	var final_horiz_speed: float = final_tang.length()
	speed_kmh = final_horiz_speed * 3.6
	current_forward_vel = final_horiz_speed
	current_steer = strafe_in * 0.25

	var grounded_now: bool = false
	if _force_airborne_timer <= 0.0:
		grounded_now = is_on_floor() or clamped_to_ground or (has_terrain_query and global_position.length() <= post_ground_r + 0.14 and final_rad_v <= 0.25)

	is_in_air = not grounded_now and not is_in_water
	is_dashing = (move_state == MoveState.DASH)
	is_sliding = move_state in [MoveState.SLIDE_IN, MoveState.SLIDE_HOLD, MoveState.SLIDE_OUT]
	is_crouching = (move_state == MoveState.CROUCH)
	is_boosting = is_sprinting or is_dashing
	is_drifting = is_sliding

	if is_in_air:
		_air_time += delta
	else:
		if not _was_grounded and (_air_time >= 0.10 or move_state in [MoveState.JUMP_TAKEOFF, MoveState.RUNNING_JUMP, MoveState.FALLING]):
			air_dashes_remaining = max_air_dashes
			floor_snap_length = 0.35
			var impact_speed_kmh: float = _max_fall_speed * 3.6
			if _air_time >= 0.12:
				vehicle_landed.emit(impact_speed_kmh, _air_time)
			if move_state != MoveState.DASH and not is_in_water:
				if _max_fall_speed >= hard_land_impact_speed and anim_player and anim_player.has_animation("HardLandRoll"):
					move_state = MoveState.HARD_LAND_ROLL
					_state_timer = 0.0
					_set_crouch_capsule(true)
					_play_animation("HardLandRoll", 0.05, 1.30, true)
					var dm_l: RefCounted = _get_destruction_manager()
					if dm_l != null:
						var res_l: Dictionary = dm_l.stamp_divot(global_position, 0.58, 0.045, 0.08, 0.42, biome_mgr_ref)
						if world_streamer_ref and world_streamer_ref.has_method("apply_immediate_deform_result"):
							world_streamer_ref.apply_immediate_deform_result(res_l)
						if weapon_fx_ref and weapon_fx_ref.has_method("spawn_debris_burst"):
							weapon_fx_ref.spawn_debris_burst(global_position + final_up * 0.2, final_up, 5, Color(0.28, 0.23, 0.19), 7.5, Vector2(0.10, 0.22))
				elif _air_time >= 0.16 and not is_running_jump:
					move_state = MoveState.LANDING
					_state_timer = 0.0
					_play_animation("JumpLand", 0.05, 1.28, true)
				elif _air_time >= 0.16 and is_running_jump:
					if move_dir.length_squared() > 0.04:
						move_state = MoveState.GROUNDED
					else:
						move_state = MoveState.LANDING
						_play_animation("JumpLand", 0.06, 1.35, true)
					_state_timer = 0.0
				else:
					move_state = MoveState.GROUNDED
					_state_timer = 0.0
			is_running_jump = false
		_air_time = 0.0
		_max_fall_speed = 0.0
	_was_grounded = grounded_now

	if grounded_now and not is_in_water and not is_inside_building and world_streamer_ref and world_streamer_ref.has_method("stamp_grass_trail"):
		if _last_grass_stamp_pos == Vector3.ZERO or _last_grass_stamp_pos.distance_squared_to(global_position) > 25.0:
			_last_grass_stamp_pos = global_position
		elif _last_grass_stamp_pos.distance_squared_to(global_position) >= 0.42 * 0.42:
			var g_hw: float = 0.34
			var g_trample: float = 0.70
			var g_wear: float = 0.09
			if is_sliding:
				g_hw = 0.48; g_trample = 0.95; g_wear = 0.26
			elif is_dashing or is_sprinting:
				g_hw = 0.40; g_trample = 0.85; g_wear = 0.14
			world_streamer_ref.stamp_grass_trail(_last_grass_stamp_pos, global_position, g_hw, g_trample, g_wear)
			_last_grass_stamp_pos = global_position
	elif not grounded_now or is_in_water:
		_last_grass_stamp_pos = Vector3.ZERO

	_update_visual_tilt(delta, final_tang, final_horiz_speed, final_up, grounded_now, strafe_in)
	_update_locomotion_animation(delta, final_horiz_speed, grounded_now)
	_update_weapon_pose_state(final_horiz_speed, grounded_now)
	stats_updated.emit(speed_kmh, 0.0, 1, is_sliding)

## Moves CharacterBody3D smoothly up small threshold/porch steps & stairs (<= max_step)
## when horizontal progress is impeded at foot level.
func move_with_step(vel: Vector3, dt: float, up_dir: Vector3, max_step: float = 0.36) -> void:
	var start_pos: Vector3 = global_position
	velocity = vel
	move_and_slide()
	var tang_vel: Vector3 = vel.slide(up_dir)
	if tang_vel.length_squared() < 0.04 or max_step <= 0.01:
		return
	var actual_tang_dist: float = (global_position - start_pos).slide(up_dir).length()
	var expected_dist: float = tang_vel.length() * maxf(dt, 0.008)
	if actual_tang_dist >= expected_dist * 0.72:
		return
	var hit_low_step: bool = false
	for ci in range(get_slide_collision_count()):
		var kc := get_slide_collision(ci)
		if absf(kc.get_normal().dot(up_dir)) < 0.78:
			var rel_h: float = (kc.get_position() - start_pos).dot(up_dir)
			if rel_h >= -0.25 and rel_h <= max_step + 0.06:
				hit_low_step = true
				break
	if _step_k_col == null:
		_step_k_col = KinematicCollision3D.new()
	if not hit_low_step:
		var probe_xf := Transform3D(global_transform.basis, start_pos)
		if test_move(probe_xf, tang_vel.normalized() * maxf(expected_dist * 1.4, 0.10), _step_k_col):
			if absf(_step_k_col.get_normal().dot(up_dir)) < 0.78:
				var rel_h: float = (_step_k_col.get_position() - start_pos).dot(up_dir)
				if rel_h >= -0.25 and rel_h <= max_step + 0.06:
					hit_low_step = true
		elif actual_tang_dist < expected_dist * 0.25:
			# Recover when move_and_slide stalls on a flat coplanar floor seam
			hit_low_step = true
	if not hit_low_step:
		return

	var post_slide_pos: Vector3 = global_position
	var post_slide_vel: Vector3 = velocity
	global_position = start_pos

	var up_motion: Vector3 = up_dir * max_step
	if test_move(global_transform, up_motion, _step_k_col):
		var safe_up: float = _step_k_col.get_travel().length()
		if safe_up < 0.06:
			global_position = post_slide_pos
			velocity = post_slide_vel
			return
		global_position += up_dir * maxf(0.0, safe_up - 0.01)
	else:
		global_position += up_motion

	var up_pos: Vector3 = global_position
	var fwd_motion: Vector3 = tang_vel * maxf(dt, 0.016)
	if test_move(global_transform, fwd_motion, _step_k_col):
		global_position += _step_k_col.get_travel()
	else:
		global_position += fwd_motion

	var stepped_tang_dist: float = (global_position - start_pos).slide(up_dir).length()
	if stepped_tang_dist <= actual_tang_dist + 0.005:
		global_position = post_slide_pos
		velocity = post_slide_vel
		return

	var down_motion: Vector3 = -up_dir * (max_step * 1.45)
	if test_move(global_transform, down_motion, _step_k_col):
		var down_travel: Vector3 = _step_k_col.get_travel()
		var dn_dot: float = _step_k_col.get_normal().dot(up_dir)
		var landing_valid: bool = dn_dot >= 0.62
		if not landing_valid and dn_dot >= 0.30:
			# Rounded capsule bottom grazing a sharp step edge: verify flat step top slightly ahead
			var tang_dir: Vector3 = tang_vel.normalized()
			var xf_ahead := Transform3D(global_transform.basis, up_pos)
			var ahead_hit: bool = test_move(xf_ahead, tang_dir * 0.16, _step_k_col)
			var ahead_travel: Vector3 = _step_k_col.get_travel() if ahead_hit else (tang_dir * 0.16)
			if not ahead_hit or ahead_travel.length() >= 0.10:
				var xf_drop := xf_ahead.translated(ahead_travel)
				if test_move(xf_drop, down_motion, _step_k_col) and _step_k_col.get_normal().dot(up_dir) >= 0.62:
					landing_valid = true
		if landing_valid:
			global_position += down_travel
			velocity = post_slide_vel.slide(up_dir)
			return

	global_position = post_slide_pos
	velocity = post_slide_vel

func _start_slide(v_tang: Vector3, move_dir: Vector3, planet_up: Vector3) -> void:
	if v_tang.length_squared() > 0.25:
		_slide_dir = v_tang.normalized()
	elif move_dir.length_squared() > 0.04:
		_slide_dir = move_dir.normalized()
	else:
		_slide_dir = facing_dir.slide(planet_up).normalized()
	if _slide_dir.length_squared() < 0.001:
		_slide_dir = - global_transform.basis.z
	facing_dir = _slide_dir
	_prev_slide_pos = global_position
	move_state = MoveState.SLIDE_IN
	_state_timer = 0.0
	_set_crouch_capsule(true)
	_play_animation("SlideIn", 0.04, 1.25, true)
	slide_started.emit()

func _update_visual_tilt(delta: float, v_tang: Vector3, horiz_speed: float, planet_up: Vector3, grounded_now: bool, strafe_in: float) -> void:
	if not visual_root:
		return
	var target_pitch: float = 0.0
	var target_roll: float = 0.0

	if move_state == MoveState.DASH:
		target_pitch = -0.22
	elif move_state in [MoveState.SLIDE_IN, MoveState.SLIDE_HOLD]:
		var surf_n: Vector3 = _query_terrain_normal(planet_up)
		var slope_pitch: float = clampf(surf_n.dot(_slide_dir) * 0.35, -0.15, 0.22)
		target_pitch = - slope_pitch
	elif grounded_now and horiz_speed > 1.2:
		var spd_ratio: float = clampf(horiz_speed / run_speed, 0.0, 1.2)
		target_pitch = -0.09 * spd_ratio
		var right_v: Vector3 = global_transform.basis.x
		var lat_vel: float = v_tang.dot(right_v)
		target_roll = clampf(-strafe_in * 0.09 * spd_ratio - lat_vel * 0.015, -0.14, 0.14)

	_visual_pitch = lerpf(_visual_pitch, target_pitch, 1.0 - exp(-12.0 * delta))
	_visual_roll = lerpf(_visual_roll, target_roll, 1.0 - exp(-10.0 * delta))
	visual_root.rotation = Vector3(_visual_pitch, 0.0, _visual_roll)

func _update_locomotion_animation(_delta: float, horiz_speed: float, grounded_now: bool) -> void:
	if not anim_player:
		return

	match move_state:
		MoveState.DASH:
			_play_animation("Dash", 0.04, 1.45, false)
			_reset_footstep_phase()
			return
		MoveState.JUMP_TAKEOFF:
			_play_animation("JumpStart", 0.04, 1.0, false)
			_reset_footstep_phase()
			return
		MoveState.RUNNING_JUMP:
			_play_animation("RunningJump", 0.05, 1.0, false)
			_reset_footstep_phase()
			return
		MoveState.FALLING:
			_play_animation("FallLoop", 0.12, 1.0, false)
			_reset_footstep_phase()
			return
		MoveState.LANDING:
			_play_animation("JumpLand", 0.05, 1.28, false)
			_reset_footstep_phase()
			return
		MoveState.HARD_LAND_ROLL:
			_play_animation("HardLandRoll", 0.05, 1.30, false)
			_reset_footstep_phase()
			return
		MoveState.SLIDE_IN:
			_play_animation("SlideIn", 0.04, 1.25, false)
			_reset_footstep_phase()
			return
		MoveState.SLIDE_HOLD:
			_play_animation("SlideHold", 0.08, 1.0, false)
			_reset_footstep_phase()
			return
		MoveState.SLIDE_OUT:
			_play_animation("SlideOut", 0.08, 1.30, false)
			_reset_footstep_phase()
			return
		MoveState.CROUCH:
			if horiz_speed > 0.28 and anim_player.has_animation("CrouchWalk"):
				var c_scale: float = clampf(horiz_speed / 1.48, 0.45, 1.40)
				_play_animation("CrouchWalk", 0.14, c_scale, false)
				_emit_phase_footsteps("CrouchWalk", [0.300, 0.867], false)
			elif anim_player.has_animation("CrouchIdle"):
				_play_animation("CrouchIdle", 0.16, 1.0, false)
				_reset_footstep_phase()
			return
		_:
			pass

	if not grounded_now and not is_in_water and _air_time > 0.10:
		_play_animation("FallLoop", 0.12, 1.0, false)
		_reset_footstep_phase()
		return

	if ((is_sprinting and horiz_speed > 2.4) or horiz_speed > 3.6) and anim_player.has_animation("Run"):
		var run_scale: float = clampf(horiz_speed / 4.40, 0.70, 1.65)
		_play_animation("Run", 0.12, run_scale, false)
		_emit_phase_footsteps("Run", [0.250, 0.617], true)
	elif horiz_speed > 0.25 and anim_player.has_animation("Walk"):
		var walk_scale: float = clampf(horiz_speed / 1.09, 0.35, 1.80)
		_play_animation("Walk", 0.14, walk_scale, false)
		_emit_phase_footsteps("Walk", [0.367, 0.967], false)
	elif anim_player.has_animation("Idle"):
		_play_animation("Idle", 0.18, 1.0, false)
		_reset_footstep_phase()

func _reset_footstep_phase() -> void:
	_prev_loco_anim_name = ""
	_prev_loco_anim_pos = 0.0

func _emit_phase_footsteps(anim_name: String, step_times: Array[float], is_running: bool) -> void:
	if not anim_player or not anim_player.has_animation(anim_name):
		return
	var anim: Animation = anim_player.get_animation(anim_name)
	var len_s: float = anim.length if anim else 0.0
	if len_s <= 0.01:
		return
	var cur_t: float = anim_player.current_animation_position
	if _prev_loco_anim_name != anim_name:
		_prev_loco_anim_name = anim_name
		_prev_loco_anim_pos = 0.0 if cur_t < 0.12 else cur_t
	var prev_t: float = _prev_loco_anim_pos
	for st in step_times:
		var crossed: bool = (cur_t >= prev_t and prev_t < st and cur_t >= st) or (cur_t < prev_t and (st > prev_t or st <= cur_t))
		if crossed:
			footstep_triggered.emit(is_running)
	_prev_loco_anim_pos = cur_t

func _play_animation(anim_name: String, blend: float, custom_speed: float, force_restart: bool = false) -> void:
	if not anim_player or not anim_player.has_animation(anim_name):
		return
	if force_restart or current_anim_name != anim_name or not anim_player.is_playing():
		current_anim_name = anim_name
		anim_player.play(anim_name, blend, 1.0)
		anim_player.speed_scale = custom_speed
		if force_restart:
			anim_player.seek(0.0, true)
			anim_player.advance(0.0)
		animation_changed.emit(anim_name)
	else:
		anim_player.speed_scale = custom_speed

func _update_weapon_pose_state(horiz_speed: float, grounded_now: bool) -> void:
	if not weapon_pose_modifier:
		return
	if current_weapon_id == WeaponCatalogClass.WeaponId.UNARMED:
		weapon_pose_modifier.target_upper_weight = 0.0
		weapon_pose_modifier.target_lower_weight = 0.0
		weapon_pose_modifier.aim_pitch_rad = 0.0
		weapon_pose_modifier.has_aim_target_skel = false
		return

	var parkour_block: bool = move_state in [MoveState.DASH, MoveState.SLIDE_IN, MoveState.SLIDE_HOLD, MoveState.SLIDE_OUT, MoveState.HARD_LAND_ROLL]
	if parkour_block:
		weapon_pose_modifier.target_upper_weight = 0.0
		weapon_pose_modifier.target_lower_weight = 0.0
		weapon_pose_modifier.aim_pitch_rad = 0.0
		weapon_pose_modifier.has_aim_target_skel = false
		return

	var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(current_weapon_id)
	var idle_clip: String = str(cfg.get("idle_anim", ""))
	if idle_clip != "":
		weapon_pose_modifier.set_weapon_idle(idle_clip, 0.14)

	var kind: String = str(cfg.get("kind", ""))
	var is_firearm: bool = (kind == "hitscan" or kind == "projectile")
	var sprint_relaxed: bool = is_sprinting and not is_aiming and _aim_hold_timer <= 0.0

	weapon_pose_modifier.target_upper_weight = 1.0
	var planted_idle: bool = grounded_now and move_state == MoveState.GROUNDED and horiz_speed < 0.25 and not is_crouching
	weapon_pose_modifier.target_lower_weight = 0.88 if planted_idle else 0.0
	weapon_pose_modifier.is_reloading_weapon = is_reloading
	weapon_pose_modifier.reload_progress = clampf(1.0 - (_reload_timer / maxf(_reload_duration, 0.01)), 0.0, 1.0) if is_reloading else 0.0
	weapon_pose_modifier.is_sprinting_relaxed = sprint_relaxed
	weapon_pose_modifier.is_aiming_ads = is_aiming
	weapon_pose_modifier.walk_move_speed = horiz_speed if grounded_now else 0.0

	var p_rad: float = 0.0
	if is_firearm and not sprint_relaxed and not is_reloading:
		if camera_ref and camera_ref.has_method("get_aim_pitch_rad"):
			p_rad = float(camera_ref.get_aim_pitch_rad())
	weapon_pose_modifier.aim_pitch_rad = p_rad

	if is_firearm and not sprint_relaxed and not is_reloading and skeleton and not _sniper_hidden:
		var planet_up: Vector3 = global_position.normalized() if global_position.length_squared() > 1.0 else Vector3.UP
		var aim_pt: Vector3 = _cached_aim_point
		if is_aiming or _aim_cache_timer <= 0.0 or _cached_aim_point == Vector3.ZERO or _last_aim_origin.distance_squared_to(global_position) > 4.0:
			var aim_info: Dictionary = _query_camera_aim_point(cfg, planet_up)
			aim_pt = aim_info["aim_point"]
			_cached_aim_point = aim_pt
			_last_aim_origin = global_position
			_aim_cache_timer = 0.066
		weapon_pose_modifier.aim_target_skel = skeleton.to_local(aim_pt)
		weapon_pose_modifier.has_aim_target_skel = true
	else:
		weapon_pose_modifier.has_aim_target_skel = false

func _try_fire_weapon() -> bool:
	if move_state in [MoveState.DASH, MoveState.SLIDE_IN, MoveState.SLIDE_HOLD, MoveState.HARD_LAND_ROLL]:
		return false
	var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(current_weapon_id)
	var kind: String = str(cfg.get("kind", "unarmed"))
	var pos: Vector3 = global_position
	var planet_up: Vector3 = pos.normalized() if pos.length_squared() > 1.0 else Vector3.UP

	if kind == "unarmed":
		_attack_cooldown = float(cfg.get("cooldown", 0.45))
		attack_triggered.emit()
		if zombie_mgr_ref and zombie_mgr_ref.has_method("perform_player_shove"):
			zombie_mgr_ref.perform_player_shove(pos, facing_dir, planet_up)
		if npc_mgr_ref and npc_mgr_ref.has_method("perform_player_shove"):
			var shoved_npcs: int = npc_mgr_ref.perform_player_shove(pos, facing_dir, planet_up, self)
			if shoved_npcs > 0 and hud_ref and hud_ref.has_method("show_hitmarker"):
				hud_ref.show_hitmarker(false)
		return true

	if kind == "melee":
		_attack_cooldown = float(cfg.get("cooldown", 0.56))
		attack_triggered.emit()
		var atk_anims: Array = cfg.get("attack_anims", [])
		var chosen_anim: String = ""
		if not atk_anims.is_empty():
			chosen_anim = str(atk_anims[_melee_attack_index % atk_anims.size()])
			_melee_attack_index += 1
		if weapon_pose_modifier and chosen_anim != "":
			weapon_pose_modifier.play_oneshot(chosen_anim, 1.55, 0.05, 0.65)
		var swing_dir: Vector3 = _synthetic_aim_dir.slide(planet_up).normalized() if not _synthetic_aim_dir.is_zero_approx() else facing_dir
		if swing_dir.is_zero_approx():
			swing_dir = - global_transform.basis.z
		_melee_hit_dir = swing_dir
		_melee_aim_dir = _synthetic_aim_dir.normalized() if not _synthetic_aim_dir.is_zero_approx() else Vector3.ZERO
		_melee_pending_hit = true
		_melee_hit_timer = float(cfg.get("hit_delay", 0.22))
		_aim_hold_timer = 0.75
		if audio_mgr_ref and audio_mgr_ref.has_method("play_melee_swing_sfx"):
			audio_mgr_ref.play_melee_swing_sfx()
		weapon_fired.emit(current_weapon_id, chosen_anim)
		return true

	# Firearm (hitscan or explosive rocket projectile)
	if is_reloading:
		return false
	var mag_sz: int = int(cfg.get("mag_size", 0))
	var cur_ammo: int = int(weapon_ammo.get(current_weapon_id, 0))
	if mag_sz > 0 and cur_ammo <= 0:
		start_reload()
		return false

	if mag_sz > 0:
		weapon_ammo[current_weapon_id] = cur_ammo - 1

	_attack_cooldown = float(cfg.get("cooldown", 0.25))
	_aim_hold_timer = 1.6
	attack_triggered.emit()

	var atk_list: Array = cfg.get("attack_anims", [])
	var shoot_anim: String = str(atk_list[0]) if not atk_list.is_empty() else ""
	if weapon_pose_modifier and shoot_anim != "":
		var anim_spd: float = 1.25 if bool(cfg.get("auto_fire", false)) else 1.15
		weapon_pose_modifier.play_oneshot(shoot_anim, anim_spd, 0.03, maxf(0.24, _attack_cooldown * 0.92))

	_execute_firearm_shot(cfg, planet_up)

	if audio_mgr_ref and audio_mgr_ref.has_method("play_weapon_fire_sfx"):
		audio_mgr_ref.play_weapon_fire_sfx(str(cfg.get("key", "")))
	if camera_ref and camera_ref.has_method("add_recoil_kick"):
		camera_ref.add_recoil_kick(float(cfg.get("recoil_kick", 0.15)))

	weapon_fired.emit(current_weapon_id, shoot_anim)
	if mag_sz > 0 and int(weapon_ammo.get(current_weapon_id, 0)) <= 0:
		_auto_reload_delay = 0.38
	_sync_weapon_hud()
	return true

func _apply_melee_cleave(origin_pos: Vector3, swing_dir: Vector3, planet_up: Vector3) -> void:
	var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(current_weapon_id)
	var hits: int = 0
	if zombie_mgr_ref and zombie_mgr_ref.has_method("perform_melee_attack"):
		hits = zombie_mgr_ref.perform_melee_attack(
			origin_pos,
			swing_dir,
			planet_up,
			float(cfg.get("damage", 95.0)),
			float(cfg.get("melee_range", 3.25)),
			float(cfg.get("melee_arc_dot", -0.15)),
			float(cfg.get("knockback", 13.5)),
			bool(cfg.get("one_shot_kill", false))
		)
		if hits > 0 and hud_ref and hud_ref.has_method("show_hitmarker"):
			hud_ref.show_hitmarker(true)
	if npc_mgr_ref and npc_mgr_ref.has_method("perform_melee_attack"):
		var npc_hits: int = npc_mgr_ref.perform_melee_attack(
			origin_pos,
			swing_dir,
			planet_up,
			float(cfg.get("damage", 95.0)),
			float(cfg.get("melee_range", 3.25)),
			float(cfg.get("melee_arc_dot", -0.15)),
			float(cfg.get("knockback", 13.5)),
			bool(cfg.get("one_shot_kill", false)),
			self
		)
		hits += npc_hits
		if npc_hits > 0 and hud_ref and hud_ref.has_method("show_hitmarker"):
			hud_ref.show_hitmarker(true)

	# Fire Axe chops trees/rocks and carves ground gashes
	if current_weapon_id == WeaponCatalogClass.WeaponId.FIRE_AXE and hits == 0 and is_inside_tree():
		var world := get_world_3d()
		if world and world.direct_space_state:
			var aim_info: Dictionary = _query_camera_aim_point(cfg, planet_up)
			var start_p: Vector3 = origin_pos + planet_up * 1.15
			var ray_d: Vector3 = _melee_aim_dir if not _melee_aim_dir.is_zero_approx() else (aim_info["aim_point"] - start_p).normalized()
			_melee_aim_dir = Vector3.ZERO
			if ray_d.is_zero_approx():
				ray_d = swing_dir
			var m_range: float = float(cfg.get("melee_range", 3.25))
			var q := PhysicsRayQueryParameters3D.create(start_p, start_p + ray_d * m_range, 1)
			q.exclude = [get_rid()]
			var hit: Dictionary = world.direct_space_state.intersect_ray(q)
			if not hit.is_empty():
				var hp: Vector3 = hit["position"]
				var col_o: Object = hit.get("collider")
				if col_o is StaticBody3D and (col_o.has_meta("building_ref") or col_o.has_meta("enterable_building_ref") or col_o.has_meta("settlement_prop_ref")) and world_streamer_ref and world_streamer_ref.get("settlement_manager") != null:
					var b_res: Dictionary = world_streamer_ref.settlement_manager.damage_building_hit(col_o, int(hit.get("shape", 0)), hp, 60.0, "fire_axe")
					if audio_mgr_ref and audio_mgr_ref.has_method("play_melee_hit_sfx"):
						audio_mgr_ref.play_melee_hit_sfx(hp)
					if weapon_fx_ref:
						var dc_b: Color = b_res.get("debris_color", Color(0.55, 0.50, 0.45))
						weapon_fx_ref.spawn_impact_burst(hp, Color(1.0, 0.80, 0.40), 0.24)
						if weapon_fx_ref.has_method("spawn_debris_burst"):
							weapon_fx_ref.spawn_debris_burst(hp, planet_up, 5 if bool(b_res.get("broken", false)) else 2, dc_b, 8.0, Vector2(0.10, 0.24))
					if bool(b_res.get("broken", false)) and hud_ref and hud_ref.has_method("show_hitmarker"):
						hud_ref.show_hitmarker(bool(b_res.get("collapsed", false)))
				elif col_o is StaticBody3D and col_o.name == "VegetationColliders" and world_streamer_ref and world_streamer_ref.has_method("destroy_vegetation_at_point"):
					if base_build_mgr_ref and is_instance_valid(base_build_mgr_ref) and base_build_mgr_ref.has_method("add_scrap"):
						base_build_mgr_ref.add_scrap(4, 1)
					var prop_d: Dictionary = world_streamer_ref.destroy_vegetation_at_point(hp, 2.3)
					if not prop_d.is_empty():
						if audio_mgr_ref and audio_mgr_ref.has_method("play_melee_hit_sfx"):
							audio_mgr_ref.play_melee_hit_sfx(hp)
						if weapon_fx_ref and weapon_fx_ref.has_method("spawn_debris_burst"):
							var k_str: String = str(prop_d.get("kind", "wood"))
							var d_col := Color(0.36, 0.24, 0.14) if k_str == "wood" else (Color(0.55, 0.82, 0.96) if k_str == "ice" else Color(0.42, 0.44, 0.48))
							weapon_fx_ref.spawn_debris_burst(hp, planet_up, 6, d_col, 8.5, Vector2(0.14, 0.30))
				elif not (col_o is StaticBody3D and (col_o.name == "LandmarkCollider" or col_o.name == "SettlementPropBody")):
					var dm_a: RefCounted = _get_destruction_manager()
					if dm_a != null:
						var res_a: Dictionary = dm_a.stamp_divot(hp, 0.36, 0.032, 0.06, 0.44, biome_mgr_ref)
						if world_streamer_ref and world_streamer_ref.has_method("apply_immediate_deform_result"):
							world_streamer_ref.apply_immediate_deform_result(res_a)
						if audio_mgr_ref and audio_mgr_ref.has_method("play_melee_hit_sfx"):
							audio_mgr_ref.play_melee_hit_sfx(hp)
						if weapon_fx_ref:
							weapon_fx_ref.spawn_impact_burst(hp, Color(0.65, 0.50, 0.32), 0.26)
							if weapon_fx_ref.has_method("spawn_debris_burst"):
								weapon_fx_ref.spawn_debris_burst(hp + planet_up * 0.12, planet_up, 4, Color(0.28, 0.23, 0.19), 6.5, Vector2(0.08, 0.18))

func _query_camera_aim_point(cfg: Dictionary, planet_up: Vector3) -> Dictionary:
	var max_range: float = float(cfg.get("range", 160.0))
	var chest_pos: Vector3 = global_position + planet_up * 1.35
	var ray_origin: Vector3 = chest_pos
	var ray_dir: Vector3 = facing_dir
	var min_t: float = 0.0

	if not _synthetic_aim_dir.is_zero_approx():
		ray_dir = _synthetic_aim_dir.normalized()
		ray_origin = chest_pos
	else:
		var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
		if cam:
			var center: Vector2 = get_viewport().get_visible_rect().size * 0.5
			ray_origin = cam.project_ray_origin(center)
			ray_dir = cam.project_ray_normal(center).normalized()
			min_t = maxf(0.0, (global_position - ray_origin).dot(ray_dir) + 0.45)

	var aim_point: Vector3 = ray_origin + ray_dir * max_range
	var world := get_world_3d()
	if world and world.direct_space_state:
		var start_p: Vector3 = ray_origin + ray_dir * min_t
		var end_p: Vector3 = ray_origin + ray_dir * max_range
		var q := PhysicsRayQueryParameters3D.create(start_p, end_p, 3)
		q.exclude = [get_rid()]
		var hit: Dictionary = world.direct_space_state.intersect_ray(q)
		if not hit.is_empty():
			aim_point = hit["position"]

	return {
		"aim_point": aim_point,
		"ray_dir": ray_dir,
		"chest_pos": chest_pos,
	}

func _resolve_aim_ray(cfg: Dictionary, planet_up: Vector3) -> Dictionary:
	var aim_info: Dictionary = _query_camera_aim_point(cfg, planet_up)
	var ray_dir: Vector3 = aim_info["ray_dir"]

	# Snap character facing immediately toward the shot direction
	var tang_aim: Vector3 = ray_dir.slide(planet_up)
	if tang_aim.length_squared() > 0.001:
		facing_dir = tang_aim.normalized()
		var r_orth: Vector3 = facing_dir.cross(planet_up).normalized()
		var true_fwd: Vector3 = planet_up.cross(r_orth).normalized()
		global_transform.basis = Basis(r_orth, planet_up, -true_fwd).orthonormalized()

	return aim_info

func _get_structural_damage(cfg: Dictionary) -> float:
	var wkey: String = str(cfg.get("key", ""))
	match wkey:
		"pistol_m1911": return 28.0
		"rifle_ak74": return 26.0
		"shotgun_spas12": return 16.0
		"sniper_l118a1": return 150.0
		"fire_axe": return 60.0
	return clampf(float(cfg.get("damage", 30.0)), 10.0, 160.0)

func _execute_firearm_shot(cfg: Dictionary, planet_up: Vector3) -> void:
	var aim_info: Dictionary = _resolve_aim_ray(cfg, planet_up)
	var aim_point: Vector3 = aim_info["aim_point"]
	var chest_pos: Vector3 = aim_info["chest_pos"]
	var muzzle_pos: Vector3 = get_weapon_muzzle_world_pos()
	if _sniper_hidden or not _synthetic_aim_dir.is_zero_approx() or muzzle_pos.distance_to(chest_pos) > 2.2:
		muzzle_pos = chest_pos + (aim_point - chest_pos).normalized() * 0.65

	var base_dir: Vector3 = (aim_point - muzzle_pos).normalized()
	if base_dir.is_zero_approx():
		base_dir = aim_info["ray_dir"]

	var tracer_col: Color = cfg.get("tracer_color", Color(1.0, 0.85, 0.35))
	if weapon_fx_ref and not _sniper_hidden:
		var flash_scale: float = 1.6 if str(cfg.get("kind", "")) == "projectile" else (1.35 if bool(cfg.get("one_shot_kill", false)) else 1.0)
		weapon_fx_ref.spawn_muzzle_flash(muzzle_pos, base_dir, tracer_col, flash_scale)

	if str(cfg.get("kind", "")) == "projectile":
		if weapon_fx_ref and weapon_fx_ref.has_method("spawn_rocket"):
			var excl_rids: Array[RID] = [get_rid()]
			weapon_fx_ref.spawn_rocket(
				muzzle_pos,
				base_dir,
				float(cfg.get("projectile_speed", 48.0)),
				float(cfg.get("blast_radius", 8.5)),
				float(cfg.get("damage", 9999.0)),
				float(cfg.get("knockback", 26.0)),
				zombie_mgr_ref,
				biome_mgr_ref,
				audio_mgr_ref,
				camera_ref,
				excl_rids,
				npc_mgr_ref
			)
		return

	# Hitscan (Pistol, AK-74, SPAS-12 Shotgun pellets, L118A1 One-Shot Sniper)
	var pellets: int = int(cfg.get("pellets", 1))
	var ads_mult: float = float(cfg.get("ads_spread_mult", 0.5)) if is_aiming else 1.0
	var spread_rad: float = deg_to_rad(float(cfg.get("spread_deg", 0.5)) * ads_mult)
	var max_range: float = float(cfg.get("range", 160.0))
	var one_shot: bool = bool(cfg.get("one_shot_kill", false))
	var dmg: float = float(cfg.get("damage", 35.0))
	var kb: float = float(cfg.get("knockback", 5.0))
	var world := get_world_3d()
	var space_state: PhysicsDirectSpaceState3D = world.direct_space_state if world else null

	var any_hit: bool = false
	var any_kill: bool = false
	var last_impact_pos: Vector3 = muzzle_pos + base_dir * 25.0

	for _pi in range(pellets):
		var shot_dir: Vector3 = base_dir
		if spread_rad > 0.0005 and (_synthetic_aim_dir.is_zero_approx() or pellets > 1):
			var u_ref: Vector3 = Vector3.UP if absf(base_dir.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
			var right_a: Vector3 = base_dir.cross(u_ref).normalized()
			var up_a: Vector3 = right_a.cross(base_dir).normalized()
			var r_ang: float = randf() * TAU
			var r_rad: float = randf() * spread_rad
			shot_dir = (base_dir + (right_a * cos(r_ang) + up_a * sin(r_ang)) * tan(r_rad)).normalized()

		var end_pos: Vector3 = muzzle_pos + shot_dir * minf(max_range, 160.0)
		var hit_pos: Vector3 = end_pos
		if space_state:
			var ray_start: Vector3 = chest_pos if _sniper_hidden else muzzle_pos
			var q := PhysicsRayQueryParameters3D.create(ray_start, ray_start + shot_dir * max_range, 3)
			q.exclude = [get_rid()]
			var hit: Dictionary = space_state.intersect_ray(q)
			if not hit.is_empty():
				hit_pos = hit["position"]
				last_impact_pos = hit_pos
				var col_obj: Object = hit.get("collider")
				if col_obj is ZombieCharacterClass:
					var z := col_obj as ZombieCharacterClass
					if zombie_mgr_ref and zombie_mgr_ref.has_method("apply_projectile_hit"):
						var res: Dictionary = zombie_mgr_ref.apply_projectile_hit(z, hit_pos, shot_dir, dmg, kb, one_shot, true)
						if bool(res.get("hit", false)):
							any_hit = true
							if bool(res.get("killed", false)):
								any_kill = true
					if weapon_fx_ref:
						weapon_fx_ref.spawn_impact_burst(hit_pos, Color(0.95, 0.22, 0.16), 0.28 if one_shot else 0.20)
					if audio_mgr_ref and audio_mgr_ref.has_method("play_bullet_impact_sfx"):
						audio_mgr_ref.play_bullet_impact_sfx(hit_pos, true, false)
				elif col_obj is NPCCharacterClass:
					var npc := col_obj as NPCCharacterClass
					if npc_mgr_ref and npc_mgr_ref.has_method("apply_projectile_hit"):
						var nres: Dictionary = npc_mgr_ref.apply_projectile_hit(npc, hit_pos, shot_dir, dmg, kb, one_shot, true, self)
						if bool(nres.get("hit", false)):
							any_hit = true
							if bool(nres.get("killed", false)):
								any_kill = true
					if weapon_fx_ref:
						weapon_fx_ref.spawn_impact_burst(hit_pos, Color(0.95, 0.22, 0.16), 0.26 if one_shot else 0.19)
					if audio_mgr_ref and audio_mgr_ref.has_method("play_bullet_impact_sfx"):
						audio_mgr_ref.play_bullet_impact_sfx(hit_pos, true, false)
				else:
					if col_obj is RigidBody3D:
						(col_obj as RigidBody3D).apply_central_impulse(shot_dir * kb * 12.0)
					elif col_obj is StaticBody3D:
						var is_metal_hit: bool = false
						if (col_obj.has_meta("building_ref") or col_obj.has_meta("enterable_building_ref") or col_obj.has_meta("settlement_prop_ref")) and world_streamer_ref and world_streamer_ref.get("settlement_manager") != null:
							var struct_dmg: float = _get_structural_damage(cfg)
							var b_hit: Dictionary = world_streamer_ref.settlement_manager.damage_building_hit(col_obj, int(hit.get("shape", 0)), hit_pos, struct_dmg, str(cfg.get("key", "bullet")))
							is_metal_hit = (int(b_hit.get("role", 1)) == 0)
							if bool(b_hit.get("hit", false)):
								if weapon_fx_ref and weapon_fx_ref.has_method("spawn_debris_burst"):
									var h_norm: Vector3 = hit.get("normal", planet_up)
									var dc_s: Color = b_hit.get("debris_color", Color(0.55, 0.50, 0.45))
									weapon_fx_ref.spawn_debris_burst(hit_pos, h_norm, 4 if bool(b_hit.get("broken", false)) else 2, dc_s, 7.0, Vector2(0.08, 0.18))
								if bool(b_hit.get("broken", false)):
									any_hit = true
									if bool(b_hit.get("collapsed", false)):
										any_kill = true
						elif col_obj.name == "VegetationColliders" and (one_shot or pellets > 1) and world_streamer_ref and world_streamer_ref.has_method("destroy_vegetation_at_point"):
							var p_hit: Dictionary = world_streamer_ref.destroy_vegetation_at_point(hit_pos, 2.2)
							if not p_hit.is_empty() and weapon_fx_ref and weapon_fx_ref.has_method("spawn_debris_burst"):
								var ks: String = str(p_hit.get("kind", "wood"))
								var dc := Color(0.36, 0.24, 0.14) if ks == "wood" else (Color(0.55, 0.82, 0.96) if ks == "ice" else Color(0.42, 0.44, 0.48))
								weapon_fx_ref.spawn_debris_burst(hit_pos, planet_up, 5, dc, 9.0, Vector2(0.12, 0.28))
						elif col_obj.name != "LandmarkCollider" and col_obj.name != "SettlementPropBody":
							var dm_g: RefCounted = _get_destruction_manager()
							if dm_g != null:
								if one_shot:
									var res_s: Dictionary = dm_g.stamp_divot(hit_pos, 0.34, 0.022, 0.42, 0.55, biome_mgr_ref)
									if world_streamer_ref and world_streamer_ref.has_method("apply_immediate_deform_result"):
										world_streamer_ref.apply_immediate_deform_result(res_s)
									if weapon_fx_ref and weapon_fx_ref.has_method("spawn_debris_burst"):
										weapon_fx_ref.spawn_debris_burst(hit_pos + planet_up * 0.15, planet_up, 4, Color(0.26, 0.22, 0.18), 7.5, Vector2(0.08, 0.18))
								else:
									dm_g.stamp_divot(hit_pos, 0.28, 0.0, 0.36, 0.42, biome_mgr_ref)
					if weapon_fx_ref:
						weapon_fx_ref.spawn_impact_burst(hit_pos, Color(1.0, 0.78, 0.35), 0.22)
					if audio_mgr_ref and audio_mgr_ref.has_method("play_bullet_impact_sfx"):
						audio_mgr_ref.play_bullet_impact_sfx(hit_pos, false, col_obj is RigidBody3D or col_obj is VehicleBody3D or (col_obj is StaticBody3D and (col_obj.has_meta("building_ref") or col_obj.has_meta("enterable_building_ref"))))

		if weapon_fx_ref and not _sniper_hidden:
			var t_rad: float = 0.032 if one_shot else 0.018
			var t_dur: float = 0.14 if one_shot else 0.08
			weapon_fx_ref.spawn_tracer(muzzle_pos, hit_pos, tracer_col, t_rad, t_dur)

	if not any_hit and npc_mgr_ref and npc_mgr_ref.has_method("notify_player_shot_near"):
		npc_mgr_ref.notify_player_shot_near(last_impact_pos, muzzle_pos)
	if any_hit and hud_ref and hud_ref.has_method("show_hitmarker"):
		hud_ref.show_hitmarker(any_kill)
