class_name WeaponPoseModifier
extends SkeletonModifier3D

## WeaponPoseModifier
## Applies Mixamo weapon idle, aiming, shooting, reload, and melee swing clips
## onto the Mechanic's Skeleton3D over the base AnimationPlayer locomotion, then
## enforces character-space elevation pitch, right-hand barrel alignment, palm
## finger grip poses, and 2-bone analytical left-arm IK onto each weapon's foregrip.

const PALM_ANCHOR_POS := Vector3(0.010, 0.082, 0.028)
const LEFT_PALM_POS := Vector3(-0.010, 0.082, 0.026)

# Canonical weapon basis inside RightHand palm:
# +X_gun = -Z_rh, +Y_gun = +X_rh, -Z_gun = +Y_rh -> +Z_gun = -Y_rh
static func get_palm_anchor_transform() -> Transform3D:
	var b := Basis(
		Vector3(0.0, 0.0, -1.0),
		Vector3(1.0, 0.0, 0.0),
		Vector3(0.0, -1.0, 0.0)
	).orthonormalized()
	return Transform3D(b, PALM_ANCHOR_POS)

var anim_player: AnimationPlayer = null

var _upper_mask: PackedByteArray = PackedByteArray()
var _hips_idx: int = -1
var _spine1_idx: int = -1
var _spine2_idx: int = -1
var _neck_idx: int = -1
var _r_arm_idx: int = -1
var _r_forearm_idx: int = -1
var _r_hand_idx: int = -1
var _l_arm_idx: int = -1
var _l_forearm_idx: int = -1
var _l_hand_idx: int = -1
var _r_finger_bones: Dictionary = {}
var _l_finger_bones: Dictionary = {}
var _track_cache: Dictionary = {}
var _cur_rot_buf: Dictionary = {}
var _prev_rot_buf: Dictionary = {}

var active_weapon_idle: String = ""
var target_upper_weight: float = 0.0
var target_lower_weight: float = 0.0
var upper_weight: float = 0.0
var lower_weight: float = 0.0
var aim_pitch_rad: float = 0.0
var smoothed_aim_pitch: float = 0.0

# Active weapon alignment & IK configuration
var mount_local_transform: Transform3D = Transform3D.IDENTITY
var foregrip_local_pos: Vector3 = Vector3.ZERO
var use_left_hand_ik: bool = false
var is_melee_weapon: bool = false
var finger_curl_preset: String = ""
var reload_style: String = ""
var reload_port_local_pos: Vector3 = Vector3(0.0, -0.07, -0.16)
var is_reloading_weapon: bool = false
var reload_progress: float = 0.0
var is_sprinting_relaxed: bool = false
var is_aiming_ads: bool = false
var walk_move_speed: float = 0.0
var has_aim_target_skel: bool = false
var aim_target_skel: Vector3 = Vector3.ZERO

var _ik_weight: float = 0.0
var _align_weight: float = 0.0
var _sprint_blend: float = 0.0
var _ads_blend: float = 0.0
var _reload_blend: float = 0.0
var _bob_phase: float = 0.0

var _cur_clip: String = ""
var _cur_time: float = 0.0
var _cur_speed: float = 1.0
var _cur_is_oneshot: bool = false
var _cur_end_time: float = 0.0

var _prev_clip: String = ""
var _prev_time: float = 0.0
var _blend_elapsed: float = 0.0
var _blend_duration: float = 0.0
var preferred_process_mode: Skeleton3D.ModifierCallbackModeProcess = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_PHYSICS

func setup(sk: Skeleton3D, ap: AnimationPlayer) -> void:
	anim_player = ap
	if sk:
		sk.modifier_callback_mode_process = preferred_process_mode
	_build_bone_masks(sk)
	_track_cache.clear()

func _skeleton_changed(_old_skeleton: Skeleton3D, new_skeleton: Skeleton3D) -> void:
	if new_skeleton:
		new_skeleton.modifier_callback_mode_process = preferred_process_mode
		_build_bone_masks(new_skeleton)
		_track_cache.clear()

func _build_bone_masks(sk: Skeleton3D) -> void:
	if not sk:
		return
	var count: int = sk.get_bone_count()
	_upper_mask.resize(count)
	_hips_idx = -1
	_spine1_idx = -1
	_spine2_idx = -1
	_neck_idx = sk.find_bone("mixamorig_Neck")
	_r_arm_idx = sk.find_bone("mixamorig_RightArm")
	_r_forearm_idx = sk.find_bone("mixamorig_RightForeArm")
	_r_hand_idx = sk.find_bone("mixamorig_RightHand")
	_l_arm_idx = sk.find_bone("mixamorig_LeftArm")
	_l_forearm_idx = sk.find_bone("mixamorig_LeftForeArm")
	_l_hand_idx = sk.find_bone("mixamorig_LeftHand")

	_r_finger_bones.clear()
	_l_finger_bones.clear()
	for fname in [
		"Thumb1", "Thumb2", "Thumb3",
		"Index1", "Index2", "Index3",
		"Middle1", "Middle2", "Middle3",
		"Ring1", "Ring2", "Ring3",
		"Pinky1", "Pinky2", "Pinky3"
	]:
		var ri: int = sk.find_bone("mixamorig_RightHand" + fname)
		if ri >= 0:
			_r_finger_bones[fname] = ri
		var li: int = sk.find_bone("mixamorig_LeftHand" + fname)
		if li >= 0:
			_l_finger_bones[fname] = li

	for i in range(count):
		var bname: String = sk.get_bone_name(i).to_lower()
		if bname.ends_with("hips"):
			_hips_idx = i
			_upper_mask[i] = 0
		elif "upleg" in bname or bname.ends_with("leg") or "foot" in bname or "toe" in bname:
			_upper_mask[i] = 0
		else:
			_upper_mask[i] = 1
			if bname.ends_with("spine1"):
				_spine1_idx = i
			elif bname.ends_with("spine2"):
				_spine2_idx = i

func set_weapon_alignment_config(
	p_mount_xform: Transform3D,
	p_foregrip_pos: Vector3,
	p_use_ik: bool,
	p_is_melee: bool,
	p_finger_preset: String,
	p_reload_style: String = "",
	p_reload_port_pos: Vector3 = Vector3(0.0, -0.07, -0.16)
) -> void:
	mount_local_transform = p_mount_xform
	foregrip_local_pos = p_foregrip_pos
	use_left_hand_ik = p_use_ik
	is_melee_weapon = p_is_melee
	finger_curl_preset = p_finger_preset
	reload_style = p_reload_style
	reload_port_local_pos = p_reload_port_pos

func set_weapon_idle(clip_name: String, blend_sec: float = 0.14, force_interrupt: bool = false) -> void:
	if active_weapon_idle == clip_name and not force_interrupt:
		return
	active_weapon_idle = clip_name
	if force_interrupt or not _cur_is_oneshot:
		_switch_clip(clip_name, false, 1.0, blend_sec, false)

func play_oneshot(clip_name: String, speed: float = 1.0, blend_in: float = 0.04, max_dur: float = -1.0) -> void:
	if clip_name == "" or not anim_player or not anim_player.has_animation(clip_name):
		return
	var anim: Animation = anim_player.get_animation(clip_name)
	if not anim:
		return
	_switch_clip(clip_name, true, speed, blend_in, true)
	_cur_end_time = anim.length if max_dur <= 0.0 else minf(anim.length, max_dur * speed)

func clear_weapon(blend_sec: float = 0.15) -> void:
	active_weapon_idle = ""
	target_upper_weight = 0.0
	target_lower_weight = 0.0
	use_left_hand_ik = false
	finger_curl_preset = ""
	_cur_is_oneshot = false
	if blend_sec <= 0.01:
		upper_weight = 0.0
		lower_weight = 0.0
		_ik_weight = 0.0
		_align_weight = 0.0
		_cur_clip = ""

func is_playing_oneshot() -> bool:
	return _cur_is_oneshot

func get_active_clip_name() -> String:
	return _cur_clip

func _switch_clip(clip_name: String, is_oneshot: bool, speed: float, blend_sec: float, restart: bool) -> void:
	if not restart and _cur_clip == clip_name and _cur_is_oneshot == is_oneshot:
		_cur_speed = speed
		return
	if _cur_clip != "" and blend_sec > 0.005:
		_prev_clip = _cur_clip
		_prev_time = _cur_time
		_blend_elapsed = 0.0
		_blend_duration = blend_sec
	else:
		_prev_clip = ""
		_blend_duration = 0.0
	_cur_clip = clip_name
	_cur_time = 0.0
	_cur_speed = speed
	_cur_is_oneshot = is_oneshot
	_cur_end_time = 0.0
	if _cur_clip != "" and anim_player and anim_player.has_animation(_cur_clip):
		var anim: Animation = anim_player.get_animation(_cur_clip)
		if anim:
			_cur_end_time = anim.length

func _get_tracks(sk: Skeleton3D, clip_name: String) -> Array:
	if _track_cache.has(clip_name):
		return _track_cache[clip_name]
	var entries: Array = []
	if not anim_player or not anim_player.has_animation(clip_name):
		_track_cache[clip_name] = entries
		return entries
	var anim: Animation = anim_player.get_animation(clip_name)
	if not anim:
		_track_cache[clip_name] = entries
		return entries
	for ti in range(anim.get_track_count()):
		var ttype: int = anim.track_get_type(ti)
		if ttype != Animation.TYPE_ROTATION_3D:
			continue
		var tpath: NodePath = anim.track_get_path(ti)
		if tpath.get_subname_count() < 1:
			continue
		var bone_name: String = tpath.get_subname(0)
		var b_idx: int = sk.find_bone(bone_name)
		if b_idx >= 0:
			entries.append({
				"track_idx": ti,
				"bone_idx": b_idx,
				"is_upper": _upper_mask[b_idx] == 1 if b_idx < _upper_mask.size() else true,
			})
	_track_cache[clip_name] = entries
	return entries

func _sample_clip_rotations(sk: Skeleton3D, clip_name: String, t: float, out: Dictionary) -> Dictionary:
	out.clear()
	if clip_name == "" or not anim_player or not anim_player.has_animation(clip_name):
		return out
	var anim: Animation = anim_player.get_animation(clip_name)
	if not anim:
		return out
	var sample_t: float = clampf(t, 0.0, maxf(anim.length, 0.001))
	var entries: Array = _get_tracks(sk, clip_name)
	for entry in entries:
		var q: Quaternion = anim.rotation_track_interpolate(entry["track_idx"], sample_t)
		out[entry["bone_idx"]] = q.normalized()
	return out

func _rotate_bone_around_skel_axis(sk: Skeleton3D, b_idx: int, axis_skel: Vector3, angle_rad: float) -> void:
	if b_idx < 0 or absf(angle_rad) < 1e-5 or axis_skel.length_squared() < 1e-6:
		return
	var b_global: Basis = sk.get_bone_global_pose(b_idx).basis
	var axis_local: Vector3 = (b_global.inverse() * axis_skel).normalized()
	if axis_local.is_zero_approx():
		return
	var q_cur: Quaternion = sk.get_bone_pose_rotation(b_idx)
	sk.set_bone_pose_rotation(b_idx, (q_cur * Quaternion(axis_local, angle_rad)).normalized())

func _shortest_arc_quat(from_dir: Vector3, to_dir: Vector3, fallback_axis: Vector3 = Vector3.UP) -> Quaternion:
	var f: Vector3 = from_dir.normalized()
	var t: Vector3 = to_dir.normalized()
	var dot_ft: float = clampf(f.dot(t), -1.0, 1.0)
	if dot_ft > 0.9999:
		return Quaternion.IDENTITY
	if dot_ft < -0.9995:
		var ax: Vector3 = f.cross(fallback_axis)
		if ax.length_squared() < 1e-5:
			ax = f.cross(Vector3.RIGHT)
		return Quaternion(ax.normalized(), PI)
	var axis: Vector3 = f.cross(t)
	var s: float = sqrt((1.0 + dot_ft) * 2.0)
	var inv_s: float = 1.0 / maxf(s, 1e-6)
	return Quaternion(axis.x * inv_s, axis.y * inv_s, axis.z * inv_s, s * 0.5).normalized()

func _process_modification_with_delta(delta: float) -> void:
	if upper_weight <= 0.002 and target_upper_weight <= 0.002 and lower_weight <= 0.002 and target_lower_weight <= 0.002:
		return
	var sk: Skeleton3D = get_skeleton()
	if not sk or not anim_player:
		return
	if _upper_mask.size() != sk.get_bone_count():
		_build_bone_masks(sk)

	var dt: float = maxf(delta, 0.0)
	upper_weight = move_toward(upper_weight, target_upper_weight, 10.5 * dt)
	lower_weight = move_toward(lower_weight, target_lower_weight, 9.0 * dt)
	smoothed_aim_pitch = lerpf(smoothed_aim_pitch, aim_pitch_rad, 1.0 - exp(-16.0 * dt))
	_sprint_blend = move_toward(_sprint_blend, 1.0 if (is_sprinting_relaxed and not is_reloading_weapon) else 0.0, 7.5 * dt)
	_ads_blend = move_toward(_ads_blend, 1.0 if (is_aiming_ads and not is_sprinting_relaxed and not is_reloading_weapon and not is_melee_weapon) else 0.0, 9.5 * dt)
	_reload_blend = move_toward(_reload_blend, 1.0 if is_reloading_weapon else 0.0, 12.0 * dt)

	var want_firearm_align: bool = (
		not is_melee_weapon
		and not (is_sprinting_relaxed and not is_reloading_weapon)
		and upper_weight > 0.45
		and active_weapon_idle != ""
	)
	var want_ik: bool = want_firearm_align and (use_left_hand_ik or _reload_blend > 0.05)
	var target_align_w: float = (0.94 if _reload_blend > 0.05 else (0.50 if _cur_is_oneshot else 0.92)) if want_firearm_align else 0.0
	_align_weight = move_toward(_align_weight, target_align_w, 12.0 * dt)
	_ik_weight = move_toward(_ik_weight, 1.0 if want_ik else 0.0, 12.0 * dt)

	if walk_move_speed > 0.25 and upper_weight > 0.15:
		_bob_phase += dt * clampf(walk_move_speed * 1.45, 3.0, 12.0)
	else:
		_bob_phase = lerpf(_bob_phase, 0.0, 1.0 - exp(-4.0 * dt))

	if _cur_clip == "" and active_weapon_idle != "":
		_switch_clip(active_weapon_idle, false, 1.0, 0.12, false)

	if _cur_clip != "" and anim_player.has_animation(_cur_clip):
		var anim: Animation = anim_player.get_animation(_cur_clip)
		if anim and anim.length > 0.001:
			_cur_time += dt * _cur_speed
			if _cur_is_oneshot:
				var end_t: float = _cur_end_time if _cur_end_time > 0.01 else anim.length
				if _cur_time >= end_t:
					if active_weapon_idle != "":
						_switch_clip(active_weapon_idle, false, 1.0, 0.12, false)
					else:
						_cur_is_oneshot = false
						_cur_clip = ""
			else:
				_cur_time = fmod(_cur_time, anim.length)

	if _prev_clip != "" and _blend_duration > 0.001:
		_prev_time += dt
		_blend_elapsed += dt
		if _blend_elapsed >= _blend_duration:
			_prev_clip = ""
			_blend_duration = 0.0

	if upper_weight <= 0.002 and lower_weight <= 0.002:
		return
	if _cur_clip == "":
		return

	var cur_rots: Dictionary = _sample_clip_rotations(sk, _cur_clip, _cur_time, _cur_rot_buf)
	if cur_rots.is_empty():
		return

	_prev_rot_buf.clear()
	var prev_rots: Dictionary = _prev_rot_buf
	var cross_alpha: float = 1.0
	if _prev_clip != "" and _blend_duration > 0.001:
		prev_rots = _sample_clip_rotations(sk, _prev_clip, _prev_time, _prev_rot_buf)
		cross_alpha = clampf(_blend_elapsed / _blend_duration, 0.0, 1.0)

	for b_idx_var in cur_rots.keys():
		var b_idx: int = int(b_idx_var)
		var is_upper: bool = (_upper_mask[b_idx] == 1) if b_idx < _upper_mask.size() else true
		var w: float = upper_weight if is_upper else lower_weight
		if b_idx == _hips_idx:
			w *= 0.65
		if w <= 0.002:
			continue
		var target_q: Quaternion = cur_rots[b_idx]
		if cross_alpha < 0.999 and prev_rots.has(b_idx):
			var prev_q: Quaternion = prev_rots[b_idx]
			target_q = prev_q.slerp(target_q, cross_alpha)
		var base_q: Quaternion = sk.get_bone_pose_rotation(b_idx)
		sk.set_bone_pose_rotation(b_idx, base_q.slerp(target_q, w))

	# 1. Character-space Spine1 & Spine2 elevation pitch (eliminates sideways roll under torso yaw twist)
	var bob_pitch: float = sin(_bob_phase * 2.0) * 0.014 * clampf(walk_move_speed / 2.2, 0.0, 1.0) * (1.0 - (0.65 if is_aiming_ads else 0.0))
	var pitch_eff: float = clampf(smoothed_aim_pitch, -0.58, 0.64) * upper_weight + bob_pitch
	if absf(pitch_eff) > 0.003 and upper_weight > 0.15:
		_rotate_bone_around_skel_axis(sk, _spine1_idx, Vector3.RIGHT, pitch_eff * 0.38)
		_rotate_bone_around_skel_axis(sk, _spine2_idx, Vector3.RIGHT, pitch_eff * 0.62)

	# 1b. Pistol ready square-up & ADS cheek-weld lift (places gun sights beside right shoulder/eye corridor)
	if not is_melee_weapon and not is_sprinting_relaxed and upper_weight > 0.2:
		var ready_w: float = upper_weight * (1.0 - _reload_blend * 0.65)
		if finger_curl_preset == "pistol" and ready_w > 0.02:
			_rotate_bone_around_skel_axis(sk, _spine2_idx, Vector3.UP, -0.20 * ready_w)
			if _neck_idx >= 0:
				_rotate_bone_around_skel_axis(sk, _neck_idx, Vector3.UP, 0.20 * ready_w)
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.UP, -0.16 * ready_w)
		if _ads_blend > 0.01 and not is_reloading_weapon and (finger_curl_preset == "pistol" or finger_curl_preset == "rifle"):
			_rotate_bone_around_skel_axis(sk, _spine1_idx, Vector3.UP, -0.10 * _ads_blend)
			_rotate_bone_around_skel_axis(sk, _spine2_idx, Vector3.UP, -0.14 * _ads_blend)
			if _neck_idx >= 0:
				_rotate_bone_around_skel_axis(sk, _neck_idx, Vector3.UP, 0.22 * _ads_blend)
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.RIGHT, 0.16 * _ads_blend)
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.UP, -0.16 * _ads_blend)

	# 1c. Controlled reload shoulder/arm positioning (keeps gun clear of head, chest, and neck)
	if _reload_blend > 0.01 and not is_melee_weapon and upper_weight > 0.2:
		_apply_reload_arm_posture(sk, _reload_blend * upper_weight)

	# 2. Sprint low-ready tuck (relaxes firearm slightly down/across chest while sprinting)
	if _sprint_blend > 0.01 and not is_melee_weapon and upper_weight > 0.2:
		_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.RIGHT, -0.34 * _sprint_blend)
		_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.UP, 0.24 * _sprint_blend)
		if _l_arm_idx >= 0:
			_rotate_bone_around_skel_axis(sk, _l_arm_idx, Vector3.RIGHT, -0.25 * _sprint_blend)

	# 3. Right-hand wrist barrel-to-target / reload-cant alignment (keeps weapon sights upright & barrel clear)
	if _align_weight > 0.01 and _r_hand_idx >= 0:
		_align_right_hand_to_aim(sk, _align_weight)

	# 4. Left-hand analytical 2-bone IK onto weapon foregrip or reload magazine/shell/rocket path
	if _ik_weight > 0.01 and _r_hand_idx >= 0 and _l_arm_idx >= 0 and _l_forearm_idx >= 0 and _l_hand_idx >= 0:
		_solve_left_arm_foregrip_ik(sk, _ik_weight)

	# 5. Clean palmar finger grip curl around the handle & foregrip
	if upper_weight > 0.35 and finger_curl_preset != "":
		_apply_finger_grip_poses(sk, upper_weight)

func _reload_bell_env() -> float:
	var p: float = clampf(reload_progress, 0.0, 1.0)
	return sin(PI * p)

func _apply_reload_arm_posture(sk: Skeleton3D, weight: float) -> void:
	var env: float = _reload_bell_env() * clampf(weight, 0.0, 1.0)
	if env < 0.005:
		return
	match reload_style:
		"pistol":
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.RIGHT, -0.10 * env)
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.UP, 0.14 * env)
		"rpg":
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.RIGHT, -0.30 * env)
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.UP, 0.10 * env)
		"shotgun":
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.RIGHT, -0.10 * env)
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.UP, 0.12 * env)
		_:
			# Rifle / Sniper
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.RIGHT, -0.12 * env)
			_rotate_bone_around_skel_axis(sk, _r_arm_idx, Vector3.UP, 0.12 * env)

func _compute_reload_left_target(sk: Skeleton3D, mount_global: Transform3D, foregrip_world: Vector3) -> Dictionary:
	var p: float = clampf(reload_progress, 0.0, 1.0)
	var hips_pos: Vector3 = sk.get_bone_global_pose(_hips_idx).origin if _hips_idx >= 0 else Vector3(0.0, 0.90, 0.0)
	var pouch_pos: Vector3 = hips_pos + Vector3(-0.22, -0.02, -0.05)
	var port_pos: Vector3 = mount_global * reload_port_local_pos
	var mb: Basis = mount_global.basis.orthonormalized()

	var target_pos: Vector3 = foregrip_world
	var port_blend: float = 0.0
	var pouch_blend: float = 0.0

	match reload_style:
		"rpg":
			var muzzle_entry: Vector3 = mount_global * (reload_port_local_pos + Vector3(0.0, 0.01, -0.22))
			pouch_pos = hips_pos + Vector3(-0.24, 0.04, -0.06)
			if p < 0.22:
				var u: float = smoothstep(0.0, 0.22, p)
				target_pos = foregrip_world.lerp(pouch_pos, u)
				pouch_blend = u
			elif p < 0.52:
				var u: float = smoothstep(0.22, 0.52, p)
				target_pos = pouch_pos.lerp(muzzle_entry, u)
				pouch_blend = 1.0 - u
				port_blend = u
			elif p < 0.74:
				var u: float = smoothstep(0.52, 0.74, p)
				target_pos = muzzle_entry.lerp(port_pos, u)
				port_blend = 1.0
			else:
				var u: float = smoothstep(0.74, 1.0, p)
				target_pos = port_pos.lerp(foregrip_world, u)
				port_blend = 1.0 - u
		"shotgun":
			var pump_rack: Vector3 = mount_global * (foregrip_local_pos + Vector3(0.0, 0.0, 0.07))
			var dip_pos: Vector3 = port_pos.lerp(pouch_pos, 0.45)
			if p < 0.20:
				var u: float = smoothstep(0.0, 0.20, p)
				target_pos = foregrip_world.lerp(pouch_pos, u)
				pouch_blend = u
			elif p < 0.38:
				var u: float = smoothstep(0.20, 0.38, p)
				target_pos = pouch_pos.lerp(port_pos, u)
				pouch_blend = 1.0 - u
				port_blend = u
			elif p < 0.52:
				var u: float = smoothstep(0.38, 0.52, p)
				target_pos = port_pos.lerp(dip_pos, u)
				port_blend = 1.0 - 0.35 * u
			elif p < 0.68:
				var u: float = smoothstep(0.52, 0.68, p)
				target_pos = dip_pos.lerp(port_pos, u)
				port_blend = 0.65 + 0.35 * u
			elif p < 0.84:
				var u: float = smoothstep(0.68, 0.84, p)
				var rack_t: float = sin(u * PI)
				target_pos = port_pos.lerp(foregrip_world, minf(1.0, u * 1.4)).lerp(pump_rack, rack_t * 0.7)
				port_blend = 1.0 - u
			else:
				var u: float = smoothstep(0.84, 1.0, p)
				target_pos = foregrip_world.lerp(foregrip_world, u)
				port_blend = 0.0
		_:
			# Pistol, Rifle, Sniper: drop to belt pouch -> insert mag at port -> tap/rack -> return to foregrip
			var rack_pos: Vector3 = mount_global * (
				Vector3(-0.02, 0.02, -0.02) if reload_style == "pistol"
				else (reload_port_local_pos + Vector3(-0.04, 0.03, -0.02))
			)
			if p < 0.24:
				var u: float = smoothstep(0.0, 0.24, p)
				target_pos = foregrip_world.lerp(pouch_pos, u)
				pouch_blend = u
			elif p < 0.54:
				var u: float = smoothstep(0.24, 0.54, p)
				target_pos = pouch_pos.lerp(port_pos, u)
				pouch_blend = 1.0 - u
				port_blend = u
			elif p < 0.64:
				var u: float = smoothstep(0.54, 0.64, p)
				target_pos = port_pos + mb.y * (sin(u * PI) * 0.022)
				port_blend = 1.0
			elif p < 0.82:
				var u: float = smoothstep(0.64, 0.82, p)
				target_pos = port_pos.lerp(rack_pos, sin(u * PI * 0.85))
				port_blend = 1.0 - u * 0.6
			else:
				var u: float = smoothstep(0.82, 1.0, p)
				target_pos = rack_pos.lerp(foregrip_world, u)
				port_blend = 0.4 * (1.0 - u)

	return {
		"pos": target_pos,
		"pouch_blend": clampf(pouch_blend, 0.0, 1.0),
		"port_blend": clampf(port_blend, 0.0, 1.0),
	}

func _align_right_hand_to_aim(sk: Skeleton3D, weight: float) -> void:
	var rh_global: Transform3D = sk.get_bone_global_pose(_r_hand_idx)
	var palm_xform: Transform3D = get_palm_anchor_transform() * mount_local_transform
	var mount_global: Transform3D = rh_global * palm_xform
	var cur_mount_b: Basis = mount_global.basis.orthonormalized()

	var base_aim_dir := Vector3(0.0, sin(smoothed_aim_pitch), -cos(smoothed_aim_pitch)).normalized()
	var target_fwd: Vector3 = base_aim_dir
	var target_up: Vector3 = Vector3.UP

	if _reload_blend > 0.01:
		var env: float = _reload_bell_env() * _reload_blend
		var p: float = clampf(reload_progress, 0.0, 1.0)
		var mag_seat_kick: float = exp(-pow((p - 0.58) / 0.06, 2.0)) * 0.045
		var yaw_ang: float = 0.0
		var pitch_ang: float = 0.0
		var roll_ang: float = 0.0
		match reload_style:
			"pistol":
				yaw_ang = 0.24 * env
				pitch_ang = 0.14 * env + mag_seat_kick
				roll_ang = -0.26 * env
			"shotgun":
				yaw_ang = 0.26 * env
				pitch_ang = 0.10 * env
				roll_ang = -0.42 * env
			"rpg":
				yaw_ang = 0.22 * env
				pitch_ang = -0.28 * env
				roll_ang = -0.12 * env
			_:
				yaw_ang = 0.30 * env
				pitch_ang = -0.14 * env + mag_seat_kick
				roll_ang = 0.34 * env
		var reload_fwd := Vector3(-sin(yaw_ang) * cos(pitch_ang), sin(pitch_ang), -cos(yaw_ang) * cos(pitch_ang)).normalized()
		target_fwd = target_fwd.slerp(reload_fwd, _reload_blend).normalized()
		var roll_b := Basis(target_fwd, roll_ang)
		target_up = (roll_b * Vector3.UP).normalized()
	elif has_aim_target_skel:
		var delta_t: Vector3 = aim_target_skel - mount_global.origin
		if delta_t.length_squared() > 0.64:
			var raw_dir: Vector3 = delta_t.normalized()
			var ang: float = base_aim_dir.angle_to(raw_dir)
			var max_conv: float = deg_to_rad(18.0)
			if ang > max_conv and ang > 0.001:
				target_fwd = base_aim_dir.slerp(raw_dir, max_conv / ang).normalized()
			else:
				target_fwd = raw_dir

	var desired_mount_b: Basis = Basis.looking_at(target_fwd, target_up).orthonormalized()
	var q_cur: Quaternion = cur_mount_b.get_rotation_quaternion()
	var q_des: Quaternion = desired_mount_b.get_rotation_quaternion()
	var q_delta: Quaternion = q_des * q_cur.inverse()
	if q_delta.w < 0.0:
		q_delta = -q_delta

	var rot_angle: float = q_delta.get_angle()
	if rot_angle > 0.0005:
		var clamped_angle: float = minf(rot_angle, deg_to_rad(44.0)) * clampf(weight, 0.0, 1.0)
		var rot_axis: Vector3 = q_delta.get_axis()
		_rotate_bone_around_skel_axis(sk, _r_hand_idx, rot_axis, clamped_angle)

func _solve_left_arm_foregrip_ik(sk: Skeleton3D, weight: float) -> void:
	var rh_global: Transform3D = sk.get_bone_global_pose(_r_hand_idx)
	var palm_xform: Transform3D = get_palm_anchor_transform() * mount_local_transform
	var mount_global: Transform3D = rh_global * palm_xform
	var foregrip_world: Vector3 = mount_global * foregrip_local_pos
	var mb: Basis = mount_global.basis.orthonormalized()

	var ik_target_world: Vector3 = foregrip_world
	var pouch_blend: float = 0.0
	var port_blend: float = 0.0
	if _reload_blend > 0.01:
		var rel_info: Dictionary = _compute_reload_left_target(sk, mount_global, foregrip_world)
		ik_target_world = foregrip_world.lerp(rel_info["pos"], _reload_blend)
		pouch_blend = float(rel_info["pouch_blend"]) * _reload_blend
		port_blend = float(rel_info["port_blend"]) * _reload_blend

	# Desired LeftHand palm orientation in skeleton space based on weapon grip style:
	# LeftHand local: +Y = wrist->knuckles, +Z = palm interior, -X = thumb
	var z_lh: Vector3
	var y_lh: Vector3
	match finger_curl_preset:
		"rpg":
			# Thumb (-X) points UP (+Y); palm (+Z) presses left side of foregrip facing right-back
			z_lh = (mb * Vector3(0.92, 0.08, 0.38)).normalized()
			y_lh = (mb * Vector3(0.38, -0.12, -0.91)).normalized()
		"pistol":
			z_lh = (mb * Vector3(0.84, 0.50, 0.18)).normalized()
			y_lh = (mb * Vector3(0.40, -0.38, -0.83)).normalized()
		_:
			# Rifle / Shotgun / Sniper: left palm cradles bottom-left of handguard/pump
			z_lh = (mb * Vector3(0.48, 0.87, 0.05)).normalized()
			y_lh = (mb * Vector3(0.68, -0.42, -0.60)).normalized()

	if port_blend > 0.01:
		var z_port: Vector3 = (mb * Vector3(0.55, 0.72, 0.42)).normalized()
		var y_port: Vector3 = (mb * Vector3(0.58, -0.35, -0.73)).normalized()
		if reload_style == "rpg":
			z_port = (mb * Vector3(0.76, 0.56, 0.32)).normalized()
			y_port = (mb * Vector3(0.46, -0.20, -0.86)).normalized()
		z_lh = z_lh.lerp(z_port, port_blend).normalized()
		y_lh = y_lh.lerp(y_port, port_blend).normalized()
	if pouch_blend > 0.01:
		z_lh = z_lh.lerp(Vector3(0.85, 0.20, -0.48).normalized(), pouch_blend).normalized()
		y_lh = y_lh.lerp(Vector3(0.15, -0.94, -0.30).normalized(), pouch_blend).normalized()

	var x_lh: Vector3 = y_lh.cross(z_lh).normalized()
	if x_lh.is_zero_approx():
		return
	y_lh = z_lh.cross(x_lh).normalized()
	var target_lh_b := Basis(x_lh, y_lh, z_lh).orthonormalized()
	var target_wrist: Vector3 = ik_target_world - target_lh_b * LEFT_PALM_POS

	var p_s: Vector3 = sk.get_bone_global_pose(_l_arm_idx).origin
	var p_e: Vector3 = sk.get_bone_global_pose(_l_forearm_idx).origin
	var p_w: Vector3 = sk.get_bone_global_pose(_l_hand_idx).origin
	var l1: float = maxf(p_s.distance_to(p_e), 0.10)
	var l2: float = maxf(p_e.distance_to(p_w), 0.10)

	var eff_target: Vector3 = p_w.lerp(target_wrist, clampf(weight, 0.0, 1.0))
	var to_t: Vector3 = eff_target - p_s
	var raw_d: float = to_t.length()
	if raw_d < 0.04:
		return
	var d: float = clampf(raw_d, absf(l1 - l2) + 0.02, (l1 + l2) * 0.992)
	var dir_sw: Vector3 = to_t / raw_d

	var pole := Vector3(-0.56, -0.80, 0.24).normalized()
	var bend_dir: Vector3 = pole - dir_sw * pole.dot(dir_sw)
	if bend_dir.length_squared() < 1e-4:
		bend_dir = Vector3.DOWN.slide(dir_sw)
	bend_dir = bend_dir.normalized()

	var cos_a: float = clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var sin_a: float = sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var target_elbow: Vector3 = p_s + (dir_sw * cos_a + bend_dir * sin_a) * l1

	# 1. Swing LeftArm toward target_elbow
	var cur_u: Vector3 = (p_e - p_s).normalized()
	var tgt_u: Vector3 = (target_elbow - p_s).normalized()
	var q_arm: Quaternion = _shortest_arc_quat(cur_u, tgt_u, Vector3.FORWARD)
	var arm_ang: float = q_arm.get_angle()
	if arm_ang > 0.0005:
		_rotate_bone_around_skel_axis(sk, _l_arm_idx, q_arm.get_axis(), arm_ang)

	# 2. Swing LeftForeArm toward eff_target using updated pose
	var p_e2: Vector3 = sk.get_bone_global_pose(_l_forearm_idx).origin
	var p_w2: Vector3 = sk.get_bone_global_pose(_l_hand_idx).origin
	var cur_f: Vector3 = (p_w2 - p_e2).normalized()
	var tgt_f: Vector3 = (eff_target - p_e2).normalized()
	var q_fore: Quaternion = _shortest_arc_quat(cur_f, tgt_f, Vector3.UP)
	var fore_ang: float = q_fore.get_angle()
	if fore_ang > 0.0005:
		_rotate_bone_around_skel_axis(sk, _l_forearm_idx, q_fore.get_axis(), fore_ang)

	# 3. Orient LeftHand onto target_lh_b
	var cur_lh_b: Basis = sk.get_bone_global_pose(_l_hand_idx).basis.orthonormalized()
	var q_cur_lh: Quaternion = cur_lh_b.get_rotation_quaternion()
	var q_des_lh: Quaternion = target_lh_b.get_rotation_quaternion()
	var q_lh_delta: Quaternion = q_des_lh * q_cur_lh.inverse()
	if q_lh_delta.w < 0.0:
		q_lh_delta = -q_lh_delta
	var lh_ang: float = q_lh_delta.get_angle()
	if lh_ang > 0.0005:
		_rotate_bone_around_skel_axis(sk, _l_hand_idx, q_lh_delta.get_axis(), lh_ang * clampf(weight, 0.0, 1.0))

func _apply_finger_grip_poses(sk: Skeleton3D, weight: float) -> void:
	var w: float = clampf(weight, 0.0, 1.0)
	var r_idx_1: float = 0.34
	var r_idx_2: float = 0.55
	var r_grip_1: float = 0.78
	var r_grip_2: float = 1.15
	var r_thumb: float = 0.35

	if finger_curl_preset == "axe":
		r_idx_1 = 0.72
		r_idx_2 = 1.08
		r_grip_1 = 0.85
		r_grip_2 = 1.22
		r_thumb = 0.48
	elif finger_curl_preset == "pistol":
		r_idx_1 = 0.32
		r_idx_2 = 0.50
		r_grip_1 = 0.82
		r_grip_2 = 1.18

	_set_finger_target_curl(sk, _r_finger_bones, "Index1", r_idx_1, w)
	_set_finger_target_curl(sk, _r_finger_bones, "Index2", r_idx_2, w)
	for fn in ["Middle1", "Ring1", "Pinky1"]:
		_set_finger_target_curl(sk, _r_finger_bones, fn, r_grip_1, w)
	for fn in ["Middle2", "Ring2", "Pinky2"]:
		_set_finger_target_curl(sk, _r_finger_bones, fn, r_grip_2, w)
	_set_finger_target_curl(sk, _r_finger_bones, "Thumb2", r_thumb, w)

	if _ik_weight > 0.15:
		var lw: float = w * _ik_weight
		var l_c1: float = 0.52 if finger_curl_preset == "rifle" else (0.76 if finger_curl_preset == "rpg" else 0.65)
		var l_c2: float = 0.72 if finger_curl_preset == "rifle" else (1.05 if finger_curl_preset == "rpg" else 0.88)
		var l_tb: float = 0.30
		if _reload_blend > 0.05:
			l_c1 = lerpf(l_c1, 0.82, _reload_blend)
			l_c2 = lerpf(l_c2, 1.10, _reload_blend)
			l_tb = lerpf(l_tb, 0.44, _reload_blend)
		for fn in ["Index1", "Middle1", "Ring1", "Pinky1"]:
			_set_finger_target_curl(sk, _l_finger_bones, fn, l_c1, lw)
		for fn in ["Index2", "Middle2", "Ring2", "Pinky2"]:
			_set_finger_target_curl(sk, _l_finger_bones, fn, l_c2, lw)
		_set_finger_target_curl(sk, _l_finger_bones, "Thumb2", l_tb, lw)

func _set_finger_target_curl(sk: Skeleton3D, map: Dictionary, key: String, angle_x: float, weight: float) -> void:
	if not map.has(key):
		return
	var b_idx: int = int(map[key])
	var cur_q: Quaternion = sk.get_bone_pose_rotation(b_idx)
	var tgt_q := Quaternion(Vector3.RIGHT, angle_x)
	sk.set_bone_pose_rotation(b_idx, cur_q.slerp(tgt_q, weight * 0.85))
