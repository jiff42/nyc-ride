class_name BikeAudio
extends Node3D
## Bicycle audio engine: loads WAV/OGG assets from res://assets/audio/bike/ when present
## and falls back to procedural AudioStreamWAV synthesis for every missing sound.

const AUDIO_DIR := "res://assets/audio/bike/"
const SAMPLE_RATE := 22050
const FREEWHEEL_PAWLS := 24
const SURFACE_IDS: Array[StringName] = [&"asphalt", &"concrete", &"cobble", &"gravel", &"grass", &"wet"]

var bike: Bike

var _rng := RandomNumberGenerator.new()
var _last_wheel_angle := 0.0
var _click_accum := 0.0
var _click_index := 0

var _freewheel_streams: Array[AudioStream] = []
var _shift_streams: Array[AudioStream] = []
var _bell_streams: Array[AudioStream] = []
var _bump_streams: Array[AudioStream] = []
var _impact_streams: Array[AudioStream] = []

var _chain_player: AudioStreamPlayer
var _wind_player: AudioStreamPlayer
var _brake_rub_player: AudioStreamPlayer
var _brake_squeal_player: AudioStreamPlayer
var _wet_tyre_player: AudioStreamPlayer
var _tyre_players := {}
var _oneshot_pool: Array[AudioStreamPlayer] = []
var _pool_cursor := 0
var _bell_player: AudioStreamPlayer


func _ready() -> void:
	_rng.seed = 42
	Settings.ensure_loaded()
	_load_or_synth_all()
	_create_players()
	if bike:
		_connect_bike()


func setup(target_bike: Bike) -> void:
	if bike:
		_disconnect_bike()
	bike = target_bike
	if bike:
		_last_wheel_angle = bike.wheel_angle
		if is_inside_tree():
			_connect_bike()


func _connect_bike() -> void:
	if not bike.shifted.is_connected(_on_shifted):
		bike.shifted.connect(_on_shifted)
	if not bike.bell_rung.is_connected(_on_bell_rung):
		bike.bell_rung.connect(_on_bell_rung)
	if not bike.bumped.is_connected(_on_bumped):
		bike.bumped.connect(_on_bumped)
	if not bike.collided.is_connected(_on_collided):
		bike.collided.connect(_on_collided)
	_last_wheel_angle = bike.wheel_angle


func _disconnect_bike() -> void:
	if bike.shifted.is_connected(_on_shifted):
		bike.shifted.disconnect(_on_shifted)
	if bike.bell_rung.is_connected(_on_bell_rung):
		bike.bell_rung.disconnect(_on_bell_rung)
	if bike.bumped.is_connected(_on_bumped):
		bike.bumped.disconnect(_on_bumped)
	if bike.collided.is_connected(_on_collided):
		bike.collided.disconnect(_on_collided)


func _load_or_synth_all() -> void:
	_freewheel_streams = _load_variants("freewheel_click")
	if _freewheel_streams.is_empty():
		_freewheel_streams.append(_synth_click(3600.0, 0.012, 0.35))
		_freewheel_streams.append(_synth_click(4150.0, 0.011, 0.32))

	_shift_streams = _load_variants("shift")
	if _shift_streams.is_empty():
		_shift_streams.append(_synth_shift())

	_bell_streams = _load_variants("bell")
	if _bell_streams.is_empty():
		_bell_streams.append(_synth_bell())

	_bump_streams = _load_variants("kerb")
	if _bump_streams.is_empty():
		_bump_streams = _load_variants("seam")
	if _bump_streams.is_empty():
		_bump_streams.append(_synth_bump(95.0, 0.09, 0.55))
		_bump_streams.append(_synth_bump(120.0, 0.07, 0.48))

	_impact_streams = _load_variants("impact")
	if _impact_streams.is_empty():
		_impact_streams.append(_synth_bump(68.0, 0.16, 0.78))


func _create_players() -> void:
	Settings.ensure_audio_buses()
	_chain_player = _make_loop_player(_load_single("chain_loop", _synth_chain_loop()), "Bike")
	_wind_player = _make_loop_player(_load_single("wind_loop", _synth_wind_loop()), "Ambient")
	_brake_rub_player = _make_loop_player(_load_single("brake_rub", _synth_brake_rub()), "Bike")
	_brake_squeal_player = _make_loop_player(_load_single("brake_squeal_wet", _synth_brake_squeal()), "Bike")

	for id: StringName in SURFACE_IDS:
		var stream := _load_single("tyre_" + String(id), _synth_tyre_loop(id))
		var p := _make_loop_player(stream, "Bike")
		if id == &"wet":
			_wet_tyre_player = p
		else:
			_tyre_players[id] = p

	_bell_player = AudioStreamPlayer.new()
	_bell_player.name = "BellPlayer"
	_bell_player.bus = "Bike"
	add_child(_bell_player)

	for i in 6:
		var p := AudioStreamPlayer.new()
		p.name = "OneShot_%d" % i
		p.bus = "Bike"
		add_child(p)
		_oneshot_pool.append(p)


func _make_loop_player(stream: AudioStream, bus_name := "Bike") -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.bus = bus_name
	p.volume_db = -80.0
	add_child(p)
	p.play()
	return p


func _load_single(id: String, fallback: AudioStream) -> AudioStream:
	for ext: String in [".wav", ".ogg"]:
		var path: String = AUDIO_DIR + id + ext
		if ResourceLoader.exists(path):
			var loaded := ResourceLoader.load(path) as AudioStream
			if loaded:
				if loaded is AudioStreamWAV:
					var wav := loaded as AudioStreamWAV
					if wav.loop_mode == AudioStreamWAV.LOOP_DISABLED and wav.get_length() > 0.2:
						wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
						wav.loop_begin = 0
						wav.loop_end = int(wav.get_length() * wav.mix_rate)
				elif loaded is AudioStreamOggVorbis:
					(loaded as AudioStreamOggVorbis).loop = true
				return loaded
	return fallback


func _load_variants(id: String) -> Array[AudioStream]:
	var list: Array[AudioStream] = []
	for ext: String in [".wav", ".ogg"]:
		var direct: String = AUDIO_DIR + id + ext
		if ResourceLoader.exists(direct):
			var s := ResourceLoader.load(direct) as AudioStream
			if s:
				list.append(s)
		for i in range(1, 7):
			for fmt: String in ["%s_%02d%s", "%s_%d%s"]:
				var p: String = AUDIO_DIR + (fmt % [id, i, ext])
				if ResourceLoader.exists(p):
					var s2 := ResourceLoader.load(p) as AudioStream
					if s2:
						list.append(s2)
	return list


func _process(delta: float) -> void:
	if bike == null:
		return
	var d := bike.dynamics
	var speed := absf(d.speed)
	# Bus "Bike" and bus "Ambient" handle Settings volume & mute cleanly (avoid double attenuation).
	var bike_vol := 1.0
	var amb_vol := 1.0
	var wet := Weather.wetness

	# Freewheel ratchet clicks driven by actual wheel rotation when coasting.
	var wheel_delta := fposmod(bike.wheel_angle - _last_wheel_angle + PI, TAU) - PI
	_last_wheel_angle = bike.wheel_angle
	if not d.driving and speed > 0.4 and bike_vol > 0.01:
		_click_accum += absf(wheel_delta) * FREEWHEEL_PAWLS / TAU
		var clicks := 0
		while _click_accum >= 1.0 and clicks < 3:
			_click_accum -= 1.0
			clicks += 1
			var s := _freewheel_streams[_click_index % _freewheel_streams.size()]
			_click_index += 1
			var gain := clampf(smoothstep(0.4, 6.0, speed) * 0.28 * bike_vol, 0.02, 0.45)
			_play_oneshot(s, gain, _rng.randf_range(0.95, 1.06))
	else:
		_click_accum = 0.0

	# Chain hum while pedaling.
	var chain_gain := 0.0
	if d.driving and speed > 0.3:
		chain_gain = clampf(0.08 + d.effort * 0.14 + d.sprint * 0.08, 0.0, 0.32) * bike_vol
		_chain_player.pitch_scale = clampf(0.65 + d.cadence_rpm() / 110.0, 0.6, 1.55)
	_set_gain(_chain_player, chain_gain, delta, 10.0)

	# Surface-mapped rolling tyre noise.
	var sound_key: StringName = Surfaces.props(bike.surface).sound
	var speed_roll := smoothstep(0.2, 12.0, speed)
	for key: StringName in _tyre_players:
		var p: AudioStreamPlayer = _tyre_players[key]
		var target := 0.0
		if key == sound_key and speed > 0.2:
			var base := 0.22 if key != &"cobble" else 0.36
			target = speed_roll * base * bike_vol * (1.0 - wet * 0.35)
			p.pitch_scale = clampf(0.55 + speed / 11.0, 0.5, 1.65)
		_set_gain(p, target, delta, 8.0)

	var wet_target := speed_roll * (wet * 0.30 + (0.28 if sound_key == &"wet" else 0.0)) * bike_vol
	_wet_tyre_player.pitch_scale = clampf(0.65 + speed / 10.0, 0.6, 1.6)
	_set_gain(_wet_tyre_player, wet_target, delta, 8.0)

	# Brake rub and wet harmonic squeal.
	var brake_amt := maxf(d.front_brake, d.rear_brake)
	var rub_gain := brake_amt * smoothstep(0.3, 4.0, speed) * 0.26 * bike_vol
	_brake_rub_player.pitch_scale = clampf(0.7 + speed / 12.0, 0.65, 1.45)
	_set_gain(_brake_rub_player, rub_gain, delta, 14.0)

	var squeal_gain := brake_amt * wet * smoothstep(0.8, 5.0, speed) * 0.14 * bike_vol
	_brake_squeal_player.pitch_scale = clampf(0.92 + speed / 22.0, 0.88, 1.2)
	_set_gain(_brake_squeal_player, squeal_gain, delta, 12.0)

	# Speed-reactive wind rush.
	var wind_gain := pow(smoothstep(1.2, 16.0, speed), 1.25) * 0.34 * amb_vol
	_wind_player.pitch_scale = clampf(0.65 + speed / 18.0, 0.6, 1.55)
	_set_gain(_wind_player, wind_gain, delta, 5.0)


func _set_gain(player: AudioStreamPlayer, linear_gain: float, delta: float, rate: float) -> void:
	var target_db := linear_to_db(maxf(linear_gain, 0.0001)) if linear_gain > 0.001 else -80.0
	player.volume_db = lerpf(player.volume_db, target_db, 1.0 - exp(-rate * delta))


func _play_oneshot(stream: AudioStream, linear_gain: float, pitch := 1.0) -> void:
	if stream == null or _oneshot_pool.is_empty():
		return
	var p := _oneshot_pool[_pool_cursor % _oneshot_pool.size()]
	_pool_cursor += 1
	p.stream = stream
	p.volume_db = linear_to_db(maxf(linear_gain, 0.0001))
	p.pitch_scale = pitch
	p.play()


func _on_shifted(_gear: int) -> void:
	if Settings.bike_volume <= 0.01 or _shift_streams.is_empty():
		return
	_play_oneshot(_shift_streams[_rng.randi() % _shift_streams.size()], 0.42 * Settings.bike_volume, _rng.randf_range(0.94, 1.08))


func _on_bell_rung() -> void:
	if Settings.bike_volume <= 0.01 or _bell_streams.is_empty():
		return
	_bell_player.stream = _bell_streams[_rng.randi() % _bell_streams.size()]
	_bell_player.volume_db = linear_to_db(maxf(0.55 * Settings.bike_volume, 0.0001))
	_bell_player.pitch_scale = _rng.randf_range(0.98, 1.02)
	_bell_player.play()


func _on_bumped(strength: float, _front: bool) -> void:
	if Settings.bike_volume <= 0.01 or _bump_streams.is_empty():
		return
	var gain := clampf(strength * 0.65, 0.12, 0.72) * Settings.bike_volume
	_play_oneshot(_bump_streams[_rng.randi() % _bump_streams.size()], gain, _rng.randf_range(0.88, 1.15))


func _on_collided(strength: float) -> void:
	if Settings.bike_volume <= 0.01 or _impact_streams.is_empty():
		return
	var gain := clampf(strength * 0.85, 0.25, 0.85) * Settings.bike_volume
	_play_oneshot(_impact_streams[_rng.randi() % _impact_streams.size()], gain, _rng.randf_range(0.9, 1.08))


# --- Procedural audio synthesis (fallback when asset files are absent) ---

func _make_wav(samples: PackedFloat32Array, loop := false) -> AudioStreamWAV:
	var n := samples.size()
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var v := int(clampf(samples[i], -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 2, v)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = data
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = n
	return wav


func _crossfade_loop(buf: PackedFloat32Array, fade_len: int) -> PackedFloat32Array:
	var n := buf.size() - fade_len
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = buf[i]
	for i in fade_len:
		var t := float(i) / float(fade_len)
		out[i] = lerpf(buf[n + i], buf[i], t)
	return out


func _synth_click(freq: float, dur: float, amp: float) -> AudioStreamWAV:
	var n := int(SAMPLE_RATE * dur)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var env := exp(-t * 280.0)
		var tone := sin(TAU * freq * t) * 0.6 + sin(TAU * freq * 1.9 * t) * 0.25 + _rng.randf_range(-0.35, 0.35)
		buf[i] = tone * env * amp
	return _make_wav(buf, false)


func _synth_shift() -> AudioStreamWAV:
	var n := int(SAMPLE_RATE * 0.085)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var env1 := exp(-t * 140.0)
		var env2 := exp(-maxf(0.0, t - 0.028) * 180.0) if t > 0.028 else 0.0
		var click1 := (sin(TAU * 1650.0 * t) * 0.5 + _rng.randf_range(-0.5, 0.5)) * env1
		var click2 := (sin(TAU * 2400.0 * t) * 0.55 + _rng.randf_range(-0.3, 0.3)) * env2
		buf[i] = (click1 * 0.65 + click2 * 0.5) * 0.55
	return _make_wav(buf, false)


func _synth_bell() -> AudioStreamWAV:
	var dur := 1.4
	var n := int(SAMPLE_RATE * dur)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var freqs := [2480.0, 4980.0, 7420.0]
	var amps := [0.55, 0.25, 0.12]
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var s := 0.0
		for hit: float in [0.0, 0.13]:
			if t >= hit:
				var dt: float = t - hit
				var env := exp(-dt * 4.2) * (1.0 - exp(-dt * 900.0))
				for k in freqs.size():
					s += sin(TAU * freqs[k] * dt) * amps[k] * env * exp(-dt * k * 1.6)
		buf[i] = s * 0.45
	return _make_wav(buf, false)


func _synth_bump(freq: float, dur: float, amp: float) -> AudioStreamWAV:
	var n := int(SAMPLE_RATE * dur)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var env := exp(-t * (42.0 if dur < 0.1 else 26.0))
		var pitch := freq * (1.0 + 0.8 * exp(-t * 60.0))
		lp = lerpf(lp, _rng.randf_range(-1.0, 1.0), 0.15)
		buf[i] = (sin(TAU * pitch * t) * 0.75 + lp * 0.45) * env * amp
	return _make_wav(buf, false)


func _synth_chain_loop() -> AudioStreamWAV:
	var fade := 2048
	var n := SAMPLE_RATE * 2 + fade
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var pulse := 0.5 + 0.5 * sin(TAU * 22.0 * t)
		var raw := _rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, raw, 0.25)
		buf[i] = ((raw - lp) * 0.25 + sin(TAU * 132.0 * t) * 0.08) * (0.45 + 0.55 * pulse) * 0.45
	return _make_wav(_crossfade_loop(buf, fade), true)


func _synth_wind_loop() -> AudioStreamWAV:
	var fade := 4096
	var n := SAMPLE_RATE * 3 + fade
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp1 := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var mod := 0.8 + 0.2 * sin(TAU * 0.4 * t)
		var w := _rng.randf_range(-1.0, 1.0)
		lp1 = lerpf(lp1, w, 0.08)
		lp2 = lerpf(lp2, lp1, 0.025)
		buf[i] = (lp1 - lp2) * 1.45 * mod * 0.65
	return _make_wav(_crossfade_loop(buf, fade), true)


func _synth_brake_rub() -> AudioStreamWAV:
	var fade := 2048
	var n := SAMPLE_RATE * 2 + fade
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var w := _rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, w, 0.14)
		buf[i] = (lp * 0.65 + sin(TAU * 210.0 * t) * 0.08) * (0.85 + 0.15 * sin(TAU * 7.0 * t)) * 0.65
	return _make_wav(_crossfade_loop(buf, fade), true)


func _synth_brake_squeal() -> AudioStreamWAV:
	var fade := 2048
	var n := SAMPLE_RATE * 2 + fade
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var vib := 1.0 + 0.008 * sin(TAU * 13.0 * t)
		var tone := sin(TAU * 1950.0 * vib * t) * 0.5 + sin(TAU * 3900.0 * vib * t) * 0.18
		buf[i] = tone * (0.75 + 0.25 * sin(TAU * 5.0 * t)) * 0.28
	return _make_wav(_crossfade_loop(buf, fade), true)


func _synth_tyre_loop(surface_id: StringName) -> AudioStreamWAV:
	var fade := 2048
	var n := SAMPLE_RATE * 2 + fade
	var buf := PackedFloat32Array()
	buf.resize(n)
	var lp := 0.0
	var hp_prev := 0.0
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var w := _rng.randf_range(-1.0, 1.0)
		match surface_id:
			&"asphalt":
				lp = lerpf(lp, w, 0.16)
				buf[i] = lp * 0.58
			&"concrete":
				lp = lerpf(lp, w, 0.22)
				buf[i] = (lp * 0.52 + sin(TAU * 105.0 * t) * 0.04) * 0.95
			&"cobble":
				var rumble := 0.55 + 0.45 * sin(TAU * 19.0 * t)
				lp = lerpf(lp, w, 0.26)
				buf[i] = (lp * 0.6 + sin(TAU * 85.0 * t) * 0.18) * rumble * 0.85
			&"gravel":
				lp = lerpf(lp, w, 0.48)
				var crackle := 1.0 if _rng.randf() > 0.985 else 0.35
				buf[i] = (w - lp * 0.5) * crackle * 0.55
			&"grass":
				lp = lerpf(lp, w, 0.09)
				buf[i] = lp * 0.68
			&"wet":
				hp_prev = lerpf(hp_prev, w, 0.35)
				buf[i] = (w - hp_prev) * 0.42
	return _make_wav(_crossfade_loop(buf, fade), true)
