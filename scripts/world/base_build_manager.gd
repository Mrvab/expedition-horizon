class_name BaseBuildManager
extends Node3D

## BaseBuildManager
## Manages Build Mode ([B]), hologram placement previews, doorway/window snapping
## onto EnterableBuildings, scrap economy, interactive doors/beds/workbenches,
## zombie siege/explosion damage to modules, and ZSTD disk hydration.

const BuildableModuleClass = preload("res://scripts/world/buildable_module.gd")
const EnterableBuildingClass = preload("res://scripts/world/enterable_building.gd")
const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")

const MAX_PLACE_DIST_M: float = 11.5
const SOCKET_SNAP_RADIUS_M: float = 2.85

var settlement_manager = null
var destruction_manager = null
var audio_mgr_ref: Node = null
var weapon_fx_ref: Node = null

var build_mode_active: bool = false
var selected_slot_idx: int = 0
var build_rot_steps: int = 0

var wood_scrap: int = 56
var metal_scrap: int = 24

var _modules_root: Node3D = null
var _active_modules: Dictionary = {} # mod_id -> BuildableModule
var _mod_seq: int = 1

# Ghost hologram preview
var _ghost_root: Node3D = null
var _ghost_type: String = ""
var _ghost_valid_mat: StandardMaterial3D = null
var _ghost_invalid_mat: StandardMaterial3D = null
var preview_valid: bool = false
var preview_reason: String = ""
var preview_transform: Transform3D = Transform3D.IDENTITY
var preview_building = null
var preview_socket_idx: int = -1
var _workbench_scrap_cooldown: float = 0.0

signal scrap_changed(wood: int, metal: int)
signal build_mode_changed(active: bool)
signal selected_blueprint_changed(slot_idx: int, mod_type: String)
signal safehouse_status_message(msg: String)

func _ready() -> void:
	BuildableModuleClass.preload_assets()
	_modules_root = Node3D.new()
	_modules_root.name = "PlacedModulesRoot"
	add_child(_modules_root)
	_init_ghost_materials()
	set_process(false)

func _process(delta: float) -> void:
	if _workbench_scrap_cooldown > 0.0:
		_workbench_scrap_cooldown = maxf(0.0, _workbench_scrap_cooldown - delta)
		if _workbench_scrap_cooldown <= 0.0:
			set_process(false)
	else:
		set_process(false)

func setup_refs(p_settlement, p_destruction, p_audio: Node = null, p_wfx: Node = null) -> void:
	settlement_manager = p_settlement
	destruction_manager = p_destruction
	if p_audio != null:
		audio_mgr_ref = p_audio
	if p_wfx != null:
		weapon_fx_ref = p_wfx

func _init_ghost_materials() -> void:
	_ghost_valid_mat = StandardMaterial3D.new()
	_ghost_valid_mat.albedo_color = Color(0.24, 0.94, 0.58, 0.52)
	_ghost_valid_mat.emission_enabled = true
	_ghost_valid_mat.emission = Color(0.18, 0.85, 0.50)
	_ghost_valid_mat.emission_energy_multiplier = 0.8
	_ghost_valid_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_valid_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_ghost_invalid_mat = StandardMaterial3D.new()
	_ghost_invalid_mat.albedo_color = Color(0.95, 0.28, 0.22, 0.52)
	_ghost_invalid_mat.emission_enabled = true
	_ghost_invalid_mat.emission = Color(0.90, 0.20, 0.18)
	_ghost_invalid_mat.emission_energy_multiplier = 0.8
	_ghost_invalid_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_invalid_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

func clear_all() -> void:
	for mid in _active_modules.keys():
		var m = _active_modules[mid]
		if is_instance_valid(m):
			m.queue_free()
	_active_modules.clear()
	set_build_mode(false)
	_hide_ghost()

func reset_starter_resources() -> void:
	wood_scrap = 56
	metal_scrap = 24
	scrap_changed.emit(wood_scrap, metal_scrap)

func add_scrap(d_wood: int, d_metal: int) -> void:
	wood_scrap = maxi(0, wood_scrap + d_wood)
	metal_scrap = maxi(0, metal_scrap + d_metal)
	scrap_changed.emit(wood_scrap, metal_scrap)

func get_selected_mod_type() -> String:
	var order := BuildableModuleClass.BLUEPRINT_ORDER
	var idx: int = clampi(selected_slot_idx, 0, order.size() - 1)
	return order[idx]

func get_selected_spec() -> Dictionary:
	return BuildableModuleClass.get_spec(get_selected_mod_type())

func can_afford(mod_type: String) -> bool:
	var spec: Dictionary = BuildableModuleClass.get_spec(mod_type)
	return wood_scrap >= int(spec.get("wood_cost", 0)) and metal_scrap >= int(spec.get("metal_cost", 0))

func toggle_build_mode() -> bool:
	return set_build_mode(not build_mode_active)

func set_build_mode(enabled: bool) -> bool:
	if build_mode_active == enabled:
		return build_mode_active
	build_mode_active = enabled
	if not build_mode_active:
		_hide_ghost()
	else:
		_ensure_ghost_for_type(get_selected_mod_type())
	build_mode_changed.emit(build_mode_active)
	return build_mode_active

func select_blueprint_slot(idx: int) -> void:
	var n: int = BuildableModuleClass.BLUEPRINT_ORDER.size()
	if n <= 0:
		return
	selected_slot_idx = clampi(idx, 0, n - 1)
	if build_mode_active:
		_ensure_ghost_for_type(get_selected_mod_type())
	selected_blueprint_changed.emit(selected_slot_idx, get_selected_mod_type())

func cycle_blueprint(delta: int) -> void:
	var n: int = BuildableModuleClass.BLUEPRINT_ORDER.size()
	if n <= 0:
		return
	selected_slot_idx = posmod(selected_slot_idx + delta, n)
	if build_mode_active:
		_ensure_ghost_for_type(get_selected_mod_type())
	selected_blueprint_changed.emit(selected_slot_idx, get_selected_mod_type())

func rotate_blueprint() -> void:
	build_rot_steps = (build_rot_steps + 1) % 8

func _ensure_ghost_for_type(m_type: String) -> void:
	if _ghost_type == m_type and is_instance_valid(_ghost_root):
		return
	if is_instance_valid(_ghost_root):
		_ghost_root.queue_free()
	_ghost_root = BuildableModuleClass.instantiate_visual_only(m_type)
	_ghost_type = m_type
	if _ghost_root:
		_ghost_root.name = "BuildGhost"
		add_child(_ghost_root)
		var meshes: Array[Node] = _ghost_root.find_children("*", "MeshInstance3D", true, false)
		if _ghost_root is MeshInstance3D:
			meshes.append(_ghost_root)
		for mn in meshes:
			var mi := mn as MeshInstance3D
			if mi:
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mi.material_override = _ghost_valid_mat

func _hide_ghost() -> void:
	if is_instance_valid(_ghost_root):
		_ghost_root.visible = false

func _set_ghost_appearance(valid: bool) -> void:
	if not is_instance_valid(_ghost_root):
		return
	_ghost_root.visible = true
	var mat: StandardMaterial3D = _ghost_valid_mat if valid else _ghost_invalid_mat
	var meshes: Array[Node] = _ghost_root.find_children("*", "MeshInstance3D", true, false)
	if _ghost_root is MeshInstance3D:
		meshes.append(_ghost_root)
	for mn in meshes:
		var mi := mn as MeshInstance3D
		if mi:
			mi.material_override = mat

func update_preview(cam_origin: Vector3, cam_dir: Vector3, player_pos: Vector3) -> void:
	if not build_mode_active:
		_hide_ghost()
		return

	var m_type: String = get_selected_mod_type()
	var spec: Dictionary = BuildableModuleClass.get_spec(m_type)
	_ensure_ghost_for_type(m_type)

	preview_valid = false
	preview_reason = ""
	preview_building = null
	preview_socket_idx = -1

	var ray_hit: Dictionary = _raycast_world(cam_origin, cam_dir, MAX_PLACE_DIST_M + 2.5, 1)
	var hit_pos: Vector3 = ray_hit.get("position", player_pos + cam_dir * 4.0)
	if ray_hit.is_empty():
		var p_up: Vector3 = player_pos.normalized()
		var flat_fwd: Vector3 = (cam_dir - p_up * cam_dir.dot(p_up)).normalized()
		if flat_fwd.length_squared() < 0.01:
			flat_fwd = Vector3.FORWARD
		hit_pos = player_pos + flat_fwd * 4.0

	var snap_mode: String = str(spec.get("snap_mode", "free"))
	var affordable: bool = can_afford(m_type)

	if snap_mode == "socket":
		var allowed: Array = spec.get("allowed_sockets", [])
		var near_b = null
		if settlement_manager != null:
			near_b = settlement_manager.get_building_containing_point(hit_pos, false, 4.5)
			if near_b == null:
				near_b = settlement_manager.get_nearest_building(hit_pos, 22.0)
		var sock_hit: Dictionary = {}
		if near_b != null:
			sock_hit = near_b.find_nearest_opening_socket(hit_pos, allowed, SOCKET_SNAP_RADIUS_M)
			if sock_hit.is_empty():
				# Also search around player chest in case player stands directly at doorway
				sock_hit = near_b.find_nearest_opening_socket(player_pos + player_pos.normalized() * 1.1, allowed, SOCKET_SNAP_RADIUS_M)

		if not sock_hit.is_empty():
			var s_idx: int = int(sock_hit["socket_idx"])
			var s_xf: Transform3D = sock_hit["world_transform"]
			if m_type == "window_barricade":
				var skind: String = str(sock_hit["socket"].get("kind", "window"))
				var y_shift: float = -0.35 if skind == "window" else 0.50
				s_xf.origin += s_xf.basis.y * y_shift
			preview_transform = s_xf
			preview_building = near_b
			preview_socket_idx = s_idx
			preview_valid = affordable and (hit_pos.distance_to(player_pos) <= MAX_PLACE_DIST_M + 2.0)
			if not affordable:
				preview_reason = "Need %d Wood / %d Metal" % [int(spec["wood_cost"]), int(spec["metal_cost"])]
			else:
				preview_reason = "Snap onto %s opening" % str(sock_hit["socket"].get("kind", "door"))
		else:
			var p_up: Vector3 = hit_pos.normalized()
			var p_xf := _build_tangent_transform(hit_pos, p_up, cam_dir)
			preview_transform = p_xf
			preview_valid = false
			preview_reason = "Aim near a building doorway or window opening"
	else:
		# Snap floor/ground-bound fortifications & living stations onto flat surface under aim point
		var place_pos: Vector3 = hit_pos
		var p_up_guess: Vector3 = place_pos.normalized()
		if not ray_hit.is_empty():
			var hit_norm: Vector3 = ray_hit.get("normal", p_up_guess)
			if hit_norm.dot(p_up_guess) < 0.65:
				var probe_top: Vector3 = hit_pos - cam_dir.normalized() * 0.45 + p_up_guess * 1.4
				var down_hit: Dictionary = _raycast_world(probe_top, -p_up_guess, 4.5, 1)
				if not down_hit.is_empty():
					place_pos = down_hit.get("position", hit_pos)
		else:
			var down_fallback: Dictionary = _raycast_world(hit_pos + p_up_guess * 2.2, -p_up_guess, 6.0, 1)
			if not down_fallback.is_empty():
				place_pos = down_fallback.get("position", hit_pos)

		hit_pos = place_pos
		var p_up: Vector3 = hit_pos.normalized()
		if m_type in ["wall_fortified", "wall_window", "barrier_spikes", "floor_deck"]:
			hit_pos -= p_up * 0.06
		var p_xf := _build_tangent_transform(hit_pos, p_up, cam_dir)
		preview_transform = p_xf

		var near_b = null
		if settlement_manager != null:
			near_b = settlement_manager.get_building_containing_point(hit_pos, false, 3.2)
			if near_b != null and not _module_overlaps_duplicate(hit_pos, m_type):
				preview_building = near_b
		var above_water: bool = hit_pos.length() >= (BiomeManagerClass.PLANET_RADIUS + BiomeManagerClass.WATER_LEVEL + 0.25)
		var too_far: bool = hit_pos.distance_to(player_pos) > MAX_PLACE_DIST_M
		var dup: bool = _module_overlaps_duplicate(hit_pos, m_type)
		preview_valid = affordable and above_water and (not too_far) and (not dup)
		if not affordable:
			preview_reason = "Need %d Wood / %d Metal" % [int(spec["wood_cost"]), int(spec["metal_cost"])]
		elif too_far:
			preview_reason = "Move closer to place"
		elif not above_water:
			preview_reason = "Cannot build underwater"
		elif dup:
			preview_reason = "Too close to existing module"
		elif m_type == "living_bed" and near_b != null and near_b.is_point_inside_interior(hit_pos, 1.0):
			preview_reason = "Inside %s -> Claims Safe-House!" % near_b.display_name
		else:
			preview_reason = str(spec["title"])

	if is_instance_valid(_ghost_root):
		_ghost_root.global_transform = preview_transform
		_set_ghost_appearance(preview_valid)

func _module_overlaps_duplicate(pos: Vector3, m_type: String) -> bool:
	for m in _active_modules.values():
		if not is_instance_valid(m) or bool(m.get("is_broken")):
			continue
		if m.module_id == m_type and m.global_position.distance_to(pos) < 0.72:
			return true
	return false

func _build_tangent_transform(pos: Vector3, up_dir: Vector3, cam_dir: Vector3) -> Transform3D:
	var fwd: Vector3 = (cam_dir - up_dir * cam_dir.dot(up_dir)).normalized()
	if fwd.length_squared() < 0.01:
		var ref_z := Vector3(0.0, 0.0, 1.0)
		if absf(up_dir.dot(ref_z)) > 0.92:
			ref_z = Vector3(1.0, 0.0, 0.0)
		fwd = (ref_z - up_dir * ref_z.dot(up_dir)).normalized()
	var right: Vector3 = up_dir.cross(fwd).normalized()
	fwd = right.cross(up_dir).normalized()
	var rot_rad: float = float(build_rot_steps) * (PI * 0.25)
	var b := Basis(right, up_dir, fwd).rotated(up_dir, rot_rad)
	return Transform3D(b, pos)

func try_place_or_repair(cam_origin: Vector3, cam_dir: Vector3, player_pos: Vector3) -> Dictionary:
	if not build_mode_active:
		return {"ok": false}
	update_preview(cam_origin, cam_dir, player_pos)

	# First check if aiming at damaged module & NOT trying to snap onto an empty opening
	if preview_socket_idx < 0:
		var aimed_mod = _raycast_module(cam_origin, cam_dir, MAX_PLACE_DIST_M)
		if aimed_mod != null and aimed_mod.hp < aimed_mod.max_hp - 0.5 and wood_scrap >= 2:
			add_scrap(-2, 0)
			var healed: float = aimed_mod.repair(45.0)
			if destruction_manager != null and destruction_manager.has_method("upsert_building_mod"):
				destruction_manager.upsert_building_mod(aimed_mod.to_persist_dict())
			if audio_mgr_ref and audio_mgr_ref.has_method("play_melee_hit_sfx"):
				audio_mgr_ref.play_melee_hit_sfx("wood")
			return {"ok": true, "action": "repair", "healed": healed, "module": aimed_mod}

	if not preview_valid:
		return {"ok": false, "reason": preview_reason}

	var m_type: String = get_selected_mod_type()
	var spec: Dictionary = BuildableModuleClass.get_spec(m_type)
	var placed := place_module_direct(
		m_type,
		preview_transform,
		preview_building,
		preview_socket_idx,
		true
	)
	if placed != null:
		add_scrap(-int(spec["wood_cost"]), -int(spec["metal_cost"]))
		if audio_mgr_ref and audio_mgr_ref.has_method("play_melee_hit_sfx"):
			audio_mgr_ref.play_melee_hit_sfx("wood")
		return {"ok": true, "action": "place", "module": placed}
	return {"ok": false}

func place_module_direct(
	m_type: String,
	world_xf: Transform3D,
	target_building = null,
	sock_idx: int = -1,
	claim_bed_if_inside: bool = true
) -> BuildableModuleClass:
	var spec: Dictionary = BuildableModuleClass.get_spec(m_type)
	if spec.is_empty():
		return null

	_mod_seq += 1
	var mid: String = "mod_%d_%d" % [Time.get_ticks_msec(), _mod_seq]
	var bid: String = ""
	var cid: String = ""
	if target_building != null and is_instance_valid(target_building):
		bid = str(target_building.building_id)
		cid = str(target_building.cluster_id)

	var m_data: Dictionary = {
		"mod_id": mid,
		"mod_type": m_type,
		"building_id": bid,
		"cluster_id": cid,
		"socket_idx": sock_idx,
		"hp": float(spec.get("max_hp", 160.0)),
		"max_hp": float(spec.get("max_hp", 160.0)),
		"yaw_deg": float(build_rot_steps) * 45.0,
		"is_open": false,
		"is_locked": false,
		"pos": world_xf.origin,
		"normal": world_xf.basis.y.normalized(),
		"forward": world_xf.basis.z.normalized(),
	}

	var mod := _spawn_module_node(m_data, world_xf, target_building)
	if mod == null:
		return null

	if destruction_manager != null and destruction_manager.has_method("upsert_building_mod"):
		destruction_manager.upsert_building_mod(mod.to_persist_dict())

	if claim_bed_if_inside and m_type == "living_bed" and target_building != null and is_instance_valid(target_building):
		if target_building.is_point_inside_interior(world_xf.origin, 1.0):
			_claim_safehouse_building(target_building, mod.global_position)

	return mod

func _spawn_module_node(m_data: Dictionary, world_xf: Transform3D, target_building = null) -> BuildableModuleClass:
	var mid: String = str(m_data.get("mod_id", ""))
	if mid.is_empty() or _active_modules.has(mid):
		return _active_modules.get(mid, null)

	var mod := BuildableModuleClass.new()
	mod.name = "Mod_%s_%s" % [str(m_data.get("mod_type", "mod")), mid]
	_modules_root.add_child(mod)
	mod.global_transform = world_xf
	mod.setup_module(m_data, target_building)
	mod.module_broken.connect(_on_module_broken)
	mod.module_state_changed.connect(_on_module_state_changed)

	_active_modules[mid] = mod

	if target_building != null and is_instance_valid(target_building):
		target_building.register_module(mod, int(m_data.get("socket_idx", -1)))
	return mod

func _claim_safehouse_building(building, bed_world_pos: Vector3) -> void:
	if building == null or not is_instance_valid(building):
		return
	if destruction_manager != null and destruction_manager.has_method("set_claimed_safehouse"):
		destruction_manager.set_claimed_safehouse({
			"building_id": str(building.building_id),
			"cluster_id": str(building.cluster_id),
			"pos": bed_world_pos,
			"dir": bed_world_pos.normalized(),
		})
	var st: Dictionary = building.get_shelter_status()
	if bool(st.get("is_secured", false)):
		safehouse_status_message.emit("SAFE-HOUSE SECURED: %s (All Openings Fortified)" % building.display_name)
	else:
		var rem: int = maxi(0, int(st.get("total_openings", 0)) - int(st.get("sealed_openings", 0)))
		safehouse_status_message.emit("Safe-House Bed Claimed (%d openings left to barricade)" % rem)

func try_dismantle_aimed(cam_origin: Vector3, cam_dir: Vector3) -> bool:
	if not build_mode_active:
		return false
	var mod := _raycast_module(cam_origin, cam_dir, MAX_PLACE_DIST_M)
	if mod == null:
		return false
	var spec: Dictionary = BuildableModuleClass.get_spec(mod.module_id)
	add_scrap(maxi(1, int(spec.get("wood_cost", 2)) / 2), int(spec.get("metal_cost", 0)) / 2)
	_remove_module_completely(mod)
	if audio_mgr_ref and audio_mgr_ref.has_method("play_melee_hit_sfx"):
		audio_mgr_ref.play_melee_hit_sfx("wood")
	return true

func _remove_module_completely(mod: BuildableModuleClass) -> void:
	if mod == null or not is_instance_valid(mod):
		return
	var mid: String = mod.mod_id
	if mod.parent_building != null and is_instance_valid(mod.parent_building) and mod.parent_building.has_method("unregister_module"):
		mod.parent_building.unregister_module(mod)
	_active_modules.erase(mid)
	if destruction_manager != null and destruction_manager.has_method("remove_building_mod"):
		destruction_manager.remove_building_mod(mid)
	mod.queue_free()

func _on_module_broken(mod: BuildableModuleClass) -> void:
	if weapon_fx_ref and weapon_fx_ref.has_method("spawn_impact_fx"):
		weapon_fx_ref.spawn_impact_fx(mod.global_position, mod.global_transform.basis.y.normalized(), "wood")
	_remove_module_completely(mod)

func _on_module_state_changed(mod: BuildableModuleClass) -> void:
	if destruction_manager != null and destruction_manager.has_method("upsert_building_mod"):
		destruction_manager.upsert_building_mod(mod.to_persist_dict())

func apply_radial_damage(impact_pos: Vector3, blast_radius: float, base_damage: float, source_kind: String) -> Dictionary:
	var hits: int = 0
	var broken: int = 0
	var mods_copy: Array = _active_modules.values()
	for mv in mods_copy:
		var m := mv as BuildableModuleClass
		if m == null or not is_instance_valid(m) or m.is_broken:
			continue
		var d: float = m.global_position.distance_to(impact_pos)
		if d <= blast_radius:
			var falloff: float = clampf(1.0 - (d / maxf(0.1, blast_radius)) * 0.72, 0.28, 1.0)
			var res: Dictionary = m.apply_damage(base_damage * falloff, source_kind, impact_pos)
			hits += 1
			if bool(res.get("broken", false)):
				broken += 1
	return {"hit_count": hits, "broken_count": broken}

func find_interactable_module(cam_origin: Vector3, cam_dir: Vector3, player_pos: Vector3, max_dist: float = 4.2) -> BuildableModuleClass:
	var hit_mod := _raycast_module(cam_origin, cam_dir, max_dist)
	if hit_mod != null:
		return hit_mod
	# Proximity sphere fallback around chest for effortless indoor door/bed/workbench use
	var chest: Vector3 = player_pos + player_pos.normalized() * 1.0
	var best: BuildableModuleClass = null
	var best_d: float = 2.45
	for mv in _active_modules.values():
		var m := mv as BuildableModuleClass
		if m == null or not is_instance_valid(m) or m.is_broken:
			continue
		if m.module_id in ["door_wood", "door_reinforced", "living_bed", "living_workbench", "living_lantern", "living_storage_crate"]:
			var d: float = m.global_position.distance_to(chest)
			if d < best_d:
				best_d = d
				best = m
	return best

func interact_with_module(mod: BuildableModuleClass, player_ref, day_night_ref, zombie_mgr_ref) -> Dictionary:
	if mod == null or not is_instance_valid(mod) or mod.is_broken:
		return {"handled": false}

	match mod.module_id:
		"door_wood", "door_reinforced":
			var res: Dictionary = mod.toggle_open()
			if audio_mgr_ref and audio_mgr_ref.has_method("play_vehicle_door_sfx"):
				audio_mgr_ref.play_vehicle_door_sfx(bool(res.get("is_open", false)))
			return {"handled": true, "message": "Door Opened" if bool(res.get("is_open", false)) else "Door Closed"}

		"living_lantern":
			var lit: bool = mod.toggle_lantern()
			if audio_mgr_ref and audio_mgr_ref.has_method("play_weapon_equip_sfx"):
				audio_mgr_ref.play_weapon_equip_sfx()
			return {"handled": true, "message": "Lantern Lit" if lit else "Lantern Extinguished"}

		"living_bed":
			if player_ref != null and player_ref.has_method("restore_full_health"):
				player_ref.restore_full_health()
			if mod.parent_building != null and is_instance_valid(mod.parent_building):
				if mod.parent_building.is_point_inside_interior(mod.global_position, 1.0):
					_claim_safehouse_building(mod.parent_building, mod.global_position)

			var dawn_skipped: bool = false
			if day_night_ref != null and day_night_ref.get("time_of_day") != null:
				var tod: float = float(day_night_ref.time_of_day)
				if tod >= 18.0 or tod < 6.4:
					if day_night_ref.has_method("advance_to_time_of_day"):
						day_night_ref.advance_to_time_of_day(6.75)
					else:
						day_night_ref.set_time(6.75)
					dawn_skipped = true
			if zombie_mgr_ref != null and zombie_mgr_ref.has_method("clear_safehouse_perimeter"):
				zombie_mgr_ref.clear_safehouse_perimeter(mod.global_position, 42.0)
			if audio_mgr_ref and audio_mgr_ref.has_method("play_weapon_equip_sfx"):
				audio_mgr_ref.play_weapon_equip_sfx()
			var rest_msg: String = "Rested until Dawn (6:45 AM) — Full Health & Home Respawn Set!" if dawn_skipped else "Rested in Bed — Full Health & Home Respawn Set!"
			safehouse_status_message.emit(rest_msg)
			return {"handled": true, "message": rest_msg, "dawn_skipped": dawn_skipped}

		"living_workbench":
			if player_ref != null and player_ref.has_method("resupply_all_ammo"):
				player_ref.resupply_all_ammo(2)
			var repaired_cnt: int = 0
			for mv in _active_modules.values():
				var m := mv as BuildableModuleClass
				if m != null and is_instance_valid(m) and not m.is_broken:
					if m.global_position.distance_to(mod.global_position) <= 55.0 and m.hp < m.max_hp - 0.5:
						m.repair(m.max_hp * 0.55)
						if destruction_manager != null and destruction_manager.has_method("upsert_building_mod"):
							destruction_manager.upsert_building_mod(m.to_persist_dict())
						repaired_cnt += 1
			var scrap_note: String = ""
			if _workbench_scrap_cooldown <= 0.1:
				add_scrap(6, 3)
				_workbench_scrap_cooldown = 18.0
				set_process(true)
				scrap_note = " (+6W/+3M Scrap)"
			if audio_mgr_ref and audio_mgr_ref.has_method("play_melee_hit_sfx"):
				audio_mgr_ref.play_melee_hit_sfx("metal")
			var wb_msg: String = "Workbench: Ammo Resupplied%s & %d Modules Repaired" % [scrap_note, repaired_cnt]
			safehouse_status_message.emit(wb_msg)
			return {"handled": true, "message": wb_msg, "repaired": repaired_cnt}

		"living_storage_crate":
			if mod.supply_cooldown_sec > 0.5:
				return {"handled": true, "message": "Supply Crate recharging (%ds)" % int(ceil(mod.supply_cooldown_sec))}
			if mod.has_method("start_supply_cooldown"):
				mod.start_supply_cooldown(45.0)
			else:
				mod.supply_cooldown_sec = 45.0
			add_scrap(10, 5)
			if player_ref != null and player_ref.has_method("resupply_all_ammo"):
				player_ref.resupply_all_ammo(1)
			if audio_mgr_ref and audio_mgr_ref.has_method("play_weapon_equip_sfx"):
				audio_mgr_ref.play_weapon_equip_sfx()
			var sc_msg: String = "Supply Crate Scavenged: +10 Wood, +5 Metal, +1 Magazine!"
			safehouse_status_message.emit(sc_msg)
			return {"handled": true, "message": sc_msg}

	return {"handled": false}

func toggle_lock_aimed(cam_origin: Vector3, cam_dir: Vector3, player_pos: Vector3) -> Dictionary:
	var mod := find_interactable_module(cam_origin, cam_dir, player_pos, 4.2)
	if mod != null and mod.is_door():
		var locked: bool = mod.toggle_lock()
		if audio_mgr_ref and audio_mgr_ref.has_method("play_vehicle_door_sfx"):
			audio_mgr_ref.play_vehicle_door_sfx(false)
		var msg: String = "Door LOCKED" if locked else "Door UNLOCKED"
		safehouse_status_message.emit(msg)
		return {"handled": true, "is_locked": locked, "message": msg}
	return {"handled": false}

func on_building_streamed(building) -> void:
	if building == null or not is_instance_valid(building) or destruction_manager == null:
		return
	var saved_arr: Array[Dictionary] = destruction_manager.get_building_mods_for_building(building.building_id)
	for rec in saved_arr:
		var mid: String = str(rec.get("mod_id", ""))
		if mid.is_empty() or _active_modules.has(mid):
			continue
		var xf := _transform_from_record(rec)
		_spawn_module_node(rec, xf, building)

func on_cluster_streamed(cid: String) -> void:
	hydrate_free_modules(cid)

func hydrate_free_modules(target_cid: String = "") -> void:
	if destruction_manager == null:
		return
	var free_arr: Array[Dictionary] = destruction_manager.get_building_mods_for_building("")
	for rec in free_arr:
		var r_cid: String = str(rec.get("cluster_id", ""))
		if target_cid != "" and r_cid != "" and r_cid != target_cid:
			continue
		var mid: String = str(rec.get("mod_id", ""))
		if mid.is_empty() or _active_modules.has(mid):
			continue
		var xf := _transform_from_record(rec)
		_spawn_module_node(rec, xf, null)

func on_cluster_unloading(cid: String) -> void:
	var to_free: Array[String] = []
	for mid in _active_modules.keys():
		var m := _active_modules[mid] as BuildableModuleClass
		if m == null or not is_instance_valid(m):
			to_free.append(mid)
		elif m.cluster_id == cid:
			to_free.append(mid)
	for mid in to_free:
		var m := _active_modules.get(mid, null) as BuildableModuleClass
		_active_modules.erase(mid)
		if m != null and is_instance_valid(m):
			m.queue_free()

func get_claimed_safehouse_spawn() -> Dictionary:
	# Check live bed first
	for mv in _active_modules.values():
		var m := mv as BuildableModuleClass
		if m != null and is_instance_valid(m) and not m.is_broken and m.module_id == "living_bed":
			if m.parent_building != null and is_instance_valid(m.parent_building):
				return {
					"valid": true,
					"building_id": m.building_id,
					"pos": m.global_position + m.global_position.normalized() * 0.65,
					"dir": m.global_position.normalized(),
				}
	if destruction_manager != null and destruction_manager.has_method("get_claimed_safehouse"):
		var cs: Dictionary = destruction_manager.get_claimed_safehouse()
		if not cs.is_empty() and not str(cs.get("building_id", "")).is_empty():
			var cpos: Vector3 = cs.get("pos", Vector3.ZERO)
			if cpos.length() > 100.0:
				return {
					"valid": true,
					"building_id": str(cs.get("building_id", "")),
					"pos": cpos + cpos.normalized() * 0.65,
					"dir": cpos.normalized(),
				}
	return {"valid": false}

func get_active_module_count() -> int:
	return _active_modules.size()

static func _transform_from_record(rec: Dictionary) -> Transform3D:
	var pos: Vector3 = rec.get("pos", Vector3.ZERO)
	var up: Vector3 = (rec.get("normal", Vector3.UP) as Vector3).normalized()
	var fwd: Vector3 = (rec.get("forward", Vector3.FORWARD) as Vector3).normalized()
	if absf(up.dot(fwd)) > 0.98:
		fwd = Vector3.FORWARD
	var right: Vector3 = up.cross(fwd).normalized()
	fwd = right.cross(up).normalized()
	return Transform3D(Basis(right, up, fwd), pos)

func _raycast_module(origin: Vector3, dir: Vector3, max_dist: float) -> BuildableModuleClass:
	var hit := _raycast_world(origin, dir, max_dist, 1)
	if hit.is_empty():
		return null
	var col = hit.get("collider")
	if col != null and col.has_meta("buildable_module_ref"):
		var m = col.get_meta("buildable_module_ref")
		if m is BuildableModuleClass and is_instance_valid(m) and not m.is_broken:
			return m
	return null

func _raycast_world(origin: Vector3, dir: Vector3, max_dist: float, mask: int) -> Dictionary:
	var space := get_world_3d().direct_space_state
	if space == null:
		return {}
	var q := PhysicsRayQueryParameters3D.create(origin, origin + dir.normalized() * max_dist, mask)
	q.collide_with_areas = false
	q.collide_with_bodies = true
	return space.intersect_ray(q)
