@tool
extends SceneTree

## Builds the 3 unmodified Sketchfab classic muscle car VehicleBody3D scenes:
##   - res://scenes/vehicles/firebird_trans_am_71.tscn (1971 Pontiac Firebird Trans Am 455)
##   - res://scenes/vehicles/dodge_charger_69.tscn     (1969 Dodge Charger R/T)
##   - res://scenes/vehicles/shelby_gt500_67.tscn      (1967 Shelby GT500)
## Preserves original Sketchfab silhouette, materials, wheel offsets, radii, ride height,
## and natural suspension stance without modifying any car mesh or proportion.

const SPECS_PATH: String = "res://assets/models/vehicles/muscle_specs.json"
const OUT_DIR: String = "res://scenes/vehicles"
const VehicleControllerScript = preload("res://scripts/vehicles/vehicle_controller.gd")

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var f := FileAccess.open(SPECS_PATH, FileAccess.READ)
	if not f:
		push_error("Missing muscle_specs.json at " + SPECS_PATH)
		quit(1)
		return

	var json := JSON.new()
	var err := json.parse(f.get_as_text())
	f.close()
	if err != OK or not (json.data is Dictionary):
		push_error("Failed to parse muscle_specs.json")
		quit(1)
		return

	var specs: Dictionary = json.data
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))

	var configs: Array[Dictionary] = [
		{
			"id": "firebird_trans_am_71",
			"mass": 1640.0,
			"max_engine_force": 8400.0,
			"top_speed_kmh": 205.0,
			"boost_multiplier": 1.48,
			"air_drag_coefficient": 0.42,
			"max_brake_force": 490.0,
			"max_steer_angle": 0.56,
			"base_wheel_friction": 1.44,
			"anti_roll_stiffness": 7600.0,
			"downforce_coefficient": 1.45,
			"yaw_stability_damping": 980.0,
			"susp_stiffness": 72.0,
			"susp_rest_length": 0.18,
			"susp_travel": 0.20,
			"damping_compression": 4.8,
			"damping_relaxation": 5.5,
			"custom_com": Vector3(0.0, -0.10, -0.06),
			"hood_offset": Vector3(0.0, 1.06, -1.05),
			"cockpit_offset": Vector3(-0.37, 1.04, 0.12),
			"headlight_pos": [Vector3(-0.65, 0.61, -2.28), Vector3(0.65, 0.61, -2.28)],
			"taillight_pos": [Vector3(-0.56, 0.70, 2.31), Vector3(0.56, 0.70, 2.31)],
			"exhaust_pos": [Vector3(-0.50, 0.24, 2.38), Vector3(0.50, 0.24, 2.38)],
		},
		{
			"id": "dodge_charger_69",
			"mass": 1690.0,
			"max_engine_force": 8800.0,
			"top_speed_kmh": 212.0,
			"boost_multiplier": 1.50,
			"air_drag_coefficient": 0.44,
			"max_brake_force": 485.0,
			"max_steer_angle": 0.55,
			"base_wheel_friction": 1.42,
			"anti_roll_stiffness": 7200.0,
			"downforce_coefficient": 1.38,
			"yaw_stability_damping": 960.0,
			"susp_stiffness": 68.0,
			"susp_rest_length": 0.19,
			"susp_travel": 0.21,
			"damping_compression": 4.6,
			"damping_relaxation": 5.4,
			"custom_com": Vector3(0.0, -0.10, -0.08),
			"hood_offset": Vector3(0.0, 1.12, -1.15),
			"cockpit_offset": Vector3(-0.34, 1.10, -0.25),
			"headlight_pos": [Vector3(-0.64, 0.66, -2.47), Vector3(0.64, 0.66, -2.47)],
			"taillight_pos": [Vector3(-0.58, 0.77, 2.49), Vector3(0.58, 0.77, 2.49)],
			"exhaust_pos": [Vector3(-0.48, 0.25, 2.55), Vector3(0.48, 0.25, 2.55)],
		},
		{
			"id": "shelby_gt500_67",
			"mass": 1495.0,
			"max_engine_force": 8200.0,
			"top_speed_kmh": 218.0,
			"boost_multiplier": 1.52,
			"air_drag_coefficient": 0.39,
			"max_brake_force": 510.0,
			"max_steer_angle": 0.58,
			"base_wheel_friction": 1.46,
			"anti_roll_stiffness": 8000.0,
			"downforce_coefficient": 1.55,
			"yaw_stability_damping": 1020.0,
			"susp_stiffness": 76.0,
			"susp_rest_length": 0.17,
			"susp_travel": 0.19,
			"damping_compression": 4.9,
			"damping_relaxation": 5.6,
			"custom_com": Vector3(0.0, -0.10, -0.02),
			"hood_offset": Vector3(0.0, 1.10, -1.00),
			"cockpit_offset": Vector3(-0.33, 1.08, 0.12),
			"headlight_pos": [Vector3(-0.64, 0.69, -2.10), Vector3(0.64, 0.69, -2.10)],
			"taillight_pos": [Vector3(-0.44, 0.65, 2.36), Vector3(0.44, 0.65, 2.36)],
			"exhaust_pos": [Vector3(-0.44, 0.24, 2.34), Vector3(0.44, 0.24, 2.34)],
		}
	]

	for cfg in configs:
		var cid: String = cfg["id"]
		var spec: Dictionary = specs[cid]
		_build_scene(cfg, spec)

	print("ALL 3 MUSCLE CAR SCENES BUILT SUCCESSFULLY.")
	quit(0)

func _build_scene(cfg: Dictionary, spec: Dictionary) -> void:
	var cid: String = cfg["id"]
	var v := VehicleBody3D.new()
	v.set_script(VehicleControllerScript)
	v.name = spec["display_name"].replace(" ", "").replace("/", "")
	v.vehicle_name = spec["display_name"]
	v.drive_type = VehicleControllerScript.DriveType.RWD
	v.mass = cfg["mass"]
	v.max_engine_force = cfg["max_engine_force"]
	v.top_speed_kmh = cfg["top_speed_kmh"]
	v.boost_multiplier = cfg["boost_multiplier"]
	v.air_drag_coefficient = cfg["air_drag_coefficient"]
	v.rolling_resistance = 105.0
	v.reverse_force_ratio = 0.62
	v.max_brake_force = cfg["max_brake_force"]
	v.brake_bias_front = 0.66
	v.handbrake_force_mult = 2.6
	v.handbrake_rear_friction_mult = 0.42
	v.max_steer_angle = cfg["max_steer_angle"]
	v.steer_speed = 13.5
	v.steer_speed_falloff_kmh = 105.0
	v.min_high_speed_steer_angle = 0.10
	v.ackermann_factor = 0.88
	v.caster_return_speed = 12.5
	v.base_wheel_friction = cfg["base_wheel_friction"]
	v.sliding_friction_ratio = 0.64
	v.weight_transfer_sensitivity = 0.24
	v.slip_angle_threshold = 0.13
	v.anti_roll_stiffness = cfg["anti_roll_stiffness"]
	v.downforce_coefficient = cfg["downforce_coefficient"]
	v.yaw_stability_damping = cfg["yaw_stability_damping"]
	v.in_air_leveling_strength = 3600.0
	v.custom_center_of_mass = cfg["custom_com"]
	v.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	v.center_of_mass = cfg["custom_com"]
	v.cockpit_offset = cfg["cockpit_offset"]
	v.hood_offset = cfg["hood_offset"]

	# 1. Exact Unmodified Sketchfab Body Mesh at origin (0,0,0)
	var body_packed: PackedScene = load(spec["body_glb"])
	if body_packed == null:
		v.free()
		push_error("Failed to load body GLB: " + spec["body_glb"])
		quit(1)
		return
	var body_inst := body_packed.instantiate() as Node3D
	body_inst.name = "BodyMesh"
	v.add_child(body_inst)
	_set_owner_recursive(body_inst, v)

	# 2. Snug Chassis Collision (with generous ground belly clearance for suspension travel)
	var bmin: Array = spec["body_min_godot"]
	var bmax: Array = spec["body_max_godot"]
	var full_w: float = float(bmax[0]) - float(bmin[0])
	var full_h: float = float(bmax[1]) - float(bmin[1])
	var full_l: float = float(bmax[2]) - float(bmin[2])
	var body_ctr_z: float = 0.5 * (float(bmin[2]) + float(bmax[2]))

	var lower_bottom_y: float = 0.30
	var lower_top_y: float = minf(0.95, float(bmin[1]) + full_h * 0.62)
	var lower_h: float = maxf(0.35, lower_top_y - lower_bottom_y)
	var lower_col := CollisionShape3D.new()
	lower_col.name = "ChassisCollision"
	var lower_box := BoxShape3D.new()
	lower_box.size = Vector3(full_w * 0.86, lower_h, full_l * 0.92)
	lower_col.shape = lower_box
	lower_col.position = Vector3(0.0, lower_bottom_y + lower_h * 0.5, body_ctr_z)
	v.add_child(lower_col)
	lower_col.owner = v

	var roof_h: float = maxf(0.28, float(bmax[1]) - lower_top_y - 0.03)
	var cabin_col := CollisionShape3D.new()
	cabin_col.name = "CabinCollision"
	var cabin_box := BoxShape3D.new()
	cabin_box.size = Vector3(full_w * 0.74, roof_h, full_l * 0.44)
	cabin_col.shape = cabin_box
	cabin_col.position = Vector3(0.0, lower_top_y + roof_h * 0.5, body_ctr_z + full_l * 0.04)
	v.add_child(cabin_col)
	cabin_col.owner = v

	# 3. Four Unmodified VehicleWheel3D Corners keeping exact original stance & height!
	# Empirical GodotPhysics3D equilibrium identity (verified on Godot 4.7):
	#   settled w_rel_y == init_y - (wheel_rest_length - 2.4515 / susp_stiffness)
	# Setting init_y = orig_wheel_center_y + (wheel_rest_length - 2.4515 / susp_stiffness)
	# places the settled wheel-to-body distance 1:1 with the original Sketchfab car!
	var stiff: float = cfg["susp_stiffness"]
	var rest_len: float = cfg["susp_rest_length"]
	var eq_comp: float = 2.4515 / stiff
	var init_y_offset: float = rest_len - eq_comp

	var wheel_specs: Dictionary = spec["wheels"]
	var dust_list: Array[CPUParticles3D] = []

	for pair in [
		["FL", "FrontLeftWheel", true, false, "front_left_wheel"],
		["FR", "FrontRightWheel", true, false, "front_right_wheel"],
		["RL", "RearLeftWheel", false, true, "rear_left_wheel"],
		["RR", "RearRightWheel", false, true, "rear_right_wheel"],
	]:
		var key: String = pair[0]
		var wname: String = pair[1]
		var use_steer: bool = pair[2]
		var use_trac: bool = pair[3]
		var prop_name: String = pair[4]
		var ws: Dictionary = wheel_specs[key]
		var ctr: Array = ws["center_godot"]
		var rad: float = float(ws["radius"])

		var wheel := VehicleWheel3D.new()
		wheel.name = wname
		wheel.position = Vector3(float(ctr[0]), float(ctr[1]) + init_y_offset, float(ctr[2]))
		wheel.use_as_steering = use_steer
		wheel.use_as_traction = use_trac
		wheel.wheel_radius = rad
		wheel.wheel_rest_length = rest_len
		wheel.wheel_friction_slip = cfg["base_wheel_friction"]
		wheel.wheel_roll_influence = 0.06
		wheel.suspension_travel = cfg["susp_travel"]
		wheel.suspension_stiffness = stiff
		wheel.suspension_max_force = 12000.0
		wheel.damping_compression = cfg["damping_compression"]
		wheel.damping_relaxation = cfg["damping_relaxation"]
		v.add_child(wheel)
		wheel.owner = v
		v.set(prop_name, wheel)

		var wmesh_packed: PackedScene = load(ws["glb"])
		assert(wmesh_packed != null, "Failed to load wheel GLB: " + ws["glb"])
		var wmesh := wmesh_packed.instantiate() as Node3D
		wmesh.name = "WheelMesh"
		wheel.add_child(wmesh)
		_set_owner_recursive(wmesh, v)

		if not use_steer:
			var dust := _make_dust_particles()
			dust.name = "Dust_%s" % key
			dust.position = Vector3(float(ctr[0]), 0.08, float(ctr[2]) + rad * 0.65)
			v.add_child(dust)
			dust.owner = v
			dust_list.append(dust)

	v.wheel_dust_particles = dust_list

	# 4. Headlights & Brake Lights Containers
	var hl_root := Node3D.new()
	hl_root.name = "Headlights"
	v.add_child(hl_root)
	hl_root.owner = v
	v.headlights_container = hl_root

	for i in range(cfg["headlight_pos"].size()):
		var hp: Vector3 = cfg["headlight_pos"][i]
		var spot := SpotLight3D.new()
		spot.name = "HeadlightSpot%d" % (i + 1)
		spot.position = hp
		spot.light_color = Color(1.0, 0.96, 0.86)
		spot.light_energy = 4.2
		spot.spot_range = 42.0
		spot.spot_angle = 36.0
		spot.rotation_degrees = Vector3(-4.0, 0.0, 0.0)
		hl_root.add_child(spot)
		spot.owner = v

	var bl_root := Node3D.new()
	bl_root.name = "BrakeLights"
	bl_root.visible = false
	v.add_child(bl_root)
	bl_root.owner = v
	v.brake_lights_container = bl_root

	for i in range(cfg["taillight_pos"].size()):
		var tp: Vector3 = cfg["taillight_pos"][i]
		var omni := OmniLight3D.new()
		omni.name = "BrakeGlow%d" % (i + 1)
		omni.position = tp + Vector3(0.0, 0.0, 0.16)
		omni.light_color = Color(1.0, 0.14, 0.08)
		omni.light_energy = 0.85
		omni.omni_range = 1.05
		omni.omni_attenuation = 1.6
		bl_root.add_child(omni)
		omni.owner = v

	# 5. Subtle Exhaust Boost Flames & Tire Launch Smoke
	var boost_list: Array[CPUParticles3D] = []
	var smoke_list: Array[CPUParticles3D] = []
	for i in range(cfg["exhaust_pos"].size()):
		var ep: Vector3 = cfg["exhaust_pos"][i]
		var flame := _make_flame_particles()
		flame.name = "ExhaustFlame%d" % (i + 1)
		flame.position = ep
		v.add_child(flame)
		flame.owner = v
		boost_list.append(flame)

		var smoke := _make_launch_smoke()
		smoke.name = "LaunchSmoke%d" % (i + 1)
		smoke.position = ep
		v.add_child(smoke)
		smoke.owner = v
		smoke_list.append(smoke)

	v.boost_flame_particles = boost_list
	v.launch_smoke_particles = smoke_list

	var packed_out := PackedScene.new()
	var pack_err := packed_out.pack(v)
	assert(pack_err == OK, "Failed to pack scene for " + cid)

	var save_path := "%s/%s.tscn" % [OUT_DIR, cid]
	var save_err := ResourceSaver.save(packed_out, save_path)
	assert(save_err == OK, "Failed to save scene " + save_path)
	v.free()
	print("SAVED SCENE: %s (%s) | eq_comp=%.4fm init_y_offset=%.4fm" % [save_path, spec["display_name"], eq_comp, init_y_offset])

func _set_owner_recursive(node: Node, owner_root: Node) -> void:
	node.owner = owner_root
	for c in node.get_children():
		_set_owner_recursive(c, owner_root)

func _make_dust_particles() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.amount = 14
	p.lifetime = 0.55
	p.direction = Vector3(0.0, 0.55, 1.0)
	p.spread = 28.0
	p.initial_velocity_min = 1.6
	p.initial_velocity_max = 3.4
	p.gravity = Vector3(0.0, -1.8, 0.0)
	p.scale_amount_min = 0.14
	p.scale_amount_max = 0.34
	var mesh := SphereMesh.new()
	mesh.radius = 0.25
	mesh.height = 0.5
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.68, 0.62, 0.52, 0.32)
	mat.roughness = 0.95
	mesh.material = mat
	p.mesh = mesh
	return p

func _make_flame_particles() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.amount = 10
	p.lifetime = 0.18
	p.direction = Vector3(0.0, 0.05, 1.0)
	p.spread = 12.0
	p.initial_velocity_min = 3.5
	p.initial_velocity_max = 5.5
	p.gravity = Vector3.ZERO
	p.scale_amount_min = 0.08
	p.scale_amount_max = 0.15
	var mesh := SphereMesh.new()
	mesh.radius = 0.12
	mesh.height = 0.24
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.55, 0.12, 0.85)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.material = mat
	p.mesh = mesh
	return p

func _make_launch_smoke() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.amount = 10
	p.lifetime = 0.45
	p.direction = Vector3(0.0, 0.35, 1.0)
	p.spread = 22.0
	p.initial_velocity_min = 1.4
	p.initial_velocity_max = 2.8
	p.gravity = Vector3(0.0, 0.6, 0.0)
	p.scale_amount_min = 0.12
	p.scale_amount_max = 0.26
	var mesh := SphereMesh.new()
	mesh.radius = 0.2
	mesh.height = 0.4
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.82, 0.82, 0.85, 0.35)
	mesh.material = mat
	p.mesh = mesh
	return p
