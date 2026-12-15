class_name DestructibleBuilding
extends Node3D

## DestructibleBuilding
## Modular multi-story building composed of independent structural BuildingPieces
## (Columns, Walls, Floors, Roofs, Stairs) sharing a single optimized StaticBody3D
## ("BuildingBody") with per-shape-owner piece resolution.
##
## Destruction Rule:
## - Bullets, Fire Axe, RPG-7 explosions, and high-speed vehicle impacts damage and
##   break individual walls, windows, doorways, floor slabs, roofs, and stairs without
##   collapsing the rest of the building.
## - The building ONLY collapses when ALL ground-level support columns are broken
##   (alive_ground_columns <= 0).

const BuildingPieceClass = preload("res://scripts/world/building_piece.gd")
const DESTRUCTIBLE_SHADER: Shader = preload("res://assets/shaders/building_destructible.gdshader")
const DestructionNoiseAtlasClass = preload("res://scripts/systems/destruction_noise_atlas.gd")
const RUBBLE_SKETCHFAB_PATH: String = "res://assets/models/debris_sketchfab/rubble_sketchfab.glb"

const BAY_SIZE: float = 4.0
const STORY_H: float = 3.2

const MODEL_PATHS: Dictionary = {
	"col_pillar": "res://assets/models/buildings/col_pillar.glb",
	"wall_solid": "res://assets/models/buildings/wall_solid.glb",
	"wall_window": "res://assets/models/buildings/wall_window.glb",
	"wall_doorway": "res://assets/models/buildings/wall_doorway.glb",
	"wall_storefront": "res://assets/models/buildings/wall_storefront.glb",
	"wall_recessed_entry": "res://assets/models/buildings/wall_recessed_entry.glb",
	"floor_slab": "res://assets/models/buildings/floor_slab.glb",
	"floor_plinth": "res://assets/models/buildings/floor_plinth.glb",
	"roof_flat": "res://assets/models/buildings/roof_flat.glb",
	"roof_pitched": "res://assets/models/buildings/roof_pitched.glb",
	"roof_parapet": "res://assets/models/buildings/roof_parapet.glb",
	"roof_ac_unit": "res://assets/models/buildings/roof_ac_unit.glb",
	"roof_water_tank": "res://assets/models/buildings/roof_water_tank.glb",
	"roof_comm_mast": "res://assets/models/buildings/roof_comm_mast.glb",
	"roof_thermal_stack": "res://assets/models/buildings/roof_thermal_stack.glb",
	"stair_ramp": "res://assets/models/buildings/stair_ramp.glb",
	"rubble_mound": "res://assets/models/buildings/rubble_mound.glb",
}

static var _meshes: Dictionary = {}
static var _meshes_loaded: bool = false
static var _material_cache: Dictionary = {} # key -> ShaderMaterial
static var _rubble_scene: PackedScene = null

static func release_cached_resources() -> void:
	_meshes.clear()
	_meshes_loaded = false
	_material_cache.clear()
	_rubble_scene = null

var building_id: String = ""
var spec_id: String = ""
var display_name: String = "Modular Structure"
var cluster_id: String = ""
var biome_type: int = 0
var settlement_kind: String = "village"
var archetype: String = "house"
var bays_x: int = 2
var bays_z: int = 1
var stories: int = 1
var footprint_shape: String = "RECT"
var district: String = "residential"
var ground_facade: String = "standard"
var roof_style: String = "flat"
var roof_prop: String = ""
var weather_variant: int = 0
var _bay_stories: Array = []
var building_height: float = 3.6
var footprint_half_extents: Vector2 = Vector2(4.0, 2.0)
var footprint_radius: float = 5.0

var building_body: StaticBody3D = null
var pieces: Array[BuildingPieceClass] = []
var total_ground_columns: int = 0
var alive_ground_columns: int = 0
var is_collapsed: bool = false
var opening_sockets: Array[Dictionary] = []
var attached_modules: Array[Node] = []

var _rubble_nodes: Array[Node3D] = []
var _mm_batches: Array[Dictionary] = []
var _piece_slots: Dictionary = {}
var _pending_visuals: Dictionary = {}
var _flashing_pieces: Array[BuildingPieceClass] = []
var _fx_pool_ref: Node = null
var _debris_color_wall: Color = Color(0.65, 0.60, 0.54)
var _debris_color_col: Color = Color(0.42, 0.42, 0.40)

var destruction_mgr_ref: RefCounted = null
var weapon_fx_ref: Node = null
var audio_mgr_ref: Node = null
var zombie_mgr_ref: Node = null
var camera_ref: Node = null

signal piece_broken(building: DestructibleBuilding, piece: BuildingPieceClass)
signal building_collapsed(building: DestructibleBuilding)
signal shelter_state_changed(building: DestructibleBuilding, status: Dictionary)

func _ready() -> void:
	set_process(false)

static func preload_assets() -> void:
	if _meshes_loaded:
		return
	for key in MODEL_PATHS.keys():
		var path: String = MODEL_PATHS[key]
		if ResourceLoader.exists(path):
			var scn: PackedScene = load(path)
			if scn:
				var inst: Node = scn.instantiate()
				var m: Mesh = _find_first_mesh(inst)
				if m:
					_meshes[key] = m
				inst.queue_free()
	if ResourceLoader.exists(RUBBLE_SKETCHFAB_PATH):
		_rubble_scene = load(RUBBLE_SKETCHFAB_PATH) as PackedScene
	_meshes_loaded = true

static func _find_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and node.mesh:
		return node.mesh
	for ch in node.get_children():
		var m := _find_first_mesh(ch)
		if m:
			return m
	return null

static func get_biome_palette(b_type: int, s_kind: String) -> Dictionary:
	var is_city: bool = (s_kind == "city")
	match b_type:
		0: # JUNGLE (Emerald Rainforest)
			return {
				"wall_primary": Color(0.75, 0.72, 0.62) if is_city else Color(0.56, 0.42, 0.26),
				"wall_accent": Color(0.28, 0.34, 0.25) if is_city else Color(0.28, 0.18, 0.11),
				"col_primary": Color(0.42, 0.45, 0.39) if is_city else Color(0.32, 0.21, 0.13),
				"col_accent": Color(0.24, 0.27, 0.22),
				"roof_primary": Color(0.52, 0.26, 0.18) if is_city else Color(0.58, 0.43, 0.22),
				"roof_accent": Color(0.24, 0.22, 0.19),
				"roughness": 0.88,
				"metallic": 0.04,
				"emissive_col": Color(1.0, 0.76, 0.35),
				"emissive_str": 0.35 if is_city else 0.20,
				"mat_kind": "concrete" if is_city else "wood",
			}
		1: # FOOTHILLS (Amber Ridge Foothills)
			return {
				"wall_primary": Color(0.80, 0.57, 0.36) if is_city else Color(0.74, 0.51, 0.33),
				"wall_accent": Color(0.37, 0.22, 0.14),
				"col_primary": Color(0.48, 0.30, 0.20),
				"col_accent": Color(0.28, 0.17, 0.11),
				"roof_primary": Color(0.58, 0.34, 0.22),
				"roof_accent": Color(0.32, 0.20, 0.13),
				"roughness": 0.90,
				"metallic": 0.03,
				"emissive_col": Color(1.0, 0.68, 0.28),
				"emissive_str": 0.28,
				"mat_kind": "sandstone",
			}
		2: # MOUNTAIN (Mount Boreas High Pass)
			return {
				"wall_primary": Color(0.50, 0.52, 0.56) if is_city else Color(0.54, 0.40, 0.28),
				"wall_accent": Color(0.24, 0.18, 0.14),
				"col_primary": Color(0.28, 0.21, 0.17) if not is_city else Color(0.32, 0.35, 0.40),
				"col_accent": Color(0.16, 0.14, 0.13),
				"roof_primary": Color(0.24, 0.29, 0.36),
				"roof_accent": Color(0.86, 0.91, 0.96), # Snow-dusted eaves
				"roughness": 0.84,
				"metallic": 0.06,
				"emissive_col": Color(1.0, 0.78, 0.35),
				"emissive_str": 0.20,
				"mat_kind": "stone" if is_city else "wood",
			}
		_: # GLACIER (Permafrost Glacial Expanse)
			return {
				"wall_primary": Color(0.68, 0.76, 0.84),
				"wall_accent": Color(0.18, 0.25, 0.34),
				"col_primary": Color(0.19, 0.27, 0.37),
				"col_accent": Color(0.12, 0.17, 0.24),
				"roof_primary": Color(0.25, 0.34, 0.44),
				"roof_accent": Color(0.62, 0.78, 0.90),
				"roughness": 0.62,
				"metallic": 0.14,
				"emissive_col": Color(0.22, 0.85, 1.0),
				"emissive_str": 0.28,
				"mat_kind": "metal",
			}

static func _get_shared_material(b_type: int, s_kind: String, role_key: String, w_var: int = 0) -> ShaderMaterial:
	var w_idx: int = clampi(w_var, 0, 2)
	var cache_key := "%d_%s_%s_%d" % [b_type, s_kind, role_key, w_idx]
	if _material_cache.has(cache_key):
		return _material_cache[cache_key]

	var pal: Dictionary = get_biome_palette(b_type, s_kind)
	var c_shift: float = 0.0
	var r_shift: float = 0.0
	if w_idx == 1:
		c_shift = 0.055
		r_shift = 0.04
	elif w_idx == 2:
		c_shift = -0.075
		r_shift = 0.07

	var mod_color := func(col: Color) -> Color:
		if c_shift > 0.0:
			return col.lightened(c_shift)
		elif c_shift < 0.0:
			return col.darkened(-c_shift)
		return col

	var mat := ShaderMaterial.new()
	mat.shader = DESTRUCTIBLE_SHADER
	if role_key == "column":
		mat.set_shader_parameter("primary_color", mod_color.call(pal["col_primary"]))
		mat.set_shader_parameter("accent_color", mod_color.call(pal["col_accent"]))
		mat.set_shader_parameter("is_column_flag", 1.0)
		mat.set_shader_parameter("emissive_color", pal["emissive_col"])
		mat.set_shader_parameter("emissive_strength", float(pal["emissive_str"]))
	elif role_key == "roof":
		mat.set_shader_parameter("primary_color", mod_color.call(pal["roof_primary"]))
		mat.set_shader_parameter("accent_color", mod_color.call(pal["roof_accent"]))
		mat.set_shader_parameter("is_column_flag", 0.0)
		mat.set_shader_parameter("emissive_strength", 0.0)
	elif role_key == "rubble":
		mat.set_shader_parameter("primary_color", (pal["wall_primary"] as Color).darkened(0.45))
		mat.set_shader_parameter("accent_color", (pal["col_primary"] as Color).darkened(0.45))
		mat.set_shader_parameter("is_column_flag", 0.0)
		mat.set_shader_parameter("emissive_strength", 0.0)
	else:
		mat.set_shader_parameter("primary_color", mod_color.call(pal["wall_primary"]))
		mat.set_shader_parameter("accent_color", mod_color.call(pal["wall_accent"]))
		mat.set_shader_parameter("is_column_flag", 0.0)
		mat.set_shader_parameter("emissive_color", pal["emissive_col"])
		mat.set_shader_parameter("emissive_strength", float(pal["emissive_str"]) * 0.45)

	mat.set_shader_parameter("detail_noise_tex", DestructionNoiseAtlasClass.get_texture())
	mat.set_shader_parameter("roughness_val", clampf(float(pal["roughness"]) + r_shift, 0.25, 0.98))
	mat.set_shader_parameter("metallic_val", float(pal["metallic"]))
	_material_cache[cache_key] = mat
	return mat

static func get_prewarm_items() -> Array[Dictionary]:
	preload_assets()
	var items: Array[Dictionary] = []
	var m: Mesh = _meshes.get("wall_solid", null)
	if m:
		items.append({"mesh": m, "mat": _get_shared_material(0, "city", "wall")})
		items.append({"mesh": m, "mat": _get_shared_material(3, "city", "column")})
	return items

func setup_building(spec: Dictionary, dm: RefCounted = null, wfx: Node = null, am: Node = null, zm: Node = null, cam: Node = null) -> void:
	preload_assets()
	building_id = str(spec.get("building_id", "b_0"))
	cluster_id = str(spec.get("cluster_id", ""))
	biome_type = int(spec.get("biome_type", 0))
	settlement_kind = str(spec.get("settlement_kind", "village"))
	archetype = str(spec.get("archetype", "house"))
	spec_id = "mod_%s" % archetype
	display_name = str(spec.get("display_name", archetype.replace("_", " ").capitalize()))
	bays_x = clampi(int(spec.get("bays_x", 2)), 1, 4)
	bays_z = clampi(int(spec.get("bays_z", 1)), 1, 3)
	stories = clampi(int(spec.get("stories", 1)), 1, 4)
	footprint_shape = str(spec.get("footprint", "RECT"))
	district = str(spec.get("district", "residential"))
	ground_facade = str(spec.get("ground_facade", "storefront" if (settlement_kind == "city" and district in ["commercial", "downtown"]) else "standard"))
	var use_pitched_roof: bool = bool(spec.get("pitched_roof", settlement_kind == "village"))
	roof_style = str(spec.get("roof_style", "pitched" if use_pitched_roof else ("parapet" if settlement_kind == "city" else "flat")))
	roof_prop = str(spec.get("roof_prop", ""))
	weather_variant = absi(building_id.hash()) % 3
	building_height = float(stories) * STORY_H + 1.4
	_build_bay_height_grid()
	opening_sockets.clear()
	attached_modules.clear()

	destruction_mgr_ref = dm
	weapon_fx_ref = wfx
	audio_mgr_ref = am
	zombie_mgr_ref = zm
	camera_ref = cam

	footprint_half_extents = Vector2(float(bays_x) * BAY_SIZE * 0.5, float(bays_z) * BAY_SIZE * 0.5)
	footprint_radius = footprint_half_extents.length()

	var pal: Dictionary = get_biome_palette(biome_type, settlement_kind)
	_debris_color_wall = pal["wall_primary"]
	_debris_color_col = pal["col_primary"]

	if not building_body:
		building_body = StaticBody3D.new()
		building_body.name = "BuildingBody"
		building_body.collision_layer = 1
		building_body.collision_mask = 0
		building_body.set_meta("building_ref", self)
		add_child(building_body)

	_assemble_modular_structure(use_pitched_roof)
	_finalize_multimesh_batches()
	_apply_persisted_destruction_state()

func _build_bay_height_grid() -> void:
	_bay_stories.clear()
	for bz in range(bays_z):
		var row := PackedInt32Array()
		row.resize(bays_x)
		row.fill(stories)
		_bay_stories.append(row)

	if footprint_shape == "L_SHAPE" and bays_x >= 2 and bays_z >= 2:
		# Cut rear-right bay so ground courtyard/patio steps into L massing while (0,0) stairwell remains solid
		_bay_stories[0][bays_x - 1] = 0
	elif footprint_shape == "U_COURTYARD" and bays_x >= 3 and bays_z >= 2:
		# Open front center court facing +Z street
		_bay_stories[bays_z - 1][bays_x / 2] = 0
	elif footprint_shape == "SETBACK_TOWER" and stories >= 2 and bays_x >= 2 and bays_z >= 2:
		# Step back one corner/wing bay by 1 story for terraced skyscraper/tower silhouette
		_bay_stories[0][bays_x - 1] = stories - 1
		if bays_x >= 3:
			_bay_stories[bays_z - 1][bays_x - 1] = stories - 1

func _bay_h(bx: int, bz: int) -> int:
	if bz < 0 or bz >= _bay_stories.size():
		return 0
	var row: PackedInt32Array = _bay_stories[bz]
	if bx < 0 or bx >= row.size():
		return 0
	return row[bx]

func _assemble_modular_structure(use_pitched_roof: bool) -> void:
	var mat_wall: ShaderMaterial = _get_shared_material(biome_type, settlement_kind, "wall", weather_variant)
	var mat_col: ShaderMaterial = _get_shared_material(biome_type, settlement_kind, "column", weather_variant)
	var mat_roof: ShaderMaterial = _get_shared_material(biome_type, settlement_kind, "roof", weather_variant)

	var is_city: bool = (settlement_kind == "city")
	var col_hp: float = 340.0 if is_city else 240.0
	var wall_hp: float = 115.0 if is_city else 85.0
	var floor_hp: float = 125.0 if is_city else 95.0
	var roof_hp: float = 115.0 if is_city else 90.0

	var half_w: float = float(bays_x) * BAY_SIZE * 0.5
	var half_d: float = float(bays_z) * BAY_SIZE * 0.5

	# 1. Ground Foundation Plinths for occupied compound bays
	for bz in range(bays_z):
		var cz: float = (float(bz) + 0.5) * BAY_SIZE - half_d
		for bx in range(bays_x):
			if _bay_h(bx, bz) <= 0:
				continue
			var cx: float = (float(bx) + 0.5) * BAY_SIZE - half_w
			var pl_idx: int = _add_piece(
				BuildingPieceClass.PieceRole.PLINTH,
				0,
				false,
				false,
				"floor_plinth",
				Transform3D(Basis.IDENTITY, Vector3(cx, -0.15, cz)),
				mat_wall,
				99999.0,
				[{"origin": Vector3(0.0, -0.625, 0.0), "size": Vector3(4.16, 1.65, 4.16)}],
				Vector3(0.0, -0.15, 0.0),
				Vector3(2.08, 0.82, 2.08)
			)
			if pl_idx >= 0 and _pending_visuals.has(pl_idx):
				var pl_v: Dictionary = _pending_visuals[pl_idx]
				pl_v["local_xf"] = (pl_v["local_xf"] as Transform3D).scaled_local(Vector3(1.0, 1.8, 1.0))

	var stair_bx: int = 0
	var stair_bz: int = 0
	var has_stairs: bool = (stories >= 2) and (_bay_h(0, 0) >= stories)
	var main_door_bx: int = clampi(bays_x / 2, 0, bays_x - 1)
	var entry_key: String = "wall_recessed_entry" if (ground_facade == "recessed" or (is_city and district == "downtown")) and _meshes.has("wall_recessed_entry") else "wall_doorway"
	var front_shop_key: String = "wall_storefront" if ground_facade == "storefront" and _meshes.has("wall_storefront") else "wall_window"

	for st in range(stories):
		var base_y: float = float(st) * STORY_H

		# 2. Load-Bearing Columns around every active bay corner at story st
		for iz in range(bays_z + 1):
			var pz: float = float(iz) * BAY_SIZE - half_d
			for ix in range(bays_x + 1):
				var max_adj: int = maxi(
					maxi(_bay_h(ix - 1, iz - 1), _bay_h(ix, iz - 1)),
					maxi(_bay_h(ix - 1, iz), _bay_h(ix, iz))
				)
				if max_adj <= st:
					continue
				var px: float = float(ix) * BAY_SIZE - half_w
				var is_ground_col: bool = (st == 0)
				_add_piece(
					BuildingPieceClass.PieceRole.COLUMN,
					st,
					is_ground_col,
					true,
					"col_pillar",
					Transform3D(Basis.IDENTITY, Vector3(px, base_y, pz)),
					mat_col,
					col_hp,
					[{"origin": Vector3(0.0, 1.6, 0.0), "size": Vector3(0.54, STORY_H, 0.54)}],
					Vector3(0.0, 1.6, 0.0),
					Vector3(0.28, 1.6, 0.28),
					0.45,
					1.0
				)
				if is_ground_col:
					total_ground_columns += 1
					alive_ground_columns += 1

		# 3. Perimeter Exterior Walls around compound footprint & setback steps
		for bz in range(bays_z):
			var wz: float = (float(bz) + 0.5) * BAY_SIZE - half_d
			for bx in range(bays_x):
				if _bay_h(bx, bz) <= st:
					continue
				var wx: float = (float(bx) + 0.5) * BAY_SIZE - half_w

				# South face (+Z): outward if neighbor (bx, bz + 1) does not reach story st
				if _bay_h(bx, bz + 1) <= st:
					var is_primary_entry: bool = (st == 0 and bx == main_door_bx and (_bay_h(bx, bz + 1) == 0))
					var s_key: String
					if is_primary_entry:
						s_key = entry_key
					elif st == 0 and bz == bays_z - 1:
						s_key = front_shop_key
					elif bx % 2 == 0 or st > 0:
						s_key = "wall_window"
					else:
						s_key = "wall_solid"
					_add_wall_piece(st, s_key, Vector3(wx, base_y, wz + BAY_SIZE * 0.5), 0.0, mat_wall, wall_hp)

				# North face (-Z)
				if _bay_h(bx, bz - 1) <= st:
					var n_key: String = "wall_doorway" if (st == 0 and bays_x >= 2 and bx == bays_x - 1 and _bay_h(bx, bz - 1) == 0 and not (has_stairs and bx == stair_bx and bz == stair_bz)) else ("wall_window" if (bx % 2 == 1 or st > 0) else "wall_solid")
					_add_wall_piece(st, n_key, Vector3(wx, base_y, wz - BAY_SIZE * 0.5), PI, mat_wall, wall_hp)

				# West face (-X)
				if _bay_h(bx - 1, bz) <= st:
					var w_key: String = "wall_window" if (st > 0 or bz == 0) else "wall_solid"
					_add_wall_piece(st, w_key, Vector3(wx - BAY_SIZE * 0.5, base_y, wz), -PI * 0.5, mat_wall, wall_hp)

				# East face (+X)
				if _bay_h(bx + 1, bz) <= st:
					var e_key: String = "wall_window" if (st > 0 or bays_z > 1) else "wall_solid"
					_add_wall_piece(st, e_key, Vector3(wx + BAY_SIZE * 0.5, base_y, wz), PI * 0.5, mat_wall, wall_hp)

		# 4. Walkable Stair Ramp connecting st -> st + 1 inside intact stairwell bay (0,0)
		# Point stair ascent toward an existing adjacent upper-story bay (0,1) or (1,0), never into North -Z wall
		if has_stairs and st < stories - 1 and _bay_h(stair_bx, stair_bz) > st + 1:
			var scx: float = (float(stair_bx) + 0.5) * BAY_SIZE - half_w
			var scz: float = (float(stair_bz) + 0.5) * BAY_SIZE - half_d
			var stair_yaw: float = PI
			var stair_off := Vector3(0.0, 0.0, 0.16)
			var stair_he := Vector3(1.06, 1.65, 1.85)
			if _bay_h(stair_bx, stair_bz + 1) > st + 1:
				stair_yaw = PI
				stair_off = Vector3(0.0, 0.0, 0.16)
			elif _bay_h(stair_bx + 1, stair_bz) > st + 1:
				stair_yaw = -PI * 0.5
				stair_off = Vector3(0.16, 0.0, 0.0)
				stair_he = Vector3(1.85, 1.65, 1.06)
			var ramp_ang: float = atan2(STORY_H, 3.60)
			var ramp_len: float = sqrt(3.60 * 3.60 + STORY_H * STORY_H)
			_add_piece(
				BuildingPieceClass.PieceRole.STAIR,
				st,
				false,
				true,
				"stair_ramp",
				Transform3D(Basis(Vector3.UP, stair_yaw), Vector3(scx, base_y, scz) + stair_off),
				mat_wall,
				floor_hp,
				[{
					"origin": Vector3(0.0, STORY_H * 0.5 - 0.12, 0.0),
					"size": Vector3(2.0, 0.24, ramp_len),
					"rot_x": ramp_ang
				}],
				Vector3(0.0, 1.6, 0.0),
				stair_he,
				0.85,
				1.0
			)

		# 5. Upper Story Floor Slabs (st >= 1) leaving stairwell bay open
		if st >= 1:
			for bz in range(bays_z):
				var fz: float = (float(bz) + 0.5) * BAY_SIZE - half_d
				for bx in range(bays_x):
					if _bay_h(bx, bz) <= st:
						continue
					if has_stairs and bx == stair_bx and bz == stair_bz:
						continue
					var fx: float = (float(bx) + 0.5) * BAY_SIZE - half_w
					_add_piece(
						BuildingPieceClass.PieceRole.FLOOR,
						st,
						false,
						true,
						"floor_slab",
						Transform3D(Basis.IDENTITY, Vector3(fx, base_y, fz)),
						mat_wall,
						floor_hp,
						[{"origin": Vector3(0.0, -0.14, 0.0), "size": Vector3(4.0, 0.28, 4.0)}],
						Vector3(0.0, -0.14, 0.0),
						Vector3(2.0, 0.16, 2.0),
						0.90,
						1.0
					)

	# 6. Destructible Roof Panels at each bay's top story + optional rooftop infrastructure
	var desired_roof_key: String = "roof_flat"
	if use_pitched_roof or roof_style == "pitched":
		desired_roof_key = "roof_pitched" if (footprint_shape == "RECT" and bays_x <= 2 and bays_z <= 2) else "roof_flat"
	elif roof_style == "parapet" and _meshes.has("roof_parapet"):
		desired_roof_key = "roof_parapet"

	var roof_col_size: Vector3 = Vector3(4.24, 1.15, 4.24) if desired_roof_key == "roof_pitched" else Vector3(4.24, 0.45, 4.24)
	var roof_col_off: Vector3 = Vector3(0.0, 0.58, 0.0) if desired_roof_key == "roof_pitched" else Vector3(0.0, 0.18, 0.0)
	var roof_prop_placed: bool = false
	var chosen_r_prop: String = roof_prop
	if chosen_r_prop == "" and is_city and desired_roof_key != "roof_pitched":
		match biome_type:
			0: chosen_r_prop = "roof_water_tank" if (absi(building_id.hash()) % 2 == 0) else "roof_ac_unit"
			1: chosen_r_prop = "roof_water_tank" if (district == "commercial" or absi(building_id.hash()) % 2 == 0) else "roof_ac_unit"
			2: chosen_r_prop = "roof_comm_mast" if district == "downtown" else "roof_ac_unit"
			_: chosen_r_prop = "roof_thermal_stack" if (absi(building_id.hash()) % 2 == 0) else "roof_comm_mast"

	for bz in range(bays_z):
		var rz: float = (float(bz) + 0.5) * BAY_SIZE - half_d
		for bx in range(bays_x):
			var bh: int = _bay_h(bx, bz)
			if bh <= 0:
				continue
			var ry: float = float(bh) * STORY_H
			var rx: float = (float(bx) + 0.5) * BAY_SIZE - half_w
			var bay_roof_key: String = desired_roof_key if bh == stories else "roof_flat"
			_add_piece(
				BuildingPieceClass.PieceRole.ROOF,
				bh,
				false,
				true,
				bay_roof_key,
				Transform3D(Basis.IDENTITY, Vector3(rx, ry, rz)),
				mat_roof,
				roof_hp,
				[{"origin": roof_col_off, "size": roof_col_size}],
				roof_col_off,
				roof_col_size * 0.5,
				0.95,
				1.0
			)
			if not roof_prop_placed and bh == stories and chosen_r_prop != "" and _meshes.has(chosen_r_prop) and bay_roof_key != "roof_pitched":
				roof_prop_placed = true
				_add_piece(
					BuildingPieceClass.PieceRole.ROOF,
					bh,
					false,
					true,
					chosen_r_prop,
					Transform3D(Basis.IDENTITY, Vector3(rx, ry + 0.22, rz)),
					mat_col,
					roof_hp * 0.75,
					[{"origin": Vector3(0.0, 0.9, 0.0), "size": Vector3(1.5, 1.8, 1.5)}],
					Vector3(0.0, 0.9, 0.0),
					Vector3(0.75, 0.9, 0.75),
					0.9,
					0.8
				)

func _add_wall_piece(st: int, wall_key: String, local_pos: Vector3, yaw_y: float, mat: ShaderMaterial, wall_hp: float) -> void:
	var xf := Transform3D(Basis(Vector3.UP, yaw_y), local_pos)
	var box_specs: Array = []
	if wall_key == "wall_doorway" or wall_key == "wall_recessed_entry":
		box_specs = [
			{"origin": Vector3(-1.43, 1.225, 0.0), "size": Vector3(1.14, 2.45, 0.28)},
			{"origin": Vector3(1.43, 1.225, 0.0), "size": Vector3(1.14, 2.45, 0.28)},
			{"origin": Vector3(0.0, 2.825, 0.0), "size": Vector3(4.0, 0.75, 0.28)},
		]
	elif wall_key == "wall_storefront":
		box_specs = [
			{"origin": Vector3(-1.40, 0.39, 0.0), "size": Vector3(1.20, 0.78, 0.28)},
			{"origin": Vector3(1.40, 0.39, 0.0), "size": Vector3(1.20, 0.78, 0.28)},
			{"origin": Vector3(-1.86, 1.40, 0.0), "size": Vector3(0.24, 2.80, 0.28)},
			{"origin": Vector3(1.86, 1.40, 0.0), "size": Vector3(0.24, 2.80, 0.28)},
			{"origin": Vector3(0.0, 2.82, 0.0), "size": Vector3(4.0, 0.76, 0.28)},
		]
	elif wall_key == "wall_window":
		box_specs = [
			{"origin": Vector3(0.0, 0.525, 0.0), "size": Vector3(4.0, 1.05, 0.28)},
			{"origin": Vector3(-1.525, 1.74, 0.0), "size": Vector3(0.95, 1.36, 0.28)},
			{"origin": Vector3(1.525, 1.74, 0.0), "size": Vector3(0.95, 1.36, 0.28)},
			{"origin": Vector3(0.0, 2.80, 0.0), "size": Vector3(4.0, 0.80, 0.28)},
		]
	else:
		box_specs = [
			{"origin": Vector3(0.0, 1.60, 0.0), "size": Vector3(4.0, STORY_H, 0.28)},
		]

	var p_idx: int = _add_piece(
		BuildingPieceClass.PieceRole.WALL,
		st,
		false,
		true,
		wall_key,
		xf,
		mat,
		wall_hp,
		box_specs,
		Vector3(0.0, 1.60, 0.0),
		Vector3(2.0, 1.60, 0.16),
		1.0,
		1.0
	)
	if st == 0 and wall_key in ["wall_doorway", "wall_recessed_entry", "wall_window"]:
		var s_kind: String = "door" if (wall_key == "wall_doorway" or wall_key == "wall_recessed_entry") else "window"
		var s_y: float = 0.05 if s_kind == "door" else 1.45
		opening_sockets.append({
			"idx": opening_sockets.size(),
			"id": "op_%d" % opening_sockets.size(),
			"kind": s_kind,
			"local_pos": Vector3(local_pos.x, s_y, local_pos.z),
			"yaw": yaw_y,
			"width": 1.65 if s_kind == "door" else 2.0,
			"height": 2.35 if s_kind == "door" else 1.35,
			"piece_idx": p_idx,
			"occupied_module": null,
		})

func _add_piece(
	role: int,
	story: int,
	is_ground_col: bool,
	destructible: bool,
	mesh_key: String,
	local_xf: Transform3D,
	mat: ShaderMaterial,
	max_hp_val: float,
	col_specs: Array,
	center_off_local: Vector3,
	half_ext: Vector3,
	bullet_mult: float = 1.0,
	blast_mult: float = 1.0
) -> int:
	var piece := BuildingPieceClass.new()
	piece.piece_idx = pieces.size()
	piece.role = role
	piece.story = story
	piece.mesh_key = mesh_key
	piece.is_ground_column = is_ground_col
	piece.is_destructible = destructible
	piece.local_origin = local_xf.origin
	piece.center_local = local_xf * center_off_local
	piece.half_extents = half_ext
	piece.max_hp = max_hp_val
	piece.hp = max_hp_val
	piece.bullet_damage_mult = bullet_mult
	piece.blast_damage_mult = blast_mult
	piece.debris_color = _debris_color_col if role == BuildingPieceClass.PieceRole.COLUMN else _debris_color_wall

	var m: Mesh = _meshes.get(mesh_key, null)
	if m:
		_pending_visuals[piece.piece_idx] = {
			"piece_idx": piece.piece_idx,
			"mesh_key": mesh_key,
			"local_xf": local_xf,
			"mat": mat,
		}

	for cs_spec in col_specs:
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = cs_spec["size"]
		col.shape = box
		var c_basis: Basis = Basis.IDENTITY
		if cs_spec.has("rot_x"):
			c_basis = Basis(Vector3.RIGHT, float(cs_spec["rot_x"]))
		col.transform = local_xf * Transform3D(c_basis, cs_spec["origin"])
		col.set_meta("piece_idx", piece.piece_idx)
		building_body.add_child(col)
		piece.col_shapes.append(col)

	pieces.append(piece)
	return piece.piece_idx

func _finalize_multimesh_batches() -> void:
	var groups: Dictionary = {}
	for pid in _pending_visuals.keys():
		var item: Dictionary = _pending_visuals[pid]
		var mat_obj: Material = item["mat"]
		var m_key: String = str(item["mesh_key"])
		var g_key: String = "%s_%d" % [m_key, mat_obj.get_rid().get_id() if mat_obj != null else 0]
		if not groups.has(g_key):
			groups[g_key] = {
				"mesh_key": m_key,
				"mat": mat_obj,
				"items": [],
			}
		(groups[g_key]["items"] as Array).append(item)

	for g_key in groups.keys():
		var g: Dictionary = groups[g_key]
		var m: Mesh = _meshes.get(str(g["mesh_key"]), null)
		var g_items: Array = g["items"]
		if m == null or g_items.is_empty():
			continue

		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = m
		mm.instance_count = g_items.size()

		var m_key: String = str(g["mesh_key"])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Batch_%s" % str(g_key)
		mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		mmi.multimesh = mm
		mmi.material_override = g["mat"]
		var no_shadow: bool = (m_key == "stair_ramp" or "floor" in m_key or "plinth" in m_key or "roof_prop" in m_key)
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if no_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mmi.visibility_range_end = 480.0
		mmi.visibility_range_end_margin = 20.0
		add_child(mmi)

		var batch_idx: int = _mm_batches.size()
		_mm_batches.append({
			"mm": mm,
			"mmi": mmi,
			"mesh_key": g["mesh_key"],
			"mat": g["mat"],
		})

		for s_idx in range(g_items.size()):
			var it: Dictionary = g_items[s_idx]
			var pidx: int = int(it["piece_idx"])
			var lxf: Transform3D = it["local_xf"]
			mm.set_instance_transform(s_idx, lxf)
			mm.set_instance_custom_data(s_idx, Color(0.0, 0.0, 0.0, 0.0))
			_piece_slots[pidx] = {
				"batch_idx": batch_idx,
				"slot": s_idx,
				"local_xf": lxf,
				"mat": g["mat"],
			}
	_pending_visuals.clear()

func _set_piece_visual_state(pid: int, visible_flag: bool, dmg_ratio: float, flash_val: float) -> void:
	if not _piece_slots.has(pid):
		return
	var sl: Dictionary = _piece_slots[pid]
	var b_idx: int = int(sl["batch_idx"])
	if b_idx < 0 or b_idx >= _mm_batches.size():
		return
	var mm: MultiMesh = _mm_batches[b_idx]["mm"]
	var slot_idx: int = int(sl["slot"])
	if visible_flag:
		mm.set_instance_custom_data(slot_idx, Color(clampf(dmg_ratio, 0.0, 1.0), clampf(flash_val, 0.0, 1.0), 0.0, 0.0))
	else:
		mm.set_instance_transform(slot_idx, Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO), Vector3(0.0, -50.0, 0.0)))

func _get_fx_pool() -> Node:
	if _fx_pool_ref != null and is_instance_valid(_fx_pool_ref):
		return _fx_pool_ref
	if weapon_fx_ref != null and is_instance_valid(weapon_fx_ref) and weapon_fx_ref.has_method("_ensure_fx_pool"):
		_fx_pool_ref = weapon_fx_ref._ensure_fx_pool()
	return _fx_pool_ref

func _get_piece_archetype(piece: BuildingPieceClass) -> String:
	if piece.role == BuildingPieceClass.PieceRole.ROOF:
		return "roof"
	if biome_type == 4:
		return "ice"
	if biome_type == 2 or settlement_kind == "village":
		return "wood" if piece.role == BuildingPieceClass.PieceRole.WALL else "stone"
	if piece.role == BuildingPieceClass.PieceRole.COLUMN:
		return "concrete_slab"
	return "concrete_chunk"

func _apply_persisted_destruction_state() -> void:
	if destruction_mgr_ref == null or not destruction_mgr_ref.has_method("get_building_destruction_state"):
		return
	var state: Dictionary = destruction_mgr_ref.get_building_destruction_state(building_id)
	if state.is_empty():
		return
	if bool(state.get("collapsed", false)):
		_set_collapsed_silent()
		return
	var broken_list: Array = state.get("broken_indices", [])
	for idx_v in broken_list:
		var idx: int = int(idx_v)
		if idx >= 0 and idx < pieces.size():
			_break_piece_silent(pieces[idx])

func _break_piece_silent(piece: BuildingPieceClass) -> void:
	if piece.broken or not piece.is_destructible:
		return
	piece.broken = true
	piece.hp = 0.0
	_set_piece_visual_state(piece.piece_idx, false, 1.0, 0.0)
	for col in piece.col_shapes:
		if is_instance_valid(col):
			col.disabled = true
			col.shape = null
	if piece.role == BuildingPieceClass.PieceRole.COLUMN and piece.is_ground_column:
		alive_ground_columns = maxi(0, alive_ground_columns - 1)

func _set_collapsed_silent() -> void:
	is_collapsed = true
	alive_ground_columns = 0
	for p in pieces:
		p.broken = true
		p.hp = 0.0
		for col in p.col_shapes:
			if is_instance_valid(col):
				col.disabled = true
				col.shape = null
	for b in _mm_batches:
		var mmi: MultiMeshInstance3D = b["mmi"]
		if is_instance_valid(mmi):
			mmi.visible = false
	_spawn_rubble_mounds()

func resolve_piece_index_from_shape(shape_idx: int) -> int:
	if shape_idx < 0 or not building_body or not is_instance_valid(building_body):
		return -1
	var owner_id: int = building_body.shape_find_owner(shape_idx)
	if owner_id < 0:
		return -1
	var col_obj: Object = building_body.shape_owner_get_owner(owner_id)
	if col_obj and col_obj.has_meta("piece_idx"):
		return int(col_obj.get_meta("piece_idx"))
	return -1

func apply_piece_damage(piece_idx: int, raw_damage: float, hit_pos: Vector3, source_kind: String) -> Dictionary:
	if is_collapsed or piece_idx < 0 or piece_idx >= pieces.size():
		return {"hit": false, "broken": false, "collapsed": is_collapsed}
	var piece: BuildingPieceClass = pieces[piece_idx]
	if piece.broken or not piece.is_destructible:
		return {"hit": false, "broken": false, "collapsed": is_collapsed}

	var dmg_dealt: float = piece.apply_damage(raw_damage, source_kind)
	piece.hit_flash_timer = 0.14
	_set_piece_visual_state(piece.piece_idx, true, piece.get_damage_ratio(), 1.0)
	if not _flashing_pieces.has(piece):
		_flashing_pieces.append(piece)
		set_process(true)

	var piece_world: Vector3 = to_global(piece.center_local)
	var up_dir: Vector3 = piece_world.normalized() if piece_world.length_squared() > 1.0 else Vector3.UP
	var broke_now: bool = false
	var collapsed_now: bool = false

	if piece.hp <= 0.0:
		broke_now = true
		_break_piece_internal(piece, hit_pos if hit_pos != Vector3.ZERO else piece_world, up_dir)
		if piece.role == BuildingPieceClass.PieceRole.COLUMN and piece.is_ground_column:
			if alive_ground_columns <= 0:
				collapsed_now = true
				_trigger_structural_collapse()
			else:
				if audio_mgr_ref and audio_mgr_ref.has_method("play_vehicle_crash_sfx"):
					audio_mgr_ref.play_vehicle_crash_sfx(11.0, piece_world)
				if camera_ref and "shake_trauma" in camera_ref:
					camera_ref.shake_trauma = minf(float(camera_ref.shake_trauma) + 0.16, 1.0)

	return {
		"hit": dmg_dealt > 0.0,
		"broken": broke_now,
		"collapsed": collapsed_now,
		"role": piece.role,
		"is_ground_column": piece.is_ground_column,
		"alive_ground_columns": alive_ground_columns,
		"debris_color": piece.debris_color,
	}

func apply_explosion_damage(impact_pos: Vector3, blast_radius: float, base_damage: float) -> Dictionary:
	if is_collapsed:
		return {"pieces_hit": 0, "pieces_broken": 0, "collapsed": true}

	var local_impact: Vector3 = to_local(impact_pos)
	var p_up: Vector3 = impact_pos.normalized() if impact_pos.length_squared() > 1.0 else Vector3.UP
	var hit_cnt: int = 0
	var broke_cnt: int = 0
	var broke_column: bool = false

	for piece in pieces:
		if piece.broken or not piece.is_destructible:
			continue
		# Closest point on piece bounding box in building-local space
		var diff: Vector3 = (local_impact - piece.center_local).abs() - piece.half_extents
		var closest_d: float = Vector3(maxf(diff.x, 0.0), maxf(diff.y, 0.0), maxf(diff.z, 0.0)).length()
		if closest_d > blast_radius:
			continue

		var falloff: float = clampf(1.0 - (closest_d / maxf(blast_radius, 0.1)) * 0.72, 0.25, 1.0)
		piece.apply_damage(base_damage * falloff, "rpg")
		hit_cnt += 1
		piece.hit_flash_timer = 0.14
		_set_piece_visual_state(piece.piece_idx, true, piece.get_damage_ratio(), 1.0)
		if not _flashing_pieces.has(piece):
			_flashing_pieces.append(piece)

		if piece.hp <= 0.0:
			broke_cnt += 1
			var pw: Vector3 = to_global(piece.center_local)
			_break_piece_internal(piece, pw, p_up)
			if piece.role == BuildingPieceClass.PieceRole.COLUMN and piece.is_ground_column:
				broke_column = true

	var collapsed_now: bool = false
	if broke_column and not is_collapsed:
		if alive_ground_columns <= 0:
			collapsed_now = true
			_trigger_structural_collapse()
		else:
			if audio_mgr_ref and audio_mgr_ref.has_method("play_vehicle_crash_sfx"):
				audio_mgr_ref.play_vehicle_crash_sfx(12.0, impact_pos)
			if camera_ref and "shake_trauma" in camera_ref:
				camera_ref.shake_trauma = minf(float(camera_ref.shake_trauma) + 0.18, 1.0)

	return {
		"pieces_hit": hit_cnt,
		"pieces_broken": broke_cnt,
		"collapsed": collapsed_now,
		"alive_ground_columns": alive_ground_columns,
	}

func _break_piece_internal(piece: BuildingPieceClass, fx_pos: Vector3, up_dir: Vector3) -> void:
	piece.broken = true
	piece.hp = 0.0
	_set_piece_visual_state(piece.piece_idx, false, 1.0, 0.0)
	for col in piece.col_shapes:
		if is_instance_valid(col):
			col.disabled = true
			col.shape = null

	if piece.role == BuildingPieceClass.PieceRole.COLUMN and piece.is_ground_column:
		alive_ground_columns = maxi(0, alive_ground_columns - 1)

	if destruction_mgr_ref != null and destruction_mgr_ref.has_method("mark_building_piece_broken"):
		destruction_mgr_ref.mark_building_piece_broken(building_id, piece.piece_idx)

	var fx_pool = _get_fx_pool()
	if fx_pool != null:
		if piece.role != BuildingPieceClass.PieceRole.PLINTH and _piece_slots.has(piece.piece_idx):
			var sl: Dictionary = _piece_slots[piece.piece_idx]
			var out_v: Vector3 = (to_global(piece.center_local) - fx_pos).normalized()
			if out_v.length_squared() < 0.05:
				out_v = up_dir
			fx_pool.spawn_dynamic_rigid(
				_meshes.get(piece.mesh_key, null),
				global_transform * (sl["local_xf"] as Transform3D),
				piece.half_extents,
				out_v * randf_range(4.5, 9.5) + up_dir * randf_range(2.2, 5.2),
				Vector3(randf_range(-4.0, 4.0), randf_range(-4.0, 4.0), randf_range(-4.0, 4.0)),
				42.0,
				sl["mat"],
				3.4
			)
		var cnt: int = 8 if piece.role == BuildingPieceClass.PieceRole.COLUMN else 5
		fx_pool.spawn_shard_burst(fx_pos, up_dir, cnt, _get_piece_archetype(piece), 12.5, Vector2(0.22, 0.50), 0.75, piece.debris_color)
	elif weapon_fx_ref and is_instance_valid(weapon_fx_ref) and weapon_fx_ref.has_method("spawn_debris_burst"):
		var cnt_f: int = 8 if piece.role == BuildingPieceClass.PieceRole.COLUMN else 6
		weapon_fx_ref.spawn_debris_burst(fx_pos, up_dir, cnt_f, piece.debris_color, 11.5, Vector2(0.16, 0.38))

	if weapon_fx_ref and is_instance_valid(weapon_fx_ref) and weapon_fx_ref.has_method("spawn_smoke_puff"):
		weapon_fx_ref.spawn_smoke_puff(
			fx_pos,
			0.75,
			2.35,
			0.95,
			up_dir * 1.4,
			Color(0.45, 0.43, 0.40, 0.70),
			Color(0.22, 0.21, 0.20, 0.78),
			Color(1.0, 0.45, 0.10, 1.0),
			0.0,
			0.85
		)

	if audio_mgr_ref and audio_mgr_ref.has_method("play_bullet_impact_sfx"):
		audio_mgr_ref.play_bullet_impact_sfx(fx_pos, false, piece.role == BuildingPieceClass.PieceRole.COLUMN)

	for s in opening_sockets:
		if int(s.get("piece_idx", -1)) == piece.piece_idx:
			var occ = s.get("occupied_module")
			if occ != null and is_instance_valid(occ) and occ.has_method("apply_damage"):
				occ.apply_damage(9999.0, "collapse", fx_pos)
			s["occupied_module"] = null
	notify_shelter_changed()
	piece_broken.emit(self, piece)

func _trigger_structural_collapse() -> void:
	if is_collapsed:
		return
	is_collapsed = true
	alive_ground_columns = 0

	if destruction_mgr_ref != null and destruction_mgr_ref.has_method("mark_building_collapsed"):
		destruction_mgr_ref.mark_building_collapsed(building_id)

	var b_center: Vector3 = global_position
	var p_up: Vector3 = b_center.normalized() if b_center.length_squared() > 1.0 else Vector3.UP
	var fx_pool = _get_fx_pool()
	var falling_budget: int = 5
	if fx_pool != null and fx_pool.perf_monitor_ref != null and fx_pool.perf_monitor_ref.has_method("get_max_active_rigids"):
		falling_budget = clampi(int(fx_pool.perf_monitor_ref.get_max_active_rigids()) / 2, 2, 6)

	for piece in pieces:
		for col in piece.col_shapes:
			if is_instance_valid(col):
				col.disabled = true
				col.shape = null
		if piece.broken:
			continue
		piece.broken = true
		piece.hp = 0.0

		if piece.role == BuildingPieceClass.PieceRole.PLINTH:
			continue

		if fx_pool != null and falling_budget > 0 and _piece_slots.has(piece.piece_idx) and piece.role in [BuildingPieceClass.PieceRole.FLOOR, BuildingPieceClass.PieceRole.ROOF, BuildingPieceClass.PieceRole.WALL, BuildingPieceClass.PieceRole.COLUMN]:
			falling_budget -= 1
			var sl: Dictionary = _piece_slots[piece.piece_idx]
			var out_dir: Vector3 = (to_global(piece.center_local) - b_center).slide(p_up)
			if out_dir.length_squared() < 0.04:
				out_dir = Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)).slide(p_up)
			out_dir = out_dir.normalized() if out_dir.length_squared() > 0.001 else Vector3.FORWARD
			var vel: Vector3 = out_dir * randf_range(3.2, 7.8) + p_up * randf_range(1.8, 5.2)
			var ang := Vector3(randf_range(-3.5, 3.5), randf_range(-2.8, 2.8), randf_range(-3.5, 3.5))
			fx_pool.spawn_dynamic_rigid(
				_meshes.get(piece.mesh_key, null),
				global_transform * (sl["local_xf"] as Transform3D),
				piece.half_extents,
				vel,
				ang,
				48.0,
				sl["mat"],
				4.0
			)

	for b in _mm_batches:
		var mmi: MultiMeshInstance3D = b["mmi"]
		if is_instance_valid(mmi):
			mmi.visible = false

	_spawn_rubble_mounds()

	if fx_pool != null:
		fx_pool.spawn_shard_burst(b_center + p_up * 1.4, p_up, 16, _get_piece_archetype(pieces[0]) if not pieces.is_empty() else "concrete_chunk", 15.0, Vector2(0.28, 0.65), maxf(1.2, footprint_radius * 0.55), _debris_color_wall)

	# Large dust cloud & debris burst across building footprint
	if weapon_fx_ref and is_instance_valid(weapon_fx_ref):
		if weapon_fx_ref.has_method("spawn_debris_burst") and fx_pool == null:
			weapon_fx_ref.spawn_debris_burst(b_center + p_up * 1.4, p_up, 18, _debris_color_wall, 15.0, Vector2(0.24, 0.56))
		if weapon_fx_ref.has_method("spawn_smoke_puff"):
			for k in range(5):
				var ang: float = float(k) * TAU / 5.0
				var tangent: Vector3 = (global_transform.basis.x * cos(ang) + global_transform.basis.z * sin(ang)) * (footprint_radius * 0.45)
				weapon_fx_ref.spawn_smoke_puff(
					b_center + tangent + p_up * randf_range(0.8, 2.8),
					1.6,
					clampf(footprint_radius * 0.95, 4.5, 8.5),
					randf_range(1.9, 2.7),
					p_up * randf_range(1.8, 3.4) + tangent.normalized() * 1.5,
					Color(0.38, 0.36, 0.34, 0.85),
					Color(0.16, 0.15, 0.15, 0.90),
					Color(1.0, 0.45, 0.10, 1.0),
					0.0,
					1.1
				)

	if audio_mgr_ref and audio_mgr_ref.has_method("play_explosion_sfx"):
		audio_mgr_ref.play_explosion_sfx(b_center)
	if camera_ref and "shake_trauma" in camera_ref:
		camera_ref.shake_trauma = minf(float(camera_ref.shake_trauma) + 0.72, 1.0)
	if zombie_mgr_ref and zombie_mgr_ref.has_method("apply_explosion_damage"):
		zombie_mgr_ref.apply_explosion_damage(b_center, footprint_radius + 2.5, 9999.0, 22.0, true)

	for m in attached_modules.duplicate():
		if is_instance_valid(m) and m.has_method("apply_damage"):
			m.apply_damage(9999.0, "collapse", b_center)
	attached_modules.clear()
	notify_shelter_changed()
	building_collapsed.emit(self)

func _spawn_rubble_mounds() -> void:
	if not _rubble_nodes.is_empty():
		return
	preload_assets()
	var half_w: float = float(bays_x) * BAY_SIZE * 0.5
	var half_d: float = float(bays_z) * BAY_SIZE * 0.5
	if _rubble_scene != null:
		for bz in range(bays_z):
			var cz: float = (float(bz) + 0.5) * BAY_SIZE - half_d
			for bx in range(bays_x):
				if _bay_h(bx, bz) <= 0:
					continue
				var cx: float = (float(bx) + 0.5) * BAY_SIZE - half_w
				var mound := _rubble_scene.instantiate() as Node3D
				if mound == null:
					continue
				mound.position = Vector3(cx, 0.0, cz)
				mound.rotation.y = float((bx * 37 + bz * 73) % 6) * 1.04
				add_child(mound)
				_rubble_nodes.append(mound)
		return
	var r_mesh: Mesh = _meshes.get("rubble_mound", null)
	if not r_mesh:
		return
	var r_mat: ShaderMaterial = _get_shared_material(biome_type, settlement_kind, "rubble", weather_variant)
	for bz in range(bays_z):
		var cz2: float = (float(bz) + 0.5) * BAY_SIZE - half_d
		for bx in range(bays_x):
			if _bay_h(bx, bz) <= 0:
				continue
			var cx2: float = (float(bx) + 0.5) * BAY_SIZE - half_w
			var rm := MeshInstance3D.new()
			rm.mesh = r_mesh
			rm.material_override = r_mat
			rm.position = Vector3(cx2, 0.0, cz2)
			rm.rotation.y = float((bx * 37 + bz * 73) % 6) * 1.04
			rm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(rm)
			_rubble_nodes.append(rm)

func _process(delta: float) -> void:
	if _flashing_pieces.is_empty():
		set_process(false)
		return
	for i in range(_flashing_pieces.size() - 1, -1, -1):
		var p: BuildingPieceClass = _flashing_pieces[i]
		p.hit_flash_timer -= delta
		if p.hit_flash_timer <= 0.0 or p.broken:
			if not p.broken:
				_set_piece_visual_state(p.piece_idx, true, p.get_damage_ratio(), 0.0)
			_flashing_pieces.remove_at(i)
		else:
			_set_piece_visual_state(p.piece_idx, true, p.get_damage_ratio(), clampf(p.hit_flash_timer / 0.14, 0.0, 1.0))
	if _flashing_pieces.is_empty():
		set_process(false)

func is_point_inside_footprint(world_pos: Vector3, margin: float = 1.5) -> bool:
	var max_r: float = footprint_radius + margin + float(stories) * STORY_H * 0.5 + 2.0
	if global_position.distance_squared_to(world_pos) > max_r * max_r:
		return false
	var lp: Vector3 = to_local(world_pos)
	if lp.y < -2.0 or lp.y > float(stories) * STORY_H + 2.0:
		return false
	if absf(lp.x) > footprint_half_extents.x + margin or absf(lp.z) > footprint_half_extents.y + margin:
		return false
	if _bay_stories.is_empty():
		return true
	var bx: int = clampi(int(floor((lp.x + footprint_half_extents.x) / BAY_SIZE)), 0, bays_x - 1)
	var bz: int = clampi(int(floor((lp.z + footprint_half_extents.y) / BAY_SIZE)), 0, bays_z - 1)
	return _bay_h(bx, bz) > 0

func is_point_inside_interior(world_pos: Vector3, margin: float = 0.15) -> bool:
	if is_collapsed:
		return false
	var max_r: float = footprint_radius + margin + float(stories) * STORY_H * 0.5 + 2.0
	if global_position.distance_squared_to(world_pos) > max_r * max_r:
		return false
	var lp: Vector3 = to_local(world_pos)
	if absf(lp.x) > maxf(0.5, footprint_half_extents.x - 0.35 + margin) or absf(lp.z) > maxf(0.5, footprint_half_extents.y - 0.35 + margin):
		return false
	if lp.y < -0.5:
		return false
	if _bay_stories.is_empty():
		return lp.y <= float(stories) * STORY_H + 0.4
	var bx: int = clampi(int(floor((lp.x + footprint_half_extents.x) / BAY_SIZE)), 0, bays_x - 1)
	var bz: int = clampi(int(floor((lp.z + footprint_half_extents.y) / BAY_SIZE)), 0, bays_z - 1)
	var bh: int = _bay_h(bx, bz)
	return bh > 0 and lp.y <= float(bh) * STORY_H + 0.4

func get_world_test_points() -> Array[Vector3]:
	return [to_global(Vector3(0.0, 0.25, 0.0))]

func register_module(mod: Node, socket_idx: int = -1) -> void:
	if not is_instance_valid(mod):
		return
	if not attached_modules.has(mod):
		attached_modules.append(mod)
	if socket_idx >= 0 and socket_idx < opening_sockets.size():
		opening_sockets[socket_idx]["occupied_module"] = mod
	notify_shelter_changed()

func unregister_module(mod: Node) -> void:
	attached_modules.erase(mod)
	for s in opening_sockets:
		if s.get("occupied_module") == mod:
			s["occupied_module"] = null
	notify_shelter_changed()

func notify_shelter_changed() -> void:
	shelter_state_changed.emit(self, get_shelter_status())

func get_opening_sockets() -> Array[Dictionary]:
	return opening_sockets

func get_opening_world_transform(socket_idx: int) -> Transform3D:
	if socket_idx < 0 or socket_idx >= opening_sockets.size():
		return global_transform
	var s: Dictionary = opening_sockets[socket_idx]
	var local_xf := Transform3D(Basis(Vector3.UP, float(s["yaw"])), s["local_pos"])
	return global_transform * local_xf

func find_nearest_opening_socket(world_pos: Vector3, allowed_kinds: Array, max_dist: float = 2.4) -> Dictionary:
	if is_collapsed:
		return {}
	var best_idx: int = -1
	var best_d: float = max_dist
	for i in range(opening_sockets.size()):
		var s: Dictionary = opening_sockets[i]
		var pidx: int = int(s.get("piece_idx", -1))
		if pidx >= 0 and pidx < pieces.size() and pieces[pidx].broken:
			continue
		if not allowed_kinds.is_empty() and not allowed_kinds.has(str(s["kind"])):
			continue
		var occ = s.get("occupied_module")
		if occ != null and is_instance_valid(occ) and not bool(occ.get("is_broken")):
			continue
		var wp: Vector3 = to_global(s["local_pos"])
		var d: float = wp.distance_to(world_pos)
		if d <= best_d:
			best_d = d
			best_idx = i
	if best_idx < 0:
		return {}
	return {
		"socket_idx": best_idx,
		"socket": opening_sockets[best_idx],
		"world_transform": get_opening_world_transform(best_idx),
		"distance": best_d,
	}

func get_shelter_status() -> Dictionary:
	var intact_ops: int = 0
	var sealed_ops: int = 0
	for s in opening_sockets:
		var pidx: int = int(s.get("piece_idx", -1))
		if pidx >= 0 and pidx < pieces.size() and pieces[pidx].broken:
			continue
		intact_ops += 1
		var s_world: Vector3 = to_global(s["local_pos"])
		var occ = s.get("occupied_module")
		var covered: bool = false
		if occ != null and is_instance_valid(occ) and not bool(occ.get("is_broken")):
			covered = bool(occ.is_blocking_entry()) if occ.has_method("is_blocking_entry") else true
		if not covered:
			for m in attached_modules:
				if not is_instance_valid(m) or bool(m.get("is_broken")):
					continue
				if m.has_method("is_blocking_entry") and bool(m.is_blocking_entry()):
					if (m as Node3D).global_position.distance_to(s_world) <= 1.35:
						covered = true
						break
		if covered:
			sealed_ops += 1

	var has_bed: bool = false
	var has_workbench: bool = false
	var has_light: bool = false
	var mod_count: int = 0
	for i in range(attached_modules.size() - 1, -1, -1):
		var m = attached_modules[i]
		if not is_instance_valid(m) or bool(m.get("is_broken")):
			attached_modules.remove_at(i)
			continue
		mod_count += 1
		var mk: String = str(m.get("module_id"))
		if mk == "living_bed":
			has_bed = true
		elif mk == "living_workbench":
			has_workbench = true
		elif mk == "living_lantern":
			has_light = true

	var is_sealed: bool = (not is_collapsed) and ((intact_ops == 0) or (sealed_ops >= intact_ops))
	return {
		"building_id": building_id,
		"display_name": display_name,
		"total_openings": intact_ops,
		"sealed_openings": sealed_ops,
		"is_sealed": is_sealed,
		"has_bed": has_bed,
		"has_workbench": has_workbench,
		"has_light": has_light,
		"module_count": mod_count,
		"is_claimed_safehouse": has_bed and not is_collapsed,
		"is_secured": is_sealed and has_bed,
	}

func apply_vehicle_impact_at(impact_pos: Vector3, speed_kmh: float, dv_mag: float) -> Dictionary:
	if is_collapsed or speed_kmh < 20.0 or dv_mag < 2.8:
		return {"hit": false, "broken_pieces": 0, "collapsed": false}
	var dmg: float = clampf((speed_kmh - 14.0) * 4.5 + dv_mag * 11.0, 40.0, 380.0)
	var local_imp: Vector3 = to_local(impact_pos)
	var p_up: Vector3 = global_transform.basis.y.normalized()
	var hit_cnt: int = 0
	var broke_cnt: int = 0
	var broke_col: bool = false
	for piece in pieces:
		if piece.broken or not piece.is_destructible:
			continue
		var diff: Vector3 = (local_imp - piece.center_local).abs() - piece.half_extents
		var cd: float = Vector3(maxf(diff.x, 0.0), maxf(diff.y, 0.0), maxf(diff.z, 0.0)).length()
		if cd > 3.2:
			continue
		var fall: float = clampf(1.0 - (cd / 3.2) * 0.60, 0.35, 1.0)
		piece.apply_damage(dmg * fall, "vehicle")
		hit_cnt += 1
		piece.hit_flash_timer = 0.14
		_set_piece_visual_state(piece.piece_idx, true, piece.get_damage_ratio(), 1.0)
		if not _flashing_pieces.has(piece):
			_flashing_pieces.append(piece)
		if piece.hp <= 0.0:
			broke_cnt += 1
			_break_piece_internal(piece, to_global(piece.center_local), p_up)
			if piece.role == BuildingPieceClass.PieceRole.COLUMN and piece.is_ground_column:
				broke_col = true
	var collapsed_now: bool = false
	if broke_col and not is_collapsed and alive_ground_columns <= 0:
		collapsed_now = true
		_trigger_structural_collapse()
	return {
		"hit": hit_cnt > 0,
		"broken_pieces": broke_cnt,
		"collapsed": collapsed_now,
	}
