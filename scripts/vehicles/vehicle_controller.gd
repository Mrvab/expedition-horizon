class_name VehicleController
extends VehicleBody3D

## VehicleController
## High-performance, responsive arcade-simulation vehicle controller.
##
## Architecture:
## - Dedicated Input Abstraction (VehicleInput) with rate-limited keyboard smoothing & gamepad support
## - State Machine for Acceleration, Braking, Standstill, and Reverse transitions (Zero jitter)
## - Speed-sensitive Ackermann steering (agile at low speeds, rock-solid at high speeds)
## - Physics-based Dynamic Weight Transfer & Surface Friction modulation
## - Physical Anti-Roll Sway Bar & Aerodynamic Downforce/Drag
## - Comprehensive Telemetry Diagnostics overlay (F3)
## - Fully compatible with World Streamer, Track Network, Winch, Audio, and HUD

enum DriveType {
	RWD,
	FWD,
	AWD_4X4
}

enum DriveState {
	FORWARD,
	BRAKING,
	STOPPED,
	REVERSE
}

const VehicleInputClass = preload("res://scripts/vehicles/vehicle_input.gd")
const VehicleTelemetryClass = preload("res://scripts/vehicles/vehicle_telemetry.gd")

const SURFACE_NAMES: Dictionary = {
	0: "Muddy Rainforest Trail",
	1: "Compacted Gravel Road",
	2: "Rocky Mountain Pass",
	3: "Glacial Ice Highway",
	4: "Paved Highway Asphalt"
}

# ==============================================================================
# EXPORT PARAMETERS & TUNING
# ==============================================================================

@export_group("Vehicle Identity")
@export var vehicle_name: String = "Expedition Vehicle"
@export var drive_type: DriveType = DriveType.AWD_4X4

@export_group("Powertrain")
## Maximum engine propulsion force in Newtons. Negative force drives forward in Godot.
@export var max_engine_force: float = 8800.0
## Top designed vehicle speed in km/h.
@export var top_speed_kmh: float = 160.0
## Boost multiplier when holding Shift.
@export var boost_multiplier: float = 1.6
## Aerodynamic air drag coefficient (N per (m/s)^2).
@export var air_drag_coefficient: float = 0.55
## Rolling resistance force in Newtons when coasting.
@export var rolling_resistance: float = 120.0
## Reverse propulsion force ratio relative to forward power.
@export var reverse_force_ratio: float = 0.65

@export_group("Braking & Reverse")
## Maximum mechanical service brake torque/force in Newtons.
@export var max_brake_force: float = 450.0
## Front brake bias ratio (0.65 = 65% front, 35% rear). Stabilizes vehicle under braking.
@export var brake_bias_front: float = 0.65
## Handbrake locking force multiplier on rear wheels.
@export var handbrake_force_mult: float = 2.4
## Rear tire friction multiplier when handbrake is engaged (enables controllable drifting).
@export var handbrake_rear_friction_mult: float = 0.45

@export_group("Steering & Handling")
## Maximum steering angle at 0 km/h in radians (0.58 rad ~ 33.2 degrees).
@export var max_steer_angle: float = 0.58
## Wheel steering speed in radians per second.
@export var steer_speed: float = 14.0
## Half-speed in km/h where maximum steer angle is reduced by 50% for high-speed stability.
@export var steer_speed_falloff_kmh: float = 90.0
## Minimum allowable steer angle at extreme top speed in radians (~6.3 degrees).
@export var min_high_speed_steer_angle: float = 0.11
## Ackermann steering geometry blend factor (1.0 = true Ackermann, 0.0 = parallel).
@export var ackermann_factor: float = 0.85
## Caster self-centering return speed multiplier when steering input is released.
@export var caster_return_speed: float = 12.0

@export_group("Tire Traction & Dynamics")
## Nominal base wheel friction coefficient (mu) tuned for responsive Forza-style handling.
@export var base_wheel_friction: float = 1.38
## Landing slip grace duration in seconds (prevents instant direction snap on jump touchdown).
@export var landing_slip_duration: float = 0.45
## Minimum lateral dynamic friction ratio during high-speed slides.
@export var sliding_friction_ratio: float = 0.60
## Dynamic weight transfer sensitivity (shifts normal load front/rear during accel/braking).
@export var weight_transfer_sensitivity: float = 0.22
## Sideslip angle threshold in radians (~7.5 degrees) where natural drift scoring begins.
@export var slip_angle_threshold: float = 0.13

@export_group("Stability & Aerodynamics")
## Anti-roll bar (sway bar) stiffness in Nm/m of suspension differential.
@export var anti_roll_stiffness: float = 6500.0
## Aerodynamic downforce coefficient (N per (m/s)^2). Pushes car into road at high speed.
@export var downforce_coefficient: float = 1.35
## Yaw stability damping coefficient (Nm per rad/s) to prevent uncontrolled spins.
@export var yaw_stability_damping: float = 900.0
## In-air auto-leveling torque strength in Nm.
@export var in_air_leveling_strength: float = 3800.0

@export_group("Center of Mass")
## Custom center of mass offset. Lowered Y keeps car planted without flipping.
@export var custom_center_of_mass: Vector3 = Vector3(0.0, -0.16, 0.04)

@export_group("Gears & RPM")
@export var gear_ratios: Array[float] = [3.8, 2.4, 1.6, 1.1, 0.85]
@export var reverse_ratio: float = 3.2
@export var idle_rpm: float = 900.0
@export var max_rpm: float = 6500.0

@export_group("Camera Anchors")
@export var cockpit_offset: Vector3 = Vector3(-0.4, 1.35, 0.15)
@export var hood_offset: Vector3 = Vector3(0.0, 1.15, -1.1)

@export_group("Wheel Nodes")
@export var front_left_wheel: VehicleWheel3D
@export var front_right_wheel: VehicleWheel3D
@export var rear_left_wheel: VehicleWheel3D
@export var rear_right_wheel: VehicleWheel3D

@export_group("Visuals & Particles")
@export var headlights_container: Node3D
@export var brake_lights_container: Node3D
@export var wheel_dust_particles: Array[CPUParticles3D] = []
@export var boost_flame_particles: Array[CPUParticles3D] = []
@export var launch_smoke_particles: Array[CPUParticles3D] = []

# ==============================================================================
# RUNTIME STATE & SUB-COMPONENTS
# ==============================================================================

var input_handler: VehicleInputClass
var telemetry_overlay: VehicleTelemetryClass
var biome_mgr_ref: RefCounted = null
var world_streamer_ref: Node = null
var _prev_wheel_pos: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _prev_grass_wheel_pos: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _prev_grass_chassis_pos: Vector3 = Vector3.ZERO
var _wheel_spin_accum: float = 0.0

# Vehicle kinematic state
var current_drive_state: DriveState = DriveState.STOPPED
var current_drive_state_name: String = "STOPPED"
var speed_kmh: float = 0.0
var current_forward_vel: float = 0.0
var current_lateral_vel: float = 0.0
var current_steer: float = 0.0
var input_steer: float = 0.0
var current_slip_angle: float = 0.0
var current_applied_force: float = 0.0
var current_brake_val: float = 0.0
var current_brake_ratio: float = 0.0
var is_service_braking: bool = false
var is_handbraking: bool = false
var current_downforce: float = 0.0
var current_anti_roll_torque: float = 0.0
var scrape_intensity: float = 0.0
var _prev_physics_vel: Vector3 = Vector3.ZERO
var _crash_sfx_cooldown: float = 0.0

var current_gear: int = 1 # 0 = Reverse, 1..N = Forward
var current_rpm: float = 900.0
var engine_load: float = 0.0
var is_drifting: bool = false
var is_boosting: bool = false
var is_in_air: bool = false
var is_in_water: bool = false
var headlights_active: bool = true

# Wheelbase & Track width dimensions
var vehicle_wheelbase: float = 2.8
var vehicle_track_width: float = 2.0
var standstill_brake_timer: float = 0.0

# Road surface & Track queries
var current_track_surface: int = 1 # 0=Mud, 1=Gravel, 2=Rocky, 3=Ice
var current_surface_name: String = "Compacted Gravel"
var current_route_name: String = ""
var is_on_track: bool = false
var surface_friction_factor: float = 1.0
var _last_biome_query_pos: Vector2 = Vector2(999999, 999999)
var _cached_offroad_weights: Dictionary = {}
var _cached_offroad_desert: float = 0.0
var _last_track_query_pos: Vector3 = Vector3(999999, 999999, 999999)
var _cached_track_s_surf: Dictionary = {}
var _last_tire_surf_pos: Vector3 = Vector3(999999, 999999, 999999)
var _cached_tire_is_paved: bool = false

# Standstill smoke state
var was_standstill: bool = true

# Progressive Lateral Slip, Skid & Landing Dynamics
var landing_slip_timer: float = 0.0
var landing_slip_severity: float = 0.0
var is_wheel_spinning: bool = false
var launch_wheelspin_timer: float = 0.0
var is_skidding: bool = false

# Stunts & Drift scoring
var air_time: float = 0.0
var air_launch_pos: Vector3 = Vector3.ZERO
var was_in_air: bool = false
var drift_score: float = 0.0
var drift_multiplier: float = 1.0

# Accumulation
var mud_accumulation: float = 0.0
var snow_accumulation: float = 0.0

# Anti-Stuck & Crawler Drive Assist
var stuck_timer: float = 0.0
var is_crawler_active: bool = false

# ==============================================================================
# SIGNALS
# ==============================================================================

signal stats_updated(speed: float, rpm: float, gear: int, is_drift: bool)
signal drift_scored(score: int, multiplier: float)
signal track_status_changed(on_track: bool, route_name: String, surface_name: String, surface_id: int)
signal vehicle_landed(impact_speed: float, air_time: float)
signal vehicle_crashed(impact_speed_ms: float, world_pos: Vector3)

# ==============================================================================
# INITIALIZATION
# ==============================================================================

func _ready() -> void:
	# Configure center of mass to prevent tipping and provide planted handling
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = custom_center_of_mass
	contact_monitor = true
	max_contacts_reported = 4

	# Initialize input abstraction
	input_handler = VehicleInputClass.new()

	# Attach telemetry diagnostics overlay
	telemetry_overlay = VehicleTelemetryClass.new()
	telemetry_overlay.name = "TelemetryOverlay"
	add_child(telemetry_overlay)
	telemetry_overlay.set_vehicle(self)

	# Calculate geometry dimensions from wheel positions
	_calculate_wheel_geometry()

	_update_headlights_state()
	_update_brake_lights(false)

func _calculate_wheel_geometry() -> void:
	if front_left_wheel and rear_left_wheel:
		vehicle_wheelbase = maxf(0.8, absf(front_left_wheel.position.z - rear_left_wheel.position.z))
	if front_left_wheel and front_right_wheel:
		vehicle_track_width = maxf(0.8, absf(front_right_wheel.position.x - front_left_wheel.position.x))

# ==============================================================================
# MAIN PHYSICS LOOP (TICK RATE INDEPENDENT)
# ==============================================================================

func _physics_process(delta: float) -> void:
	# 1. Update Kinematics & Coordinates
	var local_v: Vector3 = transform.basis.inverse() * linear_velocity
	current_forward_vel = - local_v.z
	current_lateral_vel = local_v.x
	speed_kmh = linear_velocity.length() * 3.6

	# Decrement landing slip timer
	if landing_slip_timer > 0.0:
		landing_slip_timer = maxf(0.0, landing_slip_timer - delta)
	_update_collision_telemetry(delta)

	# 2. Check Ground Contact & Environmental Queries
	_check_ground_contact()
	_update_track_surface(delta)
	_update_water_and_accumulation(delta)
	_update_stunts_and_drifting(delta)

	# 3. Process Input
	input_handler.update(delta, speed_kmh)
	_handle_actions()

	# 4. Steering & Kinematics (Speed-sensitive Ackermann)
	_update_steering(delta)

	# 5. Powertrain, Brakes, and Drive State Machine
	_update_powertrain_and_brakes(delta)

	# 6. Physical Stability & Aerodynamics (Anti-Roll Bar & Downforce)
	_update_stability_and_aerodynamics(delta)

	# 7. In-Air Controls & Rollover Safety
	_update_air_controls(delta)
	_check_rollover(delta)

	# 8. Visual FX & Planetary Tire Ground Displacement
	_update_tire_ground_displacement(delta)
	_update_surface_effects()
	_update_boost_and_exhaust_fx(delta)

	# 9. Emit HUD & Audio Signals
	stats_updated.emit(speed_kmh, current_rpm, current_gear, is_drifting)

func set_biome_manager(bm: RefCounted) -> void:
	biome_mgr_ref = bm

func set_world_streamer(ws: Node) -> void:
	world_streamer_ref = ws

func reset_tire_track_history() -> void:
	for i in range(4):
		_prev_wheel_pos[i] = Vector3.ZERO
		_prev_grass_wheel_pos[i] = Vector3.ZERO
	_prev_grass_chassis_pos = Vector3.ZERO

func _update_collision_telemetry(delta: float) -> void:
	if _crash_sfx_cooldown > 0.0:
		_crash_sfx_cooldown = maxf(0.0, _crash_sfx_cooldown - delta)
	var contact_cnt: int = get_contact_count()
	var dv_mag: float = (linear_velocity - _prev_physics_vel).length()
	if contact_cnt > 0 and speed_kmh > 6.0:
		scrape_intensity = clampf(speed_kmh / 65.0, 0.08, 1.0)
	else:
		scrape_intensity = move_toward(scrape_intensity, 0.0, delta * 5.5)
	if contact_cnt > 0 and dv_mag >= 4.2 and _crash_sfx_cooldown <= 0.0:
		_crash_sfx_cooldown = 0.28
		vehicle_crashed.emit(dv_mag, global_position)
		var pre_speed_kmh: float = maxf(speed_kmh, _prev_physics_vel.length() * 3.6)
		var fwd_hit: Vector3 = global_position + (-global_transform.basis.z) * 1.65
		var smashed_light_only: bool = false
		var hit_heavy_structure: bool = false
		var sm = world_streamer_ref.settlement_manager if (world_streamer_ref and is_instance_valid(world_streamer_ref) and world_streamer_ref.get("settlement_manager") != null) else null
		for c_body in get_colliding_bodies():
			if not (c_body is StaticBody3D):
				continue
			if c_body.has_meta("building_ref") or c_body.has_meta("enterable_building_ref") or c_body.has_meta("settlement_prop_ref") or c_body.has_meta("settlement_prop_batch") or c_body.has_meta("buildable_module_ref"):
				if sm:
					var imp_res: Dictionary = sm.apply_vehicle_impact(fwd_hit, pre_speed_kmh, dv_mag)
					if int(imp_res.get("light_props_smashed", 0)) > 0 and not (c_body.has_meta("building_ref") or c_body.has_meta("enterable_building_ref")):
						smashed_light_only = true
					elif c_body.has_meta("building_ref") or c_body.has_meta("enterable_building_ref"):
						hit_heavy_structure = true
				break
			elif c_body.name == "VegetationColliders" and world_streamer_ref and world_streamer_ref.has_method("destroy_vegetation_in_radius"):
				var veg_hit: Array = world_streamer_ref.destroy_vegetation_in_radius(fwd_hit, 2.35)
				if not veg_hit.is_empty():
					smashed_light_only = true
				break
		# Preserve forward momentum when plowing through light street props or saplings/trees at speed
		if smashed_light_only and not hit_heavy_structure and pre_speed_kmh >= 24.0:
			var p_up_v: Vector3 = global_position.normalized() if global_position.length_squared() > 1.0 else Vector3.UP
			var kept_v: Vector3 = _prev_physics_vel.slide(p_up_v) * 0.78
			linear_velocity = Vector3(kept_v.x, linear_velocity.y, kept_v.z) if p_up_v.y > 0.9 else kept_v + p_up_v * linear_velocity.dot(p_up_v)
		if dv_mag >= 11.0:
			_stamp_impact_dent(global_position, clampf(dv_mag * 0.09, 0.85, 1.55), clampf(dv_mag * 0.010, 0.04, 0.13))
	_prev_physics_vel = linear_velocity

func _get_destruction_manager() -> RefCounted:
	if biome_mgr_ref and "destruction_manager" in biome_mgr_ref:
		return biome_mgr_ref.destruction_manager
	return null

func _update_tire_ground_displacement(delta: float) -> void:
	if speed_kmh < 0.5 and not is_wheel_spinning and not is_handbraking:
		return
	var dm: RefCounted = _get_destruction_manager()
	if dm == null:
		return

	_wheel_spin_accum += delta
	var spin_tick: bool = false
	if _wheel_spin_accum >= 0.08:
		_wheel_spin_accum = 0.0
		spin_tick = true

	var softness: float = 0.38
	match current_track_surface:
		0: softness = 0.62  # Rainforest soil & damp loam
		3: softness = 0.50  # Glacial snowfield
		2: softness = 0.12  # Hard rocky mountain scree (skid marks only, minimal vertex sink)
		_: softness = 0.38  # Packed foothills grass & dry canyon ground

	var wheels: Array = [front_left_wheel, front_right_wheel, rear_left_wheel, rear_right_wheel]
	for i in range(4):
		var w := wheels[i] as VehicleWheel3D
		if w == null or not w.is_in_contact():
			_prev_wheel_pos[i] = Vector3.ZERO
			continue

		var cp: Vector3 = w.get_contact_point()
		var prev: Vector3 = _prev_wheel_pos[i]
		if prev == Vector3.ZERO or prev.distance_to(cp) > 6.0:
			_prev_wheel_pos[i] = cp
			continue

		var moved: float = prev.distance_to(cp)
		var is_rear: bool = (i >= 2)
		var burning_out: bool = is_wheel_spinning and is_rear and spin_tick
		if moved < 0.42 and not burning_out:
			continue

		var skid_info: float = clampf(w.get_skidinfo(), 0.0, 1.0)
		var slip_boost: float = clampf((1.0 - skid_info) * 1.4, 0.0, 1.0)
		if is_drifting or (is_handbraking and is_rear) or (is_wheel_spinning and is_rear):
			slip_boost = maxf(slip_boost, 0.72)
		elif is_service_braking and speed_kmh > 20.0:
			slip_boost = maxf(slip_boost, 0.48)

		var depth_m: float = lerpf(0.004, 0.052, slip_boost) * softness
		var berm_m: float = lerpf(0.002, 0.016, slip_boost) * softness
		var skid_str: float = lerpf(0.14, 0.68, slip_boost)
		var churn_str: float = clampf(0.18 + slip_boost * 0.48, 0.0, 0.72) * clampf(softness * 1.25, 0.18, 0.85)
		if biome_mgr_ref and biome_mgr_ref.has_method("get_settlement_surface_at_dir"):
			if cp.distance_squared_to(_last_tire_surf_pos) > 2.25:
				_last_tire_surf_pos = cp
				var s_surf: Dictionary = biome_mgr_ref.get_settlement_surface_at_dir(cp.normalized())
				_cached_tire_is_paved = bool(s_surf.get("paved", false)) or (bool(s_surf.get("in_settlement", false)) and str(s_surf.get("zone", "")) in ["road", "plaza", "sidewalk", "park_path"])
			if _cached_tire_is_paved:
				depth_m = 0.0
				berm_m = 0.0
				churn_str *= 0.25

		var stamp_from: Vector3 = prev if moved >= 0.12 else (cp - (-global_transform.basis.z) * 0.35)
		dm.stamp_tire_segment(stamp_from, cp, 0.27, depth_m, berm_m, skid_str, churn_str, biome_mgr_ref)
		_prev_wheel_pos[i] = cp

		if not _cached_tire_is_paved and world_streamer_ref and world_streamer_ref.has_method("stamp_grass_trail"):
			var g_prev: Vector3 = _prev_grass_wheel_pos[i]
			if g_prev == Vector3.ZERO or g_prev.distance_squared_to(cp) > 36.0:
				_prev_grass_wheel_pos[i] = cp
			elif g_prev.distance_squared_to(cp) >= 0.38 * 0.38 or burning_out:
				var heavy_slide: bool = is_drifting or (is_handbraking and is_rear) or (is_wheel_spinning and is_rear) or slip_boost >= 0.60
				var g_hw: float = 0.50 if heavy_slide else 0.38
				var g_tr: float = 1.00 if heavy_slide else 0.95
				var g_w: float = 0.55 if heavy_slide else 0.32
				var g_from: Vector3 = g_prev if g_prev.distance_to(cp) >= 0.12 else (cp - (-global_transform.basis.z) * 0.35)
				world_streamer_ref.stamp_grass_trail(g_from, cp, g_hw, g_tr, g_w)
				_prev_grass_wheel_pos[i] = cp

	# Gentle undercarriage grass brush between tire ruts when cruising off-road
	if not is_in_air and not _cached_tire_is_paved and world_streamer_ref and world_streamer_ref.has_method("stamp_grass_trail"):
		if _prev_grass_chassis_pos == Vector3.ZERO or _prev_grass_chassis_pos.distance_squared_to(global_position) > 36.0:
			_prev_grass_chassis_pos = global_position
		elif _prev_grass_chassis_pos.distance_squared_to(global_position) >= 0.58 * 0.58:
			world_streamer_ref.stamp_grass_trail(_prev_grass_chassis_pos, global_position, 0.62, 0.44, 0.04)
			_prev_grass_chassis_pos = global_position

func _stamp_impact_dent(impact_pos: Vector3, rad_m: float, depth_m: float) -> void:
	var dm: RefCounted = _get_destruction_manager()
	if dm == null:
		return
	var p_up: Vector3 = impact_pos.normalized() if impact_pos.length_squared() > 1.0 else Vector3.UP
	var ground_r: float = biome_mgr_ref.PLANET_RADIUS + biome_mgr_ref.get_height_3d(p_up) if ("PLANET_RADIUS" in biome_mgr_ref and biome_mgr_ref.has_method("get_height_3d")) else impact_pos.length()
	var g_pos: Vector3 = p_up * ground_r
	var res: Dictionary = dm.stamp_divot(g_pos, rad_m, depth_m, 0.14, 0.55, biome_mgr_ref)
	if world_streamer_ref and is_instance_valid(world_streamer_ref):
		if world_streamer_ref.has_method("apply_immediate_deform_result"):
			world_streamer_ref.apply_immediate_deform_result(res)
		if world_streamer_ref.has_method("destroy_vegetation_in_radius"):
			world_streamer_ref.destroy_vegetation_in_radius(g_pos, rad_m * 0.85)

func set_synthetic_input(p_throttle: float, p_brake: float, p_steer: float, p_handbrake: float = 0.0, p_boost: bool = false) -> void:
	if not input_handler:
		input_handler = VehicleInputClass.new()
	input_handler.set_synthetic(p_throttle, p_brake, p_steer, p_handbrake, p_boost)

func clear_synthetic_input() -> void:
	if input_handler:
		input_handler.clear_synthetic()

## Backward-compatibility wrapper for legacy test scripts
func _handle_input(delta: float) -> void:
	if not input_handler:
		input_handler = VehicleInputClass.new()
	var local_v: Vector3 = transform.basis.inverse() * linear_velocity
	current_forward_vel = - local_v.z
	current_lateral_vel = local_v.x
	speed_kmh = linear_velocity.length() * 3.6
	if current_steer != 0.0 and absf(input_handler.steer) < 0.01:
		input_handler.steer = current_steer / maxf(0.001, max_steer_angle)
	_update_stunts_and_drifting(delta)
	_update_steering(delta)
	_update_powertrain_and_brakes(delta)

## Backward-compatibility wrapper for legacy test scripts
func _apply_drive_forces(force: float, brake_val: float, is_handbrake: bool) -> void:
	_apply_wheel_forces(force, brake_val, is_handbrake)

# ==============================================================================
# ACTION TOGGLES & HOTKEYS
# ==============================================================================

func _handle_actions() -> void:
	if input_handler.headlights_just_pressed:
		_toggle_headlights()

	if input_handler.reset_just_pressed:
		reset_vehicle_upright()

	if input_handler.telemetry_just_pressed and telemetry_overlay:
		telemetry_overlay.toggle_overlay()

# ==============================================================================
# STEERING & ACKERMANN KINEMATICS
# ==============================================================================

func _update_steering(delta: float) -> void:
	input_steer = input_handler.steer

	# 1. Non-linear speed-sensitive steering angle limit
	# Prevents high-speed rollover and spinout while retaining maximum low-speed agility
	var speed_ratio: float = absf(current_forward_vel) / (steer_speed_falloff_kmh / 3.6)
	var t: float = clampf(1.0 - 1.0 / (1.0 + pow(speed_ratio, 1.8)), 0.0, 1.0)
	var dynamic_max_steer: float = lerpf(max_steer_angle, min_high_speed_steer_angle, t)

	# 2. Caster self-aligning torque centering
	# When steering input is released, wheels naturally snap back to center faster at speed
	var current_steer_rate: float = steer_speed
	if absf(input_steer) < 0.02 and current_forward_vel > 2.0:
		var caster_mult: float = clampf(current_forward_vel / 15.0, 0.0, 2.5)
		current_steer_rate = steer_speed * (1.0 + caster_mult)

	var target_steer: float = input_steer * dynamic_max_steer
	if landing_slip_timer > 0.0:
		# Touchdown slip grace period: damp immediate steering bite so existing momentum carries the landing
		var landing_factor: float = clampf(landing_slip_timer / maxf(0.001, landing_slip_duration), 0.0, 1.0)
		target_steer = lerpf(target_steer, target_steer * 0.35, landing_factor * landing_slip_severity)
	current_steer = move_toward(current_steer, target_steer, current_steer_rate * delta)

	# 3. True Ackermann Geometry
	# Inner wheel turns tighter than outer wheel based on wheelbase and track width
	# Scale Ackermann factor down at high speed so inner wheel doesn't scrub or diverge excessively
	var dynamic_ackermann: float = ackermann_factor / (1.0 + speed_ratio * 0.8)
	var steer_fl: float = current_steer
	var steer_fr: float = current_steer

	if absf(current_steer) > 0.005:
		var turn_r: float = vehicle_wheelbase / maxf(0.001, tan(absf(current_steer)))
		var inner_denom: float = maxf(0.4, turn_r - vehicle_track_width * 0.5)
		var outer_denom: float = turn_r + vehicle_track_width * 0.5

		var inner_ang: float = atan(vehicle_wheelbase / inner_denom)
		var outer_ang: float = atan(vehicle_wheelbase / outer_denom)

		# Blend with parallel steering
		inner_ang = lerpf(absf(current_steer), inner_ang, dynamic_ackermann)
		outer_ang = lerpf(absf(current_steer), outer_ang, dynamic_ackermann)

		if current_steer > 0.0: # Turning Left in Godot
			steer_fl = inner_ang
			steer_fr = outer_ang
		else: # Turning Right in Godot
			steer_fl = - outer_ang
			steer_fr = - inner_ang

	if front_left_wheel:
		front_left_wheel.steering = steer_fl
	if front_right_wheel:
		front_right_wheel.steering = steer_fr

# ==============================================================================
# POWERTRAIN, BRAKES & DRIVE STATE MACHINE
# ==============================================================================

func _update_powertrain_and_brakes(delta: float) -> void:
	var throttle_in: float = input_handler.throttle
	var brake_in: float = input_handler.brake
	var handbrake_in: float = input_handler.handbrake
	is_boosting = input_handler.boost
	engine_load = maxf(throttle_in, brake_in)

	var force: float = 0.0
	var brake_val: float = 0.0
	var applied_max_force: float = max_engine_force * (boost_multiplier if is_boosting else 1.0)

	# 1. Intelligent Anti-Stuck & Low-Speed Crawler Assist
	var throttle_active: bool = (throttle_in > 0.25 or brake_in > 0.25)
	if throttle_active and speed_kmh < 2.5 and not is_in_air:
		stuck_timer += delta
	else:
		stuck_timer = maxf(0.0, stuck_timer - delta * 2.5)

	# Launch Wheelspin & Burnout:
	# Full throttle at low speeds produces realistic wheelspin and tire smoke before hooking up
	if speed_kmh < 18.0 and throttle_in > 0.75 and not is_in_air:
		launch_wheelspin_timer = minf(launch_wheelspin_timer + delta, 0.7)
		is_wheel_spinning = true
	else:
		launch_wheelspin_timer = maxf(0.0, launch_wheelspin_timer - delta * 2.5)
		is_wheel_spinning = (launch_wheelspin_timer > 0.05)

	is_crawler_active = (stuck_timer > 0.45)
	if is_crawler_active:
		applied_max_force *= 2.2 # 4WD Low-Range torque amplification

	# 2. Drive State Machine: FORWARD, BRAKING, STOPPED, REVERSE
	# Eliminates low-speed jerky oscillations between braking and reverse
	var fwd_vel: float = current_forward_vel

	if fwd_vel > 0.35:
		# Vehicle is moving forward
		if brake_in > 0.02:
			current_drive_state = DriveState.BRAKING
			current_drive_state_name = "BRAKING"
			force = 0.0
			brake_val = brake_in * max_brake_force
		elif throttle_in > 0.02:
			current_drive_state = DriveState.FORWARD
			current_drive_state_name = "FORWARD"
			if current_gear == 0:
				current_gear = 1
			var gear_ratio: float = gear_ratios[clampi(current_gear - 1, 0, gear_ratios.size() - 1)]
			var speed_torque_curve: float = clampf(1.15 - (speed_kmh / top_speed_kmh) * 0.65, 0.3, 1.15)
			# Negative force propels vehicle forward (-Z) in Godot
			force = - throttle_in * applied_max_force * (gear_ratio / 3.0) * speed_torque_curve
			brake_val = 0.0
		else:
			# Coasting in forward motion
			current_drive_state = DriveState.FORWARD
			current_drive_state_name = "COASTING"
			force = 0.0
			# Rolling resistance & mild engine braking
			brake_val = rolling_resistance * 0.05

	elif fwd_vel < -0.35:
		# Vehicle is moving in reverse
		if throttle_in > 0.02:
			# User pressed Forward while reversing -> Service Brake to stop!
			current_drive_state = DriveState.BRAKING
			current_drive_state_name = "BRAKING"
			force = 0.0
			brake_val = throttle_in * max_brake_force
		elif brake_in > 0.02:
			current_drive_state = DriveState.REVERSE
			current_drive_state_name = "REVERSE"
			current_gear = 0
			var rev_torque_curve: float = clampf(1.0 - (speed_kmh / (top_speed_kmh * 0.45)), 0.3, 1.0)
			# Positive force propels vehicle backward (+Z) in Godot
			force = brake_in * applied_max_force * reverse_force_ratio * rev_torque_curve
			brake_val = 0.0
		else:
			current_drive_state = DriveState.REVERSE
			current_drive_state_name = "COAST_REV"
			force = 0.0
			brake_val = rolling_resistance * 0.05

	else:
		# Vehicle is virtually at a standstill (|fwd_vel| <= 0.35 m/s)
		if throttle_in > 0.02:
			standstill_brake_timer = 0.0
			current_drive_state = DriveState.FORWARD
			current_drive_state_name = "FORWARD"
			current_gear = 1
			force = - throttle_in * applied_max_force * (gear_ratios[0] / 3.0)
			brake_val = 0.0
		elif brake_in > 0.02:
			# Hold full service brake until deliberate reverse threshold is met
			standstill_brake_timer += delta
			if standstill_brake_timer > 0.25:
				current_drive_state = DriveState.REVERSE
				current_drive_state_name = "REVERSE"
				current_gear = 0
				force = brake_in * applied_max_force * reverse_force_ratio
				brake_val = 0.0
			else:
				current_drive_state = DriveState.STOPPED
				current_drive_state_name = "STOPPED"
				force = 0.0
				brake_val = max_brake_force * 0.95
		else:
			standstill_brake_timer = 0.0
			current_drive_state = DriveState.STOPPED
			current_drive_state_name = "STOPPED"
			force = 0.0
			brake_val = 35.0 # Gentle hill-holder to prevent creeping

	# 3. Handbrake Override
	var is_handbrake: bool = (handbrake_in > 0.1)
	if is_handbrake:
		brake_val = max_brake_force * handbrake_force_mult

	current_applied_force = force
	current_brake_val = brake_val
	is_handbraking = is_handbrake
	is_service_braking = (not is_handbrake and brake_val > max_brake_force * 0.12)
	current_brake_ratio = clampf(brake_val / maxf(max_brake_force, 1.0), 0.0, 1.5)

	# 4. Distribute Forces to Wheels with Front Brake Bias & Dynamic Weight Transfer
	_apply_wheel_forces(force, brake_val, is_handbrake)

	# 5. Update Transmission RPM & Gears
	_update_transmission(delta)

func _apply_wheel_forces(force: float, brake_val: float, is_handbrake: bool) -> void:
	var front_force: float = 0.0
	var rear_force: float = 0.0

	match drive_type:
		DriveType.AWD_4X4:
			front_force = force * 0.45
			rear_force = force * 0.55
		DriveType.RWD:
			rear_force = force
		DriveType.FWD:
			front_force = force

	# Dynamic weight transfer:
	# Accelerating shifts weight rearward (+rear grip, -front grip)
	# Braking shifts weight forward (+front grip, -rear grip)
	var front_load_mult: float = 1.0
	var rear_load_mult: float = 1.0

	var fwd_v: float = current_forward_vel
	if absf(fwd_v) < 0.01 and not linear_velocity.is_zero_approx():
		fwd_v = - transform.basis.z.dot(linear_velocity)

	if brake_val > 5.0 and fwd_v > 1.0:
		var brake_ratio: float = clampf(brake_val / max_brake_force, 0.0, 1.0)
		front_load_mult += brake_ratio * weight_transfer_sensitivity
		rear_load_mult -= brake_ratio * weight_transfer_sensitivity * 0.7
	elif force < -100.0:
		var accel_ratio: float = clampf(absf(force) / max_engine_force, 0.0, 1.0)
		rear_load_mult += accel_ratio * weight_transfer_sensitivity
		front_load_mult -= accel_ratio * weight_transfer_sensitivity * 0.5

	var traction_mult: float = 1.0
	if is_in_water:
		traction_mult *= 1.20
	if is_crawler_active:
		traction_mult *= 1.25

	var effective_friction: float = base_wheel_friction * surface_friction_factor * traction_mult

	# 1. Dynamic Progressive Lateral Slip Curve (Forza Horizon style dynamic breakaway)
	# Compute body sideslip angle to distinguish between front turn-in and rear breakaway
	var abs_fwd: float = maxf(0.8, absf(current_forward_vel))
	var body_sideslip: float = atan2(current_lateral_vel, abs_fwd)

	# Counter-steering into a slide reduces the effective front slip angle,
	# preserving front tire grip to catch and steer through drifts.
	var front_slip_angle: float = absf(body_sideslip - current_steer)
	var rear_slip_angle: float = absf(body_sideslip)

	var front_slip_ratio: float = clampf(front_slip_angle / 0.24, 0.0, 1.0)
	var rear_slip_ratio: float = clampf(rear_slip_angle / 0.18, 0.0, 1.0)

	var front_dynamic_slip: float = lerpf(1.0, sliding_friction_ratio, pow(front_slip_ratio, 1.5))
	var rear_dynamic_slip: float = lerpf(1.0, sliding_friction_ratio * 0.88, pow(rear_slip_ratio, 1.5))

	# 2. Landing Shock Grace Period: tires slip laterally on touchdown, carrying momentum without snapping
	var landing_factor: float = clampf(landing_slip_timer / maxf(0.001, landing_slip_duration), 0.0, 1.0)
	var landing_fric_mult: float = lerpf(1.0, 0.22, landing_factor * landing_slip_severity)

	# 3. Launch Wheelspin Burnout: spinning drive wheels slide under full initial launch torque
	var burnout_mult: float = 0.65 if is_wheel_spinning else 1.0

	# Service Brake Bias (e.g. 65% front, 35% rear) ensures stable straight-line braking
	var front_brake: float = brake_val * brake_bias_front if not is_handbrake else 0.0
	var rear_brake: float = brake_val * (1.0 - brake_bias_front) if not is_handbrake else (max_brake_force * handbrake_force_mult)

	var front_friction: float = effective_friction * front_load_mult * front_dynamic_slip * landing_fric_mult
	var rear_friction: float = effective_friction * rear_load_mult * rear_dynamic_slip * landing_fric_mult * burnout_mult * (handbrake_rear_friction_mult if is_handbrake else 1.0)

	# Apply to Front Wheels
	if front_left_wheel:
		front_left_wheel.engine_force = front_force
		front_left_wheel.brake = front_brake
		front_left_wheel.wheel_friction_slip = front_friction
	if front_right_wheel:
		front_right_wheel.engine_force = front_force
		front_right_wheel.brake = front_brake
		front_right_wheel.wheel_friction_slip = front_friction

	# Apply to Rear Wheels
	if rear_left_wheel:
		rear_left_wheel.engine_force = rear_force
		rear_left_wheel.brake = rear_brake
		rear_left_wheel.wheel_friction_slip = rear_friction
	if rear_right_wheel:
		rear_right_wheel.engine_force = rear_force
		rear_right_wheel.brake = rear_brake
		rear_right_wheel.wheel_friction_slip = rear_friction

	var active_braking: bool = (current_drive_state == DriveState.BRAKING) or is_handbrake or (current_gear == 0) or (current_drive_state == DriveState.STOPPED and input_handler != null and input_handler.brake > 0.05)
	_update_brake_lights(active_braking)

# ==============================================================================
# PHYSICAL STABILITY, AERODYNAMICS & ANTI-ROLL BAR
# ==============================================================================

func _update_stability_and_aerodynamics(delta: float) -> void:
	var forward_speed_ms: float = maxf(0.0, current_forward_vel)

	if not is_in_air:
		# 1. Physical Anti-Roll Bar (Sway Bar)
		# Calculates relative suspension compression difference between left and right wheels
		# using wheel contact points, and applies a restorative roll torque around local Z axis.
		var roll_torque_total: float = 0.0

		if front_left_wheel and front_right_wheel:
			if front_left_wheel.is_in_contact() and front_right_wheel.is_in_contact():
				var left_travel: float = (front_left_wheel.global_position - front_left_wheel.get_contact_point()).length()
				var right_travel: float = (front_right_wheel.global_position - front_right_wheel.get_contact_point()).length()
				# When left wheel compresses more (e.g. bump on left, or rightward roll),
				# left_travel is shorter than right_travel. diff > 0.
				# A positive Z torque pushes the left side down and right side up to restore level.
				var diff: float = clampf(left_travel - right_travel, -0.25, 0.25)
				roll_torque_total += diff * anti_roll_stiffness

		if rear_left_wheel and rear_right_wheel:
			if rear_left_wheel.is_in_contact() and rear_right_wheel.is_in_contact():
				var left_travel: float = (rear_left_wheel.global_position - rear_left_wheel.get_contact_point()).length()
				var right_travel: float = (rear_right_wheel.global_position - rear_right_wheel.get_contact_point()).length()
				var diff: float = clampf(left_travel - right_travel, -0.25, 0.25)
				roll_torque_total += diff * anti_roll_stiffness

		current_anti_roll_torque = roll_torque_total
		if absf(roll_torque_total) > 1.0:
			apply_torque(transform.basis.z * roll_torque_total)

		# 2. Aerodynamic Downforce: F_df = C_df * v^2
		# Pushes vehicle firmly into the ground at speed, increasing tire normal force
		current_downforce = downforce_coefficient * forward_speed_ms * forward_speed_ms
		current_downforce = clampf(current_downforce, 0.0, mass * 9.806 * 1.5)
		if current_downforce > 5.0:
			apply_central_force(-transform.basis.y * current_downforce)

		# 3. Aerodynamic Air Drag: F_drag = C_drag * v^2
		# Naturally tapers acceleration near top speed
		if forward_speed_ms > 1.0:
			var drag_force: float = air_drag_coefficient * forward_speed_ms * forward_speed_ms
			apply_central_force(transform.basis.z * drag_force)

		# 4. Subtle Yaw Damping (Electronic Stability Control)
		# Smooths out extreme high-speed yaw oscillations without artificial clamping
		var local_ang_v: Vector3 = transform.basis.inverse() * angular_velocity
		var yaw_rate: float = local_ang_v.y
		if absf(yaw_rate) > 0.05 and speed_kmh > 30.0:
			var damping_torque: float = - yaw_rate * yaw_stability_damping
			apply_torque(transform.basis.y * damping_torque)

		# 5. Anti-Rollover Leveling
		# Softly right the vehicle only if rolled severely past ~49 degrees (up_dot < 0.65)
		var local_up: Vector3 = _get_local_up()
		var up_dot: float = transform.basis.y.dot(local_up)
		if up_dot < 0.65:
			var righting_axis: Vector3 = transform.basis.y.cross(local_up)
			apply_torque(righting_axis * mass * 12.0)

	else:
		# In-Air Flight Auto-Leveling
		# Smoothly aligns vehicle upright relative to planet surface normal
		var local_up: Vector3 = _get_local_up()
		var righting: Vector3 = transform.basis.y.cross(local_up)
		apply_torque(righting * in_air_leveling_strength)
		# Dampen spinning while airborne
		var local_ang: Vector3 = transform.basis.inverse() * angular_velocity
		apply_torque(-transform.basis.z * local_ang.z * mass * 4.0)

func _update_air_controls(delta: float) -> void:
	if not is_in_air:
		return
	var pitch_in: float = input_handler.brake - input_handler.throttle
	var yaw_in: float = input_handler.steer
	if absf(pitch_in) > 0.05:
		angular_velocity += transform.basis.x * (pitch_in * 1.6 * delta)
	if absf(yaw_in) > 0.05:
		angular_velocity += transform.basis.y * (yaw_in * 0.85 * delta)

func _get_local_up() -> Vector3:
	if biome_mgr_ref and "PLANET_RADIUS" in biome_mgr_ref:
		var cur_pos: Vector3 = global_position if is_inside_tree() else position
		if cur_pos.length_squared() > 1.0:
			return cur_pos.normalized()
	return Vector3.UP

func _check_rollover(delta: float) -> void:
	var local_up: Vector3 = _get_local_up()
	var up_dot: float = transform.basis.y.dot(local_up)
	if up_dot < -0.3 and linear_velocity.length() < 2.0:
		angular_velocity = angular_velocity.move_toward(Vector3.ZERO, 5.0 * delta)

# ==============================================================================
# VEHICLE TRANSMISSION & RPM SIMULATION
# ==============================================================================

func _update_transmission(delta: float) -> void:
	var fwd_v: float = current_forward_vel
	if fwd_v == 0.0 and linear_velocity.length_squared() > 0.01:
		fwd_v = - transform.basis.z.normalized().dot(linear_velocity)
	var forward_speed: float = maxf(0.0, fwd_v) * 3.6

	if current_gear > 0:
		var upshift_speed: float = (float(current_gear) / float(gear_ratios.size())) * top_speed_kmh * 0.85
		var downshift_speed: float = (float(current_gear - 1) / float(gear_ratios.size())) * top_speed_kmh * 0.65

		if forward_speed > upshift_speed and current_gear < gear_ratios.size():
			current_gear += 1
		elif forward_speed < downshift_speed and current_gear > 1:
			current_gear -= 1

		var ratio: float = gear_ratios[clampi(current_gear - 1, 0, gear_ratios.size() - 1)]
		var target_rpm: float = idle_rpm
		if engine_load > 0.05:
			target_rpm = idle_rpm + (forward_speed * ratio * 36.0)
			if is_boosting:
				target_rpm *= 1.25
		else:
			target_rpm = idle_rpm + (forward_speed * 8.5)
			target_rpm = minf(target_rpm, 2000.0)

		current_rpm = move_toward(current_rpm, clampf(target_rpm, idle_rpm, max_rpm), 4500.0 * delta)
	else:
		var target_rpm: float = idle_rpm
		if engine_load > 0.05:
			target_rpm = idle_rpm + (speed_kmh * reverse_ratio * 35.0)
		else:
			target_rpm = idle_rpm + (speed_kmh * 8.0)
			target_rpm = minf(target_rpm, 1800.0)
		current_rpm = move_toward(current_rpm, clampf(target_rpm, idle_rpm, max_rpm), 4500.0 * delta)

# ==============================================================================
# GROUND CONTACT & STUNTS
# ==============================================================================

func _check_ground_contact() -> void:
	var in_contact: int = 0
	if front_left_wheel and front_left_wheel.is_in_contact(): in_contact += 1
	if front_right_wheel and front_right_wheel.is_in_contact(): in_contact += 1
	if rear_left_wheel and rear_left_wheel.is_in_contact(): in_contact += 1
	if rear_right_wheel and rear_right_wheel.is_in_contact(): in_contact += 1

	var was_in_air_prev: bool = is_in_air
	is_in_air = (in_contact == 0)

	# Landing Touchdown bounce, slip grace period, and dust
	if was_in_air_prev and not is_in_air:
		var local_up: Vector3 = _get_local_up()
		var impact_speed: float = absf(linear_velocity.dot(local_up))
		landing_slip_severity = clampf(impact_speed / 8.0 + air_time * 0.45, 0.4, 1.25)
		landing_slip_timer = landing_slip_duration * clampf(landing_slip_severity, 0.5, 1.0)
		for p in wheel_dust_particles:
			if is_instance_valid(p):
				p.restart()
				p.emitting = true

func _update_stunts_and_drifting(delta: float) -> void:
	# 1. Jump & Air Time
	if is_in_air:
		if not was_in_air:
			air_launch_pos = global_position
			air_time = 0.0
			was_in_air = true
		air_time += delta
	else:
		if was_in_air:
			was_in_air = false
			if air_time > 0.18:
				vehicle_landed.emit(speed_kmh, air_time)
				if air_time > 0.75 and speed_kmh > 30.0:
					_stamp_impact_dent(global_position, clampf(air_time * 1.15, 0.85, 1.5), clampf(air_time * 0.075, 0.04, 0.12))
			air_time = 0.0

	# 2. Dynamic Slip Angle & Natural Slide Detection
	if absf(current_forward_vel) > 1.2:
		current_slip_angle = atan2(current_lateral_vel, absf(current_forward_vel))
	else:
		current_slip_angle = 0.0

	var lat_speed: float = absf(current_lateral_vel)
	var natural_slide: bool = (absf(current_slip_angle) > slip_angle_threshold and speed_kmh > 14.0 and not is_in_air)
	is_skidding = natural_slide or (lat_speed > 1.35 and speed_kmh > 12.0) or is_wheel_spinning or (landing_slip_timer > 0.05 and speed_kmh > 10.0)
	is_drifting = natural_slide or (input_handler.handbrake > 0.1 and speed_kmh > 12.0) or (lat_speed > 2.0 and speed_kmh > 16.0)

	if is_drifting and speed_kmh > 18.0:
		drift_score += speed_kmh * delta * 14.0
		drift_multiplier = minf(drift_multiplier + delta * 0.4, 4.0)
		drift_scored.emit(int(drift_score), drift_multiplier)
	elif drift_score > 40.0:
		drift_score = 0.0
		drift_multiplier = 1.0
		drift_scored.emit(0, 1.0)

# ==============================================================================
# ENVIRONMENT, TRACK SURFACES & WATER FORDING
# ==============================================================================

func _update_track_surface(delta: float) -> void:
	if not biome_mgr_ref:
		return

	var cur_pos: Vector3 = global_position if is_inside_tree() else position
	var old_surf_name: String = current_surface_name
	var on_road_surface: bool = false
	var route_label: String = ""

	if cur_pos.distance_squared_to(_last_track_query_pos) > 4.0:
		_last_track_query_pos = cur_pos
		var cur_dir: Vector3 = cur_pos.normalized() if cur_pos.length_squared() > 1.0 else Vector3.UP
		if biome_mgr_ref.has_method("get_settlement_surface_at_dir"):
			_cached_track_s_surf = biome_mgr_ref.get_settlement_surface_at_dir(cur_dir)
		else:
			_cached_track_s_surf = {}
		if not bool(_cached_track_s_surf.get("paved", false)):
			if biome_mgr_ref.has_method("get_biome_weights_3d"):
				_cached_offroad_weights = biome_mgr_ref.get_biome_weights_3d(cur_dir)
				_cached_offroad_desert = float(biome_mgr_ref.get_desert_factor_3d(cur_dir)) if biome_mgr_ref.has_method("get_desert_factor_3d") else 0.0
			elif biome_mgr_ref.has_method("get_biome_weights"):
				_cached_offroad_weights = biome_mgr_ref.get_biome_weights(cur_pos.x, cur_pos.z)
				_cached_offroad_desert = 0.0
			else:
				_cached_offroad_weights = {"jungle": 0.0, "mountain": 0.0, "glacier": 0.0, "foothills": 1.0}
				_cached_offroad_desert = 0.0

	if bool(_cached_track_s_surf.get("paved", false)):
		var s_zone: String = str(_cached_track_s_surf.get("zone", "road"))
		var in_settle: bool = bool(_cached_track_s_surf.get("in_settlement", false))
		var r_cls: int = int(_cached_track_s_surf.get("road_class", -1))
		on_road_surface = (s_zone == "road")
		route_label = str(_cached_track_s_surf.get("route_name", ""))
		surface_friction_factor = 1.06 if s_zone == "road" else 1.02
		current_track_surface = 2
		if not in_settle:
			current_surface_name = route_label if route_label != "" else "Inter-Biome Highway"
		elif s_zone == "road":
			current_surface_name = "City Boulevard" if r_cls == 1 else "Paved Street"
		elif s_zone == "plaza":
			current_surface_name = "Civic Plaza"
		elif s_zone == "sidewalk":
			current_surface_name = "Paved Sidewalk"
		else:
			current_surface_name = "Park Path"
		if not is_in_air and speed_kmh > 8.0:
			mud_accumulation = maxf(0.0, mud_accumulation - 0.025 * delta)
			snow_accumulation = maxf(0.0, snow_accumulation - 0.015 * delta)
		if current_surface_name != old_surf_name:
			track_status_changed.emit(on_road_surface, route_label, current_surface_name, current_track_surface)
		return

	var weights: Dictionary = _cached_offroad_weights
	if weights.is_empty():
		weights = {"jungle": 0.0, "mountain": 0.0, "glacier": 0.0, "foothills": 1.0}
	var w_glacier: float = weights.get("glacier", 0.0)
	var w_jungle: float = weights.get("jungle", 0.0)
	var w_foothills: float = weights.get("foothills", 0.0)
	var w_mountain: float = weights.get("mountain", 0.0)

	if w_glacier > 0.30:
		surface_friction_factor = lerpf(0.85, 0.52, w_glacier)
		current_surface_name = "Glacial Snowfield"
		current_track_surface = 3
		if speed_kmh > 15.0 and not is_in_air:
			snow_accumulation = clampf(snow_accumulation + 0.030 * delta, 0.0, 1.0)
	elif w_jungle > 0.40:
		surface_friction_factor = lerpf(1.0, 0.80, w_jungle)
		current_surface_name = "Rainforest Canopy"
		current_track_surface = 0
		if speed_kmh > 15.0 and not is_in_air:
			mud_accumulation = clampf(mud_accumulation + 0.040 * delta, 0.0, 1.0)
	elif w_foothills > 0.40:
		if _cached_offroad_desert >= 0.50:
			surface_friction_factor = 0.84
			current_surface_name = "Desert Sand Dunes"
			current_track_surface = 1
		else:
			surface_friction_factor = 0.95
			current_surface_name = "Open Rolling Grass"
			current_track_surface = 1
	elif w_mountain > 0.40:
		surface_friction_factor = 0.92
		current_surface_name = "Alpine Mountain Scree"
		current_track_surface = 2
	else:
		surface_friction_factor = 0.96
		current_surface_name = "Planetary Terrain"
		current_track_surface = 1

	if current_surface_name != old_surf_name:
		track_status_changed.emit(false, "", current_surface_name, current_track_surface)

func _update_water_and_accumulation(delta: float) -> void:
	var cur_pos: Vector3 = global_position if is_inside_tree() else position
	if not biome_mgr_ref:
		var tree = get_tree()
		if tree and tree.root:
			var ws = tree.root.find_child("WorldStreamer", true, false)
			if ws and ws.get("biome_manager"):
				biome_mgr_ref = ws.biome_manager

	if not biome_mgr_ref:
		is_in_water = false
		if speed_kmh > 12.0 and not is_in_air:
			mud_accumulation = clampf(mud_accumulation + 0.012 * delta, 0.0, 1.0)
		return

	var is_spherical: bool = ("PLANET_RADIUS" in biome_mgr_ref)
	var cur_dist: float
	var water_r: float
	var local_up: Vector3
	if is_spherical:
		var planet_r: float = biome_mgr_ref.PLANET_RADIUS
		water_r = planet_r + (biome_mgr_ref.WATER_LEVEL if "WATER_LEVEL" in biome_mgr_ref else 14.0)
		cur_dist = cur_pos.length()
		local_up = cur_pos.normalized() if cur_dist > 1.0 else Vector3.UP
	else:
		water_r = biome_mgr_ref.WATER_LEVEL if "WATER_LEVEL" in biome_mgr_ref else -9999.0
		cur_dist = cur_pos.y
		local_up = Vector3.UP

	var submersion: float = clampf((water_r - cur_dist) / 1.2, 0.0, 1.0)

	if submersion > 0.02:
		is_in_water = true
		var wheels_on_ground: bool = not is_in_air

		if not wheels_on_ground or cur_dist < water_r - 0.2:
			var target_float_dist: float = water_r + 0.15
			var vert_error: float = target_float_dist - cur_dist
			var target_v_radial: float = clampf(vert_error * 3.5, -2.5, 3.5)
			var cur_v_radial: float = linear_velocity.dot(local_up)
			var new_v_radial: float = move_toward(cur_v_radial, target_v_radial, 12.0 * delta)
			linear_velocity += local_up * (new_v_radial - cur_v_radial)

			angular_velocity = angular_velocity.move_toward(Vector3.ZERO, 3.0 * delta)
			var float_drag: float = clampf(1.2 * delta, 0.0, 0.3)
			linear_velocity -= (linear_velocity - local_up * linear_velocity.dot(local_up)) * float_drag

			if input_handler:
				var throttle_in: float = input_handler.throttle - input_handler.brake
				if absf(throttle_in) > 0.02:
					var fwd: Vector3 = - transform.basis.z
					fwd = fwd - local_up * fwd.dot(local_up)
					if not fwd.is_zero_approx():
						linear_velocity += fwd.normalized() * (throttle_in * 8.0 * delta)

				var steer_in: float = input_handler.steer
				if absf(steer_in) > 0.02:
					angular_velocity += local_up * (steer_in * 2.5 * delta)
		else:
			var drag_factor: float = clampf(0.8 * submersion * delta, 0.0, 0.25)
			linear_velocity -= (linear_velocity - local_up * linear_velocity.dot(local_up)) * drag_factor

		mud_accumulation = move_toward(mud_accumulation, 0.0, 0.6 * delta)
		snow_accumulation = move_toward(snow_accumulation, 0.0, 0.6 * delta)
	else:
		is_in_water = false
		if speed_kmh > 12.0 and not is_in_air:
			mud_accumulation = clampf(mud_accumulation + 0.012 * delta, 0.0, 1.0)

# ==============================================================================
# VISUAL ARTICULATION & PARTICLES
# ==============================================================================

func _update_surface_effects() -> void:
	var emit_particles: bool = ((speed_kmh > 12.0 and not is_in_air) or is_drifting or is_skidding or is_wheel_spinning)
	for p in wheel_dust_particles:
		if is_instance_valid(p):
			p.emitting = emit_particles

func _toggle_headlights() -> void:
	headlights_active = not headlights_active
	_update_headlights_state()

func _update_headlights_state() -> void:
	var is_on: bool = headlights_active
	if headlights_container:
		headlights_container.visible = is_on

	_update_brake_lights(false)

func _update_brake_lights(is_braking: bool) -> void:
	if brake_lights_container:
		brake_lights_container.visible = is_braking

func _update_boost_and_exhaust_fx(_delta: float) -> void:
	for p in boost_flame_particles:
		if is_instance_valid(p):
			p.emitting = is_boosting

	var at_standstill: bool = (speed_kmh < 1.5)
	if was_standstill and not at_standstill and engine_load > 0.25:
		for p in launch_smoke_particles:
			if is_instance_valid(p):
				p.restart()
				p.emitting = true
	was_standstill = at_standstill

# ==============================================================================
# RECOVERY & RESET
# ==============================================================================

func align_to_surface_normal(surf_normal: Vector3) -> void:
	var local_up: Vector3 = surf_normal.normalized()
	var forward: Vector3 = - transform.basis.z - local_up * (-transform.basis.z).dot(local_up)
	if forward.length_squared() < 0.01:
		var arb: Vector3 = Vector3.FORWARD if absf(local_up.z) < 0.9 else Vector3.RIGHT
		forward = (arb - local_up * arb.dot(local_up)).normalized()
	else:
		forward = forward.normalized()
	var new_basis: Basis = Basis.looking_at(forward, local_up)
	if is_inside_tree():
		global_transform.basis = new_basis
	else:
		transform.basis = new_basis

func reset_vehicle_upright() -> void:
	if is_in_water:
		if _rescue_from_water():
			return

	var in_tree: bool = is_inside_tree()
	var local_up: Vector3 = _get_local_up()

	var forward: Vector3 = - transform.basis.z - local_up * (-transform.basis.z).dot(local_up)
	if forward.length_squared() < 0.01:
		var arb: Vector3 = Vector3.FORWARD if absf(local_up.z) < 0.9 else Vector3.UP
		forward = (arb - local_up * arb.dot(local_up)).normalized()
	else:
		forward = forward.normalized()

	var new_basis: Basis = Basis.looking_at(forward, local_up)
	if in_tree:
		global_transform.basis = new_basis
		global_position += local_up * 2.0
	else:
		transform.basis = new_basis
		position += local_up * 2.0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO

func _rescue_from_water() -> bool:
	if not biome_mgr_ref:
		return false

	var in_tree: bool = is_inside_tree()
	var cur_pos: Vector3 = global_position if in_tree else position
	var cur_dir: Vector3 = cur_pos.normalized()

	var planet_r: float = 450.0
	var water_r: float = planet_r + 7.0
	if "PLANET_RADIUS" in biome_mgr_ref:
		planet_r = biome_mgr_ref.PLANET_RADIUS
		water_r = planet_r + (biome_mgr_ref.WATER_LEVEL if "WATER_LEVEL" in biome_mgr_ref else 7.0)

	var perp1: Vector3 = Vector3(-cur_dir.z, 0, cur_dir.x).normalized() if absf(cur_dir.y) < 0.9 else Vector3(1, 0, 0)
	var perp2: Vector3 = cur_dir.cross(perp1).normalized()

	var search_angles: Array[float] = [0.03, 0.06, 0.10, 0.16]
	var best_pos: Vector3 = Vector3.ZERO
	var found_shore: bool = false

	for s_ang in search_angles:
		for a in range(16):
			var theta: float = (float(a) / 16.0) * TAU
			var test_dir: Vector3 = (cur_dir + (perp1 * cos(theta) + perp2 * sin(theta)) * s_ang).normalized()
			var h: float = biome_mgr_ref.get_height_3d(test_dir) if biome_mgr_ref.has_method("get_height_3d") else 0.0
			if (planet_r + h) > (water_r + 0.8):
				best_pos = test_dir * (planet_r + h + 1.5)
				found_shore = true
				break
		if found_shore:
			break

	if found_shore:
		var target_up: Vector3 = best_pos.normalized()
		var fwd: Vector3 = (best_pos - cur_pos)
		fwd = (fwd - target_up * fwd.dot(target_up)).normalized()
		if fwd.is_zero_approx():
			fwd = Vector3.FORWARD
		var new_b: Basis = Basis.looking_at(fwd, target_up)
		if in_tree:
			global_transform.basis = new_b
			global_position = best_pos
		else:
			transform.basis = new_b
			position = best_pos
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		is_in_water = false
		return true
	return false
