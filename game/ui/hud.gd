class_name RideHUD
extends CanvasLayer
## Minimal, crisp translucent dark pill HUD in Simplified Chinese.
## Supports H (immersive hide) and F3 (performance & location diagnostics).

const FONT_REG_PATH := "res://ui/fonts/NotoSansSC-Regular.otf"
const FONT_BOLD_PATH := "res://ui/fonts/NotoSansSC-Bold.otf"

const SURFACE_NAMES := {
	&"asphalt": "柏油路",
	&"bike_lane": "自行车道",
	&"concrete": "混凝土",
	&"sidewalk": "人行道",
	&"cobble": "石板路",
	&"park_path": "公园步道",
	&"grass": "草地",
	&"dirt": "土路",
	&"metal": "金属板",
	&"water": "水面",
}

var bike: Bike
var bike_camera: BikeCamera
var sky_weather: SkyWeather

var _font_reg: Font
var _font_bold: Font
var _root: Control
var _speed_lbl: Label
var _gear_lbl: Label
var _dist_lbl: Label
var _mode_lbl: Label
var _env_lbl: Label
var _light_badge: Label
var _hints_panel: PanelContainer
var _hints_lbl: Label
var _diag_panel: PanelContainer
var _diag_lbl: Label
var _toast_panel: PanelContainer
var _toast_lbl: Label

var _hud_visible := true
var _diag_visible := false
var _toast_timer := 0.0
var _diag_timer := 0.0
var _env_timer := 0.0
var _last_settings_version := -1


func _ready() -> void:
	layer = 10
	Settings.ensure_loaded()
	_font_reg = ResourceLoader.load(FONT_REG_PATH) if ResourceLoader.exists(FONT_REG_PATH) else null
	_font_bold = ResourceLoader.load(FONT_BOLD_PATH) if ResourceLoader.exists(FONT_BOLD_PATH) else null
	_build_ui()
	_refresh_hints()
	_refresh_camera_label()
	_refresh_env_label()


func setup(target_bike: Bike, target_camera: BikeCamera = null) -> void:
	if bike_camera and bike_camera.view_changed.is_connected(_on_view_changed):
		bike_camera.view_changed.disconnect(_on_view_changed)
	if bike and bike.recovered.is_connected(_on_recovered):
		bike.recovered.disconnect(_on_recovered)
	bike = target_bike
	bike_camera = target_camera
	if bike_camera and not bike_camera.view_changed.is_connected(_on_view_changed):
		bike_camera.view_changed.connect(_on_view_changed)
	if bike and not bike.recovered.is_connected(_on_recovered):
		bike.recovered.connect(_on_recovered)
	_refresh_camera_label()


func set_sky_weather(sw: SkyWeather) -> void:
	sky_weather = sw
	_env_timer = 0.0
	_refresh_env_label()


func show_toast(text: String, duration := 1.8) -> void:
	if _toast_panel == null:
		return
	_toast_lbl.text = text
	_toast_panel.visible = true
	_toast_panel.modulate.a = 1.0
	_toast_timer = duration


func _on_view_changed(fp: bool) -> void:
	_refresh_camera_label()
	show_toast("已切换到" + ("第一人称" if fp else "第三人称") + "视角", 1.5)


func _on_recovered() -> void:
	show_toast("已恢复到安全位置", 1.5)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo():
		return
	if event.is_action_pressed("hide_hud"):
		_hud_visible = not _hud_visible
		if _root:
			_root.visible = _hud_visible
	elif event.is_action_pressed("diagnostics"):
		_diag_visible = not _diag_visible
		if _diag_panel:
			_diag_panel.visible = _diag_visible
		_diag_timer = 0.0


func _process(delta: float) -> void:
	if _last_settings_version != Settings.version:
		_last_settings_version = Settings.version
		_refresh_hints()

	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0:
			_toast_panel.visible = false
		elif _toast_timer < 0.4:
			_toast_panel.modulate.a = _toast_timer / 0.4

	_env_timer -= delta
	if _env_timer <= 0.0:
		_env_timer = 0.5
		_refresh_env_label()

	if bike == null:
		return

	_speed_lbl.text = "%.1f" % bike.speed_kmh()
	var auto_str := "自动" if bike.dynamics.auto_shift else "手动"
	_gear_lbl.text = "G%d  %s" % [bike.dynamics.gear, auto_str]
	_dist_lbl.text = "%.2f km" % (bike.distance / 1000.0)
	_light_badge.visible = bike.lights_on

	if _diag_visible:
		_diag_timer -= delta
		if _diag_timer <= 0.0:
			_diag_timer = 0.25
			_update_diagnostics()


func _refresh_env_label() -> void:
	if _env_lbl == null:
		return
	if sky_weather != null:
		_env_lbl.text = "%s · %s" % [sky_weather.formatted_time(), sky_weather.weather_name()]
	else:
		_env_lbl.text = "10:30 · %s" % Weather.label


func _refresh_camera_label() -> void:
	if _mode_lbl == null:
		return
	var fp := bike_camera.first_person if bike_camera else Settings.first_person
	_mode_lbl.text = "第一人称" if fp else "第三人称"


func _refresh_hints() -> void:
	if _hints_panel == null:
		return
	_hints_panel.visible = Settings.show_key_hints
	if not Settings.show_key_hints:
		return
	var parts: Array[String] = [
		"%s/%s 踩踏/刹车" % [Bindings.label(Bindings.code_of(&"pedal")), Bindings.label(Bindings.code_of(&"brake"))],
		"%s/%s 转向" % [Bindings.label(Bindings.code_of(&"steer_left")), Bindings.label(Bindings.code_of(&"steer_right"))],
		"%s 冲刺" % Bindings.label(Bindings.code_of(&"sprint")),
		"%s 强刹" % Bindings.label(Bindings.code_of(&"hard_brake")),
		"%s/%s 挡位" % [Bindings.label(Bindings.code_of(&"gear_down")), Bindings.label(Bindings.code_of(&"gear_up"))],
		"%s 视角" % Bindings.label(Bindings.code_of(&"view")),
		"%s 回望" % Bindings.label(Bindings.code_of(&"look_back")),
		"%s 车灯" % Bindings.label(Bindings.code_of(&"light")),
		"%s 车铃" % Bindings.label(Bindings.code_of(&"bell")),
		"%s 恢复" % Bindings.label(Bindings.code_of(&"recover")),
		"%s 隐藏" % Bindings.label(Bindings.code_of(&"hide_hud")),
		"%s 诊断" % Bindings.label(Bindings.code_of(&"diagnostics")),
		"Esc 菜单",
	]
	_hints_lbl.text = "  ·  ".join(parts)


func _update_diagnostics() -> void:
	var fps := Engine.get_frames_per_second()
	var draws := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	var prims := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	var vram_mb := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0
	var p := bike.global_position
	var cx := int(floor(p.x / 256.0))
	var cz := int(floor(p.z / 256.0))
	var surf := String(SURFACE_NAMES.get(bike.surface, String(bike.surface)))
	_diag_lbl.text = (
		"FPS: %d\n" % fps
		+ "Draw Calls: %d\n" % draws
		+ "图元数: %d\n" % prims
		+ "显存: %.1f MB\n" % vram_mb
		+ "坐标: %.1f, %.1f, %.1f\n" % [p.x, p.y, p.z]
		+ "分块: (%d, %d)\n" % [cx, cz]
		+ "路面: %s" % surf
	)


func _pill_style(pad_h := 14, pad_v := 8, alpha := 0.56, radius := 14) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.08, 0.11, alpha)
	sb.border_color = Color(1.0, 1.0, 1.0, 0.14)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb


func _make_label(text: String, size: int, color: Color, bold := false) -> Label:
	var l := Label.new()
	l.text = text
	var f := _font_bold if bold else _font_reg
	if f:
		l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "HUDRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	# Top-left status pill (camera mode + light badge).
	var top_left := VBoxContainer.new()
	top_left.position = Vector2(20, 18)
	top_left.add_theme_constant_override("separation", 8)
	top_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(top_left)

	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 8)
	mode_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_left.add_child(mode_row)

	var mode_pill := PanelContainer.new()
	mode_pill.add_theme_stylebox_override("panel", _pill_style(14, 6, 0.56, 12))
	mode_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mode_lbl = _make_label("第三人称", 15, Color(0.94, 0.97, 1.0), true)
	mode_pill.add_child(_mode_lbl)
	mode_row.add_child(mode_pill)

	var env_pill := PanelContainer.new()
	env_pill.add_theme_stylebox_override("panel", _pill_style(13, 6, 0.52, 12))
	env_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_env_lbl = _make_label("10:30 · 晴天", 14, Color(0.86, 0.94, 1.0), false)
	env_pill.add_child(_env_lbl)
	mode_row.add_child(env_pill)

	var light_pill := PanelContainer.new()
	light_pill.add_theme_stylebox_override("panel", _pill_style(12, 6, 0.58, 12))
	light_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_light_badge = _make_label("车灯", 14, Color(1.0, 0.90, 0.45), true)
	light_pill.add_child(_light_badge)
	_light_badge.visible = false
	mode_row.add_child(light_pill)

	# Keep light pill visibility tied to badge cleanly.
	var sync_light := func() -> void:
		light_pill.visible = _light_badge.visible
	_light_badge.visibility_changed.connect(sync_light)
	light_pill.visible = false

	_hints_panel = PanelContainer.new()
	_hints_panel.name = "KeyHintsPill"
	_hints_panel.add_theme_stylebox_override("panel", _pill_style(14, 6, 0.48, 12))
	_hints_panel.anchor_left = 0.0
	_hints_panel.anchor_right = 0.0
	_hints_panel.anchor_top = 1.0
	_hints_panel.anchor_bottom = 1.0
	_hints_panel.grow_horizontal = Control.GROW_DIRECTION_END
	_hints_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hints_panel.offset_left = 20
	_hints_panel.offset_bottom = -20
	_hints_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hints_lbl = _make_label("", 12, Color(0.88, 0.92, 0.96, 0.94), false)
	_hints_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	_hints_panel.add_child(_hints_lbl)
	_root.add_child(_hints_panel)

	# Bottom-right speed / gear / distance pill.
	var speed_pill := PanelContainer.new()
	speed_pill.name = "SpeedPill"
	speed_pill.add_theme_stylebox_override("panel", _pill_style(20, 12, 0.62, 18))
	speed_pill.anchor_left = 1.0
	speed_pill.anchor_right = 1.0
	speed_pill.anchor_top = 1.0
	speed_pill.anchor_bottom = 1.0
	speed_pill.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	speed_pill.grow_vertical = Control.GROW_DIRECTION_BEGIN
	speed_pill.offset_right = -22
	speed_pill.offset_bottom = -20
	speed_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(speed_pill)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	speed_pill.add_child(vbox)

	var speed_row := HBoxContainer.new()
	speed_row.add_theme_constant_override("separation", 6)
	speed_row.alignment = BoxContainer.ALIGNMENT_END
	speed_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(speed_row)

	_speed_lbl = _make_label("0.0", 42, Color(0.97, 0.99, 1.0), true)
	speed_row.add_child(_speed_lbl)
	var unit_lbl := _make_label("km/h", 15, Color(0.68, 0.78, 0.86), false)
	unit_lbl.size_flags_vertical = Control.SIZE_SHRINK_END
	unit_lbl.offset_bottom = -6
	speed_row.add_child(unit_lbl)

	var meta_row := HBoxContainer.new()
	meta_row.add_theme_constant_override("separation", 16)
	meta_row.alignment = BoxContainer.ALIGNMENT_END
	meta_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(meta_row)

	_gear_lbl = _make_label("G1  自动", 15, Color(0.55, 0.88, 0.98), true)
	meta_row.add_child(_gear_lbl)
	_dist_lbl = _make_label("0.00 km", 14, Color(0.84, 0.89, 0.94), false)
	meta_row.add_child(_dist_lbl)

	# Top-right diagnostics panel (F3).
	_diag_panel = PanelContainer.new()
	_diag_panel.name = "DiagnosticsPanel"
	_diag_panel.add_theme_stylebox_override("panel", _pill_style(14, 10, 0.68, 12))
	_diag_panel.anchor_left = 1.0
	_diag_panel.anchor_right = 1.0
	_diag_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_diag_panel.offset_right = -20
	_diag_panel.offset_top = 18
	_diag_panel.visible = false
	_diag_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_diag_lbl = _make_label("", 13, Color(0.88, 0.96, 0.90), false)
	_diag_panel.add_child(_diag_lbl)
	_root.add_child(_diag_panel)

	# Transient toast message bottom-center.
	_toast_panel = PanelContainer.new()
	_toast_panel.add_theme_stylebox_override("panel", _pill_style(18, 8, 0.70, 14))
	_toast_panel.anchor_left = 0.5
	_toast_panel.anchor_right = 0.5
	_toast_panel.anchor_top = 1.0
	_toast_panel.anchor_bottom = 1.0
	_toast_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toast_panel.offset_bottom = -64
	_toast_panel.visible = false
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_lbl = _make_label("", 15, Color(0.95, 0.98, 1.0), false)
	_toast_panel.add_child(_toast_lbl)
	_root.add_child(_toast_panel)
