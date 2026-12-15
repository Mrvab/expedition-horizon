class_name PerformanceMonitor
extends Node

## PerformanceMonitor
## Lightweight real-time frame telemetry hook and Iris Xe adaptive destruction budget guard.
## Monitors rolling 30-frame delta and exposes adaptive scaling factors for
## DestructionFXPool (max RigidBody3D slots, shard burst multiplier) and
## cascading building collapse cadence so frame rate remains smooth (~60 FPS).

const WINDOW_SIZE: int = 30

var target_vehicle: Node3D = null
var spike_count: int = 0
var total_monitored_frames: int = 0
var last_warning_time: float = -1.0
var warning_cooldown: float = 0.1

var _frame_window: PackedFloat32Array = PackedFloat32Array()
var _window_cursor: int = 0
var _window_filled: int = 0
var rolling_avg_ms: float = 10.0

func _ready() -> void:
	_frame_window.resize(WINDOW_SIZE)
	_frame_window.fill(12.0)

func set_target_vehicle(v: Node3D) -> void:
	target_vehicle = v

func get_rolling_avg_ms() -> float:
	return rolling_avg_ms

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

var _warmup_remaining: float = 1.6

func reset_warmup(seconds: float = 1.6) -> void:
	_warmup_remaining = maxf(_warmup_remaining, seconds)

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
		sum_ms += _frame_window[i]
	rolling_avg_ms = sum_ms / float(maxi(1, _window_filled))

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

			print("[PERF WARNING @ %s] Frame Spike: %.1f ms (< 40 FPS) | FPS: %.0f | Process: %.2f ms | Physics: %.2f ms | Nodes: %d | Vehicle Pos: %s | Total Spikes: %d" % [
				timestamp, delta * 1000.0, fps, time_proc, time_phys, node_count, pos_str, spike_count
			])
