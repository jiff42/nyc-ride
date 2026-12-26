class_name SkyWeather
extends Node3D
## Dynamic NYC day/night cycle, offline DST clock (America/New_York),
## weather presets, async Open-Meteo live weather with silent offline fallback,
## and Mobile-safe rain/snow GPUParticles3D.

const WEATHER_URL := "https://api.open-meteo.com/v1/forecast?latitude=40.768&longitude=-73.982&current=weather_code,cloud_cover,precipitation"
const CACHE_PATH := "user://weather_cache.json"

const TIME_PRESETS: Array[Dictionary] = [
	{"name": "上午 10:30", "hour": 10.5, "live": false},
	{"name": "清晨 07:00", "hour": 7.0, "live": false},
	{"name": "黄昏 18:15", "hour": 18.25, "live": false},
	{"name": "夜晚 21:30", "hour": 21.5, "live": false},
	{"name": "纽约实时时间", "hour": 10.5, "live": true},
]

const WEATHER_PRESETS: Array[Dictionary] = [
	{"id": &"clear", "name": "晴天", "cloud": 0.0, "wet": 0.0, "snow": 0.0, "fog": 0.00028, "precip": &"none"},
	{"id": &"cloudy", "name": "多云", "cloud": 0.65, "wet": 0.15, "snow": 0.0, "fog": 0.00055, "precip": &"none"},
	{"id": &"rain", "name": "小雨", "cloud": 0.90, "wet": 0.85, "snow": 0.0, "fog": 0.00125, "precip": &"rain"},
	{"id": &"fog", "name": "雾天", "cloud": 0.78, "wet": 0.25, "snow": 0.0, "fog": 0.00380, "precip": &"none"},
	{"id": &"snow", "name": "小雪", "cloud": 0.82, "wet": 0.35, "snow": 0.78, "fog": 0.00165, "precip": &"snow"},
	{"id": &"live", "name": "纽约实时天气", "cloud": 0.0, "wet": 0.0, "snow": 0.0, "fog": 0.00028, "precip": &"none"},
]

var hour := 10.5
var time_preset_idx := 0
var time_live := false
var time_scale := 0.0 ## 0.0 = static manual hour, 1.0 = real-time progression

var weather_preset_idx := 0
var active_weather_id: StringName = &"clear"
var follow_target: Node3D
var bike: Bike

var world_env: WorldEnvironment
var env: Environment
var sky_mat: ProceduralSkyMaterial
var sun: DirectionalLight3D

var _rain_particles: GPUParticles3D
var _snow_particles: GPUParticles3D
var _probe: ReflectionProbe
var _probe_pos := Vector3(1e9, 0.0, 1e9)
var _probe_hour := -99.0
var _probe_cloud := -1.0
var _probe_wet := -1.0
var _http: HTTPRequest
var _last_night_auto := false
var _cloud := 0.0
var _target_cloud := 0.0
var _target_wet := 0.0
var _target_snow := 0.0
var _target_fog := 0.00028
var _live_label := "晴天"


func _ready() -> void:
	_build_sky_and_sun()
	_build_precipitation()
	_build_http()
	_apply_weather_targets(true)
	_apply_atmosphere()


func _build_sky_and_sun() -> void:
	sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sky_curve = 0.14
	sky_mat.ground_curve = 0.04
	sky_mat.sun_angle_max = 18.0
	sky_mat.sun_curve = 0.12
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128

	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.88
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.00
	env.tonemap_white = 6.0
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.03
	env.adjustment_saturation = 1.02
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.00028
	env.fog_sky_affect = 0.16
	env.glow_enabled = false
	env.glow_intensity = 0.32
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 1.25

	world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 220.0
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.4
	sun.shadow_blur = 1.5
	add_child(sun)

	_probe = ReflectionProbe.new()
	_probe.name = "StreetReflectionProbe"
	_probe.update_mode = ReflectionProbe.UPDATE_ONCE
	_probe.size = Vector3(130.0, 50.0, 130.0)
	_probe.origin_offset = Vector3(0.0, 4.0, 0.0)
	_probe.intensity = 0.85
	_probe.box_projection = true
	_probe.enable_shadows = false
	_probe.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT
	add_child(_probe)


func _build_precipitation() -> void:
	# Rain streaks
	_rain_particles = GPUParticles3D.new()
	_rain_particles.name = "RainParticles"
	_rain_particles.amount = 420
	_rain_particles.lifetime = 0.65
	_rain_particles.preprocess = 0.2
	_rain_particles.visibility_aabb = AABB(Vector3(-25, -20, -25), Vector3(50, 30, 50))
	_rain_particles.emitting = false
	var rpm := ParticleProcessMaterial.new()
	rpm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	rpm.emission_box_extents = Vector3(18.0, 2.0, 18.0)
	rpm.direction = Vector3(0.08, -1.0, 0.02)
	rpm.spread = 3.0
	rpm.initial_velocity_min = 18.0
	rpm.initial_velocity_max = 24.0
	rpm.gravity = Vector3(0.0, -9.8, 0.0)
	_rain_particles.process_material = rpm
	var rq := BoxMesh.new()
	rq.size = Vector3(0.008, 0.55, 0.008)
	var rmat := StandardMaterial3D.new()
	rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rmat.albedo_color = Color(0.80, 0.87, 0.96, 0.30)
	rmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rq.material = rmat
	_rain_particles.draw_pass_1 = rq
	add_child(_rain_particles)

	# Soft snowflakes
	_snow_particles = GPUParticles3D.new()
	_snow_particles.name = "SnowParticles"
	_snow_particles.amount = 380
	_snow_particles.lifetime = 3.2
	_snow_particles.preprocess = 0.8
	_snow_particles.visibility_aabb = AABB(Vector3(-25, -20, -25), Vector3(50, 30, 50))
	_snow_particles.emitting = false
	var spm := ParticleProcessMaterial.new()
	spm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	spm.emission_box_extents = Vector3(18.0, 2.5, 18.0)
	spm.direction = Vector3(0.15, -1.0, 0.1)
	spm.spread = 22.0
	spm.initial_velocity_min = 1.6
	spm.initial_velocity_max = 2.8
	spm.gravity = Vector3(0.0, -0.45, 0.0)
	_snow_particles.process_material = spm
	var sq := BoxMesh.new()
	sq.size = Vector3(0.06, 0.06, 0.06)
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.albedo_color = Color(0.95, 0.97, 1.0, 0.82)
	smat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sq.material = smat
	_snow_particles.draw_pass_1 = sq
	add_child(_snow_particles)


func _build_http() -> void:
	_http = HTTPRequest.new()
	_http.timeout = 4.0
	_http.request_completed.connect(_on_weather_response)
	add_child(_http)


func _process(delta: float) -> void:
	if time_live:
		hour = nyc_live_hour()
	elif time_scale > 0.0:
		hour = fposmod(hour + delta * (time_scale / 3600.0), 24.0)

	var blend := 1.0 - exp(-2.5 * delta)
	_cloud = lerpf(_cloud, _target_cloud, blend)
	Weather.wetness = lerpf(Weather.wetness, _target_wet, blend)
	Weather.snow = lerpf(Weather.snow, _target_snow, blend)
	env.fog_density = lerpf(env.fog_density, _target_fog, blend)
	_apply_atmosphere()

	if follow_target and is_instance_valid(follow_target):
		var anchor := follow_target.global_position + Vector3(0.0, 11.0, 0.0)
		_rain_particles.global_position = anchor
		_snow_particles.global_position = anchor
		_refresh_probe(follow_target.global_position)


func _refresh_probe(target_pos: Vector3) -> void:
	if _probe == null:
		return
	var moved := target_pos.distance_to(_probe_pos) > 55.0
	var time_changed := absf(hour - _probe_hour) > 0.75
	var weather_changed := absf(_cloud - _probe_cloud) > 0.25 or absf(Weather.wetness - _probe_wet) > 0.30
	if moved or time_changed or weather_changed:
		_probe_pos = target_pos
		_probe_hour = hour
		_probe_cloud = _cloud
		_probe_wet = Weather.wetness
		_probe.global_position = target_pos + Vector3(0.0, 8.0, 0.0)
		# Toggling update_mode forces UPDATE_ONCE re-bake when weather/time changed without moving
		_probe.update_mode = ReflectionProbe.UPDATE_ALWAYS
		_probe.update_mode = ReflectionProbe.UPDATE_ONCE


func set_time_preset(idx: int) -> void:
	time_preset_idx = clampi(idx, 0, TIME_PRESETS.size() - 1)
	var p: Dictionary = TIME_PRESETS[time_preset_idx]
	time_live = bool(p.live)
	if time_live:
		hour = nyc_live_hour()
	else:
		hour = float(p.hour)
	_apply_atmosphere()


func set_manual_hour(h: float) -> void:
	time_live = false
	hour = fposmod(h, 24.0)
	_apply_atmosphere()


func set_weather_preset(idx: int, instant := false) -> void:
	weather_preset_idx = clampi(idx, 0, WEATHER_PRESETS.size() - 1)
	var p: Dictionary = WEATHER_PRESETS[weather_preset_idx]
	if p.id == &"live":
		_load_cached_weather()
		_fetch_live_weather()
		if instant:
			_apply_weather_targets(true)
	else:
		active_weather_id = p.id
		_target_cloud = float(p.cloud)
		_target_wet = float(p.wet)
		_target_snow = float(p.snow)
		_target_fog = float(p.fog)
		Weather.label = String(p.name)
		_set_precip(p.precip)
		if instant:
			_apply_weather_targets(true)


func _apply_weather_targets(instant: bool) -> void:
	if instant:
		_cloud = _target_cloud
		Weather.wetness = _target_wet
		Weather.snow = _target_snow
		if env:
			env.fog_density = _target_fog
	_apply_atmosphere()


func _set_precip(kind: StringName) -> void:
	if _rain_particles:
		_rain_particles.emitting = kind == &"rain"
	if _snow_particles:
		_snow_particles.emitting = kind == &"snow"


func _apply_atmosphere() -> void:
	if sky_mat == null or env == null or sun == null:
		return
	var el := 48.0 * cos((hour - 12.5) / 24.0 * TAU) + 3.0
	var night_v := clampf(1.0 - smoothstep(-6.0, 6.0, el), 0.0, 1.0)
	var warm := clampf(1.0 - maxf(el, 0.0) / 26.0, 0.0, 1.0) * (1.0 - _cloud * 0.55)
	Weather.night = night_v

	# Auto turn bike lights on at dusk/night and off when returning to daytime (manual L toggle still works).
	if bike and is_instance_valid(bike):
		var want_auto := night_v > 0.45
		if want_auto and not _last_night_auto:
			bike.lights_on = true
		elif night_v < 0.25 and _last_night_auto:
			bike.lights_on = false
			_last_night_auto = false
		if want_auto:
			_last_night_auto = true

	var day_top := Color(0.19, 0.40, 0.72).lerp(Color(0.42, 0.47, 0.53), _cloud)
	var day_hor := Color(0.72, 0.79, 0.86).lerp(Color(0.58, 0.62, 0.67), _cloud)
	var dusk_top := Color(0.16, 0.23, 0.44)
	var dusk_hor := Color(0.96, 0.56, 0.30)
	var night_top := Color(0.03, 0.05, 0.10)
	var night_hor := Color(0.15, 0.17, 0.24)

	sky_mat.sky_top_color = day_top.lerp(dusk_top, warm).lerp(night_top, night_v)
	sky_mat.sky_horizon_color = day_hor.lerp(dusk_hor, warm).lerp(night_hor, night_v)
	sky_mat.ground_bottom_color = Color(0.24, 0.23, 0.22).lerp(Color(0.05, 0.06, 0.08), night_v)
	sky_mat.ground_horizon_color = sky_mat.sky_horizon_color

	env.ambient_light_energy = lerpf(lerpf(0.96, 0.78, _cloud), 0.72, night_v)
	env.fog_light_color = sky_mat.sky_horizon_color
	env.glow_enabled = night_v > 0.3

	var az := deg_to_rad(180.0 + (hour - 12.5) * 15.5)
	var e := deg_to_rad(maxf(el, 28.0 if night_v > 0.85 else 5.0))
	var dir := Vector3(sin(az) * cos(e), sin(e), -cos(az) * cos(e))
	if is_inside_tree():
		sun.look_at_from_position(dir, Vector3.ZERO)
	sun.light_color = Color(1.0, 0.95, 0.87).lerp(Color(1.0, 0.56, 0.28), warm).lerp(Color(0.66, 0.76, 0.98), night_v)
	sun.light_energy = lerpf(lerpf(1.90, 0.68, _cloud), 0.42, night_v)


func formatted_time() -> String:
	var total_m := int(round(fposmod(hour, 24.0) * 60.0)) % 1440
	return "%02d:%02d" % [total_m / 60, total_m % 60]


func weather_name() -> String:
	return _live_label if weather_preset_idx == 5 else String(WEATHER_PRESETS[weather_preset_idx].name)


func _fetch_live_weather() -> void:
	if _http == null:
		return
	if _http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	var err := _http.request(WEATHER_URL)
	if err != OK:
		pass # Silent offline fallback


func _on_weather_response(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var parsed = JSON.parse_string(body.get_string_from_utf8())
	if not (parsed is Dictionary) or not parsed.has("current"):
		return
	var cur: Dictionary = parsed.current
	var wmo := int(cur.get("weather_code", 0))
	var preset_idx := _map_wmo_to_preset(wmo)
	_save_cached_weather(wmo, preset_idx)
	if weather_preset_idx == 5:
		var p: Dictionary = WEATHER_PRESETS[preset_idx]
		active_weather_id = p.id
		_target_cloud = float(p.cloud)
		_target_wet = float(p.wet)
		_target_snow = float(p.snow)
		_target_fog = float(p.fog)
		_live_label = String(p.name) + " (实时)"
		Weather.label = _live_label
		_set_precip(p.precip)


func _map_wmo_to_preset(wmo: int) -> int:
	if wmo in [71, 73, 75, 77, 85, 86]:
		return 4 # snow
	if wmo in [45, 48]:
		return 3 # fog
	if wmo >= 51 and wmo <= 67 or wmo in [80, 81, 82, 95, 96, 99]:
		return 2 # rain
	if wmo in [2, 3]:
		return 1 # cloudy
	return 0 # clear


func _save_cached_weather(wmo: int, preset_idx: int) -> void:
	var f := FileAccess.open(CACHE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"wmo": wmo, "preset": preset_idx, "unix": Time.get_unix_time_from_system()}))
		f.close()


func _load_cached_weather() -> void:
	var idx := 0
	if FileAccess.file_exists(CACHE_PATH):
		var f := FileAccess.open(CACHE_PATH, FileAccess.READ)
		if f:
			var parsed = JSON.parse_string(f.get_as_text())
			f.close()
			if parsed is Dictionary:
				idx = clampi(int(parsed.get("preset", 0)), 0, 4)
	var p: Dictionary = WEATHER_PRESETS[idx]
	active_weather_id = p.id
	_target_cloud = float(p.cloud)
	_target_wet = float(p.wet)
	_target_snow = float(p.snow)
	_target_fog = float(p.fog)
	_live_label = String(p.name) + " (离线缓存)" if FileAccess.file_exists(CACHE_PATH) else String(p.name)
	Weather.label = _live_label
	_set_precip(p.precip)


## Computes true America/New_York local hour from UTC system clock with exact US DST rules.
static func nyc_live_hour() -> float:
	var utc := Time.get_datetime_dict_from_system(true)
	var y := int(utc.year)
	var m := int(utc.month)
	var d := int(utc.day)
	var h := int(utc.hour)
	var dst := false
	if m > 3 and m < 11:
		dst = true
	elif m == 3:
		var second_sun := _nth_sunday(y, 3, 2)
		dst = d > second_sun or (d == second_sun and h >= 7)
	elif m == 11:
		var first_sun := _nth_sunday(y, 11, 1)
		dst = d < first_sun or (d == first_sun and h < 6)
	var offset_h := -4.0 if dst else -5.0
	return fposmod(float(h) + float(utc.minute) / 60.0 + float(utc.second) / 3600.0 + offset_h, 24.0)


static func _nth_sunday(year: int, month: int, nth: int) -> int:
	# Find weekday of the 1st of the month using Godot's Unix time conversion.
	var first := {"year": year, "month": month, "day": 1, "hour": 12, "minute": 0, "second": 0}
	var unix := Time.get_unix_time_from_datetime_dict(first)
	var info := Time.get_datetime_dict_from_unix_time(unix)
	var wd := int(info.weekday) # 0 = Sunday
	var first_sun := 1 + ((7 - wd) % 7)
	return first_sun + (nth - 1) * 7
