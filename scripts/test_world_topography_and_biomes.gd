extends SceneTree

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const TerrainChunkClass = preload("res://scripts/world/terrain_chunk.gd")
const WorldStreamerClass = preload("res://scripts/world/world_streamer.gd")
const VegetationSpawnerClass = preload("res://scripts/world/vegetation_spawner.gd")
const ExpeditionMapClass = preload("res://scripts/ui/expedition_map.gd")

func _check(condition: bool, msg: String) -> void:
	if not condition:
		printerr("❌ ASSERTION FAILED: ", msg)
		quit(1)

func _init() -> void:
	create_timer(40.0).timeout.connect(func():
		printerr("❌ WATCHDOG TIMEOUT: test_world_topography_and_biomes exceeded 40s")
		quit(1)
	)
	call_deferred("_run_suite")

func _run_suite() -> void:
	print("=================================================================")
	print("🌍 TEST SUITE: WORLD TOPOGRAPHY, BIOMES, STREAMING & SURVEY MAP")
	print("=================================================================")

	var bm = BiomeManagerClass.new(42)
	_test_scenic_spawn_and_landmarks(bm)
	_test_planetary_geology_and_rivers(bm)
	_test_cube_sphere_projection_and_seams(bm)
	_test_biome_ecology_and_landmark_uniqueness(bm)
	await _test_world_streamer_horizon_streaming(bm)
	await _test_expedition_map_topography(bm)

	print("=================================================================")
	print("🎉 ALL WORLD TOPOGRAPHY & BIOME CHECKS PASSED (100%)!")
	print("=================================================================")
	quit(0)

func _test_scenic_spawn_and_landmarks(bm: BiomeManagerClass) -> void:
	print("\n--- 1. Verifying Scenic Dry-Land Spawn & 16 Landmark Plazas ---")
	var spawn_dir: Vector3 = bm.get_scenic_start_location().normalized()
	var spawn_h: float = bm.get_height_3d(spawn_dir)
	var spawn_n: Vector3 = bm.get_normal_3d(spawn_dir)
	var slope_deg: float = rad_to_deg(acos(clampf(spawn_n.dot(spawn_dir), -1.0, 1.0)))
	var info: Dictionary = bm.get_biome_info_3d(spawn_dir, spawn_h)

	print("  Spawn: elev=%.2fm | slope=%.1f deg | biome=%s (%s)" % [spawn_h, slope_deg, info["name"], info["sub_name"]])
	_check(spawn_h > BiomeManagerClass.WATER_LEVEL + 2.0 and spawn_h < 70.0,
		"Spawn must be safely above sea level and below high alpine peaks")
	_check(slope_deg < 28.0, "Spawn slope must be comfortably drivable (< 28 deg)")
	_check(info["name"] == "Emerald Rainforest", "Spawn should start in Emerald Rainforest")

	_check(BiomeManagerClass.PLANET_LANDMARKS.size() == 16, "Expected 16 PLANET_LANDMARKS")
	for lm in BiomeManagerClass.PLANET_LANDMARKS:
		var d: Vector3 = (lm["dir"] as Vector3).normalized()
		var h: float = bm.get_height_3d(d)
		var n: Vector3 = bm.get_normal_3d(d)
		var l_slope: float = rad_to_deg(acos(clampf(n.dot(d), -1.0, 1.0)))
		_check(not is_nan(h) and h >= BiomeManagerClass.WATER_LEVEL + 0.3,
			"Landmark %s is submerged (elev %.2fm)" % [lm["name"], h])
		_check(h < 135.0, "Landmark %s exceeds safe cloud floor ceiling" % lm["name"])
		_check(l_slope < 6.0, "Landmark plaza %s must be quintically flattened (< 6 deg), got %.2f" % [lm["name"], l_slope])
	print("  ✓ All 16 landmark plazas verified above water, below clouds, and quintic-flattened")

func _test_planetary_geology_and_rivers(bm: BiomeManagerClass) -> void:
	print("\n--- 2. Auditing Global Planetary Relief, Rivers & Sub-Biomes ---")
	var samples: int = 2000
	var golden_angle: float = PI * (3.0 - sqrt(5.0))
	var ocean_count: int = 0
	var river_count: int = 0
	var mesa_count: int = 0
	var min_h: float = 9999.0
	var max_h: float = -9999.0
	var biome_counts := {"jungle": 0, "foothills": 0, "mountain": 0, "glacier": 0}
	var sub_biomes: Dictionary = {}

	for i in range(samples):
		var y: float = 1.0 - (float(i) / float(samples - 1)) * 2.0
		var r: float = sqrt(maxf(0.0, 1.0 - y * y))
		var theta: float = golden_angle * float(i)
		var dir: Vector3 = Vector3(cos(theta) * r, y, sin(theta) * r).normalized()

		var h: float = bm.get_height_3d(dir)
		var rf: float = bm.get_river_factor_3d(dir)
		var w: Dictionary = bm.get_biome_weights_3d(dir, h)
		var b_info: Dictionary = bm.get_biome_info_3d(dir, h)

		min_h = minf(min_h, h)
		max_h = maxf(max_h, h)
		if h < BiomeManagerClass.WATER_LEVEL:
			ocean_count += 1
		if rf > 0.35 and h >= BiomeManagerClass.WATER_LEVEL - 4.0:
			river_count += 1
		if float(w["foothills"]) > 0.45 and h >= 22.0 and h <= 58.0:
			mesa_count += 1
		sub_biomes[b_info["sub_name"]] = true

		var best_k := "jungle"
		var best_v := -1.0
		for k in biome_counts.keys():
			if float(w[k]) > best_v:
				best_v = float(w[k])
				best_k = k
		biome_counts[best_k] += 1

	var ocean_pct: float = 100.0 * float(ocean_count) / float(samples)
	var river_pct: float = 100.0 * float(river_count) / float(samples)
	print("  Min H: %.2fm | Max H: %.2fm | Ocean: %.1f%% | Rivers: %.1f%% | Sub-biomes seen: %d" % [
		min_h, max_h, ocean_pct, river_pct, sub_biomes.size()
	])
	print("  Biome cells (J/F/M/G): %d / %d / %d / %d" % [
		biome_counts["jungle"], biome_counts["foothills"], biome_counts["mountain"], biome_counts["glacier"]
	])

	_check(ocean_pct >= 12.0 and ocean_pct <= 45.0, "Expected balanced oceans (12-45%%), got %.1f%%" % ocean_pct)
	_check(river_pct >= 1.5, "Expected navigable river valleys (>= 1.5%%), got %.1f%%" % river_pct)
	_check(min_h < BiomeManagerClass.WATER_LEVEL - 8.0, "Expected deep ocean basins below sea level")
	_check(max_h >= 75.0 and max_h < 140.0, "Expected alpine crests (75..140m), got %.2fm" % max_h)
	for k in biome_counts.keys():
		_check(biome_counts[k] >= 100, "Every primary biome must cover significant territory (%s = %d)" % [k, biome_counts[k]])
	_check(sub_biomes.size() >= 6, "Expected rich regional sub-biomes (>= 6), got %d" % sub_biomes.size())
	print("  ✓ Global geology, rivers, ocean basins & sub-biome diversity verified")

func _test_cube_sphere_projection_and_seams(bm: BiomeManagerClass) -> void:
	print("\n--- 3. Verifying Cube-Sphere Projection & Zero-Seam Adjacent Chunks ---")
	var test_dirs: Array[Vector3] = [
		Vector3(1, 0.2, -0.3), Vector3(-1, -0.4, 0.5),
		Vector3(0.3, 1, 0.1), Vector3(-0.2, -1, -0.4),
		Vector3(0.5, 0.1, 1), Vector3(-0.6, 0.2, -1),
		Vector3(1, 1, 1), Vector3(-1, 1, -1)
	]
	for raw_d in test_dirs:
		var d: Vector3 = raw_d.normalized()
		var p: Dictionary = VegetationSpawnerClass._project_dir_to_cube_face(d)
		var back: Vector3 = TerrainChunkClass.get_cube_point(int(p["face"]), float(p["u"]), float(p["v"])).normalized()
		_check(d.distance_to(back) < 0.0005, "Cube-sphere round-trip mismatch on dir %s" % [d])

	var c_a: Dictionary = TerrainChunkClass.build_chunk_data(0, 7, 7, 16, 24, bm, false, false)
	var c_b: Dictionary = TerrainChunkClass.build_chunk_data(0, 8, 7, 16, 24, bm, false, false)
	var va: PackedVector3Array = c_a["verts"]
	var vb: PackedVector3Array = c_b["verts"]
	var stride: int = 25
	var max_seam_err: float = 0.0
	for row in range(stride):
		var right_edge_a: Vector3 = va[row * stride + 24]
		var left_edge_b: Vector3 = vb[row * stride + 0]
		max_seam_err = maxf(max_seam_err, right_edge_a.distance_to(left_edge_b))

	print("  ✓ Max Cube-Sphere chunk seam gap across 25 shared vertices: %.6fm" % max_seam_err)
	_check(max_seam_err < 0.001, "Adjacent chunks must share exact boundary positions")

func _test_biome_ecology_and_landmark_uniqueness(bm: BiomeManagerClass) -> void:
	print("\n--- 4. Verifying Biome Ecology Population & 1:1 Landmark Chunk Ownership ---")
	var biome_probes: Array[Dictionary] = [
		{"name": "Jungle", "dir": bm.get_scenic_start_location().normalized()},
		{"name": "Foothills", "dir": BiomeManagerClass.PLANET_LANDMARKS[5]["dir"]},
		{"name": "Mountain", "dir": BiomeManagerClass.PLANET_LANDMARKS[0]["dir"]},
		{"name": "Glacier", "dir": BiomeManagerClass.PLANET_LANDMARKS[1]["dir"]},
	]
	for bp in biome_probes:
		var d: Vector3 = (bp["dir"] as Vector3).normalized()
		var p: Dictionary = VegetationSpawnerClass._project_dir_to_cube_face(d)
		var f_idx: int = int(p["face"])
		var cx: int = clampi(int(floor(((float(p["u"]) + 1.0) * 0.5) * 16.0)), 0, 15)
		var cy: int = clampi(int(floor(((float(p["v"]) + 1.0) * 0.5) * 16.0)), 0, 15)
		var chunk = TerrainChunkClass.new(f_idx, cx, cy, 16, 24)
		root.add_child(chunk)
		var cdata: Dictionary = TerrainChunkClass.build_chunk_data(f_idx, cx, cy, 16, 24, bm, true, true)
		chunk.apply_chunk_data(cdata, true)

		var veg_data: Dictionary = cdata.get("veg_data", {})
		var mm: Dictionary = veg_data.get("multimeshes", {})
		var total_props: int = 0
		for k in mm.keys():
			total_props += (mm[k] as Array).size()
		var grass_n: int = (veg_data.get("grass_transforms", []) as Array).size()
		var tree_cols: int = (veg_data.get("tree_colliders", []) as Array).size()
		var rock_cols: int = (veg_data.get("rock_colliders", []) as Array).size()
		print("  %-9s chunk (%d,%d,%d): %d scatter props | %d grass tufts | %d tree + %d rock colliders" % [
			bp["name"], f_idx, cx, cy, total_props, grass_n, tree_cols, rock_cols
		])
		_check(total_props > 15, "%s chunk must contain rich ecology (got %d props)" % [bp["name"], total_props])
		if bp["name"] != "Glacier":
			_check(grass_n > 20, "%s chunk must populate wind grass tufts (got %d)" % [bp["name"], grass_n])
		else:
			var glacial_flora: int = (mm.get("frost_grass", []) as Array).size() + (mm.get("snowdrops", []) as Array).size() + (mm.get("glacier_crystal", []) as Array).size()
			_check(glacial_flora > 20, "Glacier chunk must populate frost flora/crystals (got %d)" % glacial_flora)
		_check(tree_cols + rock_cols > 5, "%s chunk must generate tree/rock colliders" % bp["name"])
		chunk.queue_free()

	# Verify exact 1:1 landmark ownership across ALL 1536 chunks
	var owned_counts: Dictionary = {}
	for lm in BiomeManagerClass.PLANET_LANDMARKS:
		owned_counts[lm["name"]] = 0

	for f_idx in range(6):
		for cx in range(16):
			for cy in range(16):
				var list: Array[Dictionary] = VegetationSpawnerClass.get_chunk_landmarks_spherical(f_idx, cx, cy, 16, bm)
				for entry in list:
					var lname: String = entry["name"]
					owned_counts[lname] = int(owned_counts.get(lname, 0)) + 1

	for lname in owned_counts.keys():
		_check(int(owned_counts[lname]) == 1, "Landmark '%s' owned by %d chunks (expected exactly 1)" % [lname, owned_counts[lname]])
	print("  ✓ Verified all 16 landmarks have exact 1:1 chunk ownership across all 1536 planetary chunks")

func _test_world_streamer_horizon_streaming(bm: BiomeManagerClass) -> void:
	print("\n--- 5. Verifying WorldStreamer Dynamic Horizon Load & Unload ---")
	var dummy_player := Node3D.new()
	var s_dir: Vector3 = bm.get_scenic_start_location().normalized()
	dummy_player.position = s_dir * (BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(s_dir))
	root.add_child(dummy_player)

	var streamer := WorldStreamerClass.new()
	streamer.biome_manager = bm
	streamer.set_target(dummy_player)
	root.add_child(streamer)
	await process_frame

	for _i in range(25):
		streamer._process(0.1)
		await create_timer(0.025).timeout

	var initial_chunks: int = streamer.loaded_chunks.size()
	print("  Initial loaded chunks at spawn: %d" % initial_chunks)
	_check(initial_chunks >= 12, "Expected initial horizon ring to load >= 12 chunks, got %d" % initial_chunks)

	var near_veg_count: int = 0
	var old_keys: Array = streamer.loaded_chunks.keys()
	for k in old_keys:
		var ch = streamer.loaded_chunks[k]
		if ch.veg_spawner and not ch.veg_spawner.multimesh_instances.is_empty():
			near_veg_count += 1
	_check(near_veg_count >= 4, "Expected nearby chunks to upgrade with vegetation/collision, got %d" % near_veg_count)

	# Teleport player to opposite hemisphere and pump ticks to trigger unload + reload
	var anti_dir: Vector3 = (-s_dir).normalized()
	dummy_player.position = anti_dir * (BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(anti_dir))
	for _i in range(30):
		streamer._process(0.1)
		await create_timer(0.025).timeout

	var post_chunks: int = streamer.loaded_chunks.size()
	var old_remaining: int = 0
	for k in old_keys:
		if streamer.loaded_chunks.has(k):
			old_remaining += 1
	print("  After antipodal teleport: %d loaded chunks (%d old spawn chunks remaining)" % [post_chunks, old_remaining])
	_check(post_chunks >= 9, "Expected antipodal chunks to stream in, got %d" % post_chunks)
	_check(old_remaining == 0, "Expected all far-side spawn chunks beyond horizon to unload, %d lingered" % old_remaining)

	streamer.queue_free()
	dummy_player.queue_free()
	await process_frame
	print("  ✓ WorldStreamer horizon streaming and cleanup verified")

func _test_expedition_map_topography(bm: BiomeManagerClass) -> void:
	print("\n--- 6. Verifying ExpeditionMap Topographic Survey Radar ---")
	var dummy_player := Node3D.new()
	var s_dir: Vector3 = bm.get_scenic_start_location().normalized()
	dummy_player.position = s_dir * (BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(s_dir))
	root.add_child(dummy_player)

	var map_ui := ExpeditionMapClass.new()
	root.add_child(map_ui)
	map_ui.set_context(dummy_player, bm)
	await process_frame

	map_ui.toggle_map()
	await process_frame

	_check(map_ui.is_open, "ExpeditionMap should open on toggle")
	_check(map_ui._topo_tex != null and map_ui._topo_img != null, "Topographic radar texture should generate on open")
	var img: Image = map_ui._topo_img
	_check(img.get_width() == ExpeditionMapClass.TOPO_RES and img.get_height() == ExpeditionMapClass.TOPO_RES,
		"Unexpected topographic buffer dimensions")

	var center_px: Color = img.get_pixel(ExpeditionMapClass.TOPO_RES / 2, ExpeditionMapClass.TOPO_RES / 2)
	var corner_px: Color = img.get_pixel(1, 1)
	_check(center_px.a > 0.7, "Center pixel of radar disc must be opaque terrain color")
	_check(corner_px.a < 0.05, "Outer corner outside radar circle must be transparent")

	var unique_samples: Dictionary = {}
	for y in range(24, ExpeditionMapClass.TOPO_RES - 24, 8):
		for x in range(24, ExpeditionMapClass.TOPO_RES - 24, 8):
			var c: Color = img.get_pixel(x, y)
			unique_samples[Vector3i(int(c.r * 50.0), int(c.g * 50.0), int(c.b * 50.0))] = true
	print("  Topographic radar buffer %dx%d | center=(%.2f,%.2f,%.2f) | tonal variation=%d" % [
		img.get_width(), img.get_height(), center_px.r, center_px.g, center_px.b, unique_samples.size()
	])
	_check(unique_samples.size() >= 12, "Topographic radar should show terrain relief/contour variation")

	map_ui.queue_free()
	dummy_player.queue_free()
	await process_frame
	print("  ✓ ExpeditionMap topographic survey texture & disc masking verified")
