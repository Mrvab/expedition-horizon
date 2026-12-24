class_name WeatherSystem
extends Node3D

## WeatherSystem
## Drives regional weather blended smoothly from EcosystemSimulator's drifting
## spherical weather fronts (rainstorms, blizzards, valley fog banks, auroras,
## clear high-pressure ridges). Uses low-overdraw GPUParticles3D quads scaled
## by PerformanceMonitor for locked 60 FPS on Intel Iris Xe.
## Pressing [Y] steers/spawns a matching front over the player's current region,
## after which it resumes drifting autonomously on planetary trade winds.

const Types = preload("res://scripts/ecosystem/ecosystem_types.gd")

enum WeatherType {
	CLEAR_SUNNY,
	TROPICAL_RAIN,
	ALPINE_BLIZZARD,
	VALLEY_FOG,
	AURORA_NIGHT
}

const WEATHER_NAMES: Dictionary = {
	WeatherType.CLEAR_SUNNY: "Clear & Sunny",
	WeatherType.TROPICAL_RAIN: "Tropical Rainstorm",
	WeatherType.ALPINE_BLIZZARD: "Alpine Blizzard",
	WeatherType.VALLEY_FOG: "Valley Inversion Fog",
	WeatherType.AURORA_NIGHT: "Aurora Borealis"
}

const MAX_RAIN_PARTICLES: int = 440
const MAX_SNOW_PARTICLES: int = 340

@export var current_weather: WeatherType = WeatherType.CLEAR_SUNNY
@export var auto_weather_cycle: bool = true
@export var weather_duration_seconds: float = 120.0

var weather_timer: float = 0.0
var current_wetness: float = 0.0
var target_wetness: float = 0.0
var _last_pushed_wetness: float = -1.0

# Continuous regional blend values (sampled from EcosystemSimulator when attached)
var local_rain_intensity: float = 0.0
var local_snow_intensity: float = 0.0
var local_fog_intensity: float = 0.0
var local_aurora_intensity: float = 0.0
var local_overcast: float = 0.0
var local_storm_darkness: float = 0.0
var local_lightning_active: bool = false
var _sample_accum: float = 0.25
var _last_manual_idx: int = 0
var _last_particle_scale: float = 1.0
var _is_headless: bool = false

# Particle nodes (GPUParticles3D on Vulkan/Forward+, fallback CPUParticles3D disabled headless)
var rain_particles: GPUParticles3D
var snow_particles: GPUParticles3D
var rain_proc_mat: ParticleProcessMaterial
var snow_proc_mat: ParticleProcessMaterial

# References
var day_night_ref: Node3D
var target_vehicle_ref: Node3D
var ecosystem_sim_ref: RefCounted = null
var biome_manager_ref: RefCounted = null
var perf_monitor_ref: Node = null

signal weather_changed(weather_name: String, weather_type: WeatherType)

func _ready() -> void:
	_is_headless = DisplayServer.get_name().to_lower().contains("headless")
	_setup_weather_particles()
	set_weather(current_weather)

func set_targets(day_night: Node3D, vehicle: Node3D) -> void:
	day_night_ref = day_night
	target_vehicle_ref = vehicle
	if ecosystem_sim_ref == null:
		set_weather(current_weather)

func set_ecosystem_refs(eco_sim: RefCounted, bm: RefCounted, pm: Node = null) -> void:
	ecosystem_sim_ref = eco_sim
	biome_manager_ref = bm
	perf_monitor_ref = pm
	_sample_accum = 1.0

func get_local_rain_intensity() -> float:
	return local_rain_intensity

func get_local_snow_intensity() -> float:
	return local_snow_intensity

func get_local_fog_intensity() -> float:
	return local_fog_intensity

func get_local_weather_label() -> String:
	return str(WEATHER_NAMES.get(current_weather, "Clear & Sunny"))

func _setup_weather_particles() -> void:
	if rain_particles and snow_particles:
		return

	# Rain: thin velocity-aligned translucent quads (vastly cheaper fillrate than 750 boxes)
	rain_particles = GPUParticles3D.new()
	rain_particles.name = "RainParticles"
	rain_particles.amount = MAX_RAIN_PARTICLES
	rain_particles.lifetime = 0.65
	rain_particles.preprocess = 0.2
	rain_particles.local_coords = true
	rain_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rain_particles.visibility_range_end = 48.0
	rain_particles.visibility_range_end_margin = 6.0
	rain_particles.amount_ratio = 0.0

	rain_proc_mat = ParticleProcessMaterial.new()
	rain_proc_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	rain_proc_mat.emission_box_extents = Vector3(18.0, 1.0, 18.0)
	rain_proc_mat.direction = Vector3(0.12, -1.0, 0.04).normalized()
	rain_proc_mat.spread = 3.5
	rain_proc_mat.gravity = Vector3(0.0, -32.0, 0.0)
	rain_proc_mat.initial_velocity_min = 24.0
	rain_proc_mat.initial_velocity_max = 32.0
	rain_particles.process_material = rain_proc_mat

	var rain_mat := StandardMaterial3D.new()
	rain_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rain_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rain_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	rain_mat.albedo_color = Color(0.68, 0.80, 0.94, 0.28)
	var rain_quad := QuadMesh.new()
	rain_quad.size = Vector2(0.025, 0.68)
	rain_quad.material = rain_mat
	rain_particles.draw_pass_1 = rain_quad
	rain_particles.emitting = false
	add_child(rain_particles)

	# Snow: small low-overdraw billboarded quads
	snow_particles = GPUParticles3D.new()
	snow_particles.name = "SnowParticles"
	snow_particles.amount = MAX_SNOW_PARTICLES
	snow_particles.lifetime = 1.65
	snow_particles.preprocess = 0.35
	snow_particles.local_coords = true
	snow_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	snow_particles.visibility_range_end = 48.0
	snow_particles.visibility_range_end_margin = 6.0
	snow_particles.amount_ratio = 0.0

	snow_proc_mat = ParticleProcessMaterial.new()
	snow_proc_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	snow_proc_mat.emission_box_extents = Vector3(22.0, 6.0, 22.0)
	snow_proc_mat.direction = Vector3(0.85, -0.45, 0.25).normalized()
	snow_proc_mat.spread = 14.0
	snow_proc_mat.gravity = Vector3(8.0, -4.2, 2.0)
	snow_proc_mat.initial_velocity_min = 6.0
	snow_proc_mat.initial_velocity_max = 12.0
	snow_particles.process_material = snow_proc_mat

	var snow_mat := StandardMaterial3D.new()
	snow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	snow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	snow_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	snow_mat.albedo_color = Color(0.95, 0.98, 1.0, 0.72)
	var snow_quad := QuadMesh.new()
	snow_quad.size = Vector2(0.09, 0.09)
	snow_quad.material = snow_mat
	snow_particles.draw_pass_1 = snow_quad
	snow_particles.emitting = false
	add_child(snow_particles)

func _process(delta: float) -> void:
	var p_scale: float = 1.0
	if perf_monitor_ref and is_instance_valid(perf_monitor_ref) and perf_monitor_ref.has_method("get_weather_particle_scale"):
		p_scale = clampf(float(perf_monitor_ref.get_weather_particle_scale()), 0.15, 1.0)
	_last_particle_scale = p_scale

	if ecosystem_sim_ref != null and target_vehicle_ref and is_instance_valid(target_vehicle_ref):
		_sample_accum += delta
		if _sample_accum >= 0.25:
			_sample_accum = 0.0
			_sample_regional_weather()
	elif auto_weather_cycle:
		weather_timer += delta
		if weather_timer >= weather_duration_seconds:
			weather_timer = 0.0
			_cycle_to_next_weather()

	# Align local GPU precipitation box ahead of camera/vehicle tangent plane
	if target_vehicle_ref and is_instance_valid(target_vehicle_ref):
		var want_rain: bool = (local_rain_intensity > 0.08)
		var want_snow: bool = (local_snow_intensity > 0.08)
		if rain_particles and is_inside_tree():
			if rain_particles.emitting != want_rain:
				rain_particles.emitting = want_rain
			rain_particles.amount_ratio = clampf(local_rain_intensity * p_scale, 0.0, 1.0) if want_rain else 0.0
		if snow_particles and is_inside_tree():
			if snow_particles.emitting != want_snow:
				snow_particles.emitting = want_snow
			snow_particles.amount_ratio = clampf(local_snow_intensity * p_scale, 0.0, 1.0) if want_snow else 0.0

		if want_rain or want_snow:
			var v_pos: Vector3 = target_vehicle_ref.global_position
			var up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
			var ref_axis: Vector3 = Vector3.UP if absf(up.y) < 0.95 else Vector3.FORWARD
			var tangent_fwd: Vector3 = (ref_axis - up * ref_axis.dot(up)).normalized()
			var tangent_east: Vector3 = tangent_fwd.cross(up).normalized()
			var local_basis := Basis(tangent_east, up, -tangent_fwd)
			if want_rain and rain_particles:
				rain_particles.global_position = v_pos + up * 13.0
				rain_particles.transform.basis = local_basis
			if want_snow and snow_particles:
				snow_particles.global_position = v_pos + up * 7.0
				snow_particles.transform.basis = local_basis

	current_wetness = move_toward(current_wetness, target_wetness, 0.22 * delta)
	if absf(current_wetness - _last_pushed_wetness) > 0.002:
		_last_pushed_wetness = current_wetness
		_update_terrain_wetness(current_wetness)

func _sample_regional_weather() -> void:
	var v_pos: Vector3 = target_vehicle_ref.global_position
	var u_dir: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
	var elev: float = maxf(0.0, v_pos.length() - 3000.0)
	var b_weights: Dictionary = {}
	if biome_manager_ref and biome_manager_ref.has_method("get_biome_info_3d"):
		var binfo: Dictionary = biome_manager_ref.get_biome_info_3d(u_dir)
		b_weights = binfo.get("weights", {})
	var sw: Dictionary = ecosystem_sim_ref.sample_weather_at(u_dir, elev, b_weights)

	local_rain_intensity = lerpf(local_rain_intensity, float(sw["rain"]), 0.45)
	local_snow_intensity = lerpf(local_snow_intensity, float(sw["snow"]), 0.45)
	local_fog_intensity = lerpf(local_fog_intensity, float(sw["fog"]), 0.45)
	local_aurora_intensity = lerpf(local_aurora_intensity, float(sw["aurora"]), 0.45)
	local_overcast = lerpf(local_overcast, float(sw["overcast"]), 0.45)
	local_storm_darkness = lerpf(local_storm_darkness, float(sw["storm_darkness"]), 0.45)
	local_lightning_active = bool(sw["lightning"])

	target_wetness = clampf(local_rain_intensity * 0.85 + local_snow_intensity * 0.30 + local_fog_intensity * 0.35, 0.0, 0.90)

	var fog_density: float = lerpf(0.00014, 0.00058, maxf(local_fog_intensity, maxf(local_snow_intensity * 0.78, local_rain_intensity * 0.48)))
	var fog_col := Color(0.65, 0.78, 0.92)
	if local_rain_intensity >= local_snow_intensity and local_rain_intensity > 0.15:
		fog_col = fog_col.lerp(Color(0.36, 0.44, 0.54), local_rain_intensity)
	elif local_snow_intensity > 0.15:
		fog_col = fog_col.lerp(Color(0.82, 0.88, 0.94), local_snow_intensity)
	elif local_fog_intensity > 0.15:
		fog_col = fog_col.lerp(Color(0.70, 0.78, 0.86), local_fog_intensity)
	elif local_aurora_intensity > 0.25:
		fog_col = fog_col.lerp(Color(0.08, 0.28, 0.28), local_aurora_intensity * 0.7)
	var fog_blend: float = clampf(maxf(local_rain_intensity, maxf(local_snow_intensity, maxf(local_fog_intensity, local_aurora_intensity * 0.5))), 0.0, 0.92)
	_push_weather_to_sky(local_overcast, local_storm_darkness, fog_density, fog_col, fog_blend, local_aurora_intensity, local_lightning_active)

	var new_wt: WeatherType = Types.weather_cell_to_legacy_type(int(sw["dominant_type"])) as WeatherType
	if new_wt != current_weather:
		current_weather = new_wt
		_last_manual_idx = int(current_weather)
		weather_changed.emit(WEATHER_NAMES[current_weather], current_weather)

func set_weather(w_type: WeatherType) -> void:
	current_weather = w_type
	_last_manual_idx = int(w_type)
	weather_timer = 0.0

	if not rain_particles or not snow_particles:
		_setup_weather_particles()

	match current_weather:
		WeatherType.CLEAR_SUNNY:
			local_rain_intensity = 0.0; local_snow_intensity = 0.0; local_fog_intensity = 0.0; local_aurora_intensity = 0.0
			local_overcast = 0.0; local_storm_darkness = 0.0; local_lightning_active = false
			if rain_particles and is_inside_tree(): rain_particles.emitting = false
			if snow_particles and is_inside_tree(): snow_particles.emitting = false
			target_wetness = 0.0
			_push_weather_to_sky(0.0, 0.0, 0.00014, Color(0.65, 0.78, 0.92), 0.0, 0.0, false)

		WeatherType.TROPICAL_RAIN:
			local_rain_intensity = 1.0; local_snow_intensity = 0.0; local_fog_intensity = 0.25; local_aurora_intensity = 0.0
			local_overcast = 0.88; local_storm_darkness = 0.85; local_lightning_active = true
			if rain_particles and is_inside_tree(): rain_particles.emitting = true
			if snow_particles and is_inside_tree(): snow_particles.emitting = false
			target_wetness = 0.8
			_push_weather_to_sky(0.88, 0.85, 0.00034, Color(0.36, 0.44, 0.54), 0.85, 0.0, true)

		WeatherType.ALPINE_BLIZZARD:
			local_rain_intensity = 0.0; local_snow_intensity = 1.0; local_fog_intensity = 0.35; local_aurora_intensity = 0.0
			local_overcast = 0.92; local_storm_darkness = 0.12; local_lightning_active = false
			if rain_particles and is_inside_tree(): rain_particles.emitting = false
			if snow_particles and is_inside_tree(): snow_particles.emitting = true
			target_wetness = 0.3
			_push_weather_to_sky(0.92, 0.12, 0.00048, Color(0.82, 0.88, 0.94), 0.90, 0.0, false)

		WeatherType.VALLEY_FOG:
			local_rain_intensity = 0.0; local_snow_intensity = 0.0; local_fog_intensity = 1.0; local_aurora_intensity = 0.0
			local_overcast = 0.35; local_storm_darkness = 0.05; local_lightning_active = false
			if rain_particles and is_inside_tree(): rain_particles.emitting = false
			if snow_particles and is_inside_tree(): snow_particles.emitting = false
			target_wetness = 0.35
			_push_weather_to_sky(0.35, 0.05, 0.00058, Color(0.70, 0.78, 0.86), 0.85, 0.0, false)

		WeatherType.AURORA_NIGHT:
			local_rain_intensity = 0.0; local_snow_intensity = 0.0; local_fog_intensity = 0.0; local_aurora_intensity = 1.0
			local_overcast = 0.0; local_storm_darkness = 0.0; local_lightning_active = false
			if rain_particles and is_inside_tree(): rain_particles.emitting = false
			if snow_particles and is_inside_tree(): snow_particles.emitting = false
			target_wetness = 0.1
			_push_weather_to_sky(0.0, 0.0, 0.00018, Color(0.08, 0.28, 0.28), 0.45, 1.0, false)
			if day_night_ref and day_night_ref.has_method("set_time"):
				day_night_ref.set_time(23.5)

	weather_changed.emit(WEATHER_NAMES[current_weather], current_weather)

## Pressing [Y] steers or spawns a matching regional weather front right over the player.
## After a brief settle window, the front resumes drifting autonomously on trade winds.
func cycle_weather_manual() -> void:
	var next_idx: int = (_last_manual_idx + 1) % 5
	_last_manual_idx = next_idx
	var next_wt: WeatherType = next_idx as WeatherType
	if ecosystem_sim_ref != null and target_vehicle_ref and is_instance_valid(target_vehicle_ref):
		var u_dir: Vector3 = target_vehicle_ref.global_position.normalized()
		if u_dir.length_squared() < 0.1:
			u_dir = Vector3.UP
		var cell_type: int = Types.legacy_type_to_weather_cell(int(next_wt))
		ecosystem_sim_ref.steer_or_spawn_weather_front(u_dir, cell_type, 560.0)
		_sample_accum = 1.0
		set_weather(next_wt)
		return
	set_weather(next_wt)

func _cycle_to_next_weather() -> void:
	var next_idx: int = (int(current_weather) + 1) % 5
	set_weather(next_idx as WeatherType)

func _update_terrain_wetness(wet: float) -> void:
	TerrainChunk.set_wetness_factor(wet)

func _push_weather_to_sky(
	overcast: float,
	storm_darkness: float,
	fog_density: float,
	fog_color: Color,
	fog_blend: float,
	aurora_override: float,
	enable_lightning: bool
) -> void:
	if day_night_ref and day_night_ref.has_method("set_weather_state"):
		day_night_ref.set_weather_state(
			overcast, storm_darkness, fog_density, fog_color, fog_blend, aurora_override, enable_lightning
		)
