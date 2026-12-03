extends SceneTree

func _init() -> void:
	call_deferred("_run_simulation")

func _run_simulation() -> void:
	print("\n=======================================================")
	print("STARTING FULL LIVE GAME SIMULATION TEST")
	print("=======================================================")
	
	var main_scene = load("res://scenes/main.tscn").instantiate()
	root.add_child(main_scene)
	
	# Wait 10 frames to stream initial world chunks
	for i in range(10):
		await process_frame
	
	var vehicle = main_scene.active_vehicle
	var camera_node = main_scene.vehicle_camera
	assert(vehicle != null, "Active vehicle must exist")
	assert(camera_node != null, "Camera must exist")
	
	print("Vehicle active: %s at %s" % [vehicle.vehicle_name, vehicle.global_position])
	
	# -------------------------------------------------------------
	# Test 1: Click for slight turn (tap A or D while driving)
	# -------------------------------------------------------------
	print("\nSimulating slight turn click (tap A/D key while cruising)...")
	# Let vehicle cruise forward
	for i in range(10):
		Input.action_press("drive_forward", 1.0)
		await process_frame
	
	var prev_basis = camera_node.global_transform.basis
	var max_deg_per_sec: float = 0.0
	
	# Tap steer left for 6 frames (a slight turn tap)
	Input.action_press("steer_left", 0.6)
	for f in range(6):
		Input.action_press("drive_forward", 1.0)
		var t_prev = Time.get_ticks_usec()
		await process_frame
		var frame_dt = maxf(float(Time.get_ticks_usec() - t_prev) / 1000000.0, 0.001)
		var cur_basis = camera_node.global_transform.basis
		var q_prev = prev_basis.get_rotation_quaternion()
		var q_cur = cur_basis.get_rotation_quaternion()
		var step_deg = rad_to_deg(q_prev.angle_to(q_cur))
		print("  Tap frame %d: step = %.4f deg, dt = %.4f s (%.1f ms)" % [f, step_deg, frame_dt, frame_dt * 1000.0])
		if step_deg > max_deg_per_sec:
			max_deg_per_sec = step_deg
		prev_basis = cur_basis
	
	# Release steer and let camera follow smoothly
	Input.action_release("steer_left")
	for f in range(15):
		Input.action_press("drive_forward", 1.0)
		var t_prev = Time.get_ticks_usec()
		await process_frame
		var frame_dt = maxf(float(Time.get_ticks_usec() - t_prev) / 1000000.0, 0.001)
		var cur_basis = camera_node.global_transform.basis
		var q_prev = prev_basis.get_rotation_quaternion()
		var q_cur = cur_basis.get_rotation_quaternion()
		var step_deg = rad_to_deg(q_prev.angle_to(q_cur))
		if step_deg > max_deg_per_sec:
			max_deg_per_sec = step_deg
		prev_basis = cur_basis
	
	Input.action_release("drive_forward")
	print("Max camera angular change per frame during slight turn click: %.2f deg/frame" % max_deg_per_sec)
	assert(max_deg_per_sec < 5.0, "Camera angular change must be silky smooth and < 5.0 deg/frame under CPU lag, got: %.2f deg" % max_deg_per_sec)
	print("PASS: Slight turn click camera movement is silky smooth and jerk-free!")
	
	# -------------------------------------------------------------
	# Test 2: Driving into water, floating, and climbing out
	# -------------------------------------------------------------
	print("\nSimulating water entry and emergence...")
	# Teleport vehicle directly to water basin at (230, 8.2, 390)
	vehicle.global_position = Vector3(230.0, 8.2, 390.0)
	vehicle.linear_velocity = Vector3(0, 0, 0)
	
	var max_emerge_vy: float = 0.0
	var min_y_observed: float = 999.0
	
	for f in range(90):
		# Drive toward bank
		Input.action_press("drive_forward", 1.0)
		await process_frame
		
		var vy = vehicle.linear_velocity.y
		if vy > max_emerge_vy:
			max_emerge_vy = vy
		if vehicle.global_position.y < min_y_observed:
			min_y_observed = vehicle.global_position.y
	
	Input.action_release("drive_forward")
	
	print("Minimum Y observed: %.2fm (lake bed is ~5.9m)" % min_y_observed)
	print("Max upward linear velocity Y during water operation: %.2f m/s" % max_emerge_vy)
	
	assert(min_y_observed >= 5.5, "Vehicle must not fall through the ground into the abyss!")
	assert(max_emerge_vy < 4.0, "Vehicle must not catapult into the air (> 4 m/s), got: %.2f m/s" % max_emerge_vy)
	print("PASS: Vehicle did not glitch through ground or catapult into the sky!")
	
	print("\n=======================================================")
	print("LIVE SIMULATION TEST PASSED ALL CRITERIA WITH FLYING COLORS!")
	print("=======================================================\n")
	quit(0)
