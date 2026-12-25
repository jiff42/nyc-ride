extends Node3D
## Main playable scene for NYC Ride: loads real Manhattan chunks via World autoload,
## spawns the player bicycle and rider cleanly on Columbus Circle, and wires cameras,
## audio, HUD and pause menu.

const SPAWN_HINT := Vector3(45.0, 22.0, 0.0)
const DEFAULT_SPAWN := Vector3(45.5, 24.3, 0.0)

var bike: Bike
var bike_visual: BikeVisual
var rider_ik: RiderIK
var bike_camera: BikeCamera
var bike_audio: BikeAudio
var hud: RideHUD
var pause_menu: PauseMenu
var sun: DirectionalLight3D

var _world: Node
var _spawning := false
var _spawn_pos := DEFAULT_SPAWN
var _spawn_yaw := 0.0


func _ready() -> void:
	Settings.ensure_loaded()
	_build_lighting()
	_reset_shader_globals()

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
	add_child(hud)

	var pause_scene := preload("res://ui/pause_menu.tscn")
	pause_menu = pause_scene.instantiate() as PauseMenu
	pause_menu.setup(bike, bike_camera, sun)
	add_child(pause_menu)

	Settings.apply_quality(get_viewport(), sun, bike_camera.camera)

	if _world and _world.has_method("set_focus"):
		_world.set_focus(bike)

	_finalize_spawn()


func _pick_spawn() -> Dictionary:
	if _world and _world.has_method("nearest_road_point"):
		var info: Dictionary = _world.nearest_road_point(SPAWN_HINT)
		if info.has("position"):
			var pos: Vector3 = info.position
			var yaw: float = float(info.get("heading", 0.0))
			return {"position": pos, "heading": yaw}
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
		# Let Jolt register the freshly attached GroundCol before raycasting.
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
	_spawning = false


func _reset_shader_globals() -> void:
	RenderingServer.global_shader_parameter_set(&"nyc_night", 0.0)
	RenderingServer.global_shader_parameter_set(&"nyc_wetness", 0.0)
	RenderingServer.global_shader_parameter_set(&"nyc_snow", 0.0)


func _build_lighting() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.28, 0.46, 0.72)
	sky_mat.sky_horizon_color = Color(0.76, 0.80, 0.84)
	sky_mat.ground_bottom_color = Color(0.32, 0.30, 0.28)
	sky_mat.ground_horizon_color = Color(0.66, 0.65, 0.62)

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.85
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 4.0
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.00028
	env.fog_light_color = Color(0.74, 0.78, 0.82)
	env.fog_sky_affect = 0.15

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-42.0, -34.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.89)
	sun.light_energy = 1.65
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 250.0
	add_child(sun)
