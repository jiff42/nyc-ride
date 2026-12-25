extends Node
## Autoload `World`: streams baked chunks around a focus node and answers terrain/road queries.

signal chunk_loaded(coord: Vector2i)

const CHUNK := 256.0
const CHUNK_DIR := "res://world/data/chunks/"
const SURFACE := [
	&"asphalt", &"bike_lane", &"concrete", &"sidewalk", &"sidewalk", &"park_path", &"grass",
	&"sidewalk", &"concrete", &"dirt", &"sidewalk", &"concrete", &"asphalt", &"cobble", &"water", &"concrete",
]

const LANDMARKS := [
	{"id": &"columbus_circle", "name": "哥伦布圆环", "position": Vector3(0.0, 24.3, 0.0)},
	{"id": &"central_park_south", "name": "中央公园南入口", "position": Vector3(45.0, 24.3, -55.0)},
	{"id": &"central_park_72", "name": "中央公园 72 街环线", "position": Vector3(768.0, 24.0, -768.0)},
	{"id": &"fifth_ave_59", "name": "第五大道与 59 街", "position": Vector3(758.0, 18.0, 399.0)},
	{"id": &"rockefeller_plaza", "name": "洛克菲勒中心", "position": Vector3(470.0, 16.0, 1046.0)},
	{"id": &"bryant_park", "name": "布莱恩特公园", "position": Vector3(-89.0, 16.0, 1607.0)},
	{"id": &"times_square", "name": "时代广场", "position": Vector3(-288.0, 16.0, 1121.0)},
	{"id": &"hudson_greenway_59", "name": "哈德逊河绿道 59 街", "position": Vector3(-1066.0, 5.0, -424.0)},
]

var near_radius := 1                ## chunks around the focus with full detail and collision
var far_radius := 4                 ## optional skyline-only streaming radius when chunks exist
var _focus: Node3D
var _root: Node3D
var _chunks := {}                   ## Vector2i -> {node, data}
var _pending := {}                  ## Vector2i -> path
var _have := {}
var _mats := {}
var _road_graph: RoadGraph
var _default_lightmap: ImageTexture


func _init() -> void:
	for p in ["nyc_night", "nyc_wetness", "nyc_snow"]:
		if not ProjectSettings.has_setting("shader_globals/" + p):
			RenderingServer.global_shader_parameter_add(p, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)
	if not ProjectSettings.has_setting("shader_globals/nyc_lightmap"):
		var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.0, 0.0, 0.0, 1.0)) # no artificial night glow, full sky AO
		_default_lightmap = ImageTexture.create_from_image(img)
		RenderingServer.global_shader_parameter_add("nyc_lightmap", RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, _default_lightmap)


func _ready() -> void:
	_root = Node3D.new()
	_root.name = "WorldRoot"
	add_child(_root)
	# Ensure nyc_lightmap always has a valid default texture without calling editor-only global_shader_parameter_get()
	if _default_lightmap == null:
		var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.0, 0.0, 0.0, 1.0))
		_default_lightmap = ImageTexture.create_from_image(img)
		RenderingServer.global_shader_parameter_set(&"nyc_lightmap", _default_lightmap)
	for f in ResourceLoader.list_directory(CHUNK_DIR):
		var fn := f.trim_suffix(".remap")
		var p := fn.get_basename().split("_")
		if p.size() == 3 and p[0] == "c" and (fn.ends_with(".res") or fn.ends_with(".tres")):
			_have[Vector2i(int(p[1]), int(p[2]))] = CHUNK_DIR + fn
	_mats = preload("res://world/materials.gd").build()
	_road_graph = RoadGraph.load_from("res://world/data/roads.bin")


func set_focus(node: Node3D) -> void:
	_focus = node


func coord_of(pos: Vector3) -> Vector2i:
	return Vector2i(floori(pos.x / CHUNK), floori(pos.z / CHUNK))


func is_ready_at(pos: Vector3) -> bool:
	if _focus == null:
		return true
	var c := coord_of(pos)
	if not _have.has(c):
		return true
	return _chunks.has(c)


func is_settled() -> bool:
	return _pending.is_empty() and _focus != null and _wanted().all(func(c: Vector2i) -> bool: return _chunks.has(c))


func has_chunks() -> bool:
	return not _have.is_empty()


func _wanted() -> Array:
	var out := []
	if _focus == null:
		return out
	var c := coord_of(_focus.global_position)
	for i in range(-near_radius, near_radius + 1):
		for j in range(-near_radius, near_radius + 1):
			var k := c + Vector2i(i, j)
			if _have.has(k):
				out.append(k)
	return out


func _process(_dt: float) -> void:
	if _focus == null or not is_instance_valid(_focus):
		return
	var want := _wanted()
	for c in want:
		if not _chunks.has(c) and not _pending.has(c):
			ResourceLoader.load_threaded_request(_have[c], "", true)
			_pending[c] = _have[c]
	for c in _pending.keys():
		var status := ResourceLoader.load_threaded_get_status(_pending[c])
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			_attach(c, ResourceLoader.load_threaded_get(_pending[c]))
			_pending.erase(c)
			break
		elif status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			push_warning("World: failed to load chunk " + str(_pending[c]))
			_pending.erase(c)
	var fc := coord_of(_focus.global_position)
	for c in _chunks.keys():
		var d: Vector2i = (c - fc).abs()
		if maxi(d.x, d.y) > near_radius + 1:
			_chunks[c].node.queue_free()
			_chunks.erase(c)


func _attach(c: Vector2i, d: ChunkData) -> void:
	var n := Node3D.new()
	n.name = "c_%d_%d" % [c.x, c.y]
	n.position = Vector3(c.x * CHUNK, 0, c.y * CHUNK)
	for k in d.meshes:
		var m: ArrayMesh = d.meshes[k]
		for i in m.get_surface_count():
			var sn := m.surface_get_name(i)
			if _mats.has(sn):
				m.surface_set_material(i, _mats[sn])
		var mi := MeshInstance3D.new()
		mi.name = String(k)
		mi.mesh = m
		if k == "shell":
			mi.visibility_range_begin = 0.0
			mi.visibility_range_end = 520.0
			mi.visibility_range_end_margin = 20.0
		elif k == "shellfar":
			mi.visibility_range_begin = 500.0
			mi.visibility_range_begin_margin = 20.0
			mi.visibility_range_end = 1800.0
		elif k == "skyline":
			mi.visibility_range_end = 6000.0
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		n.add_child(mi)
	if d.col:
		var b := StaticBody3D.new()
		b.name = "GroundCol"
		b.collision_layer = 1
		b.collision_mask = 0
		var s := CollisionShape3D.new()
		s.shape = d.col
		b.add_child(s)
		n.add_child(b)
	if d.col_solid:
		var bs := StaticBody3D.new()
		bs.name = "SolidCol"
		bs.collision_layer = 2
		bs.collision_mask = 0
		var ss := CollisionShape3D.new()
		ss.shape = d.col_solid
		bs.add_child(ss)
		n.add_child(bs)
	if d.occluder:
		var occ := OccluderInstance3D.new()
		occ.name = "BuildingsOcc"
		occ.occluder = d.occluder
		n.add_child(occ)
	_root.add_child(n)
	_chunks[c] = {node = n, data = d}
	ChunkProps.populate(n, c, d)
	chunk_loaded.emit(c)


func ground_height(pos: Vector3) -> float:
	var sp := get_viewport().world_3d.direct_space_state
	var q := PhysicsRayQueryParameters3D.create(Vector3(pos.x, pos.y + 40.0, pos.z), Vector3(pos.x, -40.0, pos.z), 1)
	var r := sp.intersect_ray(q)
	return r.position.y if r else 0.0


func surface_at(pos: Vector3) -> StringName:
	var c := coord_of(pos)
	if _chunks.has(c):
		var d: ChunkData = _chunks[c].data
		if d.surface.size() == 256 * 256:
			var lx := clampi(int(floorf(pos.x - c.x * CHUNK)), 0, 255)
			var lz := clampi(int(floorf(pos.z - c.y * CHUNK)), 0, 255)
			var id := d.surface[lz * 256 + lx]
			if id >= 0 and id < SURFACE.size():
				return SURFACE[id]
	if _road_graph and _road_graph.loaded:
		var info := _road_graph.nearest_point(pos, true)
		if info.has("surface"):
			return info.surface
	return &"asphalt"


func nearest_road_point(pos: Vector3) -> Dictionary:
	if _road_graph and _road_graph.loaded:
		return _road_graph.nearest_point(pos, true)
	return {}


func landmarks() -> Array:
	return LANDMARKS.duplicate(true)
