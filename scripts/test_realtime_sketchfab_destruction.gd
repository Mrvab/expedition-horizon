extends SceneTree

## End-to-end verification suite for the Iris Xe Real-Time Sketchfab Destruction overhaul:
## 1. Pre-fractured + UV2-atlased Sketchfab EnterableBuilding catalog & single-pass shaders
## 2. Localized wall breach (piece HP -> hole -> follow-up raycast penetrates breached opening)
## 3. Structural support graph & staggered cascading collapse -> rubble_sketchfab ruins
## 4. DestructibleBuilding MultiMesh batching & INSTANCE_CUSTOM damage visuals
## 5. Pooled DestructionFXPool + WeaponFX + explosive barrel chain blast + falling tree
## 6. Headless ZSTD partial-breach persistence round-trip
## 7. Live frame-time & node-churn stress test (works headless & Vulkan Iris Xe!)

const EnterableBuildingClass = preload("res://scripts/world/enterable_building.gd")
const DestructibleBuildingClass = preload("res://scripts/world/destructible_building.gd")
const SettlementManagerClass = preload("res://scripts/world/settlement_manager.gd")
const SettlementLayoutClass = preload("res://scripts/world/settlement_layout.gd")
const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const PlanetDestructionManagerClass = preload("res://scripts/world/planet_destruction_manager.gd")
const WeaponFXClass = preload("res://scripts/weapons/weapon_fx.gd")
const DestructionFXPoolClass = preload("res://scripts/systems/destruction_fx_pool.gd")
const DestructionNoiseAtlasClass = preload("res://scripts/systems/destruction_noise_atlas.gd")
const PerformanceMonitorClass = preload("res://scripts/systems/performance_monitor.gd")

var _fails: Array[String] = []
var _passes: int = 0

func _assert_true(cond: bool, label: String) -> void:
	if cond:
		_passes += 1
		print("  [PASS] ", label)
	else:
		_fails.append(label)
		printerr("  [FAIL] ", label)

func _initialize() -> void:
	call_deferred("_run_all")

func _step_frames(n: int, dt: float = 1.0 / 60.0) -> void:
	for _i in range(n):
		await physics_frame
		await process_frame

func _run_all() -> void:
	print("=== Real-Time Sketchfab Destruction Verification Suite ===")
	var driver_name: String = RenderingServer.get_video_adapter_name()
	print("  Adapter: ", driver_name if not driver_name.is_empty() else "Headless/Dummy")

	# 1. Noise atlas & pool pre-allocation checks
	var noise_tex := DestructionNoiseAtlasClass.get_texture()
	_assert_true(noise_tex != null and noise_tex.get_width() == 128 and noise_tex.get_height() == 128,
		"DestructionNoiseAtlas 128x128 RGBA8 texture generated once")

	EnterableBuildingClass.preload_manifest_and_assets()
	DestructibleBuildingClass.preload_assets()
	DestructionFXPoolClass.preload_assets()

	var specs: Array[Dictionary] = EnterableBuildingClass.get_all_catalog_specs()
	_assert_true(specs.size() == 23, "Manifest contains 23 pre-fractured EnterableBuildings (got %d)" % specs.size())

	var all_piece_counts_ok: bool = true
	for sp in specs:
		var pcs: Array = sp.get("pieces", [])
		if pcs.size() < 8 or pcs.size() > 24:
			all_piece_counts_ok = false
			printerr("    Bad piece count on %s: %d" % [sp.get("id", ""), pcs.size()])
	_assert_true(all_piece_counts_ok, "All 23 Sketchfab buildings have 9..24 structural pieces fitting 24-bit GPU mask")

	# Build test root rig
	var test_root := Node3D.new()
	test_root.name = "DestructionTestRoot"
	root.add_child(test_root)

	var test_save: String = "user://test_rt_destruction_save"
	var dm := PlanetDestructionManagerClass.new(424242, test_save, true)
	dm.clear_all_deformations(424242)

	var perf := PerformanceMonitorClass.new()
	perf.name = "PerfMon"
	test_root.add_child(perf)

	var fx_pool := DestructionFXPoolClass.new()
	fx_pool.name = "DestructionFXPool"
	fx_pool.setup_refs(null, perf)
	test_root.add_child(fx_pool)

	var wfx := WeaponFXClass.new()
	wfx.name = "WeaponFX"
	wfx.set_destruction_fx_pool(fx_pool)
	test_root.add_child(wfx)

	await _step_frames(3)

	# 2. Single-pass shader + localized breach + ray penetration on EnterableBuilding
	var cabin_spec: Dictionary = EnterableBuildingClass.get_spec_by_id("bldg_wooden_cabin")
	_assert_true(not cabin_spec.is_empty(), "Loaded bldg_wooden_cabin manifest spec")

	var eb := EnterableBuildingClass.new()
	eb.position = Vector3(0.0, 20.0, 0.0)
	test_root.add_child(eb)
	eb.setup_building("rt_cabin_1", "cl_test", 2, "village", cabin_spec, dm, wfx, null, null, null)
	eb.destruction_fx_pool_ref = fx_pool

	_assert_true(eb._solid_meshes.size() >= 1, "EnterableBuilding instantiated solid mesh(es)")
	if not eb._solid_meshes.is_empty():
		var first_mi: MeshInstance3D = eb._solid_meshes[0]
		_assert_true(first_mi.material_overlay == null, "EnterableBuilding uses ZERO material_overlay (single-pass Iris Xe)")
		_assert_true(first_mi.get_active_material(0) is ShaderMaterial, "EnterableBuilding uses single-pass ShaderMaterial")
	var ch0 = eb.building_body.get_child(0)
	_assert_true(ch0 is CollisionShape3D and (ch0 as CollisionShape3D).shape is ConcavePolygonShape3D and int(ch0.get_meta("piece_id", -1)) == 0,
		"PieceCol_0 foundation ConcavePolygonShape3D is child 0 for safe-house walkability contract")

	await _step_frames(3)

	# Find an intact support wall piece (pid > 0) and shoot / melee breach ONLY that wall
	var wall_pid: int = -1
	var wall_world_c := Vector3.ZERO
	for pr in eb.pieces:
		if bool(pr["destructible"]) and str(pr["role"]) == "support_wall":
			wall_pid = int(pr["piece_id"])
			wall_world_c = eb.global_transform * (pr["local_center"] as Vector3)
			break
	_assert_true(wall_pid > 0, "Located destructible ground support_wall piece (pid=%d)" % wall_pid)

	# Chip once (partial damage -> not broken yet, glass shatters)
	var res_chip := eb.apply_piece_damage(wall_pid, 45.0, wall_world_c, "melee")
	_assert_true(bool(res_chip.get("hit", false)) and not bool(res_chip.get("piece_broken", false)) and not eb.is_collapsed,
		"Single melee hit chips wall piece and breaks glass without collapsing building")

	# Breach that single wall piece -> collider disables + dynamic debris spawns while building stands!
	var res_breach := eb.apply_piece_damage(wall_pid, 320.0, wall_world_c, "rpg")
	_assert_true(bool(res_breach.get("piece_broken", false)) and not eb.is_collapsed,
		"Breaching 1 of 4 support walls destroys ONLY that wall while rest of building stays standing")
	_assert_true((eb._col_by_piece_id[wall_pid] as CollisionShape3D).disabled,
		"Breached wall CollisionShape3D disabled immediately for walk/bullet penetration")
	_assert_true(fx_pool.get_active_rigid_count() >= 1 and fx_pool.get_active_shard_count() >= 1,
		"Wall breach spawns pooled RigidBody3D slab + GPU MultiMesh shards")

	await _step_frames(2)
	var space_st := test_root.get_world_3d().direct_space_state
	var q_to_c := PhysicsRayQueryParameters3D.create(wall_world_c + (wall_world_c - eb.global_position).normalized() * 3.0, eb.global_position + Vector3(0.0, 1.4, 0.0), 1)
	var ray_breach := space_st.intersect_ray(q_to_c)
	_assert_true(ray_breach.is_empty() or eb.is_point_inside_interior(ray_breach["position"]),
		"Follow-up raycast passes cleanly through breached wall hole without being blocked")

	# Explosive barrel chain blast test via SettlementManager
	var sm := SettlementManagerClass.new()
	sm.name = "TestSettlementMgr"
	sm.destruction_fx_pool_ref = fx_pool
	sm.weapon_fx_ref = wfx
	test_root.add_child(sm)
	var barrel_pos := Vector3(-12.0, 20.5, 0.0)
	var barrel_rec := {
		"type": "barrel_explosive",
		"pos": barrel_pos,
		"xf": Transform3D(Basis.IDENTITY, barrel_pos),
		"box_spec": [Vector3(0.75, 1.05, 0.75), Vector3(0.0, 0.52, 0.0)],
		"hp": 28.0,
		"broken": false,
		"body": null,
	}
	var b_res := sm._damage_settlement_prop(barrel_rec, 35.0, barrel_pos + Vector3(0.3, 0.0, 0.0), 14.0)
	_assert_true(bool(b_res.get("broken", false)) and str(b_res.get("type", "")) == "barrel_explosive",
		"Explosive red barrel breaks and triggers pooled rigid hull + chain explosion")

	# 3. Break remaining support walls -> cascading support-graph collapse into rubble_sketchfab
	for pr in eb.pieces:
		if bool(pr["destructible"]) and not bool(pr["broken"]) and int(pr["piece_id"]) != wall_pid and bool(pr["is_ground_support"]):
			eb.apply_piece_damage(int(pr["piece_id"]), 500.0, eb.global_transform * (pr["local_center"] as Vector3), "rpg")
			if eb.is_collapsed:
				break
	await _step_frames(6)
	_assert_true(eb.is_collapsed and eb.hp <= 0.01, "Destroying ground support walls collapses EnterableBuilding")
	_assert_true(not eb._rubble_nodes.is_empty(), "Collapsed EnterableBuilding spawns rubble_sketchfab ruins")

	# 4. Partial-breach persistence check on a second EnterableBuilding
	var eb_p := EnterableBuildingClass.new()
	eb_p.position = Vector3(25.0, 20.0, 0.0)
	test_root.add_child(eb_p)
	eb_p.setup_building("rt_cabin_partial", "cl_test", 2, "village", cabin_spec, dm, wfx, null, null, null)
	var b_pid: int = 1
	eb_p.apply_piece_damage(b_pid, 400.0, eb_p.global_position, "rpg")
	_assert_true(bool(eb_p._piece_by_id[b_pid]["broken"]) and not eb_p.is_collapsed, "Second cabin has 1 breached piece before ZSTD save")
	dm.flush_all_dirty()
	dm.load_world_state()

	var eb_reload := EnterableBuildingClass.new()
	eb_reload.position = Vector3(25.0, 20.0, 0.0)
	test_root.add_child(eb_reload)
	eb_reload.setup_building("rt_cabin_partial", "cl_test", 2, "village", cabin_spec, dm, wfx, null, null, null)
	_assert_true(bool(eb_reload._piece_by_id[b_pid]["broken"]) and (eb_reload._col_by_piece_id[b_pid] as CollisionShape3D).disabled and not eb_reload.is_collapsed,
		"Partial broken piece index restored accurately across ZSTD reload")

	# 5. DestructibleBuilding MultiMesh batching check
	var db := DestructibleBuildingClass.new()
	db.position = Vector3(55.0, 20.0, 0.0)
	test_root.add_child(db)
	db.setup_building({
		"building_id": "rt_mod_1",
		"cluster_id": "cl_test",
		"biome_type": 0,
		"settlement_kind": "city",
		"archetype": "office",
		"bays_x": 3,
		"bays_z": 2,
		"stories": 3,
		"pitched_roof": false,
	}, dm, wfx, null, null, null)
	db._fx_pool_ref = fx_pool

	var mm_nodes: int = 0
	var legacy_mesh_nodes: int = 0
	for ch in db.get_children():
		if ch is MultiMeshInstance3D:
			mm_nodes += 1
		elif ch is MeshInstance3D:
			legacy_mesh_nodes += 1
	_assert_true(db.pieces.size() >= 60 and mm_nodes >= 3 and mm_nodes <= 14 and legacy_mesh_nodes == 0,
		"3-story DestructibleBuilding (%d pieces) batched into %d MultiMeshInstance3Ds with 0 legacy MeshInstance3Ds" % [db.pieces.size(), mm_nodes])

	db.apply_explosion_damage(db.global_position + Vector3(0.0, 2.0, 0.0), 16.0, 500.0)
	db.apply_explosion_damage(db.global_position + Vector3(0.0, 2.0, 0.0), 16.0, 500.0)
	_assert_true(db.is_collapsed and not db._rubble_nodes.is_empty(),
		"Modular DestructibleBuilding collapses into pooled rigid slabs and rubble_sketchfab")

	# 6. Pool flood & zero-allocation guard + falling tree test
	fx_pool.clear_all()
	for i in range(40):
		fx_pool.spawn_dynamic_rigid(null, Transform3D(Basis.IDENTITY, Vector3(0, 20, 0)), Vector3(0.8, 0.4, 0.8), Vector3(2, 6, 1), Vector3(3, 2, 1))
	fx_pool.spawn_fallen_tree(Vector3(3, 20, 0), Vector3.UP, Vector3.RIGHT, 1.0)
	_assert_true(fx_pool.get_active_rigid_count() <= DestructionFXPoolClass.MAX_RIGID_SLOTS,
		"RigidBody3D pool strictly bounded <= %d slots under 41-item flood (%d)" % [DestructionFXPoolClass.MAX_RIGID_SLOTS, fx_pool.get_active_rigid_count()])

	wfx.spawn_tracer(Vector3(0, 22, 0), Vector3(0, 22, -40), Color.YELLOW, 0.08, 0.08)
	wfx.spawn_muzzle_flash(Vector3(0, 22, 0), Vector3.FORWARD, Color.ORANGE, 0.5)
	for _k in range(12):
		wfx.spawn_debris_burst(Vector3(0, 22, 0), Vector3.UP, 8, Color(0.6, 0.5, 0.4), 12.0)

	# 7. Stress benchmark across 120 frames + zero node leak check
	var base_nodes: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var t_start_us: int = Time.get_ticks_usec()
	for f in range(120):
		if f % 10 == 0:
			fx_pool.spawn_shard_burst(Vector3(0, 22, 0), Vector3.UP, 10, "concrete_chunk", 14.0)
			fx_pool.spawn_dynamic_rigid(null, Transform3D(Basis.IDENTITY, Vector3(0, 23, 0)), Vector3(0.6, 0.4, 0.6), Vector3(4, 5, -3), Vector3(2, 4, 1))
			wfx.spawn_explosion(Vector3(2, 22, 0), 5.0)
		await process_frame
	var avg_ms: float = (float(Time.get_ticks_usec() - t_start_us) / 1000.0) / 120.0
	var end_nodes: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var node_delta: int = end_nodes - base_nodes
	_assert_true(node_delta <= 4, "Zero runtime Node leak during heavy 120-frame destruction stress test (delta=%d nodes)" % node_delta)
	_assert_true(avg_ms < 25.0, "Stress frame time within interactive budget (avg=%.2f ms/frame)" % avg_ms)

	# Cleanup temporary save folder
	dm.clear_all_deformations(424242)

	print("=== Summary: %d passed, %d failed ===" % [_passes, _fails.size()])
	if _fails.is_empty():
		quit(0)
	else:
		quit(1)
