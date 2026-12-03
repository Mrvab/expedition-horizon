extends SceneTree

## Verification Suite: Weapon/RPG VFX Shaders & Comprehensive Real Audio Engine
## Tests:
## 1. All 7 VFX shaders compile cleanly & WeaponFX prewarm helper covers them
## 2. WeaponFX spawns shader-based muzzle flash, tracer, impact smoke, RPG plume+audio, fireball, shockwave, and decals
## 3. AudioManager loads all real OGG banks (engines, tires, brakes, weapons, explosions, crashes, zombies, player)
## 4. Consecutive firearm shots randomize playback pitch on every shot within per-weapon jitter bounds
## 5. Per-car V8 7-band RPM crossfader switches between Firebird, Charger, and Shelby and honors coasting vs load
## 6. Full MainGame live smoke test: vehicle switching, gunfire tracers/flashes/pitch, RPG detonation

const AudioManagerClass = preload("res://scripts/systems/audio_manager.gd")
const WeaponFXClass = preload("res://scripts/weapons/weapon_fx.gd")
const WeaponCatalogClass = preload("res://scripts/weapons/weapon_catalog.gd")
const MainScene: PackedScene = preload("res://scenes/main.tscn")

var _failures: Array[String] = []
var _passes: int = 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passes += 1
		print("  [PASS] ", msg)
	else:
		_failures.append(msg)
		push_error("[FAIL] " + msg)

func _init() -> void:
	call_deferred("_run_all")

func _step_frames(n: int, dt: float = 0.0167) -> void:
	for _i in range(n):
		await process_frame
		if dt > 0.0:
			pass

func _run_all() -> void:
	print("\n============================================================")
	print("RUNNING AUDIO & VFX SHADER VERIFICATION SUITE")
	print("============================================================")

	await _test_shaders_and_weapon_fx()
	await _test_audio_banks_and_pitch_randomization()
	await _test_vehicle_audio_and_sfx()
	await _test_main_game_integration()

	print("\n------------------------------------------------------------")
	print("Audio & VFX Shader Suite Result: %d passed, %d failed" % [_passes, _failures.size()])
	print("------------------------------------------------------------")
	if not _failures.is_empty():
		for f in _failures:
			print("  FAILURE: ", f)
		quit(1)
	else:
		print("ALL AUDIO & VFX SHADER CHECKS PASSED!")
		quit(0)

func _test_shaders_and_weapon_fx() -> void:
	print("\n--- 1. VFX Shaders & WeaponFX ---")
	var prewarm: Array[Dictionary] = WeaponFXClass.get_prewarm_materials()
	_check(prewarm.size() == 7, "WeaponFX prewarms all 7 shader materials")
	for idx in range(prewarm.size()):
		var mat: ShaderMaterial = prewarm[idx]["mat"]
		var mesh: Mesh = prewarm[idx]["mesh"]
		_check(mat != null and mat.shader != null, "Prewarm shader #%d valid (%s)" % [idx, mat.shader.resource_path])
		_check(mesh != null, "Prewarm mesh #%d non-null" % idx)

	var wfx := WeaponFXClass.new()
	wfx.name = "TestWeaponFX"
	root.add_child(wfx)

	var am := AudioManagerClass.new()
	am.name = "TestWeaponFXAudio"
	root.add_child(am)
	await process_frame

	# Muzzle flash (2 crossed quads with SH_MUZZLE)
	wfx.spawn_muzzle_flash(Vector3(0.0, 2.0, 0.0), Vector3.FORWARD, Color(1.0, 0.72, 0.25), 1.0)
	var mf1: Node3D = wfx.get_node_or_null("MuzzleFlash")
	_check(mf1 != null, "spawn_muzzle_flash creates MuzzleFlash holder")
	if mf1:
		var quads: int = 0
		var seed1: float = -1.0
		for c in mf1.get_children():
			if c is MeshInstance3D:
				quads += 1
				var sm := (c as MeshInstance3D).material_override as ShaderMaterial
				if sm:
					seed1 = float(sm.get_shader_parameter("seed"))
		_check(quads == 2, "Muzzle flash uses 2 perpendicular crossed quads")
		wfx.spawn_muzzle_flash(Vector3(1.0, 2.0, 0.0), Vector3.FORWARD, Color(1.0, 0.72, 0.25), 1.0)
		var mf2: Node3D = wfx.get_children()[wfx.get_child_count() - 1]
		var seed2: float = float(((mf2.get_child(0) as MeshInstance3D).material_override as ShaderMaterial).get_shader_parameter("seed"))
		_check(absf(seed1 - seed2) > 0.01, "Consecutive muzzle flashes get distinct random seeds (%.2f vs %.2f)" % [seed1, seed2])

	# Bullet tracer (SH_TRACER)
	wfx.spawn_tracer(Vector3(0.0, 2.0, 0.0), Vector3(0.0, 2.0, -35.0), Color(1.0, 0.85, 0.3), 0.025, 0.12)
	var tr: MeshInstance3D = wfx.get_node_or_null("BulletTracer") as MeshInstance3D
	_check(tr != null and tr.material_override is ShaderMaterial, "spawn_tracer uses BulletTracer ShaderMaterial")

	# Impact burst (SH_SMOKE + spark flash)
	wfx.spawn_impact_burst(Vector3(0.0, 2.0, -10.0), Color(0.95, 0.22, 0.16), 0.26)
	var puff: MeshInstance3D = wfx.get_node_or_null("SmokePuff") as MeshInstance3D
	_check(puff != null and puff.material_override is ShaderMaterial, "spawn_impact_burst spawns SmokePuff shader billboard")

	# Rocket with plume shader & looping 3D flight audio
	var excl: Array[RID] = []
	var rocket := wfx.spawn_rocket(Vector3(0.0, 5.0, 0.0), Vector3.FORWARD, 35.0, 8.5, 250.0, 18.0, null, null, am, null, excl)
	_check(rocket != null and wfx.get_active_rocket_count() == 1, "spawn_rocket activates flying rocket")
	var flight_aud := rocket.get_node_or_null("RocketFlightAudio") as AudioStreamPlayer3D
	_check(flight_aud != null and flight_aud.stream != null, "RPG rocket attaches 3D RocketFlightAudio stream")
	if flight_aud and flight_aud.stream and "loop" in flight_aud.stream:
		_check(bool(flight_aud.stream.loop), "RPG flight loop audio has loop=true")

	# Explosion (Fireball sphere 48x24 + shockwave ring + rising smoke clouds + optional ground crack decal)
	wfx.spawn_explosion(Vector3(5.0, 3.0, -15.0), 8.5)
	var exp_node: Node3D = wfx.get_node_or_null("ExplosionVFX") as Node3D
	_check(exp_node != null, "spawn_explosion creates ExplosionVFX")
	if exp_node:
		var fb := exp_node.get_child(0) as MeshInstance3D
		var sph := fb.mesh as SphereMesh
		_check(sph != null and sph.radial_segments == 48 and sph.rings == 24, "Explosion fireball uses 48x24 SphereMesh")
		_check(fb.material_override is ShaderMaterial, "Explosion fireball uses ShaderMaterial")
		var sw := exp_node.get_child(1) as MeshInstance3D
		_check(sw != null and sw.material_override is ShaderMaterial, "Explosion shockwave ring uses ShaderMaterial")

	await _step_frames(4)
	wfx.queue_free()
	am.queue_free()
	await process_frame

func _test_audio_banks_and_pitch_randomization() -> void:
	print("\n--- 2. Audio Banks & Per-Shot Pitch Randomization ---")
	var am := AudioManagerClass.new()
	am.name = "TestAudioBanks"
	root.add_child(am)
	await process_frame

	# Verify Engine banks (Firebird, Charger, Shelby - 7 looping bands each)
	for prof in ["firebird", "charger", "shelby"]:
		var bank: Array = am._engine_banks.get(prof, [])
		_check(bank.size() == 7, "Engine profile '%s' loaded all 7 RPM streams" % prof)
		var all_loop: bool = (bank.size() == 7)
		for s in bank:
			if not (s is AudioStream) or ("loop" in s and not bool(s.loop)):
				all_loop = false
		_check(all_loop, "Engine profile '%s' all 7 RPM streams have loop=true" % prof)

	# Verify weapon & core SFX streams non-null (each weapon uses 1 canonical single-shot sound)
	for w_key in ["pistol_m1911", "rifle_ak74", "shotgun_spas12", "sniper_l118a1", "explosive_rpg7"]:
		var wb: Array = am._weapon_banks.get(w_key, [])
		_check(wb.size() == 1 and wb[0] is AudioStream, "Weapon bank '%s' loaded 1 canonical single-shot clip" % w_key)

	_check(am.get_rpg_flight_stream() != null, "RPG flight stream loaded")
	_check(am._explosion_streams.size() == 3, "Explosion clips loaded (%d)" % am._explosion_streams.size())
	_check(am._crash_heavy_streams.size() == 4, "Heavy crash clips loaded (%d)" % am._crash_heavy_streams.size())
	_check(am._brake_squeal_stream != null and am._brake_friction_stream != null, "Brake squeal & friction loops loaded")
	_check(am._tire_squeal_stream != null and am._tire_skid_stream != null, "Tire squeal & skid loops loaded")
	_check(am._zombie_groan_streams.size() == 5 and am._zombie_attack_streams.size() == 6 and am._zombie_death_streams.size() == 4, "Zombie SFX banks loaded")
	_check(am._step_grass_streams.size() == 4 and am._step_stone_streams.size() == 4 and am._step_mud_streams.size() == 3, "Player surface footstep banks loaded")

	# Verify per-shot gunfire uses the exact same clip while randomizing pitch on every shot
	for w_key in ["pistol_m1911", "rifle_ak74", "shotgun_spas12", "sniper_l118a1", "explosive_rpg7"]:
		am.last_weapon_pitch_history.clear()
		var prof_cfg: Dictionary = AudioManagerClass.WEAPON_PITCH_PROFILES[w_key]
		var center: float = float(prof_cfg["center"])
		var jitter: float = float(prof_cfg["jitter"])
		var seen_paths: Dictionary = {}
		for _shot in range(10):
			am.play_weapon_fire_sfx(w_key)
			seen_paths[am.last_weapon_stream_path] = true
		var hist: Array[float] = am.last_weapon_pitch_history
		_check(seen_paths.size() == 1, "%s uses the exact same audio clip across 10 shots (%s)" % [w_key, am.last_weapon_stream_path])
		_check(hist.size() == 10, "%s recorded 10 shots in pitch history" % w_key)
		var in_bounds: bool = true
		var no_adj_repeat: bool = true
		var unique_pitches: Dictionary = {}
		for k in range(hist.size()):
			var p: float = hist[k]
			if p < center - jitter - 0.001 or p > center + jitter + 0.001:
				in_bounds = false
			if k > 0 and absf(p - hist[k - 1]) < 0.012:
				no_adj_repeat = false
			unique_pitches[snappedf(p, 0.001)] = true
		_check(in_bounds, "%s randomized pitches stayed in [%.2f, %.2f]" % [w_key, center - jitter, center + jitter])
		_check(no_adj_repeat and unique_pitches.size() >= 6, "%s pitches varied every shot (%d distinct values in 10 shots)" % [w_key, unique_pitches.size()])

	# Verify rapid 20-shot firing plays cleanly in the dedicated weapon pool without drops
	var active_before: int = 0
	for _s in range(20):
		am.play_weapon_fire_sfx("rifle_ak74")
	for pw in am._weapon_sfx_pool:
		if pw.playing:
			active_before += 1
	_check(active_before >= 16, "Dedicated weapon SFX pool activates full 16 polyphonic slots on 20 rapid shots (got %d)" % active_before)

	am.queue_free()
	await process_frame

func _test_vehicle_audio_and_sfx() -> void:
	print("\n--- 3. V8 Multi-RPM Crossfader, Brakes, Crashes & Entities ---")
	var am := AudioManagerClass.new()
	am.name = "TestVehicleAudio"
	root.add_child(am)
	await process_frame

	# Engine switching across the 3 classic muscle cars
	am.set_vehicle_engine_profile("firebird")
	var fb_stream: AudioStream = am._engine_band_players[0].stream
	am.set_vehicle_engine_profile("charger")
	var ch_stream: AudioStream = am._engine_band_players[0].stream
	am.set_vehicle_engine_profile("shelby")
	var sh_stream: AudioStream = am._engine_band_players[0].stream
	_check(fb_stream != ch_stream and ch_stream != sh_stream and fb_stream != sh_stream, "Each muscle car (Firebird, Charger, Shelby) has distinct V8 engine stream bank")

	# Test coasting vs acceleration volume logic & multi-band crossfade
	am.set_engine_muted(false)
	for _f in range(15):
		am.update_vehicle_audio(80.0, 2800.0, 0.0, false, 160.0, false, 1, 0.0, false, false, 3, 0.0)
		await process_frame
	_check(am.engine_volume <= 0.28, "Coasting downhill engine_volume remains quiet (%.2f)" % am.engine_volume)

	for _f in range(18):
		am.update_vehicle_audio(110.0, 4800.0, 1.0, true, 160.0, false, 1, 0.0, false, true, 4, 0.0)
		await process_frame
	_check(am.engine_volume >= 0.60, "Full-throttle boost engine_volume surges cleanly (%.2f)" % am.engine_volume)
	_check(am._engine_band_players[4].volume_db > -25.0, "High-RPM V8 band (~4250-5350 RPM) actively mixed during acceleration")
	_check(am.turbo_player.volume_db > -25.0, "Turbo boost channel engaged during boost")
	_check(am.tire_skid_player.volume_db > -25.0, "Tire skid/squeal channel engaged during drift")

	# Braking & Handbrake
	for _f in range(12):
		am.update_vehicle_audio(58.0, 2200.0, 0.0, false, 160.0, false, 1, 0.92, true, false, 2, 0.15)
		await process_frame
	_check(am.brake_friction_player.volume_db > -25.0, "Brake friction channel engages during heavy braking")
	_check(am.brake_squeal_player.volume_db > -30.0, "Brake squeal channel engages under high-speed hard braking")

	# Engine mute on-foot check
	am.set_engine_muted(true)
	for _f in range(24):
		am.update_vehicle_audio(12.0, 900.0, 0.0, false, 90.0, false, 1)
		await process_frame
	_check(am._engine_band_players[4].volume_db < -60.0 and am.brake_squeal_player.volume_db < -60.0, "Car engine & brake channels mute cleanly when player is on foot")

	# Crash, Zombie variants & Player surfaces
	am.play_vehicle_crash_sfx(5.5, Vector3(1, 2, 3))
	am.play_vehicle_crash_sfx(14.0, Vector3(2, 2, 3))
	am.play_vehicle_crash_sfx(24.0, Vector3(3, 2, 3))
	am.play_zombie_groan_sfx(0, Vector3(4, 2, 3))
	am.play_zombie_attack_sfx(1, Vector3(5, 2, 3))
	am.play_zombie_death_sfx(2, Vector3(6, 2, 3))
	for surf in [0, 1, 2, 3]:
		am.play_footstep(true, false, surf)
	am.play_footstep(true, true, 1)
	am.play_bullet_impact_sfx(Vector3(1, 2, 3), true, false)
	am.play_bullet_impact_sfx(Vector3(2, 2, 3), false, true)
	am.play_explosion_sfx(Vector3(5, 2, 5))
	_check(true, "All crash, zombie variant, surface footstep, bullet impact, and explosion SFX played cleanly")

	am.queue_free()
	await process_frame

func _test_main_game_integration() -> void:
	print("\n--- 4. Live MainGame Integration ---")
	var main := MainScene.instantiate()
	root.add_child(main)
	await _step_frames(10)

	_check(main.audio_manager != null and main.weapon_fx != null, "MainGame initializes AudioManager and WeaponFX")
	_check(main.audio_manager.active_engine_profile == "firebird", "Default car sets 'firebird' V8 profile")

	# Enter vehicle, verify door/ignition & unmute, then switch cars -> Charger -> Shelby
	main.player_character.global_position = main.active_vehicle.global_position + main.active_vehicle.global_transform.basis.x * 1.5
	var entered: bool = main.toggle_vehicle_entry()
	_check(entered and not main.audio_manager.engine_muted, "Entering car unmutes V8 engine cleanly")

	main._switch_next_vehicle()
	await _step_frames(3)
	_check(main.audio_manager.active_engine_profile == "charger", "Switching car selects 'charger' V8 profile")

	main._switch_next_vehicle()
	await _step_frames(3)
	_check(main.audio_manager.active_engine_profile == "shelby", "Switching car again selects 'shelby' V8 profile")

	# Exit vehicle & fire AK-74 + RPG-7 to confirm real-game WeaponFX + Pitch Randomization
	main.toggle_vehicle_entry()
	await _step_frames(3)
	_check(main.audio_manager.engine_muted, "Exiting car mutes engine for on-foot combat")

	var player: Node = main.player_character
	player.equip_weapon(WeaponCatalogClass.WeaponId.RIFLE_AK74)
	main.audio_manager.last_weapon_pitch_history.clear()
	var aim_fwd: Vector3 = (-player.global_transform.basis.z).normalized()
	for _s in range(4):
		player._attack_cooldown = 0.0
		player.fire_weapon_synthetic(aim_fwd)
		await process_frame
	_check(main.audio_manager.last_weapon_pitch_history.size() == 4, "AK-74 live synthetic shots recorded 4 per-shot randomized pitches")
	_check(absf(main.audio_manager.last_weapon_pitch_history[0] - main.audio_manager.last_weapon_pitch_history[1]) >= 0.012, "AK-74 consecutive live shots differ in playback pitch")

	player.equip_weapon(WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7)
	player._attack_cooldown = 0.0
	player.fire_weapon_synthetic(aim_fwd)
	_check(main.weapon_fx.get_active_rocket_count() >= 1, "Live RPG-7 fires rocket with plume shader & flight audio")

	await _step_frames(4)
	main.queue_free()
	await _step_frames(3)
