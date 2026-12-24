class_name DayNightCycle
extends Node3D

## DayNightCycle
## Dynamic 24-hour astronomical cycle oriented to the player's local surface normal
## on the 3000m spherical planet. Drives custom Rayleigh/Mie sky scattering,
## sun & moon directional shadows, twinkling starfield, Milky Way, Aurora Borealis,
## biome-responsive volumetric fog, weather overcast/lightning, and cloud lighting.

@export var day_length_seconds: float = 300.0 # 5 minutes for a full 24h day
@export var time_of_day: float = 9.5 # 0.0 to 24.0 hours (Starts at morning)
@export var cycle_active: bool = true
var world_day: float = 0.0 # Cumulative in-game days elapsed (persisted in meta.json)

@export_group("Nodes")
@export var sun_light: DirectionalLight3D
@export var world_environment: WorldEnvironment

const LowPolyCloudSystemClass = preload("res://scripts/systems/cloud_system.gd")
const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const SKY_SHADER_PATH: String = "res://assets/shaders/planetary_sky.gdshader"
const MOON_MESH_PATH: String = "res://assets/models/sky/moon_lowpoly.glb"
const MOON_SHADER_PATH: String = "res://assets/shaders/moon_celestial.gdshader"
const MOON_ORBIT_DISTANCE: float = 2350.0
const MOON_RADIUS_M: float = 95.0

var current_biome_weights: Dictionary = {"jungle": 0.0, "mountain": 0.0, "glacier": 0.0, "foothills": 1.0}
var sky_material: ShaderMaterial = null
var fallback_sky_material: ProceduralSkyMaterial = null
var cloud_system: LowPolyCloudSystemClass = null
var moon_node: MeshInstance3D = null
var moon_material: ShaderMaterial = null
var target_vehicle_ref: Node3D = null

# Weather integration state (smoothly lerped to avoid abrupt pops)
var target_weather_overcast: float = 0.0
var target_weather_storm_darkness: float = 0.0
var target_weather_fog_density: float = 0.00015
var target_weather_fog_blend: float = 0.0
var target_weather_fog_color: Color = Color(0.65, 0.78, 0.92)
var target_weather_aurora: float = 0.0
var weather_lightning_enabled: bool = false

var current_overcast: float = 0.0
var current_storm_darkness: float = 0.0
var current_aurora: float = 0.0
var current_weather_fog_blend: float = 0.0
var lightning_timer: float = 3.5
var lightning_flash: float = 0.0

var _default_ref_dir: Vector3 = Vector3(0.873074, -0.065733, -0.483137).normalized()
var _last_emitted_total_min: int = -1
var _uniform_accum: float = 0.0
var _last_light_ref_pos: Vector3 = Vector3.ZERO
var _force_light_sync: bool = true

signal time_changed(hours: float, time_string: String)

func _ready() -> void:
	_setup_environment()
	_update_lighting(0.0)

func set_target_vehicle(vehicle: Node3D) -> void:
	target_vehicle_ref = vehicle
	if cloud_system:
		cloud_system.set_target(vehicle)
	_force_light_sync = true
	_update_lighting(0.0)

func _setup_environment() -> void:
	if not sun_light:
		sun_light = DirectionalLight3D.new()
		sun_light.name = "SunLight"
		sun_light.shadow_enabled = true
		sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun_light.directional_shadow_max_distance = 110.0
		sun_light.light_energy = 1.0
		add_child(sun_light)

	if not cloud_system:
		cloud_system = LowPolyCloudSystemClass.new()
		cloud_system.name = "LowPolyCloudSystem"
		add_child(cloud_system)

	if not moon_node:
		_setup_3d_moon()

	if not world_environment:
		world_environment = WorldEnvironment.new()
		world_environment.name = "WorldEnvironment"

		var env: Environment = Environment.new()
		env.background_mode = Environment.BG_SKY

		var sky: Sky = Sky.new()
		var sh: Shader = load(SKY_SHADER_PATH) if ResourceLoader.exists(SKY_SHADER_PATH) else null
		if sh:
			sky_material = ShaderMaterial.new()
			sky_material.shader = sh
			sky.sky_material = sky_material
			sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
			sky.radiance_size = Sky.RADIANCE_SIZE_64
		else:
			fallback_sky_material = ProceduralSkyMaterial.new()
			fallback_sky_material.sky_top_color = Color(0.25, 0.45, 0.85)
			fallback_sky_material.sky_horizon_color = Color(0.65, 0.75, 0.9)
			sky.sky_material = fallback_sky_material

		env.sky = sky
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		env.ambient_light_sky_contribution = 0.85
		env.ambient_light_energy = 0.85
		env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

		# Gentle horizon haze tuned for 3000m planetary curvature (low fog_sky_affect preserves vivid sky colors)
		env.fog_enabled = true
		env.fog_light_color = Color(0.65, 0.78, 0.92)
		env.fog_density = 0.00014
		env.fog_aerial_perspective = 0.25
		env.fog_sky_affect = 0.12

		# Keep glow disabled to prevent Intel Iris Xe Vulkan driver bloom blowout and black speckles
		env.glow_enabled = false

		# Filmic tonemapping for balanced sunrise/sunset dynamic range
		env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
		env.tonemap_exposure = 1.0

		world_environment.environment = env
		add_child(world_environment)

func _setup_3d_moon() -> void:
	if not ResourceLoader.exists(MOON_MESH_PATH):
		return
	var moon_scn: PackedScene = load(MOON_MESH_PATH)
	if not moon_scn:
		return
	var inst: Node = moon_scn.instantiate()
	var extracted_mesh: Mesh = _extract_first_mesh(inst)
	inst.queue_free()
	if not extracted_mesh:
		return

	moon_node = MeshInstance3D.new()
	moon_node.name = "SketchfabLowPolyMoon"
	moon_node.mesh = extracted_mesh
	moon_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	moon_node.extra_cull_margin = 5000.0
	moon_node.scale = Vector3.ONE * MOON_RADIUS_M

	var sh: Shader = load(MOON_SHADER_PATH) if ResourceLoader.exists(MOON_SHADER_PATH) else null
	if sh:
		moon_material = ShaderMaterial.new()
		moon_material.shader = sh
		moon_node.material_override = moon_material
	add_child(moon_node)

func _extract_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and node.mesh:
		return node.mesh
	for child in node.get_children():
		var m: Mesh = _extract_first_mesh(child)
		if m:
			return m
	return null

func _process(delta: float) -> void:
	if Input.is_action_just_pressed("time_toggle"):
		cycle_time_preset()

	if cycle_active:
		var hours_per_sec: float = 24.0 / maxf(day_length_seconds, 1.0)
		var d_hours: float = hours_per_sec * delta
		time_of_day = fmod(time_of_day + d_hours, 24.0)
		world_day += d_hours / 24.0
		_emit_time()

	# Keep sky, sun/moon orientation, and clouds aligned at 20Hz or immediately on movement/lightning
	_uniform_accum += delta
	var ref_now: Vector3 = _get_reference_position()
	var moved_far: bool = ref_now.distance_squared_to(_last_light_ref_pos) > 4.0
	if _force_light_sync or moved_far or lightning_flash > 0.001 or _uniform_accum >= 0.05:
		var step_dt: float = _uniform_accum if _uniform_accum > 0.0 else delta
		_uniform_accum = 0.0
		_force_light_sync = false
		_last_light_ref_pos = ref_now
		_update_lighting(step_dt)

func set_time(hours: float) -> void:
	time_of_day = fmod(hours + 24.0, 24.0)
	_force_light_sync = true
	_update_lighting(0.0)
	_emit_time(true)

func get_world_day() -> float:
	return world_day

func set_world_day(days: float) -> void:
	world_day = maxf(0.0, days)

func advance_days(delta_days: float) -> void:
	if delta_days <= 0.0:
		return
	world_day += delta_days
	time_of_day = fmod(time_of_day + delta_days * 24.0, 24.0)
	_force_light_sync = true
	_update_lighting(0.0)
	_emit_time(true)

## Advances time forward to target_hour while incrementing cumulative world_day accurately.
func advance_to_time_of_day(target_hour: float) -> void:
	var norm_target: float = fmod(target_hour + 24.0, 24.0)
	var delta_h: float = fmod(norm_target - time_of_day + 24.0, 24.0)
	if delta_h < 0.01:
		delta_h = 24.0
	world_day += delta_h / 24.0
	time_of_day = norm_target
	_force_light_sync = true
	_update_lighting(0.0)
	_emit_time(true)

func cycle_time_preset() -> void:
	if time_of_day < 5.5:
		set_time(6.35) # Sunrise
	elif time_of_day < 11.5:
		set_time(12.2) # Noon
	elif time_of_day < 17.5:
		set_time(18.1) # Golden Sunset
	elif time_of_day < 21.0:
		set_time(22.8) # Starry Night
	else:
		set_time(6.35) # Sunrise

func set_biome_weights(weights: Dictionary) -> void:
	current_biome_weights = weights

func set_weather_state(
	overcast: float,
	storm_darkness: float,
	fog_density: float,
	fog_color: Color,
	fog_blend: float,
	aurora_override: float,
	enable_lightning: bool
) -> void:
	target_weather_overcast = clampf(overcast, 0.0, 1.0)
	target_weather_storm_darkness = clampf(storm_darkness, 0.0, 1.0)
	target_weather_fog_density = fog_density
	target_weather_fog_color = fog_color
	target_weather_fog_blend = clampf(fog_blend, 0.0, 1.0)
	target_weather_aurora = clampf(aurora_override, 0.0, 1.0)
	weather_lightning_enabled = enable_lightning
	_force_light_sync = true

func _get_reference_position() -> Vector3:
	if is_inside_tree():
		var vp := get_viewport()
		if vp:
			var cam := vp.get_camera_3d()
			if cam and is_instance_valid(cam) and cam.global_position.length_squared() > 100.0:
				return cam.global_position
	if target_vehicle_ref and is_instance_valid(target_vehicle_ref) and target_vehicle_ref.global_position.length_squared() > 100.0:
		return target_vehicle_ref.global_position
	return _default_ref_dir * (BiomeManagerClass.PLANET_RADIUS + 25.0)

func _compute_local_frame(ref_pos: Vector3) -> Dictionary:
	var local_up: Vector3 = ref_pos.normalized()
	if local_up.is_zero_approx():
		local_up = Vector3.UP

	# Pole-safe smoothly blended tangent frame (zero discontinuity near North/South poles)
	var pole_blend: float = clampf((absf(local_up.y) - 0.88) / 0.10, 0.0, 1.0)
	var ref_axis: Vector3 = Vector3.UP.lerp(Vector3.FORWARD, pole_blend).normalized()
	var local_east: Vector3 = ref_axis.cross(local_up).normalized()
	var local_north: Vector3 = local_up.cross(local_east).normalized()

	return {
		"up": local_up,
		"east": local_east,
		"north": local_north
	}

func _update_lighting(delta: float) -> void:
	if not sun_light:
		return

	var ref_pos: Vector3 = _get_reference_position()
	var frame: Dictionary = _compute_local_frame(ref_pos)
	var local_up: Vector3 = frame["up"]
	var local_east: Vector3 = frame["east"]
	var local_north: Vector3 = frame["north"]

	var altitude_m: float = maxf(ref_pos.length() - BiomeManagerClass.PLANET_RADIUS, 6.0)
	var horizon_dip: float = -clampf(sqrt(2.0 * altitude_m / BiomeManagerClass.PLANET_RADIUS) * 0.85, 0.05, 0.18)

	# 0h = Midnight, 6h = East Sunrise, 12h = High Noon, 18h = West Sunset
	var sun_rad: float = ((time_of_day - 6.0) / 24.0) * TAU
	var sun_dir: Vector3 = (
		local_east * cos(sun_rad)
		+ local_up * (sin(sun_rad) * 0.93)
		- local_north * (sin(sun_rad) * 0.36)
	).normalized()

	# Moon trails ~162 deg opposite sun on a tilted celestial arc
	var moon_rad: float = sun_rad + PI - 0.32
	var moon_dir: Vector3 = (
		local_east * cos(moon_rad)
		+ local_up * (sin(moon_rad) * 0.86)
		+ local_north * (sin(moon_rad) * 0.42)
	).normalized()

	var sun_elevation: float = sun_dir.dot(local_up)
	var is_day_light: bool = sun_elevation > -0.05

	# Smooth weather parameters & optional storm sheet lightning
	var w_lerp: float = 1.0 if delta <= 0.0 else clampf(2.2 * delta, 0.0, 1.0)
	current_overcast = lerpf(current_overcast, target_weather_overcast, w_lerp)
	current_storm_darkness = lerpf(current_storm_darkness, target_weather_storm_darkness, w_lerp)
	current_weather_fog_blend = lerpf(current_weather_fog_blend, target_weather_fog_blend, w_lerp)

	var g_w: float = current_biome_weights.get("glacier", 0.0)
	var j_w: float = current_biome_weights.get("jungle", 0.0)
	var m_w: float = current_biome_weights.get("mountain", 0.0)

	var biome_aurora: float = clampf((g_w - 0.15) / 0.5, 0.0, 1.0) * 0.85
	var desired_aurora: float = maxf(target_weather_aurora, biome_aurora)
	current_aurora = lerpf(current_aurora, desired_aurora, w_lerp)

	if weather_lightning_enabled and delta > 0.0:
		lightning_timer -= delta
		if lightning_timer <= 0.0:
			lightning_flash = randf_range(0.55, 0.95)
			lightning_timer = randf_range(4.5, 11.0)
		else:
			lightning_flash = move_toward(lightning_flash, 0.0, 3.8 * delta)
	else:
		lightning_flash = move_toward(lightning_flash, 0.0, 4.0 * delta) if delta > 0.0 else 0.0

	# Orient primary DirectionalLight3D in local spherical frame (never shining upward from underground)
	var active_dir: Vector3
	if is_day_light:
		var clamped_elev: float = maxf(sun_elevation, 0.08)
		var horiz_s: Vector3 = (sun_dir - local_up * sun_elevation).normalized()
		if horiz_s.is_zero_approx():
			horiz_s = local_east
		active_dir = (horiz_s * sqrt(maxf(1.0 - clamped_elev * clamped_elev, 0.0)) + local_up * clamped_elev).normalized()
	else:
		var moon_elev: float = moon_dir.dot(local_up)
		var clamped_m_elev: float = maxf(moon_elev, 0.18)
		var horiz_m: Vector3 = (moon_dir - local_up * moon_elev).normalized()
		if horiz_m.is_zero_approx():
			horiz_m = -local_east
		active_dir = (horiz_m * sqrt(maxf(1.0 - clamped_m_elev * clamped_m_elev, 0.0)) + local_up * clamped_m_elev).normalized()

	var beam_dir: Vector3 = -active_dir
	var light_up: Vector3 = local_up if absf(beam_dir.dot(local_up)) < 0.98 else local_north
	sun_light.transform.basis = Basis.looking_at(beam_dir, light_up)

	# Calibrated Lighting, Fog & Ambient Values across 24h cycle
	var target_light_energy: float = 0.0
	var target_light_color: Color = Color.WHITE
	var target_fog_color: Color = Color(0.65, 0.78, 0.92)
	var target_fog_density: float = 0.00014
	var target_ambient_energy: float = 0.85
	var target_exposure: float = 1.0

	var target_cloud_lit: Color = Color(0.98, 0.99, 1.0)
	var target_cloud_shadow: Color = Color(0.58, 0.68, 0.84)
	var target_horizon_haze: Color = Color(0.64, 0.82, 0.96)

	if sun_elevation > 0.22:
		# Crisp Daylight (morning -> high noon -> afternoon)
		var noon_t: float = clampf((sun_elevation - 0.22) / 0.70, 0.0, 1.0)
		target_light_energy = lerpf(1.02, 1.24, noon_t)
		target_light_color = Color(1.0, 0.94, 0.84).lerp(Color(1.0, 0.98, 0.94), noon_t)
		target_fog_color = Color(0.68, 0.80, 0.94).lerp(Color(0.72, 0.85, 0.96), noon_t)
		target_ambient_energy = lerpf(0.80, 0.92, noon_t)
		target_exposure = 1.0
		target_cloud_lit = Color(0.98, 0.98, 1.0)
		target_cloud_shadow = Color(0.56, 0.68, 0.85)
		target_horizon_haze = Color(0.64, 0.82, 0.96)
	elif sun_elevation > -0.06:
		# Golden Sunrise / Sunset & Twilight Transition
		var t: float = clampf((sun_elevation + 0.06) / 0.28, 0.0, 1.0)
		target_light_energy = lerpf(0.06, 1.02, smoothstep(0.02, 1.0, t))
		target_light_color = Color(0.95, 0.38, 0.16).lerp(Color(1.0, 0.84, 0.56), t)
		target_fog_color = Color(0.52, 0.36, 0.44).lerp(Color(0.86, 0.68, 0.55), t)
		target_ambient_energy = lerpf(0.58, 0.80, t)
		target_exposure = lerpf(1.06, 1.02, t)
		target_cloud_lit = Color(1.0, 0.62, 0.34).lerp(Color(1.0, 0.88, 0.70), t)
		target_cloud_shadow = Color(0.46, 0.32, 0.48).lerp(Color(0.62, 0.54, 0.70), t)
		target_horizon_haze = Color(0.56, 0.36, 0.46).lerp(Color(0.92, 0.64, 0.42), t)
	else:
		# Starry Night & Moonlight
		var night_t: float = clampf((-sun_elevation - 0.06) / 0.25, 0.0, 1.0)
		var moon_up_w: float = clampf((moon_dir.dot(local_up) + 0.05) / 0.35, 0.35, 1.0)
		target_light_energy = lerpf(0.06, 0.16, night_t) * moon_up_w
		target_light_color = Color(0.52, 0.66, 0.92) # Crisp silvery-blue moonlight
		target_fog_color = Color(0.05, 0.08, 0.15)
		target_fog_density = 0.00018
		target_ambient_energy = lerpf(0.58, 0.48, night_t)
		target_exposure = 1.08
		target_cloud_lit = Color(0.22, 0.31, 0.48)
		target_cloud_shadow = Color(0.035, 0.055, 0.115)
		target_horizon_haze = Color(0.045, 0.075, 0.140)

	# Biome Atmosphere Adjustments
	if j_w > 0.2:
		var j_fog: Color = Color(0.32, 0.52, 0.42) if is_day_light else Color(0.06, 0.12, 0.12)
		target_fog_color = target_fog_color.lerp(j_fog, j_w * 0.45)
		target_fog_density = lerpf(target_fog_density, 0.00024, j_w * 0.7)
	if m_w > 0.2:
		var m_fog: Color = Color(0.58, 0.70, 0.88) if is_day_light else Color(0.08, 0.11, 0.18)
		target_fog_color = target_fog_color.lerp(m_fog, m_w * 0.40)
	if g_w > 0.2:
		var g_fog: Color = Color(0.74, 0.90, 0.98) if is_day_light else Color(0.08, 0.24, 0.26)
		target_fog_color = target_fog_color.lerp(g_fog, g_w * 0.55)
		target_fog_density = lerpf(target_fog_density, 0.00028, g_w * 0.7)

	# Weather Adjustments (preserving dark/daylight consistency!)
	if current_overcast > 0.01:
		var storm_scale: float = 1.0 - (current_overcast * (0.35 + 0.35 * current_storm_darkness))
		target_light_energy *= storm_scale
		target_light_energy += lightning_flash * 0.65

		var storm_cloud_lit: Color = Color(0.55, 0.60, 0.68).lerp(Color(0.26, 0.30, 0.38), current_storm_darkness)
		var storm_cloud_sh: Color = Color(0.30, 0.35, 0.44).lerp(Color(0.12, 0.15, 0.21), current_storm_darkness)
		if not is_day_light:
			storm_cloud_lit *= 0.28
			storm_cloud_sh *= 0.28
		target_cloud_lit = target_cloud_lit.lerp(storm_cloud_lit, current_overcast * 0.85)
		target_cloud_shadow = target_cloud_shadow.lerp(storm_cloud_sh, current_overcast * 0.85)

	if current_weather_fog_blend > 0.01:
		var scaled_weather_fog: Color = target_weather_fog_color
		if not is_day_light:
			scaled_weather_fog *= Color(0.18, 0.22, 0.30)
		target_fog_color = target_fog_color.lerp(scaled_weather_fog, current_weather_fog_blend)
		target_fog_density = lerpf(target_fog_density, target_weather_fog_density, current_weather_fog_blend)
		target_horizon_haze = target_horizon_haze.lerp(scaled_weather_fog, current_weather_fog_blend * 0.75)

	if not is_day_light and current_aurora > 0.05:
		target_fog_color = target_fog_color.lerp(Color(0.08, 0.24, 0.24), current_aurora * 0.45)
		target_horizon_haze = target_horizon_haze.lerp(Color(0.08, 0.26, 0.28), current_aurora * 0.45)

	# Smoothly apply to lights, sky shader, environment, and clouds
	var lerp_t: float = 1.0 if delta <= 0.0 else clampf(5.0 * delta, 0.0, 1.0)
	sun_light.light_energy = lerpf(sun_light.light_energy, target_light_energy, lerp_t)
	sun_light.light_color = sun_light.light_color.lerp(target_light_color, lerp_t)

	if sky_material:
		sky_material.set_shader_parameter("local_up", local_up)
		sky_material.set_shader_parameter("local_north", local_north)
		sky_material.set_shader_parameter("local_east", local_east)
		sky_material.set_shader_parameter("sun_dir", sun_dir)
		sky_material.set_shader_parameter("moon_dir", moon_dir)
		sky_material.set_shader_parameter("sun_elevation", sun_elevation)
		sky_material.set_shader_parameter("horizon_dip", horizon_dip)
		sky_material.set_shader_parameter("time_hours", time_of_day)
		sky_material.set_shader_parameter("jungle_weight", j_w)
		sky_material.set_shader_parameter("mountain_weight", m_w)
		sky_material.set_shader_parameter("glacier_weight", g_w)
		sky_material.set_shader_parameter("overcast_factor", current_overcast)
		sky_material.set_shader_parameter("storm_darkness", current_storm_darkness)
		sky_material.set_shader_parameter("aurora_intensity", current_aurora)
		sky_material.set_shader_parameter("lightning_flash", lightning_flash)
		sky_material.set_shader_parameter("use_3d_moon", 1.0 if moon_node else 0.0)
	elif fallback_sky_material:
		fallback_sky_material.sky_top_color = fallback_sky_material.sky_top_color.lerp(target_horizon_haze, lerp_t)

	if moon_node and is_instance_valid(moon_node):
		var moon_elev_now: float = moon_dir.dot(local_up)
		moon_node.visible = (moon_elev_now > horizon_dip - 0.08)
		moon_node.position = ref_pos + moon_dir * MOON_ORBIT_DISTANCE
		var m_up: Vector3 = local_up if absf(moon_dir.dot(local_up)) < 0.98 else local_north
		moon_node.transform.basis = (Basis.looking_at(-moon_dir, m_up) * Basis(Vector3.UP, PI - 0.25)).scaled_local(Vector3.ONE * MOON_RADIUS_M)
		if moon_material:
			var sky_zenith_approx: Color = Color(0.018, 0.036, 0.088).lerp(Color(0.24, 0.54, 0.90), clampf((sun_elevation + 0.04) / 0.34, 0.0, 1.0))
			var oc_col: Color = Color(0.05, 0.07, 0.11).lerp(Color(0.55, 0.60, 0.68), clampf((sun_elevation + 0.05) / 0.30, 0.0, 1.0))
			moon_material.set_shader_parameter("sun_dir", sun_dir)
			moon_material.set_shader_parameter("local_up", local_up)
			moon_material.set_shader_parameter("sun_elevation", sun_elevation)
			moon_material.set_shader_parameter("overcast_factor", current_overcast)
			moon_material.set_shader_parameter("sky_back_color", Vector3(sky_zenith_approx.r, sky_zenith_approx.g, sky_zenith_approx.b))
			moon_material.set_shader_parameter("overcast_color", Vector3(oc_col.r, oc_col.g, oc_col.b))

	if world_environment and world_environment.environment:
		var env: Environment = world_environment.environment
		env.fog_light_color = env.fog_light_color.lerp(target_fog_color, lerp_t)
		env.fog_density = lerpf(env.fog_density, target_fog_density, lerp_t)
		env.ambient_light_energy = lerpf(env.ambient_light_energy, target_ambient_energy, lerp_t)
		env.tonemap_exposure = lerpf(env.tonemap_exposure, target_exposure, lerp_t)

	if cloud_system:
		var aurora_night_strength: float = current_aurora * clampf((-sun_elevation + 0.05) / 0.25, 0.0, 1.0)
		cloud_system.update_cloud_atmosphere(
			sun_dir,
			moon_dir,
			sun_elevation,
			target_cloud_lit,
			target_cloud_shadow,
			target_horizon_haze,
			current_overcast,
			aurora_night_strength,
			Color(0.14, 0.90, 0.62),
			lightning_flash
		)

func _emit_time(force: bool = false) -> void:
	var total_mins: int = int(time_of_day * 60.0)
	if not force and total_mins == _last_emitted_total_min:
		return
	_last_emitted_total_min = total_mins
	var hrs: int = (total_mins / 60) % 24
	var mins: int = total_mins % 60
	var time_str: String = "%02d:%02d" % [hrs, mins]
	time_changed.emit(time_of_day, time_str)
