extends SceneTree

func _init() -> void:
	call_deferred("_run_all_tests")

func _run_all_tests() -> void:
	print("\n=======================================================")
	print("RUNNING CAMERA SMOOTHNESS & WATER/GROUND FIX AUDIT")
	print("=======================================================")
	
	test_terrain_chunk_backface_collision()
	test_vehicle_center_of_mass()
	await test_camera_steering_smoothness()
	await test_water_entry_and_emergence_physics()
	
	print("\n=======================================================")
	print("ALL VERIFICATION TESTS COMPLETED SUCCESSFULLY!")
	print("=======================================================\n")
	quit(0)

func test_terrain_chunk_backface_collision() -> void:
	print("\n[Test 1] Testing TerrainChunk backface_collision configuration...")
	var chunk_script = load("res://scripts/world/terrain_chunk.gd")
	assert(chunk_script != null, "terrain_chunk.gd must exist")
	
	var chunk = chunk_script.new(0, 0, 0, 16, 4)
	var BiomeManagerClass = load("res://scripts/world/biome_manager.gd")
	var actual_bm = BiomeManagerClass.new(42)
	var cdata: Dictionary = chunk_script.build_chunk_data(0, 0, 0, 16, 4, actual_bm, false, false)
	chunk.apply_chunk_data(cdata, true)
	
	var col_shape: CollisionShape3D = null
	for child in chunk.get_children():
		if child is StaticBody3D:
			for sub in child.get_children():
				if sub is CollisionShape3D:
					col_shape = sub
					break
	
	assert(col_shape != null, "CollisionShape3D must be created on terrain chunk")
	var concave_shape = col_shape.shape as ConcavePolygonShape3D
	assert(concave_shape != null, "Terrain chunk must use ConcavePolygonShape3D")
	assert(concave_shape.backface_collision == false, "backface_collision must be FALSE to avoid sucking vehicles underground")
	print("  PASS: TerrainChunk backface_collision is FALSE (prevents terrain suction).")
	chunk.free()

func test_vehicle_center_of_mass() -> void:
	print("\n[Test 2] Testing vehicle center of mass and suspension damping...")
	var truck_scene: PackedScene = load("res://scenes/vehicles/firebird_trans_am_71.tscn")
	assert(truck_scene != null, "firebird_trans_am_71.tscn must exist")
	var truck = truck_scene.instantiate() as VehicleBody3D
	assert(truck != null, "Must instantiate truck as VehicleBody3D")
	
	assert(truck.center_of_mass.y <= 0.2, "Center of mass Y must be kept low (<= 0.2m) for rollover stability, got: %f" % truck.center_of_mass.y)
	print("  PASS: Center of mass Y = %s (low center of gravity prevents vehicle rollover)." % truck.center_of_mass.y)
	
	var wheels = [truck.get_node_or_null("FrontLeftWheel"), truck.get_node_or_null("RearLeftWheel")]
	for w in wheels:
		if w is VehicleWheel3D:
			assert(w.damping_relaxation >= 4.5, "Damping relaxation should be >= 4.5 to prevent trampoline rebounds, got: %f" % w.damping_relaxation)
			assert(w.suspension_stiffness <= 55.0, "Suspension stiffness should be balanced (<= 55), got: %f" % w.suspension_stiffness)
	print("  PASS: Suspension damping relaxation and stiffness are properly balanced against catapult rebounds.")
	truck.free()

func test_camera_steering_smoothness() -> void:
	print("\n[Test 3] Testing Camera steering smoothness (zero sudden jerk on slight turn)...")
	var world = Node3D.new()
	root.add_child(world)
	await process_frame
	
	var cam_script = load("res://scripts/vehicles/vehicle_camera.gd")
	var cam_node = Node3D.new()
	cam_node.set_script(cam_script)
	world.add_child(cam_node)
	cam_node._ready()
	
	var mock_v_script = GDScript.new()
	mock_v_script.source_code = """
extends VehicleBody3D
var speed_kmh: float = 45.0
var top_speed_kmh: float = 120.0
var current_steer: float = 0.0
var is_in_air: bool = false
var is_boosting: bool = false
var is_drifting: bool = false
"""
	mock_v_script.reload()
	var mock_v = VehicleBody3D.new()
	mock_v.set_script(mock_v_script)
	mock_v.name = "MockVehicle"
	mock_v.position = Vector3(0, 5, 0)
	world.add_child(mock_v)
	await process_frame
	
	cam_node.set_target(mock_v)
	
	# Settle camera
	for i in range(15):
		cam_node._process_chase_camera(1.0 / 60.0)
	
	# Simulate clicking slight turn (steer jumps from 0 to 0.25 rad)
	mock_v.current_steer = 0.25
	
	var max_angular_step: float = 0.0
	var prev_basis: Basis = cam_node.global_transform.basis
	
	for frame in range(20):
		cam_node._process_chase_camera(1.0 / 60.0)
		var cur_basis: Basis = cam_node.global_transform.basis
		var q_prev = prev_basis.get_rotation_quaternion()
		var q_cur = cur_basis.get_rotation_quaternion()
		var ang_diff: float = q_prev.angle_to(q_cur)
		if ang_diff > max_angular_step:
			max_angular_step = ang_diff
		prev_basis = cur_basis
	
	var max_step_deg: float = rad_to_deg(max_angular_step)
	print("  Max camera angular step during sudden steer tap: %.4f rad (%.2f deg/frame)" % [max_angular_step, max_step_deg])
	assert(max_step_deg > 0.0, "Camera should respond to steering")
	assert(max_step_deg < 3.0, "Angular step should be smooth and < 3 degrees per frame, got: %.2f deg" % max_step_deg)
	print("  PASS: Camera orientation transition is silky smooth with zero rotational snapping.")
	
	world.queue_free()
	await process_frame

func test_water_entry_and_emergence_physics() -> void:
	print("\n[Test 4] Testing water entry, floating, and bank emergence physics...")
	var world = Node3D.new()
	root.add_child(world)
	await process_frame
	
	var truck_scene: PackedScene = load("res://scenes/vehicles/firebird_trans_am_71.tscn")
	var truck = truck_scene.instantiate() as VehicleBody3D
	world.add_child(truck)
	await process_frame
	
	var mock_bm = MockBiomeManager.new()
	truck.call("set_biome_manager", mock_bm)
	
	# Scenario A: Vehicle submerged in deep water basin (ground_y = 3.0m, water_surface = 8.5m)
	truck.global_position = Vector3(0, 7.5, 0)
	truck.linear_velocity = Vector3(0, -1.0, 0)
	truck.set("is_in_air", true) # floating
	
	for i in range(30):
		truck.call("_update_water_and_accumulation", 1.0 / 60.0)
	
	print("  After 0.5s floating in water: position.y = %.2f, linear_velocity.y = %.2f" % [truck.global_position.y, truck.linear_velocity.y])
	assert(truck.get("is_in_water") == true, "Vehicle should be marked as in water")
	assert(truck.linear_velocity.y >= -1.0 and truck.linear_velocity.y <= 3.5, "Buoyancy upward velocity should be capped smoothly")
	
	# Scenario B: Vehicle climbing onto riverbank where wheels touch ground (submerged shallow, wheels on ground)
	truck.global_position = Vector3(0, 8.3, 15.0)
	truck.set("is_in_air", false) # wheels have traction
	
	for i in range(15):
		truck.call("_update_water_and_accumulation", 1.0 / 60.0)
	
	print("  On shallow riverbank with wheels on ground: linear_velocity.y = %.2f" % truck.linear_velocity.y)
	assert(truck.linear_velocity.y <= 0.5, "Buoyancy must bleed off when wheels touch ground, got: %f" % truck.linear_velocity.y)
	
	# Scenario C: Emerging onto dry riverbank (ground_y = 9.0m, above water surface 8.5m)
	truck.global_position = Vector3(0, 9.2, 50.0) # mock_bm height at z=50 is 9.0m
	truck.set("is_in_air", false)
	
	for i in range(15):
		truck.call("_update_water_and_accumulation", 1.0 / 60.0)
	
	print("  After emerging onto dry riverbank: is_in_water = %s, linear_velocity.y = %.2f" % [truck.get("is_in_water"), truck.linear_velocity.y])
	assert(truck.get("is_in_water") == false, "Vehicle must not be marked in water on dry bank")
	assert(truck.linear_velocity.y <= 0.5, "Linear velocity Y should NOT catapult upon emergence, got: %f" % truck.linear_velocity.y)
	print("  PASS: Water emergence is completely stable with zero catapulting or ground glitching.")
	
	world.queue_free()
	await process_frame

class MockBiomeManager extends RefCounted:
	const WATER_LEVEL: float = 8.5
	
	func get_height(x: float, z: float) -> float:
		if z > 30.0:
			return 9.0 # Dry riverbank above 8.5m
		return 3.0 # Riverbed
	
	func get_normal(x: float, z: float) -> Vector3:
		return Vector3.UP
	
	func get_biome_weights(x: float, z: float, h: float = 0.0) -> Dictionary:
		return {"jungle": 1.0, "mountain": 0.0, "glacier": 0.0, "foothills": 0.0}
