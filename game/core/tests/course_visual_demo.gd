extends Node3D
## Standalone core integration demo on TestCourse.
## Wires Bike, BikeVisual, RiderIK, BikeCamera, BikeAudio, RideHUD and PauseMenu.

var course: TestCourse
var bike: Bike
var bike_visual: BikeVisual
var rider_ik: RiderIK
var bike_camera: BikeCamera
var bike_audio: BikeAudio
var hud: RideHUD
var pause_menu: PauseMenu
var sun: DirectionalLight3D


func _ready() -> void:
	Settings.ensure_loaded()
	_build_lighting()

	course = TestCourse.new()
	course.name = "TestCourse"
	add_child(course)

	bike = Bike.new()
	bike.name = "Bike"
	add_child(bike)
	bike.place(TestCourse.START, TestCourse.START_YAW, 0.0)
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


func _build_lighting() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.48, 0.78)
	sky_mat.sky_horizon_color = Color(0.68, 0.78, 0.88)
	sky_mat.ground_bottom_color = Color(0.18, 0.20, 0.22)
	sky_mat.ground_horizon_color = Color(0.55, 0.62, 0.68)

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.75
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.80, 0.88)
	env.fog_density = 0.0012

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-42.0, 32.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.light_energy = 1.15
	sun.shadow_enabled = true
	add_child(sun)
