class_name VehicleTelemetry
extends CanvasLayer

## VehicleTelemetry
## High-precision real-time vehicle physics diagnostics overlay.
## Displays speed, acceleration, steering kinematics, slip angles,
## suspension travel, tire friction, and drive state.
##
## Toggled on/off with F3 or Backtick (telemetry_toggle).

var vehicle: VehicleBody3D

var root_panel: PanelContainer
var title_label: Label
var stats_grid: GridContainer

var lbl_speed: Label
var lbl_accel: Label
var lbl_steer: Label
var lbl_slip: Label
var lbl_state: Label
var lbl_power: Label
var lbl_aero: Label
var lbl_surface: Label

# Wheel rows
var lbl_fl: Label
var lbl_fr: Label
var lbl_rl: Label
var lbl_rr: Label

var is_visible: bool = false
var smoothed_accel: Vector3 = Vector3.ZERO
var prev_velocity: Vector3 = Vector3.ZERO

func _ready() -> void:
	layer = 105
	_build_ui()
	visible = false
	if vehicle and title_label:
		title_label.text = "DIAGNOSTICS: %s" % vehicle.get("vehicle_name")

func set_vehicle(v: VehicleBody3D) -> void:
	vehicle = v
	if vehicle and title_label:
		title_label.text = "DIAGNOSTICS: %s" % vehicle.get("vehicle_name")

func toggle_overlay() -> void:
	is_visible = not is_visible
	visible = is_visible

func _build_ui() -> void:
	root_panel = PanelContainer.new()
	root_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	root_panel.offset_left = 16.0
	root_panel.offset_top = 16.0
	root_panel.offset_right = 380.0
	root_panel.offset_bottom = 380.0
	root_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.10, 0.88)
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.border_color = Color(0.2, 0.5, 0.9, 0.6)
	style.corner_radius_top_left = 8
	style.corner_radius_top_right = 8
	style.corner_radius_bottom_left = 8
	style.corner_radius_bottom_right = 8
	style.content_margin_left = 12
	style.content_margin_top = 10
	style.content_margin_right = 12
	style.content_margin_bottom = 10
	root_panel.add_theme_stylebox_override("panel", style)
	add_child(root_panel)

	var vb: VBoxContainer = VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	root_panel.add_child(vb)

	title_label = Label.new()
	title_label.text = "VEHICLE PHYSICS TELEMETRY [F3]"
	title_label.add_theme_font_size_override("font_size", 13)
	title_label.add_theme_color_override("font_color", Color(0.3, 0.8, 1.0))
	vb.add_child(title_label)

	var hs: HSeparator = HSeparator.new()
	vb.add_child(hs)

	# Main stats
	stats_grid = GridContainer.new()
	stats_grid.columns = 2
	stats_grid.add_theme_constant_override("h_separation", 14)
	stats_grid.add_theme_constant_override("v_separation", 3)
	vb.add_child(stats_grid)

	lbl_speed = _create_stat_label("Speed:")
	lbl_state = _create_stat_label("Drive State:")
	lbl_accel = _create_stat_label("Acceleration:")
	lbl_steer = _create_stat_label("Steering:")
	lbl_slip = _create_stat_label("Sideslip / Drift:")
	lbl_power = _create_stat_label("Engine / Brake:")
	lbl_aero = _create_stat_label("Downforce / Roll:")
	lbl_surface = _create_stat_label("Surface / Grip:")

	var hs2: HSeparator = HSeparator.new()
	vb.add_child(hs2)

	var wheel_title: Label = Label.new()
	wheel_title.text = "WHEEL TELEMETRY (FL, FR, RL, RR)"
	wheel_title.add_theme_font_size_override("font_size", 11)
	wheel_title.add_theme_color_override("font_color", Color(0.9, 0.75, 0.3))
	vb.add_child(wheel_title)

	var wheel_box: VBoxContainer = VBoxContainer.new()
	wheel_box.add_theme_constant_override("separation", 2)
	vb.add_child(wheel_box)

	lbl_fl = _create_wheel_label()
	lbl_fr = _create_wheel_label()
	lbl_rl = _create_wheel_label()
	lbl_rr = _create_wheel_label()
	wheel_box.add_child(lbl_fl)
	wheel_box.add_child(lbl_fr)
	wheel_box.add_child(lbl_rl)
	wheel_box.add_child(lbl_rr)

func _create_stat_label(prefix: String) -> Label:
	var l_prefix: Label = Label.new()
	l_prefix.text = prefix
	l_prefix.add_theme_font_size_override("font_size", 11)
	l_prefix.add_theme_color_override("font_color", Color(0.7, 0.75, 0.8))
	stats_grid.add_child(l_prefix)

	var l_val: Label = Label.new()
	l_val.text = "--"
	l_val.add_theme_font_size_override("font_size", 11)
	l_val.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))
	stats_grid.add_child(l_val)
	return l_val

func _create_wheel_label() -> Label:
	var l: Label = Label.new()
	l.text = "--"
	l.add_theme_font_size_override("font_size", 10)
	l.add_theme_color_override("font_color", Color(0.85, 0.88, 0.92))
	return l

func _process(delta: float) -> void:
	if not vehicle or not is_instance_valid(vehicle):
		return

	# Handle toggle
	if Input.is_action_just_pressed("telemetry_toggle"):
		toggle_overlay()

	if not is_visible:
		return

	var spd: float = vehicle.get("speed_kmh") if "speed_kmh" in vehicle else vehicle.linear_velocity.length() * 3.6
	var fwd_vel: float = vehicle.get("current_forward_vel") if "current_forward_vel" in vehicle else -vehicle.transform.basis.z.dot(vehicle.linear_velocity)
	var lat_vel: float = vehicle.get("current_lateral_vel") if "current_lateral_vel" in vehicle else vehicle.transform.basis.x.dot(vehicle.linear_velocity)

	# Calculate acceleration in G
	var raw_accel: Vector3 = (vehicle.linear_velocity - prev_velocity) / maxf(delta, 0.0001)
	prev_velocity = vehicle.linear_velocity
	smoothed_accel = smoothed_accel.lerp(raw_accel, clampf(12.0 * delta, 0.0, 1.0))
	var local_accel: Vector3 = vehicle.transform.basis.inverse() * smoothed_accel
	var long_g: float = -local_accel.z / 9.806
	var lat_g: float = local_accel.x / 9.806

	lbl_speed.text = "%.1f km/h (Fwd: %.1fm/s, Lat: %.1fm/s)" % [spd, fwd_vel, lat_vel]

	var state_name: String = vehicle.get("current_drive_state_name") if "current_drive_state_name" in vehicle else "DRIVE"
	var gear: int = vehicle.get("current_gear") if "current_gear" in vehicle else 1
	lbl_state.text = "%s (Gear %d)" % [state_name, gear]

	lbl_accel.text = "Long: %+.2f G  |  Lat: %+.2f G" % [long_g, lat_g]

	var steer_in: float = vehicle.get("input_steer") if "input_steer" in vehicle else (vehicle.get("current_steer") if "current_steer" in vehicle else 0.0)
	var steer_angle_deg: float = rad_to_deg(vehicle.get("current_steer") if "current_steer" in vehicle else 0.0)
	lbl_steer.text = "In: %+.2f  |  Angle: %+.1f°" % [steer_in, steer_angle_deg]

	var slip_deg: float = rad_to_deg(vehicle.get("current_slip_angle") if "current_slip_angle" in vehicle else 0.0)
	var is_drift: bool = vehicle.get("is_drifting") if "is_drifting" in vehicle else false
	lbl_slip.text = "Sideslip: %+.1f°  %s" % [slip_deg, "🔥 DRIFTING" if is_drift else "✓ Planted"]
	var slip_state: int = 1 if is_drift else 0
	if int(lbl_slip.get_meta("_last_drift", -1)) != slip_state:
		lbl_slip.set_meta("_last_drift", slip_state)
		lbl_slip.add_theme_color_override("font_color", Color(1.0, 0.5, 0.2) if is_drift else Color(0.4, 0.9, 0.5))

	var eng_f: float = vehicle.get("current_applied_force") if "current_applied_force" in vehicle else 0.0
	var brk_f: float = vehicle.get("current_brake_val") if "current_brake_val" in vehicle else 0.0
	lbl_power.text = "Force: %.0f N  |  Brake: %.0f N" % [eng_f, brk_f]

	var df: float = vehicle.get("current_downforce") if "current_downforce" in vehicle else 0.0
	var arb: float = vehicle.get("current_anti_roll_torque") if "current_anti_roll_torque" in vehicle else 0.0
	lbl_aero.text = "Downforce: %.0f N  |  ARB: %.0f Nm" % [df, arb]

	var s_name: String = vehicle.get("current_surface_name") if "current_surface_name" in vehicle else "Road"
	var grip_fac: float = vehicle.get("surface_friction_factor") if "surface_friction_factor" in vehicle else 1.0
	lbl_surface.text = "%s (μ factor: %.2f)" % [s_name, grip_fac]

	# Update wheel info
	_update_wheel_info(lbl_fl, "FL", vehicle.get("front_left_wheel"))
	_update_wheel_info(lbl_fr, "FR", vehicle.get("front_right_wheel"))
	_update_wheel_info(lbl_rl, "RL", vehicle.get("rear_left_wheel"))
	_update_wheel_info(lbl_rr, "RR", vehicle.get("rear_right_wheel"))

func _update_wheel_info(lbl: Label, w_id: String, wheel: VehicleWheel3D) -> void:
	if not wheel or not is_instance_valid(wheel):
		lbl.text = "%s: [Not Connected]" % w_id
		return

	var contact: bool = wheel.is_in_contact()
	var steer_deg: float = rad_to_deg(wheel.steering)
	var slip_val: float = wheel.wheel_friction_slip
	var rpm: float = wheel.get_rpm()
	var skid: float = wheel.get_skidinfo()
	var status: String = "GND" if contact else "AIR"

	lbl.text = "%s: %s | Steer: %+.1f° | μ: %.2f | RPM: %4.0f | Skid: %.2f" % [
		w_id, status, steer_deg, slip_val, rpm, skid
	]
	var contact_state: int = 1 if contact else 0
	if int(lbl.get_meta("_last_contact", -1)) != contact_state:
		lbl.set_meta("_last_contact", contact_state)
		lbl.add_theme_color_override("font_color", Color(0.7, 0.95, 0.7) if contact else Color(0.9, 0.4, 0.4))
