extends SceneTree

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const PlanetDestructionClass = preload("res://scripts/world/planet_destruction_manager.gd")
const GrassTrailClass = preload("res://scripts/world/grass_trail_manager.gd")
const LushGrassClass = preload("res://scripts/world/lush_grass_system.gd")
const DayNightClass = preload("res://scripts/systems/day_night_cycle.gd")

var _pass_count: int = 0

func _check(cond: bool, msg: String) -> void:
	if not cond:
		printerr("❌ ASSERTION FAILED: ", msg)
		quit(1)
	_pass_count += 1

func _init() -> void:
	create_timer(25.0).timeout.connect(func():
		printerr("❌ WATCHDOG TIMEOUT: test_grass_trails exceeded 25 seconds")
		quit(1)
	)
	call_deferred("_run")

func _find_fertile_spot(bm: BiomeManagerClass) -> Vector3:
	var start_pos: Vector3 = bm.get_scenic_start_location()
	var start_dir: Vector3 = start_pos.normalized()
	var r_vec: Vector3 = Vector3.RIGHT.slide(start_dir).normalized()
	var f_vec: Vector3 = start_dir.cross(r_vec).normalized()
	for rad in [12.0, 22.0, 34.0, 48.0, 65.0]:
		for step_i in range(16):
			var ang: float = float(step_i) * TAU / 16.0
			var cand: Vector3 = (start_dir + (r_vec * cos(ang) + f_vec * sin(ang)) * (rad / BiomeManagerClass.PLANET_RADIUS)).normalized()
			var h: float = bm.get_height_3d(cand)
			if h < BiomeManagerClass.WATER_LEVEL + 2.0 or h > 50.0:
				continue
			var w: Dictionary = bm.get_biome_weights_3d(cand, h)
			if float(w["glacier"]) > 0.2:
				continue
			var n: Vector3 = bm.get_normal_3d(cand)
			if n.dot(cand) < 0.85:
				continue
			var ss: Dictionary = bm.get_settlement_surface_at_dir(cand)
			if bool(ss.get("paved", false)):
				continue
			return cand
	return start_dir

func _run() -> void:
	print("======================================================================")
	print("TEST SUITE: LUSH DEFORMABLE GRASS & PERSISTENT MULTI-DAY TRAILS")
	print("======================================================================")

	# 1. Verify opaque procedural blade clump meshes (zero alpha discard, exact tri budget)
	LushGrassClass.ensure_shared_resources()
	var m0: ArrayMesh = LushGrassClass.mesh_clump_lod0
	var m1: ArrayMesh = LushGrassClass.mesh_clump_lod1
	_check(m0 != null and m1 != null, "Procedural LOD0/LOD1 clump meshes must build")
	var a0: Array = m0.surface_get_arrays(0)
	var a1: Array = m1.surface_get_arrays(0)
	var t0: int = (a0[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var t1: int = (a1[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	print("[CHECK 1] Blade Clump Meshes: LOD0=%d tris (%d verts), LOD1=%d tris (%d verts)" % [
		t0, (a0[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(),
		t1, (a1[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	])
	_check(t0 == 12, "LOD0 clump should be 12 tris (got %d)" % t0)
	_check(t1 == 3, "LOD1 clump should be 3 tris (got %d)" % t1)
	for m in [m0, m1]:
		var arr: Array = m.surface_get_arrays(0)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		for i in range(verts.size()):
			_check(not is_nan(verts[i].x) and not is_nan(verts[i].y) and not is_nan(verts[i].z), "Vert finite")
			_check(absf(norms[i].length() - 1.0) < 0.02, "Normal normalized")
			_check(uvs[i].y >= 0.0 and uvs[i].y <= 1.0, "UV.y blade height in [0,1]")
	var sh_src: String = FileAccess.get_file_as_string("res://assets/shaders/grass_lush.gdshader")
	_check(not ("ALPHA_SCISSOR_THRESHOLD" in sh_src) and not ("discard;" in sh_src), "grass_lush.gdshader must remain strictly opaque (no discard)")

	# 2. Directional deformation, single pass vs repeated desire-path wear
	var bm := BiomeManagerClass.new(42)
	var test_save_dir: String = "user://test_grass_trails_tmp"
	var gtm := GrassTrailClass.new(42, test_save_dir, true)
	gtm.clear_all(42)

	var base_dir: Vector3 = _find_fertile_spot(bm)
	var up_n: Vector3 = base_dir
	var fwd_t: Vector3 = Vector3.FORWARD.slide(up_n).normalized()
	if fwd_t.is_zero_approx():
		fwd_t = Vector3.RIGHT.slide(up_n).normalized()
	var right_t: Vector3 = fwd_t.cross(up_n).normalized()

	var p_a: Vector3 = (base_dir * 3000.0 - fwd_t * 2.0).normalized() * 3000.0
	var p_b: Vector3 = (base_dir * 3000.0 + fwd_t * 2.0).normalized() * 3000.0

	# Single walk pass at day 0.0
	var s1_tiles: Array[Vector4i] = gtm.stamp_grass_segment(p_a, p_b, 0.34, 0.70, 0.09, 0.0, bm, 1.0, true)
	_check(not s1_tiles.is_empty(), "Single footstep segment must touch >= 1 tile")
	var mid_sample_1: Dictionary = gtm.sample_trail_at_dir(base_dir, 0.0)
	print("[CHECK 2] Single pass: trample=%.3f wear=%.3f dir=(%.2f, %.2f)" % [
		mid_sample_1["trample"], mid_sample_1["wear"], mid_sample_1["dir_u"], mid_sample_1["dir_v"]
	])
	_check(float(mid_sample_1["trample"]) > 0.55, "Single pass must clearly bend grass")
	_check(float(mid_sample_1["wear"]) > 0.04 and float(mid_sample_1["wear"]) < 0.20, "Single pass wear must stay light (leading-edge anti-double-stamp)")
	_check(absf(float(mid_sample_1["dir_u"])) + absf(float(mid_sample_1["dir_v"])) > 0.7, "Bend direction vector must be encoded cleanly")

	# Repeated passes (12x) nearby to form a worn desire path
	var trail_dir: Vector3 = (base_dir * 3000.0 + right_t * 8.0).normalized()
	var t_a: Vector3 = (trail_dir * 3000.0 - fwd_t * 2.5).normalized() * 3000.0
	var t_b: Vector3 = (trail_dir * 3000.0 + fwd_t * 2.5).normalized() * 3000.0
	for _p in range(12):
		gtm.stamp_grass_segment(t_a, t_b, 0.42, 0.95, 0.14, 0.0, bm, 1.0, true)
	var heavy_d0: Dictionary = gtm.sample_trail_at_dir(trail_dir, 0.0)
	print("[CHECK 3] Heavy 12-pass trail Day 0: trample=%.3f wear=%.3f" % [heavy_d0["trample"], heavy_d0["wear"]])
	_check(float(heavy_d0["wear"]) >= 0.85, "Repeated traffic must saturate desire-path wear >= 0.85")

	# 3. Verify multi-day & multi-week regrowth curve (light vs heavy trail + eviction)
	var light_d3: Dictionary = gtm.sample_trail_at_dir(base_dir, 3.0)
	var heavy_d3: Dictionary = gtm.sample_trail_at_dir(trail_dir, 3.0)
	print("[CHECK 4] Day 3.0: light(tr=%.3f, wr=%.3f) | heavy(tr=%.3f, wr=%.3f)" % [
		light_d3["trample"], light_d3["wear"], heavy_d3["trample"], heavy_d3["wear"]
	])
	_check(float(light_d3["trample"]) < 0.08, "Single light footstep must spring back almost fully by day 3")
	_check(float(heavy_d3["wear"]) > 0.65 and float(heavy_d3["trample"]) > 0.55, "Heavy desire path must remain clearly visible at day 3")

	var heavy_d7: Dictionary = gtm.sample_trail_at_dir(trail_dir, 7.0)
	print("[CHECK 5] Day 7.0 (1 week): heavy(tr=%.3f, wr=%.3f)" % [heavy_d7["trample"], heavy_d7["wear"]])
	_check(float(heavy_d7["wear"]) > 0.40 and float(heavy_d7["trample"]) > 0.35, "Heavy trail must still be visible after 1 in-game week")

	# Rain acceleration test on a separate spot
	var rain_dir: Vector3 = (base_dir * 3000.0 - right_t * 8.0).normalized()
	var r_a: Vector3 = (rain_dir * 3000.0 - fwd_t * 1.5).normalized() * 3000.0
	var r_b: Vector3 = (rain_dir * 3000.0 + fwd_t * 1.5).normalized() * 3000.0
	gtm.stamp_grass_segment(r_a, r_b, 0.40, 0.95, 0.55, 0.0, bm, 1.0, true)
	var r_dry: Dictionary = gtm.sample_trail_at_dir(rain_dir, 4.0, 1.0)
	var r_wet_gtm := GrassTrailClass.new(42, test_save_dir, false)
	r_wet_gtm.stamp_grass_segment(r_a, r_b, 0.40, 0.95, 0.55, 0.0, bm, 1.0, true)
	var r_wet: Dictionary = r_wet_gtm.sample_trail_at_dir(rain_dir, 4.0, r_wet_gtm.rain_growth_multiplier)
	print("[CHECK 6] Rain bonus Day 4: dry_wear=%.3f vs rain_wear=%.3f" % [r_dry["wear"], r_wet["wear"]])
	_check(float(r_wet["wear"]) < float(r_dry["wear"]) - 0.04, "Tropical rain must accelerate grass regrowth")

	# 4. ZSTD Persistence round-trip + meta.json world_day + DayNight advance_to_time_of_day
	var dn := DayNightClass.new()
	dn.time_of_day = 22.0
	dn.world_day = 3.0
	dn.advance_to_time_of_day(6.75)
	_check(absf(dn.world_day - (3.0 + 8.75 / 24.0)) < 0.01, "Bed sleep must increment cumulative world_day forward")
	dn.free()

	var pdm := PlanetDestructionClass.new(42, test_save_dir, true)
	pdm.set_world_day(7.25)
	pdm.flush_all_dirty()
	pdm._write_meta_file()
	gtm.flush_all_dirty()

	var pdm_reloaded := PlanetDestructionClass.new(42, test_save_dir, true)
	pdm_reloaded.load_world_state()
	_check(absf(pdm_reloaded.get_world_day() - 7.25) < 0.01, "world_day must persist in meta.json")

	var gtm_reloaded := GrassTrailClass.new(42, test_save_dir, true)
	gtm_reloaded.load_world_state(42)
	_check(gtm_reloaded.get_active_tile_count() > 0, "ZSTD grass trail chunks must reload cleanly")
	var rel_d7: Dictionary = gtm_reloaded.sample_trail_at_dir(trail_dir, 7.25)
	print("[CHECK 7] Reloaded Day 7.25: heavy(tr=%.3f, wr=%.3f)" % [rel_d7["trample"], rel_d7["wear"]])
	_check(float(rel_d7["wear"]) > 0.35, "Reloaded heavy trail must persist after 7+ days")

	# Eviction after 2+ weeks (15 days)
	var before_evict: int = gtm_reloaded.get_active_tile_count()
	for tk in gtm_reloaded._chunks.keys().duplicate():
		var rec = gtm_reloaded._chunks[tk]
		for sk in rec.subtiles.keys().duplicate():
			gtm_reloaded.evaluate_tile_regrowth(Vector4i(tk.x, tk.y, tk.z, sk.x * 8 + sk.y), 25.0, 1.0)
	var after_evict: int = gtm_reloaded.get_active_tile_count()
	print("[CHECK 8] Full recovery eviction (Day 25): tiles %d -> %d" % [before_evict, after_evict])
	_check(after_evict == 0, "Fully healed grass trail tiles must be evicted from memory")

	# 5. Paved road exclusion + cube-face seam stamping
	var rn = bm.get("road_network")
	if rn != null and rn.segments.size() > 0:
		var seg: Dictionary = rn.segments[0]
		var r_dir: Vector3 = seg["mid_dir"]
		var r_p0: Vector3 = (r_dir * 3000.0 - Vector3.RIGHT.slide(r_dir).normalized() * 1.0).normalized() * 3000.0
		var r_p1: Vector3 = (r_dir * 3000.0 + Vector3.RIGHT.slide(r_dir).normalized() * 1.0).normalized() * 3000.0
		var road_res: Array[Vector4i] = gtm.stamp_grass_segment(r_p0, r_p1, 0.38, 0.95, 0.32, 0.0, bm, 1.0, false)
		_check(road_res.is_empty(), "Paved roads must reject grass trail stamping")

	var edge_p0: Vector3 = Vector3(1.0, 0.0, 0.9992).normalized() * 3000.0
	var edge_p1: Vector3 = Vector3(1.0, 0.0, 1.0008).normalized() * 3000.0
	var seam_tiles: Array[Vector4i] = gtm.stamp_grass_segment(edge_p0, edge_p1, 0.85, 0.90, 0.30, 0.0, bm, 1.0, true)
	var faces_hit: Dictionary = {}
	for stk in seam_tiles:
		faces_hit[stk.x] = true
	print("[CHECK 9] Cube-face seam stamp touched %d tiles across %d faces" % [seam_tiles.size(), faces_hit.size()])
	_check(faces_hit.size() >= 2, "Stamping across cube edge must update both adjacent faces seamlessly")

	# Cleanup temp test save directory
	gtm.clear_all(42)
	pdm.clear_all_deformations(42)
	if DirAccess.dir_exists_absolute(test_save_dir):
		var da := DirAccess.open(test_save_dir)
		if da:
			da.list_dir_begin()
			var fn: String = da.get_next()
			while fn != "":
				if not da.current_is_dir():
					da.remove(fn)
				fn = da.get_next()
			da.list_dir_end()
		DirAccess.remove_absolute(test_save_dir)

	print("\n>>> ALL %d GRASS & TRAIL ASSERTIONS PASSED!" % _pass_count)
	quit(0)
