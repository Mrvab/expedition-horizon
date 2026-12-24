extends SceneTree

## Automated headless verification suite for the Autonomous Planetary Ecosystem
## and aggressive 60 FPS FrameBudgetGovernor.

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const EcoTypes = preload("res://scripts/ecosystem/ecosystem_types.gd")
const SpatialHashClass = preload("res://scripts/ecosystem/ecosystem_spatial_hash.gd")
const EcoSimClass = preload("res://scripts/ecosystem/ecosystem_simulator.gd")
const EcoPersistClass = preload("res://scripts/ecosystem/ecosystem_persistence.gd")
const PerfMonClass = preload("res://scripts/systems/performance_monitor.gd")
const AnimalClass = preload("res://scripts/wildlife/animal_character.gd")

func _check(cond: bool, msg: String) -> void:
	if not cond:
		printerr("❌ ASSERTION FAILED: ", msg)
		quit(1)

func _init() -> void:
	create_timer(25.0).timeout.connect(func():
		printerr("❌ WATCHDOG TIMEOUT: test_autonomous_ecosystem exceeded 25s")
		quit(1)
	)
	call_deferred("_run_all")

func _run_all() -> void:
	print("======================================================================")
	print("TEST SUITE: AUTONOMOUS PLANETARY ECOSYSTEM & 60 FPS GOVERNOR")
	print("======================================================================")

	var bm = BiomeManagerClass.new(42)

	# 1. Mesh2Motion-rigged Sketchfab wildlife assets present & animated
	print("[1/7] Checking 8 Sketchfab + Mesh2Motion Wildlife GLBs...")
	for sp_id in EcoTypes.SPECIES_CONFIG.keys():
		var cfg: Dictionary = EcoTypes.SPECIES_CONFIG[sp_id]
		var mp: String = str(cfg["model_path"])
		_check(ResourceLoader.exists(mp), "Missing wildlife asset: %s" % mp)
		var scn: PackedScene = load(mp)
		_check(scn != null, "Failed to load wildlife scene: %s" % mp)
		var inst := scn.instantiate()
		root.add_child(inst)
		var ap: AnimationPlayer = inst.find_child("*", true, false) as AnimationPlayer
		if ap == null:
			for c in inst.find_children("*", "AnimationPlayer", true, false):
				ap = c as AnimationPlayer
				break
		var sk: Skeleton3D = null
		for s in inst.find_children("*", "Skeleton3D", true, false):
			sk = s as Skeleton3D
			break
		_check(sk != null and sk.get_bone_count() >= 20, "%s must have Mesh2Motion skeleton >=20 bones" % mp)
		_check(ap != null and ap.get_animation_list().size() >= 3, "%s must have >=3 Mesh2Motion animations" % mp)
		print("  OK %-20s bones=%d anims=%s" % [cfg["key"], sk.get_bone_count(), str(ap.get_animation_list())])
		inst.queue_free()

	# 2. Spatial Hash vs brute-force parity (including cube-face seam crossings)
	print("[2/7] Checking Cube-Face SpatialHash parity...")
	var sh := SpatialHashClass.new()
	var dirs: Array[Vector3] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	for i in range(120):
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		dirs.append(d)
		sh.insert(i + 1, d)
	var probes: Array[Vector3] = [
		Vector3(1, 0, 0),
		Vector3(1, 1, 0).normalized(),
		Vector3(1, 1, 1).normalized(),
		Vector3(-0.7, 0.7, -0.1).normalized(),
		Vector3(0, -1, 0),
	]
	var buf := PackedInt32Array()
	for p in probes:
		for rad_m in [120.0, 260.0]:
			sh.query_radius(p, rad_m, buf, 3000.0)
			var h_set: Dictionary = {}
			for eid in buf:
				h_set[int(eid)] = true
			var b_set: Dictionary = {}
			for i in range(dirs.size()):
				if p.angle_to(dirs[i]) * 3000.0 <= rad_m + 0.01:
					b_set[i + 1] = true
			for k in b_set.keys():
				_check(h_set.has(k), "SpatialHash missed id=%d at probe=%s rad=%.0f" % [k, str(p), rad_m])
	print("  OK 100% spatial hash parity across cube seams & radii")

	# 3. Player-independent global progression & strict round-robin CPU budget
	print("[3/7] Simulating 300 virtual seconds with ZERO player motion...")
	var sim := EcoSimClass.new(bm, 42)
	sim.initialize_for_seed(bm, 42)
	var init_wc_dir: Vector3 = sim.weather_cells[0]["dir"]
	var first_gid: int = int(sim.groups.keys()[0])
	var init_g_dir: Vector3 = sim.groups[first_gid]["dir"]
	var max_step_usec: int = 0
	var total_step_usec: int = 0
	var steps: int = 0
	for i in range(1200):
		sim.step(0.25, float(i) * 0.001, fmod(9.5 + float(i) * 0.02, 24.0), 350)
		if sim.last_step_usec > max_step_usec:
			max_step_usec = sim.last_step_usec
		total_step_usec += sim.last_step_usec
		steps += 1
	var avg_usec: float = float(total_step_usec) / float(maxi(1, steps))
	var wc_moved_m: float = init_wc_dir.angle_to(sim.weather_cells[0]["dir"]) * 3000.0
	var g_moved_m: float = init_g_dir.angle_to(sim.groups[first_gid]["dir"]) * 3000.0
	print("  Weather cell #0 drifted %.1f m | Group #%d moved %.1f m | Events=%d | Avg=%.0f us Max=%d us" % [
		wc_moved_m, first_gid, g_moved_m, sim.recent_events.size(), avg_usec, max_step_usec
	])
	_check(wc_moved_m > 15.0, "Weather cell must drift autonomously over 300s (moved %.2f m)" % wc_moved_m)
	_check(g_moved_m > 5.0 or sim.recent_events.size() >= 2, "Groups must migrate autonomously")
	_check(avg_usec <= 900.0, "Average Tier-0 step time too high: %.1f us" % avg_usec)

	# 4. Protected minimum settlement garrison enforcement under prolonged off-screen sieges
	print("[4/7] Verifying protected minimum settlement garrisons...")
	for sid in sim.settlements.keys():
		var s: Dictionary = sim.settlements[sid]
		s["defense_integrity"] = 0.0
		s["supplies"] = 0.0
		var fake_raiders: Dictionary = {
			"members": [
				{"id": 1, "alive": true, "hp": 110.0},
				{"id": 2, "alive": true, "hp": 110.0},
				{"id": 3, "alive": true, "hp": 110.0},
				{"id": 4, "alive": true, "hp": 110.0},
			],
			"cargo_supplies": 0.0,
		}
		for _r in range(12):
			sim._resolve_looter_raid_on_settlement(fake_raiders, s)
		_check(int(s["guards_alive"]) >= int(s["min_guards"]), "Settlement %s fell below min_guards!" % sid)
		_check(int(s["citizens_alive"]) >= int(s["min_citizens"]), "Settlement %s fell below min_citizens!" % sid)
	print("  OK Every city kept >=2 guards/citizens & every village kept >=1 guard/citizen")

	# 5. Y-key regional weather front steering
	print("[5/7] Verifying Y-key regional weather front steering...")
	var probe_dir := bm.get_scenic_start_location().normalized()
	sim.steer_or_spawn_weather_front(probe_dir, EcoTypes.WeatherCellType.RAINSTORM, 560.0)
	var wx_sample: Dictionary = sim.sample_weather_at(probe_dir, 25.0, {"jungle": 1.0})
	_check(float(wx_sample["rain"]) > 0.65, "Steered rainstorm should produce strong local rain (got %.2f)" % float(wx_sample["rain"]))
	sim.steer_or_spawn_weather_front(probe_dir, EcoTypes.WeatherCellType.CLEAR, 560.0)
	var wx_clear: Dictionary = sim.sample_weather_at(probe_dir, 25.0, {"jungle": 1.0})
	_check(float(wx_clear["rain"]) < 0.25, "Clear ridge push should clear local rain (got %.2f)" % float(wx_clear["rain"]))
	print("  OK Weather front steering (Rain=%.2f -> Clear=%.2f)" % [float(wx_sample["rain"]), float(wx_clear["rain"])])

	# 6. ZSTD Persistence round-trip + seed mismatch rejection
	print("[6/7] Verifying ZSTD ecosystem.bin persistence round-trip...")
	var tmp_dir: String = "user://test_eco_save"
	var p := EcoPersistClass.new(tmp_dir, true)
	p.delete_save()
	var saved_ok: bool = p.save_sync(sim)
	_check(saved_ok, "save_sync failed")
	var sim2 := EcoSimClass.new(bm, 42)
	var load_ok: bool = p.load_into(sim2, 42)
	_check(load_ok, "load_into failed for matching seed")
	_check(sim2.groups.size() == sim.groups.size(), "Reloaded group count mismatch")
	_check(sim2.weather_cells.size() == sim.weather_cells.size(), "Reloaded weather cell count mismatch")
	var mismatch_ok: bool = p.load_into(sim2, 99999)
	_check(not mismatch_ok, "load_into must reject mismatched seed")
	p.delete_save()
	print("  OK ZSTD round-trip matched %d groups & %d weather cells; rejected wrong seed" % [sim2.groups.size(), sim2.weather_cells.size()])

	# 7. Aggressive 60 FPS Governor hysteresis & scale_3d bounds
	print("[7/7] Verifying aggressive 60 FPS FrameBudgetGovernor hysteresis...")
	var gov := PerfMonClass.new()
	root.add_child(gov)
	gov.aggressive_60fps_lock = true
	gov.allow_dynamic_resolution = true
	gov.current_tier = PerfMonClass.BudgetTier.BALANCED_60
	# Single transient 14.8ms blip must not drop immediately
	var t1: int = gov.evaluate_budget_step(14.8, 15.2, 0.125)
	_check(t1 == PerfMonClass.BudgetTier.BALANCED_60, "Single mild frame must not immediately drop tier")
	# Second consecutive hit drops to CONSERVATIVE_60
	var t2: int = gov.evaluate_budget_step(14.9, 15.3, 0.125)
	_check(t2 == PerfMonClass.BudgetTier.CONSERVATIVE_60, "2nd elevated eval should drop to CONSERVATIVE_60")
	# Severe sustained p95 spike (>18.5ms) jumps immediately to EMERGENCY_FLOOR with 0.85x scale_3d
	var t3: int = gov.evaluate_budget_step(16.0, 19.2, 0.125)
	_check(t3 == PerfMonClass.BudgetTier.EMERGENCY_FLOOR, "p95 > 18.5ms must jump to EMERGENCY_FLOOR")
	_check(is_equal_approx(gov.get_target_scale_3d(), 0.85), "EMERGENCY_FLOOR must target 0.85x scale_3d")
	# Must NOT oscillate up before 4.5s cooldown
	var t4: int = gov.evaluate_budget_step(10.0, 11.0, 1.5)
	_check(t4 == PerfMonClass.BudgetTier.EMERGENCY_FLOOR, "Governor must wait for hysteresis cooldown before stepping up")
	var t5: int = gov.evaluate_budget_step(10.0, 11.0, 3.2)
	_check(t5 == PerfMonClass.BudgetTier.CONSERVATIVE_60, "After 4.7s headroom governor should step up once")
	gov.queue_free()
	print("  OK Governor hysteresis & 0.85x EMERGENCY_FLOOR scaling verified")

	# 8. V2 Density Counts, Non-Destructive v1->v2 Save Migration & Desert Factor Separation
	print("[8/8] Verifying v2 density counts, save migration & desert biome mask...")
	var sim_fresh := EcoSimClass.new(bm, 42)
	sim_fresh.initialize_for_seed(bm, 42)
	var stats: Dictionary = sim_fresh.get_stats_summary()
	_check(int(stats["zombies"]) == 96, "Expected 96 zombie hordes in v2, got %d" % int(stats["zombies"]))
	_check(int(stats["wildlife"]) == 118, "Expected 118 wildlife herds in v2, got %d" % int(stats["wildlife"]))
	_check(int(stats["birds"]) == 24, "Expected 24 bird flocks in v2, got %d" % int(stats["birds"]))
	_check(int(stats["raids"]) == 20, "Expected 20 roaming looter scout squads in v2, got %d" % int(stats["raids"]))
	_check(sim_fresh.looter_camps.size() == 16, "Expected 16 looter camps in v2, got %d" % sim_fresh.looter_camps.size())
	var city_s: Dictionary = sim_fresh.settlements.get("jungle_city_0", {})
	_check(int(city_s.get("citizens_cap", 0)) == 8 and int(city_s.get("guards_cap", 0)) == 6, "City caps should be 8C/6G")
	# Simulate v1 save migration
	var v1_state: Dictionary = sim_fresh.serialize_state()
	v1_state["eco_density_version"] = 1
	var trimmed_groups: Array = []
	for i in range(mini(10, (v1_state["groups"] as Array).size())):
		trimmed_groups.append(v1_state["groups"][i])
	v1_state["groups"] = trimmed_groups
	var sim_mig := EcoSimClass.new(bm, 42)
	sim_mig.deserialize_state(v1_state)
	var upgraded: bool = sim_mig.upgrade_density_if_needed()
	_check(upgraded, "v1 save must trigger upgrade_density_if_needed()")
	var mig_stats: Dictionary = sim_mig.get_stats_summary()
	_check(int(mig_stats["zombies"]) >= 96 and int(mig_stats["wildlife"]) >= 118 and int(mig_stats["raids"]) >= 20,
		"Migrated v1->v2 save must top up density (got %s)" % str(mig_stats))
	# Desert mask separation
	var df_desert: float = BiomeManagerClass.compute_desert_factor({"foothills": 0.9}, -0.50, 0.0)
	var df_savanna: float = BiomeManagerClass.compute_desert_factor({"foothills": 0.9}, 0.20, 0.0)
	var df_jungle: float = BiomeManagerClass.compute_desert_factor({"jungle": 0.9, "foothills": 0.1}, -0.50, 0.0)
	_check(df_desert >= 0.85, "Arid foothills must produce strong desert factor (got %.2f)" % df_desert)
	_check(df_savanna <= 0.05, "Humid foothills must stay green savanna (got %.2f)" % df_savanna)
	_check(df_jungle <= 0.01, "Jungle must never trigger desert factor (got %.2f)" % df_jungle)
	print("  OK v2 density (%s), v1->v2 migration & desert factor (%.2f vs %.2f)" % [str(stats), df_desert, df_savanna])

	print("\n>>> ALL 8 AUTONOMOUS ECOSYSTEM VERIFICATION CHECKS PASSED!")
	quit(0)
