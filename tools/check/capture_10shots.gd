extends SceneTree
## Non-invasive 10 Fixed-Camera Engine Screenshot Harness for NYC Ride (v0.3 & v0.4).
## Instantiates res://core/main.tscn at 1280x720, drives deterministic world/time/weather/bike/camera
## states, captures 10 fixed comparison PNGs, and writes metrics.json.
##
## Usage:
##   xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan --resolution 1280x720 \
##     --path <game_dir> --script <path>/capture_10shots.gd -- --out=<out_dir> [--only=01,04]

const TARGET_SIZE := Vector2i(1280, 720)
const ROLL_SPEED_MPS := 5.0 # 18.0 km/h

const SHOTS: Array[Dictionary] = [
	{
		"id": "01",
		"label": "Columbus Circle TP Day",
		"filename": "01_columbus_circle_tp_day.png",
		"mode": "tp",
		"pos": Vector3(44.9, 24.3, -5.5),
		"yaw_deg": 10.0,
		"hour": 10.5,
		"weather_idx": 0,
		"weather": "clear",
		"speed_mps": ROLL_SPEED_MPS,
		"lights_on": false,
		"show_hud": true,
	},
	{
		"id": "02",
		"label": "Columbus Circle FP Day",
		"filename": "02_columbus_circle_fp_day.png",
		"mode": "fp",
		"pos": Vector3(44.9, 24.3, -5.5),
		"yaw_deg": 10.0,
		"hour": 10.5,
		"weather_idx": 0,
		"weather": "clear",
		"speed_mps": ROLL_SPEED_MPS,
		"lights_on": false,
		"show_hud": true,
	},
	{
		"id": "03",
		"label": "Commercial Street Closeup",
		"filename": "03_commercial_street_closeup.png",
		"mode": "ext_world",
		"pos": Vector3(14.5, 24.0, 125.0),
		"yaw_deg": 173.4,
		"cam_pos": Vector3(15.2, 1.75, 122.0),
		"cam_yaw_deg": 128.0,
		"cam_pitch_deg": 6.0,
		"cam_fov": 56.0,
		"hour": 11.0,
		"weather_idx": 0,
		"weather": "clear",
		"speed_mps": 0.0,
		"lights_on": false,
		"show_hud": false,
	},
	{
		"id": "04",
		"label": "Bike & Rider Closeup",
		"filename": "04_bike_rider_closeup.png",
		"mode": "ext_bike",
		"pos": Vector3(44.9, 24.3, -5.5),
		"yaw_deg": 10.0,
		"cam_local": Vector3(-2.08, 1.08, -0.92),
		"cam_look_local": Vector3(0.0, 0.90, 0.0),
		"cam_fov": 48.0,
		"hour": 10.5,
		"weather_idx": 0,
		"weather": "clear",
		"speed_mps": ROLL_SPEED_MPS,
		"lights_on": false,
		"show_hud": false,
	},
	{
		"id": "05",
		"label": "Central Park Morning",
		"filename": "05_central_park_morning.png",
		"mode": "tp",
		"pos": Vector3(183.4, 21.1, -56.0),
		"yaw_deg": 29.4,
		"hour": 7.0,
		"weather_idx": 0,
		"weather": "clear",
		"speed_mps": ROLL_SPEED_MPS,
		"lights_on": false,
		"show_hud": true,
	},
	{
		"id": "06",
		"label": "City Street Dusk",
		"filename": "06_city_street_dusk.png",
		"mode": "tp",
		"pos": Vector3(130.0, 24.6, 68.8),
		"yaw_deg": -118.4,
		"hour": 18.25,
		"weather_idx": 0,
		"weather": "clear",
		"speed_mps": ROLL_SPEED_MPS,
		"lights_on": false,
		"show_hud": true,
	},
	{
		"id": "07",
		"label": "Commercial Street Night",
		"filename": "07_commercial_night.png",
		"mode": "tp",
		"pos": Vector3(15.0, 24.0, 115.0),
		"yaw_deg": 173.4,
		"hour": 21.5,
		"weather_idx": 0,
		"weather": "clear",
		"speed_mps": ROLL_SPEED_MPS,
		"lights_on": true,
		"show_hud": true,
	},
	{
		"id": "08",
		"label": "Rainy Road",
		"filename": "08_rain_road.png",
		"mode": "tp",
		"pos": Vector3(62.0, 24.5, 39.5),
		"yaw_deg": -108.4,
		"hour": 17.75,
		"weather_idx": 2,
		"weather": "rain",
		"speed_mps": ROLL_SPEED_MPS,
		"lights_on": false,
		"show_hud": true,
	},
	{
		"id": "09",
		"label": "Dense Traffic & Pedestrians",
		"filename": "09_traffic_pedestrians_dense.png",
		"mode": "ext_world",
		"pos": Vector3(18.0, 24.2, 52.0),
		"yaw_deg": 18.0,
		"cam_pos": Vector3(18.5, 2.25, 68.0),
		"cam_yaw_deg": 18.0,
		"cam_pitch_deg": -6.0,
		"cam_fov": 64.0,
		"hour": 14.0,
		"weather_idx": 0,
		"weather": "clear",
		"speed_mps": 0.0,
		"lights_on": false,
		"show_hud": false,
	},
	{
		"id": "10",
		"label": "Map Perimeter Boundary",
		"filename": "10_map_boundary.png",
		"mode": "tp",
		"pos": Vector3(-11.1, 24.5, -236.0),
		"yaw_deg": 2.0,
		"hour": 10.5,
		"weather_idx": 0,
		"weather": "clear",
		"speed_mps": 3.0,
		"lights_on": false,
		"show_hud": true,
	},
]

var _out_dir := ""
var _only_ids: PackedStringArray = []


func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			_out_dir = arg.get_slice("=", 1)
		elif arg.begins_with("--only="):
			_only_ids = arg.get_slice("=", 1).split(",", false)
	_run.call_deferred()


func _run() -> void:
	if _out_dir == "":
		push_error("capture_10shots: missing --out=<dir>")
		quit(2)
		return

	var mk_err := DirAccess.make_dir_recursive_absolute(_out_dir)
	if mk_err != OK and mk_err != ERR_ALREADY_EXISTS:
		push_error("capture_10shots: cannot create output dir %s (%s)" % [_out_dir, error_string(mk_err)])
		quit(2)
		return

	# Force exact 1280x720 viewport size.
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(TARGET_SIZE)
	root.size = TARGET_SIZE
	root.content_scale_size = TARGET_SIZE

	var packed := ResourceLoader.load("res://core/main.tscn") as PackedScene
	if packed == null:
		push_error("capture_10shots: failed to load res://core/main.tscn")
		quit(1)
		return

	var main := packed.instantiate()
	root.add_child(main)

	# Wait for main._finalize_spawn() and initial world streaming.
	var world := root.get_node_or_null("World")
	var t_init := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_init < 45000:
		await process_frame
		var bike_ready: bool = main.bike != null and not main.bike.frozen
		var world_ready: bool = world == null or not world.has_method("is_settled") or bool(world.call("is_settled"))
		if bike_ready and world_ready:
			break
	for _i in 4:
		await physics_frame

	if main.bike == null or main.bike_camera == null or main.sky_weather == null:
		push_error("capture_10shots: main scene missing bike, bike_camera, or sky_weather")
		quit(1)
		return

	# Ensure deterministic capture (no keyboard/mouse drift, no live clock drift).
	main.bike.player_control = false
	main.sky_weather.time_live = false
	main.sky_weather.time_scale = 0.0
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	# Dedicated external camera for architectural, bike close-up, and intersection shots.
	var ext_cam := Camera3D.new()
	ext_cam.name = "CaptureExtCamera"
	ext_cam.near = 0.05
	ext_cam.far = main.bike_camera.camera.far
	ext_cam.fov = 60.0
	ext_cam.current = false
	root.add_child(ext_cam)

	var metrics_shots: Array = []
	var failed := false

	for shot in SHOTS:
		var sid: String = shot.id
		if not _only_ids.is_empty() and sid not in _only_ids:
			continue
		var rec := await _capture_shot(main, world, ext_cam, shot)
		if rec.is_empty():
			failed = true
			continue
		metrics_shots.append(rec)

	var metrics := {
		"engine": Engine.get_version_info().string,
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"method": RenderingServer.get_current_rendering_method(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"resolution": [TARGET_SIZE.x, TARGET_SIZE.y],
		"timestamp_utc": Time.get_datetime_string_from_system(true, true),
		"shot_count": metrics_shots.size(),
		"shots": metrics_shots,
	}

	var mf := FileAccess.open(_out_dir.path_join("metrics.json"), FileAccess.WRITE)
	if mf == null:
		push_error("capture_10shots: failed to open metrics.json for writing")
		quit(1)
		return
	mf.store_string(JSON.stringify(metrics, "\t"))
	mf.close()
	print("capture_10shots: completed %d shots -> %s" % [metrics_shots.size(), _out_dir])
	main.queue_free()
	await process_frame
	quit(1 if failed else 0)


func _capture_shot(main: Node, world: Node, ext_cam: Camera3D, shot: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var bike: Bike = main.bike
	var bike_cam: BikeCamera = main.bike_camera
	var sw: SkyWeather = main.sky_weather
	var hud: CanvasLayer = main.hud if "hud" in main else null

	var target_pos: Vector3 = shot.pos
	var yaw := deg_to_rad(float(shot.yaw_deg))
	var mode: String = shot.mode
	var speed_mps := float(shot.speed_mps)

	# 1. Move focus to target area and wait for chunks + physics + ChunkProps to settle.
	bike.frozen = true
	bike.global_position = Vector3(target_pos.x, target_pos.y + 0.5, target_pos.z)
	bike.heading = yaw
	await _wait_world_settled(world)

	# Optional v0.4 traffic/pedestrian synchronous prepopulation hook (non-invasive on v0.3).
	_prepopulate_city_if_present(main, target_pos)

	# 2. Configure time & weather deterministically.
	sw.set_weather_preset(int(shot.weather_idx), true)
	sw.set_manual_hour(float(shot.hour))
	bike.lights_on = bool(shot.lights_on)
	if main.has_node("BikeVisual"):
		var bv := main.get_node("BikeVisual")
		if bv.has_method("_update_lights"):
			bv.call("_update_lights")

	# 3. Query ground height and place bike cleanly on the roadway.
	var gh := target_pos.y
	if world and world.has_method("ground_height"):
		var probed: float = float(world.call("ground_height", Vector3(target_pos.x, target_pos.y + 25.0, target_pos.z)))
		if absf(probed) > 0.001:
			gh = probed
	var grounded_pos := Vector3(target_pos.x, gh, target_pos.z)
	var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))

	# For ext_world shots (architectural facade / intersection), park bike out of sight behind camera.
	if mode == "ext_world":
		var hide_pos := grounded_pos - fwd * 35.0
		var hide_y := gh
		if world and world.has_method("ground_height"):
			var py: float = float(world.call("ground_height", Vector3(hide_pos.x, gh + 25.0, hide_pos.z)))
			if absf(py) > 0.001:
				hide_y = py
		bike.place(Vector3(hide_pos.x, hide_y, hide_pos.z), yaw, 0.0)
		bike.frozen = true
	else:
		# Place slightly behind target and roll forward into exact target so wheels/crank/IK/camera settle naturally.
		var roll_ticks := 12 if speed_mps > 0.5 else 2
		var roll_dist := speed_mps * (float(roll_ticks) / 60.0)
		var start_pos := grounded_pos - fwd * roll_dist
		if world and world.has_method("ground_height"):
			var sy: float = float(world.call("ground_height", Vector3(start_pos.x, gh + 25.0, start_pos.z)))
			if absf(sy) > 0.001:
				start_pos.y = sy
		bike.place(start_pos, yaw, speed_mps)
		bike.lights_on = bool(shot.lights_on)
		bike.dynamics.in_pedal = 0.65 if speed_mps > 0.5 else 0.0
		bike.dynamics.in_sprint = false
		bike.dynamics.in_steer = 0.0
		bike.dynamics.in_front_brake = 0.0
		bike.dynamics.in_rear_brake = 0.0
		bike.dynamics.in_walk_back = false
		bike.frozen = false

		# Ensure correct camera mode before rolling so BikeCamera smooths naturally.
		ext_cam.current = false
		bike_cam.camera.current = true
		bike_cam.set_first_person(mode == "fp")
		bike_cam._orbit_yaw = 0.0
		bike_cam._orbit_pitch = 0.14
		bike_cam._fp_yaw = 0.0
		bike_cam._fp_pitch = 0.0
		bike_cam._snap()

		for _t in roll_ticks:
			await physics_frame
		# Freeze physics right after settling so multi-frame render/particle wait holds exact framing.
		bike.frozen = true

	# 4. Configure active camera.
	var active_cam: Camera3D = bike_cam.camera
	if mode == "ext_world":
		bike_cam.set_first_person(false)
		var cp: Vector3 = shot.cam_pos
		var cam_gh := gh
		if world and world.has_method("ground_height"):
			var cy: float = float(world.call("ground_height", Vector3(cp.x, gh + 25.0, cp.z)))
			if absf(cy) > 0.001:
				cam_gh = cy
		ext_cam.global_position = Vector3(cp.x, cam_gh + cp.y, cp.z)
		ext_cam.rotation = Vector3(deg_to_rad(float(shot.cam_pitch_deg)), deg_to_rad(float(shot.cam_yaw_deg)), 0.0)
		ext_cam.fov = float(shot.cam_fov)
		ext_cam.far = bike_cam.camera.far
		ext_cam.current = true
		active_cam = ext_cam
	elif mode == "ext_bike":
		bike_cam.set_first_person(false)
		var bxf := bike.global_transform
		var cam_local: Vector3 = shot.cam_local
		var look_local: Vector3 = shot.cam_look_local
		ext_cam.global_position = bxf * cam_local
		ext_cam.look_at(bxf * look_local, Vector3.UP)
		ext_cam.fov = float(shot.cam_fov)
		ext_cam.far = bike_cam.camera.far
		ext_cam.current = true
		active_cam = ext_cam
	else:
		ext_cam.current = false
		bike_cam.camera.current = true
		bike_cam.set_first_person(mode == "fp")
		bike_cam._orbit_yaw = 0.0
		bike_cam._orbit_pitch = 0.14
		bike_cam._fp_yaw = 0.0
		bike_cam._fp_pitch = 0.0
		bike_cam._snap()
		active_cam = bike_cam.camera

	# 5. HUD visibility, refresh env pill, and clear transient toast banner.
	if hud:
		hud.visible = bool(shot.show_hud)
		if hud.has_method("_refresh_env_label"):
			hud.call("_refresh_env_label")
		if hud.has_method("_refresh_camera_label"):
			hud.call("_refresh_camera_label")
		if "_toast_panel" in hud and hud._toast_panel != null:
			hud._toast_panel.visible = false
		if "_toast_timer" in hud:
			hud._toast_timer = 0.0

	# 6. Wait frames for atmosphere, shaders, RiderIK, and weather particles (extra frames for rain).
	var wait_frames := 32 if String(shot.weather) == "rain" else 8
	for _f in wait_frames:
		await process_frame

	# Re-snap external bike camera if bike visual settled slightly.
	if mode == "ext_bike":
		var bxf2 := bike.global_transform
		ext_cam.global_position = bxf2 * (shot.cam_local as Vector3)
		ext_cam.look_at(bxf2 * (shot.cam_look_local as Vector3), Vector3.UP)
		await process_frame

	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var out_path := _out_dir.path_join(String(shot.filename))
	var save_err := img.save_png(out_path)
	if save_err != OK:
		push_error("capture_10shots: failed saving %s (%s)" % [out_path, error_string(save_err)])
		return {}

	var rs := RenderingServer
	var draws := rs.get_rendering_info(rs.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	var prims := rs.get_rendering_info(rs.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	var vram_mb := float(rs.get_rendering_info(rs.RENDERING_INFO_VIDEO_MEM_USED)) / 1048576.0
	var wp := bike.global_position if mode != "ext_world" else Vector3(target_pos.x, gh, target_pos.z)
	var cpos := active_cam.global_position
	var crot := active_cam.global_rotation_degrees
	var cstate := _chunk_state_name(world, wp)
	var settle_ms := Time.get_ticks_msec() - t0

	print("[%s] %s | %dx%d | draws=%d prims=%d vram=%.1fMB | state=%s | %dms" % [
		shot.id, shot.filename, img.get_width(), img.get_height(),
		draws, prims, vram_mb, cstate, settle_ms,
	])

	return {
		"scene_id": shot.id,
		"label": shot.label,
		"filename": shot.filename,
		"mode": mode,
		"width": img.get_width(),
		"height": img.get_height(),
		"draw_calls": draws,
		"primitives": prims,
		"video_mem_mb": snappedf(vram_mb, 0.01),
		"world_pos": [snappedf(wp.x, 0.01), snappedf(wp.y, 0.01), snappedf(wp.z, 0.01)],
		"cam_pos": [snappedf(cpos.x, 0.01), snappedf(cpos.y, 0.01), snappedf(cpos.z, 0.01)],
		"cam_rot": [snappedf(crot.x, 0.01), snappedf(crot.y, 0.01), snappedf(crot.z, 0.01)],
		"cam_fov": snappedf(active_cam.fov, 0.1),
		"chunk_state": cstate,
		"time_hour": float(shot.hour),
		"weather": String(shot.weather),
		"bike_speed_kmh": snappedf(bike.speed_kmh(), 0.1),
		"lights_on": bike.lights_on,
		"settle_ms": settle_ms,
	}


func _wait_world_settled(world: Node) -> void:
	if world == null:
		for _i in 4:
			await physics_frame
		return
	var t0 := Time.get_ticks_msec()
	# Give World._process at least 2 frames to queue newly wanted chunks.
	await process_frame
	await process_frame
	if world.has_method("is_settled"):
		while not bool(world.call("is_settled")) and Time.get_ticks_msec() - t0 < 45000:
			await process_frame
	# Allow Jolt colliders & async ChunkProps.populate() (which awaits physics_frame) to finish.
	for _i in 8:
		await physics_frame
	for _j in 4:
		await process_frame


func _chunk_state_name(world: Node, pos: Vector3) -> String:
	if world == null:
		return "NO_WORLD"
	if world.has_method("chunk_state_at"):
		var st := int(world.call("chunk_state_at", pos))
		match st:
			0: return "LOADED"
			1: return "LOADING"
			2: return "NONEXISTENT"
			3: return "FAILED"
			_: return "UNKNOWN_%d" % st
	if world.has_method("is_ready_at"):
		return "READY" if bool(world.call("is_ready_at", pos)) else "NOT_READY"
	return "UNKNOWN"


func _prepopulate_city_if_present(main: Node, center: Vector3) -> void:
	for prop_name in ["traffic_manager", "pedestrian_manager", "parked_cars"]:
		if prop_name in main:
			var mgr = main.get(prop_name)
			if mgr != null and is_instance_valid(mgr) and mgr.has_method("prepopulate"):
				mgr.call("prepopulate", center)
