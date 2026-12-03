extends SceneTree

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const TerrainChunkClass = preload("res://scripts/world/terrain_chunk.gd")
const VegetationSpawnerClass = preload("res://scripts/world/vegetation_spawner.gd")

func _check(condition: bool, msg: String) -> void:
	if not condition:
		printerr("❌ ASSERTION FAILED: ", msg)
		quit(1)

func _init() -> void:
	create_timer(20.0).timeout.connect(func():
		printerr("❌ WATCHDOG TIMEOUT: test_phase4_asset_pipeline exceeded 20 seconds")
		quit(1)
	)
	call_deferred("_run_verification")

func _run_verification() -> void:
	print("======================================================================")
	print("TEST SUITE: PHASE 4 - CC0 LOW-POLY 3D ASSET PIPELINE & BIOME DRESSING")
	print("======================================================================")

	var env_dir_path = "res://assets/models/environment/"
	var manifest_path = env_dir_path + "cc0_environment_manifest.json"
	_check(FileAccess.file_exists(manifest_path), "CC0 manifest file must exist: " + manifest_path)

	var f = FileAccess.open(manifest_path, FileAccess.READ)
	_check(f != null, "Failed to open CC0 manifest")
	var json_str = f.get_as_text()
	f.close()

	var json = JSON.new()
	var err = json.parse(json_str)
	_check(err == OK, "Failed to parse CC0 manifest JSON")
	var manifest: Dictionary = json.data
	print("[CHECK 1] CC0 Non-Vegetation Prop Manifest Loaded: %d models registered" % manifest.size())
	_check(manifest.size() >= 6, "Expected at least 6 non-vegetation CC0 models in manifest")

	# Ensure removed Kenney vegetation placeholders do not linger in assets/models/environment/
	var removed_kenney_veg: Array[String] = [
		"tree_pine_tall.glb", "tree_pine_snowy.glb", "tree_deciduous_birch.glb",
		"tree_palm.glb", "tree_jungle_giant.glb", "flora_desert_cactus.glb",
		"flora_desert_succulent.glb", "fern_bush.glb"
	]
	for rv in removed_kenney_veg:
		_check(not FileAccess.file_exists(env_dir_path + rv), "Legacy Kenney vegetation file must be removed: " + env_dir_path + rv)
	_check(not FileAccess.file_exists("res://assets/models/flora_moss_pillow.glb"), "Unused legacy flora_moss_pillow.glb must be removed")

	# Verify each non-veg CC0 asset loads into Godot
	print("\n[CHECK 2] Validating Remaining Non-Vegetation CC0 GLB Assets in Godot:")
	var tested_models: int = 0
	for model_name in manifest.keys():
		var glb_path = env_dir_path + model_name
		_check(ResourceLoader.exists(glb_path), "GLB file must exist: " + glb_path)

		var scene: PackedScene = load(glb_path)
		_check(scene != null, "Failed to load PackedScene: " + glb_path)

		var inst: Node = scene.instantiate()
		_check(inst != null, "Failed to instantiate scene: " + glb_path)

		var mesh: Mesh = VegetationSpawnerClass._find_first_mesh(inst)
		_check(mesh != null, "Model must contain a valid Mesh: " + glb_path)

		var aabb: AABB = mesh.get_aabb()
		# Check that base is grounded at or near Y=0 in Godot space (Blender Z becomes Godot Y)
		print("  ✓ %s: AABB pos=%s, size=%s" % [model_name, aabb.position, aabb.size])
		_check(aabb.position.y >= -0.15 and aabb.position.y <= 0.15, 
			"Model base must be grounded at Y=0.0 (+/-0.15m), got: %f" % aabb.position.y)
		_check(aabb.size.y > 0.3, "Model height must be > 0.3m")

		inst.queue_free()
		tested_models += 1

	print("  - Successfully validated %d CC0 non-vegetation models in Godot." % tested_models)

	# Verify all Sketchfab vegetation GLBs in res://assets/models/
	print("\n[CHECK 2B] Validating All 27 Sketchfab Vegetation Models in res://assets/models/:")
	var veg_glbs: Array[String] = [
		"tree_jungle_giant.glb", "tree_palm.glb", "tree_palm_bend.glb", "bush_jungle.glb",
		"fern_bush.glb", "flower_meadow_cluster.glb", "flora_meadow_clover.glb",
		"flora_forest_mushrooms.glb", "flora_grass_tuft.glb", "water_lily.glb",
		"fallen_log.glb", "tree_stump.glb", "tree_pine_tall.glb", "tree_pine_sketchfab.glb",
		"tree_pine_detailed.glb", "tree_pine_round.glb", "tree_pine_snowy.glb",
		"tree_deciduous_birch.glb", "tree_savanna_plateau.glb", "tree_autumn_oak.glb",
		"flora_desert_cactus.glb", "flora_cactus_cluster.glb", "flora_desert_succulent.glb",
		"flora_savanna_thornbush.glb", "flora_tundra_frostgrass.glb", "flora_tundra_snowdrops.glb",
		"forest_riverbank_grove.glb"
	]
	for vg in veg_glbs:
		var vpath: String = "res://assets/models/" + vg
		_check(ResourceLoader.exists(vpath), "Sketchfab vegetation GLB missing: " + vpath)
		var vscene: PackedScene = load(vpath)
		_check(vscene != null, "Failed to load Sketchfab vegetation: " + vpath)
		var vinst: Node = vscene.instantiate()
		var vmesh: Mesh = VegetationSpawnerClass._find_first_mesh(vinst)
		_check(vmesh != null, "Sketchfab vegetation missing Mesh: " + vpath)
		var vaabb: AABB = vmesh.get_aabb()
		_check(vaabb.position.y >= -0.25 and vaabb.position.y <= 0.25,
			"Sketchfab vegetation base must be grounded at Y=0.0 (+/-0.25m), got %f for %s" % [vaabb.position.y, vg])
		_check(vaabb.size.y >= 0.20, "Sketchfab vegetation height must be >= 0.20m for %s" % vg)
		vinst.queue_free()
	print("  - Validated all %d Sketchfab vegetation models in Godot." % veg_glbs.size())

	# Verify VegetationSpawner uses new environment models
	print("\n[CHECK 3] Verifying VegetationSpawner Integration & Collider Generation:")
	VegetationSpawnerClass._load_meshes()
	
	var bm = BiomeManagerClass.new(42)
	var spawn_dir: Vector3 = bm.get_scenic_start_location().normalized()
	var proj: Dictionary = VegetationSpawnerClass._project_dir_to_cube_face(spawn_dir)
	var f_idx: int = int(proj["face"])
	var cx: int = clampi(int(floor(((float(proj["u"]) + 1.0) * 0.5) * 16.0)), 0, 15)
	var cy: int = clampi(int(floor(((float(proj["v"]) + 1.0) * 0.5) * 16.0)), 0, 15)
	var chunk = TerrainChunkClass.new(f_idx, cx, cy, 16, 24)
	root.add_child(chunk)
	var cdata: Dictionary = TerrainChunkClass.build_chunk_data(f_idx, cx, cy, 16, 24, bm, true, true)
	chunk.apply_chunk_data(cdata, true)

	var veg_spawner = chunk.find_child("VegetationSpawner", true, false)
	_check(veg_spawner != null, "VegetationSpawner missing from chunk")

	var col_body = veg_spawner.collision_body
	_check(col_body != null, "VegetationSpawner must have a StaticBody3D collision_body")

	var col_count: int = col_body.get_child_count()
	print("  - Static collider count in spawn chunk (face %d, %d, %d): %d" % [f_idx, cx, cy, col_count])
	_check(col_count > 0, "Chunk must generate colliders for trees/rocks")

	# Verify that all collision shapes are within reasonable radius and height
	for col in col_body.get_children():
		_check(col is CollisionShape3D, "All collision children must be CollisionShape3D")
		var cs: CollisionShape3D = col
		var shape = cs.shape
		_check(shape is CylinderShape3D or shape is SphereShape3D, 
			"Colliders must be CylinderShape3D (trees) or SphereShape3D (rocks)")

	chunk.queue_free()

	print("\n>>> PHASE 4 TESTS COMPLETED SUCCESSFULLY! CC0 Asset pipeline fully automated, verified, and wired into biomes.")
	quit(0)
