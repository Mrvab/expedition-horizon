extends SceneTree

## Automated Verification Suite for Specific Fixes:
## 1. Map shininess & lighting calibration (Day/Night bloom, terrain/water PBR)
## 2. Water wading mechanics, buoyancy, amphibious paddle thrust, and smart shore rescue
## 3. Downhill coasting engine sound vs throttle acceleration

func _init() -> void:
	print("\n=======================================================")
	print("🧪 RUNNING AUDIT FOR FIXES: SHININESS, WATER & DOWNHILL AUDIO")
	print("=======================================================")

	# -------------------------------------------------------------------------
	# 1. AUDIT SHININESS & ENVIRONMENT LIGHTING
	# -------------------------------------------------------------------------
	print("\n--- 1. Testing Shininess & Environment Calibration ---")
	var DayNightClass = load("res://scripts/systems/day_night_cycle.gd")
	var dn = DayNightClass.new()
	assert(dn != null, "Failed to instantiate DayNightCycle")
	dn._setup_environment()
	var env: Environment = dn.world_environment.environment
	assert(env != null, "Environment missing")
	print("  ✓ WorldEnvironment created")
	assert(env.glow_enabled == false, "Expected glow_enabled == false to eliminate Vulkan bloom blowout")
	print("  ✓ Glow disabled (false) -> Blurry white blowout eliminated")

	# Verify Sun energy across Day, Sunset, Night
	dn.set_time(12.0) # Noon
	assert(dn.sun_light.light_energy <= 1.35, "Sunlight energy at noon too high: " + str(dn.sun_light.light_energy))
	print("  ✓ Noon sun energy calibrated to natural daylight: %.2f" % dn.sun_light.light_energy)

	dn.set_time(22.0) # Night
	assert(dn.sun_light.light_energy <= 0.25, "Night moonlight energy too high: " + str(dn.sun_light.light_energy))
	print("  ✓ Night moonlight energy calibrated: %.2f" % dn.sun_light.light_energy)
	dn.queue_free()

	# -------------------------------------------------------------------------
	# 2. AUDIT WATER BUOYANCY, PADDLING & SHORE RESCUE
	# -------------------------------------------------------------------------
	print("\n--- 2. Testing Water Physics, Buoyancy & Shore Recovery ---")
	var BiomeManagerClass = load("res://scripts/world/biome_manager.gd")
	var bm = BiomeManagerClass.new(42)
	assert(bm != null, "Failed to instantiate BiomeManager")

	var truck_scn: PackedScene = load("res://scenes/vehicles/firebird_trans_am_71.tscn")
	var vehicle = truck_scn.instantiate()
	root.add_child(vehicle)
	vehicle.set_biome_manager(bm)
	print("  ✓ Firebird Trans Am instantiated with BiomeManager reference")

	# Place vehicle in water body at Y = 6.5m (WATER_LEVEL is 8.5m, lake bed at (230, 390) is 5.9m)
	vehicle.position = Vector3(230.0, 6.5, 390.0)
	vehicle._update_water_and_accumulation(0.1)

	assert(vehicle.is_in_water == true, "Vehicle should be marked as in water")
	print("  ✓ Water detection verified: is_in_water = %s" % str(vehicle.is_in_water))

	# Verify upward buoyancy force is applied
	assert(vehicle.linear_velocity.y > 0.0, "Expected positive upward buoyancy velocity, got: " + str(vehicle.linear_velocity.y))
	print("  ✓ Archimedes buoyancy verified: Upward velocity = +%.2fm/s" % vehicle.linear_velocity.y)

	# Verify intelligent shore rescue
	vehicle.reset_vehicle_upright()
	print("  ✓ Reset called while in water. New Position: %s" % str(vehicle.position))
	assert(vehicle.position.y >= 8.8, "Vehicle should be rescued to dry land (Y >= 8.8m), but got: " + str(vehicle.position.y))
	assert(vehicle.is_in_water == false, "Vehicle should no longer be marked as in water after rescue")
	print("  ✓ Shore rescue successful! Rescued onto dry riverbank at altitude: %.2fm" % vehicle.position.y)

	# -------------------------------------------------------------------------
	# 3. AUDIT DOWNHILL ROLLING VS ACCELERATION AUDIO & RPM
	# -------------------------------------------------------------------------
	print("\n--- 3. Testing Downhill Coasting Engine Audio & RPM ---")
	var AudioManagerClass = load("res://scripts/systems/audio_manager.gd")
	var am = AudioManagerClass.new()
	assert(am != null, "Failed to instantiate AudioManager")

	# Simulate rolling downhill at 75 km/h with 0 throttle (engine_load = 0.0)
	vehicle.linear_velocity = -vehicle.transform.basis.z * (75.0 / 3.6)
	vehicle.current_gear = 4
	vehicle.engine_load = 0.0
	vehicle._update_transmission(0.1)

	var downhill_rpm: float = vehicle.current_rpm
	print("  ✓ Downhill coasting at 75 km/h (0 throttle) RPM: %.0f" % downhill_rpm)
	assert(downhill_rpm <= 2200.0, "Downhill coasting RPM should be mellow overrun (<=2200), got: " + str(downhill_rpm))

	# Now simulate flooring the gas (engine_load = 1.0) at 75 km/h
	vehicle.engine_load = 1.0
	for _i in range(15):
		vehicle._update_transmission(0.1)
	var accel_rpm: float = vehicle.current_rpm
	print("  ✓ Throttle acceleration at 75 km/h (100%% gas) RPM: %.0f" % accel_rpm)
	assert(accel_rpm > downhill_rpm + 800.0, "Active throttle RPM should be significantly higher than downhill overrun")

	# Test Audio Manager engine volume differentiation
	# Case A: Downhill coasting (engine_load = 0.0)
	am.update_vehicle_audio(75.0, downhill_rpm, 0.0, false, 150.0, false)
	var coasting_vol: float = am.engine_volume
	print("  ✓ AudioManager engine volume during downhill coasting: %.2f (quiet smooth hum)" % coasting_vol)
	assert(coasting_vol <= 0.28, "Coasting engine volume should be quiet (<= 0.28), got: " + str(coasting_vol))

	# Case B: Full throttle acceleration (engine_load = 1.0)
	for _i in range(15):
		am.update_vehicle_audio(75.0, accel_rpm, 1.0, false, 150.0, false)
	var accel_vol: float = am.engine_volume
	print("  ✓ AudioManager engine volume during throttle acceleration: %.2f (roaring engine)" % accel_vol)
	assert(accel_vol >= 0.60, "Acceleration engine volume should be loud (>= 0.60), got: " + str(accel_vol))

	vehicle.queue_free()
	am.queue_free()

	print("\n=======================================================")
	print("🎉 ALL SPECIFIC ISSUE CHECKS PASSED WITH 100% SUCCESS!")
	print("=======================================================\n")
	quit(0)
