extends SceneTree
## shot.gd -- out_prefix hour "name:x,z,yaw,pitch[,eye]" ...   (yaw 0 = north, 90 = east)
## Environment here is only for previews; the city/time code owns the real one.
var W: Node
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_run.call_deferred(a)

func _run(a: PackedStringArray) -> void:
	W = root.get_node("World")
	var hour := float(a[1])
	var wet := 0.0
	var env := Environment.new()
	var night := clampf(1.0 - smoothstep(-6.0, 6.0, sun_elev(hour)), 0.0, 1.0)
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	var el := sun_elev(hour)
	var warm := clampf(1.0 - el / 25.0, 0.0, 1.0)
	sm.sky_top_color = Color(0.20, 0.36, 0.62).lerp(Color(0.16, 0.22, 0.42), warm).lerp(Color(0.012, 0.016, 0.035), night)
	sm.sky_horizon_color = Color(0.62, 0.72, 0.82).lerp(Color(0.95, 0.62, 0.40), warm).lerp(Color(0.10, 0.085, 0.085), night)
	sm.ground_bottom_color = Color(0.25, 0.25, 0.25).lerp(Color(0.02, 0.02, 0.025), night)
	sm.ground_horizon_color = sm.sky_horizon_color
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 4.0
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.00028
	env.fog_light_color = sm.sky_horizon_color
	env.fog_sky_affect = 0.15
	env.glow_enabled = night > 0.3
	env.glow_intensity = 0.5
	var we := WorldEnvironment.new()
	we.environment = env
	root.add_child(we)
	var sun := DirectionalLight3D.new()
	var az := deg_to_rad(180.0 + (hour - 12.5) * 15.5)
	var e := deg_to_rad(maxf(el, 25.0 if night > 0.9 else 4.0))
	var dir := Vector3(sin(az) * cos(e), sin(e), -cos(az) * cos(e))
	sun.look_at_from_position(dir, Vector3.ZERO)
	sun.light_color = Color(1.0, 0.96, 0.90).lerp(Color(1.0, 0.62, 0.36), warm).lerp(Color(0.5, 0.6, 0.9), night)
	sun.light_energy = lerpf(1.5, 0.05, night)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 350.0
	root.add_child(sun)
	for k in OS.get_environment("NYC_SET").split(",", false):
		var kv := k.split("=")
		RenderingServer.global_shader_parameter_set("nyc_" + kv[0], float(kv[1]))
	RenderingServer.global_shader_parameter_set("nyc_night", night)
	var cam := Camera3D.new()
	cam.fov = 65
	cam.far = 6000
	cam.near = 0.1
	root.add_child(cam)
	cam.current = true
	var focus := Node3D.new()
	root.add_child(focus)
	W.set_focus(focus)
	for s in a.slice(2):
		var nm := s.get_slice(":", 0)
		var v := s.get_slice(":", 1).split_floats(",")
		focus.position = Vector3(v[0], 20, v[1])
		var t0 := Time.get_ticks_msec()
		while not W.is_settled() and Time.get_ticks_msec() - t0 < 60000:
			await process_frame
		var y: float = W.ground_height(Vector3(v[0], 100, v[1]))
		cam.position = Vector3(v[0], y + (v[4] if v.size() > 4 else 1.65), v[1])
		cam.rotation = Vector3(deg_to_rad(v[3]), deg_to_rad(-v[2]), 0)
		for i in 6:
			await process_frame
		var im := root.get_texture().get_image()
		im.save_png("%s%s.png" % [a[0], nm])
		var rs := RenderingServer
		print(nm, " draws ", rs.get_rendering_info(rs.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), " prims ", rs.get_rendering_info(rs.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
			" vram MB ", rs.get_rendering_info(rs.RENDERING_INFO_VIDEO_MEM_USED) / 1048576, " settle ms ", Time.get_ticks_msec() - t0)
	quit()

func sun_elev(h: float) -> float:
	return 48.0 * cos((h - 12.5) / 24.0 * TAU) + 3.0
