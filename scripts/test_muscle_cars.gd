extends SceneTree

## Comprehensive verification suite for the 3 unmodified Sketchfab muscle cars,
## preserved original ride height/suspension equilibrium, removal of old cars/UFO/weapons/journal/scanner,
## cleaned HUD, and MainGame integration.

const SPECS_PATH: String = "res://assets/models/vehicles/muscle_specs.json"

func _init() -> void:
	call_deferred("_run_all")

func _fail_if(cond: bool, msg: String) -> bool:
	if not cond:
		push_error("ASSERTION FAILED: " + msg)
		print("FAIL: " + msg)
		quit(1)
		return true
	return false

func _run_all() -> void:
	print("======================================================================")
	print(" MUSCLE CAR REPLACEMENT & SYSTEM CLEANUP VERIFICATION SUITE")
	print("======================================================================")

	# 1. Verify old cars and deleted subsystems are gone
	var removed_paths: Array[String] = [
		"res://scenes/vehicles/offroad_4x4.tscn",
		"res://scenes/vehicles/rally_stratos.tscn",
		"res://scenes/vehicles/vintage_pickup.tscn",
		"res://scripts/world/ufo_abduction_manager.gd",
		"res://scripts/world/alien_criminal_manager.gd",
		"res://scripts/systems/alien_tracker.gd",
		"res://scripts/vehicles/vehicle_weapons.gd",
		"res://scripts/ui/expedition_journal.gd",
		"res://scripts/systems/expedition_story_manager.gd",
		"res://scripts/world/wildlife_manager.gd",
		"res://scripts/vehicles/vehicle_scanner.gd",
	]
	for p in removed_paths:
		if _fail_if(not ResourceLoader.exists(p), "Removed resource must not exist: " + p): return
	print("[1/4] Confirmed all legacy cars, UFOs, weapons, journal, wildlife, and scanner files are removed.")

	# 2. Load muscle_specs.json and verify each car scene preserves original height & stance
	var f := FileAccess.open(SPECS_PATH, FileAccess.READ)
	if _fail_if(f != null, "muscle_specs.json must exist"): return
	var json := JSON.new()
	if _fail_if(json.parse(f.get_as_text()) == OK, "muscle_specs.json must parse"): return
	f.close()
	var specs: Dictionary = json.data

	var car_entries: Array[Dictionary] = [
		{"id": "firebird_trans_am_71", "scene": "res://scenes/vehicles/firebird_trans_am_71.tscn"},
		{"id": "dodge_charger_69", "scene": "res://scenes/vehicles/dodge_charger_69.tscn"},
		{"id": "shelby_gt500_67", "scene": "res://scenes/vehicles/shelby_gt500_67.tscn"},
	]

	var ground := StaticBody3D.new()
	var gcol := CollisionShape3D.new()
	var gbox := BoxShape3D.new()
	gbox.size = Vector3(1200.0, 2.0, 1200.0)
	gcol.shape = gbox
	gcol.position = Vector3(0.0, -1.0, 0.0)
	ground.add_child(gcol)
	root.add_child(ground)

	for entry in car_entries:
		var cid: String = entry["id"]
		var spath: String = entry["scene"]
		var spec: Dictionary = specs[cid]
		var packed: PackedScene = load(spath)
		if _fail_if(packed != null, "Must load muscle car scene: " + spath): return

		var car = packed.instantiate()
		car.position = Vector3(0.0, 0.08, 0.0)
		root.add_child(car)

		# Ensure no removed components exist on the vehicle
		if _fail_if(car.find_child("VehicleWeapons", true, false) == null, "VehicleWeapons must be absent on " + cid): return
		if _fail_if(car.find_child("PursuitStrobes", true, false) == null, "PursuitStrobes must be absent on " + cid): return
		if _fail_if(not ("weapons" in car), "weapons property must be removed from VehicleController"): return
		if _fail_if(not ("strobes_active" in car), "strobes_active property must be removed from VehicleController"): return

		# Settle suspension for 180 physics frames (3.0s)
		for _i in range(180):
			await physics_frame

		var wheel_map := {
			"FL": car.front_left_wheel,
			"FR": car.front_right_wheel,
			"RL": car.rear_left_wheel,
			"RR": car.rear_right_wheel,
		}
		var body_y: float = car.global_position.y
		var pitch_deg: float = absf(rad_to_deg(car.rotation.x))
		var roll_deg: float = absf(rad_to_deg(car.rotation.z))
		if _fail_if(absf(body_y) < 0.035, "%s settled body_y too far from original Y=0: %.4f" % [cid, body_y]): return
		if _fail_if(pitch_deg < 1.2 and roll_deg < 1.2, "%s must sit level (pitch=%.2f roll=%.2f)" % [cid, pitch_deg, roll_deg]): return

		for key in wheel_map.keys():
			var w: VehicleWheel3D = wheel_map[key]
			if _fail_if(w != null and w.is_in_contact(), "%s wheel %s must rest in contact with ground" % [cid, key]): return
			var orig_ctr: Array = spec["wheels"][key]["center_godot"]
			var orig_rad: float = float(spec["wheels"][key]["radius"])
			if _fail_if(absf(w.wheel_radius - orig_rad) < 0.002, "%s wheel %s radius must match original" % [cid, key]): return
			var rel_y_diff: float = absf(w.position.y - float(orig_ctr[1]))
			if _fail_if(rel_y_diff < 0.004, "%s wheel %s settled rel_y %.4f drifted from original %.4f" % [cid, key, w.position.y, float(orig_ctr[1])]): return
			if _fail_if(absf(w.position.x - float(orig_ctr[0])) < 0.002, "%s wheel %s X offset must match original" % [cid, key]): return
			if _fail_if(absf(w.position.z - float(orig_ctr[2])) < 0.002, "%s wheel %s Z offset must match original" % [cid, key]): return

		# Quick drive + steer + brake verification
		car.set_synthetic_input(1.0, 0.0, 0.35)
		for _i in range(90):
			await physics_frame
		var accel_kmh: float = car.speed_kmh
		if _fail_if(accel_kmh > 30.0, "%s must accelerate strongly (got %.1f km/h)" % [cid, accel_kmh]): return
		if _fail_if(car.front_left_wheel.steering > car.front_right_wheel.steering, "%s Ackermann steer check failed" % cid): return

		car.set_synthetic_input(0.0, 1.0, 0.0)
		for _i in range(60):
			await physics_frame
		if _fail_if(car.speed_kmh < accel_kmh * 0.7, "%s brakes must decelerate car (was %.1f now %.1f)" % [cid, accel_kmh, car.speed_kmh]): return

		print("[2/4] Verified %-34s | body_y=%+.4fm | pitch=%.2f° | 1.5s accel=%.1f km/h | 4/4 original wheel heights matched" % [
			car.vehicle_name, body_y, pitch_deg, accel_kmh
		])
		car.queue_free()
		await process_frame

	ground.queue_free()
	await process_frame

	# 3. Verify MainGame boots cleanly, switches all 3 muscle cars, and has clean HUD
	var main_packed: PackedScene = load("res://scenes/main.tscn")
	if _fail_if(main_packed != null, "Main scene must load"): return
	var main_inst = main_packed.instantiate()
	root.add_child(main_inst)
	for _i in range(6):
		await process_frame

	if _fail_if(main_inst.vehicle_scenes.size() == 3, "MainGame must have exactly 3 muscle cars"): return
	if _fail_if(main_inst.get("story_manager") == null, "story_manager must be removed from MainGame"): return
	if _fail_if(main_inst.get("wildlife_manager") == null, "wildlife_manager must be removed from MainGame"): return
	if _fail_if(main_inst.get("vehicle_scanner") == null, "vehicle_scanner must be removed from MainGame"): return
	if _fail_if(main_inst.get("expedition_journal") == null, "expedition_journal must be removed from MainGame"): return
	if _fail_if(main_inst.get("ufo_manager") == null, "ufo_manager must be removed from MainGame"): return

	var hud = main_inst.hud
	if _fail_if(hud != null, "HUD must exist"): return
	if _fail_if(not hud.has_method("show_abduction_alert"), "Abduction UI methods must be removed from HUD"): return
	if _fail_if(not hud.has_method("update_scanner_anomaly"), "Scanner UI methods must be removed from HUD"): return
	if _fail_if(not hud.has_method("show_discovery_toast"), "Journal discovery toast must be removed from HUD"): return
	if _fail_if(not hud.has_method("set_lock_on_target"), "Weapon lock-on reticle must be removed from HUD"): return
	if _fail_if(hud.speed_label != null and hud.vehicle_name_label != null, "Core driving HUD must remain active"): return

	var seen_names: Array[String] = []
	seen_names.append(main_inst.active_vehicle.vehicle_name)
	for _s in range(2):
		main_inst._switch_next_vehicle()
		await process_frame
		seen_names.append(main_inst.active_vehicle.vehicle_name)

	print("[3/4] MainGame vehicle cycle verified: ", seen_names)
	if _fail_if("Firebird" in seen_names[0] and "Charger" in seen_names[1] and "Shelby" in seen_names[2], "Must cycle cleanly through all 3 muscle cars!"): return

	if _fail_if(main_inst.toggle_vehicle_entry() == true, "Must enter active muscle car from beside door"): return
	for _i in range(4):
		await process_frame
	if _fail_if(hud.vehicle_name_label.text == main_inst.active_vehicle.vehicle_name.to_upper(), "HUD must show active muscle car name"): return

	main_inst.queue_free()
	await process_frame

	print("[4/4] ALL MUSCLE CAR & CLEANUP VERIFICATION CHECKS PASSED!")
	print("======================================================================")
	quit(0)
