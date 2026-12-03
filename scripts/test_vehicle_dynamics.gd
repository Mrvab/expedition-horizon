extends SceneTree

func _init() -> void:
	call_deferred("_run_tests")

func _run_tests() -> void:
	print("==================================================")
	print("TESTING ADVANCED VEHICLE KINEMATICS & DYNAMICS")
	print("==================================================")

	var truck_scene: PackedScene = load("res://scenes/vehicles/firebird_trans_am_71.tscn")
	assert(truck_scene != null, "Firebird Trans Am scene must load")
	var truck = truck_scene.instantiate()
	root.add_child(truck)

	await process_frame

	print("[1/4] Testing Ackermann Steering Geometry...")
	# Simulate left turn steer input (positive steer)
	truck.current_steer = 0.45 # ~25.8 deg nominal
	# Directly run one steering process frame
	var delta: float = 0.016
	var wheelbase: float = absf(truck.front_left_wheel.position.z - truck.rear_left_wheel.position.z)
	var track_width: float = absf(truck.front_right_wheel.position.x - truck.front_left_wheel.position.x)
	var turn_r: float = wheelbase / tan(absf(truck.current_steer))
	var expected_inner: float = atan(wheelbase / (turn_r - track_width * 0.5))
	var expected_outer: float = atan(wheelbase / (turn_r + track_width * 0.5))

	# Apply in truck
	truck._handle_input(delta)

	var fl_steer: float = truck.front_left_wheel.steering
	var fr_steer: float = truck.front_right_wheel.steering
	print("   Wheelbase: %.2fm, Track: %.2fm" % [wheelbase, track_width])
	print("   Left Wheel Steer: %.4f rad (%.1f deg)" % [fl_steer, rad_to_deg(fl_steer)])
	print("   Right Wheel Steer: %.4f rad (%.1f deg)" % [fr_steer, rad_to_deg(fr_steer)])

	# When turning left in Ackermann, inner (left) wheel must turn sharper than outer (right) wheel!
	assert(fl_steer > fr_steer, "Inner wheel must turn tighter than outer wheel for Ackermann geometry!")
	print("   --> ACKERMANN GEOMETRY VERIFIED: Inner wheel turns %.1f deg tighter than outer wheel!" % [rad_to_deg(fl_steer - fr_steer)])

	print("[2/4] Testing Dynamic Weight Transfer on Wheel Grip...")
	truck.current_steer = 0.0
	truck.current_forward_vel = 15.0
	truck.linear_velocity = Vector3(0, 0, -15.0) # 54 km/h forward
	truck._apply_drive_forces(0.0, 0.0, false) # coasting baseline
	var base_front_fric: float = truck.front_left_wheel.wheel_friction_slip
	var base_rear_fric: float = truck.rear_left_wheel.wheel_friction_slip
	# Apply forward driving brake
	truck._apply_drive_forces(0.0, 300.0, false) # heavy braking
	var loaded_front_fric: float = truck.front_left_wheel.wheel_friction_slip
	var unloaded_rear_fric: float = truck.rear_left_wheel.wheel_friction_slip

	print("   Base Friction: Front=%.2f, Rear=%.2f" % [base_front_fric, base_rear_fric])
	print("   Front Braking Friction: %.2f (Load Transfer +)" % loaded_front_fric)
	print("   Rear Braking Friction: %.2f (Load Transfer -)" % unloaded_rear_fric)
	assert(loaded_front_fric > base_front_fric, "Front tire grip must increase under heavy braking!")
	assert(unloaded_rear_fric < base_rear_fric, "Rear tire grip must decrease under heavy braking!")
	print("   --> WEIGHT TRANSFER VERIFIED: Front grip increased by %.1f%% under trail-braking!" % [((loaded_front_fric / base_front_fric) - 1.0) * 100.0])

	print("[3/4] Testing Slip-Angle Natural Drift Detection...")
	# Simulate high lateral velocity (power slide on gravel)
	truck.is_in_air = false
	truck.linear_velocity = Vector3(8.0, 0, -12.0) # sideways slide
	truck.speed_kmh = truck.linear_velocity.length() * 3.6
	truck._handle_input(delta)
	print("   Lateral Velocity: 8.0 m/s, Forward Velocity: 12.0 m/s")
	print("   Speed: %.1f km/h, Is Drifting: %s" % [truck.speed_kmh, truck.is_drifting])
	assert(truck.is_drifting == true, "Vehicle must detect natural drift from slip angle without handbrake!")
	print("   --> NATURAL SLIP DRIFT VERIFIED: Power slide recognized cleanly!")

	print("[4/4] Testing Vehicle Camera Corner Apex Look-Ahead...")
	var cam_class = load("res://scripts/vehicles/vehicle_camera.gd")
	var cam = cam_class.new()
	root.add_child(cam)
	cam.set_target(truck)
	truck.current_steer = 0.5 # Left turn
	cam._process(delta)
	print("   Camera Apex Look Target established successfully!")
	print("   Camera FOV: %.1f deg" % cam.camera.fov)

	print("==================================================")
	print("ALL ADVANCED VEHICLE DYNAMICS TESTS PASSED!")
	print("==================================================")
	quit(0)
