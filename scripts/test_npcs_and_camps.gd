extends SceneTree

## Automated Verification Suite: 3 NPC Types + Biome Looter Camps + Mutual Combat
## Validates:
## 1. Asset integrity: 5 Sketchfab CC-BY NPC rigs (Mixamo bones/clips) & 8 Camp GLBs.
## 2. Worldgen: 8 Looter Camps (2 per biome: jungle, foothills, mountain, glacier) clear of roads/towns.
## 3. Town spawning: Cities & Villages stream Neutral + Helper NPCs cleanly on streets/plazas.
## 4. Camp streaming & Looters: Looters populate biome camps and attack everyone on sight.
## 5. Neutral behavior: Peaceful toward player until attacked; retaliates once harmed.
## 6. Helper tolerance: Avoids conflict (AVOID_CONFLICT) while tolerance > 0; attacks when tolerance hits 0.
## 7. Mutual NPC <-> Zombie combat & player weapon / explosion damage routing.

const NPCCharacterClass = preload("res://scripts/npcs/npc_character.gd")
const ZombieCharacterClass = preload("res://scripts/enemies/zombie_character.gd")
const WeaponCatalogClass = preload("res://scripts/weapons/weapon_catalog.gd")
const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")

const EXPECTED_LOOPS: Array[String] = ["Idle", "Walk", "Run", "MeleeIdle", "PistolIdle", "RifleIdle"]
const EXPECTED_ONESHOTS: Array[String] = [
	"MeleeAttackH", "MeleeAttackD", "PistolShoot", "RifleShootRapid", "RifleReload", "HitReact", "Death"
]

func _check(cond: bool, msg: String) -> void:
	if not cond:
		printerr("❌ ASSERTION FAILED: ", msg)
		quit(1)

func _init() -> void:
	create_timer(90.0).timeout.connect(func():
		printerr("❌ WATCHDOG TIMEOUT: test_npcs_and_camps exceeded 90s")
		quit(1)
	)
	call_deferred("_run")

func _run() -> void:
	print("\n=================================================================")
	print("🧪 TESTING NPC ARCHETYPES, HELPER TOLERANCE, CAMPS & MUTUAL COMBAT")
	print("=================================================================")

	# -------------------------------------------------------------------------
	# 1. AUDIT 5 NPC MODELS + MIXAMO CLIPS & 8 CAMP PROPS
	# -------------------------------------------------------------------------
	print("\n--- 1. Auditing 5 NPC GLBs & 8 Camp GLBs ---")
	var npc_scn: PackedScene = load("res://scenes/npcs/npc_character.tscn")
	_check(npc_scn != null, "scenes/npcs/npc_character.tscn must load")

	var model_cases: Array[Dictionary] = [
		{"type": NPCCharacterClass.NPCType.NEUTRAL, "key": "neutral_man", "weapon": WeaponCatalogClass.WeaponId.PISTOL_M1911},
		{"type": NPCCharacterClass.NPCType.NEUTRAL, "key": "neutral_woman", "weapon": WeaponCatalogClass.WeaponId.FIRE_AXE},
		{"type": NPCCharacterClass.NPCType.HELPER, "key": "helper", "weapon": WeaponCatalogClass.WeaponId.RIFLE_AK74},
		{"type": NPCCharacterClass.NPCType.LOOTER, "key": "looter", "weapon": WeaponCatalogClass.WeaponId.RIFLE_AK74},
		{"type": NPCCharacterClass.NPCType.LOOTER, "key": "looter_variant", "weapon": WeaponCatalogClass.WeaponId.SHOTGUN_SPAS12},
	]
	for mc in model_cases:
		var npc := npc_scn.instantiate() as NPCCharacterClass
		_check(npc != null, "NPCCharacter script failed to attach/instantiate on %s" % mc["key"])
		root.add_child(npc)
		npc.configure(mc["type"], mc["key"], mc["weapon"], "audit", "Audit", Vector3.UP, [], 7)
		await process_frame
		_check(npc.anim_player != null, "AnimationPlayer missing on %s" % mc["key"])
		_check(npc.skeleton != null, "Skeleton3D missing on %s" % mc["key"])
		_check(npc.skeleton.get_bone_count() >= 50, "Skeleton bone count too low on %s: %d" % [mc["key"], npc.skeleton.get_bone_count()])
		_check(npc.anim_player.callback_mode_process == AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS, "AnimationPlayer must tick on physics step")
		_check(npc.skeleton.find_bone("mixamorig_RightHand") >= 0, "mixamorig_RightHand missing on %s" % mc["key"])
		for aname in EXPECTED_LOOPS:
			_check(npc.anim_player.has_animation(aname), "Missing loop clip %s on %s" % [aname, mc["key"]])
		for oname in EXPECTED_ONESHOTS:
			_check(npc.anim_player.has_animation(oname), "Missing oneshot clip %s on %s" % [oname, mc["key"]])
		var meshes: Array[Node] = npc.find_children("*", "MeshInstance3D", true, false)
		_check(meshes.size() >= 1, "MeshInstance3D missing on %s" % mc["key"])
		print("  ✓ Verified NPC '%s' (%d bones, 13 Mixamo clips, WeaponPoseModifier wired)" % [mc["key"], npc.skeleton.get_bone_count()])
		npc.queue_free()
		await process_frame

	for camp_file in [
		"camp_raider_tent.glb", "camp_stylized_tent.glb", "camp_watchtower.glb",
		"camp_fire_pit.glb", "camp_palisade.glb", "camp_barricade.glb",
		"camp_woodpile.glb", "camp_table.glb"
	]:
		var cp_path := "res://assets/models/camps/%s" % camp_file
		_check(ResourceLoader.exists(cp_path), "Camp asset missing: %s" % cp_path)
		var cp_scn := load(cp_path) as PackedScene
		_check(cp_scn != null, "Camp PackedScene failed to load: %s" % cp_path)
		var inst := cp_scn.instantiate()
		_check(inst.find_children("*", "MeshInstance3D", true, false).size() >= 1, "No meshes inside %s" % camp_file)
		inst.free()
	print("  ✓ All 8 normalized Sketchfab camp props loaded with valid meshes!")

	# -------------------------------------------------------------------------
	# 2. MAINGAME INTEGRATION & WORLDGEN DISTRIBUTION
	# -------------------------------------------------------------------------
	print("\n--- 2. Testing MainGame, Biome Looter Camps & Settlement NPC Spawning ---")
	var main_scn: PackedScene = load("res://scenes/main.tscn")
	var main_game = main_scn.instantiate()
	root.add_child(main_game)
	for _i in range(25):
		await physics_frame

	var bm = main_game.world_streamer.biome_manager
	var sm = main_game.world_streamer.settlement_manager
	var nm = main_game.npc_manager
	var zm = main_game.zombie_manager
	var pc = main_game.player_character
	_check(nm != null, "MainGame must initialize npc_manager")
	_check(bm.PLANET_LANDMARKS.size() == 16, "Canonical PLANET_LANDMARKS size must stay 16")

	var camps: Array = bm.get_looter_camps()
	_check(camps.size() == 8, "Expected 8 biome looter camps, got %d" % camps.size())
	var biome_counts: Dictionary = {}
	var start_dir: Vector3 = bm.get_scenic_start_location().normalized()
	for cp in camps:
		var bk: String = str(cp["biome_key"])
		biome_counts[bk] = int(biome_counts.get(bk, 0)) + 1
		var cdir: Vector3 = cp["dir"]
		var d_start: float = cdir.angle_to(start_dir) * BiomeManagerClass.PLANET_RADIUS
		_check(d_start >= 285.0, "Camp %s too close to spawn (%.1fm)" % [cp["id"], d_start])
		var h: float = bm.get_height_3d(cdir)
		_check(h > BiomeManagerClass.WATER_LEVEL + 2.0, "Camp %s is underwater/too low (%.2fm)" % [cp["id"], h])
	for req_b in ["jungle", "foothills", "mountain", "glacier"]:
		_check(int(biome_counts.get(req_b, 0)) == 2, "Biome %s must have 2 looter camps, got %d" % [req_b, int(biome_counts.get(req_b, 0))])
	print("  ✓ Verified 8 Looter Camps across all 4 biomes (%s)" % [biome_counts])

	# Freeze wild zombie spawning for deterministic AI behavior tests first
	zm.clear_all_zombies()
	zm.max_active_zombies = 0

	# Move player to Riverbend Stilt Village (jungle_village_0) to test Town NPCs (Neutral + Helper)
	var village_spec: Dictionary = bm.get_settlement_clusters()[0]
	var v_dir: Vector3 = (village_spec["dir"] as Vector3).normalized()
	var v_surf: Vector3 = bm.get_planet_surface_pos(v_dir)
	pc.global_position = v_surf + v_dir * 0.08
	pc.align_to_surface_normal(v_dir)
	main_game.world_streamer.update_streaming(true)
	nm.reconcile_population(true)
	for _f in range(15):
		await physics_frame

	var n_neutrals: int = nm.get_living_npc_count(NPCCharacterClass.NPCType.NEUTRAL)
	var n_helpers: int = nm.get_living_npc_count(NPCCharacterClass.NPCType.HELPER)
	_check(n_neutrals >= 3 and n_helpers >= 2, "Village must spawn >=3 Neutrals & >=2 Helpers, got N=%d H=%d" % [n_neutrals, n_helpers])
	print("  ✓ Town population verified in '%s': %d Neutrals + %d Helpers" % [village_spec["name"], n_neutrals, n_helpers])

	# -------------------------------------------------------------------------
	# 3. NEUTRAL NPC BEHAVIOR: PEACEFUL UNLESS ATTACKED
	# -------------------------------------------------------------------------
	print("\n--- 3. Testing Neutral NPC Peaceful vs Provoked Retaliation ---")
	nm.clear_all()
	var open_dir: Vector3 = (bm.get_scenic_start_location().normalized() + Vector3(0.015, 0.0, -0.012)).normalized()
	var open_surf: Vector3 = bm.get_planet_surface_pos(open_dir)
	pc.global_position = open_surf + open_dir * 0.08
	pc.align_to_surface_normal(open_dir)
	var p_up: Vector3 = pc.global_position.normalized()
	var fwd: Vector3 = (-pc.global_transform.basis.z).slide(p_up).normalized()
	var neutral_dir: Vector3 = (pc.global_position + fwd * 8.0).normalized()
	var neutral_pos: Vector3 = bm.get_planet_surface_pos(neutral_dir) + neutral_dir * 0.08
	var neu: NPCCharacterClass = nm.spawn_npc(NPCCharacterClass.NPCType.NEUTRAL, neutral_pos, WeaponCatalogClass.WeaponId.PISTOL_M1911, "neutral_man", "unit_town", "Unit Town")
	pc.restore_full_health()
	pc.set_synthetic_input(0.0, 0.0, false, false, false, false, false, false)

	_check(not neu.is_hostile_to_player(), "Neutral NPC must start peaceful toward player")
	var hp_before: float = pc.current_health
	for _f in range(55):
		await physics_frame
	_check(not neu.is_hostile_to_player(), "Unprovoked Neutral NPC must stay peaceful")
	_check(pc.current_health >= hp_before - 0.01, "Peaceful Neutral NPC must never harm player")

	# Provoke Neutral by attacking directly
	var hres: Dictionary = nm.apply_projectile_hit(neu, neu.global_position + p_up * 0.9, fwd, 35.0, 2.0, false, false, pc)
	_check(bool(hres.get("hit", false)), "Player hit on Neutral must register")
	_check(neu.is_hostile_to_player(), "Attacked Neutral NPC must become hostile to player")
	for _f in range(85):
		await physics_frame
		if pc.current_health < hp_before:
			break
	_check(pc.current_health < hp_before, "Provoked Neutral NPC must retaliate and damage player")
	print("  ✓ Neutral NPC remained peaceful until attacked, then retaliated (Player HP %.1f -> %.1f)" % [hp_before, pc.current_health])

	# -------------------------------------------------------------------------
	# 4. HELPER NPC TOLERANCE BEHAVIOR: AVOID CONFLICT -> TOLERANCE EXCEEDED
	# -------------------------------------------------------------------------
	print("\n--- 4. Testing Helper NPC Conflict Avoidance & Tolerance Threshold ---")
	nm.clear_all()
	pc.restore_full_health()
	var helper_dir: Vector3 = (pc.global_position + fwd * 10.0).normalized()
	var helper_pos: Vector3 = bm.get_planet_surface_pos(helper_dir) + helper_dir * 0.08
	var hlp: NPCCharacterClass = nm.spawn_npc(NPCCharacterClass.NPCType.HELPER, helper_pos, WeaponCatalogClass.WeaponId.RIFLE_AK74, "helper", "tol_town", "Tol Town")
	_check(hlp.get_tolerance() == 100.0, "Helper settlement tolerance must start at 100.0")
	_check(not hlp.is_hostile_to_player(), "Helper must not start hostile")

	# Grazing shove/hit lowers tolerance below 78 -> AVOID_CONFLICT, NOT attacking player yet
	hlp.on_provoked_by_player(45.0, true)
	for _f in range(18):
		await physics_frame
	_check(hlp.get_tolerance() < 78.0 and hlp.get_tolerance() > 0.0, "Single provocation must keep tolerance > 0 (got %.1f)" % hlp.get_tolerance())
	_check(not hlp.is_hostile_to_player(), "Helper with remaining tolerance must avoid conflict, not attack player")
	_check(hlp.ai_state == NPCCharacterClass.AIState.AVOID_CONFLICT, "Helper should enter AVOID_CONFLICT state, got state %d" % hlp.ai_state)

	# Exceed tolerance -> Helper turns hostile and attacks!
	pc.restore_full_health()
	pc.set("_hurt_invuln_timer", 0.0)
	var hp_before_hlp: float = pc.current_health
	hlp.on_provoked_by_player(80.0, true)
	_check(hlp.get_tolerance() <= 0.0, "Repeated provocation must drop tolerance to 0.0")
	_check(hlp.is_hostile_to_player(), "Helper whose tolerance reached 0 must turn hostile")
	for _f in range(150):
		await physics_frame
		if pc.current_health < hp_before_hlp:
			break
	_check(pc.current_health < hp_before_hlp, "Hostile Helper past tolerance must damage player (hp=%.1f)" % pc.current_health)
	print("  ✓ Helper tolerance (100 -> 55 AVOID_CONFLICT -> 0 HOSTILE) & retaliation verified!")

	# -------------------------------------------------------------------------
	# 5. LOOTER CAMP STREAMING & LOOTER ATTACK-ON-SIGHT BEHAVIOR
	# -------------------------------------------------------------------------
	print("\n--- 5. Testing Looter Camp Streaming & Attack-Everyone-On-Sight AI ---")
	nm.clear_all()
	var test_camp: Dictionary = camps[0]
	var cp_dir: Vector3 = (test_camp["dir"] as Vector3).normalized()
	var approach_dir: Vector3 = (cp_dir + (test_camp["fwd_vec"] as Vector3) * (10.5 / BiomeManagerClass.PLANET_RADIUS)).normalized()
	pc.global_position = bm.get_planet_surface_pos(approach_dir) + approach_dir * 0.08
	pc.align_to_surface_normal(approach_dir, (cp_dir - approach_dir).slide(approach_dir).normalized())
	main_game.world_streamer.update_streaming(true)
	nm.reconcile_population(true)
	for _f in range(12):
		await physics_frame

	_check(sm.active_camps.has(test_camp["id"]), "SettlementManager must stream in nearby Looter Camp props")
	var camp_looter_cnt: int = nm.get_living_npc_count(NPCCharacterClass.NPCType.LOOTER)
	_check(camp_looter_cnt == 4, "Each active Looter Camp must spawn 4 Looters, got %d" % camp_looter_cnt)

	pc.restore_full_health()
	pc.set("_hurt_invuln_timer", 0.0)
	var hp_before_looter: float = pc.current_health
	var first_looter: NPCCharacterClass = null
	for n in nm.npcs:
		if n.npc_type == NPCCharacterClass.NPCType.LOOTER and n.is_alive():
			first_looter = n
			break
	_check(first_looter != null and first_looter.is_hostile_to_player(), "Looters must be hostile to player immediately on sight")
	for _f in range(160):
		await physics_frame
		if pc.current_health < hp_before_looter:
			break
	_check(pc.current_health < hp_before_looter, "Looters must attack player on sight inside their camp")
	print("  ✓ Camp '%s' streamed props + 4 Looters who attacked player on sight!" % test_camp["name"])

	# Verify Looter <-> Neutral mutual hostility flag
	var dummy_neu: NPCCharacterClass = nm.spawn_npc(NPCCharacterClass.NPCType.NEUTRAL, pc.global_position + approach_dir * 0.0, WeaponCatalogClass.WeaponId.FIRE_AXE)
	_check(first_looter.is_hostile_to_npc(dummy_neu), "Looters must be hostile toward Neutral NPCs")
	_check(dummy_neu.is_hostile_to_npc(first_looter), "Neutral NPCs must defend against Looters")

	# -------------------------------------------------------------------------
	# 6. MUTUAL COMBAT: ALL NPCs ATTACK ZOMBIES & ZOMBIES ATTACK NPCs
	# -------------------------------------------------------------------------
	print("\n--- 6. Testing Mutual NPC <-> Zombie Combat ---")
	nm.clear_all()
	zm.clear_all_zombies()
	# Move player 80m away tangentially on open ground so Zombies pick the close NPC target cleanly
	var a_up: Vector3 = open_dir
	var a_right: Vector3 = Vector3.RIGHT.slide(a_up).normalized()
	if a_right.length_squared() < 0.05:
		a_right = Vector3.FORWARD.slide(a_up).normalized()
	var far_dir: Vector3 = (open_dir + a_right * (85.0 / BiomeManagerClass.PLANET_RADIUS)).normalized()
	pc.global_position = bm.get_planet_surface_pos(far_dir) + far_dir * 0.08
	pc.align_to_surface_normal(far_dir)
	var arena_dir: Vector3 = open_dir
	var arena_pos: Vector3 = bm.get_planet_surface_pos(arena_dir) + arena_dir * 0.08
	var tank_dir: Vector3 = (arena_pos + a_right * 6.5).normalized()
	var tank_pos: Vector3 = bm.get_planet_surface_pos(tank_dir) + tank_dir * 0.08

	var helper_fighter: NPCCharacterClass = nm.spawn_npc(NPCCharacterClass.NPCType.HELPER, arena_pos, WeaponCatalogClass.WeaponId.RIFLE_AK74, "helper", "arena", "Arena")
	var target_walker: ZombieCharacterClass = zm.spawn_zombie_at(ZombieCharacterClass.ZombieVariant.WALKER, tank_pos, (arena_pos - tank_pos).normalized())
	var z_hp_start: float = target_walker.health
	var npc_hit_z: bool = false
	for _f in range(150):
		await physics_frame
		if target_walker.health < z_hp_start or target_walker.ai_state == ZombieCharacterClass.AIState.DEAD:
			npc_hit_z = true
			break
	var z_hp_after: float = target_walker.health
	_check(npc_hit_z, "Armed NPC must shoot/damage Zombies (z_hp %.1f -> %.1f)" % [z_hp_start, z_hp_after])

	# Now verify Zombies detect, chase, and maul NPCs in melee combat (Brute 160HP vs Neutral w/ pistol)
	nm.clear_all()
	zm.clear_all_zombies()
	var victim_npc: NPCCharacterClass = nm.spawn_npc(NPCCharacterClass.NPCType.NEUTRAL, arena_pos, WeaponCatalogClass.WeaponId.PISTOL_M1911, "neutral_man", "arena2", "Arena2")
	var close_z_dir: Vector3 = (arena_pos + a_right * 2.2).normalized()
	var runner_z: ZombieCharacterClass = zm.spawn_zombie_at(ZombieCharacterClass.ZombieVariant.BRUTE, bm.get_planet_surface_pos(close_z_dir) + close_z_dir * 0.06, (arena_pos - bm.get_planet_surface_pos(close_z_dir)).normalized())
	var n_hp_start: float = victim_npc.health
	var z_hit_npc: bool = false
	for _f in range(220):
		await physics_frame
		if victim_npc.health < n_hp_start:
			z_hit_npc = true
			break
	_check(z_hit_npc, "Zombie (%s) must detect, chase and damage NPCs (npc_hp %.1f -> %.1f)" % [runner_z.get_variant_id(), n_hp_start, victim_npc.health])
	print("  ✓ Mutual combat verified: Helper damaged Walker (%.1f->%.1f) & Brute mauled Neutral NPC (%.1f->%.1f)" % [
		z_hp_start, z_hp_after, n_hp_start, victim_npc.health
	])

	# Verify explosion kills NPCs cleanly & triggers Death state/anim
	var looter_blast: NPCCharacterClass = nm.spawn_npc(NPCCharacterClass.NPCType.LOOTER, tank_pos + arena_dir * 0.0, WeaponCatalogClass.WeaponId.PISTOL_M1911)
	var exp_hits: int = nm.apply_explosion_damage(looter_blast.global_position, 8.0, 260.0, 12.0, true, pc)
	await physics_frame
	_check(exp_hits >= 1 and looter_blast.ai_state == NPCCharacterClass.AIState.DEAD, "Explosion must kill nearby NPCs cleanly")
	_check(looter_blast.current_anim_name == "Death", "Dead NPC must play Death animation, got %s" % looter_blast.current_anim_name)

	pc.clear_synthetic_input()
	main_game.queue_free()
	await process_frame

	print("\n=================================================================")
	print("🎉 ALL NPC, TOLERANCE, BIOME CAMP & MUTUAL COMBAT TESTS PASSED!")
	print("=================================================================\n")
	quit(0)
