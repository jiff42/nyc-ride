class_name Weather
## Road and atmosphere state shared by physics, audio and shaders.

static var wetness := 0.0:
	set(value):
		wetness = clampf(value, 0.0, 1.0)
		RenderingServer.global_shader_parameter_set(&"nyc_wetness", wetness)

static var snow := 0.0:
	set(value):
		snow = clampf(value, 0.0, 1.0)
		RenderingServer.global_shader_parameter_set(&"nyc_snow", snow)

static var night := 0.0:
	set(value):
		night = clampf(value, 0.0, 1.0)
		RenderingServer.global_shader_parameter_set(&"nyc_night", night)

static var label := "晴天"
