extends SceneTree

## Spherical Road Drivability & Terrain Corridor Auditor
## Audits every RoadNetwork route/segment, bridge deck, roadside anchor & settlement border
## across the spherical globe for:
## 1. Excessive longitudinal slope (> 16.5 deg)
## 2. Step/ledge discontinuities or target-vs-terrain grading mismatches (> 0.42m outside bridges)
## 3. Excessive lateral banking / cross-slope across roadbed (> 16.0 deg)
## 4. Bridge deck terrain pokes & roadside prop encroachments onto asphalt

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const RoadNetworkClass = preload("res://scripts/world/road_network.gd")
const SettlementLayoutClass = preload("res://scripts/world/settlement_layout.gd")
const EnterableBuildingClass = preload("res://scripts/world/enterable_building.gd")

class AuditViolation:
	var type: String
	var route_name: String
	var seg_idx: int
	var pos: Vector3
	var value: float
	var threshold: float
	var message: String

	func _init(p_type: String, p_route: String, p_seg: int, p_pos: Vector3, p_val: float, p_thresh: float, p_msg: String) -> void:
		type = p_type
		route_name = p_route
		seg_idx = p_seg
		pos = p_pos
		value = p_val
		threshold = p_thresh
		message = p_msg

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var bm := BiomeManagerClass.new(42)
	var rn = bm.road_network
	var violations: Array[AuditViolation] = run_audit(bm, rn)
	print_report(violations, rn)

	EnterableBuildingClass.release_cached_resources()
	SettlementLayoutClass.release_cached_resources()

	if violations.size() > 0:
		print("\n[AUDITOR RESULT] FAILED: %d drivability violation(s) detected." % violations.size())
		quit(1)
	else:
		print("\n[AUDITOR RESULT] PASSED: 0 violations across all spherical routes, bridges & settlements!")
		quit(0)

func run_audit(bm: BiomeManagerClass, rn) -> Array[AuditViolation]:
	var violations: Array[AuditViolation] = []
	if rn == null:
		violations.append(AuditViolation.new("NO_NETWORK", "", -1, Vector3.ZERO, 1.0, 0.0, "RoadNetwork is null"))
		return violations

	var planet_r: float = BiomeManagerClass.PLANET_RADIUS

	for si in range(rn.segments.size()):
		var seg: Dictionary = rn.segments[si]
		var r_name: String = str(seg.get("route_name", ""))
		var p0: Vector3 = (seg["p0_dir"] as Vector3).normalized()
		var p1: Vector3 = (seg["p1_dir"] as Vector3).normalized()
		var mid_d: Vector3 = (seg["mid_dir"] as Vector3).normalized()
		var seg_len: float = maxf(float(seg["len_m"]), 0.5)
		var h0: float = float(seg["h0"])
		var h1: float = float(seg["h1"])
		var hw: float = float(seg["half_width"])
		var is_br: bool = bool(seg["is_bridge"])

		# 1. Longitudinal grade check (16.5 deg limit)
		var grade_deg: float = rad_to_deg(atan2(absf(h1 - h0), seg_len))
		if grade_deg > 16.5:
			violations.append(AuditViolation.new(
				"SLOPE", r_name, si, mid_d * (planet_r + (h0 + h1) * 0.5), grade_deg, 16.5,
				"Longitudinal grade %.2f deg exceeds 16.5 deg limit" % grade_deg
			))

		# 2. Sub-sample every ~2.0m along the segment for step discontinuities, bridge pokes, and cross-slope
		var steps: int = maxi(2, int(ceil(seg_len / 2.0)))
		var tan_v: Vector3 = (p1 - p0).slide(mid_d).normalized()
		var rgt_v: Vector3 = tan_v.cross(mid_d).normalized()
		var prev_h: float = 0.0

		for k in range(steps + 1):
			var t: float = float(k) / float(steps)
			var pt_d: Vector3 = p0.slerp(p1, t).normalized()
			var target_h: float = lerpf(h0, h1, t)
			var surf_h: float = bm.get_height_3d(pt_d)

			if is_br:
				var b0: bool = bool(seg.get("br0", true))
				var b1: bool = bool(seg.get("br1", true))
				var t_shore: float = 1.0 if (b0 and b1) else (t if not b0 else (1.0 - t))
				var deck_top: float = target_h - 0.015
				if t_shore > 0.14 and surf_h > deck_top - 0.04:
					violations.append(AuditViolation.new(
						"BRIDGE_POKE", r_name, si, pt_d * (planet_r + surf_h), surf_h - deck_top, -0.04,
						"Terrain (%.2fm) pokes through bridge deck (top=%.2fm) at t_shore=%.2f" % [surf_h, deck_top, t_shore]
					))
					break
				elif t_shore <= 0.05 and absf(surf_h - target_h) > 0.45:
					violations.append(AuditViolation.new(
						"STEP_DISCONTINUITY", r_name, si, pt_d * (planet_r + surf_h), absf(surf_h - target_h), 0.45,
						"Bridge abutment step diff=%.2fm (surf=%.2f target=%.2f)" % [absf(surf_h - target_h), surf_h, target_h]
					))
					break
			else:
				# Check continuous terrain step along roadway
				if k > 0:
					var ds_m: float = seg_len / float(steps)
					var step_grade_deg: float = rad_to_deg(atan2(absf(surf_h - prev_h), maxf(ds_m, 0.5)))
					if step_grade_deg > 18.0:
						violations.append(AuditViolation.new(
							"STEP_DISCONTINUITY", r_name, si, pt_d * (planet_r + surf_h), step_grade_deg, 18.0,
							"Road surface step grade %.1f deg over %.1fm (%.2fm -> %.2fm)" % [step_grade_deg, ds_m, prev_h, surf_h]
						))
						break

				# Check centerline target mismatch vs RoadNetwork (ignoring deep multi-route crossing middle)
				var gq: Dictionary = rn.query_road_grading_at_dir(pt_d)
				var expected_h: float = float(gq["h_target"]) if bool(gq.get("has_road", false)) else target_h
				var diff_exp: float = absf(surf_h - expected_h)
				var near_settled: bool = false
				for sc in bm.get_settlement_clusters():
					if pt_d.angle_to((sc["dir"] as Vector3).normalized()) < float(sc["radius_rad"]) * 1.06:
						near_settled = true
						break
				if not near_settled and diff_exp > 0.35:
					violations.append(AuditViolation.new(
						"TERRAIN_GAP", r_name, si, pt_d * (planet_r + surf_h), diff_exp, 0.35,
						"Road terrain %.2fm differs from graded expectation %.2fm (diff=%.2fm)" % [surf_h, expected_h, diff_exp]
					))
					break

			prev_h = surf_h

		# 3. Lateral cross-slope check at segment midpoint (non-bridge)
		if not is_br:
			var d_left: Vector3 = (mid_d * planet_r - rgt_v * hw).normalized()
			var d_right: Vector3 = (mid_d * planet_r + rgt_v * hw).normalized()
			var h_left: float = bm.get_height_3d(d_left)
			var h_right: float = bm.get_height_3d(d_right)
			var roll_deg: float = rad_to_deg(atan2(absf(h_right - h_left), hw * 2.0))
			if roll_deg > 16.0:
				violations.append(AuditViolation.new(
					"LATERAL_ROLL", r_name, si, mid_d * (planet_r + (h0 + h1) * 0.5), roll_deg, 16.0,
					"Cross-slope tilt %.1f deg exceeds 16.0 deg (hL=%.2f, hR=%.2f)" % [roll_deg, h_left, h_right]
				))

	# 4. Check roadside anchors do not encroach onto any road asphalt
	for anc in rn.get_roadside_clusters():
		var adir: Vector3 = (anc["dir"] as Vector3).normalized()
		var rq: Dictionary = rn.query_road_at_dir(adir, 0.0)
		if bool(rq.get("on_road", false)):
			violations.append(AuditViolation.new(
				"PROP_OBSTRUCTION", str(anc.get("route_name", "")), -1, adir * planet_r, float(rq.get("dist_m", 0.0)), float(anc.get("half_width", 4.0)),
				"Roadside anchor '%s' overlaps roadway asphalt" % str(anc.get("id", ""))
			))

	return violations

func print_report(violations: Array[AuditViolation], rn) -> void:
	print("\n================================================================================")
	print("                 SPHERICAL ROAD & BRIDGE DRIVABILITY AUDIT                      ")
	print("================================================================================")
	print("Total Routes Audited : %d" % rn.get_routes().size())
	print("Total Segments       : %d" % rn.segments.size())
	print("Total Bridges        : %d" % rn.get_bridge_decks().size())
	print("Roadside Anchors     : %d" % rn.get_roadside_clusters().size())

	var counts: Dictionary = {
		"SLOPE": 0,
		"STEP_DISCONTINUITY": 0,
		"TERRAIN_GAP": 0,
		"BRIDGE_POKE": 0,
		"LATERAL_ROLL": 0,
		"PROP_OBSTRUCTION": 0,
	}
	for v in violations:
		counts[v.type] = int(counts.get(v.type, 0)) + 1

	print("\n--- FAILURE MODE SUMMARY ---")
	print("1. Excessive Longitudinal Slope (> 16.5 deg)          : %d" % counts["SLOPE"])
	print("2. Step Discontinuity (> 18 deg / bridge lip > 0.45m) : %d" % counts["STEP_DISCONTINUITY"])
	print("   Graded Terrain Gap (> 0.35m)                       : %d" % counts["TERRAIN_GAP"])
	print("   Bridge Deck Terrain Poke                           : %d" % counts["BRIDGE_POKE"])
	print("3. Lateral Cross-Slope Roll (> 16.0 deg)              : %d" % counts["LATERAL_ROLL"])
	print("4. Roadside Anchor On Roadway                         : %d" % counts["PROP_OBSTRUCTION"])
	print("--------------------------------------------------------------------------------")
	print("TOTAL VIOLATIONS DETECTED: %d" % violations.size())
	print("================================================================================")

	if violations.size() > 0:
		print("\n--- SAMPLE VIOLATION DETAILS ---")
		for idx in range(mini(20, violations.size())):
			var v: AuditViolation = violations[idx]
			print("[%02d] [%-18s] seg=%d (%s) | %s" % [idx + 1, v.type, v.seg_idx, v.route_name, v.message])
