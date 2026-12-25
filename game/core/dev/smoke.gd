extends Node
## Build verification. Inactive unless started with user arguments:
##   "NYC Ride.exe" -- --smoke-out=DIR [--smoke-frames=N]
## Writes screenshot.png and report.json to DIR and exits.

var _out := ""
var _frames := 30
var _count := 0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--smoke-out="):
			_out = arg.get_slice("=", 1)
		elif arg.begins_with("--smoke-frames="):
			_frames = int(arg.get_slice("=", 1))
	set_process(_out != "")
	if _out != "":
		print("smoke: writing to ", _out)


func _process(_delta: float) -> void:
	_count += 1
	if _count < _frames:
		return
	set_process(false)
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var shot_error := image.save_png(_out.path_join("screenshot.png"))
	print("smoke: ", image.get_size(), " ", error_string(shot_error))
	var report := {
		"os": OS.get_name(),
		"version": ProjectSettings.get_setting("application/config/version"),
		"engine": Engine.get_version_info().string,
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"method": RenderingServer.get_current_rendering_method(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"audio_driver": AudioServer.get_driver_name(),
		"screenshot": error_string(shot_error),
		"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"video_mem_mb": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0,
	}
	var file := FileAccess.open(_out.path_join("report.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t"))
	file.close()
	get_tree().quit(0 if shot_error == OK else 1)


func _notification(what: int) -> void:
	print("note ", what, " f", _count)
