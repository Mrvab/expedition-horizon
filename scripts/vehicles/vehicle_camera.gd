class_name VehicleCamera
extends Node3D

## VehicleCamera
## Ultra-smooth, glitch-free multi-mode camera system:
## - Stable Chase Camera with smooth yaw follow & ground clipping prevention
## - Exhilarating Hood / Cockpit Camera firmly anchored to vehicle
## - Scenic Freecam Photo Mode (P) with flying controls and slow-motion
## - 360-degree right-click orbit with auto-recentering
## - Dynamic speed FOV and rock-solid look_at aiming

enum CameraMode {
	CHASE,
	HOOD,
	COCKPIT,
	FREE_PHOTO
}

@export var target_vehicle: Node3D
@export var chase_distance: float = 6.8
@export var chase_height: float = 3.3
@export var follow_smoothness: float = 7.0
@export var rotation_smoothness: float = 5.5

@export var base_fov: float = 72.0
@export var max_fov: float = 88.0

var camera: Camera3D
var current_mode: CameraMode = CameraMode.CHASE

# Orbit control
var orbit_yaw: float = 0.0
var orbit_pitch: float = 0.0
var mouse_orbiting: bool = false
var orbit_reset_timer: float = 0.0

# Third-person on-foot character camera state
var character_cam_dir: Vector3 = Vector3.FORWARD
var character_cam_pitch: float = 0.22
var character_cam_wide: bool = false
var character_cam_stage: int = 0 # 0: Close 3rd, 1: Wide 3rd, 2: 1st-Person Interior
var smoothed_char_height_off: float = 1.32
var recoil_pitch_offset: float = 0.0
var is_ui_modal_open: bool = false
var _walk_cursor_unlocked: bool = false
var _block_combat_mouse_frames: int = 0

# Photo mode freecam
var photo_cam_pos: Vector3
var photo_cam_rot: Vector2 # (pitch, yaw)
var photo_speed: float = 28.0
var is_photo_mouse_captured: bool = false

# Smoothed yaw & orientation targeting
var smoothed_cam_yaw: float = 0.0
var smoothed_look_target: Vector3 = Vector3.ZERO
var smoothed_apex_offset: Vector3 = Vector3.ZERO
var smoothed_drift_apex: Vector3 = Vector3.ZERO
var smoothed_bank: float = 0.0
var smoothed_fwd: Vector3 = Vector3.ZERO
var smoothed_pitch_comp: float = 0.0

# Dynamic camera feedback: road rumble, landing shock & cockpit head
var shake_trauma: float = 0.0
var shake_timer: float = 0.0
var landing_impulse: float = 0.0
var cockpit_head_yaw: float = 0.0
var cockpit_head_pitch: float = 0.0
var cockpit_head_roll: float = 0.0

# Biome manager cache for ground collision
var _biome_manager_ref: RefCounted = null

func _ready() -> void:
	camera = Camera3D.new()
	camera.name = "MainCamera"
	camera.current = true
	camera.fov = base_fov
	camera.near = 0.08
	camera.far = 2600.0
	add_child(camera)

	set_as_top_level(true)
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_sync_mouse_mode()

func _is_walk_mode_active() -> bool:
	return target_vehicle != null and is_instance_valid(target_vehicle) and (target_vehicle.get("is_player_character") == true)

func set_modal_ui_open(open_state: bool) -> void:
	if is_ui_modal_open == open_state:
		return
	is_ui_modal_open = open_state
	if not open_state:
		_walk_cursor_unlocked = false
	_sync_mouse_mode()

func should_block_combat_mouse() -> bool:
	return is_ui_modal_open or _walk_cursor_unlocked or _block_combat_mouse_frames > 0

func _sync_mouse_mode() -> void:
	if current_mode == CameraMode.FREE_PHOTO:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif _is_walk_mode_active() and current_mode == CameraMode.CHASE and not is_ui_modal_open and not _walk_cursor_unlocked:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func set_biome_manager(bm: RefCounted) -> void:
	_biome_manager_ref = bm

func set_target(vehicle: Node3D) -> void:
	if target_vehicle and is_instance_valid(target_vehicle):
		if target_vehicle.has_method("set_sniper_first_person_hidden"):
			target_vehicle.set_sniper_first_person_hidden(false)
		if target_vehicle.has_method("set_first_person_interior_hidden"):
			target_vehicle.set_first_person_interior_hidden(false)
		if target_vehicle.has_signal("vehicle_landed") and target_vehicle.vehicle_landed.is_connected(on_vehicle_landed):
			target_vehicle.vehicle_landed.disconnect(on_vehicle_landed)

	target_vehicle = vehicle
	if target_vehicle:
		if target_vehicle.has_signal("vehicle_landed") and not target_vehicle.vehicle_landed.is_connected(on_vehicle_landed):
			target_vehicle.vehicle_landed.connect(on_vehicle_landed)

		var v_pos: Vector3 = target_vehicle.global_position
		var planet_up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
		var fwd: Vector3 = - target_vehicle.global_transform.basis.z
		var fwd_tangent: Vector3 = (fwd - planet_up * fwd.dot(planet_up)).normalized()
		if fwd_tangent.is_zero_approx():
			var arb = Vector3.FORWARD if absf(planet_up.z) < 0.9 else Vector3.UP
			fwd_tangent = (arb - planet_up * arb.dot(planet_up)).normalized()

		orbit_yaw = 0.0
		orbit_pitch = 0.0
		mouse_orbiting = false

		if target_vehicle.get("is_player_character"):
			_walk_cursor_unlocked = false
			character_cam_dir = fwd_tangent
			character_cam_pitch = 0.22
			smoothed_char_height_off = 1.32
			var char_dist: float = 5.4 if character_cam_wide else 3.8
			var char_h: float = 2.35 if character_cam_wide else 1.85
			var cam_off: Vector3 = - character_cam_dir * char_dist + planet_up * char_h
			global_position = v_pos + cam_off
			smoothed_fwd = character_cam_dir
			smoothed_look_target = v_pos + planet_up * 1.32
			look_at(smoothed_look_target, planet_up)
			_sync_mouse_mode()
			return

		_sync_mouse_mode()

		# Initialize camera position behind vehicle immediately
		var offset: Vector3 = - fwd_tangent * chase_distance + planet_up * chase_height
		global_position = v_pos + offset
		smoothed_fwd = fwd_tangent
		smoothed_pitch_comp = 0.0
		smoothed_look_target = v_pos + fwd_tangent * 7.5 + planet_up * 1.25
		smoothed_apex_offset = Vector3.ZERO
		smoothed_drift_apex = Vector3.ZERO
		smoothed_bank = 0.0
		look_at(smoothed_look_target, planet_up)

func on_vehicle_landed(impact_speed: float, air_time: float) -> void:
	var intensity: float = clampf(impact_speed / 28.0 + air_time * 0.75, 0.2, 1.6)
	landing_impulse = intensity * 0.45
	shake_trauma = minf(shake_trauma + intensity * 0.5, 1.0)

func get_hood_offset() -> Vector3:
	if target_vehicle and "hood_offset" in target_vehicle:
		return target_vehicle.hood_offset
	return Vector3(0, 1.15, -1.0)

func get_cockpit_offset() -> Vector3:
	if target_vehicle and "cockpit_offset" in target_vehicle:
		return target_vehicle.cockpit_offset
	return Vector3(-0.35, 1.25, 0.2)

func _unhandled_input(event: InputEvent) -> void:
	# Camera view toggle (C key): CHASE -> HOOD -> COCKPIT -> CHASE (or Close/Wide on foot)
	if Input.is_action_just_pressed("camera_toggle"):
		if target_vehicle and target_vehicle.get("is_player_character"):
			character_cam_stage = (character_cam_stage + 1) % 3
			character_cam_wide = (character_cam_stage == 1)
			current_mode = CameraMode.CHASE
			return
		if current_mode == CameraMode.CHASE:
			current_mode = CameraMode.HOOD
			_snap_to_hood()
		elif current_mode == CameraMode.HOOD:
			current_mode = CameraMode.COCKPIT
			_snap_to_cockpit()
		elif current_mode == CameraMode.COCKPIT:
			current_mode = CameraMode.CHASE
			_snap_to_chase()

	# Photo mode toggle (P key)
	if Input.is_action_just_pressed("photo_mode"):
		toggle_photo_mode()

	# Photo mode controls (NO RMB REQUIRED)
	if current_mode == CameraMode.FREE_PHOTO:
		# Mouse look without requiring any button press
		if event is InputEventMouseMotion:
			photo_cam_rot.y -= event.relative.x * 0.0032
			photo_cam_rot.x = clampf(photo_cam_rot.x - event.relative.y * 0.0032, -PI * 0.46, PI * 0.46)

		# Zoom FOV with Mouse Wheel
		if event is InputEventMouseButton and event.pressed:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP:
				camera.fov = clampf(camera.fov - 3.0, 18.0, 95.0)
			elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				camera.fov = clampf(camera.fov + 3.0, 18.0, 95.0)

		# Exit photo mode on Escape
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			toggle_photo_mode()

	# Walk-mode cursor unlock (Escape) and click-to-recapture
	if current_mode == CameraMode.CHASE and _is_walk_mode_active() and not is_ui_modal_open:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_walk_cursor_unlocked = not _walk_cursor_unlocked
			_sync_mouse_mode()
			return
		if _walk_cursor_unlocked and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_walk_cursor_unlocked = false
			_block_combat_mouse_frames = 2
			_sync_mouse_mode()
			get_viewport().set_input_as_handled()
			return

	# Mouse camera look: default in Walk Mode (no RMB required), RMB-drag in Vehicle Chase Mode
	if current_mode == CameraMode.CHASE and event is InputEventMouseMotion:
		if _is_walk_mode_active():
			if not is_ui_modal_open and not _walk_cursor_unlocked:
				var is_aiming_now: bool = (target_vehicle.get("is_aiming") == true)
				var is_sniper_now: bool = is_aiming_now and (target_vehicle.get("is_sniper_equipped") == true)
				var sens_scale: float = 0.32 if is_sniper_now else (0.58 if is_aiming_now else 1.0)
				var v_pos: Vector3 = target_vehicle.global_position
				var p_up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
				var cam_dir: Vector3 = character_cam_dir.slide(p_up)
				if cam_dir.length_squared() < 0.001:
					cam_dir = Vector3.FORWARD.slide(p_up)
				character_cam_dir = cam_dir.normalized().rotated(p_up, -event.relative.x * 0.0042 * sens_scale).normalized()
				character_cam_pitch = clampf(character_cam_pitch + event.relative.y * 0.0038 * sens_scale, -0.45, 0.72)
		elif Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			orbit_yaw -= event.relative.x * 0.0035
			orbit_pitch = clampf(orbit_pitch - event.relative.y * 0.0035, -0.45, 0.65)
			mouse_orbiting = true
			orbit_reset_timer = 2.5

func toggle_photo_mode() -> void:
	if current_mode != CameraMode.FREE_PHOTO:
		current_mode = CameraMode.FREE_PHOTO
		photo_cam_pos = camera.global_position
		photo_cam_rot = Vector2(camera.global_rotation.x, camera.global_rotation.y)
		Engine.time_scale = 0.05 # Cinematic slow-motion
		is_photo_mouse_captured = true
		_sync_mouse_mode()
	else:
		current_mode = CameraMode.CHASE
		Engine.time_scale = 1.0
		is_photo_mouse_captured = false
		_sync_mouse_mode()
		_snap_to_chase()

func _snap_to_hood() -> void:
	if not target_vehicle or not is_instance_valid(target_vehicle):
		return
	_sync_mouse_mode()
	var h_off: Vector3 = target_vehicle.global_transform.basis * get_hood_offset()
	global_position = target_vehicle.global_position + h_off
	global_transform.basis = target_vehicle.global_transform.basis.orthonormalized()

func _snap_to_cockpit() -> void:
	if not target_vehicle or not is_instance_valid(target_vehicle):
		return
	_sync_mouse_mode()
	var c_off: Vector3 = target_vehicle.global_transform.basis * get_cockpit_offset()
	global_position = target_vehicle.global_position + c_off
	global_transform.basis = target_vehicle.global_transform.basis.orthonormalized()

func _snap_to_chase() -> void:
	if not target_vehicle or not is_instance_valid(target_vehicle):
		return
	_sync_mouse_mode()
	var v_pos: Vector3 = target_vehicle.global_position
	var planet_up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP

	if target_vehicle.get("is_player_character"):
		var cam_dir: Vector3 = character_cam_dir.slide(planet_up)
		if cam_dir.length_squared() < 0.001:
			cam_dir = (-target_vehicle.global_transform.basis.z).slide(planet_up)
		if cam_dir.length_squared() < 0.001:
			var arb := Vector3.FORWARD if absf(planet_up.z) < 0.9 else Vector3.RIGHT
			cam_dir = arb.slide(planet_up)
		cam_dir = cam_dir.normalized()
		character_cam_dir = cam_dir
		var char_dist: float = 5.4 if character_cam_wide else 3.8
		var char_h: float = 2.35 if character_cam_wide else 1.85
		global_position = v_pos - cam_dir * char_dist + planet_up * char_h
		smoothed_look_target = v_pos + planet_up * 1.32
		look_at(smoothed_look_target, planet_up)
		return

	var fwd: Vector3 = - target_vehicle.global_transform.basis.z
	var fwd_tangent: Vector3 = (fwd - planet_up * fwd.dot(planet_up)).normalized()
	if fwd_tangent.is_zero_approx():
		var arb = Vector3.FORWARD if absf(planet_up.z) < 0.9 else Vector3.UP
		fwd_tangent = (arb - planet_up * arb.dot(planet_up)).normalized()

	var offset: Vector3 = - fwd_tangent * chase_distance + planet_up * chase_height
	global_position = v_pos + offset
	smoothed_fwd = fwd_tangent
	smoothed_pitch_comp = 0.0
	smoothed_look_target = v_pos + fwd_tangent * 7.5 + planet_up * 1.25
	smoothed_apex_offset = Vector3.ZERO
	smoothed_drift_apex = Vector3.ZERO
	smoothed_bank = 0.0
	look_at(smoothed_look_target, planet_up)

func _process(delta: float) -> void:
	if _block_combat_mouse_frames > 0:
		_block_combat_mouse_frames -= 1
	match current_mode:
		CameraMode.CHASE:
			_process_chase_camera(delta)
		CameraMode.HOOD:
			_process_hood_camera(delta)
		CameraMode.COCKPIT:
			_process_cockpit_camera(delta)
		CameraMode.FREE_PHOTO:
			_process_photo_camera(delta)

func _process_chase_camera(delta: float) -> void:
	if not target_vehicle or not is_instance_valid(target_vehicle):
		return

	if target_vehicle.get("is_player_character"):
		_process_character_camera(delta)
		return

	var v_pos: Vector3 = target_vehicle.global_position
	var planet_up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
	shake_timer += delta

	# Check vehicle upright orientation relative to planet surface normal
	var up_dot: float = target_vehicle.global_transform.basis.y.dot(planet_up)
	var is_upright: bool = (up_dot > 0.40)
	var fwd_vel: float = target_vehicle.get("current_forward_vel") if "current_forward_vel" in target_vehicle else 0.0

	# Smoothly track vehicle forward direction tangent to sphere
	var fwd: Vector3 = - target_vehicle.global_transform.basis.z
	var fwd_tangent: Vector3 = (fwd - planet_up * fwd.dot(planet_up)).normalized()
	if fwd_tangent.is_zero_approx():
		var arb = Vector3.FORWARD if absf(planet_up.z) < 0.9 else Vector3.UP
		fwd_tangent = (arb - planet_up * arb.dot(planet_up)).normalized()
	var right_tangent: Vector3 = planet_up.cross(fwd_tangent).normalized()

	# Re-center mouse orbit after timer
	if mouse_orbiting:
		orbit_reset_timer -= delta
		if orbit_reset_timer <= 0.0:
			orbit_yaw = move_toward(orbit_yaw, 0.0, 2.5 * delta)
			orbit_pitch = move_toward(orbit_pitch, 0.0, 2.5 * delta)
			if absf(orbit_yaw) < 0.01 and absf(orbit_pitch) < 0.01:
				mouse_orbiting = false

	# Dynamic speed & surface adjustments
	var speed_ratio: float = 0.0
	if target_vehicle.get("speed_kmh") != null and target_vehicle.get("top_speed_kmh") != null:
		speed_ratio = clampf(target_vehicle.speed_kmh / target_vehicle.top_speed_kmh, 0.0, 1.0)

	var boost_mult: float = 0.55 if target_vehicle.get("is_boosting") else 0.0
	var dynamic_chase_height: float = lerpf(chase_height, chase_height + 0.45, speed_ratio)
	var dynamic_chase_dist: float = lerpf(chase_distance, chase_distance + 0.65 + boost_mult, speed_ratio)

	# Landing impulse dips camera slightly down then recovers smoothly
	if landing_impulse > 0.001:
		dynamic_chase_height -= landing_impulse * 0.35
		landing_impulse = move_toward(landing_impulse, 0.0, 3.5 * delta)

	# Surface roughness feedback (Mud, Gravel, Rock scree create micro-vibration)
	var surf_id: int = target_vehicle.get("current_track_surface") if "current_track_surface" in target_vehicle else 1
	var roughness: float = 0.32 if surf_id == 2 else (0.24 if surf_id == 0 else (0.18 if surf_id == 1 else 0.06))
	if not target_vehicle.get("is_in_air"):
		var speed_shake: float = speed_ratio * roughness * 0.28
		shake_trauma = maxf(shake_trauma, speed_shake)

	# Position calculation relative to planet surface tangent
	var offset: Vector3 = - fwd_tangent * dynamic_chase_dist + planet_up * dynamic_chase_height
	if absf(orbit_yaw) > 0.001:
		offset = offset.rotated(planet_up, orbit_yaw)
	if absf(orbit_pitch) > 0.001:
		offset = offset.rotated(right_tangent, orbit_pitch)
	var desired_cam_pos: Vector3 = v_pos + offset

	# Ground clearance check to prevent ground clipping on hills and valleys
	var ground_r: float = _get_terrain_ground_height(desired_cam_pos.x, desired_cam_pos.z)
	var cam_r: float = desired_cam_pos.length()
	if cam_r < ground_r + 1.2:
		desired_cam_pos = desired_cam_pos.normalized() * (ground_r + 1.2)

	# Frame-rate independent smooth camera position
	var pos_blend: float = 1.0 - exp(-follow_smoothness * delta)
	global_position = global_position.lerp(desired_cam_pos, pos_blend)

	# Dynamic Look-ahead aiming: project target ahead along vehicle travel path
	var look_ahead_dist: float = 5.0
	var target_pitch_comp: float = clampf(-fwd.dot(planet_up) * 1.2, -0.3, 0.5)
	smoothed_pitch_comp = move_toward(smoothed_pitch_comp, target_pitch_comp, 1.5 * delta)

	if smoothed_fwd.is_zero_approx():
		smoothed_fwd = fwd_tangent
	else:
		smoothed_fwd = smoothed_fwd.lerp(fwd_tangent, clampf(6.0 * delta, 0.0, 1.0)).normalized()

	# Oversteer / Drift Anticipation: when vehicle is sliding sideways, look gently into velocity vector
	var target_drift: Vector3 = Vector3.ZERO
	var right_vec: Vector3 = target_vehicle.global_transform.basis.x

	if target_vehicle and "linear_velocity" in target_vehicle and target_vehicle.get("is_drifting"):
		var lin_v: Vector3 = target_vehicle.linear_velocity
		var tangent_v: Vector3 = lin_v - planet_up * lin_v.dot(planet_up)
		if tangent_v.length() > 3.0:
			var vel_norm: Vector3 = tangent_v.normalized()
			var drift_side: float = vel_norm.dot(right_vec)
			target_drift = right_vec * (drift_side * 1.8)

	smoothed_drift_apex = smoothed_drift_apex.lerp(target_drift, 1.0 - exp(-4.5 * delta))
	var cam_up: Vector3 = planet_up

	var look_ahead_weight: float = clampf(fwd_vel / 14.0, 0.0, 1.0) if is_upright else 0.0
	var raw_look_target: Vector3
	if mouse_orbiting or absf(orbit_yaw) > 0.05 or not is_upright or look_ahead_weight < 0.05:
		raw_look_target = v_pos + planet_up * 1.30
	else:
		raw_look_target = v_pos + smoothed_fwd * (look_ahead_dist * look_ahead_weight) + smoothed_drift_apex * look_ahead_weight + planet_up * (1.30 + smoothed_pitch_comp * look_ahead_weight)

	if smoothed_look_target.is_zero_approx() or not is_upright:
		smoothed_look_target = raw_look_target
	else:
		var look_rate: float = 14.0 if (mouse_orbiting or absf(orbit_yaw) > 0.05) else 8.0
		smoothed_look_target = smoothed_look_target.lerp(raw_look_target, 1.0 - exp(-look_rate * delta))

	var dir_to_target: Vector3 = (smoothed_look_target - global_position).normalized()
	if not dir_to_target.is_zero_approx():
		if absf(dir_to_target.dot(cam_up)) > 0.98:
			dir_to_target = (dir_to_target - cam_up * (dir_to_target.dot(cam_up) * 0.1)).normalized()
		var target_basis: Basis = Basis.looking_at(dir_to_target, cam_up)
		var q_from: Quaternion = global_transform.basis.get_rotation_quaternion()
		var q_to: Quaternion = target_basis.get_rotation_quaternion()
		var rot_angle: float = q_from.angle_to(q_to)
		if rot_angle > 0.0001:
			var slerp_rate: float = 24.0 if not is_upright else (16.0 if mouse_orbiting else 7.0)
			var slerp_factor: float = 1.0 - exp(-slerp_rate * delta)
			if not mouse_orbiting and is_upright:
				var max_rot_step: float = minf(3.0 * delta, deg_to_rad(4.5))
				var step_angle: float = rot_angle * slerp_factor
				if step_angle > max_rot_step:
					slerp_factor = max_rot_step / rot_angle
			var q_new: Quaternion = q_from.slerp(q_to, slerp_factor)
			global_transform.basis = Basis(q_new).orthonormalized()

	# Dynamic terrain vibration / impact shake
	if shake_trauma > 0.001:
		var shake_x: float = sin(shake_timer * 31.0) * cos(shake_timer * 17.0) * shake_trauma * 0.042
		var shake_y: float = cos(shake_timer * 27.0) * sin(shake_timer * 19.0) * shake_trauma * 0.038
		global_position += global_transform.basis * Vector3(shake_x, shake_y, 0.0)
		shake_trauma = move_toward(shake_trauma, 0.0, 0.9 * delta)

	# Dynamic speed FOV
	var target_fov: float = lerpf(base_fov, max_fov + (6.0 if target_vehicle.get("is_boosting") else 0.0), speed_ratio)
	camera.fov = lerpf(camera.fov, target_fov, 4.0 * delta)

func add_recoil_kick(amount: float) -> void:
	recoil_pitch_offset = clampf(recoil_pitch_offset + amount * 0.06, 0.0, 0.16)
	shake_trauma = minf(shake_trauma + amount * 0.35, 0.75)

func get_aim_pitch_rad() -> float:
	return -character_cam_pitch + recoil_pitch_offset

func _process_character_camera(delta: float) -> void:
	var v_pos: Vector3 = target_vehicle.get_global_transform_interpolated().origin if target_vehicle.is_inside_tree() else target_vehicle.global_position
	var planet_up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
	shake_timer += delta
	recoil_pitch_offset = move_toward(recoil_pitch_offset, 0.0, 0.45 * delta)

	var cam_dir: Vector3 = character_cam_dir.slide(planet_up)
	if cam_dir.length_squared() < 0.001:
		var fallback := -target_vehicle.global_transform.basis.z
		cam_dir = fallback.slide(planet_up)
		if cam_dir.length_squared() < 0.001:
			var arb := Vector3.FORWARD if absf(planet_up.z) < 0.9 else Vector3.RIGHT
			cam_dir = arb.slide(planet_up)
	cam_dir = cam_dir.normalized()
	character_cam_dir = cam_dir

	var is_aiming: bool = (target_vehicle.get("is_aiming") == true)
	var is_sniper_scope: bool = is_aiming and (target_vehicle.get("is_sniper_equipped") == true)
	var is_low_pose: bool = (target_vehicle.get("is_sliding") == true) or (target_vehicle.get("is_crouching") == true)
	var w_cfg: Dictionary = target_vehicle.get_equipped_weapon_config() if target_vehicle.has_method("get_equipped_weapon_config") else {}

	var ads_h: float = float(w_cfg.get("ads_height_off", 1.50))
	var ads_dist: float = float(w_cfg.get("ads_dist", 1.24))
	var ads_shoulder: float = float(w_cfg.get("ads_shoulder_shift", 0.40))
	var ads_fov: float = float(w_cfg.get("ads_fov", 42.0))

	var inside_bldg: bool = false
	if target_vehicle != null and target_vehicle.get("world_streamer_ref") != null:
		var ws_c = target_vehicle.world_streamer_ref
		if ws_c != null and ws_c.get("settlement_manager") != null:
			inside_bldg = ws_c.settlement_manager.is_point_inside_building_interior(target_vehicle.global_position + planet_up * 0.9, 0.35)
	var is_fp_interior: bool = (character_cam_stage == 2) and (not is_sniper_scope)

	var target_h_off: float = (1.02 if is_low_pose else 1.56) if is_fp_interior else ((0.98 if is_low_pose else ads_h) if is_aiming else (0.88 if is_low_pose else 1.48))
	smoothed_char_height_off = lerpf(smoothed_char_height_off, target_h_off, 1.0 - exp(-12.0 * delta))

	if landing_impulse > 0.001:
		landing_impulse = move_toward(landing_impulse, 0.0, 4.2 * delta)
	var land_dip: float = landing_impulse * 0.24

	var right_tan: Vector3 = cam_dir.cross(planet_up).normalized()
	var base_dist: float = 0.0 if is_fp_interior else (1.05 if is_sniper_scope else (ads_dist if is_aiming else (5.4 if character_cam_wide else 3.8)))
	var shoulder_shift: float = 0.0 if (is_sniper_scope or is_fp_interior) else (ads_shoulder if is_aiming else 0.70)
	if inside_bldg and not is_fp_interior and not is_sniper_scope:
		base_dist = minf(base_dist, 1.85 if not character_cam_wide else 2.25)
		shoulder_shift = minf(shoulder_shift, 0.36)
	var eff_pitch: float = clampf(character_cam_pitch - recoil_pitch_offset, -0.82 if is_fp_interior else -0.45, 0.82 if is_fp_interior else 0.72)
	var view_dir: Vector3 = (cam_dir * cos(eff_pitch) - planet_up * sin(eff_pitch)).normalized()
	var pivot: Vector3 = v_pos + planet_up * (smoothed_char_height_off - land_dip * 0.5) + right_tan * shoulder_shift
	var desired_cam_pos: Vector3 = pivot - view_dir * base_dist

	# Spring-arm collision guard against structures/vehicles/terrain
	if is_inside_tree() and not is_sniper_scope and not is_fp_interior:
		var world := get_world_3d()
		if world and world.direct_space_state:
			var q := PhysicsRayQueryParameters3D.create(pivot, desired_cam_pos, 1)
			if target_vehicle is CollisionObject3D:
				q.exclude = [(target_vehicle as CollisionObject3D).get_rid()]
			var hit: Dictionary = world.direct_space_state.intersect_ray(q)
			if not hit.is_empty():
				var hit_pos: Vector3 = hit["position"]
				var safe_dist: float = maxf(0.45, pivot.distance_to(hit_pos) - 0.14)
				desired_cam_pos = pivot - view_dir * safe_dist

	# Prevent terrain clipping
	var ground_r: float
	if _biome_manager_ref and _biome_manager_ref.has_method("get_height_3d"):
		var pr: float = _biome_manager_ref.PLANET_RADIUS if "PLANET_RADIUS" in _biome_manager_ref else 3000.0
		ground_r = pr + _biome_manager_ref.get_height_3d(desired_cam_pos.normalized())
	else:
		ground_r = _get_terrain_ground_height(desired_cam_pos.x, desired_cam_pos.z)
	if desired_cam_pos.length() < ground_r + 0.65:
		desired_cam_pos = desired_cam_pos.normalized() * (ground_r + 0.65)

	var pos_blend: float = 1.0 - exp(- (24.0 if is_aiming else 14.0) * delta)
	global_position = global_position.lerp(desired_cam_pos, pos_blend)

	var desired_look: Vector3 = pivot + view_dir * 20.0
	if smoothed_look_target.is_zero_approx() or is_sniper_scope:
		smoothed_look_target = desired_look
	else:
		smoothed_look_target = smoothed_look_target.lerp(desired_look, 1.0 - exp(-22.0 * delta))

	var dir_to_target: Vector3 = (smoothed_look_target - global_position).normalized()
	if not dir_to_target.is_zero_approx() and absf(dir_to_target.dot(planet_up)) < 0.98:
		var target_basis: Basis = Basis.looking_at(dir_to_target, planet_up)
		var q_from: Quaternion = global_transform.basis.get_rotation_quaternion()
		var q_to: Quaternion = target_basis.get_rotation_quaternion()
		global_transform.basis = Basis(q_from.slerp(q_to, 1.0 - exp(- (24.0 if is_aiming else 15.0) * delta))).orthonormalized()

	var is_dash: bool = target_vehicle.get("is_dashing") == true
	var is_slide: bool = target_vehicle.get("is_sliding") == true
	var is_sprint: bool = target_vehicle.get("is_sprinting") == true
	var target_fov: float = 22.0 if is_sniper_scope else (ads_fov if is_aiming else (80.0 if is_dash else (77.0 if is_slide else (74.5 if is_sprint else 68.0))))
	var fov_rate: float = 16.0 if is_aiming else (9.0 if (is_dash or is_slide) else 6.0)
	camera.fov = lerpf(camera.fov, target_fov, clampf(fov_rate * delta, 0.0, 1.0))

	if target_vehicle.has_method("set_sniper_first_person_hidden"):
		target_vehicle.set_sniper_first_person_hidden(is_sniper_scope and camera.fov < 36.0)
	if target_vehicle.has_method("set_first_person_interior_hidden"):
		target_vehicle.set_first_person_interior_hidden(character_cam_stage == 2 and not is_sniper_scope)

func _process_hood_camera(delta: float) -> void:
	if not target_vehicle or not is_instance_valid(target_vehicle):
		return

	shake_timer += delta
	var speed_ratio: float = 0.0
	if target_vehicle.get("speed_kmh") != null and target_vehicle.get("top_speed_kmh") != null:
		speed_ratio = clampf(target_vehicle.speed_kmh / target_vehicle.top_speed_kmh, 0.0, 1.0)

	var hood_off: Vector3 = target_vehicle.global_transform.basis * get_hood_offset()
	# High-speed aerodynamic road vibration
	var hood_vib: Vector3 = Vector3(
		sin(shake_timer * 36.0) * 0.005,
		cos(shake_timer * 29.0) * 0.004,
		0.0
	) * speed_ratio
	global_position = target_vehicle.global_position + hood_off + target_vehicle.global_transform.basis * hood_vib
	global_transform.basis = target_vehicle.global_transform.basis.orthonormalized()

	var target_fov: float = base_fov + 8.0 * speed_ratio + (6.0 if target_vehicle.get("is_boosting") else 0.0)
	camera.fov = lerpf(camera.fov, target_fov, 4.0 * delta)

func _process_cockpit_camera(delta: float) -> void:
	if not target_vehicle or not is_instance_valid(target_vehicle):
		return

	shake_timer += delta
	var speed_ratio: float = 0.0
	if target_vehicle.get("speed_kmh") != null and target_vehicle.get("top_speed_kmh") != null:
		speed_ratio = clampf(target_vehicle.speed_kmh / target_vehicle.top_speed_kmh, 0.0, 1.0)

	# Driver Glance into Apex: when turning, driver looks into corner apex
	var steer_in: float = target_vehicle.get("current_steer") if "current_steer" in target_vehicle else 0.0
	var target_head_yaw: float = - steer_in * 0.30
	cockpit_head_yaw = lerpf(cockpit_head_yaw, target_head_yaw, clampf(7.0 * delta, 0.0, 1.0))

	# G-Force Head Sway & Tilt
	var local_v: Vector3 = target_vehicle.global_transform.basis.inverse() * target_vehicle.linear_velocity
	var target_head_roll: float = clampf(-local_v.x * 0.006, -0.06, 0.06)
	cockpit_head_roll = lerpf(cockpit_head_roll, target_head_roll, clampf(6.0 * delta, 0.0, 1.0))

	var cockpit_off: Vector3 = target_vehicle.global_transform.basis * get_cockpit_offset()
	var head_vib: Vector3 = Vector3(
		sin(shake_timer * 32.0) * 0.006,
		cos(shake_timer * 28.0) * 0.005,
		0.0
	) * speed_ratio

	global_position = target_vehicle.global_position + cockpit_off + target_vehicle.global_transform.basis * head_vib

	# Combine vehicle orientation with driver head rotation
	var head_rot: Basis = Basis(Vector3.UP, cockpit_head_yaw) * Basis(Vector3.FORWARD, cockpit_head_roll)
	global_transform.basis = (target_vehicle.global_transform.basis * head_rot).orthonormalized()

	var target_fov: float = base_fov + 5.0 * speed_ratio + (4.0 if target_vehicle.get("is_boosting") else 0.0)
	camera.fov = lerpf(camera.fov, target_fov, 4.0 * delta)

func _process_photo_camera(delta: float) -> void:
	var real_delta: float = delta / maxf(Engine.time_scale, 0.001)

	var move_input: Vector3 = Vector3.ZERO
	if Input.is_key_pressed(KEY_W): move_input -= camera.global_transform.basis.z
	if Input.is_key_pressed(KEY_S): move_input += camera.global_transform.basis.z
	if Input.is_key_pressed(KEY_A): move_input -= camera.global_transform.basis.x
	if Input.is_key_pressed(KEY_D): move_input += camera.global_transform.basis.x
	if Input.is_key_pressed(KEY_E): move_input += Vector3.UP
	if Input.is_key_pressed(KEY_Q): move_input -= Vector3.UP

	var boost: float = 2.5 if Input.is_key_pressed(KEY_SHIFT) else 1.0
	photo_cam_pos += move_input.normalized() * photo_speed * boost * real_delta
	global_position = photo_cam_pos

	var rot_basis: Basis = Basis(Vector3.UP, photo_cam_rot.y) * Basis(Vector3.RIGHT, photo_cam_rot.x)
	global_transform.basis = rot_basis.orthonormalized()

func _get_terrain_ground_height(x: float, z: float) -> float:
	if not _biome_manager_ref and is_inside_tree():
		var tree = get_tree()
		if tree and tree.root:
			var ws = tree.root.find_child("WorldStreamer", true, false)
			if ws and ws.get("biome_manager"):
				_biome_manager_ref = ws.biome_manager
	if _biome_manager_ref:
		if _biome_manager_ref.has_method("get_height_3d"):
			var p: Vector3 = Vector3(x, 0.0, z)
			if target_vehicle and is_instance_valid(target_vehicle):
				p = global_position
			var dir: Vector3 = p.normalized() if p.length_squared() > 1.0 else Vector3.UP
			var planet_r: float = _biome_manager_ref.PLANET_RADIUS if "PLANET_RADIUS" in _biome_manager_ref else 450.0
			return planet_r + _biome_manager_ref.get_height_3d(dir)
		elif _biome_manager_ref.has_method("get_height"):
			return _biome_manager_ref.get_height(x, z)
	return 450.0
