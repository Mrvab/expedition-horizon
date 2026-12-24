class_name WeaponFX
extends Node3D

## WeaponFX
## Manages shader-driven transient visual effects for firearms, impacts, and RPG-7 rockets:
## - Pre-allocated ring-pooled muzzle flashes, bullet tracers, and smoke puffs (zero GC/node churn)
## - Sketchfab-backed debris shard bursts & falling physics slabs via DestructionFXPool
## - RPG-7 rockets with procedural thruster plume shader, billboard smoke trail, and spatial audio
## - Multi-stage RPG explosions (3D FBM fireball, shockwave ring, billowing smoke, ground crack decal)

const ZombieCharacterClass = preload("res://scripts/enemies/zombie_character.gd")
const DestructionFXPoolClass = preload("res://scripts/systems/destruction_fx_pool.gd")
const DestructionNoiseAtlasClass = preload("res://scripts/systems/destruction_noise_atlas.gd")

const SH_MUZZLE: Shader = preload("res://assets/shaders/vfx_muzzle_flash.gdshader")
const SH_TRACER: Shader = preload("res://assets/shaders/vfx_bullet_tracer.gdshader")
const SH_FIREBALL: Shader = preload("res://assets/shaders/vfx_explosion_fireball.gdshader")
const SH_SHOCKWAVE: Shader = preload("res://assets/shaders/vfx_shockwave_ring.gdshader")
const SH_SMOKE: Shader = preload("res://assets/shaders/vfx_smoke_puff.gdshader")
const SH_PLUME: Shader = preload("res://assets/shaders/vfx_rocket_plume.gdshader")
const SH_CRACK: Shader = preload("res://assets/shaders/vfx_blast_crack_decal.gdshader")

const POOL_TRACERS: int = 28
const POOL_FLASHES: int = 20
const POOL_SMOKE: int = 36
const POOL_EXPLOSIONS: int = 6
const POOL_DECALS: int = 8
const POOL_ROCKETS: int = 4

var _tracers: Array[Dictionary] = []
var _flashes: Array[Dictionary] = []
var _explosions: Array[Dictionary] = []
var _smoke_puffs: Array[Dictionary] = []
var _decals: Array[Dictionary] = []
var _rockets: Array[Dictionary] = []
var world_streamer_ref: Node = null
var destruction_fx_pool_ref: DestructionFXPoolClass = null
var _ecosystem_sim_ref: RefCounted = null
var _wildlife_mgr_ref: Node = null

func set_ecosystem_refs(eco_sim: RefCounted, wm: Node) -> void:
	_ecosystem_sim_ref = eco_sim
	_wildlife_mgr_ref = wm

var _tracer_pool: Array[Dictionary] = []
var _flash_pool: Array[Dictionary] = []
var _smoke_pool: Array[Dictionary] = []
var _explosion_pool: Array[Dictionary] = []
var _decal_pool: Array[Dictionary] = []
var _rocket_pool: Array[Dictionary] = []
var _pools_initialized: bool = false

static var _rocket_body_mat: StandardMaterial3D
static var _rocket_throat_mat: StandardMaterial3D

static var _quad_mesh: QuadMesh
static var _plume_quad_mesh: QuadMesh
static var _fireball_sphere_mesh: SphereMesh
static var _plane_mesh: PlaneMesh
static var _sphere_mesh: SphereMesh
static var _cyl_mesh: CylinderMesh
static var _warhead_mesh: CylinderMesh
static var _debris_mesh: BoxMesh

static func release_cached_resources() -> void:
	_quad_mesh = null
	_plume_quad_mesh = null
	_fireball_sphere_mesh = null
	_plane_mesh = null
	_sphere_mesh = null
	_cyl_mesh = null
	_warhead_mesh = null
	_debris_mesh = null
	_rocket_body_mat = null
	_rocket_throat_mat = null

func _ready() -> void:
	_ensure_meshes()
	_init_fx_pools()

func set_world_streamer(ws: Node) -> void:
	world_streamer_ref = ws
	if destruction_fx_pool_ref and is_instance_valid(destruction_fx_pool_ref) and ws and "biome_manager" in ws:
		destruction_fx_pool_ref.setup_refs(ws.biome_manager, null)

func set_destruction_fx_pool(pool: DestructionFXPoolClass) -> void:
	destruction_fx_pool_ref = pool

func _ensure_fx_pool() -> DestructionFXPoolClass:
	if destruction_fx_pool_ref and is_instance_valid(destruction_fx_pool_ref):
		return destruction_fx_pool_ref
	var p := DestructionFXPoolClass.new()
	p.name = "AutoDestructionFXPool"
	if world_streamer_ref and is_instance_valid(world_streamer_ref) and "biome_manager" in world_streamer_ref:
		p.setup_refs(world_streamer_ref.biome_manager, null)
	add_child(p)
	destruction_fx_pool_ref = p
	return p

func _init_fx_pools() -> void:
	if _pools_initialized:
		return
	_pools_initialized = true
	_ensure_meshes()

	for i in range(POOL_TRACERS):
		var mi := MeshInstance3D.new()
		mi.name = "TracerSlot_%d" % i
		mi.mesh = _quad_mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		var mat := ShaderMaterial.new()
		mat.shader = SH_TRACER
		mi.material_override = mat
		add_child(mi)
		_tracer_pool.append({"node": mi, "mat": mat, "active": false, "t": 0.0, "dur": 0.085})

	for i in range(POOL_FLASHES):
		var holder := Node3D.new()
		holder.name = "FlashSlot_%d" % i
		holder.visible = false
		var mat := ShaderMaterial.new()
		mat.shader = SH_MUZZLE
		var q0 := MeshInstance3D.new()
		q0.mesh = _quad_mesh
		q0.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		q0.material_override = mat
		var q1 := MeshInstance3D.new()
		q1.mesh = _quad_mesh
		q1.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		q1.material_override = mat
		q1.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		holder.add_child(q0)
		holder.add_child(q1)
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.78, 0.42)
		light.light_energy = 0.0
		light.visible = false
		holder.add_child(light)
		add_child(holder)
		_flash_pool.append({
			"node": holder, "q0": q0, "q1": q1, "mat": mat, "light": light,
			"base_energy": 0.0, "active": false, "t": 0.0, "dur": 0.09,
		})

	for i in range(POOL_SMOKE):
		var puff := MeshInstance3D.new()
		puff.name = "SmokeSlot_%d" % i
		puff.mesh = _quad_mesh
		puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		puff.visible = false
		var mat := ShaderMaterial.new()
		mat.shader = SH_SMOKE
		puff.material_override = mat
		add_child(puff)
		_smoke_pool.append({
			"node": puff, "mat": mat, "vel": Vector3.ZERO,
			"s0": 0.35, "s1": 1.2, "active": false, "t": 0.0, "dur": 0.85,
		})

	for i in range(POOL_EXPLOSIONS):
		var holder := Node3D.new()
		holder.name = "ExplosionSlot_%d" % i
		holder.visible = false
		var fireball := MeshInstance3D.new()
		fireball.mesh = _fireball_sphere_mesh
		fireball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var fire_mat := ShaderMaterial.new()
		fire_mat.shader = SH_FIREBALL
		fireball.material_override = fire_mat
		holder.add_child(fireball)

		var ring := MeshInstance3D.new()
		ring.mesh = _plane_mesh
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var ring_mat := ShaderMaterial.new()
		ring_mat.shader = SH_SHOCKWAVE
		ring.material_override = ring_mat
		ring.position = Vector3(0.0, 0.25, 0.0)
		holder.add_child(ring)

		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.58, 0.20)
		light.light_energy = 0.0
		light.position = Vector3(0.0, 1.2, 0.0)
		holder.add_child(light)
		add_child(holder)
		_explosion_pool.append({
			"node": holder, "fireball": fireball, "fire_mat": fire_mat,
			"ring": ring, "ring_mat": ring_mat, "light": light,
			"active": false, "t": 0.0, "dur": 1.15, "ring_dur": 0.52,
		})

	var crack_noise_tex: Texture2D = DestructionNoiseAtlasClass.get_texture()
	for i in range(POOL_DECALS):
		var decal := MeshInstance3D.new()
		decal.name = "BlastCrackDecal" if i == 0 else "BlastCrackDecal_%d" % i
		decal.mesh = _plane_mesh
		decal.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		decal.visible = false
		var d_mat := ShaderMaterial.new()
		d_mat.shader = SH_CRACK
		if crack_noise_tex:
			d_mat.set_shader_parameter("has_noise_tex", true)
			d_mat.set_shader_parameter("noise_tex", crack_noise_tex)
		decal.material_override = d_mat
		add_child(decal)
		_decal_pool.append({
			"node": decal, "mat": d_mat, "active": false, "t": 0.0, "dur": 5.5,
		})

	for i in range(POOL_ROCKETS):
		_rocket_pool.append(_create_pooled_rocket_slot(i))

func _create_pooled_rocket_slot(idx: int) -> Dictionary:
	var rocket := Node3D.new()
	rocket.name = "RPG_Rocket_%d" % idx
	rocket.visible = false
	add_child(rocket)

	var body := MeshInstance3D.new()
	body.mesh = _cyl_mesh
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.material_override = _rocket_body_mat
	body.scale = Vector3(0.042, 0.42, 0.042)
	body.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	rocket.add_child(body)

	var warhead := MeshInstance3D.new()
	warhead.mesh = _warhead_mesh
	warhead.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	warhead.material_override = _rocket_body_mat
	warhead.position = Vector3(0.0, 0.0, -0.22)
	warhead.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	rocket.add_child(warhead)

	var throat := MeshInstance3D.new()
	throat.mesh = _sphere_mesh
	throat.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	throat.material_override = _rocket_throat_mat
	throat.scale = Vector3(0.052, 0.052, 0.07)
	throat.position = Vector3(0.0, 0.0, 0.20)
	rocket.add_child(throat)

	var plume := MeshInstance3D.new()
	plume.mesh = _plume_quad_mesh
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var plume_mat := ShaderMaterial.new()
	plume_mat.shader = SH_PLUME
	plume.material_override = plume_mat
	plume.position = Vector3(0.0, 0.0, 0.19)
	plume.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	rocket.add_child(plume)

	var r_light := OmniLight3D.new()
	r_light.light_color = Color(1.0, 0.58, 0.18)
	r_light.light_energy = 2.8
	r_light.omni_range = 7.5
	r_light.visible = false
	rocket.add_child(r_light)

	var sfx_3d := AudioStreamPlayer3D.new()
	sfx_3d.name = "RocketFlightAudio"
	sfx_3d.unit_size = 11.0
	sfx_3d.max_distance = 135.0
	sfx_3d.volume_db = -3.5
	rocket.add_child(sfx_3d)

	return {
		"node": rocket,
		"plume_mat": plume_mat,
		"light": r_light,
		"sfx": sfx_3d,
		"active": false,
	}

static func get_debris_prewarm_item() -> Dictionary:
	_ensure_meshes()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.30, 0.25, 0.20)
	mat.roughness = 0.92
	return {"mesh": _debris_mesh, "mat": mat}

static func _ensure_meshes() -> void:
	if not _quad_mesh:
		_quad_mesh = QuadMesh.new()
		_quad_mesh.size = Vector2(1.0, 1.0)
	if not _plume_quad_mesh:
		_plume_quad_mesh = QuadMesh.new()
		_plume_quad_mesh.size = Vector2(0.46, 0.96)
		_plume_quad_mesh.center_offset = Vector3(0.0, 0.48, 0.0)
	if not _fireball_sphere_mesh:
		_fireball_sphere_mesh = SphereMesh.new()
		_fireball_sphere_mesh.radius = 1.0
		_fireball_sphere_mesh.height = 2.0
		_fireball_sphere_mesh.radial_segments = 48
		_fireball_sphere_mesh.rings = 24
	if not _plane_mesh:
		_plane_mesh = PlaneMesh.new()
		_plane_mesh.size = Vector2(2.0, 2.0)
	if not _sphere_mesh:
		_sphere_mesh = SphereMesh.new()
		_sphere_mesh.radial_segments = 10
		_sphere_mesh.rings = 6
	if not _cyl_mesh:
		_cyl_mesh = CylinderMesh.new()
		_cyl_mesh.top_radius = 1.0
		_cyl_mesh.bottom_radius = 1.0
		_cyl_mesh.height = 1.0
		_cyl_mesh.radial_segments = 10
		_cyl_mesh.rings = 1
	if not _warhead_mesh:
		_warhead_mesh = CylinderMesh.new()
		_warhead_mesh.top_radius = 0.014
		_warhead_mesh.bottom_radius = 0.082
		_warhead_mesh.height = 0.20
		_warhead_mesh.radial_segments = 12
		_warhead_mesh.rings = 1
	if not _debris_mesh:
		_debris_mesh = BoxMesh.new()
		_debris_mesh.size = Vector3(1.0, 0.72, 0.85)
	if not _rocket_body_mat:
		_rocket_body_mat = StandardMaterial3D.new()
		_rocket_body_mat.albedo_color = Color(0.24, 0.28, 0.18)
		_rocket_body_mat.metallic = 0.35
		_rocket_body_mat.roughness = 0.45
	if not _rocket_throat_mat:
		_rocket_throat_mat = StandardMaterial3D.new()
		_rocket_throat_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_rocket_throat_mat.albedo_color = Color(1.0, 0.82, 0.45, 0.95)
		_rocket_throat_mat.emission_enabled = true
		_rocket_throat_mat.emission = Color(1.0, 0.65, 0.18)
		_rocket_throat_mat.emission_energy_multiplier = 4.5

static func get_prewarm_materials() -> Array[Dictionary]:
	_ensure_meshes()
	var items: Array[Dictionary] = []
	var specs: Array = [
		[_quad_mesh, SH_MUZZLE],
		[_quad_mesh, SH_TRACER],
		[_fireball_sphere_mesh, SH_FIREBALL],
		[_plane_mesh, SH_SHOCKWAVE],
		[_quad_mesh, SH_SMOKE],
		[_plume_quad_mesh, SH_PLUME],
		[_plane_mesh, SH_CRACK],
	]
	for spec in specs:
		var mat := ShaderMaterial.new()
		mat.shader = spec[1]
		items.append({"mesh": spec[0], "mat": mat})
	return items

func _planet_up(world_pos: Vector3) -> Vector3:
	if world_pos.length_squared() > 1.0:
		return world_pos.normalized()
	return Vector3.UP

func _basis_from_up(up_dir: Vector3) -> Basis:
	var y_ax: Vector3 = up_dir.normalized()
	var ref_z: Vector3 = Vector3.FORWARD if absf(y_ax.z) < 0.9 else Vector3.RIGHT
	var x_ax: Vector3 = y_ax.cross(ref_z).normalized()
	var z_ax: Vector3 = x_ax.cross(y_ax).normalized()
	return Basis(x_ax, y_ax, z_ax)

func _basis_from_x_dir(dir: Vector3, up_hint: Vector3) -> Basis:
	var x_ax: Vector3 = dir.normalized() if dir.length_squared() > 1e-6 else Vector3.FORWARD
	var ref: Vector3 = up_hint.normalized() if up_hint.length_squared() > 1e-6 else Vector3.UP
	if absf(x_ax.dot(ref)) > 0.96:
		ref = Vector3.RIGHT if absf(x_ax.x) < 0.9 else Vector3.FORWARD
	var z_ax: Vector3 = x_ax.cross(ref).normalized()
	var y_ax: Vector3 = z_ax.cross(x_ax).normalized()
	return Basis(x_ax, y_ax, z_ax)

func _acquire_pool_slot(pool: Array[Dictionary], active_list: Array[Dictionary]) -> Dictionary:
	for slot in pool:
		if not bool(slot["active"]):
			slot["active"] = true
			active_list.append(slot)
			return slot
	var recycled: Dictionary = active_list.pop_front()
	active_list.append(recycled)
	return recycled

func spawn_muzzle_flash(world_pos: Vector3, forward_dir: Vector3, color: Color = Color(1.0, 0.82, 0.35), scale_mult: float = 1.0) -> void:
	_init_fx_pools()
	if _ecosystem_sim_ref != null:
		_ecosystem_sim_ref.report_disturbance(world_pos, 95.0, 0.8, "gunshot")
	if _wildlife_mgr_ref != null and is_instance_valid(_wildlife_mgr_ref) and _wildlife_mgr_ref.has_method("spook_near"):
		_wildlife_mgr_ref.spook_near(world_pos, 48.0)
	var slot: Dictionary = _acquire_pool_slot(_flash_pool, _flashes)
	var holder: Node3D = slot["node"]
	var up_ref: Vector3 = _planet_up(world_pos)
	holder.global_transform = Transform3D(_basis_from_x_dir(forward_dir, up_ref), world_pos)
	holder.visible = true

	var mat: ShaderMaterial = slot["mat"]
	mat.set_shader_parameter("progress", 0.05)
	mat.set_shader_parameter("seed", randf_range(0.0, 999.0))
	mat.set_shader_parameter("spike_count", randi_range(9, 13))
	mat.set_shader_parameter("forward_bias", 0.85)
	mat.set_shader_parameter("color_outer", Color(color.r, color.g * 0.68, color.b * 0.3, 1.0))
	mat.set_shader_parameter("color_core", Color(1.0, 0.97, 0.82, 1.0))
	mat.set_shader_parameter("energy", 2.8)

	var flash_len: float = 0.54 * scale_mult
	var flash_width: float = 0.44 * scale_mult
	var q0: MeshInstance3D = slot["q0"]
	var q1: MeshInstance3D = slot["q1"]
	q0.position = Vector3(flash_len * 0.22, 0.0, 0.0)
	q0.scale = Vector3(flash_len, flash_width, 1.0)
	q1.visible = true
	q1.position = Vector3(flash_len * 0.22, 0.0, 0.0)
	q1.scale = Vector3(flash_len, flash_width, 1.0)

	var light: OmniLight3D = slot["light"]
	light.visible = true
	light.light_color = Color(1.0, 0.78, 0.42)
	light.light_energy = 2.8 * scale_mult
	light.omni_range = 4.6 * scale_mult

	slot["base_energy"] = 2.8 * scale_mult
	slot["t"] = 0.0
	slot["dur"] = 0.095

func spawn_tracer(start_pos: Vector3, end_pos: Vector3, color: Color = Color(1.0, 0.85, 0.35), radius: float = 0.022, duration: float = 0.085) -> void:
	_init_fx_pools()
	var delta_vec: Vector3 = end_pos - start_pos
	var dist: float = delta_vec.length()
	if dist < 0.08:
		return

	var slot: Dictionary = _acquire_pool_slot(_tracer_pool, _tracers)
	var mesh_inst: MeshInstance3D = slot["node"]
	var mat: ShaderMaterial = slot["mat"]
	var width: float = clampf(radius * 5.6, 0.11, 0.36)

	mat.set_shader_parameter("appear", 1.0)
	mat.set_shader_parameter("vanish", 0.0)
	mat.set_shader_parameter("end_fade", 0.06)
	mat.set_shader_parameter("face_camera", true)
	mat.set_shader_parameter("core_width", 0.20)
	mat.set_shader_parameter("glow_falloff", 2.0)
	mat.set_shader_parameter("jag_amount", 0.03 if radius > 0.024 else 0.0)
	mat.set_shader_parameter("core_color", Color(1.0, 0.98, 0.88, 1.0))
	mat.set_shader_parameter("glow_color", Color(color.r, color.g, color.b, 1.0))
	mat.set_shader_parameter("core_energy", 4.4)
	mat.set_shader_parameter("glow_energy", 2.2)
	mat.set_shader_parameter("intensity", 1.15)
	mat.set_shader_parameter("seed", randf_range(0.0, 99.0))

	var dir: Vector3 = delta_vec / dist
	mesh_inst.global_transform = Transform3D(_basis_from_x_dir(dir, _planet_up(start_pos)), (start_pos + end_pos) * 0.5)
	mesh_inst.scale = Vector3(dist, width, 1.0)
	mesh_inst.visible = true

	slot["t"] = 0.0
	slot["dur"] = maxf(duration, 0.065)

func spawn_smoke_puff(
	world_pos: Vector3,
	start_size: float = 0.35,
	end_size: float = 1.2,
	duration: float = 0.85,
	velocity: Vector3 = Vector3.ZERO,
	smoke_col: Color = Color(0.36, 0.34, 0.32, 0.82),
	shadow_col: Color = Color(0.16, 0.15, 0.15, 0.85),
	ember_col: Color = Color(1.0, 0.45, 0.10, 1.0),
	ember_glow: float = 0.0,
	density: float = 1.0
) -> void:
	_init_fx_pools()
	var slot: Dictionary = _acquire_pool_slot(_smoke_pool, _smoke_puffs)
	var puff: MeshInstance3D = slot["node"]
	var mat: ShaderMaterial = slot["mat"]

	mat.set_shader_parameter("progress", 0.02)
	mat.set_shader_parameter("seed", randf_range(0.0, 99.0))
	mat.set_shader_parameter("swirl_speed", randf_range(0.45, 0.95))
	mat.set_shader_parameter("smoke_color", smoke_col)
	mat.set_shader_parameter("shadow_color", shadow_col)
	mat.set_shader_parameter("ember_color", ember_col)
	mat.set_shader_parameter("ember_glow", ember_glow)
	mat.set_shader_parameter("density", density)

	puff.global_position = world_pos
	puff.scale = Vector3.ONE * start_size
	puff.visible = true

	slot["vel"] = velocity
	slot["s0"] = start_size
	slot["s1"] = end_size
	slot["t"] = 0.0
	slot["dur"] = maxf(duration, 0.15)

func spawn_impact_burst(world_pos: Vector3, color: Color = Color(1.0, 0.45, 0.2), radius: float = 0.26) -> void:
	_init_fx_pools()
	var up_dir: Vector3 = _planet_up(world_pos)
	var is_blood: bool = color.r > 0.72 and color.g < 0.35 and color.b < 0.30

	if is_blood:
		spawn_smoke_puff(
			world_pos,
			radius * 0.9,
			radius * 2.8,
			0.38,
			up_dir * 0.9 + Vector3(randf_range(-0.4, 0.4), 0.0, randf_range(-0.4, 0.4)),
			Color(0.55, 0.07, 0.06, 0.85),
			Color(0.24, 0.03, 0.03, 0.88),
			color,
			0.0,
			1.15
		)
	else:
		spawn_smoke_puff(
			world_pos,
			radius * 0.85,
			radius * 3.1,
			0.55,
			up_dir * 1.3 + Vector3(randf_range(-0.5, 0.5), 0.0, randf_range(-0.5, 0.5)),
			Color(0.46, 0.43, 0.39, 0.78),
			Color(0.20, 0.19, 0.18, 0.82),
			color,
			0.95,
			0.95
		)

	var slot: Dictionary = _acquire_pool_slot(_flash_pool, _flashes)
	var holder: Node3D = slot["node"]
	holder.global_transform = Transform3D(_basis_from_x_dir(up_dir, Vector3.RIGHT), world_pos)
	holder.visible = true

	var mat: ShaderMaterial = slot["mat"]
	mat.set_shader_parameter("progress", 0.08)
	mat.set_shader_parameter("seed", randf_range(0.0, 999.0))
	mat.set_shader_parameter("spike_count", 7)
	mat.set_shader_parameter("forward_bias", 0.25)
	mat.set_shader_parameter("color_outer", Color(color.r, color.g, color.b, 1.0))
	mat.set_shader_parameter("color_core", Color(1.0, 0.95, 0.82, 1.0))
	mat.set_shader_parameter("energy", 2.1 if not is_blood else 1.2)

	var q0: MeshInstance3D = slot["q0"]
	var q1: MeshInstance3D = slot["q1"]
	q0.position = Vector3.ZERO
	q0.scale = Vector3.ONE * (radius * 2.2)
	q1.visible = false
	var light: OmniLight3D = slot["light"]
	light.visible = false

	slot["base_energy"] = 0.0
	slot["t"] = 0.0
	slot["dur"] = 0.09

func spawn_explosion(world_pos: Vector3, blast_radius: float = 8.5) -> void:
	_init_fx_pools()
	if _ecosystem_sim_ref != null:
		_ecosystem_sim_ref.report_disturbance(world_pos, maxf(180.0, blast_radius * 18.0), 1.5, "explosion")
	if _wildlife_mgr_ref != null and is_instance_valid(_wildlife_mgr_ref) and _wildlife_mgr_ref.has_method("apply_explosion_damage"):
		_wildlife_mgr_ref.apply_explosion_damage(world_pos, blast_radius, 180.0, 14.0)
	var up_dir: Vector3 = _planet_up(world_pos)
	var slot: Dictionary = _acquire_pool_slot(_explosion_pool, _explosions)
	var holder: Node3D = slot["node"]
	holder.global_transform = Transform3D(_basis_from_up(up_dir), world_pos)
	holder.visible = true

	var fire_mat: ShaderMaterial = slot["fire_mat"]
	fire_mat.set_shader_parameter("progress", 0.02)
	fire_mat.set_shader_parameter("size", clampf(blast_radius * 0.54, 1.2, 18.0))
	fire_mat.set_shader_parameter("lumpiness", 0.36)
	fire_mat.set_shader_parameter("noise_scale", 1.8)
	fire_mat.set_shader_parameter("churn", 1.2)
	fire_mat.set_shader_parameter("seed", randf_range(0.0, 99.0))
	fire_mat.set_shader_parameter("emission", 1.65)

	var ring: MeshInstance3D = slot["ring"]
	ring.visible = true
	ring.position = Vector3(0.0, 0.25, 0.0)
	ring.scale = Vector3(blast_radius * 1.15, 1.0, blast_radius * 1.15)
	var ring_mat: ShaderMaterial = slot["ring_mat"]
	ring_mat.set_shader_parameter("progress", 0.0)
	ring_mat.set_shader_parameter("ring_width", 0.085)
	ring_mat.set_shader_parameter("seed", randf_range(0.0, 99.0))
	ring_mat.set_shader_parameter("energy", 2.2)

	var light: OmniLight3D = slot["light"]
	light.light_energy = 8.5
	light.omni_range = blast_radius * 2.6

	slot["t"] = 0.0
	slot["dur"] = 1.15
	slot["ring_dur"] = 0.52

	var tang_x: Vector3 = holder.global_transform.basis.x
	var tang_z: Vector3 = holder.global_transform.basis.z
	for k in range(5):
		var ang: float = float(k) * TAU / 5.0 + randf_range(-0.35, 0.35)
		var radial_dir: Vector3 = (tang_x * cos(ang) + tang_z * sin(ang)).normalized()
		var offset_pos: Vector3 = world_pos + radial_dir * randf_range(0.4, blast_radius * 0.28) + up_dir * randf_range(0.4, 1.4)
		var puff_vel: Vector3 = up_dir * randf_range(3.2, 5.4) + radial_dir * randf_range(1.6, 3.8)
		spawn_smoke_puff(
			offset_pos,
			blast_radius * 0.22,
			blast_radius * randf_range(0.62, 0.92),
			randf_range(1.55, 2.25),
			puff_vel,
			Color(0.28, 0.26, 0.25, 0.85),
			Color(0.11, 0.10, 0.10, 0.90),
			Color(1.0, 0.44, 0.08, 1.0),
			0.85,
			1.10
		)

	_spawn_blast_decal(world_pos, up_dir, blast_radius)

func _spawn_blast_decal(world_pos: Vector3, up_dir: Vector3, blast_radius: float) -> void:
	var hit_pos: Vector3 = world_pos
	var hit_norm: Vector3 = up_dir
	var got_hit: bool = false
	var world := get_world_3d()
	if world and world.direct_space_state:
		var query := PhysicsRayQueryParameters3D.create(world_pos + up_dir * 3.5, world_pos - up_dir * 14.0, 3)
		var hit: Dictionary = world.direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			hit_pos = hit["position"]
			hit_norm = hit.get("normal", up_dir).normalized()
			if hit_norm.dot(up_dir) < 0.35:
				hit_norm = up_dir
			got_hit = true

	if not got_hit and world_streamer_ref and is_instance_valid(world_streamer_ref):
		var bm = world_streamer_ref.get("biome_manager")
		if bm != null and bm.has_method("get_height_3d"):
			var pr: float = bm.PLANET_RADIUS if "PLANET_RADIUS" in bm else 3000.0
			hit_pos = up_dir * (pr + bm.get_height_3d(up_dir))
			if bm.has_method("get_normal_3d"):
				hit_norm = bm.get_normal_3d(up_dir)
			got_hit = true
	if not got_hit:
		return

	_init_fx_pools()
	var slot: Dictionary = _acquire_pool_slot(_decal_pool, _decals)
	var decal: MeshInstance3D = slot["node"]
	var mat: ShaderMaterial = slot["mat"]
	mat.set_shader_parameter("spread", 0.05)
	mat.set_shader_parameter("scale", 3.6)
	mat.set_shader_parameter("width", 0.14)
	mat.set_shader_parameter("glow_energy", 2.0)
	mat.set_shader_parameter("fade_out", 1.0)
	mat.set_shader_parameter("seed", randf_range(0.0, 99.0))

	var b: Basis = _basis_from_up(hit_norm).rotated(hit_norm, randf_range(0.0, TAU))
	decal.global_transform = Transform3D(b, hit_pos + hit_norm * 0.03)
	decal.scale = Vector3(blast_radius * 0.70, 1.0, blast_radius * 0.70)
	decal.visible = true
	slot["t"] = 0.0
	slot["dur"] = 5.5

func spawn_rocket(
	start_pos: Vector3,
	dir: Vector3,
	speed: float,
	blast_radius: float,
	damage: float,
	knockback: float,
	zombie_mgr: Node,
	biome_mgr: RefCounted,
	audio_mgr: Node,
	cam: Node,
	exclude_rids: Array[RID],
	npc_mgr: Node = null
) -> Node3D:
	_init_fx_pools()
	var r_slot: Dictionary = {}
	for cand in _rocket_pool:
		if not bool(cand["active"]):
			r_slot = cand
			break
	if r_slot.is_empty():
		r_slot = _create_pooled_rocket_slot(_rocket_pool.size())
		_rocket_pool.append(r_slot)
	r_slot["active"] = true

	var rocket: Node3D = r_slot["node"]
	rocket.global_position = start_pos
	var d: Vector3 = dir.normalized()
	var up_ref: Vector3 = _planet_up(start_pos)
	if absf(d.dot(up_ref)) > 0.95:
		up_ref = Vector3.RIGHT if absf(d.x) < 0.9 else Vector3.FORWARD
	rocket.global_transform.basis = Basis.looking_at(d, up_ref)
	rocket.visible = true

	var plume_mat: ShaderMaterial = r_slot["plume_mat"]
	plume_mat.set_shader_parameter("seed", randf_range(0.0, 99.0))
	plume_mat.set_shader_parameter("intensity", 2.8)

	var r_light: OmniLight3D = r_slot["light"]
	r_light.visible = true

	var sfx_3d: AudioStreamPlayer3D = r_slot["sfx"]
	sfx_3d.stop()
	if audio_mgr and audio_mgr.has_method("get_rpg_flight_stream"):
		var flight_stream: AudioStream = audio_mgr.get_rpg_flight_stream()
		if flight_stream:
			sfx_3d.stream = flight_stream
			sfx_3d.pitch_scale = randf_range(0.95, 1.06)
			if is_inside_tree():
				sfx_3d.play()

	_rockets.append({
		"slot": r_slot,
		"node": rocket,
		"pos": start_pos,
		"dir": d,
		"speed": speed,
		"blast_radius": blast_radius,
		"damage": damage,
		"knockback": knockback,
		"zombie_mgr": zombie_mgr,
		"npc_mgr": npc_mgr,
		"biome_mgr": biome_mgr,
		"audio_mgr": audio_mgr,
		"cam": cam,
		"exclude": exclude_rids,
		"traveled": 0.0,
		"max_dist": 260.0,
		"smoke_accum": 0.0,
	})
	return rocket

func get_active_rocket_count() -> int:
	return _rockets.size()

func clear_transient_fx() -> void:
	for s_list in [_tracers, _flashes, _smoke_puffs, _explosions, _decals]:
		for slot in s_list:
			slot["active"] = false
			var n: Node = slot.get("node")
			if is_instance_valid(n):
				n.visible = false
		s_list.clear()
	for item in _rockets:
		var r_slot: Dictionary = item.get("slot", {})
		if not r_slot.is_empty():
			_retire_rocket_slot(r_slot)
	_rockets.clear()
	if destruction_fx_pool_ref and is_instance_valid(destruction_fx_pool_ref):
		destruction_fx_pool_ref.clear_all()

func _retire_rocket_slot(r_slot: Dictionary) -> void:
	r_slot["active"] = false
	var n: Node3D = r_slot.get("node")
	if is_instance_valid(n):
		n.visible = false
	var l: OmniLight3D = r_slot.get("light")
	if is_instance_valid(l):
		l.visible = false
	var sfx: AudioStreamPlayer3D = r_slot.get("sfx")
	if is_instance_valid(sfx):
		sfx.stop()

func _physics_process(delta: float) -> void:
	_step_rockets(delta)

func _process(delta: float) -> void:
	_step_flashes(delta)
	_step_tracers(delta)
	_step_explosions(delta)
	_step_smoke_puffs(delta)
	_step_decals(delta)

func spawn_debris_burst(
	world_pos: Vector3,
	up_dir: Vector3,
	count: int = 10,
	base_color: Color = Color(0.28, 0.23, 0.19),
	max_speed: float = 14.0,
	size_range: Vector2 = Vector2(0.14, 0.34),
	material_kind: String = ""
) -> void:
	var pool: DestructionFXPoolClass = _ensure_fx_pool()
	var arch: String = DestructionFXPoolClass.resolve_archetype(material_kind, base_color)
	pool.spawn_shard_burst(
		world_pos,
		up_dir,
		count,
		arch,
		max_speed,
		Vector2(maxf(0.18, size_range.x * 1.4), maxf(0.32, size_range.y * 1.5)),
		0.9,
		base_color
	)

func _step_rockets(delta: float) -> void:
	if _rockets.is_empty():
		return
	var world := get_world_3d()
	var space_state: PhysicsDirectSpaceState3D = world.direct_space_state if world else null

	for i in range(_rockets.size() - 1, -1, -1):
		var rk: Dictionary = _rockets[i]
		var r_node: Node3D = rk["node"]
		if not is_instance_valid(r_node):
			_rockets.remove_at(i)
			continue

		var cur_pos: Vector3 = rk["pos"]
		var dir: Vector3 = rk["dir"]
		var step_dist: float = float(rk["speed"]) * delta
		var next_pos: Vector3 = cur_pos + dir * step_dist
		var hit_pos: Vector3 = next_pos
		var detonated: bool = false

		if space_state:
			var query := PhysicsRayQueryParameters3D.create(cur_pos, next_pos, 3)
			query.exclude = rk["exclude"]
			var hit: Dictionary = space_state.intersect_ray(query)
			if not hit.is_empty():
				hit_pos = hit["position"]
				detonated = true

		var zm: Node = rk["zombie_mgr"]
		if not detonated and zm and "zombies" in zm:
			for z in zm.zombies:
				if not is_instance_valid(z) or z.ai_state == ZombieCharacterClass.AIState.DEAD:
					continue
				var z_center: Vector3 = z.global_position + z.global_position.normalized() * 0.95
				var seg: Vector3 = next_pos - cur_pos
				var seg_len_sq: float = maxf(seg.length_squared(), 1e-6)
				var proj: float = clampf((z_center - cur_pos).dot(seg) / seg_len_sq, 0.0, 1.0)
				var closest: Vector3 = cur_pos + seg * proj
				if closest.distance_to(z_center) <= 1.05:
					hit_pos = closest
					detonated = true
					break

		var nm: Node = rk.get("npc_mgr", null)
		if not detonated and nm and "npcs" in nm:
			for n in nm.npcs:
				if not is_instance_valid(n) or not n.is_alive():
					continue
				var n_center: Vector3 = n.global_position + n.global_position.normalized() * 0.95
				var seg2: Vector3 = next_pos - cur_pos
				var seg2_sq: float = maxf(seg2.length_squared(), 1e-6)
				var proj2: float = clampf((n_center - cur_pos).dot(seg2) / seg2_sq, 0.0, 1.0)
				var closest2: Vector3 = cur_pos + seg2 * proj2
				if closest2.distance_to(n_center) <= 1.05:
					hit_pos = closest2
					detonated = true
					break

		var bm: RefCounted = rk["biome_mgr"]
		if not detonated and bm and bm.has_method("get_height_3d"):
			var p_up: Vector3 = next_pos.normalized()
			var pr: float = bm.PLANET_RADIUS if "PLANET_RADIUS" in bm else 3000.0
			var ground_r: float = pr + bm.get_height_3d(p_up)
			if next_pos.length() <= ground_r + 0.12:
				hit_pos = p_up * ground_r
				detonated = true

		rk["traveled"] = float(rk["traveled"]) + step_dist
		if not detonated and float(rk["traveled"]) >= float(rk["max_dist"]):
			detonated = true

		if detonated:
			_detonate_rocket(rk, hit_pos)
			var r_slot: Dictionary = rk.get("slot", {})
			if not r_slot.is_empty():
				_retire_rocket_slot(r_slot)
			else:
				r_node.queue_free()
			_rockets.remove_at(i)
		else:
			rk["pos"] = next_pos
			r_node.global_position = next_pos
			rk["smoke_accum"] = float(rk["smoke_accum"]) + delta
			if float(rk["smoke_accum"]) >= 0.055:
				rk["smoke_accum"] = 0.0
				var puff_up: Vector3 = _planet_up(next_pos)
				spawn_smoke_puff(
					next_pos - dir * 0.55,
					0.28,
					0.98,
					0.58,
					puff_up * 1.1 - dir * 2.2,
					Color(0.55, 0.53, 0.50, 0.72),
					Color(0.24, 0.23, 0.22, 0.75),
					Color(1.0, 0.55, 0.15, 1.0),
					0.40,
					0.92
				)

func _detonate_rocket(rk: Dictionary, impact_pos: Vector3) -> void:
	var blast_r: float = float(rk["blast_radius"])
	var p_up: Vector3 = _planet_up(impact_pos)

	var visual_blast_pos: Vector3 = impact_pos
	if world_streamer_ref and is_instance_valid(world_streamer_ref):
		var ws: Node = world_streamer_ref
		var sm = ws.get("settlement_manager")
		if sm != null and sm.has_method("apply_explosion_damage"):
			sm.apply_explosion_damage(impact_pos, blast_r, 420.0)
		var dm = ws.get("destruction_manager")
		var bm = ws.get("biome_manager")
		if dm != null and bm != null and bm.has_method("get_height_3d"):
			var pr: float = bm.PLANET_RADIUS if "PLANET_RADIUS" in bm else 3000.0
			var ground_r: float = pr + bm.get_height_3d(p_up)
			if impact_pos.length() - ground_r <= blast_r * 1.15:
				var crater_pos: Vector3 = p_up * ground_r
				var res: Dictionary = dm.stamp_crater(
					crater_pos,
					clampf(blast_r * 0.36, 2.4, 3.4),
					1.05,
					0.035,
					0.82,
					randf_range(0.0, 250.0),
					bm
				)
				if ws.has_method("apply_immediate_deform_result"):
					ws.apply_immediate_deform_result(res)
				if ws.has_method("stamp_grass_blast"):
					ws.stamp_grass_blast(crater_pos, clampf(blast_r * 0.44, 2.8, 4.4))
				visual_blast_pos = p_up * (pr + bm.get_height_3d(p_up))
				if ws.has_method("destroy_vegetation_in_radius"):
					var prop_debris: Array = ws.destroy_vegetation_in_radius(crater_pos, blast_r * 1.10)
					if destruction_fx_pool_ref == null:
						var spawned_props: int = 0
						for pd in prop_debris:
							if spawned_props >= 5:
								break
							var kind: String = str(pd.get("kind", "flora"))
							var col := Color(0.36, 0.24, 0.14) if kind == "wood" else (Color(0.55, 0.82, 0.96) if kind == "ice" else (Color(0.42, 0.44, 0.48) if kind == "rock" else Color(0.24, 0.48, 0.18)))
							spawn_debris_burst(pd["pos"] + p_up * 0.6, p_up, 3, col, 13.5, Vector2(0.18, 0.42), kind)
							spawned_props += 1
				spawn_debris_burst(visual_blast_pos + p_up * 0.3, p_up, 8, Color(0.24, 0.20, 0.17), 15.5, Vector2(0.16, 0.38), "stone")
				if ws.has_signal("terrain_deformed"):
					ws.terrain_deformed.emit(visual_blast_pos, blast_r)

	spawn_explosion(visual_blast_pos, blast_r)
	var zm: Node = rk["zombie_mgr"]
	if zm and zm.has_method("apply_explosion_damage"):
		zm.apply_explosion_damage(impact_pos, blast_r, float(rk["damage"]), float(rk["knockback"]), true)
	var nm: Node = rk.get("npc_mgr", null)
	if nm and nm.has_method("apply_explosion_damage"):
		nm.apply_explosion_damage(impact_pos, blast_r, float(rk["damage"]), float(rk["knockback"]), true)
	var am: Node = rk["audio_mgr"]
	if am and am.has_method("play_explosion_sfx"):
		am.play_explosion_sfx(impact_pos)
	var cam: Node = rk["cam"]
	if cam and "shake_trauma" in cam:
		cam.shake_trauma = minf(float(cam.shake_trauma) + 0.72, 1.0)

func _step_flashes(delta: float) -> void:
	for i in range(_flashes.size() - 1, -1, -1):
		var fl: Dictionary = _flashes[i]
		fl["t"] = float(fl["t"]) + delta
		var frac: float = float(fl["t"]) / float(fl["dur"])
		var node: Node3D = fl["node"]
		if frac >= 1.0 or not is_instance_valid(node):
			fl["active"] = false
			if is_instance_valid(node):
				node.visible = false
			_flashes.remove_at(i)
			continue
		var mat: ShaderMaterial = fl["mat"]
		if mat:
			mat.set_shader_parameter("progress", clampf(frac, 0.0, 1.0))
		var light: OmniLight3D = fl["light"]
		if light and is_instance_valid(light) and light.visible:
			light.light_energy = maxf(0.0, (1.0 - frac) * float(fl["base_energy"]))

func _step_tracers(delta: float) -> void:
	for i in range(_tracers.size() - 1, -1, -1):
		var tr: Dictionary = _tracers[i]
		tr["t"] = float(tr["t"]) + delta
		var frac: float = float(tr["t"]) / float(tr["dur"])
		var node: Node3D = tr["node"]
		if frac >= 1.0 or not is_instance_valid(node):
			tr["active"] = false
			if is_instance_valid(node):
				node.visible = false
			_tracers.remove_at(i)
			continue
		var mat: ShaderMaterial = tr["mat"]
		if mat:
			mat.set_shader_parameter("vanish", smoothstep(0.08, 1.0, frac))

func _step_explosions(delta: float) -> void:
	for i in range(_explosions.size() - 1, -1, -1):
		var ex: Dictionary = _explosions[i]
		ex["t"] = float(ex["t"]) + delta
		var t_sec: float = float(ex["t"])
		var frac: float = t_sec / float(ex["dur"])
		var node: Node3D = ex["node"]
		if frac >= 1.0 or not is_instance_valid(node):
			ex["active"] = false
			if is_instance_valid(node):
				node.visible = false
			var light_off: OmniLight3D = ex["light"]
			if is_instance_valid(light_off):
				light_off.light_energy = 0.0
			_explosions.remove_at(i)
			continue

		var fire_mat: ShaderMaterial = ex["fire_mat"]
		if fire_mat:
			fire_mat.set_shader_parameter("progress", clampf(frac, 0.0, 1.0))

		var ring: MeshInstance3D = ex["ring"]
		var ring_mat: ShaderMaterial = ex["ring_mat"]
		var ring_frac: float = t_sec / float(ex["ring_dur"])
		if ring and is_instance_valid(ring):
			if ring_frac >= 1.0:
				ring.visible = false
			elif ring_mat:
				ring_mat.set_shader_parameter("progress", clampf(ring_frac, 0.0, 1.0))

		var light: OmniLight3D = ex["light"]
		if light and is_instance_valid(light):
			light.light_energy = maxf(0.0, (1.0 - frac * 1.65) * 8.5)

func _step_smoke_puffs(delta: float) -> void:
	for i in range(_smoke_puffs.size() - 1, -1, -1):
		var pf: Dictionary = _smoke_puffs[i]
		pf["t"] = float(pf["t"]) + delta
		var frac: float = float(pf["t"]) / float(pf["dur"])
		var node: MeshInstance3D = pf["node"]
		if frac >= 1.0 or not is_instance_valid(node):
			pf["active"] = false
			if is_instance_valid(node):
				node.visible = false
			_smoke_puffs.remove_at(i)
			continue

		var vel: Vector3 = pf["vel"]
		node.global_position += vel * delta
		pf["vel"] = vel * maxf(0.0, 1.0 - delta * 2.2)

		var sc: float = lerpf(float(pf["s0"]), float(pf["s1"]), 1.0 - pow(1.0 - frac, 2.0))
		node.scale = Vector3.ONE * sc
		var mat: ShaderMaterial = pf["mat"]
		if mat:
			mat.set_shader_parameter("progress", clampf(frac, 0.0, 1.0))

func _step_decals(delta: float) -> void:
	for i in range(_decals.size() - 1, -1, -1):
		var dc: Dictionary = _decals[i]
		dc["t"] = float(dc["t"]) + delta
		var t_sec: float = float(dc["t"])
		var dur: float = float(dc["dur"])
		var node: MeshInstance3D = dc["node"]
		if t_sec >= dur or not is_instance_valid(node):
			dc["active"] = false
			if is_instance_valid(node):
				node.visible = false
			_decals.remove_at(i)
			continue

		var mat: ShaderMaterial = dc["mat"]
		if mat:
			mat.set_shader_parameter("spread", clampf(t_sec / 0.18, 0.0, 1.0))
			mat.set_shader_parameter("glow_energy", lerpf(2.0, 0.12, clampf(t_sec / 3.0, 0.0, 1.0)))
			var fade: float = 1.0 - smoothstep(dur - 1.5, dur, t_sec)
			mat.set_shader_parameter("fade_out", fade)
