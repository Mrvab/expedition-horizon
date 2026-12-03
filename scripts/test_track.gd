class_name TestTrack
extends Node3D

## TestTrack
## Comprehensive 3D proving ground for testing and tuning vehicle physics:
## - 600m High-Speed Acceleration Straight & Speed Traps
## - 200m High-Visibility Braking Zone with Distance Markers
## - High-Speed Sweeper (85m radius) for downforce and lateral grip evaluation
## - Tight Hairpin Turn (16m radius) for Ackermann steering and trail-braking
## - 6-Gate Slalom Course (30m spacing) for transient roll and steering response
## - Washboard Rumble Strips & 1.2m Launch Ramp for suspension and airborne recovery
## - 60m Diameter Wet/Gravel Skidpad & Recovery Circle
## - Integrated Real-Time Telemetry Overlay (F3) & Vehicle Switcher (V)

const VehicleControllerClass = preload("res://scripts/vehicles/vehicle_controller.gd")
const VehicleCameraClass = preload("res://scripts/vehicles/vehicle_camera.gd")
const VehicleTelemetryClass = preload("res://scripts/vehicles/vehicle_telemetry.gd")

var vehicle_scenes: Array[PackedScene] = [
	preload("res://scenes/vehicles/firebird_trans_am_71.tscn"),
	preload("res://scenes/vehicles/dodge_charger_69.tscn"),
	preload("res://scenes/vehicles/shelby_gt500_67.tscn")
]

var current_vehicle_idx: int = 0
var active_vehicle: VehicleControllerClass
var vehicle_camera: VehicleCameraClass
var telemetry_overlay: VehicleTelemetryClass

var track_materials: Dictionary = {}

func _ready() -> void:
	print("Setting up Proving Ground Test Track...")
	_setup_environment()
	_create_materials()
	_build_track_geometry()
	_spawn_vehicle(0)
	print("Proving Ground Test Track ready! Press 'V' to switch vehicles, 'F3' for telemetry overlay.")

func _setup_environment() -> void:
	# 1. Directional Sun Light
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.name = "ProvingGroundSun"
	sun.rotation_degrees = Vector3(-42.0, 35.0, 0.0)
	sun.light_color = Color(1.0, 0.95, 0.88)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 400.0
	add_child(sun)

	# 2. World Environment & Sky
	var env_node: WorldEnvironment = WorldEnvironment.new()
	env_node.name = "WorldEnv"
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.45, 0.62, 0.85)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.42, 0.52)
	env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env_node.environment = env
	add_child(env_node)

	# 3. Camera System
	vehicle_camera = VehicleCameraClass.new()
	vehicle_camera.name = "TestCamera"
	add_child(vehicle_camera)

	# 4. Telemetry Overlay
	telemetry_overlay = VehicleTelemetryClass.new()
	telemetry_overlay.name = "TestTelemetry"
	add_child(telemetry_overlay)
	telemetry_overlay.visible = true
	telemetry_overlay.is_visible = true

func _create_materials() -> void:
	# Asphalt runway
	var mat_asphalt: StandardMaterial3D = StandardMaterial3D.new()
	mat_asphalt.albedo_color = Color(0.20, 0.21, 0.23)
	mat_asphalt.roughness = 0.65
	track_materials["asphalt"] = mat_asphalt

	# Braking zone (checkered red/white)
	var mat_brake: StandardMaterial3D = StandardMaterial3D.new()
	mat_brake.albedo_color = Color(0.85, 0.15, 0.15)
	mat_brake.roughness = 0.55
	track_materials["brake_red"] = mat_brake

	# Kerbing / White striping
	var mat_white: StandardMaterial3D = StandardMaterial3D.new()
	mat_white.albedo_color = Color(0.95, 0.95, 0.95)
	mat_white.roughness = 0.45
	track_materials["striping_white"] = mat_white

	# Kerbing Yellow
	var mat_yellow: StandardMaterial3D = StandardMaterial3D.new()
	mat_yellow.albedo_color = Color(0.95, 0.75, 0.1)
	mat_yellow.roughness = 0.5
	track_materials["kerb_yellow"] = mat_yellow

	# Slalom Pylons (Orange)
	var mat_orange: StandardMaterial3D = StandardMaterial3D.new()
	mat_orange.albedo_color = Color(1.0, 0.45, 0.05)
	mat_orange.roughness = 0.35
	track_materials["cone_orange"] = mat_orange

	# Wet / Ice Skidpad
	var mat_skidpad: StandardMaterial3D = StandardMaterial3D.new()
	mat_skidpad.albedo_color = Color(0.28, 0.35, 0.42)
	mat_skidpad.roughness = 0.15
	mat_skidpad.metallic = 0.4
	track_materials["skidpad"] = mat_skidpad

	# Terrain Grass Ground Plane
	var mat_ground: StandardMaterial3D = StandardMaterial3D.new()
	mat_ground.albedo_color = Color(0.25, 0.35, 0.22)
	mat_ground.roughness = 0.9
	track_materials["ground"] = mat_ground

func _build_track_geometry() -> void:
	var track_root: Node3D = Node3D.new()
	track_root.name = "TrackGeometry"
	add_child(track_root)

	# --- 1. Base Ground Surface ---
	_create_static_box(track_root, Vector3(0, -0.5, 0), Vector3(1200.0, 1.0, 1200.0), track_materials["ground"])

	# --- 2. High-Speed Acceleration Straight (600m long, 16m wide) ---
	# Runs from Z = 250 down to Z = -350 along X = 0
	_create_static_box(track_root, Vector3(0, 0.02, -50.0), Vector3(16.0, 0.2, 600.0), track_materials["asphalt"])

	# Centerline stripes along straight
	for z_i in range(25):
		var z_pos: float = 240.0 - z_i * 24.0
		_create_static_box(track_root, Vector3(0, 0.13, z_pos), Vector3(0.35, 0.02, 12.0), track_materials["striping_white"])

	# Speed Trap / Distance Gate Posts at 100m, 200m, 400m, 600m
	var distance_markers = [
		{"z": 150.0, "text": "START LINE (0m)"},
		{"z": 50.0, "text": "100m TRAP"},
		{"z": -50.0, "text": "200m TRAP"},
		{"z": -150.0, "text": "300m TRAP"},
		{"z": -250.0, "text": "400m TRAP"},
		{"z": -350.0, "text": "BRAKING POINT (500m)"}
	]
	for m in distance_markers:
		_create_marker_gate(track_root, Vector3(0, 0, m["z"]), 16.0, m["text"])

	# --- 3. Braking Zone (from Z = -350 to Z = -500) ---
	# Highlighted with bold red asphalt & distance markers (200m, 150m, 100m, 50m, 0m)
	_create_static_box(track_root, Vector3(0, 0.02, -425.0), Vector3(16.0, 0.2, 150.0), track_materials["brake_red"])
	for b_i in range(4):
		var b_z: float = -350.0 - b_i * 40.0
		var dist_text: String = "BRAKE %dm" % (150 - b_i * 40)
		_create_marker_gate(track_root, Vector3(0, 0, b_z), 16.0, dist_text, Color(1, 0.2, 0.2))

	# Stop line at Z = -490
	_create_static_box(track_root, Vector3(0, 0.13, -490.0), Vector3(15.0, 0.02, 2.5), track_materials["striping_white"])

	# --- 4. High-Speed Sweeper Turn (Radius ~85m, connecting Straight to Return Lane) ---
	# Sweeps from (0, -490) around to (170, -490) heading North
	_create_curved_ribbon(track_root, Vector3(85.0, 0.02, -490.0), 85.0, 16.0, PI, 0.0, 24, track_materials["asphalt"])

	# --- 5. Return Straight (X = 170, from Z = -490 up to Z = 250) ---
	_create_static_box(track_root, Vector3(170.0, 0.02, -120.0), Vector3(16.0, 0.2, 740.0), track_materials["asphalt"])

	# --- 6. Slalom Course on Return Straight (between Z = -200 and Z = 50) ---
	# Alternating pylons spaced 35m apart, offset ±3.5m from lane center
	for s_i in range(8):
		var s_z: float = -200.0 + s_i * 32.0
		var s_x: float = 170.0 + (3.8 if (s_i % 2 == 0) else -3.8)
		_create_slalom_pylon(track_root, Vector3(s_x, 0.1, s_z))

	# --- 7. Washboard Rumble Strips & Launch Crest (between Z = 80 and Z = 160) ---
	# Washboard corrugations
	for w_i in range(12):
		var w_z: float = 80.0 + w_i * 3.0
		_create_static_box(track_root, Vector3(170.0, 0.08, w_z), Vector3(15.0, 0.12, 1.2), track_materials["kerb_yellow"])

	# 1.2m Elevation Launch Ramp at Z = 135
	_create_launch_ramp(track_root, Vector3(170.0, 0.0, 135.0), 14.0, 18.0, 1.3)

	# --- 8. Tight Hairpin Turn (at North end, connecting Return Straight back to Main Straight) ---
	# Turns from (170, 250) around through (85, 335) back to (0, 250)
	_create_curved_ribbon(track_root, Vector3(85.0, 0.02, 250.0), 85.0, 16.0, 0.0, -PI, 24, track_materials["asphalt"])

	# Hairpin apex curbing
	_create_curved_ribbon(track_root, Vector3(85.0, 0.06, 250.0), 76.5, 1.2, 0.0, -PI, 24, track_materials["kerb_yellow"])

	# --- 9. Skidpad & Recovery Circle (West of straight at X = -120, Z = 0) ---
	# 80m diameter low-friction asphalt circle with 40m donut inner ring
	_create_skidpad(track_root, Vector3(-120.0, 0.03, 0.0), 45.0, track_materials["skidpad"])

	# Access road to skidpad from Main Straight at Z = 0
	_create_static_box(track_root, Vector3(-60.0, 0.02, 0.0), Vector3(120.0, 0.2, 12.0), track_materials["asphalt"])

func _create_static_box(parent: Node, pos: Vector3, size: Vector3, mat: Material) -> StaticBody3D:
	var sb: StaticBody3D = StaticBody3D.new()
	sb.position = pos

	var col: CollisionShape3D = CollisionShape3D.new()
	var box_shape: BoxShape3D = BoxShape3D.new()
	box_shape.size = size
	col.shape = box_shape
	sb.add_child(col)

	var mi: MeshInstance3D = MeshInstance3D.new()
	var box_mesh: BoxMesh = BoxMesh.new()
	box_mesh.size = size
	box_mesh.material = mat
	mi.mesh = box_mesh
	sb.add_child(mi)

	parent.add_child(sb)
	return sb

func _create_marker_gate(parent: Node, pos: Vector3, width: float, label_text: String, post_color: Color = Color(0.85, 0.85, 0.85)) -> void:
	var gate: Node3D = Node3D.new()
	gate.position = pos

	var mat_post: StandardMaterial3D = StandardMaterial3D.new()
	mat_post.albedo_color = post_color
	mat_post.roughness = 0.4

	# Left and Right posts
	var left_post = _create_static_box(gate, Vector3(-width * 0.5 - 0.8, 2.0, 0), Vector3(0.4, 4.0, 0.4), mat_post)
	var right_post = _create_static_box(gate, Vector3(width * 0.5 + 0.8, 2.0, 0), Vector3(0.4, 4.0, 0.4), mat_post)

	# Crossbar banner
	var crossbar = _create_static_box(gate, Vector3(0, 4.0, 0), Vector3(width + 2.0, 0.6, 0.3), mat_post)

	# 3D Text Label
	var lbl: Label3D = Label3D.new()
	lbl.text = label_text
	lbl.position = Vector3(0, 4.0, 0.2)
	lbl.pixel_size = 0.015
	lbl.font_size = 48
	lbl.modulate = Color(1.0, 0.95, 0.3)
	lbl.outline_modulate = Color.BLACK
	lbl.outline_size = 8
	gate.add_child(lbl)

	parent.add_child(gate)

func _create_slalom_pylon(parent: Node, pos: Vector3) -> void:
	var sb: StaticBody3D = StaticBody3D.new()
	sb.position = pos

	var col: CollisionShape3D = CollisionShape3D.new()
	var cyl_shape: CylinderShape3D = CylinderShape3D.new()
	cyl_shape.radius = 0.3
	cyl_shape.height = 1.0
	col.shape = cyl_shape
	col.position.y = 0.5
	sb.add_child(col)

	var mi: MeshInstance3D = MeshInstance3D.new()
	var cyl_mesh: CylinderMesh = CylinderMesh.new()
	cyl_mesh.top_radius = 0.1
	cyl_mesh.bottom_radius = 0.35
	cyl_mesh.height = 1.0
	cyl_mesh.material = track_materials["cone_orange"]
	mi.mesh = cyl_mesh
	mi.position.y = 0.5
	sb.add_child(mi)

	parent.add_child(sb)

func _create_launch_ramp(parent: Node, pos: Vector3, width: float, length: float, height: float) -> void:
	var sb: StaticBody3D = StaticBody3D.new()
	sb.position = pos

	# Triangular wedge collision
	var col: CollisionShape3D = CollisionShape3D.new()
	var box_col: BoxShape3D = BoxShape3D.new()
	box_col.size = Vector3(width, height, length)
	col.shape = box_col
	col.position = Vector3(0, height * 0.5, 0)
	col.rotation_degrees.x = -rad_to_deg(atan2(height, length))
	sb.add_child(col)

	var mi: MeshInstance3D = MeshInstance3D.new()
	var box_mesh: BoxMesh = BoxMesh.new()
	box_mesh.size = Vector3(width, height * 0.1, length)
	box_mesh.material = track_materials["kerb_yellow"]
	mi.mesh = box_mesh
	mi.position = Vector3(0, height * 0.5, 0)
	mi.rotation_degrees.x = -rad_to_deg(atan2(height, length))
	sb.add_child(mi)

	parent.add_child(sb)

func _create_curved_ribbon(parent: Node, center: Vector3, radius: float, width: float, start_ang: float, end_ang: float, segments: int, mat: Material) -> void:
	for i in range(segments):
		var t0: float = float(i) / float(segments)
		var t1: float = float(i + 1) / float(segments)
		var a0: float = lerpf(start_ang, end_ang, t0)
		var a1: float = lerpf(start_ang, end_ang, t1)

		var p0: Vector3 = center + Vector3(cos(a0), 0, sin(a0)) * radius
		var p1: Vector3 = center + Vector3(cos(a1), 0, sin(a1)) * radius
		var seg_pos: Vector3 = (p0 + p1) * 0.5
		var seg_len: float = p0.distance_to(p1)
		var seg_dir: Vector3 = (p1 - p0).normalized()
		var yaw: float = atan2(seg_dir.x, seg_dir.z)

		var sb: StaticBody3D = StaticBody3D.new()
		sb.position = seg_pos
		sb.rotation.y = yaw

		var col: CollisionShape3D = CollisionShape3D.new()
		var box_shape: BoxShape3D = BoxShape3D.new()
		box_shape.size = Vector3(width, 0.2, seg_len * 1.05)
		col.shape = box_shape
		sb.add_child(col)

		var mi: MeshInstance3D = MeshInstance3D.new()
		var box_mesh: BoxMesh = BoxMesh.new()
		box_mesh.size = Vector3(width, 0.2, seg_len * 1.05)
		box_mesh.material = mat
		mi.mesh = box_mesh
		sb.add_child(mi)

		parent.add_child(sb)

func _create_skidpad(parent: Node, center: Vector3, radius: float, mat: Material) -> void:
	var sb: StaticBody3D = StaticBody3D.new()
	sb.position = center

	var col: CollisionShape3D = CollisionShape3D.new()
	var cyl_shape: CylinderShape3D = CylinderShape3D.new()
	cyl_shape.radius = radius
	cyl_shape.height = 0.25
	col.shape = cyl_shape
	sb.add_child(col)

	var mi: MeshInstance3D = MeshInstance3D.new()
	var cyl_mesh: CylinderMesh = CylinderMesh.new()
	cyl_mesh.top_radius = radius
	cyl_mesh.bottom_radius = radius
	cyl_mesh.height = 0.25
	cyl_mesh.radial_segments = 36
	cyl_mesh.material = mat
	mi.mesh = cyl_mesh
	sb.add_child(mi)

	# Center pylon
	_create_slalom_pylon(parent, center + Vector3(0, 0.1, 0))

	# Inner circle striping
	var inner_ring: MeshInstance3D = MeshInstance3D.new()
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = 18.0
	torus.outer_radius = 18.4
	torus.rings = 32
	torus.material = track_materials["striping_white"]
	inner_ring.mesh = torus
	inner_ring.position = center + Vector3(0, 0.14, 0)
	parent.add_child(inner_ring)

	parent.add_child(sb)

func _spawn_vehicle(idx: int) -> void:
	if active_vehicle and is_instance_valid(active_vehicle):
		active_vehicle.queue_free()

	current_vehicle_idx = idx % vehicle_scenes.size()
	active_vehicle = vehicle_scenes[current_vehicle_idx].instantiate()
	active_vehicle.name = "TestVehicle"
	add_child(active_vehicle)

	# Place on Start Line facing North (-Z)
	active_vehicle.global_position = Vector3(0.0, 0.45, 200.0)
	active_vehicle.global_transform.basis = Basis.looking_at(Vector3.FORWARD, Vector3.UP)
	active_vehicle.linear_velocity = Vector3.ZERO
	active_vehicle.angular_velocity = Vector3.ZERO

	# Attach camera and telemetry
	vehicle_camera.set_target(active_vehicle)
	telemetry_overlay.set_vehicle(active_vehicle)

	print("Spawned vehicle: %s on Proving Ground Start Line" % active_vehicle.vehicle_name)

func _unhandled_input(_event: InputEvent) -> void:
	if Input.is_action_just_pressed("switch_vehicle"):
		_switch_next_vehicle()

func _switch_next_vehicle() -> void:
	var next_idx: int = (current_vehicle_idx + 1) % vehicle_scenes.size()
	_spawn_vehicle(next_idx)
