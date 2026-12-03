extends SceneTree

## Headless verification test suite for Sketchfab arsenal, Mixamo weapon
## shooting/melee animations, reloading, aiming/sniper scope, and strict
## ALWAYS ONE-SHOT lethal guarantees on Sniper (L118A1) and Explosive (RPG-7).

const WeaponCatalogClass = preload("res://scripts/weapons/weapon_catalog.gd")

var _failures: Array[String] = []
var _last_fired_weapon: int = -1
var _last_fired_anim: String = ""

func _init() -> void:
	create_timer(45.0).timeout.connect(func():
		printerr("FAIL: test_weapons_combat timed out")
		quit(1)
	)
	call_deferred("_run_tests")

func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		printerr("  [FAIL] ", msg)
	else:
		print("  [PASS] ", msg)

func _step_frames(count: int, dt_physics: bool = true) -> void:
	for _i in range(count):
		if dt_physics:
			await physics_frame
		else:
			await process_frame

func _has_mesh_instance(node: Node) -> bool:
	if node is MeshInstance3D:
		return true
	for child in node.get_children():
		if _has_mesh_instance(child):
			return true
	return false

func _on_weapon_fired(wid: int, anim_name: String) -> void:
	_last_fired_weapon = wid
	_last_fired_anim = anim_name

func _run_tests() -> void:
	print("=== Weapon & Zombie Combat Test Suite ===")

	# 1. Verify all 6 Sketchfab weapon GLBs load cleanly and have meshes
	for wid in WeaponCatalogClass.SLOT_ORDER:
		var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(wid)
		var mpath: String = str(cfg.get("model_path", ""))
		var scn: PackedScene = load(mpath)
		_assert_true(scn != null, "Weapon GLB loads: " + mpath)
		if scn:
			var inst := scn.instantiate()
			_assert_true(_has_mesh_instance(inst), "Weapon GLB has MeshInstance3D: " + cfg["key"])
			inst.free()

	# 2. Verify mechanic_character.glb has all 29 locomotion + Mixamo weapon clips
	var char_scn: PackedScene = load("res://assets/models/player/mechanic_character.glb")
	_assert_true(char_scn != null, "mechanic_character.glb loads")
	if char_scn:
		var char_inst := char_scn.instantiate()
		var anim_p: AnimationPlayer = char_inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
		_assert_true(anim_p != null, "mechanic_character.glb has AnimationPlayer")
		if anim_p:
			var expected_clips: Array[String] = [
				"Idle", "Walk", "Run", "Dash",
				"MeleeIdle", "MeleeAttackH", "MeleeAttackD",
				"PistolIdle", "PistolShoot",
				"RifleIdle", "RifleShootRapid",
				"ShotgunIdle", "ShotgunShoot",
				"SniperIdle", "SniperShoot",
				"ExplosiveIdle", "ExplosiveShoot",
				"RifleReload"
			]
			for clip_name in expected_clips:
				_assert_true(anim_p.has_animation(clip_name), "Mixamo clip exists: " + clip_name)
		char_inst.free()

	# 3. Boot MainGame cleanly and grab live subsystems
	var main_scn: PackedScene = load("res://scenes/main.tscn")
	var main_game = main_scn.instantiate()
	root.add_child(main_game)
	await _step_frames(20)

	var pc = main_game.player_character
	var zm = main_game.zombie_manager
	var vcam = main_game.vehicle_camera
	var hud = main_game.hud
	var wfx = main_game.weapon_fx

	_assert_true(pc != null, "PlayerCharacter exists in MainGame")
	_assert_true(zm != null, "ZombieManager exists in MainGame")
	_assert_true(vcam != null, "VehicleCamera exists in MainGame")
	_assert_true(hud != null, "HUD exists in MainGame")
	_assert_true(wfx != null, "WeaponFX exists in MainGame")

	_assert_true(pc.anim_player.get_animation("PistolIdle").loop_mode == Animation.LOOP_LINEAR, "Runtime PistolIdle loops")
	_assert_true(pc.anim_player.get_animation("SniperShoot").loop_mode == Animation.LOOP_NONE, "Runtime SniperShoot does not loop")
	_assert_true(pc.anim_player.get_animation("ExplosiveShoot").loop_mode == Animation.LOOP_NONE, "Runtime ExplosiveShoot does not loop")

	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)
	pc.weapon_fired.connect(_on_weapon_fired)

	# 4. Verify equipping each weapon 1..6 and holstering 0
	for wid in WeaponCatalogClass.SLOT_ORDER:
		pc.equip_weapon(wid, true)
		await _step_frames(3)
		_assert_true(pc.get_equipped_weapon_id() == wid, "Equip slot weapon id=" + str(wid))
		var active_node: Node3D = pc.get_weapon_model_node(wid)
		_assert_true(active_node != null and active_node.visible, "Equipped model visible for wid=" + str(wid))
		for other_wid in WeaponCatalogClass.SLOT_ORDER:
			if other_wid != wid:
				var other_node: Node3D = pc.get_weapon_model_node(other_wid)
				_assert_true(other_node != null and not other_node.visible, "Non-equipped weapon hidden for wid=" + str(other_wid))

	pc.equip_weapon(WeaponCatalogClass.WeaponId.UNARMED, true)
	await _step_frames(2)
	_assert_true(pc.get_equipped_weapon_id() == WeaponCatalogClass.WeaponId.UNARMED, "Holster to UNARMED works")

	# Prepare open combat test lane on the spherical surface in front of the player
	var p_up: Vector3 = pc.global_position.normalized()
	var fwd: Vector3 = (-pc.global_transform.basis.z).slide(p_up).normalized()
	var right: Vector3 = fwd.cross(p_up).normalized()
	var biome = main_game.world_streamer.biome_manager
	var planet_r: float = biome.PLANET_RADIUS

	var spawn_on_surface := func(variant: int, fwd_dist: float, right_off: float):
		var radial_dir: Vector3 = (pc.global_position + fwd * fwd_dist + right * right_off).normalized()
		var surf_r: float = planet_r + biome.get_height_3d(radial_dir)
		var wpos: Vector3 = radial_dir * (surf_r + 0.05)
		return zm.spawn_zombie_at(variant, wpos, -fwd)

	# 5. Fire Axe melee combat test
	pc.equip_weapon(WeaponCatalogClass.WeaponId.FIRE_AXE, true)
	var z_axe = spawn_on_surface.call(zm.ZombieCharacterClass.ZombieVariant.WALKER, 2.0, 0.0)
	await _step_frames(6)
	_last_fired_anim = ""
	_assert_true(pc.fire_weapon_synthetic(fwd), "Fire Axe synthetic attack succeeds")
	_assert_true(_last_fired_anim == "MeleeAttackH", "Fire Axe plays MeleeAttackH on first swing")
	await _step_frames(22) # > hit_delay (0.22s)
	_assert_true(z_axe.health <= 0.0 and z_axe.ai_state == z_axe.AIState.DEAD, "Fire Axe cleave kills nearby Walker")

	# Wait cooldown and test alternating MeleeAttackD
	await _step_frames(22)
	_last_fired_anim = ""
	pc.fire_weapon_synthetic(fwd)
	_assert_true(_last_fired_anim == "MeleeAttackD", "Fire Axe alternates to MeleeAttackD on second swing")

	# 6. M1911 Pistol, AK-74 Rifle, SPAS-12 Shotgun distinct shoot anims, damage, and reload
	pc.equip_weapon(WeaponCatalogClass.WeaponId.PISTOL_M1911, true)
	var z_pistol = spawn_on_surface.call(zm.ZombieCharacterClass.ZombieVariant.RUNNER, 12.0, 2.5)
	await _step_frames(6)
	var aim_pistol: Vector3 = (z_pistol.global_position + p_up * 1.15 - (pc.global_position + p_up * 1.35)).normalized()
	_last_fired_anim = ""
	_assert_true(pc.fire_weapon_synthetic(aim_pistol), "Pistol synthetic fire succeeds")
	_assert_true(_last_fired_anim == "PistolShoot", "Pistol emits PistolShoot animation")
	_assert_true(int(pc.weapon_ammo[WeaponCatalogClass.WeaponId.PISTOL_M1911]) == 11, "Pistol decrements ammo 12->11")
	_assert_true(z_pistol.health < z_pistol.max_health, "Pistol damages target zombie")
	_assert_true(pc.start_reload(), "Pistol start_reload() initiates reload")
	await _step_frames(75) # > 1.05s reload
	_assert_true(not pc.is_reloading and int(pc.weapon_ammo[WeaponCatalogClass.WeaponId.PISTOL_M1911]) == 12, "Pistol reload restores 12/12 ammo")

	pc.equip_weapon(WeaponCatalogClass.WeaponId.RIFLE_AK74, true)
	var z_rifle = spawn_on_surface.call(zm.ZombieCharacterClass.ZombieVariant.WALKER, 15.0, -2.5)
	await _step_frames(6)
	var aim_rifle: Vector3 = (z_rifle.global_position + p_up * 1.15 - (pc.global_position + p_up * 1.35)).normalized()
	_last_fired_anim = ""
	_assert_true(pc.fire_weapon_synthetic(aim_rifle), "AK-74 synthetic fire succeeds")
	_assert_true(_last_fired_anim == "RifleShootRapid", "AK-74 emits RifleShootRapid animation")
	_assert_true(int(pc.weapon_ammo[WeaponCatalogClass.WeaponId.RIFLE_AK74]) == 29, "AK-74 decrements ammo 30->29")
	_assert_true(z_rifle.health < z_rifle.max_health, "AK-74 damages target zombie")

	pc.equip_weapon(WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12, true)
	var z_shotgun = spawn_on_surface.call(zm.ZombieCharacterClass.ZombieVariant.RUNNER, 4.2, -1.0)
	await _step_frames(6)
	var aim_sg: Vector3 = (z_shotgun.global_position + p_up * 1.05 - (pc.global_position + p_up * 1.35)).normalized()
	_last_fired_anim = ""
	_assert_true(pc.fire_weapon_synthetic(aim_sg), "SPAS-12 synthetic fire succeeds")
	_assert_true(_last_fired_anim == "ShotgunShoot", "SPAS-12 emits ShotgunShoot animation")
	_assert_true(int(pc.weapon_ammo[WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12]) == 7, "SPAS-12 decrements ammo 8->7")
	_assert_true(z_shotgun.health <= 0.0, "SPAS-12 point-blank buckshot kills Runner")

	# 7. SNIPER (L118A1) — ALWAYS ONE-SHOT LETHAL + 3x Scope check
	var sniper_cfg: Dictionary = WeaponCatalogClass.get_weapon_config(WeaponCatalogClass.WeaponId.SNIPER_L118A1)
	_assert_true(bool(sniper_cfg.get("one_shot_kill", false)), "Sniper config sets one_shot_kill=true")
	pc.equip_weapon(WeaponCatalogClass.WeaponId.SNIPER_L118A1, true)
	await _step_frames(6)

	# Scope zoom toggle verification
	pc.set_aiming(true)
	vcam._process(0.25)
	_assert_true(pc._sniper_hidden, "Sniper scope hides 3rd-person character mesh during 3x zoom")
	_assert_true(hud.reticle_overlay.show_scope, "HUD enables sniper circular scope overlay")
	pc.set_aiming(false)
	vcam._process(0.25)
	_assert_true(not pc._sniper_hidden, "Exiting sniper scope restores character mesh")

	# Single shot vs full-health 160 HP Brute!
	var z_brute_sniper = spawn_on_surface.call(zm.ZombieCharacterClass.ZombieVariant.BRUTE, 26.0, 0.0)
	await _step_frames(4)
	_assert_true(z_brute_sniper.max_health >= 160.0 and z_brute_sniper.health == z_brute_sniper.max_health, "Sniper Brute target starts at full 160+ HP")
	var aim_sniper: Vector3 = (z_brute_sniper.global_position + p_up * 1.15 - (pc.global_position + p_up * 1.35)).normalized()
	_last_fired_anim = ""
	_assert_true(pc.fire_weapon_synthetic(aim_sniper), "Sniper fires synthetic shot")
	_assert_true(_last_fired_anim == "SniperShoot", "Sniper emits SniperShoot animation")
	_assert_true(z_brute_sniper.health <= 0.0 and z_brute_sniper.ai_state == z_brute_sniper.AIState.DEAD, "L118A1 Sniper ALWAYS ONE-SHOTS full-HP Brute in 1 single bullet")

	# Also confirm Sniper one-shots Walker with limb/leg shot!
	var z_walker_sniper = spawn_on_surface.call(zm.ZombieCharacterClass.ZombieVariant.WALKER, 22.0, 3.0)
	await _step_frames(62) # > 0.95s bolt cooldown (also syncs physics transform)
	var aim_leg: Vector3 = (z_walker_sniper.global_position + p_up * 0.45 - (pc.global_position + p_up * 1.35)).normalized()
	_assert_true(pc.fire_weapon_synthetic(aim_leg), "Sniper fires second shot after cooldown")
	_assert_true(z_walker_sniper.health <= 0.0 and z_walker_sniper.ai_state == z_walker_sniper.AIState.DEAD, "L118A1 Sniper ALWAYS ONE-SHOTS even on leg hit")

	# 8. EXPLOSIVE (RPG-7) — Rocket Projectile + ALWAYS ONE-SHOT LETHAL AoE BLAST
	var rpg_cfg: Dictionary = WeaponCatalogClass.get_weapon_config(WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7)
	_assert_true(bool(rpg_cfg.get("one_shot_kill", false)), "RPG-7 config sets one_shot_kill=true")
	pc.equip_weapon(WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7, true)
	var z_brute_rpg = spawn_on_surface.call(zm.ZombieCharacterClass.ZombieVariant.BRUTE, 18.0, -4.0)
	var z_walker_rpg = spawn_on_surface.call(zm.ZombieCharacterClass.ZombieVariant.WALKER, 19.0, -2.5)
	var z_runner_rpg = spawn_on_surface.call(zm.ZombieCharacterClass.ZombieVariant.RUNNER, 17.5, -5.2)
	await _step_frames(6)
	var aim_rpg: Vector3 = (z_brute_rpg.global_position + p_up * 0.95 - (pc.global_position + p_up * 1.35)).normalized()

	_last_fired_anim = ""
	_assert_true(pc.fire_weapon_synthetic(aim_rpg), "RPG-7 fires synthetic rocket")
	_assert_true(_last_fired_anim == "ExplosiveShoot", "RPG-7 emits ExplosiveShoot animation")
	_assert_true(wfx.get_active_rocket_count() >= 1, "RPG-7 spawns active rocket projectile node")

	# Let rocket travel (~0.45s at 48 m/s across 22m) and verify auto-reload finishes (~1.55s)
	var detonated: bool = false
	for _tick in range(90):
		await _step_frames(1)
		if wfx.get_active_rocket_count() == 0 and not detonated:
			detonated = true
			break
	_assert_true(detonated, "RPG-7 rocket impacted and detonated")
	_assert_true(z_brute_rpg.health <= 0.0 and z_brute_rpg.ai_state == z_brute_rpg.AIState.DEAD, "RPG-7 blast ALWAYS ONE-SHOTS full-HP Brute")
	_assert_true(z_walker_rpg.health <= 0.0 and z_walker_rpg.ai_state == z_walker_rpg.AIState.DEAD, "RPG-7 blast ALWAYS ONE-SHOTS nearby Walker")
	_assert_true(z_runner_rpg.health <= 0.0 and z_runner_rpg.ai_state == z_runner_rpg.AIState.DEAD, "RPG-7 blast ALWAYS ONE-SHOTS nearby Runner")

	# Wait for auto-reload delay + reload completion (~1.6s)
	await _step_frames(105)
	_assert_true(not pc.is_reloading and int(pc.weapon_ammo[WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7]) == 1, "RPG-7 auto-reloads cleanly back to 1/1 rocket")

	# 9. Walk-Mode Default Mouselook (no RMB), Default Armed Aiming & Over-Shoulder Gun-Sight Zoom
	pc.clear_synthetic_input()
	pc.equip_weapon(WeaponCatalogClass.WeaponId.RIFLE_AK74, true)
	pc.set_aiming(false)
	vcam._snap_to_chase()
	await _step_frames(10)
	_assert_true(not vcam.is_ui_modal_open and not vcam._walk_cursor_unlocked, "Walk mode starts with active mouselook camera control")

	var dir_before: Vector3 = vcam.character_cam_dir
	var pitch_before: float = vcam.character_cam_pitch
	var m_look := InputEventMouseMotion.new()
	m_look.relative = Vector2(120.0, -55.0)
	vcam._unhandled_input(m_look)
	_assert_true(vcam.character_cam_dir.angle_to(dir_before) > 0.25, "Walk mode rotates camera yaw on mouse movement without RMB held")
	_assert_true(vcam.character_cam_pitch < pitch_before - 0.12, "Walk mode rotates camera pitch on mouse movement without RMB held")

	# Default armed TPS locomotion tracks camera yaw & pitch even while strafing without RMB
	pc.set_synthetic_input(0.3, 0.9, false, false, false, false, false, false)
	for _f in range(28):
		await _step_frames(1)
	var cur_up: Vector3 = pc.global_position.normalized()
	var char_fwd: Vector3 = (-pc.global_transform.basis.z).slide(cur_up).normalized()
	_assert_true(char_fwd.dot(vcam.character_cam_dir.slide(cur_up).normalized()) > 0.90, "Armed walking/strafing faces camera aim direction by default")
	_assert_true(absf(pc.weapon_pose_modifier.aim_pitch_rad - vcam.get_aim_pitch_rad()) < 0.05, "Armed weapon pose tracks camera elevation pitch without RMB")
	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)

	# RMB / ADS gun-sight zoom on non-sniper firearms keeps 3rd-person character visible & zooms closely
	for ads_wid in [
		WeaponCatalogClass.WeaponId.PISTOL_M1911,
		WeaponCatalogClass.WeaponId.RIFLE_AK74,
		WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12,
		WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7,
	]:
		var acfg: Dictionary = WeaponCatalogClass.get_weapon_config(ads_wid)
		pc.equip_weapon(ads_wid, true)
		pc.set_aiming(true)
		await _step_frames(20)
		var cam_dist: float = vcam.camera.global_position.distance_to(pc.global_position + cur_up * float(acfg.get("ads_height_off", 1.54)))
		_assert_true(not pc._sniper_hidden and pc.visual_root.visible, "%s tight ADS keeps 3rd-person character visible" % str(acfg["name"]))
		_assert_true(vcam.camera.fov < 50.0, "%s ADS zooms camera FOV below 50 deg (got %.1f)" % [str(acfg["name"]), vcam.camera.fov])
		_assert_true(cam_dist < 1.85, "%s ADS zooms tight over shoulder (dist %.2fm)" % [str(acfg["name"]), cam_dist])
		_assert_true(not hud.reticle_overlay.show_scope, "%s ADS does not use Sniper full-screen scope overlay" % str(acfg["name"]))
	pc.set_aiming(false)
	await _step_frames(22)
	_assert_true(vcam.camera.fov > 60.0, "Releasing ADS restores normal third-person FOV")

	# 10. Visual Alignment, Left-Hand Foregrip IK & RPG-7 Head Clearance Verification
	var sk_test: Skeleton3D = pc.get_skeleton()
	var lwa_test := BoneAttachment3D.new()
	lwa_test.bone_name = "mixamorig_LeftHand"
	sk_test.add_child(lwa_test)
	var head_ba_test := BoneAttachment3D.new()
	head_ba_test.bone_name = "mixamorig_Head"
	sk_test.add_child(head_ba_test)
	vcam.character_cam_pitch = 0.22
	await _step_frames(8)

	for wid_chk in [
		WeaponCatalogClass.WeaponId.PISTOL_M1911,
		WeaponCatalogClass.WeaponId.RIFLE_AK74,
		WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12,
		WeaponCatalogClass.WeaponId.SNIPER_L118A1,
		WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7,
	]:
		var wcfg: Dictionary = WeaponCatalogClass.get_weapon_config(wid_chk)
		pc.equip_weapon(wid_chk, true)
		await _step_frames(22)
		var chk_up: Vector3 = pc.global_position.normalized()
		var chk_fwd: Vector3 = (-pc.global_transform.basis.z).slide(chk_up).normalized()
		var w_mdl: Node3D = pc.get_weapon_model_node(wid_chk)
		var lh_palm_chk: Vector3 = lwa_test.global_transform * Vector3(-0.010, 0.082, 0.026)
		var fg_pos_chk: Vector3 = pc.get_foregrip_world_pos()
		var ik_err: float = lh_palm_chk.distance_to(fg_pos_chk)
		_assert_true(ik_err <= 0.06, "%s left-hand IK matches ForegripMarker (err=%.4fm)" % [str(wcfg["name"]), ik_err])
		_assert_true((-w_mdl.global_transform.basis.z).dot(chk_fwd) >= 0.94, "%s barrel aligns with aim direction" % str(wcfg["name"]))
		_assert_true(w_mdl.global_transform.basis.y.dot(chk_up) >= 0.94, "%s sights remain upright" % str(wcfg["name"]))
		if wid_chk == WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7:
			var h_dist: float = head_ba_test.global_position.distance_to(w_mdl.global_position)
			_assert_true(h_dist >= 0.25, "RPG-7 grip clears head cleanly (%.3fm)" % h_dist)

	# 11. All Firearms Reload Clearance & Completion Verification
	for wid_rel in [
		WeaponCatalogClass.WeaponId.PISTOL_M1911,
		WeaponCatalogClass.WeaponId.RIFLE_AK74,
		WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12,
		WeaponCatalogClass.WeaponId.SNIPER_L118A1,
		WeaponCatalogClass.WeaponId.EXPLOSIVE_RPG7,
	]:
		var rcfg: Dictionary = WeaponCatalogClass.get_weapon_config(wid_rel)
		pc.equip_weapon(wid_rel, true)
		pc.weapon_ammo[wid_rel] = 0
		await _step_frames(6)
		_assert_true(pc.start_reload(), "%s starts reload cleanly" % str(rcfg["name"]))
		var w_mdl_r: Node3D = pc.get_weapon_model_node(wid_rel)
		var min_head_clr: float = 99.0
		var min_muzzle_head_clr: float = 99.0
		var reload_frames: int = int(ceil(float(rcfg.get("reload_time", 1.2)) * 60.0)) + 10
		for _rf in range(reload_frames):
			await _step_frames(1)
			if pc.is_reloading and w_mdl_r:
				var hd: Vector3 = head_ba_test.global_position
				min_head_clr = minf(min_head_clr, hd.distance_to(w_mdl_r.global_position))
				min_muzzle_head_clr = minf(min_muzzle_head_clr, hd.distance_to(pc.get_weapon_muzzle_world_pos()))
		_assert_true(not pc.is_reloading and int(pc.weapon_ammo[wid_rel]) == int(rcfg["mag_size"]), "%s completes reload to full mag" % str(rcfg["name"]))
		_assert_true(min_head_clr >= 0.20 and min_muzzle_head_clr >= 0.20, "%s reload clears head/face (grip=%.3fm, muzzle=%.3fm)" % [str(rcfg["name"]), min_head_clr, min_muzzle_head_clr])

	lwa_test.queue_free()
	head_ba_test.queue_free()
	pc.clear_synthetic_input()
	main_game.queue_free()
	await _step_frames(2, false)

	if _failures.is_empty():
		print("ALL WEAPON COMBAT TESTS PASSED!")
		quit(0)
	else:
		printerr("FAILED ", _failures.size(), " WEAPON COMBAT ASSERTIONS")
		quit(1)
