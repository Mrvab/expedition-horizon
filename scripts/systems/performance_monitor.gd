class_name PerformanceMonitor
extends Node

## PerformanceMonitor
## Lightweight real-time frame telemetry hook.
## Monitors process frame delta and warns whenever a frame exceeds 25ms (> 0.025s, drop below 40 FPS).
## Reports TIME_FPS, TIME_PROCESS, TIME_PHYSICS_PROCESS, and OBJECT_NODE_COUNT with exact timestamp and position.

var target_vehicle: Node3D = null
var spike_count: int = 0
var total_monitored_frames: int = 0
var last_warning_time: float = -1.0
var warning_cooldown: float = 0.1 # Throttle continuous spam to at most 1 warning per 100ms

func set_target_vehicle(v: Node3D) -> void:
	target_vehicle = v

func _process(delta: float) -> void:
	total_monitored_frames += 1

	# Skip initial engine boot/warmup frames (scene startup & shader warmup)
	if total_monitored_frames <= 2:
		return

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
