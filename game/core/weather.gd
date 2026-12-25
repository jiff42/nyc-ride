class_name Weather
## Road state shared by physics, audio and shaders. The weather system drives it.

static var wetness := 0.0:
	set(value):
		wetness = clampf(value, 0.0, 1.0)
		RenderingServer.global_shader_parameter_set(&"nyc_wetness", wetness)
