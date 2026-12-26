class_name CityAudio
extends Node3D
## Dynamic NYC BGM & spatial urban ambient audio engine.
## - 3 original looping CC0 BGM tracks (day lo-fi, park ambient, night jazz) crossfaded smoothly
##   by Central Park proximity, time of day, and weather (bus "BGM").
## - Layered urban ambient beds: distant city traffic, park birds, rain patter, crowd murmur (bus "Ambient").
## - Spatial 3D SFX pool: passing vehicles (from TrafficManager) & distant soft NYC horns (bus "Traffic").

const AUDIO_DIR := "res://assets/audio/city/"
const TRACK_DAY := &"day_lofi"
const TRACK_PARK := &"park_ambient"
const TRACK_NIGHT := &"night_jazz"

var bike: Bike
var traffic_manager: TrafficManager
var pedestrian_manager: PedestrianManager

var _bgm_players := {} # StringName -> AudioStreamPlayer
var _bgm_gain := {}    # StringName -> float
var _active_track: StringName = TRACK_DAY

var _city_player: AudioStreamPlayer
var _birds_player: AudioStreamPlayer
var _rain_player: AudioStreamPlayer
var _crowd_player: AudioStreamPlayer

var _sfx_pass: AudioStream
var _sfx_horns: Array[AudioStream] = []
var _pool3d: Array[AudioStreamPlayer3D] = []
var _pool_idx := 0
var _horn_timer := 6.5
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 20260404
	Settings.ensure_loaded()
	Settings.ensure_audio_buses()
	_setup_bgm()
	_setup_ambient()
	_setup_spatial_sfx()


func setup(target_bike: Bike, tm: TrafficManager = null, pm: PedestrianManager = null) -> void:
	bike = target_bike
	if traffic_manager and traffic_manager.vehicle_passed.is_connected(_on_vehicle_passed):
		traffic_manager.vehicle_passed.disconnect(_on_vehicle_passed)
	traffic_manager = tm
	pedestrian_manager = pm
	if traffic_manager and not traffic_manager.vehicle_passed.is_connected(_on_vehicle_passed):
		traffic_manager.vehicle_passed.connect(_on_vehicle_passed)


func _load_loop(filename: String) -> AudioStream:
	var path := AUDIO_DIR + filename
	if not ResourceLoader.exists(path):
		return null
	var s := ResourceLoader.load(path) as AudioStream
	if s is AudioStreamOggVorbis:
		(s as AudioStreamOggVorbis).loop = true
	elif s is AudioStreamWAV:
		var w := s as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * w.mix_rate)
	return s


func _setup_bgm() -> void:
	var map := {
		TRACK_DAY: "bgm_day_lofi.ogg",
		TRACK_PARK: "bgm_park_ambient.ogg",
		TRACK_NIGHT: "bgm_night_jazz.ogg",
	}
	for id: StringName in map:
		var p := AudioStreamPlayer.new()
		p.name = "BGM_" + String(id)
		p.bus = "BGM"
		p.volume_db = -80.0
		var st := _load_loop(String(map[id]))
		if st:
			p.stream = st
			add_child(p)
			p.play()
		else:
			add_child(p)
		_bgm_players[id] = p
		_bgm_gain[id] = 1.0 if id == TRACK_DAY else 0.0


func _setup_ambient() -> void:
	_city_player = _make_amb_player("AmbCity", "amb_city_bed.ogg")
	_birds_player = _make_amb_player("AmbBirds", "amb_park_birds.ogg")
	_rain_player = _make_amb_player("AmbRain", "amb_rain_loop.ogg")
	_crowd_player = _make_amb_player("AmbCrowd", "sfx_crowd_murmur.ogg")


func _make_amb_player(node_name: String, filename: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.bus = "Ambient"
	p.volume_db = -80.0
	var st := _load_loop(filename)
	if st:
		p.stream = st
		add_child(p)
		p.play()
	else:
		add_child(p)
	return p


func _setup_spatial_sfx() -> void:
	var p_path := AUDIO_DIR + "sfx_car_pass.wav"
	if ResourceLoader.exists(p_path):
		_sfx_pass = ResourceLoader.load(p_path) as AudioStream
	for hname: String in ["sfx_horn_1.wav", "sfx_horn_2.wav"]:
		var hp := AUDIO_DIR + hname
		if ResourceLoader.exists(hp):
			var hs := ResourceLoader.load(hp) as AudioStream
			if hs:
				_sfx_horns.append(hs)
	for i in 4:
		var p3 := AudioStreamPlayer3D.new()
		p3.name = "Traffic3D_%d" % i
		p3.bus = "Traffic"
		p3.unit_size = 10.0
		p3.max_distance = 75.0
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(p3)
		_pool3d.append(p3)


## Estimates [0..1] Central Park proximity based on Columbus Circle (0,0) -> north-east park quadrant.
func park_factor(pos: Vector3) -> float:
	# Central Park lies roughly x > 45 and z < -55 in project world coordinates
	var fx := smoothstep(10.0, 140.0, pos.x)
	var fz := smoothstep(-10.0, -140.0, pos.z)
	return clampf(fx * fz, 0.0, 1.0)


func target_bgm_track(pos: Vector3, night_v: float, wet_v: float) -> StringName:
	if night_v > 0.45 or wet_v > 0.55:
		return TRACK_NIGHT
	if park_factor(pos) > 0.45:
		return TRACK_PARK
	return TRACK_DAY


func loaded_stream_count() -> int:
	var c := 0
	for id: StringName in _bgm_players:
		if (_bgm_players[id] as AudioStreamPlayer).stream != null:
			c += 1
	for p: AudioStreamPlayer in [_city_player, _birds_player, _rain_player, _crowd_player]:
		if p and p.stream != null:
			c += 1
	if _sfx_pass != null:
		c += 1
	c += _sfx_horns.size()
	return c


func _process(delta: float) -> void:
	var pos := bike.global_position if bike and is_instance_valid(bike) else Vector3.ZERO
	var pf := park_factor(pos)
	var night_v := Weather.night
	var wet_v := Weather.wetness
	var ped_f := clampf(float(pedestrian_manager.active_count()) / 42.0, 0.0, 1.0) if pedestrian_manager else 0.4

	# 1. Crossfade BGM track smoothly (~3 s fade)
	_active_track = target_bgm_track(pos, night_v, wet_v)
	var bgm_rate := 1.0 - exp(-0.9 * delta)
	for id: StringName in _bgm_players:
		var target := (0.62 if id == _active_track else 0.0)
		if not Settings.bgm_enabled:
			target = 0.0
		var g := lerpf(float(_bgm_gain[id]), target, bgm_rate)
		_bgm_gain[id] = g
		var p := _bgm_players[id] as AudioStreamPlayer
		p.volume_db = linear_to_db(maxf(g, 0.0001)) if g > 0.001 else -80.0

	# 2. Mix urban ambient beds dynamically
	var amb_rate := 1.0 - exp(-2.2 * delta)
	_set_gain(_city_player, lerpf(0.36, 0.14, pf) * lerpf(1.0, 0.62, night_v), amb_rate)
	_set_gain(_birds_player, lerpf(0.04, 0.34, pf) * (1.0 - night_v * 0.85) * (1.0 - wet_v * 0.75), amb_rate)
	_set_gain(_rain_player, wet_v * 0.46, amb_rate)
	_set_gain(_crowd_player, ped_f * lerpf(0.24, 0.08, pf) * lerpf(1.0, 0.45, night_v) * (1.0 - wet_v * 0.4), amb_rate)

	# 3. Occasional distant softened NYC cab horns in busy daytime commercial zones
	_horn_timer -= delta
	if _horn_timer <= 0.0:
		_horn_timer = _rng.randf_range(9.0, 21.0)
		if pf < 0.6 and night_v < 0.75 and not _sfx_horns.is_empty():
			var ang := _rng.randf() * TAU
			var dist := _rng.randf_range(24.0, 52.0)
			var hpos := pos + Vector3(cos(ang) * dist, 1.5, sin(ang) * dist)
			_play_3d(_sfx_horns[_rng.randi_range(0, _sfx_horns.size() - 1)], hpos, 0.42, _rng.randf_range(0.95, 1.05))


func _on_vehicle_passed(world_pos: Vector3, speed_mps: float) -> void:
	if _sfx_pass == null:
		return
	var gain := clampf(speed_mps / 10.0, 0.35, 1.0) * 0.65
	_play_3d(_sfx_pass, world_pos + Vector3.UP * 0.8, gain, _rng.randf_range(0.90, 1.12))


func _play_3d(stream: AudioStream, world_pos: Vector3, gain: float, pitch := 1.0) -> void:
	if stream == null or _pool3d.is_empty():
		return
	var p3 := _pool3d[_pool_idx % _pool3d.size()]
	_pool_idx += 1
	p3.global_position = world_pos
	p3.stream = stream
	p3.volume_db = linear_to_db(maxf(gain, 0.0001))
	p3.pitch_scale = pitch
	p3.play()


func _set_gain(player: AudioStreamPlayer, target: float, blend: float) -> void:
	if player == null:
		return
	var tdb := linear_to_db(maxf(target, 0.0001)) if target > 0.001 else -80.0
	player.volume_db = lerpf(player.volume_db, tdb, blend)
