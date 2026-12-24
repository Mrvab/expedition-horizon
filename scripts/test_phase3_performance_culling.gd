extends SceneTree

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const TerrainChunkClass = preload("res://scripts/world/terrain_chunk.gd")
const VegetationSpawnerClass = preload("res://scripts/world/vegetation_spawner.gd")

func _check(condition: bool, msg: String) -> void:
	if not condition:
		printerr("❌ ASSERTION FAILED: ", msg)
		quit(1)

func _init() -> void:
	create_timer(15.0).timeout.connect(func():
		printerr("❌ WATCHDOG TIMEOUT: test_phase3_performance_culling exceeded 15 seconds")
		quit(1)
	)
	call_deferred("_run_verification")

func _run_verification() -> void:
	print("======================================================================")
	print("TEST SUITE: PHASE 3 - PERFORMANCE & CLUTTER OPTIMIZATION")
	print("======================================================================")

	var bm = BiomeManagerClass.new(42)

	# 1. Inspect Sketchfab Grass Tuft Mesh Quality
	VegetationSpawnerClass._load_meshes()
	var grass_mesh: Mesh = VegetationSpawnerClass.mesh_grass_clump
	_check(grass_mesh != null, "Sketchfab grass tuft mesh should be loaded")

	var arrays = grass_mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var gaabb: AABB = grass_mesh.get_aabb()

	print("[CHECK 1] Sketchfab Grass Tuft Mesh Quality:")
	print("  - Vertex count: %d, Triangle count: %d, AABB: %s" % [verts.size(), indices.size() / 3, gaabb])
	_check(verts.size() > 12, "Sketchfab grass tuft should replace procedural 12-vert placeholder (got %d)" % verts.size())
	_check(indices.size() >= 18, "Grass tuft must have valid triangle indices")
	_check(gaabb.position.y >= -0.08 and gaabb.position.y <= 0.08, "Grass tuft must be grounded near Y=0")
	_check(gaabb.size.y >= 0.35 and gaabb.size.y <= 1.20, "Grass tuft height must be realistic (got %.2fm)" % gaabb.size.y)
	_check(grass_mesh.surface_get_material(0) is ShaderMaterial, "Grass tuft must use wind ShaderMaterial")

	var max_h: float = 0.0
	for i in range(verts.size()):
		var v = verts[i]
		_check(not is_nan(v.x) and not is_nan(v.y) and not is_nan(v.z), "Grass vertices must be finite")
		if v.y > max_h:
			max_h = v.y
		_check(not is_nan(uvs[i].x) and not is_nan(uvs[i].y), "Grass UVs must be finite")
		var n = normals[i]
		_check(abs(n.length() - 1.0) < 0.05, "Grass normal must be normalized")
	print("  - Max height: %.2fm, all UVs and Normals clean" % max_h)

	# 2. Test Multimesh Chunking & Tiered Visibility Culling across spherical biomes
	print("\n[CHECK 2] Chunked MultiMeshInstance3D & Tiered Visibility Ranges:")
	var probe_dirs: Array[Vector3] = [
		bm.get_scenic_start_location().normalized(),
		BiomeManagerClass.PLANET_LANDMARKS[5]["dir"], # Ancient Sandstone Arch (Foothills)
		BiomeManagerClass.PLANET_LANDMARKS[0]["dir"], # Boreas Firewatch Lookout (Mountain)
		BiomeManagerClass.PLANET_LANDMARKS[1]["dir"]  # Deep-Range Radar Observatory (Glacier)
	]

	var total_mm_checked: int = 0
	var total_instances_batched: int = 0
	var non_multimesh_scatter_nodes: int = 0

	for p_dir in probe_dirs:
		var proj: Dictionary = VegetationSpawnerClass._project_dir_to_cube_face(p_dir)
		var f_idx: int = int(proj["face"])
		var cx: int = clampi(int(floor(((float(proj["u"]) + 1.0) * 0.5) * 16.0)), 0, 15)
		var cy: int = clampi(int(floor(((float(proj["v"]) + 1.0) * 0.5) * 16.0)), 0, 15)
		var chunk = TerrainChunkClass.new(f_idx, cx, cy, 16, 24)
		root.add_child(chunk)
		var cdata: Dictionary = TerrainChunkClass.build_chunk_data(f_idx, cx, cy, 16, 24, bm, true, true)
		chunk.apply_chunk_data(cdata, true)

		var veg_spawner = chunk.find_child("VegetationSpawner", true, false)
		_check(veg_spawner != null, "VegetationSpawner missing from chunk")

		for child in veg_spawner.get_children():
			if child is CollisionShape3D or child is StaticBody3D:
				continue
			if child is MultiMeshInstance3D:
				total_mm_checked += 1
				var mmi: MultiMeshInstance3D = child
				var mm: MultiMesh = mmi.multimesh
				var count: int = mm.instance_count
				total_instances_batched += count

				# Check culling configuration
				var cull_dist: float = mmi.visibility_range_end
				var cull_margin: float = mmi.visibility_range_end_margin
				var fade_mode: int = mmi.visibility_range_fade_mode
				var shadow_setting: int = mmi.cast_shadow

				_check(cull_dist > 0.0, "MultiMeshInstance3D must have a positive visibility_range_end")
				_check(cull_margin >= 8.0, "MultiMeshInstance3D must have smooth transition margin >= 8m")
				_check(fade_mode == GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF, "Fade mode must be VISIBILITY_RANGE_FADE_SELF")

				# Tier validation:
				# Small ground flora (<= 190m) and medium boulders/cacti (== 455m) disable directional shadows
				# so Iris Xe hits 60 FPS with zero popping; Tier-1 trees/cliffs/seracs/ruins (465m) keep shadows ON.
				if cull_dist <= 190.0:
					_check(shadow_setting == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Tier 3 flora must have shadows disabled")
				elif cull_dist <= 456.0:
					_check(shadow_setting == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Tier 2 boulders/cacti at 455m must disable shadows for 60 FPS Iris Xe")
				else:
					_check(shadow_setting == GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "Tier 1 trees/cliffs/seracs must cast shadows")
			else:
				# Non-multimesh loose props are only allowed for hero landmarks; check no loose scatter props exist
				if child.name == "VegetationColliders" or child.name == "LandmarkCollider":
					continue
				if veg_spawner.landmark_instances.has(child):
					continue
				non_multimesh_scatter_nodes += 1
				print("  WARNING: Non-MultiMesh scatter child found: %s (%s)" % [child.name, child.get_class()])

		chunk.queue_free()

	print("  - Batched MultiMesh nodes checked: %d" % total_mm_checked)
	print("  - Total scatter instances rendered via instanced batches: %d" % total_instances_batched)
	print("  - Non-MultiMesh loose scatter nodes: %d" % non_multimesh_scatter_nodes)
	_check(non_multimesh_scatter_nodes == 0, "All static scatter props must be MultiMeshInstance3D!")
	_check(total_mm_checked > 0, "MultiMesh nodes must be generated")

	print("\n>>> PHASE 3 TESTS COMPLETED SUCCESSFULLY! All clutter cleaned, 100% MultiMesh batching with tiered LOD culling.")
	quit(0)
