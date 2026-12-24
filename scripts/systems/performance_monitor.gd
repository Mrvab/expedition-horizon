class_name PerformanceMonitor
extends Node

## PerformanceMonitor (Unified 60 FPS FrameBudgetGovernor)
## Real-time frame telemetry + aggressive hysteretic budget governor calibrated
## for Intel Core i5-1135G7 (4C/8T) + Intel Iris Xe integrated graphics at 1280x720 / 1366x768.
## Preserves all existing DestructionFXPool / LushGrassSystem / Building APIs while
## governing ecosystem simulation time-slice, combined actor caps, shadow/anim LOD,
## weather particles, directional shadow range, and optional 3D render scale.

enum BudgetTier {
	ULTRA_60 = 0,
	BALANCED_60 = 1,
	CONSERVATIVE_60 = 2,
	EMERGENCY_FLOOR = 3,
}

const TIER_NAMES: Dictionary = {
	BudgetTier.ULTRA_60: "ULTRA_60",
	BudgetTier.BALANCED_60: "BALANCED_60",
	BudgetTier.CONSERVATIVE_60: "CONSERVATIVE_60",
	BudgetTier.EMERGENCY_FLOOR: "EMERGENCY_FLOOR",
}

const TIER_PROFILES: Dictionary = {
	BudgetTier.ULTRA_60: {
		"sim_budget_usec": 350,
		"max_total_actors": 34,
		"max_zombies": 16,
		"max_npcs": 18,
		"max_animals": 12,
		"actor_shadow_dist_m": 40.0,
		"actor_anim_lod_dist_m": 42.0,
		"weather_particle_scale": 1.0,
		"dir_shadow_max_dist": 105.0,
		"grass_density_cap": 1.0,
		"proxy_bird_count": 160,
		"scale_3d": 1.0,
	},
	BudgetTier.BALANCED_60: {
		"sim_budget_usec": 250,
		"max_total_actors": 24,
		"max_zombies": 11,
		"max_npcs": 12,
		"max_animals": 9,
		"actor_shadow_dist_m": 26.0,
		"actor_anim_lod_dist_m": 30.0,
		"weather_particle_scale": 0.60,
		"dir_shadow_max_dist": 90.0,
		"grass_density_cap": 0.85,
		"proxy_bird_count": 128,
		"scale_3d": 1.0,
	},
	BudgetTier.CONSERVATIVE_60: {
		"sim_budget_usec": 150,
		"max_total_actors": 16,
		"max_zombies": 8,
		"max_npcs": 8,
		"max_animals": 6,
		"actor_shadow_dist_m": 16.0,
		"actor_anim_lod_dist_m": 24.0,
		"weather_particle_scale": 0.35,
		"dir_shadow_max_dist": 72.0,
		"grass_density_cap": 0.65,
		"proxy_bird_count": 84,
		"scale_3d": 0.92,
	},
	BudgetTier.EMERGENCY_FLOOR: {
		"sim_budget_usec": 100,
		"max_total_actors": 10,
		"max_zombies": 5,
		"max_npcs": 5,
		"max_animals": 4,
		"actor_shadow_dist_m": 0.0,
		"actor_anim_lod_dist_m": 16.0,
		"weather_particle_scale": 0.15,
		"dir_shadow_max_dist": 58.0,
		"grass_density_cap": 0.48,
		"proxy_bird_count": 48,
		"scale_3d": 0.85,
	},
}

const WINDOW_SIZE: int = 30
const EVAL_INTERVAL_SEC: float = 0.125
const STEP_UP_COOLDOWN_SEC: float = 4.5
const STEP_DOWN_STRIKES_REQUIRED: int = 2
const HYDRATE_FRAME_CUTOFF_USEC: int = 9500

var target_vehicle: Node3D = null
var day_night_ref: Node = null
var aggressive_60fps_lock: bool = true
var allow_dynamic_resolution: bool = true
var is_integrated_gpu: bool = false

var spike_count: int = 0
var total_monitored_frames: int = 0
var last_warning_time: float = -1.0
var warning_cooldown: float = 0.25

var _frame_window: PackedFloat32Array = PackedFloat32Array()
var _sorted_scratch: Array[float] = []
var _window_cursor: int = 0
var _window_filled: int = 0
var rolling_avg_ms: float = 12.0
var rolling_p95_ms: float = 13.5
var current_tier: BudgetTier = BudgetTier.BALANCED_60

var _warmup_remaining: float = 1.6
var _eval_accum: float = 0.0
var _step_down_strikes: int = 0
var _headroom_sec: float = 0.0
var _last_applied_scale: float = 1.0
var _last_applied_shadow_dist: float = -1.0

signal budget_tier_changed(new_tier: int, tier_name: String)

func _ready() -> void:
	_frame_window.resize(WINDOW_SIZE)
	_frame_window.fill(12.0)
	_sorted_scratch.resize(WINDOW_SIZE)
	_detect_gpu_tier()
	_apply_tier_side_effects(true)

func _detect_gpu_tier() -> void:
	var adapter: String = RenderingServer.get_video_adapter_name().to_lower()
	is_integrated_gpu = (
		adapter.find("iris") != -1
		or adapter.find("intel") != -1
		or adapter.find("uhd") != -1
		or adapter.find("vega") != -1
		or adapter.find("radeon(tm) graphics") != -1
		or adapter.find("llvmpipe") != -1
		or adapter.is_empty()
	)
	current_tier = BudgetTier.BALANCED_60 if is_integrated_gpu else BudgetTier.ULTRA_60

func set_target_vehicle(v: Node3D) -> void:
	target_vehicle = v

func set_day_night_ref(dn: Node) -> void:
	day_night_ref = dn
	_apply_shadow_distance()

func get_rolling_avg_ms() -> float:
	return rolling_avg_ms

func get_rolling_p95_ms() -> float:
	return rolling_p95_ms

func get_budget_tier() -> BudgetTier:
	return current_tier

func get_budget_tier_name() -> String:
	return str(TIER_NAMES.get(current_tier, "BALANCED_60"))

func get_budget_profile() -> Dictionary:
	return TIER_PROFILES[current_tier]

func get_sim_budget_usec() -> int:
	return int(TIER_PROFILES[current_tier]["sim_budget_usec"])

func get_max_total_actors() -> int:
	return int(TIER_PROFILES[current_tier]["max_total_actors"])

func get_max_zombies() -> int:
	return int(TIER_PROFILES[current_tier]["max_zombies"])

func get_max_npcs() -> int:
	return int(TIER_PROFILES[current_tier]["max_npcs"])

func get_max_animals() -> int:
	return int(TIER_PROFILES[current_tier]["max_animals"])

func get_actor_shadow_dist_m() -> float:
	return float(TIER_PROFILES[current_tier]["actor_shadow_dist_m"])

func get_actor_anim_lod_dist_m() -> float:
	return float(TIER_PROFILES[current_tier]["actor_anim_lod_dist_m"])

func get_weather_particle_scale() -> float:
	return float(TIER_PROFILES[current_tier]["weather_particle_scale"])

func get_grass_density_cap() -> float:
	return float(TIER_PROFILES[current_tier]["grass_density_cap"])

func get_proxy_bird_count() -> int:
	return int(TIER_PROFILES[current_tier]["proxy_bird_count"])

func get_target_scale_3d() -> float:
	if not allow_dynamic_resolution:
		return 1.0
	return float(TIER_PROFILES[current_tier]["scale_3d"])

func can_hydrate_this_frame(frame_start_usec: int) -> bool:
	return (Time.get_ticks_usec() - frame_start_usec) < HYDRATE_FRAME_CUTOFF_USEC

# Backward-compatible APIs consumed by DestructionFXPool & DestructibleBuilding
func get_destruction_budget_scale() -> float:
	if rolling_avg_ms <= 14.5:
		return 1.0
	if rolling_avg_ms <= 18.5:
		return 0.65
	return 0.35

func get_max_active_rigids() -> int:
	if rolling_avg_ms <= 14.5:
		return 14
	if rolling_avg_ms <= 18.5:
		return 9
	return 5

func get_collapse_pieces_per_tick() -> int:
	if rolling_avg_ms <= 14.5:
		return 3
	if rolling_avg_ms <= 18.5:
		return 2
	return 1

func reset_warmup(seconds: float = 1.6) -> void:
	_warmup_remaining = maxf(_warmup_remaining, seconds)
	_step_down_strikes = 0
	_headroom_sec = 0.0

## Deterministic evaluation hook (also used directly by automated governor tests).
func evaluate_budget_step(avg_ms: float, p95_ms: float, elapsed_sec: float, cpu_work_ms: float = -1.0) -> BudgetTier:
	rolling_avg_ms = avg_ms
	rolling_p95_ms = p95_ms

	# On a 60Hz VSync monitor, a healthy locked 60 FPS frame reports delta ~= 16.67ms!
	# Treat VSync-locked 60Hz frames as healthy unless frame drops below ~57 FPS or CPU work saturates budget.
	var vsync_on: bool = false
	if is_inside_tree() and not DisplayServer.get_name().to_lower().contains("headless"):
		vsync_on = (DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED)
	var use_cpu_metric: bool = (vsync_on and cpu_work_ms >= 0.0)
	var metric_ms: float = cpu_work_ms if use_cpu_metric else avg_ms

	var desired_down: int = int(current_tier)
	if vsync_on:
		if avg_ms > 18.8 or p95_ms > 23.0 or (use_cpu_metric and cpu_work_ms > 14.5):
			desired_down = BudgetTier.EMERGENCY_FLOOR
		elif avg_ms > 17.8 or p95_ms > 20.5 or (use_cpu_metric and cpu_work_ms > 12.2):
			desired_down = maxi(desired_down, BudgetTier.CONSERVATIVE_60)
		elif avg_ms > 17.2 or (use_cpu_metric and cpu_work_ms > 10.2):
			desired_down = maxi(desired_down, BudgetTier.BALANCED_60)
	elif aggressive_60fps_lock:
		if avg_ms > 15.6 or p95_ms > 16.4:
			desired_down = BudgetTier.EMERGENCY_FLOOR
		elif avg_ms > 14.0 or p95_ms > 15.8:
			desired_down = maxi(desired_down, BudgetTier.CONSERVATIVE_60)
		elif avg_ms > 12.0 or p95_ms > 14.5:
			desired_down = maxi(desired_down, BudgetTier.BALANCED_60)
	else:
		if avg_ms > 17.5:
			desired_down = BudgetTier.EMERGENCY_FLOOR
		elif avg_ms > 15.5:
			desired_down = maxi(desired_down, BudgetTier.CONSERVATIVE_60)
		elif avg_ms > 13.5:
			desired_down = maxi(desired_down, BudgetTier.BALANCED_60)

	if desired_down > int(current_tier):
		_headroom_sec = 0.0
		_step_down_strikes += 1
		# Require 2 consecutive elevated evaluations to ignore single chunk-load hitches;
		# jump straight to EMERGENCY_FLOOR only on sustained severe pressure.
		var immediate_spike: bool = (desired_down == BudgetTier.EMERGENCY_FLOOR and ((not vsync_on and (avg_ms > 16.4 or p95_ms > 18.5)) or (vsync_on and avg_ms > 20.5)))
		if immediate_spike or _step_down_strikes >= STEP_DOWN_STRIKES_REQUIRED:
			_step_down_strikes = 0
			_set_tier(desired_down as BudgetTier)
		return current_tier

	_step_down_strikes = 0
	# Check conservative step-up threshold (hysteresis gap avoids oscillation)
	var can_step_up: bool = false
	if vsync_on:
		match current_tier:
			BudgetTier.EMERGENCY_FLOOR:
				can_step_up = (avg_ms <= 17.1 and (not use_cpu_metric or metric_ms < 11.2))
			BudgetTier.CONSERVATIVE_60:
				can_step_up = (avg_ms <= 17.0 and (not use_cpu_metric or metric_ms < 9.5))
			BudgetTier.BALANCED_60:
				can_step_up = (avg_ms <= 16.9 and (not use_cpu_metric or metric_ms < 7.5))
			_:
				can_step_up = false
	else:
		match current_tier:
			BudgetTier.EMERGENCY_FLOOR:
				can_step_up = (avg_ms < 13.6 and p95_ms < 15.2)
			BudgetTier.CONSERVATIVE_60:
				can_step_up = (avg_ms < 12.2 and p95_ms < 14.0)
			BudgetTier.BALANCED_60:
				can_step_up = (avg_ms < 10.2 and p95_ms < 12.4)
			_:
				can_step_up = false

	if can_step_up:
		_headroom_sec += elapsed_sec
		if _headroom_sec >= STEP_UP_COOLDOWN_SEC:
			_headroom_sec = 0.0
			_set_tier((int(current_tier) - 1) as BudgetTier)
	else:
		_headroom_sec = 0.0

	return current_tier

func _set_tier(new_tier: BudgetTier) -> void:
	if new_tier == current_tier:
		return
	current_tier = new_tier
	_apply_tier_side_effects(false)
	budget_tier_changed.emit(int(current_tier), get_budget_tier_name())

func _apply_tier_side_effects(force: bool) -> void:
	_apply_shadow_distance()
	var target_scale: float = get_target_scale_3d()
	if not force and is_equal_approx(target_scale, _last_applied_scale):
		return
	_last_applied_scale = target_scale
	if is_inside_tree():
		var vp: Viewport = get_viewport()
		if vp != null and not DisplayServer.get_name().to_lower().contains("headless"):
			vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			vp.scaling_3d_scale = target_scale

func _apply_shadow_distance() -> void:
	var target_dist: float = float(TIER_PROFILES[current_tier]["dir_shadow_max_dist"])
	if is_equal_approx(target_dist, _last_applied_shadow_dist):
		return
	_last_applied_shadow_dist = target_dist
	if day_night_ref and is_instance_valid(day_night_ref):
		var sun = day_night_ref.get("sun_light")
		if sun is DirectionalLight3D:
			(sun as DirectionalLight3D).directional_shadow_max_distance = target_dist

func _process(delta: float) -> void:
	total_monitored_frames += 1

	# Skip initial engine boot/warmup frames (scene startup, shader warmup & synchronous planet regen)
	if total_monitored_frames <= 3 or _warmup_remaining > 0.0:
		_warmup_remaining = maxf(0.0, _warmup_remaining - delta)
		return

	var dt_ms: float = clampf(delta * 1000.0, 1.0, 200.0)
	_frame_window[_window_cursor] = dt_ms
	_window_cursor = (_window_cursor + 1) % WINDOW_SIZE
	_window_filled = mini(_window_filled + 1, WINDOW_SIZE)

	var sum_ms: float = 0.0
	for i in range(_window_filled):
		var v: float = _frame_window[i]
		sum_ms += v
		_sorted_scratch[i] = v
	rolling_avg_ms = sum_ms / float(maxi(1, _window_filled))

	_eval_accum += delta
	if _eval_accum >= EVAL_INTERVAL_SEC and _window_filled >= 8:
		var slice_n: int = _window_filled
		# Insertion sort small 30-element window (zero allocations)
		for i in range(1, slice_n):
			var key: float = _sorted_scratch[i]
			var j: int = i - 1
			while j >= 0 and _sorted_scratch[j] > key:
				_sorted_scratch[j + 1] = _sorted_scratch[j]
				j -= 1
			_sorted_scratch[j + 1] = key
		var p95_idx: int = clampi(int(floor(float(slice_n - 1) * 0.95)), 0, slice_n - 1)
		rolling_p95_ms = _sorted_scratch[p95_idx]
		var step_dt: float = _eval_accum
		_eval_accum = 0.0
		var cpu_work_ms: float = (Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
		evaluate_budget_step(rolling_avg_ms, rolling_p95_ms, step_dt, cpu_work_ms)

	if delta > 0.025:
		spike_count += 1
		var current_time_msec: float = float(Time.get_ticks_msec()) * 0.001
		if (current_time_msec - last_warning_time) >= warning_cooldown:
			last_warning_time = current_time_msec
			var timestamp: String = Time.get_time_string_from_system()
			var fps: float = Performance.get_monitor(Performance.TIME_FPS)
			var time_proc: float = Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
			var time_phys: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
			var node_count: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))

			var pos_str: String = "N/A"
			if target_vehicle and is_instance_valid(target_vehicle):
				var p: Vector3 = target_vehicle.global_position
				pos_str = "(%.1f, %.1f, %.1f)" % [p.x, p.y, p.z]

			print("[PERF WARNING @ %s] Frame Spike: %.1f ms (< 40 FPS) | Tier: %s | FPS: %.0f | Process: %.2f ms | Physics: %.2f ms | Nodes: %d | Pos: %s | Total Spikes: %d" % [
				timestamp, delta * 1000.0, get_budget_tier_name(), fps, time_proc, time_phys, node_count, pos_str, spike_count
			])
