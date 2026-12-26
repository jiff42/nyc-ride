extends Node3D
## Main playable scene for NYC Ride: loads real Manhattan Hero Route chunks via World,
## drives dynamic NYC day/night & weather via SkyWeather, supports landmark teleport,
## and wires Bike, BikeVisual, RiderIK, BikeCamera, BikeAudio, HUD and PauseMenu.

const SPAWN_HINT := Vector3(45.0, 22.0, 0.0)
const DEFAULT_SPAWN := Vector3(45.5, 24.3, 0.0)

var sky_weather: SkyWeather
var traffic_signals: TrafficSignals
var traffic_manager: TrafficManager
var pedestrian_manager: PedestrianManager
var bike: Bike
var bike_visual: BikeVisual
var rider_ik: RiderIK
var bike_camera: BikeCamera
var bike_audio: BikeAudio
var city_audio: CityAudio
var hud: RideHUD
var pause_menu: PauseMenu
var sun: DirectionalLight3D

var _world: Node
var _spawning := false
var _spawn_pos := DEFAULT_SPAWN
var _spawn_yaw := 0.0


func _ready() -> void:
	Settings.ensure_loaded()

	sky_weather = SkyWeather.new()
	sky_weather.name = "SkyWeather"
	add_child(sky_weather)
	sun = sky_weather.sun

	_world = get_node_or_null("/root/World")
	var spawn := _pick_spawn()
	_spawn_pos = spawn.position
	_spawn_yaw = spawn.heading

	bike = Bike.new()
	bike.name = "Bike"
	add_child(bike)
	bike.global_position = _spawn_pos + Vector3.UP * 0.15
	bike.heading = _spawn_yaw
	bike.frozen = true
	bike.dynamics.auto_shift = Settings.auto_shift
	sky_weather.bike = bike
	sky_weather.follow_target = bike

	bike_visual = BikeVisual.new()
	bike_visual.name = "BikeVisual"
	bike_visual.set_bike(bike)
	add_child(bike_visual)

	rider_ik = RiderIK.new()
	rider_ik.name = "RiderIK"
	rider_ik.setup(bike, bike_visual)
	add_child(rider_ik)

	bike_camera = BikeCamera.new()
	bike_camera.name = "BikeCamera"
	bike_camera.setup(bike, bike_visual, rider_ik)
	add_child(bike_camera)

	bike_audio = BikeAudio.new()
	bike_audio.name = "BikeAudio"
	bike_audio.setup(bike)
	add_child(bike_audio)

	var hud_scene := preload("res://ui/hud.tscn")
	hud = hud_scene.instantiate() as RideHUD
	hud.setup(bike, bike_camera)
	hud.set_sky_weather(sky_weather)
	add_child(hud)
	bike.boundary_reached.connect(func() -> void:
		if hud:
			hud.show_toast("前方道路施工封闭，已到达当前开放区域边界", 2.6)
	)

	var pause_scene := preload("res://ui/pause_menu.tscn")
	pause_menu = pause_scene.instantiate() as PauseMenu
	pause_menu.setup(bike, bike_camera, sun)
	pause_menu.set_world_controls(sky_weather, self)
	add_child(pause_menu)

	Settings.apply_quality(get_viewport(), sun, bike_camera.camera)

	if _world and _world.has_method("set_focus"):
		_world.set_focus(bike)

	if _world and _world._road_graph and _world._road_graph.loaded:
		traffic_signals = TrafficSignals.new()
		traffic_signals.name = "TrafficSignals"
		traffic_signals.setup(_world._road_graph)
		add_child(traffic_signals)

		traffic_manager = TrafficManager.new()
		traffic_manager.name = "TrafficManager"
		add_child(traffic_manager)
		traffic_manager.setup(_world._road_graph, traffic_signals, bike)

		pedestrian_manager = PedestrianManager.new()
		pedestrian_manager.name = "PedestrianManager"
		add_child(pedestrian_manager)
		pedestrian_manager.setup(_world._road_graph, traffic_signals, bike)

	city_audio = CityAudio.new()
	city_audio.name = "CityAudio"
	add_child(city_audio)
	city_audio.setup(bike, traffic_manager, pedestrian_manager)

	_finalize_spawn()


func _pick_spawn() -> Dictionary:
	if _world and _world.has_method("nearest_road_point"):
		var info: Dictionary = _world.nearest_road_point(SPAWN_HINT)
		if info.has("position"):
			return {"position": info.position, "heading": float(info.get("heading", 0.0))}
	return {"position": DEFAULT_SPAWN, "heading": 0.0}


func _finalize_spawn() -> void:
	if _spawning:
		return
	_spawning = true
	var has_chunks: bool = _world != null and _world.has_method("has_chunks") and _world.has_chunks()
	if has_chunks:
		var t0 := Time.get_ticks_msec()
		while not _world.is_ready_at(_spawn_pos) and Time.get_ticks_msec() - t0 < 30000:
			await get_tree().process_frame
		for i in 3:
			await get_tree().physics_frame
		var gh: float = _world.ground_height(_spawn_pos + Vector3.UP * 5.0)
		if absf(gh) > 0.001:
			_spawn_pos.y = gh
	else:
		await get_tree().physics_frame
	if is_instance_valid(bike):
		bike.place(_spawn_pos, _spawn_yaw, 0.0)
		bike.frozen = false
		if bike_camera:
			bike_camera._snap()
		if traffic_manager:
			traffic_manager.populate_around(_spawn_pos, true)
		if pedestrian_manager:
			pedestrian_manager.populate_around(_spawn_pos, true)
	_spawning = false


func teleport_to_landmark(landmark: Dictionary) -> void:
	var target: Vector3 = landmark.get("position", DEFAULT_SPAWN)
	var yaw := 0.0
	if _world and _world.has_method("nearest_road_point"):
		var info: Dictionary = _world.nearest_road_point(target)
		if info.has("position"):
			target = info.position
			yaw = float(info.get("heading", 0.0))
	_spawn_pos = target
	_spawn_yaw = yaw
	bike.frozen = true
	bike.global_position = target + Vector3.UP * 0.2
	bike.heading = yaw
	if _world and _world.has_method("has_chunks") and _world.has_chunks():
		var t0 := Time.get_ticks_msec()
		while not _world.is_ready_at(target) and Time.get_ticks_msec() - t0 < 30000:
			await get_tree().process_frame
		for i in 3:
			await get_tree().physics_frame
		var gh: float = _world.ground_height(target + Vector3.UP * 5.0)
		if absf(gh) > 0.001:
			target.y = gh
	bike.place(target, yaw, 0.0)
	bike.frozen = false
	if bike_camera:
		bike_camera._snap()
	if traffic_manager:
		traffic_manager.populate_around(target, true)
	if pedestrian_manager:
		pedestrian_manager.populate_around(target, true)
	if hud:
		hud.show_toast("已前往：" + String(landmark.get("name", "")), 2.0)
