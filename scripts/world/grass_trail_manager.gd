class_name GrassTrailManager
extends RefCounted

## GrassTrailManager
## Sparse Cube-Sphere persistent grass deformation & multi-day/week natural regrowth engine.
##
## Storage layout (aligned 1:1 with PlanetDestructionManager 16x16 macro chunks x 8x8 sub-tiles):
## - Untouched tiles consume zero RAM and zero disk space.
## - Each modified sub-tile (~37m-47m wide) stores:
##   * trail_rgba (128x128 RGBA8, ~0.29-0.36m/texel):
##       R = bend_dir_u [-1, 1] -> [0, 255] (128 = neutral)
##       G = bend_dir_v [-1, 1] -> [0, 255] (128 = neutral)
##       B = trample [0, 1] -> [0, 255] (0 = upright lush, 255 = flat)
##       A = wear    [0, 1] -> [0, 255] (0 = bent green, 255 = compacted dirt desire path)
##   * trample_f / wear_f (16,384 float32 each) to prevent uint8 rounding freeze during slow regrowth.
##   * last_eval_day (float64 scalar) for exact Markovian lazy regrowth.
##
## Recovery formula (strictly Markovian since 0.88 / 14.0 < 1.0 / 2.5):
##   wear    = max(0, wear    - eff_dt / wear_recovery_days)       # ~14 in-game days (2 weeks)
##   trample = max(0.88*wear, trample - eff_dt / bend_recovery_days) # ~2.5 in-game days

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const PlanetDestructionClass = preload("res://scripts/world/planet_destruction_manager.gd")

const CHUNKS_PER_FACE: int = PlanetDestructionClass.CHUNKS_PER_FACE # 16
const SUBTILES_PER_CHUNK: int = PlanetDestructionClass.SUBTILES_PER_CHUNK # 8
const FACE_TILES: int = PlanetDestructionClass.FACE_TILES # 128
const TEX_RES: int = PlanetDestructionClass.TEX_RES # 128
const TEX_PIXELS: int = TEX_RES * TEX_RES # 16384
const TEX_BYTE_LEN: int = TEX_PIXELS * 4 # 65536
const SAVE_MAGIC: int = 0x45484754 # "EHGT"
const SAVE_VERSION: int = 1
const PLANET_RADIUS: float = BiomeManagerClass.PLANET_RADIUS
const WATER_LEVEL: float = BiomeManagerClass.WATER_LEVEL
const COMPACTED_TRAMPLE_FLOOR: float = 0.88
const EVICT_THRESHOLD: float = 0.004

class TileTrailData:
	extends RefCounted
	var trample_f: PackedFloat32Array
	var wear_f: PackedFloat32Array
	var trail_rgba: PackedByteArray
	var last_eval_day: float = 0.0
	var max_active: float = 0.0

	func _init(start_day: float = 0.0) -> void:
		last_eval_day = start_day
		trample_f = PackedFloat32Array()
		trample_f.resize(TEX_PIXELS)
		trample_f.fill(0.0)
		wear_f = PackedFloat32Array()
		wear_f.resize(TEX_PIXELS)
		wear_f.fill(0.0)
		trail_rgba = PackedByteArray()
		trail_rgba.resize(TEX_BYTE_LEN)
		# Neutral bend direction (128, 128), zero trample (0), zero wear (0)
		for i in range(TEX_PIXELS):
			var off: int = i * 4
			trail_rgba[off] = 128
			trail_rgba[off + 1] = 128
			trail_rgba[off + 2] = 0
			trail_rgba[off + 3] = 0

class ChunkTrailRecord:
	extends RefCounted
	var face: int
	var cx: int
	var cy: int
	var subtiles: Dictionary = {} # Vector2i(sx, sy) -> TileTrailData
	var save_dirty: bool = false

	func _init(f: int, x: int, y: int) -> void:
		face = f
		cx = x
		cy = y

var save_dir: String = "user://planet_save"
var persistence_enabled: bool = false
var world_seed: int = 42

var bend_recovery_days: float = 2.5
var wear_recovery_days: float = 14.0
var rain_growth_multiplier: float = 1.35

var _mutex: Mutex = Mutex.new()
var _chunks: Dictionary = {} # Vector3i(face, cx, cy) -> ChunkTrailRecord
var _dirty_save_chunks: Dictionary = {} # Vector3i -> true
var _dirty_tex_tiles: Dictionary = {} # Vector4i(face, cx, cy, sx*8+sy) -> true
var _evicted_tex_tiles: Dictionary = {} # Vector4i -> true (clear GPU overlay back to neutral)
var _save_task_id: int = -1
var _visible_decay_accum: float = 0.0
var _visible_decay_cursor: int = 0
var _basis_cache: Dictionary = {} # Vector4i(face, cx, cy, sx*8+sy) -> {up, tan_u, tan_v}

func _init(p_seed: int = 42, p_save_dir: String = "user://planet_save", p_persistence: bool = false) -> void:
	world_seed = p_seed
	save_dir = p_save_dir
	persistence_enabled = p_persistence

func _wait_save_worker() -> void:
	if _save_task_id >= 0:
		WorkerThreadPool.wait_for_task_completion(_save_task_id)
		_save_task_id = -1

## Single source of truth for orthonormal tile tangent axes shared with LushGrassSystem.
func get_tile_tangent_basis(f_idx: int, cx: int, cy: int, sx: int, sy: int) -> Dictionary:
	var key := Vector4i(f_idx, cx, cy, sx * SUBTILES_PER_CHUNK + sy)
	if _basis_cache.has(key):
		return _basis_cache[key]
	var tile_span: float = 2.0 / float(FACE_TILES)
	var tx: int = cx * SUBTILES_PER_CHUNK + sx
	var ty: int = cy * SUBTILES_PER_CHUNK + sy
	var u_c: float = -1.0 + (float(tx) + 0.5) * tile_span
	var v_c: float = -1.0 + (float(ty) + 0.5) * tile_span
	var up_d: Vector3 = PlanetDestructionClass.get_cube_point(f_idx, u_c, v_c).normalized()
	var du_d: Vector3 = PlanetDestructionClass.get_cube_point(f_idx, u_c + 0.002, v_c).normalized() - up_d
	var dv_d: Vector3 = PlanetDestructionClass.get_cube_point(f_idx, u_c, v_c + 0.002).normalized() - up_d
	var tan_u: Vector3 = du_d.slide(up_d).normalized()
	var tan_v: Vector3 = dv_d.slide(up_d).slide(tan_u).normalized()
	if tan_u.is_zero_approx():
		tan_u = Vector3.RIGHT.slide(up_d).normalized()
	if tan_v.is_zero_approx():
		tan_v = up_d.cross(tan_u).normalized()
	var out := {"up": up_d, "tan_u": tan_u, "tan_v": tan_v}
	if _basis_cache.size() < 2048:
		_basis_cache[key] = out
	return out

func _collect_candidate_tiles_for_sphere(center_dir: Vector3, radius_m: float) -> Array[Vector4i]:
	var out: Array[Vector4i] = []
	var seen: Dictionary = {}
	var tile_span: float = 2.0 / float(FACE_TILES)
	var margin_uv: float = (radius_m + 6.0) / (PLANET_RADIUS * 0.36)
	var max_arc_m: float = radius_m + 42.0

	for f_idx in range(6):
		var face_uv: Vector2 = PlanetDestructionClass._project_dir_onto_face_unclamped(center_dir, f_idx)
		if absf(face_uv.x) > 1.0 + margin_uv or absf(face_uv.y) > 1.0 + margin_uv:
			continue
		var u_lo: float = clampf(face_uv.x - margin_uv, -0.99999, 0.99999)
		var u_hi: float = clampf(face_uv.x + margin_uv, -0.99999, 0.99999)
		var v_lo: float = clampf(face_uv.y - margin_uv, -0.99999, 0.99999)
		var v_hi: float = clampf(face_uv.y + margin_uv, -0.99999, 0.99999)

		var tx_min: int = clampi(int(floor(((u_lo + 1.0) * 0.5) * float(FACE_TILES))), 0, FACE_TILES - 1)
		var tx_max: int = clampi(int(floor(((u_hi + 1.0) * 0.5) * float(FACE_TILES))), 0, FACE_TILES - 1)
		var ty_min: int = clampi(int(floor(((v_lo + 1.0) * 0.5) * float(FACE_TILES))), 0, FACE_TILES - 1)
		var ty_max: int = clampi(int(floor(((v_hi + 1.0) * 0.5) * float(FACE_TILES))), 0, FACE_TILES - 1)

		for ty in range(ty_min, ty_max + 1):
			var v_c: float = -1.0 + (float(ty) + 0.5) * tile_span
			for tx in range(tx_min, tx_max + 1):
				var u_c: float = -1.0 + (float(tx) + 0.5) * tile_span
				var t_dir: Vector3 = PlanetDestructionClass.get_cube_point(f_idx, u_c, v_c).normalized()
				if t_dir.distance_to(center_dir) * PLANET_RADIUS <= max_arc_m:
					var cx: int = tx / SUBTILES_PER_CHUNK
					var cy: int = ty / SUBTILES_PER_CHUNK
					var sx: int = tx % SUBTILES_PER_CHUNK
					var sy: int = ty % SUBTILES_PER_CHUNK
					var tk := Vector4i(f_idx, cx, cy, sx * SUBTILES_PER_CHUNK + sy)
					if not seen.has(tk):
						seen[tk] = true
						out.append(tk)
	return out

func _is_grass_deformable_dir(unit_dir: Vector3, biome_mgr: RefCounted) -> bool:
	if biome_mgr == null:
		return true
	if biome_mgr.has_method("get_height_3d"):
		var h: float = float(biome_mgr.get_height_3d(unit_dir))
		if h < WATER_LEVEL + 0.42 or h > 60.0:
			return false
	if biome_mgr.has_method("get_biome_weights_3d"):
		var w: Dictionary = biome_mgr.get_biome_weights_3d(unit_dir)
		if float(w.get("glacier", 0.0)) > 0.50:
			return false
	if biome_mgr.has_method("get_normal_3d"):
		var n: Vector3 = biome_mgr.get_normal_3d(unit_dir)
		if n.dot(unit_dir) < 0.72:
			return false
	if biome_mgr.has_method("get_settlement_surface_at_dir"):
		var s_surf: Dictionary = biome_mgr.get_settlement_surface_at_dir(unit_dir)
		if bool(s_surf.get("paved", false)):
			return false
		var zname: String = str(s_surf.get("zone", "none"))
		if zname in ["road", "sidewalk", "plaza", "park_path", "shoulder"]:
			return false
	return true

func _decay_tile_locked(td: TileTrailData, now_day: float, rain_mult: float) -> bool:
	var dt_days: float = now_day - td.last_eval_day
	if dt_days <= 0.0:
		if dt_days < -0.01:
			# Clock went backwards (e.g. external reset); re-anchor safely
			td.last_eval_day = now_day
		return false
	td.last_eval_day = now_day
	var eff_dt: float = dt_days * maxf(rain_mult, 0.05)
	var wear_drop: float = eff_dt / maxf(wear_recovery_days, 0.01)
	var bend_drop: float = eff_dt / maxf(bend_recovery_days, 0.01)

	var max_v: float = 0.0
	var changed: bool = false
	for i in range(TEX_PIXELS):
		var cur_t: float = td.trample_f[i]
		var cur_w: float = td.wear_f[i]
		if cur_t <= 0.0001 and cur_w <= 0.0001:
			continue
		var new_w: float = maxf(0.0, cur_w - wear_drop)
		var floor_t: float = new_w * COMPACTED_TRAMPLE_FLOOR
		var new_t: float = maxf(floor_t, cur_t - bend_drop)
		if new_t < EVICT_THRESHOLD:
			new_t = 0.0
		if new_w < EVICT_THRESHOLD:
			new_w = 0.0
		td.trample_f[i] = new_t
		td.wear_f[i] = new_w
		var off: int = i * 4
		var b_byte: int = clampi(int(round(new_t * 255.0)), 0, 255)
		var a_byte: int = clampi(int(round(new_w * 255.0)), 0, 255)
		if b_byte != td.trail_rgba[off + 2] or a_byte != td.trail_rgba[off + 3]:
			td.trail_rgba[off + 2] = b_byte
			td.trail_rgba[off + 3] = a_byte
			changed = true
		if new_t == 0.0 and new_w == 0.0:
			td.trail_rgba[off] = 128
			td.trail_rgba[off + 1] = 128
		else:
			if new_t > max_v:
				max_v = new_t
			if new_w > max_v:
				max_v = new_w
	td.max_active = max_v
	return changed

func _get_or_create_tile_locked(c_key: Vector3i, s_key: Vector2i, now_day: float) -> TileTrailData:
	var rec: ChunkTrailRecord = _chunks.get(c_key, null)
	if rec == null:
		rec = ChunkTrailRecord.new(c_key.x, c_key.y, c_key.z)
		_chunks[c_key] = rec
	var td: TileTrailData = rec.subtiles.get(s_key, null)
	if td == null:
		td = TileTrailData.new(now_day)
		rec.subtiles[s_key] = td
	return td

## Stamps a directional trail capsule from prev_pos -> cur_pos across all overlapping sub-tiles.
## Uses leading-edge wear accumulation so a single slow pass increments wear only once per texel.
func stamp_grass_segment(
	prev_pos: Vector3,
	cur_pos: Vector3,
	half_width_m: float,
	trample_target: float,
	wear_add: float,
	now_day: float,
	biome_mgr: RefCounted = null,
	rain_mult: float = 1.0,
	skip_surface_check: bool = false
) -> Array[Vector4i]:
	var p0_dir: Vector3 = prev_pos.normalized()
	var p1_dir: Vector3 = cur_pos.normalized()
	if p0_dir.is_zero_approx() or p1_dir.is_zero_approx():
		return []
	if not skip_surface_check and not _is_grass_deformable_dir(p1_dir, biome_mgr):
		return []

	var mid_dir: Vector3 = (p0_dir + p1_dir).normalized()
	var seg_vec: Vector3 = (p1_dir - p0_dir) * PLANET_RADIUS
	var seg_len: float = seg_vec.length()
	var fwd_t: Vector3
	if seg_len > 0.005:
		fwd_t = seg_vec.slide(mid_dir).normalized()
	else:
		var arb: Vector3 = Vector3.FORWARD if absf(mid_dir.z) < 0.9 else Vector3.RIGHT
		fwd_t = arb.slide(mid_dir).normalized()
	if fwd_t.is_zero_approx():
		return []

	var brush_r: float = half_width_m * 1.28
	var search_r: float = seg_len * 0.5 + brush_r + 0.65
	var candidates: Array[Vector4i] = _collect_candidate_tiles_for_sphere(mid_dir, search_r)
	var tile_span: float = 2.0 / float(FACE_TILES)
	var p0_s: Vector3 = p0_dir * PLANET_RADIUS
	var p1_s: Vector3 = p1_dir * PLANET_RADIUS
	var seg_s: Vector3 = p1_s - p0_s
	var seg_len_sq: float = maxf(seg_s.length_squared(), 1e-6)
	var lead_edge_thresh: float = half_width_m * 0.85
	var touched_tiles: Array[Vector4i] = []

	_mutex.lock()
	for tk in candidates:
		var f_idx: int = tk.x
		var cx: int = tk.y
		var cy: int = tk.z
		var sx: int = tk.w / SUBTILES_PER_CHUNK
		var sy: int = tk.w % SUBTILES_PER_CHUNK
		var local_mid_uv: Vector2 = PlanetDestructionClass._project_dir_onto_face_unclamped(mid_dir, f_idx)
		if absf(local_mid_uv.x) > 1.18 or absf(local_mid_uv.y) > 1.18:
			continue

		var tx: int = cx * SUBTILES_PER_CHUNK + sx
		var ty: int = cy * SUBTILES_PER_CHUNK + sy
		var u0: float = -1.0 + float(tx) * tile_span
		var v0: float = -1.0 + float(ty) * tile_span
		var rad_uv: float = (search_r + 0.9) / (PLANET_RADIUS * 0.36)

		var px_lo: int = clampi(int(floor(((local_mid_uv.x - rad_uv - u0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
		var px_hi: int = clampi(int(ceil(((local_mid_uv.x + rad_uv - u0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
		var py_lo: int = clampi(int(floor(((local_mid_uv.y - rad_uv - v0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
		var py_hi: int = clampi(int(ceil(((local_mid_uv.y + rad_uv - v0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
		if px_lo > px_hi or py_lo > py_hi:
			continue

		var basis: Dictionary = get_tile_tangent_basis(f_idx, cx, cy, sx, sy)
		var tan_u: Vector3 = basis["tan_u"]
		var tan_v: Vector3 = basis["tan_v"]
		var dir_u: float = clampf(fwd_t.dot(tan_u), -1.0, 1.0)
		var dir_v: float = clampf(fwd_t.dot(tan_v), -1.0, 1.0)

		var c_key := Vector3i(f_idx, cx, cy)
		var s_key := Vector2i(sx, sy)
		var existing_rec: ChunkTrailRecord = _chunks.get(c_key, null)
		var td: TileTrailData = existing_rec.subtiles.get(s_key, null) if existing_rec != null else null
		var tile_decayed_before_stamp: bool = false
		var touched_any: bool = false

		for py in range(py_lo, py_hi + 1):
			var tv: float = v0 + ((float(py) + 0.5) / float(TEX_RES)) * tile_span
			for px in range(px_lo, px_hi + 1):
				var tu: float = u0 + ((float(px) + 0.5) / float(TEX_RES)) * tile_span
				var t_dir: Vector3 = PlanetDestructionClass.get_cube_point(f_idx, tu, tv).normalized()
				var pt_s: Vector3 = t_dir * PLANET_RADIUS
				var t_seg: float = clampf((pt_s - p0_s).dot(seg_s) / seg_len_sq, 0.0, 1.0)
				var lat_d: float = pt_s.distance_to(p0_s + seg_s * t_seg)
				if lat_d > brush_r:
					continue

				if td == null:
					td = _get_or_create_tile_locked(c_key, s_key, now_day)
					existing_rec = _chunks[c_key]
					tile_decayed_before_stamp = true
				elif not tile_decayed_before_stamp:
					if (now_day - td.last_eval_day) >= 0.04:
						_decay_tile_locked(td, now_day, rain_mult)
					tile_decayed_before_stamp = true

				var f_norm: float = clampf(1.0 - lat_d / maxf(brush_r, 0.01), 0.0, 1.0)
				var fall: float = f_norm * f_norm * (3.0 - 2.0 * f_norm)
				var p_idx: int = py * TEX_RES + px
				var off: int = p_idx * 4

				var old_t: float = td.trample_f[p_idx]
				var old_w: float = td.wear_f[p_idx]
				var stamp_t: float = clampf(trample_target * fall, 0.0, 1.0)
				var new_t: float = maxf(old_t, stamp_t)

				# Leading-edge wear prevents double-counting while advancing along a continuous pass
				var new_w: float = old_w
				if wear_add > 0.0 and (seg_len < 0.01 or pt_s.distance_to(p0_s) > lead_edge_thresh):
					new_w = clampf(old_w + wear_add * fall, 0.0, 1.0)
					new_t = maxf(new_t, new_w * COMPACTED_TRAMPLE_FLOOR)

				# Blend bend direction weighted toward the stronger/newer stamp
				if stamp_t > 0.02:
					var old_du: float = (float(td.trail_rgba[off]) / 255.0) * 2.0 - 1.0
					var old_dv: float = (float(td.trail_rgba[off + 1]) / 255.0) * 2.0 - 1.0
					var blend_w: float = clampf(stamp_t / maxf(old_t + stamp_t, 0.05), 0.25, 1.0)
					var mix_du: float = lerpf(old_du, dir_u, blend_w)
					var mix_dv: float = lerpf(old_dv, dir_v, blend_w)
					var m_len: float = sqrt(mix_du * mix_du + mix_dv * mix_dv)
					if m_len > 0.001:
						mix_du /= m_len
						mix_dv /= m_len
					td.trail_rgba[off] = clampi(int(round((mix_du * 0.5 + 0.5) * 255.0)), 0, 255)
					td.trail_rgba[off + 1] = clampi(int(round((mix_dv * 0.5 + 0.5) * 255.0)), 0, 255)

				td.trample_f[p_idx] = new_t
				td.wear_f[p_idx] = new_w
				td.trail_rgba[off + 2] = clampi(int(round(new_t * 255.0)), 0, 255)
				td.trail_rgba[off + 3] = clampi(int(round(new_w * 255.0)), 0, 255)
				if new_t > td.max_active:
					td.max_active = new_t
				if new_w > td.max_active:
					td.max_active = new_w
				touched_any = true

		if touched_any:
			existing_rec.save_dirty = true
			_dirty_save_chunks[c_key] = true
			_dirty_tex_tiles[tk] = true
			_evicted_tex_tiles.erase(tk)
			touched_tiles.append(tk)

	_mutex.unlock()
	return touched_tiles

## Flattens & wears grass completely inside an explosion/crater blast radius.
func stamp_grass_blast(world_pos: Vector3, radius_m: float, now_day: float) -> Array[Vector4i]:
	var center_dir: Vector3 = world_pos.normalized()
	if center_dir.is_zero_approx():
		return []
	var outer_r: float = maxf(radius_m, 0.5) * 1.25
	var candidates: Array[Vector4i] = _collect_candidate_tiles_for_sphere(center_dir, outer_r)
	var tile_span: float = 2.0 / float(FACE_TILES)
	var c_s: Vector3 = center_dir * PLANET_RADIUS
	var touched: Array[Vector4i] = []

	_mutex.lock()
	for tk in candidates:
		var f_idx: int = tk.x
		var cx: int = tk.y
		var cy: int = tk.z
		var sx: int = tk.w / SUBTILES_PER_CHUNK
		var sy: int = tk.w % SUBTILES_PER_CHUNK
		var local_uv: Vector2 = PlanetDestructionClass._project_dir_onto_face_unclamped(center_dir, f_idx)
		if absf(local_uv.x) > 1.2 or absf(local_uv.y) > 1.2:
			continue
		var tx: int = cx * SUBTILES_PER_CHUNK + sx
		var ty: int = cy * SUBTILES_PER_CHUNK + sy
		var u0: float = -1.0 + float(tx) * tile_span
		var v0: float = -1.0 + float(ty) * tile_span
		var rad_uv: float = (outer_r + 1.0) / (PLANET_RADIUS * 0.36)
		var px_lo: int = clampi(int(floor(((local_uv.x - rad_uv - u0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
		var px_hi: int = clampi(int(ceil(((local_uv.x + rad_uv - u0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
		var py_lo: int = clampi(int(floor(((local_uv.y - rad_uv - v0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
		var py_hi: int = clampi(int(ceil(((local_uv.y + rad_uv - v0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
		if px_lo > px_hi or py_lo > py_hi:
			continue

		var basis: Dictionary = get_tile_tangent_basis(f_idx, cx, cy, sx, sy)
		var tan_u: Vector3 = basis["tan_u"]
		var tan_v: Vector3 = basis["tan_v"]
		var c_key := Vector3i(f_idx, cx, cy)
		var s_key := Vector2i(sx, sy)
		var rec: ChunkTrailRecord = _chunks.get(c_key, null)
		var td: TileTrailData = rec.subtiles.get(s_key, null) if rec != null else null
		var did_touch: bool = false

		for py in range(py_lo, py_hi + 1):
			var tv: float = v0 + ((float(py) + 0.5) / float(TEX_RES)) * tile_span
			for px in range(px_lo, px_hi + 1):
				var tu: float = u0 + ((float(px) + 0.5) / float(TEX_RES)) * tile_span
				var t_dir: Vector3 = PlanetDestructionClass.get_cube_point(f_idx, tu, tv).normalized()
				var d_vec: Vector3 = t_dir * PLANET_RADIUS - c_s
				var d_m: float = d_vec.length()
				if d_m > outer_r:
					continue
				if td == null:
					td = _get_or_create_tile_locked(c_key, s_key, now_day)
					rec = _chunks[c_key]
				var nr: float = d_m / maxf(radius_m, 0.1)
				var s_val: float = 1.0 if nr < 0.72 else clampf(1.0 - (nr - 0.72) / 0.53, 0.0, 1.0)
				var p_idx: int = py * TEX_RES + px
				var off: int = p_idx * 4
				var out_d: Vector3 = (d_vec / maxf(d_m, 0.001)).slide(center_dir).normalized()
				var du: float = clampf(out_d.dot(tan_u), -1.0, 1.0)
				var dv: float = clampf(out_d.dot(tan_v), -1.0, 1.0)
				var new_t: float = maxf(td.trample_f[p_idx], s_val)
				var new_w: float = maxf(td.wear_f[p_idx], s_val)
				td.trample_f[p_idx] = new_t
				td.wear_f[p_idx] = new_w
				td.trail_rgba[off] = clampi(int(round((du * 0.5 + 0.5) * 255.0)), 0, 255)
				td.trail_rgba[off + 1] = clampi(int(round((dv * 0.5 + 0.5) * 255.0)), 0, 255)
				td.trail_rgba[off + 2] = clampi(int(round(new_t * 255.0)), 0, 255)
				td.trail_rgba[off + 3] = clampi(int(round(new_w * 255.0)), 0, 255)
				td.max_active = maxf(td.max_active, maxf(new_t, new_w))
				did_touch = true

		if did_touch:
			rec.save_dirty = true
			_dirty_save_chunks[c_key] = true
			_dirty_tex_tiles[tk] = true
			_evicted_tex_tiles.erase(tk)
			touched.append(tk)

	_mutex.unlock()
	return touched

## Gently flattens grass beneath a newly spawned vehicle so blades do not poke through floorboards.
func stamp_spawn_clear(world_pos: Vector3, half_ext_x: float, half_ext_z: float, fwd: Vector3, right: Vector3, now_day: float, biome_mgr: RefCounted = null) -> void:
	var c_dir: Vector3 = world_pos.normalized()
	if c_dir.is_zero_approx() or not _is_grass_deformable_dir(c_dir, biome_mgr):
		return
	var p_front: Vector3 = (world_pos + fwd * (half_ext_z * 0.65)).normalized() * PLANET_RADIUS
	var p_back: Vector3 = (world_pos - fwd * (half_ext_z * 0.65)).normalized() * PLANET_RADIUS
	stamp_grass_segment(p_back, p_front, maxf(half_ext_x, 0.95), 0.85, 0.12, now_day, biome_mgr, 1.0, true)
	var _unused_r := right

## Advances regrowth on a single sub-tile and evicts it if completely healed.
func evaluate_tile_regrowth(tk: Vector4i, now_day: float, rain_mult: float = 1.0) -> bool:
	var c_key := Vector3i(tk.x, tk.y, tk.z)
	var s_key := Vector2i(tk.w / SUBTILES_PER_CHUNK, tk.w % SUBTILES_PER_CHUNK)
	var changed := false
	_mutex.lock()
	var rec: ChunkTrailRecord = _chunks.get(c_key, null)
	if rec != null:
		var td: TileTrailData = rec.subtiles.get(s_key, null)
		if td != null:
			changed = _decay_tile_locked(td, now_day, rain_mult)
			if td.max_active <= EVICT_THRESHOLD:
				rec.subtiles.erase(s_key)
				_dirty_tex_tiles.erase(tk)
				_evicted_tex_tiles[tk] = true
				rec.save_dirty = true
				_dirty_save_chunks[c_key] = true
				if rec.subtiles.is_empty():
					_chunks.erase(c_key)
				changed = true
			elif changed:
				_dirty_tex_tiles[tk] = true
	_mutex.unlock()
	return changed

## Amortized decay over active visible tiles (<= 1 tile per 0.75s when >= 0.05 in-game days elapsed).
func tick_visible_regrowth(delta: float, active_tile_keys: Array, now_day: float, is_raining: bool = false) -> void:
	if active_tile_keys.is_empty():
		return
	_visible_decay_accum += delta
	if _visible_decay_accum < 0.75:
		return
	_visible_decay_accum = 0.0
	var rain_mult: float = rain_growth_multiplier if is_raining else 1.0
	var n: int = active_tile_keys.size()
	for _probe in range(mini(n, 6)):
		_visible_decay_cursor = (_visible_decay_cursor + 1) % n
		var tk: Vector4i = active_tile_keys[_visible_decay_cursor]
		var needs_eval: bool = false
		_mutex.lock()
		var rec: ChunkTrailRecord = _chunks.get(Vector3i(tk.x, tk.y, tk.z), null)
		if rec != null:
			var td: TileTrailData = rec.subtiles.get(Vector2i(tk.w / SUBTILES_PER_CHUNK, tk.w % SUBTILES_PER_CHUNK), null)
			if td != null and absf(now_day - td.last_eval_day) >= 0.05:
				needs_eval = true
		_mutex.unlock()
		if needs_eval:
			evaluate_tile_regrowth(tk, now_day, rain_mult)
			return

## Lazy-decays up to now_day (if supplied >= 0) and returns a copy of RGBA bytes for GPU upload, or empty if untouched.
func get_tile_rgba(f_idx: int, cx: int, cy: int, sx: int, sy: int, now_day: float = -1.0, rain_mult: float = 1.0) -> PackedByteArray:
	var c_key := Vector3i(f_idx, cx, cy)
	var s_key := Vector2i(sx, sy)
	var tk := Vector4i(f_idx, cx, cy, sx * SUBTILES_PER_CHUNK + sy)
	_mutex.lock()
	var rec: ChunkTrailRecord = _chunks.get(c_key, null)
	if rec == null:
		_mutex.unlock()
		return PackedByteArray()
	var td: TileTrailData = rec.subtiles.get(s_key, null)
	if td == null:
		_mutex.unlock()
		return PackedByteArray()
	if now_day >= 0.0 and (now_day - td.last_eval_day) >= 0.05:
		_decay_tile_locked(td, now_day, rain_mult)
		if td.max_active <= EVICT_THRESHOLD:
			rec.subtiles.erase(s_key)
			_evicted_tex_tiles[tk] = true
			if rec.subtiles.is_empty():
				_chunks.erase(c_key)
			_mutex.unlock()
			return PackedByteArray()
	var out: PackedByteArray = td.trail_rgba.duplicate()
	_mutex.unlock()
	return out

## Query helper for tests and diagnostics: returns {dir_u, dir_v, trample, wear} at a unit sphere direction.
func sample_trail_at_dir(unit_dir: Vector3, now_day: float = -1.0, rain_mult: float = 1.0) -> Dictionary:
	var proj: Dictionary = PlanetDestructionClass.project_dir_to_cube_face(unit_dir)
	var f_idx: int = int(proj["face"])
	var u: float = float(proj["u"])
	var v: float = float(proj["v"])
	var tc: Dictionary = PlanetDestructionClass.uv_to_tile_coords(u, v)
	var cx: int = int(tc["cx"])
	var cy: int = int(tc["cy"])
	var sx: int = int(tc["sx"])
	var sy: int = int(tc["sy"])
	var tx: int = int(tc["tx"])
	var ty: int = int(tc["ty"])
	var tile_span: float = 2.0 / float(FACE_TILES)
	var u0: float = -1.0 + float(tx) * tile_span
	var v0: float = -1.0 + float(ty) * tile_span
	var px: int = clampi(int(floor(((u - u0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
	var py: int = clampi(int(floor(((v - v0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)

	_mutex.lock()
	var rec: ChunkTrailRecord = _chunks.get(Vector3i(f_idx, cx, cy), null)
	if rec == null:
		_mutex.unlock()
		return {"dir_u": 0.0, "dir_v": 0.0, "trample": 0.0, "wear": 0.0, "exists": false}
	var td: TileTrailData = rec.subtiles.get(Vector2i(sx, sy), null)
	if td == null:
		_mutex.unlock()
		return {"dir_u": 0.0, "dir_v": 0.0, "trample": 0.0, "wear": 0.0, "exists": false}
	if now_day >= 0.0 and (now_day - td.last_eval_day) > 0.0:
		_decay_tile_locked(td, now_day, rain_mult)
	var p_idx: int = py * TEX_RES + px
	var off: int = p_idx * 4
	var du: float = (float(td.trail_rgba[off]) / 255.0) * 2.0 - 1.0
	var dv: float = (float(td.trail_rgba[off + 1]) / 255.0) * 2.0 - 1.0
	var res := {
		"dir_u": du,
		"dir_v": dv,
		"trample": td.trample_f[p_idx],
		"wear": td.wear_f[p_idx],
		"exists": true,
		"max_active": td.max_active,
	}
	_mutex.unlock()
	return res

func has_tile(f_idx: int, cx: int, cy: int, sx: int, sy: int) -> bool:
	_mutex.lock()
	var rec: ChunkTrailRecord = _chunks.get(Vector3i(f_idx, cx, cy), null)
	var ok: bool = (rec != null and rec.subtiles.has(Vector2i(sx, sy)))
	_mutex.unlock()
	return ok

func get_active_tile_count() -> int:
	_mutex.lock()
	var cnt: int = 0
	for rec in _chunks.values():
		cnt += (rec as ChunkTrailRecord).subtiles.size()
	_mutex.unlock()
	return cnt

func consume_dirty_tex_updates() -> Dictionary:
	_mutex.lock()
	var dirty_arr: Array = _dirty_tex_tiles.keys()
	var evicted_arr: Array = _evicted_tex_tiles.keys()
	_dirty_tex_tiles.clear()
	_evicted_tex_tiles.clear()
	_mutex.unlock()
	return {"dirty": dirty_arr, "evicted": evicted_arr}

# ==============================================================================
# ZSTD-COMPRESSED SPARSE DISK PERSISTENCE
# ==============================================================================

func _chunk_file_name(seed_val: int, f_idx: int, cx: int, cy: int) -> String:
	return "trails_%d_%d_%d_%d.bin" % [seed_val, f_idx, cx, cy]

func _ensure_save_dir() -> Error:
	if not DirAccess.dir_exists_absolute(save_dir):
		return DirAccess.make_dir_recursive_absolute(save_dir)
	return OK

func load_world_state(seed_val: int) -> void:
	world_seed = seed_val
	_wait_save_worker()
	_mutex.lock()
	_chunks.clear()
	_dirty_save_chunks.clear()
	_dirty_tex_tiles.clear()
	_evicted_tex_tiles.clear()
	if persistence_enabled and DirAccess.dir_exists_absolute(save_dir):
		var prefix: String = "trails_%d_" % world_seed
		var da := DirAccess.open(save_dir)
		if da:
			da.list_dir_begin()
			var fname: String = da.get_next()
			while fname != "":
				if not da.current_is_dir() and fname.begins_with(prefix) and fname.ends_with(".bin"):
					_load_chunk_file_locked(save_dir.path_join(fname))
				fname = da.get_next()
			da.list_dir_end()
	_mutex.unlock()

func _load_chunk_file_locked(path: String) -> void:
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if not f:
		return
	var magic: int = f.get_32()
	var ver: int = f.get_16()
	if magic != SAVE_MAGIC or ver != SAVE_VERSION:
		f.close()
		return
	var f_idx: int = f.get_8()
	var cx: int = f.get_8()
	var cy: int = f.get_8()
	var sub_count: int = f.get_16()
	var rec := ChunkTrailRecord.new(f_idx, cx, cy)
	for _i in range(sub_count):
		var sx: int = f.get_8()
		var sy: int = f.get_8()
		var last_day: float = f.get_double()
		var rgba_buf: PackedByteArray = f.get_buffer(TEX_BYTE_LEN)
		if rgba_buf.size() != TEX_BYTE_LEN:
			continue
		var td := TileTrailData.new(last_day)
		td.trail_rgba = rgba_buf
		var max_v: float = 0.0
		for p in range(TEX_PIXELS):
			var off: int = p * 4
			var tv: float = float(rgba_buf[off + 2]) / 255.0
			var wv: float = float(rgba_buf[off + 3]) / 255.0
			td.trample_f[p] = tv
			td.wear_f[p] = wv
			if tv > max_v:
				max_v = tv
			if wv > max_v:
				max_v = wv
		td.max_active = max_v
		if max_v > EVICT_THRESHOLD:
			rec.subtiles[Vector2i(sx, sy)] = td
	f.close()
	if not rec.subtiles.is_empty():
		_chunks[Vector3i(f_idx, cx, cy)] = rec

func _serialize_chunk_locked(rec: ChunkTrailRecord) -> Dictionary:
	var subs: Array[Dictionary] = []
	for s_key in rec.subtiles.keys():
		var td: TileTrailData = rec.subtiles[s_key]
		if td.max_active > EVICT_THRESHOLD:
			subs.append({
				"sx": s_key.x,
				"sy": s_key.y,
				"last_eval_day": td.last_eval_day,
				"rgba": td.trail_rgba.duplicate(),
			})
	return {
		"seed": world_seed,
		"face": rec.face,
		"cx": rec.cx,
		"cy": rec.cy,
		"subtiles": subs,
	}

func _write_chunk_file(item: Dictionary) -> void:
	if _ensure_save_dir() != OK:
		return
	var path: String = save_dir.path_join(_chunk_file_name(int(item["seed"]), int(item["face"]), int(item["cx"]), int(item["cy"])))
	var subs: Array = item["subtiles"]
	if subs.is_empty():
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	var f := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if not f:
		return
	f.store_32(SAVE_MAGIC)
	f.store_16(SAVE_VERSION)
	f.store_8(int(item["face"]))
	f.store_8(int(item["cx"]))
	f.store_8(int(item["cy"]))
	f.store_16(subs.size())
	for st in subs:
		f.store_8(int(st["sx"]))
		f.store_8(int(st["sy"]))
		f.store_double(float(st["last_eval_day"]))
		f.store_buffer(st["rgba"])
	f.close()

func save_dirty_chunks(max_chunks: int = 2) -> int:
	if not persistence_enabled:
		return 0
	if _save_task_id >= 0:
		if not WorkerThreadPool.is_task_completed(_save_task_id):
			return 0
		WorkerThreadPool.wait_for_task_completion(_save_task_id)
		_save_task_id = -1
	var to_save: Array[Dictionary] = []
	_mutex.lock()
	if not _dirty_save_chunks.is_empty():
		var cnt: int = 0
		var keys: Array = _dirty_save_chunks.keys()
		for c_key in keys:
			if cnt >= max_chunks:
				break
			_dirty_save_chunks.erase(c_key)
			var rec: ChunkTrailRecord = _chunks.get(c_key, null)
			if rec != null:
				rec.save_dirty = false
				to_save.append(_serialize_chunk_locked(rec))
			else:
				to_save.append({"seed": world_seed, "face": c_key.x, "cx": c_key.y, "cy": c_key.z, "subtiles": []})
			cnt += 1
	_mutex.unlock()
	if to_save.is_empty():
		return 0
	var count_out: int = to_save.size()
	_save_task_id = WorkerThreadPool.add_task(func() -> void:
		for item in to_save:
			_write_chunk_file(item)
	)
	return count_out

func flush_all_dirty() -> void:
	_wait_save_worker()
	if not persistence_enabled:
		return
	var to_save: Array[Dictionary] = []
	_mutex.lock()
	for c_key in _dirty_save_chunks.keys():
		var rec: ChunkTrailRecord = _chunks.get(c_key, null)
		if rec != null:
			rec.save_dirty = false
			to_save.append(_serialize_chunk_locked(rec))
		else:
			to_save.append({"seed": world_seed, "face": c_key.x, "cx": c_key.y, "cy": c_key.z, "subtiles": []})
	_dirty_save_chunks.clear()
	_mutex.unlock()
	for item in to_save:
		_write_chunk_file(item)

func clear_all(new_seed: int = -1) -> void:
	_wait_save_worker()
	_mutex.lock()
	if new_seed >= 0:
		world_seed = new_seed
	_chunks.clear()
	_dirty_save_chunks.clear()
	_dirty_tex_tiles.clear()
	_evicted_tex_tiles.clear()
	_mutex.unlock()
	if persistence_enabled and DirAccess.dir_exists_absolute(save_dir):
		var da := DirAccess.open(save_dir)
		if da:
			da.list_dir_begin()
			var fname: String = da.get_next()
			while fname != "":
				if not da.current_is_dir() and fname.begins_with("trails_") and fname.ends_with(".bin"):
					da.remove(fname)
				fname = da.get_next()
			da.list_dir_end()
