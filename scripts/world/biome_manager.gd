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

const SettlementLayoutClass = preload("res://scripts/world/settlement_layout.gd")
const RoadNetworkClass = preload("res://scripts/world/road_network.gd")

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

const SETTLEMENT_SPECS: Array[Dictionary] = [
	{"id": "jungle_village_0", "name": "Riverbend Stilt Village", "kind": "village", "biome": BiomeType.JUNGLE, "biome_key": "jungle", "near_spawn": true},
	{"id": "jungle_city_0", "name": "Verdant Harbor District", "kind": "city", "biome": BiomeType.JUNGLE, "biome_key": "jungle", "near_spawn": false},
	{"id": "jungle_village_1", "name": "Emerald Palm Hamlet", "kind": "village", "biome": BiomeType.JUNGLE, "biome_key": "jungle", "near_spawn": false},
	{"id": "foothills_city_0", "name": "Sunstone Crossing", "kind": "city", "biome": BiomeType.FOOTHILLS, "biome_key": "foothills", "near_spawn": false},
	{"id": "foothills_village_0", "name": "Canyon Dust Settlement", "kind": "village", "biome": BiomeType.FOOTHILLS, "biome_key": "foothills", "near_spawn": false},
	{"id": "foothills_village_1", "name": "Drywash Homestead", "kind": "village", "biome": BiomeType.FOOTHILLS, "biome_key": "foothills", "near_spawn": false},
	{"id": "mountain_city_0", "name": "Boreas Alpine Township", "kind": "city", "biome": BiomeType.MOUNTAIN, "biome_key": "mountain", "near_spawn": false},
	{"id": "mountain_village_0", "name": "Timberline Logging Camp", "kind": "village", "biome": BiomeType.MOUNTAIN, "biome_key": "mountain", "near_spawn": false},
	{"id": "mountain_village_1", "name": "Pinecrest Chalet Hamlet", "kind": "village", "biome": BiomeType.MOUNTAIN, "biome_key": "mountain", "near_spawn": false},
	{"id": "glacier_city_0", "name": "Cryo-Station Borealis", "kind": "city", "biome": BiomeType.GLACIER, "biome_key": "glacier", "near_spawn": false},
	{"id": "glacier_village_0", "name": "Ice-Shelf Outpost", "kind": "village", "biome": BiomeType.GLACIER, "biome_key": "glacier", "near_spawn": false},
	{"id": "glacier_village_1", "name": "Frostpoint Research Camp", "kind": "village", "biome": BiomeType.GLACIER, "biome_key": "glacier", "near_spawn": false}
]

const LOOTER_CAMP_SPECS: Array[Dictionary] = [
	{"id": "jungle_camp_0", "name": "Redblade Canopy Camp", "biome": BiomeType.JUNGLE, "biome_key": "jungle", "near_player": true},
	{"id": "jungle_camp_1", "name": "Mirewatch Bandit Outpost", "biome": BiomeType.JUNGLE, "biome_key": "jungle", "near_player": false},
	{"id": "jungle_camp_2", "name": "Vinefang River Camp", "biome": BiomeType.JUNGLE, "biome_key": "jungle", "near_player": false},
	{"id": "jungle_camp_3", "name": "Emerald Hollow Raiders", "biome": BiomeType.JUNGLE, "biome_key": "jungle", "near_player": false},
	{"id": "foothills_camp_0", "name": "Dustdevils Scrap Stockade", "biome": BiomeType.FOOTHILLS, "biome_key": "foothills", "near_player": false, "prefer_desert": true},
	{"id": "foothills_camp_1", "name": "Canyon Rim Scavenger Camp", "biome": BiomeType.FOOTHILLS, "biome_key": "foothills", "near_player": false, "prefer_desert": true},
	{"id": "foothills_camp_2", "name": "Drybrush Ambush Camp", "biome": BiomeType.FOOTHILLS, "biome_key": "foothills", "near_player": false},
	{"id": "foothills_camp_3", "name": "Savanna Dust Raiders", "biome": BiomeType.FOOTHILLS, "biome_key": "foothills", "near_player": false},
	{"id": "mountain_camp_0", "name": "Ironridge Raider Watch", "biome": BiomeType.MOUNTAIN, "biome_key": "mountain", "near_player": false},
	{"id": "mountain_camp_1", "name": "Timberwolf Bandit Holdout", "biome": BiomeType.MOUNTAIN, "biome_key": "mountain", "near_player": false},
	{"id": "mountain_camp_2", "name": "Highpass Scrap Fort", "biome": BiomeType.MOUNTAIN, "biome_key": "mountain", "near_player": false},
	{"id": "mountain_camp_3", "name": "Cragstone Outlaw Camp", "biome": BiomeType.MOUNTAIN, "biome_key": "mountain", "near_player": false},
	{"id": "glacier_camp_0", "name": "Frostbite Marauder Camp", "biome": BiomeType.GLACIER, "biome_key": "glacier", "near_player": false},
	{"id": "glacier_camp_1", "name": "Icefang Ravager Bivouac", "biome": BiomeType.GLACIER, "biome_key": "glacier", "near_player": false},
	{"id": "glacier_camp_2", "name": "Whiteout Raider Outpost", "biome": BiomeType.GLACIER, "biome_key": "glacier", "near_player": false},
	{"id": "glacier_camp_3", "name": "Glacier Ridge Scavengers", "biome": BiomeType.GLACIER, "biome_key": "glacier", "near_player": false}
]

var world_seed: int = 42
var _scenic_start_dir_cache: Vector3 = Vector3.ZERO
var destruction_manager: RefCounted = null
var road_network: RefCounted = null
var settlement_clusters: Array[Dictionary] = []
var _settlement_dirs: PackedVector3Array = PackedVector3Array()
var _settlement_min_dots: PackedFloat32Array = PackedFloat32Array()
var looter_camps: Array[Dictionary] = []
var _looter_camp_dirs: PackedVector3Array = PackedVector3Array()
var _looter_camp_min_dots: PackedFloat32Array = PackedFloat32Array()
var _landmark_dirs: PackedVector3Array = PackedVector3Array()
var _landmark_boost_min_dots: PackedFloat32Array = PackedFloat32Array()
var _landmark_flat_min_dots: PackedFloat32Array = PackedFloat32Array()
var _landmark_flat_total_rads: PackedFloat32Array = PackedFloat32Array()
var _landmark_rads: PackedFloat32Array = PackedFloat32Array()
var _landmark_elevs: PackedFloat32Array = PackedFloat32Array()

func _init(seed_val: int = 42) -> void:
	world_seed = seed_val
	_ensure_landmark_cache()
	_setup_noises()

func _ensure_landmark_cache() -> void:
	var n: int = PLANET_LANDMARKS.size()
	if _landmark_dirs.size() == n:
		return
	_landmark_dirs.resize(n)
	_landmark_boost_min_dots.resize(n)
	_landmark_flat_min_dots.resize(n)
	_landmark_flat_total_rads.resize(n)
	_landmark_rads.resize(n)
	_landmark_elevs.resize(n)
	var boost_cos: float = cos(0.062)
	for i in range(n):
		var poi: Dictionary = PLANET_LANDMARKS[i]
		_landmark_dirs[i] = (poi["dir"] as Vector3).normalized()
		_landmark_boost_min_dots[i] = boost_cos
		var inner_r: float = float(poi["radius_rad"])
		var blend_w: float = float(poi["blend_rad"]) * 2.15
		var tot_r: float = inner_r + blend_w
		_landmark_rads[i] = inner_r
		_landmark_flat_total_rads[i] = tot_r
		_landmark_flat_min_dots[i] = cos(tot_r + 0.002)
		_landmark_elevs[i] = float(poi["elevation"])

## Computes terrain-following elevation for each canonical landmark plaza from raw un-flattened terrain
## so landmarks never carve circular craters or raise towering artificial plateaus on any planet seed.
func _compute_landmark_elevations() -> void:
	_ensure_landmark_cache()
	var n: int = PLANET_LANDMARKS.size()
	for i in range(n):
		var d: Vector3 = _landmark_dirs[i]
		var inner_r: float = _landmark_rads[i]
		var tot_r: float = _landmark_flat_total_rads[i]
		var rim_ang: float = tot_r + 0.003
		var arb: Vector3 = Vector3.UP if absf(d.y) < 0.9 else Vector3.RIGHT
		var t1: Vector3 = arb.slide(d).normalized()
		var t2: Vector3 = d.cross(t1).normalized()
		# Center (weighted 2x) + 4 inner-ramp points + 4 outer-rim points for smooth mean grade
		var sum_h: float = _get_raw_height_for_road(d) * 2.0
		var w_tot: float = 2.0
		for a_idx in range(4):
			var ang_th: float = float(a_idx) * (PI * 0.5)
			var tan_d: Vector3 = t1 * cos(ang_th) + t2 * sin(ang_th)
			var mid_r: float = (inner_r + tot_r) * 0.5
			var mid_dir: Vector3 = (d * cos(mid_r) + tan_d * sin(mid_r)).normalized()
			var rim_dir: Vector3 = (d * cos(rim_ang) + tan_d * sin(rim_ang)).normalized()
			sum_h += _get_raw_height_for_road(mid_dir) * 0.75
			sum_h += _get_raw_height_for_road(rim_dir) * 1.25
			w_tot += 2.0
		var avg_h: float = sum_h / w_tot
		_landmark_elevs[i] = clampf(avg_h, WATER_LEVEL + 1.2, 122.0)

func set_destruction_manager(dm: RefCounted) -> void:
	destruction_manager = dm

func set_seed(new_seed: int) -> void:
	world_seed = new_seed
	_scenic_start_dir_cache = Vector3.ZERO
	_setup_noises()

func get_settlement_clusters() -> Array[Dictionary]:
	return settlement_clusters

func get_looter_camps() -> Array[Dictionary]:
	return looter_camps

func get_looter_camp_at_dir(dir: Vector3, extra_margin_m: float = 8.0) -> Dictionary:
	var u_dir: Vector3 = dir.normalized()
	for camp in looter_camps:
		var c_dir: Vector3 = camp["dir"]
		if u_dir.angle_to(c_dir) * PLANET_RADIUS <= float(camp["clear_radius_m"]) + extra_margin_m:
			return camp
	return {}

func get_settlement_at_dir(dir: Vector3, extra_margin_m: float = 12.0) -> Dictionary:
	var u_dir: Vector3 = dir.normalized()
	for s in settlement_clusters:
		var s_dir: Vector3 = s["dir"]
		var ang: float = u_dir.angle_to(s_dir)
		if ang * PLANET_RADIUS <= float(s["clear_radius_m"]) + extra_margin_m:
			return s
	return {}

func get_settlement_surface_at_dir(dir: Vector3) -> Dictionary:
	var u_dir: Vector3 = dir.normalized()
	for s in settlement_clusters:
		var s_dir: Vector3 = s["dir"]
		if u_dir.dot(s_dir) < float(s["min_dot"]):
			continue
		if u_dir.angle_to(s_dir) * PLANET_RADIUS > float(s["clear_radius_m"]) + 6.0:
			continue
		var local_xz: Vector2 = SettlementLayoutClass.dir_to_local_xz(s, u_dir, PLANET_RADIUS)
		var zinfo: Dictionary = SettlementLayoutClass.query_local_zone(s, local_xz)
		var zone: String = str(zinfo.get("zone", "none"))
		var paved: bool = zone in ["road", "plaza", "sidewalk", "park_path"]
		return {
			"in_settlement": true,
			"on_road": zone == "road",
			"paved": paved,
			"zone": zone,
			"road_class": int(zinfo.get("road_class", -1)),
			"route_name": str(s.get("name", "")),
			"biome": int(s["biome"]),
			"biome_key": str(s["biome_key"]),
			"cluster": s,
		}
	if road_network != null and road_network.has_method("query_road_at_dir"):
		var rinfo: Dictionary = road_network.query_road_at_dir(u_dir)
		if bool(rinfo.get("on_road", false)):
			var r_zone: String = str(rinfo.get("zone", "road"))
			return {
				"in_settlement": false,
				"on_road": r_zone == "road",
				"paved": r_zone in ["road", "shoulder", "plaza", "sidewalk", "park_path"],
				"zone": r_zone,
				"road_class": int(rinfo.get("road_class", 0)),
				"route_name": str(rinfo.get("route_name", "Inter-Biome Highway")),
				"road_dist_m": float(rinfo.get("dist_m", 0.0)),
				"road_hw": float(rinfo.get("half_width", 5.0)),
			}
	return {"in_settlement": false, "on_road": false, "paved": false, "zone": "none", "road_class": -1, "route_name": ""}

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

	_compute_landmark_elevations()
	road_network = null
	_generate_settlement_clusters()
	road_network = RoadNetworkClass.new()
	road_network.build(self, settlement_clusters, PLANET_LANDMARKS, world_seed)
	_generate_looter_camps()

func _sample_settlement_relief(cand_dir: Vector3, is_city: bool) -> Dictionary:
	var u_dir: Vector3 = cand_dir.normalized()
	var axes: Dictionary = SettlementLayoutClass.compute_rotated_axes(u_dir, 0.0)
	var r_v: Vector3 = axes["right"]
	var f_v: Vector3 = axes["fwd"]
	var probe_r: float = 96.0 if is_city else 46.0

	var h_c: float = get_base_height_3d(u_dir)
	var min_h: float = h_c
	var max_h: float = h_c
	var sum_h: float = h_c

	var h_px: float = get_base_height_3d((u_dir * PLANET_RADIUS + r_v * probe_r).normalized())
	var h_nx: float = get_base_height_3d((u_dir * PLANET_RADIUS - r_v * probe_r).normalized())
	var h_pz: float = get_base_height_3d((u_dir * PLANET_RADIUS + f_v * probe_r).normalized())
	var h_nz: float = get_base_height_3d((u_dir * PLANET_RADIUS - f_v * probe_r).normalized())

	for hp in [h_px, h_nx, h_pz, h_nz]:
		min_h = minf(min_h, hp)
		max_h = maxf(max_h, hp)
		sum_h += hp

	var diag_r: float = probe_r * 0.7071
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var hd: float = get_base_height_3d((u_dir * PLANET_RADIUS + (r_v * sx + f_v * sz) * diag_r).normalized())
			min_h = minf(min_h, hd)
			max_h = maxf(max_h, hd)
			sum_h += hd

	var gx: float = (h_px - h_nx) / (2.0 * probe_r)
	var gz: float = (h_pz - h_nz) / (2.0 * probe_r)
	var grad_3d: Vector3 = r_v * gx + f_v * gz
	var max_slope_tan: float = 0.0436 # <= 2.5 deg max regional tilt across settlement
	if grad_3d.length() > max_slope_tan:
		grad_3d = grad_3d.normalized() * max_slope_tan

	return {
		"mean_h": sum_h / 9.0,
		"min_h": min_h,
		"max_h": max_h,
		"relief": max_h - min_h,
		"grad_3d": grad_3d,
	}

func _make_settlement_entry(spec: Dictionary, s_dir: Vector3, elev: float, yaw: float, variant: int, grad_3d: Vector3) -> Dictionary:
	var is_city: bool = (spec["kind"] == "city")
	var core_r_m: float = 92.0 if is_city else 40.0
	var total_r_m: float = 148.0 if is_city else 80.0
	var clear_r_m: float = 115.0 if is_city else 54.0
	var radius_rad: float = core_r_m / PLANET_RADIUS
	var total_rad: float = total_r_m / PLANET_RADIUS
	var blend_rad: float = total_rad - radius_rad
	var u_dir: Vector3 = s_dir.normalized()
	var axes: Dictionary = SettlementLayoutClass.compute_rotated_axes(u_dir, yaw)
	var r_v: Vector3 = axes["right"]
	var f_v: Vector3 = axes["fwd"]
	var slope_xz := Vector2(grad_3d.dot(r_v), grad_3d.dot(f_v))
	var clamped_elev: float = clampf(elev, WATER_LEVEL + 3.2, 92.0)
	var b_key: String = str(spec["biome_key"])
	var spoke_count: int = 4 if b_key == "glacier" else 5

	var entry: Dictionary = {
		"id": spec["id"],
		"name": spec["name"],
		"kind": spec["kind"],
		"biome": spec["biome"],
		"biome_key": b_key,
		"variant": variant,
		"spoke_count": spoke_count,
		"dir": u_dir,
		"right_vec": r_v,
		"fwd_vec": f_v,
		"slope_xz": slope_xz,
		"elevation": clamped_elev,
		"yaw": yaw,
		"radius_rad": radius_rad,
		"blend_rad": blend_rad,
		"total_rad": total_rad,
		"min_dot": cos(total_rad + 0.002),
		"clear_radius_m": clear_r_m,
		"layout_geom": {},
		"entry_gates": [],
		"planned_lots": [],
		"lot_pads": [],
	}

	var geom: Dictionary = SettlementLayoutClass.build_layout_geometry(entry)
	entry["layout_geom"] = geom
	var world_gates: Array[Dictionary] = []
	for g in geom.get("entry_gates", []):
		var gd: Dictionary = g
		var gpos2: Vector2 = gd["pos"]
		var gdir2: Vector2 = gd["dir"]
		var w_dir: Vector3 = SettlementLayoutClass.local_xz_to_dir(entry, gpos2, PLANET_RADIUS)
		var w_tan: Vector3 = (r_v * gdir2.x + f_v * gdir2.y).normalized()
		world_gates.append({
			"id": str(gd["id"]),
			"pos": gpos2,
			"dir": gdir2,
			"width": float(gd.get("width", 8.0)),
			"road_class": float(gd.get("road_class", 1.0)),
			"world_dir": w_dir,
			"world_tangent": w_tan,
			"elev": clamped_elev + gpos2.x * slope_xz.x + gpos2.y * slope_xz.y,
		})
	entry["entry_gates"] = world_gates

	var lots: Array[Dictionary] = SettlementLayoutClass.build_cluster_lot_plan(entry, world_seed)
	var lot_pads: Array[Dictionary] = []
	for lot in lots:
		var lp2: Vector2 = lot["pos"]
		var rot_y: float = float(lot["rot_y"])
		var grad_lot_h: float = clamped_elev + lp2.x * slope_xz.x + lp2.y * slope_xz.y
		var lot_dir: Vector3 = SettlementLayoutClass.local_xz_to_dir(entry, lp2, PLANET_RADIUS)
		var raw_lot_h: float = get_base_height_3d(lot_dir)
		var lot_h: float = maxf(WATER_LEVEL + 2.4, lerpf(raw_lot_h, grad_lot_h, 0.90))
		lot["elev"] = lot_h
		var rext: Vector2 = lot["raw_ext"]
		lot_pads.append({
			"pos": lp2,
			"hx": float(rext.x) + 0.6,
			"hz": float(rext.y) + 0.6,
			"cos_r": cos(rot_y),
			"sin_r": sin(rot_y),
			"elev": lot_h,
		})
	entry["planned_lots"] = lots
	entry["lot_pads"] = lot_pads
	return entry

func _is_clear_of_landmarks_and_settlements(cand_dir: Vector3, min_landmark_rad: float, min_settlement_rad: float, min_city_rad: float, is_city: bool) -> bool:
	for poi in PLANET_LANDMARKS:
		var p_dir: Vector3 = (poi["dir"] as Vector3).normalized()
		if cand_dir.angle_to(p_dir) < min_landmark_rad:
			return false
	for s in settlement_clusters:
		var s_dir: Vector3 = s["dir"]
		var req_rad: float = min_city_rad if (is_city and s["kind"] == "city") else min_settlement_rad
		if cand_dir.angle_to(s_dir) < req_rad:
			return false
	return true

func _generate_settlement_clusters() -> void:
	settlement_clusters.clear()
	# Ensure scenic spawn is computed on raw terrain prior to adding settlement pads
	var spawn_dir: Vector3 = get_scenic_start_location().normalized()
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed * 7919 + 131

	var perp1: Vector3 = Vector3(-spawn_dir.z, 0.0, spawn_dir.x).normalized()
	if absf(spawn_dir.y) > 0.9:
		perp1 = Vector3(1.0, 0.0, 0.0)
	var perp2: Vector3 = spawn_dir.cross(perp1).normalized()

	# 1. Place the near-spawn Emerald Rainforest Village (260m-620m from spawn) on gentle ground
	var near_spec: Dictionary = SETTLEMENT_SPECS[0]
	var best_near_dir: Vector3 = Vector3.ZERO
	var best_near_relief: Dictionary = {}
	var best_near_score: float = -99999.0
	for ring_m in [280.0, 340.0, 410.0, 480.0, 560.0, 640.0]:
		var ang_r: float = ring_m / PLANET_RADIUS
		for step_i in range(28):
			var theta: float = (float(step_i) / 28.0) * TAU + rng.randf_range(0.0, 0.20)
			var cand: Vector3 = (spawn_dir + (perp1 * cos(theta) + perp2 * sin(theta)) * ang_r).normalized()
			if not _is_clear_of_landmarks_and_settlements(cand, 0.052, 0.10, 0.20, false):
				continue
			var h: float = get_base_height_3d(cand)
			if h < WATER_LEVEL + 3.0 or h > 52.0:
				continue
			var w: Dictionary = get_biome_weights_3d(cand, h)
			if float(w["jungle"]) < 0.36:
				continue
			var rf: float = get_river_factor_3d(cand)
			if rf > 0.28:
				continue
			var norm: Vector3 = get_normal_3d(cand)
			var flat_dot: float = norm.dot(cand)
			if flat_dot < 0.94:
				continue
			var rel: Dictionary = _sample_settlement_relief(cand, false)
			if float(rel["min_h"]) < WATER_LEVEL + 2.2:
				continue
			var score: float = float(w["jungle"]) * 3.0 + flat_dot * 6.0 - float(rel["relief"]) * 0.45 - rf * 2.5 - absf(ring_m - 360.0) * 0.004
			if score > best_near_score:
				best_near_score = score
				best_near_dir = cand
				best_near_relief = rel

	if best_near_dir == Vector3.ZERO:
		best_near_dir = (spawn_dir + perp1 * (340.0 / PLANET_RADIUS)).normalized()
		best_near_relief = _sample_settlement_relief(best_near_dir, false)
	settlement_clusters.append(_make_settlement_entry(
		near_spec,
		best_near_dir,
		float(best_near_relief.get("mean_h", WATER_LEVEL + 5.0)),
		rng.randf() * TAU,
		SettlementLayoutClass.VariantKind.VILLAGE_ORGANIC_CLUSTER,
		best_near_relief.get("grad_3d", Vector3.ZERO)
	))

	# 2. Pre-sample 1800 Fibonacci-sphere candidate locations to find naturally level sites
	var rot_basis := Basis(
		Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)).normalized(),
		rng.randf() * TAU
	).orthonormalized()
	var golden_ang: float = PI * (3.0 - sqrt(5.0))
	var candidates: Array[Dictionary] = []
	var total_samples: int = 1800
	for i in range(total_samples):
		var y: float = 1.0 - (float(i) / float(total_samples - 1)) * 2.0
		var rr: float = sqrt(maxf(0.0, 1.0 - y * y))
		var th: float = golden_ang * float(i)
		var d: Vector3 = (rot_basis * Vector3(cos(th) * rr, y, sin(th) * rr)).normalized()
		if d.angle_to(spawn_dir) < 0.18:
			continue
		var h: float = get_base_height_3d(d)
		if h < WATER_LEVEL + 2.4:
			continue
		var norm: Vector3 = get_normal_3d(d)
		var flat_dot: float = norm.dot(d)
		if flat_dot < 0.86:
			continue
		var w: Dictionary = get_biome_weights_3d(d, h)
		var rf: float = get_river_factor_3d(d)
		candidates.append({
			"dir": d,
			"h": h,
			"weights": w,
			"river_f": rf,
			"flat_dot": flat_dot,
		})

	# Place Cities before Villages so Cities claim prime broad flat plateaus in each biome
	var ordered_specs: Array[Dictionary] = []
	for s_spec in SETTLEMENT_SPECS:
		if bool(s_spec.get("near_spawn", false)):
			continue
		if s_spec["kind"] == "city":
			ordered_specs.append(s_spec)
	for s_spec in SETTLEMENT_SPECS:
		if bool(s_spec.get("near_spawn", false)):
			continue
		if s_spec["kind"] != "city":
			ordered_specs.append(s_spec)

	var city_idx: int = 0
	for spec in ordered_specs:
		var b_key: String = spec["biome_key"]
		var is_city: bool = (spec["kind"] == "city")
		var chosen: Dictionary = {}
		var chosen_rel: Dictionary = {}

		# Multi-pass progressive relaxation with strict neighborhood relief verification
		var passes: Array[Dictionary] = [
			{"min_w": 0.46, "min_h": WATER_LEVEL + 3.8, "max_h": 82.0 if b_key == "mountain" else 64.0, "min_flat": 0.960 if is_city else 0.945, "max_rf": 0.20, "max_rel": 9.0 if is_city else 6.5, "lm_r": 0.068, "st_r": 0.14, "ct_r": 0.28},
			{"min_w": 0.34, "min_h": WATER_LEVEL + 2.8, "max_h": 90.0, "min_flat": 0.92, "max_rf": 0.32, "max_rel": 13.5 if is_city else 9.5, "lm_r": 0.055, "st_r": 0.10, "ct_r": 0.18},
			{"min_w": 0.10, "min_h": WATER_LEVEL + 2.4, "max_h": 96.0, "min_flat": 0.86, "max_rf": 0.65, "max_rel": 22.0, "lm_r": 0.042, "st_r": 0.07, "ct_r": 0.10},
		]

		for p_cfg in passes:
			# Gather top pre-scored candidates first to run 9-point relief audit fast
			var short_list: Array[Dictionary] = []
			for c in candidates:
				var bw: float = float(c["weights"][b_key])
				if bw < float(p_cfg["min_w"]):
					continue
				var ch: float = float(c["h"])
				if ch < float(p_cfg["min_h"]) or ch > float(p_cfg["max_h"]):
					continue
				if float(c["flat_dot"]) < float(p_cfg["min_flat"]):
					continue
				if float(c["river_f"]) > float(p_cfg["max_rf"]):
					continue
				var cd: Vector3 = c["dir"]
				if not _is_clear_of_landmarks_and_settlements(cd, float(p_cfg["lm_r"]), float(p_cfg["st_r"]), float(p_cfg["ct_r"]), is_city):
					continue
				var pre_sc: float = bw * 4.5 + float(c["flat_dot"]) * 4.0 - float(c["river_f"]) * 1.5
				var item := c.duplicate()
				item["pre_sc"] = pre_sc
				short_list.append(item)

			short_list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				return float(a["pre_sc"]) > float(b["pre_sc"])
			)
			var best_sc: float = -99999.0
			var check_n: int = mini(short_list.size(), 18)
			for ci in range(check_n):
				var cand_item: Dictionary = short_list[ci]
				var rel: Dictionary = _sample_settlement_relief(cand_item["dir"], is_city)
				if float(rel["min_h"]) < WATER_LEVEL + 2.2:
					continue
				if float(rel["relief"]) > float(p_cfg["max_rel"]):
					continue
				var sc: float = float(cand_item["pre_sc"]) - float(rel["relief"]) * 0.42
				if sc > best_sc:
					best_sc = sc
					chosen = cand_item
					chosen_rel = rel
			if not chosen.is_empty():
				break

		if chosen.is_empty() and not candidates.is_empty():
			chosen = candidates[rng.randi() % candidates.size()]
			chosen_rel = _sample_settlement_relief(chosen["dir"], is_city)
		var f_dir: Vector3 = chosen.get("dir", Vector3(0.5, 0.2, 0.8).normalized())
		var f_h: float = float(chosen_rel.get("mean_h", chosen.get("h", WATER_LEVEL + 5.0)))
		var v_kind: int = SettlementLayoutClass.VariantKind.VILLAGE_ORGANIC_CLUSTER
		if is_city:
			match b_key:
				"jungle":
					v_kind = SettlementLayoutClass.VariantKind.CITY_GRID_RING
				"foothills":
					v_kind = SettlementLayoutClass.VariantKind.CITY_BOULEVARD_DISTRICTS
				"mountain", "glacier":
					v_kind = SettlementLayoutClass.VariantKind.CITY_RADIAL_HUB
				_:
					v_kind = city_idx % 3
			city_idx += 1
		settlement_clusters.append(_make_settlement_entry(
			spec,
			f_dir,
			f_h,
			rng.randf() * TAU,
			v_kind,
			chosen_rel.get("grad_3d", Vector3.ZERO)
		))

	_settlement_dirs.resize(settlement_clusters.size())
	_settlement_min_dots.resize(settlement_clusters.size())
	for si in range(settlement_clusters.size()):
		_settlement_dirs[si] = settlement_clusters[si]["dir"]
		_settlement_min_dots[si] = float(settlement_clusters[si]["min_dot"])

func _is_clear_for_looter_camp(cand_dir: Vector3, spawn_dir: Vector3, min_lm_rad: float, min_st_rad: float, min_camp_rad: float, road_margin_m: float) -> bool:
	if cand_dir.angle_to(spawn_dir) < (290.0 / PLANET_RADIUS):
		return false
	if not _is_clear_of_landmarks_and_settlements(cand_dir, min_lm_rad, min_st_rad, min_st_rad + 0.04, false):
		return false
	for cp in looter_camps:
		if cand_dir.angle_to(cp["dir"]) < min_camp_rad:
			return false
	if road_network != null and road_network.has_method("query_road_at_dir"):
		var rinfo: Dictionary = road_network.query_road_at_dir(cand_dir, road_margin_m)
		if bool(rinfo.get("on_road", false)):
			return false
	return true

func _sample_camp_relief(cand_dir: Vector3) -> Dictionary:
	var u_dir: Vector3 = cand_dir.normalized()
	var axes: Dictionary = SettlementLayoutClass.compute_rotated_axes(u_dir, 0.0)
	var r_v: Vector3 = axes["right"]
	var f_v: Vector3 = axes["fwd"]
	var probe_r: float = 20.0
	var h_c: float = get_base_height_3d(u_dir)
	var min_h: float = h_c
	var max_h: float = h_c
	var sum_h: float = h_c
	var h_px: float = get_base_height_3d((u_dir * PLANET_RADIUS + r_v * probe_r).normalized())
	var h_nx: float = get_base_height_3d((u_dir * PLANET_RADIUS - r_v * probe_r).normalized())
	var h_pz: float = get_base_height_3d((u_dir * PLANET_RADIUS + f_v * probe_r).normalized())
	var h_nz: float = get_base_height_3d((u_dir * PLANET_RADIUS - f_v * probe_r).normalized())
	for hp in [h_px, h_nx, h_pz, h_nz]:
		min_h = minf(min_h, hp)
		max_h = maxf(max_h, hp)
		sum_h += hp
	var gx: float = (h_px - h_nx) / (2.0 * probe_r)
	var gz: float = (h_pz - h_nz) / (2.0 * probe_r)
	var grad_3d: Vector3 = r_v * gx + f_v * gz
	var max_slope_tan: float = 0.052 # ~3 deg max tilt inside camp compound
	if grad_3d.length() > max_slope_tan:
		grad_3d = grad_3d.normalized() * max_slope_tan
	return {
		"mean_h": sum_h / 5.0,
		"min_h": min_h,
		"max_h": max_h,
		"relief": max_h - min_h,
		"grad_3d": grad_3d,
	}

func _make_looter_camp_entry(spec: Dictionary, c_dir: Vector3, elev: float, yaw: float, grad_3d: Vector3, seed_val: int) -> Dictionary:
	var u_dir: Vector3 = c_dir.normalized()
	var axes: Dictionary = SettlementLayoutClass.compute_rotated_axes(u_dir, yaw)
	var r_v: Vector3 = axes["right"]
	var f_v: Vector3 = axes["fwd"]
	var slope_xz := Vector2(grad_3d.dot(r_v), grad_3d.dot(f_v))
	var clamped_elev: float = maxf(WATER_LEVEL + 2.8, elev)
	var inner_m: float = 16.5
	var total_m: float = 30.0
	var clear_m: float = 24.0
	var inner_rad: float = inner_m / PLANET_RADIUS
	var total_rad: float = total_m / PLANET_RADIUS
	return {
		"id": str(spec["id"]),
		"name": str(spec["name"]),
		"biome": int(spec["biome"]),
		"biome_key": str(spec["biome_key"]),
		"near_player": bool(spec.get("near_player", false)),
		"dir": u_dir,
		"right_vec": r_v,
		"fwd_vec": f_v,
		"yaw": yaw,
		"elevation": clamped_elev,
		"slope_xz": slope_xz,
		"radius_m": inner_m,
		"clear_radius_m": clear_m,
		"inner_rad": inner_rad,
		"total_rad": total_rad,
		"min_dot": cos(total_rad + 0.005),
		"seed": seed_val,
	}

func _generate_looter_camps() -> void:
	looter_camps.clear()
	_looter_camp_dirs.resize(0)
	_looter_camp_min_dots.resize(0)

	var spawn_dir: Vector3 = get_scenic_start_location().normalized()
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed * 104729 + 313

	var perp1: Vector3 = Vector3(-spawn_dir.z, 0.0, spawn_dir.x).normalized()
	if absf(spawn_dir.y) > 0.9:
		perp1 = Vector3(1.0, 0.0, 0.0)
	var perp2: Vector3 = spawn_dir.cross(perp1).normalized()

	# Global Fibonacci sphere candidate pool across dry land
	var candidates: Array[Dictionary] = []
	var sample_count: int = 1000
	var golden: float = PI * (3.0 - sqrt(5.0))
	for i in range(sample_count):
		var fy: float = 1.0 - (float(i) / float(sample_count - 1)) * 2.0
		var rad: float = sqrt(maxf(0.0, 1.0 - fy * fy))
		var theta: float = golden * float(i)
		var c_dir := Vector3(cos(theta) * rad, fy, sin(theta) * rad).normalized()
		var h: float = get_base_height_3d(c_dir)
		if h < WATER_LEVEL + 3.0:
			continue
		var rf: float = get_river_factor_3d(c_dir)
		var w: Dictionary = get_biome_weights_3d(c_dir, h)
		var n: Vector3 = get_normal_3d(c_dir)
		candidates.append({
			"dir": c_dir,
			"h": h,
			"river_f": rf,
			"moist": get_moisture_3d(c_dir),
			"weights": w,
			"flat_dot": n.dot(c_dir),
		})

	for spec in LOOTER_CAMP_SPECS:
		var b_key: String = str(spec["biome_key"])
		var prefer_desert: bool = bool(spec.get("prefer_desert", false))
		var chosen: Dictionary = {}
		var chosen_rel: Dictionary = {}

		if bool(spec.get("near_player", false)):
			var best_near_sc: float = -99999.0
			for ring_m in [330.0, 395.0, 465.0, 540.0, 620.0]:
				var ang_r: float = ring_m / PLANET_RADIUS
				for step_i in range(28):
					var ang: float = (float(step_i) / 28.0) * TAU + rng.randf_range(0.0, 0.18)
					var cand: Vector3 = (spawn_dir + (perp1 * cos(ang) + perp2 * sin(ang)) * ang_r).normalized()
					if not _is_clear_for_looter_camp(cand, spawn_dir, 0.052, 0.095, 0.16, 26.0):
						continue
					var h: float = get_base_height_3d(cand)
					if h < WATER_LEVEL + 3.0 or h > 60.0:
						continue
					var w: Dictionary = get_biome_weights_3d(cand, h)
					if float(w[b_key]) < 0.34:
						continue
					var rel: Dictionary = _sample_camp_relief(cand)
					if float(rel["min_h"]) < WATER_LEVEL + 2.4 or float(rel["relief"]) > 8.5:
						continue
					var sc_val: float = float(w[b_key]) * 4.0 - float(rel["relief"]) * 0.4 - absf(ring_m - 420.0) * 0.004
					if sc_val > best_near_sc:
						best_near_sc = sc_val
						chosen = {"dir": cand, "h": h}
						chosen_rel = rel
				if not chosen.is_empty():
					break

		if chosen.is_empty():
			var passes: Array[Dictionary] = [
				{"min_w": 0.45, "min_h": WATER_LEVEL + 3.2, "max_h": 88.0 if b_key == "mountain" else 68.0, "min_flat": 0.935, "max_rf": 0.25, "max_rel": 7.5, "lm_r": 0.058, "st_r": 0.105, "cp_r": 0.13, "rd_m": 28.0},
				{"min_w": 0.30, "min_h": WATER_LEVEL + 2.8, "max_h": 95.0, "min_flat": 0.89, "max_rf": 0.42, "max_rel": 11.5, "lm_r": 0.048, "st_r": 0.085, "cp_r": 0.095, "rd_m": 22.0},
				{"min_w": 0.10, "min_h": WATER_LEVEL + 2.4, "max_h": 100.0, "min_flat": 0.82, "max_rf": 0.70, "max_rel": 18.0, "lm_r": 0.038, "st_r": 0.068, "cp_r": 0.065, "rd_m": 16.0},
			]
			for p_cfg in passes:
				var short_list: Array[Dictionary] = []
				for c in candidates:
					var bw: float = float(c["weights"][b_key])
					if bw < float(p_cfg["min_w"]):
						continue
					var ch: float = float(c["h"])
					if ch < float(p_cfg["min_h"]) or ch > float(p_cfg["max_h"]):
						continue
					if float(c["flat_dot"]) < float(p_cfg["min_flat"]):
						continue
					if float(c["river_f"]) > float(p_cfg["max_rf"]):
						continue
					var cd: Vector3 = c["dir"]
					if not _is_clear_for_looter_camp(cd, spawn_dir, float(p_cfg["lm_r"]), float(p_cfg["st_r"]), float(p_cfg["cp_r"]), float(p_cfg["rd_m"])):
						continue
					var desert_bonus: float = 0.0
					if prefer_desert:
						var df_c: float = compute_desert_factor(c["weights"], float(c.get("moist", 0.0)), float(c["river_f"]))
						desert_bonus = df_c * 3.8
					var item := c.duplicate()
					item["pre_sc"] = bw * 4.5 + float(c["flat_dot"]) * 3.5 - float(c["river_f"]) * 1.4 + desert_bonus
					short_list.append(item)
				short_list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
					return float(a["pre_sc"]) > float(b["pre_sc"])
				)
				var best_sc: float = -99999.0
				for ci in range(mini(short_list.size(), 16)):
					var cand_item: Dictionary = short_list[ci]
					var rel: Dictionary = _sample_camp_relief(cand_item["dir"])
					if float(rel["min_h"]) < WATER_LEVEL + 2.2 or float(rel["relief"]) > float(p_cfg["max_rel"]):
						continue
					var sc_val: float = float(cand_item["pre_sc"]) - float(rel["relief"]) * 0.40
					if sc_val > best_sc:
						best_sc = sc_val
						chosen = cand_item
						chosen_rel = rel
				if not chosen.is_empty():
					break

		if chosen.is_empty() and not candidates.is_empty():
			chosen = candidates[rng.randi() % candidates.size()]
			chosen_rel = _sample_camp_relief(chosen["dir"])

		var f_dir: Vector3 = chosen.get("dir", Vector3(0.42, 0.35, 0.84).normalized())
		var f_h: float = float(chosen_rel.get("mean_h", chosen.get("h", WATER_LEVEL + 5.0)))
		looter_camps.append(_make_looter_camp_entry(
			spec,
			f_dir,
			f_h,
			rng.randf() * TAU,
			chosen_rel.get("grad_3d", Vector3.ZERO),
			rng.randi()
		))

	_looter_camp_dirs.resize(looter_camps.size())
	_looter_camp_min_dots.resize(looter_camps.size())
	for ci in range(looter_camps.size()):
		_looter_camp_dirs[ci] = looter_camps[ci]["dir"]
		_looter_camp_min_dots[ci] = float(looter_camps[ci]["min_dot"])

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
	if destruction_manager != null and (not destruction_manager.has_method("has_any_deforms") or destruction_manager.has_any_deforms()):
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

func get_settlement_graded_height_3d(dir: Vector3) -> float:
	var unit_dir: Vector3 = dir.normalized()
	var temp: float = get_temperature_3d(unit_dir)
	var moist: float = get_moisture_3d(unit_dir)
	var river_f: float = get_river_factor_3d(unit_dir)
	return _compute_base_height_with_climate(unit_dir, temp, moist, river_f, true, false)

func _get_raw_height_for_road(dir: Vector3) -> float:
	var unit_dir: Vector3 = dir.normalized()
	var temp: float = get_temperature_3d(unit_dir)
	var moist: float = get_moisture_3d(unit_dir)
	var river_f: float = get_river_factor_3d(unit_dir)
	return _compute_base_height_with_climate(unit_dir, temp, moist, river_f, false, false)

func _compute_base_height_with_climate(unit_dir: Vector3, temp: float, moist: float, river_f: float, apply_overlays: bool = true, apply_roads: bool = true) -> float:
	var p: Vector3 = unit_dir * PLANET_RADIUS

	# 1. Continental landmasses & coastal shelves
	var base_n: float = noise_base.get_noise_3dv(p)
	# Ensure landmark regions remain supported on continental shelves (settlements already sit on dry flat plateaus)
	var landmark_land_boost: float = 0.0
	var lm_cnt: int = _landmark_dirs.size()
	for li in range(lm_cnt):
		var p_dir: Vector3 = _landmark_dirs[li]
		if unit_dir.dot(p_dir) < _landmark_boost_min_dots[li]:
			continue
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

	# 8. Planetary Landmark & Settlement Turnaround Plazas (quintic smootherstep, wide drivable approaches)
	var flattened_landmark: bool = false
	var settlement_core_blend: float = 0.0
	if apply_overlays:
		for li in range(lm_cnt):
			var p_dir: Vector3 = _landmark_dirs[li]
			if unit_dir.dot(p_dir) < _landmark_flat_min_dots[li]:
				continue
			var ang: float = unit_dir.angle_to(p_dir)
			var tot_r: float = _landmark_flat_total_rads[li]
			if ang < tot_r:
				var inner_r: float = _landmark_rads[li]
				var st: float = 1.0
				if ang > inner_r:
					st = 1.0 - _smootherstep(inner_r, tot_r, ang)
				var target_elev: float = _landmark_elevs[li]
				raw_h = lerpf(raw_h, target_elev, st)
				flattened_landmark = true
				break

		if not flattened_landmark:
			var hit_settlement_pad: bool = false
			var use_fast_sc: bool = (_settlement_dirs.size() == settlement_clusters.size())
			var sc_count: int = settlement_clusters.size()
			for si in range(sc_count):
				var s_dir: Vector3 = _settlement_dirs[si] if use_fast_sc else (settlement_clusters[si]["dir"] as Vector3)
				var min_d: float = _settlement_min_dots[si] if use_fast_sc else float(settlement_clusters[si]["min_dot"])
				if unit_dir.dot(s_dir) < min_d:
					continue
				var s: Dictionary = settlement_clusters[si]
				var s_ang: float = unit_dir.angle_to(s_dir)
				var s_inner: float = float(s["radius_rad"])
				var s_total: float = float(s["total_rad"])
				if s_ang < s_total:
					hit_settlement_pad = true
					var rel_m: Vector3 = (unit_dir - s_dir) * PLANET_RADIUS
					var local_xz := Vector2(rel_m.dot(s["right_vec"]), rel_m.dot(s["fwd_vec"]))
					var slope_xz: Vector2 = s["slope_xz"]
					var grad_h: float = float(s["elevation"]) + local_xz.x * slope_xz.x + local_xz.y * slope_xz.y
					var st_s: float = 1.0
					if s_ang > s_inner:
						st_s = 1.0 - _smootherstep(s_inner, s_total, s_ang)
					settlement_core_blend = 1.0 - _smootherstep(s_inner * 0.78, s_inner * 1.04, s_ang)
					# Gentle terrain-following regional grading (zero ditch/crater rim)
					raw_h = lerpf(raw_h, grad_h, st_s * 0.84)
					# Level individual building lots locally with full interior plateau + 4.2m apron
					for lp in s["lot_pads"]:
						var d_vec: Vector2 = local_xz - (lp["pos"] as Vector2)
						var ca: float = float(lp["cos_r"])
						var sa: float = float(lp["sin_r"])
						var lx: float = absf(d_vec.x * ca - d_vec.y * sa) - float(lp["hx"])
						var lz: float = absf(d_vec.x * sa + d_vec.y * ca) - float(lp["hz"])
						var obb_d: float = Vector2(maxf(lx, 0.0), maxf(lz, 0.0)).length()
						if obb_d < 4.2:
							var lt: float = 1.0 if obb_d <= 0.0 else (1.0 - _smootherstep(0.0, 4.2, obb_d))
							raw_h = lerpf(raw_h, float(lp["elev"]), lt)
					break

			if not hit_settlement_pad:
				var camp_cnt: int = looter_camps.size()
				var use_fast_cp: bool = (_looter_camp_dirs.size() == camp_cnt)
				for ci in range(camp_cnt):
					var c_dir: Vector3 = _looter_camp_dirs[ci] if use_fast_cp else (looter_camps[ci]["dir"] as Vector3)
					var c_min_d: float = _looter_camp_min_dots[ci] if use_fast_cp else float(looter_camps[ci]["min_dot"])
					if unit_dir.dot(c_dir) < c_min_d:
						continue
					var cp: Dictionary = looter_camps[ci]
					var c_ang: float = unit_dir.angle_to(c_dir)
					var c_inner: float = float(cp["inner_rad"])
					var c_total: float = float(cp["total_rad"])
					if c_ang < c_total:
						var rel_cm: Vector3 = (unit_dir - c_dir) * PLANET_RADIUS
						var local_cxz := Vector2(rel_cm.dot(cp["right_vec"]), rel_cm.dot(cp["fwd_vec"]))
						var c_slope: Vector2 = cp["slope_xz"]
						var c_grad_h: float = float(cp["elevation"]) + local_cxz.x * c_slope.x + local_cxz.y * c_slope.y
						var st_c: float = 1.0 if c_ang <= c_inner else (1.0 - _smootherstep(c_inner, c_total, c_ang))
						raw_h = lerpf(raw_h, c_grad_h, st_c * 0.88)
						break

			# 9. Smooth Cross-Slope & Approach Highway Grading along RoadNetwork splines + Under-Bridge Clearance
			if apply_roads and road_network != null:
				var rg: Dictionary = road_network.query_road_grading_at_dir(unit_dir)
				if settlement_core_blend < 0.99 and bool(rg["has_road"]):
					var rw: float = float(rg["weight"]) * (1.0 - settlement_core_blend)
					raw_h = lerpf(raw_h, float(rg["h_target"]), clampf(rw, 0.0, 1.0))
				if bool(rg.get("has_bridge_ceil", false)):
					var bc_w: float = float(rg["bridge_ceil_w"]) * (1.0 - settlement_core_blend)
					raw_h = minf(raw_h, lerpf(raw_h, float(rg["bridge_ceil"]), clampf(bc_w, 0.0, 1.0)))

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

## Continuous desert mask [0..1] derived from Foothills weight, arid moisture (UV2.y), and river suppression.
static func compute_desert_factor(weights: Dictionary, moist: float, river_f: float) -> float:
	var fh: float = float(weights.get("foothills", 0.0))
	if fh <= 0.15:
		return 0.0
	var arid: float = clampf((-moist - 0.06) / 0.28, 0.0, 1.0)
	arid = arid * arid * (3.0 - 2.0 * arid)
	var wet_cut: float = 1.0 - clampf((river_f - 0.12) / 0.35, 0.0, 1.0)
	return clampf(arid * wet_cut * clampf((fh - 0.15) / 0.45, 0.0, 1.0), 0.0, 1.0)

func get_desert_factor_3d(dir: Vector3, height_override: float = -9999.0) -> float:
	var unit_dir: Vector3 = dir.normalized()
	var moist: float = get_moisture_3d(unit_dir)
	var rf: float = get_river_factor_3d(unit_dir)
	var w: Dictionary = get_biome_weights_3d(unit_dir, height_override)
	return compute_desert_factor(w, moist, rf)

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
	var desert_f: float = compute_desert_factor(weights, moist, river_f)
	if desert_f >= 0.55:
		return "Amber Sandstone Badlands" if h >= 32.0 else "Sunbaked Dune Desert"
	return "Savanna Foothill Meadow"

## Full biome summary query
func get_biome_info_3d(dir: Vector3, height_override: float = -9999.0) -> Dictionary:
	var unit_dir: Vector3 = dir.normalized()
	var h: float = height_override if height_override > -9900.0 else get_height_3d(unit_dir)
	var weights: Dictionary = get_biome_weights_3d(unit_dir, h)
	var river_f: float = get_river_factor_3d(unit_dir)
	var moist: float = get_moisture_3d(unit_dir)
	var desert_f: float = compute_desert_factor(weights, moist, river_f)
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
		"moisture": moist,
		"desert_factor": desert_f,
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
