extends SceneTree
## godot --headless --path game -s <this> -- <build/tex dir> <res://out dir>
## Packs prepared layers into BC-compressed Texture2DArray resources.

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	for arr in DirAccess.get_directories_at(a[0]):
		var dir := a[0].path_join(arr)
		for kind in ["a", "n"]:
			var imgs: Array[Image] = []
			var i := 0
			while FileAccess.file_exists(dir.path_join("%02d_%s.png" % [i, kind])):
				var im := Image.load_from_file(dir.path_join("%02d_%s.png" % [i, kind]))
				if kind == "a":
					im.convert(Image.FORMAT_RGBA8)
					im.generate_mipmaps()
					im.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_SRGB)
				else:
					im.convert(Image.FORMAT_RGB8)
					im.generate_mipmaps()
					im.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
				imgs.append(im)
				i += 1
			if imgs.is_empty():
				continue
			var t := Texture2DArray.new()
			var e := t.create_from_images(imgs)
			var out := a[1].path_join("%s_%s.res" % [arr, "albedo" if kind == "a" else "normal"])
			ResourceSaver.save(t, out, ResourceSaver.FLAG_COMPRESS)
			print(out, " ", e, " layers ", imgs.size(), " fmt ", imgs[0].get_format())
	quit()
