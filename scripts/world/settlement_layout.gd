class_name SettlementLayout
extends RefCounted

## SettlementLayout
## Thread-safe deterministic geometry, urban topologies, district zoning, and lot planning
## for multi-block Cities and organic Villages.
## Shared by BiomeManager (terrain grading + lot pads), TerrainChunk (zone mask rasterization),
## VegetationSpawner (park flora + lot/road clearing), SettlementManager (buildings + streetscape),
## and VehicleController (paved grip surface detection).

const EnterableBuildingClass = preload("res://scripts/world/enterable_building.gd")

enum VariantKind {
	CITY_GRID_RING = 0,
	CITY_BOULEVARD_DISTRICTS = 1,
	CITY_RADIAL_HUB = 2,
	VILLAGE_ORGANIC_CLUSTER = 3,
}

static var _default_geom_cache: Dictionary = {}

## Computes tangent right/forward axes on the unit sphere rotated by yaw_rad.
static func compute_rotated_axes(up_dir: Vector3, yaw_rad: float) -> Dictionary:
	var u: Vector3 = up_dir.normalized()
	var ref_z := Vector3(0.0, 0.0, 1.0)
	if absf(u.dot(ref_z)) > 0.92:
		ref_z = Vector3(1.0, 0.0, 0.0)
	var base_right: Vector3 = u.cross(ref_z).normalized()
	var base_fwd: Vector3 = base_right.cross(u).normalized()
	var rot_basis := Basis(base_right, u, base_fwd).rotated(u, yaw_rad)
	return {
		"right": rot_basis.x.normalized(),
		"up": u,
		"fwd": rot_basis.z.normalized(),
	}

## Projects world/unit direction into local tangent (ox, oz) meters using settlement axes.
static func dir_to_local_xz(c_spec: Dictionary, unit_dir: Vector3, planet_radius: float = 3000.0) -> Vector2:
	var c_dir: Vector3 = c_spec["dir"]
	var rel_m: Vector3 = (unit_dir - c_dir) * planet_radius
	var r_vec: Vector3 = c_spec["right_vec"]
	var f_vec: Vector3 = c_spec["fwd_vec"]
	return Vector2(rel_m.dot(r_vec), rel_m.dot(f_vec))

static func local_xz_to_dir(c_spec: Dictionary, local_xz: Vector2, planet_radius: float = 3000.0) -> Vector3:
	var c_dir: Vector3 = c_spec["dir"]
	var r_vec: Vector3 = c_spec["right_vec"]
	var f_vec: Vector3 = c_spec["fwd_vec"]
	return (c_dir * planet_radius + r_vec * local_xz.x + f_vec * local_xz.y).normalized()

static func _sd_box(p: Vector2, center: Vector2, half_ext: Vector2) -> float:
	var d: Vector2 = (p - center).abs() - half_ext
	return Vector2(maxf(d.x, 0.0), maxf(d.y, 0.0)).length() + minf(maxf(d.x, d.y), 0.0)

static func _sd_segment_info(p: Vector2, a: Vector2, b: Vector2, dir: Vector2, seg_len: float) -> Vector2:
	var pa: Vector2 = p - a
	var proj: float = clampf(pa.dot(dir), 0.0, seg_len)
	var dist: float = (pa - dir * proj).length()
	return Vector2(dist, proj)

static func _make_seg(a: Vector2, b: Vector2, hw: float, cls: float, sw_w: float) -> Dictionary:
	var diff: Vector2 = b - a
	var seg_len: float = maxf(diff.length(), 0.001)
	return {
		"a": a,
		"b": b,
		"dir": diff / seg_len,
		"len": seg_len,
		"hw": hw,
		"cls": cls,
		"sw_w": sw_w,
	}

static func _make_cw(c: Vector2, axis_dir: Vector2, half_len: float = 4.6, half_w: float = 1.45) -> Dictionary:
	var d: Vector2 = axis_dir.normalized()
	return {
		"c": c,
		"dir": d,
		"perp": Vector2(-d.y, d.x),
		"half_len": half_len,
		"half_w": half_w,
	}

## Builds the parametric street/ring/plaza/park/gate layout dictionary for a settlement.
static func build_layout_geometry(c_spec: Dictionary) -> Dictionary:
	var variant: int = int(c_spec.get("variant", VariantKind.VILLAGE_ORGANIC_CLUSTER))
	var cid: String = str(c_spec.get("id", "default"))
	var biome_key: String = str(c_spec.get("biome_key", "foothills"))
	var h_val: int = absi(cid.hash())

	var segs: Array[Dictionary] = []
	var rings: Array[Dictionary] = []
	var plazas: Array[Dictionary] = []
	var parks: Array[Dictionary] = []
	var crosswalks: Array[Dictionary] = []
	var gates: Array[Dictionary] = []

	if variant == VariantKind.CITY_GRID_RING:
		# Jungle Harbor City: 3x3 urban street matrix inside octagonal perimeter ring
		segs.append(_make_seg(Vector2(-98.0, 0.0), Vector2(98.0, 0.0), 5.0, 1.0, 1.8))
		segs.append(_make_seg(Vector2(0.0, -98.0), Vector2(0.0, 98.0), 5.0, 1.0, 1.8))
		for c_pos in [-44.0, 44.0]:
			segs.append(_make_seg(Vector2(c_pos, -84.0), Vector2(c_pos, 84.0), 3.4, 0.55, 1.3))
			segs.append(_make_seg(Vector2(-84.0, c_pos), Vector2(84.0, c_pos), 3.4, 0.55, 1.3))
		# Chamfered ring beltway
		segs.append(_make_seg(Vector2(-68.0, -84.0), Vector2(68.0, -84.0), 3.6, 0.65, 1.4))
		segs.append(_make_seg(Vector2(68.0, 84.0), Vector2(-68.0, 84.0), 3.6, 0.65, 1.4))
		segs.append(_make_seg(Vector2(-84.0, -68.0), Vector2(-84.0, 68.0), 3.6, 0.65, 1.4))
		segs.append(_make_seg(Vector2(84.0, -68.0), Vector2(84.0, 68.0), 3.6, 0.65, 1.4))
		segs.append(_make_seg(Vector2(68.0, -84.0), Vector2(84.0, -68.0), 3.6, 0.65, 1.4))
		segs.append(_make_seg(Vector2(84.0, 68.0), Vector2(68.0, 84.0), 3.6, 0.65, 1.4))
		segs.append(_make_seg(Vector2(-68.0, 84.0), Vector2(-84.0, 68.0), 3.6, 0.65, 1.4))
		segs.append(_make_seg(Vector2(-84.0, -68.0), Vector2(-68.0, -84.0), 3.6, 0.65, 1.4))
		# Service alleys (SE harbor depot & NE outer commercial lane)
		segs.append(_make_seg(Vector2(50.0, 24.0), Vector2(78.0, 24.0), 1.8, 0.18, 0.0))
		segs.append(_make_seg(Vector2(50.0, -24.0), Vector2(78.0, -24.0), 1.8, 0.18, 0.0))

		plazas.append({"is_circle": false, "c": Vector2.ZERO, "ext": Vector2(13.5, 13.5), "r": 13.5})

		var pk_ne := Vector2(23.5, -23.5)
		parks.append({
			"is_circle": false,
			"c": pk_ne,
			"ext": Vector2(12.0, 12.0),
			"r": 12.0,
			"hub_c": pk_ne,
			"hub_r": 4.2,
			"paths": [
				_make_seg(pk_ne + Vector2(-12.0, 0.0), pk_ne + Vector2(12.0, 0.0), 1.2, 0.0, 0.0),
				_make_seg(pk_ne + Vector2(0.0, -12.0), pk_ne + Vector2(0.0, 12.0), 1.2, 0.0, 0.0),
			],
		})
		var pk_sw := Vector2(-63.5, 63.5)
		parks.append({
			"is_circle": false,
			"c": pk_sw,
			"ext": Vector2(9.5, 9.5),
			"r": 9.5,
			"hub_c": pk_sw,
			"hub_r": 3.4,
			"paths": [
				_make_seg(pk_sw + Vector2(-9.5, 0.0), pk_sw + Vector2(9.5, 0.0), 1.05, 0.0, 0.0),
				_make_seg(pk_sw + Vector2(0.0, -9.5), pk_sw + Vector2(0.0, 9.5), 1.05, 0.0, 0.0),
			],
		})

		for s_dir in [-1.0, 1.0]:
			crosswalks.append(_make_cw(Vector2(s_dir * 16.5, 0.0), Vector2(1.0, 0.0), 4.8, 1.45))
			crosswalks.append(_make_cw(Vector2(0.0, s_dir * 16.5), Vector2(0.0, 1.0), 4.8, 1.45))
			crosswalks.append(_make_cw(Vector2(s_dir * 44.0, s_dir * 8.2), Vector2(0.0, 1.0), 3.3, 1.25))
			crosswalks.append(_make_cw(Vector2(s_dir * 8.2, s_dir * 44.0), Vector2(1.0, 0.0), 3.3, 1.25))

		gates = [
			{"id": "north", "pos": Vector2(0.0, -98.0), "dir": Vector2(0.0, -1.0), "width": 10.0, "road_class": 1.0},
			{"id": "east", "pos": Vector2(98.0, 0.0), "dir": Vector2(1.0, 0.0), "width": 10.0, "road_class": 1.0},
			{"id": "south", "pos": Vector2(0.0, 98.0), "dir": Vector2(0.0, 1.0), "width": 10.0, "road_class": 1.0},
			{"id": "west", "pos": Vector2(-98.0, 0.0), "dir": Vector2(-1.0, 0.0), "width": 10.0, "road_class": 1.0},
		]

	elif variant == VariantKind.CITY_BOULEVARD_DISTRICTS:
		# Foothills Sunstone Mesa Hub: dual boulevards + central roundabout + district grid
		segs.append(_make_seg(Vector2(-100.0, 0.0), Vector2(100.0, 0.0), 5.2, 1.0, 1.8))
		segs.append(_make_seg(Vector2(0.0, -100.0), Vector2(0.0, 100.0), 5.2, 1.0, 1.8))
		rings.append({"c": Vector2.ZERO, "r": 15.0, "hw": 4.4, "cls": 0.90, "sw_w": 1.4})
		for c_pos in [-48.0, 48.0]:
			segs.append(_make_seg(Vector2(c_pos, -86.0), Vector2(c_pos, 86.0), 3.5, 0.58, 1.3))
			segs.append(_make_seg(Vector2(-86.0, c_pos), Vector2(86.0, c_pos), 3.5, 0.58, 1.3))
		# Outer beltway loop
		segs.append(_make_seg(Vector2(-86.0, -86.0), Vector2(86.0, -86.0), 3.6, 0.62, 1.3))
		segs.append(_make_seg(Vector2(86.0, -86.0), Vector2(86.0, 86.0), 3.6, 0.62, 1.3))
		segs.append(_make_seg(Vector2(86.0, 86.0), Vector2(-86.0, 86.0), 3.6, 0.62, 1.3))
		segs.append(_make_seg(Vector2(-86.0, 86.0), Vector2(-86.0, -86.0), 3.6, 0.62, 1.3))
		# Service alleys
		segs.append(_make_seg(Vector2(54.0, 25.0), Vector2(80.0, 25.0), 1.9, 0.20, 0.0))
		segs.append(_make_seg(Vector2(-80.0, 25.0), Vector2(-54.0, 25.0), 1.9, 0.20, 0.0))

		plazas.append({"is_circle": true, "c": Vector2.ZERO, "ext": Vector2(10.6, 10.6), "r": 10.6})

		var pk_nw := Vector2(-29.0, -29.0)
		parks.append({
			"is_circle": false,
			"c": pk_nw,
			"ext": Vector2(11.0, 11.0),
			"r": 11.0,
			"hub_c": pk_nw,
			"hub_r": 3.6,
			"paths": [
				_make_seg(pk_nw + Vector2(-11.0, 0.0), pk_nw + Vector2(11.0, 0.0), 1.1, 0.0, 0.0),
				_make_seg(pk_nw + Vector2(0.0, -11.0), pk_nw + Vector2(0.0, 11.0), 1.1, 0.0, 0.0),
			],
		})
		var pk_eo := Vector2(67.0, -26.0)
		parks.append({
			"is_circle": false,
			"c": pk_eo,
			"ext": Vector2(11.0, 11.0),
			"r": 11.0,
			"hub_c": pk_eo,
			"hub_r": 3.4,
			"paths": [
				_make_seg(pk_eo + Vector2(-11.0, 0.0), pk_eo + Vector2(11.0, 0.0), 1.05, 0.0, 0.0),
			],
		})

		for s_dir in [-1.0, 1.0]:
			crosswalks.append(_make_cw(Vector2(s_dir * 22.5, 0.0), Vector2(1.0, 0.0), 5.0, 1.45))
			crosswalks.append(_make_cw(Vector2(0.0, s_dir * 22.5), Vector2(0.0, 1.0), 5.0, 1.45))
			crosswalks.append(_make_cw(Vector2(s_dir * 48.0, s_dir * 8.5), Vector2(0.0, 1.0), 3.4, 1.25))

		gates = [
			{"id": "north", "pos": Vector2(0.0, -100.0), "dir": Vector2(0.0, -1.0), "width": 10.4, "road_class": 1.0},
			{"id": "east", "pos": Vector2(100.0, 0.0), "dir": Vector2(1.0, 0.0), "width": 10.4, "road_class": 1.0},
			{"id": "south", "pos": Vector2(0.0, 100.0), "dir": Vector2(0.0, 1.0), "width": 10.4, "road_class": 1.0},
			{"id": "west", "pos": Vector2(-100.0, 0.0), "dir": Vector2(-1.0, 0.0), "width": 10.4, "road_class": 1.0},
		]

	elif variant == VariantKind.CITY_RADIAL_HUB:
		# Mountain (5-spoke) & Glacier (4-spoke X + East Cryo-Industrial Bay)
		var sp_default: int = 4 if biome_key == "glacier" else 5
		var spoke_count: int = int(c_spec.get("spoke_count", sp_default))
		var start_ang: float = (PI * 0.25) if spoke_count == 4 else (-PI * 0.5)

		plazas.append({"is_circle": true, "c": Vector2.ZERO, "ext": Vector2(15.0, 15.0), "r": 15.0})
		rings.append({"c": Vector2.ZERO, "r": 50.0, "hw": 3.8, "cls": 0.70, "sw_w": 1.4})
		rings.append({"c": Vector2.ZERO, "r": 86.0, "hw": 3.5, "cls": 0.55, "sw_w": 1.3})

		var spoke_angles: Array[float] = []
		for k in range(spoke_count):
			var ang: float = start_ang + (float(k) / float(spoke_count)) * TAU
			spoke_angles.append(ang)
			var sd := Vector2(cos(ang), sin(ang))
			segs.append(_make_seg(sd * 13.5, sd * 98.0, 4.5, 1.0, 1.5))
			crosswalks.append(_make_cw(sd * 18.2, sd, 4.3, 1.4))
			crosswalks.append(_make_cw(sd * 44.2, sd, 4.3, 1.3))

		if spoke_count == 4:
			# East Industrial Research Bay + depot plaza
			segs.append(_make_seg(Vector2(50.0, 0.0), Vector2(98.0, 0.0), 4.0, 0.75, 1.3))
			plazas.append({"is_circle": false, "c": Vector2(68.0, 0.0), "ext": Vector2(10.0, 7.5), "r": 10.0})
			# West Polar Park
			var pk_w := Vector2(-68.5, 0.0)
			parks.append({
				"is_circle": true,
				"c": pk_w,
				"ext": Vector2(10.5, 10.5),
				"r": 10.5,
				"hub_c": pk_w,
				"hub_r": 3.6,
				"paths": [
					_make_seg(Vector2(-54.0, 0.0), pk_w, 1.1, 0.0, 0.0),
				],
			})
		else:
			# 5-spoke Mountain: 2 opposite sector alpine parks
			for w_idx in [1, 3]:
				var w_ang: float = start_ang + ((float(w_idx) + 0.58) / float(spoke_count)) * TAU
				var wd := Vector2(cos(w_ang), sin(w_ang))
				var pk_c: Vector2 = wd * 68.5
				parks.append({
					"is_circle": true,
					"c": pk_c,
					"ext": Vector2(10.0, 10.0),
					"r": 10.0,
					"hub_c": pk_c,
					"hub_r": 3.6,
					"paths": [
						_make_seg(wd * 54.0, pk_c, 1.1, 0.0, 0.0),
					],
				})

		var gate_indices: Array = [0, 1, 2, 4] if spoke_count == 5 else [0, 1, 2, 3]
		for gi in range(gate_indices.size()):
			var ang_g: float = spoke_angles[gate_indices[gi]]
			var gd := Vector2(cos(ang_g), sin(ang_g))
			gates.append({
				"id": "spoke_%d" % gi,
				"pos": gd * 98.0,
				"dir": gd,
				"width": 9.0,
				"road_class": 1.0,
			})

	else:
		# VILLAGE_ORGANIC_CLUSTER: seeded gentle bend spine + 2 residential lanes + village green
		var raw_b: float = float((h_val % 11) - 5) * 1.1
		if absf(raw_b) < 2.2:
			raw_b = 3.2 if (h_val % 2) == 0 else -3.2
		var bend_l: float = clampf(raw_b, -6.0, 6.0)
		var bend_r: float = clampf(-raw_b * 0.85, -5.5, 5.5)
		var sign_x: float = 1.0 if ((h_val / 7) % 2) == 0 else -1.0

		var p_w := Vector2(-44.0, bend_l)
		var p_wl := Vector2(-15.0, bend_l * 0.25)
		var p_c := Vector2.ZERO
		var p_er := Vector2(15.0, bend_r * 0.25)
		var p_e := Vector2(44.0, bend_r)

		segs.append(_make_seg(p_w, p_wl, 3.2, 0.50, 1.15))
		segs.append(_make_seg(p_wl, p_c, 3.2, 0.50, 1.15))
		segs.append(_make_seg(p_c, p_er, 3.2, 0.50, 1.15))
		segs.append(_make_seg(p_er, p_e, 3.2, 0.50, 1.15))
		# 2 Side residential lanes
		segs.append(_make_seg(p_c, Vector2(3.5 * sign_x, 34.0), 2.6, 0.28, 1.0))
		segs.append(_make_seg(Vector2(-12.0 * sign_x, bend_l * 0.22 * sign_x), Vector2(-17.0 * sign_x, -30.0), 2.5, 0.28, 1.0))

		plazas.append({"is_circle": true, "c": Vector2.ZERO, "ext": Vector2(6.4, 6.4), "r": 6.4})
		var v_green := Vector2(7.5 * sign_x, -18.5)
		parks.append({
			"is_circle": true,
			"c": v_green,
			"ext": Vector2(10.0, 10.0),
			"r": 10.0,
			"hub_c": v_green,
			"hub_r": 3.6,
			"paths": [
				_make_seg(Vector2(0.0, -3.5), v_green, 1.1, 0.0, 0.0),
			],
		})
		crosswalks.append(_make_cw(Vector2(-9.0, bend_l * 0.15), (p_c - p_wl).normalized(), 3.2, 1.15))
		crosswalks.append(_make_cw(Vector2(9.0, bend_r * 0.15), (p_er - p_c).normalized(), 3.2, 1.15))

		gates = [
			{"id": "west", "pos": p_w, "dir": (p_w - p_wl).normalized(), "width": 6.4, "road_class": 0.50},
			{"id": "east", "pos": p_e, "dir": (p_e - p_er).normalized(), "width": 6.4, "road_class": 0.50},
		]

	return {
		"variant": variant,
		"segments": segs,
		"rings": rings,
		"plazas": plazas,
		"parks": parks,
		"crosswalks": crosswalks,
		"entry_gates": gates,
		"spoke_count": 4 if biome_key == "glacier" else 5,
	}

static func release_cached_resources() -> void:
	_default_geom_cache.clear()

static func _get_layout_geom(variant_or_spec) -> Dictionary:
	if variant_or_spec is Dictionary:
		var spec: Dictionary = variant_or_spec
		if spec.has("layout_geom") and not (spec["layout_geom"] as Dictionary).is_empty():
			return spec["layout_geom"]
		var built: Dictionary = build_layout_geometry(spec)
		spec["layout_geom"] = built
		return built
	var vk: int = int(variant_or_spec)
	if not _default_geom_cache.has(vk):
		_default_geom_cache[vk] = build_layout_geometry({
			"variant": vk,
			"id": "default_%d" % vk,
			"biome_key": "mountain" if vk == VariantKind.CITY_RADIAL_HUB else "jungle",
		})
	return _default_geom_cache[vk]

static func _query_zone_with_geom(geom: Dictionary, p: Vector2) -> Dictionary:
	var road_sd: float = 999.0
	var sidewalk_sd: float = 999.0
	var plaza_sd: float = 999.0
	var park_sd: float = 999.0
	var park_path_sd: float = 999.0
	var road_class: float = 0.0
	var road_hw: float = 0.0
	var dash_s: float = 0.0
	var crosswalk: bool = false

	for seg in geom["segments"]:
		var seg_d: Dictionary = seg
		var inf: Vector2 = _sd_segment_info(p, seg_d["a"], seg_d["b"], seg_d["dir"], float(seg_d["len"]))
		var hw: float = float(seg_d["hw"])
		var r_sd: float = inf.x - hw
		var sw_w: float = float(seg_d["sw_w"])
		if r_sd < road_sd:
			road_sd = r_sd
			road_class = float(seg_d["cls"])
			road_hw = hw
			dash_s = inf.y
		if sw_w > 0.01:
			var sw_sd: float = r_sd - sw_w
			if sw_sd < sidewalk_sd:
				sidewalk_sd = sw_sd

	for rng_d in geom["rings"]:
		var rd_info: Dictionary = rng_d
		var ring_d: float = absf((p - (rd_info["c"] as Vector2)).length() - float(rd_info["r"]))
		var r_hw: float = float(rd_info["hw"])
		var r_sd2: float = ring_d - r_hw
		if r_sd2 < road_sd:
			road_sd = r_sd2
			road_class = float(rd_info["cls"])
			road_hw = r_hw
			var rel: Vector2 = p - (rd_info["c"] as Vector2)
			dash_s = atan2(rel.y, rel.x) * float(rd_info["r"])
		var sw_w2: float = float(rd_info["sw_w"])
		if sw_w2 > 0.01:
			var sw_sd2: float = r_sd2 - sw_w2
			if sw_sd2 < sidewalk_sd:
				sidewalk_sd = sw_sd2

	for pl in geom["plazas"]:
		var p_info: Dictionary = pl
		var p_sd: float
		if bool(p_info["is_circle"]):
			p_sd = (p - (p_info["c"] as Vector2)).length() - float(p_info["r"])
		else:
			p_sd = _sd_box(p, p_info["c"], p_info["ext"])
		if p_sd < plaza_sd:
			plaza_sd = p_sd

	if plaza_sd < 0.0:
		# Inside pedestrian/roundabout island plaza, clear dashed lane divider
		road_hw = 0.0

	for pk in geom["parks"]:
		var k_info: Dictionary = pk
		var k_sd: float
		if bool(k_info["is_circle"]):
			k_sd = (p - (k_info["c"] as Vector2)).length() - float(k_info["r"])
		else:
			k_sd = _sd_box(p, k_info["c"], k_info["ext"])
		if k_sd < park_sd:
			park_sd = k_sd
		var hc: Vector2 = k_info["hub_c"]
		var hr: float = float(k_info["hub_r"])
		var hp_sd: float = (p - hc).length() - hr
		if hp_sd < plaza_sd:
			plaza_sd = hp_sd
		if hp_sd < park_path_sd:
			park_path_sd = hp_sd
		for ps in k_info["paths"]:
			var ps_d: Dictionary = ps
			var pinf: Vector2 = _sd_segment_info(p, ps_d["a"], ps_d["b"], ps_d["dir"], float(ps_d["len"]))
			var p_sd_val: float = pinf.x - float(ps_d["hw"])
			if p_sd_val < park_path_sd:
				park_path_sd = p_sd_val

	if road_sd <= 0.4:
		for cw in geom["crosswalks"]:
			var cw_d: Dictionary = cw
			var dp: Vector2 = p - (cw_d["c"] as Vector2)
			if absf(dp.dot(cw_d["dir"])) < float(cw_d["half_w"]) and absf(dp.dot(cw_d["perp"])) < float(cw_d["half_len"]):
				crosswalk = true
				break

	var zone: String = "none"
	if plaza_sd <= 0.0 and road_sd > 0.0:
		zone = "plaza"
	elif road_sd <= 0.0:
		zone = "road"
	elif plaza_sd <= 0.0:
		zone = "plaza"
	elif park_path_sd <= 0.0:
		zone = "park_path"
	elif park_sd <= 0.0:
		zone = "park"
	elif sidewalk_sd <= 0.0:
		zone = "sidewalk"

	return {
		"zone": zone,
		"road_sd": road_sd,
		"sidewalk_sd": sidewalk_sd,
		"plaza_sd": plaza_sd,
		"park_sd": park_sd,
		"park_path_sd": park_path_sd,
		"road_class": road_class,
		"road_hw": road_hw,
		"dash_s": dash_s,
		"crosswalk": crosswalk,
	}

## Queries exact surface zone in local settlement tangent space (meters).
## Accepts either an int VariantKind or a cluster Dictionary.
static func query_local_zone(variant_or_spec, p: Vector2) -> Dictionary:
	return _query_zone_with_geom(_get_layout_geom(variant_or_spec), p)

## Classifies local (x, z) coordinates into an Urban District.
static func query_district(c_spec: Dictionary, p: Vector2) -> String:
	var kind: String = str(c_spec.get("kind", "village"))
	if kind != "city":
		return "residential"
	var variant: int = int(c_spec.get("variant", VariantKind.CITY_GRID_RING))
	if variant == VariantKind.CITY_GRID_RING:
		if absf(p.x) < 40.0 and absf(p.y) < 40.0:
			return "downtown"
		if p.x > 40.0 and p.y > 0.0:
			return "industrial"
		if absf(p.y) < 40.0 or (p.y < -40.0 and absf(p.x) < 45.0):
			return "commercial"
		return "residential"
	elif variant == VariantKind.CITY_BOULEVARD_DISTRICTS:
		if absf(p.x) < 45.0 and absf(p.y) < 45.0:
			return "downtown"
		if p.x > 44.0 and p.y > 0.0:
			return "industrial"
		if p.y < 0.0 or (p.x > 44.0 and p.y <= 0.0):
			return "commercial"
		return "residential"
	else:
		# CITY_RADIAL_HUB
		var r: float = p.length()
		if r < 46.0:
			return "downtown"
		if int(c_spec.get("spoke_count", 5)) == 4 and p.x > 44.0 and absf(p.y) < 28.0:
			return "industrial"
		if p.x > 36.0 and p.y > 24.0:
			return "industrial"
		if absf(p.y) < 38.0 and p.x > 0.0:
			return "commercial"
		if r < 72.0 and p.y < 0.0:
			return "commercial"
		return "residential"

static func query_lot_overlap(c_spec: Dictionary, local_xz: Vector2, extra_margin: float = 1.4) -> bool:
	var lots: Array = c_spec.get("planned_lots", [])
	for lot in lots:
		var lp: Vector2 = lot["pos"]
		var raw_ext: Vector2 = lot.get("raw_ext", lot["ext"])
		var rot_y: float = float(lot["rot_y"])
		var d: Vector2 = local_xz - lp
		var ax := Vector2(cos(rot_y), -sin(rot_y))
		var az := Vector2(sin(rot_y), cos(rot_y))
		if absf(d.dot(ax)) <= raw_ext.x + extra_margin and absf(d.dot(az)) <= raw_ext.y + extra_margin:
			return true
	return false

static func get_biome_modular_presets(biome_key: String, kind: String) -> Array[Dictionary]:
	var is_city: bool = (kind == "city")
	match biome_key:
		"jungle":
			if is_city:
				return [
					{"archetype": "jungle_townhouse", "display_name": "Rainforest Timber Townhouse", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "recessed", "roof_style": "parapet", "roof_prop": "roof_water_tank", "district_tags": ["downtown", "residential"]},
					{"archetype": "jungle_market_hall", "display_name": "Emerald Market Arcade", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "storefront", "roof_style": "parapet", "roof_prop": "roof_ac_unit", "district_tags": ["commercial"]},
					{"archetype": "jungle_stilt_house", "display_name": "Canopy Stilt Lodge", "bays_x": 2, "bays_z": 1, "stories": 2, "pitched_roof": true, "footprint": "RECT", "ground_facade": "standard", "roof_style": "pitched", "district_tags": ["residential"]},
					{"archetype": "jungle_civic_hall", "display_name": "Harbor Timber Exchange", "bays_x": 2, "bays_z": 2, "stories": 3, "pitched_roof": false, "footprint": "SETBACK_TOWER", "ground_facade": "recessed", "roof_style": "parapet", "roof_prop": "roof_comm_mast", "district_tags": ["downtown"]},
					{"archetype": "jungle_courtyard_villa", "display_name": "Botanical Courtyard Manor", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "U_COURTYARD", "ground_facade": "recessed", "roof_style": "parapet", "district_tags": ["residential", "commercial"]},
					{"archetype": "jungle_cantilever_shop", "display_name": "Veranda Corner Emporium", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "L_SHAPE", "ground_facade": "storefront", "roof_style": "flat", "roof_prop": "roof_water_tank", "district_tags": ["commercial", "downtown"]},
					{"archetype": "jungle_depot", "display_name": "Dockside Freight Warehouse", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "L_SHAPE", "ground_facade": "standard", "roof_style": "flat", "roof_prop": "roof_ac_unit", "district_tags": ["industrial"]},
					{"archetype": "jungle_workshop", "display_name": "Harbor Canopy Annex", "bays_x": 2, "bays_z": 1, "stories": 1, "pitched_roof": true, "footprint": "RECT", "ground_facade": "storefront", "roof_style": "pitched", "district_tags": ["industrial", "commercial"]},
				]
			return [
				{"archetype": "jungle_stilt_house", "display_name": "Riverbend Timber House", "bays_x": 2, "bays_z": 1, "stories": 1, "pitched_roof": true, "footprint": "RECT"},
				{"archetype": "jungle_cottage", "display_name": "Tropical Palm Cottage", "bays_x": 2, "bays_z": 2, "stories": 1, "pitched_roof": true, "footprint": "RECT"},
				{"archetype": "jungle_trading_hut", "display_name": "Bamboo Crossing Outpost", "bays_x": 2, "bays_z": 1, "stories": 2, "pitched_roof": true, "footprint": "RECT", "ground_facade": "storefront"},
			]
		"foothills":
			if is_city:
				return [
					{"archetype": "foothills_saloon", "display_name": "Sunstone Frontier Hotel", "bays_x": 2, "bays_z": 2, "stories": 3, "pitched_roof": false, "footprint": "SETBACK_TOWER", "ground_facade": "recessed", "roof_style": "parapet", "roof_prop": "roof_water_tank", "district_tags": ["downtown"]},
					{"archetype": "foothills_adobe_house", "display_name": "Sandstone Hacienda Court", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "U_COURTYARD", "ground_facade": "recessed", "roof_style": "parapet", "district_tags": ["residential"]},
					{"archetype": "foothills_trading_post", "display_name": "Mesa Trading Arcade", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "storefront", "roof_style": "parapet", "roof_prop": "roof_ac_unit", "district_tags": ["commercial", "downtown"]},
					{"archetype": "foothills_bunkhouse", "display_name": "Canyon Timber Bunkhouse", "bays_x": 2, "bays_z": 1, "stories": 2, "pitched_roof": true, "footprint": "RECT", "ground_facade": "standard", "roof_style": "pitched", "district_tags": ["residential"]},
					{"archetype": "foothills_corner_mercantile", "display_name": "Arroyo Corner Storefront", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "L_SHAPE", "ground_facade": "storefront", "roof_style": "parapet", "roof_prop": "roof_water_tank", "district_tags": ["commercial"]},
					{"archetype": "foothills_exchange", "display_name": "Badlands Telegraph Hall", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "recessed", "roof_style": "parapet", "roof_prop": "roof_comm_mast", "district_tags": ["downtown"]},
					{"archetype": "foothills_foundry", "display_name": "Mesa Freight Depot", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "L_SHAPE", "ground_facade": "standard", "roof_style": "flat", "roof_prop": "roof_ac_unit", "district_tags": ["industrial"]},
					{"archetype": "foothills_smithy", "display_name": "Desert Repair Shed", "bays_x": 2, "bays_z": 1, "stories": 1, "pitched_roof": false, "footprint": "RECT", "ground_facade": "standard", "roof_style": "flat", "roof_prop": "roof_water_tank", "district_tags": ["industrial"]},
				]
			return [
				{"archetype": "foothills_adobe_house", "display_name": "Adobe Homestead", "bays_x": 2, "bays_z": 1, "stories": 1, "pitched_roof": false, "footprint": "RECT"},
				{"archetype": "foothills_homestead", "display_name": "Drywash Ranch Cottage", "bays_x": 2, "bays_z": 2, "stories": 1, "pitched_roof": true, "footprint": "RECT"},
				{"archetype": "foothills_cantina", "display_name": "Trailside Supply Post", "bays_x": 2, "bays_z": 1, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "storefront", "roof_style": "parapet"},
			]
		"mountain":
			if is_city:
				return [
					{"archetype": "mountain_chalet", "display_name": "Boreas Alpine Chalet", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": true, "footprint": "RECT", "ground_facade": "standard", "roof_style": "pitched", "district_tags": ["residential"]},
					{"archetype": "mountain_stone_hall", "display_name": "Granite Ridge Exchange", "bays_x": 3, "bays_z": 2, "stories": 3, "pitched_roof": false, "footprint": "SETBACK_TOWER", "ground_facade": "recessed", "roof_style": "parapet", "roof_prop": "roof_comm_mast", "district_tags": ["downtown"]},
					{"archetype": "mountain_timber_lodge", "display_name": "Timberline Watch Lodge", "bays_x": 2, "bays_z": 1, "stories": 2, "pitched_roof": true, "footprint": "RECT", "ground_facade": "storefront", "roof_style": "pitched", "district_tags": ["commercial"]},
					{"archetype": "mountain_courtyard_inn", "display_name": "Summit Cloister Inn", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "U_COURTYARD", "ground_facade": "recessed", "roof_style": "flat", "roof_prop": "roof_ac_unit", "district_tags": ["downtown", "commercial"]},
					{"archetype": "mountain_wing_house", "display_name": "Cragstone Corner Manor", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "L_SHAPE", "ground_facade": "standard", "roof_style": "parapet", "district_tags": ["residential", "downtown"]},
					{"archetype": "mountain_outfitters", "display_name": "High-Pass Outfitter Shop", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "storefront", "roof_style": "parapet", "roof_prop": "roof_ac_unit", "district_tags": ["commercial"]},
					{"archetype": "mountain_depot", "display_name": "Highland Ore Smelter", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "L_SHAPE", "ground_facade": "standard", "roof_style": "flat", "roof_prop": "roof_thermal_stack", "district_tags": ["industrial"]},
					{"archetype": "mountain_bunker", "display_name": "Avalanche Shelter Annex", "bays_x": 2, "bays_z": 1, "stories": 1, "pitched_roof": false, "footprint": "RECT", "ground_facade": "standard", "roof_style": "flat", "district_tags": ["industrial", "residential"]},
				]
			return [
				{"archetype": "mountain_chalet", "display_name": "Alpine Timber Cabin", "bays_x": 2, "bays_z": 1, "stories": 1, "pitched_roof": true, "footprint": "RECT"},
				{"archetype": "mountain_lodge", "display_name": "Pinecrest Stone Cottage", "bays_x": 2, "bays_z": 2, "stories": 1, "pitched_roof": true, "footprint": "RECT"},
				{"archetype": "mountain_waystation", "display_name": "Pass Relay Cabin", "bays_x": 2, "bays_z": 1, "stories": 2, "pitched_roof": true, "footprint": "RECT", "ground_facade": "recessed"},
			]
		_: # glacier
			if is_city:
				return [
					{"archetype": "glacier_cryo_lab", "display_name": "Borealis Cryo Research Wing", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "L_SHAPE", "ground_facade": "recessed", "roof_style": "parapet", "roof_prop": "roof_thermal_stack", "district_tags": ["downtown", "industrial"]},
					{"archetype": "glacier_habitat", "display_name": "Insulated Arctic Hab", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "standard", "roof_style": "flat", "roof_prop": "roof_ac_unit", "district_tags": ["residential"]},
					{"archetype": "glacier_bunker", "display_name": "Permafrost Ops Bunker", "bays_x": 2, "bays_z": 1, "stories": 1, "pitched_roof": false, "footprint": "RECT", "ground_facade": "standard", "roof_style": "flat", "roof_prop": "roof_thermal_stack", "district_tags": ["industrial"]},
					{"archetype": "glacier_command", "display_name": "Polar Telemetry Spire", "bays_x": 2, "bays_z": 2, "stories": 3, "pitched_roof": false, "footprint": "SETBACK_TOWER", "ground_facade": "recessed", "roof_style": "parapet", "roof_prop": "roof_comm_mast", "district_tags": ["downtown"]},
					{"archetype": "glacier_courtyard_dorm", "display_name": "Sub-Zero Sheltered Court", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "U_COURTYARD", "ground_facade": "recessed", "roof_style": "parapet", "roof_prop": "roof_thermal_stack", "district_tags": ["residential"]},
					{"archetype": "glacier_commissary", "display_name": "Arctic Supply Arcade", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "storefront", "roof_style": "parapet", "roof_prop": "roof_ac_unit", "district_tags": ["commercial"]},
					{"archetype": "glacier_array_hub", "display_name": "Geothermal Control Hub", "bays_x": 2, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "L_SHAPE", "ground_facade": "storefront", "roof_style": "flat", "roof_prop": "roof_comm_mast", "district_tags": ["commercial", "downtown"]},
					{"archetype": "glacier_hangar", "display_name": "Cryo Cargo Bay", "bays_x": 3, "bays_z": 2, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "standard", "roof_style": "flat", "roof_prop": "roof_thermal_stack", "district_tags": ["industrial"]},
				]
			return [
				{"archetype": "glacier_bunker", "display_name": "Arctic Field Shelter", "bays_x": 2, "bays_z": 1, "stories": 1, "pitched_roof": false, "footprint": "RECT"},
				{"archetype": "glacier_habitat", "display_name": "Ice-Shelf Thermal Cabin", "bays_x": 2, "bays_z": 2, "stories": 1, "pitched_roof": false, "footprint": "RECT", "roof_prop": "roof_thermal_stack"},
				{"archetype": "glacier_relay", "display_name": "Polar Relay Outpost", "bays_x": 2, "bays_z": 1, "stories": 2, "pitched_roof": false, "footprint": "RECT", "ground_facade": "recessed", "roof_prop": "roof_comm_mast"},
			]

static func _primary_door_local_yaw(cat_spec: Dictionary) -> float:
	var raw_ops: Array = cat_spec.get("entry_openings", [])
	for op in raw_ops:
		if str(op.get("kind", "")) == "door":
			return float(op.get("yaw", 0.0))
	if not raw_ops.is_empty():
		return float(raw_ops[0].get("yaw", 0.0))
	return 0.0

static func _rotated_half_extents(hx: float, hz: float, rot_y: float) -> Vector2:
	var c: float = absf(cos(rot_y))
	var s: float = absf(sin(rot_y))
	return Vector2(hx * c + hz * s, hx * s + hz * c)

static func _sat_obbs_overlap(
	a_pos: Vector2, a_raw: Vector2, a_rot: float,
	b_pos: Vector2, b_raw: Vector2, b_rot: float,
	margin: float
) -> bool:
	var d: Vector2 = b_pos - a_pos
	var ax := Vector2(cos(a_rot), -sin(a_rot))
	var az := Vector2(sin(a_rot), cos(a_rot))
	var bx := Vector2(cos(b_rot), -sin(b_rot))
	var bz := Vector2(sin(b_rot), cos(b_rot))

	var a_hx: float = a_raw.x + margin * 0.5
	var a_hz: float = a_raw.y + margin * 0.5
	var b_hx: float = b_raw.x + margin * 0.5
	var b_hz: float = b_raw.y + margin * 0.5

	for axis in [ax, az, bx, bz]:
		var proj_d: float = absf(d.dot(axis))
		var r_a: float = a_hx * absf(ax.dot(axis)) + a_hz * absf(az.dot(axis))
		var r_b: float = b_hx * absf(bx.dot(axis)) + b_hz * absf(bz.dot(axis))
		if proj_d > r_a + r_b:
			return false
	return true

static func _hits_road_or_park(geom: Dictionary, c_pos: Vector2, raw_ext: Vector2, rot_y: float) -> bool:
	var ax := Vector2(cos(rot_y), -sin(rot_y))
	var az := Vector2(sin(rot_y), cos(rot_y))
	for sx in [-1.0, 0.0, 1.0]:
		for sz in [-1.0, 0.0, 1.0]:
			var sp: Vector2 = c_pos + ax * (sx * (raw_ext.x + 0.5)) + az * (sz * (raw_ext.y + 0.5))
			var zinfo: Dictionary = _query_zone_with_geom(geom, sp)
			if str(zinfo["zone"]) != "none":
				return true
			if float(zinfo["sidewalk_sd"]) < 0.45 or float(zinfo["road_sd"]) < 1.85 or float(zinfo["park_sd"]) < 0.8 or float(zinfo["plaza_sd"]) < 0.8:
				return true
	return false

static func _city_anchor_slots(variant: int, spoke_count: int) -> Array[Dictionary]:
	if variant == VariantKind.CITY_GRID_RING:
		return [
			# Downtown 3 inner blocks (6.8 .. 39.3m = 32.5m wide)
			{"ox": -18.5, "oz": -18.5, "face": Vector2(0.0, 1.0), "district": "downtown"},
			{"ox": -30.5, "oz": -30.5, "face": Vector2(1.0, 0.0), "district": "downtown"},
			{"ox": -18.5, "oz": 17.5, "face": Vector2(0.0, -1.0), "district": "downtown"},
			{"ox": -30.5, "oz": 30.5, "face": Vector2(0.0, -1.0), "district": "downtown"},
			{"ox": 22.5, "oz": 17.5, "face": Vector2(0.0, -1.0), "district": "downtown"},
			{"ox": 29.0, "oz": 31.0, "face": Vector2(-1.0, 0.0), "district": "downtown"},
			# Commercial strips along cardinal collectors & plazas
			{"ox": -18.5, "oz": -62.0, "face": Vector2(1.0, 0.0), "district": "commercial"},
			{"ox": 18.5, "oz": -62.0, "face": Vector2(-1.0, 0.0), "district": "commercial"},
			{"ox": 62.0, "oz": -14.5, "face": Vector2(0.0, 1.0), "district": "commercial"},
			{"ox": 62.0, "oz": -34.0, "face": Vector2(0.0, -1.0), "district": "commercial"},
			{"ox": -62.0, "oz": -17.5, "face": Vector2(0.0, 1.0), "district": "commercial"},
			{"ox": -62.0, "oz": 17.5, "face": Vector2(0.0, -1.0), "district": "commercial"},
			# Industrial SE harbor blocks (straddling service alley at z=24)
			{"ox": 62.0, "oz": 14.5, "face": Vector2(0.0, -1.0), "district": "industrial"},
			{"ox": 62.0, "oz": 34.0, "face": Vector2(0.0, 1.0), "district": "industrial"},
			{"ox": 60.0, "oz": 60.0, "face": Vector2(-1.0, 0.0), "district": "industrial"},
			# Residential outer quadrants
			{"ox": -60.0, "oz": -60.0, "face": Vector2(1.0, 0.0), "district": "residential"},
			{"ox": 60.0, "oz": -60.0, "face": Vector2(-1.0, 0.0), "district": "residential"},
			{"ox": -18.5, "oz": 63.0, "face": Vector2(1.0, 0.0), "district": "residential"},
			{"ox": 18.5, "oz": 63.0, "face": Vector2(-1.0, 0.0), "district": "residential"},
			{"ox": -62.0, "oz": 32.0, "face": Vector2(1.0, 0.0), "district": "residential"},
		]
	elif variant == VariantKind.CITY_BOULEVARD_DISTRICTS:
		return [
			# Downtown inside [7.0..43.2] around roundabout (r=20.8)
			{"ox": 22.0, "oz": 25.0, "face": Vector2(-1.0, -1.0), "district": "downtown"},
			{"ox": -22.0, "oz": 25.0, "face": Vector2(1.0, -1.0), "district": "downtown"},
			{"ox": 22.0, "oz": -25.0, "face": Vector2(-1.0, 1.0), "district": "downtown"},
			{"ox": 34.0, "oz": -34.0, "face": Vector2(0.0, 1.0), "district": "downtown"},
			{"ox": 34.0, "oz": 34.0, "face": Vector2(0.0, -1.0), "district": "downtown"},
			{"ox": -34.0, "oz": 34.0, "face": Vector2(0.0, -1.0), "district": "downtown"},
			# Commercial North & East Mesa avenues [52.8..81.1]
			{"ox": -17.0, "oz": -67.0, "face": Vector2(1.0, 0.0), "district": "commercial"},
			{"ox": 17.0, "oz": -67.0, "face": Vector2(-1.0, 0.0), "district": "commercial"},
			{"ox": -34.0, "oz": -67.0, "face": Vector2(0.0, 1.0), "district": "commercial"},
			{"ox": 34.0, "oz": -67.0, "face": Vector2(0.0, 1.0), "district": "commercial"},
			{"ox": 67.0, "oz": -67.0, "face": Vector2(-1.0, 0.0), "district": "commercial"},
			{"ox": -67.0, "oz": -17.0, "face": Vector2(0.0, 1.0), "district": "commercial"},
			# Industrial SE freight yard
			{"ox": 67.0, "oz": 14.5, "face": Vector2(0.0, -1.0), "district": "industrial"},
			{"ox": 67.0, "oz": 36.0, "face": Vector2(0.0, 1.0), "district": "industrial"},
			{"ox": 67.0, "oz": 67.0, "face": Vector2(-1.0, 0.0), "district": "industrial"},
			# Residential South & SW garden blocks
			{"ox": -67.0, "oz": -67.0, "face": Vector2(1.0, 0.0), "district": "residential"},
			{"ox": -67.0, "oz": 14.5, "face": Vector2(0.0, -1.0), "district": "residential"},
			{"ox": -67.0, "oz": 67.0, "face": Vector2(1.0, 0.0), "district": "residential"},
			{"ox": -19.0, "oz": 67.0, "face": Vector2(1.0, 0.0), "district": "residential"},
			{"ox": 19.0, "oz": 67.0, "face": Vector2(-1.0, 0.0), "district": "residential"},
		]
	else:
		# CITY_RADIAL_HUB (4 or 5 spokes + inner ring r=50 + outer ring r=86)
		var slots: Array[Dictionary] = []
		var start_ang: float = (PI * 0.25) if spoke_count == 4 else (-PI * 0.5)
		# Inner downtown belt (r = 33.5m mid-wedge)
		for k in range(spoke_count):
			var mid_a: float = start_ang + ((float(k) + 0.5) / float(spoke_count)) * TAU
			var dir_v := Vector2(cos(mid_a), sin(mid_a))
			slots.append({"ox": dir_v.x * 33.5, "oz": dir_v.y * 33.5, "face": -dir_v, "district": "downtown"})
		# Mid outer belt (r = 68.5m between r=55.2 and r=81.2)
		for k in range(spoke_count):
			if spoke_count == 5 and (k == 1 or k == 3):
				var a_flank: float = start_ang + ((float(k) + 0.24) / float(spoke_count)) * TAU
				var fv := Vector2(cos(a_flank), sin(a_flank))
				slots.append({"ox": fv.x * 68.5, "oz": fv.y * 68.5, "face": -fv, "district": "residential"})
				continue
			var subs: Array = [0.22, 0.50, 0.78] if spoke_count == 4 else [0.28, 0.72]
			for sub_f in subs:
				var w_a: float = start_ang + ((float(k) + float(sub_f)) / float(spoke_count)) * TAU
				var dv := Vector2(cos(w_a), sin(w_a))
				if spoke_count == 4 and dv.x < -0.78 and absf(dv.y) < 0.35:
					continue # West Polar Park reserve
				if spoke_count == 4 and dv.x > 0.72 and absf(dv.y) < 0.35:
					continue # East Research Plaza & bay road reserve
				var d_name: String = "industrial" if (dv.x > 0.3 and dv.y > 0.2) else ("commercial" if dv.y < 0.0 else "residential")
				slots.append({"ox": dv.x * 68.5, "oz": dv.y * 68.5, "face": -dv, "district": d_name})
		# Distinct outer-ring flankers (r = 97.5m, one per wedge, zero wrap-around!)
		var outer_need: int = clampi(18 - slots.size(), 0, spoke_count)
		for oi in range(outer_need):
			var oa: float = start_ang + ((float(oi) + 0.32 if (spoke_count == 4 and (oi == 1 or oi == 3)) else float(oi) + 0.5) / float(spoke_count)) * TAU
			var ov := Vector2(cos(oa), sin(oa))
			var d2: String = "industrial" if ov.x > 0.4 else ("commercial" if ov.y < 0.0 else "residential")
			slots.append({"ox": ov.x * 97.5, "oz": ov.y * 97.5, "face": -ov, "district": d2})
		return slots

static func _village_anchor_slots(sign_x: float) -> Array[Dictionary]:
	return [
		{"ox": -24.0 * sign_x, "oz": 13.5, "face": Vector2(0.0, -1.0), "district": "residential"},
		{"ox": 22.0 * sign_x, "oz": 13.5, "face": Vector2(0.0, -1.0), "district": "residential"},
		{"ox": -10.5 * sign_x, "oz": 19.0, "face": Vector2(1.0 * sign_x, -0.2), "district": "commercial"},
		{"ox": 14.5 * sign_x, "oz": 20.5, "face": Vector2(-1.0 * sign_x, -0.2), "district": "residential"},
		{"ox": -29.0 * sign_x, "oz": -14.5, "face": Vector2(0.3 * sign_x, 1.0), "district": "residential"},
		{"ox": 26.0 * sign_x, "oz": -15.0, "face": Vector2(-0.2 * sign_x, 1.0), "district": "commercial"},
		{"ox": -5.0 * sign_x, "oz": -33.0, "face": Vector2(0.6 * sign_x, 0.8), "district": "residential"},
		{"ox": 20.5 * sign_x, "oz": -30.5, "face": Vector2(-0.6 * sign_x, 0.8), "district": "industrial"},
	]

## Deterministically plans building lots (hybrid mix of Enterable + Modular Destructible)
## around the roads, sidewalks, plazas, and parks of a settlement.
static func build_cluster_lot_plan(c_spec: Dictionary, world_seed: int) -> Array[Dictionary]:
	var cid: String = str(c_spec["id"])
	var kind: String = str(c_spec.get("kind", "village"))
	var biome_key: String = str(c_spec.get("biome_key", "foothills"))
	var variant: int = int(c_spec.get("variant", VariantKind.VILLAGE_ORGANIC_CLUSTER))
	var is_city: bool = (kind == "city")
	var geom: Dictionary = _get_layout_geom(c_spec)
	var spoke_count: int = int(geom.get("spoke_count", 4 if biome_key == "glacier" else 5))

	var rng := RandomNumberGenerator.new()
	rng.seed = int(cid.hash()) ^ (world_seed * 73856093)

	EnterableBuildingClass.preload_manifest_and_assets()
	var ent_pool: Array[Dictionary] = EnterableBuildingClass.get_specs_for_settlement(kind, biome_key)
	if ent_pool.is_empty():
		ent_pool = EnterableBuildingClass.get_all_catalog_specs()
	var mod_pool: Array[Dictionary] = get_biome_modular_presets(biome_key, kind)

	var ent_cand: Array[Dictionary] = ent_pool.duplicate()
	for i in range(ent_cand.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var t = ent_cand[i]; ent_cand[i] = ent_cand[j]; ent_cand[j] = t

	var mod_cand: Array[Dictionary] = mod_pool.duplicate()
	for i in range(mod_cand.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var t = mod_cand[i]; mod_cand[i] = mod_cand[j]; mod_cand[j] = t

	var anchor_slots: Array[Dictionary]
	if is_city:
		anchor_slots = _city_anchor_slots(variant, spoke_count)
	else:
		var sign_x: float = 1.0 if (absi(cid.hash()) / 7) % 2 == 0 else -1.0
		anchor_slots = _village_anchor_slots(sign_x)

	var total_buildings: int = anchor_slots.size()
	var ent_target: int = total_buildings / 2

	var candidates: Array[Dictionary] = []
	var start_shift: int = absi(cid.hash()) % maxi(1, ent_cand.size())
	var ent_i: int = 0
	var mod_i: int = 0
	for k in range(total_buildings):
		var slot: Dictionary = anchor_slots[k]
		var slot_dist: String = str(slot.get("district", "residential"))
		var want_ent: bool = (k % 2 == 0 and ent_i < ent_target) or (mod_i >= total_buildings - ent_target)
		if want_ent and not ent_cand.is_empty():
			# Prefer matching building style / scale for downtown vs industrial vs commercial
			var picked_es: Dictionary = ent_cand[(start_shift + ent_i) % ent_cand.size()]
			for probe_i in range(ent_cand.size()):
				var ces: Dictionary = ent_cand[(start_shift + ent_i + probe_i) % ent_cand.size()]
				var stories: int = int(ces.get("stories", 1))
				var bid_str: String = str(ces.get("id", ""))
				if slot_dist == "downtown" and stories >= 2:
					picked_es = ces
					break
				elif slot_dist == "industrial" and ("warehouse" in bid_str or "bunker" in bid_str or "station" in bid_str or "depot" in bid_str):
					picked_es = ces
					break
			var fp: Array = picked_es.get("footprint_half_extents", [3.5, 3.5])
			candidates.append({
				"bldg_kind": "enterable",
				"spec": picked_es,
				"raw_ext": Vector2(float(fp[0]), float(fp[1])),
				"door_yaw": _primary_door_local_yaw(picked_es),
				"slot": slot,
			})
			ent_i += 1
		else:
			var picked_ms: Dictionary = mod_cand[mod_i % mod_cand.size()]
			for probe_m in range(mod_cand.size()):
				var cms: Dictionary = mod_cand[(mod_i + probe_m) % mod_cand.size()]
				var tags: Array = cms.get("district_tags", [])
				if slot_dist in tags:
					picked_ms = cms
					break
			var bx: int = int(picked_ms.get("bays_x", 2))
			var bz: int = int(picked_ms.get("bays_z", 1))
			candidates.append({
				"bldg_kind": "modular",
				"spec": picked_ms,
				"raw_ext": Vector2(float(bx) * 2.0, float(bz) * 2.0),
				"door_yaw": 0.0,
				"slot": slot,
			})
			mod_i += 1

	var placed: Array[Dictionary] = []
	var placed_obbs: Array[Dictionary] = []
	var max_bound_r: float = 109.0 if is_city else 48.0

	for idx in range(candidates.size()):
		var cand: Dictionary = candidates[idx]
		var b_kind: String = cand["bldg_kind"]
		var b_spec: Dictionary = cand["spec"]
		var raw_ext: Vector2 = cand["raw_ext"]
		var door_yaw: float = float(cand["door_yaw"])
		var slot: Dictionary = cand["slot"]
		var base_p := Vector2(float(slot["ox"]), float(slot["oz"]))
		var face_v: Vector2 = (slot["face"] as Vector2).normalized()
		var perp_v := Vector2(-face_v.y, face_v.x)
		var rot_y: float = atan2(face_v.x, face_v.y) - door_yaw
		var rot_ext: Vector2 = _rotated_half_extents(raw_ext.x, raw_ext.y, rot_y)

		var chosen_pos: Vector2 = base_p
		var found: bool = false

		# Stage 1: Setback & lateral slide inside assigned block (try primary yaw, then rotated 90 deg)
		for y_off in [0.0, PI * 0.5]:
			if found:
				break
			var try_rot1: float = rot_y + y_off
			for lat in [0.0, 2.5, -2.5, 5.0, -5.0, 7.5, -7.5]:
				if found:
					break
				for step_out in [-2, -1, 0, 1, 2, 3, 4, 5, 6, 7]:
					var try_p: Vector2 = base_p - face_v * (float(step_out) * 1.6) + perp_v * lat
					if try_p.length() + raw_ext.length() > max_bound_r:
						continue
					if _hits_road_or_park(geom, try_p, raw_ext, try_rot1):
						continue
					var overlap: bool = false
					for po in placed_obbs:
						if _sat_obbs_overlap(try_p, raw_ext, try_rot1, po["pos"], po["raw_ext"], float(po["rot_y"]), 1.8):
							overlap = true
							break
					if not overlap:
						chosen_pos = try_p
						rot_y = try_rot1
						rot_ext = _rotated_half_extents(raw_ext.x, raw_ext.y, rot_y)
						found = true
						break

		# Stage 2: Radial ring fallback scan guaranteed non-overlapping within settlement bounds
		if not found:
			var rad_list: Array = [28.0, 34.0, 62.0, 70.0, 96.0, 100.0] if is_city else [16.0, 22.0, 28.0, 34.0, 40.0]
			for rad_try in rad_list:
				if found:
					break
				for ang_i in range(36):
					if found:
						break
					var ang: float = (float(ang_i) / 36.0) * TAU
					var r_dir := Vector2(cos(ang), sin(ang))
					var try_p2: Vector2 = r_dir * float(rad_try)
					if try_p2.length() + raw_ext.length() > max_bound_r + 2.0:
						continue
					for rot_add in [0.0, PI * 0.5]:
						var try_rot: float = atan2(-r_dir.x, -r_dir.y) - door_yaw + rot_add
						if _hits_road_or_park(geom, try_p2, raw_ext, try_rot):
							continue
						var overlap2: bool = false
						for po in placed_obbs:
							if _sat_obbs_overlap(try_p2, raw_ext, try_rot, po["pos"], po["raw_ext"], float(po["rot_y"]), 1.5):
								overlap2 = true
								break
						if not overlap2:
							chosen_pos = try_p2
							rot_y = try_rot
							rot_ext = _rotated_half_extents(raw_ext.x, raw_ext.y, rot_y)
							found = true
							break

		# Stage 3: If an oversized warehouse could not fit anywhere, step down to compact modular lot so 0 overlaps occur
		if not found and not mod_cand.is_empty():
			var compact_ms: Dictionary = mod_cand[mod_i % mod_cand.size()]
			for ms_try in mod_cand:
				if int(ms_try.get("bays_x", 2)) <= 2 and int(ms_try.get("bays_z", 1)) <= 2:
					compact_ms = ms_try
					break
			var c_ext := Vector2(float(compact_ms.get("bays_x", 2)) * 2.0, float(compact_ms.get("bays_z", 1)) * 2.0)
			for r3 in ([24.0, 32.0, 62.0, 68.0, 96.0] if is_city else [18.0, 26.0, 34.0]):
				if found:
					break
				for ai3 in range(48):
					var a3: float = (float(ai3) / 48.0) * TAU
					var d3 := Vector2(cos(a3), sin(a3))
					var p3: Vector2 = d3 * float(r3)
					var r_y3: float = atan2(-d3.x, -d3.y)
					if _hits_road_or_park(geom, p3, c_ext, r_y3):
						continue
					var ov3: bool = false
					for po in placed_obbs:
						if _sat_obbs_overlap(p3, c_ext, r_y3, po["pos"], po["raw_ext"], float(po["rot_y"]), 1.2):
							ov3 = true
							break
					if not ov3:
						b_kind = "modular"
						b_spec = compact_ms
						raw_ext = c_ext
						chosen_pos = p3
						rot_y = r_y3
						rot_ext = _rotated_half_extents(raw_ext.x, raw_ext.y, rot_y)
						found = true
						break

		placed_obbs.append({"pos": chosen_pos, "raw_ext": raw_ext, "rot_y": rot_y})
		placed.append({
			"lot_idx": idx,
			"district": str(slot.get("district", query_district(c_spec, chosen_pos))),
			"bldg_kind": b_kind,
			"spec": b_spec,
			"pos": chosen_pos,
			"ox": chosen_pos.x,
			"oz": chosen_pos.y,
			"rot_y": rot_y,
			"raw_ext": raw_ext,
			"ext": rot_ext,
		})

	return placed

static func _prop_half_ext_2d(ptype: String) -> float:
	match ptype:
		"container":
			return 3.05
		"arch":
			return 2.60
		"guardrail":
			return 2.00
		"stall":
			return 1.85
		"fountain":
			return 1.80
		"barrier":
			return 1.50
		"crystal":
			return 1.15
		"bench", "dumpster":
			return 1.05
		"crates":
			return 0.95
		"barrels":
			return 0.85
		"campfire", "bus_shelter":
			return 0.80
		"lamp", "lamp_modern", "beacon_pylon":
			return 0.55
		_:
			return 0.50

static func _is_prop_spot_clear(geom: Dictionary, planned_lots: Array[Dictionary], valid: Array[Dictionary], pt: Vector2, ptype: String) -> bool:
	var p_ext: float = _prop_half_ext_2d(ptype)
	var b_margin: float = maxf(1.25, p_ext + 0.55)
	for lot in planned_lots:
		var lpos: Vector2 = lot["pos"]
		var raw_ext: Vector2 = lot.get("raw_ext", lot["ext"])
		var rot_y: float = float(lot["rot_y"])
		var d: Vector2 = pt - lpos
		var ax := Vector2(cos(rot_y), -sin(rot_y))
		var az := Vector2(sin(rot_y), cos(rot_y))
		if absf(d.dot(ax)) < raw_ext.x + b_margin and absf(d.dot(az)) < raw_ext.y + b_margin:
			return false
	var zi: Dictionary = _query_zone_with_geom(geom, pt)
	if str(zi["zone"]) == "road" or float(zi["road_sd"]) < p_ext + 0.40:
		return false
	if str(zi["zone"]) == "sidewalk" or float(zi["sidewalk_sd"]) < 0.25:
		return false
	for prev in valid:
		var prev_ext: float = _prop_half_ext_2d(str(prev["type"]))
		if pt.distance_to(Vector2(float(prev["x"]), float(prev["z"]))) < (p_ext + prev_ext + 0.20):
			return false
	return true

static func _try_append_clear_prop(valid: Array[Dictionary], geom: Dictionary, planned_lots: Array[Dictionary], ptype: String, base_pt: Vector2, yaw: float) -> bool:
	var offsets: Array[Vector2] = [
		Vector2.ZERO,
		Vector2(3.2, 0.0), Vector2(-3.2, 0.0), Vector2(0.0, 3.2), Vector2(0.0, -3.2),
		Vector2(5.2, 4.2), Vector2(-5.2, 4.2), Vector2(5.2, -4.2), Vector2(-5.2, -4.2),
		Vector2(8.0, 0.0), Vector2(-8.0, 0.0), Vector2(0.0, 8.0), Vector2(0.0, -8.0),
	]
	for off in offsets:
		var cand: Vector2 = base_pt + off
		if _is_prop_spot_clear(geom, planned_lots, valid, cand, ptype):
			valid.append({"type": ptype, "x": cand.x, "z": cand.y, "yaw": yaw})
			return true
	return false

## Generates rich biome-specific urban, park, and streetscape prop slots
## strictly outside roads, sidewalks, crosswalks, and building footprints.
static func build_prop_slots(c_spec: Dictionary, planned_lots: Array[Dictionary], rng: RandomNumberGenerator) -> Array[Dictionary]:
	var kind: String = str(c_spec.get("kind", "village"))
	var biome_key: String = str(c_spec.get("biome_key", "foothills"))
	var variant: int = int(c_spec.get("variant", VariantKind.VILLAGE_ORGANIC_CLUSTER))
	var is_city: bool = (kind == "city")
	var geom: Dictionary = _get_layout_geom(c_spec)
	var valid: Array[Dictionary] = []

	var centerpiece_type: String = "campfire"
	match biome_key:
		"jungle": centerpiece_type = "arch"
		"foothills": centerpiece_type = "campfire"
		"mountain": centerpiece_type = "campfire"
		"glacier": centerpiece_type = "crystal"

	# 1. Park centerpieces, benches & perimeter park lanterns
	for pk in geom["parks"]:
		var hc: Vector2 = pk["hub_c"]
		_try_append_clear_prop(valid, geom, planned_lots, centerpiece_type, hc, 0.35)
		_try_append_clear_prop(valid, geom, planned_lots, "bench", hc + Vector2(-4.2, 0.0), PI * 0.5)
		_try_append_clear_prop(valid, geom, planned_lots, "bench", hc + Vector2(4.2, 0.0), -PI * 0.5)
		_try_append_clear_prop(valid, geom, planned_lots, "bench", hc + Vector2(0.0, 4.2), PI)
		_try_append_clear_prop(valid, geom, planned_lots, "lamp", hc + Vector2(-5.2, -5.2), 0.0)
		_try_append_clear_prop(valid, geom, planned_lots, "lamp", hc + Vector2(5.2, 5.2), PI)
		if is_city:
			_try_append_clear_prop(valid, geom, planned_lots, "bin", hc + Vector2(4.6, -4.4), 0.0)

	# 2. Street lamps on outer curb verge (never blocking sidewalk/road) + hydrants + bins + transit shelters
	var lamp_idx: int = 0
	for seg_v in geom["segments"]:
		var seg_d: Dictionary = seg_v
		var cls: float = float(seg_d["cls"])
		if cls < 0.25:
			continue
		var a: Vector2 = seg_d["a"]
		var sdir: Vector2 = seg_d["dir"]
		var perp := Vector2(-sdir.y, sdir.x)
		var slen: float = float(seg_d["len"])
		var hw: float = float(seg_d["hw"])
		var sw_w: float = float(seg_d.get("sw_w", 1.35))
		var verge_d: float = hw + sw_w + 0.85
		var is_arterial: bool = (is_city and cls >= 0.85)
		var step_m: float = 20.0 if is_city else 21.0
		var s_pos: float = 14.0 if is_city else 9.0
		var max_s: float = slen - 8.0
		while s_pos <= max_s:
			var side_sign: float = 1.0 if (lamp_idx % 2 == 0) else -1.0
			var in_dir := -perp * side_sign
			var l_yaw: float = atan2(in_dir.x, in_dir.y)
			var l_type: String = "lamp_modern" if (is_arterial and lamp_idx % 3 != 2) else "lamp"
			var placed_lamp: bool = false
			for ds_shift in [0.0, 2.2, -2.2]:
				var lpt: Vector2 = a + sdir * (s_pos + ds_shift) + perp * (side_sign * verge_d)
				if _is_prop_spot_clear(geom, planned_lots, valid, lpt, l_type):
					valid.append({"type": l_type, "x": lpt.x, "z": lpt.y, "yaw": l_yaw})
					placed_lamp = true
					if is_city and (lamp_idx % 4 == 0):
						var fpt: Vector2 = lpt + sdir * 2.4
						var f_type: String = "hydrant" if (lamp_idx % 8 == 0) else "bin"
						if _is_prop_spot_clear(geom, planned_lots, valid, fpt, f_type):
							valid.append({"type": f_type, "x": fpt.x, "z": fpt.y, "yaw": l_yaw})
					elif is_city and is_arterial and (lamp_idx % 6 == 3):
						var kpt: Vector2 = a + sdir * (s_pos + 3.2) + perp * (side_sign * (verge_d + 0.35))
						if _is_prop_spot_clear(geom, planned_lots, valid, kpt, "bus_shelter"):
							valid.append({"type": "bus_shelter", "x": kpt.x, "z": kpt.y, "yaw": l_yaw})
					break
			if not placed_lamp and is_city and is_arterial and (lamp_idx % 6 == 3):
				var kpt_b: Vector2 = a + sdir * (s_pos + 3.2) + perp * (side_sign * (verge_d + 0.35))
				if _is_prop_spot_clear(geom, planned_lots, valid, kpt_b, "bus_shelter"):
					valid.append({"type": "bus_shelter", "x": kpt_b.x, "z": kpt_b.y, "yaw": l_yaw})
			lamp_idx += 1
			s_pos += step_m

	# 3. Ring road lamps & plaza bollards / centerpieces
	if is_city:
		for rg_v in geom["rings"]:
			var rg: Dictionary = rg_v
			var rc: Vector2 = rg["c"]
			var rr: float = float(rg["r"]) + float(rg["hw"]) + float(rg.get("sw_w", 1.4)) + 0.85
			var ring_n: int = clampi(int(round((TAU * rr) / 22.0)), 6, 20)
			for ri in range(ring_n):
				var ang: float = (float(ri) / float(ring_n)) * TAU + 0.14
				var rdir := Vector2(cos(ang), sin(ang))
				var pt: Vector2 = rc + rdir * rr
				var r_type: String = "lamp_modern" if ri % 2 == 0 else "lamp"
				if _is_prop_spot_clear(geom, planned_lots, valid, pt, r_type):
					var l_yaw: float = atan2(-rdir.x, -rdir.y)
					valid.append({"type": r_type, "x": pt.x, "z": pt.y, "yaw": l_yaw})

		if not (geom["plazas"] as Array).is_empty():
			var c_plaza: Dictionary = geom["plazas"][0]
			var pc: Vector2 = c_plaza["c"]
			var plaza_center_prop: String = "fountain" if biome_key != "glacier" else "beacon_pylon"
			if _is_prop_spot_clear(geom, planned_lots, valid, pc, plaza_center_prop):
				valid.append({"type": plaza_center_prop, "x": pc.x, "z": pc.y, "yaw": 0.0})
			var bol_r: float = clampf(float(c_plaza.get("r", 11.0)) - 2.4, 7.2, 12.0)
			if variant == VariantKind.CITY_BOULEVARD_DISTRICTS:
				bol_r = 7.6
			for bi in range(8):
				var ba: float = (float(bi) / 8.0) * TAU + PI * 0.125
				var bp: Vector2 = pc + Vector2(cos(ba), sin(ba)) * bol_r
				if _is_prop_spot_clear(geom, planned_lots, valid, bp, "bollard"):
					valid.append({"type": "bollard", "x": bp.x, "z": bp.y, "yaw": ba})
			_try_append_clear_prop(valid, geom, planned_lots, "bench", pc + Vector2(-4.4, 0.0), PI * 0.5)
			_try_append_clear_prop(valid, geom, planned_lots, "bench", pc + Vector2(4.4, 0.0), -PI * 0.5)

		# Market stalls & commercial street furniture (validated off roads/sidewalks/lots)
		if variant == VariantKind.CITY_GRID_RING:
			_try_append_clear_prop(valid, geom, planned_lots, "stall", Vector2(-10.5, -10.5), PI * 0.25)
			_try_append_clear_prop(valid, geom, planned_lots, "stall", Vector2(10.5, 10.5), -PI * 0.75)
			_try_append_clear_prop(valid, geom, planned_lots, "container", Vector2(56.0, 14.5), 0.0)
			_try_append_clear_prop(valid, geom, planned_lots, "container", Vector2(68.0, 56.0), PI * 0.5)
			_try_append_clear_prop(valid, geom, planned_lots, "dumpster", Vector2(51.5, 31.5), 0.0)
			_try_append_clear_prop(valid, geom, planned_lots, "crates", Vector2(52.5, 19.0), 0.4)
			_try_append_clear_prop(valid, geom, planned_lots, "barrier", Vector2(52.0, 10.5), 0.0)
		elif variant == VariantKind.CITY_BOULEVARD_DISTRICTS:
			_try_append_clear_prop(valid, geom, planned_lots, "stall", Vector2(-15.0, -34.0), 0.0)
			_try_append_clear_prop(valid, geom, planned_lots, "stall", Vector2(15.0, -34.0), 0.0)
			_try_append_clear_prop(valid, geom, planned_lots, "container", Vector2(58.0, 15.0), 0.0)
			_try_append_clear_prop(valid, geom, planned_lots, "container", Vector2(70.0, 58.0), PI * 0.5)
			_try_append_clear_prop(valid, geom, planned_lots, "dumpster", Vector2(56.0, 32.5), 0.0)
			_try_append_clear_prop(valid, geom, planned_lots, "barrier", Vector2(56.0, 10.5), 0.0)
		else:
			# CITY_RADIAL_HUB
			_try_append_clear_prop(valid, geom, planned_lots, "stall", Vector2(10.5, -10.5), -PI * 0.75)
			_try_append_clear_prop(valid, geom, planned_lots, "container", Vector2(64.0, 12.5), 0.0)
			_try_append_clear_prop(valid, geom, planned_lots, "dumpster", Vector2(58.0, -12.5), PI)
			_try_append_clear_prop(valid, geom, planned_lots, "beacon_pylon", Vector2(-13.5, 0.0), 0.0)
			_try_append_clear_prop(valid, geom, planned_lots, "barrier", Vector2(55.0, 11.5), PI * 0.5)
		_try_append_clear_prop(valid, geom, planned_lots, "barrels", Vector2(-22.5, -11.5), rng.randf_range(0.0, TAU))
		_try_append_clear_prop(valid, geom, planned_lots, "barrel_explosive", Vector2(-19.5, -11.5), rng.randf_range(0.0, TAU))
		_try_append_clear_prop(valid, geom, planned_lots, "barrel_explosive", Vector2(19.5, 11.5), rng.randf_range(0.0, TAU))
	else:
		var sign_x: float = 1.0 if ((absi(str(c_spec.get("id", "v")).hash()) / 7) % 2) == 0 else -1.0
		_try_append_clear_prop(valid, geom, planned_lots, "stall", Vector2(-10.5 * sign_x, 9.5), -PI * 0.75)
		_try_append_clear_prop(valid, geom, planned_lots, "crates", Vector2(-6.5 * sign_x, 12.5), rng.randf_range(0.0, TAU))
		_try_append_clear_prop(valid, geom, planned_lots, "barrels", Vector2(10.5 * sign_x, -6.5), rng.randf_range(0.0, TAU))
		_try_append_clear_prop(valid, geom, planned_lots, "barrel_explosive", Vector2(13.0 * sign_x, -6.5), rng.randf_range(0.0, TAU))
		_try_append_clear_prop(valid, geom, planned_lots, "bin", Vector2(-10.5 * sign_x, 5.8), 0.0)
		_try_append_clear_prop(valid, geom, planned_lots, "road_sign", Vector2(-38.0, 8.2), -PI * 0.5)
		_try_append_clear_prop(valid, geom, planned_lots, "road_sign", Vector2(38.0, -8.2), PI * 0.5)

	return valid
