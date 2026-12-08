extends SceneTree

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const SettlementLayoutClass = preload("res://scripts/world/settlement_layout.gd")
const DestructibleBuildingClass = preload("res://scripts/world/destructible_building.gd")
const EnterableBuildingClass = preload("res://scripts/world/enterable_building.gd")
const SettlementManagerClass = preload("res://scripts/world/settlement_manager.gd")

var _passes: int = 0
var _fails: int = 0

func _assert(cond: bool, msg: String) -> void:
	if cond:
		_passes += 1
		print("  [PASS] ", msg)
	else:
		_fails += 1
		printerr("  [FAIL] ", msg)

func _step_frames(n: int = 3) -> void:
	for _i in range(n):
		await physics_frame

func _init() -> void:
	call_deferred("_run_all")

func _run_all() -> void:
	print("======================================================================")
	print("🏙️🛣️ VERIFYING MULTI-BLOCK CITIES, GEODESIC HIGHWAYS & MULTIMESH STREAMING")
	print("======================================================================")

	# 1. Multi-seed Determinism, Topologies, Non-Overlap & Road Network Graph
	print("\n[1/5] Multi-Seed Urban Topologies & RoadNetwork Graph Check (seeds 42, 1337, 9001)...")
	var total_overlaps: int = 0
	var total_road_hits: int = 0
	var total_count_errs: int = 0
	var min_routes: int = 999
	var max_road_grade_deg: float = 0.0
	var total_unbridged_water: int = 0

	for wseed in [42, 1337, 9001]:
		var bm := BiomeManagerClass.new(wseed)
		var clusters: Array[Dictionary] = bm.get_settlement_clusters()
		for sc in clusters:
			var is_city: bool = (str(sc["kind"]) == "city")
			var lots: Array = sc["planned_lots"]
			var gates: Array = sc["entry_gates"]
			var geom: Dictionary = sc["layout_geom"]
			if is_city and (lots.size() < 16 or lots.size() > 24 or gates.size() < 3 or gates.size() > 4):
				total_count_errs += 1
			if (not is_city) and (lots.size() < 7 or lots.size() > 10 or gates.size() != 2):
				total_count_errs += 1
			for i in range(lots.size()):
				var la: Dictionary = lots[i]
				if SettlementLayoutClass._hits_road_or_park(geom, la["pos"], la["raw_ext"], float(la["rot_y"])):
					total_road_hits += 1
				for j in range(i + 1, lots.size()):
					var lb: Dictionary = lots[j]
					if SettlementLayoutClass._sat_obbs_overlap(la["pos"], la["raw_ext"], float(la["rot_y"]), lb["pos"], lb["raw_ext"], float(lb["rot_y"]), 0.5):
						total_overlaps += 1

		var rn = bm.road_network
		if rn == null:
			min_routes = 0
		else:
			min_routes = mini(min_routes, rn.get_routes().size())
			for seg in rn.segments:
				var dh: float = absf(float(seg["h1"]) - float(seg["h0"]))
				var dl: float = maxf(float(seg["len_m"]), 1.0)
				max_road_grade_deg = maxf(max_road_grade_deg, rad_to_deg(atan2(dh, dl)))
				if not bool(seg["is_bridge"]) and (float(seg["h0"]) < BiomeManagerClass.WATER_LEVEL - 0.8 or float(seg["h1"]) < BiomeManagerClass.WATER_LEVEL - 0.8):
					total_unbridged_water += 1

	_assert(total_overlaps == 0 and total_road_hits == 0, "Zero lot overlaps & road/park encroachments across 3 seeds (overlaps=%d, road_hits=%d)" % [total_overlaps, total_road_hits])
	_assert(total_count_errs == 0, "All 12 cities/villages match dense multi-block lot & gate ranges across 3 seeds (errs=%d)" % total_count_errs)
	_assert(min_routes >= 11, "RoadNetwork builds connected highway + village feeder graph across all seeds (min_routes=%d)" % min_routes)
	_assert(max_road_grade_deg < 16.5 and total_unbridged_water == 0, "All highways stay drivable with safe bridges over deep water (max_grade=%.2f deg, unbridged=%d)" % [max_road_grade_deg, total_unbridged_water])

	# 2. Boot Full Main Scene & Inspect Compound Cities + MultiMesh Props
	print("\n[2/5] Booting scenes/main.tscn & Streaming Expanded Multi-Block City...")
	var main_scn: PackedScene = load("res://scenes/main.tscn")
	_assert(main_scn != null, "scenes/main.tscn loads cleanly")
	var main_game: Node = main_scn.instantiate()
	root.add_child(main_game)
	await _step_frames(18)

	var ws: WorldStreamer = main_game.get("world_streamer") as WorldStreamer
	var bm: BiomeManagerClass = ws.biome_manager
	var dm = ws.destruction_manager
	var sm: SettlementManagerClass = ws.settlement_manager
	var pc: CharacterBody3D = main_game.get("player_character") as CharacterBody3D
	var car: VehicleBody3D = main_game.get("active_vehicle") as VehicleBody3D
	var exp_map = main_game.get("expedition_map")

	_assert(SettlementManagerClass.STREAM_IN_DIST_M == 520.0 and SettlementManagerClass.UNLOAD_DIST_M == 660.0,
		"SettlementManager streaming radii upgraded (load=%.0fm, unload=%.0fm)" % [SettlementManagerClass.STREAM_IN_DIST_M, SettlementManagerClass.UNLOAD_DIST_M])
	_assert(exp_map != null and exp_map.get("road_polylines") != null and (exp_map.get("road_polylines") as Array).size() >= 11,
		"ExpeditionMap displays all inter-biome highways & feeders (%d routes)" % (exp_map.get("road_polylines") as Array).size())

	var cities_by_biome: Dictionary = {}
	for sc in bm.get_settlement_clusters():
		if str(sc["kind"]) == "city":
			cities_by_biome[str(sc["biome_key"])] = sc

	_assert(cities_by_biome.size() == 4, "All 4 distinct Biome Capital Cities indexed (%d)" % cities_by_biome.size())
	_assert(
		int(cities_by_biome["jungle"]["variant"]) == SettlementLayoutClass.VariantKind.CITY_GRID_RING
		and int(cities_by_biome["foothills"]["variant"]) == SettlementLayoutClass.VariantKind.CITY_BOULEVARD_DISTRICTS
		and int(cities_by_biome["mountain"]["variant"]) == SettlementLayoutClass.VariantKind.CITY_RADIAL_HUB
		and int(cities_by_biome["glacier"]["variant"]) == SettlementLayoutClass.VariantKind.CITY_RADIAL_HUB,
		"Each biome city uses its assigned distinct urban topology"
	)

	# Stream jungle_city_0 asynchronously over frames and check MultiMesh + compound buildings
	var j_city: Dictionary = cities_by_biome["jungle"]
	var jc_dir: Vector3 = j_city["dir"]
	var jc_pos: Vector3 = bm.get_planet_surface_pos(jc_dir)
	var jc_up: Vector3 = jc_dir
	pc.global_position = jc_pos + jc_up * 2.0
	car.global_position = jc_pos + jc_up * 1.4
	if car.has_method("align_to_planet_up"):
		car.call("align_to_planet_up", jc_dir)

	ws.update_streaming(true)
	sm.update_streaming(jc_pos, false)
	for _i in range(45):
		await _step_frames(1)
		ws.update_streaming(false)
		sm.update_streaming(jc_pos, false)

	var active_jc: Dictionary = sm.active_clusters.get("jungle_city_0", {})
	var jc_bldgs: Array = active_jc.get("buildings", [])
	_assert(jc_bldgs.size() >= 16, "jungle_city_0 streamed >= 16 buildings cleanly within budget (got %d)" % jc_bldgs.size())

	var saw_compound: bool = false
	var saw_rooftop_or_storefront: bool = false
	var saw_weather_overlay: bool = false
	for b in jc_bldgs:
		if b is DestructibleBuildingClass:
			var db := b as DestructibleBuildingClass
			if db.footprint_shape in ["L_SHAPE", "U_COURTYARD", "SETBACK_TOWER"]:
				saw_compound = true
			for pr in db.pieces:
				if pr.mesh_key in ["wall_storefront", "wall_recessed_entry", "roof_parapet", "roof_ac_unit", "roof_water_tank", "roof_comm_mast", "roof_thermal_stack"]:
					saw_rooftop_or_storefront = true
		elif b is EnterableBuildingClass:
			var eb := b as EnterableBuildingClass
			if not eb._solid_meshes.is_empty():
				var sm_mi := eb._solid_meshes[0] as MeshInstance3D
				var active_mat := sm_mi.get_active_material(0)
				if active_mat is ShaderMaterial and sm_mi.material_overlay == null:
					saw_weather_overlay = true
	_assert(saw_compound, "Compound building footprints (L_SHAPE / U_COURTYARD / SETBACK_TOWER) spawned in city")
	_assert(saw_rooftop_or_storefront, "Ground storefronts, recessed entries, parapets & rooftop accessories spawned")
	_assert(saw_weather_overlay, "EnterableBuildings use single-pass biome_weather ShaderMaterial without overlay")

	var jc_node: Node3D = active_jc.get("node", null)
	var mm_nodes: Array[Node] = jc_node.find_children("*", "MultiMeshInstance3D", true, false) if jc_node else []
	var total_mm_instances: int = 0
	for mmi in mm_nodes:
		if (mmi as MultiMeshInstance3D).multimesh:
			total_mm_instances += (mmi as MultiMeshInstance3D).multimesh.instance_count
	var jc_props: Array = active_jc.get("props", [])
	_assert(mm_nodes.size() >= 3 and total_mm_instances >= 20, "MultiMeshInstance3D prop batching active (%d batches, %d instances)" % [mm_nodes.size(), total_mm_instances])

	# Verify MultiMesh prop breaks on explosion and hides instance transform cleanly
	var target_mm_prop: Dictionary = {}
	for pr in jc_props:
		if pr.get("mm", null) != null:
			target_mm_prop = pr
			break
	_assert(not target_mm_prop.is_empty(), "MultiMesh prop tracks collider & instance index for destruction")
	if not target_mm_prop.is_empty():
		var pr_pos: Vector3 = target_mm_prop["pos"]
		var exp_res: Dictionary = sm.apply_explosion_damage(pr_pos, 4.0, 220.0)
		_assert(bool(target_mm_prop.get("broken", false)) and bool(exp_res.get("hit", false)), "Explosion breaks MultiMesh batched street prop and disables collider")

	# 3. Vehicle Paved Traction & Inter-Biome Highway Drive + Road Cratering
	print("\n[3/5] Verifying Paved City & Highway Driving Grip + Roadway Cratering...")
	# Drive on city avenue
	var ave_dir: Vector3 = SettlementLayoutClass.local_xz_to_dir(j_city, Vector2(28.0, 0.0), BiomeManagerClass.PLANET_RADIUS)
	var ave_pos: Vector3 = bm.get_planet_surface_pos(ave_dir)
	car.global_position = ave_pos + ave_dir * 0.85
	car.linear_velocity = Vector3.ZERO
	car.set_synthetic_input(1.0, 0.0, 0.0, false)
	for _k in range(18):
		await _step_frames(1)
	car.clear_synthetic_input()
	var city_surf_name: String = str(car.get("current_surface_name"))
	var city_fric: float = float(car.get("surface_friction_factor"))
	_assert(city_surf_name in ["City Boulevard", "Paved Street"] and city_fric > 1.0,
		"Vehicle detects paved city street & firm grip (surf='%s', mu=%.2f)" % [city_surf_name, city_fric])

	# Deform city road & plaza ground with RPG crater
	var h_city_road_pre: float = bm.get_height_3d(ave_dir)
	dm.stamp_crater(ave_pos, 3.2, 1.10, 0.04, 0.85, 10.0, bm)
	var h_city_road_post: float = bm.get_height_3d(ave_dir)
	_assert(h_city_road_post < h_city_road_pre - 0.50, "City arterial road ground remains 100%% destructible (h=%.2fm -> %.2fm)" % [h_city_road_pre, h_city_road_post])

	# Move vehicle onto an inter-biome highway outside any settlement
	var hwy_seg: Dictionary = {}
	for seg in bm.road_network.segments:
		var m_d: Vector3 = seg["mid_dir"]
		if not bool(seg["is_bridge"]) and bm.get_settlement_at_dir(m_d, 35.0).is_empty():
			hwy_seg = seg
			break
	_assert(not hwy_seg.is_empty(), "Located open inter-biome highway segment outside settlements")
	var hwy_dir: Vector3 = hwy_seg["mid_dir"]
	var hwy_pos: Vector3 = bm.get_planet_surface_pos(hwy_dir)
	car.global_position = hwy_pos + hwy_dir * 0.90
	car.linear_velocity = Vector3.ZERO
	ws.update_streaming(true)
	sm.update_streaming(hwy_pos, true)
	car.set_synthetic_input(1.0, 0.0, 0.0, false)
	for _k in range(18):
		await _step_frames(1)
	car.clear_synthetic_input()
	var hwy_surf_name: String = str(car.get("current_surface_name"))
	var hwy_fric: float = float(car.get("surface_friction_factor"))
	var hwy_mud: float = float(car.get("mud_accumulation"))
	_assert(hwy_fric > 1.0 and hwy_surf_name != "Planetary Terrain" and hwy_mud < 0.05,
		"Vehicle drives on Inter-Biome Highway with paved traction (surf='%s', mu=%.2f, mud=%.3f)" % [hwy_surf_name, hwy_fric, hwy_mud])

	# Crater the inter-biome highway!
	var h_hwy_pre: float = bm.get_height_3d(hwy_dir)
	dm.stamp_crater(hwy_pos, 3.5, 1.15, 0.04, 0.85, 10.0, bm)
	var h_hwy_post: float = bm.get_height_3d(hwy_dir)
	_assert(h_hwy_post < h_hwy_pre - 0.50, "Inter-Biome Highway surface craters & deforms (h=%.2fm -> %.2fm)" % [h_hwy_pre, h_hwy_post])

	# 4. Stream Roadside Anchors & Cross-Biome Capitals (Foothills, Mountain, Glacier)
	print("\n[4/5] Verifying Cross-Biome Cities, Roadside Anchors & Streaming Unload...")
	var rs_anchors: Array = bm.road_network.get_roadside_clusters()
	_assert(rs_anchors.size() >= 30, "RoadNetwork generated sparse roadside highway furniture anchors (count=%d)" % rs_anchors.size())
	if not rs_anchors.is_empty():
		var anc0: Dictionary = rs_anchors[0]
		var anc_pos: Vector3 = bm.get_planet_surface_pos(anc0["dir"])
		sm.update_streaming(anc_pos, true)
		_assert(sm.active_roadside.has(str(anc0["id"])), "SettlementManager streamed roadside highway furniture cluster (%s)" % str(anc0["kind"]))

	var city_stream_ok: bool = true
	var step_samples: Array[float] = []
	for bk in ["foothills", "mountain", "glacier"]:
		var cs: Dictionary = cities_by_biome[bk]
		var cid: String = str(cs["id"])
		var cdir: Vector3 = cs["dir"]
		var cpos: Vector3 = bm.get_planet_surface_pos(cdir)
		var rgt: Vector3 = cdir.cross(Vector3.UP if absf(cdir.y) < 0.9 else Vector3.RIGHT).normalized()
		pc.global_position = cpos + cdir * 2.0
		car.global_position = cpos + cdir * 1.5
		ws.update_streaming(true)
		# Drain fixed-timestep catchup from cross-planet synchronous teleport before benchmarking active streaming
		await _step_frames(5)
		for _f in range(36):
			var probe_pos: Vector3 = cpos + rgt * (float(_f) * 3.0)
			pc.global_position = probe_pos + cdir * 2.0
			var t0: int = Time.get_ticks_usec()
			ws.update_streaming(false)
			sm.update_streaming(probe_pos, false)
			step_samples.append(float(Time.get_ticks_usec() - t0) / 1000.0)
			await _step_frames(1)
		var bcnt: int = (sm.active_clusters.get(cid, {}).get("buildings", []) as Array).size()
		if bcnt < 14:
			city_stream_ok = false
			printerr("    City %s streamed only %d buildings" % [cid, bcnt])
	_assert(city_stream_ok, "All 4 Biome Cities stream expanded multi-block skylines across the globe")
	_assert(not sm.active_clusters.has("jungle_city_0"), "Jungle city unloaded cleanly beyond 660m unload radius")

	# 5. Frame Budget Check during Active Streaming
	print("\n[5/5] Checking Streaming Frame Budget...")
	step_samples.sort()
	var sum_ms: float = 0.0
	for ms in step_samples:
		sum_ms += ms
	var avg_ms: float = sum_ms / maxf(1.0, float(step_samples.size()))
	var p95_ms: float = step_samples[int(float(step_samples.size()) * 0.95)] if not step_samples.is_empty() else avg_ms
	_assert(avg_ms < 12.0 and p95_ms < 22.0,
		"Cross-biome city & highway streaming within frame budget (avg=%.2fms, p95=%.2fms)" % [avg_ms, p95_ms])

	main_game.queue_free()
	await physics_frame

	print("\n======================================================================")
	print("SUMMARY: %d PASSED, %d FAILED" % [_passes, _fails])
	print("======================================================================")
	quit(0 if _fails == 0 else 1)
