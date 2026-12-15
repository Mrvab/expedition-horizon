class_name BuildableModule
extends Node3D

## BuildableModule
## Instantiates an interactive player-placed fortification or living module
## (lockable hinged doors, barricades, walls, floors, stairs, spike barriers,
## beds, workbenches, lanterns, supply crates) with StaticBody3D collision,
## zombie/player/blast damage, repair, and Safe-House integration.

const CATALOG: Dictionary = {
	"door_wood": {
		"title": "Wood Door",
		"category": "opening",
		"glb": "res://assets/models/base_building/mod_door_wood.glb",
		"allowed_sockets": ["door"],
		"snap_mode": "socket",
		"wood_cost": 8,
		"metal_cost": 0,
		"max_hp": 160.0,
		"blocks_entry": true,
		"is_door": true,
	},
	"window_barricade": {
		"title": "Plank Barricade",
		"category": "opening",
		"glb": "res://assets/models/base_building/mod_window_barricade.glb",
		"allowed_sockets": ["window", "door"],
		"snap_mode": "socket",
		"wood_cost": 6,
		"metal_cost": 0,
		"max_hp": 140.0,
		"blocks_entry": true,
	},
	"door_reinforced": {
		"title": "Reinforced Door",
		"category": "opening",
		"glb": "res://assets/models/base_building/mod_door_reinforced.glb",
		"allowed_sockets": ["door"],
		"snap_mode": "socket",
		"wood_cost": 6,
		"metal_cost": 6,
		"max_hp": 360.0,
		"blocks_entry": true,
		"is_door": true,
	},
	"living_bed": {
		"title": "Cot Bed",
		"category": "living",
		"glb": "res://assets/models/base_building/living_bed.glb",
		"allowed_sockets": [],
		"snap_mode": "free",
		"wood_cost": 6,
		"metal_cost": 0,
		"max_hp": 120.0,
		"blocks_entry": false,
	},
	"living_workbench": {
		"title": "Workbench",
		"category": "living",
		"glb": "res://assets/models/base_building/living_workbench.glb",
		"allowed_sockets": [],
		"snap_mode": "free",
		"wood_cost": 8,
		"metal_cost": 6,
		"max_hp": 180.0,
		"blocks_entry": false,
	},
	"living_lantern": {
		"title": "Camp Lantern",
		"category": "living",
		"glb": "res://assets/models/base_building/living_lantern.glb",
		"allowed_sockets": [],
		"snap_mode": "free",
		"wood_cost": 2,
		"metal_cost": 2,
		"max_hp": 80.0,
		"blocks_entry": false,
	},
	"wall_fortified": {
		"title": "Fortified Wall",
		"category": "structure",
		"glb": "res://assets/models/base_building/mod_wall_fortified.glb",
		"allowed_sockets": [],
		"snap_mode": "free",
		"wood_cost": 10,
		"metal_cost": 2,
		"max_hp": 260.0,
		"blocks_entry": true,
	},
	"wall_window": {
		"title": "Firing-Port Wall",
		"category": "structure",
		"glb": "res://assets/models/base_building/mod_wall_window.glb",
		"allowed_sockets": [],
		"snap_mode": "free",
		"wood_cost": 8,
		"metal_cost": 2,
		"max_hp": 210.0,
		"blocks_entry": true,
	},
	"barrier_spikes": {
		"title": "Spike Barrier",
		"category": "defense",
		"glb": "res://assets/models/base_building/mod_barrier_spikes.glb",
		"allowed_sockets": [],
		"snap_mode": "free",
		"wood_cost": 8,
		"metal_cost": 4,
		"max_hp": 260.0,
		"blocks_entry": true,
		"thorns_damage": 28.0,
	},
	"floor_deck": {
		"title": "Floor Deck",
		"category": "structure",
		"glb": "res://assets/models/base_building/mod_floor_deck.glb",
		"allowed_sockets": [],
		"snap_mode": "free",
		"wood_cost": 8,
		"metal_cost": 2,
		"max_hp": 240.0,
		"blocks_entry": false,
	},
	"stair_ramp": {
		"title": "Stair Ramp",
		"category": "structure",
		"glb": "res://assets/models/base_building/mod_stair_ramp.glb",
		"allowed_sockets": [],
		"snap_mode": "free",
		"wood_cost": 10,
		"metal_cost": 2,
		"max_hp": 220.0,
		"blocks_entry": false,
	},
	"living_storage_crate": {
		"title": "Supply Crate",
		"category": "living",
		"glb": "res://assets/models/base_building/living_storage_crate.glb",
		"allowed_sockets": [],
		"snap_mode": "free",
		"wood_cost": 6,
		"metal_cost": 2,
		"max_hp": 150.0,
		"blocks_entry": false,
	},
}

const BLUEPRINT_ORDER: Array[String] = [
	"door_wood",
	"window_barricade",
	"door_reinforced",
	"living_bed",
	"living_workbench",
	"living_lantern",
	"wall_fortified",
	"wall_window",
	"barrier_spikes",
	"floor_deck",
	"stair_ramp",
	"living_storage_crate",
]

static var _scene_cache: Dictionary = {}
static var _stair_shape_cache: ConvexPolygonShape3D = null

var mod_id: String = ""
var module_id: String = "" # Type key, e.g. "door_wood"
var building_id: String = ""
var cluster_id: String = ""
var socket_idx: int = -1
var hp: float = 100.0
var max_hp: float = 100.0
var yaw_deg: float = 0.0
var is_open: bool = false
var is_locked: bool = false
var is_broken: bool = false
var is_lantern_lit: bool = true
var supply_cooldown_sec: float = 0.0

var parent_building = null # EnterableBuilding
var _hinge_pivot: Node3D = null
var _visual_root: Node3D = null
var _body: StaticBody3D = null
var _lantern_light: OmniLight3D = null
var _target_door_yaw: float = 0.0
var _cur_door_yaw: float = 0.0
var _door_scale_x: float = 1.0

signal module_damaged(mod: BuildableModule, new_hp: float, max_hp_val: float)
signal module_broken(mod: BuildableModule)
signal module_state_changed(mod: BuildableModule)

static func preload_assets() -> void:
	for k in CATALOG.keys():
		var path: String = str(CATALOG[k]["glb"])
		if not _scene_cache.has(path) and ResourceLoader.exists(path):
			_scene_cache[path] = load(path)
	if _stair_shape_cache == null:
		_stair_shape_cache = ConvexPolygonShape3D.new()
		_stair_shape_cache.points = PackedVector3Array([
			Vector3(-0.82, 0.0, -1.6),
			Vector3(0.82, 0.0, -1.6),
			Vector3(-0.82, 0.0, 1.6),
			Vector3(0.82, 0.0, 1.6),
			Vector3(-0.82, 2.8, -1.6),
			Vector3(0.82, 2.8, -1.6),
			Vector3(-0.82, 0.25, 1.6),
			Vector3(0.82, 0.25, 1.6),
		])

static func release_cached_resources() -> void:
	_scene_cache.clear()
	_stair_shape_cache = null

static func get_spec(m_type: String) -> Dictionary:
	return CATALOG.get(m_type, {})

static func instantiate_visual_only(m_type: String) -> Node3D:
	preload_assets()
	var spec: Dictionary = CATALOG.get(m_type, {})
	if spec.is_empty():
		return null
	var scn: PackedScene = _scene_cache.get(str(spec["glb"]), null)
	if scn == null:
		return null
	return scn.instantiate() as Node3D

func setup_module(data: Dictionary, p_building = null) -> void:
	preload_assets()
	mod_id = str(data.get("mod_id", ""))
	module_id = str(data.get("mod_type", "door_wood"))
	building_id = str(data.get("building_id", ""))
	cluster_id = str(data.get("cluster_id", ""))
	socket_idx = int(data.get("socket_idx", -1))
	yaw_deg = float(data.get("yaw_deg", 0.0))
	is_open = bool(data.get("is_open", false))
	is_locked = bool(data.get("is_locked", false))
	parent_building = p_building

	var spec: Dictionary = get_spec(module_id)
	max_hp = float(data.get("max_hp", spec.get("max_hp", 160.0)))
	hp = clampf(float(data.get("hp", max_hp)), 0.0, max_hp)
	is_broken = hp <= 0.01

	_build_scene(spec)

func _build_scene(spec: Dictionary) -> void:
	if is_instance_valid(_hinge_pivot):
		_hinge_pivot.queue_free()
	if is_instance_valid(_body):
		_body.queue_free()
	_hinge_pivot = null
	_body = null
	_visual_root = null
	_lantern_light = null

	var socket_w: float = 1.18
	var socket_kind: String = "door"
	if parent_building != null and is_instance_valid(parent_building) and socket_idx >= 0:
		var socks: Array[Dictionary] = parent_building.get_opening_sockets()
		if socket_idx < socks.size():
			socket_w = float(socks[socket_idx].get("width", 1.18))
			socket_kind = str(socks[socket_idx].get("kind", "door"))

	var vis: Node3D = instantiate_visual_only(module_id)
	if vis == null:
		return
	_visual_root = vis

	var mesh_nodes: Array[Node] = vis.find_children("*", "MeshInstance3D", true, false)
	if vis is MeshInstance3D:
		mesh_nodes.append(vis)
	var no_shadow: bool = module_id in ["living_bed", "living_lantern", "living_storage_crate", "window_barricade"]
	for mn in mesh_nodes:
		var mi := mn as MeshInstance3D
		if mi:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if no_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	_body = StaticBody3D.new()
	_body.name = "ModuleBody"
	_body.collision_layer = 1
	_body.collision_mask = 0
	_body.set_meta("buildable_module_ref", self)

	if bool(spec.get("is_door", false)):
		_door_scale_x = clampf(socket_w / 1.18, 0.85, 2.1)
		_hinge_pivot = Node3D.new()
		_hinge_pivot.name = "DoorHinge"
		_hinge_pivot.position = Vector3(-0.59 * _door_scale_x, 0.0, 0.0)
		add_child(_hinge_pivot)

		vis.scale.x = _door_scale_x
		_hinge_pivot.add_child(vis)
		_hinge_pivot.add_child(_body)

		var col := CollisionShape3D.new()
		var bx := BoxShape3D.new()
		bx.size = Vector3(1.18 * _door_scale_x, 2.24, 0.14)
		col.shape = bx
		col.position = Vector3(0.59 * _door_scale_x, 1.12, 0.0)
		_body.add_child(col)

		_cur_door_yaw = deg_to_rad(88.0) if is_open else 0.0
		_target_door_yaw = _cur_door_yaw
		_hinge_pivot.rotation.y = _cur_door_yaw
		set_process(false)
	else:
		add_child(_body)
		add_child(vis)
		_populate_non_door_colliders(vis.position)

		if module_id == "living_lantern":
			_lantern_light = OmniLight3D.new()
			_lantern_light.name = "LanternGlow"
			_lantern_light.position = Vector3(0.0, 0.42, 0.0)
			_lantern_light.light_color = Color(1.0, 0.78, 0.44)
			_lantern_light.light_energy = 2.6
			_lantern_light.omni_range = 12.5
			_lantern_light.omni_attenuation = 1.25
			_lantern_light.shadow_enabled = false
			add_child(_lantern_light)
		set_process(false)

func _populate_non_door_colliders(vis_offset: Vector3) -> void:
	match module_id:
		"window_barricade":
			_add_box_col(Vector3(2.05, 1.25, 0.18), Vector3(0.0, 0.62, 0.0) + vis_offset)
		"wall_fortified":
			_add_box_col(Vector3(3.20, 2.80, 0.28), Vector3(0.0, 1.40, 0.0))
		"wall_window":
			# Leave open center port [y: 1.08..2.22, x: -0.70..+0.70] for shooting through!
			_add_box_col(Vector3(3.20, 1.08, 0.28), Vector3(0.0, 0.54, 0.0))
			_add_box_col(Vector3(3.20, 0.52, 0.28), Vector3(0.0, 2.54, 0.0))
			_add_box_col(Vector3(0.90, 1.20, 0.28), Vector3(-1.15, 1.64, 0.0))
			_add_box_col(Vector3(0.90, 1.20, 0.28), Vector3(1.15, 1.64, 0.0))
		"floor_deck":
			_add_box_col(Vector3(3.20, 0.20, 3.20), Vector3(0.0, 0.09, 0.0))
		"stair_ramp":
			var col := CollisionShape3D.new()
			col.shape = _stair_shape_cache
			_body.add_child(col)
		"barrier_spikes":
			_add_box_col(Vector3(2.80, 1.32, 0.90), Vector3(0.0, 0.66, 0.08))
		"living_bed":
			_add_box_col(Vector3(1.25, 0.72, 2.15), Vector3(0.0, 0.36, 0.0))
		"living_workbench":
			_add_box_col(Vector3(1.90, 1.02, 0.95), Vector3(0.0, 0.51, 0.0))
		"living_lantern":
			_add_box_col(Vector3(0.42, 0.62, 0.42), Vector3(0.0, 0.31, 0.0))
		"living_storage_crate":
			_add_box_col(Vector3(1.10, 0.85, 0.90), Vector3(0.0, 0.42, 0.0))
		_:
			_add_box_col(Vector3(1.2, 1.2, 1.2), Vector3(0.0, 0.6, 0.0))

func _add_box_col(sz: Vector3, pos: Vector3) -> void:
	var col := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = sz
	col.shape = bx
	col.position = pos
	_body.add_child(col)

func _process(delta: float) -> void:
	var keep_active: bool = false
	if supply_cooldown_sec > 0.0:
		supply_cooldown_sec = maxf(0.0, supply_cooldown_sec - delta)
		if supply_cooldown_sec > 0.0:
			keep_active = true
	if is_instance_valid(_hinge_pivot) and absf(_cur_door_yaw - _target_door_yaw) > 0.002:
		_cur_door_yaw = lerpf(_cur_door_yaw, _target_door_yaw, clampf(delta * 10.5, 0.0, 1.0))
		_hinge_pivot.rotation.y = _cur_door_yaw
		if absf(_cur_door_yaw - _target_door_yaw) > 0.002:
			keep_active = true
	if not keep_active:
		set_process(false)

func start_supply_cooldown(sec: float) -> void:
	supply_cooldown_sec = sec
	if sec > 0.0:
		set_process(true)

func is_door() -> bool:
	return bool(CATALOG.get(module_id, {}).get("is_door", false))

func is_blocking_entry() -> bool:
	if is_broken:
		return false
	if is_door():
		return not is_open
	return bool(CATALOG.get(module_id, {}).get("blocks_entry", false))

func get_thorns_damage() -> float:
	if is_broken:
		return 0.0
	return float(CATALOG.get(module_id, {}).get("thorns_damage", 0.0))

func toggle_open() -> Dictionary:
	if not is_door() or is_broken:
		return {"changed": false, "locked": is_locked}
	if is_locked and not is_open:
		# Player clicking [E] auto-unlocks or informs; unlock & open in 1 click or require Shift+E?
		# Allow player to toggle freely and let Shift+E lock/unlock explicitly, OR unlock & open.
		is_locked = false
	is_open = not is_open
	_target_door_yaw = deg_to_rad(88.0) if is_open else 0.0
	set_process(true)
	module_state_changed.emit(self)
	if parent_building != null and is_instance_valid(parent_building) and parent_building.has_method("notify_shelter_changed"):
		parent_building.notify_shelter_changed()
	return {"changed": true, "is_open": is_open, "is_locked": is_locked}

func toggle_lock() -> bool:
	if not is_door():
		return false
	is_locked = not is_locked
	if is_locked and is_open:
		is_open = false
		_target_door_yaw = 0.0
		set_process(true)
	module_state_changed.emit(self)
	if parent_building != null and is_instance_valid(parent_building) and parent_building.has_method("notify_shelter_changed"):
		parent_building.notify_shelter_changed()
	return is_locked

func toggle_lantern() -> bool:
	if module_id != "living_lantern":
		return false
	is_lantern_lit = not is_lantern_lit
	if is_instance_valid(_lantern_light):
		_lantern_light.visible = is_lantern_lit
	module_state_changed.emit(self)
	return is_lantern_lit

func repair(amount: float) -> float:
	var prev: float = hp
	hp = minf(max_hp, hp + maxf(0.0, amount))
	is_broken = hp <= 0.01
	var gained: float = hp - prev
	if gained > 0.01:
		module_state_changed.emit(self)
		if parent_building != null and is_instance_valid(parent_building) and parent_building.has_method("notify_shelter_changed"):
			parent_building.notify_shelter_changed()
	return gained

func apply_damage(amount: float, _source_kind: String = "hit", _hit_pos: Vector3 = Vector3.ZERO) -> Dictionary:
	if is_broken:
		return {"broken": true, "hp": 0.0, "max_hp": max_hp}
	hp = maxf(0.0, hp - maxf(0.0, amount))
	module_damaged.emit(self, hp, max_hp)
	if hp <= 0.01:
		is_broken = true
		var w_pos: Vector3 = global_position if is_inside_tree() else position
		var p_up: Vector3 = w_pos.normalized() if w_pos.length_squared() > 1.0 else Vector3.UP
		var fx_pool: Node = get_tree().get_first_node_in_group("destruction_fx_pool") if is_inside_tree() else null
		if fx_pool == null and parent_building != null and is_instance_valid(parent_building) and parent_building.has_method("_get_fx_pool"):
			fx_pool = parent_building._get_fx_pool()
		if fx_pool != null and is_instance_valid(fx_pool):
			var mk: String = "metal" if module_id in ["door_reinforced", "living_workbench", "living_lantern", "wall_fortified"] else "wood"
			if fx_pool.has_method("spawn_shard_burst"):
				fx_pool.spawn_shard_burst(w_pos + p_up * 0.65, p_up, 9, mk, 12.5, Vector2(0.22, 0.50), 0.7)
			if fx_pool.has_method("spawn_dynamic_rigid"):
				var push_d: Vector3 = (w_pos - _hit_pos).slide(p_up).normalized() if _hit_pos != Vector3.ZERO else global_transform.basis.z
				if push_d.length_squared() < 0.05:
					push_d = p_up
				fx_pool.spawn_dynamic_rigid(
					null,
					Transform3D(global_transform.basis, w_pos + p_up * 0.65),
					Vector3(0.65, 0.45, 0.30),
					push_d * 6.5 + p_up * 3.5,
					Vector3(3.5, 2.2, -3.5),
					32.0,
					null,
					3.5
				)
		if parent_building != null and is_instance_valid(parent_building) and parent_building.has_method("unregister_module"):
			parent_building.unregister_module(self)
		module_broken.emit(self)
		return {"broken": true, "hp": 0.0, "max_hp": max_hp}
	module_state_changed.emit(self)
	return {"broken": false, "hp": hp, "max_hp": max_hp}

func get_prompt_label() -> String:
	var title: String = str(CATALOG.get(module_id, {}).get("title", module_id))
	match module_id:
		"door_wood", "door_reinforced":
			var state_s: String = "Close" if is_open else "Open"
			var lock_s: String = " [LOCKED]" if is_locked else ""
			return "[E] %s %s%s  |  [Q] Lock  (%d/%d HP)" % [state_s, title, lock_s, int(ceil(hp)), int(max_hp)]
		"living_bed":
			return "[E] Rest / Set Safe-House Bed  (%d/%d HP)" % [int(ceil(hp)), int(max_hp)]
		"living_workbench":
			return "[E] Workbench: Resupply Ammo & Repair  (%d/%d HP)" % [int(ceil(hp)), int(max_hp)]
		"living_lantern":
			return "[E] Toggle Lantern (%s)" % ("ON" if is_lantern_lit else "OFF")
		"living_storage_crate":
			if supply_cooldown_sec > 0.5:
				return "Supply Crate Recharging (%ds)" % int(ceil(supply_cooldown_sec))
			return "[E] Scavenge Supply Crate"
		_:
			return "%s  (%d/%d HP)" % [title, int(ceil(hp)), int(max_hp)]

func to_persist_dict() -> Dictionary:
	var m_pos: Vector3 = global_position if is_inside_tree() else position
	var m_norm: Vector3 = global_transform.basis.y.normalized() if is_inside_tree() else Vector3.UP
	var m_fwd: Vector3 = global_transform.basis.z.normalized() if is_inside_tree() else Vector3.FORWARD
	return {
		"mod_id": mod_id,
		"mod_type": module_id,
		"building_id": building_id,
		"cluster_id": cluster_id,
		"socket_idx": socket_idx,
		"hp": hp,
		"max_hp": max_hp,
		"yaw_deg": yaw_deg,
		"is_open": is_open,
		"is_locked": is_locked,
		"pos": m_pos,
		"normal": m_norm,
		"forward": m_fwd,
	}
