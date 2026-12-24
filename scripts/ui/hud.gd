class_name GameHUD
extends CanvasLayer

## GameHUD
## Clean Open-World Driving & Exploration HUD Overlay:
## - Top Compass & Heading Nav
## - Biome Arrival Notification Banner
## - Environment & Status Panel (Time, Altitude, Weather, Surface)
## - Vehicle Cluster: Vehicle Name, Speedometer, Gear/State, RPM Bar, Drift Status
## - Controls Hint & Interaction Prompt
## - Photo Mode Indicator & Radio Banner

const WeaponCatalogClass = preload("res://scripts/weapons/weapon_catalog.gd")

@export var vehicle: Node3D
@export var day_night: Node3D

# Root
var root_control: Control

# 1. Compass
var compass_panel: PanelContainer
var compass_label: Label

# 2. Biome Arrival Banner
var biome_banner: PanelContainer
var biome_label: Label
var biome_sub_label: Label
var biome_timer: float = 0.0

# 3. Environment & Status Panel (Time, Alt, Weather, Surface)
var env_status_panel: PanelContainer
var time_label: Label
var altitude_label: Label
var weather_label: Label
var track_surface_label: Label

# 4. Bottom Right Driving Cluster (Speed, RPM, Gear)
var speed_cluster: PanelContainer
var vehicle_name_label: Label
var speed_label: Label
var gear_label: Label
var rpm_bar: ProgressBar
var health_bar: ProgressBar
var health_label: Label
var drift_label: Label
var hurt_overlay: ColorRect
var hurt_flash_alpha: float = 0.0
var zombie_defeated_count: int = 0

# 5. Bottom Left Controls, Interaction Prompt, Radio & Photo Mode
var controls_panel: PanelContainer
var photo_indicator: PanelContainer
var interaction_prompt_panel: PanelContainer
var interaction_prompt_label: Label
var shelter_status_panel: PanelContainer
var shelter_status_label: Label
var shelter_sub_label: Label
var build_mode_panel: PanelContainer
var build_mode_title_label: Label
var build_mode_detail_label: Label
var _build_hud_active: bool = false
var radio_banner: PanelContainer
var radio_banner_label: Label
var radio_banner_timer: float = 0.0

# 6. Combat Weapon Hotbar, Crosshair & Sniper Scope Overlay
var weapon_hotbar_panel: PanelContainer
var weapon_status_label: Label
var weapon_slot_panels: Dictionary = {}
var weapon_slot_labels: Dictionary = {}
var reticle_overlay: Control
var _is_on_foot_hud: bool = false
var _is_photo_hud: bool = false
var _is_sniper_scoped: bool = false
var _equipped_weapon_id: int = WeaponCatalogClass.WeaponId.UNARMED
var _hitmarker_timer: float = 0.0
var _hitmarker_kill: bool = false
var _crosshair_spread: float = 0.0

const _CARDINALS: Array[String] = ["N", "NE", "E", "SE", "S", "SW", "W", "NW", "N"]
var _last_speed_str: String = ""
var _last_drift_str: String = "__init__"
var _last_drift_vis: int = -1
var _last_gear_key: String = ""
var _last_alt_m: int = -99999
var _last_heading_deg: int = -1
var _last_time_key: String = ""
var _last_prompt_text: String = "__init__"
var _last_prompt_vis: int = -1
var _last_shelter_key: String = "__init__"
var _last_build_hud_key: String = "__init__"

# 7. Optional F3 Ecosystem & 60 FPS Governor Telemetry Strip (hidden by default -> 0 cost)
var eco_telemetry_panel: PanelContainer = null
var eco_telemetry_label: Label = null
var _eco_telemetry_open: bool = false
var _eco_telemetry_accum: float = 0.0
var _eco_sim_ref: RefCounted = null
var _eco_hydrator_ref: Node = null
var _eco_proxy_ref: Node = null
var _eco_perf_ref: Node = null
var _eco_weather_ref: Node = null

func set_ecosystem_telemetry_refs(eco_sim: RefCounted, hyd: Node, prox: Node, pm: Node, wx: Node) -> void:
	_eco_sim_ref = eco_sim
	_eco_hydrator_ref = hyd
	_eco_proxy_ref = prox
	_eco_perf_ref = pm
	_eco_weather_ref = wx
	if eco_telemetry_panel == null and root_control != null:
		_create_eco_telemetry_panel()

func _create_eco_telemetry_panel() -> void:
	eco_telemetry_panel = PanelContainer.new()
	eco_telemetry_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	eco_telemetry_panel.offset_left = -360
	eco_telemetry_panel.offset_right = -16
	eco_telemetry_panel.offset_top = 14
	eco_telemetry_panel.offset_bottom = 86
	_apply_glass_style(eco_telemetry_panel, Color(0.03, 0.06, 0.10, 0.88), Color(0.28, 0.90, 0.72, 0.65))
	eco_telemetry_panel.visible = false
	root_control.add_child(eco_telemetry_panel)

	eco_telemetry_label = Label.new()
	eco_telemetry_label.add_theme_font_size_override("font_size", 10)
	eco_telemetry_label.add_theme_color_override("font_color", Color(0.76, 0.98, 0.88))
	eco_telemetry_panel.add_child(eco_telemetry_label)

class ReticleOverlay:
	extends Control
	var show_crosshair: bool = false
	var show_scope: bool = false
	var is_melee: bool = false
	var spread_px: float = 6.0
	var hit_alpha: float = 0.0
	var hit_is_kill: bool = false
	var accent_color: Color = Color(0.95, 0.98, 1.0, 0.9)

	func _draw() -> void:
		var sz: Vector2 = size
		var c: Vector2 = sz * 0.5
		if show_scope:
			var r: float = minf(sz.x, sz.y) * 0.39
			# Non-overlapping dark perimeter mask around circular sniper scope (zero alpha seam)
			var mask_col := Color(0.015, 0.02, 0.035, 0.96)
			draw_rect(Rect2(0, 0, sz.x, c.y - r), mask_col)
			draw_rect(Rect2(0, c.y + r, sz.x, sz.y - (c.y + r)), mask_col)
			draw_rect(Rect2(0, c.y - r, c.x - r, r * 2.0), mask_col)
			draw_rect(Rect2(c.x + r, c.y - r, sz.x - (c.x + r), r * 2.0), mask_col)
			var sq_corners := [
				c + Vector2(r, r),
				c + Vector2(-r, r),
				c + Vector2(-r, -r),
				c + Vector2(r, -r)
			]
			for i in range(64):
				var a0: float = (float(i) / 64.0) * TAU
				var a1: float = (float(i + 1) / 64.0) * TAU
				var d0 := Vector2(cos(a0), sin(a0))
				var d1 := Vector2(cos(a1), sin(a1))
				var p0 := c + d0 * r
				var p1 := c + d1 * r
				var b0 := c + d0 * (r / maxf(maxf(absf(d0.x), absf(d0.y)), 0.0001))
				var b1 := c + d1 * (r / maxf(maxf(absf(d1.x), absf(d1.y)), 0.0001))
				var q_idx0 := int(floor(a0 / (PI * 0.5))) % 4
				var q_idx1 := int(floor(a1 / (PI * 0.5))) % 4
				if q_idx0 != q_idx1 and i < 63:
					var corner: Vector2 = sq_corners[q_idx0]
					draw_colored_polygon(PackedVector2Array([p0, b0, corner, b1, p1]), mask_col)
				elif i == 63:
					draw_colored_polygon(PackedVector2Array([p0, b0, sq_corners[3], b1, p1]), mask_col)
				else:
					draw_colored_polygon(PackedVector2Array([p0, b0, b1, p1]), mask_col)
			draw_arc(c, r, 0.0, TAU, 72, Color(0.15, 0.22, 0.28, 0.95), 4.0, true)
			draw_line(Vector2(c.x - r, c.y), Vector2(c.x + r, c.y), Color(0.08, 0.10, 0.12, 0.9), 1.5)
			draw_line(Vector2(c.x, c.y - r), Vector2(c.x, c.y + r), Color(0.08, 0.10, 0.12, 0.9), 1.5)
			for k in range(1, 5):
				var off: float = float(k) * (r * 0.18)
				draw_line(Vector2(c.x - off, c.y - 5), Vector2(c.x - off, c.y + 5), Color(0.1, 0.1, 0.1, 0.9), 1.5)
				draw_line(Vector2(c.x + off, c.y - 5), Vector2(c.x + off, c.y + 5), Color(0.1, 0.1, 0.1, 0.9), 1.5)
				draw_line(Vector2(c.x - 5, c.y + off), Vector2(c.x + 5, c.y + off), Color(0.1, 0.1, 0.1, 0.9), 1.5)
			draw_circle(c, 3.0, Color(0.35, 1.0, 0.65, 0.95))
		elif show_crosshair:
			var col := accent_color
			if is_melee:
				draw_arc(c, 11.0, -PI * 0.35, PI * 0.35, 14, col, 2.0, true)
				draw_arc(c, 11.0, PI * 0.65, PI * 1.35, 14, col, 2.0, true)
				draw_circle(c, 2.2, col)
			else:
				var gap: float = clampf(spread_px, 5.0, 26.0)
				var tick: float = 8.0
				draw_line(Vector2(c.x - gap - tick, c.y), Vector2(c.x - gap, c.y), col, 2.0)
				draw_line(Vector2(c.x + gap, c.y), Vector2(c.x + gap + tick, c.y), col, 2.0)
				draw_line(Vector2(c.x, c.y - gap - tick), Vector2(c.x, c.y - gap), col, 2.0)
				draw_line(Vector2(c.x, c.y + gap), Vector2(c.x, c.y + gap + tick), col, 2.0)
				draw_circle(c, 2.0, col)

		if hit_alpha > 0.01:
			var h_col := Color(1.0, 0.28, 0.22, hit_alpha) if hit_is_kill else Color(1.0, 0.96, 0.85, hit_alpha)
			var w: float = 3.0 if hit_is_kill else 2.2
			var d0: float = 6.0
			var d1: float = 15.0 if hit_is_kill else 12.0
			draw_line(c + Vector2(-d1, -d1), c + Vector2(-d0, -d0), h_col, w)
			draw_line(c + Vector2(d1, -d1), c + Vector2(d0, -d0), h_col, w)
			draw_line(c + Vector2(-d1, d1), c + Vector2(-d0, d0), h_col, w)
			draw_line(c + Vector2(d1, d1), c + Vector2(d0, d0), h_col, w)

signal vehicle_switch_requested
signal time_advance_requested
signal radio_toggle_requested

func _ready() -> void:
	_create_ui_elements()

func _create_ui_elements() -> void:
	root_control = Control.new()
	root_control.name = "HUD_Root"
	root_control.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root_control)

	_create_compass_bar()
	_create_biome_banner()
	_create_environment_status_panel()
	_create_driving_cluster()
	_create_controls_panel()
	_create_weapon_hotbar()
	_create_interaction_prompt()
	_create_shelter_hud()
	_create_radio_banner()
	_create_photo_mode_indicator()

	reticle_overlay = ReticleOverlay.new()
	reticle_overlay.name = "ReticleOverlay"
	reticle_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	reticle_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_control.add_child(reticle_overlay)

	hurt_overlay = ColorRect.new()
	hurt_overlay.name = "HurtOverlay"
	hurt_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	hurt_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hurt_overlay.color = Color(0.85, 0.08, 0.08, 0.0)
	root_control.add_child(hurt_overlay)

# ==============================================================================
# UI COMPONENT CREATION
# ==============================================================================

func _create_compass_bar() -> void:
	compass_panel = PanelContainer.new()
	compass_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	compass_panel.offset_left = -160
	compass_panel.offset_right = 160
	compass_panel.offset_top = 14
	compass_panel.offset_bottom = 50
	_apply_glass_style(compass_panel, Color(0.04, 0.08, 0.14, 0.82), Color(0.2, 0.7, 1.0, 0.35))
	root_control.add_child(compass_panel)

	compass_label = Label.new()
	compass_label.text = "N  ·  000°"
	compass_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	compass_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	compass_label.add_theme_font_size_override("font_size", 15)
	compass_label.add_theme_color_override("font_color", Color(0.9, 0.96, 1.0))
	compass_panel.add_child(compass_label)

func _create_biome_banner() -> void:
	biome_banner = PanelContainer.new()
	biome_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	biome_banner.offset_left = -240
	biome_banner.offset_right = 240
	biome_banner.offset_top = 60
	biome_banner.offset_bottom = 126
	_apply_glass_style(biome_banner, Color(0.05, 0.10, 0.16, 0.88), Color(0.2, 0.8, 0.9, 0.4))
	biome_banner.modulate.a = 0.0
	root_control.add_child(biome_banner)

	var vb: VBoxContainer = VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	biome_banner.add_child(vb)

	var sub_header: Label = Label.new()
	sub_header.text = "REGION"
	sub_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub_header.add_theme_font_size_override("font_size", 10)
	sub_header.add_theme_color_override("font_color", Color(0.3, 0.85, 1.0, 0.85))
	vb.add_child(sub_header)

	biome_label = Label.new()
	biome_label.text = "EMERALD BASIN"
	biome_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	biome_label.add_theme_font_size_override("font_size", 20)
	biome_label.add_theme_color_override("font_color", Color.WHITE)
	vb.add_child(biome_label)

	biome_sub_label = Label.new()
	biome_sub_label.text = "Dense vegetation · Mountain foothills"
	biome_sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	biome_sub_label.add_theme_font_size_override("font_size", 11)
	biome_sub_label.add_theme_color_override("font_color", Color(0.75, 0.85, 0.95, 0.75))
	vb.add_child(biome_sub_label)

func _create_environment_status_panel() -> void:
	env_status_panel = PanelContainer.new()
	env_status_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	env_status_panel.offset_left = 18
	env_status_panel.offset_right = 260
	env_status_panel.offset_top = 14
	env_status_panel.offset_bottom = 94
	_apply_glass_style(env_status_panel, Color(0.04, 0.06, 0.10, 0.78))
	root_control.add_child(env_status_panel)

	var vb: VBoxContainer = VBoxContainer.new()
	vb.add_theme_constant_override("separation", 2)
	env_status_panel.add_child(vb)

	time_label = Label.new()
	time_label.text = "☀️ 09:30 AM"
	time_label.add_theme_font_size_override("font_size", 12)
	time_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.6))
	vb.add_child(time_label)

	altitude_label = Label.new()
	altitude_label.text = "⛰️ ALT: 45 m"
	altitude_label.add_theme_font_size_override("font_size", 11)
	altitude_label.add_theme_color_override("font_color", Color(0.7, 0.85, 1.0))
	vb.add_child(altitude_label)

	weather_label = Label.new()
	weather_label.text = "⛅ CLEAR & SUNNY [Y]"
	weather_label.add_theme_font_size_override("font_size", 10)
	weather_label.add_theme_color_override("font_color", Color(0.4, 0.9, 0.7))
	vb.add_child(weather_label)

	track_surface_label = Label.new()
	track_surface_label.text = "• Rolling Planetary Terrain"
	track_surface_label.add_theme_font_size_override("font_size", 10)
	track_surface_label.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	vb.add_child(track_surface_label)

func _create_driving_cluster() -> void:
	speed_cluster = PanelContainer.new()
	speed_cluster.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	speed_cluster.offset_left = -315
	speed_cluster.offset_right = -18
	speed_cluster.offset_top = -172
	speed_cluster.offset_bottom = -18
	_apply_glass_style(speed_cluster, Color(0.04, 0.06, 0.10, 0.82), Color(0.2, 0.6, 1.0, 0.3))
	root_control.add_child(speed_cluster)

	var vb: VBoxContainer = VBoxContainer.new()
	vb.add_theme_constant_override("separation", 3)
	speed_cluster.add_child(vb)

	vehicle_name_label = Label.new()
	vehicle_name_label.text = "MUSCLE CAR"
	vehicle_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vehicle_name_label.add_theme_font_size_override("font_size", 12)
	vehicle_name_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.32))
	vb.add_child(vehicle_name_label)

	var hb_speed: HBoxContainer = HBoxContainer.new()
	hb_speed.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_child(hb_speed)

	speed_label = Label.new()
	speed_label.text = "0"
	speed_label.add_theme_font_size_override("font_size", 38)
	speed_label.add_theme_color_override("font_color", Color.WHITE)
	hb_speed.add_child(speed_label)

	var kmh_unit: Label = Label.new()
	kmh_unit.text = " KM/H"
	kmh_unit.add_theme_font_size_override("font_size", 14)
	kmh_unit.add_theme_color_override("font_color", Color(0.7, 0.75, 0.8))
	hb_speed.add_child(kmh_unit)

	gear_label = Label.new()
	gear_label.text = "  ·  GEAR 1"
	gear_label.add_theme_font_size_override("font_size", 14)
	gear_label.add_theme_color_override("font_color", Color(0.3, 0.9, 0.5))
	hb_speed.add_child(gear_label)

	rpm_bar = ProgressBar.new()
	rpm_bar.min_value = 900.0
	rpm_bar.max_value = 6500.0
	rpm_bar.value = 900.0
	rpm_bar.show_percentage = false
	rpm_bar.custom_minimum_size = Vector2(265, 6)
	vb.add_child(rpm_bar)

	health_label = Label.new()
	health_label.text = "HP 100 / 100  ·  DEFEATED: 0"
	health_label.add_theme_font_size_override("font_size", 10)
	health_label.add_theme_color_override("font_color", Color(0.35, 0.95, 0.62))
	health_label.visible = false
	vb.add_child(health_label)

	health_bar = ProgressBar.new()
	health_bar.min_value = 0.0
	health_bar.max_value = 100.0
	health_bar.value = 100.0
	health_bar.show_percentage = false
	health_bar.custom_minimum_size = Vector2(265, 8)
	var hp_bg := StyleBoxFlat.new()
	hp_bg.bg_color = Color(0.12, 0.16, 0.22, 0.9)
	hp_bg.set_corner_radius_all(3)
	var hp_fill := StyleBoxFlat.new()
	hp_fill.bg_color = Color(0.24, 0.92, 0.56, 0.95)
	hp_fill.set_corner_radius_all(3)
	health_bar.add_theme_stylebox_override("background", hp_bg)
	health_bar.add_theme_stylebox_override("fill", hp_fill)
	health_bar.visible = false
	vb.add_child(health_bar)

	var hb_tires: HBoxContainer = HBoxContainer.new()
	vb.add_child(hb_tires)

	drift_label = Label.new()
	drift_label.text = ""
	drift_label.add_theme_font_size_override("font_size", 10)
	drift_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.1))
	hb_tires.add_child(drift_label)

func _create_controls_panel() -> void:
	controls_panel = PanelContainer.new()
	controls_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	controls_panel.offset_left = 18
	controls_panel.offset_right = 455
	controls_panel.offset_top = -140
	controls_panel.offset_bottom = -18
	_apply_glass_style(controls_panel, Color(0.04, 0.06, 0.10, 0.78))
	root_control.add_child(controls_panel)

	var vb: VBoxContainer = VBoxContainer.new()
	controls_panel.add_child(vb)

	var title: Label = Label.new()
	title.text = "CONTROLS"
	title.add_theme_font_size_override("font_size", 11)
	title.add_theme_color_override("font_color", Color(0.3, 0.85, 1.0, 0.95))
	vb.add_child(title)

	var text: Label = Label.new()
	text.text = "W/A/S/D: Move / Drive  |  SPACE: Jump / Brake  |  SHIFT: Sprint / Boost\nQ: Dash / Lock Door  |  CTRL: Slide / Crouch  |  E: Use / Door / Car  |  V: Switch Car\nMouse: Look & Aim  |  B: Build Shelter  |  C: Cam / 1st-Person Interior\n1-6: Weapons  |  R: Reload / Rotate  |  M: Map  |  G / Shift+G: Regen Planet"
	text.add_theme_font_size_override("font_size", 9)
	text.add_theme_color_override("font_color", Color(0.9, 0.92, 0.96, 0.88))
	vb.add_child(text)

func _create_weapon_hotbar() -> void:
	weapon_hotbar_panel = PanelContainer.new()
	weapon_hotbar_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	weapon_hotbar_panel.offset_left = -245
	weapon_hotbar_panel.offset_right = 245
	weapon_hotbar_panel.offset_top = -82
	weapon_hotbar_panel.offset_bottom = -14
	_apply_glass_style(weapon_hotbar_panel, Color(0.04, 0.06, 0.11, 0.84), Color(0.28, 0.75, 1.0, 0.35))
	weapon_hotbar_panel.visible = false
	root_control.add_child(weapon_hotbar_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	weapon_hotbar_panel.add_child(vb)

	weapon_status_label = Label.new()
	weapon_status_label.text = "M1911 PISTOL  ·  12 / ∞  [R] RELOAD"
	weapon_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	weapon_status_label.add_theme_font_size_override("font_size", 11)
	weapon_status_label.add_theme_color_override("font_color", Color(0.96, 0.88, 0.45))
	vb.add_child(weapon_status_label)

	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 5)
	vb.add_child(hb)

	for cfg in WeaponCatalogClass.get_all_slot_configs():
		var wid: int = int(cfg["id"])
		var slot_p := PanelContainer.new()
		slot_p.custom_minimum_size = Vector2(72, 28)
		_apply_glass_style(slot_p, Color(0.08, 0.11, 0.18, 0.85), Color(1.0, 1.0, 1.0, 0.16))
		var sb := slot_p.get_theme_stylebox("panel") as StyleBoxFlat
		if sb:
			sb.content_margin_left = 5
			sb.content_margin_right = 5
			sb.content_margin_top = 3
			sb.content_margin_bottom = 3
		hb.add_child(slot_p)

		var lbl := Label.new()
		lbl.text = "[%d] %s" % [int(cfg["slot"]), str(cfg["short_name"])]
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", 10)
		lbl.add_theme_color_override("font_color", Color(0.84, 0.88, 0.94))
		slot_p.add_child(lbl)
		weapon_slot_panels[wid] = slot_p
		weapon_slot_labels[wid] = lbl

func _create_interaction_prompt() -> void:
	interaction_prompt_panel = PanelContainer.new()
	interaction_prompt_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	interaction_prompt_panel.offset_left = -210
	interaction_prompt_panel.offset_right = 210
	interaction_prompt_panel.offset_top = -132
	interaction_prompt_panel.offset_bottom = -94
	_apply_glass_style(interaction_prompt_panel, Color(0.04, 0.10, 0.16, 0.88), Color(0.3, 0.95, 0.75, 0.7))
	interaction_prompt_panel.visible = false
	root_control.add_child(interaction_prompt_panel)

	interaction_prompt_label = Label.new()
	interaction_prompt_label.text = "Press [E] to Enter Vehicle"
	interaction_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	interaction_prompt_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	interaction_prompt_label.add_theme_font_size_override("font_size", 13)
	interaction_prompt_label.add_theme_color_override("font_color", Color(0.9, 1.0, 0.95))
	interaction_prompt_panel.add_child(interaction_prompt_label)

func _create_radio_banner() -> void:
	radio_banner = PanelContainer.new()
	radio_banner.set_anchors_preset(Control.PRESET_TOP_LEFT)
	radio_banner.offset_left = 18
	radio_banner.offset_right = 260
	radio_banner.offset_top = 104
	radio_banner.offset_bottom = 140
	_apply_glass_style(radio_banner, Color(0.06, 0.10, 0.16, 0.85))
	radio_banner.visible = false
	root_control.add_child(radio_banner)

	radio_banner_label = Label.new()
	radio_banner_label.text = "📻 Station 1: Horizon Chillout"
	radio_banner_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	radio_banner_label.add_theme_font_size_override("font_size", 11)
	radio_banner_label.add_theme_color_override("font_color", Color(0.4, 0.9, 1.0))
	radio_banner.add_child(radio_banner_label)

func _create_photo_mode_indicator() -> void:
	photo_indicator = PanelContainer.new()
	photo_indicator.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	photo_indicator.offset_left = -220
	photo_indicator.offset_right = 220
	photo_indicator.offset_top = -80
	photo_indicator.offset_bottom = -30
	_apply_glass_style(photo_indicator, Color(0.1, 0.15, 0.25, 0.9))
	photo_indicator.visible = false
	root_control.add_child(photo_indicator)

	var photo_lbl: Label = Label.new()
	photo_lbl.text = "📷 PHOTO MODE ACTIVE\nMouse: Free Look | WASD/QE: Fly Drone | Wheel: Zoom | P / Esc: Exit"
	photo_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	photo_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	photo_lbl.add_theme_font_size_override("font_size", 11)
	photo_lbl.add_theme_color_override("font_color", Color(1.0, 0.9, 0.4))
	photo_indicator.add_child(photo_lbl)

func _apply_glass_style(panel: PanelContainer, bg_color: Color = Color(0.05, 0.07, 0.12, 0.78), border_color: Color = Color(1.0, 1.0, 1.0, 0.15)) -> void:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = bg_color
	style.corner_radius_top_left = 8
	style.corner_radius_top_right = 8
	style.corner_radius_bottom_left = 8
	style.corner_radius_bottom_right = 8
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.border_color = border_color
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", style)

# ==============================================================================
# VEHICLE & ENVIRONMENT BINDINGS
# ==============================================================================

func set_interaction_prompt(text: String) -> void:
	if not interaction_prompt_panel or not interaction_prompt_label:
		return
	var show_p: bool = (text != "" and not _is_sniper_scoped and not _is_photo_hud)
	var show_i: int = 1 if show_p else 0
	if show_p and text != _last_prompt_text:
		_last_prompt_text = text
		interaction_prompt_label.text = text
	if show_i != _last_prompt_vis:
		_last_prompt_vis = show_i
		interaction_prompt_panel.visible = show_p

func set_active_vehicle(v: Node3D) -> void:
	if vehicle and is_instance_valid(vehicle):
		if vehicle.has_signal("stats_updated") and vehicle.stats_updated.is_connected(_on_vehicle_stats_updated):
			vehicle.stats_updated.disconnect(_on_vehicle_stats_updated)
		if vehicle.has_signal("drift_scored") and vehicle.drift_scored.is_connected(_on_drift_scored):
			vehicle.drift_scored.disconnect(_on_drift_scored)
		if vehicle.has_signal("track_status_changed") and vehicle.track_status_changed.is_connected(_on_track_status_changed):
			vehicle.track_status_changed.disconnect(_on_track_status_changed)

	vehicle = v
	if vehicle:
		var on_foot_char: bool = (vehicle.get("is_player_character") == true)
		_is_on_foot_hud = on_foot_char
		if weapon_hotbar_panel:
			weapon_hotbar_panel.visible = on_foot_char and not _is_photo_hud and not _build_hud_active
		if not on_foot_char:
			_is_sniper_scoped = false
			_refresh_reticle()
		if vehicle_name_label:
			vehicle_name_label.text = vehicle.vehicle_name.to_upper()
		if rpm_bar:
			rpm_bar.visible = not on_foot_char
		if health_bar:
			health_bar.visible = on_foot_char
			if on_foot_char:
				var cur_hp: float = float(vehicle.get("current_health")) if vehicle.get("current_health") != null else 100.0
				var m_hp: float = float(vehicle.get("max_health")) if vehicle.get("max_health") != null else 100.0
				update_health(cur_hp, m_hp)
		if health_label:
			health_label.visible = on_foot_char
		if drift_label and on_foot_char:
			drift_label.text = "ON FOOT  ·  [F] SHOVE  ·  [E] ENTER VEHICLE"
			drift_label.visible = true
		elif drift_label:
			drift_label.text = ""
			drift_label.visible = false
		if vehicle.has_signal("stats_updated") and not vehicle.stats_updated.is_connected(_on_vehicle_stats_updated):
			vehicle.stats_updated.connect(_on_vehicle_stats_updated)
		if vehicle.has_signal("drift_scored") and not vehicle.drift_scored.is_connected(_on_drift_scored):
			vehicle.drift_scored.connect(_on_drift_scored)
		if vehicle.has_signal("track_status_changed") and not vehicle.track_status_changed.is_connected(_on_track_status_changed):
			vehicle.track_status_changed.connect(_on_track_status_changed)

func _on_vehicle_stats_updated(speed: float, rpm: float, gear: int, is_drift: bool) -> void:
	if speed_label:
		var spd_s: String = str(int(speed))
		if spd_s != _last_speed_str:
			_last_speed_str = spd_s
			speed_label.text = spd_s
	if vehicle and vehicle.get("is_player_character") == true:
		if rpm_bar and rpm_bar.visible:
			rpm_bar.visible = false
		if drift_label:
			var dash_cd: float = float(vehicle.get("dash_cooldown_remaining")) if vehicle.get("dash_cooldown_remaining") != null else 0.0
			var air_dashes: int = int(vehicle.get("air_dashes_remaining")) if vehicle.get("air_dashes_remaining") != null else 0
			var dash_txt: String = "DASH %.1fs" % dash_cd if dash_cd > 0.05 else ("AIR DASH [Q]" if (vehicle.is_in_air and air_dashes > 0) else "DASH READY [Q]")
			var d_str: String = "ON FOOT  ·  %s  ·  [E] ENTER VEHICLE" % dash_txt
			if d_str != _last_drift_str:
				_last_drift_str = d_str
				drift_label.text = d_str
			if not drift_label.visible:
				drift_label.visible = true
		if gear_label:
			var g_key: String
			var g_txt: String
			var g_col: Color
			if vehicle.is_in_water:
				g_key = "f_water"; g_txt = "  ·  WADING"; g_col = Color(0.25, 0.82, 1.0)
			elif vehicle.get("is_dashing"):
				g_key = "f_dash"; g_txt = "  ·  DASHING"; g_col = Color(0.35, 0.98, 1.0)
			elif vehicle.get("is_sliding"):
				g_key = "f_slide"; g_txt = "  ·  SLIDING"; g_col = Color(1.0, 0.65, 0.2)
			elif vehicle.get("is_running_jump") and vehicle.is_in_air:
				g_key = "f_rjump"; g_txt = "  ·  RUNNING JUMP"; g_col = Color(1.0, 0.85, 0.3)
			elif vehicle.is_in_air:
				var anim_n: String = str(vehicle.get("current_anim_name"))
				g_key = "f_fall" if anim_n == "FallLoop" else "f_jump"
				g_txt = "  ·  FALLING" if anim_n == "FallLoop" else "  ·  JUMPING"
				g_col = Color(1.0, 0.85, 0.3)
			elif vehicle.get("is_crouching"):
				g_key = "f_crouch"; g_txt = "  ·  CROUCHING"; g_col = Color(0.7, 0.85, 1.0)
			elif vehicle.get("is_sprinting"):
				g_key = "f_sprint"; g_txt = "  ·  RUNNING"; g_col = Color(0.3, 0.95, 0.65)
			elif speed > 1.0:
				g_key = "f_walk"; g_txt = "  ·  WALKING"; g_col = Color(0.4, 0.9, 1.0)
			else:
				g_key = "f_idle"; g_txt = "  ·  IDLE"; g_col = Color(0.75, 0.82, 0.9)
			if g_key != _last_gear_key:
				_last_gear_key = g_key
				gear_label.text = g_txt
				gear_label.add_theme_color_override("font_color", g_col)
		return
	if rpm_bar:
		if not rpm_bar.visible:
			rpm_bar.visible = true
		rpm_bar.value = rpm
	if gear_label:
		var vg_key: String
		var vg_txt: String
		var vg_col: Color
		if vehicle and vehicle.is_in_water:
			vg_key = "v_water"; vg_txt = "  ·  WATER WADING"; vg_col = Color(0.25, 0.82, 1.0)
		elif vehicle and vehicle.get("is_crawler_active"):
			vg_key = "v_low"; vg_txt = "  ·  LOW GEAR"; vg_col = Color(1.0, 0.82, 0.2)
		elif is_drift:
			vg_key = "v_drift"; vg_txt = "  ·  DRIFTING"; vg_col = Color(1.0, 0.4, 0.1)
		elif gear == 0:
			vg_key = "v_rev"; vg_txt = "  ·  REV"; vg_col = Color(1.0, 0.3, 0.3)
		else:
			vg_key = "v_g_%d" % gear; vg_txt = "  ·  GEAR %d" % gear; vg_col = Color(0.3, 0.9, 0.5)
		if vg_key != _last_gear_key:
			_last_gear_key = vg_key
			gear_label.text = vg_txt
			gear_label.add_theme_color_override("font_color", vg_col)

func _on_drift_scored(score: int, multiplier: float) -> void:
	if score > 0:
		drift_label.text = "DRIFT: %d (x%.1f)" % [score, multiplier]
		drift_label.visible = true
	else:
		drift_label.text = ""
		drift_label.visible = false

func _on_track_status_changed(_on_track: bool, _route_name: String, surface_name: String, _surface_id: int) -> void:
	if not track_surface_label:
		return
	if surface_name != "":
		track_surface_label.text = "• " + surface_name
	else:
		track_surface_label.text = "• Rolling Planetary Terrain"
	track_surface_label.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))

func show_radio_banner(station_name: String) -> void:
	if radio_banner_label:
		radio_banner_label.text = station_name
	if radio_banner:
		radio_banner.visible = true
		radio_banner.modulate.a = 1.0
		radio_banner_timer = 3.5

func show_weather_notification(weather_name: String) -> void:
	if weather_label:
		weather_label.text = "⛅ %s [Y]" % weather_name.to_upper()

func show_biome_notification(biome_name: String, weights: Dictionary, desert_factor: float = 0.0) -> void:
	var desc: String = ""
	if weights.get("jungle", 0.0) > 0.35:
		biome_label.text = biome_name.to_upper()
		desc = "Dense jungle canopy · Tropical palm groves · Rolling valleys"
	elif weights.get("mountain", 0.0) > 0.35:
		biome_label.text = biome_name.to_upper()
		desc = "Granite crags · Alpine conifers · Highland peaks"
	elif weights.get("glacier", 0.0) > 0.35:
		biome_label.text = biome_name.to_upper()
		desc = "Permafrost ice fields · Glacial seracs · Aurora skies"
	elif desert_factor >= 0.55:
		biome_label.text = "SUNBAKED SAND DESERT"
		desc = "Golden sand dunes · Sandstone badlands · Saguaro cacti"
	else:
		biome_label.text = biome_name.to_upper()
		desc = "Amber grasslands · Golden savannas · Endless rolling plains"

	biome_sub_label.text = desc
	biome_banner.modulate.a = 1.0
	biome_timer = 5.0

func show_planet_regen_banner(title_text: String, subtitle_text: String) -> void:
	if biome_label:
		biome_label.text = title_text.to_upper()
	if biome_sub_label:
		biome_sub_label.text = subtitle_text
	if biome_banner:
		biome_banner.modulate.a = 1.0
		biome_timer = 4.2

func show_settlement_notification(s_name: String, s_kind: String, biome_name: String) -> void:
	var prefix: String = "CITY DISTRICT" if s_kind == "city" else "VILLAGE SETTLEMENT"
	if biome_label:
		biome_label.text = "%s · %s" % [prefix, s_name.to_upper()]
	if biome_sub_label:
		biome_sub_label.text = "%s · Enterable Buildings · Fortify Doors & Claim Safe-Houses ([B])" % biome_name
	if biome_banner:
		biome_banner.modulate.a = 1.0
		biome_timer = 4.8

func show_camp_notification(camp_name: String, biome_name: String) -> void:
	if biome_label:
		biome_label.text = "LOOTER CAMP · %s" % camp_name.to_upper()
	if biome_sub_label:
		biome_sub_label.text = "%s · Hostile Raiders Attack on Sight" % biome_name
	if biome_banner:
		biome_banner.modulate.a = 1.0
		biome_timer = 4.2

func show_npc_alert(title_text: String, subtitle_text: String, _accent_col: Color = Color(1.0, 0.85, 0.35)) -> void:
	if biome_label:
		biome_label.text = title_text.to_upper()
	if biome_sub_label:
		biome_sub_label.text = subtitle_text
	if biome_banner:
		biome_banner.modulate.a = 1.0
		biome_timer = 4.0

func update_time(time_hours: float, time_str: String) -> void:
	var icon: String = "☀️"
	if time_hours < 5.5 or time_hours > 20.5:
		icon = "🌙"
	elif time_hours < 7.0 or time_hours > 18.0:
		icon = "🌅"
	var suffix: String = "AM" if time_hours < 12.0 else "PM"
	var t_key: String = "%s %s %s" % [icon, time_str, suffix]
	if t_key != _last_time_key:
		_last_time_key = t_key
		time_label.text = t_key

func set_photo_mode(active: bool) -> void:
	if _is_photo_hud == active:
		return
	_is_photo_hud = active
	if photo_indicator:
		photo_indicator.visible = active
	if weapon_hotbar_panel:
		weapon_hotbar_panel.visible = _is_on_foot_hud and not active and not _build_hud_active
	if build_mode_panel:
		build_mode_panel.visible = _build_hud_active and not active
	if shelter_status_panel and active:
		shelter_status_panel.visible = false
	if interaction_prompt_panel and active:
		interaction_prompt_panel.visible = false
	if controls_panel:
		controls_panel.visible = not active
	if env_status_panel:
		env_status_panel.visible = not active
	if speed_cluster:
		speed_cluster.visible = not active
	if compass_panel:
		compass_panel.visible = not active
	_refresh_reticle()

func update_weapon_status(weapon_id: int, ammo: int, mag_size: int, is_reloading: bool, is_aiming: bool) -> void:
	_equipped_weapon_id = weapon_id
	var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(weapon_id)
	var accent: Color = cfg.get("hud_color", Color.WHITE)
	var is_sniper: bool = (weapon_id == WeaponCatalogClass.WeaponId.SNIPER_L118A1)
	_is_sniper_scoped = _is_on_foot_hud and not _is_photo_hud and is_sniper and is_aiming

	if weapon_status_label:
		if weapon_id == WeaponCatalogClass.WeaponId.UNARMED:
			weapon_status_label.text = "UNARMED  ·  [1-6] EQUIP WEAPON  ·  [F] SHOVE"
		elif str(cfg["kind"]) == "melee":
			weapon_status_label.text = "%s [%s]  ·  [LMB / F] CLEAVE" % [str(cfg["name"]).to_upper(), str(cfg["category"])]
		elif is_reloading:
			weapon_status_label.text = "%s  ·  RELOADING..." % str(cfg["name"]).to_upper()
		else:
			var one_shot_tag: String = "  ·  1-SHOT LETHAL" if bool(cfg.get("one_shot_kill", false)) else ""
			weapon_status_label.text = "%s%s  ·  %d / ∞  [R]" % [str(cfg["name"]).to_upper(), one_shot_tag, ammo]
		weapon_status_label.add_theme_color_override("font_color", accent)

	for wid_var in weapon_slot_panels.keys():
		var wid: int = int(wid_var)
		var slot_p: PanelContainer = weapon_slot_panels[wid]
		var slot_l: Label = weapon_slot_labels[wid]
		var sb := slot_p.get_theme_stylebox("panel") as StyleBoxFlat
		var active: bool = (wid == weapon_id)
		if sb:
			if active:
				sb.bg_color = Color(accent.r * 0.25, accent.g * 0.25, accent.b * 0.25, 0.94)
				sb.border_color = accent
				sb.set_border_width_all(2)
			else:
				sb.bg_color = Color(0.08, 0.11, 0.18, 0.80)
				sb.border_color = Color(1.0, 1.0, 1.0, 0.14)
				sb.set_border_width_all(1)
		if slot_l:
			slot_l.add_theme_color_override("font_color", Color.WHITE if active else Color(0.72, 0.78, 0.86))

	_crosshair_spread = 2.4 if is_aiming else (5.0 + float(cfg.get("spread_deg", 1.0)) * 2.2)
	if _is_sniper_scoped:
		if interaction_prompt_panel:
			interaction_prompt_panel.visible = false
		if biome_banner:
			biome_banner.visible = false
	else:
		if biome_banner:
			biome_banner.visible = true
	_refresh_reticle()

func show_hitmarker(is_kill: bool = false) -> void:
	_hitmarker_timer = 0.22 if is_kill else 0.14
	_hitmarker_kill = is_kill
	_refresh_reticle()

func _refresh_reticle() -> void:
	if not reticle_overlay:
		return
	var r := reticle_overlay as ReticleOverlay
	if not r:
		return
	var cfg: Dictionary = WeaponCatalogClass.get_weapon_config(_equipped_weapon_id)
	r.show_scope = _is_sniper_scoped
	r.show_crosshair = _is_on_foot_hud and not _is_photo_hud and not _is_sniper_scoped and (_equipped_weapon_id != WeaponCatalogClass.WeaponId.UNARMED)
	r.is_melee = (str(cfg.get("kind", "")) == "melee")
	r.spread_px = _crosshair_spread
	r.accent_color = cfg.get("hud_color", Color(0.95, 0.98, 1.0, 0.9))
	r.hit_alpha = clampf(_hitmarker_timer / 0.18, 0.0, 1.0)
	r.hit_is_kill = _hitmarker_kill
	r.queue_redraw()

# ==============================================================================
# PROCESS & ANIMATION
# ==============================================================================

func update_health(hp: float, max_hp: float) -> void:
	if health_bar:
		health_bar.max_value = maxf(1.0, max_hp)
		health_bar.value = clampf(hp, 0.0, max_hp)
	if health_label:
		health_label.text = "HP %d / %d  ·  ZOMBIES DEFEATED: %d" % [int(ceil(hp)), int(round(max_hp)), zombie_defeated_count]
		var frac: float = hp / maxf(1.0, max_hp)
		if frac <= 0.30:
			health_label.add_theme_color_override("font_color", Color(1.0, 0.32, 0.32))
		elif frac <= 0.60:
			health_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.28))
		else:
			health_label.add_theme_color_override("font_color", Color(0.35, 0.95, 0.62))

func update_zombie_stats(defeated: int) -> void:
	zombie_defeated_count = defeated
	if vehicle and vehicle.get("is_player_character") == true:
		var cur_hp: float = float(vehicle.get("current_health")) if vehicle.get("current_health") != null else 100.0
		var m_hp: float = float(vehicle.get("max_health")) if vehicle.get("max_health") != null else 100.0
		update_health(cur_hp, m_hp)

func flash_damage() -> void:
	hurt_flash_alpha = 0.38
	if hurt_overlay:
		hurt_overlay.color = Color(0.85, 0.08, 0.08, hurt_flash_alpha)

func _process(delta: float) -> void:
	if _hitmarker_timer > 0.0:
		_hitmarker_timer = maxf(0.0, _hitmarker_timer - delta)
		_refresh_reticle()
	if hurt_flash_alpha > 0.0:
		hurt_flash_alpha = maxf(0.0, hurt_flash_alpha - delta * 1.45)
		if hurt_overlay:
			hurt_overlay.color = Color(0.85, 0.08, 0.08, hurt_flash_alpha)
	if vehicle:
		var v_pos: Vector3 = vehicle.global_position
		var planet_r: float = 3000.0
		var alt_i: int = int(maxf(0.0, v_pos.length() - planet_r))
		if alt_i != _last_alt_m:
			_last_alt_m = alt_i
			altitude_label.text = "⛰️ ALT: %d m" % alt_i

		var up: Vector3 = v_pos.normalized() if v_pos.length_squared() > 1.0 else Vector3.UP
		var north: Vector3 = (Vector3.UP - up * Vector3.UP.dot(up)).normalized()
		if north.length_squared() < 0.01:
			north = Vector3.FORWARD
		var east: Vector3 = up.cross(north).normalized()
		var car_fwd: Vector3 = - vehicle.global_transform.basis.z
		var fwd_tangent: Vector3 = (car_fwd - up * car_fwd.dot(up)).normalized()
		var deg: float = fmod(rad_to_deg(atan2(fwd_tangent.dot(east), fwd_tangent.dot(north))) + 360.0, 360.0)
		var deg_i: int = int(deg)
		if deg_i != _last_heading_deg:
			_last_heading_deg = deg_i
			compass_label.text = "%s  ·  %03d°" % [_get_cardinal(deg), deg_i]

	if biome_timer > 0.0:
		biome_timer -= delta
		if biome_timer <= 0.0:
			var tw: Tween = create_tween()
			tw.tween_property(biome_banner, "modulate:a", 0.0, 1.0)

	if radio_banner_timer > 0.0:
		radio_banner_timer -= delta
		if radio_banner_timer <= 0.0:
			var tw_r: Tween = create_tween()
			tw_r.tween_property(radio_banner, "modulate:a", 0.0, 0.8)
			tw_r.finished.connect(func(): radio_banner.visible = false)

	if Input.is_action_just_pressed("telemetry_toggle"):
		_eco_telemetry_open = not _eco_telemetry_open
		if eco_telemetry_panel:
			eco_telemetry_panel.visible = _eco_telemetry_open
			_eco_telemetry_accum = 1.0
	if _eco_telemetry_open and eco_telemetry_panel and eco_telemetry_label:
		_eco_telemetry_accum += delta
		if _eco_telemetry_accum >= 0.25:
			_eco_telemetry_accum = 0.0
			var fps_v: float = Performance.get_monitor(Performance.TIME_FPS)
			var avg_ms: float = float(_eco_perf_ref.get_rolling_avg_ms()) if (_eco_perf_ref and _eco_perf_ref.has_method("get_rolling_avg_ms")) else 0.0
			var p95_ms: float = float(_eco_perf_ref.get_rolling_p95_ms()) if (_eco_perf_ref and _eco_perf_ref.has_method("get_rolling_p95_ms")) else 0.0
			var tier_s: String = str(_eco_perf_ref.get_budget_tier_name()) if (_eco_perf_ref and _eco_perf_ref.has_method("get_budget_tier_name")) else "?"
			var s3d: float = float(_eco_perf_ref.get_target_scale_3d()) if (_eco_perf_ref and _eco_perf_ref.has_method("get_target_scale_3d")) else 1.0
			var cap_tot: int = int(_eco_perf_ref.get_max_total_actors()) if (_eco_perf_ref and _eco_perf_ref.has_method("get_max_total_actors")) else 0
			var sum_d: Dictionary = _eco_sim_ref.get_stats_summary() if _eco_sim_ref else {}
			var act_d: Dictionary = _eco_hydrator_ref.get_actor_counts() if (_eco_hydrator_ref and _eco_hydrator_ref.has_method("get_actor_counts")) else {}
			var prx_d: Dictionary = _eco_proxy_ref.get_visible_proxy_counts() if (_eco_proxy_ref and _eco_proxy_ref.has_method("get_visible_proxy_counts")) else {}
			var r_int: float = float(_eco_weather_ref.get_local_rain_intensity()) if (_eco_weather_ref and _eco_weather_ref.has_method("get_local_rain_intensity")) else 0.0
			var s_int: float = float(_eco_weather_ref.get_local_snow_intensity()) if (_eco_weather_ref and _eco_weather_ref.has_method("get_local_snow_intensity")) else 0.0
			eco_telemetry_label.text = (
				"60FPS GOV | %.0f FPS | avg %.1fms p95 %.1fms | %s (%.2fx)\n"
				+ "TIER-0    | Z:%d W:%d B:%d R:%d C:%d | Sim: %dus\n"
				+ "ACTORS    | %d/%d (Z:%d N:%d A:%d) | Proxy: %d+%db | R:%.2f S:%.2f"
			) % [
				fps_v, avg_ms, p95_ms, tier_s, s3d,
				int(sum_d.get("zombies", 0)), int(sum_d.get("wildlife", 0)), int(sum_d.get("birds", 0)),
				int(sum_d.get("raids", 0)), int(sum_d.get("convoys", 0)), int(sum_d.get("last_step_usec", 0)),
				int(act_d.get("total", 0)), cap_tot, int(act_d.get("zombies", 0)), int(act_d.get("npcs", 0)), int(act_d.get("animals", 0)),
				int(prx_d.get("ground", 0)), int(prx_d.get("birds", 0)), r_int, s_int
			]

func _get_cardinal(deg: float) -> String:
	var idx: int = int(round(deg / 45.0)) % 8
	return _CARDINALS[idx]

func _create_shelter_hud() -> void:
	shelter_status_panel = PanelContainer.new()
	shelter_status_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	shelter_status_panel.offset_left = 18
	shelter_status_panel.offset_right = 335
	shelter_status_panel.offset_top = 148
	shelter_status_panel.offset_bottom = 204
	_apply_glass_style(shelter_status_panel, Color(0.05, 0.12, 0.14, 0.86), Color(0.28, 0.88, 0.68, 0.55))
	shelter_status_panel.visible = false
	root_control.add_child(shelter_status_panel)

	var s_vb := VBoxContainer.new()
	s_vb.add_theme_constant_override("separation", 2)
	shelter_status_panel.add_child(s_vb)

	shelter_status_label = Label.new()
	shelter_status_label.text = "SHELTER STATUS"
	shelter_status_label.add_theme_font_size_override("font_size", 11)
	shelter_status_label.add_theme_color_override("font_color", Color(0.38, 0.96, 0.68))
	s_vb.add_child(shelter_status_label)

	shelter_sub_label = Label.new()
	shelter_sub_label.text = "Openings: 0/0 · Bed: No · Bench: No"
	shelter_sub_label.add_theme_font_size_override("font_size", 10)
	shelter_sub_label.add_theme_color_override("font_color", Color(0.84, 0.92, 0.95))
	s_vb.add_child(shelter_sub_label)

	build_mode_panel = PanelContainer.new()
	build_mode_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	build_mode_panel.offset_left = -335
	build_mode_panel.offset_right = 335
	build_mode_panel.offset_top = -86
	build_mode_panel.offset_bottom = -14
	_apply_glass_style(build_mode_panel, Color(0.05, 0.11, 0.16, 0.90), Color(0.28, 0.92, 0.66, 0.72))
	build_mode_panel.visible = false
	root_control.add_child(build_mode_panel)

	var b_vb := VBoxContainer.new()
	b_vb.add_theme_constant_override("separation", 2)
	build_mode_panel.add_child(b_vb)

	build_mode_title_label = Label.new()
	build_mode_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	build_mode_title_label.add_theme_font_size_override("font_size", 12)
	build_mode_title_label.add_theme_color_override("font_color", Color(0.36, 0.98, 0.72))
	b_vb.add_child(build_mode_title_label)

	build_mode_detail_label = Label.new()
	build_mode_detail_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	build_mode_detail_label.add_theme_font_size_override("font_size", 10)
	build_mode_detail_label.add_theme_color_override("font_color", Color(0.86, 0.92, 0.96))
	b_vb.add_child(build_mode_detail_label)

func update_shelter_status(st: Dictionary, visible_flag: bool) -> void:
	if not shelter_status_panel or not shelter_status_label or not shelter_sub_label:
		return
	if not visible_flag or st.is_empty():
		if _last_shelter_key != "":
			_last_shelter_key = ""
			shelter_status_panel.visible = false
		return
	var bname: String = str(st.get("display_name", "Building"))
	var sealed_n: int = int(st.get("sealed_openings", 0))
	var total_n: int = int(st.get("total_openings", 0))
	var secured: bool = bool(st.get("is_secured", false))
	var claimed: bool = bool(st.get("is_claimed_safehouse", false))
	var has_bench: bool = bool(st.get("has_workbench", false))
	var has_light: bool = bool(st.get("has_light", false))
	var skey: String = "%s|%d|%d|%d|%d|%d|%d" % [bname, sealed_n, total_n, int(secured), int(claimed), int(has_bench), int(has_light)]
	if skey == _last_shelter_key:
		return
	_last_shelter_key = skey
	shelter_status_panel.visible = true
	if secured:
		shelter_status_label.text = "SAFE-HOUSE SECURED · %s" % bname.to_upper()
		shelter_status_label.add_theme_color_override("font_color", Color(0.35, 0.98, 0.58))
	elif claimed:
		shelter_status_label.text = "SAFE-HOUSE CLAIMED · %s" % bname
		shelter_status_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.34))
	else:
		shelter_status_label.text = "INSIDE: %s" % bname
		shelter_status_label.add_theme_color_override("font_color", Color(0.65, 0.88, 1.0))
	shelter_sub_label.text = "Openings Sealed: %d/%d  |  Bed:%s  Bench:%s  Light:%s" % [
		sealed_n, total_n,
		"Yes" if claimed else "No",
		"Yes" if has_bench else "No",
		"On" if has_light else "No",
	]

func update_build_mode_hud(active: bool, _mod_type: String, spec: Dictionary, wood: int, metal: int, valid: bool, reason: String) -> void:
	_build_hud_active = active
	if build_mode_panel and build_mode_panel.visible != active:
		build_mode_panel.visible = active
	if weapon_hotbar_panel:
		var on_foot: bool = (vehicle != null and vehicle.get("is_player_character") == true)
		var want_hb: bool = on_foot and (not active)
		if weapon_hotbar_panel.visible != want_hb:
			weapon_hotbar_panel.visible = want_hb
	if not active:
		_last_build_hud_key = ""
		return
	var title: String = str(spec.get("title", "Piece"))
	var wc: int = int(spec.get("wood_cost", 0))
	var mc: int = int(spec.get("metal_cost", 0))
	var bkey: String = "%s|%d|%d|%d|%d|%d|%s" % [title, wc, mc, wood, metal, int(valid), reason]
	if bkey == _last_build_hud_key:
		return
	_last_build_hud_key = bkey
	if build_mode_title_label:
		build_mode_title_label.text = "[BUILD MODE]  %s  (Cost: %dW / %dM)   |   SCRAP: %d Wood · %d Metal" % [
			title, wc, mc, wood, metal
		]
		build_mode_title_label.add_theme_color_override("font_color", Color(0.36, 0.98, 0.70) if valid else Color(1.0, 0.66, 0.32))
	if build_mode_detail_label:
		build_mode_detail_label.text = "%s  —  [1-0 / Wheel] Select  [R] Rotate  [LMB] Place/Repair  [RMB] Dismantle  [B] Exit" % reason
