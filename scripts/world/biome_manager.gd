class_name BiomeManager
extends RefCounted

## BiomeManager
## Procedural continuous spherical planet world generator (R = 3000m).
## Generates geologically coherent planetary topography across the Cube-Sphere globe:
## - Ocean basins, coastal shelves & sandy coves (WATER_LEVEL = 14.0m)
## - Domain-warped winding river valleys & shallow rocky fords
## - Emerald Rainforest rolling floodplains & tropical basins
## - Amber Canyon & Mesa Foothills with smooth terraced sandstone plateaus
## - Mount Boreas ridged multifractal alpine massifs & drivable mountain passes
## - Permafrost glacial ice shelves & arctic fjords
## - 16 canonical planetary landmarks with smooth quintic turnaround plazas

enum BiomeType {
	JUNGLE,
	FOOTHILLS,
	MOUNTAIN,
	GLACIER
}

const BIOME_NAMES: Dictionary = {
	BiomeType.JUNGLE: "Emerald Rainforest",
	BiomeType.FOOTHILLS: "Amber Ridge Foothills",
	BiomeType.MOUNTAIN: "Mount Boreas High Pass",
	BiomeType.GLACIER: "Permafrost Glacial Expanse"
}

const PLANET_RADIUS: float = 3000.0
const WATER_LEVEL: float = 14.0 # Radial elevation offset above PLANET_RADIUS
const PLANET_CENTER: Vector3 = Vector3.ZERO

# 16 Canonical Planetary Survey Landmarks & Relics distributed around the globe
const PLANET_LANDMARKS: Array[Dictionary] = [
	{
		"name": "Boreas Firewatch Lookout",
		"dir": Vector3(0.35, 0.75, -0.55),
		"radius_rad": 0.009,
		"blend_rad": 0.010,
		"elevation": 72.0
	},
	{
		"name": "Deep-Range Radar Observatory",
		"dir": Vector3(-0.55, 0.65, -0.52),
		"radius_rad": 0.010,
		"blend_rad": 0.011,
		"elevation": 74.0
	},
	{
		"name": "Overgrown Step Pyramid Ruins",
		"dir": Vector3(0.72, 0.08, 0.68),
		"radius_rad": 0.010,
		"blend_rad": 0.010,
		"elevation": 32.0
	},
	{
		"name": "Emerald Riverbank Grove",
		"dir": Vector3(0.48, 0.05, 0.87),
		"radius_rad": 0.009,
		"blend_rad": 0.009,
		"elevation": 18.0
	},
	{
		"name": "Crashed Bush Plane",
		"dir": Vector3(-0.62, 0.35, 0.69),
		"radius_rad": 0.009,
		"blend_rad": 0.009,
		"elevation": 38.0
	},
	{
		"name": "Ancient Sandstone Arch",
		"dir": Vector3(-0.85, 0.15, -0.49),
		"radius_rad": 0.009,
		"blend_rad": 0.010,
		"elevation": 35.0
	},
	{
		"name": "Hidden Pine Ridge Cabin",
		"dir": Vector3(0.68, 0.45, -0.57),
		"radius_rad": 0.008,
		"blend_rad": 0.009,
		"elevation": 55.0
	},
	{
		"name": "Chasm Rock Landbridge",
		"dir": Vector3(-0.25, 0.40, -0.87),
		"radius_rad": 0.008,
		"blend_rad": 0.009,
		"elevation": 42.0
	},
	{
		"name": "Alpine Summit Lodge",
		"dir": Vector3(0.42, 0.82, -0.38),
		"radius_rad": 0.009,
		"blend_rad": 0.010,
		"elevation": 86.0
	},
	{
		"name": "Amber Trading Outpost",
		"dir": Vector3(-0.75, 0.28, 0.58),
		"radius_rad": 0.009,
		"blend_rad": 0.009,
		"elevation": 36.0
	},
	{
		"name": "Atmospheric Scrubber Alpha",
		"dir": Vector3(0.58, 0.12, 0.80),
		"radius_rad": 0.010,
		"blend_rad": 0.010,
		"elevation": 24.0
	},
	{
		"name": "Collapsed Monorail Viaduct",
		"dir": Vector3(-0.68, 0.22, 0.70),
		"radius_rad": 0.010,
		"blend_rad": 0.010,
		"elevation": 34.0
	},
	{
		"name": "Flooded Seed Vault 07",
		"dir": Vector3(0.38, 0.04, 0.92),
		"radius_rad": 0.009,
		"blend_rad": 0.009,
		"elevation": 14.6
	},
	{
		"name": "Solar Collector Array",
		"dir": Vector3(-0.80, 0.32, -0.51),
		"radius_rad": 0.010,
		"blend_rad": 0.010,
		"elevation": 42.0
	},
	{
		"name": "Exodus Ark Launch Cradle",
		"dir": Vector3(-0.45, 0.78, -0.44),
		"radius_rad": 0.011,
		"blend_rad": 0.011,
		"elevation": 68.0
	},
	{
		"name": "Old World Highway Overpass",
		"dir": Vector3(0.20, 0.58, -0.78),
		"radius_rad": 0.010,
		"blend_rad": 0.010,
		"elevation": 52.0
	}
]

# FastNoiseLite 3D generators
var noise_base: FastNoiseLite
var noise_hills: FastNoiseLite
var noise_mountains: FastNoiseLite
var noise_mesa: FastNoiseLite
var noise_river: FastNoiseLite
var noise_river_warp: FastNoiseLite
var noise_details: FastNoiseLite
var noise_moisture: FastNoiseLite
var noise_temperature: FastNoiseLite

var world_seed: int = 42
var _scenic_start_dir_cache: Vector3 = Vector3.ZERO
var destruction_manager: RefCounted = null

func _init(seed_val: int = 42) -> void:
	world_seed = seed_val
	_setup_noises()

func set_destruction_manager(dm: RefCounted) -> void:
	destruction_manager = dm

func set_seed(new_seed: int) -> void:
	world_seed = new_seed
	_scenic_start_dir_cache = Vector3.ZERO
	_setup_noises()

func _setup_noises() -> void:
	# Continental landmasses vs ocean basins (wavelength ~ 2400m)
	noise_base = FastNoiseLite.new()
	noise_base.seed = world_seed
	noise_base.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_base.frequency = 0.00042
	noise_base.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_base.fractal_octaves = 3
	noise_base.fractal_gain = 0.45

	# Rolling scenic hills (smooth, wavelength ~ 680m, gentle drivable slopes)
	noise_hills = FastNoiseLite.new()
	noise_hills.seed = world_seed + 101
	noise_hills.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_hills.frequency = 0.00145
	noise_hills.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_hills.fractal_octaves = 3
	noise_hills.fractal_gain = 0.38

	# Ridged Multifractal Alpine Mountain Massifs (crisp ridges, broad saddles)
	noise_mountains = FastNoiseLite.new()
	noise_mountains.seed = world_seed + 202
	noise_mountains.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_mountains.frequency = 0.00088
	noise_mountains.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	noise_mountains.fractal_octaves = 3
	noise_mountains.fractal_lacunarity = 2.15
	noise_mountains.fractal_gain = 0.48

	# Terraced Sandstone Canyon & Mesa Noise
	noise_mesa = FastNoiseLite.new()
	noise_mesa.seed = world_seed + 255
	noise_mesa.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_mesa.frequency = 0.00120
	noise_mesa.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_mesa.fractal_octaves = 2
	noise_mesa.fractal_gain = 0.40

	# Winding River Channel & Warp
	noise_river = FastNoiseLite.new()
	noise_river.seed = world_seed + 333
	noise_river.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_river.frequency = 0.00058
	noise_river.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_river.fractal_octaves = 2
	noise_river.fractal_gain = 0.35

	noise_river_warp = FastNoiseLite.new()
	noise_river_warp.seed = world_seed + 377
	noise_river_warp.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_river_warp.frequency = 0.00050
	noise_river_warp.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_river_warp.fractal_octaves = 2

	# Subtle micro-relief
	noise_details = FastNoiseLite.new()
	noise_details.seed = world_seed + 303
	noise_details.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_details.frequency = 0.0055
	noise_details.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_details.fractal_octaves = 2
	noise_details.fractal_gain = 0.32

	# Global moisture / rainfall gradient
	noise_moisture = FastNoiseLite.new()
	noise_moisture.seed = world_seed + 404
	noise_moisture.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_moisture.frequency = 0.00040
	noise_moisture.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_moisture.fractal_octaves = 2

	# Temperature noise modifier
	noise_temperature = FastNoiseLite.new()
	noise_temperature.seed = world_seed + 505
	noise_temperature.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_temperature.frequency = 0.00035
	noise_temperature.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_temperature.fractal_octaves = 2

func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	var t: float = clampf((x - edge0) / maxf(0.0001, edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

func _smootherstep(edge0: float, edge1: float, x: float) -> float:
	var t: float = clampf((x - edge0) / maxf(0.0001, edge1 - edge0), 0.0, 1.0)
	return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)

## Evaluates continuous winding river channel factor in [0.0, 1.0] (1.0 = channel centerline)
func get_river_factor_3d(dir: Vector3) -> float:
	var unit_dir: Vector3 = dir.normalized()
	var p: Vector3 = unit_dir * PLANET_RADIUS
	var warp: float = noise_river_warp.get_noise_3dv(p) * 150.0
	var p_warped: Vector3 = p + Vector3(warp, -warp * 0.65, warp * 0.8)
	var r_band: float = absf(noise_river.get_noise_3dv(p_warped))
	var raw: float = clampf(1.0 - r_band / 0.068, 0.0, 1.0)
	return raw * raw * (3.0 - 2.0 * raw)

## Computes continuous radial ground elevation (in meters above PLANET_RADIUS)
## along unit sphere direction vector 'dir', including persistent terrain destruction.
func get_height_3d(dir: Vector3) -> float:
	var unit_dir: Vector3 = dir.normalized()
	var base_h: float = get_base_height_3d(unit_dir)
	if destruction_manager != null:
		return destruction_manager.apply_height_deformation(unit_dir, base_h)
	return base_h

## Computes pristine procedural geological ground elevation prior to destruction deltas.
func get_base_height_3d(dir: Vector3) -> float:
	var unit_dir: Vector3 = dir.normalized()
	var temp: float = get_temperature_3d(unit_dir)
	var moist: float = get_moisture_3d(unit_dir)
	var river_f: float = get_river_factor_3d(unit_dir)
	return _compute_base_height_with_climate(unit_dir, temp, moist, river_f)

## Fast single-pass terrain vertex query computing height, biome weights, river, and moisture once.
func sample_base_vertex_3d(dir: Vector3) -> Dictionary:
	var unit_dir: Vector3 = dir.normalized()
	var temp: float = get_temperature_3d(unit_dir)
	var moist: float = get_moisture_3d(unit_dir)
	var river_f: float = get_river_factor_3d(unit_dir)
	var bh: float = _compute_base_height_with_climate(unit_dir, temp, moist, river_f)
	var w: Dictionary = _compute_biome_weights_with_climate(unit_dir, bh, temp, moist, river_f)
	return {
		"base_height": bh,
		"weights": w,
		"river_factor": river_f,
		"moisture": moist,
	}

func _compute_base_height_with_climate(unit_dir: Vector3, temp: float, moist: float, river_f: float) -> float:
	var p: Vector3 = unit_dir * PLANET_RADIUS

	# 1. Continental landmasses & coastal shelves
	var base_n: float = noise_base.get_noise_3dv(p)
	# Ensure landmark regions remain supported on continental shelves
	var landmark_land_boost: float = 0.0
	for poi in PLANET_LANDMARKS:
		var p_dir: Vector3 = (poi["dir"] as Vector3).normalized()
		var ang: float = unit_dir.angle_to(p_dir)
		if ang < 0.06:
			landmark_land_boost = maxf(landmark_land_boost, 1.0 - _smoothstep(0.015, 0.06, ang))

	var eff_base_n: float = maxf(base_n, lerpf(base_n, 0.06, landmark_land_boost))
	var ocean_t: float = _smoothstep(-0.34, -0.02, eff_base_n)
	var cont_h: float = lerpf(-6.5, 19.5, ocean_t) + maxf(0.0, eff_base_n) * 18.0

	# 2. Rolling hills & scenic valleys (damped underwater)
	var hill_n: float = noise_hills.get_noise_3dv(p)
	var hill_h: float = pow(clampf(hill_n * 0.5 + 0.5, 0.0, 1.0), 1.25) * 18.0 * ocean_t

	# 3. Ridged Alpine Mountain Massifs (form cohesive ranges above continental interiors)
	var ridge_n: float = noise_mountains.get_noise_3dv(p)
	var ridge_val: float = pow(clampf(ridge_n * 0.5 + 0.5, 0.0, 1.0), 1.45)
	var mtn_latitude_boost: float = _smoothstep(0.18, 0.65, absf(unit_dir.y)) * 0.35
	var mtn_mask: float = clampf((eff_base_n * 1.45 + 0.15 + mtn_latitude_boost) * ocean_t, 0.0, 1.0)
	var mtn_h: float = ridge_val * 72.0 * mtn_mask

	# 4. Terraced Sandstone Mesas & Canyon Benches (strongest in arid warm Foothills)
	var arid_mask: float = clampf((-moist + 0.10) * 1.35, 0.0, 1.0) * clampf((temp + 0.35) * 1.4, 0.0, 1.0) * ocean_t
	var mesa_n: float = clampf(noise_mesa.get_noise_3dv(p) * 0.5 + 0.5, 0.0, 1.0)
	var mesa_steps: float = 3.0
	var mesa_scaled: float = mesa_n * mesa_steps
	var mesa_idx: float = floorf(mesa_scaled)
	var mesa_frac: float = mesa_scaled - mesa_idx
	var mesa_smooth: float = (mesa_idx + _smoothstep(0.22, 0.78, mesa_frac)) / mesa_steps
	var mesa_h: float = mesa_smooth * 17.5 * arid_mask

	# 5. Micro undulation
	var detail: float = noise_details.get_noise_3dv(p) * (1.8 * ocean_t + 0.4)

	var raw_h: float = cont_h + hill_h + mtn_h + mesa_h + detail

	# 6. Glacial Polar Ice Shelves (stepped tabular ice cliffs meeting Arctic fjords)
	var cold_mask: float = _smoothstep(-0.20, -0.58, temp)
	if cold_mask > 0.01 and eff_base_n > -0.22:
		var shelf_t: float = _smoothstep(-0.22, -0.05, eff_base_n) * cold_mask
		var shelf_floor: float = WATER_LEVEL + 5.0 + mesa_smooth * 4.5
		raw_h = maxf(raw_h, lerpf(raw_h, shelf_floor, shelf_t * 0.85))

	# 7. Domain-Warped Winding River & Gorge Carving (only across lowlands & mid valleys)
	if river_f > 0.01:
		var valley_mask: float = _smoothstep(0.25, 0.78, ocean_t) * (1.0 - _smoothstep(44.0, 66.0, raw_h))
		var target_bed: float = lerpf(WATER_LEVEL - 1.55, raw_h - 11.5, _smoothstep(24.0, 36.0, raw_h))
		raw_h = lerpf(raw_h, minf(raw_h, target_bed), river_f * valley_mask * (1.0 - landmark_land_boost * 0.85))

	# 8. Planetary Landmark Turnaround Plazas (quintic smootherstep, wide drivable approaches)
	for poi in PLANET_LANDMARKS:
		var p_dir: Vector3 = (poi["dir"] as Vector3).normalized()
		var ang: float = unit_dir.angle_to(p_dir)
		var inner_r: float = poi["radius_rad"]
		var blend_w: float = poi["blend_rad"] * 1.45
		if ang < (inner_r + blend_w):
			var st: float = 1.0
			if ang > inner_r:
				st = 1.0 - _smootherstep(inner_r, inner_r + blend_w, ang)
			var target_elev: float = poi["elevation"]
			raw_h = lerpf(raw_h, target_elev, st)
			break

	return raw_h

## Returns absolute 3D surface position on the globe for a given unit direction
func get_planet_surface_pos(dir: Vector3) -> Vector3:
	var unit_dir: Vector3 = dir.normalized()
	return unit_dir * (PLANET_RADIUS + get_height_3d(unit_dir))

## Continuous surface normal on the globe
func get_normal_3d(dir: Vector3, step_ang: float = 0.0008) -> Vector3:
	var unit_dir: Vector3 = dir.normalized()
	var perp1: Vector3 = Vector3(-unit_dir.z, 0, unit_dir.x).normalized()
	if absf(unit_dir.y) > 0.92:
		perp1 = Vector3(1, 0, 0)
	var perp2: Vector3 = unit_dir.cross(perp1).normalized()

	var p_c: Vector3 = get_planet_surface_pos(unit_dir)
	var p_1: Vector3 = get_planet_surface_pos((unit_dir + perp1 * step_ang).normalized())
	var p_2: Vector3 = get_planet_surface_pos((unit_dir + perp2 * step_ang).normalized())

	var norm: Vector3 = (p_1 - p_c).cross(p_2 - p_c).normalized()
	if norm.dot(unit_dir) < 0.0:
		norm = -norm
	return norm

## Backward-compatibility helper: maps (x, z) to globe elevation
func get_height(x: float, z: float) -> float:
	var r2d_sq: float = x * x + z * z
	var y: float = sqrt(maxf(0.0, PLANET_RADIUS * PLANET_RADIUS - r2d_sq))
	var dir: Vector3 = Vector3(x, y, z).normalized()
	return get_height_3d(dir)

## Backward-compatibility helper: maps (x, z) to globe normal
func get_normal(x: float, z: float, _step: float = 1.0) -> Vector3:
	var r2d_sq: float = x * x + z * z
	var y: float = sqrt(maxf(0.0, PLANET_RADIUS * PLANET_RADIUS - r2d_sq))
	var dir: Vector3 = Vector3(x, y, z).normalized()
	return get_normal_3d(dir)

## Temperature at unit direction 'dir': -1.0 (Glacier) to 1.0 (Tropical Jungle)
## Incorporates latitude, planetary arctic sector tilt, and climate noise.
func get_temperature_3d(dir: Vector3) -> float:
	var unit_dir: Vector3 = dir.normalized()
	var p: Vector3 = unit_dir * PLANET_RADIUS
	var lat_abs: float = absf(unit_dir.y)
	var noise_val: float = noise_temperature.get_noise_3dv(p)
	var lat_factor: float = 1.0 - 2.0 * lat_abs
	# Northwestern arctic chill aligns with Radar Observatory & Exodus Cradle
	var nw_arctic: float = clampf(-unit_dir.x + 0.10, 0.0, 1.0) * clampf(-unit_dir.z + 0.10, 0.0, 1.0) * _smoothstep(0.24, 0.58, unit_dir.y) * 0.85
	# Boreas northern mountain corridor keeps temperate alpine character until very high latitude
	var boreas_warmth: float = clampf(unit_dir.x, 0.0, 1.0) * _smoothstep(0.35, 0.78, unit_dir.y) * 0.25
	return clampf(lat_factor * 0.86 + noise_val * 0.28 - nw_arctic + boreas_warmth, -1.0, 1.0)

## Moisture at unit direction 'dir': -1.0 (Arid Canyon) to 1.0 (Lush Rainforest)
func get_moisture_3d(dir: Vector3) -> float:
	var unit_dir: Vector3 = dir.normalized()
	var p: Vector3 = unit_dir * PLANET_RADIUS
	var noise_val: float = noise_moisture.get_noise_3dv(p)
	# Planetary tropical monsoon belt (eastern-southern lowlands humid, western foothills drier)
	var tropic_band: float = 1.0 - _smoothstep(0.35, 0.78, absf(unit_dir.y))
	var east_humid: float = unit_dir.x * 0.50 * tropic_band
	var se_monsoon: float = clampf(unit_dir.x + 0.15, 0.0, 1.0) * clampf(unit_dir.z, 0.0, 1.0) * tropic_band * 0.65
	return clampf(noise_val * 1.05 + east_humid + se_monsoon, -1.0, 1.0)

## Compatibility getters
func get_temperature(x: float, z: float) -> float:
	var r2d_sq: float = x * x + z * z
	var y: float = sqrt(maxf(0.0, PLANET_RADIUS * PLANET_RADIUS - r2d_sq))
	return get_temperature_3d(Vector3(x, y, z))

func get_moisture(x: float, z: float) -> float:
	var r2d_sq: float = x * x + z * z
	var y: float = sqrt(maxf(0.0, PLANET_RADIUS * PLANET_RADIUS - r2d_sq))
	return get_moisture_3d(Vector3(x, y, z))

## Determines exact BiomeType and smooth blend weights along unit direction 'dir'
func get_biome_weights_3d(dir: Vector3, height_override: float = -9999.0) -> Dictionary:
	var unit_dir: Vector3 = dir.normalized()
	var temp: float = get_temperature_3d(unit_dir)
	var moist: float = get_moisture_3d(unit_dir)
	var river_f: float = get_river_factor_3d(unit_dir)
	var h: float = height_override if height_override > -9900.0 else get_height_3d(unit_dir)
	return _compute_biome_weights_with_climate(unit_dir, h, temp, moist, river_f)

func _compute_biome_weights_with_climate(_unit_dir: Vector3, h: float, temp: float, moist: float, river_f: float) -> Dictionary:
	# Glacier weight: polar cold (< -0.08) or frigid high peaks (> 68m & cool)
	var glacier_w: float = clampf((-temp - 0.06) * 1.75, 0.0, 1.0)
	if h > 70.0 and temp < 0.02:
		glacier_w = maxf(glacier_w, clampf((h - 70.0) / 14.0, 0.0, 1.0))

	# Mountain weight: rises smoothly above 39m elevation (damped in polar glacier zones)
	var mtn_w: float = clampf((h - 39.0) / 18.0, 0.0, 1.0) * (1.0 - glacier_w * 0.90)

	# Jungle weight: warm temperatures & humid river/lowland basins
	var eff_moist: float = clampf(moist + river_f * 0.42, -1.0, 1.0)
	var jungle_w: float = clampf((temp + 0.12) * 1.45, 0.0, 1.0) * clampf((eff_moist + 0.22) * 1.38, 0.0, 1.0) * (1.0 - mtn_w * 0.78) * (1.0 - glacier_w)

	# Foothills / Savanna / Amber Sandstone Canyon fills remaining warm-dry & mid-valley space
	var remaining: float = maxf(0.0, 1.0 - (mtn_w + glacier_w + jungle_w))
	var foothills_w: float = remaining

	# Normalize weights to sum to 1.0
	var sum: float = jungle_w + mtn_w + glacier_w + foothills_w
	if sum > 0.0001:
		jungle_w /= sum
		mtn_w /= sum
		glacier_w /= sum
		foothills_w /= sum
	else:
		foothills_w = 1.0

	return {
		"jungle": jungle_w,
		"mountain": mtn_w,
		"glacier": glacier_w,
		"foothills": foothills_w
	}

## Backward-compatibility wrapper for get_biome_weights
func get_biome_weights(x: float, z: float, height_override: float = -9999.0) -> Dictionary:
	var r2d_sq: float = x * x + z * z
	var y: float = sqrt(maxf(0.0, PLANET_RADIUS * PLANET_RADIUS - r2d_sq))
	return get_biome_weights_3d(Vector3(x, y, z), height_override)

## Returns the predominant BiomeType at unit direction 'dir'
func get_primary_biome_3d(dir: Vector3, height_override: float = -9999.0) -> BiomeType:
	var w: Dictionary = get_biome_weights_3d(dir, height_override)
	var max_w: float = w["jungle"]
	var primary: BiomeType = BiomeType.JUNGLE

	if w["mountain"] > max_w:
		max_w = w["mountain"]
		primary = BiomeType.MOUNTAIN
	if w["glacier"] > max_w:
		max_w = w["glacier"]
		primary = BiomeType.GLACIER
	if w["foothills"] > max_w:
		max_w = w["foothills"]
		primary = BiomeType.FOOTHILLS

	return primary

func get_primary_biome(x: float, z: float, height_override: float = -9999.0) -> BiomeType:
	var r2d_sq: float = x * x + z * z
	var y: float = sqrt(maxf(0.0, PLANET_RADIUS * PLANET_RADIUS - r2d_sq))
	return get_primary_biome_3d(Vector3(x, y, z), height_override)

## Descriptive geological sub-biome label for HUD & telemetry
func get_sub_biome_name_3d(dir: Vector3, h: float, weights: Dictionary, river_f: float) -> String:
	if h < WATER_LEVEL - 2.5:
		return "Deep Ocean Trench"
	if h < WATER_LEVEL + 0.1:
		return "Coastal Lagoon Shallows"
	if river_f > 0.35 and h < WATER_LEVEL + 4.5:
		return "Riverbank Ford & Basin"
	if h < WATER_LEVEL + 2.4:
		if weights["glacier"] > 0.4:
			return "Glacial Fjord Shoreline"
		elif weights["jungle"] > 0.4:
			return "Emerald Cove Beach"
		return "Sandy Coastal Shelf"

	if weights["glacier"] >= weights["mountain"] and weights["glacier"] >= weights["jungle"] and weights["glacier"] >= weights["foothills"]:
		return "Permafrost Ice Shelf" if h < 38.0 else "Glacial Summit Cap"
	if weights["mountain"] >= weights["jungle"] and weights["mountain"] >= weights["foothills"]:
		return "Mount Boreas Snowfield" if h > 62.0 else "Alpine Granite Ridge"
	if weights["jungle"] >= weights["foothills"]:
		return "Rainforest River Valley" if river_f > 0.15 else "Emerald Canopy Highlands"
	var moist: float = get_moisture_3d(dir)
	return "Amber Sandstone Mesa" if moist < -0.15 else "Savanna Foothill Meadow"

## Full biome summary query
func get_biome_info_3d(dir: Vector3, height_override: float = -9999.0) -> Dictionary:
	var unit_dir: Vector3 = dir.normalized()
	var h: float = height_override if height_override > -9900.0 else get_height_3d(unit_dir)
	var weights: Dictionary = get_biome_weights_3d(unit_dir, h)
	var river_f: float = get_river_factor_3d(unit_dir)
	var max_w: float = weights["jungle"]
	var primary: BiomeType = BiomeType.JUNGLE
	if weights["mountain"] > max_w:
		max_w = weights["mountain"]
		primary = BiomeType.MOUNTAIN
	if weights["glacier"] > max_w:
		max_w = weights["glacier"]
		primary = BiomeType.GLACIER
	if weights["foothills"] > max_w:
		max_w = weights["foothills"]
		primary = BiomeType.FOOTHILLS

	return {
		"type": primary,
		"name": BIOME_NAMES[primary],
		"sub_name": get_sub_biome_name_3d(unit_dir, h, weights, river_f),
		"elevation": h,
		"river_factor": river_f,
		"temperature": get_temperature_3d(unit_dir),
		"moisture": get_moisture_3d(unit_dir),
		"weights": weights,
		"on_trail": false,
		"track_info": {}
	}

func get_biome_info(x: float, z: float, height_override: float = -9999.0) -> Dictionary:
	var r2d_sq: float = x * x + z * z
	var y: float = sqrt(maxf(0.0, PLANET_RADIUS * PLANET_RADIUS - r2d_sq))
	return get_biome_info_3d(Vector3(x, y, z), height_override)

## Query if position is inside water body
func is_in_water(pos: Vector3) -> bool:
	var dist: float = (pos - PLANET_CENTER).length()
	return dist < (PLANET_RADIUS + WATER_LEVEL)

## Query water depth at 3D position
func get_water_depth_at(pos: Vector3) -> float:
	var dist: float = (pos - PLANET_CENTER).length()
	var water_r: float = PLANET_RADIUS + WATER_LEVEL
	if dist < water_r:
		return water_r - dist
	return 0.0

## Finds a gentle, scenic rainforest valley/coastal-overlook start location on dry land
func get_scenic_start_location() -> Vector3:
	if _scenic_start_dir_cache == Vector3.ZERO:
		var base_dir: Vector3 = Vector3(0.76, -0.04, 0.64).normalized()
		var best_dir: Vector3 = base_dir
		var best_score: float = -9999.0
		var perp1: Vector3 = Vector3(-base_dir.z, 0.0, base_dir.x).normalized()
		var perp2: Vector3 = base_dir.cross(perp1).normalized()

		# Search across nearby rainforest rings (up to ~650m) for gentle dry rise overlooking water
		for ring in range(0, 16):
			var ang_r: float = float(ring) * 0.014
			var steps: int = 1 if ring == 0 else 16
			for s in range(steps):
				var theta: float = (float(s) / float(steps)) * TAU
				var cand: Vector3 = (base_dir + (perp1 * cos(theta) + perp2 * sin(theta)) * ang_r).normalized()
				var h: float = get_height_3d(cand)
				if h < WATER_LEVEL + 3.0 or h > WATER_LEVEL + 16.0:
					continue
				var n: Vector3 = get_normal_3d(cand)
				var flat_dot: float = n.dot(cand)
				if flat_dot < 0.955:
					continue
				var w: Dictionary = get_biome_weights_3d(cand, h)
				if w["jungle"] < 0.45:
					continue
				var rf: float = get_river_factor_3d(cand)
				# Check if water is visible within ~90m ahead for a scenic overlook
				var water_vista: float = 0.0
				for k in range(4):
					var probe_dir: Vector3 = (cand + (perp1 * cos(float(k) * PI * 0.5) + perp2 * sin(float(k) * PI * 0.5)) * 0.025).normalized()
					if get_height_3d(probe_dir) < WATER_LEVEL + 0.5:
						water_vista = 1.5
						break
				var score: float = w["jungle"] * 3.0 + flat_dot * 2.0 + rf * 1.2 + water_vista - float(ring) * 0.05
				if score > best_score:
					best_score = score
					best_dir = cand
		_scenic_start_dir_cache = best_dir

	return get_planet_surface_pos(_scenic_start_dir_cache) + _scenic_start_dir_cache * 1.6

func get_scenic_start_rotation() -> Basis:
	if _scenic_start_dir_cache == Vector3.ZERO:
		get_scenic_start_location()
	var start_dir: Vector3 = _scenic_start_dir_cache
	var ground_norm: Vector3 = get_normal_3d(start_dir)
	var tangent_fwd: Vector3 = (Vector3(0, 1, 0) - ground_norm * Vector3(0, 1, 0).dot(ground_norm)).normalized()
	return Basis.looking_at(tangent_fwd, ground_norm)
