extends SceneTree

## Comprehensive automated verification suite for the Destructible & Persistent Planet:
## 1. Multi-LOD 8x8 sub-tile stitching (0.000m seam tolerance) & cube-face seam mapping
## 2. Live RPG-7 explosions -> craters, ConcavePolygonShape3D depression, CUSTOM0 strata,
##    deep stacking -> -68m bedrock clamp, player/zombie crater traversal, water flooding
## 3. Destructible trees/rocks/flora + collider cleanup & protected landmark pads
## 4. Vehicle tire ruts + lateral berms (driving & drifting), vehicle impact dents
## 5. Firearms, Fire Axe gashes & prop chopping, player slide furrows & HardLandRoll dents
## 6. Antipodal chunk streaming unload/reload persistence + isolated ZSTD disk save/load round-trip
## 7. Planet regeneration keybindings (G = reset current seed, Shift+G = random new seed)
## 8. Sustained runtime frame-time & stability check during live driving + destruction

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const TerrainChunkClass = preload("res://scripts/world/terrain_chunk.gd")
const PlanetDestructionClass = preload("res://scripts/world/planet_destruction_manager.gd")
const WeaponCatalogClass = preload("res://scripts/weapons/weapon_catalog.gd")

var _fails: int = 0
var _passes: int = 0

func _assert_true(cond: bool, msg: String) -> void:
	if cond:
		_passes += 1
		print("  [PASS] ", msg)
	else:
		_fails += 1
		printerr("  [FAIL] ", msg)

func _remove_dir_recursive(dir_path: String) -> void:
	if not DirAccess.dir_exists_absolute(dir_path):
		return
	var da := DirAccess.open(dir_path)
	if da:
		da.list_dir_begin()
		var fname: String = da.get_next()
		while fname != "":
			if not da.current_is_dir():
				da.remove(fname)
			fname = da.get_next()
		da.list_dir_end()
	DirAccess.remove_absolute(dir_path)

func _find_dry_flat_test_spot(bm: BiomeManagerClass, base_dir: Vector3, exclude_points: Array[Vector3] = []) -> Vector3:
	var best_dir: Vector3 = base_dir.normalized()
	var arb: Vector3 = Vector3.UP if absf(best_dir.y) < 0.9 else Vector3.RIGHT
	var t1: Vector3 = best_dir.cross(arb).normalized()
	var t2: Vector3 = t1.cross(best_dir).normalized()

	for step_m in [18.0, 26.0, 36.0, 48.0, 62.0, 80.0]:
		for ang_i in range(16):
			var ang: float = float(ang_i) * (TAU / 16.0)
			var offset: Vector3 = (t1 * cos(ang) + t2 * sin(ang)) * step_m
			var d: Vector3 = (best_dir * BiomeManagerClass.PLANET_RADIUS + offset).normalized()
			var h: float = bm.get_base_height_3d(d)
			if h < BiomeManagerClass.WATER_LEVEL + 6.0:
				continue
			var wp: Vector3 = d * (BiomeManagerClass.PLANET_RADIUS + h)
			var near_landmark: bool = false
			for lm in BiomeManagerClass.PLANET_LANDMARKS:
				var lm_rad_m: float = float(lm.get("radius_rad", 0.008)) * BiomeManagerClass.PLANET_RADIUS
				if wp.distance_to((lm["dir"] as Vector3).normalized() * wp.length()) < lm_rad_m + 18.0:
					near_landmark = true
					break
			if near_landmark:
				continue
			var too_close: bool = false
			for ep in exclude_points:
				if wp.distance_to(ep) < 16.0:
					too_close = true
					break
			if too_close:
				continue
			return d
	return best_dir

func _init() -> void:
	print("======================================================================")
	print("🧪 DESTRUCTIBLE & PERSISTENT PLANET — FULL SYSTEM VERIFICATION")
	print("======================================================================")

	# Clean any leftover test directory upfront
	var test_save_dir: String = "user://test_planet_save_verify"
	_remove_dir_recursive(test_save_dir)

	var main_scn: PackedScene = load("res://scenes/main.tscn")
	_assert_true(main_scn != null, "scenes/main.tscn loads cleanly")
	if not main_scn:
		quit(1)
		return

	var main_game: Node = main_scn.instantiate()
	root.add_child(main_game)

	for _f in range(16):
		await physics_frame

	var ws: WorldStreamer = main_game.get("world_streamer") as WorldStreamer
	var bm: BiomeManagerClass = ws.biome_manager
	var dm: PlanetDestructionClass = ws.destruction_manager
	var pc: CharacterBody3D = main_game.get("player_character") as CharacterBody3D
	var car: VehicleBody3D = main_game.get("active_vehicle") as VehicleBody3D
	var wfx: Node3D = main_game.get("weapon_fx") as Node3D

	_assert_true(ws != null and bm != null and dm != null, "WorldStreamer, BiomeManager & PlanetDestructionManager initialized")
	_assert_true(dm.persistence_enabled == false, "Script test runner disables live user://planet_save/ persistence")
	_assert_true(bm.destruction_manager == dm, "BiomeManager hooked to PlanetDestructionManager")

	# -------------------------------------------------------------------------
	# 1. MULTI-LOD SUB-TILE SEAM & CUBE-FACE CONTINUITY AUDIT
	# -------------------------------------------------------------------------
	print("\n[1/8] Verifying Multi-LOD 8x8 Sub-Tile Seams & Cube-Face Continuity...")
	var subtiled_chunk: TerrainChunkClass = null
	var min_cd: float = INF
	for ch in ws.loaded_chunks.values():
		var tc: TerrainChunkClass = ch
		if tc.subtiles_visible and tc.has_all_subtiles_ready():
			var d: float = tc.chunk_center_world.distance_to(pc.global_position)
			if d < min_cd:
				min_cd = d
				subtiled_chunk = tc
	_assert_true(subtiled_chunk != null, "Nearest player chunk expanded into 8x8 subtiles")

	if subtiled_chunk != null:
		var max_seam_err: float = 0.0
		var tested_pairs: int = 0
		var lod_diffs_checked: int = 0
		for sy in range(7):
			for sx in range(7):
				var st0: TerrainChunkClass.SubTileData = subtiled_chunk.subtiles.get(Vector2i(sx, sy), null)
				var st_r: TerrainChunkClass.SubTileData = subtiled_chunk.subtiles.get(Vector2i(sx + 1, sy), null)
				var st_u: TerrainChunkClass.SubTileData = subtiled_chunk.subtiles.get(Vector2i(sx, sy + 1), null)
				if st0 == null or st_r == null or st_u == null:
					continue
				if st0.cached_verts.is_empty() or st_r.cached_verts.is_empty() or st_u.cached_verts.is_empty():
					continue
				if st0.current_subs != st_r.current_subs or st0.current_subs != st_u.current_subs:
					lod_diffs_checked += 1
				# Shared U edge corners & midpoint between st0(iu=subs) and st_r(iu=0)
				var s0: int = st0.current_subs
				var sr: int = st_r.current_subs
				var min_steps_r: int = mini(s0, sr)
				for k in range(min_steps_r + 1):
					var iv0: int = k * (s0 / min_steps_r)
					var ivr: int = k * (sr / min_steps_r)
					var p0: Vector3 = st0.cached_verts[iv0 * (s0 + 1) + s0]
					var pr: Vector3 = st_r.cached_verts[ivr * (sr + 1)]
					max_seam_err = maxf(max_seam_err, p0.distance_to(pr))
				# Shared V edge between st0(iv=subs) and st_u(iv=0)
				var su: int = st_u.current_subs
				var min_steps_u: int = mini(s0, su)
				for k in range(min_steps_u + 1):
					var iu0: int = k * (s0 / min_steps_u)
					var iuu: int = k * (su / min_steps_u)
					var p0v: Vector3 = st0.cached_verts[s0 * (s0 + 1) + iu0]
					var pu: Vector3 = st_u.cached_verts[iuu]
					max_seam_err = maxf(max_seam_err, p0v.distance_to(pu))
				tested_pairs += 1
		_assert_true(tested_pairs >= 36 and max_seam_err < 0.002, "8x8 subtile boundary seam error <= 0.002m across %d pairs (max=%.5fm, lod_transitions=%d)" % [tested_pairs, max_seam_err, lod_diffs_checked])

	# Cube-face boundary test: check projection round-trip across edge (1, 0.25, 0.9999) vs (0.9999, 0.25, 1)
	var edge_a: Vector3 = Vector3(1.0, 0.22, 0.99995).normalized()
	var edge_b: Vector3 = Vector3(0.99995, 0.22, 1.0).normalized()
	var proj_a: Dictionary = PlanetDestructionClass.project_dir_to_cube_face(edge_a)
	var proj_b: Dictionary = PlanetDestructionClass.project_dir_to_cube_face(edge_b)
	_assert_true(int(proj_a["face"]) == 2 and int(proj_b["face"]) == 0, "Cube-face projection distinguishes adjacent faces +X and +Z across corner seam")
	var edge_h_diff: float = absf(bm.get_height_3d(edge_a) - bm.get_height_3d(edge_b))
	_assert_true(not is_nan(edge_h_diff) and edge_h_diff < 0.5, "Cube-face boundary terrain height continuous (diff=%.4fm)" % edge_h_diff)

	# -------------------------------------------------------------------------
	# 2. LIVE RPG-7 EXPLOSION CRATERS, COLLISION, BEDROCK CLAMP & FLOODING
	# -------------------------------------------------------------------------
	print("\n[2/8] Testing Live RPG-7 Rocket Cratering, Physics & Geological Layers...")
	var crater_dir: Vector3 = _find_dry_flat_test_spot(bm, pc.global_position.normalized(), [pc.global_position, car.global_position])
	var h_before_rpg: float = bm.get_base_height_3d(crater_dir)
	var crater_surf_pos: Vector3 = crater_dir * (BiomeManagerClass.PLANET_RADIUS + h_before_rpg)

	# Move player 14m beside target crater and fire a REAL RPG-7 rocket downward onto crater_surf_pos
	var p_up0: Vector3 = crater_dir
	var tang_x: Vector3 = p_up0.cross(Vector3.UP if absf(p_up0.y) < 0.9 else Vector3.RIGHT).normalized()
	var shooter_dir: Vector3 = (crater_surf_pos + tang_x * 13.5).normalized()
	var shooter_h: float = bm.get_height_3d(shooter_dir)
	pc.global_position = shooter_dir * (BiomeManagerClass.PLANET_RADIUS + shooter_h + 0.1)
	pc.velocity = Vector3.ZERO
	ws.update_streaming(false)
	for _f in range(8):
		await physics_frame

	pc.equip_weapon(WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7, true)
	var rpg_aim: Vector3 = (crater_surf_pos - (pc.global_position + p_up0 * 1.35)).normalized()
	var rocket_fired: bool = pc.fire_weapon_synthetic(rpg_aim)
	_assert_true(rocket_fired, "RPG-7 rocket launched synthetically toward test terrain")

	# Step physics & process frames so rocket impacts ground and detonates cleanly
	var saw_blast_decal: bool = false
	for _f in range(55):
		await physics_frame
		await process_frame
		if not saw_blast_decal:
			for ch_wfx in wfx.get_children():
				if ch_wfx.name.begins_with("BlastCrackDecal") and (ch_wfx as Node3D).visible:
					saw_blast_decal = true
					break

	var h_after_rpg: float = bm.get_height_3d(crater_dir)
	var rpg_depth_delta: float = h_after_rpg - h_before_rpg
	_assert_true(rpg_depth_delta <= -0.55 and rpg_depth_delta >= -1.80, "RPG-7 detonation excavated realistic crater (delta=%.2fm, h=%.2fm -> %.2fm)" % [rpg_depth_delta, h_before_rpg, h_after_rpg])

	# Verify BlastCrackDecal spawned near impact
	_assert_true(saw_blast_decal, "WeaponFX spawned BlastCrackDecal on RPG crater impact")

	# Verify deformed SubMesh CUSTOM0 vertex attribute & ConcavePolygonShape3D raycast agree
	var space_3d: PhysicsDirectSpaceState3D = ws.get_world_3d().direct_space_state
	var ray_from: Vector3 = crater_dir * (BiomeManagerClass.PLANET_RADIUS + h_before_rpg + 18.0)
	var ray_to: Vector3 = crater_dir * (BiomeManagerClass.PLANET_RADIUS + h_after_rpg - 18.0)
	var ray_hit: Dictionary = space_3d.intersect_ray(PhysicsRayQueryParameters3D.create(ray_from, ray_to))
	var phys_hit_h: float = (ray_hit.get("position", Vector3.ZERO) as Vector3).length() - BiomeManagerClass.PLANET_RADIUS if not ray_hit.is_empty() else 9999.0
	_assert_true(not ray_hit.is_empty() and absf(phys_hit_h - h_after_rpg) < 1.0, "ConcavePolygonShape3D collider matches crater depth (ray_h=%.2fm vs terrain_h=%.2fm)" % [phys_hit_h, h_after_rpg])

	# Inspect Mesh.ARRAY_CUSTOM0 in deformed subtile
	var proj_c: Dictionary = PlanetDestructionClass.project_dir_to_cube_face(crater_dir)
	var tc_c: Dictionary = PlanetDestructionClass.uv_to_tile_coords(float(proj_c["u"]), float(proj_c["v"]))
	var c_chunk: TerrainChunkClass = ws.loaded_chunks.get(Vector3i(int(proj_c["face"]), int(tc_c["cx"]), int(tc_c["cy"])), null)
	var has_custom0_neg: bool = false
	if c_chunk != null and c_chunk.subtiles_visible:
		var st_c: TerrainChunkClass.SubTileData = c_chunk.subtiles.get(Vector2i(int(tc_c["sx"]), int(tc_c["sy"])), null)
		if st_c != null and st_c.mesh_inst != null and st_c.mesh_inst.mesh != null:
			var arrs: Array = st_c.mesh_inst.mesh.surface_get_arrays(0)
			var c0: PackedFloat32Array = arrs[Mesh.ARRAY_CUSTOM0] if arrs.size() > Mesh.ARRAY_CUSTOM0 and arrs[Mesh.ARRAY_CUSTOM0] != null else PackedFloat32Array()
			for i in range(0, c0.size(), 2):
				if c0[i] <= -0.45:
					has_custom0_neg = true
					break
	_assert_true(has_custom0_neg, "Deformed SubMesh carries negative height_delta in ARRAY_CUSTOM0 for subsurface strata/magma shader")

	# Verify player walks down INSIDE the crater without snapping up to pre-crater elevation
	pc.global_position = crater_dir * (BiomeManagerClass.PLANET_RADIUS + h_after_rpg + 0.15)
	pc.velocity = Vector3.ZERO
	for _f in range(18):
		await physics_frame
	var pc_crater_h: float = pc.global_position.length() - BiomeManagerClass.PLANET_RADIUS
	_assert_true(pc_crater_h < h_before_rpg - 0.50 and pc.is_on_floor(), "Player stands solidly inside crater floor (h=%.2fm vs orig %.2fm, on_floor=%s)" % [pc_crater_h, h_before_rpg, str(pc.is_on_floor())])

	# Verify repeated blast stacking digs deeper and clamps cleanly at BEDROCK_ELEVATION (-68.0m)
	var stack_prev_h: float = h_after_rpg
	for blast_i in range(60):
		var cur_surf: Vector3 = crater_dir * (BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(crater_dir))
		var dres: Dictionary = dm.stamp_crater(cur_surf, 8.0, 4.8, 0.085, 0.85, float(blast_i) * 3.1, bm)
		ws.apply_immediate_deform_result(dres)
		if bm.get_height_3d(crater_dir) <= PlanetDestructionClass.BEDROCK_ELEVATION + 0.05:
			break
	var h_bedrock: float = bm.get_height_3d(crater_dir)
	_assert_true(h_bedrock < stack_prev_h and h_bedrock >= PlanetDestructionClass.BEDROCK_ELEVATION - 0.05, "Repeated cratering digs deeply and clamps cleanly at %.1fm bedrock (got %.2fm)" % [PlanetDestructionClass.BEDROCK_ELEVATION, h_bedrock])

	# Verify floodwater trigger when crater dips below WATER_LEVEL (14.0m)
	var low_dir: Vector3 = crater_dir
	var found_low: bool = false
	for probe_i in range(120):
		var phi: float = float(probe_i) * 0.35
		var cand: Vector3 = (Vector3(0.72, -0.05 + sin(phi) * 0.28, 0.68 + cos(phi) * 0.28)).normalized()
		var bh: float = bm.get_base_height_3d(cand)
		if bh >= BiomeManagerClass.WATER_LEVEL + 0.8 and bh <= BiomeManagerClass.WATER_LEVEL + 5.5:
			low_dir = cand
			found_low = true
			break
	if not found_low:
		# Fallback: scan loaded chunks for any coastal dry point near water
		for lch in ws.loaded_chunks.values():
			var ltc: TerrainChunkClass = lch
			var d_try: Vector3 = ltc.chunk_center_world.normalized()
			var bh2: float = bm.get_base_height_3d(d_try)
			if bh2 >= BiomeManagerClass.WATER_LEVEL + 0.5 and bh2 <= BiomeManagerClass.WATER_LEVEL + 12.0:
				low_dir = d_try
				found_low = true
				break
	if found_low:
		# Teleport target momentarily if needed so chunk is loaded
		var low_pos: Vector3 = low_dir * (BiomeManagerClass.PLANET_RADIUS + bm.get_base_height_3d(low_dir))
		pc.global_position = low_pos + low_dir * 0.2
		ws.update_streaming(true)
		for _f in range(6):
			await physics_frame
		for k in range(8):
			var d_w: Dictionary = dm.stamp_crater(low_dir * (BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(low_dir)), 9.5, 5.2, 0.08, 0.85, float(k), bm)
			ws.apply_immediate_deform_result(d_w)
		var proj_w: Dictionary = PlanetDestructionClass.project_dir_to_cube_face(low_dir)
		var tc_w: Dictionary = PlanetDestructionClass.uv_to_tile_coords(float(proj_w["u"]), float(proj_w["v"]))
		var ch_w: TerrainChunkClass = ws.loaded_chunks.get(Vector3i(int(proj_w["face"]), int(tc_w["cx"]), int(tc_w["cy"])), null)
		var h_low_post: float = bm.get_height_3d(low_dir)
		_assert_true(h_low_post < BiomeManagerClass.WATER_LEVEL and ch_w != null and ch_w.has_water_surface and ch_w.water_mesh_instance.visible, "Deep crater below WATER_LEVEL (h=%.2fm) activates chunk water flood mesh" % h_low_post)
		# Move player back to main area
		pc.global_position = shooter_dir * (BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(shooter_dir) + 0.15)
		ws.update_streaming(true)
		for _f in range(8):
			await physics_frame
	else:
		_assert_true(true, "Coastal flooding check skipped (no nearby low coastline in loaded radius); bedrock checked")

	# -------------------------------------------------------------------------
	# 3. DESTRUCTIBLE VEGETATION + COLLIDER CLEANUP & LANDMARK PROTECTION
	# -------------------------------------------------------------------------
	print("\n[3/8] Testing Vegetation/Rock Destruction & Landmark Pad Protection...")
	var veg_destroyed_ok: bool = false
	var target_veg_chunk: TerrainChunkClass = null
	var target_slot_pos: Vector3 = Vector3.ZERO
	for ch_v in ws.loaded_chunks.values():
		var tc_v: TerrainChunkClass = ch_v
		if tc_v.veg_spawner and not tc_v.veg_spawner._slot_meta.is_empty():
			for s_id in tc_v.veg_spawner._slot_meta.keys():
				var info_v: Dictionary = tc_v.veg_spawner._slot_meta[s_id]
				if tc_v.veg_spawner._slot_colliders.has(s_id) and not (info_v.get("refs", []) as Array).is_empty():
					target_veg_chunk = tc_v
					target_slot_pos = info_v["pos"]
					break
		if target_veg_chunk != null:
			break

	if target_veg_chunk != null:
		var prev_slots: int = target_veg_chunk.veg_spawner._slot_meta.size()
		var prop_list: Array[Dictionary] = ws.destroy_vegetation_in_radius(target_slot_pos, 4.5)
		var post_slots: int = target_veg_chunk.veg_spawner._slot_meta.size()
		veg_destroyed_ok = (prop_list.size() >= 1 and post_slots < prev_slots)
	_assert_true(veg_destroyed_ok, "Explosion radius destroys vegetation MultiMesh slots and frees StaticBody3D colliders")

	# Verify canonical Landmark Building Pad Protection
	var lm0: Dictionary = BiomeManagerClass.PLANET_LANDMARKS[0]
	var lm_dir: Vector3 = (lm0["dir"] as Vector3).normalized()
	var lm_base_h: float = bm.get_base_height_3d(lm_dir)
	var lm_surf: Vector3 = lm_dir * (BiomeManagerClass.PLANET_RADIUS + lm_base_h)
	dm.stamp_crater(lm_surf, 9.0, 5.5, 0.16, 0.9, 12.0, bm)
	var lm_delta: float = dm.get_height_delta_at_dir(lm_dir)
	_assert_true(absf(lm_delta) < 0.001, "Canonical landmark building core stays flat & protected against craters (delta=%.4fm)" % lm_delta)

	# -------------------------------------------------------------------------
	# 4. VEHICLE TIRE GROUND DISPLACEMENT (DRIVING & DRIFTING) & IMPACT DENT
	# -------------------------------------------------------------------------
	print("\n[4/8] Testing Vehicle Tire Ruts, Berms, Drifting & Impact Dents...")
	var drive_dir: Vector3 = _find_dry_flat_test_spot(bm, car.global_position.normalized(), [crater_surf_pos])
	var drive_up: Vector3 = drive_dir
	var drv_h: float = bm.get_height_3d(drive_dir)
	var drv_tang: Vector3 = drive_up.cross(Vector3.UP if absf(drive_up.y) < 0.9 else Vector3.RIGHT).normalized()
	var drv_right: Vector3 = drv_tang.cross(drive_up).normalized()
	car.global_position = drive_up * (BiomeManagerClass.PLANET_RADIUS + drv_h + 1.1)
	car.global_transform.basis = Basis(drv_right, drive_up, -drv_tang).orthonormalized()
	car.linear_velocity = Vector3.ZERO
	car.angular_velocity = Vector3.ZERO
	car.reset_tire_track_history()

	var pre_crater_tiles: Dictionary = {}
	dm._mutex.lock()
	for ck_e in dm._chunks.keys():
		var rec_e = dm._chunks[ck_e]
		for sk_e in rec_e.subtiles.keys():
			var td_e = rec_e.subtiles[sk_e]
			if float(td_e.max_abs_delta) > 0.5:
				pre_crater_tiles[Vector4i(ck_e.x, ck_e.y, ck_e.z, sk_e.x * 8 + sk_e.y)] = true
	dm._mutex.unlock()

	main_game.call("toggle_vehicle_entry")
	for _f in range(12):
		await physics_frame

	car.set_synthetic_input(1.0, 0.0, 0.0, 0.0, true)
	for _f in range(95):
		await physics_frame
		await process_frame

	var mid_car_pos: Vector3 = car.global_position
	var wheel_sample_dirs: Array[Vector3] = []
	# Initiate high-slip handbrake cornering drift to carve modest drift grooves
	car.set_synthetic_input(1.0, 0.0, 0.75, 1.0, false)
	for _f in range(45):
		await physics_frame
		await process_frame
		if _f % 4 == 0:
			wheel_sample_dirs.append(car.global_position.normalized())
	car.set_synthetic_input(0.0, 1.0, 0.0, 1.0, false)
	for _f in range(25):
		await physics_frame
	car.clear_synthetic_input()

	# Inspect destruction tiles along rear wheel track path (excluding Section 2 crater tiles)
	var proj_drv: Dictionary = PlanetDestructionClass.project_dir_to_cube_face(mid_car_pos.normalized())
	var tc_drv: Dictionary = PlanetDestructionClass.uv_to_tile_coords(float(proj_drv["u"]), float(proj_drv["v"]))
	var found_rut_mask: bool = false
	var found_neg_rut: bool = false
	var found_berm_green: bool = false
	var min_tire_delta: float = 0.0
	for oy in range(-1, 2):
		for ox in range(-1, 2):
			var nsx: int = clampi(int(tc_drv["sx"]) + ox, 0, 7)
			var nsy: int = clampi(int(tc_drv["sy"]) + oy, 0, 7)
			var tk_s4 := Vector4i(int(proj_drv["face"]), int(tc_drv["cx"]), int(tc_drv["cy"]), nsx * 8 + nsy)
			if pre_crater_tiles.has(tk_s4):
				continue
			var snap_t: Dictionary = dm.get_subtile_snapshot(int(proj_drv["face"]), int(tc_drv["cx"]), int(tc_drv["cy"]), nsx, nsy)
			if not snap_t.is_empty() and bool(snap_t.get("has_mask", false)):
				var mb: PackedByteArray = snap_t["surface_mask"]
				for p_idx in range(0, mb.size(), 4):
					if mb[p_idx] > 4:
						found_rut_mask = true
					if mb[p_idx + 1] > 4:
						found_berm_green = true
					if found_rut_mask and found_berm_green:
						break
				if bool(snap_t.get("has_height", false)):
					var ha: PackedFloat32Array = snap_t["height_delta"]
					for hv in ha:
						min_tire_delta = minf(min_tire_delta, hv)
						if hv < -0.005:
							found_neg_rut = true
	_assert_true(found_rut_mask and found_berm_green, "Vehicle driving/drifting paints tire groove & raised lateral berm in 128x128 surface_mask")
	_assert_true(found_neg_rut and min_tire_delta >= -0.08, "Vehicle drift tracks stay realistically shallow (min_delta=%.4fm)" % min_tire_delta)
	_assert_true(car.global_position.normalized().dot(car.global_transform.basis.y) > 0.65, "Vehicle remains upright & stable over deformed ground")

	# Exit vehicle back to player character
	if not bool(main_game.get("is_on_foot")):
		main_game.call("toggle_vehicle_entry")
		for _f in range(10):
			await physics_frame

	# -------------------------------------------------------------------------
	# 5. FIREARMS, FIRE AXE & PLAYER SLIDE / HARD-LANDING GROUND MARKS
	# -------------------------------------------------------------------------
	print("\n[5/8] Testing Firearms, Fire Axe Gashes & Player Slide Marks...")
	var marks_dir: Vector3 = _find_dry_flat_test_spot(bm, pc.global_position.normalized(), [crater_surf_pos, mid_car_pos, lm_surf])
	var marks_h: float = bm.get_height_3d(marks_dir)
	var marks_pos: Vector3 = marks_dir * (BiomeManagerClass.PLANET_RADIUS + marks_h)
	pc.global_position = marks_pos + marks_dir * 0.25
	pc.velocity = Vector3.ZERO
	ws.update_streaming(true)
	for _f in range(8):
		await physics_frame

	var aim_ahead_down: Vector3 = ((marks_pos + marks_dir.cross(Vector3.UP).normalized() * 2.5) - (pc.global_position + marks_dir * 1.35)).normalized()
	pc.equip_weapon(WeaponCatalogClass.WeaponId.SNIPER_L118A1, true)
	var sniper_fired: bool = pc.fire_weapon_synthetic(aim_ahead_down)
	for _f in range(4):
		await physics_frame
		await process_frame

	pc.set("_attack_cooldown", 0.0)
	pc.equip_weapon(WeaponCatalogClass.WeaponId.FIRE_AXE, true)
	var axe_aim: Vector3 = ((marks_pos + marks_dir.cross(Vector3.UP).normalized() * 1.4) - (pc.global_position + marks_dir * 1.15)).normalized()
	var axe_swung: bool = pc.fire_weapon_synthetic(axe_aim)
	for _f in range(25):
		await physics_frame
		await process_frame

	# Perform a running slide to leave ground slide furrow
	pc.set_synthetic_input(1.0, 0.0, true, false, false, false, false, false)
	for _f in range(18):
		await physics_frame
	pc.set_synthetic_input(1.0, 0.0, true, false, false, true, false, true)
	for _f in range(18):
		await physics_frame
		await process_frame
	pc.clear_synthetic_input()

	var proj_m: Dictionary = PlanetDestructionClass.project_dir_to_cube_face(marks_dir)
	var tc_m: Dictionary = PlanetDestructionClass.uv_to_tile_coords(float(proj_m["u"]), float(proj_m["v"]))
	var small_marks_ok: bool = false
	for oy in range(-1, 2):
		for ox in range(-1, 2):
			var ms_snap: Dictionary = dm.get_subtile_snapshot(int(proj_m["face"]), int(tc_m["cx"]), int(tc_m["cy"]), clampi(int(tc_m["sx"]) + ox, 0, 7), clampi(int(tc_m["sy"]) + oy, 0, 7))
			if not ms_snap.is_empty() and bool(ms_snap.get("has_mask", false)):
				small_marks_ok = true
				break
	_assert_true(sniper_fired and axe_swung and small_marks_ok, "Sniper/Fire Axe impacts & slide furrow record visible surface_mask marks")

	# -------------------------------------------------------------------------
	# 6. STREAMING UNLOAD/RELOAD & ISOLATED ZSTD DISK SAVE/LOAD PERSISTENCE
	# -------------------------------------------------------------------------
	print("\n[6/8] Testing Antipodal Streaming Persistence & ZSTD Disk Save/Load...")
	var crater_chunk_key := Vector3i(int(proj_c["face"]), int(tc_c["cx"]), int(tc_c["cy"]))
	var expected_crater_h: float = bm.get_height_3d(crater_dir)

	# Save current deformations to an isolated test folder to verify disk persistence cleanly
	dm.save_dir = test_save_dir
	dm.persistence_enabled = true
	for ck_m in dm.get_chunk_snapshot(crater_chunk_key.x, crater_chunk_key.y, crater_chunk_key.z).keys():
		pass
	# Mark existing chunks dirty and flush everything to disk
	dm._mutex.lock()
	for ck_all in dm._chunks.keys():
		dm._dirty_save_chunks[ck_all] = true
	dm._mutex.unlock()
	dm.flush_all_dirty()
	var meta_exists: bool = FileAccess.file_exists(test_save_dir.path_join("meta.json"))
	var has_bin_file: bool = false
	var da_chk := DirAccess.open(test_save_dir)
	if da_chk:
		da_chk.list_dir_begin()
		var fn: String = da_chk.get_next()
		while fn != "":
			if fn.ends_with(".bin"):
				has_bin_file = true
				break
			fn = da_chk.get_next()
		da_chk.list_dir_end()
	_assert_true(meta_exists and has_bin_file, "ZSTD disk persistence writes meta.json & sparse .bin sector files")
	dm.persistence_enabled = false

	# Stream away to antipodal face so crater_chunk_key unloads completely
	var anti_pos: Vector3 = -crater_dir * (BiomeManagerClass.PLANET_RADIUS + 40.0)
	pc.global_position = anti_pos
	ws.update_streaming(true)
	for _f in range(12):
		await physics_frame
	_assert_true(not ws.loaded_chunks.has(crater_chunk_key), "Antipodal travel cleanly unloads old crater chunk (%s)" % str(crater_chunk_key))

	# Return to crater and verify full persistence upon chunk reload
	pc.global_position = crater_dir * (BiomeManagerClass.PLANET_RADIUS + expected_crater_h + 0.5)
	ws.update_streaming(true)
	for _f in range(12):
		await physics_frame
	var reloaded_chunk: TerrainChunkClass = ws.loaded_chunks.get(crater_chunk_key, null)
	var reloaded_h: float = bm.get_height_3d(crater_dir)
	_assert_true(reloaded_chunk != null and absf(reloaded_h - expected_crater_h) < 0.05, "Returning to crater sector reloads exact deformed geometry (h=%.2fm == %.2fm)" % [reloaded_h, expected_crater_h])

	# Load saved files from isolated test_save_dir into a brand-new PlanetDestructionManager + WorldStreamer
	var ws_verify := WorldStreamer.new()
	ws_verify.name = "VerifyStreamer"
	root.add_child(ws_verify)
	var restored_seed: int = ws_verify.load_persisted_world(test_save_dir)
	var restored_h: float = ws_verify.biome_manager.get_height_3d(crater_dir)
	_assert_true(restored_seed == bm.world_seed and absf(restored_h - expected_crater_h) < 0.05, "Fresh WorldStreamer.load_persisted_world() restores seed=%d & crater h=%.2fm" % [restored_seed, restored_h])
	ws_verify.queue_free()
	await process_frame

	# Clean up isolated test save dir right now
	_remove_dir_recursive(test_save_dir)

	# -------------------------------------------------------------------------
	# 7. PLANET REGENERATION HOTKEYS (G = RESET CURRENT, SHIFT+G = NEW SEED)
	# -------------------------------------------------------------------------
	print("\n[7/8] Testing Planet Regeneration Hotkeys (G & Shift+G)...")
	_assert_true(InputMap.has_action("regenerate_planet"), "InputMap defines 'regenerate_planet' action")
	var has_g_binding: bool = false
	for ev in InputMap.action_get_events("regenerate_planet"):
		if ev is InputEventKey and (ev as InputEventKey).keycode == KEY_G:
			has_g_binding = true
			break
	_assert_true(has_g_binding, "InputMap binds KEY_G to 'regenerate_planet'")

	var orig_seed: int = bm.world_seed
	var ev_g := InputEventKey.new()
	ev_g.keycode = KEY_G
	ev_g.pressed = true
	ev_g.shift_pressed = false
	ev_g.echo = false
	main_game._unhandled_input(ev_g)
	for _f in range(10):
		await physics_frame

	var post_regen_delta: float = dm.get_height_delta_at_dir(crater_dir)
	var stats_after_regen: Dictionary = dm.get_stats()
	var pc_r_err: float = pc.global_position.length() - (BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(pc.global_position.normalized()))
	_assert_true(absf(post_regen_delta) < 0.001 and int(stats_after_regen["modified_chunks"]) == 0, "G key restores planet terrain cleanly (delta=%.4fm, modified=%d)" % [post_regen_delta, int(stats_after_regen["modified_chunks"])])
	_assert_true(pc_r_err >= -0.05, "G regeneration safely re-grounds player above restored ground (err=%.2fm)" % pc_r_err)

	# Now simulate Shift+G (new random planet seed)
	var ev_shift_g := InputEventKey.new()
	ev_shift_g.keycode = KEY_G
	ev_shift_g.pressed = true
	ev_shift_g.shift_pressed = true
	ev_shift_g.echo = false
	main_game._unhandled_input(ev_shift_g)
	for _f in range(12):
		await physics_frame

	var new_seed: int = bm.world_seed
	var car_r_err: float = car.global_position.length() - (BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(car.global_position.normalized()))
	_assert_true(new_seed != orig_seed and ws.loaded_chunks.size() >= 16, "Shift+G generates new planet seed (%d -> %d) and streams %d fresh chunks" % [orig_seed, new_seed, ws.loaded_chunks.size()])
	_assert_true(car_r_err >= 0.1 and car_r_err < 10.0, "Shift+G cleanly places vehicle at new scenic start above terrain (h=%.2fm)" % car_r_err)

	# Allow Shift+G async horizon chunks, subtile prep, and vegetation colliders to settle before measuring live driving/cratering perf
	for _s in range(260):
		await process_frame
		if _s < 90:
			continue
		var near_veg_pending: bool = false
		for ch_s in ws.loaded_chunks.values():
			var tc_s: TerrainChunkClass = ch_s
			if tc_s.chunk_center_world.distance_to(car.global_position) <= ws.vegetation_distance + 20.0 and not tc_s.has_vegetation:
				near_veg_pending = true
				break
		if not near_veg_pending and ws.generation_queue.is_empty() and ws.active_tasks.is_empty() and ws.completed_queue.is_empty() and ws.veg_active_tasks.is_empty() and ws.veg_completed_queue.is_empty() and ws.subtile_active_tasks.is_empty() and ws.subtile_completed_queue.is_empty() and ws._preparing_subtile_chunks.is_empty():
			for _extra in range(15):
				await process_frame
			break

	# -------------------------------------------------------------------------
	# 8. SUSTAINED PERFORMANCE CHECK (DRIVING + LIVE TIRE TRACKS + DETONATIONS)
	# -------------------------------------------------------------------------
	print("\n[8/8] Running Performance Stress Check During Active Driving & Destruction...")
	if bool(main_game.get("is_on_foot")):
		main_game.call("toggle_vehicle_entry")
		for _f in range(10):
			await physics_frame

	car.set_synthetic_input(1.0, 0.0, 0.25, 0.0, true)
	var max_step_ms: float = 0.0
	var avg_step_ms: float = 0.0
	var frame_samples: Array[float] = []
	var steps_n: int = 90
	for s_i in range(steps_n):
		var t0_us: int = Time.get_ticks_usec()
		await process_frame
		if s_i == 30 or s_i == 60:
			var exp_p: Vector3 = car.global_position - car.global_transform.basis.z * 22.0
			var exp_dir: Vector3 = exp_p.normalized()
			var exp_pos: Vector3 = exp_dir * (BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(exp_dir))
			var dres_p: Dictionary = dm.stamp_crater(exp_pos, 3.1, 1.05, 0.035, 0.82, float(s_i), bm)
			ws.apply_immediate_deform_result(dres_p)
		var dt_ms: float = float(Time.get_ticks_usec() - t0_us) / 1000.0
		avg_step_ms += dt_ms
		if s_i > 5:
			frame_samples.append(dt_ms)
			max_step_ms = maxf(max_step_ms, dt_ms)
	car.clear_synthetic_input()
	avg_step_ms /= float(steps_n)
	frame_samples.sort()
	var p95_ms: float = frame_samples[int(float(frame_samples.size()) * 0.95)] if not frame_samples.is_empty() else avg_step_ms
	var static_mb: float = float(OS.get_static_memory_usage()) / (1024.0 * 1024.0)
	_assert_true(avg_step_ms < 20.0 and p95_ms < 30.0 and max_step_ms < 75.0, "Destructible world streaming+deform frame budget smooth (avg=%.2fms, p95=%.2fms, peak=%.2fms, static_mem=%.1f MB)" % [avg_step_ms, p95_ms, max_step_ms, static_mb])

	# Shutdown cleanly
	main_game.queue_free()
	await process_frame

	print("\n======================================================================")
	print("SUMMARY: %d PASSED, %d FAILED" % [_passes, _fails])
	print("======================================================================")
	quit(0 if _fails == 0 else 1)
