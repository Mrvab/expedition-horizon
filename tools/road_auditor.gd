extends SceneTree

## Road Drivability Auditor
## Headless SceneTree script that samples every road Path3D/Curve3D and trail
## at 1.0-meter intervals and automatically detects and logs coordinates for the 4 failure modes:
## 1. Excessive Longitudinal Slope (> 18° / abs(dy / dx) > 0.32)
## 2. Vertical Step / Ledge Discontinuity (abs(road_y - terrain_y) > 0.35m without bridge, or > 0.15m height jump)
## 3. Lateral Roll / Folded Ribbon Geometry (road_normal.dot(UP) < 0.85 or self-intersecting/hairpin radius < 14m / segments within 8m)
## 4. Corridor Obstruction Check (4m-wide, 2.5m-tall box sweep: terrain punching through or fences/guardrails inside intersections)

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const RoadNetworkClass = preload("res://scripts/world/road_network.gd")

class AuditViolation:
	var type: String # SLOPE, STEP_DISCONTINUITY, TERRAIN_GAP, LATERAL_ROLL, FOLDED_GEOMETRY, TERRAIN_OBSTRUCTION, PROP_OBSTRUCTION
	var edge_id: String
	var route_name: String
	var pos: Vector3
	var value: float
	var threshold: float
	var message: String

	func _init(p_type: String, p_edge: String, p_route: String, p_pos: Vector3, p_val: float, p_thresh: float, p_msg: String) -> void:
		type = p_type
		edge_id = p_edge
		route_name = p_route
		pos = p_pos
		value = p_val
		threshold = p_thresh
		message = p_msg

func _init() -> void:
	var bm = BiomeManagerClass.new(42)
	var rn: RoadNetworkClass = bm.track_network

	var violations: Array[AuditViolation] = run_audit(bm, rn)
	print_report(violations, rn)

	var fail_count: int = violations.size()
	if fail_count > 0:
		print("\n[AUDITOR RESULT] FAILED: %d drivability violation(s) detected across routes." % fail_count)
		quit(1)
	else:
		print("\n[AUDITOR RESULT] PASSED: 0 violations! All roads, intersections, and mountain passes are 100% drivable by the Dodge Challenger.")
		quit(0)

func run_audit(bm: BiomeManagerClass, rn: RoadNetworkClass) -> Array[AuditViolation]:
	var violations: Array[AuditViolation] = []

	# Pre-sample dense 1.0m points along every edge
	var edge_sampled_map: Dictionary = {} # edge_id -> Array[Vector3]
	for edge in rn.edges.values():
		var sampled_3d: Array[Vector3] = []
		var pts: Array[Vector3] = edge.sampled_points
		if pts.size() < 2:
			continue

		sampled_3d.append(pts[0])
		for i in range(pts.size() - 1):
			var p0: Vector3 = pts[i]
			var p1: Vector3 = pts[i + 1]
			var d: float = p0.distance_to(p1)
			var sub_steps: int = maxi(1, int(round(d / 1.0)))
			for s in range(1, sub_steps + 1):
				var t: float = float(s) / float(sub_steps)
				sampled_3d.append(p0.lerp(p1, t))
		edge_sampled_map[edge.id] = sampled_3d

	for edge in rn.edges.values():
		if not edge_sampled_map.has(edge.id):
			continue
		var sampled_3d: Array[Vector3] = edge_sampled_map[edge.id]
		var hw: float = edge.width * 0.5

		# ----------------------------------------------------------------------
		# CHECK 1 & 2b: SLOPE & VERTEX HEIGHT JUMPS
		# ----------------------------------------------------------------------
		for i in range(1, sampled_3d.size()):
			var p_prev: Vector3 = sampled_3d[i - 1]
			var p_curr: Vector3 = sampled_3d[i]

			var horiz_dist: float = Vector2(p_curr.x - p_prev.x, p_curr.z - p_prev.z).length()
			var dy: float = p_curr.y - p_prev.y
			var grade: float = absf(dy) / maxf(0.001, horiz_dist)
			var slope_deg: float = rad_to_deg(atan(grade))

			# Failure Mode 1: Excessive Longitudinal Slope (> 18° or grade > 0.32)
			if grade > 0.3249 or slope_deg > 18.0:
				violations.append(AuditViolation.new(
					"SLOPE", edge.id, edge.route_name, p_curr, slope_deg, 18.0,
					"Longitudinal grade %.1f deg (%.1f%%) exceeds 18.0 deg limit at (%.1f, %.1f, %.1f)" % [
						slope_deg, grade * 100.0, p_curr.x, p_curr.y, p_curr.z
					]
				))

			# Failure Mode 2b: Height jump between adjacent 1m vertices > 0.15m
			var step_jump: float = absf(dy)
			if step_jump > 0.15:
				violations.append(AuditViolation.new(
					"STEP_DISCONTINUITY", edge.id, edge.route_name, p_curr, step_jump, 0.15,
					"Height jump %.3fm between adjacent vertices exceeds 0.15m limit at (%.1f, %.1f, %.1f)" % [
						step_jump, p_curr.x, p_curr.y, p_curr.z
					]
				))

		# ----------------------------------------------------------------------
		# CHECK 2a: VERTICAL STEP / LEDGE DISCONTINUITY VS TERRAIN (Non-Bridge)
		# ----------------------------------------------------------------------
		for i in range(sampled_3d.size()):
			var p: Vector3 = sampled_3d[i]
			var q: Dictionary = rn.query_track(p.x, p.z)
			var is_abutment: bool = false
			for node in rn.nodes.values():
				if node.node_type == RoadNetworkClass.NodeType.BRIDGE_ABUTMENT:
					if Vector2(p.x - node.pos.x, p.z - node.pos.z).length() < 5.0:
						is_abutment = true
						break
			if edge.is_bridge or q.get("is_bridge", false) or is_abutment:
				continue

			var p_prev: Vector3 = sampled_3d[maxi(0, i - 1)]
			var p_next: Vector3 = sampled_3d[mini(sampled_3d.size() - 1, i + 1)]
			var tang: Vector3 = (p_next - p_prev)
			tang.y = 0
			tang = tang.normalized() if tang.length_squared() > 0.0001 else Vector3.FORWARD
			var r_vec: Vector3 = Vector3(-tang.z, 0, tang.x).normalized()

			var bank: float = q.get("banking", 0.0)

			# Test centerline and drivable road edges (-hw, 0, +hw)
			for lateral_factor in [-1.0, 0.0, 1.0]:
				var lat_dist: float = hw * lateral_factor
				var test_pt: Vector3 = p + r_vec * lat_dist
				var q_test: Dictionary = rn.query_track(test_pt.x, test_pt.z)
				if q_test.get("is_bridge", false):
					continue
				var terrain_y: float = bm.get_height(test_pt.x, test_pt.z)

				var surf_offset: float = 0.06 if absf(lateral_factor) < 0.1 else 0.02
				var bank_dy: float = -lat_dist * sin(bank)
				var road_surf_y: float = p.y + bank_dy + surf_offset

				var gap: float = absf(road_surf_y - terrain_y)
				if gap > 0.35:
					violations.append(AuditViolation.new(
						"TERRAIN_GAP", edge.id, edge.route_name, test_pt, gap, 0.35,
						"Road surface %.2fm differs from terrain %.2fm by %.2fm (> 0.35m limit) at lateral %+.1f (%.1f, %.1f, %.1f)" % [
							road_surf_y, terrain_y, gap, lateral_factor, test_pt.x, test_pt.y, test_pt.z
						]
					))
					break

		# ----------------------------------------------------------------------
		# CHECK 3: LATERAL ROLL & FOLDED RIBBON GEOMETRY
		# ----------------------------------------------------------------------
		for i in range(sampled_3d.size()):
			var p: Vector3 = sampled_3d[i]
			var p_prev: Vector3 = sampled_3d[maxi(0, i - 1)]
			var p_next: Vector3 = sampled_3d[mini(sampled_3d.size() - 1, i + 1)]

			var tangent: Vector3 = (p_next - p_prev)
			tangent.y = 0
			if tangent.length_squared() > 0.0001:
				tangent = tangent.normalized()
			else:
				tangent = Vector3.FORWARD

			var right: Vector3 = Vector3(-tangent.z, 0, tangent.x).normalized()
			var road_normal: Vector3 = right.cross(tangent).normalized()

			var q: Dictionary = rn.query_track(p.x, p.z)
			var bank: float = q.get("banking", 0.0)
			if absf(bank) > 0.001:
				road_normal = road_normal.rotated(tangent, bank)

			# Failure Mode 3a: Lateral Roll (road_normal.dot(UP) < 0.85)
			var dot_up: float = road_normal.dot(Vector3.UP)
			if dot_up < 0.85:
				violations.append(AuditViolation.new(
					"LATERAL_ROLL", edge.id, edge.route_name, p, dot_up, 0.85,
					"Road normal dot UP is %.3f (< 0.85 limit, excessive roll) at (%.1f, %.1f, %.1f)" % [
						dot_up, p.x, p.y, p.z
					]
				))

			# Failure Mode 3b: Minimum Curvature Radius (min_turn_radius >= 14.0m on mountain passes)
			if i > 2 and i < sampled_3d.size() - 3 and ("Boreas" in edge.route_name or "Pass" in edge.route_name):
				var p_a: Vector3 = sampled_3d[i - 2]
				var p_b: Vector3 = sampled_3d[i]
				var p_c: Vector3 = sampled_3d[i + 2]
				var da: float = p_a.distance_to(p_b)
				var db: float = p_b.distance_to(p_c)
				var dc: float = p_a.distance_to(p_c)
				var semi: float = (da + db + dc) * 0.5
				var area_sq: float = semi * (semi - da) * (semi - db) * (semi - dc)
				if area_sq > 0.001:
					var radius: float = (da * db * dc) / (4.0 * sqrt(area_sq))
					if radius < 14.0:
						violations.append(AuditViolation.new(
							"FOLDED_GEOMETRY", edge.id, edge.route_name, p, radius, 14.0,
							"Hairpin turn curvature radius %.1fm is tighter than 14.0m limit at (%.1f, %.1f, %.1f)" % [
								radius, p.x, p.y, p.z
							]
						))

			# Failure Mode 3c: Self-intersecting / looping segments within 8m
			for j in range(i + 15, sampled_3d.size()):
				var p_other: Vector3 = sampled_3d[j]
				var d_horiz: float = Vector2(p.x - p_other.x, p.z - p_other.z).length()
				if d_horiz < 8.0:
					var dy_diff: float = absf(p.y - p_other.y)
					if dy_diff < 4.0:
						violations.append(AuditViolation.new(
							"FOLDED_GEOMETRY", edge.id, edge.route_name, p, d_horiz, 8.0,
							"Spline folds back on itself: segments at (%.1f, %.1f) and (%.1f, %.1f) are %.1fm apart (< 8m) with dy=%.1fm" % [
								p.x, p.z, p_other.x, p_other.z, d_horiz, dy_diff
							]
						))
						break

		# Also check proximity with other edges on mountain routes (like E_BOREAS_MID vs E_BOREAS_SUMMIT_ENTRY)
		if "Boreas" in edge.route_name or "Pass" in edge.route_name:
			for other_edge in rn.edges.values():
				if other_edge.id == edge.id:
					continue
				if not ("Boreas" in other_edge.route_name or "Pass" in other_edge.route_name):
					continue
				if not edge_sampled_map.has(other_edge.id):
					continue
				var other_sampled: Array[Vector3] = edge_sampled_map[other_edge.id]
				for p in sampled_3d:
					for p_other in other_sampled:
						var d_horiz: float = Vector2(p.x - p_other.x, p.z - p_other.z).length()
						if d_horiz < 8.0:
							# Ignore valid connected junction nodes
							var is_node_junction: bool = false
							for nid in [edge.node_a_id, edge.node_b_id, other_edge.node_a_id, other_edge.node_b_id]:
								var node: RoadNetworkClass.RoadNode = rn.nodes.get(nid)
								if node and Vector2(p.x - node.pos.x, p.z - node.pos.z).length() < (node.junction_radius * 0.85):
									is_node_junction = true
									break
							if not is_node_junction:
								var dy_diff: float = absf(p.y - p_other.y)
								if dy_diff < 4.0:
									violations.append(AuditViolation.new(
										"FOLDED_GEOMETRY", edge.id, edge.route_name, p, d_horiz, 8.0,
										"Edge %s and %s overlap within %.1fm (< 8m) at (%.1f, %.1f) with vertical clearance %.1fm (< 4m trap)" % [
											edge.id, other_edge.id, d_horiz, p.x, p.z, dy_diff
										]
									))
									break

		# ----------------------------------------------------------------------
		# CHECK 4a: CORRIDOR OBSTRUCTION CHECK (Terrain Punching Through)
		# ----------------------------------------------------------------------
		# Sweep 4m-wide box (from -2.0m to +2.0m laterally) along entire spline
		for i in range(sampled_3d.size()):
			var p: Vector3 = sampled_3d[i]
			var p_prev: Vector3 = sampled_3d[maxi(0, i - 1)]
			var p_next: Vector3 = sampled_3d[mini(sampled_3d.size() - 1, i + 1)]

			var tangent: Vector3 = (p_next - p_prev)
			tangent.y = 0
			tangent = tangent.normalized() if tangent.length_squared() > 0.0001 else Vector3.FORWARD
			var right: Vector3 = Vector3(-tangent.z, 0, tangent.x).normalized()

			var lateral_offsets: Array[float] = [-1.8, -0.9, 0.0, 0.9, 1.8]
			for lat in lateral_offsets:
				var test_pt: Vector3 = p + right * lat
				var terrain_h: float = bm.get_height(test_pt.x, test_pt.z)

				if edge.is_bridge:
					var near_abut: bool = false
					for node in rn.nodes.values():
						if node.node_type == RoadNetworkClass.NodeType.BRIDGE_ABUTMENT:
							if Vector2(p.x - node.pos.x, p.z - node.pos.z).length() < 3.0:
								near_abut = true
								break
					if not near_abut and terrain_h > (p.y - 0.25):
						violations.append(AuditViolation.new(
							"TERRAIN_OBSTRUCTION", edge.id, edge.route_name, test_pt, terrain_h - p.y, 0.0,
							"Terrain punches through bridge deck at (%.1f, %.1f): terrain_h=%.2f, bridge_y=%.2f (overlap: %+.2fm)" % [
								test_pt.x, test_pt.z, terrain_h, p.y, terrain_h - p.y
							]
						))
						break
				else:
					var q: Dictionary = rn.query_track(p.x, p.z)
					var bank: float = q.get("banking", 0.0)
					var bank_dy: float = -lat * sin(bank)
					var road_y_at_pt: float = p.y + bank_dy
					if terrain_h > (road_y_at_pt + 0.08):
						violations.append(AuditViolation.new(
							"TERRAIN_OBSTRUCTION", edge.id, edge.route_name, test_pt, terrain_h - road_y_at_pt, 0.08,
							"Terrain punches through road corridor at (%.1f, %.1f): terrain_h=%.2f, road_y=%.2f (penetration: %+.2fm)" % [
								test_pt.x, test_pt.z, terrain_h, road_y_at_pt, terrain_h - road_y_at_pt
							]
						))
						break

	# --------------------------------------------------------------------------
	# CHECK 4b: INFRASTRUCTURE OBSTRUCTION (Fences/Guardrails/Posts in Roadway)
	# --------------------------------------------------------------------------
	for seg in rn.segments:
		var need_rails: bool = seg.is_bridge or seg.has_guardrails
		if not need_rails:
			continue

		var seg_mid: Vector2 = (seg.p0 + seg.p1) * 0.5
		var rail_offset: float = seg.width * 0.5 + 0.8
		var rail_l: Vector2 = seg_mid - seg.normal * rail_offset
		var rail_r: Vector2 = seg_mid + seg.normal * rail_offset

		for rail_pt in [rail_l, rail_r]:
			# Check 1: Distance to any intersection/junction/fork node (< 10.0m)
			for node in rn.nodes.values():
				if node.node_type in [RoadNetworkClass.NodeType.JUNCTION, RoadNetworkClass.NodeType.FORK]:
					var node_pos_2d: Vector2 = Vector2(node.pos.x, node.pos.z)
					var dist_to_node: float = rail_pt.distance_to(node_pos_2d)
					if dist_to_node < 10.0:
						violations.append(AuditViolation.new(
							"PROP_OBSTRUCTION", seg.edge_id, seg.route_name, Vector3(rail_pt.x, node.pos.y, rail_pt.y), dist_to_node, 10.0,
							"Roadside guardrail/fence spawned inside intersection zone of node '%s' (dist=%.1fm < 10.0m limit)" % [
								node.name, dist_to_node
							]
						))
						break

			# Check 2: Rail point inside another road spline's drivable surface
			var other_q: Dictionary = rn.query_track(rail_pt.x, rail_pt.y)
			if other_q.get("edge_id", "") != "" and other_q["edge_id"] != seg.edge_id:
				var other_hw: float = other_q.get("half_width", 4.0)
				if other_q["distance"] < (other_hw + 0.5):
					violations.append(AuditViolation.new(
						"PROP_OBSTRUCTION", seg.edge_id, seg.route_name, Vector3(rail_pt.x, other_q["elevation"], rail_pt.y), other_q["distance"], other_hw,
						"Roadside guardrail/fence placed at (%.1f, %.1f) inside route '%s' drivable roadbed (dist=%.2fm < road half-width %.2fm)" % [
							rail_pt.x, rail_pt.y, other_q["route_name"], other_q["distance"], other_hw
						]
					))

	return violations

func print_report(violations: Array[AuditViolation], rn: RoadNetworkClass) -> void:
	print("\n================================================================================")
	print("                 ROAD DRIVABILITY & TERRAIN ACCESSIBILITY AUDIT                ")
	print("================================================================================")
	print("Total Road Edges Audited: %d" % rn.edges.size())
	print("Total Road Nodes Audited: %d" % rn.nodes.size())
	print("Total Linear Road Segments: %d" % rn.segments.size())

	var counts: Dictionary = {
		"SLOPE": 0,
		"STEP_DISCONTINUITY": 0,
		"TERRAIN_GAP": 0,
		"LATERAL_ROLL": 0,
		"FOLDED_GEOMETRY": 0,
		"TERRAIN_OBSTRUCTION": 0,
		"PROP_OBSTRUCTION": 0
	}

	for v in violations:
		counts[v.type] = counts.get(v.type, 0) + 1

	print("\n--- FAILURE MODE SUMMARY ---")
	print("1. Excessive Longitudinal Slope (> 18 deg)            : %d violations" % counts["SLOPE"])
	print("2. Vertical Step / Ledge Discontinuity (> 0.15m jump) : %d violations" % counts["STEP_DISCONTINUITY"])
	print("   Terrain Discontinuity / Ledge Gap (> 0.35m edge)   : %d violations" % counts["TERRAIN_GAP"])
	print("3. Lateral Roll (< 0.85 dot UP)                       : %d violations" % counts["LATERAL_ROLL"])
	print("   Folded Ribbon / Sharp Switchbacks (< 14m / < 8m)   : %d violations" % counts["FOLDED_GEOMETRY"])
	print("4. Terrain Corridor Obstruction (Polygons punching up) : %d violations" % counts["TERRAIN_OBSTRUCTION"])
	print("   Infrastructure Obstruction (Fences/posts in roadway): %d violations" % counts["PROP_OBSTRUCTION"])
	print("--------------------------------------------------------------------------------")
	print("TOTAL VIOLATIONS DETECTED: %d" % violations.size())
	print("================================================================================")

	if violations.size() > 0:
		print("\n--- SAMPLE VIOLATION DETAILS ---")
		var display_limit: int = mini(25, violations.size())
		for idx in range(display_limit):
			var v = violations[idx]
			print("[%02d] [%-18s] Edge: %-22s | %s" % [idx + 1, v.type, v.edge_id, v.message])
		if violations.size() > 25:
			print("... and %d more violations." % (violations.size() - 25))
