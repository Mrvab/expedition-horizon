class_name ExpeditionMap
extends CanvasLayer

## ExpeditionMap
## Stylized topographic Cartographer's Spherical Survey Radar & Globe Telemetry
## with real-time Fog-of-War exploration, discovered landmark POIs, compass heading,
## spherical latitude/longitude GPS, and player vehicle tracker.
## Press 'M' to open and close.

@export var radar_range: float = 1800.0 # Maximum display radius in surface meters
@export var exploration_reveal_radius: float = 250.0 # Meters around player to clear fog

const EcoTypes = preload("res://scripts/ecosystem/ecosystem_types.gd")
var target_vehicle: Node3D
var biome_manager: RefCounted
var ecosystem_sim: RefCounted = null

var is_open: bool = false
var explored_cells: Dictionary = {} # Vector2i (lat_deg, lon_deg) -> true
var landmark_pois: Array[Dictionary] = []
var settlement_pois: Array[Dictionary] = []
var camp_pois: Array[Dictionary] = []
var road_polylines: Array[Dictionary] = []
var safehouse_marker_dir: Vector3 = Vector3.ZERO
var safehouse_marker_name: String = "Safe-House"

func set_safehouse_marker(unit_dir: Vector3, label: String = "Safe-House") -> void:
	safehouse_marker_dir = unit_dir.normalized() if unit_dir.length_squared() > 0.1 else Vector3.ZERO
	safehouse_marker_name = label
	if map_viewport_rect:
		map_viewport_rect.queue_redraw()

# Fallback icons for canonical landmarks & ancient infrastructure relics
const LANDMARK_ICONS: Dictionary = {
	"Boreas Firewatch Lookout": "🗼",
	"Deep-Range Radar Observatory": "📡",
	"Overgrown Step Pyramid Ruins": "🏛️",
	"Emerald Riverbank Grove": "🌸",
	"Crashed Bush Plane": "🛩️",
	"Chasm Rock Landbridge": "🪨",
	"Ancient Sandstone Arch": "⛩️",
	"Hidden Pine Ridge Cabin": "🛖",
	"Alpine Summit Lodge": "🏔️",
	"Amber Trading Outpost": "⛺",
	"Atmospheric Scrubber Alpha": "🏭",
	"Collapsed Monorail Viaduct": "🚝",
	"Flooded Seed Vault 07": "🚪",
	"Solar Collector Array": "🔆",
	"Exodus Ark Launch Cradle": "🚀",
	"Old World Highway Overpass": "🛣️"
}

# UI Subnodes
var map_panel: PanelContainer
var map_viewport_rect: Control
var header_label: Label
var coords_label: Label
var stats_label: Label
var legend_label: Label

# Cached Topographic Survey Radar buffers
const TOPO_RES: int = 112
var _topo_img: Image
var _topo_tex: ImageTexture
var _last_topo_dir: Vector3 = Vector3.ZERO
var _last_topo_fwd: Vector3 = Vector3.ZERO
var _last_topo_ms: int = -10000
var _topo_heights: PackedFloat32Array = PackedFloat32Array()
var _topo_colors: PackedColorArray = PackedColorArray()
var _topo_bytes: PackedByteArray = PackedByteArray()
var _map_redraw_accum: float = 0.0
var _last_coords_key: Vector3i = Vector3i(999999, 999999, 999999)

func _ready() -> void:
	layer = 12
	visible = false
	_create_map_ui()

func set_context(vehicle: Node3D, biome_mgr: RefCounted) -> void:
	target_vehicle = vehicle
	biome_manager = biome_mgr
	_init_landmarks()

func set_ecosystem_sim(eco_sim: RefCounted) -> void:
	ecosystem_sim = eco_sim
	if is_open and map_viewport_rect:
		map_viewport_rect.queue_redraw()

func invalidate_topo_cache() -> void:
	_last_topo_ms = -10000
	_last_topo_dir = Vector3.ZERO
	if is_open and map_viewport_rect:
		_refresh_topo_texture(true)
		map_viewport_rect.queue_redraw()

func reset_for_new_seed(new_biome_mgr: RefCounted) -> void:
	biome_manager = new_biome_mgr
	explored_cells.clear()
	_init_landmarks()
	invalidate_topo_cache()
	update_exploration()

func _init_landmarks() -> void:
	landmark_pois.clear()
	settlement_pois.clear()
	camp_pois.clear()
	road_polylines = []
	if biome_manager and "PLANET_LANDMARKS" in biome_manager:
		for l in biome_manager.PLANET_LANDMARKS:
			var l_name: String = l.get("name", "Landmark")
			var icon: String = LANDMARK_ICONS.get(l_name, "📍")
			landmark_pois.append({
				"name": l_name,
				"dir": (l.get("dir", Vector3.UP) as Vector3).normalized(),
				"elevation": l.get("elevation", 20.0),
				"icon": icon,
				"discovered": false
			})
	if biome_manager and biome_manager.has_method("get_settlement_clusters"):
		for s in biome_manager.get_settlement_clusters():
			var is_city: bool = (str(s.get("kind", "village")) == "city")
			settlement_pois.append({
				"name": str(s.get("name", "Settlement")),
				"kind": str(s.get("kind", "village")),
				"biome_key": str(s.get("biome_key", "")),
				"dir": (s.get("dir", Vector3.UP) as Vector3).normalized(),
				"elevation": float(s.get("elevation", 20.0)),
				"icon": "🏙️" if is_city else "🏘️",
				"discovered": false,
			})
	if biome_manager and biome_manager.has_method("get_looter_camps"):
		for cp in biome_manager.get_looter_camps():
			camp_pois.append({
				"name": str(cp.get("name", "Looter Camp")),
				"biome_key": str(cp.get("biome_key", "")),
				"dir": (cp.get("dir", Vector3.UP) as Vector3).normalized(),
				"elevation": float(cp.get("elevation", 20.0)),
				"icon": "⛺",
				"discovered": false,
			})
	if biome_manager and "road_network" in biome_manager and biome_manager.road_network != null and biome_manager.road_network.has_method("get_map_polylines"):
		road_polylines = biome_manager.road_network.get_map_polylines().duplicate()

func _create_map_ui() -> void:
	var root: Control = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)

	# Background dim overlay
	var bg_dim: ColorRect = ColorRect.new()
	bg_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg_dim.color = Color(0.04, 0.06, 0.08, 0.82)
	root.add_child(bg_dim)

	# Main Map Frame
	map_panel = PanelContainer.new()
	map_panel.clip_contents = true
	map_panel.set_anchors_preset(Control.PRESET_CENTER)
	map_panel.offset_left = -440
	map_panel.offset_right = 440
	map_panel.offset_top = -260
	map_panel.offset_bottom = 260
	
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.09, 0.13, 0.96)
	style.corner_radius_top_left = 14
	style.corner_radius_top_right = 14
	style.corner_radius_bottom_left = 14
	style.corner_radius_bottom_right = 14
	style.border_width_left = 2
	style.border_width_top = 2
	style.border_width_right = 2
	style.border_width_bottom = 2
	style.border_color = Color(0.2, 0.8, 1.0, 0.5)
	map_panel.add_theme_stylebox_override("panel", style)
	root.add_child(map_panel)

	var vb: VBoxContainer = VBoxContainer.new()
	map_panel.add_child(vb)

	# Header Bar
	var hb_top: HBoxContainer = HBoxContainer.new()
	hb_top.custom_minimum_size = Vector2(0, 42)
	vb.add_child(hb_top)

	header_label = Label.new()
	header_label.text = "🌐  PLANETARY TOPOGRAPHIC SURVEY RADAR"
	header_label.add_theme_font_size_override("font_size", 16)
	header_label.add_theme_color_override("font_color", Color(0.35, 0.9, 1.0))
	hb_top.add_child(header_label)

	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb_top.add_child(spacer)

	coords_label = Label.new()
	coords_label.text = "GPS: LAT: +00.0°  |  LON: +000.0°  |  ALT: 00m"
	coords_label.add_theme_font_size_override("font_size", 13)
	coords_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))
	hb_top.add_child(coords_label)

	# Map Canvas (custom drawn)
	map_viewport_rect = Control.new()
	map_viewport_rect.clip_contents = true
	map_viewport_rect.custom_minimum_size = Vector2(840, 410)
	map_viewport_rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_viewport_rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_viewport_rect.draw.connect(_on_draw_map)
	vb.add_child(map_viewport_rect)

	# Bottom Footer Bar
	var hb_bot: HBoxContainer = HBoxContainer.new()
	hb_bot.custom_minimum_size = Vector2(0, 36)
	vb.add_child(hb_bot)

	stats_label = Label.new()
	stats_label.text = "Discovered Landmarks: 0 / 10  ·  Global Exploration: 0.0%"
	stats_label.add_theme_font_size_override("font_size", 12)
	stats_label.add_theme_color_override("font_color", Color(0.7, 0.75, 0.85))
	hb_bot.add_child(stats_label)

	var spacer2: Control = Control.new()
	spacer2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb_bot.add_child(spacer2)

	legend_label = Label.new()
	legend_label.text = "Green: Jungle | Amber: Canyon | Slate: Alpine | Ice: Glacier | Blue: Water · ◇City ○Village · [M/ESC]"
	legend_label.add_theme_font_size_override("font_size", 10)
	legend_label.add_theme_color_override("font_color", Color(0.68, 0.85, 0.78))
	hb_bot.add_child(legend_label)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_M:
			toggle_map()
			get_viewport().set_input_as_handled()
		elif is_open and event.keycode == KEY_ESCAPE:
			toggle_map()
			get_viewport().set_input_as_handled()

func toggle_map() -> void:
	is_open = not is_open
	visible = is_open
	if is_open:
		_last_topo_ms = -10000
		update_exploration()
		_refresh_topo_texture(true)
		map_viewport_rect.queue_redraw()

func _process(delta: float) -> void:
	if not target_vehicle or not is_instance_valid(target_vehicle):
		return

	var p_pos: Vector3 = target_vehicle.global_position
	var r: float = p_pos.length()
	var lat_deg: float = rad_to_deg(asin(clampf(p_pos.y / maxf(r, 0.001), -1.0, 1.0)))
	var lon_deg: float = rad_to_deg(atan2(p_pos.x, p_pos.z))
	var planet_r: float = biome_manager.PLANET_RADIUS if (biome_manager and "PLANET_RADIUS" in biome_manager) else 3000.0
	var alt_m: float = r - planet_r

	var cell: Vector2i = Vector2i(int(round(lat_deg * 0.2)), int(round(lon_deg * 0.2)))
	if not explored_cells.has(cell):
		update_exploration()

	if is_open:
		var ck := Vector3i(int(round(lat_deg * 10.0)), int(round(lon_deg * 10.0)), int(alt_m))
		if ck != _last_coords_key:
			_last_coords_key = ck
			coords_label.text = "GPS: LAT: %+05.1f°  |  LON: %+06.1f°  |  ALT: %dm" % [lat_deg, lon_deg, int(alt_m)]
		_map_redraw_accum += delta
		if _map_redraw_accum >= 0.066:
			_map_redraw_accum = 0.0
			map_viewport_rect.queue_redraw()

func update_exploration() -> void:
	if not target_vehicle or not is_instance_valid(target_vehicle):
		return

	var p_pos: Vector3 = target_vehicle.global_position
	var p_dir: Vector3 = p_pos.normalized()
	var r: float = p_pos.length()
	var lat_deg: float = rad_to_deg(asin(clampf(p_pos.y / maxf(r, 0.001), -1.0, 1.0)))
	var lon_deg: float = rad_to_deg(atan2(p_pos.x, p_pos.z))

	# Mark exploration coverage
	for dlat in range(-3, 4):
		for dlon in range(-3, 4):
			var c: Vector2i = Vector2i(int(round((lat_deg + dlat * 2.0) * 0.2)), int(round((lon_deg + dlon * 2.0) * 0.2)))
			explored_cells[c] = true

	# Check landmark discovery by spherical angular distance
	var discovered_count: int = 0
	var planet_r: float = biome_manager.PLANET_RADIUS if (biome_manager and "PLANET_RADIUS" in biome_manager) else 3000.0
	for poi in landmark_pois:
		var p_ldir: Vector3 = poi["dir"]
		var dot_prod: float = clampf(p_dir.dot(p_ldir), -1.0, 1.0)
		var arc_dist: float = planet_r * acos(dot_prod) # meters on sphere surface

		if not poi["discovered"] and arc_dist < exploration_reveal_radius:
			poi["discovered"] = true

		if poi["discovered"]:
			discovered_count += 1

	var settlement_disc: int = 0
	for spoi in settlement_pois:
		var s_ldir: Vector3 = spoi["dir"]
		var s_dot: float = clampf(p_dir.dot(s_ldir), -1.0, 1.0)
		var s_arc: float = planet_r * acos(s_dot)
		var reveal_r: float = exploration_reveal_radius * (1.45 if spoi["kind"] == "city" else 1.15)
		if not spoi["discovered"] and s_arc < reveal_r:
			spoi["discovered"] = true
		if spoi["discovered"]:
			settlement_disc += 1

	var camp_disc: int = 0
	for cpoi in camp_pois:
		var c_ldir: Vector3 = cpoi["dir"]
		var c_dot: float = clampf(p_dir.dot(c_ldir), -1.0, 1.0)
		var c_arc: float = planet_r * acos(c_dot)
		if not cpoi["discovered"] and c_arc < exploration_reveal_radius:
			cpoi["discovered"] = true
		if cpoi["discovered"]:
			camp_disc += 1

	if is_open:
		var pct: float = clampf(float(explored_cells.size()) / 1.6, 0.0, 100.0)
		stats_label.text = "Landmarks: %d/%d  ·  Settlements: %d/%d  ·  Camps: %d/%d  ·  Explored: %.1f%%" % [discovered_count, landmark_pois.size(), settlement_disc, settlement_pois.size(), camp_disc, camp_pois.size(), pct]

func _get_vehicle_frame() -> Dictionary:
	var planet_r: float = biome_manager.PLANET_RADIUS if (biome_manager and "PLANET_RADIUS" in biome_manager) else 3000.0
	var v_pos: Vector3 = Vector3.UP * planet_r
	var v_up: Vector3 = Vector3.UP
	var v_fwd: Vector3 = Vector3.FORWARD

	if target_vehicle and is_instance_valid(target_vehicle):
		v_pos = target_vehicle.global_position
		if v_pos.length_squared() > 0.001:
			v_up = v_pos.normalized()
		var raw_fwd: Vector3 = -target_vehicle.global_transform.basis.z
		var proj_fwd: Vector3 = raw_fwd - v_up * raw_fwd.dot(v_up)
		if proj_fwd.length_squared() > 0.0001:
			v_fwd = proj_fwd.normalized()

	if absf(v_fwd.dot(v_up)) > 0.98:
		var alt_axis: Vector3 = Vector3.RIGHT if absf(v_up.x) < 0.9 else Vector3.FORWARD
		v_fwd = (alt_axis - v_up * alt_axis.dot(v_up)).normalized()

	var v_right: Vector3 = v_fwd.cross(v_up).normalized()
	return {"planet_r": planet_r, "pos": v_pos, "up": v_up, "fwd": v_fwd, "right": v_right}

func _sample_topo_biome_color(h: float, rf: float, w: Dictionary, water_level: float, moist_v: float = 0.0) -> Color:
	if h < water_level:
		var depth: float = water_level - h
		if depth < 1.3:
			return Color(0.24, 0.62, 0.72)
		var d_t: float = clampf(depth / 18.0, 0.0, 1.0)
		return Color(0.13, 0.42, 0.62).lerp(Color(0.04, 0.14, 0.28), d_t)

	var c_jungle := Color(0.16, 0.45, 0.21)
	var d_arid: float = clampf((-moist_v - 0.06) / 0.28, 0.0, 1.0)
	d_arid = d_arid * d_arid * (3.0 - 2.0 * d_arid) * (1.0 - clampf((rf - 0.12) / 0.35, 0.0, 1.0))
	var c_foot := Color(0.32, 0.55, 0.22).lerp(Color(0.84, 0.70, 0.44), d_arid)
	var c_mtn := Color(0.41, 0.43, 0.48)
	var c_glacier := Color(0.75, 0.87, 0.96)

	var col: Color = (
		c_jungle * float(w.get("jungle", 0.0)) +
		c_foot * float(w.get("foothills", 0.0)) +
		c_mtn * float(w.get("mountain", 0.0)) +
		c_glacier * float(w.get("glacier", 0.0))
	)
	var shore_t: float = clampf(1.0 - (h - water_level) / 2.4, 0.0, 1.0)
	if shore_t > 0.0:
		col = col.lerp(Color(0.79, 0.72, 0.50), shore_t * 0.72)
	if h > 72.0:
		col = col.lerp(Color(0.92, 0.95, 0.99), clampf((h - 72.0) / 30.0, 0.0, 0.88))
	if rf > 0.26:
		var r_t: float = clampf((rf - 0.26) / 0.42, 0.0, 1.0)
		col = col.lerp(Color(0.14, 0.52, 0.74), r_t * 0.88)
	return col

func _refresh_topo_texture(force: bool = false) -> void:
	if not biome_manager or not biome_manager.has_method("get_height_3d"):
		return
	var frame: Dictionary = _get_vehicle_frame()
	var v_up: Vector3 = frame["up"]
	var v_fwd: Vector3 = frame["fwd"]
	var v_right: Vector3 = frame["right"]
	var planet_r: float = frame["planet_r"]
	var now_ms: int = Time.get_ticks_msec()

	if not force and _topo_tex != null:
		var same_pos: bool = _last_topo_dir.dot(v_up) > 0.99993
		var same_fwd: bool = _last_topo_fwd.dot(v_fwd) > 0.990
		if same_pos and same_fwd:
			return
		if now_ms - _last_topo_ms < 220:
			return

	_last_topo_dir = v_up
	_last_topo_fwd = v_fwd
	_last_topo_ms = now_ms

	var n: int = TOPO_RES
	if _topo_heights.size() != n * n:
		_topo_img = Image.create(n, n, false, Image.FORMAT_RGBA8)
		_topo_heights.resize(n * n)
		_topo_colors.resize(n * n)
		_topo_bytes.resize(n * n * 4)

	var water_level: float = biome_manager.WATER_LEVEL if "WATER_LEVEL" in biome_manager else 14.0
	var has_river: bool = biome_manager.has_method("get_river_factor_3d")
	var has_fast_sample: bool = biome_manager.has_method("sample_base_vertex_3d")
	var dm = biome_manager.get("destruction_manager") if ("destruction_manager" in biome_manager) else null
	var has_any_def: bool = dm != null and (not dm.has_method("has_any_deforms") or dm.has_any_deforms())

	for py in range(n):
		var ny: float = ((float(py) + 0.5) / float(n)) * 2.0 - 1.0
		for px in range(n):
			var idx: int = py * n + px
			var nx: float = ((float(px) + 0.5) / float(n)) * 2.0 - 1.0
			var r2: float = nx * nx + ny * ny
			if r2 > 1.06:
				_topo_heights[idx] = -9999.0
				continue
			var r_norm: float = sqrt(r2)
			var sample_dir: Vector3 = v_up
			if r_norm > 0.0001:
				var theta: float = (r_norm * radar_range) / planet_r
				var t_dir: Vector3 = (nx * v_right - ny * v_fwd) / r_norm
				sample_dir = (v_up * cos(theta) + t_dir * sin(theta)).normalized()
			var h: float
			var rf: float
			var w: Dictionary
			var moist_v: float = 0.0
			if has_fast_sample:
				var sv: Dictionary = biome_manager.sample_base_vertex_3d(sample_dir)
				var base_h: float = float(sv["base_height"])
				h = dm.apply_height_deformation(sample_dir, base_h) if has_any_def else base_h
				rf = float(sv["river_factor"])
				moist_v = float(sv["moisture"])
				w = sv["weights"]
			else:
				h = biome_manager.get_height_3d(sample_dir)
				rf = biome_manager.get_river_factor_3d(sample_dir) if has_river else 0.0
				moist_v = biome_manager.get_moisture_3d(sample_dir) if biome_manager.has_method("get_moisture_3d") else 0.0
				w = biome_manager.get_biome_weights_3d(sample_dir, h)
			_topo_heights[idx] = h
			_topo_colors[idx] = _sample_topo_biome_color(h, rf, w, water_level, moist_v)

	for py in range(n):
		var ny: float = ((float(py) + 0.5) / float(n)) * 2.0 - 1.0
		for px in range(n):
			var idx: int = py * n + px
			var b_off: int = idx * 4
			var nx: float = ((float(px) + 0.5) / float(n)) * 2.0 - 1.0
			var r_norm: float = sqrt(nx * nx + ny * ny)
			if r_norm >= 1.0 or _topo_heights[idx] < -5000.0:
				_topo_bytes[b_off] = 0
				_topo_bytes[b_off + 1] = 0
				_topo_bytes[b_off + 2] = 0
				_topo_bytes[b_off + 3] = 0
				continue

			var h: float = _topo_heights[idx]
			var col: Color = _topo_colors[idx]

			var hl: float = _topo_heights[py * n + maxi(px - 1, 0)]
			var hr: float = _topo_heights[py * n + mini(px + 1, n - 1)]
			var hu: float = _topo_heights[maxi(py - 1, 0) * n + px]
			var hd: float = _topo_heights[mini(py + 1, n - 1) * n + px]
			if hl < -5000.0: hl = h
			if hr < -5000.0: hr = h
			if hu < -5000.0: hu = h
			if hd < -5000.0: hd = h

			# NW hillshading
			var gx: float = hr - hl
			var gy: float = hd - hu
			var shade: float = clampf(0.92 + (-gx - gy) * 0.026, 0.62, 1.20)
			if h < water_level:
				shade = lerpf(1.0, shade, 0.25)
			col = Color(clampf(col.r * shade, 0.0, 1.0), clampf(col.g * shade, 0.0, 1.0), clampf(col.b * shade, 0.0, 1.0), 1.0)

			# Shoreline edge & 10m/20m topographic elevation contour lines
			var is_land: bool = h >= water_level
			var hr_land: bool = hr >= water_level
			var hd_land: bool = hd >= water_level
			if is_land != hr_land or is_land != hd_land:
				col = col.lerp(Color(0.84, 0.94, 0.96), 0.72)
			elif is_land:
				var band: int = int(floor(h / 10.0))
				var band_r: int = int(floor(hr / 10.0)) if hr_land else band
				var band_d: int = int(floor(hd / 10.0)) if hd_land else band
				if band != band_r or band != band_d:
					var major: bool = (maxi(band, maxi(band_r, band_d)) % 2 == 0)
					col = col.darkened(0.36 if major else 0.16)

			var edge_aa: float = clampf((1.0 - r_norm) * 42.0, 0.0, 1.0)
			var vig: float = lerpf(1.0, 0.84, r_norm * r_norm)
			_topo_bytes[b_off] = clampi(int(round(col.r * vig * 255.0)), 0, 255)
			_topo_bytes[b_off + 1] = clampi(int(round(col.g * vig * 255.0)), 0, 255)
			_topo_bytes[b_off + 2] = clampi(int(round(col.b * vig * 255.0)), 0, 255)
			_topo_bytes[b_off + 3] = clampi(int(round(0.95 * edge_aa * 255.0)), 0, 255)

	_topo_img.set_data(n, n, false, Image.FORMAT_RGBA8, _topo_bytes)
	if _topo_tex == null:
		_topo_tex = ImageTexture.create_from_image(_topo_img)
	else:
		_topo_tex.update(_topo_img)

func _on_draw_map() -> void:
	var rect_size: Vector2 = map_viewport_rect.size
	if rect_size.x < 100.0 or rect_size.y < 100.0:
		rect_size = map_viewport_rect.custom_minimum_size
	var center: Vector2 = rect_size * 0.5
	var frame: Dictionary = _get_vehicle_frame()
	var planet_r: float = frame["planet_r"]
	var v_up: Vector3 = frame["up"]
	var v_fwd: Vector3 = frame["fwd"]
	var v_right: Vector3 = frame["right"]

	_refresh_topo_texture(false)

	# Deep planetary cartography background
	map_viewport_rect.draw_rect(Rect2(Vector2.ZERO, rect_size), Color(0.05, 0.07, 0.10), true)

	var radar_pixel_radius: float = minf(rect_size.x * 0.42, rect_size.y * 0.44)

	# Planetary topographic survey disc + baked relief texture
	map_viewport_rect.draw_circle(center, radar_pixel_radius, Color(0.07, 0.12, 0.18, 0.95))
	if _topo_tex != null:
		var disc_rect := Rect2(center - Vector2(radar_pixel_radius, radar_pixel_radius), Vector2(radar_pixel_radius * 2.0, radar_pixel_radius * 2.0))
		map_viewport_rect.draw_texture_rect(_topo_tex, disc_rect, false)
	map_viewport_rect.draw_arc(center, radar_pixel_radius, 0.0, TAU, 72, Color(0.28, 0.78, 1.0, 0.72), 2.0)

	# Concentric spherical range rings (400m, 800m, 1200m, 1600m)
	var default_font: Font = ThemeDB.fallback_font
	var rings = [400.0, 800.0, 1200.0, 1600.0]
	var ring_col: Color = Color(0.85, 0.96, 1.0, 0.22)
	for r_m in rings:
		var r_px: float = (r_m / radar_range) * radar_pixel_radius
		map_viewport_rect.draw_arc(center, r_px, 0.0, TAU, 56, ring_col, 1.0)
		var ring_lbl: String = "%dm" % int(r_m) if r_m < 1000.0 else "%.1fkm" % (r_m / 1000.0)
		map_viewport_rect.draw_string(default_font, center + Vector2(4.0, -r_px + 11.0), ring_lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.85, 0.96, 1.0, 0.55))

	# Crosshairs (tangent axes)
	var col_cross: Color = Color(1.0, 1.0, 1.0, 0.14)
	map_viewport_rect.draw_line(center - Vector2(radar_pixel_radius, 0), center + Vector2(radar_pixel_radius, 0), col_cross, 1.0)
	map_viewport_rect.draw_line(center - Vector2(0, radar_pixel_radius), center + Vector2(0, radar_pixel_radius), col_cross, 1.0)

	# Draw North Direction marker relative to player forward
	var raw_north: Vector3 = Vector3.UP - v_up * Vector3.UP.dot(v_up)
	if raw_north.length_squared() > 0.01:
		var north_dir: Vector3 = raw_north.normalized()
		var n_vec: Vector2 = Vector2(north_dir.dot(v_right), -north_dir.dot(v_fwd)).normalized()
		var n_pt: Vector2 = center + n_vec * (radar_pixel_radius + 16.0)
		map_viewport_rect.draw_string(default_font, n_pt - Vector2(5, -5), "N", HORIZONTAL_ALIGNMENT_CENTER, -1, 13, Color(1.0, 0.35, 0.35))
		map_viewport_rect.draw_line(center + n_vec * (radar_pixel_radius - 6.0), center + n_vec * (radar_pixel_radius + 4.0), Color(1.0, 0.35, 0.35, 0.9), 2.0)

	# Plot Inter-Biome Highways & Village Feeder Roads on Spherical Radar
	for rp in road_polylines:
		var pts: PackedVector3Array = rp.get("points", PackedVector3Array())
		if pts.size() < 2:
			continue
		var is_hwy: bool = (str(rp.get("kind", "feeder")) == "highway")
		var rim_col: Color = Color(0.05, 0.06, 0.08, 0.72)
		var core_col: Color = Color(0.95, 0.78, 0.36, 0.88) if is_hwy else Color(0.76, 0.72, 0.58, 0.72)
		var w_rim: float = 4.2 if is_hwy else 2.6
		var w_core: float = 2.1 if is_hwy else 1.2
		var prev_pt: Vector2 = Vector2.ZERO
		var prev_vis: bool = false
		for pi in range(pts.size()):
			var p_dir: Vector3 = pts[pi]
			var p_dot: float = clampf(v_up.dot(p_dir), -1.0, 1.0)
			var arc_d: float = planet_r * acos(p_dot)
			if arc_d > radar_range * 1.02:
				prev_vis = false
				continue
			var raw_p: Vector3 = p_dir - v_up * p_dot
			var pdx: float = 0.0
			var pdy: float = 0.0
			if raw_p.length_squared() > 0.000001:
				var u_p: Vector3 = raw_p.normalized()
				pdx = u_p.dot(v_right)
				pdy = -u_p.dot(v_fwd)
			var cur_pt: Vector2 = center + Vector2(pdx, pdy) * ((arc_d / radar_range) * radar_pixel_radius)
			if prev_vis:
				map_viewport_rect.draw_line(prev_pt, cur_pt, rim_col, w_rim, true)
				map_viewport_rect.draw_line(prev_pt, cur_pt, core_col, w_core, true)
			prev_pt = cur_pt
			prev_vis = true

	# Plot Landmarks on Spherical Radar
	for poi in landmark_pois:
		var p_ldir: Vector3 = poi["dir"]
		var dot_prod: float = clampf(v_up.dot(p_ldir), -1.0, 1.0)
		var theta: float = acos(dot_prod)
		var arc_dist: float = planet_r * theta

		if arc_dist <= radar_range:
			var raw_surf: Vector3 = p_ldir - v_up * dot_prod
			var dx: float = 0.0
			var dy: float = 0.0
			if raw_surf.length_squared() > 0.000001:
				var surf_dir: Vector3 = raw_surf.normalized()
				dx = surf_dir.dot(v_right)
				dy = -surf_dir.dot(v_fwd)

			var screen_r: float = (arc_dist / radar_range) * radar_pixel_radius
			var poi_pt: Vector2 = center + Vector2(dx, dy) * screen_r

			if poi["discovered"]:
				map_viewport_rect.draw_circle(poi_pt, 7.0, Color(1.0, 0.8, 0.2))
				map_viewport_rect.draw_circle(poi_pt, 4.0, Color(0.1, 0.1, 0.1))
				map_viewport_rect.draw_string(default_font, poi_pt + Vector2(10, 8), "%s %s" % [poi["icon"], poi["name"]], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.92, 0.65))
			else:
				map_viewport_rect.draw_circle(poi_pt, 4.5, Color(0.45, 0.72, 0.95, 0.85))
				map_viewport_rect.draw_arc(poi_pt, 6.5, 0.0, TAU, 16, Color(0.85, 0.95, 1.0, 0.65), 1.0)
				map_viewport_rect.draw_string(default_font, poi_pt + Vector2(9, 7), "? Uncharted Landmark", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.75, 0.85, 0.95, 0.85))

	# Plot City & Village Settlement Clusters on Spherical Radar
	for spoi in settlement_pois:
		var s_ldir: Vector3 = spoi["dir"]
		var s_dot: float = clampf(v_up.dot(s_ldir), -1.0, 1.0)
		var s_theta: float = acos(s_dot)
		var s_arc: float = planet_r * s_theta
		if s_arc <= radar_range:
			var raw_s: Vector3 = s_ldir - v_up * s_dot
			var sdx: float = 0.0
			var sdy: float = 0.0
			if raw_s.length_squared() > 0.000001:
				var s_dir: Vector3 = raw_s.normalized()
				sdx = s_dir.dot(v_right)
				sdy = -s_dir.dot(v_fwd)
			var s_pt: Vector2 = center + Vector2(sdx, sdy) * ((s_arc / radar_range) * radar_pixel_radius)
			var is_city: bool = (spoi["kind"] == "city")
			var base_col: Color = Color(0.28, 0.95, 0.78) if is_city else Color(1.0, 0.72, 0.34)
			var sz: float = 7.5 if is_city else 5.5
			if is_city:
				var sq := PackedVector2Array([
					s_pt + Vector2(0, -sz), s_pt + Vector2(sz, 0),
					s_pt + Vector2(0, sz), s_pt + Vector2(-sz, 0)
				])
				map_viewport_rect.draw_colored_polygon(sq, base_col)
				map_viewport_rect.draw_polyline(PackedVector2Array([sq[0], sq[1], sq[2], sq[3], sq[0]]), Color.WHITE, 1.3)
			else:
				map_viewport_rect.draw_circle(s_pt, sz, base_col)
				map_viewport_rect.draw_arc(s_pt, sz + 1.5, 0.0, TAU, 14, Color(1.0, 0.95, 0.85, 0.85), 1.1)
			var lbl_str: String = "%s %s" % [spoi["icon"], spoi["name"]] if spoi["discovered"] else "%s %s (%s)" % [spoi["icon"], spoi["name"], "City" if is_city else "Village"]
			var lbl_pos: Vector2 = s_pt + Vector2(10, -7)
			var lbl_fs: int = 11 if is_city else 10
			map_viewport_rect.draw_string(default_font, lbl_pos + Vector2(1, 1), lbl_str, HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_fs, Color(0.02, 0.04, 0.07, 0.9))
			map_viewport_rect.draw_string(default_font, lbl_pos, lbl_str, HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_fs, Color(0.86, 1.0, 0.94) if is_city else Color(1.0, 0.88, 0.68))

	# Plot Biome Looter Camps on Spherical Radar
	for cpoi in camp_pois:
		var c_ldir: Vector3 = cpoi["dir"]
		var c_dot: float = clampf(v_up.dot(c_ldir), -1.0, 1.0)
		var c_arc: float = planet_r * acos(c_dot)
		if c_arc <= radar_range:
			var raw_c: Vector3 = c_ldir - v_up * c_dot
			var cdx: float = 0.0
			var cdy: float = 0.0
			if raw_c.length_squared() > 0.000001:
				var c_dir: Vector3 = raw_c.normalized()
				cdx = c_dir.dot(v_right)
				cdy = -c_dir.dot(v_fwd)
			var c_pt: Vector2 = center + Vector2(cdx, cdy) * ((c_arc / radar_range) * radar_pixel_radius)
			var tri := PackedVector2Array([
				c_pt + Vector2(0, -6.5),
				c_pt + Vector2(6.0, 5.0),
				c_pt + Vector2(-6.0, 5.0),
			])
			map_viewport_rect.draw_colored_polygon(tri, Color(0.95, 0.28, 0.22, 0.92))
			map_viewport_rect.draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[0]]), Color(1.0, 0.85, 0.72, 0.9), 1.1)
			var clbl: String = "%s %s" % [cpoi["icon"], cpoi["name"]] if cpoi["discovered"] else "%s Looter Camp (%s)" % [cpoi["icon"], str(cpoi["biome_key"]).capitalize()]
			map_viewport_rect.draw_string(default_font, c_pt + Vector2(9, 4), clbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.68, 0.58))

	# Draw Claimed Safe-House Home Beacon
	if safehouse_marker_dir.length_squared() > 0.5:
		var sh_dot: float = clampf(v_up.dot(safehouse_marker_dir), -1.0, 1.0)
		var sh_arc: float = planet_r * acos(sh_dot)
		var raw_sh: Vector3 = safehouse_marker_dir - v_up * sh_dot
		var shx: float = 0.0
		var shy: float = 0.0
		if raw_sh.length_squared() > 0.000001:
			var sh_dir: Vector3 = raw_sh.normalized()
			shx = sh_dir.dot(v_right)
			shy = -sh_dir.dot(v_fwd)
		var rad_frac: float = clampf(sh_arc / radar_range, 0.0, 0.96)
		var sh_pt: Vector2 = center + Vector2(shx, shy) * (rad_frac * radar_pixel_radius)
		var hp := PackedVector2Array([
			sh_pt + Vector2(0, -9),
			sh_pt + Vector2(8, -2),
			sh_pt + Vector2(6, 7),
			sh_pt + Vector2(-6, 7),
			sh_pt + Vector2(-8, -2),
		])
		map_viewport_rect.draw_colored_polygon(hp, Color(0.24, 0.96, 0.56))
		map_viewport_rect.draw_polyline(PackedVector2Array([hp[0], hp[1], hp[2], hp[3], hp[4], hp[0]]), Color.WHITE, 1.5)
		map_viewport_rect.draw_string(default_font, sh_pt + Vector2(10, 4), "HOME: " + safehouse_marker_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.45, 1.0, 0.70))

	# Draw Live Satellite Ecosystem Layer (weather fronts, herds, hordes, raids, convoys, events)
	if ecosystem_sim != null:
		_draw_live_ecosystem_layer(center, radar_pixel_radius, planet_r, v_up, v_fwd, v_right, default_font, rect_size)

	# Draw Player Chevron at Center
	var tip: Vector2 = center + Vector2(0, -15.0)
	var left: Vector2 = center + Vector2(-9.0, 10.0)
	var right: Vector2 = center + Vector2(9.0, 10.0)
	var indent: Vector2 = center + Vector2(0, 5.0)

	var poly: PackedVector2Array = [tip, right, indent, left]
	map_viewport_rect.draw_colored_polygon(poly, Color(0.2, 0.95, 1.0))
	map_viewport_rect.draw_polyline(poly, Color.WHITE, 1.5)

func _project_dir_to_radar(p_dir: Vector3, v_up: Vector3, v_fwd: Vector3, v_right: Vector3, planet_r: float, center: Vector2, radar_px_r: float, clamp_edge: bool = false) -> Dictionary:
	var dp: float = clampf(v_up.dot(p_dir), -1.0, 1.0)
	var arc_d: float = planet_r * acos(dp)
	if not clamp_edge and arc_d > radar_range * 1.05:
		return {"visible": false}
	var raw_p: Vector3 = p_dir - v_up * dp
	var dx: float = 0.0
	var dy: float = 0.0
	if raw_p.length_squared() > 1e-6:
		var u_p: Vector3 = raw_p.normalized()
		dx = u_p.dot(v_right)
		dy = -u_p.dot(v_fwd)
	var frac: float = (arc_d / radar_range)
	if clamp_edge:
		frac = minf(frac, 0.96)
	return {"visible": true, "pt": center + Vector2(dx, dy) * (frac * radar_px_r), "arc_d": arc_d}

func _draw_live_ecosystem_layer(center: Vector2, radar_px_r: float, planet_r: float, v_up: Vector3, v_fwd: Vector3, v_right: Vector3, font: Font, rect_size: Vector2) -> void:
	# 1. Moving regional weather fronts (translucent tint + drift arrow)
	for wc in ecosystem_sim.weather_cells:
		var ct: int = int(wc["type"])
		if ct == EcoTypes.WeatherCellType.CLEAR:
			continue
		var pr: Dictionary = _project_dir_to_radar(wc["dir"], v_up, v_fwd, v_right, planet_r, center, radar_px_r, false)
		if not bool(pr["visible"]):
			continue
		var wp: Vector2 = pr["pt"]
		var wr_px: float = clampf((float(wc["radius_m"]) / radar_range) * radar_px_r, 12.0, radar_px_r * 0.55)
		var fill_col := Color(0.24, 0.56, 0.96, 0.14)
		var edge_col := Color(0.38, 0.72, 1.0, 0.42)
		var wtag: String = "RAIN"
		match ct:
			EcoTypes.WeatherCellType.BLIZZARD:
				fill_col = Color(0.84, 0.95, 1.0, 0.16)
				edge_col = Color(0.88, 0.98, 1.0, 0.48)
				wtag = "BLIZ"
			EcoTypes.WeatherCellType.FOG_BANK:
				fill_col = Color(0.72, 0.76, 0.80, 0.14)
				edge_col = Color(0.80, 0.84, 0.88, 0.36)
				wtag = "FOG"
			EcoTypes.WeatherCellType.AURORA_BAND:
				fill_col = Color(0.18, 0.92, 0.65, 0.12)
				edge_col = Color(0.26, 1.0, 0.76, 0.40)
				wtag = "AUR"
		map_viewport_rect.draw_circle(wp, wr_px, fill_col)
		map_viewport_rect.draw_arc(wp, wr_px, 0.0, TAU, 36, edge_col, 1.2)
		var dvec: Vector3 = wc["drift_dir"]
		var arrow_2d := Vector2(dvec.dot(v_right), -dvec.dot(v_fwd))
		if arrow_2d.length_squared() > 0.01:
			arrow_2d = arrow_2d.normalized() * minf(wr_px * 0.65, 22.0)
			map_viewport_rect.draw_line(wp, wp + arrow_2d, edge_col, 1.5)
		map_viewport_rect.draw_string(font, wp - Vector2(12, 0), wtag, HORIZONTAL_ALIGNMENT_CENTER, -1, 8, edge_col)

	# 2. Live satellite groups (all hordes, herds, predators, bird flocks, raids, convoys)
	for g in ecosystem_sim.groups.values():
		var pr: Dictionary = _project_dir_to_radar(g["dir"], v_up, v_fwd, v_right, planet_r, center, radar_px_r, true)
		if not bool(pr["visible"]):
			continue
		var pt: Vector2 = pr["pt"]
		var fac: int = int(g["faction"])
		var cnt: int = ecosystem_sim.get_living_member_count(g)
		if cnt <= 0:
			continue
		var col := Color.WHITE
		var rad: float = 3.0
		match fac:
			EcoTypes.Faction.ZOMBIE:
				col = Color(0.55, 0.98, 0.34, 0.92)
				rad = 3.8
			EcoTypes.Faction.WILDLIFE_HERBIVORE:
				col = Color(0.92, 0.76, 0.46, 0.85)
				rad = 2.6
			EcoTypes.Faction.WILDLIFE_PREDATOR:
				col = Color(1.0, 0.56, 0.24, 0.90)
				rad = 3.0
			EcoTypes.Faction.WILDLIFE_BIRD:
				col = Color(0.76, 0.92, 1.0, 0.65)
				rad = 2.0
			EcoTypes.Faction.SETTLEMENT:
				col = Color(0.32, 0.82, 1.0, 0.96)
				rad = 3.8
			EcoTypes.Faction.LOOTER:
				col = Color(1.0, 0.26, 0.26, 0.96)
				rad = 4.2
		map_viewport_rect.draw_circle(pt, rad, col)
		var vel: Vector3 = g.get("vel_dir", Vector3.ZERO)
		var v2 := Vector2(vel.dot(v_right), -vel.dot(v_fwd))
		if v2.length_squared() > 0.01:
			map_viewport_rect.draw_line(pt, pt + v2.normalized() * (rad + 4.5), col, 1.2)

	# 3. Compact live satellite event feed (left edge overlay)
	var evs: Array = ecosystem_sim.recent_events
	var show_n: int = mini(7, evs.size())
	if show_n > 0:
		var box_w: float = 228.0
		var box_h: float = 24.0 + float(show_n) * 16.0
		map_viewport_rect.draw_rect(Rect2(8, 8, box_w, box_h), Color(0.03, 0.05, 0.08, 0.78), true)
		map_viewport_rect.draw_string(font, Vector2(14, 22), "LIVE SATELLITE FEED", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.36, 0.92, 1.0))
		for i in range(show_n):
			var ev: Dictionary = evs[evs.size() - 1 - i]
			var sev: int = int(ev.get("severity", 0))
			var ecol := Color(0.80, 0.90, 0.96) if sev == 0 else (Color(1.0, 0.82, 0.36) if sev == 1 else Color(1.0, 0.42, 0.38))
			var txt: String = "%s %s" % [str(ev.get("time_str", "")), str(ev.get("text", "")).substr(0, 31)]
			map_viewport_rect.draw_string(font, Vector2(14, 38.0 + float(i) * 16.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, ecol)
	# Compact faction legend bottom-right inside canvas
	var ly: float = rect_size.y - 12.0
	map_viewport_rect.draw_string(font, Vector2(rect_size.x - 290, ly), "Z:Green  Herds:Tan  Pred:Org  Raid:Red  Convoy:Cyan", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.78, 0.88, 0.94, 0.88))
