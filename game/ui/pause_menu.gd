class_name PauseMenu
extends CanvasLayer
## Esc pause menu in Simplified Chinese with genuinely working riding, camera,
## graphics, audio, and key-rebinding controls persisted via Settings.

const FONT_REG_PATH := "res://ui/fonts/NotoSansSC-Regular.otf"
const FONT_BOLD_PATH := "res://ui/fonts/NotoSansSC-Bold.otf"

var bike: Bike
var bike_camera: BikeCamera
var sun: DirectionalLight3D
var sky_weather: SkyWeather
var main_scene: Node

var _font_reg: Font
var _font_bold: Font
var _backdrop: ColorRect
var _paused := false
var _listening_action: StringName = &""
var _binding_buttons := {}
var _rebind_hint_lbl: Label

var _view_btn: Button
var _landmark_opt: OptionButton
var _time_opt: OptionButton
var _hour_slider: HSlider
var _hour_val: Label
var _weather_opt: OptionButton
var _auto_shift_chk: CheckButton
var _hints_chk: CheckButton
var _quality_opt: OptionButton
var _fov_slider: HSlider
var _fov_val: Label
var _shake_slider: HSlider
var _shake_val: Label
var _lean_slider: HSlider
var _lean_val: Label
var _master_slider: HSlider
var _master_val: Label
var _bgm_chk: CheckButton
var _bgm_vol_slider: HSlider
var _bgm_vol_val: Label
var _bike_vol_slider: HSlider
var _bike_vol_val: Label
var _amb_vol_slider: HSlider
var _amb_vol_val: Label
var _traffic_vol_slider: HSlider
var _traffic_vol_val: Label
var _landmarks_cache: Array = []


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	Settings.ensure_loaded()
	_font_reg = ResourceLoader.load(FONT_REG_PATH) if ResourceLoader.exists(FONT_REG_PATH) else null
	_font_bold = ResourceLoader.load(FONT_BOLD_PATH) if ResourceLoader.exists(FONT_BOLD_PATH) else null
	_build_ui()
	_sync_from_settings()
	_populate_landmarks()
	_sync_world_controls()
	_backdrop.visible = false


func setup(target_bike: Bike, target_camera: BikeCamera = null, target_sun: DirectionalLight3D = null) -> void:
	bike = target_bike
	bike_camera = target_camera
	sun = target_sun
	if bike:
		bike.dynamics.auto_shift = Settings.auto_shift
	Settings.apply_quality(get_viewport(), sun, bike_camera.camera if bike_camera else null)
	_sync_from_settings()


func set_world_controls(sw: SkyWeather, main_node: Node) -> void:
	sky_weather = sw
	main_scene = main_node
	if is_inside_tree():
		_populate_landmarks()
		_sync_world_controls()


func is_open() -> bool:
	return _paused


func set_open(open: bool) -> void:
	_paused = open
	_listening_action = &""
	_refresh_bindings_ui()
	_backdrop.visible = open
	get_tree().paused = open
	if bike_camera:
		bike_camera.set_paused(open)
	elif DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED
	if open:
		if _landmarks_cache.is_empty():
			_populate_landmarks()
		_sync_from_settings()
		_sync_world_controls()


func _input(event: InputEvent) -> void:
	if _listening_action != &"":
		if event is InputEventKey and event.pressed and not event.echo:
			var code: int = (event as InputEventKey).physical_keycode
			get_viewport().set_input_as_handled()
			if code == KEY_ESCAPE:
				_listening_action = &""
				_refresh_bindings_ui()
				return
			if Bindings.RESERVED.has(code):
				_rebind_hint_lbl.text = "该按键为系统保留键，请换一个"
				return
			_finish_rebind(code)
		elif event is InputEventMouseButton and event.pressed:
			var mb := event as InputEventMouseButton
			if mb.button_index > MOUSE_BUTTON_WHEEL_RIGHT:
				get_viewport().set_input_as_handled()
				_finish_rebind(-mb.button_index)
		return

	if event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).physical_keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		set_open(not _paused)


func _finish_rebind(code: int) -> void:
	var target := _listening_action
	var conflict := Settings.set_binding(target, code)
	_listening_action = &""
	_refresh_bindings_ui()
	if conflict != &"":
		_rebind_hint_lbl.text = "已绑定（与「%s」的按键已清空）" % Bindings.action_name(conflict)
	else:
		_rebind_hint_lbl.text = "已保存「%s」为 %s" % [Bindings.action_name(target), Bindings.label(code)]


func _sync_from_settings() -> void:
	if _fov_slider == null:
		return
	_auto_shift_chk.set_pressed_no_signal(Settings.auto_shift)
	_hints_chk.set_pressed_no_signal(Settings.show_key_hints)
	_quality_opt.selected = clampi(Settings.quality, 0, 2)
	_fov_slider.set_value_no_signal(Settings.fov)
	_fov_val.text = "%d°" % int(roundf(Settings.fov))
	_shake_slider.set_value_no_signal(Settings.camera_shake * 100.0)
	_shake_val.text = "%d%%" % int(roundf(Settings.camera_shake * 100.0))
	_lean_slider.set_value_no_signal(Settings.camera_lean * 100.0)
	_lean_val.text = "%d%%" % int(roundf(Settings.camera_lean * 100.0))
	_master_slider.set_value_no_signal(Settings.master_volume * 100.0)
	_master_val.text = "%d%%" % int(roundf(Settings.master_volume * 100.0))
	_bgm_chk.set_pressed_no_signal(Settings.bgm_enabled)
	_bgm_vol_slider.set_value_no_signal(Settings.bgm_volume * 100.0)
	_bgm_vol_val.text = "%d%%" % int(roundf(Settings.bgm_volume * 100.0))
	_amb_vol_slider.set_value_no_signal(Settings.ambient_volume * 100.0)
	_amb_vol_val.text = "%d%%" % int(roundf(Settings.ambient_volume * 100.0))
	_bike_vol_slider.set_value_no_signal(Settings.bike_volume * 100.0)
	_bike_vol_val.text = "%d%%" % int(roundf(Settings.bike_volume * 100.0))
	_traffic_vol_slider.set_value_no_signal(Settings.traffic_volume * 100.0)
	_traffic_vol_val.text = "%d%%" % int(roundf(Settings.traffic_volume * 100.0))
	var fp := bike_camera.first_person if bike_camera else Settings.first_person
	_view_btn.text = "切换视角：当前" + ("第一人称" if fp else "第三人称") + " (V)"
	_refresh_bindings_ui()


func _populate_landmarks() -> void:
	if _landmark_opt == null or not is_inside_tree():
		return
	_landmark_opt.clear()
	_landmarks_cache.clear()
	var w := get_node_or_null("/root/World")
	if w and w.has_method("landmarks"):
		_landmarks_cache = w.landmarks()
	for lm: Dictionary in _landmarks_cache:
		_landmark_opt.add_item(String(lm.get("name", "地点")))


func _sync_world_controls() -> void:
	if sky_weather == null or _time_opt == null:
		return
	_time_opt.selected = clampi(sky_weather.time_preset_idx, 0, SkyWeather.TIME_PRESETS.size() - 1)
	_hour_slider.set_value_no_signal(sky_weather.hour)
	_hour_val.text = sky_weather.formatted_time()
	_weather_opt.selected = clampi(sky_weather.weather_preset_idx, 0, SkyWeather.WEATHER_PRESETS.size() - 1)


func _refresh_bindings_ui() -> void:
	for action: Dictionary in Bindings.ACTIONS:
		var id: StringName = action.id
		if not _binding_buttons.has(id):
			continue
		var btn := _binding_buttons[id] as Button
		if _listening_action == id:
			btn.text = "请按键..."
		else:
			btn.text = Bindings.label(Bindings.code_of(id))


func _panel_style(bg := Color(0.08, 0.10, 0.13, 0.94), radius := 16, pad := 22) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = Color(1.0, 1.0, 1.0, 0.14)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad
	sb.content_margin_right = pad
	sb.content_margin_top = pad
	sb.content_margin_bottom = pad
	return sb


func _btn_style(bg: Color, border := Color(1.0, 1.0, 1.0, 0.16)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb


func _style_button(btn: Button, primary := false) -> void:
	if _font_reg:
		btn.add_theme_font_override("font", _font_reg)
	btn.add_theme_font_size_override("font_size", 15)
	var base := Color(0.16, 0.44, 0.66, 0.95) if primary else Color(0.16, 0.19, 0.24, 0.95)
	var hover := Color(0.22, 0.52, 0.76, 1.0) if primary else Color(0.23, 0.27, 0.34, 1.0)
	var press := Color(0.12, 0.36, 0.54, 1.0) if primary else Color(0.12, 0.15, 0.19, 1.0)
	btn.add_theme_stylebox_override("normal", _btn_style(base))
	btn.add_theme_stylebox_override("hover", _btn_style(hover, Color(0.65, 0.85, 1.0, 0.45)))
	btn.add_theme_stylebox_override("pressed", _btn_style(press))
	btn.add_theme_stylebox_override("focus", _btn_style(hover, Color(0.65, 0.85, 1.0, 0.65)))
	btn.add_theme_color_override("font_color", Color(0.95, 0.98, 1.0))


func _make_label(text: String, size := 14, color := Color(0.88, 0.92, 0.96), bold := false) -> Label:
	var l := Label.new()
	l.text = text
	var f := _font_bold if bold else _font_reg
	if f:
		l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _add_slider_row(parent: VBoxContainer, title: String, min_v: float, max_v: float, step_v: float, on_change: Callable) -> Array:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var name_lbl := _make_label(title, 14, Color(0.86, 0.90, 0.94))
	name_lbl.custom_minimum_size = Vector2(96, 0)
	row.add_child(name_lbl)

	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step_v
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.value_changed.connect(on_change)
	row.add_child(slider)

	var val_lbl := _make_label("", 13, Color(0.62, 0.86, 0.98), true)
	val_lbl.custom_minimum_size = Vector2(46, 0)
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(val_lbl)

	parent.add_child(row)
	return [slider, val_lbl]


func _build_ui() -> void:
	_backdrop = ColorRect.new()
	_backdrop.name = "PauseBackdrop"
	_backdrop.color = Color(0.02, 0.04, 0.06, 0.62)
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(940, 610)
	card.add_theme_stylebox_override("panel", _panel_style(Color(0.08, 0.10, 0.13, 0.94), 16, 18))
	center.add_child(card)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	card.add_child(outer)

	var header := HBoxContainer.new()
	var title := _make_label("暂停菜单", 22, Color(0.96, 0.98, 1.0), true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var esc_tip := _make_label("按 Esc 继续骑行", 13, Color(0.66, 0.74, 0.82))
	esc_tip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(esc_tip)
	outer.add_child(header)

	var sep := HSeparator.new()
	outer.add_child(sep)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 20)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(cols)

	# Left column: scrollable actions + teleport/time/weather + riding/camera/graphics/audio settings.
	var left_scroll := ScrollContainer.new()
	left_scroll.custom_minimum_size = Vector2(452, 0)
	left_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	cols.add_child(left_scroll)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 8)
	left_scroll.add_child(left)

	var resume_btn := Button.new()
	resume_btn.text = "继续骑行"
	_style_button(resume_btn, true)
	resume_btn.pressed.connect(func() -> void: set_open(false))
	left.add_child(resume_btn)

	var quick_row := HBoxContainer.new()
	quick_row.add_theme_constant_override("separation", 8)
	left.add_child(quick_row)

	var recover_btn := Button.new()
	recover_btn.text = "恢复到道路 (R)"
	recover_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_button(recover_btn)
	recover_btn.pressed.connect(func() -> void:
		if bike:
			bike.recover()
		set_open(false)
	)
	quick_row.add_child(recover_btn)

	var quit_btn := Button.new()
	quit_btn.text = "退出游戏"
	_style_button(quit_btn)
	quit_btn.pressed.connect(func() -> void: get_tree().quit())
	quick_row.add_child(quit_btn)

	_view_btn = Button.new()
	_view_btn.text = "切换视角 (V)"
	_style_button(_view_btn)
	_view_btn.pressed.connect(func() -> void:
		if bike_camera:
			bike_camera.toggle_view()
		else:
			Settings.first_person = not Settings.first_person
			Settings.save_settings()
		_sync_from_settings()
	)
	left.add_child(_view_btn)

	left.add_child(HSeparator.new())
	left.add_child(_make_label("纽约世界", 15, Color(0.58, 0.86, 0.98), true))

	var lm_row := HBoxContainer.new()
	lm_row.add_theme_constant_override("separation", 8)
	var lm_lbl := _make_label("地点传送", 14)
	lm_lbl.custom_minimum_size = Vector2(76, 0)
	lm_row.add_child(lm_lbl)
	_landmark_opt = OptionButton.new()
	_landmark_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if _font_reg:
		_landmark_opt.add_theme_font_override("font", _font_reg)
	_landmark_opt.add_theme_font_size_override("font_size", 14)
	lm_row.add_child(_landmark_opt)
	var go_btn := Button.new()
	go_btn.text = "前往"
	_style_button(go_btn, true)
	go_btn.pressed.connect(func() -> void:
		var idx := _landmark_opt.selected
		if idx >= 0 and idx < _landmarks_cache.size() and main_scene and main_scene.has_method("teleport_to_landmark"):
			main_scene.teleport_to_landmark(_landmarks_cache[idx])
			set_open(false)
	)
	lm_row.add_child(go_btn)
	left.add_child(lm_row)

	var time_row := HBoxContainer.new()
	time_row.add_theme_constant_override("separation", 8)
	var time_lbl := _make_label("时间", 14)
	time_lbl.custom_minimum_size = Vector2(76, 0)
	time_row.add_child(time_lbl)
	_time_opt = OptionButton.new()
	_time_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if _font_reg:
		_time_opt.add_theme_font_override("font", _font_reg)
	_time_opt.add_theme_font_size_override("font_size", 14)
	for tp: Dictionary in SkyWeather.TIME_PRESETS:
		_time_opt.add_item(String(tp.name))
	_time_opt.item_selected.connect(func(idx: int) -> void:
		if sky_weather:
			sky_weather.set_time_preset(idx)
			_hour_slider.set_value_no_signal(sky_weather.hour)
			_hour_val.text = sky_weather.formatted_time()
	)
	time_row.add_child(_time_opt)
	left.add_child(time_row)

	var hour_pair := _add_slider_row(left, "手动时刻", 0.0, 24.0, 0.25, func(v: float) -> void:
		if sky_weather:
			sky_weather.set_manual_hour(v)
			_hour_val.text = sky_weather.formatted_time()
	)
	_hour_slider = hour_pair[0]
	_hour_val = hour_pair[1]

	var wx_row := HBoxContainer.new()
	wx_row.add_theme_constant_override("separation", 8)
	var wx_lbl := _make_label("天气", 14)
	wx_lbl.custom_minimum_size = Vector2(76, 0)
	wx_row.add_child(wx_lbl)
	_weather_opt = OptionButton.new()
	_weather_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if _font_reg:
		_weather_opt.add_theme_font_override("font", _font_reg)
	_weather_opt.add_theme_font_size_override("font_size", 14)
	for wp: Dictionary in SkyWeather.WEATHER_PRESETS:
		_weather_opt.add_item(String(wp.name))
	_weather_opt.item_selected.connect(func(idx: int) -> void:
		if sky_weather:
			sky_weather.set_weather_preset(idx, true)
	)
	wx_row.add_child(_weather_opt)
	left.add_child(wx_row)

	left.add_child(HSeparator.new())

	var toggles_row := HBoxContainer.new()
	toggles_row.add_theme_constant_override("separation", 18)
	left.add_child(toggles_row)

	_auto_shift_chk = CheckButton.new()
	_auto_shift_chk.text = "自动变速"
	if _font_reg:
		_auto_shift_chk.add_theme_font_override("font", _font_reg)
	_auto_shift_chk.add_theme_font_size_override("font_size", 14)
	_auto_shift_chk.toggled.connect(func(on: bool) -> void:
		Settings.auto_shift = on
		if bike:
			bike.dynamics.auto_shift = on
		Settings.save_settings()
	)
	toggles_row.add_child(_auto_shift_chk)

	_hints_chk = CheckButton.new()
	_hints_chk.text = "按键提示"
	if _font_reg:
		_hints_chk.add_theme_font_override("font", _font_reg)
	_hints_chk.add_theme_font_size_override("font_size", 14)
	_hints_chk.toggled.connect(func(on: bool) -> void:
		Settings.show_key_hints = on
		Settings.save_settings()
	)
	toggles_row.add_child(_hints_chk)

	var quality_row := HBoxContainer.new()
	quality_row.add_theme_constant_override("separation", 10)
	var q_lbl := _make_label("画质预设", 14)
	q_lbl.custom_minimum_size = Vector2(96, 0)
	quality_row.add_child(q_lbl)
	_quality_opt = OptionButton.new()
	_quality_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if _font_reg:
		_quality_opt.add_theme_font_override("font", _font_reg)
	_quality_opt.add_theme_font_size_override("font_size", 14)
	for name_str: String in Settings.QUALITY_NAMES:
		_quality_opt.add_item(name_str)
	_quality_opt.item_selected.connect(func(idx: int) -> void:
		Settings.quality = idx
		Settings.apply_quality(get_viewport(), sun, bike_camera.camera if bike_camera else null)
		Settings.save_settings()
	)
	quality_row.add_child(_quality_opt)
	left.add_child(quality_row)

	left.add_child(HSeparator.new())
	left.add_child(_make_label("镜头设置", 15, Color(0.58, 0.86, 0.98), true))

	var fov_pair := _add_slider_row(left, "视野 (FOV)", 65, 95, 1, func(v: float) -> void:
		Settings.fov = v
		_fov_val.text = "%d°" % int(roundf(v))
		Settings.save_settings()
	)
	_fov_slider = fov_pair[0]
	_fov_val = fov_pair[1]

	var shake_pair := _add_slider_row(left, "镜头晃动", 0, 100, 1, func(v: float) -> void:
		Settings.camera_shake = v / 100.0
		_shake_val.text = "%d%%" % int(roundf(v))
		Settings.save_settings()
	)
	_shake_slider = shake_pair[0]
	_shake_val = shake_pair[1]

	var lean_pair := _add_slider_row(left, "随车倾斜", 0, 100, 1, func(v: float) -> void:
		Settings.camera_lean = v / 100.0
		_lean_val.text = "%d%%" % int(roundf(v))
		Settings.save_settings()
	)
	_lean_slider = lean_pair[0]
	_lean_val = lean_pair[1]

	left.add_child(HSeparator.new())
	left.add_child(_make_label("音量设置", 15, Color(0.58, 0.86, 0.98), true))

	_bgm_chk = CheckButton.new()
	_bgm_chk.text = "背景音乐开关"
	if _font_reg:
		_bgm_chk.add_theme_font_override("font", _font_reg)
	_bgm_chk.add_theme_font_size_override("font_size", 14)
	_bgm_chk.toggled.connect(func(on: bool) -> void:
		Settings.bgm_enabled = on
		Settings.apply_audio()
		Settings.save_settings()
	)
	left.add_child(_bgm_chk)

	var master_pair := _add_slider_row(left, "主音量", 0, 100, 1, func(v: float) -> void:
		Settings.master_volume = v / 100.0
		_master_val.text = "%d%%" % int(roundf(v))
		Settings.apply_audio()
		Settings.save_settings()
	)
	_master_slider = master_pair[0]
	_master_val = master_pair[1]

	var bgm_pair := _add_slider_row(left, "背景音乐", 0, 100, 1, func(v: float) -> void:
		Settings.bgm_volume = v / 100.0
		_bgm_vol_val.text = "%d%%" % int(roundf(v))
		Settings.apply_audio()
		Settings.save_settings()
	)
	_bgm_vol_slider = bgm_pair[0]
	_bgm_vol_val = bgm_pair[1]

	var amb_pair := _add_slider_row(left, "环境音效", 0, 100, 1, func(v: float) -> void:
		Settings.ambient_volume = v / 100.0
		_amb_vol_val.text = "%d%%" % int(roundf(v))
		Settings.apply_audio()
		Settings.save_settings()
	)
	_amb_vol_slider = amb_pair[0]
	_amb_vol_val = amb_pair[1]

	var bike_pair := _add_slider_row(left, "骑行音效", 0, 100, 1, func(v: float) -> void:
		Settings.bike_volume = v / 100.0
		_bike_vol_val.text = "%d%%" % int(roundf(v))
		Settings.apply_audio()
		Settings.save_settings()
	)
	_bike_vol_slider = bike_pair[0]
	_bike_vol_val = bike_pair[1]

	var traffic_pair := _add_slider_row(left, "交通音效", 0, 100, 1, func(v: float) -> void:
		Settings.traffic_volume = v / 100.0
		_traffic_vol_val.text = "%d%%" % int(roundf(v))
		Settings.apply_audio()
		Settings.save_settings()
	)
	_traffic_vol_slider = traffic_pair[0]
	_traffic_vol_val = traffic_pair[1]

	# Vertical divider.
	cols.add_child(VSeparator.new())

	# Right column: scrollable key rebinding list.
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	cols.add_child(right)

	var key_header := HBoxContainer.new()
	var key_title := _make_label("键位设置", 15, Color(0.58, 0.86, 0.98), true)
	key_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	key_header.add_child(key_title)
	var reset_btn := Button.new()
	reset_btn.text = "恢复默认键位"
	_style_button(reset_btn)
	reset_btn.pressed.connect(func() -> void:
		_listening_action = &""
		Settings.reset_bindings()
		_refresh_bindings_ui()
		_rebind_hint_lbl.text = "已恢复默认键位"
	)
	key_header.add_child(reset_btn)
	right.add_child(key_header)

	_rebind_hint_lbl = _make_label("点击右侧按钮后按下新键位（Esc 取消）", 12, Color(0.68, 0.76, 0.84))
	right.add_child(_rebind_hint_lbl)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)

	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 5)
	scroll.add_child(list)

	for action: Dictionary in Bindings.ACTIONS:
		var id: StringName = action.id
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := _make_label(action.name, 13, Color(0.88, 0.92, 0.95))
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(110, 0)
		_style_button(btn)
		btn.pressed.connect(func() -> void:
			_listening_action = id
			_rebind_hint_lbl.text = "正在修改「%s」，请按下新键..." % action.name
			_refresh_bindings_ui()
		)
		row.add_child(btn)
		_binding_buttons[id] = btn
		list.add_child(row)
