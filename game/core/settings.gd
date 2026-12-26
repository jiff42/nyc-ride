class_name Settings
## Persistent player settings shared across cameras, audio, quality and UI.
## Stored in user://settings.cfg so preferences and key bindings survive restarts.

const SAVE_PATH := "user://settings.cfg"
const QUALITY_NAMES: Array[String] = ["低", "中", "高"]

static var fov := 75.0
static var camera_shake := 0.7
static var camera_lean := 0.6
static var quality := 1
static var master_volume := 0.8
static var bgm_volume := 0.55
static var bgm_enabled := true
static var ambient_volume := 0.7
static var bike_volume := 0.85
static var traffic_volume := 0.75
static var auto_shift := true
static var show_key_hints := true
static var first_person := false

static var _loaded := false
static var version := 0


static func ensure_loaded() -> void:
	if not _loaded:
		load_settings()


static func ensure_audio_buses() -> void:
	for bus_name: String in ["BGM", "Ambient", "Bike", "Traffic"]:
		if AudioServer.get_bus_index(bus_name) < 0:
			var idx := AudioServer.bus_count
			AudioServer.add_bus(idx)
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, "Master")


static func load_settings() -> void:
	_loaded = true
	Bindings.install()
	ensure_audio_buses()
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		fov = clampf(float(cfg.get_value("camera", "fov", fov)), 65.0, 95.0)
		camera_shake = clampf(float(cfg.get_value("camera", "shake", camera_shake)), 0.0, 1.0)
		camera_lean = clampf(float(cfg.get_value("camera", "lean", camera_lean)), 0.0, 1.0)
		first_person = bool(cfg.get_value("camera", "first_person", first_person))
		quality = clampi(int(cfg.get_value("graphics", "quality", quality)), 0, 2)
		master_volume = clampf(float(cfg.get_value("audio", "master", master_volume)), 0.0, 1.0)
		bgm_volume = clampf(float(cfg.get_value("audio", "bgm", bgm_volume)), 0.0, 1.0)
		bgm_enabled = bool(cfg.get_value("audio", "bgm_enabled", bgm_enabled))
		ambient_volume = clampf(float(cfg.get_value("audio", "ambient", ambient_volume)), 0.0, 1.0)
		bike_volume = clampf(float(cfg.get_value("audio", "bike", bike_volume)), 0.0, 1.0)
		traffic_volume = clampf(float(cfg.get_value("audio", "traffic", traffic_volume)), 0.0, 1.0)
		auto_shift = bool(cfg.get_value("riding", "auto_shift", auto_shift))
		show_key_hints = bool(cfg.get_value("ui", "show_key_hints", show_key_hints))
		for action: Dictionary in Bindings.ACTIONS:
			var id: StringName = action.id
			if cfg.has_section_key("bindings", String(id)):
				var code := int(cfg.get_value("bindings", String(id), Bindings.default_code(id)))
				if not Bindings.RESERVED.has(code):
					Bindings.assign(id, code)
	apply_audio()
	version += 1


static func save_settings() -> void:
	ensure_loaded()
	var cfg := ConfigFile.new()
	cfg.set_value("camera", "fov", fov)
	cfg.set_value("camera", "shake", camera_shake)
	cfg.set_value("camera", "lean", camera_lean)
	cfg.set_value("camera", "first_person", first_person)
	cfg.set_value("graphics", "quality", quality)
	cfg.set_value("audio", "master", master_volume)
	cfg.set_value("audio", "bgm", bgm_volume)
	cfg.set_value("audio", "bgm_enabled", bgm_enabled)
	cfg.set_value("audio", "ambient", ambient_volume)
	cfg.set_value("audio", "bike", bike_volume)
	cfg.set_value("audio", "traffic", traffic_volume)
	cfg.set_value("riding", "auto_shift", auto_shift)
	cfg.set_value("ui", "show_key_hints", show_key_hints)
	for action: Dictionary in Bindings.ACTIONS:
		var id: StringName = action.id
		cfg.set_value("bindings", String(id), Bindings.code_of(id))
	cfg.save(SAVE_PATH)
	version += 1


static func reset_bindings() -> void:
	ensure_loaded()
	for action: Dictionary in Bindings.ACTIONS:
		Bindings.assign(action.id, Bindings.default_code(action.id))
	save_settings()


static func set_binding(id: StringName, code: int) -> StringName:
	ensure_loaded()
	if Bindings.RESERVED.has(code):
		return &""
	var conflict := Bindings.used_by(code, id)
	if conflict != &"":
		Bindings.assign(conflict, KEY_NONE)
	Bindings.assign(id, code)
	save_settings()
	return conflict


static func _set_bus_level(bus_name: String, vol: float, muted := false) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx >= 0:
		AudioServer.set_bus_mute(idx, muted or vol <= 0.001)
		AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(vol, 0.0001)))


static func apply_audio() -> void:
	ensure_audio_buses()
	_set_bus_level("Master", master_volume)
	_set_bus_level("BGM", bgm_volume, not bgm_enabled)
	_set_bus_level("Ambient", ambient_volume)
	_set_bus_level("Bike", bike_volume)
	_set_bus_level("Traffic", traffic_volume)


static func apply_quality(viewport: Viewport = null, sun: DirectionalLight3D = null, camera: Camera3D = null) -> void:
	ensure_loaded()
	var msaa := Viewport.MSAA_2X
	var shadow_dist := 90.0
	var far_clip := 1100.0
	var shadow_atlas := 2048
	match quality:
		0:
			msaa = Viewport.MSAA_DISABLED
			shadow_dist = 45.0
			far_clip = 650.0
			shadow_atlas = 1024
		1:
			msaa = Viewport.MSAA_2X
			shadow_dist = 90.0
			far_clip = 1100.0
			shadow_atlas = 2048
		2:
			msaa = Viewport.MSAA_4X
			shadow_dist = 160.0
			far_clip = 1800.0
			shadow_atlas = 4096
	if viewport:
		viewport.msaa_3d = msaa
	if sun:
		sun.directional_shadow_max_distance = shadow_dist
		sun.shadow_enabled = true
	if camera:
		camera.far = far_clip
	if RenderingServer.get_current_rendering_driver_name() != "dummy":
		RenderingServer.directional_shadow_atlas_set_size(shadow_atlas, true)


static func quality_label() -> String:
	return QUALITY_NAMES[clampi(quality, 0, QUALITY_NAMES.size() - 1)]
