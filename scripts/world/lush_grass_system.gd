class_name LushGrassSystem
extends Node3D

## LushGrassSystem
## High-performance pooled Cube-Sphere lush grass renderer engineered for Intel Iris Xe.
##
## Features:
## - Opaque procedural curved tapered blade clumps (zero alpha discard -> full Early-Z)
##     * LOD0 (Near <= 44m): 5 tapered curved blades x 3 tris = 15 tris/clump
##     * LOD1 (Mid  44m-82m): 3 wide tapered blades x 3 tris = 9 tris/clump
## - Fixed MultiMeshInstance3D pool (9 Near + 16 Mid = 25 max nodes, zero GC spikes)
## - Async WorkerThreadPool tile generation reusing SubTileData & baked zone_mask_bytes
## - Single-call MultiMesh.buffer upload with Fisher-Yates shuffled instances so
##   adaptive density scaling (visible_instance_count) stays visually uniform
## - Direct binding to GrassTrailManager's 128x128 directional RGBA8 trail_tex

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const PlanetDestructionClass = preload("res://scripts/world/planet_destruction_manager.gd")
const GrassTrailClass = preload("res://scripts/world/grass_trail_manager.gd")

const SHADER_PATH: String = "res://assets/shaders/grass_lush.gdshader"
const CHUNKS_PER_FACE: int = PlanetDestructionClass.CHUNKS_PER_FACE
const SUBTILES_PER_CHUNK: int = PlanetDestructionClass.SUBTILES_PER_CHUNK
const FACE_TILES: int = PlanetDestructionClass.FACE_TILES
const PLANET_RADIUS: float = BiomeManagerClass.PLANET_RADIUS
const WATER_LEVEL: float = BiomeManagerClass.WATER_LEVEL
const ZONE_RES: int = 128

const NEAR_DIST_M: float = 58.0
const MID_DIST_M: float = 92.0
const NEAR_POOL_SIZE: int = 4
const MID_POOL_SIZE: int = 12
const NEAR_GRID_RES: int = 28 # Focused ahead of camera -> lush meadow at 60+ FPS on Iris Xe
const MID_GRID_RES: int = 22  # Seamless mid-range coverage (only 3 tris/clump)

const FLOATS_PER_INSTANCE: int = 20 # 12 (3x4 transform) + 4 (color) + 4 (custom_data)

static var _grass_shader: Shader = null
static var _prewarm_mat: ShaderMaterial = null
static var mesh_clump_lod0: ArrayMesh = null
static var mesh_clump_lod1: ArrayMesh = null
static var _neutral_trail_tex: ImageTexture = null

class GrassPoolSlot:
	extends RefCounted
	var mmi: MultiMeshInstance3D = null
	var mm: MultiMesh = null
	var mat: ShaderMaterial = null
	var is_near: bool = true
	var tile_key: Vector4i = Vector4i(-1, -1, -1, -1)
	var instance_total: int = 0
	var tile_center: Vector3 = Vector3.ZERO
	var trail_img: Image = null
	var trail_tex: ImageTexture = null
	var has_trail_bound: bool = false

class GrassBuildTask:
	var tile_key: Vector4i
	var is_near: bool
	var grid_res: int
	var base_subs: int
	var base_dirs: PackedVector3Array
	var base_heights: PackedFloat32Array
	var base_colors: PackedColorArray
	var base_uvs2: PackedVector2Array
	var deform_heights: PackedFloat32Array
	var has_deform_heights: bool
	var has_zone_mask: bool
	var zone_bytes: PackedByteArray
	var chunk_uv_min: Vector2
	var chunk_uv_span: Vector2
	var biome_mgr: BiomeManagerClass
	var camp_list: Array[Dictionary]
	var tile_up: Vector3
	var tile_tan_u: Vector3
	var tile_tan_v: Vector3

	var out_buffer: PackedFloat32Array = PackedFloat32Array()
	var out_count: int = 0
	var out_aabb: AABB = AABB()
	var out_center: Vector3 = Vector3.ZERO

	func run() -> void:
		var f_idx: int = tile_key.x
		var cx: int = tile_key.y
		var cy: int = tile_key.z
		var sx: int = tile_key.w / SUBTILES_PER_CHUNK
		var sy: int = tile_key.w % SUBTILES_PER_CHUNK
		var c_span: float = 2.0 / float(CHUNKS_PER_FACE)
		var t_span: float = c_span / float(SUBTILES_PER_CHUNK)
		var u0: float = -1.0 + float(cx) * c_span + float(sx) * t_span
		var v0: float = -1.0 + float(cy) * c_span + float(sy) * t_span

		var use_subtile_snap: bool = (base_subs > 0 and base_dirs.size() == (base_subs + 1) * (base_subs + 1) and base_heights.size() == base_dirs.size() and base_colors.size() == base_dirs.size())
		var b_side: int = base_subs + 1
		var has_dh: bool = (has_deform_heights and deform_heights.size() == PlanetDestructionClass.TILE_VERT_COUNT)
		var total_cells: int = grid_res * grid_res

		var raw_xforms: Array[Transform3D] = []
		var raw_cols: Array[Color] = []
		var raw_cust: Array[Color] = []

		var min_p := Vector3(1e9, 1e9, 1e9)
		var max_p := Vector3(-1e9, -1e9, -1e9)
		var inv_grid: float = 1.0 / float(grid_res)

		var c_dir: Vector3 = PlanetDestructionClass.get_cube_point(f_idx, u0 + t_span * 0.5, v0 + t_span * 0.5).normalized()
		var c_h: float = 20.0
		if use_subtile_snap:
			var mid_i: int = (base_subs / 2) * b_side + (base_subs / 2)
			c_h = base_heights[mid_i]
		elif biome_mgr != null:
			c_h = float(biome_mgr.get_height_3d(c_dir))
		out_center = c_dir * (PLANET_RADIUS + c_h)

		var seed_base: int = (f_idx * 73856093) ^ (cx * 19349663) ^ (cy * 83492791) ^ (tile_key.w * 2654435761)
		var rng := RandomNumberGenerator.new()
		rng.seed = abs(seed_base) + 17

		for gy in range(grid_res):
			for gx in range(grid_res):
				var h1: float = _cell_hash(f_idx, cx, cy, sx, sy, gx, gy, 1.0)
				var h2: float = _cell_hash(f_idx, cx, cy, sx, sy, gx, gy, 2.0)
				var h3: float = _cell_hash(f_idx, cx, cy, sx, sy, gx, gy, 3.0)
				var lu: float = clampf((float(gx) + 0.04 + h1 * 0.92) * inv_grid, 0.005, 0.995)
				var lv: float = clampf((float(gy) + 0.04 + h2 * 0.92) * inv_grid, 0.005, 0.995)
				var u_val: float = u0 + lu * t_span
				var v_val: float = v0 + lv * t_span

				var s_dir: Vector3
				var elev: float
				var bcol: Color
				var slope: float = 1.0
				var surf_norm: Vector3
				var river_f: float = 0.0
				var moist_v: float = 0.0

				if use_subtile_snap:
					var fu: float = lu * float(base_subs)
					var fv: float = lv * float(base_subs)
					var ix0: int = clampi(int(floor(fu)), 0, base_subs - 1)
					var iy0: int = clampi(int(floor(fv)), 0, base_subs - 1)
					var tu: float = fu - float(ix0)
					var tv: float = fv - float(iy0)
					var i00: int = iy0 * b_side + ix0
					var i10: int = i00 + 1
					var i01: int = i00 + b_side
					var i11: int = i01 + 1

					# Exact barycentric triangle match with TerrainChunk's diagonal (i10 -> i01)
					var h00: float = base_heights[i00]
					var h10: float = base_heights[i10]
					var h01: float = base_heights[i01]
					var h11: float = base_heights[i11]
					if (tu + tv) <= 1.0:
						s_dir = (base_dirs[i00] + tu * (base_dirs[i10] - base_dirs[i00]) + tv * (base_dirs[i01] - base_dirs[i00])).normalized()
						elev = h00 + tu * (h10 - h00) + tv * (h01 - h00)
						bcol = base_colors[i00] + tu * (base_colors[i10] - base_colors[i00]) + tv * (base_colors[i01] - base_colors[i00])
						if base_uvs2.size() == base_dirs.size():
							var u00: Vector2 = base_uvs2[i00]
							var uv_i: Vector2 = u00 + tu * (base_uvs2[i10] - u00) + tv * (base_uvs2[i01] - u00)
							river_f = uv_i.x
							moist_v = uv_i.y
					else:
						var ba: float = 1.0 - tu
						var bb: float = 1.0 - tv
						s_dir = (base_dirs[i11] + ba * (base_dirs[i01] - base_dirs[i11]) + bb * (base_dirs[i10] - base_dirs[i11])).normalized()
						elev = h11 + ba * (h01 - h11) + bb * (h10 - h11)
						bcol = base_colors[i11] + ba * (base_colors[i01] - base_colors[i11]) + bb * (base_colors[i10] - base_colors[i11])
						if base_uvs2.size() == base_dirs.size():
							var u11: Vector2 = base_uvs2[i11]
							var uv_i2: Vector2 = u11 + ba * (base_uvs2[i01] - u11) + bb * (base_uvs2[i10] - u11)
							river_f = uv_i2.x
							moist_v = uv_i2.y

					var p00: Vector3 = base_dirs[i00] * (PLANET_RADIUS + h00)
					var p10: Vector3 = base_dirs[i10] * (PLANET_RADIUS + h10)
					var p01: Vector3 = base_dirs[i01] * (PLANET_RADIUS + h01)
					surf_norm = (p10 - p00).cross(p01 - p00).normalized()
					if surf_norm.dot(s_dir) < 0.0:
						surf_norm = -surf_norm
					slope = surf_norm.dot(s_dir)
				else:
					s_dir = PlanetDestructionClass.get_cube_point(f_idx, u_val, v_val).normalized()
					if biome_mgr == null:
						continue
					var sv: Dictionary = biome_mgr.sample_base_vertex_3d(s_dir)
					elev = float(sv["base_height"])
					var w: Dictionary = sv["weights"]
					bcol = Color(float(w["jungle"]), float(w["mountain"]), float(w["glacier"]), float(w["foothills"]))
					river_f = float(sv["river_factor"])
					moist_v = float(sv["moisture"])
					surf_norm = s_dir
					slope = 0.96

				var d_h: float = 0.0
				if has_dh:
					d_h = PlanetDestructionClass.sample_tile_height_delta_bilinear(deform_heights, lu, lv)
					if d_h < -0.18:
						continue
					elev = clampf(elev + d_h, PlanetDestructionClass.BEDROCK_ELEVATION, PlanetDestructionClass.MAX_TERRAIN_ELEVATION)

				# Check baked settlement/road/sidewalk/plaza/park SDF mask (O(1) byte lookup)
				var is_park: bool = false
				if has_zone_mask and zone_bytes.size() == ZONE_RES * ZONE_RES * 4:
					var zu: float = clampf((u_val - chunk_uv_min.x) / maxf(chunk_uv_span.x, 0.00001), 0.0, 1.0)
					var zv: float = clampf((v_val - chunk_uv_min.y) / maxf(chunk_uv_span.y, 0.00001), 0.0, 1.0)
					var zpx: int = clampi(int(round(zu * 127.0)), 0, 127)
					var zpy: int = clampi(int(round(zv * 127.0)), 0, 127)
					var z_off: int = (zpy * ZONE_RES + zpx) * 4
					const SDF_ZERO_F: float = 127.0 / 255.0
					const SDF_SCALE_F: float = 12.0 * 255.0 / 254.0
					var road_sd: float = (SDF_ZERO_F - float(zone_bytes[z_off]) / 255.0) * SDF_SCALE_F
					var walk_sd: float = (SDF_ZERO_F - float(zone_bytes[z_off + 1]) / 255.0) * SDF_SCALE_F
					var park_sd: float = (SDF_ZERO_F - float(zone_bytes[z_off + 2]) / 255.0) * SDF_SCALE_F
					# Exclude roads, shoulders, sidewalks, plazas, and park walkways cleanly
					if road_sd < 1.35 or walk_sd < 0.65:
						continue
					if park_sd < -0.25:
						is_park = true

				# Exclude water, shorelines, steep cliffs, high snow, glaciers, and arid sandy desert
				if elev < WATER_LEVEL + 0.52 or slope < 0.78:
					continue
				var desert_f: float = 0.0
				if not is_park:
					if bcol.b > 0.44 or elev > 60.0:
						continue
					if bcol.a > 0.25:
						var d_arid: float = clampf((-moist_v - 0.06) / 0.28, 0.0, 1.0)
						d_arid = d_arid * d_arid * (3.0 - 2.0 * d_arid)
						var d_wet: float = 1.0 - clampf((river_f - 0.12) / 0.35, 0.0, 1.0)
						desert_f = clampf(d_arid * d_wet * clampf((bcol.a - 0.15) / 0.45, 0.0, 1.0), 0.0, 1.0)
						if desert_f > 0.45:
							continue
				else:
					if bcol.b > 0.65:
						continue

				# Exclude looter camp inner clearing around campfires/tents
				var in_camp: bool = false
				for cp in camp_list:
					if s_dir.dot(cp["dir"]) >= float(cp["min_dot"]):
						if s_dir.angle_to(cp["dir"]) * PLANET_RADIUS < float(cp["clear_r"]):
							in_camp = true
							break
				if in_camp:
					continue

				# Exclude building pads when available
				if biome_mgr != null and biome_mgr.destruction_manager != null:
					if biome_mgr.destruction_manager._landmark_protection_weight(s_dir) < 0.55:
						continue

				# Compute lush biome height & natural clump scale
				var h_mult: float
				if is_park:
					h_mult = lerpf(0.45, 0.65, h3) # Manicured park lawn (~0.21-0.31m)
				else:
					var j_h: float = lerpf(0.76, 1.18, h3) # Emerald Rainforest (~0.36-0.55m)
					var f_h: float = lerpf(0.72, 1.08, h3) # Foothills lush green meadow (~0.34-0.50m)
					var m_h: float = lerpf(0.50, 0.82, h3) # Alpine fescue (~0.23-0.38m)
					var w_sum: float = maxf(bcol.r + bcol.g + bcol.a, 0.001)
					h_mult = (j_h * bcol.r + f_h * bcol.a + m_h * bcol.g) / w_sum
					if desert_f > 0.12:
						h_mult *= clampf(1.0 - (desert_f - 0.12) / 0.33, 0.25, 1.0)

				var xz_scale: float = (lerpf(1.02, 1.48, fmod(h1 * 13.7 + h2 * 7.3, 1.0))) * (1.0 if is_near else 1.58)
				var rot_y: float = fmod(h1 * 37.3 + h2 * 19.1, 1.0) * TAU
				var pos: Vector3 = s_dir * (PLANET_RADIUS + elev)

				var up_g: Vector3 = (surf_norm * 0.72 + s_dir * 0.28).normalized()
				var fwd_hint: Vector3 = tile_tan_u.rotated(up_g, rot_y)
				var fwd_g: Vector3 = fwd_hint.slide(up_g).normalized()
				if fwd_g.is_zero_approx():
					fwd_g = tile_tan_v.slide(up_g).normalized()
				var basis_g: Basis = Basis.looking_at(fwd_g, up_g).scaled_local(Vector3(xz_scale, h_mult, xz_scale))
				var xf := Transform3D(basis_g, pos)

				raw_xforms.append(xf)
				# Keep foothills lush green in shader (alpha carries foothills weight)
				raw_cols.append(bcol)
				raw_cust.append(Color(lu, lv, h3, 1.0 if is_park else 0.0))

				if pos.x < min_p.x: min_p.x = pos.x
				if pos.y < min_p.y: min_p.y = pos.y
				if pos.z < min_p.z: min_p.z = pos.z
				if pos.x > max_p.x: max_p.x = pos.x
				if pos.y > max_p.y: max_p.y = pos.y
				if pos.z > max_p.z: max_p.z = pos.z

		var cnt: int = raw_xforms.size()
		out_count = cnt
		if cnt == 0:
			out_buffer = PackedFloat32Array()
			out_aabb = AABB(out_center - Vector3.ONE, Vector3.ONE * 2.0)
			return

		# Fisher-Yates shuffle so MultiMesh.visible_instance_count thins uniformly without gaps!
		var order := PackedInt32Array()
		order.resize(cnt)
		for i in range(cnt):
			order[i] = i
		for i in range(cnt - 1, 0, -1):
			var j: int = rng.randi_range(0, i)
			var tmp: int = order[i]
			order[i] = order[j]
			order[j] = tmp

		var buf := PackedFloat32Array()
		buf.resize(cnt * FLOATS_PER_INSTANCE)
		for out_i in range(cnt):
			var src_i: int = order[out_i]
			var xf: Transform3D = raw_xforms[src_i]
			var b: Basis = xf.basis
			var o: Vector3 = xf.origin
			var c: Color = raw_cols[src_i]
			var cu: Color = raw_cust[src_i]
			var ptr: int = out_i * FLOATS_PER_INSTANCE
			# Godot 4 MultiMesh TRANSFORM_3D layout: 3 rows of 4 floats (X, Y, Z rows)
			buf[ptr + 0] = b.x.x; buf[ptr + 1] = b.y.x; buf[ptr + 2] = b.z.x; buf[ptr + 3] = o.x
			buf[ptr + 4] = b.x.y; buf[ptr + 5] = b.y.y; buf[ptr + 6] = b.z.y; buf[ptr + 7] = o.y
			buf[ptr + 8] = b.x.z; buf[ptr + 9] = b.y.z; buf[ptr + 10] = b.z.z; buf[ptr + 11] = o.z
			buf[ptr + 12] = c.r; buf[ptr + 13] = c.g; buf[ptr + 14] = c.b; buf[ptr + 15] = c.a
			buf[ptr + 16] = cu.r; buf[ptr + 17] = cu.g; buf[ptr + 18] = cu.b; buf[ptr + 19] = cu.a

		out_buffer = buf
		out_aabb = AABB(min_p - Vector3.ONE * 1.5, (max_p - min_p) + Vector3.ONE * 3.0)

	static func _cell_hash(f: int, cx: int, cy: int, sx: int, sy: int, gx: int, gy: int, ch: float) -> float:
		var v: float = sin(float(f * 313 + cx * 73 + cy * 151 + sx * 19 + sy * 37 + gx) * 12.9898 + float(gy * 29 + cx * 11) * 78.233 + ch * 43.17) * 43758.5453
		return fmod(absf(v), 1.0)

var biome_manager: BiomeManagerClass = null
var trail_manager: GrassTrailClass = null
var world_streamer_ref: Node = null
var perf_monitor_ref: Node = null
var player_ref: Node3D = null
var vehicle_ref: Node3D = null
var day_night_ref: Node = null
var weather_ref: Node = null

var _near_pool: Array[GrassPoolSlot] = []
var _mid_pool: Array[GrassPoolSlot] = []
var _active_near: Dictionary = {} # Vector4i -> GrassPoolSlot
var _active_mid: Dictionary = {}  # Vector4i -> GrassPoolSlot
var _active_tasks: Dictionary = {} # int (tid) -> GrassBuildTask
var _pending_keys: Dictionary = {} # Vector4i -> bool
var _completed_tasks: Array[GrassBuildTask] = []

var _last_reconcile_pos: Vector3 = Vector3(1e9, 1e9, 1e9)
var _density_ratio: float = 1.0
var _density_comp: float = 1.0
var _density_update_accum: float = 0.0
var _sun_update_accum: float = 0.0
var _initialized: bool = false

static func ensure_shared_resources() -> void:
	if _grass_shader == null:
		_grass_shader = load(SHADER_PATH)
	if mesh_clump_lod0 == null:
		mesh_clump_lod0 = _build_clump_mesh_lod0()
	if mesh_clump_lod1 == null:
		mesh_clump_lod1 = _build_clump_mesh_lod1()
	if _neutral_trail_tex == null:
		var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		img.set_pixel(0, 0, Color(0.5, 0.5, 0.0, 0.0))
		_neutral_trail_tex = ImageTexture.create_from_image(img)

static func get_prewarm_material() -> ShaderMaterial:
	ensure_shared_resources()
	if _prewarm_mat == null and _grass_shader != null:
		_prewarm_mat = ShaderMaterial.new()
		_prewarm_mat.shader = _grass_shader
		_prewarm_mat.set_shader_parameter("has_trail_tex", false)
		_prewarm_mat.set_shader_parameter("trail_tex", _neutral_trail_tex)
	return _prewarm_mat

static func release_cached_resources() -> void:
	_grass_shader = null
	_prewarm_mat = null
	mesh_clump_lod0 = null
	mesh_clump_lod1 = null
	_neutral_trail_tex = null

## Appends one opaque curved tapered blade (1 mid quad + 1 tip tri = 3 tris, 5 verts).
## UV.x = side/variation shade [0..1], UV.y = root-to-tip height [0..1].
static func _append_tapered_blade(
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	uvs: PackedVector2Array,
	idxs: PackedInt32Array,
	base_pos: Vector3,
	yaw: float,
	height: float,
	base_w: float,
	lean_dist: float,
	shade_val: float
) -> void:
	var v_start: int = verts.size()
	var right_d := Vector3(cos(yaw), 0.0, sin(yaw))
	var fwd_d := Vector3(-sin(yaw), 0.0, cos(yaw))

	var hw0: float = base_w * 0.5
	var hw1: float = base_w * 0.30
	var p_mid: Vector3 = base_pos + fwd_d * (lean_dist * 0.40) + Vector3(0.0, height * 0.54, 0.0)
	var p_tip: Vector3 = base_pos + fwd_d * lean_dist + Vector3(0.0, height, 0.0)

	verts.append(base_pos - right_d * hw0)
	verts.append(base_pos + right_d * hw0)
	verts.append(p_mid - right_d * hw1)
	verts.append(p_mid + right_d * hw1)
	verts.append(p_tip)

	var b_norm: Vector3 = (Vector3.UP * 0.78 + fwd_d * 0.22).normalized()
	for _i in range(5):
		norms.append(b_norm)

	uvs.append(Vector2(shade_val * 0.85, 0.0))
	uvs.append(Vector2(minf(shade_val * 0.85 + 0.15, 1.0), 0.0))
	uvs.append(Vector2(shade_val * 0.90, 0.54))
	uvs.append(Vector2(minf(shade_val * 0.90 + 0.10, 1.0), 0.54))
	uvs.append(Vector2(1.0, 1.0))

	idxs.append(v_start + 0); idxs.append(v_start + 2); idxs.append(v_start + 1)
	idxs.append(v_start + 1); idxs.append(v_start + 2); idxs.append(v_start + 3)
	idxs.append(v_start + 2); idxs.append(v_start + 4); idxs.append(v_start + 3)

## Appends one slim opaque single-triangle tapered blade (1 tri, 3 verts) for lightweight LOD1.
static func _append_simple_blade(
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	uvs: PackedVector2Array,
	idxs: PackedInt32Array,
	base_pos: Vector3,
	yaw: float,
	height: float,
	base_w: float,
	lean_dist: float,
	shade_val: float
) -> void:
	var v_start: int = verts.size()
	var right_d := Vector3(cos(yaw), 0.0, sin(yaw))
	var fwd_d := Vector3(-sin(yaw), 0.0, cos(yaw))
	var hw0: float = base_w * 0.5
	verts.append(base_pos - right_d * hw0)
	verts.append(base_pos + right_d * hw0)
	verts.append(base_pos + fwd_d * lean_dist + Vector3(0.0, height, 0.0))
	var b_norm: Vector3 = (Vector3.UP * 0.80 + fwd_d * 0.20).normalized()
	for _i in range(3):
		norms.append(b_norm)
	uvs.append(Vector2(shade_val * 0.85, 0.0))
	uvs.append(Vector2(minf(shade_val * 0.85 + 0.15, 1.0), 0.0))
	uvs.append(Vector2(1.0, 1.0))
	idxs.append(v_start + 0); idxs.append(v_start + 2); idxs.append(v_start + 1)

## LOD0: 4 slim gracefully arched blades x 3 tris = 12 tris total (~0.95m lush splayed tuft).
static func _build_clump_mesh_lod0() -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idxs := PackedInt32Array()

	var specs: Array = [
		[Vector3(0.04, 0.0, 0.06),   0.25, 0.46, 0.058, 0.20, 0.94],
		[Vector3(0.28, 0.0, 0.16),   1.72, 0.40, 0.062, 0.24, 0.78],
		[Vector3(-0.28, 0.0, 0.12),  3.25, 0.44, 0.058, 0.25, 0.86],
		[Vector3(-0.08, 0.0, -0.28), 4.78, 0.36, 0.064, 0.22, 0.72],
	]
	for sp in specs:
		_append_tapered_blade(verts, norms, uvs, idxs, sp[0], sp[1], sp[2], sp[3], sp[4], sp[5])

	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idxs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh

## LOD1: 3 slim tapered single-tri blades = 3 tris total for ultra-fast mid-range coverage.
static func _build_clump_mesh_lod1() -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idxs := PackedInt32Array()

	var specs: Array = [
		[Vector3(0.00, 0.0, 0.16),   0.20, 0.45, 0.115, 0.22, 0.90],
		[Vector3(0.28, 0.0, -0.14),  2.30, 0.40, 0.115, 0.24, 0.76],
		[Vector3(-0.28, 0.0, -0.12), 4.35, 0.43, 0.115, 0.23, 0.84],
	]
	for sp in specs:
		_append_simple_blade(verts, norms, uvs, idxs, sp[0], sp[1], sp[2], sp[3], sp[4], sp[5])

	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idxs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh

func _ready() -> void:
	_init_pools()

func _exit_tree() -> void:
	_wait_all_tasks()

func _init_pools() -> void:
	if _initialized:
		return
	_initialized = true
	ensure_shared_resources()
	for i in range(NEAR_POOL_SIZE):
		_near_pool.append(_create_pool_slot(true, i))
	for i in range(MID_POOL_SIZE):
		_mid_pool.append(_create_pool_slot(false, i))

func _create_pool_slot(is_near: bool, idx: int) -> GrassPoolSlot:
	var slot := GrassPoolSlot.new()
	slot.is_near = is_near

	var mat := ShaderMaterial.new()
	mat.shader = _grass_shader
	mat.set_shader_parameter("has_trail_tex", false)
	mat.set_shader_parameter("trail_tex", _neutral_trail_tex)
	mat.set_shader_parameter("enable_live_push", is_near)
	mat.set_shader_parameter("fade_start_dist", NEAR_DIST_M - 10.0 if is_near else MID_DIST_M - 20.0)
	mat.set_shader_parameter("fade_end_dist", NEAR_DIST_M + 4.0 if is_near else MID_DIST_M + 4.0)
	slot.mat = mat

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh_clump_lod0 if is_near else mesh_clump_lod1
	mm.instance_count = 0
	slot.mm = mm

	var mmi := MultiMeshInstance3D.new()
	mmi.name = ("GrassNear_%d" if is_near else "GrassMid_%d") % idx
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mmi.visible = false
	add_child(mmi)
	slot.mmi = mmi
	return slot

func setup_refs(ws: Node, bm: BiomeManagerClass, tm: GrassTrailClass) -> void:
	world_streamer_ref = ws
	biome_manager = bm
	trail_manager = tm
	_init_pools()

func set_runtime_refs(dn: Node, ws_weather: Node, pm: Node, pc: Node3D, veh: Node3D) -> void:
	day_night_ref = dn
	weather_ref = ws_weather
	perf_monitor_ref = pm
	player_ref = pc
	vehicle_ref = veh

func clear_all() -> void:
	_wait_all_tasks()
	for s in _near_pool:
		_release_slot(s)
	for s in _mid_pool:
		_release_slot(s)
	_active_near.clear()
	_active_mid.clear()
	_last_reconcile_pos = Vector3(1e9, 1e9, 1e9)

func _wait_all_tasks() -> void:
	for tid in _active_tasks.keys():
		WorkerThreadPool.wait_for_task_completion(tid)
	_active_tasks.clear()
	_pending_keys.clear()
	_completed_tasks.clear()

func _release_slot(slot: GrassPoolSlot) -> void:
	slot.tile_key = Vector4i(-1, -1, -1, -1)
	slot.instance_total = 0
	slot.has_trail_bound = false
	if slot.mat:
		slot.mat.set_shader_parameter("has_trail_tex", false)
		slot.mat.set_shader_parameter("trail_tex", _neutral_trail_tex)
	if slot.mm:
		slot.mm.instance_count = 0
		slot.mm.visible_instance_count = 0
	if slot.mmi:
		slot.mmi.visible = false

func get_active_tile_keys() -> Array:
	var out: Array = []
	for k in _active_near.keys():
		out.append(k)
	for k in _active_mid.keys():
		out.append(k)
	return out

func force_reconcile(focus_pos: Vector3, immediate: bool = false) -> void:
	_last_reconcile_pos = Vector3(1e9, 1e9, 1e9)
	_reconcile_tiles(focus_pos, immediate)

func update_frame(delta: float, focus_pos: Vector3, now_day: float, rain_mult: float) -> void:
	if not _initialized or biome_manager == null or trail_manager == null:
		return

	# 1. Adaptive FPS density guard tied to PerformanceMonitor rolling average
	_density_update_accum += delta
	if _density_update_accum >= 0.45:
		_density_update_accum = 0.0
		var target_r: float = 1.0
		var target_c: float = 1.0
		if perf_monitor_ref != null and perf_monitor_ref.has_method("get_grass_density_cap"):
			target_r = clampf(float(perf_monitor_ref.get_grass_density_cap()), 0.45, 1.0)
			target_c = lerpf(1.30, 1.0, (target_r - 0.45) / 0.55)
		elif perf_monitor_ref != null and perf_monitor_ref.has_method("get_rolling_avg_ms"):
			var avg_ms: float = float(perf_monitor_ref.get_rolling_avg_ms())
			if avg_ms > 18.2:
				target_r = 0.62
				target_c = 1.24
			elif avg_ms > 16.2:
				target_r = 0.80
				target_c = 1.12
		if absf(target_r - _density_ratio) > 0.01:
			_density_ratio = target_r
			_density_comp = target_c
			_apply_density_to_active_slots()

	# 2. Reconcile active Near/Mid tiles when focus moves > 7.5m
	if focus_pos.distance_squared_to(_last_reconcile_pos) > 7.5 * 7.5:
		_reconcile_tiles(focus_pos, false)

	# 3. Poll async tile build workers & commit <= 1 tile per frame
	_poll_and_commit_workers(now_day, rain_mult, 1)

	# 4. Update live push uniforms (player + car) on Near slots only
	_push_live_interactors()

	# 5. Update approximate sun direction every ~0.25s for blade translucency
	_sun_update_accum += delta
	if _sun_update_accum >= 0.25:
		_sun_update_accum = 0.0
		_push_sun_dir()

func _apply_density_to_active_slots() -> void:
	for s in _active_near.values():
		var sl := s as GrassPoolSlot
		if sl.instance_total > 0:
			sl.mm.visible_instance_count = maxi(1, int(round(float(sl.instance_total) * _density_ratio)))
			sl.mat.set_shader_parameter("density_compensation", _density_comp)
	for s in _active_mid.values():
		var sl := s as GrassPoolSlot
		if sl.instance_total > 0:
			sl.mm.visible_instance_count = maxi(1, int(round(float(sl.instance_total) * _density_ratio)))
			sl.mat.set_shader_parameter("density_compensation", _density_comp)

func _push_live_interactors() -> void:
	var p_pos := Vector3(0.0, -9999.0, 0.0)
	if player_ref != null and is_instance_valid(player_ref) and player_ref.visible:
		p_pos = player_ref.global_position
	var c_pos := Vector3(0.0, -9999.0, 0.0)
	var c_fwd := Vector3(0.0, 0.0, -1.0)
	var c_right := Vector3(1.0, 0.0, 0.0)
	if vehicle_ref != null and is_instance_valid(vehicle_ref):
		c_pos = vehicle_ref.global_position
		c_fwd = (-vehicle_ref.global_transform.basis.z).normalized()
		c_right = vehicle_ref.global_transform.basis.x.normalized()
	for s in _active_near.values():
		var sl := s as GrassPoolSlot
		sl.mat.set_shader_parameter("player_pos", p_pos)
		sl.mat.set_shader_parameter("car_pos", c_pos)
		sl.mat.set_shader_parameter("car_fwd", c_fwd)
		sl.mat.set_shader_parameter("car_right", c_right)

func _push_sun_dir() -> void:
	var sun_d := Vector3(0.45, 0.80, 0.35).normalized()
	if day_night_ref != null and "sun_light" in day_night_ref and day_night_ref.sun_light != null:
		sun_d = day_night_ref.sun_light.global_transform.basis.z.normalized()
	for s in _active_near.values():
		(s as GrassPoolSlot).mat.set_shader_parameter("sun_dir_approx", sun_d)
	for s in _active_mid.values():
		(s as GrassPoolSlot).mat.set_shader_parameter("sun_dir_approx", sun_d)

func _reconcile_tiles(focus_pos: Vector3, immediate: bool) -> void:
	_last_reconcile_pos = focus_pos
	var focus_dir: Vector3 = focus_pos.normalized()
	if focus_dir.is_zero_approx():
		return

	var cands: Array[Vector4i] = trail_manager._collect_candidate_tiles_for_sphere(focus_dir, MID_DIST_M + 12.0)
	var tile_span: float = 2.0 / float(FACE_TILES)
	var focus_r: float = focus_pos.length()
	var sort_anchor: Vector3 = focus_pos
	var vp: Viewport = get_viewport() if is_inside_tree() else null
	if vp != null:
		var cam: Camera3D = vp.get_camera_3d()
		if cam != null and is_instance_valid(cam):
			var cam_fwd_t: Vector3 = (-cam.global_transform.basis.z).slide(focus_dir)
			if cam_fwd_t.length_squared() > 0.04:
				sort_anchor = (focus_pos + cam_fwd_t.normalized() * 14.0).normalized() * focus_r

	var near_list: Array[Dictionary] = []
	var mid_list: Array[Dictionary] = []

	for tk in cands:
		var tx: int = tk.y * SUBTILES_PER_CHUNK + (tk.w / SUBTILES_PER_CHUNK)
		var ty: int = tk.z * SUBTILES_PER_CHUNK + (tk.w % SUBTILES_PER_CHUNK)
		var u_c: float = -1.0 + (float(tx) + 0.5) * tile_span
		var v_c: float = -1.0 + (float(ty) + 0.5) * tile_span
		var c_dir: Vector3 = PlanetDestructionClass.get_cube_point(tk.x, u_c, v_c).normalized()
		var est_pos: Vector3 = c_dir * focus_r
		var d_player: float = est_pos.distance_to(focus_pos)
		var d_sort: float = est_pos.distance_to(sort_anchor)
		if d_player < 26.0:
			d_sort -= 24.0 # Always keep the tile directly under the player in LOD0
		if d_player <= NEAR_DIST_M:
			near_list.append({"tk": tk, "d": d_sort})
		elif d_player <= MID_DIST_M:
			mid_list.append({"tk": tk, "d": d_sort})

	near_list.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))
	mid_list.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))

	var want_near: Dictionary = {}
	for i in range(mini(near_list.size(), NEAR_POOL_SIZE)):
		want_near[near_list[i]["tk"]] = true
	# Overflow tiles beyond NEAR_POOL_SIZE spill cleanly into mid_list (no missing tiles!)
	for i in range(NEAR_POOL_SIZE, near_list.size()):
		mid_list.append(near_list[i])
	mid_list.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))
	var want_mid: Dictionary = {}
	for i in range(mini(mid_list.size(), MID_POOL_SIZE)):
		var mk: Vector4i = mid_list[i]["tk"]
		if not want_near.has(mk):
			want_mid[mk] = true

	# Release slots no longer in Near/Mid sets
	for k in _active_near.keys().duplicate():
		if not want_near.has(k):
			_release_slot(_active_near[k])
			_active_near.erase(k)
	for k in _active_mid.keys().duplicate():
		if not want_mid.has(k):
			_release_slot(_active_mid[k])
			_active_mid.erase(k)

	# Queue missing Near tiles first (closest priority), then Mid tiles
	var now_day: float = float(day_night_ref.get_world_day()) if (day_night_ref != null and day_night_ref.has_method("get_world_day")) else 0.0
	var is_rain: bool = (weather_ref != null and int(weather_ref.get("current_weather")) == 1)
	var rain_mult: float = trail_manager.rain_growth_multiplier if is_rain else 1.0

	for i in range(mini(near_list.size(), NEAR_POOL_SIZE)):
		var ntk: Vector4i = near_list[i]["tk"]
		if not _active_near.has(ntk) and not _pending_keys.has(ntk):
			if immediate:
				var task_n := _make_build_task(ntk, true)
				task_n.run()
				_commit_task_result(task_n, now_day, rain_mult)
			elif _active_tasks.size() < 2:
				_enqueue_build_task(ntk, true)
	for i in range(mini(mid_list.size(), MID_POOL_SIZE)):
		var mtk: Vector4i = mid_list[i]["tk"]
		if not want_mid.has(mtk) or _active_mid.has(mtk) or _pending_keys.has(mtk):
			continue
		if immediate:
			var task_m := _make_build_task(mtk, false)
			task_m.run()
			_commit_task_result(task_m, now_day, rain_mult)
		elif _active_tasks.size() < 2:
			_enqueue_build_task(mtk, false)

func _make_build_task(tk: Vector4i, is_near: bool) -> GrassBuildTask:
	var task := GrassBuildTask.new()
	task.tile_key = tk
	task.is_near = is_near
	task.grid_res = NEAR_GRID_RES if is_near else MID_GRID_RES
	task.biome_mgr = biome_manager

	var basis: Dictionary = trail_manager.get_tile_tangent_basis(tk.x, tk.y, tk.z, tk.w / SUBTILES_PER_CHUNK, tk.w % SUBTILES_PER_CHUNK)
	task.tile_up = basis["up"]
	task.tile_tan_u = basis["tan_u"]
	task.tile_tan_v = basis["tan_v"]

	var camps: Array[Dictionary] = []
	if biome_manager != null and "looter_camps" in biome_manager:
		for cp in biome_manager.looter_camps:
			camps.append({
				"dir": cp["dir"],
				"min_dot": float(cp.get("min_dot", 0.99)),
				"clear_r": float(cp.get("clear_radius_m", 24.0)) - 2.0,
			})
	task.camp_list = camps

	# Reuse SubTileData & zone_mask_bytes snapshot from loaded TerrainChunk if available
	if world_streamer_ref != null and "loaded_chunks" in world_streamer_ref:
		var ch = world_streamer_ref.loaded_chunks.get(Vector3i(tk.x, tk.y, tk.z), null)
		if ch != null:
			var sx: int = tk.w / SUBTILES_PER_CHUNK
			var sy: int = tk.w % SUBTILES_PER_CHUNK
			var st = ch.subtiles.get(Vector2i(sx, sy), null)
			if st != null and st.base_ready:
				task.base_subs = st.base_subs
				task.base_dirs = st.base_dirs
				task.base_heights = st.base_heights
				task.base_colors = st.base_colors
				task.base_uvs2 = st.base_uvs2
			if ch.has_zone_mask and "zone_mask_bytes" in ch and ch.zone_mask_bytes.size() == ZONE_RES * ZONE_RES * 4:
				task.has_zone_mask = true
				task.zone_bytes = ch.zone_mask_bytes
				task.chunk_uv_min = ch.chunk_uv_min
				task.chunk_uv_span = ch.chunk_uv_span
		var dm = world_streamer_ref.get("destruction_manager")
		if dm != null and dm.has_method("get_subtile_snapshot"):
			var snap: Dictionary = dm.get_subtile_snapshot(tk.x, tk.y, tk.z, tk.w / SUBTILES_PER_CHUNK, tk.w % SUBTILES_PER_CHUNK)
			if bool(snap.get("has_height", false)):
				task.has_deform_heights = true
				task.deform_heights = snap["height_delta"]
	return task

func _enqueue_build_task(tk: Vector4i, is_near: bool) -> void:
	_pending_keys[tk] = true
	var task := _make_build_task(tk, is_near)
	var tid: int = WorkerThreadPool.add_task(task.run)
	_active_tasks[tid] = task

func _poll_and_commit_workers(now_day: float, rain_mult: float, max_commits: int) -> void:
	var done_ids: Array = []
	for tid in _active_tasks.keys():
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
			var t: GrassBuildTask = _active_tasks[tid]
			done_ids.append(tid)
			_pending_keys.erase(t.tile_key)
			_completed_tasks.append(t)
	for tid in done_ids:
		_active_tasks.erase(tid)

	var commits: int = 0
	while not _completed_tasks.is_empty() and commits < max_commits:
		var t: GrassBuildTask = _completed_tasks.pop_front()
		_commit_task_result(t, now_day, rain_mult)
		commits += 1

func _find_free_slot(is_near: bool) -> GrassPoolSlot:
	var pool: Array[GrassPoolSlot] = _near_pool if is_near else _mid_pool
	for s in pool:
		if s.tile_key.x == -1:
			return s
	return null

func _commit_task_result(task: GrassBuildTask, now_day: float, rain_mult: float) -> void:
	var active_map: Dictionary = _active_near if task.is_near else _active_mid
	if active_map.has(task.tile_key):
		return
	var slot: GrassPoolSlot = _find_free_slot(task.is_near)
	if slot == null:
		return
	slot.tile_key = task.tile_key
	slot.tile_center = task.out_center
	slot.instance_total = task.out_count
	slot.mat.set_shader_parameter("tile_tan_u", task.tile_tan_u)
	slot.mat.set_shader_parameter("tile_tan_v", task.tile_tan_v)
	slot.mat.set_shader_parameter("tile_up", task.tile_up)
	slot.mat.set_shader_parameter("density_compensation", _density_comp)

	if task.out_count > 0:
		slot.mm.instance_count = task.out_count
		slot.mm.buffer = task.out_buffer
		slot.mm.visible_instance_count = maxi(1, int(round(float(task.out_count) * _density_ratio)))
		slot.mm.custom_aabb = task.out_aabb
		slot.mmi.visible = true
	else:
		slot.mm.instance_count = 0
		slot.mm.visible_instance_count = 0
		slot.mmi.visible = false

	# Bind existing persistent trail texture immediately if tile already has trails!
	var sx: int = task.tile_key.w / SUBTILES_PER_CHUNK
	var sy: int = task.tile_key.w % SUBTILES_PER_CHUNK
	var rgba: PackedByteArray = trail_manager.get_tile_rgba(task.tile_key.x, task.tile_key.y, task.tile_key.z, sx, sy, now_day, rain_mult)
	if rgba.size() == GrassTrailClass.TEX_BYTE_LEN:
		_upload_slot_trail_bytes(slot, rgba)
	else:
		_clear_slot_trail_tex(slot)

	active_map[task.tile_key] = slot

func _upload_slot_trail_bytes(slot: GrassPoolSlot, rgba: PackedByteArray) -> void:
	if slot.trail_img == null:
		slot.trail_img = Image.create_from_data(GrassTrailClass.TEX_RES, GrassTrailClass.TEX_RES, false, Image.FORMAT_RGBA8, rgba)
		slot.trail_tex = ImageTexture.create_from_image(slot.trail_img)
	else:
		slot.trail_img.set_data(GrassTrailClass.TEX_RES, GrassTrailClass.TEX_RES, false, Image.FORMAT_RGBA8, rgba)
		slot.trail_tex.update(slot.trail_img)
	if not slot.has_trail_bound:
		slot.mat.set_shader_parameter("has_trail_tex", true)
		slot.mat.set_shader_parameter("trail_tex", slot.trail_tex)
		slot.has_trail_bound = true

func _clear_slot_trail_tex(slot: GrassPoolSlot) -> void:
	slot.has_trail_bound = false
	slot.mat.set_shader_parameter("has_trail_tex", false)
	slot.mat.set_shader_parameter("trail_tex", _neutral_trail_tex)

## Called by WorldStreamer when GrassTrailManager reports dirty/evicted trail textures.
func apply_trail_tex_update(tk: Vector4i, rgba: PackedByteArray) -> void:
	var s_near: GrassPoolSlot = _active_near.get(tk, null)
	if s_near != null:
		if rgba.size() == GrassTrailClass.TEX_BYTE_LEN:
			_upload_slot_trail_bytes(s_near, rgba)
		else:
			_clear_slot_trail_tex(s_near)
	var s_mid: GrassPoolSlot = _active_mid.get(tk, null)
	if s_mid != null:
		if rgba.size() == GrassTrailClass.TEX_BYTE_LEN:
			_upload_slot_trail_bytes(s_mid, rgba)
		else:
			_clear_slot_trail_tex(s_mid)
