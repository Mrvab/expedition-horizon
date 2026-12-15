class_name RoadNetwork
extends RefCounted

## RoadNetwork
## Builds deterministic inter-biome continental highways and biome village feeder roads
## anchored flush to SettlementLayout Entry Gate Connectors across the Cube-Sphere globe.
## Uses lazy 48x48 cube-face slope-aware A* -> geodesic Catmull-Rom splines -> 64x64 spatial hash
## for O(1) height grading (BiomeManager), zone mask rasterization (TerrainChunk),
## vegetation clearing (VegetationSpawner), surface physics (VehicleController), and radar (ExpeditionMap).

const SettlementLayout = preload("res://scripts/world/settlement_layout.gd")
const PLANET_RADIUS: float = 3000.0
const WATER_LEVEL: float = 14.0

const ASTAR_N: int = 48
const HASH_N: int = 64

class MinHeap:
	extends RefCounted
	var _keys: PackedInt32Array = PackedInt32Array()
	var _vals: PackedFloat32Array = PackedFloat32Array()

	func is_empty() -> bool:
		return _keys.is_empty()

	func push(k: int, v: float) -> void:
		var idx: int = _keys.size()
		_keys.append(k)
		_vals.append(v)
		while idx > 0:
			var par: int = (idx - 1) >> 1
			if _vals[par] <= _vals[idx]:
				break
			var tk: int = _keys[par]; _keys[par] = _keys[idx]; _keys[idx] = tk
			var tv: float = _vals[par]; _vals[par] = _vals[idx]; _vals[idx] = tv
			idx = par

	func pop() -> Array:
		var top_k: int = _keys[0]
		var top_v: float = _vals[0]
		var last: int = _keys.size() - 1
		if last > 0:
			_keys[0] = _keys[last]
			_vals[0] = _vals[last]
		_keys.resize(last)
		_vals.resize(last)
		var idx: int = 0
		var sz: int = last
		while true:
			var l: int = idx * 2 + 1
			if l >= sz:
				break
			var r: int = l + 1
			var best: int = l
			if r < sz and _vals[r] < _vals[l]:
				best = r
			if _vals[idx] <= _vals[best]:
				break
			var tk: int = _keys[idx]; _keys[idx] = _keys[best]; _keys[best] = tk
			var tv: float = _vals[idx]; _vals[idx] = _vals[best]; _vals[best] = tv
			idx = best
		return [top_k, top_v]

var routes: Array[Dictionary] = []
var segments: Array[Dictionary] = []
var roadside_clusters: Array[Dictionary] = []
var bridge_decks: Array[Dictionary] = []
var map_polylines: Array[Dictionary] = []

# _grid[face][y * HASH_N + x] -> Array[int] segment indices
var _grid: Array = []

static func cube_point(f_idx: int, u: float, v: float) -> Vector3:
	match f_idx:
		0: return Vector3(u, v, 1.0)
		1: return Vector3(-u, v, -1.0)
		2: return Vector3(1.0, v, -u)
		3: return Vector3(-1.0, v, u)
		4: return Vector3(u, 1.0, -v)
		5: return Vector3(u, -1.0, v)
	return Vector3(u, v, 1.0)

static func dir_to_face_uv_vec(d: Vector3) -> Vector3:
	var ax: float = absf(d.x)
	var ay: float = absf(d.y)
	var az: float = absf(d.z)
	var f_idx: int = 0
	var u: float = 0.0
	var v: float = 0.0
	if ax >= ay and ax >= az:
		var inv: float = 1.0 / maxf(ax, 1e-6)
		if d.x >= 0.0:
			f_idx = 2; u = -d.z * inv; v = d.y * inv
		else:
			f_idx = 3; u = d.z * inv; v = d.y * inv
	elif ay >= ax and ay >= az:
		var inv: float = 1.0 / maxf(ay, 1e-6)
		if d.y >= 0.0:
			f_idx = 4; u = d.x * inv; v = -d.z * inv
		else:
			f_idx = 5; u = d.x * inv; v = d.z * inv
	else:
		var inv: float = 1.0 / maxf(az, 1e-6)
		if d.z >= 0.0:
			f_idx = 0; u = d.x * inv; v = d.y * inv
		else:
			f_idx = 1; u = -d.x * inv; v = d.y * inv
	return Vector3(float(f_idx), clampf(u, -1.0, 1.0), clampf(v, -1.0, 1.0))

static func dir_to_face_uv(d: Vector3) -> Dictionary:
	var fuv: Vector3 = dir_to_face_uv_vec(d)
	return {"face": int(fuv.x), "u": fuv.y, "v": fuv.z}

static func _pack_cell(f_idx: int, ix: int, iy: int) -> int:
	return ((f_idx & 7) << 12) | ((iy & 63) << 6) | (ix & 63)

static func _dir_to_cell_key(d: Vector3, grid_n: int) -> int:
	var fuv: Vector3 = dir_to_face_uv_vec(d)
	var f_idx: int = int(fuv.x)
	var ix: int = clampi(int(floor((fuv.y * 0.5 + 0.5) * float(grid_n))), 0, grid_n - 1)
	var iy: int = clampi(int(floor((fuv.z * 0.5 + 0.5) * float(grid_n))), 0, grid_n - 1)
	return _pack_cell(f_idx, ix, iy)

static func _cell_key_to_dir(key: int, grid_n: int) -> Vector3:
	var f_idx: int = (key >> 12) & 7
	var iy: int = (key >> 6) & 63
	var ix: int = key & 63
	var u: float = -1.0 + (float(ix) + 0.5) * (2.0 / float(grid_n))
	var v: float = -1.0 + (float(iy) + 0.5) * (2.0 / float(grid_n))
	return cube_point(f_idx, u, v).normalized()

func _init() -> void:
	_init_empty_grid()

func _init_empty_grid() -> void:
	_grid.clear()
	for _f in range(6):
		var cells: Array = []
		cells.resize(HASH_N * HASH_N)
		for i in range(HASH_N * HASH_N):
			cells[i] = PackedInt32Array()
		_grid.append(cells)

func build(bm: RefCounted, clusters: Array[Dictionary], landmarks: Array[Dictionary], world_seed: int) -> void:
	routes.clear()
	segments.clear()
	roadside_clusters.clear()
	bridge_decks.clear()
	map_polylines.clear()
	_init_empty_grid()

	if clusters.size() < 2 or bm == null:
		return

	var planet_r: float = PLANET_RADIUS
	var water_lvl: float = WATER_LEVEL
	var by_id: Dictionary = {}
	var cities: Array[Dictionary] = []
	var villages: Array[Dictionary] = []
	for s in clusters:
		by_id[str(s["id"])] = s
		if str(s["kind"]) == "city":
			cities.append(s)
		else:
			villages.append(s)

	# 1. Build continental highway graph:
	#    (a) Prim MST over the 4 cities + 1-2 scenic loop highways
	var planned_pairs: Array[Dictionary] = []
	var used_gate_keys: Dictionary = {}

	if cities.size() >= 2:
		var in_mst: Dictionary = {}
		in_mst[str(cities[0]["id"])] = true
		while in_mst.size() < cities.size():
			var best_a: Dictionary = {}
			var best_b: Dictionary = {}
			var best_ang: float = 999.0
			for ca in cities:
				if not in_mst.has(str(ca["id"])):
					continue
				for cb in cities:
					if in_mst.has(str(cb["id"])):
						continue
					var ang: float = (ca["dir"] as Vector3).angle_to(cb["dir"] as Vector3)
					if ang < best_ang:
						best_ang = ang
						best_a = ca
						best_b = cb
			if best_a.is_empty():
				break
			in_mst[str(best_b["id"])] = true
			planned_pairs.append({
				"a": best_a,
				"b": best_b,
				"kind": "highway",
				"half_width": 5.2,
				"road_class": 0.75,
				"name": "%s — %s Highway" % [str(best_a["name"]), str(best_b["name"])],
			})

		# Add 2 scenic loop closures between closest unconnected city pairs
		var mst_edge_set: Dictionary = {}
		for p in planned_pairs:
			var ida: String = str(p["a"]["id"])
			var idb: String = str(p["b"]["id"])
			mst_edge_set[ida + "|" + idb] = true
			mst_edge_set[idb + "|" + ida] = true

		var extra_cands: Array[Dictionary] = []
		for i in range(cities.size()):
			for j in range(i + 1, cities.size()):
				var ca: Dictionary = cities[i]
				var cb: Dictionary = cities[j]
				var kstr: String = str(ca["id"]) + "|" + str(cb["id"])
				if mst_edge_set.has(kstr):
					continue
				extra_cands.append({
					"a": ca,
					"b": cb,
					"ang": (ca["dir"] as Vector3).angle_to(cb["dir"] as Vector3),
				})
		extra_cands.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
			return float(x["ang"]) < float(y["ang"])
		)
		for li in range(mini(2, extra_cands.size())):
			var ec: Dictionary = extra_cands[li]
			planned_pairs.append({
				"a": ec["a"],
				"b": ec["b"],
				"kind": "highway",
				"half_width": 5.0,
				"road_class": 0.75,
				"name": "%s — %s Loop Hwy" % [str(ec["a"]["name"]), str(ec["b"]["name"])],
			})

	#    (b) Village feeder links connecting each village to its nearest biome city (or nearest city)
	for v in villages:
		var v_bkey: String = str(v["biome_key"])
		var target_city: Dictionary = {}
		var best_dist: float = 999.0
		for c in cities:
			var ang_d: float = (v["dir"] as Vector3).angle_to(c["dir"] as Vector3)
			if str(c["biome_key"]) == v_bkey:
				target_city = c
				break
			if ang_d < best_dist:
				best_dist = ang_d
				target_city = c
		if not target_city.is_empty():
			planned_pairs.append({
				"a": v,
				"b": target_city,
				"kind": "feeder",
				"half_width": 4.2,
				"road_class": 0.68,
				"name": "%s — %s Rd" % [str(v["name"]), str(target_city["name"])],
			})

	var cell_cache: Dictionary = {}
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed * 48611 + 997

	# 2. Trace each route sequentially using shared memoized lazy A* terrain cache
	for r_idx in range(planned_pairs.size()):
		var spec: Dictionary = planned_pairs[r_idx]
		var ca: Dictionary = spec["a"]
		var cb: Dictionary = spec["b"]
		var gate_a: Dictionary = _pick_best_gate(ca, cb["dir"], used_gate_keys)
		var gate_b: Dictionary = _pick_best_gate(cb, ca["dir"], used_gate_keys)

		var ga_dir: Vector3 = gate_a["world_dir"]
		var ga_tan: Vector3 = gate_a["world_tangent"]
		var gb_dir: Vector3 = gate_b["world_dir"]
		var gb_tan: Vector3 = gate_b["world_tangent"]

		var start_out: Vector3 = (ga_dir * planet_r + ga_tan * 22.0).normalized()
		var end_out: Vector3 = (gb_dir * planet_r + gb_tan * 22.0).normalized()

		var mid_dirs: PackedVector3Array = _astar_sphere_path(
			start_out, end_out, str(ca["id"]), str(cb["id"]),
			bm, clusters, landmarks, cell_cache, planet_r, water_lvl
		)

		var ctrl_dirs := PackedVector3Array()
		ctrl_dirs.append(ga_dir)
		ctrl_dirs.append(start_out)
		for p in mid_dirs:
			if p.angle_to(ctrl_dirs[ctrl_dirs.size() - 1]) * planet_r >= 45.0 and p.angle_to(end_out) * planet_r >= 45.0:
				ctrl_dirs.append(p)
		ctrl_dirs.append(end_out)
		ctrl_dirs.append(gb_dir)

		var spline_dirs: PackedVector3Array = _eval_catmull_rom_sphere(ctrl_dirs, 18.0, planet_r)
		if spline_dirs.size() < 2:
			continue

		var n_pts: int = spline_dirs.size()
		var raw_h := PackedFloat32Array()
		var road_h := PackedFloat32Array()
		var is_bridge_pt := PackedByteArray()
		raw_h.resize(n_pts)
		road_h.resize(n_pts)
		is_bridge_pt.resize(n_pts)

		for i in range(n_pts):
			var rh: float = bm.get_settlement_graded_height_3d(spline_dirs[i])
			raw_h[i] = rh
			if rh < water_lvl - 1.5:
				is_bridge_pt[i] = 1
				road_h[i] = water_lvl + 1.55
			elif rh < water_lvl + 0.45:
				is_bridge_pt[i] = 0
				road_h[i] = maxf(rh, water_lvl - 0.55)
			else:
				is_bridge_pt[i] = 0
				road_h[i] = rh

		# Anchor gate elevations smoothly to actual settlement-graded ground surface at entry gates
		var elev_a: float = bm.get_settlement_graded_height_3d(ga_dir)
		var elev_b: float = bm.get_settlement_graded_height_3d(gb_dir)
		road_h[0] = elev_a
		road_h[n_pts - 1] = elev_b
		for bi in range(1, mini(5, n_pts - 1)):
			var t_end: float = 1.0 - (float(bi) / 5.0)
			road_h[bi] = lerpf(road_h[bi], elev_a, t_end * 0.65)
			var bi2: int = n_pts - 1 - bi
			road_h[bi2] = lerpf(road_h[bi2], elev_b, t_end * 0.65)

		# 4 passes of profile smoothing (preserving bridge clearance and endpoints)
		for _pass_i in range(4):
			var next_h := road_h.duplicate()
			for i in range(1, n_pts - 1):
				var sm: float = road_h[i - 1] * 0.25 + road_h[i] * 0.50 + road_h[i + 1] * 0.25
				if is_bridge_pt[i] == 1:
					next_h[i] = maxf(sm, water_lvl + 1.50)
				else:
					next_h[i] = sm
			road_h = next_h

		# Bidirectional max-grade clamping (~10.5 deg max sustained road slope) keeping gate endpoints pinned
		var max_grade: float = 0.185
		for _clamp_pass in range(2):
			for i in range(1, n_pts - 1):
				var ds: float = maxf(spline_dirs[i].angle_to(spline_dirs[i - 1]) * planet_r, 1.0)
				road_h[i] = clampf(road_h[i], road_h[i - 1] - ds * max_grade, road_h[i - 1] + ds * max_grade)
				if is_bridge_pt[i] == 1:
					road_h[i] = maxf(road_h[i], water_lvl + 1.45)
			for i in range(n_pts - 2, 0, -1):
				var ds: float = maxf(spline_dirs[i].angle_to(spline_dirs[i + 1]) * planet_r, 1.0)
				road_h[i] = clampf(road_h[i], road_h[i + 1] - ds * max_grade, road_h[i + 1] + ds * max_grade)
				if is_bridge_pt[i] == 1:
					road_h[i] = maxf(road_h[i], water_lvl + 1.45)

		# Emit segments, populate spatial hash, map polyline & sparse roadside furniture anchors
		var hw: float = float(spec["half_width"])
		var r_cls: float = float(spec["road_class"])
		var r_name: String = str(spec["name"])
		var s_cum: float = 0.0
		var next_prop_s: float = 210.0
		var poly_pts := PackedVector3Array()
		var map_step_s: float = 0.0
		var cur_bridge_segs: Array[Dictionary] = []

		var r_seg_start: int = segments.size()
		for i in range(n_pts - 1):
			var p0: Vector3 = spline_dirs[i]
			var p1: Vector3 = spline_dirs[i + 1]
			var seg_len: float = maxf(p0.angle_to(p1) * planet_r, 0.5)
			var b0: bool = (is_bridge_pt[i] == 1)
			var b1: bool = (is_bridge_pt[i + 1] == 1)
			var is_br: bool = (b0 or b1)
			var mid_d: Vector3 = (p0 + p1).normalized()
			var seg_idx: int = segments.size()
			var seg_dict: Dictionary = {
				"p0_dir": p0,
				"p1_dir": p1,
				"mid_dir": mid_d,
				"len_m": seg_len,
				"h0": road_h[i],
				"h1": road_h[i + 1],
				"half_width": hw,
				"road_class": r_cls,
				"s0_m": s_cum,
				"s1_m": s_cum + seg_len,
				"route_name": r_name,
				"route_idx": r_idx,
				"is_bridge": is_br,
				"br0": b0,
				"br1": b1,
			}
			segments.append(seg_dict)
			_index_segment_into_grid(seg_idx, p0, p1, hw + 13.5, planet_r)

			if is_br:
				cur_bridge_segs.append(seg_dict)
			elif not cur_bridge_segs.is_empty():
				bridge_decks.append({
					"id": "bridge_%d_%d" % [r_idx, bridge_decks.size()],
					"route_name": r_name,
					"segments": cur_bridge_segs.duplicate(),
				})
				cur_bridge_segs.clear()

			if i == 0 or s_cum >= map_step_s:
				poly_pts.append(p0)
				map_step_s = s_cum + 85.0

			# Sparse roadside prop clusters (~every 390m, clear of settlements, landmarks & water)
			if s_cum >= next_prop_s and not is_br and road_h[i] > water_lvl + 1.8:
				var clear_ok: bool = _is_roadside_site_clear(mid_d, clusters, landmarks, roadside_clusters, planet_r)
				if clear_ok:
					var tan_v: Vector3 = ((p1 - p0).slide(mid_d)).normalized()
					var rgt_v: Vector3 = tan_v.cross(mid_d).normalized()
					var side_sign: float = 1.0 if (roadside_clusters.size() % 2 == 0) else -1.0
					var b_weights: Dictionary = bm.get_biome_weights_3d(mid_d, road_h[i])
					var dom_b: String = _dominant_biome_key(b_weights)
					var prop_kind: String = "pullout"
					if dom_b == "glacier":
						prop_kind = "beacon" if (rng.randi() % 2 == 0) else "snow_pole"
					elif dom_b == "mountain":
						prop_kind = "guardrail" if (absf(road_h[i + 1] - road_h[i]) / seg_len > 0.06) else "sign"
					else:
						prop_kind = "sign" if (roadside_clusters.size() % 3 != 0) else "pullout"
					roadside_clusters.append({
						"id": "road_anchor_%d" % roadside_clusters.size(),
						"dir": (mid_d * planet_r + rgt_v * side_sign * (hw + 2.4)).normalized(),
						"road_center_dir": mid_d,
						"tangent": tan_v,
						"right": rgt_v * side_sign,
						"elev": (road_h[i] + road_h[i + 1]) * 0.5,
						"biome_key": dom_b,
						"kind": prop_kind,
						"route_name": r_name,
						"half_width": hw,
					})
					next_prop_s = s_cum + rng.randf_range(340.0, 440.0)
				else:
					next_prop_s = s_cum + 85.0

			s_cum += seg_len

		if not cur_bridge_segs.is_empty():
			bridge_decks.append({
				"id": "bridge_%d_%d" % [r_idx, bridge_decks.size()],
				"route_name": r_name,
				"segments": cur_bridge_segs.duplicate(),
			})

		poly_pts.append(spline_dirs[n_pts - 1])
		map_polylines.append({
			"name": r_name,
			"kind": str(spec["kind"]),
			"points": poly_pts,
		})
		routes.append({
			"id": r_idx,
			"name": r_name,
			"kind": str(spec["kind"]),
			"from": str(ca["id"]),
			"to": str(cb["id"]),
			"length_m": s_cum,
			"seg_start": r_seg_start,
			"seg_end": segments.size(),
		})

	_harmonize_intersecting_routes()

func _harmonize_intersecting_routes() -> void:
	if routes.is_empty() or segments.is_empty():
		return
	# Pull crossing/forking route segments smoothly to shared elevation so zero steps form at junctions
	for _it in range(3):
		var updates: Array[Dictionary] = []
		for r_dict in routes:
			var s_start: int = int(r_dict.get("seg_start", 0))
			var s_end: int = int(r_dict.get("seg_end", 0))
			var seg_cnt: int = s_end - s_start
			if seg_cnt <= 1:
				continue
			var n_v: int = seg_cnt + 1
			var vh := PackedFloat32Array()
			var locked := PackedByteArray()
			vh.resize(n_v)
			locked.resize(n_v)
			vh[0] = float(segments[s_start]["h0"])
			locked[0] = 1
			for si in range(seg_cnt):
				vh[si + 1] = float(segments[s_start + si]["h1"])
				if bool(segments[s_start + si].get("br0", false)):
					locked[si] = 1
				if bool(segments[s_start + si].get("br1", false)):
					locked[si + 1] = 1
			locked[n_v - 1] = 1

			var active := PackedByteArray()
			active.resize(n_v)
			for vi in range(1, n_v - 1):
				if locked[vi] == 1:
					continue
				var vdir: Vector3 = segments[s_start + vi]["p0_dir"]
				var gq: Dictionary = query_road_grading_at_dir(vdir)
				if bool(gq["has_road"]):
					var th: float = float(gq["h_target"])
					if absf(th - vh[vi]) > 0.04:
						vh[vi] = th
						for k in range(maxi(1, vi - 3), mini(n_v - 1, vi + 4)):
							active[k] = 1

			for _sm in range(2):
				var next_v := vh.duplicate()
				for vi in range(1, n_v - 1):
					if locked[vi] == 0 and active[vi] == 1:
						next_v[vi] = vh[vi - 1] * 0.25 + vh[vi] * 0.50 + vh[vi + 1] * 0.25
				vh = next_v

			# Re-enforce drivable 10.5 deg max grade bound across all unlocked vertices
			for _cp in range(2):
				for vi in range(1, n_v - 1):
					if locked[vi] == 0:
						var ds: float = maxf(float(segments[s_start + vi - 1]["len_m"]), 1.0)
						vh[vi] = clampf(vh[vi], vh[vi - 1] - ds * 0.185, vh[vi - 1] + ds * 0.185)
				for vi in range(n_v - 2, 0, -1):
					if locked[vi] == 0:
						var ds: float = maxf(float(segments[s_start + vi]["len_m"]), 1.0)
						vh[vi] = clampf(vh[vi], vh[vi + 1] - ds * 0.185, vh[vi + 1] + ds * 0.185)

			updates.append({"s_start": s_start, "seg_cnt": seg_cnt, "vh": vh})

		for u in updates:
			var s_start: int = int(u["s_start"])
			var seg_cnt: int = int(u["seg_cnt"])
			var vh: PackedFloat32Array = u["vh"]
			for si in range(seg_cnt):
				segments[s_start + si]["h0"] = vh[si]
				segments[s_start + si]["h1"] = vh[si + 1]

static func _dominant_biome_key(w: Dictionary) -> String:
	var best_k: String = "foothills"
	var best_v: float = -1.0
	for k in ["jungle", "foothills", "mountain", "glacier"]:
		var val: float = float(w.get(k, 0.0))
		if val > best_v:
			best_v = val
			best_k = k
	return best_k

static func _is_roadside_site_clear(
	d: Vector3,
	clusters: Array[Dictionary],
	landmarks: Array[Dictionary],
	existing: Array[Dictionary],
	planet_r: float
) -> bool:
	for s in clusters:
		if d.angle_to(s["dir"]) * planet_r < float(s.get("clear_radius_m", 60.0)) + 42.0:
			return false
	for lm in landmarks:
		if d.angle_to((lm["dir"] as Vector3).normalized()) * planet_r < float(lm["radius_rad"]) * planet_r + 36.0:
			return false
	for ex in existing:
		if d.angle_to(ex["dir"]) * planet_r < 220.0:
			return false
	return true

static func _pick_best_gate(cluster: Dictionary, toward_dir: Vector3, used_gate_keys: Dictionary) -> Dictionary:
	var gates: Array = cluster.get("entry_gates", [])
	if gates.is_empty():
		var u: Vector3 = cluster["dir"]
		var axes: Dictionary = SettlementLayout.compute_rotated_axes(u, 0.0)
		return {"id": "fallback", "world_dir": u, "world_tangent": axes["fwd"], "elev": cluster.get("elevation", 20.0)}
	var c_id: String = str(cluster["id"])
	var aim_tan: Vector3 = (toward_dir - (cluster["dir"] as Vector3) * (cluster["dir"] as Vector3).dot(toward_dir)).normalized()
	var best_g: Dictionary = gates[0]
	var best_sc: float = -999.0
	for g in gates:
		var gd: Dictionary = g
		var g_key: String = c_id + ":" + str(gd["id"])
		var align: float = aim_tan.dot(gd["world_tangent"])
		var reuse_pen: float = -0.35 if used_gate_keys.has(g_key) else 0.0
		var sc: float = align + reuse_pen
		if sc > best_sc:
			best_sc = sc
			best_g = gd
	used_gate_keys[c_id + ":" + str(best_g["id"])] = true
	return best_g

static func _sample_astar_cell(
	key: int,
	src_id: String,
	dst_id: String,
	bm: RefCounted,
	clusters: Array[Dictionary],
	landmarks: Array[Dictionary],
	cell_cache: Dictionary,
	planet_r: float,
	water_lvl: float
) -> Dictionary:
	if cell_cache.has(key):
		return cell_cache[key]
	var dir: Vector3 = _cell_key_to_dir(key, ASTAR_N)
	var h: float = bm._get_raw_height_for_road(dir)
	var ex_pen: float = 0.0
	for s in clusters:
		var sid: String = str(s["id"])
		var min_d: float = float(s.get("clear_radius_m", 60.0)) * (0.65 if (sid == src_id or sid == dst_id) else 0.85)
		if dir.angle_to(s["dir"]) * planet_r < min_d:
			ex_pen += 2000.0
			break
	for lm in landmarks:
		var ld: Vector3 = (lm["dir"] as Vector3).normalized()
		if dir.angle_to(ld) * planet_r < float(lm["radius_rad"]) * planet_r * 1.38 + 20.0:
			ex_pen += 1600.0
			break
	var water_pen: float = 0.0
	if h < water_lvl - 0.5:
		water_pen = 520.0
	elif h < water_lvl + 1.1:
		water_pen = 110.0
	var info := {"dir": dir, "h": h, "ex_pen": ex_pen, "water_pen": water_pen}
	cell_cache[key] = info
	return info

static func _astar_sphere_path(
	start_dir: Vector3,
	goal_dir: Vector3,
	src_id: String,
	dst_id: String,
	bm: RefCounted,
	clusters: Array[Dictionary],
	landmarks: Array[Dictionary],
	cell_cache: Dictionary,
	planet_r: float,
	water_lvl: float
) -> PackedVector3Array:
	var start_key: int = _dir_to_cell_key(start_dir, ASTAR_N)
	var goal_key: int = _dir_to_cell_key(goal_dir, ASTAR_N)
	var open_heap := MinHeap.new()
	var came_from: Dictionary = {}
	var g_score: Dictionary = {}
	var closed: Dictionary = {}

	var start_info: Dictionary = _sample_astar_cell(start_key, src_id, dst_id, bm, clusters, landmarks, cell_cache, planet_r, water_lvl)
	var goal_cdir: Vector3 = _cell_key_to_dir(goal_key, ASTAR_N)
	g_score[start_key] = 0.0
	open_heap.push(start_key, (start_info["dir"] as Vector3).angle_to(goal_cdir) * planet_r * 1.05)

	var best_node: int = start_key
	var best_h_dist: float = (start_info["dir"] as Vector3).angle_to(goal_cdir) * planet_r
	var reached: int = -1
	var step_ang_m: float = (2.0 * planet_r) / float(ASTAR_N) # ~125m
	var max_iters: int = 4200
	var iters: int = 0

	while not open_heap.is_empty() and iters < max_iters:
		iters += 1
		var top: Array = open_heap.pop()
		var cur_k: int = int(top[0])
		if closed.has(cur_k):
			continue
		closed[cur_k] = true

		var cur_inf: Dictionary = _sample_astar_cell(cur_k, src_id, dst_id, bm, clusters, landmarks, cell_cache, planet_r, water_lvl)
		var cur_dir: Vector3 = cur_inf["dir"]
		var cur_h: float = float(cur_inf["h"])
		var d_goal: float = cur_dir.angle_to(goal_cdir) * planet_r
		if d_goal < best_h_dist:
			best_h_dist = d_goal
			best_node = cur_k
		if cur_k == goal_key or d_goal < step_ang_m * 1.25:
			reached = cur_k
			break

		var axes: Dictionary = SettlementLayout.compute_rotated_axes(cur_dir, 0.0)
		var r_v: Vector3 = axes["right"]
		var f_v: Vector3 = axes["fwd"]
		var cur_g: float = float(g_score[cur_k])
		var seen_nbr: Dictionary = {}

		for ki in range(8):
			var ang: float = float(ki) * (TAU / 8.0)
			var step_v: Vector3 = r_v * cos(ang) + f_v * sin(ang)
			var nbr_k: int = _dir_to_cell_key((cur_dir * planet_r + step_v * (step_ang_m * 1.12)).normalized(), ASTAR_N)
			if nbr_k == cur_k:
				nbr_k = _dir_to_cell_key((cur_dir * planet_r + step_v * (step_ang_m * 1.65)).normalized(), ASTAR_N)
			if nbr_k == cur_k or closed.has(nbr_k) or seen_nbr.has(nbr_k):
				continue
			seen_nbr[nbr_k] = true

			var n_inf: Dictionary = _sample_astar_cell(nbr_k, src_id, dst_id, bm, clusters, landmarks, cell_cache, planet_r, water_lvl)
			var n_dir: Vector3 = n_inf["dir"]
			var n_h: float = float(n_inf["h"])
			var dist_m: float = maxf(cur_dir.angle_to(n_dir) * planet_r, 30.0)
			var grade: float = absf(n_h - cur_h) / dist_m

			var slope_pen: float = 0.0
			if grade > 0.30:
				slope_pen = (grade - 0.24) * 1100.0
			elif grade > 0.14:
				slope_pen = (grade - 0.14) * 180.0
			var ridge_pen: float = maxf(0.0, n_h - 68.0) * 1.4
			var edge_cost: float = dist_m + slope_pen + ridge_pen + float(n_inf["water_pen"]) + float(n_inf["ex_pen"])
			var tent_g: float = cur_g + edge_cost

			if not g_score.has(nbr_k) or tent_g < float(g_score[nbr_k]):
				came_from[nbr_k] = cur_k
				g_score[nbr_k] = tent_g
				var h_rem: float = n_dir.angle_to(goal_cdir) * planet_r * 1.05
				open_heap.push(nbr_k, tent_g + h_rem)

	var end_k: int = reached if reached != -1 else best_node
	var rev := PackedVector3Array()
	var walk_k: int = end_k
	while walk_k != -1:
		rev.append(_cell_key_to_dir(walk_k, ASTAR_N))
		if walk_k == start_key or not came_from.has(walk_k):
			break
		walk_k = int(came_from[walk_k])

	var out := PackedVector3Array()
	for i in range(rev.size() - 1, -1, -1):
		out.append(rev[i])
	if reached == -1 and goal_cdir.angle_to(out[out.size() - 1]) * planet_r > 180.0:
		# Clean great-circle completion if A* hit iteration cap on long cross-continental spans
		var p_last: Vector3 = out[out.size() - 1]
		var total_d: float = p_last.angle_to(goal_dir) * planet_r
		var steps_n: int = maxi(2, int(ceil(total_d / 140.0)))
		for s in range(1, steps_n):
			out.append(p_last.lerp(goal_dir, float(s) / float(steps_n)).normalized())
	return out

static func _eval_catmull_rom_sphere(ctrl: PackedVector3Array, seg_len_m: float, planet_r: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	if ctrl.size() < 2:
		return ctrl
	for i in range(ctrl.size() - 1):
		var p0: Vector3 = ctrl[maxi(0, i - 1)]
		var p1: Vector3 = ctrl[i]
		var p2: Vector3 = ctrl[i + 1]
		var p3: Vector3 = ctrl[mini(ctrl.size() - 1, i + 2)]
		var span_m: float = p1.angle_to(p2) * planet_r
		var steps: int = clampi(int(ceil(span_m / seg_len_m)), 1, 24)
		for s in range(steps):
			var t: float = float(s) / float(steps)
			var t2: float = t * t
			var t3: float = t2 * t
			var pt: Vector3 = 0.5 * (
				(2.0 * p1)
				+ (-p0 + p2) * t
				+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
				+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
			)
			if pt.length_squared() < 0.001:
				pt = p1.lerp(p2, t)
			out.append(pt.normalized())
	out.append(ctrl[ctrl.size() - 1].normalized())
	return out

func _index_segment_into_grid(seg_idx: int, p0: Vector3, p1: Vector3, pad_m: float, planet_r: float) -> void:
	var pad_ang: float = pad_m / planet_r
	var pad_uv: float = pad_ang * 1.55 + 0.016
	var mid: Vector3 = (p0 + p1).normalized()
	var inserted: Dictionary = {}

	var probe_dirs: Array[Vector3] = [p0, mid, p1]
	for pd in probe_dirs:
		for f_idx in range(6):
			var axis_ok: bool = false
			var u: float = 0.0
			var v: float = 0.0
			match f_idx:
				0:
					if pd.z > 0.50: axis_ok = true; u = pd.x / pd.z; v = pd.y / pd.z
				1:
					if -pd.z > 0.50: axis_ok = true; u = pd.x / pd.z; v = -pd.y / pd.z
				2:
					if pd.x > 0.50: axis_ok = true; u = -pd.z / pd.x; v = pd.y / pd.x
				3:
					if -pd.x > 0.50: axis_ok = true; u = -pd.z / pd.x; v = -pd.y / pd.x
				4:
					if pd.y > 0.50: axis_ok = true; u = pd.x / pd.y; v = -pd.z / pd.y
				5:
					if -pd.y > 0.50: axis_ok = true; u = -pd.x / pd.y; v = -pd.z / pd.y
			if not axis_ok:
				continue
			if u < -1.0 - pad_uv or u > 1.0 + pad_uv or v < -1.0 - pad_uv or v > 1.0 + pad_uv:
				continue
			var ix0: int = clampi(int(floor(((u - pad_uv) * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
			var ix1: int = clampi(int(floor(((u + pad_uv) * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
			var iy0: int = clampi(int(floor(((v - pad_uv) * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
			var iy1: int = clampi(int(floor(((v + pad_uv) * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
			for iy in range(iy0, iy1 + 1):
				for ix in range(ix0, ix1 + 1):
					_append_grid_cell(f_idx, ix, iy, seg_idx, inserted)

func _append_grid_cell(f_idx: int, ix: int, iy: int, seg_idx: int, inserted: Dictionary) -> void:
	var ck: int = _pack_cell(f_idx, ix, iy)
	if inserted.has(ck):
		return
	inserted[ck] = true
	var c_idx: int = iy * HASH_N + ix
	var arr: PackedInt32Array = _grid[f_idx][c_idx]
	arr.append(seg_idx)
	_grid[f_idx][c_idx] = arr

## Fast O(1) spatial hash lookup for BiomeManager terrain grading along roads.
func query_road_grading_at_dir(u_dir: Vector3) -> Dictionary:
	if segments.is_empty():
		return {"has_road": false, "h_target": 0.0, "weight": 0.0}
	var fuv: Vector3 = dir_to_face_uv_vec(u_dir)
	var f_idx: int = int(fuv.x)
	var ix: int = clampi(int(floor((fuv.y * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
	var iy: int = clampi(int(floor((fuv.z * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
	var bucket: PackedInt32Array = _grid[f_idx][iy * HASH_N + ix]
	if bucket.is_empty():
		return {"has_road": false, "h_target": 0.0, "weight": 0.0}

	var pt_s: Vector3 = u_dir * PLANET_RADIUS
	var has_bridge_ceil: bool = false
	var bridge_ceil_h: float = 1e6
	var bridge_ceil_w: float = 0.0

	# Track closest segment per route_idx (zero heap allocation via 4-route slot table;
	# prevents consecutive segments along the same steep climb from forming an S-curve step!)
	var slot_cnt: int = 0
	var s0_r: int = -1; var s0_d: float = 1e9; var s0_w: float = 0.0; var s0_h: float = 0.0
	var s1_r: int = -1; var s1_d: float = 1e9; var s1_w: float = 0.0; var s1_h: float = 0.0
	var s2_r: int = -1; var s2_d: float = 1e9; var s2_w: float = 0.0; var s2_h: float = 0.0
	var s3_r: int = -1; var s3_d: float = 1e9; var s3_w: float = 0.0; var s3_h: float = 0.0

	for s_i in bucket:
		var seg: Dictionary = segments[s_i]
		var p0_s: Vector3 = (seg["p0_dir"] as Vector3) * PLANET_RADIUS
		var p1_s: Vector3 = (seg["p1_dir"] as Vector3) * PLANET_RADIUS
		var sv: Vector3 = p1_s - p0_s
		var slen_sq: float = maxf(sv.length_squared(), 1e-4)
		var t: float = clampf((pt_s - p0_s).dot(sv) / slen_sq, 0.0, 1.0)
		var d_m: float = pt_s.distance_to(p0_s + sv * t)
		var hw: float = float(seg["half_width"])
		var h_seg: float = lerpf(float(seg["h0"]), float(seg["h1"]), t)
		var r_idx: int = int(seg["route_idx"])
		var cur_w: float = 0.0
		if bool(seg["is_bridge"]):
			var b0: bool = bool(seg.get("br0", true))
			var b1: bool = bool(seg.get("br1", true))
			var t_from_shore: float = 1.0 if (b0 and b1) else (t if not b0 else (1.0 - t))
			if not (b0 and b1) and t_from_shore < 0.25:
				var outer_a: float = hw + 12.5
				if d_m < outer_a:
					var w_a: float = 1.0
					if d_m > hw + 1.6:
						var ua: float = clampf((d_m - (hw + 1.6)) / maxf(outer_a - (hw + 1.6), 0.1), 0.0, 1.0)
						w_a = 1.0 - ua * ua * ua * (ua * (ua * 6.0 - 15.0) + 10.0)
					var us: float = clampf((t_from_shore - 0.02) / 0.23, 0.0, 1.0)
					cur_w = w_a * (1.0 - us * us * us * (us * (us * 6.0 - 15.0) + 10.0))
			var ceil_outer: float = hw + 1.6
			if d_m < ceil_outer:
				var br_t: float = 1.0
				if not (b0 and b1):
					var ub: float = clampf((t_from_shore - 0.08) / 0.22, 0.0, 1.0)
					br_t = ub * ub * ub * (ub * (ub * 6.0 - 15.0) + 10.0)
				if br_t > 0.001:
					var ceil_inner: float = hw * 0.95
					var ul: float = clampf((d_m - ceil_inner) / maxf(ceil_outer - ceil_inner, 0.1), 0.0, 1.0)
					var lat_w: float = 1.0 - ul * ul * ul * (ul * (ul * 6.0 - 15.0) + 10.0)
					var c_w: float = br_t * lat_w
					if c_w > 0.001:
						var c_h: float = h_seg - 0.85 * br_t
						has_bridge_ceil = true
						bridge_ceil_h = minf(bridge_ceil_h, c_h)
						bridge_ceil_w = maxf(bridge_ceil_w, c_w)
		else:
			var inner_w: float = hw + 1.6
			var outer_w: float = hw + 12.5
			if d_m < outer_w:
				cur_w = 1.0
				if d_m > inner_w:
					var u: float = clampf((d_m - inner_w) / maxf(outer_w - inner_w, 0.1), 0.0, 1.0)
					cur_w = 1.0 - u * u * u * (u * (u * 6.0 - 15.0) + 10.0)

		if cur_w > 0.001:
			if s0_r == r_idx:
				if d_m < s0_d: s0_d = d_m; s0_w = cur_w; s0_h = h_seg
			elif s1_r == r_idx:
				if d_m < s1_d: s1_d = d_m; s1_w = cur_w; s1_h = h_seg
			elif s2_r == r_idx:
				if d_m < s2_d: s2_d = d_m; s2_w = cur_w; s2_h = h_seg
			elif s3_r == r_idx:
				if d_m < s3_d: s3_d = d_m; s3_w = cur_w; s3_h = h_seg
			elif slot_cnt == 0:
				slot_cnt = 1; s0_r = r_idx; s0_d = d_m; s0_w = cur_w; s0_h = h_seg
			elif slot_cnt == 1:
				slot_cnt = 2; s1_r = r_idx; s1_d = d_m; s1_w = cur_w; s1_h = h_seg
			elif slot_cnt == 2:
				slot_cnt = 3; s2_r = r_idx; s2_d = d_m; s2_w = cur_w; s2_h = h_seg
			elif slot_cnt == 3:
				slot_cnt = 4; s3_r = r_idx; s3_d = d_m; s3_w = cur_w; s3_h = h_seg

	var best_w: float = 0.0
	var sum_w: float = 0.0
	var sum_wh: float = 0.0
	if slot_cnt >= 1:
		var wb0: float = s0_w * s0_w; sum_w += wb0; sum_wh += wb0 * s0_h; best_w = maxf(best_w, s0_w)
	if slot_cnt >= 2:
		var wb1: float = s1_w * s1_w; sum_w += wb1; sum_wh += wb1 * s1_h; best_w = maxf(best_w, s1_w)
	if slot_cnt >= 3:
		var wb2: float = s2_w * s2_w; sum_w += wb2; sum_wh += wb2 * s2_h; best_w = maxf(best_w, s2_w)
	if slot_cnt >= 4:
		var wb3: float = s3_w * s3_w; sum_w += wb3; sum_wh += wb3 * s3_h; best_w = maxf(best_w, s3_w)

	var any_hit: bool = (slot_cnt > 0 and sum_w > 1e-6)
	var out_h: float = (sum_wh / sum_w) if any_hit else 0.0
	return {
		"has_road": any_hit,
		"h_target": out_h,
		"weight": best_w,
		"has_bridge_ceil": has_bridge_ceil,
		"bridge_ceil": bridge_ceil_h,
		"bridge_ceil_w": bridge_ceil_w,
	}

## Fast O(1) lookup for surface type, VegetationSpawner clearing, & VehicleController physics.
func query_road_at_dir(u_dir: Vector3, extra_margin_m: float = 1.6) -> Dictionary:
	if segments.is_empty():
		return {"on_road": false, "zone": "none"}
	var fuv: Vector3 = dir_to_face_uv_vec(u_dir)
	var f_idx: int = int(fuv.x)
	var ix: int = clampi(int(floor((fuv.y * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
	var iy: int = clampi(int(floor((fuv.z * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
	var bucket: PackedInt32Array = _grid[f_idx][iy * HASH_N + ix]
	if bucket.is_empty():
		return {"on_road": false, "zone": "none"}

	var pt_s: Vector3 = u_dir * PLANET_RADIUS
	var best_sd: float = 9999.0
	var best_seg: Dictionary = {}

	for s_i in bucket:
		var seg: Dictionary = segments[s_i]
		var p0_s: Vector3 = (seg["p0_dir"] as Vector3) * PLANET_RADIUS
		var p1_s: Vector3 = (seg["p1_dir"] as Vector3) * PLANET_RADIUS
		var sv: Vector3 = p1_s - p0_s
		var slen_sq: float = maxf(sv.length_squared(), 1e-4)
		var t: float = clampf((pt_s - p0_s).dot(sv) / slen_sq, 0.0, 1.0)
		var d_m: float = pt_s.distance_to(p0_s + sv * t)
		var sd: float = d_m - float(seg["half_width"])
		if sd < best_sd:
			best_sd = sd
			best_seg = seg

	if best_seg.is_empty() or best_sd > extra_margin_m:
		return {"on_road": false, "zone": "none"}
	return {
		"on_road": true,
		"zone": "road" if best_sd <= 0.25 else "shoulder",
		"dist_m": best_sd + float(best_seg["half_width"]),
		"half_width": float(best_seg["half_width"]),
		"road_class": float(best_seg["road_class"]),
		"route_name": str(best_seg["route_name"]),
		"is_bridge": bool(best_seg["is_bridge"]),
	}

## Returns all highway segments intersecting a TerrainChunk (u_min..u_max, v_min..v_max) for zone mask baking.
func get_segments_for_chunk(f_idx: int, cx: int, cy: int, c_per_face: int) -> Array[Dictionary]:
	if segments.is_empty():
		return []
	var c_span: float = 2.0 / float(c_per_face)
	var u0: float = -1.0 + float(cx) * c_span
	var u1: float = u0 + c_span
	var v0: float = -1.0 + float(cy) * c_span
	var v1: float = v0 + c_span

	var ix0: int = clampi(int(floor((u0 * 0.5 + 0.5) * float(HASH_N))) - 1, 0, HASH_N - 1)
	var ix1: int = clampi(int(floor((u1 * 0.5 + 0.5) * float(HASH_N))) + 1, 0, HASH_N - 1)
	var iy0: int = clampi(int(floor((v0 * 0.5 + 0.5) * float(HASH_N))) - 1, 0, HASH_N - 1)
	var iy1: int = clampi(int(floor((v1 * 0.5 + 0.5) * float(HASH_N))) + 1, 0, HASH_N - 1)

	var seen: Dictionary = {}
	var out: Array[Dictionary] = []
	for iy in range(iy0, iy1 + 1):
		for ix in range(ix0, ix1 + 1):
			var bucket: PackedInt32Array = _grid[f_idx][iy * HASH_N + ix]
			for s_i in bucket:
				if seen.has(s_i):
					continue
				seen[s_i] = true
				out.append(segments[s_i])
	return out

func get_routes() -> Array[Dictionary]:
	return routes

func get_roadside_clusters() -> Array[Dictionary]:
	return roadside_clusters

func get_bridge_decks() -> Array[Dictionary]:
	return bridge_decks

func get_map_polylines() -> Array[Dictionary]:
	return map_polylines.duplicate()
