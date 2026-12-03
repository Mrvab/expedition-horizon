extends SceneTree

func _init() -> void:
	call_deferred("_run_test")

func _run_test() -> void:
	print("Instantiating Main Game Scene...")
	var main_scene = load("res://scenes/main.tscn").instantiate()
	root.add_child(main_scene)
	
	# Wait several frames for tree enter, ready, and initial chunk streaming
	for i in range(5):
		await process_frame
	
	print("Main Game running smoothly! Active Vehicle: ", main_scene.active_vehicle.vehicle_name if main_scene.active_vehicle else "None")
	if main_scene.world_streamer:
		print("World Streamer loaded chunks: ", main_scene.world_streamer.loaded_chunks.size())
	print("DayNightCycle time: ", main_scene.day_night.time_of_day)
	print("WorldEnvironment glow_enabled: ", main_scene.day_night.world_environment.environment.glow_enabled)
	
	assert(main_scene.day_night.world_environment.environment.glow_enabled == false, "Glow must be disabled!")
	print("All live main scene checks succeeded!")
	quit(0)
