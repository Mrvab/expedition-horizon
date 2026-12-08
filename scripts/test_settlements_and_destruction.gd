extends SceneTree

## Verification suite for Ditch-Free Cities & Villages, Hybrid Destructible
## Buildings (EnterableBuilding + modular DestructibleBuilding), Deformable
## City/Village Roads/Plazas/Parks, Tight OBB Foundation Pads, Biome Parks,
## Weapon/Explosion/Vehicle damage routing, ExpeditionMap POIs, and ZSTD persistence.

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const SettlementLayoutClass = preload("res://scripts/world/settlement_layout.gd")
const WorldStreamerClass = preload("res://scripts/world/world_streamer.gd")
const SettlementManagerClass = preload("res://scripts/world/settlement_manager.gd")
const EnterableBuildingClass = preload("res://scripts/world/enterable_building.gd")
const DestructibleBuildingClass = preload("res://scripts/world/destructible_building.gd")
const BuildableModuleClass = preload("res://scripts/world/buildable_module.gd")
const BaseBuildManagerClass = preload("res://scripts/world/base_build_manager.gd")
const PlanetDestructionClass = preload("res://scripts/world/planet_destruction_manager.gd")
const PlayerCharacterClass = preload("res://scripts/player/player_character.gd")
const WeaponFXClass = preload("res://scripts/weapons/weapon_fx.gd")
const ExpeditionMapClass = preload("res://scripts/ui/expedition_map.gd")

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
	print("=== TEST SUITE: Settlements, Ditch-Free Terrain & Full Destruction ===")
	var save_dir := "user://planet_save_test_sd"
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

	var ws := WorldStreamerClass.new()
	ws.name = "WorldStreamer"
	root.add_child(ws)

	var wfx := WeaponFXClass.new()
	wfx.name = "WeaponFX"
	root.add_child(wfx)

	var bbm := BaseBuildManagerClass.new()
	bbm.name = "BaseBuildManager"
	root.add_child(bbm)

	ws.destruction_manager.clear_all_deformations(42)
	ws.destruction_manager.save_dir = save_dir
	ws.destruction_manager.persistence_enabled = true
	ws.settlement_manager.setup_refs(ws.biome_manager, ws.destruction_manager, wfx, null, null, null, bbm)
	bbm.setup_refs(ws.settlement_manager, ws.destruction_manager, null, wfx)

	# 1. Verify NO deep ditch/crater rim across ALL 12 cities & villages
	var max_rim_slope_all: float = 0.0
	var max_rim_jump_all: float = 0.0
	for s_cl in ws.biome_manager.get_settlement_clusters():
		var sdir: Vector3 = (s_cl["dir"] as Vector3).normalized()
		var s_elev: float = float(s_cl["elevation"])
		var r_v: Vector3 = s_cl["right_vec"]
		var f_v: Vector3 = s_cl["fwd_vec"]
		var ring_r: float = 68.0 if str(s_cl["kind"]) == "city" else 42.0
		for a_i in range(16):
			var ang: float = (float(a_i) / 16.0) * TAU
			var pdir: Vector3 = (sdir * BiomeManagerClass.PLANET_RADIUS + (r_v * cos(ang) + f_v * sin(ang)) * ring_r).normalized()
			var fh: float = ws.biome_manager.get_base_height_3d(pdir)
			var nrm: Vector3 = ws.biome_manager.get_normal_3d(pdir)
			var sdeg: float = rad_to_deg(acos(clampf(nrm.dot(pdir), -1.0, 1.0)))
			max_rim_slope_all = maxf(max_rim_slope_all, sdeg)
			max_rim_jump_all = maxf(max_rim_jump_all, absf(fh - s_elev))
	_assert(max_rim_slope_all < 16.0 and max_rim_jump_all < 10.5,
		"All 12 settlements sit ditch-free on natural terrain (maxRimSlope=%.1fdeg, maxDelta=%.1fm)" % [max_rim_slope_all, max_rim_jump_all])

	# 2. City streaming, Hybrid building mix & Parks
	var city_spec: Dictionary = ws.biome_manager.get_settlement_clusters()[0]
	for sp in ws.biome_manager.get_settlement_clusters():
		if str(sp["kind"]) == "city":
			city_spec = sp
			break
	var city_pos: Vector3 = ws.biome_manager.get_planet_surface_pos(city_spec["dir"])
	var focus_node := Node3D.new()
	focus_node.name = "FocusTarget"
	root.add_child(focus_node)
	focus_node.global_position = city_pos
	ws.set_target(focus_node)
	ws.update_streaming(true)
	await _step_frames(3)

	var active_b: Array = ws.settlement_manager.get_active_buildings()
	_assert(active_b.size() >= 8, "City %s streamed >= 8 hybrid buildings (got %d)" % [str(city_spec["id"]), active_b.size()])

	var ent_count: int = 0
	var mod_count: int = 0
	var unique_ids: Dictionary = {}
	var ent_b: EnterableBuildingClass = null
	var mod_b: DestructibleBuildingClass = null
	var walk_b: EnterableBuildingClass = null
	for b in active_b:
		unique_ids[b.spec_id] = true
		if b is EnterableBuildingClass:
			ent_count += 1
			if ent_b == null and not b.get_opening_sockets().is_empty():
				ent_b = b
			elif walk_b == null and not b.get_opening_sockets().is_empty():
				walk_b = b
		elif b is DestructibleBuildingClass:
			mod_count += 1
			if mod_b == null:
				mod_b = b
	_assert(ent_count >= 3 and mod_count >= 3, "City uses Hybrid mix: %d Enterable + %d Modular Destructible buildings" % [ent_count, mod_count])
	_assert(unique_ids.size() >= 6, "City buildings showcase diverse biome architectures (%d unique)" % unique_ids.size())

	# 3. Road & Park Ground Destructibility (Cratering + Tire Ruts work inside City!)
	var c_dir_u: Vector3 = (city_spec["dir"] as Vector3).normalized()
	var road_pos: Vector3 = ws.biome_manager.get_planet_surface_pos(c_dir_u)
	var h_road_pre: float = ws.biome_manager.get_height_3d(c_dir_u)
	var road_crater: Dictionary = ws.destruction_manager.stamp_crater(road_pos, 3.2, 1.25, 0.035, 0.85, 7.0, ws.biome_manager)
	ws.apply_immediate_deform_result(road_crater)
	var h_road_post: float = ws.biome_manager.get_height_3d(c_dir_u)
	_assert(h_road_post < h_road_pre - 0.55, "City central plaza/road ground is 100%% destructible (h=%.2fm -> %.2fm)" % [h_road_pre, h_road_post])

	var pk_dir: Vector3 = SettlementLayoutClass.local_xz_to_dir(city_spec, Vector2(26.0, -26.0), BiomeManagerClass.PLANET_RADIUS)
	var pk_pos: Vector3 = ws.biome_manager.get_planet_surface_pos(pk_dir)
	var h_pk_pre: float = ws.biome_manager.get_height_3d(pk_dir)
	ws.destruction_manager.stamp_crater(pk_pos, 3.0, 1.15, 0.035, 0.85, 11.0, ws.biome_manager)
	var h_pk_post: float = ws.biome_manager.get_height_3d(pk_dir)
	_assert(h_pk_post < h_pk_pre - 0.45, "City park terrain is 100%% destructible (h=%.2fm -> %.2fm)" % [h_pk_pre, h_pk_post])

	# Verify park flora generated inside city chunk
	var park_flora_found: bool = false
	for ch in ws.loaded_chunks.values():
		if ch.veg_spawner and not ch.veg_spawner._slot_meta.is_empty():
			for smeta in ch.veg_spawner._slot_meta.values():
				var lxz: Vector2 = SettlementLayoutClass.dir_to_local_xz(city_spec, (smeta["pos"] as Vector3).normalized(), BiomeManagerClass.PLANET_RADIUS)
				if str(SettlementLayoutClass.query_local_zone(int(city_spec["variant"]), lxz)["zone"]) == "park":
					park_flora_found = true
					break
		if park_flora_found:
			break
	_assert(park_flora_found, "City park populated with destructible biome park flora")

	# 4. Intact OBB Foundation Pad vs Full Collapse + Pad Unlocking (EnterableBuilding)
	if walk_b == null:
		walk_b = ent_b
	var pad_dir: Vector3 = ent_b.global_position.normalized()
	var w_pad_intact: float = ws.destruction_manager._landmark_protection_weight(pad_dir)
	_assert(w_pad_intact <= 0.01, "Tight OBB pad protects ground directly beneath intact building (w=%.3f)" % w_pad_intact)

	var axe_hit: Dictionary = ws.settlement_manager.damage_building_hit(ent_b.building_body, 0, ent_b.global_position, 90.0, "fire_axe")
	_assert(bool(axe_hit.get("hit", false)) and not bool(axe_hit.get("collapsed", true)) and ent_b.hp < ent_b.max_hp and ent_b.glass_broken,
		"Single Fire Axe hit damages EnterableBuilding (hp=%.0f/%.0f) and shatters glass without instant collapse" % [ent_b.hp, ent_b.max_hp])

	var eb_breach: Dictionary = ent_b.apply_piece_damage(1, 350.0, ent_b.global_position, "rifle")
	_assert(bool(eb_breach.get("piece_broken", false)) and not ent_b.is_collapsed,
		"Localized rifle/blast damage breaches single Sketchfab piece without collapsing entire building")

	# Repeated RPG blasts demolish EnterableBuilding into rubble AND unlock ground underneath
	for _bi in range(3):
		if not ent_b.is_collapsed:
			ws.settlement_manager.apply_explosion_damage(ent_b.global_position, 10.0, 520.0)
	_assert(ent_b.is_collapsed, "Sustained RPG blasts collapse EnterableBuilding into rubble mounds")
	var w_pad_ruin: float = ws.destruction_manager._landmark_protection_weight(pad_dir)
	_assert(w_pad_ruin >= 0.99, "Collapsed building unregisters OBB pad so ruins terrain becomes craterable (w=%.3f)" % w_pad_ruin)

	# 5. Modular DestructibleBuilding Piece-by-Piece Breakage & Safe-House Support
	if mod_b != null:
		var pre_cols: int = mod_b.alive_ground_columns
		var wall_p = null
		for p in mod_b.pieces:
			if p.role == 1 and not p.broken and p.is_destructible:
				wall_p = p
				break
		if wall_p != null:
			var p_res: Dictionary = mod_b.apply_piece_damage(wall_p.piece_idx, 240.0, mod_b.to_global(wall_p.center_local), "rpg")
			_assert(bool(p_res.get("broken", false)) and not mod_b.is_collapsed,
				"Modular DestructibleBuilding wall breaks independently while columns remain (%d alive)" % pre_cols)
		var ram_res: Dictionary = ws.settlement_manager.apply_vehicle_impact(mod_b.global_position, 78.0, 16.0)
		_assert(bool(ram_res.get("hit", false)), "High-speed vehicle ram damages nearby DestructibleBuilding pieces")
		_assert(not mod_b.get_opening_sockets().is_empty(), "Modular DestructibleBuilding exposes Safe-House doorway/window sockets")

	# 6. BuildableModule Fortification + Walkability on intact EnterableBuilding
	if walk_b != null and not walk_b.is_collapsed:
		var socks: Array[Dictionary] = walk_b.get_opening_sockets()
		var xf0: Transform3D = walk_b.get_opening_world_transform(0)
		var door_m = bbm.place_module_direct("door_wood", xf0, walk_b, 0, false)
		_assert(door_m != null, "Placed Wood Door onto intact City building socket")
		await _step_frames(1)

		var hit_m: Dictionary = ws.settlement_manager.damage_building_hit(door_m._body, 0, door_m.global_position, 40.0, "rifle_ak74")
		_assert(bool(hit_m.get("hit_module", false)) and door_m.hp < door_m.max_hp, "Gunshot damage propagates cleanly to BuildableModule")

		var slow_ram: Dictionary = ws.settlement_manager.apply_vehicle_impact(door_m.global_position, 16.0, 2.0)
		_assert(not bool(slow_ram.get("hit", true)), "Low-speed vehicle tap (16 km/h) does not damage fortification")

		var player := PLAYER_SCENE.instantiate() as PlayerCharacterClass
		root.add_child(player)
		var pts: Array[Vector3] = walk_b.get_world_test_points()
		var walk_pt: Vector3 = pts[0] if not pts.is_empty() else walk_b.global_position + walk_b.global_position.normalized() * 0.5
		player.global_position = walk_pt + walk_b.global_position.normalized() * 0.2
		player.is_active_on_foot = true
		await _step_frames(3)
		_assert(ws.settlement_manager.is_point_inside_building_interior(player.global_position, 0.5),
			"PlayerCharacter standing inside intact City building interior detected accurately")
		player.queue_free()

	# 7. ZSTD Persistence of EnterableBuilding Collapse + Clean Reload
	var collapsed_id: String = ent_b.building_id
	ws.destruction_manager.flush_all_dirty()
	ws.settlement_manager.clear_all()
	bbm.clear_all()

	var pdm2 := PlanetDestructionClass.new(42, save_dir, true)
	pdm2.load_world_state()
	var sm2 := SettlementManagerClass.new()
	root.add_child(sm2)
	sm2.setup_refs(ws.biome_manager, pdm2, wfx, null, null, null, bbm)
	sm2.update_streaming(city_pos, true)
	await _step_frames(2)
	var reloaded_b = sm2.get_building_by_id(collapsed_id)
	_assert(reloaded_b != null and bool(reloaded_b.get("is_collapsed")), "Collapsed EnterableBuilding %s persisted across ZSTD reload" % collapsed_id)

	# 8. ExpeditionMap settlement POI integration
	var emap := ExpeditionMapClass.new()
	root.add_child(emap)
	emap.biome_manager = ws.biome_manager
	emap._init_landmarks()
	emap.set_safehouse_marker(pad_dir, "Test Home")
	_assert(emap.settlement_pois.size() == 12, "ExpeditionMap tracks all 12 Cities & Villages (%d)" % emap.settlement_pois.size())

	sm2.clear_all()
	sm2.queue_free()
	pdm2.clear_all_deformations(42)
	ws.queue_free()
	focus_node.queue_free()
	wfx.queue_free()
	bbm.queue_free()
	emap.queue_free()
	await _step_frames(2)

	print("=== SUMMARY: %d passed, %d failed ===" % [_passes, _fails])
	quit(0 if _fails == 0 else 1)
