extends SceneTree
## gd.sh <project> bake_chunks.gd <build/raw dir> <res://world/data/chunks>
## Turns raw packs into ChunkData resources (GPU-ready meshes, collision shapes, instances).

var f: FileAccess
var base := 0

func arr(h: Array) -> PackedByteArray:
	f.seek(base + int(h[0]))
	return f.get_buffer(int(h[1]))

func v3(b: PackedByteArray) -> PackedVector3Array:
	return b.to_vector3_array()

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(a[1]))
	var CD: GDScript = load("res://world/chunk_data.gd")
	var total := 0
	for fn in DirAccess.get_files_at(a[0]):
		if not fn.ends_with(".bin"):
			continue
		f = FileAccess.open(a[0].path_join(fn), FileAccess.READ)
		var head: Dictionary = JSON.parse_string(f.get_line())
		base = f.get_position()
		var cd: Resource = CD.new()
		var meshes := {}
		for s: Dictionary in head.surfaces:
			var arrs := []
			arrs.resize(Mesh.ARRAY_MAX)
			var flags := 0
			arrs[Mesh.ARRAY_VERTEX] = v3(arr(s.pos))
			if s.has("nrm"):
				arrs[Mesh.ARRAY_NORMAL] = v3(arr(s.nrm))
			if s.has("uv"):
				arrs[Mesh.ARRAY_TEX_UV] = arr(s.uv).to_vector2_array()
			if s.has("uv2"):
				arrs[Mesh.ARRAY_TEX_UV2] = arr(s.uv2).to_vector2_array()
			if s.has("color"):
				arrs[Mesh.ARRAY_COLOR] = arr(s.color).to_color_array()
			if s.has("custom0"):
				arrs[Mesh.ARRAY_CUSTOM0] = arr(s.custom0).to_float32_array()
				flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
			if s.has("custom1"):
				arrs[Mesh.ARRAY_CUSTOM1] = arr(s.custom1).to_float32_array()
				flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
			arrs[Mesh.ARRAY_INDEX] = arr(s.idx).to_int32_array()
			if arrs[Mesh.ARRAY_INDEX].is_empty():
				continue
			var m: ArrayMesh = meshes.get(s.mesh, null)
			if m == null:
				m = ArrayMesh.new()
				meshes[s.mesh] = m
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs, [], {}, flags)
			m.surface_set_name(m.get_surface_count() - 1, s.name)
		cd.coord = Vector2i(int(head.get("cx", 0)), int(head.get("cz", 0)))
		cd.meshes = meshes
		for k in ["col", "col_solid"]:
			if head.has(k):
				var sh := ConcavePolygonShape3D.new()
				sh.backface_collision = false
				sh.set_faces(v3(arr(head[k])))
				cd.set(k, sh)
		if head.has("occ_v"):
			var oc := ArrayOccluder3D.new()
			oc.set_arrays(v3(arr(head.occ_v)), arr(head.occ_i).to_int32_array())
			cd.occluder = oc
		for k in ["height", "surface", "inst"]:
			if head.has(k):
				cd.set(k, arr(head[k]))
		if head.has("inst_ids"):
			cd.inst_ids = PackedStringArray(head.inst_ids)
			cd.inst_counts = PackedInt32Array(head.inst_counts)
		if head.has("meta"):
			cd.info = head.meta
		var out := a[1].path_join(fn.get_basename() + ".res")
		var e := ResourceSaver.save(cd, out, ResourceSaver.FLAG_COMPRESS)
		if e != OK:
			printerr("save failed ", out, " ", e)
		total += 1
	print("baked ", total)
	quit()
