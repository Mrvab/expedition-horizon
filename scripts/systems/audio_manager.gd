class_name AudioManager
extends Node

## AudioManager
## Multi-channel real-sample & procedural audio engine:
## - Per-car 7-band V8 multi-RPM engine crossfader (Firebird, Charger, Shelby) with load dynamics
## - Dedicated brake squeal/friction, handbrake/stop-bite, turbo boost, surface tire roll, skid/squeal, wind, water, and crash/scrape channels
## - Per-shot randomized pitch firearm banks (Pistol, AK-74, SPAS-12, L118A1, RPG-7 + spatial rocket loop & explosions)
## - Spatial zombie archetype audio (walker, runner, brute) & surface-matched player footsteps/parkour SFX
## - Multi-station In-Car Radio (Horizon Chillout, Synthwave Ridge, Ambient Wilderness, Off)

enum RadioStation {
	HORIZON_CHILLOUT,
	SYNTHWAVE_RIDGE,
	AMBIENT_WILDERNESS,
	OFF
}

const STATION_NAMES: Dictionary = {
	RadioStation.HORIZON_CHILLOUT: "📻 Station 1: Horizon Chillout",
	RadioStation.SYNTHWAVE_RIDGE: "📻 Station 2: Synthwave Ridge",
	RadioStation.AMBIENT_WILDERNESS: "📻 Station 3: Ambient Wilderness",
	RadioStation.OFF: "📻 Radio Off"
}

const AUDIO_ROOT: String = "res://assets/audio/"
const BAND_CENTER_RPMS: Array[float] = [850.0, 1550.0, 2350.0, 3250.0, 4250.0, 5350.0, 6450.0]

const WEAPON_PITCH_PROFILES: Dictionary = {
	"pistol_m1911": {"center": 1.00, "jitter": 0.055, "db": -1.5},
	"rifle_ak74": {"center": 1.00, "jitter": 0.060, "db": -2.0},
	"shotgun_spas12": {"center": 0.99, "jitter": 0.045, "db": -0.5},
	"sniper_l118a1": {"center": 1.00, "jitter": 0.042, "db": 0.0},
	"explosive_rpg7": {"center": 1.00, "jitter": 0.040, "db": 0.0},
}

# Dedicated channels & player pools
var _engine_band_players: Array[AudioStreamPlayer] = []
var turbo_player: AudioStreamPlayer
var road_roll_player: AudioStreamPlayer
var tire_surface_player: AudioStreamPlayer
var tire_skid_player: AudioStreamPlayer
var brake_friction_player: AudioStreamPlayer
var brake_squeal_player: AudioStreamPlayer
var scrape_player: AudioStreamPlayer
var wind_player: AudioStreamPlayer
var water_splash_player: AudioStreamPlayer
var radio_player: AudioStreamPlayer
var radio_playback: AudioStreamGeneratorPlayback

var _weapon_sfx_pool: Array[AudioStreamPlayer] = []
var _sfx_pool_2d: Array[AudioStreamPlayer] = []
var _sfx_pool_3d: Array[AudioStreamPlayer3D] = []
var _weapon_pool_cursor: int = 0
var _pool_2d_cursor: int = 0
var _pool_3d_cursor: int = 0

var sample_rate: float = 22050.0
var _channels_ready: bool = false
var _banks_loaded: bool = false

# Loaded audio banks
var _engine_banks: Dictionary = {} # profile_key -> Array[AudioStream]
var _weapon_banks: Dictionary = {} # weapon_key -> Array[AudioStream]
var _rpg_flight_stream: AudioStream
var _explosion_streams: Array[AudioStream] = []
var _reload_streams: Array[AudioStream] = []
var _reload_shotgun_stream: AudioStream
var _equip_streams: Array[AudioStream] = []
var _melee_swing_streams: Array[AudioStream] = []
var _melee_hit_streams: Array[AudioStream] = []
var _impact_metal_streams: Array[AudioStream] = []
var _impact_dirt_streams: Array[AudioStream] = []
var _impact_flesh_streams: Array[AudioStream] = []

var _turbo_boost_stream: AudioStream
var _ignition_streams: Array[AudioStream] = []
var _door_open_stream: AudioStream
var _door_close_stream: AudioStream
var _gear_shift_streams: Array[AudioStream] = []

var _tire_squeal_stream: AudioStream
var _tire_skid_stream: AudioStream
var _road_asphalt_stream: AudioStream
var _surface_tire_streams: Dictionary = {} # int -> AudioStream
var _brake_squeal_stream: AudioStream
var _brake_friction_stream: AudioStream
var _handbrake_engage_stream: AudioStream
var _brake_stop_bite_stream: AudioStream
var _wind_rush_stream: AudioStream
var _water_wade_stream: AudioStream
var _water_splash_streams: Array[AudioStream] = []

var _crash_light_streams: Array[AudioStream] = []
var _crash_med_streams: Array[AudioStream] = []
var _crash_heavy_streams: Array[AudioStream] = []
var _metal_scrape_stream: AudioStream

var _zombie_groan_streams: Array[AudioStream] = []
var _zombie_groan_runner_streams: Array[AudioStream] = []
var _zombie_attack_streams: Array[AudioStream] = []
var _zombie_death_streams: Array[AudioStream] = []
var _zombie_hit_streams: Array[AudioStream] = []

var _step_grass_streams: Array[AudioStream] = []
var _step_stone_streams: Array[AudioStream] = []
var _step_mud_streams: Array[AudioStream] = []
var _step_snow_streams: Array[AudioStream] = []
var _step_water_streams: Array[AudioStream] = []
var _jump_streams: Array[AudioStream] = []
var _land_streams: Array[AudioStream] = []
var _dash_streams: Array[AudioStream] = []
var _slide_streams: Array[AudioStream] = []
var _hurt_streams: Array[AudioStream] = []

# Engine & vehicle state (kept compatible with unit tests)
var active_engine_profile: String = "firebird"
var target_rpm: float = 900.0
var smoothed_rpm: float = 900.0
var engine_volume: float = 0.65
var current_engine_load: float = 0.0
var engine_muted: bool = false

# Tire / Brake / Telemetry state
var is_skidding: bool = false
var skid_intensity: float = 0.0
var current_speed_kmh: float = 0.0
var current_speed_ratio: float = 0.0
var current_surface_type: int = 1
var current_brake_amount: float = 0.0
var current_handbrake: bool = false
var _prev_handbrake: bool = false
var current_boost_active: bool = false
var current_gear: int = 1
var _prev_gear: int = 1
var _gear_shift_cooldown: float = 0.0
var current_scrape_amount: float = 0.0
var _prev_speed_kmh: float = 0.0
var _brake_bite_cooldown: float = 0.0

# Water state
var in_water: bool = false
var _was_in_water: bool = false
var water_intensity: float = 0.0

# Per-shot randomization & test telemetry
var last_weapon_pitch_scale: float = 1.0
var last_weapon_stream_path: String = ""
var last_weapon_pitch_history: Array[float] = []
var _last_clip_indices: Dictionary = {}
var _zombie_groan_timer: float = 0.0
var _zombie_hit_timer: float = 0.0
var _channel_gains: Dictionary = {}

# Radio state (procedural generator preserved)
var current_station: RadioStation = RadioStation.HORIZON_CHILLOUT
var radio_phase: float = 0.0
var radio_step_timer: float = 0.0
var radio_note_index: int = 0
var chill_notes: Array[float] = [130.81, 155.56, 196.00, 233.08, 261.63, 311.13, 392.00]
var synthwave_bass: Array[float] = [65.41, 73.42, 82.41, 98.00, 110.00, 130.81, 146.83, 164.81]
var ambient_pads: Array[float] = [87.31, 116.54, 130.81, 174.61, 196.00, 261.63]
var _reusable_buffer: PackedVector2Array = PackedVector2Array()

signal radio_station_changed(station_name: String)

func _ready() -> void:
	_load_banks()
	_init_audio_channels()

func _enter_tree() -> void:
	if _channels_ready:
		_start_continuous_loops()

func _exit_tree() -> void:
	var single_players: Array = [
		turbo_player, road_roll_player, tire_surface_player, tire_skid_player,
		brake_friction_player, brake_squeal_player, scrape_player, wind_player,
		water_splash_player, radio_player,
	]
	for pool in [_engine_band_players, _weapon_sfx_pool, _sfx_pool_2d, _sfx_pool_3d, single_players]:
		for p in pool:
			if is_instance_valid(p):
				p.stop()
				p.stream = null
	radio_playback = null
	_engine_banks.clear()
	_weapon_banks.clear()
	_surface_tire_streams.clear()
	_rpg_flight_stream = null
	_explosion_streams.clear()
	_reload_streams.clear()
	_reload_shotgun_stream = null
	_equip_streams.clear()
	_melee_swing_streams.clear()
	_melee_hit_streams.clear()
	_impact_metal_streams.clear()
	_impact_dirt_streams.clear()
	_impact_flesh_streams.clear()
	_turbo_boost_stream = null
	_ignition_streams.clear()
	_door_open_stream = null
	_door_close_stream = null
	_gear_shift_streams.clear()
	_tire_squeal_stream = null
	_tire_skid_stream = null
	_road_asphalt_stream = null
	_brake_squeal_stream = null
	_brake_friction_stream = null
	_handbrake_engage_stream = null
	_brake_stop_bite_stream = null
	_wind_rush_stream = null
	_water_wade_stream = null
	_water_splash_streams.clear()
	_crash_light_streams.clear()
	_crash_med_streams.clear()
	_crash_heavy_streams.clear()
	_metal_scrape_stream = null
	_zombie_groan_streams.clear()
	_zombie_groan_runner_streams.clear()
	_zombie_attack_streams.clear()
	_zombie_death_streams.clear()
	_zombie_hit_streams.clear()
	_step_grass_streams.clear()
	_step_stone_streams.clear()
	_step_mud_streams.clear()
	_step_snow_streams.clear()
	_step_water_streams.clear()
	_jump_streams.clear()
	_land_streams.clear()
	_dash_streams.clear()
	_slide_streams.clear()
	_hurt_streams.clear()
	_channels_ready = false
	_banks_loaded = false

func _load_ogg(rel_path: String, force_loop: bool = false) -> AudioStream:
	var full_path: String = AUDIO_ROOT + rel_path
	if not ResourceLoader.exists(full_path):
		return null
	var stream: AudioStream = ResourceLoader.load(full_path)
	if stream and force_loop and "loop" in stream:
		stream.loop = true
	return stream

func _load_ogg_list(rel_paths: Array, force_loop: bool = false) -> Array[AudioStream]:
	var arr: Array[AudioStream] = []
	for p in rel_paths:
		var s: AudioStream = _load_ogg(str(p), force_loop)
		if s:
			arr.append(s)
	return arr

func _load_banks() -> void:
	if _banks_loaded:
		return
	_banks_loaded = true

	# Weapons & Combat (one canonical single-shot clip per firearm; subtle pitch variation per shot)
	_weapon_banks["pistol_m1911"] = _load_ogg_list(["weapons/pistol_01.ogg"])
	_weapon_banks["rifle_ak74"] = _load_ogg_list(["weapons/ak74_03.ogg"])
	_weapon_banks["shotgun_spas12"] = _load_ogg_list(["weapons/shotgun_03.ogg"])
	_weapon_banks["sniper_l118a1"] = _load_ogg_list(["weapons/sniper_01.ogg"])
	_weapon_banks["explosive_rpg7"] = _load_ogg_list(["weapons/rpg_launch_01.ogg"])

	_rpg_flight_stream = _load_ogg("weapons/rpg_flight_loop.ogg", true)
	_explosion_streams = _load_ogg_list(["explosions/explosion_01.ogg", "explosions/explosion_02.ogg", "explosions/explosion_03.ogg"])
	_reload_streams = _load_ogg_list(["weapons/reload_02.ogg"])
	_reload_shotgun_stream = _load_ogg("weapons/reload_shotgun.ogg")
	_equip_streams = _load_ogg_list(["weapons/equip_01.ogg", "weapons/equip_02.ogg"])
	_melee_swing_streams = _load_ogg_list(["weapons/melee_swing_01.ogg", "weapons/melee_swing_02.ogg"])
	_melee_hit_streams = _load_ogg_list(["weapons/melee_hit_01.ogg", "weapons/melee_hit_02.ogg"])
	_impact_metal_streams = _load_ogg_list(["weapons/bullet_impact_metal_01.ogg", "weapons/bullet_impact_metal_02.ogg"])
	_impact_dirt_streams = _load_ogg_list(["weapons/bullet_impact_dirt_01.ogg", "weapons/bullet_impact_dirt_02.ogg"])
	_impact_flesh_streams = _load_ogg_list(["weapons/bullet_impact_flesh_01.ogg", "weapons/bullet_impact_flesh_02.ogg"])

	# Per-Car V8 Engine RPM Banks
	for profile_key in ["firebird", "charger", "shelby"]:
		var rpm_paths: Array = []
		for band in range(1, 8):
			rpm_paths.append("vehicles/engines/%s_rpm_%d.ogg" % [profile_key, band])
		_engine_banks[profile_key] = _load_ogg_list(rpm_paths, true)

	_turbo_boost_stream = _load_ogg("vehicles/engines/turbo_boost_loop.ogg", true)
	_ignition_streams = _load_ogg_list(["vehicles/engines/ignition_01.ogg", "vehicles/engines/ignition_02.ogg"])
	_door_open_stream = _load_ogg("vehicles/engines/door_open.ogg")
	_door_close_stream = _load_ogg("vehicles/engines/door_close.ogg")
	_gear_shift_streams = _load_ogg_list(["vehicles/engines/gear_shift_01.ogg", "vehicles/engines/gear_shift_02.ogg", "vehicles/engines/gear_shift_03.ogg"])

	# Tires & Brakes
	_tire_squeal_stream = _load_ogg("vehicles/tires/tire_squeal_loop.ogg", true)
	_tire_skid_stream = _load_ogg("vehicles/tires/tire_skid_loop.ogg", true)
	_road_asphalt_stream = _load_ogg("vehicles/tires/road_asphalt_loop.ogg", true)
	_surface_tire_streams[0] = _load_ogg("vehicles/tires/surface_mud_loop.ogg", true)
	_surface_tire_streams[1] = _load_ogg("vehicles/tires/surface_gravel_loop.ogg", true)
	_surface_tire_streams[2] = _load_ogg("vehicles/tires/surface_rock_loop.ogg", true)
	_surface_tire_streams[3] = _load_ogg("vehicles/tires/surface_snow_loop.ogg", true)

	_brake_squeal_stream = _load_ogg("vehicles/brakes/brake_squeal_loop.ogg", true)
	_brake_friction_stream = _load_ogg("vehicles/brakes/brake_friction_loop.ogg", true)
	_handbrake_engage_stream = _load_ogg("vehicles/brakes/handbrake_engage.ogg")
	_brake_stop_bite_stream = _load_ogg("vehicles/brakes/brake_stop_bite.ogg")

	_wind_rush_stream = _load_ogg("vehicles/ambience/wind_rush_loop.ogg", true)
	_water_wade_stream = _load_ogg("vehicles/ambience/water_wade_loop.ogg", true)
	_water_splash_streams = _load_ogg_list([
		"vehicles/ambience/water_splash_01.ogg",
		"vehicles/ambience/water_splash_02.ogg",
		"vehicles/ambience/water_splash_03.ogg",
	])

	# Crashes & Scrapes
	_crash_light_streams = _load_ogg_list(["crashes/crash_light_01.ogg", "crashes/crash_light_02.ogg", "crashes/crash_light_03.ogg"])
	_crash_med_streams = _load_ogg_list(["crashes/crash_med_01.ogg", "crashes/crash_med_02.ogg", "crashes/crash_med_03.ogg"])
	_crash_heavy_streams = _load_ogg_list([
		"crashes/crash_heavy_01.ogg",
		"crashes/crash_heavy_02.ogg",
		"crashes/crash_heavy_03.ogg",
		"crashes/crash_heavy_04.ogg",
	])
	_metal_scrape_stream = _load_ogg("crashes/metal_scrape_loop.ogg", true)

	# Zombies
	_zombie_groan_streams = _load_ogg_list([
		"zombies/groan_01.ogg", "zombies/groan_02.ogg", "zombies/groan_03.ogg",
		"zombies/groan_04.ogg", "zombies/groan_05.ogg",
	])
	_zombie_groan_runner_streams = _load_ogg_list(["zombies/groan_runner_01.ogg", "zombies/groan_runner_02.ogg"])
	_zombie_attack_streams = _load_ogg_list([
		"zombies/attack_01.ogg", "zombies/attack_02.ogg", "zombies/attack_03.ogg",
		"zombies/attack_04.ogg", "zombies/attack_05.ogg", "zombies/attack_06.ogg",
	])
	_zombie_death_streams = _load_ogg_list([
		"zombies/death_01.ogg", "zombies/death_02.ogg", "zombies/death_03.ogg", "zombies/death_04.ogg",
	])
	_zombie_hit_streams = _load_ogg_list(["zombies/hit_01.ogg", "zombies/hit_02.ogg", "zombies/hit_03.ogg"])

	# Player Locomotion
	_step_grass_streams = _load_ogg_list(["player/step_grass_01.ogg", "player/step_grass_02.ogg", "player/step_grass_03.ogg", "player/step_grass_04.ogg"])
	_step_stone_streams = _load_ogg_list(["player/step_stone_01.ogg", "player/step_stone_02.ogg", "player/step_stone_03.ogg", "player/step_stone_04.ogg"])
	_step_mud_streams = _load_ogg_list(["player/step_mud_01.ogg", "player/step_mud_02.ogg", "player/step_mud_03.ogg"])
	_step_snow_streams = _load_ogg_list(["player/step_snow_01.ogg", "player/step_snow_02.ogg", "player/step_snow_03.ogg"])
	_step_water_streams = _load_ogg_list(["player/step_water_01.ogg", "player/step_water_02.ogg", "player/step_water_03.ogg"])
	_jump_streams = _load_ogg_list(["player/jump_01.ogg", "player/jump_02.ogg"])
	_land_streams = _load_ogg_list(["player/land_01.ogg", "player/land_02.ogg"])
	_dash_streams = _load_ogg_list(["player/dash_01.ogg", "player/dash_02.ogg"])
	_slide_streams = _load_ogg_list(["player/slide_01.ogg", "player/slide_02.ogg"])
	_hurt_streams = _load_ogg_list(["player/hurt_01.ogg", "player/hurt_02.ogg", "player/hurt_03.ogg"])

func _make_loop_player(node_name: String, stream: AudioStream = null, initial_db: float = -80.0) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.stream = stream
	p.volume_db = initial_db
	add_child(p)
	return p

func _init_audio_channels() -> void:
	if _channels_ready:
		return
	_channels_ready = true

	# 7-band V8 multi-RPM players
	var bank: Array = _engine_banks.get(active_engine_profile, [])
	for i in range(7):
		var s: AudioStream = bank[i] if i < bank.size() else null
		_engine_band_players.append(_make_loop_player("EngineBand_%d" % (i + 1), s, -80.0))

	# Vehicle continuous channels
	turbo_player = _make_loop_player("TurboBoost", _turbo_boost_stream, -80.0)
	road_roll_player = _make_loop_player("RoadRoll", _road_asphalt_stream, -80.0)
	tire_surface_player = _make_loop_player("TireSurface", _surface_tire_streams.get(1, null), -80.0)
	tire_skid_player = _make_loop_player("TireSkid", _tire_squeal_stream, -80.0)
	brake_friction_player = _make_loop_player("BrakeFriction", _brake_friction_stream, -80.0)
	brake_squeal_player = _make_loop_player("BrakeSqueal", _brake_squeal_stream, -80.0)
	scrape_player = _make_loop_player("MetalScrape", _metal_scrape_stream, -80.0)
	wind_player = _make_loop_player("WindRush", _wind_rush_stream, -80.0)
	water_splash_player = _make_loop_player("WaterWade", _water_wade_stream, -80.0)

	# In-car procedural radio channel
	radio_player = AudioStreamPlayer.new()
	radio_player.name = "RadioPlayer"
	var gen_radio := AudioStreamGenerator.new()
	gen_radio.mix_rate = sample_rate
	gen_radio.buffer_length = 0.12
	radio_player.stream = gen_radio
	radio_player.volume_db = -14.0
	add_child(radio_player)

	# Dedicated polyphonic 2D firearm shot pool (never starved by footsteps/impacts/vehicle SFX)
	for i in range(16):
		var pw := AudioStreamPlayer.new()
		pw.name = "WeaponSFX_%02d" % i
		add_child(pw)
		_weapon_sfx_pool.append(pw)

	# Polyphonic 2D oneshot pool (player movement, reloads, UI, vehicle cues)
	for i in range(16):
		var p2 := AudioStreamPlayer.new()
		p2.name = "SFX2D_%02d" % i
		add_child(p2)
		_sfx_pool_2d.append(p2)

	# Polyphonic 3D spatial pool (zombies, impacts, crashes, explosions)
	for i in range(12):
		var p3 := AudioStreamPlayer3D.new()
		p3.name = "SFX3D_%02d" % i
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p3.unit_size = 10.0
		p3.max_distance = 90.0
		add_child(p3)
		_sfx_pool_3d.append(p3)

	_start_continuous_loops()

func _start_continuous_loops() -> void:
	if not is_inside_tree():
		return
	var loop_players: Array = []
	loop_players.append_array(_engine_band_players)
	loop_players.append_array([
		turbo_player, road_roll_player, tire_surface_player,
		tire_skid_player, brake_friction_player, brake_squeal_player,
		scrape_player, wind_player, water_splash_player
	])
	for p in loop_players:
		if p and p.stream and not p.playing:
			p.play()

	if radio_player and not radio_player.playing:
		radio_player.play()
		radio_playback = radio_player.get_stream_playback() as AudioStreamGeneratorPlayback

func set_vehicle_engine_profile(profile_key: String) -> void:
	_load_banks()
	if not _engine_banks.has(profile_key):
		return
	active_engine_profile = profile_key
	if not _channels_ready:
		return
	var bank: Array = _engine_banks[profile_key]
	for i in range(mini(_engine_band_players.size(), bank.size())):
		var p: AudioStreamPlayer = _engine_band_players[i]
		p.stream = bank[i]
		if is_inside_tree() and p.stream:
			p.play()

func set_engine_muted(muted: bool) -> void:
	engine_muted = muted
	if radio_player:
		if muted or current_station == RadioStation.OFF:
			radio_player.volume_db = -80.0
			if radio_player.playing:
				radio_player.stop()
		elif is_inside_tree():
			radio_player.volume_db = -14.0
			if not radio_player.playing:
				radio_player.play()
				radio_playback = radio_player.get_stream_playback() as AudioStreamGeneratorPlayback

func get_rpg_flight_stream() -> AudioStream:
	_load_banks()
	return _rpg_flight_stream

func update_vehicle_audio(
	speed_kmh: float,
	rpm: float,
	engine_load: float = 1.0,
	drifting: bool = false,
	top_speed: float = 120.0,
	is_in_water: bool = false,
	surface_type: int = 1,
	brake_amount: float = 0.0,
	handbrake_active: bool = false,
	is_boosting: bool = false,
	gear: int = 1,
	scrape_amount: float = 0.0
) -> void:
	target_rpm = rpm
	current_speed_kmh = speed_kmh
	current_surface_type = surface_type
	current_engine_load = lerpf(current_engine_load, clampf(engine_load, 0.0, 1.0), 0.22)
	current_speed_ratio = clampf(speed_kmh / maxf(top_speed, 1.0), 0.0, 1.35)
	is_skidding = drifting
	skid_intensity = move_toward(skid_intensity, (1.0 if is_skidding else 0.0), 0.14)

	current_brake_amount = lerpf(current_brake_amount, clampf(brake_amount, 0.0, 1.0), 0.25)
	current_handbrake = handbrake_active
	current_boost_active = is_boosting
	current_scrape_amount = lerpf(current_scrape_amount, clampf(scrape_amount, 0.0, 1.0), 0.25)

	in_water = is_in_water
	var target_water_vol: float = (clampf(speed_kmh / 38.0, 0.22, 1.0) if in_water else 0.0)
	water_intensity = move_toward(water_intensity, target_water_vol, 0.16)

	# Engine loudness from load & speed (coasting downhill <= 0.26, accelerating up to 0.65)
	if current_engine_load > 0.12:
		engine_volume = lerpf(0.32, 0.65, current_engine_load)
	else:
		engine_volume = lerpf(0.16, 0.26, current_speed_ratio)

	# Edge-triggered vehicle audio cues
	if not engine_muted and _channels_ready and is_inside_tree():
		if gear != _prev_gear and _prev_gear >= 0 and _gear_shift_cooldown <= 0.0:
			_gear_shift_cooldown = 0.22
			var shift_s: AudioStream = _pick_random("gear_shift", _gear_shift_streams)
			if shift_s:
				_play_2d_clip(shift_s, -9.0, randf_range(0.92, 1.08))
		_prev_gear = gear

		if handbrake_active and not _prev_handbrake and speed_kmh > 3.5:
			if _handbrake_engage_stream:
				_play_2d_clip(_handbrake_engage_stream, -7.5, randf_range(0.95, 1.06))
		_prev_handbrake = handbrake_active

		if brake_amount > 0.35 and _prev_speed_kmh > 6.5 and speed_kmh <= 6.5 and _brake_bite_cooldown <= 0.0:
			_brake_bite_cooldown = 0.65
			if _brake_stop_bite_stream:
				_play_2d_clip(_brake_stop_bite_stream, -8.5, randf_range(0.92, 1.08))
		_prev_speed_kmh = speed_kmh

	if in_water and not _was_in_water and speed_kmh > 9.0 and _channels_ready and is_inside_tree():
		var splash_s: AudioStream = _pick_random("water_splash", _water_splash_streams)
		if splash_s:
			_play_2d_clip(splash_s, -4.5, randf_range(0.92, 1.10))
	_was_in_water = in_water

func _process(delta: float) -> void:
	if _gear_shift_cooldown > 0.0:
		_gear_shift_cooldown = maxf(0.0, _gear_shift_cooldown - delta)
	if _brake_bite_cooldown > 0.0:
		_brake_bite_cooldown = maxf(0.0, _brake_bite_cooldown - delta)
	if _zombie_groan_timer > 0.0:
		_zombie_groan_timer = maxf(0.0, _zombie_groan_timer - delta)
	if _zombie_hit_timer > 0.0:
		_zombie_hit_timer = maxf(0.0, _zombie_hit_timer - delta)

	if not _channels_ready:
		return

	_update_engine_bands(delta)
	_update_vehicle_channels(delta)
	_fill_radio_buffer(delta)

func _smooth_channel(player: AudioStreamPlayer, linear_vol: float, pitch: float, delta: float) -> void:
	if not player or not player.stream:
		return
	var target_gain: float = clampf(linear_vol, 0.0, 1.4)
	var key: int = player.get_instance_id()
	var cur_gain: float = float(_channel_gains.get(key, 0.0))
	var rate: float = 24.0 if target_gain > cur_gain else 18.0
	cur_gain = lerpf(cur_gain, target_gain, clampf(delta * rate, 0.24, 1.0))
	_channel_gains[key] = cur_gain

	var is_silent: bool = (cur_gain < 0.001)
	player.volume_db = -80.0 if is_silent else linear_to_db(cur_gain)
	if is_silent:
		if target_gain <= 0.0005 and player.playing:
			player.stop()
		return
	player.pitch_scale = lerpf(player.pitch_scale, clampf(pitch, 0.45, 2.0), clampf(delta * 18.0, 0.16, 1.0))
	if is_inside_tree() and cur_gain >= 0.004 and not player.playing:
		player.play()

func _update_engine_bands(delta: float) -> void:
	if _engine_band_players.is_empty():
		return
	if engine_muted:
		for p in _engine_band_players:
			_smooth_channel(p, 0.0, p.pitch_scale, delta)
		return

	smoothed_rpm = lerpf(smoothed_rpm, clampf(target_rpm, 700.0, 7400.0), clampf(delta * 14.0, 0.05, 1.0))
	var master_amp: float = engine_volume * (0.95 + current_engine_load * 0.25)

	# Compute equal-power piecewise crossfade across the 7 recorded RPM bands
	for i in range(BAND_CENTER_RPMS.size()):
		var p: AudioStreamPlayer = _engine_band_players[i]
		if not p.stream:
			continue
		var weight: float = 0.0
		var c: float = BAND_CENTER_RPMS[i]
		if i == 0 and smoothed_rpm <= c:
			weight = 1.0
		elif i == BAND_CENTER_RPMS.size() - 1 and smoothed_rpm >= c:
			weight = 1.0
		else:
			if i > 0 and smoothed_rpm >= BAND_CENTER_RPMS[i - 1] and smoothed_rpm <= c:
				weight = (smoothed_rpm - BAND_CENTER_RPMS[i - 1]) / (c - BAND_CENTER_RPMS[i - 1])
			elif i < BAND_CENTER_RPMS.size() - 1 and smoothed_rpm >= c and smoothed_rpm <= BAND_CENTER_RPMS[i + 1]:
				weight = (BAND_CENTER_RPMS[i + 1] - smoothed_rpm) / (BAND_CENTER_RPMS[i + 1] - c)

		var band_gain: float = sqrt(clampf(weight, 0.0, 1.0)) * master_amp
		var pitch: float = clampf(smoothed_rpm / c, 0.68, 1.42)
		_smooth_channel(p, band_gain, pitch, delta)

func _update_vehicle_channels(delta: float) -> void:
	if engine_muted:
		# Player is on foot: mute vehicle-only channels, keep gentle slide/water/sprint wind
		_smooth_channel(turbo_player, 0.0, 1.0, delta)
		_smooth_channel(road_roll_player, 0.0, 1.0, delta)
		_smooth_channel(tire_surface_player, 0.0, 1.0, delta)
		_smooth_channel(brake_friction_player, 0.0, 1.0, delta)
		_smooth_channel(brake_squeal_player, 0.0, 1.0, delta)
		_smooth_channel(scrape_player, 0.0, 1.0, delta)

		var slide_vol: float = skid_intensity * 0.22 if is_skidding else 0.0
		if tire_skid_player and _tire_skid_stream and tire_skid_player.stream != _tire_skid_stream:
			tire_skid_player.stream = _tire_skid_stream
		_smooth_channel(tire_skid_player, slide_vol, 0.95, delta)
		_smooth_channel(wind_player, maxf(0.0, current_speed_ratio - 0.55) * 0.14, 0.90, delta)
		_smooth_channel(water_splash_player, water_intensity * 0.38 if in_water else 0.0, 1.0, delta)
		return

	# Driving mode channels
	var spd_norm: float = clampf(current_speed_kmh / 120.0, 0.0, 1.25)

	# 1. Surface tire rolling noise & asphalt drone
	var desired_surf: AudioStream = _surface_tire_streams.get(current_surface_type, _surface_tire_streams.get(1, null))
	if tire_surface_player and desired_surf and tire_surface_player.stream != desired_surf:
		tire_surface_player.stream = desired_surf
		if is_inside_tree():
			tire_surface_player.play()
	var roll_vol: float = smoothstep(4.0, 65.0, current_speed_kmh) * (0.20 if current_surface_type == 1 else 0.28)
	var asphalt_vol: float = smoothstep(8.0, 90.0, current_speed_kmh) * 0.14
	_smooth_channel(tire_surface_player, roll_vol, 0.78 + spd_norm * 0.45, delta)
	_smooth_channel(road_roll_player, asphalt_vol, 0.85 + spd_norm * 0.35, delta)

	# 2. Tire Drift Squeal vs Loose Gravel/Mud/Snow Skid
	var use_squeal: bool = (current_surface_type == 1 or current_surface_type == 2) and (current_speed_kmh > 18.0 or current_handbrake)
	var desired_skid_stream: AudioStream = _tire_squeal_stream if use_squeal else _tire_skid_stream
	if tire_skid_player and desired_skid_stream and tire_skid_player.stream != desired_skid_stream:
		tire_skid_player.stream = desired_skid_stream
		if is_inside_tree():
			tire_skid_player.play()
	var skid_vol: float = skid_intensity * clampf(0.22 + spd_norm * 0.36, 0.0, 0.58)
	_smooth_channel(tire_skid_player, skid_vol, 0.88 + spd_norm * 0.26, delta)

	# 3. Dedicated Brakes (pad friction + high brake squeal under heavy speed braking)
	var brake_active: bool = current_brake_amount > 0.05 and current_speed_kmh > 2.5
	var fric_vol: float = current_brake_amount * smoothstep(2.0, 35.0, current_speed_kmh) * 0.34 if brake_active else 0.0
	var squeal_gate: float = clampf((current_brake_amount - 0.32) / 0.68, 0.0, 1.0)
	var squeal_speed: float = smoothstep(5.0, 22.0, current_speed_kmh) * (1.0 - smoothstep(85.0, 130.0, current_speed_kmh) * 0.55)
	var brk_squeal_vol: float = squeal_gate * squeal_speed * 0.24 if brake_active else 0.0
	_smooth_channel(brake_friction_player, fric_vol, 0.85 + spd_norm * 0.30, delta)
	_smooth_channel(brake_squeal_player, brk_squeal_vol, 0.94 + squeal_gate * 0.14, delta)

	# 4. Turbo Boost
	var boost_vol: float = 0.42 if current_boost_active else 0.0
	_smooth_channel(turbo_player, boost_vol, 0.90 + clampf(smoothed_rpm / 6500.0, 0.0, 1.0) * 0.26, delta)

	# 5. Metal Scrape, Wind, Water Wading
	_smooth_channel(scrape_player, current_scrape_amount * 0.46, randf_range(0.96, 1.04) if current_scrape_amount > 0.05 else 1.0, delta)
	var wind_vol: float = smoothstep(0.28, 1.05, current_speed_ratio) * 0.30
	_smooth_channel(wind_player, wind_vol, 0.78 + current_speed_ratio * 0.45, delta)
	var wade_vol: float = water_intensity * 0.50 if in_water else 0.0
	_smooth_channel(water_splash_player, wade_vol, 0.88 + spd_norm * 0.25, delta)

# ==============================================================================
# PICKER & POOL HELPERS
# ==============================================================================

func _pick_random(bank_key: String, streams: Array[AudioStream]) -> AudioStream:
	if streams.is_empty():
		return null
	if streams.size() == 1:
		return streams[0]
	var prev_idx: int = int(_last_clip_indices.get(bank_key, -1))
	var idx: int = randi() % streams.size()
	if idx == prev_idx:
		idx = (idx + 1 + (randi() % (streams.size() - 1))) % streams.size()
	_last_clip_indices[bank_key] = idx
	return streams[idx]

func _play_from_2d_pool(pool: Array[AudioStreamPlayer], cursor: int, stream: AudioStream, vol_db: float, pitch: float) -> int:
	if not stream or pool.is_empty() or not is_inside_tree():
		return cursor
	var chosen: AudioStreamPlayer = null
	var next_cursor: int = cursor
	for i in range(pool.size()):
		var cand: AudioStreamPlayer = pool[(cursor + i) % pool.size()]
		if not cand.playing:
			chosen = cand
			next_cursor = (cursor + i + 1) % pool.size()
			break
	if not chosen:
		chosen = pool[cursor % pool.size()]
		next_cursor = (cursor + 1) % pool.size()
		if chosen.playing:
			chosen.stop()
	chosen.stream = stream
	chosen.volume_db = vol_db
	chosen.pitch_scale = pitch
	chosen.play()
	return next_cursor

func _play_weapon_clip(stream: AudioStream, vol_db: float = 0.0, pitch: float = 1.0) -> void:
	_weapon_pool_cursor = _play_from_2d_pool(_weapon_sfx_pool, _weapon_pool_cursor, stream, vol_db, pitch)

func _play_2d_clip(stream: AudioStream, vol_db: float = 0.0, pitch: float = 1.0) -> void:
	_pool_2d_cursor = _play_from_2d_pool(_sfx_pool_2d, _pool_2d_cursor, stream, vol_db, pitch)

func _play_3d_clip(stream: AudioStream, world_pos: Vector3, vol_db: float = 0.0, pitch: float = 1.0, unit_size: float = 10.0, max_dist: float = 85.0) -> void:
	if not stream or not is_inside_tree():
		return
	if world_pos == Vector3.ZERO or _sfx_pool_3d.is_empty():
		_play_2d_clip(stream, vol_db, pitch)
		return
	var chosen: AudioStreamPlayer3D = null
	for i in range(_sfx_pool_3d.size()):
		var cand: AudioStreamPlayer3D = _sfx_pool_3d[(_pool_3d_cursor + i) % _sfx_pool_3d.size()]
		if not cand.playing:
			chosen = cand
			_pool_3d_cursor = (_pool_3d_cursor + i + 1) % _sfx_pool_3d.size()
			break
	if not chosen:
		chosen = _sfx_pool_3d[_pool_3d_cursor]
		_pool_3d_cursor = (_pool_3d_cursor + 1) % _sfx_pool_3d.size()
		if chosen.playing:
			chosen.stop()
	chosen.stream = stream
	chosen.global_position = world_pos
	chosen.unit_size = unit_size
	chosen.max_distance = max_dist
	chosen.volume_db = vol_db
	chosen.pitch_scale = pitch
	chosen.play()

# ==============================================================================
# PUBLIC WEAPON, PLAYER, ZOMBIE & CRASH SFX EVENTS
# ==============================================================================

func play_weapon_fire_sfx(weapon_key: String, _world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	var profile: Dictionary = WEAPON_PITCH_PROFILES.get(weapon_key, {"center": 1.0, "jitter": 0.05, "db": -1.5})
	var center: float = float(profile["center"])
	var jitter: float = float(profile["jitter"])

	# Guarantee subtle per-shot pitch randomization distinct from the previous shot
	var pitch: float = center + randf_range(-jitter, jitter)
	for _retry in range(6):
		if absf(pitch - last_weapon_pitch_scale) >= 0.015:
			break
		pitch = center + randf_range(-jitter, jitter)
	if absf(pitch - last_weapon_pitch_scale) < 0.015:
		var dir_sign: float = 1.0 if last_weapon_pitch_scale <= center else -1.0
		pitch = clampf(last_weapon_pitch_scale + dir_sign * maxf(0.016, jitter * 0.55), center - jitter, center + jitter)
	last_weapon_pitch_scale = pitch
	last_weapon_pitch_history.append(pitch)
	if last_weapon_pitch_history.size() > 16:
		last_weapon_pitch_history.remove_at(0)

	var bank: Array = _weapon_banks.get(weapon_key, _weapon_banks.get("pistol_m1911", []))
	var stream: AudioStream = null
	for item in bank:
		if item is AudioStream:
			stream = item
			break
	if stream:
		last_weapon_stream_path = stream.resource_path
		_play_weapon_clip(stream, float(profile["db"]), pitch)

func play_npc_weapon_fire_sfx(weapon_key: String, world_pos: Vector3) -> void:
	_load_banks()
	if weapon_key == "fire_axe":
		var m_stream: AudioStream = _pick_random("npc_melee", _melee_swing_streams)
		if m_stream:
			_play_3d_clip(m_stream, world_pos, -5.0, randf_range(0.92, 1.08), 10.0, 45.0)
		return
	var profile: Dictionary = WEAPON_PITCH_PROFILES.get(weapon_key, {"center": 1.0, "jitter": 0.05, "db": -1.5})
	var bank: Array = _weapon_banks.get(weapon_key, _weapon_banks.get("pistol_m1911", []))
	var stream: AudioStream = null
	for item in bank:
		if item is AudioStream:
			stream = item
			break
	if stream:
		var p: float = float(profile["center"]) + randf_range(-float(profile["jitter"]), float(profile["jitter"]))
		_play_3d_clip(stream, world_pos, float(profile["db"]) - 4.5, p, 14.0, 120.0)

func play_explosion_sfx(world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("explosion", _explosion_streams)
	if stream:
		_play_3d_clip(stream, world_pos, 2.5, randf_range(0.90, 1.08), 26.0, 240.0)

func play_bullet_impact_sfx(world_pos: Vector3, is_flesh: bool = false, is_metal: bool = false) -> void:
	_load_banks()
	var stream: AudioStream
	if is_flesh:
		stream = _pick_random("imp_flesh", _impact_flesh_streams)
	elif is_metal:
		stream = _pick_random("imp_metal", _impact_metal_streams)
	else:
		stream = _pick_random("imp_dirt", _impact_dirt_streams)
	if stream:
		_play_3d_clip(stream, world_pos, -4.5, randf_range(0.88, 1.12), 8.0, 75.0)

func play_reload_sfx(weapon_key: String = "") -> void:
	_load_banks()
	var stream: AudioStream = _reload_shotgun_stream if ("shotgun" in weapon_key and _reload_shotgun_stream) else _pick_random("reload", _reload_streams)
	if stream:
		_play_2d_clip(stream, -3.5, randf_range(0.94, 1.06))

func play_weapon_equip_sfx() -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("equip", _equip_streams)
	if stream:
		_play_2d_clip(stream, -5.0, randf_range(0.95, 1.07))

func play_melee_swing_sfx() -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("melee_swing", _melee_swing_streams)
	if stream:
		_play_2d_clip(stream, -3.5, randf_range(0.90, 1.10))

func play_melee_hit_sfx(world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("melee_hit", _melee_hit_streams)
	if stream:
		_play_3d_clip(stream, world_pos, -2.5, randf_range(0.88, 1.10), 8.0, 50.0)

func play_footstep(is_running: bool, wading: bool = false, surface_type: int = 1) -> void:
	_load_banks()
	var stream: AudioStream
	if wading:
		stream = _pick_random("step_water", _step_water_streams)
	else:
		match surface_type:
			0:
				stream = _pick_random("step_mud", _step_mud_streams)
			2:
				stream = _pick_random("step_stone", _step_stone_streams)
			3:
				stream = _pick_random("step_snow", _step_snow_streams)
			_:
				stream = _pick_random("step_grass", _step_grass_streams)
	if stream:
		var vol: float = -7.0 if is_running else -11.5
		_play_2d_clip(stream, vol, randf_range(0.90, 1.12))

func play_jump_sfx(is_running_jump: bool) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("jump", _jump_streams)
	if stream:
		_play_2d_clip(stream, -6.5, randf_range(1.00, 1.12) if is_running_jump else randf_range(0.92, 1.04))

func play_land_sfx(impact_speed_kmh: float) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("land", _land_streams)
	if stream:
		var strength: float = clampf(impact_speed_kmh / 36.0, 0.25, 1.0)
		_play_2d_clip(stream, lerpf(-12.0, -3.5, strength), randf_range(0.88, 1.06))

func play_dash_sfx(is_air_dash: bool) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("dash", _dash_streams)
	if stream:
		_play_2d_clip(stream, -4.5, 1.08 if is_air_dash else randf_range(0.94, 1.04))

func play_slide_sfx() -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("slide", _slide_streams)
	if stream:
		_play_2d_clip(stream, -6.0, randf_range(0.92, 1.08))

func play_player_hurt_sfx() -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("hurt", _hurt_streams)
	if stream:
		_play_2d_clip(stream, -2.5, randf_range(0.93, 1.07))

func _zombie_variant_pitch(variant: int) -> float:
	match variant:
		1: # Runner
			return randf_range(1.08, 1.24)
		2: # Brute
			return randf_range(0.68, 0.82)
		_: # Walker
			return randf_range(0.90, 1.06)

func play_zombie_groan_sfx(variant: int = 0, world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	if _zombie_groan_timer > 0.0:
		return
	_zombie_groan_timer = 0.22
	var bank: Array[AudioStream] = _zombie_groan_runner_streams if (variant == 1 and not _zombie_groan_runner_streams.is_empty()) else _zombie_groan_streams
	var stream: AudioStream = _pick_random("z_groan", bank)
	if stream:
		_play_3d_clip(stream, world_pos, -6.0, _zombie_variant_pitch(variant), 10.0, 60.0)

func play_zombie_attack_sfx(variant: int = 0, world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("z_attack", _zombie_attack_streams)
	if stream:
		_play_3d_clip(stream, world_pos, -3.5, _zombie_variant_pitch(variant), 11.0, 65.0)

func play_zombie_hit_sfx(variant: int = 0, world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	if _zombie_hit_timer > 0.0:
		return
	_zombie_hit_timer = 0.04
	var stream: AudioStream = _pick_random("z_hit", _zombie_hit_streams)
	if stream:
		_play_3d_clip(stream, world_pos, -4.0, _zombie_variant_pitch(variant), 9.0, 55.0)

func play_zombie_death_sfx(variant: int = 0, world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("z_death", _zombie_death_streams)
	if stream:
		_play_3d_clip(stream, world_pos, -3.5, _zombie_variant_pitch(variant), 10.0, 65.0)

func play_npc_hit_sfx(world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("imp_flesh", _impact_flesh_streams)
	if stream:
		_play_3d_clip(stream, world_pos, -4.5, randf_range(0.92, 1.08), 9.0, 50.0)

func play_npc_death_sfx(world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("hurt", _hurt_streams)
	if stream:
		_play_3d_clip(stream, world_pos, -3.5, randf_range(0.86, 1.02), 11.0, 65.0)

func play_vehicle_door_sfx(entering: bool) -> void:
	_load_banks()
	var stream: AudioStream = _door_open_stream if entering else _door_close_stream
	if stream:
		_play_2d_clip(stream, -5.0, randf_range(0.95, 1.05))

func play_vehicle_ignition_sfx(profile_key: String = "firebird") -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("ignition", _ignition_streams)
	if stream:
		var pitch: float = 1.06 if profile_key == "shelby" else (0.94 if profile_key == "charger" else 1.00)
		_play_2d_clip(stream, -4.5, pitch * randf_range(0.97, 1.03))

func play_vehicle_crash_sfx(impact_speed_ms: float, world_pos: Vector3 = Vector3.ZERO) -> void:
	_load_banks()
	var stream: AudioStream
	var vol_db: float = -3.0
	if impact_speed_ms >= 18.0:
		stream = _pick_random("crash_h", _crash_heavy_streams)
		vol_db = 1.5
	elif impact_speed_ms >= 9.0:
		stream = _pick_random("crash_m", _crash_med_streams)
		vol_db = -1.0
	else:
		stream = _pick_random("crash_l", _crash_light_streams)
		vol_db = lerpf(-10.0, -3.5, clampf(impact_speed_ms / 9.0, 0.0, 1.0))
	if stream:
		_play_3d_clip(stream, world_pos, vol_db, randf_range(0.90, 1.10), 16.0, 140.0)

func play_vehicle_land_sfx(impact_speed: float) -> void:
	_load_banks()
	var stream: AudioStream = _pick_random("crash_l", _crash_light_streams)
	if stream:
		var vol_db: float = lerpf(-11.0, -3.5, clampf(impact_speed / 22.0, 0.0, 1.0))
		_play_2d_clip(stream, vol_db, randf_range(0.84, 0.98))

# ==============================================================================
# PROCEDURAL IN-CAR RADIO (PRESERVED)
# ==============================================================================

func _get_buffer(count: int) -> PackedVector2Array:
	if _reusable_buffer.size() != count:
		_reusable_buffer.resize(count)
	return _reusable_buffer

func _fill_radio_buffer(delta: float) -> void:
	if engine_muted or current_station == RadioStation.OFF:
		if radio_player:
			radio_player.volume_db = -80.0
			if radio_player.playing:
				radio_player.stop()
		return
	if radio_player and is_inside_tree():
		radio_player.volume_db = -14.0
		if not radio_player.playing:
			radio_player.play()
			radio_playback = radio_player.get_stream_playback() as AudioStreamGeneratorPlayback
	if not radio_playback:
		return
	var to_fill: int = radio_playback.get_frames_available()
	if to_fill <= 0:
		return

	var step_time: float = 2.4
	var freq: float = 130.81

	match current_station:
		RadioStation.HORIZON_CHILLOUT:
			step_time = 2.6
			freq = chill_notes[radio_note_index % chill_notes.size()]
		RadioStation.SYNTHWAVE_RIDGE:
			step_time = 0.35
			freq = synthwave_bass[radio_note_index % synthwave_bass.size()]
		RadioStation.AMBIENT_WILDERNESS:
			step_time = 4.2
			freq = ambient_pads[radio_note_index % ambient_pads.size()]

	radio_step_timer += delta
	if radio_step_timer > step_time:
		radio_step_timer = 0.0
		radio_note_index += 1

	var phase_inc: float = (freq * TAU) / sample_rate
	var sample_buffer: PackedVector2Array = _get_buffer(to_fill)

	for i in range(to_fill):
		radio_phase = fmod(radio_phase + phase_inc, TAU)
		var note: float = 0.0
		if current_station == RadioStation.HORIZON_CHILLOUT:
			note = sin(radio_phase) * 0.4 + sin(radio_phase * 1.5) * 0.15 + sin(radio_phase * 0.5) * 0.2
			var env: float = clampf(1.0 - (radio_step_timer / step_time), 0.1, 1.0)
			note *= env * 0.14
		elif current_station == RadioStation.SYNTHWAVE_RIDGE:
			note = (fmod(radio_phase / PI, 2.0) - 1.0) * 0.22 + sin(radio_phase * 2.0) * 0.15
			var env: float = clampf(1.0 - (radio_step_timer / step_time), 0.2, 1.0)
			note *= env * 0.18
		else:
			note = sin(radio_phase) * 0.35 + sin(radio_phase * 0.5) * 0.3 + sin(radio_phase * 2.01) * 0.08
			note *= 0.12
		sample_buffer[i] = Vector2(note, note)

	radio_playback.push_buffer(sample_buffer)

func cycle_radio_station() -> String:
	var next_idx: int = (int(current_station) + 1) % 4
	current_station = next_idx as RadioStation
	if radio_player:
		if current_station == RadioStation.OFF or engine_muted:
			radio_player.volume_db = -80.0
			if radio_player.playing:
				radio_player.stop()
		elif is_inside_tree():
			radio_player.volume_db = -14.0
			if not radio_player.playing:
				radio_player.play()
				radio_playback = radio_player.get_stream_playback() as AudioStreamGeneratorPlayback
	var name_str: String = STATION_NAMES[current_station]
	radio_station_changed.emit(name_str)
	return name_str

func toggle_radio() -> void:
	cycle_radio_station()
