extends Node
## Autoload `World`: streams baked chunks around a focus node and answers terrain queries.

signal chunk_loaded(coord: Vector2i)

const CHUNK := 256.0
const CHUNK_DIR := "res://world/data/chunks/"
const SURFACE := [&"asphalt", &"bike_lane", &"concrete", &"sidewalk", &"sidewalk", &"park_path", &"grass", &"sidewalk", &"concrete", &"dirt",
	&"sidewalk", &"concrete", &"asphalt", &"cobble", &"water", &"concrete"]

var near_radius := 1                ## chunks around the focus with full detail and collision
var _focus: Node3D
var _root: Node3D
var _chunks := {}                   ## Vector2i -> {node, data}
var _pending := {}                  ## Vector2i -> path
var _have := {}
var _mats := {}

func _init() -> void:
	for p in ["nyc_night", "nyc_wetness", "nyc_snow"]:
		if not ProjectSettings.has_setting("shader_globals/" + p):
			RenderingServer.global_shader_parameter_add(p, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)

func _ready() -> void:
	_root = Node3D.new()
	_root.name = "WorldRoot"
	add_child(_root)
	for f in ResourceLoader.list_directory(CHUNK_DIR):
		var p := f.get_basename().split("_")
		if p.size() == 3 and p[0] == "c":
			_have[Vector2i(int(p[1]), int(p[2]))] = CHUNK_DIR + f
	_mats = preload("res://world/materials.gd").build()

func set_focus(node: Node3D) -> void:
	_focus = node

func coord_of(pos: Vector3) -> Vector2i:
	return Vector2i(floori(pos.x / CHUNK), floori(pos.z / CHUNK))

func is_ready_at(pos: Vector3) -> bool:
	return _chunks.has(coord_of(pos))

func is_settled() -> bool:
	return _pending.is_empty() and _focus != null and _wanted().all(func(c: Vector2i) -> bool: return _chunks.has(c))

func _wanted() -> Array:
	var out := []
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
		if ResourceLoader.load_threaded_get_status(_pending[c]) == ResourceLoader.THREAD_LOAD_LOADED:
			_attach(c, ResourceLoader.load_threaded_get(_pending[c]))
			_pending.erase(c)
			break
	for c in _chunks.keys():
		var d: Vector2i = (c - coord_of(_focus.global_position)).abs()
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
			m.surface_set_material(i, _mats.get(m.surface_get_name(i)))
		var mi := MeshInstance3D.new()
		mi.mesh = m
		n.add_child(mi)
	if d.col:
		var b := StaticBody3D.new()
		b.collision_layer = 1
		b.collision_mask = 0
		var s := CollisionShape3D.new()
		s.shape = d.col
		b.add_child(s)
		n.add_child(b)
	_root.add_child(n)
	_chunks[c] = {node = n, data = d}
	chunk_loaded.emit(c)

func ground_height(pos: Vector3) -> float:
	var sp := get_viewport().world_3d.direct_space_state
	var q := PhysicsRayQueryParameters3D.create(Vector3(pos.x, pos.y + 1.0, pos.z), Vector3(pos.x, -30, pos.z), 1)
	var r := sp.intersect_ray(q)
	return r.position.y if r else 0.0
