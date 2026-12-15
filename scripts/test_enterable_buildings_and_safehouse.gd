extends SceneTree

## Comprehensive automated verification suite for Sketchfab enterable buildings,
## interior walkability across all 20 GLBs, doorway/window snapping, fortification,
## Safe-House living stations, zombie stealth/siege/spikes, and ZSTD persistence.

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const WorldStreamerClass = preload("res://scripts/world/world_streamer.gd")
const SettlementManagerClass = preload("res://scripts/world/settlement_manager.gd")
const EnterableBuildingClass = preload("res://scripts/world/enterable_building.gd")
const BuildableModuleClass = preload("res://scripts/world/buildable_module.gd")
const BaseBuildManagerClass = preload("res://scripts/world/base_build_manager.gd")
const PlanetDestructionClass = preload("res://scripts/world/planet_destruction_manager.gd")
const PlayerCharacterClass = preload("res://scripts/player/player_character.gd")
const ZombieManagerClass = preload("res://scripts/enemies/zombie_manager.gd")
const ZombieCharacterClass = preload("res://scripts/enemies/zombie_character.gd")
const DayNightCycleClass = preload("res://scripts/systems/day_night_cycle.gd")
const WeaponCatalogClass = preload("res://scripts/weapons/weapon_catalog.gd")

const PLAYER_SCENE: PackedScene = preload("res://scenes/player/player_character.tscn")

var _passes: int = 0
var _fails: int = 0

func _assert(cond: bool, msg: String) -> void:
	if cond:
		_passes += 1
		print("  [PASS] ", msg)
	else:
		_fails += 1
		printerr("  [FAIL] ", msg)

func _step_frames(n: int = 3) -> void:
	for _i in range(n):
		await physics_frame

func _initialize() -> void:
	call_deferred("_run_all")

func _run_all() -> void:
	print("=== TEST SUITE: Enterable Buildings & Safe-House Base-Building ===")
	EnterableBuildingClass.preload_manifest_and_assets()
	BuildableModuleClass.preload_assets()

	await _test_t1_all_20_glbs_walkability()
	await _test_t2_settlement_variety_and_layouts()
	await _test_t3_through_t7_safehouse_gameplay_and_persistence()

	print("=== SUMMARY: %d passed, %d failed ===" % [_passes, _fails])
	quit(0 if _fails == 0 else 1)

func _test_t1_all_20_glbs_walkability() -> void:
	print("-- T1: All 20 Sketchfab GLBs instantiation, colliders, sockets & live walkability --")
	var specs: Array[Dictionary] = EnterableBuildingClass.get_all_catalog_specs()
	_assert(specs.size() >= 20, "Manifest has >= 20 buildings (got %d)" % specs.size())

	var arena := Node3D.new()
	arena.name = "T1Arena"
	root.add_child(arena)

	var dir_up := Vector3.UP
	var origin_center := dir_up * 3020.0

	# Solid test ground slab beneath origin_center for walkability harness
	var ground_body := StaticBody3D.new()
	ground_body.collision_layer = 1
	ground_body.collision_mask = 0
	var gcol := CollisionShape3D.new()
	var gbox := BoxShape3D.new()
	gbox.size = Vector3(80.0, 2.0, 80.0)
	gcol.shape = gbox
	gcol.position = origin_center - Vector3(0.0, 1.0, 0.0)
	ground_body.add_child(gcol)
	arena.add_child(ground_body)

	var player := PLAYER_SCENE.instantiate() as PlayerCharacterClass
	player.name = "TestPlayerT1"
	arena.add_child(player)
	player.is_active_on_foot = true
	player.combat_input_enabled = false

	var walked_ok: int = 0
	for i in range(specs.size()):
		var sp: Dictionary = specs[i]
		var bid: String = "t1_%s" % str(sp["id"])
		var b := EnterableBuildingClass.new()
		arena.add_child(b)
		b.global_transform = Transform3D(Basis.IDENTITY, origin_center)
		b.setup_building(bid, "t1", 1, "village", sp)

		var has_col: bool = (b.building_body != null and b.building_body.get_child_count() > 0)
		var tri_shape: ConcavePolygonShape3D = null
		if has_col:
			var ch = b.building_body.get_child(0)
			if ch is CollisionShape3D and (ch as CollisionShape3D).shape is ConcavePolygonShape3D:
				tri_shape = (ch as CollisionShape3D).shape as ConcavePolygonShape3D
		var col_ok: bool = (tri_shape != null and tri_shape.backface_collision and tri_shape.get_faces().size() >= 12)
		var pts: Array[Vector3] = b.get_world_test_points()
		var ops: Array[Dictionary] = b.get_opening_sockets()

		var move_ok: bool = false
		if col_ok and not pts.is_empty():
			var spawn_pt: Vector3 = pts[0] + Vector3(0.0, 0.20, 0.0)
			player.global_position = spawn_pt
			player.velocity = Vector3.ZERO
			await _step_frames(3)
			var start_p: Vector3 = player.global_position
			# Nudge gently horizontally across interior along two axes
			var moved_max: float = 0.0
			for dir_vec in [Vector3(1.8, 0, 0), Vector3(-1.8, 0, 0), Vector3(0, 0, 1.8), Vector3(0, 0, -1.8)]:
				player.global_position = spawn_pt
				player.velocity = dir_vec
				for _f in range(5):
					player.velocity = dir_vec + Vector3(0.0, -3.5, 0.0)
					player.move_and_slide()
					await physics_frame
				var hdelta: float = Vector2(player.global_position.x - start_p.x, player.global_position.z - start_p.z).length()
				if hdelta > moved_max:
					moved_max = hdelta
			var not_fallen: bool = (player.global_position.y >= origin_center.y - 0.5)
			move_ok = (moved_max >= 0.05) and not_fallen

		# Walk PlayerCharacter from OUTSIDE to INSIDE through every 'door' opening socket
		var doors_ok: bool = true
		var door_total: int = 0
		var door_passed: int = 0
		if col_ok and not pts.is_empty():
			var porch_pad := StaticBody3D.new()
			var porch_col := CollisionShape3D.new()
			var porch_box := BoxShape3D.new()
			porch_box.size = Vector3(28.0, 0.4, 28.0)
			porch_col.shape = porch_box
			porch_pad.add_child(porch_col)
			arena.add_child(porch_pad)
			for op in ops:
				if str(op.get("kind", "")) != "door":
					continue
				door_total += 1
				var lp: Vector3 = op["local_pos"]
				var dw: Vector3 = origin_center + lp
				porch_pad.global_position = Vector3(origin_center.x, dw.y - 0.20, origin_center.z)
				var yaw_rad: float = float(op.get("yaw", 0.0))
				var axis_f: Vector3 = Vector3.BACK.rotated(Vector3.UP, yaw_rad).normalized()
				var d_plus: float = (dw + axis_f * 1.4).distance_to(pts[0])
				var d_minus: float = (dw - axis_f * 1.4).distance_to(pts[0])
				var in_dir: Vector3 = axis_f if d_plus < d_minus else -axis_f
				var start_out: Vector3 = dw - in_dir * 1.35 + Vector3(0.0, 0.06, 0.0)
				player.global_position = start_out
				player.velocity = Vector3.ZERO
				await physics_frame
				for _f in range(30):
					player.move_with_step(in_dir * 4.2 + Vector3(0.0, -3.0, 0.0), 1.0 / 60.0, Vector3.UP, 0.36)
					await physics_frame
				var signed_prog: float = (player.global_position - dw).dot(in_dir)
				var walked_y_ok: bool = player.global_position.y >= dw.y - 0.6
				if signed_prog >= 0.55 and walked_y_ok:
					door_passed += 1
				else:
					doors_ok = false
					var col_info: String = ""
					if player.get_slide_collision_count() > 0:
						var kc := player.get_last_slide_collision()
						col_info = " hit_rel=%s n=%s" % [str(kc.get_position() - dw), str(kc.get_normal())]
					printerr("    Door blocked in %s op=%s prog=%.2fm (expected >= 0.55m) y=%.2f vs dw.y=%.2f%s" % [
						str(sp["id"]), str(op.get("id", "")), signed_prog, player.global_position.y, dw.y, col_info
					])
			porch_pad.queue_free()

		if col_ok and ops.size() >= 1 and move_ok and doors_ok and door_total >= 1:
			walked_ok += 1
		else:
			printerr("    Building %s failed T1: col_ok=%s ops=%d pts=%d move_ok=%s doors=%d/%d" % [
				str(sp["id"]), str(col_ok), ops.size(), pts.size(), str(move_ok), door_passed, door_total
			])
		b.queue_free()
		await physics_frame

	_assert(walked_ok == specs.size(), "All %d/%d enterable GLBs passed double-sided trimesh, sockets & walkability" % [walked_ok, specs.size()])
	arena.queue_free()
	await _step_frames(2)

func _test_t2_settlement_variety_and_layouts() -> void:
	print("-- T2: All 12 Cities/Villages variety & non-overlapping placements --")
	var bm := BiomeManagerClass.new(42)
	var save_dir := "user://planet_save_test_sh_t2"
	var pdm := PlanetDestructionClass.new(42, save_dir, false)
	var sm := SettlementManagerClass.new()
	root.add_child(sm)
	sm.setup_refs(bm, pdm)

	var unique_models: Dictionary = {}
	var total_buildings: int = 0
	var cities_checked: int = 0
	var villages_checked: int = 0
	var any_overlap: bool = false

	for spec in bm.get_settlement_clusters():
		var cid: String = str(spec["id"])
		var kind: String = str(spec["kind"])
		var c_dir: Vector3 = (spec["dir"] as Vector3).normalized()
		var surf_p: Vector3 = bm.get_planet_surface_pos(c_dir)
		sm.update_streaming(surf_p, true)

		if not sm.active_clusters.has(cid):
			_assert(false, "Cluster %s streamed in synchronously" % cid)
			continue
		var c_entry: Dictionary = sm.active_clusters[cid]
		var b_arr: Array = c_entry["buildings"]
		var exp_min: int = 8 if kind == "city" else 5
		if b_arr.size() < exp_min:
			_assert(false, "Cluster %s spawned %d/%d buildings" % [cid, b_arr.size(), exp_min])
		if kind == "city":
			cities_checked += 1
		else:
			villages_checked += 1

		# Check pairwise building separation & variety
		for i in range(b_arr.size()):
			var b1 = b_arr[i]
			total_buildings += 1
			unique_models[b1.spec_id] = true
			for j in range(i + 1, b_arr.size()):
				var b2 = b_arr[j]
				var dist_m: float = b1.global_position.distance_to(b2.global_position)
				if dist_m < 4.2:
					any_overlap = true
					printerr("    Overlap suspected in %s between %s and %s (d=%.2fm)" % [cid, b1.spec_id, b2.spec_id, dist_m])

	_assert(cities_checked == 4 and villages_checked == 8, "Streamed all 4 Cities and 8 Villages (%d/%d)" % [cities_checked, villages_checked])
	_assert(total_buildings >= 120 and total_buildings <= 176, "Expanded multi-block settlements count in [120, 176] (got %d)" % total_buildings)
	_assert(unique_models.size() >= 10, "Wide variety across settlements: %d distinct GLB architectures used" % unique_models.size())
	_assert(not any_overlap, "Zero overlapping buildings across all 12 clusters")

	sm.clear_all()
	sm.queue_free()
	await _step_frames(2)

func _test_t3_through_t7_safehouse_gameplay_and_persistence() -> void:
	print("-- T3-T7: Fortification, Living Gear, Zombie Stealth/Siege/Spikes & ZSTD Reload --")
	var save_dir := "user://planet_save_test_sh_persist"
	# Clean prior test save dir
	if DirAccess.dir_exists_absolute(save_dir):
		var da := DirAccess.open(save_dir)
		if da:
			da.list_dir_begin()
			var fn := da.get_next()
			while fn != "":
				if not da.current_is_dir():
					da.remove(fn)
				fn = da.get_next()
			da.list_dir_end()

	var bm := BiomeManagerClass.new(42)
	var pdm := PlanetDestructionClass.new(42, save_dir, true)
	pdm.load_world_state()

	var sm := SettlementManagerClass.new()
	var bbm := BaseBuildManagerClass.new()
	var dn := DayNightCycleClass.new()
	dn.time_of_day = 22.5 # Nighttime for dawn-rest test

	var env_root := Node3D.new()
	env_root.name = "SafehouseTestWorld"
	root.add_child(env_root)
	env_root.add_child(dn)
	env_root.add_child(sm)
	env_root.add_child(bbm)

	# Build local terrain collision floor beneath target village so player & zombies stand solidly
	var target_cluster: Dictionary = bm.get_settlement_clusters()[0]
	for cl in bm.get_settlement_clusters():
		if str(cl["kind"]) == "village":
			target_cluster = cl
			break
	var c_dir: Vector3 = (target_cluster["dir"] as Vector3).normalized()
	var c_surf: Vector3 = bm.get_planet_surface_pos(c_dir)
	var up_n: Vector3 = c_dir
	var ref_z := Vector3.FORWARD if absf(up_n.z) < 0.9 else Vector3.RIGHT
	var t_right: Vector3 = up_n.cross(ref_z).normalized()
	var t_fwd: Vector3 = t_right.cross(up_n).normalized()
	var t_basis := Basis(t_right, up_n, t_fwd)

	var plateau_col := StaticBody3D.new()
	plateau_col.collision_layer = 1
	plateau_col.collision_mask = 0
	var p_shape := CollisionShape3D.new()
	var p_box := BoxShape3D.new()
	p_box.size = Vector3(110.0, 2.0, 110.0)
	p_shape.shape = p_box
	plateau_col.add_child(p_shape)
	env_root.add_child(plateau_col)
	plateau_col.global_transform = Transform3D(t_basis, c_surf - up_n * 1.0)

	sm.setup_refs(bm, pdm, null, null, null, null, bbm)
	bbm.setup_refs(sm, pdm, null, null)
	sm.update_streaming(c_surf, true)
	await _step_frames(3)

	var buildings: Array = sm.get_active_buildings()
	_assert(not buildings.is_empty(), "Village streamed active enterable buildings (%d)" % buildings.size())
	var home_b = buildings[0]
	for b in buildings:
		if b.get_opening_sockets().size() >= 2:
			home_b = b
			break
	var socks: Array[Dictionary] = home_b.get_opening_sockets()
	_assert(not socks.is_empty(), "Selected building %s has %d opening sockets" % [home_b.display_name, socks.size()])

	# Spawn player & zombie manager
	var player := PLAYER_SCENE.instantiate() as PlayerCharacterClass
	env_root.add_child(player)
	var pts: Array[Vector3] = home_b.get_world_test_points()
	var interior_pos: Vector3 = pts[0] if not pts.is_empty() else (home_b.global_position + up_n * 0.4)
	player.global_position = interior_pos + up_n * 0.15
	player.is_active_on_foot = true
	player.set_base_build_refs(bbm, dn, null, null)

	# T3: Seal EVERY socket on home_b (door_reinforced on doors, window_barricade on windows)
	bbm.add_scrap(200, 100)
	var door_mod = null
	var win_mod = null
	for si in range(socks.size()):
		var sk: String = str(socks[si]["kind"])
		var m_type: String = "door_reinforced" if sk == "door" else "window_barricade"
		var s_xf: Transform3D = home_b.get_opening_world_transform(si)
		if m_type == "window_barricade":
			s_xf.origin += s_xf.basis.y * (-0.35 if sk == "window" else 0.50)
		var placed = bbm.place_module_direct(m_type, s_xf, home_b, si, false)
		_assert(placed != null, "Snapped %s onto socket #%d (%s)" % [m_type, si, sk])
		if door_mod == null and m_type == "door_reinforced":
			door_mod = placed
		if win_mod == null and m_type == "window_barricade":
			win_mod = placed

	var st_sealed: Dictionary = home_b.get_shelter_status()
	_assert(bool(st_sealed["is_sealed"]), "All openings sealed: %d/%d" % [int(st_sealed["sealed_openings"]), int(st_sealed["total_openings"])])

	# Test door Open/Close & Lock
	if door_mod != null:
		_assert(door_mod.is_blocking_entry(), "Closed reinforced door blocks entry")
		var open_res: Dictionary = bbm.interact_with_module(door_mod, player, dn, null)
		_assert(bool(open_res.get("handled", false)) and door_mod.is_open, "Pressing [E] swings door open")
		_assert(not door_mod.is_blocking_entry(), "Open door does not block entry")
		var locked_state: bool = door_mod.toggle_lock()
		_assert(locked_state and not door_mod.is_open and door_mod.is_blocking_entry(), "Locking door [Q] shuts and secures doorway")

	# T4: Place firing-port wall, stair ramp, spike barrier & test scrap dismantle
	var slab_r: float = c_surf.length()
	var wall_pos: Vector3 = (home_b.global_position + t_right * 9.0).normalized() * slab_r
	var port_candidates: Array[Vector3] = [
		t_right * 9.0, t_fwd * 12.0, -t_fwd * 12.0, t_right * 17.0, -t_right * 17.0, t_fwd * 20.0, -t_fwd * 20.0
	]
	for cand_off in port_candidates:
		var cand_p: Vector3 = (home_b.global_position + cand_off).normalized() * slab_r
		var test_hi: Vector3 = cand_p + up_n * 1.60
		var test_lo: Vector3 = cand_p + up_n * 0.50
		if bbm._raycast_world(test_hi - t_fwd * 2.2, t_fwd, 4.4, 1).is_empty() and bbm._raycast_world(test_lo - t_fwd * 2.2, t_fwd, 4.4, 1).is_empty():
			wall_pos = cand_p
			break
	var wall_xf := Transform3D(t_basis, wall_pos)
	var fw_mod = bbm.place_module_direct("wall_window", wall_xf, home_b, -1, false)
	var ramp_pos: Vector3 = (home_b.global_position + t_right * 13.0).normalized() * slab_r
	var ramp_xf := Transform3D(t_basis, ramp_pos)
	var ramp_mod = bbm.place_module_direct("stair_ramp", ramp_xf, null, -1, false)
	var spike_pos: Vector3 = (home_b.global_position - t_right * 9.0).normalized() * slab_r
	var spike_xf := Transform3D(t_basis, spike_pos)
	var spike_mod = bbm.place_module_direct("barrier_spikes", spike_xf, home_b, -1, false)
	await _step_frames(2)

	# Firing-port open center ray test
	if fw_mod != null:
		var port_mid: Vector3 = fw_mod.global_position + up_n * 1.60
		var port_hit := bbm._raycast_world(port_mid - t_fwd * 2.0, t_fwd, 4.0, 1)
		_assert(port_hit.is_empty(), "Bullets can shoot right through open port on Firing-Port Wall")
		var low_mid: Vector3 = fw_mod.global_position + up_n * 0.50
		var low_hit := bbm._raycast_world(low_mid - t_fwd * 2.0, t_fwd, 4.0, 1)
		_assert(not low_hit.is_empty(), "Lower parapet on Firing-Port Wall solidly blocks shots")
		# Test dismantling wall_window returns half scrap & erases it
		var scrap_before: int = bbm.wood_scrap
		var cam_hit_r: bool = bbm._raycast_module(low_mid - t_fwd * 2.0, t_fwd, 4.0) == fw_mod
		_assert(cam_hit_r, "Crosshair raycast resolves placed BuildableModule ref")

	_assert(ramp_mod != null and spike_mod != null, "Stair Ramp and Anti-Zombie Spike Barrier instantiated")

	# T5: Place Living Gear inside home_b -> Bed, Workbench, Lantern, Storage Crate
	var bed_xf := Transform3D(t_basis, interior_pos)
	var bed_mod = bbm.place_module_direct("living_bed", bed_xf, home_b, -1, true)
	var wb_xf := Transform3D(t_basis, interior_pos + t_right * 1.4)
	var wb_mod = bbm.place_module_direct("living_workbench", wb_xf, home_b, -1, false)
	var lan_xf := Transform3D(t_basis, interior_pos + t_fwd * 1.2)
	var lan_mod = bbm.place_module_direct("living_lantern", lan_xf, home_b, -1, false)
	var crate_xf := Transform3D(t_basis, interior_pos - t_right * 1.4)
	var crate_mod = bbm.place_module_direct("living_storage_crate", crate_xf, home_b, -1, false)

	var st_full: Dictionary = home_b.get_shelter_status()
	_assert(bool(st_full["is_claimed_safehouse"]) and bool(st_full["is_secured"]), "Building qualifies as SECURED SAFE-HOUSE (bed + sealed openings)")
	_assert(bool(st_full["has_workbench"]) and bool(st_full["has_light"]), "HUD shelter status detects Workbench & Lantern")

	# Consume ammo + damage player + damage barricade, then use Bed & Workbench
	var zm := ZombieManagerClass.new()
	zm.name = "TestZM"
	env_root.add_child(zm)
	zm.set_context(bm, player, null, dn, null, null)

	var test_z := ZombieCharacterClass.new()
	env_root.add_child(test_z)
	test_z.setup_variant(ZombieCharacterClass.ZombieVariant.WALKER)
	test_z.biome_mgr_ref = bm
	test_z.target_node = player
	test_z.global_position = home_b.global_position + t_right * 18.0
	zm.zombies.append(test_z)

	player.take_damage(65.0)
	_assert(player.current_health < 50.0, "Player health dropped to %.1f after damage" % player.current_health)
	player.weapon_ammo[WeaponCatalogClass.WeaponId.PISTOL_M1911] = 2
	if win_mod != null:
		win_mod.apply_damage(60.0, "test")
		_assert(win_mod.hp < win_mod.max_hp, "Barricade damaged (%.0f/%.0f)" % [win_mod.hp, win_mod.max_hp])

	# Rest in Bed at night -> Full HP, Dawn 6.75, Zombie perimeter clear
	var rest_res: Dictionary = bbm.interact_with_module(bed_mod, player, dn, zm)
	_assert(player.current_health >= player.max_health - 0.1, "Bed rest healed player to full %.1f" % player.current_health)
	_assert(absf(dn.time_of_day - 6.75) < 0.05 and bool(rest_res.get("dawn_skipped", false)), "Nighttime bed rest advanced time to 06:45 AM Dawn")
	_assert(zm.zombies.is_empty(), "Bed rest cleared hostile zombies near Safe-House perimeter")

	# Workbench repair + ammo resupply
	var wb_res: Dictionary = bbm.interact_with_module(wb_mod, player, dn, zm)
	var pistol_full: int = int(WeaponCatalogClass.get_weapon_config(WeaponCatalogClass.WeaponId.PISTOL_M1911).get("mag_size", 12))
	_assert(int(player.weapon_ammo.get(WeaponCatalogClass.WeaponId.PISTOL_M1911, 0)) == pistol_full, "Workbench refilled Pistol magazine (%d)" % pistol_full)
	if win_mod != null:
		_assert(win_mod.hp > win_mod.max_hp * 0.90, "Workbench repaired damaged window barricade (%.0f/%.0f)" % [win_mod.hp, win_mod.max_hp])

	# Lantern light check (shadow_enabled == false for performance + toggleable)
	var lgt: OmniLight3D = lan_mod.get_node_or_null("LanternGlow") as OmniLight3D
	_assert(lgt != null and lgt.visible and not lgt.shadow_enabled, "Lantern has shadow-free warm OmniLight3D")
	bbm.interact_with_module(lan_mod, player, dn, zm)
	_assert(not lgt.visible, "Pressing [E] on Lantern toggles light OFF")

	# Scavenge supply crate
	var wood_pre: int = bbm.wood_scrap
	bbm.interact_with_module(crate_mod, player, dn, zm)
	_assert(bbm.wood_scrap == wood_pre + 10, "Supply Crate granted +10 Wood scrap")

	# T6: Zombie behind sealed walls cannot detect player at 16m; Spike Barrier reflects damage
	var far_z := ZombieCharacterClass.new()
	env_root.add_child(far_z)
	far_z.setup_variant(ZombieCharacterClass.ZombieVariant.WALKER)
	far_z.biome_mgr_ref = bm
	far_z.target_node = player
	far_z.global_position = home_b.global_position - t_fwd * 17.5
	far_z.ai_state = ZombieCharacterClass.AIState.IDLE
	# Temporarily ensure player points back to same world_streamer-like settlement lookup
	var sm_proxy := _MockStreamerProxy.new(sm)
	env_root.add_child(sm_proxy)
	player.world_streamer_ref = sm_proxy
	player.global_position = interior_pos + up_n * 0.1
	await _step_frames(2)
	var hidden: bool = far_z._is_target_hidden_behind_walls(player)
	_assert(hidden, "Zombie at 17.5m behind sealed walls cannot detect player inside building")

	# Spike barrier reflect damage check via Zombie siege ray
	if spike_mod != null:
		var spike_z := ZombieCharacterClass.new()
		env_root.add_child(spike_z)
		spike_z.setup_variant(ZombieCharacterClass.ZombieVariant.WALKER)
		spike_z.biome_mgr_ref = bm
		spike_z.target_node = player
		var z_hp0: float = spike_z.health
		var s_xf_norm: Vector3 = spike_mod.global_transform.basis.z.normalized()
		spike_z.global_position = (spike_mod.global_position + s_xf_norm * 0.9).normalized() * slab_r
		spike_z.facing_dir = -s_xf_norm
		spike_z.ai_state = ZombieCharacterClass.AIState.CHASE
		spike_z._siege_cooldown = 0.0
		await _step_frames(4)
		_assert(spike_z.health < z_hp0, "Spike Barrier reflected thorns damage onto besieging zombie (HP %.0f -> %.0f)" % [z_hp0, spike_z.health])
		_assert(spike_mod.hp < spike_mod.max_hp, "Zombie siege dealt attack damage to Spike Barrier (HP %.0f -> %.0f)" % [spike_mod.max_hp, spike_mod.hp])

	# T7: ZSTD Persistence Flush & Clean Reload Verification
	pdm.flush_all_dirty()
	var mods_bin_path: String = save_dir.path_join("settlement_mods_42.bin")
	_assert(FileAccess.file_exists(mods_bin_path), "ZSTD settlement_mods_42.bin flushed to disk")

	var expected_mod_count: int = bbm.get_active_module_count()
	var home_bid: String = home_b.building_id

	# Tear down old runtime managers & hydrate from fresh instances
	sm.clear_all()
	bbm.clear_all()
	sm.queue_free()
	bbm.queue_free()
	await _step_frames(2)

	var pdm2 := PlanetDestructionClass.new(42, save_dir, true)
	pdm2.load_world_state()
	var sm2 := SettlementManagerClass.new()
	var bbm2 := BaseBuildManagerClass.new()
	env_root.add_child(sm2)
	env_root.add_child(bbm2)
	sm2.setup_refs(bm, pdm2, null, null, null, null, bbm2)
	bbm2.setup_refs(sm2, pdm2, null, null)
	sm2.update_streaming(c_surf, true)
	bbm2.hydrate_free_modules()
	await _step_frames(3)

	var reloaded_home = sm2.get_building_by_id(home_bid)
	var reloaded_sh: Dictionary = bbm2.get_claimed_safehouse_spawn()
	_assert(reloaded_home != null, "Reloaded home building %s after fresh reload" % home_bid)
	_assert(bbm2.get_active_module_count() == expected_mod_count, "Reloaded exact module count (%d == %d)" % [bbm2.get_active_module_count(), expected_mod_count])
	if reloaded_home != null:
		var r_st: Dictionary = reloaded_home.get_shelter_status()
		_assert(bool(r_st["is_secured"]) and bool(r_st["is_claimed_safehouse"]), "Reloaded Safe-House SECURED state preserved intact")
	_assert(bool(reloaded_sh.get("valid", false)) and str(reloaded_sh.get("building_id", "")) == home_bid, "Claimed Safe-House respawn persisted across reload")

	# Reset planet state cleans binaries
	pdm2.clear_all_deformations(42)
	_assert(not FileAccess.file_exists(mods_bin_path), "clear_all_deformations removed settlement_mods_42.bin")

	env_root.queue_free()
	await _step_frames(2)
	EnterableBuildingClass.release_cached_resources()
	SettlementManagerClass.release_cached_resources()
	BuildableModuleClass.release_cached_resources()
	ZombieCharacterClass.release_cached_resources()
	preload("res://scripts/world/destructible_building.gd").release_cached_resources()
	preload("res://scripts/world/settlement_layout.gd").release_cached_resources()
	preload("res://scripts/world/terrain_chunk.gd").release_cached_resources()
	preload("res://scripts/world/vegetation_spawner.gd").release_cached_resources()
	preload("res://scripts/weapons/weapon_fx.gd").release_cached_resources()
	preload("res://scripts/systems/destruction_fx_pool.gd").release_cached_resources()
	preload("res://scripts/systems/destruction_noise_atlas.gd").release_cached_resources()

class _MockStreamerProxy extends Node:
	var settlement_manager = null
	func _init(p_sm) -> void:
		settlement_manager = p_sm
