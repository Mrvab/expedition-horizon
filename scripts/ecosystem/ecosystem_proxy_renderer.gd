class_name EcosystemProxyRenderer
extends Node3D

## EcosystemProxyRenderer (Tier-1 Zero-Skeleton Visual Proxies)
## Renders distant unhydrated herds, hordes, patrols, raids (110m-260m) and ALL
## soaring sky bird flocks (25m-320m) using fixed MultiMeshInstance3D batches:
## - Cast shadows OFF
## - visible_instance_count = 0 when empty (0 draw calls!)
## - GPU vertex wing-flap shader for birds (0 CPU skinning!)
## - Throttled 15 Hz transform refresh via EcosystemSpatialHash

const Types = preload("res://scripts/ecosystem/ecosystem_types.gd")
const PLANET_RADIUS: float = 3000.0
const PROXY_MIN_DIST_M: float = 128.0
const PROXY_MAX_DIST_M: float = 430.0
const BIRD_MAX_DIST_M: float = 430.0
const UPDATE_INTERVAL: float = 0.066 # 15 Hz

var ecosystem_sim: RefCounted = null
var biome_manager: RefCounted = null
var perf_monitor: Node = null
var focus_node: Node3D = null

var _bird_mmi: MultiMeshInstance3D
var _bird_mm: MultiMesh
var _proxy_mmis: Dictionary = {} # faction -> {"mmi": MultiMeshInstance3D, "mm": MultiMesh, "cap": int}
var _accum: float = 0.1
var _last_bird_vis: int = 0
var _last_ground_vis: int = 0

const MAX_BIRD_INSTANCES: int = 192
const MAX_PROXY_PER_FACTION: int = 128

func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_init_bird_multimesh()
	_init_faction_proxy(Types.Faction.WILDLIFE_HERBIVORE, Color(0.64, 0.46, 0.28), Vector3(0.75, 1.15, 1.65))
	_init_faction_proxy(Types.Faction.WILDLIFE_PREDATOR, Color(0.40, 0.42, 0.45), Vector3(0.50, 0.80, 1.35))
	_init_faction_proxy(Types.Faction.ZOMBIE, Color(0.32, 0.44, 0.30), Vector3(0.52, 1.75, 0.42))
	_init_faction_proxy(Types.Faction.SETTLEMENT, Color(0.30, 0.60, 0.86), Vector3(0.55, 1.78, 0.42))
	_init_faction_proxy(Types.Faction.LOOTER, Color(0.82, 0.34, 0.24), Vector3(0.55, 1.78, 0.42))

func set_refs(sim: RefCounted, bm: RefCounted, pm: Node, target: Node3D) -> void:
	ecosystem_sim = sim
	biome_manager = bm
	perf_monitor = pm
	focus_node = target

func set_focus_node(target: Node3D) -> void:
	focus_node = target

func _build_bird_fallback_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(Color(0.92, 0.94, 0.97))
	# Body diamond + left/right swept wings along X axis for bird_flap.gdshader
	var nose := Vector3(0.0, 0.0, -0.45)
	var tail := Vector3(0.0, 0.02, 0.45)
	var mid_l := Vector3(-0.12, 0.0, -0.05)
	var mid_r := Vector3(0.12, 0.0, -0.05)
	var wing_l := Vector3(-0.95, 0.04, 0.14)
	var wing_r := Vector3(0.95, 0.04, 0.14)
	# Body
	for v in [nose, mid_r, tail, nose, tail, mid_l]:
		st.add_vertex(v)
	# Left wing
	for v in [mid_l, nose, wing_l, mid_l, wing_l, tail]:
		st.add_vertex(v)
	# Right wing
	for v in [nose, mid_r, wing_r, tail, wing_r, mid_r]:
		st.add_vertex(v)
	st.generate_normals()
	return st.commit()

func _extract_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return (node as MeshInstance3D).mesh
	for ch in node.get_children():
		var m := _extract_first_mesh(ch)
		if m != null:
			return m
	return null

func _init_bird_multimesh() -> void:
	var mesh: Mesh = null
	var bird_glb: String = "res://assets/models/wildlife/animal_bird_hawk.glb"
	if ResourceLoader.exists(bird_glb):
		var bscn := load(bird_glb) as PackedScene
		if bscn:
			var binst := bscn.instantiate()
			mesh = _extract_first_mesh(binst)
			binst.queue_free()
	if mesh == null:
		mesh = _build_bird_fallback_mesh()
	var mat := ShaderMaterial.new()
	var sh_path: String = "res://assets/shaders/bird_flap.gdshader"
	if ResourceLoader.exists(sh_path):
		mat.shader = load(sh_path)
	_bird_mm = MultiMesh.new()
	_bird_mm.transform_format = MultiMesh.TRANSFORM_3D
	_bird_mm.use_colors = true
	_bird_mm.use_custom_data = true
	_bird_mm.mesh = mesh
	_bird_mm.instance_count = MAX_BIRD_INSTANCES
	_bird_mm.visible_instance_count = 0

	_bird_mmi = MultiMeshInstance3D.new()
	_bird_mmi.name = "ProxyBirdsMM"
	_bird_mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_bird_mmi.multimesh = _bird_mm
	_bird_mmi.material_override = mat
	_bird_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bird_mmi.extra_cull_margin = 400.0
	add_child(_bird_mmi)

func _build_proxy_box_part(st: SurfaceTool, center: Vector3, size: Vector3, pitch_x: float = 0.0) -> void:
	var hx: float = size.x * 0.5
	var hy: float = size.y * 0.5
	var hz: float = size.z * 0.5
	var b: Basis = Basis.from_euler(Vector3(pitch_x, 0.0, 0.0))
	var corners: Array[Vector3] = [
		center + b * Vector3(-hx, -hy, -hz),
		center + b * Vector3(hx, -hy, -hz),
		center + b * Vector3(hx, hy, -hz),
		center + b * Vector3(-hx, hy, -hz),
		center + b * Vector3(-hx, -hy, hz),
		center + b * Vector3(hx, -hy, hz),
		center + b * Vector3(hx, hy, hz),
		center + b * Vector3(-hx, hy, hz),
	]
	var faces: Array = [
		[0, 1, 2, 3], [5, 4, 7, 6], [4, 0, 3, 7],
		[1, 5, 6, 2], [3, 2, 6, 7], [4, 5, 1, 0],
	]
	for q in faces:
		st.add_vertex(corners[q[0]])
		st.add_vertex(corners[q[1]])
		st.add_vertex(corners[q[2]])
		st.add_vertex(corners[q[0]])
		st.add_vertex(corners[q[2]])
		st.add_vertex(corners[q[3]])

func _build_faction_silhouette_mesh(fac: int, col: Color, sz: Vector3) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(col)
	if fac == Types.Faction.WILDLIFE_HERBIVORE or fac == Types.Faction.WILDLIFE_PREDATOR:
		# Lightweight quadruped silhouette (torso + neck/head + legs), ~60 tris, 0 skeletons
		var is_herb: bool = (fac == Types.Faction.WILDLIFE_HERBIVORE)
		_build_proxy_box_part(st, Vector3(0.0, 0.08, 0.0), Vector3(sz.x * 0.62, sz.y * 0.42, sz.z * 0.68))
		_build_proxy_box_part(st, Vector3(0.0, sz.y * (0.34 if is_herb else 0.16), -sz.z * 0.42), Vector3(sz.x * 0.34, sz.y * 0.42, sz.z * 0.34), -0.35 if is_herb else 0.1)
		_build_proxy_box_part(st, Vector3(-sz.x * 0.18, -sz.y * 0.25, -sz.z * 0.24), Vector3(sz.x * 0.14, sz.y * 0.45, sz.z * 0.14))
		_build_proxy_box_part(st, Vector3(sz.x * 0.18, -sz.y * 0.25, -sz.z * 0.24), Vector3(sz.x * 0.14, sz.y * 0.45, sz.z * 0.14))
		_build_proxy_box_part(st, Vector3(-sz.x * 0.18, -sz.y * 0.25, sz.z * 0.24), Vector3(sz.x * 0.14, sz.y * 0.45, sz.z * 0.14))
		_build_proxy_box_part(st, Vector3(sz.x * 0.18, -sz.y * 0.25, sz.z * 0.24), Vector3(sz.x * 0.14, sz.y * 0.45, sz.z * 0.14))
	else:
		# Lightweight humanoid silhouette (legs + torso + head; zombies slightly hunched forward)
		var is_z: bool = (fac == Types.Faction.ZOMBIE)
		_build_proxy_box_part(st, Vector3(0.0, -0.44, 0.0), Vector3(0.42, 0.86, 0.28))
		_build_proxy_box_part(st, Vector3(0.0, 0.24, -0.06 if is_z else 0.0), Vector3(0.50, 0.64, 0.30), 0.28 if is_z else 0.0)
		_build_proxy_box_part(st, Vector3(0.0, 0.68, -0.14 if is_z else 0.0), Vector3(0.30, 0.30, 0.30))
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.92
	mesh.surface_set_material(0, mat)
	return mesh

func _init_faction_proxy(fac: int, col: Color, sz: Vector3) -> void:
	var sil_mesh: ArrayMesh = _build_faction_silhouette_mesh(fac, col, sz)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = sil_mesh
	mm.instance_count = MAX_PROXY_PER_FACTION
	mm.visible_instance_count = 0

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "ProxyFaction_%d" % fac
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.extra_cull_margin = 460.0
	add_child(mmi)
	_proxy_mmis[fac] = {"mmi": mmi, "mm": mm, "cap": MAX_PROXY_PER_FACTION}

func _physics_process(delta: float) -> void:
	_accum += delta
	if _accum < UPDATE_INTERVAL:
		return
	_accum = 0.0
	refresh_proxies()

func refresh_proxies() -> void:
	if ecosystem_sim == null or focus_node == null or not is_instance_valid(focus_node):
		_clear_visible()
		return
	var f_pos: Vector3 = focus_node.global_position
	var f_dir: Vector3 = f_pos.normalized()
	if f_dir.length_squared() < 0.1:
		return

	var bird_cap: int = 72
	if perf_monitor and is_instance_valid(perf_monitor) and perf_monitor.has_method("get_proxy_bird_count"):
		bird_cap = mini(MAX_BIRD_INSTANCES, int(perf_monitor.get_proxy_bird_count()))

	var nearby: Array[Dictionary] = ecosystem_sim.query_groups_in_radius(f_dir, BIRD_MAX_DIST_M)
	var counts: Dictionary = {
		Types.Faction.WILDLIFE_HERBIVORE: 0,
		Types.Faction.WILDLIFE_PREDATOR: 0,
		Types.Faction.ZOMBIE: 0,
		Types.Faction.SETTLEMENT: 0,
		Types.Faction.LOOTER: 0,
	}
	var bird_idx: int = 0
	var t_now: float = float(Time.get_ticks_msec()) * 0.001

	for g in nearby:
		var g_dir: Vector3 = g["dir"]
		var fac: int = int(g["faction"])
		var dist_m: float = f_dir.angle_to(g_dir) * PLANET_RADIUS
		var elev: float = float(g.get("cached_elev", 20.0))

		if fac == Types.Faction.WILDLIFE_BIRD:
			if bird_idx >= bird_cap:
				continue
			var flock_n: int = mini(int(g.get("flock_count", 6)), bird_cap - bird_idx)
			var alt: float = float(g.get("altitude_m", 46.0))
			var vdir: Vector3 = g.get("vel_dir", Vector3.FORWARD)
			var right: Vector3 = vdir.cross(g_dir).normalized()
			if right.is_zero_approx():
				right = Vector3.RIGHT
			var fwd: Vector3 = g_dir.cross(right).normalized()
			var base_b := Basis(right, g_dir, -fwd).orthonormalized()
			var sp_id: int = int(g.get("species_id", Types.SpeciesId.BIRD_HAWK))
			var bcol: Color = Types.SPECIES_CONFIG.get(sp_id, {}).get("proxy_color", Color.WHITE)
			for k in range(flock_n):
				var ph: float = float(g["id"]) * 1.7 + float(k) * 1.13
				var ox: float = sin(ph + t_now * 0.45) * 9.5 + float(k - flock_n / 2) * 2.2
				var oy: float = cos(ph * 0.7 + t_now * 0.35) * 2.5
				var oz: float = float(k) * 1.9
				var b_pos: Vector3 = g_dir * (PLANET_RADIUS + elev + alt + oy) + right * ox - fwd * oz
				var xf := Transform3D(base_b.scaled_local(Vector3.ONE * 1.15), b_pos)
				_bird_mm.set_instance_transform(bird_idx, xf)
				_bird_mm.set_instance_color(bird_idx, bcol)
				_bird_mm.set_instance_custom_data(bird_idx, Color(ph, 0.9 + float(k % 3) * 0.12, 1.0 if sin(t_now * 0.3 + ph) > 0.45 else 0.0, 0.0))
				bird_idx += 1
			continue

		# Skip hydrated groups or groups too close (they are rendered as Tier-2 actors!)
		if bool(g.get("hydrated", false)) or dist_m < PROXY_MIN_DIST_M or dist_m > PROXY_MAX_DIST_M:
			continue
		if not _proxy_mmis.has(fac):
			continue
		var slot: Dictionary = _proxy_mmis[fac]
		var mm: MultiMesh = slot["mm"]
		var cur_i: int = int(counts.get(fac, 0))
		var living_n: int = ecosystem_sim.get_living_member_count(g)
		if living_n <= 0 or cur_i >= int(slot["cap"]):
			continue
		var vdir_g: Vector3 = g.get("vel_dir", Vector3.FORWARD)
		var right_g: Vector3 = vdir_g.cross(g_dir).normalized()
		if right_g.is_zero_approx():
			right_g = Vector3.RIGHT
		var fwd_g: Vector3 = g_dir.cross(right_g).normalized()
		var basis_g := Basis(right_g, g_dir, -fwd_g).orthonormalized()
		var half_h: float = 0.88 if fac in [Types.Faction.ZOMBIE, Types.Faction.SETTLEMENT, Types.Faction.LOOTER] else 0.60
		var show_n: int = mini(living_n, int(slot["cap"]) - cur_i)
		for m_i in range(show_n):
			var ang: float = (float(m_i) / maxf(1.0, float(show_n))) * TAU + float(g["id"]) * 0.5
			var rad: float = 1.6 + float(m_i % 3) * 1.4
			var p_pos: Vector3 = g_dir * (PLANET_RADIUS + elev + half_h) + (right_g * cos(ang) + fwd_g * sin(ang)) * rad
			mm.set_instance_transform(cur_i, Transform3D(basis_g, p_pos))
			cur_i += 1
		counts[fac] = cur_i

	_bird_mm.visible_instance_count = bird_idx
	_last_bird_vis = bird_idx
	var g_tot: int = 0
	for fac_k in _proxy_mmis.keys():
		var c_val: int = int(counts.get(fac_k, 0))
		(_proxy_mmis[fac_k]["mm"] as MultiMesh).visible_instance_count = c_val
		g_tot += c_val
	_last_ground_vis = g_tot

func _clear_visible() -> void:
	if _bird_mm:
		_bird_mm.visible_instance_count = 0
	for slot in _proxy_mmis.values():
		(slot["mm"] as MultiMesh).visible_instance_count = 0
	_last_bird_vis = 0
	_last_ground_vis = 0

func get_visible_proxy_counts() -> Dictionary:
	return {"birds": _last_bird_vis, "ground": _last_ground_vis}

func clear_all() -> void:
	_clear_visible()
