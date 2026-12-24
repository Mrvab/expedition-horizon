class_name MainGame
extends Node3D

## MainGame
## Coordinates the continuous open world streaming, vehicle physics,
## dynamic day/night atmosphere, weather systems, procedural audio synthesis,
## topographic survey map, and Expedition Horizon HUD across a massive
## spherical planet (R=3000m) with rolling hills and alpine mountain massifs.

const WorldStreamerClass = preload("res://scripts/world/world_streamer.gd")
const VehicleControllerClass = preload("res://scripts/vehicles/vehicle_controller.gd")
const VehicleCameraClass = preload("res://scripts/vehicles/vehicle_camera.gd")
const PlayerCharacterClass = preload("res://scripts/player/player_character.gd")
const ZombieManagerClass = preload("res://scripts/enemies/zombie_manager.gd")
const NPCManagerClass = preload("res://scripts/npcs/npc_manager.gd")
const WeaponFXClass = preload("res://scripts/weapons/weapon_fx.gd")
const DayNightCycleClass = preload("res://scripts/systems/day_night_cycle.gd")
const WeatherSystemClass = preload("res://scripts/systems/weather_system.gd")
const AudioManagerClass = preload("res://scripts/systems/audio_manager.gd")
const GameHUDClass = preload("res://scripts/ui/hud.gd")
const ExpeditionMapClass = preload("res://scripts/ui/expedition_map.gd")
const PerformanceMonitorClass = preload("res://scripts/systems/performance_monitor.gd")
const VegetationSpawnerClass = preload("res://scripts/world/vegetation_spawner.gd")
const TerrainChunkClass = preload("res://scripts/world/terrain_chunk.gd")
const LushGrassSystemClass = preload("res://scripts/world/lush_grass_system.gd")
const SettlementManagerClass = preload("res://scripts/world/settlement_manager.gd")
const EnterableBuildingClass = preload("res://scripts/world/enterable_building.gd")
const DestructibleBuildingClass = preload("res://scripts/world/destructible_building.gd")
const BaseBuildManagerClass = preload("res://scripts/world/base_build_manager.gd")
const BuildableModuleClass = preload("res://scripts/world/buildable_module.gd")
const DestructionFXPoolClass = preload("res://scripts/systems/destruction_fx_pool.gd")
const DestructionNoiseAtlasClass = preload("res://scripts/systems/destruction_noise_atlas.gd")
const EcosystemSimulatorClass = preload("res://scripts/ecosystem/ecosystem_simulator.gd")
const EcosystemPersistenceClass = preload("res://scripts/ecosystem/ecosystem_persistence.gd")
const EcosystemProxyRendererClass = preload("res://scripts/ecosystem/ecosystem_proxy_renderer.gd")
const EcosystemHydratorClass = preload("res://scripts/ecosystem/ecosystem_hydrator.gd")
const WildlifeManagerClass = preload("res://scripts/wildlife/wildlife_manager.gd")

const PLAYER_SCENE: PackedScene = preload("res://scenes/player/player_character.tscn")
const VEHICLE_ENTER_DISTANCE: float = 4.8
const ENGINE_PROFILES: Array[String] = ["firebird", "charger", "shelby"]

var vehicle_scenes: Array[PackedScene] = [
	preload("res://scenes/vehicles/firebird_trans_am_71.tscn"),
	preload("res://scenes/vehicles/dodge_charger_69.tscn"),
	preload("res://scenes/vehicles/shelby_gt500_67.tscn")
]

var current_vehicle_index: int = 0
var active_vehicle: VehicleControllerClass
var player_character: PlayerCharacterClass
var zombie_manager: ZombieManagerClass
var npc_manager: NPCManagerClass
var weapon_fx: WeaponFXClass
var base_build_manager: BaseBuildManagerClass
var is_on_foot: bool = true
var world_streamer: WorldStreamerClass
var day_night: DayNightCycleClass
var weather_system: WeatherSystemClass
var vehicle_camera: VehicleCameraClass
var audio_manager: AudioManagerClass
var hud: GameHUDClass
var expedition_map: ExpeditionMapClass
var perf_monitor: PerformanceMonitorClass
var destruction_fx_pool: DestructionFXPoolClass
var ecosystem_sim: EcosystemSimulatorClass
var ecosystem_persistence: EcosystemPersistenceClass
var ecosystem_proxy_renderer: EcosystemProxyRendererClass
var ecosystem_hydrator: EcosystemHydratorClass
var wildlife_manager: WildlifeManagerClass
var _foot_hud_accum: float = 0.2
var _last_foot_check_pos: Vector3 = Vector3.ZERO
var _last_hud_on_foot: int = -1

func _ready() -> void:
	print("Initializing Expedition Horizon: Planetary Wilderness Driving...")
	_prewarm_shaders()
	VegetationSpawnerClass.preload_assets()
	SettlementManagerClass.preload_assets()
	ZombieManagerClass.preload_assets()
	NPCManagerClass.preload_assets()
	WildlifeManagerClass.preload_assets()
	_setup_subsystems()
	var spawn_pos: Vector3 = world_streamer.biome_manager.get_scenic_start_location()
	var spawn_rot: Basis = world_streamer.biome_manager.get_scenic_start_rotation()
	_spawn_vehicle(0, spawn_pos, Vector3.ZERO, spawn_rot)
	_spawn_player_character(spawn_pos, spawn_rot)
	_set_control_mode(true)
	_initial_world_load()

func _prewarm_shaders() -> void:
	var dummy_holder: Node3D = Node3D.new()
	dummy_holder.name = "ShaderPrewarmer"
	dummy_holder.position = Vector3(0, -500, 0)
	add_child(dummy_holder)

	var quad_mesh: QuadMesh = QuadMesh.new()
	quad_mesh.size = Vector2(0.1, 0.1)

	var mats: Array[Material] = [
		TerrainChunkClass._get_material(),
		TerrainChunkClass._get_water_material(),
		VegetationSpawnerClass.get_grass_material(),
		LushGrassSystemClass.get_prewarm_material()
	]

	for mat in mats:
		if mat:
			var mi: MeshInstance3D = MeshInstance3D.new()
			mi.mesh = quad_mesh
			mi.material_override = mat
			dummy_holder.add_child(mi)

	var vfx_items: Array[Dictionary] = WeaponFXClass.get_prewarm_materials()
	vfx_items.append(WeaponFXClass.get_debris_prewarm_item())
	EnterableBuildingClass.preload_manifest_and_assets()
	DestructibleBuildingClass.preload_assets()
	BuildableModuleClass.preload_assets()
	for db_item in DestructibleBuildingClass.get_prewarm_items():
		vfx_items.append(db_item)
	var _unused_noise_tex := DestructionNoiseAtlasClass.get_texture()
	for eb_item in EnterableBuildingClass.get_prewarm_items():
		vfx_items.append(eb_item)
	for dfx_item in DestructionFXPoolClass.get_prewarm_items():
		vfx_items.append(dfx_item)
	var ov_mat: ShaderMaterial = EnterableBuildingClass._get_damage_overlay_mat()
	if ov_mat:
		vfx_items.append({"mesh": quad_mesh, "mat": ov_mat})
	for vfx_item in vfx_items:
		var vmi := MeshInstance3D.new()
		vmi.mesh = vfx_item["mesh"]
		vmi.material_override = vfx_item["mat"]
		vmi.scale = Vector3.ONE * 0.05
		dummy_holder.add_child(vmi)

	var tree: SceneTree = get_tree()
	if not tree:
		if is_instance_valid(dummy_holder):
			dummy_holder.queue_free()
		return

	tree.process_frame.connect(func():
		var t: SceneTree = get_tree()
		if t:
			t.process_frame.connect(func():
				if is_instance_valid(dummy_holder):
					dummy_holder.queue_free()
			, CONNECT_ONE_SHOT)
		elif is_instance_valid(dummy_holder):
			dummy_holder.queue_free()
	, CONNECT_ONE_SHOT)

func _setup_subsystems() -> void:
	# 1. Day / Night & Sky Environment
	day_night = DayNightCycleClass.new()
	day_night.name = "DayNightCycle"
	add_child(day_night)

	# 2. Dynamic Weather System
	weather_system = WeatherSystemClass.new()
	weather_system.name = "WeatherSystem"
	add_child(weather_system)

	# 3. Continuous World Streamer + Persistent Destruction State
	world_streamer = WorldStreamerClass.new()
	world_streamer.name = "WorldStreamer"
	add_child(world_streamer)
	if not _is_script_test_runner():
		world_streamer.load_persisted_world("user://planet_save")
		if day_night and world_streamer.destruction_manager:
			day_night.set_world_day(world_streamer.destruction_manager.get_world_day())

	# 4. Procedural Audio Manager
	audio_manager = AudioManagerClass.new()
	audio_manager.name = "AudioManager"
	add_child(audio_manager)

	# 5. Dynamic Camera System
	vehicle_camera = VehicleCameraClass.new()
	vehicle_camera.name = "VehicleCamera"
	add_child(vehicle_camera)

	# 6. Expedition Horizon Driving & Telemetry HUD Overlay
	hud = GameHUDClass.new()
	hud.name = "GameHUD"
	add_child(hud)

	# 7. Cartographer's Topographic Survey Map
	expedition_map = ExpeditionMapClass.new()
	expedition_map.name = "ExpeditionMap"
	add_child(expedition_map)

	# 8. Real-Time Performance Diagnostic Telemetry & 60 FPS Governor
	perf_monitor = PerformanceMonitorClass.new()
	perf_monitor.name = "PerformanceMonitor"
	add_child(perf_monitor)
	perf_monitor.set_day_night_ref(day_night)

	# 8b. Tier-0 Autonomous Planetary Ecosystem Simulator & ZSTD Persistence
	ecosystem_sim = EcosystemSimulatorClass.new(world_streamer.biome_manager, world_streamer.biome_manager.world_seed)
	var persist_eco: bool = not _is_script_test_runner()
	ecosystem_persistence = EcosystemPersistenceClass.new("user://planet_save", persist_eco)
	var loaded_eco: bool = false
	if persist_eco:
		loaded_eco = ecosystem_persistence.load_into(ecosystem_sim, world_streamer.biome_manager.world_seed)
	if not loaded_eco:
		ecosystem_sim.initialize_for_seed(world_streamer.biome_manager, world_streamer.biome_manager.world_seed)
	world_streamer.ecosystem_sim_ref = ecosystem_sim
	world_streamer.ecosystem_persistence_ref = ecosystem_persistence
	weather_system.set_ecosystem_refs(ecosystem_sim, world_streamer.biome_manager, perf_monitor)
	expedition_map.set_ecosystem_sim(ecosystem_sim)

	# 8c. Tier-1 Zero-Skeleton Ecosystem Proxy Renderer & Wildlife Manager
	ecosystem_proxy_renderer = EcosystemProxyRendererClass.new()
	ecosystem_proxy_renderer.name = "EcosystemProxyRenderer"
	add_child(ecosystem_proxy_renderer)

	wildlife_manager = WildlifeManagerClass.new()
	wildlife_manager.name = "WildlifeManager"
	add_child(wildlife_manager)

	ecosystem_hydrator = EcosystemHydratorClass.new()
	ecosystem_hydrator.name = "EcosystemHydrator"
	add_child(ecosystem_hydrator)

	destruction_fx_pool = DestructionFXPoolClass.new()
	destruction_fx_pool.name = "DestructionFXPool"
	destruction_fx_pool.setup_refs(world_streamer.biome_manager, perf_monitor)
	add_child(destruction_fx_pool)
	if world_streamer:
		world_streamer.destruction_fx_pool_ref = destruction_fx_pool
		if world_streamer.settlement_manager:
			world_streamer.settlement_manager.destruction_fx_pool_ref = destruction_fx_pool

	# 9. Zombie Encounter & Streaming Coordinator
	zombie_manager = ZombieManagerClass.new()
	zombie_manager.name = "ZombieManager"
	add_child(zombie_manager)

	# 9b. Neutral, Helper & Looter NPC Coordinator
	npc_manager = NPCManagerClass.new()
	npc_manager.name = "NPCManager"
	add_child(npc_manager)
	if zombie_manager and zombie_manager.has_method("set_npc_manager"):
		zombie_manager.set_npc_manager(npc_manager)

	# 10. Weapon VFX & Explosive Rocket Simulation
	weapon_fx = WeaponFXClass.new()
	weapon_fx.name = "WeaponFX"
	if destruction_fx_pool:
		weapon_fx.set_destruction_fx_pool(destruction_fx_pool)
	weapon_fx.set_world_streamer(world_streamer)
	add_child(weapon_fx)

	if zombie_manager and zombie_manager.has_method("set_world_streamer"):
		zombie_manager.set_world_streamer(world_streamer)
	if npc_manager and npc_manager.has_method("set_world_streamer"):
		npc_manager.set_world_streamer(world_streamer)
	if zombie_manager and zombie_manager.has_method("set_ecosystem_refs"):
		zombie_manager.set_ecosystem_refs(ecosystem_sim, wildlife_manager, perf_monitor, weather_system, true)
	if npc_manager and npc_manager.has_method("set_ecosystem_refs"):
		npc_manager.set_ecosystem_refs(ecosystem_sim, wildlife_manager, perf_monitor, true)
	if weapon_fx and weapon_fx.has_method("set_ecosystem_refs"):
		weapon_fx.set_ecosystem_refs(ecosystem_sim, wildlife_manager)
	if hud and hud.has_method("set_ecosystem_telemetry_refs"):
		hud.set_ecosystem_telemetry_refs(ecosystem_sim, ecosystem_hydrator, ecosystem_proxy_renderer, perf_monitor, weather_system)

	# 10b. Base-Building, Fortification & Living Safe-House Manager
	base_build_manager = BaseBuildManagerClass.new()
	base_build_manager.name = "BaseBuildManager"
	add_child(base_build_manager)
	base_build_manager.setup_refs(world_streamer.settlement_manager, world_streamer.destruction_manager, audio_manager, weapon_fx)
	base_build_manager.safehouse_status_message.connect(func(msg: String):
		if hud and hud.has_method("show_planet_regen_banner"):
			hud.show_planet_regen_banner("SAFE-HOUSE", msg)
		elif hud and hud.has_method("set_interaction_prompt"):
			hud.set_interaction_prompt(msg)
		_refresh_safehouse_map_marker()
	)
	if zombie_manager and zombie_manager.has_signal("zombie_defeated"):
		zombie_manager.zombie_defeated.connect(func(_tot: int, vname: String):
			if base_build_manager and is_instance_valid(base_build_manager):
				var w_gain: int = 3 if vname == "Brute" else 2
				var m_gain: int = 2 if vname == "Brute" else 1
				base_build_manager.add_scrap(w_gain, m_gain)
		)

	if world_streamer.settlement_manager:
		world_streamer.settlement_manager.setup_refs(
			world_streamer.biome_manager,
			world_streamer.destruction_manager,
			weapon_fx,
			audio_manager,
			zombie_manager,
			vehicle_camera,
			base_build_manager
		)
		world_streamer.settlement_manager.set_npc_manager(npc_manager)
		world_streamer.settlement_manager.cluster_entered.connect(func(c_spec: Dictionary):
			if hud and hud.has_method("show_settlement_notification"):
				var b_name: String = str(world_streamer.biome_manager.BIOME_NAMES.get(int(c_spec.get("biome", 0)), ""))
				hud.show_settlement_notification(str(c_spec.get("name", "")), str(c_spec.get("kind", "village")), b_name)
		)
		world_streamer.settlement_manager.camp_entered.connect(func(cp_spec: Dictionary):
			if hud and hud.has_method("show_camp_notification"):
				var b_name: String = str(world_streamer.biome_manager.BIOME_NAMES.get(int(cp_spec.get("biome", 0)), ""))
				hud.show_camp_notification(str(cp_spec.get("name", "Looter Camp")), b_name)
		)

	# Connect environmental signals
	world_streamer.biome_changed.connect(_on_biome_changed)
	world_streamer.terrain_deformed.connect(func(_wpos: Vector3, _rad: float):
		if expedition_map:
			expedition_map.invalidate_topo_cache()
	)
	day_night.time_changed.connect(_on_time_changed)
	weather_system.weather_changed.connect(_on_weather_changed)
	audio_manager.radio_station_changed.connect(_on_radio_station_changed)

func _is_script_test_runner() -> bool:
	for arg in OS.get_cmdline_args():
		if arg == "-s" or arg == "--script" or arg.ends_with(".gd"):
			return true
	return false

func _spawn_vehicle(index: int, pos: Vector3, preserved_vel: Vector3 = Vector3.ZERO, preserved_rot: Basis = Basis.IDENTITY) -> void:
	if active_vehicle and is_instance_valid(active_vehicle):
		active_vehicle.queue_free()

	current_vehicle_index = index % vehicle_scenes.size()
	var packed: PackedScene = vehicle_scenes[current_vehicle_index]
	active_vehicle = packed.instantiate()
	active_vehicle.name = "ActiveVehicle"
	add_child(active_vehicle)

	# Query spherical terrain height for ground placement
	var dir: Vector3 = pos.normalized()
	if dir == Vector3.ZERO:
		dir = Vector3(0.35, 0.75, -0.55).normalized()
	var surface_pos: Vector3 = world_streamer.biome_manager.get_planet_surface_pos(dir)
	active_vehicle.global_position = surface_pos + dir * 0.18

	if preserved_rot != Basis.IDENTITY:
		active_vehicle.global_transform.basis = preserved_rot
	else:
		active_vehicle.align_to_surface_normal(dir)

	active_vehicle.linear_velocity = preserved_vel
	active_vehicle.set_biome_manager(world_streamer.biome_manager)
	if active_vehicle.has_method("set_world_streamer"):
		active_vehicle.set_world_streamer(world_streamer)
	if world_streamer and world_streamer.has_method("stamp_grass_spawn_clear"):
		var vf: Vector3 = (-active_vehicle.global_transform.basis.z).normalized()
		var vr: Vector3 = active_vehicle.global_transform.basis.x.normalized()
		world_streamer.stamp_grass_spawn_clear(active_vehicle.global_position, 1.05, 2.45, vf, vr)
	if active_vehicle.has_method("reset_tire_track_history"):
		active_vehicle.reset_tire_track_history()
	if active_vehicle.input_handler:
		active_vehicle.input_handler.controls_enabled = not is_on_foot

	var focus_target: Node3D = player_character if (is_on_foot and player_character and is_instance_valid(player_character)) else active_vehicle
	_bind_subsystems_to_target(focus_target)
	if zombie_manager:
		zombie_manager.set_active_vehicle(active_vehicle)
	if npc_manager:
		npc_manager.set_active_vehicle(active_vehicle)
	if wildlife_manager:
		wildlife_manager.set_active_vehicle(active_vehicle)

	if audio_manager:
		var prof: String = ENGINE_PROFILES[current_vehicle_index] if current_vehicle_index < ENGINE_PROFILES.size() else "firebird"
		audio_manager.set_vehicle_engine_profile(prof)
		active_vehicle.vehicle_crashed.connect(func(impact_ms: float, crash_pos: Vector3):
			if audio_manager:
				audio_manager.play_vehicle_crash_sfx(impact_ms, crash_pos)
		)
		active_vehicle.vehicle_landed.connect(func(impact_spd: float, _air_t: float):
			if audio_manager and not is_on_foot:
				audio_manager.play_vehicle_land_sfx(impact_spd)
		)

	print("Spawned muscle car: ", active_vehicle.vehicle_name, " at ", active_vehicle.global_position)

func _spawn_player_character(veh_pos: Vector3, veh_rot: Basis) -> void:
	if player_character and is_instance_valid(player_character):
		player_character.queue_free()

	player_character = PLAYER_SCENE.instantiate() as PlayerCharacterClass
	player_character.name = "PlayerCharacter"
	add_child(player_character)

	var p_up: Vector3 = veh_pos.normalized() if veh_pos.length_squared() > 1.0 else Vector3.UP
	var left_dir: Vector3 = (-veh_rot.x).slide(p_up)
	if left_dir.length_squared() < 0.001:
		left_dir = Vector3.LEFT
	else:
		left_dir = left_dir.normalized()
	var fwd_dir: Vector3 = (-veh_rot.z).slide(p_up)
	if fwd_dir.length_squared() < 0.001:
		fwd_dir = Vector3.FORWARD
	else:
		fwd_dir = fwd_dir.normalized()

	var char_dir: Vector3 = (veh_pos + left_dir * 2.4 + fwd_dir * 0.4).normalized()
	var char_surf: Vector3 = world_streamer.biome_manager.get_planet_surface_pos(char_dir)
	player_character.global_position = char_surf + char_dir * 0.06
	player_character.align_to_surface_normal(char_dir, fwd_dir)
	player_character.set_biome_manager(world_streamer.biome_manager)
	if player_character.has_method("set_world_streamer"):
		player_character.set_world_streamer(world_streamer)
	player_character.set_audio_manager(audio_manager)
	player_character.set_weapon_fx(weapon_fx)
	player_character.set_camera_ref(vehicle_camera)
	player_character.set_hud(hud)
	if zombie_manager:
		player_character.set_zombie_manager(zombie_manager)
		zombie_manager.set_context(
			world_streamer.biome_manager,
			player_character,
			active_vehicle,
			day_night,
			audio_manager,
			hud,
			vehicle_camera
		)
	if npc_manager:
		player_character.set_npc_manager(npc_manager)
		npc_manager.set_context(
			world_streamer.biome_manager,
			player_character,
			active_vehicle,
			world_streamer.settlement_manager if world_streamer else null,
			zombie_manager,
			weapon_fx,
			audio_manager,
			hud,
			vehicle_camera
		)
	if wildlife_manager:
		wildlife_manager.set_context(
			world_streamer.biome_manager,
			ecosystem_sim,
			player_character,
			active_vehicle,
			zombie_manager,
			npc_manager,
			perf_monitor,
			weather_system
		)
	player_character.health_changed.connect(func(hp: float, max_hp: float):
		if hud:
			hud.update_health(hp, max_hp)
	)
	player_character.damaged.connect(func(_amt: float, hp: float, max_hp: float):
		if hud:
			hud.update_health(hp, max_hp)
			hud.flash_damage()
		if audio_manager:
			audio_manager.play_player_hurt_sfx()
		if vehicle_camera and "shake_trauma" in vehicle_camera:
			vehicle_camera.shake_trauma = minf(vehicle_camera.shake_trauma + 0.35, 1.0)
	)
	player_character.player_downed.connect(_on_player_downed)
	if player_character.has_method("set_base_build_refs"):
		player_character.set_base_build_refs(base_build_manager, day_night, zombie_manager, hud)
	if base_build_manager:
		base_build_manager.hydrate_free_modules()
	_refresh_safehouse_map_marker()
	if audio_manager:
		player_character.footstep_triggered.connect(func(is_running: bool):
			if is_on_foot and audio_manager:
				audio_manager.play_footstep(is_running, player_character.is_in_water, player_character.current_track_surface)
		)
		player_character.jump_started.connect(func(is_rj: bool):
			if is_on_foot and audio_manager:
				audio_manager.play_jump_sfx(is_rj)
		)
		player_character.dash_started.connect(func(is_air: bool):
			if is_on_foot and audio_manager:
				audio_manager.play_dash_sfx(is_air)
		)
		player_character.slide_started.connect(func():
			if is_on_foot and audio_manager:
				audio_manager.play_slide_sfx()
		)
		player_character.vehicle_landed.connect(func(impact_kmh: float, _air_t: float):
			if is_on_foot and audio_manager:
				audio_manager.play_land_sfx(impact_kmh)
		)
	print("Spawned Playable Character: ", player_character.character_name, " at ", player_character.global_position)

func _bind_subsystems_to_target(focus_target: Node3D) -> void:
	if not focus_target or not is_instance_valid(focus_target):
		return

	world_streamer.set_target(focus_target)
	if world_streamer.has_method("set_runtime_refs"):
		world_streamer.set_runtime_refs(day_night, weather_system, perf_monitor, player_character, active_vehicle)
	vehicle_camera.set_biome_manager(world_streamer.biome_manager)
	vehicle_camera.set_target(focus_target)
	if perf_monitor:
		perf_monitor.set_target_vehicle(focus_target)
	hud.set_active_vehicle(focus_target)
	weather_system.set_targets(day_night, focus_target)
	day_night.set_target_vehicle(focus_target)
	expedition_map.set_context(focus_target, world_streamer.biome_manager)
	if ecosystem_proxy_renderer:
		ecosystem_proxy_renderer.set_refs(ecosystem_sim, world_streamer.biome_manager, perf_monitor, focus_target)
	if ecosystem_hydrator:
		ecosystem_hydrator.set_refs(ecosystem_sim, world_streamer.biome_manager, perf_monitor, zombie_manager, npc_manager, wildlife_manager, focus_target)

func _set_control_mode(on_foot: bool) -> void:
	is_on_foot = on_foot
	if active_vehicle and is_instance_valid(active_vehicle) and active_vehicle.input_handler:
		active_vehicle.input_handler.controls_enabled = not on_foot
	if player_character and is_instance_valid(player_character):
		player_character.set_on_foot_active(on_foot)
	if audio_manager:
		audio_manager.set_engine_muted(on_foot)

	var focus_target: Node3D = player_character if (on_foot and player_character and is_instance_valid(player_character)) else active_vehicle
	_bind_subsystems_to_target(focus_target)
	if zombie_manager:
		zombie_manager.set_control_mode(on_foot)
	if npc_manager:
		npc_manager.set_control_mode(on_foot)

func _refresh_safehouse_map_marker() -> void:
	if not expedition_map or not base_build_manager:
		return
	var sp: Dictionary = base_build_manager.get_claimed_safehouse_spawn()
	if bool(sp.get("valid", false)):
		expedition_map.set_safehouse_marker(sp.get("dir", Vector3.ZERO), str(sp.get("building_id", "Safe-House")))
	else:
		expedition_map.set_safehouse_marker(Vector3.ZERO, "Safe-House")

func _on_player_downed() -> void:
	if not player_character or not is_instance_valid(player_character):
		return
	player_character.restore_full_health()
	if base_build_manager and is_instance_valid(base_build_manager):
		var sh_spawn: Dictionary = base_build_manager.get_claimed_safehouse_spawn()
		if bool(sh_spawn.get("valid", false)):
			var sh_pos: Vector3 = sh_spawn.get("pos", Vector3.ZERO)
			player_character.global_position = sh_pos
			player_character.velocity = Vector3.ZERO
			if world_streamer:
				world_streamer.update_streaming(true)
			if zombie_manager and zombie_manager.has_method("clear_safehouse_perimeter"):
				zombie_manager.clear_safehouse_perimeter(sh_pos, 42.0)
			if hud:
				hud.set_interaction_prompt("Revived at Safe-House Bed!")
			return
	if active_vehicle and is_instance_valid(active_vehicle):
		var v_pos: Vector3 = active_vehicle.global_position
		var p_up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
		var left_dir: Vector3 = (-active_vehicle.global_transform.basis.x).slide(p_up).normalized()
		if left_dir.is_zero_approx():
			left_dir = Vector3.LEFT
		var safe_dir: Vector3 = (v_pos + left_dir * 2.4).normalized()
		var surf_pos: Vector3 = world_streamer.biome_manager.get_planet_surface_pos(safe_dir)
		player_character.global_position = surf_pos + safe_dir * 0.08
		player_character.velocity = Vector3.ZERO
	if hud:
		hud.set_interaction_prompt("Recovered beside %s" % (active_vehicle.vehicle_name if active_vehicle else "Vehicle"))

func toggle_vehicle_entry() -> bool:
	if not player_character or not is_instance_valid(player_character):
		return false
	if not active_vehicle or not is_instance_valid(active_vehicle):
		return false

	if is_on_foot:
		var dist: float = player_character.global_position.distance_to(active_vehicle.global_position)
		if dist <= VEHICLE_ENTER_DISTANCE:
			_set_control_mode(false)
			if audio_manager:
				var prof: String = ENGINE_PROFILES[current_vehicle_index] if current_vehicle_index < ENGINE_PROFILES.size() else "firebird"
				audio_manager.play_vehicle_door_sfx(true)
				audio_manager.play_vehicle_ignition_sfx(prof)
			if hud:
				hud.set_interaction_prompt("")
			return true
		if hud:
			hud.set_interaction_prompt("Move closer to %s (%dm away)" % [active_vehicle.vehicle_name, int(round(dist))])
		return false
	else:
		var v_pos: Vector3 = active_vehicle.global_position
		var p_up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
		var left_dir: Vector3 = (-active_vehicle.global_transform.basis.x).slide(p_up)
		if left_dir.length_squared() < 0.001:
			left_dir = Vector3.LEFT
		else:
			left_dir = left_dir.normalized()
		var fwd_dir: Vector3 = (-active_vehicle.global_transform.basis.z).slide(p_up)
		if fwd_dir.length_squared() < 0.001:
			fwd_dir = Vector3.FORWARD
		else:
			fwd_dir = fwd_dir.normalized()

		var exit_dir: Vector3 = (v_pos + left_dir * 2.3).normalized()
		var surf_pos: Vector3 = world_streamer.biome_manager.get_planet_surface_pos(exit_dir)
		player_character.global_position = surf_pos + exit_dir * 0.08
		player_character.velocity = Vector3.ZERO
		player_character.align_to_surface_normal(exit_dir, fwd_dir)
		_set_control_mode(true)
		if audio_manager:
			audio_manager.play_vehicle_door_sfx(false)
		return true

func _initial_world_load() -> void:
	world_streamer.update_streaming(true)
	var focus_node: Node3D = player_character if (is_on_foot and player_character and is_instance_valid(player_character)) else active_vehicle
	var p: Vector3 = focus_node.global_position
	var info: Dictionary = world_streamer.biome_manager.get_biome_info_3d(p.normalized())
	_on_biome_changed(info["name"], info["weights"])

func _unhandled_input(_event: InputEvent) -> void:
	# Enter / Exit Vehicle hotkey (E), disabled during Photo Mode drone flight and modal overlays
	if Input.is_action_just_pressed("interact_vehicle"):
		var in_photo: bool = vehicle_camera and vehicle_camera.current_mode == VehicleCameraClass.CameraMode.FREE_PHOTO
		var modal_open: bool = (expedition_map and expedition_map.is_open)
		if not in_photo and not modal_open:
			if is_on_foot and player_character and is_instance_valid(player_character) and base_build_manager:
				var aim_ray: Dictionary = player_character._get_camera_aim_ray()
				var hit_mod = base_build_manager.find_interactable_module(aim_ray["origin"], aim_ray["dir"], player_character.global_position)
				if hit_mod != null:
					var ires: Dictionary = base_build_manager.interact_with_module(hit_mod, player_character, day_night, zombie_manager)
					if bool(ires.get("handled", false)):
						_refresh_safehouse_map_marker()
						if hud:
							hud.set_interaction_prompt(str(ires.get("message", "")))
						return
			toggle_vehicle_entry()

	# Switch vehicle hotkey (V)
	if Input.is_action_just_pressed("switch_vehicle"):
		_switch_next_vehicle()

	# Cycle in-car radio stations (N)
	if Input.is_action_just_pressed("radio_station_toggle"):
		audio_manager.cycle_radio_station()

	# Toggle Cartographer's Survey Map (M)
	if Input.is_action_just_pressed("map_toggle"):
		expedition_map.toggle_map()

	# Cycle Weather Preset (Y)
	if Input.is_action_just_pressed("weather_toggle"):
		weather_system.cycle_weather_manual()

	# Regenerate Planet (G = restore current seed, Shift+G = generate new random planet seed)
	var modal_open_regen: bool = (expedition_map and expedition_map.is_open)
	if not modal_open_regen:
		var regen_pressed: bool = Input.is_action_just_pressed("regenerate_planet") or (_event is InputEventKey and _event.pressed and not _event.echo and _event.keycode == KEY_G)
		if regen_pressed:
			var wants_new_seed: bool = Input.is_key_pressed(KEY_SHIFT) or (_event is InputEventKey and _event.shift_pressed)
			if wants_new_seed:
				regenerate_new_planet_seed()
			else:
				regenerate_current_planet()

func regenerate_current_planet() -> void:
	if not world_streamer:
		return
	if perf_monitor and perf_monitor.has_method("reset_warmup"):
		perf_monitor.reset_warmup(1.8)
	if base_build_manager:
		base_build_manager.clear_all()
		base_build_manager.reset_starter_resources()
	if expedition_map:
		expedition_map.set_safehouse_marker(Vector3.ZERO)
	if weapon_fx and weapon_fx.has_method("clear_transient_fx"):
		weapon_fx.clear_transient_fx()
	if destruction_fx_pool and destruction_fx_pool.has_method("clear_all"):
		destruction_fx_pool.clear_all()
	world_streamer.regenerate_current_planet()
	_reground_entities_after_regen()
	if expedition_map:
		expedition_map.invalidate_topo_cache()
	if hud and hud.has_method("show_planet_regen_banner"):
		hud.show_planet_regen_banner("Planet Regenerated", "Restored Seed #%d · Terrain & Ecology Reset" % world_streamer.biome_manager.world_seed)

func regenerate_new_planet_seed() -> void:
	if not world_streamer:
		return
	if perf_monitor and perf_monitor.has_method("reset_warmup"):
		perf_monitor.reset_warmup(1.8)
	var cur_seed: int = world_streamer.biome_manager.world_seed
	var new_seed: int = randi_range(100, 999999)
	while new_seed == cur_seed:
		new_seed = randi_range(100, 999999)

	if weapon_fx and weapon_fx.has_method("clear_transient_fx"):
		weapon_fx.clear_transient_fx()
	if destruction_fx_pool and destruction_fx_pool.has_method("clear_all"):
		destruction_fx_pool.clear_all()
	if zombie_manager and zombie_manager.has_method("clear_all_zombies"):
		zombie_manager.clear_all_zombies()
	if npc_manager and npc_manager.has_method("clear_all"):
		npc_manager.clear_all()
	if wildlife_manager:
		wildlife_manager.clear_all()
	if ecosystem_hydrator:
		ecosystem_hydrator.clear_all()
	if ecosystem_proxy_renderer:
		ecosystem_proxy_renderer.clear_all()
	if base_build_manager:
		base_build_manager.clear_all()
		base_build_manager.reset_starter_resources()
	if expedition_map:
		expedition_map.set_safehouse_marker(Vector3.ZERO)

	world_streamer.reset_world_for_new_seed(new_seed)
	if ecosystem_sim:
		ecosystem_sim.initialize_for_seed(world_streamer.biome_manager, new_seed)
	if ecosystem_persistence:
		ecosystem_persistence.save_sync(ecosystem_sim)

	var new_pos: Vector3 = world_streamer.biome_manager.get_scenic_start_location()
	var new_rot: Basis = world_streamer.biome_manager.get_scenic_start_rotation()

	if active_vehicle and is_instance_valid(active_vehicle):
		var v_dir: Vector3 = new_pos.normalized()
		var v_surf: Vector3 = world_streamer.biome_manager.get_planet_surface_pos(v_dir)
		active_vehicle.global_position = v_surf + v_dir * 1.5
		active_vehicle.global_transform.basis = new_rot
		active_vehicle.linear_velocity = Vector3.ZERO
		active_vehicle.angular_velocity = Vector3.ZERO
		if active_vehicle.has_method("reset_tire_track_history"):
			active_vehicle.reset_tire_track_history()

	if player_character and is_instance_valid(player_character):
		var p_up: Vector3 = new_pos.normalized()
		var left_d: Vector3 = (-new_rot.x).slide(p_up).normalized()
		if left_d.is_zero_approx():
			left_d = Vector3.LEFT
		var fwd_d: Vector3 = (-new_rot.z).slide(p_up).normalized()
		var char_dir: Vector3 = (new_pos + left_d * 2.4 + fwd_d * 0.4).normalized()
		var char_surf: Vector3 = world_streamer.biome_manager.get_planet_surface_pos(char_dir)
		player_character.global_position = char_surf + char_dir * 0.08
		player_character.velocity = Vector3.ZERO
		player_character.align_to_surface_normal(char_dir, fwd_d)

	var focus_target: Node3D = player_character if (is_on_foot and player_character and is_instance_valid(player_character)) else active_vehicle
	_bind_subsystems_to_target(focus_target)
	world_streamer.update_streaming(true)
	if vehicle_camera and vehicle_camera.has_method("_snap_to_chase"):
		vehicle_camera._snap_to_chase()
	if expedition_map:
		expedition_map.reset_for_new_seed(world_streamer.biome_manager)
	if hud and hud.has_method("show_planet_regen_banner"):
		hud.show_planet_regen_banner("New Planet Generated", "Seed #%d · Fresh Biosphere & Landmarks" % new_seed)

func _reground_entities_after_regen() -> void:
	var bm = world_streamer.biome_manager
	if active_vehicle and is_instance_valid(active_vehicle):
		var v_dir: Vector3 = active_vehicle.global_position.normalized()
		var v_surf: Vector3 = bm.get_planet_surface_pos(v_dir)
		if active_vehicle.global_position.length() < v_surf.length() + 0.55 or active_vehicle.global_position.length() > v_surf.length() + 3.0:
			active_vehicle.global_position = v_surf + v_dir * 1.4
		active_vehicle.linear_velocity = Vector3.ZERO
		active_vehicle.angular_velocity = Vector3.ZERO
		if active_vehicle.has_method("reset_tire_track_history"):
			active_vehicle.reset_tire_track_history()

	if player_character and is_instance_valid(player_character):
		var p_dir: Vector3 = player_character.global_position.normalized()
		var p_surf: Vector3 = bm.get_planet_surface_pos(p_dir)
		if player_character.global_position.length() < p_surf.length() + 0.05 or player_character.global_position.length() > p_surf.length() + 2.0:
			player_character.global_position = p_surf + p_dir * 0.08
		player_character.velocity = Vector3.ZERO

	if zombie_manager and zombie_manager.has_method("reground_all_zombies"):
		zombie_manager.reground_all_zombies()
	if npc_manager and npc_manager.has_method("clear_all"):
		npc_manager.clear_all()
	if wildlife_manager:
		wildlife_manager.clear_all()
	if ecosystem_hydrator:
		ecosystem_hydrator.clear_all()
	if ecosystem_sim:
		ecosystem_sim.initialize_for_seed(world_streamer.biome_manager, world_streamer.biome_manager.world_seed)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		if world_streamer and world_streamer.destruction_manager and world_streamer.destruction_manager.persistence_enabled:
			world_streamer.destruction_manager.set_world_day(world_streamer.get_current_world_day())
			world_streamer.destruction_manager.flush_all_dirty()
		if world_streamer and world_streamer.grass_trail_manager and world_streamer.grass_trail_manager.persistence_enabled:
			world_streamer.grass_trail_manager.flush_all_dirty()
		if ecosystem_persistence and ecosystem_sim:
			ecosystem_persistence.save_sync(ecosystem_sim)

func _switch_next_vehicle() -> void:
	if not active_vehicle or not is_instance_valid(active_vehicle):
		return

	var cur_pos: Vector3 = active_vehicle.global_position
	var cur_vel: Vector3 = active_vehicle.linear_velocity
	var cur_rot: Basis = active_vehicle.global_transform.basis
	if is_on_foot and player_character and is_instance_valid(player_character):
		if player_character.global_position.distance_to(cur_pos) > 25.0:
			var p_up: Vector3 = player_character.global_position.normalized()
			var right_dir: Vector3 = player_character.global_transform.basis.x.slide(p_up).normalized()
			cur_pos = player_character.global_position + right_dir * 3.2
			cur_vel = Vector3.ZERO
			cur_rot = Basis.IDENTITY
	var next_idx: int = (current_vehicle_index + 1) % vehicle_scenes.size()
	_spawn_vehicle(next_idx, cur_pos, cur_vel, cur_rot)

func _process(delta: float) -> void:
	if not active_vehicle or not is_instance_valid(active_vehicle):
		return

	# Advance autonomous Tier-0 planetary ecosystem under strict Governor microsecond cap
	if ecosystem_sim != null:
		var eco_budget: int = perf_monitor.get_sim_budget_usec() if (perf_monitor and perf_monitor.has_method("get_sim_budget_usec")) else 250
		var w_day: float = day_night.get_world_day() if (day_night and day_night.has_method("get_world_day")) else 0.0
		var t_tod: float = float(day_night.time_of_day) if (day_night and "time_of_day" in day_night) else 9.5
		ecosystem_sim.step(delta, w_day, t_tod, eco_budget)

	if is_on_foot and player_character and is_instance_valid(player_character):
		audio_manager.update_vehicle_audio(
			player_character.speed_kmh,
			900.0,
			0.0,
			player_character.is_sliding,
			90.0,
			player_character.is_in_water,
			player_character.current_track_surface
		)
		_foot_hud_accum += delta
		var bm_on_chk: bool = (base_build_manager != null and base_build_manager.build_mode_active)
		var mode_changed_foot: bool = (_last_hud_on_foot != 1)
		if mode_changed_foot or bm_on_chk or _foot_hud_accum >= 0.10 or player_character.global_position.distance_squared_to(_last_foot_check_pos) > 0.25:
			_foot_hud_accum = 0.0
			_last_foot_check_pos = player_character.global_position
			_last_hud_on_foot = 1
			var prompt_text: String = ""
			var in_bldg_st: Dictionary = {}
			var inside_bldg_flag: bool = false
			var cur_b = null
			var near_b = null
			if world_streamer and world_streamer.settlement_manager:
				var chest_pos: Vector3 = player_character.global_position + player_character.global_position.normalized() * 0.9
				cur_b = world_streamer.settlement_manager.get_building_containing_point(chest_pos, true, 0.35)
				if cur_b != null:
					inside_bldg_flag = true
					near_b = cur_b
					in_bldg_st = cur_b.get_shelter_status()
				player_character.is_inside_building = inside_bldg_flag
				player_character.is_inside_safehouse = bool(in_bldg_st.get("is_secured", false)) or bool(in_bldg_st.get("is_claimed_safehouse", false))
				if cur_b == null:
					near_b = world_streamer.settlement_manager.get_building_containing_point(chest_pos, false, 1.8)
					if near_b != null:
						in_bldg_st = near_b.get_shelter_status()

			if hud and hud.has_method("update_shelter_status"):
				hud.update_shelter_status(in_bldg_st, not in_bldg_st.is_empty())

			if base_build_manager:
				if hud and hud.has_method("update_build_mode_hud"):
					hud.update_build_mode_hud(
						bm_on_chk,
						base_build_manager.get_selected_mod_type(),
						base_build_manager.get_selected_spec(),
						base_build_manager.wood_scrap,
						base_build_manager.metal_scrap,
						base_build_manager.preview_valid,
						base_build_manager.preview_reason
					)
				if not bm_on_chk:
					var aim_r: Dictionary = player_character._get_camera_aim_ray()
					var imod = base_build_manager.find_interactable_module(aim_r["origin"], aim_r["dir"], player_character.global_position)
					if imod != null:
						prompt_text = imod.get_prompt_label()

			if prompt_text.is_empty() and world_streamer and world_streamer.settlement_manager:
				var near_op_b = near_b if near_b != null else world_streamer.settlement_manager.get_nearest_building(player_character.global_position, 18.0)
				if near_op_b != null:
					var empty_sock: Dictionary = near_op_b.find_nearest_opening_socket(player_character.global_position + player_character.global_position.normalized() * 1.0, ["door", "window"], 2.3)
					if not empty_sock.is_empty():
						prompt_text = "Press [B] to Fortify %s Opening (Door / Barricade)" % str(empty_sock["socket"].get("kind", "door")).capitalize()

			if prompt_text.is_empty():
				var dist: float = player_character.global_position.distance_to(active_vehicle.global_position)
				if dist <= VEHICLE_ENTER_DISTANCE:
					prompt_text = "Press [E] to Enter %s" % active_vehicle.vehicle_name

			hud.set_interaction_prompt(prompt_text)
	else:
		if _last_hud_on_foot != 0:
			_last_hud_on_foot = 0
			if base_build_manager and base_build_manager.build_mode_active:
				base_build_manager.set_build_mode(false)
			if hud and hud.has_method("update_build_mode_hud"):
				hud.update_build_mode_hud(false, "", {}, 0, 0, false, "")
			if hud and hud.has_method("update_shelter_status"):
				hud.update_shelter_status({}, false)
		# Update Audio Engine (RPM bands, load, brakes, handbrake, turbo, tires, scrape, water)
		var skid_active: bool = active_vehicle.is_drifting or active_vehicle.get("is_skidding") == true or active_vehicle.get("is_wheel_spinning") == true
		audio_manager.update_vehicle_audio(
			active_vehicle.speed_kmh,
			active_vehicle.current_rpm,
			active_vehicle.engine_load,
			skid_active,
			active_vehicle.top_speed_kmh,
			active_vehicle.is_in_water,
			active_vehicle.current_track_surface,
			float(active_vehicle.get("current_brake_ratio")),
			bool(active_vehicle.get("is_handbraking")),
			bool(active_vehicle.is_boosting),
			int(active_vehicle.current_gear),
			float(active_vehicle.get("scrape_intensity"))
		)
		hud.set_interaction_prompt("")

	# Update Photo Mode state on HUD and gate combat input during modal overlays
	var is_photo: bool = (vehicle_camera.current_mode == VehicleCameraClass.CameraMode.FREE_PHOTO)
	var is_map_open: bool = (expedition_map != null and expedition_map.is_open)
	if vehicle_camera and vehicle_camera.has_method("set_modal_ui_open"):
		vehicle_camera.set_modal_ui_open(is_map_open)
	if player_character and is_instance_valid(player_character):
		player_character.combat_input_enabled = (not is_photo and not is_map_open)
		if (is_photo or is_map_open) and player_character.is_aiming:
			player_character.set_aiming(false)
	hud.set_photo_mode(is_photo)

func _on_biome_changed(biome_name: String, weights: Dictionary) -> void:
	var df: float = 0.0
	if world_streamer and world_streamer.biome_manager and world_streamer.biome_manager.has_method("get_desert_factor_3d"):
		var focus: Node3D = player_character if (is_on_foot and player_character and is_instance_valid(player_character)) else active_vehicle
		if focus and is_instance_valid(focus):
			df = float(world_streamer.biome_manager.get_desert_factor_3d(focus.global_position.normalized()))
	hud.show_biome_notification(biome_name, weights, df)
	day_night.set_biome_weights(weights)

func _on_time_changed(hours: float, time_str: String) -> void:
	hud.update_time(hours, time_str)

func _on_weather_changed(w_name: String, _w_type: int) -> void:
	hud.show_weather_notification(w_name)

func _on_radio_station_changed(station_name: String) -> void:
	hud.show_radio_banner(station_name)

func _exit_tree() -> void:
	if world_streamer and is_instance_valid(world_streamer):
		world_streamer._wait_all_workers()
		if world_streamer.settlement_manager and is_instance_valid(world_streamer.settlement_manager):
			world_streamer.settlement_manager.clear_all()
		for ch in world_streamer.loaded_chunks.values():
			if ch != null and is_instance_valid(ch):
				ch.clear()
	EnterableBuildingClass.release_cached_resources()
	DestructibleBuildingClass.release_cached_resources()
	VegetationSpawnerClass.release_cached_resources()
	TerrainChunkClass.release_cached_resources()
	SettlementManagerClass.release_cached_resources()
	BuildableModuleClass.release_cached_resources()
	DestructionFXPoolClass.release_cached_resources()
	WeaponFXClass.release_cached_resources()
	DestructionNoiseAtlasClass.release_cached_resources()
	preload("res://scripts/enemies/zombie_character.gd").release_cached_resources()
	preload("res://scripts/npcs/npc_character.gd").release_cached_resources()
	preload("res://scripts/world/settlement_layout.gd").release_cached_resources()
	WildlifeManagerClass.release_cached_resources()
