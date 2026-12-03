extends SceneTree

## Comprehensive Verification Suite for Spherical Day/Night Sky Visuals,
## Astronomical Sun/Moon Alignment, Low-Poly Cloud MultiMesh, and Weather Synergy.

const DayNightCycleClass = preload("res://scripts/systems/day_night_cycle.gd")
const WeatherSystemClass = preload("res://scripts/systems/weather_system.gd")
const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")

var _has_failed: bool = false

func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("❌ ASSERTION FAILED: ", msg)
		_has_failed = true
		quit(1)
		return false
	return true

func _init() -> void:
	create_timer(25.0).timeout.connect(func():
		printerr("❌ WATCHDOG TIMEOUT: test_sky_day_night_visuals exceeded 25s")
		quit(1)
	)
	call_deferred("_run")

func _run() -> void:
	print("\n=================================================================")
	print("🧪 RUNNING AUDIT: SPHERICAL SKY & DAY/NIGHT VISUAL SYSTEM")
	print("=================================================================")

	var bm := BiomeManagerClass.new(42)
	var dn := DayNightCycleClass.new()
	dn.cycle_active = false
	root.add_child(dn)

	var ws := WeatherSystemClass.new()
	ws.auto_weather_cycle = false
	root.add_child(ws)
	ws.set_targets(dn, null)

	await process_frame

	# 1. Verify Sky Shader, 3D Sketchfab Moon & Environment
	print("\n--- 1. Verifying Planetary Sky Shader, Sketchfab Assets & Environment ---")
	var required_sky_assets: Array[String] = [
		"res://assets/models/sky/cloud_cumulus_a.glb",
		"res://assets/models/sky/cloud_cumulus_b.glb",
		"res://assets/models/sky/cloud_cumulus_c.glb",
		"res://assets/models/sky/cloud_cumulus_d.glb",
		"res://assets/models/sky/cloud_stratus_a.glb",
		"res://assets/models/sky/cloud_stratus_b.glb",
		"res://assets/models/sky/cloud_storm_anvil.glb",
		"res://assets/models/sky/moon_lowpoly.glb",
		"res://assets/models/cloud_cluster.glb"
	]
	for ap in required_sky_assets:
		_check(ResourceLoader.exists(ap), "Missing Sketchfab sky asset: " + ap)
		var loaded_scn: PackedScene = load(ap)
		_check(loaded_scn != null, "Failed to load Sketchfab sky asset: " + ap)

	var env: Environment = dn.world_environment.environment
	_check(env != null, "WorldEnvironment must have an Environment")
	_check(env.glow_enabled == false, "Glow must remain disabled for Iris Xe Vulkan stability")
	_check(dn.sky_material != null, "Custom planetary_sky.gdshader ShaderMaterial must be active")
	_check(env.sky != null and env.sky.sky_material == dn.sky_material, "Sky must use planetary sky material")
	_check(dn.moon_node != null, "3D Sketchfab Low-Poly Moon node must be instantiated")
	_check(dn.moon_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "3D Moon must not cast shadows")
	_check(dn.moon_material != null, "moon_celestial.gdshader ShaderMaterial must be active on 3D Moon")
	print("  ✓ 8 Sketchfab sky GLBs + planetary_sky.gdshader + moon_celestial.gdshader verified")

	# 2. Verify Spherical Orientation across all hemispheres including Poles
	print("\n--- 2. Verifying Spherical Horizon & Sun/Moon Orientation across Globe ---")
	var test_dirs: Array[Vector3] = [
		Vector3(0.873074, -0.065733, -0.483137).normalized(), # Spawn Equator
		Vector3(0.0, 1.0, 0.0),                               # North Pole
		Vector3(0.0, -1.0, 0.0),                              # South Pole
		Vector3(-0.75, 0.28, 0.58).normalized(),              # Western Amber Foothills
		Vector3(0.42, 0.82, -0.38).normalized()               # Alpine Boreas Summit
	]

	var dummy_anchor := Node3D.new()
	root.add_child(dummy_anchor)
	dn.set_target_vehicle(dummy_anchor)

	for dir in test_dirs:
		dummy_anchor.global_position = dir * (BiomeManagerClass.PLANET_RADIUS + 25.0)
		var local_up: Vector3 = dir

		# Noon check
		dn.set_time(12.0)
		var sun_dir_noon: Vector3 = dn.sky_material.get_shader_parameter("sun_dir")
		var sky_up: Vector3 = dn.sky_material.get_shader_parameter("local_up")
		_check(sky_up.distance_to(local_up) < 0.01, "Sky local_up must match surface normal at %s" % str(dir))
		_check(sun_dir_noon.dot(local_up) > 0.85, "Noon sun must be high overhead at %s, got dot=%f" % [str(dir), sun_dir_noon.dot(local_up)])
		_check(dn.sun_light.light_energy <= 1.35 and dn.sun_light.light_energy >= 0.9, "Noon light energy out of range: %f" % dn.sun_light.light_energy)

		var beam_noon: Vector3 = -dn.sun_light.transform.basis.z
		_check(beam_noon.dot(local_up) < -0.5, "Noon DirectionalLight3D must shine downward toward ground at %s" % str(dir))

		# Sunrise check (6.0h)
		dn.set_time(6.0)
		var sun_dir_rise: Vector3 = dn.sky_material.get_shader_parameter("sun_dir")
		_check(absf(sun_dir_rise.dot(local_up)) < 0.08, "Sunrise at 06:00 must sit near local horizon")

		# Midnight check (0.0h)
		dn.set_time(0.0)
		var sun_dir_mid: Vector3 = dn.sky_material.get_shader_parameter("sun_dir")
		var moon_dir_mid: Vector3 = dn.sky_material.get_shader_parameter("moon_dir")
		_check(sun_dir_mid.dot(local_up) < -0.80, "Midnight sun must be below horizon")
		_check(moon_dir_mid.dot(local_up) > 0.65, "Midnight moon must be high in night sky")
		_check(dn.moon_node.visible == true, "3D Sketchfab Moon must be visible at midnight")
		var moon_offset: Vector3 = dn.moon_node.position - dummy_anchor.global_position
		_check(absf(moon_offset.length() - DayNightCycleClass.MOON_ORBIT_DISTANCE) < 5.0, "3D Moon orbit distance mismatch")
		_check(moon_offset.normalized().distance_to(moon_dir_mid) < 0.02, "3D Moon position must align with moon_dir")
		_check(dn.sun_light.light_energy <= 0.25 and dn.sun_light.light_energy >= 0.05, "Night moonlight energy out of range: %f" % dn.sun_light.light_energy)

		var beam_night: Vector3 = -dn.sun_light.transform.basis.z
		_check(beam_night.dot(local_up) < -0.1, "Night moonlight DirectionalLight3D must never shine upward from underground")

	print("  ✓ Spherical local_up, Noon overhead sun, Sunrise horizon, Midnight Moon & shadow vectors verified across 5 global sites")

	# 3. Verify Low-Poly MultiMesh Cloud System
	print("\n--- 3. Verifying MultiMesh Cloud Shell & Terrain Clearance ---")
	var cs = dn.cloud_system
	_check(cs != null, "LowPolyCloudSystem must be initialized")
	_check(cs.get_cloud_count() >= 200, "Expected dense planetary cloud shell (>=200 clouds), got %d" % cs.get_cloud_count())
	_check(cs.get_variant_layer_count() == 7, "Expected 7 Sketchfab multi-variant cloud MultiMesh layers, got %d" % cs.get_variant_layer_count())
	_check(cs.cumulus_multimesh_inst != null and cs.stratus_multimesh_inst != null, "MultiMesh cloud layers must exist")
	_check(cs.cloud_material != null, "Cloud ShaderMaterial must be active")

	var min_clearance: float = 99999.0
	var penetrations: int = 0
	for i in range(cs.cloud_dirs.size()):
		var c_dir: Vector3 = cs.cloud_dirs[i]
		var c_rad: float = cs.cloud_radii[i]
		var s_vec: Vector3 = cs.cloud_scales[i]
		var terrain_r: float = BiomeManagerClass.PLANET_RADIUS + bm.get_height_3d(c_dir)
		var bottom_r: float = c_rad - 3.6 * s_vec.y
		var clearance: float = bottom_r - terrain_r
		min_clearance = minf(min_clearance, clearance)
		if clearance < 0.0:
			penetrations += 1

	_check(penetrations == 0, "No cloud may penetrate terrain, got %d penetrations" % penetrations)
	_check(min_clearance > 40.0, "Minimum cloud terrain clearance should exceed 40m, got %f" % min_clearance)
	# Verify cloud local basis uses scaled_local so radial Y stays squashed (never stretched vertically at equator)
	for ci in range(mini(40, cs.get_cloud_count())):
		var xf: Transform3D = cs._compute_cloud_transform(ci)
		var radial_len: float = xf.basis.y.length()
		var horiz_len: float = xf.basis.x.length()
		_check(radial_len < horiz_len * 0.78, "Cloud radial thickness (%f) must be flatter than horizontal span (%f)" % [radial_len, horiz_len])
		_check(xf.basis.determinant() > 0.0, "Cloud basis determinant must be positive")
	print("  ✓ %d GPU-instanced clouds across %d Sketchfab MultiMesh layers | 0 penetrations | min clearance = %.1fm" % [cs.get_cloud_count(), cs.get_variant_layer_count(), min_clearance])

	# 4. Verify Weather & Aurora Integration
	print("\n--- 4. Verifying Weather Sky & Aurora Synchronization ---")
	ws.set_weather(WeatherSystemClass.WeatherType.TROPICAL_RAIN)
	dn.set_time(14.0)
	_check(dn.sky_material.get_shader_parameter("overcast_factor") > 0.7, "Tropical Rain must activate sky overcast")
	_check(dn.sky_material.get_shader_parameter("storm_darkness") > 0.7, "Tropical Rain must darken storm deck")

	ws.set_weather(WeatherSystemClass.WeatherType.AURORA_NIGHT)
	_check(absf(dn.time_of_day - 23.5) < 0.05, "Aurora Night weather must set midnight sky")
	_check(dn.sky_material.get_shader_parameter("aurora_intensity") > 0.9, "Aurora Night must drive aurora_intensity > 0.9")

	ws.set_weather(WeatherSystemClass.WeatherType.CLEAR_SUNNY)
	dn.set_time(12.0)
	_check(dn.sky_material.get_shader_parameter("overcast_factor") < 0.05, "Clear Sunny must clear overcast")
	print("  ✓ Weather overcast, storm darkness, and Aurora Borealis shader synchronization verified")

	dummy_anchor.queue_free()
	ws.queue_free()
	dn.queue_free()

	if _has_failed:
		quit(1)
		return

	print("\n=================================================================")
	print("🎉 ALL SPHERICAL SKY & DAY/NIGHT VISUAL CHECKS PASSED (100%)!")
	print("=================================================================\n")
	quit(0)
