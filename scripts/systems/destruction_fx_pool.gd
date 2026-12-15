class_name DestructionFXPool
extends Node3D

## DestructionFXPool
## Hardware-budgeted real-time destruction debris & dynamic rigid-body pool
## tuned for Intel Core i5-1135G7 (4C/8T) + Intel Iris Xe Graphics (Forward+):
## - Tier A: Ring-buffered pool of 14 pre-allocated RigidBody3D nodes for
##   toppling street lamps, trees, barrels, and large collapsing wall/roof slabs.
## - Tier B: Pre-allocated GPU-instanced MultiMeshInstance3D pools (8 Sketchfab
##   debris archetypes x 64 instances) with swap-remove visible_instance_count
##   so idle pools cost zero draw calls and zero allocations at runtime.

const MAX_RIGID_SLOTS: int = 14
const MAX_SHARDS_PER_ARCHETYPE: int = 64

const SHARD_PATHS: Dictionary = {
	"concrete_slab": "res://assets/models/debris_sketchfab/shard_concrete_slab.glb",
	"concrete_chunk": "res://assets/models/debris_sketchfab/shard_concrete_chunk.glb",
	"brick": "res://assets/models/debris_sketchfab/shard_brick_cluster.glb",
	"wood": "res://assets/models/debris_sketchfab/shard_wood_plank.glb",
	"metal": "res://assets/models/debris_sketchfab/shard_metal_panel.glb",
	"roof": "res://assets/models/debris_sketchfab/shard_roof_tile.glb",
	"stone": "res://assets/models/debris_sketchfab/shard_stone_chunk.glb",
	"ice": "res://assets/models/debris_sketchfab/shard_ice_prism.glb",
	"glass": "res://assets/models/debris_sketchfab/shard_glass_pane.glb",
}
const TRUNK_MESH_PATH: String = "res://assets/models/debris_sketchfab/trunk_fallen_wood.glb"

static var _shard_meshes: Dictionary = {}
static var _trunk_mesh: Mesh = null
static var _fallback_box_mesh: BoxMesh = null
static var _assets_loaded: bool = false

var biome_manager_ref: RefCounted = null
var perf_monitor_ref: Node = null

# Tier A: Pre-allocated RigidBody3D pool
var _rigid_slots: Array[Dictionary] = []
var _rigid_cursor: int = 0
var _active_rigid_order: Array[int] = []

# Tier B: MultiMesh shard pools (archetype_key -> {mmi, mm, items: Array[Dictionary]})
var _shard_pools: Dictionary = {}

static func preload_assets() -> void:
	if _assets_loaded:
		return
	_assets_loaded = true
	for key in SHARD_PATHS.keys():
		var path: String = SHARD_PATHS[key]
		if ResourceLoader.exists(path):
			var scn := load(path) as PackedScene
			if scn:
				var inst := scn.instantiate()
				var m: Mesh = _find_first_mesh(inst)
				if m:
					_shard_meshes[key] = m
				inst.queue_free()
	if ResourceLoader.exists(TRUNK_MESH_PATH):
		var tscn := load(TRUNK_MESH_PATH) as PackedScene
		if tscn:
			var tinst := tscn.instantiate()
			_trunk_mesh = _find_first_mesh(tinst)
			tinst.queue_free()
	if _fallback_box_mesh == null:
		_fallback_box_mesh = BoxMesh.new()
		_fallback_box_mesh.size = Vector3(0.6, 0.25, 0.45)

static func _find_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return (node as MeshInstance3D).mesh
	for ch in node.get_children():
		var m := _find_first_mesh(ch)
		if m != null:
			return m
	return null

static func get_prewarm_items() -> Array[Dictionary]:
	preload_assets()
	var items: Array[Dictionary] = []
	for key in _shard_meshes.keys():
		var m: Mesh = _shard_meshes[key]
		if m:
			var mat: Material = m.surface_get_material(0) if m.get_surface_count() > 0 else null
			items.append({"mesh": m, "mat": mat})
	if _trunk_mesh != null:
		var tmat: Material = _trunk_mesh.surface_get_material(0) if _trunk_mesh.get_surface_count() > 0 else null
		items.append({"mesh": _trunk_mesh, "mat": tmat})
	return items

static func get_trunk_mesh() -> Mesh:
	preload_assets()
	return _trunk_mesh

func _ready() -> void:
	add_to_group("destruction_fx_pool")
	preload_assets()
	_init_rigid_pool()
	_init_shard_pools()

func setup_refs(p_biome: RefCounted = null, p_perf: Node = null) -> void:
	if p_biome != null:
		biome_manager_ref = p_biome
	if p_perf != null:
		perf_monitor_ref = p_perf

func _init_rigid_pool() -> void:
	if not _rigid_slots.is_empty():
		return
	for i in range(MAX_RIGID_SLOTS):
		var rb := RigidBody3D.new()
		rb.name = "PooledDebrisRigid_%d" % i
		rb.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		rb.freeze = true
		rb.visible = false
		rb.gravity_scale = 0.0
		rb.linear_damp = 0.35
		rb.angular_damp = 0.45
		rb.mass = 35.0
		rb.collision_layer = 0
		rb.collision_mask = 0
		rb.contact_monitor = false
		rb.can_sleep = true

		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 190.0
		mi.visibility_range_end_margin = 15.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		rb.add_child(mi)

		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(1.0, 1.0, 1.0)
		col.shape = box
		col.disabled = true
		rb.add_child(col)

		add_child(rb)
		_rigid_slots.append({
			"idx": i,
			"rb": rb,
			"mi": mi,
			"col": col,
			"box": box,
			"active": false,
			"t": 0.0,
			"dur": 4.0,
			"base_scale": Vector3.ONE,
		})

func _init_shard_pools() -> void:
	if not _shard_pools.is_empty():
		return
	for key in SHARD_PATHS.keys():
		var m: Mesh = _shard_meshes.get(key, _fallback_box_mesh)
		if m == null:
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.instance_count = MAX_SHARDS_PER_ARCHETYPE
		mm.visible_instance_count = 0
		mm.mesh = m

		var mmi := MultiMeshInstance3D.new()
		mmi.name = "ShardPool_%s" % key
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = 210.0
		mmi.visibility_range_end_margin = 20.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(mmi)

		var active_items: Array[Dictionary] = []
		_shard_pools[key] = {
			"mm": mm,
			"mmi": mmi,
			"items": active_items,
		}

func clear_all() -> void:
	for i in range(_rigid_slots.size()):
		_retire_rigid_slot(i)
	_active_rigid_order.clear()
	for key in _shard_pools.keys():
		var pool: Dictionary = _shard_pools[key]
		(pool["items"] as Array).clear()
		(pool["mm"] as MultiMesh).visible_instance_count = 0

func get_active_rigid_count() -> int:
	return _active_rigid_order.size()

func get_active_shard_count() -> int:
	var tot: int = 0
	for pool in _shard_pools.values():
		tot += (pool["items"] as Array).size()
	return tot

func _get_budget_scale() -> float:
	if perf_monitor_ref and is_instance_valid(perf_monitor_ref) and perf_monitor_ref.has_method("get_destruction_budget_scale"):
		return float(perf_monitor_ref.get_destruction_budget_scale())
	return 1.0

func _get_max_rigids() -> int:
	if perf_monitor_ref and is_instance_valid(perf_monitor_ref) and perf_monitor_ref.has_method("get_max_active_rigids"):
		return clampi(int(perf_monitor_ref.get_max_active_rigids()), 2, MAX_RIGID_SLOTS)
	return MAX_RIGID_SLOTS

## Spawns a toppling tree trunk from the Sketchfab fallen-trunk archetype.
func spawn_fallen_tree(pos: Vector3, up_dir: Vector3, push_dir: Vector3, height_scale: float = 1.0) -> RigidBody3D:
	preload_assets()
	var n_up: Vector3 = up_dir.normalized() if up_dir.length_squared() > 0.05 else Vector3.UP
	var p_d: Vector3 = push_dir.slide(n_up).normalized()
	if p_d.length_squared() < 0.05:
		p_d = n_up.cross(Vector3.RIGHT).normalized()
		if p_d.length_squared() < 0.05:
			p_d = Vector3.FORWARD
	var r_v: Vector3 = n_up.cross(p_d).normalized()
	var basis := Basis(r_v, n_up, r_v.cross(n_up).normalized()).scaled(Vector3.ONE * clampf(height_scale, 0.75, 1.35))
	var t_xf := Transform3D(basis, pos + n_up * 0.25)
	var lin_v: Vector3 = p_d * randf_range(3.5, 7.5) + n_up * randf_range(2.0, 4.5)
	var ang_v: Vector3 = n_up.cross(p_d) * randf_range(2.8, 4.6)
	return spawn_dynamic_rigid(
		_trunk_mesh if _trunk_mesh != null else _shard_meshes.get("wood", _fallback_box_mesh),
		t_xf,
		Vector3(0.45, 2.1, 0.45) * clampf(height_scale, 0.75, 1.35),
		lin_v,
		ang_v,
		85.0,
		null,
		4.5,
		Vector3(0.0, 2.0, 0.0)
	)

## Spawns a pre-loaded lightweight Sketchfab slab/plank/roof rigid piece scaled to match a broken building part.
func spawn_building_piece_debris(
	world_xf: Transform3D,
	half_extents: Vector3,
	mat_kind: String,
	role: String,
	lin_vel: Vector3,
	ang_vel: Vector3,
	lifetime_sec: float = 3.8
) -> RigidBody3D:
	preload_assets()
	var arch_k: String = "concrete_slab"
	if role == "roof":
		arch_k = "roof"
	elif mat_kind == "wood":
		arch_k = "wood"
	elif mat_kind == "metal":
		arch_k = "metal"
	elif mat_kind == "brick":
		arch_k = "brick"
	elif mat_kind == "ice":
		arch_k = "ice"
	var p_mesh: Mesh = _shard_meshes.get(arch_k, _shard_meshes.get("concrete_slab", _fallback_box_mesh))
	var sc := Vector3(
		clampf(half_extents.x * 1.15, 0.75, 2.6),
		clampf(half_extents.y * 0.55, 0.40, 1.4),
		clampf(half_extents.z * 1.15, 0.75, 2.6)
	)
	var scaled_xf := Transform3D(world_xf.basis.orthonormalized().scaled(sc), world_xf.origin)
	return spawn_dynamic_rigid(
		p_mesh,
		scaled_xf,
		Vector3(clampf(half_extents.x, 0.4, 1.5), clampf(half_extents.y * 0.5, 0.25, 1.0), clampf(half_extents.z, 0.4, 1.5)),
		lin_vel,
		ang_vel,
		52.0 if role == "support_wall" else 36.0,
		null,
		lifetime_sec
	)

## Spawns a real physics-colliding dynamic chunk or toppling object from the bounded RigidBody3D pool.
func spawn_dynamic_rigid(
	mesh: Mesh,
	world_xf: Transform3D,
	half_extents: Vector3,
	lin_vel: Vector3,
	ang_vel: Vector3,
	mass_kg: float = 35.0,
	mat_override: Material = null,
	lifetime_sec: float = 4.2,
	col_center_offset: Vector3 = Vector3.ZERO
) -> RigidBody3D:
	if _rigid_slots.is_empty():
		_init_rigid_pool()
	if mesh == null:
		mesh = _shard_meshes.get("concrete_slab", _fallback_box_mesh)

	var max_allowed: int = _get_max_rigids()
	while _active_rigid_order.size() >= max_allowed:
		var old_idx: int = int(_active_rigid_order.pop_front())
		_retire_rigid_slot(old_idx)

	var chosen_idx: int = -1
	for step in range(MAX_RIGID_SLOTS):
		var probe: int = (_rigid_cursor + step) % MAX_RIGID_SLOTS
		if not bool(_rigid_slots[probe]["active"]):
			chosen_idx = probe
			_rigid_cursor = (probe + 1) % MAX_RIGID_SLOTS
			break
	if chosen_idx < 0:
		chosen_idx = int(_active_rigid_order.pop_front()) if not _active_rigid_order.is_empty() else 0
		_retire_rigid_slot(chosen_idx)

	var slot: Dictionary = _rigid_slots[chosen_idx]
	var rb: RigidBody3D = slot["rb"]
	var mi: MeshInstance3D = slot["mi"]
	var col: CollisionShape3D = slot["col"]
	var box: BoxShape3D = slot["box"]

	var clean_basis: Basis = world_xf.basis.orthonormalized()
	var mesh_scale: Vector3 = Vector3(
		maxf(0.15, world_xf.basis.x.length()),
		maxf(0.15, world_xf.basis.y.length()),
		maxf(0.15, world_xf.basis.z.length())
	)

	mi.mesh = mesh
	mi.material_override = mat_override
	mi.scale = mesh_scale

	box.size = Vector3(
		maxf(0.24, half_extents.x * 2.0),
		maxf(0.20, half_extents.y * 2.0),
		maxf(0.24, half_extents.z * 2.0)
	)
	col.position = col_center_offset
	col.disabled = false

	rb.global_transform = Transform3D(clean_basis, world_xf.origin)
	rb.mass = clampf(mass_kg, 8.0, 260.0)
	rb.linear_velocity = lin_vel
	rb.angular_velocity = ang_vel
	rb.collision_layer = 4
	rb.collision_mask = 3 # Collides with terrain/buildings (1) + vehicles/player (2)
	rb.freeze = false
	rb.sleeping = false
	rb.visible = true

	slot["active"] = true
	slot["t"] = 0.0
	slot["dur"] = maxf(1.2, lifetime_sec)
	slot["base_scale"] = mesh_scale
	_active_rigid_order.append(chosen_idx)
	return rb

func _retire_rigid_slot(slot_idx: int) -> void:
	if slot_idx < 0 or slot_idx >= _rigid_slots.size():
		return
	var slot: Dictionary = _rigid_slots[slot_idx]
	slot["active"] = false
	var rb: RigidBody3D = slot["rb"]
	var col: CollisionShape3D = slot["col"]
	var mi: MeshInstance3D = slot["mi"]
	if is_instance_valid(rb):
		rb.freeze = true
		rb.visible = false
		rb.collision_layer = 0
		rb.collision_mask = 0
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
	if is_instance_valid(col):
		col.disabled = true
	if is_instance_valid(mi):
		mi.material_override = null
		mi.scale = Vector3.ONE

## Maps a material kind or color hint to the matching Sketchfab shard pool key.
static func resolve_archetype(material_kind: String, base_color: Color = Color(0.5, 0.5, 0.5)) -> String:
	var mk: String = material_kind.to_lower()
	if mk in ["wood", "plank", "timber", "flora"]:
		return "wood"
	if mk in ["brick", "masonry", "sandstone"]:
		return "brick"
	if mk in ["metal", "steel", "iron", "container"]:
		return "metal"
	if mk in ["roof", "shingle", "tile"]:
		return "roof"
	if mk in ["stone", "rock", "granite"]:
		return "stone"
	if mk in ["ice", "crystal", "snow"]:
		return "ice"
	if mk in ["glass", "window"]:
		return "glass"
	if mk in ["concrete_slab", "slab"]:
		return "concrete_slab"
	if mk in ["concrete", "plaster", "stucco"]:
		return "concrete_chunk"
	# Infer from tint color when generic call only passes color
	if base_color.b > 0.72 and base_color.r < 0.72:
		return "ice"
	if base_color.r > base_color.b + 0.14 and base_color.g > base_color.b + 0.04:
		return "wood"
	return "concrete_chunk"

## Spawns a burst of Sketchfab debris shards into GPU-instanced MultiMesh pools.
func spawn_shard_burst(
	world_pos: Vector3,
	up_dir: Vector3,
	count: int = 8,
	archetype: String = "concrete_chunk",
	max_speed: float = 13.0,
	size_range: Vector2 = Vector2(0.22, 0.52),
	spread_radius: float = 0.85,
	base_color: Color = Color.WHITE
) -> void:
	if _shard_pools.is_empty():
		_init_shard_pools()

	var resolved_key: String = archetype if _shard_pools.has(archetype) else resolve_archetype(archetype, base_color)
	var pool: Dictionary = _shard_pools.get(resolved_key, {})
	if pool.is_empty():
		return

	var budget_scale: float = _get_budget_scale()
	var adj_count: int = maxi(1, int(round(float(count) * budget_scale)))
	var items: Array[Dictionary] = pool["items"]
	var mm: MultiMesh = pool["mm"]

	var n_up: Vector3 = up_dir.normalized() if up_dir.length_squared() > 0.01 else (world_pos.normalized() if world_pos.length_squared() > 1.0 else Vector3.UP)
	var ref_z := Vector3.FORWARD if absf(n_up.z) < 0.92 else Vector3.RIGHT
	var tx: Vector3 = n_up.cross(ref_z).normalized()
	var tz: Vector3 = tx.cross(n_up).normalized()

	var floor_r: float = _sample_ground_radius(n_up, world_pos.length() - 0.1)

	for _i in range(adj_count):
		if items.size() >= MAX_SHARDS_PER_ARCHETYPE:
			items.pop_front()
		var ang: float = randf() * TAU
		var rad_dir: Vector3 = (tx * cos(ang) + tz * sin(ang)).normalized()
		var p_pos: Vector3 = world_pos + rad_dir * randf_range(0.05, spread_radius) + n_up * randf_range(0.12, 0.75)
		var sc: float = randf_range(size_range.x, size_range.y)
		var b_sc := Vector3(sc, sc * randf_range(0.75, 1.25), sc * randf_range(0.75, 1.25))
		var vel: Vector3 = n_up * randf_range(max_speed * 0.42, max_speed) + rad_dir * randf_range(2.2, max_speed * 0.70)
		var rot := Vector3(randf() * TAU, randf() * TAU, randf() * TAU)
		var rot_vel := Vector3(randf_range(-8.5, 8.5), randf_range(-8.5, 8.5), randf_range(-8.5, 8.5))

		items.append({
			"pos": p_pos,
			"vel": vel,
			"rot": rot,
			"rot_vel": rot_vel,
			"base_scale": b_sc,
			"floor_r": floor_r,
			"t": 0.0,
			"dur": randf_range(1.6, 2.6),
			"bounces": 0,
		})

	_sync_pool_transforms(mm, items)

func _sample_ground_radius(unit_dir: Vector3, fallback_r: float) -> float:
	if biome_manager_ref != null and biome_manager_ref.has_method("get_height_3d"):
		var pr: float = biome_manager_ref.PLANET_RADIUS if "PLANET_RADIUS" in biome_manager_ref else 3000.0
		return pr + float(biome_manager_ref.get_height_3d(unit_dir))
	return maxf(10.0, fallback_r)

func _physics_process(delta: float) -> void:
	for i in range(_active_rigid_order.size() - 1, -1, -1):
		var slot_idx: int = int(_active_rigid_order[i])
		var slot: Dictionary = _rigid_slots[slot_idx]
		slot["t"] = float(slot["t"]) + delta
		var frac: float = float(slot["t"]) / float(slot["dur"])
		var rb: RigidBody3D = slot["rb"]
		if frac >= 1.0 or not is_instance_valid(rb):
			_retire_rigid_slot(slot_idx)
			_active_rigid_order.remove_at(i)
			continue

		if not rb.sleeping:
			var up_d: Vector3 = rb.global_position.normalized()
			if up_d.length_squared() < 0.5:
				up_d = Vector3.UP
			# Spherical planet radial gravity (works both on planet and in standalone test rigs)
			rb.apply_central_force(-up_d * (rb.mass * 19.6))

		if frac > 0.80:
			var shrink: float = clampf(1.0 - (frac - 0.80) / 0.20, 0.02, 1.0)
			var mi: MeshInstance3D = slot["mi"]
			if is_instance_valid(mi):
				mi.scale = (slot["base_scale"] as Vector3) * shrink

	for key in _shard_pools.keys():
		var pool: Dictionary = _shard_pools[key]
		var items: Array[Dictionary] = pool["items"]
		var mm: MultiMesh = pool["mm"]
		if items.is_empty():
			if mm.visible_instance_count != 0:
				mm.visible_instance_count = 0
			continue

		for i in range(items.size() - 1, -1, -1):
			var it: Dictionary = items[i]
			it["t"] = float(it["t"]) + delta
			var frac: float = float(it["t"]) / float(it["dur"])
			if frac >= 1.0:
				# O(1) swap-remove
				var last_i: int = items.size() - 1
				if i != last_i:
					items[i] = items[last_i]
				items.remove_at(last_i)
				continue

			var pos: Vector3 = it["pos"]
			var up_d: Vector3 = pos.normalized() if pos.length_squared() > 1.0 else Vector3.UP
			var vel: Vector3 = it["vel"]
			vel -= up_d * (21.5 * delta)
			pos += vel * delta

			var floor_r: float = float(it["floor_r"]) + 0.06
			if pos.length() < floor_r:
				pos = up_d * floor_r
				var v_rad: float = vel.dot(up_d)
				if v_rad < -0.6 and int(it["bounces"]) < 2:
					vel = vel - up_d * (v_rad * 1.38)
					vel *= 0.62
					it["bounces"] = int(it["bounces"]) + 1
					it["rot_vel"] = (it["rot_vel"] as Vector3) * 0.55
				else:
					vel = vel.slide(up_d) * maxf(0.0, 1.0 - delta * 8.0)
					it["rot_vel"] = (it["rot_vel"] as Vector3) * maxf(0.0, 1.0 - delta * 7.5)

			it["pos"] = pos
			it["vel"] = vel
			it["rot"] = (it["rot"] as Vector3) + (it["rot_vel"] as Vector3) * delta

		_sync_pool_transforms(mm, items)

func _sync_pool_transforms(mm: MultiMesh, items: Array[Dictionary]) -> void:
	var n: int = mini(items.size(), mm.instance_count)
	mm.visible_instance_count = n
	for i in range(n):
		var it: Dictionary = items[i]
		var frac: float = float(it["t"]) / float(it["dur"])
		var sc: Vector3 = it["base_scale"]
		if frac > 0.72:
			sc *= clampf(1.0 - (frac - 0.72) / 0.28, 0.01, 1.0)
		var b := Basis.from_euler(it["rot"]).scaled(sc)
		mm.set_instance_transform(i, Transform3D(b, it["pos"]))

static func release_cached_resources() -> void:
	_shard_meshes.clear()
	_trunk_mesh = null
	_fallback_box_mesh = null
	_assets_loaded = false
