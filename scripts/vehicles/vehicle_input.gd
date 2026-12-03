class_name VehicleInput
extends RefCounted

## VehicleInput
## Input abstraction layer separating raw device inputs (keyboard, gamepad, simulation)
## from vehicle physics and powertrain calculations.
##
## Provides smooth rate-limited keyboard steering ramps, deadzone filtering,
## and a unified synthetic interface for automated testing.

var throttle: float = 0.0
var brake: float = 0.0
var steer: float = 0.0 # -1.0 (Right) to +1.0 (Left)
var handbrake: float = 0.0
var boost: bool = false

var raw_steer: float = 0.0
var is_keyboard_steering: bool = false

var headlights_just_pressed: bool = false
var reset_just_pressed: bool = false
var telemetry_just_pressed: bool = false

# Tuning for keyboard steering smoothing
var keyboard_steer_rate_in: float = 7.5 # Speed to turn in (1/s) - crisp and responsive
var keyboard_steer_rate_out: float = 12.0 # Speed to return to center (1/s)

# Controls gate (disabled when player is exploring on foot)
var controls_enabled: bool = true

# Synthetic mode for automated testing / AI
var synthetic_mode: bool = false
var syn_throttle: float = 0.0
var syn_brake: float = 0.0
var syn_steer: float = 0.0
var syn_handbrake: float = 0.0
var syn_boost: bool = false

func update(delta: float, current_speed_kmh: float = 0.0) -> void:
	if synthetic_mode:
		throttle = syn_throttle
		brake = syn_brake
		steer = syn_steer
		handbrake = syn_handbrake
		boost = syn_boost
		raw_steer = syn_steer
		headlights_just_pressed = false
		reset_just_pressed = false
		telemetry_just_pressed = false
		return

	if not controls_enabled:
		throttle = 0.0
		brake = 0.0
		steer = move_toward(steer, 0.0, keyboard_steer_rate_out * delta)
		raw_steer = 0.0
		handbrake = 0.65
		boost = false
		headlights_just_pressed = false
		reset_just_pressed = false
		telemetry_just_pressed = false
		return

	# Throttle and Brake reading
	throttle = Input.get_action_strength("drive_forward")
	brake = Input.get_action_strength("drive_reverse")
	handbrake = Input.get_action_strength("handbrake")
	boost = Input.is_action_pressed("boost")

	# Steering: steer_left is +1, steer_right is -1
	var left_in: float = Input.get_action_strength("steer_left")
	var right_in: float = Input.get_action_strength("steer_right")
	raw_steer = left_in - right_in

	# Check if this input comes from binary keys (e.g. 1.0 or 0.0) vs analog joystick
	is_keyboard_steering = (left_in == 1.0 or left_in == 0.0) and (right_in == 1.0 or right_in == 0.0)

	if is_keyboard_steering:
		# Dynamic rate: return to center faster than turn-in, and scale with speed
		var speed_factor: float = clampf(current_speed_kmh / 120.0, 0.0, 1.5)
		var rate_in: float = keyboard_steer_rate_in / (1.0 + speed_factor * 0.4)
		var rate_out: float = keyboard_steer_rate_out * (1.0 + speed_factor * 0.6)

		if absf(raw_steer) > 0.01:
			steer = move_toward(steer, raw_steer, rate_in * delta)
		else:
			steer = move_toward(steer, 0.0, rate_out * delta)
	else:
		# Gamepad analog stick - apply directly with smooth blending
		steer = move_toward(steer, raw_steer, 14.0 * delta)

	# Action triggers
	headlights_just_pressed = Input.is_action_just_pressed("headlights_toggle")
	reset_just_pressed = Input.is_action_just_pressed("reset_vehicle")
	telemetry_just_pressed = Input.is_action_just_pressed("telemetry_toggle")

func set_synthetic(p_throttle: float, p_brake: float, p_steer: float, p_handbrake: float = 0.0, p_boost: bool = false) -> void:
	synthetic_mode = true
	syn_throttle = p_throttle
	syn_brake = p_brake
	syn_steer = p_steer
	syn_handbrake = p_handbrake
	syn_boost = p_boost
	throttle = p_throttle
	brake = p_brake
	steer = p_steer
	handbrake = p_handbrake
	boost = p_boost
	raw_steer = p_steer

func clear_synthetic() -> void:
	synthetic_mode = false
	syn_throttle = 0.0
	syn_brake = 0.0
	syn_steer = 0.0
	syn_handbrake = 0.0
	syn_boost = false
