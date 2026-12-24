class_name EcosystemSpatialHash
extends RefCounted

## EcosystemSpatialHash
## Cube-face 6 x 32 x 32 spatial hash for O(1) spherical neighborhood queries.
## Matches RoadNetwork's cube-face projection convention (~95m cell edge on R=3000m).

const HASH_N: int = 32
const TOTAL_CELLS: int = 6 * HASH_N * HASH_N
const PLANET_RADIUS: float = 3000.0

var _buckets: Array = [] # Array[PackedInt32Array]
var _entity_cell: Dictionary = {} # entity_id -> cell_idx
var _entity_dir: Dictionary = {}  # entity_id -> Vector3 (unit)

func _init() -> void:
	_buckets.resize(TOTAL_CELLS)
	for i in range(TOTAL_CELLS):
		_buckets[i] = PackedInt32Array()

func clear() -> void:
	for i in range(TOTAL_CELLS):
		var b: PackedInt32Array = _buckets[i]
		if not b.is_empty():
			_buckets[i] = PackedInt32Array()
	_entity_cell.clear()
	_entity_dir.clear()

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

static func cube_point_dir(f_idx: int, u: float, v: float) -> Vector3:
	var p: Vector3
	match f_idx:
		0: p = Vector3(u, v, 1.0)
		1: p = Vector3(-u, v, -1.0)
		2: p = Vector3(1.0, v, -u)
		3: p = Vector3(-1.0, v, u)
		4: p = Vector3(u, 1.0, -v)
		_: p = Vector3(u, -1.0, v)
	return p.normalized()

static func _cell_index(f_idx: int, ix: int, iy: int) -> int:
	return (f_idx * HASH_N + iy) * HASH_N + ix

static func dir_to_cell_index(d: Vector3) -> int:
	var fuv: Vector3 = dir_to_face_uv_vec(d)
	var f_idx: int = int(fuv.x)
	var ix: int = clampi(int(floor((fuv.y * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
	var iy: int = clampi(int(floor((fuv.z * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
	return _cell_index(f_idx, ix, iy)

func insert(entity_id: int, unit_dir: Vector3) -> void:
	var u: Vector3 = unit_dir.normalized()
	var cidx: int = dir_to_cell_index(u)
	if _entity_cell.has(entity_id):
		var old_c: int = int(_entity_cell[entity_id])
		if old_c == cidx:
			_entity_dir[entity_id] = u
			return
		_remove_from_bucket(old_c, entity_id)
	var b: PackedInt32Array = _buckets[cidx]
	b.append(entity_id)
	_buckets[cidx] = b
	_entity_cell[entity_id] = cidx
	_entity_dir[entity_id] = u

func move(entity_id: int, new_dir: Vector3) -> void:
	insert(entity_id, new_dir)

func remove(entity_id: int) -> void:
	if not _entity_cell.has(entity_id):
		return
	var old_c: int = int(_entity_cell[entity_id])
	_remove_from_bucket(old_c, entity_id)
	_entity_cell.erase(entity_id)
	_entity_dir.erase(entity_id)

func _remove_from_bucket(cidx: int, entity_id: int) -> void:
	var b: PackedInt32Array = _buckets[cidx]
	var n: int = b.size()
	for i in range(n):
		if b[i] == entity_id:
			if i != n - 1:
				b[i] = b[n - 1]
			b.resize(n - 1)
			_buckets[cidx] = b
			return

## Queries all entity_ids within spherical surface distance radius_m of center_dir.
## Correctly handles cube-face seams by sampling tangent ring points around the query disk.
func query_radius(center_dir: Vector3, radius_m: float, out_ids: PackedInt32Array, planet_r: float = PLANET_RADIUS) -> PackedInt32Array:
	out_ids.clear()
	var c: Vector3 = center_dir.normalized()
	var ang_rad: float = clampf(radius_m / maxf(planet_r, 1.0), 0.0, PI * 0.5)
	var min_dot: float = cos(ang_rad)

	# Collect unique cells covering the tangent disk across cube seams
	var seen_cells: Dictionary = {}
	var step_m: float = 85.0
	var max_rings: int = clampi(int(ceil(radius_m / step_m)), 1, 8)
	var arb: Vector3 = Vector3.FORWARD if absf(c.z) < 0.9 else Vector3.RIGHT
	var t1: Vector3 = arb.slide(c).normalized()
	var t2: Vector3 = c.cross(t1).normalized()

	var c_cell: int = dir_to_cell_index(c)
	seen_cells[c_cell] = true

	# Sample cube-face bounding grid on center's face plus seam-crossing ring samples
	var samples_per_ring: int = 8
	for r_i in range(1, max_rings + 1):
		var rm: float = minf(radius_m * 1.15, float(r_i) * step_m)
		var ring_ang: float = rm / maxf(planet_r, 1.0)
		var s_ang: float = sin(ring_ang)
		var c_ang: float = cos(ring_ang)
		var n_pts: int = samples_per_ring * r_i
		for k in range(n_pts):
			var a: float = (float(k) / float(n_pts)) * TAU
			var sample_dir: Vector3 = (c * c_ang + (t1 * cos(a) + t2 * sin(a)) * s_ang).normalized()
			seen_cells[dir_to_cell_index(sample_dir)] = true

	# Also sweep center face neighborhood explicitly for small radii to guarantee zero missed corners
	if radius_m <= 280.0:
		var fuv: Vector3 = dir_to_face_uv_vec(c)
		var f_idx: int = int(fuv.x)
		var cx: int = clampi(int(floor((fuv.y * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
		var cy: int = clampi(int(floor((fuv.z * 0.5 + 0.5) * float(HASH_N))), 0, HASH_N - 1)
		var span: int = clampi(int(ceil(radius_m / 92.0)) + 1, 1, 4)
		for dy in range(-span, span + 1):
			var ny: int = cy + dy
			if ny < 0 or ny >= HASH_N:
				continue
			for dx in range(-span, span + 1):
				var nx: int = cx + dx
				if nx < 0 or nx >= HASH_N:
					continue
				seen_cells[_cell_index(f_idx, nx, ny)] = true

	for cell_key in seen_cells.keys():
		var b: PackedInt32Array = _buckets[int(cell_key)]
		for eid in b:
			var ed: Vector3 = _entity_dir.get(eid, Vector3.ZERO)
			if c.dot(ed) >= min_dot:
				out_ids.append(eid)
	return out_ids

func size() -> int:
	return _entity_cell.size()
