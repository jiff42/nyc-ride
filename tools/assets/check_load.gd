extends SceneTree

func _init() -> void:
	var bad := 0
	var count := {}
	var stack := ["res://assets"]
	while stack:
		var dir: String = stack.pop_back()
		for d in DirAccess.get_directories_at(dir):
			stack.append(dir + "/" + d)
		for f in DirAccess.get_files_at(dir):
			var ext := f.get_extension()
			if not ext in ["glb", "png", "jpg", "ogg", "wav"]:
				continue
			var res := load(dir + "/" + f)
			if res == null:
				bad += 1
				print("FAILED ", dir, "/", f)
				continue
			count[ext] = count.get(ext, 0) + 1
			if res is PackedScene:
				var node: Node = res.instantiate()
				if node.find_children("*", "MeshInstance3D").is_empty():
					bad += 1
					print("NO MESH ", dir, "/", f)
				node.free()
	print("loaded ", count, " bad ", bad)
	quit(1 if bad else 0)
