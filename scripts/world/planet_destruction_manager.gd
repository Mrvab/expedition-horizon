class_name PlanetDestructionManager
extends RefCounted

## PlanetDestructionManager
## Thread-safe sparse planetary deformation, surface detail mask, vegetation destruction,
## and ZSTD-compressed disk persistence store for the R=3000m Cube-Sphere planet.
##
## Architecture:
## - Untouched regions consume zero memory and zero disk space.
## - Macro-chunks (6 faces x 16x16 = 1536) store destroyed vegetation bitmasks (26x26 slots)
##   and sparse 8x8 micro-tiles (~37m x 37m each).
## - Each modified micro-tile stores:
##   * height_delta (49x49 float32, ~0.77m spacing) for real 3D mesh + ConcavePolygonShape3D craters & ruts
##   * surface_mask (128x128 RGBA8, ~0.29m/texel): R=rut depth, G=lateral berm, B=scorch/skid, A=mud/churn

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")

const CHUNKS_PER_FACE: int = 16
const SUBTILES_PER_CHUNK: int = 8
const FACE_TILES: int = CHUNKS_PER_FACE * SUBTILES_PER_CHUNK # 128
const TILE_SUBS: int = 48
const TILE_VERT_SIDE: int = TILE_SUBS + 1 # 49
const TILE_VERT_COUNT: int = TILE_VERT_SIDE * TILE_VERT_SIDE # 2401
const TEX_RES: int = 128
const TEX_BYTE_LEN: int = TEX_RES * TEX_RES * 4
const VEG_GRID_RES: int = 26
const VEG_SLOT_COUNT: int = VEG_GRID_RES * VEG_GRID_RES # 676
const VEG_BITSET_BYTES: int = 85 # ceil(676 / 8)

const PLANET_RADIUS: float = BiomeManagerClass.PLANET_RADIUS
const WATER_LEVEL: float = BiomeManagerClass.WATER_LEVEL
const BEDROCK_ELEVATION: float = -68.0
const MAX_TERRAIN_ELEVATION: float = 132.0
const MAX_TIRE_RUT_DEPTH: float = 0.065
const MAX_TIRE_BERM_HEIGHT: float = 0.018
const SAVE_FORMAT_VERSION: int = 1

class TileDeformData:
	extends RefCounted
	var height_delta: PackedFloat32Array = PackedFloat32Array()
	var surface_mask: PackedByteArray = PackedByteArray()
	var has_height: bool = false
	var has_mask: bool = false
	var max_abs_delta: float = 0.0

	func ensure_height() -> void:
		if height_delta.size() != TILE_VERT_COUNT:
			height_delta.resize(TILE_VERT_COUNT)
			height_delta.fill(0.0)

	func ensure_mask() -> void:
		if surface_mask.size() != TEX_BYTE_LEN:
			surface_mask.resize(TEX_BYTE_LEN)
			surface_mask.fill(0)

class MacroChunkRecord:
	extends RefCounted
	var face: int
	var cx: int
	var cy: int
	var subtiles: Dictionary = {} # Vector2i(sx, sy) -> TileDeformData
	var destroyed_veg_bits: PackedByteArray
	var has_destroyed_veg: bool = false
	var max_abs_delta: float = 0.0
	var save_dirty: bool = false

	func _init(f: int, x: int, y: int) -> void:
		face = f
		cx = x
		cy = y
		destroyed_veg_bits = PackedByteArray()
		destroyed_veg_bits.resize(VEG_BITSET_BYTES)
		destroyed_veg_bits.fill(0)

var save_dir: String = "user://planet_save"
var persistence_enabled: bool = true
var world_seed: int = 42
var world_day: float = 0.0

func set_world_day(days: float) -> void:
	world_day = maxf(0.0, days)

func get_world_day() -> float:
	return world_day

var _mutex: Mutex = Mutex.new()
var _chunks: Dictionary = {} # Vector3i(face, cx, cy) -> MacroChunkRecord
var _dirty_save_chunks: Dictionary = {} # Vector3i(face, cx, cy) -> true
var _dirty_tex_tiles: Dictionary = {} # Vector4i(face, cx, cy, sx*8 + sy) -> true
var _dirty_mesh_tiles: Dictionary = {} # Vector4i(face, cx, cy, sx*8 + sy) -> true
var _dirty_col_tiles: Dictionary = {} # Vector4i(face, cx, cy, sx*8 + sy) -> true
var _dirty_macro_chunks: Dictionary = {} # Vector3i(face, cx, cy) -> true
var _settlement_buildings: Dictionary = {} # building_id: String -> {"collapsed": bool, "broken": Dictionary}
var _settlement_dirty: bool = false

var _building_pad_cores: Dictionary = {} # building_id: String -> {"dir": Vector3, "inner_r": float, "outer_r": float, "min_dot": float}
var _building_mods: Dictionary = {} # mod_id: String -> Dictionary
var _claimed_safehouse: Dictionary = {}
var _mods_dirty: bool = false

var _landmark_cores: Array[Dictionary] = []
var _has_any_height_deform: bool = false
var _save_task_id: int = -1

func _wait_save_worker() -> void:
	if _save_task_id >= 0:
		WorkerThreadPool.wait_for_task_completion(_save_task_id)
		_save_task_id = -1

func has_any_deforms() -> bool:
	return _has_any_height_deform

func has_chunk_deform(face: int, cx: int, cy: int) -> bool:
	if not _has_any_height_deform:
		return false
	var c_key := Vector3i(face, cx, cy)
	_mutex.lock()
	var rec: MacroChunkRecord = _chunks.get(c_key, null)
	var res: bool = (rec != null and rec.max_abs_delta > 0.0)
	_mutex.unlock()
	return res

func _init(p_seed: int = 42, p_save_dir: String = "user://planet_save", p_persistence: bool = true) -> void:
	world_seed = p_seed
	save_dir = p_save_dir
	persistence_enabled = p_persistence
	_init_landmark_cores()

func _init_landmark_cores() -> void:
	_landmark_cores.clear()
	for poi in BiomeManagerClass.PLANET_LANDMARKS:
		var lname: String = str(poi.get("name", ""))
		var d: Vector3 = (poi["dir"] as Vector3).normalized()
		var core_r: float = _get_landmark_core_radius(lname)
		var outer_r: float = core_r + 3.6
		_landmark_cores.append({
			"dir": d,
			"inner_r": core_r,
			"outer_r": outer_r,
			"min_dot": cos((outer_r + 4.0) / PLANET_RADIUS),
		})

static func _get_landmark_core_radius(l_name: String) -> float:
	var l_low: String = l_name.to_lower()
	if "firewatch" in l_low: return 4.2
	if "radar" in l_low: return 5.5
	if "pyramid" in l_low: return 9.5
	if "plane" in l_low: return 5.0
	if "bridge" in l_low: return 5.0
	if "arch" in l_low: return 4.0
	if "grove" in l_low or "riverbank" in l_low: return 6.2
	if "cabin" in l_low: return 4.5
	if "lodge" in l_low: return 6.0
	if "outpost" in l_low: return 4.5
	if "scrubber" in l_low: return 7.0
	if "monorail" in l_low: return 8.0
	if "seed vault" in l_low or "vault" in l_low: return 8.5
	if "solar" in l_low or "collector" in l_low: return 7.5
	if "exodus" in l_low or "cradle" in l_low: return 9.0
	if "overpass" in l_low: return 8.5
	return 4.5

static func get_cube_point(f_idx: int, u: float, v: float) -> Vector3:
	match f_idx:
		0: return Vector3(u, v, 1.0)
		1: return Vector3(-u, v, -1.0)
		2: return Vector3(1.0, v, -u)
		3: return Vector3(-1.0, v, u)
		4: return Vector3(u, 1.0, -v)
		5: return Vector3(u, -1.0, v)
	return Vector3(u, v, 1.0)

static func project_dir_to_cube_face(dir: Vector3) -> Dictionary:
	var d: Vector3 = dir.normalized()
	var ax: float = absf(d.x)
	var ay: float = absf(d.y)
	var az: float = absf(d.z)
	if az >= ax and az >= ay:
		if d.z >= 0.0:
			return {"face": 0, "u": d.x / d.z, "v": d.y / d.z}
		return {"face": 1, "u": d.x / d.z, "v": -d.y / d.z}
	elif ax >= ay and ax >= az:
		if d.x >= 0.0:
			return {"face": 2, "u": -d.z / d.x, "v": d.y / d.x}
		return {"face": 3, "u": -d.z / d.x, "v": -d.y / d.x}
	else:
		if d.y >= 0.0:
			return {"face": 4, "u": d.x / d.y, "v": -d.z / d.y}
		return {"face": 5, "u": -d.x / d.y, "v": -d.z / d.y}

static func _project_dir_onto_face_unclamped(dir: Vector3, f_idx: int) -> Vector2:
	var eps: float = 0.08
	match f_idx:
		0:
			if dir.z > eps: return Vector2(dir.x / dir.z, dir.y / dir.z)
		1:
			if -dir.z > eps: return Vector2(dir.x / dir.z, -dir.y / dir.z)
		2:
			if dir.x > eps: return Vector2(-dir.z / dir.x, dir.y / dir.x)
		3:
			if -dir.x > eps: return Vector2(-dir.z / dir.x, -dir.y / dir.x)
		4:
			if dir.y > eps: return Vector2(dir.x / dir.y, -dir.z / dir.y)
		5:
			if -dir.y > eps: return Vector2(-dir.x / dir.y, -dir.z / dir.y)
	return Vector2(999.0, 999.0)

static func uv_to_tile_coords(u: float, v: float) -> Dictionary:
	var nu: float = clampf((u + 1.0) * 0.5, 0.0, 0.999999)
	var nv: float = clampf((v + 1.0) * 0.5, 0.0, 0.999999)
	var tx: int = clampi(int(floor(nu * float(FACE_TILES))), 0, FACE_TILES - 1)
	var ty: int = clampi(int(floor(nv * float(FACE_TILES))), 0, FACE_TILES - 1)
	return {
		"tx": tx,
		"ty": ty,
		"cx": tx / SUBTILES_PER_CHUNK,
		"cy": ty / SUBTILES_PER_CHUNK,
		"sx": tx % SUBTILES_PER_CHUNK,
		"sy": ty % SUBTILES_PER_CHUNK,
	}

func register_building_pad(
	building_id: String,
	unit_dir: Vector3,
	half_extents_or_r = 3.0,
	right_vec: Vector3 = Vector3.ZERO,
	fwd_vec: Vector3 = Vector3.ZERO,
	outer_margin_m: float = 0.65
) -> void:
	if building_id.is_empty():
		return
	var u_dir: Vector3 = unit_dir.normalized()
	var hx: float = 3.0
	var hz: float = 3.0
	var use_obb: bool = false
	if half_extents_or_r is Vector2:
		hx = maxf(1.0, (half_extents_or_r as Vector2).x)
		hz = maxf(1.0, (half_extents_or_r as Vector2).y)
		use_obb = (right_vec.length_squared() > 0.5 and fwd_vec.length_squared() > 0.5)
	else:
		var r_val: float = maxf(1.5, float(half_extents_or_r))
		hx = r_val
		hz = r_val
	var max_r: float = sqrt(hx * hx + hz * hz) + outer_margin_m
	_building_pad_cores[building_id] = {
		"dir": u_dir,
		"use_obb": use_obb,
		"right": right_vec.normalized() if use_obb else Vector3.RIGHT,
		"fwd": fwd_vec.normalized() if use_obb else Vector3.FORWARD,
		"hx": hx,
		"hz": hz,
		"outer_margin": outer_margin_m,
		"inner_r": hx,
		"outer_r": max_r,
		"min_dot": cos((max_r + 4.0) / PLANET_RADIUS),
	}

func unregister_building_pad(building_id: String) -> void:
	_building_pad_cores.erase(building_id)

func clear_building_pads() -> void:
	_building_pad_cores.clear()

func _landmark_protection_weight(unit_dir: Vector3) -> float:
	var min_w: float = 1.0
	for core in _landmark_cores:
		var c_dir: Vector3 = core["dir"]
		var d_dot: float = unit_dir.dot(c_dir)
		if d_dot < float(core["min_dot"]):
			continue
		var dist_m: float = acos(clampf(d_dot, -1.0, 1.0)) * PLANET_RADIUS
		var inner_r: float = float(core["inner_r"])
		var outer_r: float = float(core["outer_r"])
		if dist_m <= inner_r:
			return 0.0
		if dist_m < outer_r:
			var t: float = clampf((dist_m - inner_r) / maxf(0.01, outer_r - inner_r), 0.0, 1.0)
			var st: float = t * t * (3.0 - 2.0 * t)
			min_w = minf(min_w, st)
	for core in _building_pad_cores.values():
		var c_dir: Vector3 = core["dir"]
		var d_dot: float = unit_dir.dot(c_dir)
		if d_dot < float(core["min_dot"]):
			continue
		if bool(core.get("use_obb", false)):
			var rel_m: Vector3 = (unit_dir - c_dir) * PLANET_RADIUS
			var dx: float = maxf(0.0, absf(rel_m.dot(core["right"])) - float(core["hx"]))
			var dz: float = maxf(0.0, absf(rel_m.dot(core["fwd"])) - float(core["hz"]))
			var box_d: float = sqrt(dx * dx + dz * dz)
			if box_d <= 0.0:
				return 0.0
			var om: float = float(core["outer_margin"])
			if box_d < om:
				var t_b: float = clampf(box_d / maxf(0.01, om), 0.0, 1.0)
				var st_b: float = t_b * t_b * (3.0 - 2.0 * t_b)
				min_w = minf(min_w, st_b)
		else:
			var dist_m: float = acos(clampf(d_dot, -1.0, 1.0)) * PLANET_RADIUS
			var inner_r: float = float(core["inner_r"])
			var outer_r: float = float(core["outer_r"])
			if dist_m <= inner_r:
				return 0.0
			if dist_m < outer_r:
				var t: float = clampf((dist_m - inner_r) / maxf(0.01, outer_r - inner_r), 0.0, 1.0)
				var st: float = t * t * (3.0 - 2.0 * t)
				min_w = minf(min_w, st)
	return min_w

static func sample_tile_height_delta_bilinear(height_delta: PackedFloat32Array, local_u: float, local_v: float) -> float:
	if height_delta.size() != TILE_VERT_COUNT:
		return 0.0
	var gx: float = clampf(local_u, 0.0, 1.0) * float(TILE_SUBS)
	var gy: float = clampf(local_v, 0.0, 1.0) * float(TILE_SUBS)
	var x0: int = clampi(int(floor(gx)), 0, TILE_SUBS - 1)
	var y0: int = clampi(int(floor(gy)), 0, TILE_SUBS - 1)
	var fx: float = gx - float(x0)
	var fy: float = gy - float(y0)
	var i00: int = y0 * TILE_VERT_SIDE + x0
	var i10: int = i00 + 1
	var i01: int = i00 + TILE_VERT_SIDE
	var i11: int = i01 + 1
	var h0: float = lerpf(height_delta[i00], height_delta[i10], fx)
	var h1: float = lerpf(height_delta[i01], height_delta[i11], fx)
	return lerpf(h0, h1, fy)

## Thread-safe O(1) planetary height deformation query used by BiomeManager.get_height_3d
func apply_height_deformation(unit_dir: Vector3, base_height: float) -> float:
	var proj: Dictionary = project_dir_to_cube_face(unit_dir)
	var f_idx: int = int(proj["face"])
	var u: float = float(proj["u"])
	var v: float = float(proj["v"])
	var tc: Dictionary = uv_to_tile_coords(u, v)
	var c_key := Vector3i(f_idx, int(tc["cx"]), int(tc["cy"]))
	var s_key := Vector2i(int(tc["sx"]), int(tc["sy"]))

	var delta: float = 0.0
	_mutex.lock()
	var rec: MacroChunkRecord = _chunks.get(c_key, null)
	if rec != null:
		var td: TileDeformData = rec.subtiles.get(s_key, null)
		if td != null and td.has_height:
			var tile_span: float = 2.0 / float(FACE_TILES)
			var u0: float = -1.0 + float(int(tc["tx"])) * tile_span
			var v0: float = -1.0 + float(int(tc["ty"])) * tile_span
			var lu: float = (u - u0) / tile_span
			var lv: float = (v - v0) / tile_span
			delta = sample_tile_height_delta_bilinear(td.height_delta, lu, lv)
	_mutex.unlock()

	if absf(delta) < 0.00001:
		return base_height
	return clampf(base_height + delta, BEDROCK_ELEVATION, MAX_TERRAIN_ELEVATION)

func get_height_delta_at_dir(unit_dir: Vector3) -> float:
	var proj: Dictionary = project_dir_to_cube_face(unit_dir)
	var f_idx: int = int(proj["face"])
	var u: float = float(proj["u"])
	var v: float = float(proj["v"])
	var tc: Dictionary = uv_to_tile_coords(u, v)
	var c_key := Vector3i(f_idx, int(tc["cx"]), int(tc["cy"]))
	var s_key := Vector2i(int(tc["sx"]), int(tc["sy"]))

	var delta: float = 0.0
	_mutex.lock()
	var rec: MacroChunkRecord = _chunks.get(c_key, null)
	if rec != null:
		var td: TileDeformData = rec.subtiles.get(s_key, null)
		if td != null and td.has_height:
			var tile_span: float = 2.0 / float(FACE_TILES)
			var u0: float = -1.0 + float(int(tc["tx"])) * tile_span
			var v0: float = -1.0 + float(int(tc["ty"])) * tile_span
			delta = sample_tile_height_delta_bilinear(td.height_delta, (u - u0) / tile_span, (v - v0) / tile_span)
	_mutex.unlock()
	return delta

func has_chunk_deformations(face: int, cx: int, cy: int) -> bool:
	var c_key := Vector3i(face, cx, cy)
	_mutex.lock()
	var rec: MacroChunkRecord = _chunks.get(c_key, null)
	var res: bool = (rec != null and (not rec.subtiles.is_empty() or rec.has_destroyed_veg))
	_mutex.unlock()
	return res

func get_macro_chunk_max_delta(face: int, cx: int, cy: int) -> float:
	var c_key := Vector3i(face, cx, cy)
	_mutex.lock()
	var rec: MacroChunkRecord = _chunks.get(c_key, null)
	var res: float = rec.max_abs_delta if rec != null else 0.0
	_mutex.unlock()
	return res

func is_veg_cell_destroyed(face: int, cx: int, cy: int, gx: int, gy: int) -> bool:
	var c_key := Vector3i(face, cx, cy)
	var slot_idx: int = gy * VEG_GRID_RES + gx
	if slot_idx < 0 or slot_idx >= VEG_SLOT_COUNT:
		return false
	_mutex.lock()
	var rec: MacroChunkRecord = _chunks.get(c_key, null)
	var destroyed: bool = false
	if rec != null and rec.has_destroyed_veg:
		var byte_i: int = slot_idx >> 3
		var bit_m: int = 1 << (slot_idx & 7)
		destroyed = (rec.destroyed_veg_bits[byte_i] & bit_m) != 0
	_mutex.unlock()
	return destroyed

func mark_veg_cell_destroyed(face: int, cx: int, cy: int, gx: int, gy: int) -> void:
	var slot_idx: int = gy * VEG_GRID_RES + gx
	if slot_idx < 0 or slot_idx >= VEG_SLOT_COUNT:
		return
	var c_key := Vector3i(face, cx, cy)
	_mutex.lock()
	var rec: MacroChunkRecord = _get_or_create_chunk_locked(c_key)
	var byte_i: int = slot_idx >> 3
	var bit_m: int = 1 << (slot_idx & 7)
	if (rec.destroyed_veg_bits[byte_i] & bit_m) == 0:
		rec.destroyed_veg_bits[byte_i] = rec.destroyed_veg_bits[byte_i] | bit_m
		rec.has_destroyed_veg = true
		rec.save_dirty = true
		_dirty_save_chunks[c_key] = true
	_mutex.unlock()

## Returns an immutable thread-safe snapshot for WorkerThreadPool chunk/veg generation.
func get_chunk_snapshot(face: int, cx: int, cy: int) -> Dictionary:
	var c_key := Vector3i(face, cx, cy)
	_mutex.lock()
	var rec: MacroChunkRecord = _chunks.get(c_key, null)
	if rec == null:
		_mutex.unlock()
		return {}
	var st_copy: Dictionary = {}
	for sk in rec.subtiles.keys():
		var td: TileDeformData = rec.subtiles[sk]
		if td.has_height or td.has_mask:
			st_copy[sk] = {
				"height_delta": td.height_delta.duplicate() if td.has_height else PackedFloat32Array(),
				"has_height": td.has_height,
				"has_mask": td.has_mask,
				"max_abs_delta": td.max_abs_delta,
			}
	var veg_copy: PackedByteArray = rec.destroyed_veg_bits.duplicate() if rec.has_destroyed_veg else PackedByteArray()
	var max_d: float = rec.max_abs_delta
	_mutex.unlock()
	return {
		"subtiles": st_copy,
		"destroyed_veg_bits": veg_copy,
		"has_destroyed_veg": not veg_copy.is_empty(),
		"max_abs_delta": max_d,
	}

## Returns thread-safe snapshot of a single sub-tile for main-thread LOD/dirty updates.
func get_subtile_snapshot(face: int, cx: int, cy: int, sx: int, sy: int) -> Dictionary:
	var c_key := Vector3i(face, cx, cy)
	var s_key := Vector2i(sx, sy)
	_mutex.lock()
	var rec: MacroChunkRecord = _chunks.get(c_key, null)
	if rec == null:
		_mutex.unlock()
		return {}
	var td: TileDeformData = rec.subtiles.get(s_key, null)
	if td == null:
		_mutex.unlock()
		return {}
	var out: Dictionary = {
		"height_delta": td.height_delta.duplicate() if td.has_height else PackedFloat32Array(),
		"surface_mask": td.surface_mask.duplicate() if td.has_mask else PackedByteArray(),
		"has_height": td.has_height,
		"has_mask": td.has_mask,
		"max_abs_delta": td.max_abs_delta,
	}
	_mutex.unlock()
	return out

func _get_or_create_chunk_locked(c_key: Vector3i) -> MacroChunkRecord:
	var rec: MacroChunkRecord = _chunks.get(c_key, null)
	if rec == null:
		rec = MacroChunkRecord.new(c_key.x, c_key.y, c_key.z)
		_chunks[c_key] = rec
	return rec

func _get_or_create_tile_locked(c_key: Vector3i, s_key: Vector2i) -> TileDeformData:
	var rec: MacroChunkRecord = _get_or_create_chunk_locked(c_key)
	var td: TileDeformData = rec.subtiles.get(s_key, null)
	if td == null:
		td = TileDeformData.new()
		rec.subtiles[s_key] = td
	return td

func _collect_candidate_tiles_for_sphere(center_dir: Vector3, radius_m: float) -> Array[Vector4i]:
	var out: Array[Vector4i] = []
	var seen: Dictionary = {}
	var tile_span: float = 2.0 / float(FACE_TILES)
	# Generous angular search margin across face corners & tile half-diagonal (~34m)
	var margin_uv: float = (radius_m + 6.0) / (PLANET_RADIUS * 0.36)
	var max_arc_m: float = radius_m + 38.0

	for f_idx in range(6):
		var face_uv: Vector2 = _project_dir_onto_face_unclamped(center_dir, f_idx)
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
				var t_dir: Vector3 = get_cube_point(f_idx, u_c, v_c).normalized()
				var chord_m: float = t_dir.distance_to(center_dir) * PLANET_RADIUS
				if chord_m <= max_arc_m:
					var cx: int = tx / SUBTILES_PER_CHUNK
					var cy: int = ty / SUBTILES_PER_CHUNK
					var sx: int = tx % SUBTILES_PER_CHUNK
					var sy: int = ty % SUBTILES_PER_CHUNK
					var k := Vector4i(f_idx, cx, cy, sx * SUBTILES_PER_CHUNK + sy)
					if not seen.has(k):
						seen[k] = true
						out.append(k)
	return out

static func _organic_crater_jitter(v_dir: Vector3, center_dir: Vector3, n_seed: float) -> float:
	var d: Vector3 = v_dir - center_dir
	var a: float = sin(d.x * 680.0 + d.z * 490.0 + n_seed) * cos(d.y * 610.0 - d.x * 410.0 + n_seed * 0.7)
	return 1.0 + clampf(a, -1.0, 1.0) * 0.10

static func get_surface_firmness(unit_dir: Vector3, biome_mgr: RefCounted) -> float:
	if biome_mgr == null or not biome_mgr.has_method("get_biome_weights_3d"):
		return 0.45
	var w: Dictionary = biome_mgr.get_biome_weights_3d(unit_dir)
	var j: float = float(w.get("jungle", 0.0))
	var m: float = float(w.get("mountain", 0.0))
	var g: float = float(w.get("glacier", 0.0))
	var f: float = float(w.get("foothills", 0.0))
	# Returns yield softness factor: lower = harder rock/packed ground, higher = softer soil/snow
	return clampf(j * 0.72 + m * 0.22 + g * 0.44 + f * 0.40, 0.20, 0.80)

## Stamps a 3D spherical explosion crater with raised ejecta rim, organic rim wobble,
## scorched surface mask, and bedrock crust clamping.
func stamp_crater(
	world_pos: Vector3,
	radius_m: float = 3.2,
	depth_m: float = 1.05,
	rim_ratio: float = 0.035,
	scorch_strength: float = 0.82,
	noise_seed: float = 1.0,
	biome_mgr: RefCounted = null
) -> Dictionary:
	var center_dir: Vector3 = world_pos.normalized()
	if center_dir.is_zero_approx():
		return {}

	var surface_softness: float = get_surface_firmness(center_dir, biome_mgr)
	var depth_scaled: float = depth_m * lerpf(0.68, 1.05, surface_softness)
	var outer_r: float = radius_m * 1.48
	var outer_chord_sq: float = (outer_r / PLANET_RADIUS) * (outer_r / PLANET_RADIUS)
	var candidates: Array[Vector4i] = _collect_candidate_tiles_for_sphere(center_dir, outer_r)
	var tile_span: float = 2.0 / float(FACE_TILES)
	var affected_chunks: Dictionary = {}
	var affected_subtiles: Array[Vector4i] = []

	var check_landmarks: bool = false
	for core in _landmark_cores:
		var l_dir: Vector3 = core["dir"]
		if center_dir.distance_to(l_dir) * PLANET_RADIUS <= outer_r + float(core["outer_r"]) + 4.0:
			check_landmarks = true
			break
	if not check_landmarks:
		for core in _building_pad_cores.values():
			var l_dir: Vector3 = core["dir"]
			if center_dir.distance_to(l_dir) * PLANET_RADIUS <= outer_r + float(core["outer_r"]) + 4.0:
				check_landmarks = true
				break

	_mutex.lock()
	for tk in candidates:
		var f_idx: int = tk.x
		var cx: int = tk.y
		var cy: int = tk.z
		var s_flat: int = tk.w
		var sx: int = s_flat / SUBTILES_PER_CHUNK
		var sy: int = s_flat % SUBTILES_PER_CHUNK
		var tx: int = cx * SUBTILES_PER_CHUNK + sx
		var ty: int = cy * SUBTILES_PER_CHUNK + sy
		var u0: float = -1.0 + float(tx) * tile_span
		var v0: float = -1.0 + float(ty) * tile_span

		var c_key := Vector3i(f_idx, cx, cy)
		var s_key := Vector2i(sx, sy)
		var existing_rec: MacroChunkRecord = _chunks.get(c_key, null)
		var existing_td: TileDeformData = existing_rec.subtiles.get(s_key, null) if existing_rec != null else null

		var touched_height: bool = false
		var touched_mask: bool = false
		var td: TileDeformData = existing_td

		var local_center_uv: Vector2 = _project_dir_onto_face_unclamped(center_dir, f_idx)
		var has_local_uv: bool = absf(local_center_uv.x) < 1.25 and absf(local_center_uv.y) < 1.25

		# 1. Stamp vertex height_delta (UV-bounded sub-window)
		var iv_lo: int = 0
		var iv_hi: int = TILE_SUBS
		var iu_lo: int = 0
		var iu_hi: int = TILE_SUBS
		if has_local_uv:
			var vc_x: float = ((local_center_uv.x - u0) / tile_span) * float(TILE_SUBS)
			var vc_y: float = ((local_center_uv.y - v0) / tile_span) * float(TILE_SUBS)
			var vert_rad: float = ((outer_r / (PLANET_RADIUS * 0.42)) / tile_span) * float(TILE_SUBS) + 1.5
			iu_lo = clampi(int(floor(vc_x - vert_rad)), 0, TILE_SUBS)
			iu_hi = clampi(int(ceil(vc_x + vert_rad)), 0, TILE_SUBS)
			iv_lo = clampi(int(floor(vc_y - vert_rad)), 0, TILE_SUBS)
			iv_hi = clampi(int(ceil(vc_y + vert_rad)), 0, TILE_SUBS)

		for iv in range(iv_lo, iv_hi + 1):
			var vv: float = v0 + (float(iv) / float(TILE_SUBS)) * tile_span
			for iu in range(iu_lo, iu_hi + 1):
				var uu: float = u0 + (float(iu) / float(TILE_SUBS)) * tile_span
				var v_dir: Vector3 = get_cube_point(f_idx, uu, vv).normalized()
				var c_sq: float = v_dir.distance_squared_to(center_dir)
				if c_sq > outer_chord_sq:
					continue
				var dist_m: float = sqrt(c_sq) * PLANET_RADIUS

				var eff_r: float = radius_m * _organic_crater_jitter(v_dir, center_dir, noise_seed)
				var norm_r: float = dist_m / maxf(eff_r, 0.1)
				if norm_r > 1.46:
					continue

				var prot: float = _landmark_protection_weight(v_dir) if check_landmarks else 1.0
				if prot <= 0.001:
					continue

				var delta_add: float = 0.0
				if norm_r < 0.86:
					var bowl_t: float = norm_r / 0.86
					var s_bowl: float = cos(bowl_t * PI * 0.5)
					delta_add = -depth_scaled * (s_bowl * s_bowl)
				else:
					var rim_t: float = clampf((norm_r - 0.86) / 0.60, 0.0, 1.0)
					var rim_bell: float = sin(rim_t * PI)
					delta_add = depth_scaled * rim_ratio * (rim_bell * rim_bell)
				delta_add *= prot

				if absf(delta_add) < 0.001:
					continue

				if td == null:
					td = _get_or_create_tile_locked(c_key, s_key)
					existing_rec = _chunks[c_key]
				td.ensure_height()

				var v_idx: int = iv * TILE_VERT_SIDE + iu
				var prev_d: float = td.height_delta[v_idx]
				if delta_add > 0.0:
					# Prevent repeated overlapping blasts from piling unrealistic clay rim walls
					var rim_room: float = maxf(0.0, 0.28 - maxf(0.0, prev_d))
					delta_add = minf(delta_add, rim_room * 0.40)
					if absf(delta_add) < 0.001:
						continue
				else:
					# Rock/subsoil compaction slightly resists stacked hits while allowing bedrock breach
					var depth_resist: float = 1.0 / (1.0 + maxf(0.0, -prev_d) * 0.025)
					delta_add *= depth_resist
				var new_d: float = prev_d + delta_add

				# Only query full biome base height when nearing bedrock/ceiling extremes
				if biome_mgr != null and (new_d < -18.0 or new_d > 8.0) and biome_mgr.has_method("get_base_height_3d"):
					var base_h: float = biome_mgr.get_base_height_3d(v_dir)
					var clamped_h: float = clampf(base_h + new_d, BEDROCK_ELEVATION, MAX_TERRAIN_ELEVATION)
					new_d = clamped_h - base_h
				else:
					new_d = clampf(new_d, -110.0, 32.0)

				td.height_delta[v_idx] = new_d
				td.has_height = true
				_has_any_height_deform = true
				td.max_abs_delta = maxf(td.max_abs_delta, absf(new_d))
				existing_rec.max_abs_delta = maxf(existing_rec.max_abs_delta, td.max_abs_delta)
				touched_height = true

		# 2. Stamp 128x128 surface_mask (scorch + rim ejecta + soil churn)
		if has_local_uv:
			var px_center: float = ((local_center_uv.x - u0) / tile_span) * float(TEX_RES)
			var py_center: float = ((local_center_uv.y - v0) / tile_span) * float(TEX_RES)
			var tex_rad_px: float = ((outer_r / (PLANET_RADIUS * 0.42)) / tile_span) * float(TEX_RES)
			var x_lo: int = clampi(int(floor(px_center - tex_rad_px)), 0, TEX_RES - 1)
			var x_hi: int = clampi(int(ceil(px_center + tex_rad_px)), 0, TEX_RES - 1)
			var y_lo: int = clampi(int(floor(py_center - tex_rad_px)), 0, TEX_RES - 1)
			var y_hi: int = clampi(int(ceil(py_center + tex_rad_px)), 0, TEX_RES - 1)

			if x_lo <= x_hi and y_lo <= y_hi:
				for py in range(y_lo, y_hi + 1):
					var tv: float = v0 + ((float(py) + 0.5) / float(TEX_RES)) * tile_span
					for px in range(x_lo, x_hi + 1):
						var tu: float = u0 + ((float(px) + 0.5) / float(TEX_RES)) * tile_span
						var t_dir: Vector3 = get_cube_point(f_idx, tu, tv).normalized()
						var c_sq_t: float = t_dir.distance_squared_to(center_dir)
						if c_sq_t > outer_chord_sq:
							continue
						var d_m: float = sqrt(c_sq_t) * PLANET_RADIUS
						var nr: float = d_m / maxf(radius_m, 0.1)
						if nr > 1.38:
							continue
						var prot_t: float = _landmark_protection_weight(t_dir) if check_landmarks else 1.0
						if prot_t <= 0.01:
							continue

						if td == null:
							td = _get_or_create_tile_locked(c_key, s_key)
							existing_rec = _chunks[c_key]
						td.ensure_mask()

						var b_idx: int = (py * TEX_RES + px) * 4
						var scorch_v: float = pow(clampf(1.0 - nr * 0.82, 0.0, 1.0), 1.4) * scorch_strength * prot_t
						var rim_v: float = 0.0
						if nr >= 0.72 and nr <= 1.34:
							rim_v = sin(((nr - 0.72) / 0.62) * PI) * 0.45 * prot_t
						var churn_v: float = pow(clampf(1.0 - nr * 0.76, 0.0, 1.0), 1.2) * 0.68 * prot_t

						var cur_g: int = td.surface_mask[b_idx + 1]
						var cur_b: int = td.surface_mask[b_idx + 2]
						var cur_a: int = td.surface_mask[b_idx + 3]
						td.surface_mask[b_idx + 1] = maxi(cur_g, clampi(int(round(rim_v * 255.0)), 0, 255))
						td.surface_mask[b_idx + 2] = maxi(cur_b, clampi(int(round(scorch_v * 255.0)), 0, 255))
						td.surface_mask[b_idx + 3] = maxi(cur_a, clampi(int(round(churn_v * 255.0)), 0, 255))
						td.has_mask = true
						touched_mask = true

		if touched_height or touched_mask:
			existing_rec.save_dirty = true
			_dirty_save_chunks[c_key] = true
			_dirty_macro_chunks[c_key] = true
			affected_chunks[c_key] = true
			affected_subtiles.append(tk)
			if touched_mask:
				_dirty_tex_tiles[tk] = true
			if touched_height:
				_dirty_mesh_tiles[tk] = true
				_dirty_col_tiles[tk] = true

	_mutex.unlock()
	return {
		"affected_chunks": affected_chunks.keys(),
		"affected_subtiles": affected_subtiles,
	}

## Stamps a ground-displacing tire furrow + lateral soil berms along a wheel contact segment.
func stamp_tire_segment(
	prev_pos: Vector3,
	cur_pos: Vector3,
	half_width_m: float = 0.27,
	depth_m: float = 0.025,
	berm_m: float = 0.008,
	skid_strength: float = 0.30,
	churn_strength: float = 0.45,
	biome_mgr: RefCounted = null
) -> Dictionary:
	var p0_dir: Vector3 = prev_pos.normalized()
	var p1_dir: Vector3 = cur_pos.normalized()
	if p0_dir.is_zero_approx() or p1_dir.is_zero_approx():
		return {}

	var mid_dir: Vector3 = (p0_dir + p1_dir).normalized()
	var seg_vec: Vector3 = (p1_dir - p0_dir) * PLANET_RADIUS
	var seg_len: float = seg_vec.length()
	var fwd_t: Vector3
	if seg_len > 0.002:
		fwd_t = (seg_vec - mid_dir * seg_vec.dot(mid_dir)).normalized()
	else:
		var arb: Vector3 = Vector3.FORWARD if absf(mid_dir.z) < 0.9 else Vector3.RIGHT
		fwd_t = arb.slide(mid_dir).normalized()
	if fwd_t.is_zero_approx():
		return {}

	var outer_half_w: float = half_width_m * 1.75
	var search_r: float = maxf(seg_len * 0.5 + outer_half_w + 0.55, outer_half_w + 0.55)
	var candidates: Array[Vector4i] = _collect_candidate_tiles_for_sphere(mid_dir, search_r)
	var tile_span: float = 2.0 / float(FACE_TILES)

	var p0_s: Vector3 = p0_dir * PLANET_RADIUS
	var p1_s: Vector3 = p1_dir * PLANET_RADIUS
	var seg_s: Vector3 = p1_s - p0_s
	var seg_len_sq: float = maxf(seg_s.length_squared(), 1e-6)

	var affected_chunks: Dictionary = {}
	var affected_subtiles: Array[Vector4i] = []

	# Only displace 3D terrain vertices during heavy drifting/burnouts/soft mud; normal rolling paints surface tracks only
	var deform_mesh: bool = (depth_m >= 0.014)
	var geom_half_w: float = maxf(half_width_m, 0.42)
	var geom_berm_w: float = geom_half_w * 1.65

	var check_landmarks: bool = false
	var lm_check_r: float = search_r + 4.0
	for core in _landmark_cores:
		if mid_dir.distance_to(core["dir"] as Vector3) * PLANET_RADIUS <= lm_check_r + float(core["outer_r"]):
			check_landmarks = true
			break
	if not check_landmarks:
		for core in _building_pad_cores.values():
			if mid_dir.distance_to(core["dir"] as Vector3) * PLANET_RADIUS <= lm_check_r + float(core["outer_r"]):
				check_landmarks = true
				break

	_mutex.lock()
	for tk in candidates:
		var f_idx: int = tk.x
		var cx: int = tk.y
		var cy: int = tk.z
		var s_flat: int = tk.w
		var sx: int = s_flat / SUBTILES_PER_CHUNK
		var sy: int = s_flat % SUBTILES_PER_CHUNK
		var tx: int = cx * SUBTILES_PER_CHUNK + sx
		var ty: int = cy * SUBTILES_PER_CHUNK + sy
		var u0: float = -1.0 + float(tx) * tile_span
		var v0: float = -1.0 + float(ty) * tile_span

		var c_key := Vector3i(f_idx, cx, cy)
		var s_key := Vector2i(sx, sy)
		var existing_rec: MacroChunkRecord = _chunks.get(c_key, null)
		var existing_td: TileDeformData = existing_rec.subtiles.get(s_key, null) if existing_rec != null else null
		var td: TileDeformData = existing_td

		var touched_height: bool = false
		var touched_mask: bool = false

		# 1. Vertex bounding loop for heavy drift/mud tire ruts (skipped on firm straight driving)
		var local_mid_uv: Vector2 = _project_dir_onto_face_unclamped(mid_dir, f_idx)
		if absf(local_mid_uv.x) <= 1.18 and absf(local_mid_uv.y) <= 1.18:
			var rad_uv: float = (search_r + 1.2) / (PLANET_RADIUS * 0.36)
			if deform_mesh:
				var iu_lo: int = clampi(int(floor(((local_mid_uv.x - rad_uv - u0) / tile_span) * float(TILE_SUBS))), 0, TILE_SUBS)
				var iu_hi: int = clampi(int(ceil(((local_mid_uv.x + rad_uv - u0) / tile_span) * float(TILE_SUBS))), 0, TILE_SUBS)
				var iv_lo: int = clampi(int(floor(((local_mid_uv.y - rad_uv - v0) / tile_span) * float(TILE_SUBS))), 0, TILE_SUBS)
				var iv_hi: int = clampi(int(ceil(((local_mid_uv.y + rad_uv - v0) / tile_span) * float(TILE_SUBS))), 0, TILE_SUBS)

				for iv in range(iv_lo, iv_hi + 1):
					var vv: float = v0 + (float(iv) / float(TILE_SUBS)) * tile_span
					for iu in range(iu_lo, iu_hi + 1):
						var uu: float = u0 + (float(iu) / float(TILE_SUBS)) * tile_span
						var v_dir: Vector3 = get_cube_point(f_idx, uu, vv).normalized()
						var vp: Vector3 = v_dir * PLANET_RADIUS
						var t_seg: float = clampf((vp - p0_s).dot(seg_s) / seg_len_sq, 0.0, 1.0)
						var closest: Vector3 = p0_s + seg_s * t_seg
						var lat_dist: float = vp.distance_to(closest)
						if lat_dist > geom_berm_w:
							continue

						var prot: float = _landmark_protection_weight(v_dir) if check_landmarks else 1.0
						if prot <= 0.01:
							continue

						var v_idx: int = iv * TILE_VERT_SIDE + iu
						var px_v: int = clampi(int(round((float(iu) / float(TILE_SUBS)) * float(TEX_RES - 1))), 0, TEX_RES - 1)
						var py_v: int = clampi(int(round((float(iv) / float(TILE_SUBS)) * float(TEX_RES - 1))), 0, TEX_RES - 1)
						var m_idx: int = (py_v * TEX_RES + px_v) * 4
						var existing_rut_norm: float = (float(td.surface_mask[m_idx]) / 255.0) if (td != null and td.has_mask) else 0.0

						var delta_add: float = 0.0
						if lat_dist < geom_half_w:
							var w_t: float = lat_dist / geom_half_w
							var target_rut: float = minf(depth_m, MAX_TIRE_RUT_DEPTH) * cos(w_t * PI * 0.5) * prot
							var room: float = maxf(0.0, target_rut - existing_rut_norm * MAX_TIRE_RUT_DEPTH)
							delta_add = -minf(target_rut * 0.42, room)
						else:
							var b_t: float = (lat_dist - geom_half_w) / (geom_berm_w - geom_half_w)
							var target_berm: float = minf(berm_m, MAX_TIRE_BERM_HEIGHT) * sin(b_t * PI) * prot
							var existing_berm_norm: float = (float(td.surface_mask[m_idx + 1]) / 255.0) if (td != null and td.has_mask) else 0.0
							var berm_room: float = maxf(0.0, target_berm - existing_berm_norm * MAX_TIRE_BERM_HEIGHT)
							delta_add = minf(target_berm * 0.35, berm_room)

						if absf(delta_add) >= 0.002:
							if td == null:
								td = _get_or_create_tile_locked(c_key, s_key)
								existing_rec = _chunks[c_key]
							td.ensure_height()
							var new_d: float = td.height_delta[v_idx] + delta_add
							if biome_mgr != null and (new_d < -18.0 or new_d > 8.0) and biome_mgr.has_method("get_base_height_3d"):
								var base_h: float = biome_mgr.get_base_height_3d(v_dir)
								new_d = clampf(base_h + new_d, BEDROCK_ELEVATION, MAX_TERRAIN_ELEVATION) - base_h
							else:
								new_d = clampf(new_d, -110.0, 32.0)
							td.height_delta[v_idx] = new_d
							td.has_height = true
							_has_any_height_deform = true
							td.max_abs_delta = maxf(td.max_abs_delta, absf(new_d))
							existing_rec.max_abs_delta = maxf(existing_rec.max_abs_delta, td.max_abs_delta)
							touched_height = true

			# 2. High-res 128x128 (~0.29m/texel) tire track rut + twin berm + skid mask
			var px_lo: int = clampi(int(floor(((local_mid_uv.x - rad_uv - u0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
			var px_hi: int = clampi(int(ceil(((local_mid_uv.x + rad_uv - u0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
			var py_lo: int = clampi(int(floor(((local_mid_uv.y - rad_uv - v0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
			var py_hi: int = clampi(int(ceil(((local_mid_uv.y + rad_uv - v0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)

			var rut_norm_target: float = clampf(depth_m / MAX_TIRE_RUT_DEPTH, 0.15, 1.0)
			var berm_norm_target: float = clampf(berm_m / MAX_TIRE_BERM_HEIGHT, 0.10, 1.0)

			for py in range(py_lo, py_hi + 1):
				var tv: float = v0 + ((float(py) + 0.5) / float(TEX_RES)) * tile_span
				for px in range(px_lo, px_hi + 1):
					var tu: float = u0 + ((float(px) + 0.5) / float(TEX_RES)) * tile_span
					var t_dir: Vector3 = get_cube_point(f_idx, tu, tv).normalized()
					var tp: Vector3 = t_dir * PLANET_RADIUS
					var t_seg: float = clampf((tp - p0_s).dot(seg_s) / seg_len_sq, 0.0, 1.0)
					var closest: Vector3 = p0_s + seg_s * t_seg
					var lat_d: float = tp.distance_to(closest)
					if lat_d > outer_half_w:
						continue

					var prot_t: float = _landmark_protection_weight(t_dir) if check_landmarks else 1.0
					if prot_t <= 0.01:
						continue

					if td == null:
						td = _get_or_create_tile_locked(c_key, s_key)
						existing_rec = _chunks[c_key]
					td.ensure_mask()

					var b_idx: int = (py * TEX_RES + px) * 4
					if lat_d < half_width_m:
						var fall: float = cos((lat_d / half_width_m) * PI * 0.5)
						var r_val: int = clampi(int(round(fall * rut_norm_target * prot_t * 255.0)), 0, 255)
						var b_val: int = clampi(int(round(fall * skid_strength * prot_t * 255.0)), 0, 255)
						var a_val: int = clampi(int(round(fall * churn_strength * prot_t * 255.0)), 0, 255)
						if r_val > td.surface_mask[b_idx]:
							td.surface_mask[b_idx] = r_val
							touched_mask = true
						if b_val > td.surface_mask[b_idx + 2]:
							td.surface_mask[b_idx + 2] = b_val
							touched_mask = true
						if a_val > td.surface_mask[b_idx + 3]:
							td.surface_mask[b_idx + 3] = a_val
							touched_mask = true
					else:
						var b_t: float = (lat_d - half_width_m) / (outer_half_w - half_width_m)
						var berm_fall: float = sin(b_t * PI)
						var g_val: int = clampi(int(round(berm_fall * berm_norm_target * prot_t * 255.0)), 0, 255)
						var a_val2: int = clampi(int(round(berm_fall * churn_strength * 0.7 * prot_t * 255.0)), 0, 255)
						if g_val > td.surface_mask[b_idx + 1]:
							td.surface_mask[b_idx + 1] = g_val
							touched_mask = true
						if a_val2 > td.surface_mask[b_idx + 3]:
							td.surface_mask[b_idx + 3] = a_val2
							touched_mask = true
					if touched_mask:
						td.has_mask = true

		if touched_height or touched_mask:
			existing_rec.save_dirty = true
			_dirty_save_chunks[c_key] = true
			affected_chunks[c_key] = true
			affected_subtiles.append(tk)
			if touched_mask:
				_dirty_tex_tiles[tk] = true
			if touched_height:
				_dirty_mesh_tiles[tk] = true
				if td.max_abs_delta >= 0.12:
					_dirty_col_tiles[tk] = true

	_mutex.unlock()
	return {
		"affected_chunks": affected_chunks.keys(),
		"affected_subtiles": affected_subtiles,
	}

## Stamps a compact ground divot/scorch mark (for bullets, sniper shots, axe strikes, slides, crashes).
func stamp_divot(
	world_pos: Vector3,
	radius_m: float = 0.65,
	depth_m: float = 0.16,
	scorch_strength: float = 0.55,
	churn_strength: float = 0.75,
	biome_mgr: RefCounted = null
) -> Dictionary:
	return stamp_crater(world_pos, radius_m, depth_m, 0.10, scorch_strength, randf_range(0.0, 50.0), biome_mgr) if radius_m >= 1.2 else _stamp_small_divot(world_pos, radius_m, depth_m, scorch_strength, churn_strength, biome_mgr)

func _stamp_small_divot(
	world_pos: Vector3,
	radius_m: float,
	depth_m: float,
	scorch_strength: float,
	churn_strength: float,
	biome_mgr: RefCounted
) -> Dictionary:
	var center_dir: Vector3 = world_pos.normalized()
	if center_dir.is_zero_approx():
		return {}
	var surface_softness: float = get_surface_firmness(center_dir, biome_mgr)
	var eff_depth: float = depth_m * lerpf(0.45, 1.0, surface_softness)
	var deform_verts: bool = (eff_depth >= 0.015)
	var candidates: Array[Vector4i] = _collect_candidate_tiles_for_sphere(center_dir, maxf(radius_m, 0.55))
	var tile_span: float = 2.0 / float(FACE_TILES)
	var affected_chunks: Dictionary = {}
	var affected_subtiles: Array[Vector4i] = []
	var geom_r: float = maxf(radius_m, 0.48)

	_mutex.lock()
	for tk in candidates:
		var f_idx: int = tk.x
		var cx: int = tk.y
		var cy: int = tk.z
		var s_flat: int = tk.w
		var sx: int = s_flat / SUBTILES_PER_CHUNK
		var sy: int = s_flat % SUBTILES_PER_CHUNK
		var tx: int = cx * SUBTILES_PER_CHUNK + sx
		var ty: int = cy * SUBTILES_PER_CHUNK + sy
		var u0: float = -1.0 + float(tx) * tile_span
		var v0: float = -1.0 + float(ty) * tile_span

		var c_key := Vector3i(f_idx, cx, cy)
		var s_key := Vector2i(sx, sy)
		var existing_rec: MacroChunkRecord = _chunks.get(c_key, null)
		var existing_td: TileDeformData = existing_rec.subtiles.get(s_key, null) if existing_rec != null else null
		var td: TileDeformData = existing_td

		var touched_height: bool = false
		var touched_mask: bool = false

		var local_c_uv: Vector2 = _project_dir_onto_face_unclamped(center_dir, f_idx)
		if absf(local_c_uv.x) <= 1.2 and absf(local_c_uv.y) <= 1.2:
			var rad_uv: float = (geom_r + 1.0) / (PLANET_RADIUS * 0.36)
			if deform_verts:
				var iu_lo: int = clampi(int(floor(((local_c_uv.x - rad_uv - u0) / tile_span) * float(TILE_SUBS))), 0, TILE_SUBS)
				var iu_hi: int = clampi(int(ceil(((local_c_uv.x + rad_uv - u0) / tile_span) * float(TILE_SUBS))), 0, TILE_SUBS)
				var iv_lo: int = clampi(int(floor(((local_c_uv.y - rad_uv - v0) / tile_span) * float(TILE_SUBS))), 0, TILE_SUBS)
				var iv_hi: int = clampi(int(ceil(((local_c_uv.y + rad_uv - v0) / tile_span) * float(TILE_SUBS))), 0, TILE_SUBS)

				for iv in range(iv_lo, iv_hi + 1):
					var vv: float = v0 + (float(iv) / float(TILE_SUBS)) * tile_span
					for iu in range(iu_lo, iu_hi + 1):
						var uu: float = u0 + (float(iu) / float(TILE_SUBS)) * tile_span
						var v_dir: Vector3 = get_cube_point(f_idx, uu, vv).normalized()
						var dist_m: float = v_dir.distance_to(center_dir) * PLANET_RADIUS
						if dist_m > geom_r:
							continue
						var prot: float = _landmark_protection_weight(v_dir)
						if prot <= 0.01:
							continue
						var fall: float = cos((dist_m / geom_r) * PI * 0.5)
						var d_add: float = -eff_depth * fall * prot
						if absf(d_add) < 0.002:
							continue
						if td == null:
							td = _get_or_create_tile_locked(c_key, s_key)
							existing_rec = _chunks[c_key]
						td.ensure_height()
						var v_idx: int = iv * TILE_VERT_SIDE + iu
						var new_d: float = td.height_delta[v_idx] + d_add
						if biome_mgr != null and biome_mgr.has_method("get_base_height_3d"):
							var base_h: float = biome_mgr.get_base_height_3d(v_dir)
							new_d = clampf(base_h + new_d, BEDROCK_ELEVATION, MAX_TERRAIN_ELEVATION) - base_h
						td.height_delta[v_idx] = new_d
						td.has_height = true
						_has_any_height_deform = true
						td.max_abs_delta = maxf(td.max_abs_delta, absf(new_d))
						existing_rec.max_abs_delta = maxf(existing_rec.max_abs_delta, td.max_abs_delta)
						touched_height = true

			var px_lo: int = clampi(int(floor(((local_c_uv.x - rad_uv - u0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
			var px_hi: int = clampi(int(ceil(((local_c_uv.x + rad_uv - u0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
			var py_lo: int = clampi(int(floor(((local_c_uv.y - rad_uv - v0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
			var py_hi: int = clampi(int(ceil(((local_c_uv.y + rad_uv - v0) / tile_span) * float(TEX_RES))), 0, TEX_RES - 1)
			var mask_r: float = clampf(radius_m, 0.30, 0.75)
			for py in range(py_lo, py_hi + 1):
				var tv: float = v0 + ((float(py) + 0.5) / float(TEX_RES)) * tile_span
				for px in range(px_lo, px_hi + 1):
					var tu: float = u0 + ((float(px) + 0.5) / float(TEX_RES)) * tile_span
					var t_dir: Vector3 = get_cube_point(f_idx, tu, tv).normalized()
					var d_m: float = t_dir.distance_to(center_dir) * PLANET_RADIUS
					if d_m > mask_r:
						continue
					var prot_t: float = _landmark_protection_weight(t_dir)
					if prot_t <= 0.01:
						continue
					if td == null:
						td = _get_or_create_tile_locked(c_key, s_key)
						existing_rec = _chunks[c_key]
					td.ensure_mask()
					var fall_t: float = 1.0 - (d_m / mask_r)
					var b_idx: int = (py * TEX_RES + px) * 4
					td.surface_mask[b_idx] = maxi(td.surface_mask[b_idx], clampi(int(round(fall_t * 95.0 * prot_t)), 0, 255))
					td.surface_mask[b_idx + 2] = maxi(td.surface_mask[b_idx + 2], clampi(int(round(fall_t * scorch_strength * 200.0 * prot_t)), 0, 255))
					td.surface_mask[b_idx + 3] = maxi(td.surface_mask[b_idx + 3], clampi(int(round(fall_t * churn_strength * 190.0 * prot_t)), 0, 255))
					td.has_mask = true
					touched_mask = true

		if touched_height or touched_mask:
			existing_rec.save_dirty = true
			_dirty_save_chunks[c_key] = true
			affected_chunks[c_key] = true
			affected_subtiles.append(tk)
			if touched_mask:
				_dirty_tex_tiles[tk] = true
			if touched_height:
				_dirty_mesh_tiles[tk] = true
				if td.max_abs_delta >= 0.12:
					_dirty_col_tiles[tk] = true

	_mutex.unlock()
	return {
		"affected_chunks": affected_chunks.keys(),
		"affected_subtiles": affected_subtiles,
	}

## Pops pending dirty notifications cleanly for WorldStreamer incremental updates.
func consume_dirty_updates() -> Dictionary:
	_mutex.lock()
	var tex_list: Array = _dirty_tex_tiles.keys()
	var mesh_list: Array = _dirty_mesh_tiles.keys()
	var col_list: Array = _dirty_col_tiles.keys()
	var macro_list: Array = _dirty_macro_chunks.keys()
	_dirty_tex_tiles.clear()
	_dirty_mesh_tiles.clear()
	_dirty_col_tiles.clear()
	_dirty_macro_chunks.clear()
	_mutex.unlock()
	return {
		"tex": tex_list,
		"mesh": mesh_list,
		"col": col_list,
		"macro": macro_list,
	}

func get_stats() -> Dictionary:
	_mutex.lock()
	var chunk_cnt: int = _chunks.size()
	var tile_cnt: int = 0
	var max_d: float = 0.0
	for rec in _chunks.values():
		tile_cnt += rec.subtiles.size()
		max_d = maxf(max_d, rec.max_abs_delta)
	var b_cnt: int = _settlement_buildings.size()
	var collapsed_cnt: int = 0
	for b_rec in _settlement_buildings.values():
		if bool((b_rec as Dictionary).get("collapsed", false)):
			collapsed_cnt += 1
	_mutex.unlock()
	return {
		"modified_chunks": chunk_cnt,
		"modified_subtiles": tile_cnt,
		"max_abs_delta": max_d,
		"world_seed": world_seed,
		"modified_buildings": b_cnt,
		"collapsed_buildings": collapsed_cnt,
	}

func mark_building_piece_broken(building_id: String, piece_idx: int) -> void:
	if building_id == "" or piece_idx < 0:
		return
	_mutex.lock()
	if not _settlement_buildings.has(building_id):
		_settlement_buildings[building_id] = {"collapsed": false, "broken": {}, "hp_ratio": -1.0, "glass_broken": false}
	var rec: Dictionary = _settlement_buildings[building_id]
	var brk: Dictionary = rec["broken"]
	if not brk.has(piece_idx):
		brk[piece_idx] = true
		_settlement_dirty = true
	_mutex.unlock()

func mark_building_damage_state(building_id: String, hp_ratio: float, glass_broken: bool) -> void:
	if building_id == "":
		return
	_mutex.lock()
	if not _settlement_buildings.has(building_id):
		_settlement_buildings[building_id] = {"collapsed": false, "broken": {}, "hp_ratio": hp_ratio, "glass_broken": glass_broken}
	else:
		var rec: Dictionary = _settlement_buildings[building_id]
		rec["hp_ratio"] = hp_ratio
		rec["glass_broken"] = glass_broken or bool(rec.get("glass_broken", false))
	_settlement_dirty = true
	_mutex.unlock()

func mark_building_collapsed(building_id: String) -> void:
	if building_id == "":
		return
	_mutex.lock()
	if not _settlement_buildings.has(building_id):
		_settlement_buildings[building_id] = {"collapsed": true, "broken": {}, "hp_ratio": 0.0, "glass_broken": true}
	else:
		var rec: Dictionary = _settlement_buildings[building_id]
		rec["collapsed"] = true
		rec["hp_ratio"] = 0.0
		rec["glass_broken"] = true
	_settlement_dirty = true
	_mutex.unlock()
	unregister_building_pad(building_id)

func get_building_destruction_state(building_id: String) -> Dictionary:
	if building_id == "":
		return {}
	_mutex.lock()
	if not _settlement_buildings.has(building_id):
		_mutex.unlock()
		return {}
	var rec: Dictionary = _settlement_buildings[building_id]
	var out := {
		"collapsed": bool(rec.get("collapsed", false)),
		"broken_indices": (rec.get("broken", {}) as Dictionary).keys().duplicate(),
		"hp_ratio": float(rec.get("hp_ratio", -1.0)),
		"glass_broken": bool(rec.get("glass_broken", false)),
	}
	_mutex.unlock()
	return out

func upsert_building_mod(mod_data: Dictionary) -> void:
	var mid: String = str(mod_data.get("mod_id", ""))
	if mid.is_empty():
		return
	_mutex.lock()
	_building_mods[mid] = mod_data.duplicate(true)
	_mods_dirty = true
	_mutex.unlock()

func remove_building_mod(mod_id: String) -> void:
	if mod_id.is_empty():
		return
	_mutex.lock()
	if _building_mods.erase(mod_id):
		_mods_dirty = true
	_mutex.unlock()

func get_building_mods_for_building(building_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	_mutex.lock()
	for mid in _building_mods.keys():
		var rec: Dictionary = _building_mods[mid]
		if str(rec.get("building_id", "")) == building_id:
			out.append(rec.duplicate(true))
	_mutex.unlock()
	return out

func get_all_building_mods() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	_mutex.lock()
	for mid in _building_mods.keys():
		out.append((_building_mods[mid] as Dictionary).duplicate(true))
	_mutex.unlock()
	return out

func set_claimed_safehouse(info: Dictionary) -> void:
	_mutex.lock()
	_claimed_safehouse = info.duplicate(true)
	_mods_dirty = true
	_mutex.unlock()

func get_claimed_safehouse() -> Dictionary:
	_mutex.lock()
	var out: Dictionary = _claimed_safehouse.duplicate(true)
	_mutex.unlock()
	return out

func clear_claimed_safehouse() -> void:
	_mutex.lock()
	if not _claimed_safehouse.is_empty():
		_claimed_safehouse.clear()
		_mods_dirty = true
	_mutex.unlock()

# ==============================================================================
# DISK PERSISTENCE (ZSTD-COMPRESSED SPARSE SECTOR BINARIES IN user://planet_save/)
# ==============================================================================

func _meta_path() -> String:
	return save_dir.path_join("meta.json")

func _settlement_file_path(seed_val: int) -> String:
	return save_dir.path_join("settlements_%d.bin" % seed_val)

func _settlement_mods_file_path(seed_val: int) -> String:
	return save_dir.path_join("settlement_mods_%d.bin" % seed_val)

func _chunk_file_name(seed_val: int, f_idx: int, cx: int, cy: int) -> String:
	return "chunk_%d_%d_%d_%d.bin" % [seed_val, f_idx, cx, cy]

func _ensure_save_dir() -> Error:
	if not DirAccess.dir_exists_absolute(save_dir):
		return DirAccess.make_dir_recursive_absolute(save_dir)
	return OK

func _write_meta_file() -> void:
	if not persistence_enabled:
		return
	if _ensure_save_dir() != OK:
		return
	var meta := {
		"version": SAVE_FORMAT_VERSION,
		"world_seed": world_seed,
		"world_day": world_day,
		"saved_unix": int(Time.get_unix_time_from_system()),
	}
	var f := FileAccess.open(_meta_path(), FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(meta))
		f.close()

func load_world_state() -> int:
	if not persistence_enabled:
		return world_seed
	_mutex.lock()
	_chunks.clear()
	_dirty_save_chunks.clear()
	_dirty_tex_tiles.clear()
	_dirty_mesh_tiles.clear()
	_dirty_col_tiles.clear()
	_dirty_macro_chunks.clear()
	_settlement_buildings.clear()
	_settlement_dirty = false
	_building_mods.clear()
	_claimed_safehouse.clear()
	_mods_dirty = false

	if DirAccess.dir_exists_absolute(save_dir):
		var meta_p := _meta_path()
		if FileAccess.file_exists(meta_p):
			var mf := FileAccess.open(meta_p, FileAccess.READ)
			if mf:
				var parsed = JSON.parse_string(mf.get_as_text())
				mf.close()
				if parsed is Dictionary:
					if parsed.has("world_seed"):
						world_seed = int(parsed["world_seed"])
					if parsed.has("world_day"):
						world_day = maxf(0.0, float(parsed["world_day"]))

		var prefix: String = "chunk_%d_" % world_seed
		var da := DirAccess.open(save_dir)
		if da:
			da.list_dir_begin()
			var fname: String = da.get_next()
			while fname != "":
				if not da.current_is_dir() and fname.begins_with(prefix) and fname.ends_with(".bin"):
					_load_chunk_file_locked(save_dir.path_join(fname))
				fname = da.get_next()
			da.list_dir_end()
		_load_settlement_file_locked(_settlement_file_path(world_seed))
		_load_settlement_mods_file_locked(_settlement_mods_file_path(world_seed))
	_mutex.unlock()
	return world_seed

func _load_settlement_file_locked(path: String) -> void:
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if not f:
		return
	var magic: int = f.get_32()
	var ver: int = f.get_16()
	if magic != 0x45485342 or (ver != 1 and ver != 2): # "EHSB"
		f.close()
		return
	var b_count: int = f.get_32()
	for _i in range(b_count):
		var id_len: int = f.get_16()
		var id_buf: PackedByteArray = f.get_buffer(id_len)
		var bid: String = id_buf.get_string_from_utf8()
		var collapsed_flag: bool = (f.get_8() != 0)
		var hp_ratio: float = 0.0 if collapsed_flag else -1.0
		var glass_broken: bool = collapsed_flag
		if ver >= 2:
			hp_ratio = float(f.get_float())
			glass_broken = (f.get_8() != 0)
		var p_cnt: int = f.get_16()
		var brk_dict: Dictionary = {}
		for _j in range(p_cnt):
			brk_dict[int(f.get_16())] = true
		_settlement_buildings[bid] = {
			"collapsed": collapsed_flag,
			"broken": brk_dict,
			"hp_ratio": hp_ratio,
			"glass_broken": glass_broken,
		}
	f.close()

func _write_settlement_file(seed_val: int, snapshot: Dictionary) -> void:
	if _ensure_save_dir() != OK:
		return
	var f := FileAccess.open_compressed(_settlement_file_path(seed_val), FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if not f:
		return
	f.store_32(0x45485342) # "EHSB"
	f.store_16(2)
	f.store_32(snapshot.size())
	for bid in snapshot.keys():
		var id_bytes: PackedByteArray = str(bid).to_utf8_buffer()
		f.store_16(id_bytes.size())
		f.store_buffer(id_bytes)
		var rec: Dictionary = snapshot[bid]
		f.store_8(1 if bool(rec.get("collapsed", false)) else 0)
		f.store_float(float(rec.get("hp_ratio", -1.0)))
		f.store_8(1 if bool(rec.get("glass_broken", false)) else 0)
		var brk_arr: Array = rec.get("broken_arr", [])
		f.store_16(brk_arr.size())
		for pidx in brk_arr:
			f.store_16(int(pidx))
	f.close()

static func _store_vec3_double(f: FileAccess, v: Vector3) -> void:
	f.store_double(v.x)
	f.store_double(v.y)
	f.store_double(v.z)

static func _get_vec3_double(f: FileAccess) -> Vector3:
	var x: float = float(f.get_double())
	var y: float = float(f.get_double())
	var z: float = float(f.get_double())
	return Vector3(x, y, z)

func _load_settlement_mods_file_locked(path: String) -> void:
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if not f:
		return
	var magic: int = f.get_32()
	var ver: int = f.get_16()
	if magic != 0x4548424D or ver != 1: # "EHBM"
		f.close()
		return
	var has_claim: bool = (f.get_8() != 0)
	if has_claim:
		var bid_len: int = f.get_16()
		var c_bid: String = f.get_buffer(bid_len).get_string_from_utf8()
		var cid_len: int = f.get_16()
		var c_cid: String = f.get_buffer(cid_len).get_string_from_utf8()
		var c_pos: Vector3 = _get_vec3_double(f)
		var c_dir: Vector3 = _get_vec3_double(f)
		_claimed_safehouse = {
			"building_id": c_bid,
			"cluster_id": c_cid,
			"pos": c_pos,
			"dir": c_dir,
		}
	var count: int = f.get_32()
	for _i in range(count):
		var mid_len: int = f.get_16()
		var mid: String = f.get_buffer(mid_len).get_string_from_utf8()
		var type_len: int = f.get_16()
		var mtype: String = f.get_buffer(type_len).get_string_from_utf8()
		var bid_len: int = f.get_16()
		var bid: String = f.get_buffer(bid_len).get_string_from_utf8()
		var cid_len: int = f.get_16()
		var cid: String = f.get_buffer(cid_len).get_string_from_utf8()
		var sock_idx: int = int(f.get_32())
		if sock_idx > 2147483647:
			sock_idx -= 4294967296
		var hp: float = float(f.get_float())
		var max_hp: float = float(f.get_float())
		var yaw_deg: float = float(f.get_float())
		var flags: int = f.get_8()
		var m_pos: Vector3 = _get_vec3_double(f)
		var m_norm: Vector3 = _get_vec3_double(f)
		var m_fwd: Vector3 = _get_vec3_double(f)
		_building_mods[mid] = {
			"mod_id": mid,
			"mod_type": mtype,
			"building_id": bid,
			"cluster_id": cid,
			"socket_idx": sock_idx,
			"hp": hp,
			"max_hp": max_hp,
			"yaw_deg": yaw_deg,
			"is_open": (flags & 1) != 0,
			"is_locked": (flags & 2) != 0,
			"pos": m_pos,
			"normal": m_norm,
			"forward": m_fwd,
		}
	f.close()

func _write_settlement_mods_file(seed_val: int, claim_snap: Dictionary, mods_arr: Array[Dictionary]) -> void:
	if _ensure_save_dir() != OK:
		return
	var f := FileAccess.open_compressed(_settlement_mods_file_path(seed_val), FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if not f:
		return
	f.store_32(0x4548424D) # "EHBM"
	f.store_16(1)
	var has_claim: bool = not claim_snap.is_empty() and not str(claim_snap.get("building_id", "")).is_empty()
	f.store_8(1 if has_claim else 0)
	if has_claim:
		var bid_bytes: PackedByteArray = str(claim_snap.get("building_id", "")).to_utf8_buffer()
		f.store_16(bid_bytes.size())
		f.store_buffer(bid_bytes)
		var cid_bytes: PackedByteArray = str(claim_snap.get("cluster_id", "")).to_utf8_buffer()
		f.store_16(cid_bytes.size())
		f.store_buffer(cid_bytes)
		var c_pos: Vector3 = claim_snap.get("pos", Vector3.ZERO) if claim_snap.get("pos") is Vector3 else Vector3.ZERO
		var c_dir: Vector3 = claim_snap.get("dir", Vector3.UP) if claim_snap.get("dir") is Vector3 else Vector3.UP
		_store_vec3_double(f, c_pos)
		_store_vec3_double(f, c_dir)
	f.store_32(mods_arr.size())
	for rec in mods_arr:
		for key_name in ["mod_id", "mod_type", "building_id", "cluster_id"]:
			var bytes: PackedByteArray = str(rec.get(key_name, "")).to_utf8_buffer()
			f.store_16(bytes.size())
			f.store_buffer(bytes)
		var sidx: int = int(rec.get("socket_idx", -1))
		f.store_32(sidx if sidx >= 0 else (4294967296 + sidx))
		f.store_float(float(rec.get("hp", 100.0)))
		f.store_float(float(rec.get("max_hp", 100.0)))
		f.store_float(float(rec.get("yaw_deg", 0.0)))
		var flags: int = (1 if bool(rec.get("is_open", false)) else 0) | (2 if bool(rec.get("is_locked", false)) else 0)
		f.store_8(flags)
		_store_vec3_double(f, rec.get("pos", Vector3.ZERO))
		_store_vec3_double(f, rec.get("normal", Vector3.UP))
		_store_vec3_double(f, rec.get("forward", Vector3.FORWARD))
	f.close()

func _load_chunk_file_locked(path: String) -> void:
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if not f:
		return
	var magic: int = f.get_32()
	var ver: int = f.get_16()
	if magic != 0x45484450 or ver != SAVE_FORMAT_VERSION:
		f.close()
		return
	var f_idx: int = f.get_8()
	var cx: int = f.get_8()
	var cy: int = f.get_8()
	var has_veg: bool = (f.get_8() != 0)
	var rec := MacroChunkRecord.new(f_idx, cx, cy)
	if has_veg:
		var veg_len: int = f.get_16()
		var veg_buf: PackedByteArray = f.get_buffer(veg_len)
		if veg_buf.size() == VEG_BITSET_BYTES:
			rec.destroyed_veg_bits = veg_buf
			rec.has_destroyed_veg = true
	var sub_count: int = f.get_16()
	for _i in range(sub_count):
		var sx: int = f.get_8()
		var sy: int = f.get_8()
		var flags: int = f.get_8()
		var td := TileDeformData.new()
		if (flags & 1) != 0:
			var h_bytes: PackedByteArray = f.get_buffer(TILE_VERT_COUNT * 4)
			if h_bytes.size() == TILE_VERT_COUNT * 4:
				td.height_delta = h_bytes.to_float32_array()
				td.has_height = true
				_has_any_height_deform = true
				for fv in td.height_delta:
					td.max_abs_delta = maxf(td.max_abs_delta, absf(fv))
		if (flags & 2) != 0:
			var m_bytes: PackedByteArray = f.get_buffer(TEX_BYTE_LEN)
			if m_bytes.size() == TEX_BYTE_LEN:
				td.surface_mask = m_bytes
				td.has_mask = true
		if td.has_height or td.has_mask:
			rec.subtiles[Vector2i(sx, sy)] = td
			rec.max_abs_delta = maxf(rec.max_abs_delta, td.max_abs_delta)
	f.close()
	var c_key := Vector3i(f_idx, cx, cy)
	_chunks[c_key] = rec

func save_dirty_chunks(max_chunks: int = 2) -> int:
	if not persistence_enabled:
		return 0
	if _save_task_id >= 0:
		if not WorkerThreadPool.is_task_completed(_save_task_id):
			return 0
		WorkerThreadPool.wait_for_task_completion(_save_task_id)
		_save_task_id = -1
	var to_save: Array[Dictionary] = []
	var settlement_snap: Dictionary = {}
	var save_settlements: bool = false
	var mods_snap: Array[Dictionary] = []
	var claim_snap: Dictionary = {}
	var save_mods: bool = false
	var cur_seed: int = world_seed
	_mutex.lock()
	if _settlement_dirty:
		_settlement_dirty = false
		save_settlements = true
		for bid in _settlement_buildings.keys():
			var rec: Dictionary = _settlement_buildings[bid]
			settlement_snap[bid] = {
				"collapsed": bool(rec.get("collapsed", false)),
				"hp_ratio": float(rec.get("hp_ratio", -1.0)),
				"glass_broken": bool(rec.get("glass_broken", false)),
				"broken_arr": (rec.get("broken", {}) as Dictionary).keys().duplicate(),
			}
	if _mods_dirty:
		_mods_dirty = false
		save_mods = true
		claim_snap = _claimed_safehouse.duplicate(true)
		for mid in _building_mods.keys():
			mods_snap.append((_building_mods[mid] as Dictionary).duplicate(true))
	if not _dirty_save_chunks.is_empty():
		var count: int = 0
		var keys: Array = _dirty_save_chunks.keys()
		for c_key in keys:
			if count >= max_chunks:
				break
			_dirty_save_chunks.erase(c_key)
			var rec: MacroChunkRecord = _chunks.get(c_key, null)
			if rec != null:
				rec.save_dirty = false
				to_save.append(_serialize_chunk_record_locked(rec))
				count += 1
	_mutex.unlock()

	if to_save.is_empty() and not save_settlements and not save_mods:
		return 0
	var count_written: int = to_save.size() + (1 if save_settlements else 0) + (1 if save_mods else 0)
	_save_task_id = WorkerThreadPool.add_task(func() -> void:
		_write_meta_file()
		for item in to_save:
			_write_chunk_record_file(item)
		if save_settlements:
			_write_settlement_file(cur_seed, settlement_snap)
		if save_mods:
			_write_settlement_mods_file(cur_seed, claim_snap, mods_snap)
	)
	return count_written

func flush_all_dirty() -> void:
	_wait_save_worker()
	if not persistence_enabled:
		return
	var to_save: Array[Dictionary] = []
	var settlement_snap: Dictionary = {}
	var save_settlements: bool = false
	var mods_snap: Array[Dictionary] = []
	var claim_snap: Dictionary = {}
	var save_mods: bool = false
	var cur_seed: int = world_seed
	_mutex.lock()
	for c_key in _dirty_save_chunks.keys():
		var rec: MacroChunkRecord = _chunks.get(c_key, null)
		if rec != null:
			rec.save_dirty = false
			to_save.append(_serialize_chunk_record_locked(rec))
	_dirty_save_chunks.clear()
	if _settlement_dirty:
		_settlement_dirty = false
		save_settlements = true
		for bid in _settlement_buildings.keys():
			var rec_b: Dictionary = _settlement_buildings[bid]
			settlement_snap[bid] = {
				"collapsed": bool(rec_b.get("collapsed", false)),
				"hp_ratio": float(rec_b.get("hp_ratio", -1.0)),
				"glass_broken": bool(rec_b.get("glass_broken", false)),
				"broken_arr": (rec_b.get("broken", {}) as Dictionary).keys().duplicate(),
			}
	if _mods_dirty:
		_mods_dirty = false
		save_mods = true
		claim_snap = _claimed_safehouse.duplicate(true)
		for mid in _building_mods.keys():
			mods_snap.append((_building_mods[mid] as Dictionary).duplicate(true))
	_mutex.unlock()

	if to_save.is_empty() and not save_settlements and not save_mods:
		return
	_write_meta_file()
	for item in to_save:
		_write_chunk_record_file(item)
	if save_settlements:
		_write_settlement_file(cur_seed, settlement_snap)
	if save_mods:
		_write_settlement_mods_file(cur_seed, claim_snap, mods_snap)

func _serialize_chunk_record_locked(rec: MacroChunkRecord) -> Dictionary:
	var sub_entries: Array[Dictionary] = []
	for s_key in rec.subtiles.keys():
		var td: TileDeformData = rec.subtiles[s_key]
		if td.has_height or td.has_mask:
			sub_entries.append({
				"sx": s_key.x,
				"sy": s_key.y,
				"has_height": td.has_height,
				"has_mask": td.has_mask,
				"h_bytes": td.height_delta.to_byte_array() if td.has_height else PackedByteArray(),
				"m_bytes": td.surface_mask.duplicate() if td.has_mask else PackedByteArray(),
			})
	return {
		"seed": world_seed,
		"face": rec.face,
		"cx": rec.cx,
		"cy": rec.cy,
		"has_veg": rec.has_destroyed_veg,
		"veg_bytes": rec.destroyed_veg_bits.duplicate() if rec.has_destroyed_veg else PackedByteArray(),
		"subtiles": sub_entries,
	}

func _write_chunk_record_file(item: Dictionary) -> void:
	if _ensure_save_dir() != OK:
		return
	var path: String = save_dir.path_join(_chunk_file_name(int(item["seed"]), int(item["face"]), int(item["cx"]), int(item["cy"])))
	var f := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if not f:
		return
	f.store_32(0x45484450) # "EHDP"
	f.store_16(SAVE_FORMAT_VERSION)
	f.store_8(int(item["face"]))
	f.store_8(int(item["cx"]))
	f.store_8(int(item["cy"]))
	var has_veg: bool = bool(item["has_veg"])
	f.store_8(1 if has_veg else 0)
	if has_veg:
		var vb: PackedByteArray = item["veg_bytes"]
		f.store_16(vb.size())
		f.store_buffer(vb)
	var subs: Array = item["subtiles"]
	f.store_16(subs.size())
	for st in subs:
		f.store_8(int(st["sx"]))
		f.store_8(int(st["sy"]))
		var flags: int = (1 if bool(st["has_height"]) else 0) | (2 if bool(st["has_mask"]) else 0)
		f.store_8(flags)
		if bool(st["has_height"]):
			f.store_buffer(st["h_bytes"])
		if bool(st["has_mask"]):
			f.store_buffer(st["m_bytes"])
	f.close()

func clear_all_deformations(new_seed: int = -1) -> void:
	_wait_save_worker()
	_mutex.lock()
	if new_seed >= 0:
		world_seed = new_seed
	world_day = 0.0
	_has_any_height_deform = false
	_chunks.clear()
	_dirty_save_chunks.clear()
	_dirty_tex_tiles.clear()
	_dirty_mesh_tiles.clear()
	_dirty_col_tiles.clear()
	_dirty_macro_chunks.clear()
	_settlement_buildings.clear()
	_settlement_dirty = false
	_building_mods.clear()
	_claimed_safehouse.clear()
	_mods_dirty = false
	_mutex.unlock()

	if persistence_enabled and DirAccess.dir_exists_absolute(save_dir):
		var da := DirAccess.open(save_dir)
		if da:
			da.list_dir_begin()
			var fname: String = da.get_next()
			while fname != "":
				if not da.current_is_dir() and fname.ends_with(".bin"):
					da.remove(fname)
				fname = da.get_next()
			da.list_dir_end()
		_write_meta_file()
