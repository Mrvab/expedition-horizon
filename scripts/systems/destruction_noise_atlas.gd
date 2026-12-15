class_name DestructionNoiseAtlas
extends RefCounted

## DestructionNoiseAtlas
## Generates and caches a single tileable 128x128 RGBA8 procedural detail texture
## at startup so building/prop destruction shaders can evaluate Voronoi crack edges,
## blast scorch, and biome patina in O(1) single texture lookup instead of expensive
## per-pixel 27-tap 3D loops on integrated GPUs (Intel Iris Xe).
##
## Channel layout:
##   R = Seamless tileable Voronoi edge crack distance (inverted: 1.0 on crack line)
##   G = Multi-octave scorch / soot FBM
##   B = Biome weathering blotch (moss / dust / frost)
##   A = High-frequency surface micro-grit

const TEX_SIZE: int = 128
static var _cached_tex: ImageTexture = null

static func release_cached_resources() -> void:
	_cached_tex = null

static func get_texture() -> ImageTexture:
	if _cached_tex != null:
		return _cached_tex

	var img := Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	var cells: int = 8
	var pts: Array[Vector2] = []
	pts.resize(cells * cells)

	# Deterministic jittered Worley feature points on toroidal [0..cells)^2 domain
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261208
	for cy in range(cells):
		for cx in range(cells):
			pts[cy * cells + cx] = Vector2(
				float(cx) + rng.randf_range(0.14, 0.86),
				float(cy) + rng.randf_range(0.14, 0.86)
			)

	var inv_size: float = 1.0 / float(TEX_SIZE)
	for y in range(TEX_SIZE):
		var v: float = float(y) * inv_size
		var gy: float = v * float(cells)
		var base_cy: int = int(floor(gy))
		for x in range(TEX_SIZE):
			var u: float = float(x) * inv_size
			var gx: float = u * float(cells)
			var base_cx: int = int(floor(gx))

			var d1: float = 99.0
			var d2: float = 99.0
			for oy in range(-1, 2):
				var ncy: int = posmod(base_cy + oy, cells)
				var wrap_y: float = float(base_cy + oy - ncy)
				for ox in range(-1, 2):
					var ncx: int = posmod(base_cx + ox, cells)
					var wrap_x: float = float(base_cx + ox - ncx)
					var fp: Vector2 = pts[ncy * cells + ncx] + Vector2(wrap_x, wrap_y)
					var d_sq: float = Vector2(gx - fp.x, gy - fp.y).length_squared()
					if d_sq < d1:
						d2 = d1
						d1 = d_sq
					elif d_sq < d2:
						d2 = d_sq

			var edge_dist: float = sqrt(d2) - sqrt(d1)
			var crack_val: float = clampf(1.0 - edge_dist * 2.1, 0.0, 1.0)
			var soot: float = _tileable_fbm(u * 4.0, v * 4.0, 4)
			var patina: float = _tileable_fbm(u * 3.0 + 0.37, v * 3.0 + 0.71, 3)
			var grit: float = _hash2(u * 32.0, v * 32.0, 32)
			img.set_pixel(x, y, Color(crack_val, soot, patina, grit))

	img.generate_mipmaps()
	_cached_tex = ImageTexture.create_from_image(img)
	return _cached_tex

static func _hash2(px: float, py: float, period: int) -> float:
	var ix: int = posmod(int(floor(px)), period)
	var iy: int = posmod(int(floor(py)), period)
	var h: int = (ix * 374761393 + iy * 668265263) ^ 0x5bf03635
	h = (h ^ (h >> 13)) * 1274126177
	return float((h ^ (h >> 16)) & 0xFFFF) / 65535.0

static func _value_noise(px: float, py: float, period: int) -> float:
	var fx: float = px - floor(px)
	var fy: float = py - floor(py)
	var sx: float = fx * fx * (3.0 - 2.0 * fx)
	var sy: float = fy * fy * (3.0 - 2.0 * fy)
	var n00: float = _hash2(px, py, period)
	var n10: float = _hash2(px + 1.0, py, period)
	var n01: float = _hash2(px, py + 1.0, period)
	var n11: float = _hash2(px + 1.0, py + 1.0, period)
	return lerpf(lerpf(n00, n10, sx), lerpf(n01, n11, sx), sy)

static func _tileable_fbm(u: float, v: float, base_period: int) -> float:
	var n1: float = _value_noise(u, v, base_period) * 0.58
	var n2: float = _value_noise(u * 2.0, v * 2.0, base_period * 2) * 0.28
	var n3: float = _value_noise(u * 4.0, v * 4.0, base_period * 4) * 0.14
	return clampf(n1 + n2 + n3, 0.0, 1.0)
