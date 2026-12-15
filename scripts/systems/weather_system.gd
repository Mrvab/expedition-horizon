class_name WeatherSystem
extends Node3D

## WeatherSystem
## Manages dynamic open-world weather systems:
## - Clear Sunny (Golden atmospheric lighting)
## - Tropical Rainstorm (Screen/particle rain streaks, wet terrain puddles, storm sky & sheet lightning)
## - Alpine Blizzard (Horizontal snow flurries, low-temperature grip reduction, overcast whiteout)
## - Valley Inversion Fog (Thick blankets of low-lying fog in river valleys)
## - Aurora Borealis (Ethereal green-cyan-violet sky curtains at night)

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

@export var current_weather: WeatherType = WeatherType.CLEAR_SUNNY
@export var auto_weather_cycle: bool = true
@export var weather_duration_seconds: float = 120.0

var weather_timer: float = 0.0
var current_wetness: float = 0.0
var target_wetness: float = 0.0
var _last_pushed_wetness: float = -1.0

# Particle nodes
var rain_particles: CPUParticles3D
var snow_particles: CPUParticles3D

# References
var day_night_ref: Node3D
var target_vehicle_ref: Node3D

signal weather_changed(weather_name: String, weather_type: WeatherType)

func _ready() -> void:
	_setup_weather_particles()
	set_weather(current_weather)

func set_targets(day_night: Node3D, vehicle: Node3D) -> void:
	day_night_ref = day_night
	target_vehicle_ref = vehicle
	set_weather(current_weather)

func _setup_weather_particles() -> void:
	rain_particles = CPUParticles3D.new()
	rain_particles.name = "RainParticles"
	rain_particles.amount = 750
	rain_particles.lifetime = 0.7
	rain_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	rain_particles.emission_box_extents = Vector3(25.0, 1.0, 25.0)
	rain_particles.direction = Vector3(0.15, -1.0, 0.05).normalized()
	rain_particles.spread = 4.0
	rain_particles.gravity = Vector3(0, -32.0, 0)
	rain_particles.initial_velocity_min = 22.0
	rain_particles.initial_velocity_max = 30.0

	var rain_mat: StandardMaterial3D = StandardMaterial3D.new()
	rain_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rain_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rain_mat.albedo_color = Color(0.68, 0.80, 0.92, 0.25)

	var rain_box: BoxMesh = BoxMesh.new()
	rain_box.size = Vector3(0.02, 0.55, 0.02)
	rain_box.material = rain_mat
	rain_particles.mesh = rain_box
	rain_particles.emitting = false
	add_child(rain_particles)

	snow_particles = CPUParticles3D.new()
	snow_particles.name = "SnowParticles"
	snow_particles.amount = 600
	snow_particles.lifetime = 1.4
	snow_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	snow_particles.emission_box_extents = Vector3(30.0, 8.0, 30.0)
	snow_particles.direction = Vector3(0.85, -0.4, 0.25).normalized()
	snow_particles.spread = 15.0
	snow_particles.gravity = Vector3(12.0, -4.5, 3.0)
	snow_particles.initial_velocity_min = 8.0
	snow_particles.initial_velocity_max = 16.0

	var snow_mat: StandardMaterial3D = StandardMaterial3D.new()
	snow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	snow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	snow_mat.albedo_color = Color(0.95, 0.98, 1.0, 0.75)

	var snow_sphere: SphereMesh = SphereMesh.new()
	snow_sphere.radius = 0.06
	snow_sphere.height = 0.12
	snow_sphere.radial_segments = 4
	snow_sphere.rings = 2
	snow_sphere.material = snow_mat
	snow_particles.mesh = snow_sphere
	snow_particles.emitting = false
	add_child(snow_particles)

func _process(delta: float) -> void:
	if target_vehicle_ref and is_instance_valid(target_vehicle_ref):
		var rain_on: bool = (rain_particles != null and rain_particles.emitting)
		var snow_on: bool = (snow_particles != null and snow_particles.emitting)
		if rain_on or snow_on:
			var v_pos: Vector3 = target_vehicle_ref.global_position
			var up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
			var ref_axis: Vector3 = Vector3.UP if absf(up.y) < 0.95 else Vector3.FORWARD
			var tangent_fwd: Vector3 = (ref_axis - up * ref_axis.dot(up)).normalized()
			var tangent_east: Vector3 = tangent_fwd.cross(up).normalized()
			var local_basis: Basis = Basis(tangent_east, up, -tangent_fwd)
			if rain_on:
				rain_particles.global_position = v_pos + up * 16.0
				rain_particles.transform.basis = local_basis
				rain_particles.gravity = -up * 32.0
			if snow_on:
				snow_particles.global_position = v_pos + up * 8.0
				snow_particles.transform.basis = local_basis
				snow_particles.gravity = (-up * 5.0 + tangent_east * 10.0)

	if auto_weather_cycle:
		weather_timer += delta
		if weather_timer >= weather_duration_seconds:
			weather_timer = 0.0
			_cycle_to_next_weather()

	current_wetness = move_toward(current_wetness, target_wetness, 0.25 * delta)
	if absf(current_wetness - _last_pushed_wetness) > 0.002:
		_last_pushed_wetness = current_wetness
		_update_terrain_wetness(current_wetness)

func set_weather(w_type: WeatherType) -> void:
	current_weather = w_type
	weather_timer = 0.0

	if not rain_particles or not snow_particles:
		_setup_weather_particles()

	match current_weather:
		WeatherType.CLEAR_SUNNY:
			if rain_particles and is_inside_tree(): rain_particles.emitting = false
			if snow_particles and is_inside_tree(): snow_particles.emitting = false
			target_wetness = 0.0
			_push_weather_to_sky(0.0, 0.0, 0.00014, Color(0.65, 0.78, 0.92), 0.0, 0.0, false)

		WeatherType.TROPICAL_RAIN:
			if rain_particles and is_inside_tree(): rain_particles.emitting = true
			if snow_particles and is_inside_tree(): snow_particles.emitting = false
			target_wetness = 0.8
			_push_weather_to_sky(0.88, 0.85, 0.00034, Color(0.36, 0.44, 0.54), 0.85, 0.0, true)

		WeatherType.ALPINE_BLIZZARD:
			if rain_particles and is_inside_tree(): rain_particles.emitting = false
			if snow_particles and is_inside_tree(): snow_particles.emitting = true
			target_wetness = 0.3
			_push_weather_to_sky(0.92, 0.12, 0.00048, Color(0.82, 0.88, 0.94), 0.90, 0.0, false)

		WeatherType.VALLEY_FOG:
			if rain_particles and is_inside_tree(): rain_particles.emitting = false
			if snow_particles and is_inside_tree(): snow_particles.emitting = false
			target_wetness = 0.35
			_push_weather_to_sky(0.35, 0.05, 0.00058, Color(0.70, 0.78, 0.86), 0.85, 0.0, false)

		WeatherType.AURORA_NIGHT:
			if rain_particles and is_inside_tree(): rain_particles.emitting = false
			if snow_particles and is_inside_tree(): snow_particles.emitting = false
			target_wetness = 0.1
			_push_weather_to_sky(0.0, 0.0, 0.00018, Color(0.08, 0.28, 0.28), 0.45, 1.0, false)
			if day_night_ref and day_night_ref.has_method("set_time"):
				day_night_ref.set_time(23.5)

	weather_changed.emit(WEATHER_NAMES[current_weather], current_weather)

func cycle_weather_manual() -> void:
	_cycle_to_next_weather()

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
