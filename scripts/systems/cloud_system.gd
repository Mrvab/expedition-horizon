class_name LowPolyCloudSystem
extends Node3D

## LowPolyCloudSystem
## Stylized low-poly multi-variant Sketchfab cloud shell wrapping the 3000m planetary globe.
## Renders 7 distinct Sketchfab cloud formations (4 cumulus variants + 2 stratus + 1 anvil)
## across GPU-instanced MultiMesh layers orbiting with planetary trade winds.

const BiomeManagerClass = preload("res://scripts/world/biome_manager.gd")
const CLOUD_MESH_PATH: String = "res://assets/models/cloud_cluster.glb"
const CLOUD_SHADER_PATH: String = "res://assets/shaders/cloud_stylized.gdshader"

const CUMULUS_PATHS: Array[String] = [
	"res://assets/models/sky/cloud_cumulus_a.glb",
	"res://assets/models/sky/cloud_cumulus_b.glb",
	"res://assets/models/sky/cloud_cumulus_c.glb",
	"res://assets/models/sky/cloud_cumulus_d.glb"
]

const HIGH_LAYER_PATHS: Array[String] = [
	"res://assets/models/sky/cloud_stratus_a.glb",
	"res://assets/models/sky/cloud_stratus_b.glb",
	"res://assets/models/sky/cloud_storm_anvil.glb"
]

@export var planet_radius: float = 3000.0
@export var cloud_count: int = 200
@export var cloud_altitude_min: float = 235.0
@export var cloud_altitude_max: float = 315.0
@export var high_altitude_min: float = 340.0
@export var high_altitude_max: float = 420.0
@export var drift_angular_speed: float = 0.0014 # ~4.2 m/s on a 3000m sphere

var cloud_mesh: Mesh = null
var cumulus_meshes: Array[Mesh] = []
var high_meshes: Array[Mesh] = []
var cloud_material: ShaderMaterial = null
var fallback_material: StandardMaterial3D = null

var cumulus_layers: Array[MultiMeshInstance3D] = []
var high_layers: Array[MultiMeshInstance3D] = []
var cumulus_multimesh_inst: MultiMeshInstance3D = null
var stratus_multimesh_inst: MultiMeshInstance3D = null

var cloud_nodes: Array[MeshInstance3D] = []
var cloud_speeds: Array[float] = []
var cloud_scales: Array[Vector3] = []
var cloud_dirs: Array[Vector3] = []
var cloud_radii: Array[float] = []
var cloud_is_high_layer: Array[bool] = []
var cloud_variant_indices: Array[int] = []
var cloud_instance_indices: Array[int] = []
var cloud_yaws: Array[float] = []

var cumulus_counts: Array[int] = []
var high_counts: Array[int] = []

var wind_axis: Vector3 = Vector3(0.18, 0.96, -0.22).normalized()
var wind_drift_angle: float = 0.0
var target_ref: Node3D = null

func _ready() -> void:
	if "PLANET_RADIUS" in BiomeManagerClass:
		planet_radius = BiomeManagerClass.PLANET_RADIUS
	_load_cloud_assets()
	_spawn_clouds()

func set_target(target: Node3D) -> void:
	target_ref = target

func _load_mesh_from_glb(path: String) -> Mesh:
	if not ResourceLoader.exists(path):
		return null
	var scene: PackedScene = load(path)
	if not scene:
		return null
	var inst: Node = scene.instantiate()
	var m: Mesh = _find_first_mesh(inst)
	inst.queue_free()
	return m

func _load_cloud_assets() -> void:
	cumulus_meshes.clear()
	high_meshes.clear()

	for p in CUMULUS_PATHS:
		var m: Mesh = _load_mesh_from_glb(p)
		if m:
			cumulus_meshes.append(m)

	for p in HIGH_LAYER_PATHS:
		var m: Mesh = _load_mesh_from_glb(p)
		if m:
			high_meshes.append(m)

	# Fallback to primary cloud_cluster.glb if needed
	var fallback_m: Mesh = _load_mesh_from_glb(CLOUD_MESH_PATH)
	if cumulus_meshes.is_empty() and fallback_m:
		cumulus_meshes.append(fallback_m)
	if high_meshes.is_empty() and not cumulus_meshes.is_empty():
		high_meshes.append(cumulus_meshes[0])

	cloud_mesh = cumulus_meshes[0] if not cumulus_meshes.is_empty() else fallback_m

	var sh: Shader = load(CLOUD_SHADER_PATH) if ResourceLoader.exists(CLOUD_SHADER_PATH) else null
	if sh:
		cloud_material = ShaderMaterial.new()
		cloud_material.shader = sh
		cloud_material.set_shader_parameter("wind_axis", wind_axis)
		cloud_material.set_shader_parameter("wind_drift_angle", wind_drift_angle)
	else:
		fallback_material = StandardMaterial3D.new()
		fallback_material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		fallback_material.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
		fallback_material.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
		fallback_material.cull_mode = BaseMaterial3D.CULL_BACK
		fallback_material.roughness = 0.88
		fallback_material.metallic_specular = 0.04
		fallback_material.albedo_color = Color(0.97, 0.98, 1.0)

func _find_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and node.mesh:
		return node.mesh
	for child in node.get_children():
		var m: Mesh = _find_first_mesh(child)
		if m:
			return m
	return null

func _spawn_clouds() -> void:
	if cumulus_meshes.is_empty():
		return

	for inst in cumulus_layers:
		if is_instance_valid(inst):
			inst.queue_free()
	for inst in high_layers:
		if is_instance_valid(inst):
			inst.queue_free()
	cumulus_layers.clear()
	high_layers.clear()
	cumulus_multimesh_inst = null
	stratus_multimesh_inst = null

	for node in cloud_nodes:
		if is_instance_valid(node):
			node.queue_free()
	cloud_nodes.clear()
	cloud_speeds.clear()
	cloud_scales.clear()
	cloud_dirs.clear()
	cloud_radii.clear()
	cloud_is_high_layer.clear()
	cloud_variant_indices.clear()
	cloud_instance_indices.clear()
	cloud_yaws.clear()

	cumulus_counts.clear()
	cumulus_counts.resize(cumulus_meshes.size())
	cumulus_counts.fill(0)

	high_counts.clear()
	high_counts.resize(high_meshes.size())
	high_counts.fill(0)

	var golden_ratio: float = (1.0 + sqrt(5.0)) / 2.0
	var primary_count: int = int(round(float(cloud_count) * 0.72))
	var cluster_companions: int = cloud_count - primary_count

	var rng := RandomNumberGenerator.new()
	rng.seed = 202604

	var primary_dirs: Array[Vector3] = []

	for i in range(primary_count):
		var theta: float = 2.0 * PI * float(i) / golden_ratio
		var phi: float = acos(clampf(1.0 - 2.0 * (float(i) + 0.5) / float(primary_count), -1.0, 1.0))

		var dir: Vector3 = Vector3(
			sin(phi) * cos(theta),
			cos(phi),
			sin(phi) * sin(theta)
		).normalized()

		var jitter_axis: Vector3 = dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
		dir = dir.rotated(jitter_axis, rng.randf_range(-0.08, 0.08)).normalized()
		primary_dirs.append(dir)

		var is_high: bool = (i % 3 == 0)
		var alt: float = rng.randf_range(high_altitude_min, high_altitude_max) if is_high else rng.randf_range(cloud_altitude_min, cloud_altitude_max)
		var c_radius: float = planet_radius + alt

		var variant_idx: int
		var s_vec: Vector3
		if is_high:
			variant_idx = i % high_meshes.size()
			var s: float = rng.randf_range(7.8, 11.8) * 1.12
			if variant_idx == 2: # cloud_storm_anvil
				s_vec = Vector3(s * 1.12, s * 0.62, s * 1.05)
			else:
				s_vec = Vector3(s * rng.randf_range(1.08, 1.30), s * 0.46, s * rng.randf_range(1.0, 1.22))
		else:
			variant_idx = i % cumulus_meshes.size()
			var s: float = rng.randf_range(6.8, 10.8) * 1.12
			s_vec = Vector3(s * rng.randf_range(1.0, 1.22), s * rng.randf_range(0.46, 0.58), s * rng.randf_range(1.0, 1.22))

		_register_cloud(dir, c_radius, s_vec, is_high, variant_idx, rng.randf_range(0.0, TAU), rng.randf_range(0.85, 1.25) * (1.2 if is_high else 1.0))

	# Companion daughter clouds near primary cumulus centers
	for j in range(cluster_companions):
		var parent_dir: Vector3 = primary_dirs[(j * 3) % primary_dirs.size()]
		var t1: Vector3 = parent_dir.cross(Vector3.UP if absf(parent_dir.y) < 0.9 else Vector3.RIGHT).normalized()
		var t2: Vector3 = parent_dir.cross(t1).normalized()
		var offset_ang: float = rng.randf_range(0.0, TAU)
		var angular_sep: float = rng.randf_range(0.045, 0.095)
		var dir: Vector3 = (parent_dir + (t1 * cos(offset_ang) + t2 * sin(offset_ang)) * angular_sep).normalized()

		var alt: float = rng.randf_range(cloud_altitude_min + 10.0, cloud_altitude_max - 5.0)
		var c_radius: float = planet_radius + alt
		var variant_idx: int = (j + 1) % cumulus_meshes.size()
		var s: float = rng.randf_range(4.8, 8.2) * 1.12
		var s_vec: Vector3 = Vector3(s, s * 0.56, s * rng.randf_range(0.95, 1.15))

		_register_cloud(dir, c_radius, s_vec, false, variant_idx, rng.randf_range(0.0, TAU), rng.randf_range(0.85, 1.20))

	var mat: Material = cloud_material if cloud_material else fallback_material

	for v_idx in range(cumulus_meshes.size()):
		var inst := _build_multimesh_layer("CumulusCloudLayer_%d" % v_idx, cumulus_meshes[v_idx], cumulus_counts[v_idx], mat)
		cumulus_layers.append(inst)

	for v_idx in range(high_meshes.size()):
		var inst := _build_multimesh_layer("HighStratusCloudLayer_%d" % v_idx, high_meshes[v_idx], high_counts[v_idx], mat)
		high_layers.append(inst)

	if not cumulus_layers.is_empty():
		cumulus_multimesh_inst = cumulus_layers[0]
	if not high_layers.is_empty():
		stratus_multimesh_inst = high_layers[0]

	_apply_all_transforms()
	if cloud_material:
		set_physics_process(false)
		set_process(true)
	else:
		set_physics_process(true)
		set_process(false)

func _register_cloud(dir: Vector3, c_radius: float, s_vec: Vector3, is_high: bool, variant_idx: int, yaw: float, speed_mult: float) -> void:
	cloud_dirs.append(dir)
	cloud_radii.append(c_radius)
	cloud_scales.append(s_vec)
	cloud_is_high_layer.append(is_high)
	cloud_variant_indices.append(variant_idx)
	cloud_yaws.append(yaw)
	cloud_speeds.append(drift_angular_speed * speed_mult)
	if is_high:
		cloud_instance_indices.append(high_counts[variant_idx])
		high_counts[variant_idx] += 1
	else:
		cloud_instance_indices.append(cumulus_counts[variant_idx])
		cumulus_counts[variant_idx] += 1

func _build_multimesh_layer(layer_name: String, mesh_res: Mesh, count: int, mat: Material) -> MultiMeshInstance3D:
	var inst := MultiMeshInstance3D.new()
	inst.name = layer_name
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.material_override = mat
	inst.extra_cull_margin = 5000.0
	inst.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh_res
	mm.instance_count = count
	inst.multimesh = mm
	add_child(inst)
	return inst

func _compute_cloud_transform(i: int) -> Transform3D:
	var dir: Vector3 = cloud_dirs[i]
	var c_radius: float = cloud_radii[i]
	var s_vec: Vector3 = cloud_scales[i]
	var yaw: float = cloud_yaws[i]

	var pos: Vector3 = dir * c_radius
	var up: Vector3 = dir
	var fwd: Vector3 = wind_axis.cross(up).normalized()
	if fwd.length_squared() < 0.01:
		fwd = (Vector3.FORWARD - up * Vector3.FORWARD.dot(up)).normalized()
	fwd = fwd.rotated(up, yaw).normalized()

	return Transform3D(Basis.looking_at(fwd, up).scaled_local(s_vec), pos)

func _apply_all_transforms() -> void:
	for i in range(cloud_dirs.size()):
		var xform: Transform3D = _compute_cloud_transform(i)
		var v_idx: int = cloud_variant_indices[i]
		var inst_idx: int = cloud_instance_indices[i]
		if cloud_is_high_layer[i]:
			var mm: MultiMesh = high_layers[v_idx].multimesh
			if mm and inst_idx < mm.instance_count:
				mm.set_instance_transform(inst_idx, xform)
		else:
			var mm: MultiMesh = cumulus_layers[v_idx].multimesh
			if mm and inst_idx < mm.instance_count:
				mm.set_instance_transform(inst_idx, xform)

func _process(delta: float) -> void:
	if cloud_material == null:
		return
	wind_drift_angle = fmod(wind_drift_angle + drift_angular_speed * delta, TAU)
	cloud_material.set_shader_parameter("wind_drift_angle", wind_drift_angle)

func _physics_process(delta: float) -> void:
	if cloud_material != null or (cumulus_layers.is_empty() and high_layers.is_empty()):
		return

	for i in range(cloud_dirs.size()):
		var spd: float = cloud_speeds[i]
		var dir: Vector3 = cloud_dirs[i].rotated(wind_axis, spd * delta).normalized()
		cloud_dirs[i] = dir

		var xform: Transform3D = _compute_cloud_transform(i)
		var v_idx: int = cloud_variant_indices[i]
		var inst_idx: int = cloud_instance_indices[i]
		if cloud_is_high_layer[i]:
			var mm: MultiMesh = high_layers[v_idx].multimesh
			if mm and inst_idx < mm.instance_count:
				mm.set_instance_transform(inst_idx, xform)
		else:
			var mm: MultiMesh = cumulus_layers[v_idx].multimesh
			if mm and inst_idx < mm.instance_count:
				mm.set_instance_transform(inst_idx, xform)

func update_cloud_tint(color: Color) -> void:
	if cloud_material:
		cloud_material.set_shader_parameter("cloud_lit_color", Vector3(color.r, color.g, color.b))
	elif fallback_material:
		fallback_material.albedo_color = color

func update_cloud_atmosphere(
	sun_dir: Vector3,
	moon_dir: Vector3,
	sun_elevation: float,
	lit_color: Color,
	shadow_color: Color,
	horizon_haze: Color,
	overcast: float,
	aurora_strength: float,
	aurora_color: Color,
	lightning: float
) -> void:
	if cloud_material:
		cloud_material.set_shader_parameter("sun_dir", sun_dir)
		cloud_material.set_shader_parameter("moon_dir", moon_dir)
		cloud_material.set_shader_parameter("sun_elevation", sun_elevation)
		cloud_material.set_shader_parameter("cloud_lit_color", Vector3(lit_color.r, lit_color.g, lit_color.b))
		cloud_material.set_shader_parameter("cloud_shadow_color", Vector3(shadow_color.r, shadow_color.g, shadow_color.b))
		cloud_material.set_shader_parameter("horizon_haze_color", Vector3(horizon_haze.r, horizon_haze.g, horizon_haze.b))
		cloud_material.set_shader_parameter("overcast_factor", overcast)
		cloud_material.set_shader_parameter("aurora_intensity", aurora_strength)
		cloud_material.set_shader_parameter("aurora_glow_color", Vector3(aurora_color.r, aurora_color.g, aurora_color.b))
		cloud_material.set_shader_parameter("lightning_flash", lightning)
	elif fallback_material:
		fallback_material.albedo_color = lit_color

func get_cloud_count() -> int:
	return cloud_dirs.size()

func get_variant_layer_count() -> int:
	return cumulus_layers.size() + high_layers.size()
