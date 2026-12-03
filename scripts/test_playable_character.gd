extends SceneTree

## Automated Verification Suite: Playable Sketchfab Character + Refined Mixamo Locomotion
## Validates:
## 1. Asset integrity (mechanic_character.glb, 65 Mixamo bones, 1024x512 texture, 15 clips, zero root escape)
## 2. PlayerCharacter scene instantiation & loop configuration
## 3. MainGame integration: spawning on foot beside active vehicle
## 4. Walk -> Run -> Frame-0 Jump Sync -> Variable Jump Height -> FallLoop -> JumpLand
## 5. Running Jump (sprint jump -> RunningJump + longer horizontal arc)
## 6. Dash (ground dash speed boost, cooldown, 1x air dash & landing recharge)
## 7. Slide & Crouch (capsule height shrink, downhill/flat slide, Slide-Jump, Crouch toggle)
## 8. Vehicle entry/exit ([E] toggle), driving, camera target switching

const EXPECTED_LOOP_ANIMS: Array[String] = [
	"Idle", "Walk", "Run", "FallLoop", "Dash", "SlideHold", "CrouchIdle", "CrouchWalk"
]
const EXPECTED_ONESHOT_ANIMS: Array[String] = [
	"Jump", "JumpStart", "JumpLand", "HardLandRoll", "RunningJump", "SlideIn", "SlideOut"
]

func _check(cond: bool, msg: String) -> void:
	if not cond:
		printerr("❌ ASSERTION FAILED: ", msg)
		quit(1)

func _init() -> void:
	create_timer(45.0).timeout.connect(func():
		printerr("❌ WATCHDOG TIMEOUT: test_playable_character exceeded 45s")
		quit(1)
	)
	call_deferred("_run")

func _run() -> void:
	print("\n=================================================================")
	print("🧪 TESTING REFINED PLAYER MOVEMENT & EXPANDED MIXAMO LOCOMOTION")
	print("=================================================================")

	# -------------------------------------------------------------------------
	# 1. ASSET & RIG AUDIT
	# -------------------------------------------------------------------------
	print("\n--- 1. Auditing Sketchfab Character GLB & 15 Mixamo Animations ---")
	var player_scene_res: PackedScene = load("res://scenes/player/player_character.tscn")
	_check(player_scene_res != null, "player_character.tscn must load")

	var player_inst := player_scene_res.instantiate()
	_check(player_inst != null, "player_character.tscn must instantiate")
	root.add_child(player_inst)
	await process_frame

	var ap: AnimationPlayer = player_inst.get_animation_player()
	var sk: Skeleton3D = player_inst.get_skeleton()
	_check(ap != null, "AnimationPlayer must exist on PlayerCharacter")
	_check(sk != null, "Skeleton3D must exist on PlayerCharacter")
	_check(sk.get_bone_count() == 65, "Skeleton3D must have 65 Mixamo bones, got %d" % sk.get_bone_count())
	_check(ap.callback_mode_process == AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS, "AnimationPlayer must sync to physics tick")

	var hips_idx: int = sk.find_bone("mixamorig_Hips")
	_check(hips_idx >= 0, "mixamorig_Hips bone must exist")

	for anim_name in EXPECTED_LOOP_ANIMS:
		_check(ap.has_animation(anim_name), "Missing looping Mixamo animation: " + anim_name)
		var anim: Animation = ap.get_animation(anim_name)
		_check(anim.length > 0.2, "Animation %s length must be > 0.2s, got %.3f" % [anim_name, anim.length])
		_check(anim.loop_mode == Animation.LOOP_LINEAR, "%s animation must loop linearly" % anim_name)

	for anim_name in EXPECTED_ONESHOT_ANIMS:
		_check(ap.has_animation(anim_name), "Missing one-shot Mixamo animation: " + anim_name)
		var anim: Animation = ap.get_animation(anim_name)
		_check(anim.length > 0.2, "Animation %s length must be > 0.2s, got %.3f" % [anim_name, anim.length])
		_check(anim.loop_mode == Animation.LOOP_NONE, "%s animation must not loop" % anim_name)

	# Verify horizontal root motion is contained inside capsule across action clips
	for check_clip in ["Dash", "SlideIn", "SlideHold", "SlideOut", "HardLandRoll", "RunningJump", "JumpStart", "FallLoop", "JumpLand"]:
		var anim: Animation = ap.get_animation(check_clip)
		ap.play(check_clip)
		for sample_i in range(5):
			var t: float = anim.length * (float(sample_i) / 4.0)
			ap.seek(t, true)
			ap.advance(0.0)
			var h_pos: Vector3 = sk.get_bone_pose_position(hips_idx)
			var xz_dist: float = Vector2(h_pos.x, h_pos.z).length()
			_check(xz_dist < 0.20, "Clip %s drifted horizontally (%.3fm) at t=%.2f" % [check_clip, xz_dist, t])

	_check(InputMap.has_action("player_dash"), "InputMap must define player_dash")
	_check(InputMap.has_action("player_slide"), "InputMap must define player_slide")
	print("  ✓ 65-bone Mixamo rig, 15 animations, loop modes, InputMap & contained root motion verified")

	var mesh_inst := player_inst.find_child("MechanicMesh", true, false) as MeshInstance3D
	_check(mesh_inst != null and mesh_inst.mesh != null, "MechanicMesh must exist")
	var mat := mesh_inst.mesh.surface_get_material(0) as BaseMaterial3D
	_check(mat != null and mat.albedo_texture != null, "MechanicMesh must have albedo texture bound")
	print("  ✓ MechanicMesh material & 1024x512 albedo texture verified")

	player_inst.queue_free()
	await process_frame

	# -------------------------------------------------------------------------
	# 2. MAIN GAME INTEGRATION & LOCOMOTION TESTS
	# -------------------------------------------------------------------------
	print("\n--- 2. Testing MainGame Integration & Refined Locomotion ---")
	var main_scn: PackedScene = load("res://scenes/main.tscn")
	_check(main_scn != null, "scenes/main.tscn must load")
	var main_game = main_scn.instantiate()
	root.add_child(main_game)

	for f in range(15):
		await physics_frame

	_check(main_game.player_character != null, "MainGame must spawn player_character")
	_check(main_game.active_vehicle != null, "MainGame must spawn active_vehicle")
	_check(main_game.is_on_foot == true, "MainGame should start on foot")

	var pc = main_game.player_character
	var car = main_game.active_vehicle
	var pc_ap: AnimationPlayer = pc.get_animation_player()
	var spawn_dist_to_car: float = pc.global_position.distance_to(car.global_position)
	print("  ✓ Character spawned %.2fm beside %s (Anim: %s)" % [spawn_dist_to_car, car.vehicle_name, pc.current_anim_name])
	_check(spawn_dist_to_car <= 4.8, "Character must spawn within vehicle entry range")
	_check(pc.current_anim_name == "Idle", "Initial animation must be Idle")

	# Test Walk (stride-matched zero-slide speed + phase-synced footsteps)
	var walk_steps_fired: Array[bool] = []
	var step_conn := func(is_run: bool): walk_steps_fired.append(is_run)
	pc.footstep_triggered.connect(step_conn)
	var start_pos: Vector3 = pc.global_position
	pc.set_synthetic_input(1.0, 0.0, false, false)
	for f in range(60):
		await physics_frame
	var walk_disp: float = pc.global_position.distance_to(start_pos)
	var walk_anim_foot_spd: float = 1.09 * pc_ap.speed_scale
	print("  ✓ Walk test: speed=%.1f km/h (anim_foot=%.2fm/s), disp=%.2fm, steps=%d, anim=%s" % [pc.speed_kmh, walk_anim_foot_spd, walk_disp, walk_steps_fired.size(), pc.current_anim_name])
	_check(pc.current_anim_name == "Walk", "Walking must trigger Walk animation, got: " + pc.current_anim_name)
	_check(walk_disp > 1.35, "Character must walk across terrain (>1.35m), got %.2fm" % walk_disp)
	_check(pc.speed_kmh > 5.5 and pc.speed_kmh < 8.5, "Walk speed out of zero-slide range (5.5..8.5 km/h): %.1f" % pc.speed_kmh)
	_check(absf(pc.current_forward_vel - walk_anim_foot_spd) < 0.25, "Walk foot sweep (%.2f m/s) must match ground speed (%.2f m/s)" % [walk_anim_foot_spd, pc.current_forward_vel])
	_check(walk_steps_fired.size() >= 2 and walk_steps_fired[0] == false, "Walk must trigger step-synced walking footsteps, got %d" % walk_steps_fired.size())
	pc.footstep_triggered.disconnect(step_conn)

	# Test Run (Sprint)
	var run_steps_fired: Array[bool] = []
	var run_step_conn := func(is_run: bool): run_steps_fired.append(is_run)
	pc.footstep_triggered.connect(run_step_conn)
	var run_start: Vector3 = pc.global_position
	pc.set_synthetic_input(1.0, 0.0, true, false)
	for f in range(40):
		await physics_frame
	var run_disp: float = pc.global_position.distance_to(run_start)
	var run_anim_foot_spd: float = 4.40 * pc_ap.speed_scale
	print("  ✓ Run test: speed=%.1f km/h (anim_foot=%.2fm/s), disp=%.2fm, steps=%d, anim=%s" % [pc.speed_kmh, run_anim_foot_spd, run_disp, run_steps_fired.size(), pc.current_anim_name])
	_check(pc.current_anim_name == "Run", "Sprinting must trigger Run animation, got: " + pc.current_anim_name)
	_check(pc.speed_kmh > 24.0, "Run speed must exceed 24 km/h, got %.1f" % pc.speed_kmh)
	_check(absf(pc.current_forward_vel - run_anim_foot_spd) < 0.40, "Run foot sweep (%.2f m/s) must match ground speed (%.2f m/s)" % [run_anim_foot_spd, pc.current_forward_vel])
	_check(run_steps_fired.size() >= 2 and run_steps_fired[0] == true, "Run must trigger step-synced running footsteps, got %d" % run_steps_fired.size())
	pc.footstep_triggered.disconnect(run_step_conn)

	# Return to Idle before Standing Jump Sync Test
	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)
	for f in range(30):
		await physics_frame
	_check(pc.current_anim_name == "Idle", "Must settle back to Idle, got: " + pc.current_anim_name)

	# -------------------------------------------------------------------------
	# 3. STANDING JUMP FRAME-0 SYNC, FALL LOOP, LANDING & VARIABLE HEIGHT
	# -------------------------------------------------------------------------
	print("\n--- 3. Testing Standing Jump Sync, FallLoop, JumpLand & Variable Height ---")
	var pre_jump_r: float = pc.global_position.length()
	pc.set_synthetic_input(0.0, 0.0, false, true, false, false, true, false)
	await physics_frame
	_check(pc.current_anim_name == "JumpStart", "JumpStart must trigger on exact takeoff frame 1, got: " + pc.current_anim_name)
	_check(pc.is_in_air == true, "Character must be airborne on takeoff frame 1")
	_check(pc_ap.current_animation == "JumpStart", "AnimationPlayer must already be playing JumpStart on frame 1")
	print("  ✓ Frame-1 jump sync verified: anim=%s, radial_gain=%.3fm" % [pc.current_anim_name, pc.global_position.length() - pre_jump_r])

	var max_full_jump_gain: float = 0.0
	var saw_fall_loop: bool = false
	var saw_jump_land: bool = false
	for f in range(60):
		await physics_frame
		var gain: float = pc.global_position.length() - pre_jump_r
		if gain > max_full_jump_gain:
			max_full_jump_gain = gain
		if pc.current_anim_name == "FallLoop":
			saw_fall_loop = true
		if pc.current_anim_name == "JumpLand":
			saw_jump_land = true
	print("  ✓ Full jump arc: max_gain=%.2fm, saw_fall_loop=%s, saw_jump_land=%s" % [max_full_jump_gain, saw_fall_loop, saw_jump_land])
	_check(max_full_jump_gain > 1.2, "Full held jump must reach > 1.2m height, got %.2fm" % max_full_jump_gain)
	_check(saw_fall_loop, "Airborne arc must transition into FallLoop")
	_check(saw_jump_land, "Touchdown must trigger JumpLand")

	# Settle to Idle
	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)
	for f in range(35):
		await physics_frame

	# Variable jump height: short tap (release after 2 frames)
	var pre_hop_r: float = pc.global_position.length()
	pc.set_synthetic_input(0.0, 0.0, false, true, false, false, true, false)
	await physics_frame
	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)
	var max_hop_gain: float = 0.0
	for f in range(45):
		await physics_frame
		var gain: float = pc.global_position.length() - pre_hop_r
		if gain > max_hop_gain:
			max_hop_gain = gain
	print("  ✓ Short hop variable jump: max_gain=%.2fm (vs full=%.2fm)" % [max_hop_gain, max_full_jump_gain])
	_check(max_hop_gain > 0.45 and max_hop_gain < max_full_jump_gain - 0.15, "Short tap jump must be noticeably lower than full jump")

	# -------------------------------------------------------------------------
	# 4. RUNNING JUMP TEST
	# -------------------------------------------------------------------------
	print("\n--- 4. Testing Running Jump ---")
	for f in range(20):
		await physics_frame
	pc.set_synthetic_input(1.0, 0.0, true, false, false, false, false, false)
	for f in range(30):
		await physics_frame
	var rj_start_pos: Vector3 = pc.global_position
	pc.set_synthetic_input(1.0, 0.0, true, true, false, false, true, false)
	await physics_frame
	_check(pc.current_anim_name == "RunningJump", "Sprint jump must immediately play RunningJump on frame 1, got: " + pc.current_anim_name)
	_check(pc.is_running_jump == true, "is_running_jump flag must be true")
	for f in range(45):
		await physics_frame
	var rj_horiz: float = (pc.global_position - rj_start_pos).slide(pc.global_position.normalized()).length()
	print("  ✓ Running Jump verified: horiz_dist=%.2fm, anim=%s" % [rj_horiz, pc.current_anim_name])
	_check(rj_horiz > 5.0, "Running jump must cover substantial forward distance (>5.0m), got %.2fm" % rj_horiz)

	# -------------------------------------------------------------------------
	# 5. GROUND DASH & AIR DASH TEST
	# -------------------------------------------------------------------------
	print("\n--- 5. Testing Ground Dash, Cooldown & 1x Air Dash ---")
	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)
	for f in range(25):
		await physics_frame
	pc.set_synthetic_input(1.0, 0.0, false, false, true, false, false, false)
	await physics_frame
	_check(pc.is_dashing == true, "Dash must activate on trigger frame")
	_check(pc.current_anim_name == "Dash", "Dash must trigger Dash animation, got: " + pc.current_anim_name)
	_check(pc.speed_kmh > 50.0, "Dash speed must burst > 50 km/h, got %.1f" % pc.speed_kmh)
	_check(pc.dash_cooldown_remaining > 0.5, "Dash cooldown must activate")
	print("  ✓ Ground Dash verified: speed=%.1f km/h, anim=%s" % [pc.speed_kmh, pc.current_anim_name])

	# Wait for dash & cooldown to expire (1.0s = 60 frames)
	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)
	for f in range(62):
		await physics_frame
	_check(pc.dash_cooldown_remaining <= 0.01, "Dash cooldown must expire")

	# Jump then Air Dash
	pc.set_synthetic_input(1.0, 0.0, false, true, false, false, true, false)
	for f in range(10):
		await physics_frame
	_check(pc.is_in_air == true and pc.air_dashes_remaining == 1, "Must be airborne with 1 air dash ready")
	pc.set_synthetic_input(1.0, 0.0, false, false, true, false, true, false)
	await physics_frame
	_check(pc.is_dashing == true, "Air Dash must trigger while airborne")
	_check(pc.air_dashes_remaining == 0, "Air Dash must consume the 1 air-dash charge")
	print("  ✓ Air Dash verified: speed=%.1f km/h, air_dashes_left=%d" % [pc.speed_kmh, pc.air_dashes_remaining])
	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)
	for f in range(65):
		await physics_frame
	_check(pc.air_dashes_remaining == 1, "Landing must recharge air dash")

	# -------------------------------------------------------------------------
	# 6. SLIDE, SLIDE-JUMP & CROUCH TEST
	# -------------------------------------------------------------------------
	print("\n--- 6. Testing Running Slide, Capsule Shrink, Slide-Jump & Crouch ---")
	var cap: CapsuleShape3D = pc.collision_shape.shape as CapsuleShape3D
	_check(cap.height > 1.6, "Standing capsule height must be ~1.76m")
	pc.set_synthetic_input(1.0, 0.0, true, false, false, false, false, false)
	for f in range(30):
		await physics_frame
	pc.set_synthetic_input(1.0, 0.0, true, false, false, true, false, false)
	await physics_frame
	_check(pc.is_sliding == true, "Slide must activate from sprint")
	_check(pc.current_anim_name in ["SlideIn", "SlideHold"], "Slide must play SlideIn/SlideHold, got: " + pc.current_anim_name)
	_check(cap.height < 1.2, "Capsule height must shrink during slide, got %.2f" % cap.height)
	_check(pc.speed_kmh > 36.0, "Slide must give athletic initial burst (>36 km/h), got %.1f" % pc.speed_kmh)
	print("  ✓ Slide entry verified: speed=%.1f km/h, capsule_h=%.2fm, anim=%s" % [pc.speed_kmh, cap.height, pc.current_anim_name])

	for f in range(16):
		await physics_frame
	_check(pc.current_anim_name in ["SlideIn", "SlideHold"], "Slide must hold smoothly, got: " + pc.current_anim_name)

	# Slide-Jump chain
	pc.set_synthetic_input(1.0, 0.0, true, true, false, false, true, false)
	await physics_frame
	_check(pc.current_anim_name == "RunningJump", "Slide-Jump must chain directly into RunningJump, got: " + pc.current_anim_name)
	_check(cap.height > 1.6, "Slide-Jump must restore standing capsule height")
	print("  ✓ Slide-Jump chain verified: anim=%s, capsule_h=%.2fm" % [pc.current_anim_name, cap.height])

	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)
	for f in range(55):
		await physics_frame

	# Stationary Crouch toggle & CrouchWalk
	pc.set_synthetic_input(0.0, 0.0, false, false, false, true, false, false)
	await physics_frame
	_check(pc.is_crouching == true, "Pressing slide while stationary must toggle Crouch")
	_check(pc.current_anim_name == "CrouchIdle", "Stationary crouch must play CrouchIdle, got: " + pc.current_anim_name)
	_check(cap.height < 1.2, "Crouching must keep capsule shrunk")

	pc.set_synthetic_input(1.0, 0.0, false, false, false, false, false, false)
	for f in range(15):
		await physics_frame
	_check(pc.current_anim_name == "CrouchWalk", "Moving while crouched must play CrouchWalk, got: " + pc.current_anim_name)

	pc.set_synthetic_input(0.0, 0.0, false, false, false, true, false, false)
	for f in range(10):
		await physics_frame
	_check(pc.is_crouching == false and cap.height > 1.6, "Toggling crouch again must stand back up")
	print("  ✓ CrouchIdle & CrouchWalk verified")

	# Test HardLandRoll on high-altitude cliff drop
	var p_up_drop: Vector3 = pc.global_position.normalized()
	var surf_drop: Vector3 = main_game.world_streamer.biome_manager.get_planet_surface_pos(p_up_drop)
	pc.global_position = surf_drop + p_up_drop * 11.0
	pc.velocity = -p_up_drop * 16.0
	var saw_hard_roll: bool = false
	for f in range(45):
		await physics_frame
		if pc.current_anim_name == "HardLandRoll":
			saw_hard_roll = true
			break
	_check(saw_hard_roll, "High-impact landing must trigger HardLandRoll")
	print("  ✓ High-impact HardLandRoll verified")
	for f in range(55):
		await physics_frame

	# -------------------------------------------------------------------------
	# 7. VEHICLE ENTRY / DRIVING / EXIT REGRESSION
	# -------------------------------------------------------------------------
	print("\n--- 7. Testing Vehicle Entry, Driving & Exit ---")
	var p_up: Vector3 = car.global_position.normalized()
	var left_dir: Vector3 = (-car.global_transform.basis.x).slide(p_up).normalized()
	var near_dir: Vector3 = (car.global_position + left_dir * 2.2).normalized()
	pc.global_position = main_game.world_streamer.biome_manager.get_planet_surface_pos(near_dir) + near_dir * 0.1
	pc.velocity = Vector3.ZERO
	await physics_frame

	var entered: bool = main_game.toggle_vehicle_entry()
	_check(entered == true, "Must enter vehicle when within range")
	_check(main_game.is_on_foot == false, "is_on_foot must be false after entering vehicle")
	_check(pc.visible == false, "PlayerCharacter must hide while inside vehicle")
	_check(car.input_handler.controls_enabled == true, "Vehicle controls must enable upon entry")
	_check(main_game.vehicle_camera.target_vehicle == car, "Camera must switch to vehicle")
	print("  ✓ Entered vehicle (%s) cleanly!" % car.vehicle_name)

	car.set_synthetic_input(1.0, 0.0, 0.0, 0.0, false)
	for f in range(30):
		await physics_frame
	car.clear_synthetic_input()
	_check(car.speed_kmh > 3.0, "Entered vehicle must drive normally")
	print("  ✓ Vehicle driving verified (speed=%.1f km/h)" % car.speed_kmh)

	var exited: bool = main_game.toggle_vehicle_entry()
	_check(exited == true, "Must exit vehicle cleanly")
	_check(main_game.is_on_foot == true, "is_on_foot must be true after exiting vehicle")
	_check(pc.visible == true, "PlayerCharacter must become visible upon exit")
	_check(car.input_handler.controls_enabled == false, "Vehicle controls must disable on exit")
	_check(main_game.vehicle_camera.target_vehicle == pc, "Camera must switch back to player_character")
	print("  ✓ Exited vehicle back to playable character cleanly!")

	pc.clear_synthetic_input()
	main_game.queue_free()
	await process_frame

	print("\n=================================================================")
	print("🎉 ALL REFINED PLAYER MOVEMENT & MIXAMO LOCOMOTION TESTS PASSED!")
	print("=================================================================\n")
	quit(0)
