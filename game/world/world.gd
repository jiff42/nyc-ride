extends Node
## Autoload `World`: streams baked chunks around a focus node and answers terrain/road queries.

signal chunk_loaded(coord: Vector2i)

enum ChunkState { LOADED, LOADING, MISSING, FAILED }

const CHUNK := 256.0
const CHUNK_DIR := "res://world/data/chunks/"
const EDGE_INSET := 5.5
const SURFACE := [
	&"asphalt", &"bike_lane", &"concrete", &"sidewalk", &"sidewalk", &"park_path", &"grass",
	&"sidewalk", &"concrete", &"dirt", &"sidewalk", &"concrete", &"asphalt", &"cobble", &"water", &"concrete",
]

const LANDMARKS := [
	{"id": &"columbus_circle", "name": "哥伦布圆环", "position": Vector3(0.0, 24.3, 0.0)},
	{"id": &"central_park_south", "name": "中央公园南入口", "position": Vector3(45.0, 24.3, -55.0)},
	{"id": &"central_park_72", "name": "中央公园 72 街环线", "position": Vector3(768.0, 24.0, -768.0)},
	{"id": &"fifth_ave_59", "name": "第五大道与 59 街", "position": Vector3(758.0, 18.0, 399.0)},
	{"id": &"rockefeller_plaza", "name": "洛克菲勒中心", "position": Vector3(448.0, 16.0, 1020.0)},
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
var _failed := {}                   ## Vector2i -> path
var _have := {}
var _mats := {}
var _road_graph: RoadGraph
var _default_lightmap: ImageTexture

var _barricade_mesh: Mesh
var _cone_mesh: Mesh
var _leg_mesh: Mesh
var _barricade_mat: StandardMaterial3D
var _cone_mat: StandardMaterial3D
var _metal_mat: StandardMaterial3D
var _horizon_built := false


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
	if has_chunks():
		_build_horizon_skirt()


func set_focus(node: Node3D) -> void:
	_focus = node


func coord_of(pos: Vector3) -> Vector2i:
	return Vector2i(floori(pos.x / CHUNK), floori(pos.z / CHUNK))


func has_chunk_at(pos: Vector3) -> bool:
	return _have.has(coord_of(pos))


func chunk_state_at(pos: Vector3) -> int:
	var c := coord_of(pos)
	if _chunks.has(c):
		return ChunkState.LOADED
	if _pending.has(c):
		return ChunkState.LOADING
	if _failed.has(c):
		return ChunkState.FAILED
	return ChunkState.MISSING


func is_ready_at(pos: Vector3) -> bool:
	if not has_chunks():
		return true
	if _focus == null:
		return true
	return _chunks.has(coord_of(pos))


func is_settled() -> bool:
	return _pending.is_empty() and _focus != null and _wanted().all(func(c: Vector2i) -> bool: return _chunks.has(c) or _failed.has(c))


func has_chunks() -> bool:
	return not _have.is_empty()


func is_active() -> bool:
	return _focus != null and has_chunks()


func distance_to_missing_edge(pos: Vector3) -> float:
	if not has_chunks():
		return 99999.0
	var c := coord_of(pos)
	if not _have.has(c):
		return 0.0
	var lx := pos.x - c.x * CHUNK
	var lz := pos.z - c.y * CHUNK
	var best := 99999.0
	if not _have.has(c + Vector2i(-1, 0)):
		best = minf(best, lx - EDGE_INSET)
	if not _have.has(c + Vector2i(1, 0)):
		best = minf(best, (CHUNK - EDGE_INSET) - lx)
	if not _have.has(c + Vector2i(0, -1)):
		best = minf(best, lz - EDGE_INSET)
	if not _have.has(c + Vector2i(0, 1)):
		best = minf(best, (CHUNK - EDGE_INSET) - lz)
	return best


func _wanted() -> Array:
	var seen := {}
	var out := []
	if _focus == null:
		return out
	var base := _focus.global_position
	var centers: Array[Vector2i] = [coord_of(base)]
	# Velocity look-ahead preloading for fast riding so upcoming chunks arrive before the bike reaches them.
	if "dynamics" in _focus and _focus.has_method("forward"):
		var spd: float = absf(float(_focus.dynamics.speed))
		if spd > 2.5:
			var fwd: Vector3 = _focus.forward() * signf(float(_focus.dynamics.speed))
			var ahead_c := coord_of(base + fwd * clampf(spd * 5.0, 40.0, 110.0))
			if ahead_c != centers[0]:
				centers.append(ahead_c)
	for c in centers:
		for i in range(-near_radius, near_radius + 1):
			for j in range(-near_radius, near_radius + 1):
				var k: Vector2i = c + Vector2i(i, j)
				if _have.has(k) and not seen.has(k):
					seen[k] = true
					out.append(k)
	return out


func _process(_dt: float) -> void:
	if _focus == null or not is_instance_valid(_focus):
		return
	var want := _wanted()
	for c in want:
		if not _chunks.has(c) and not _pending.has(c) and not _failed.has(c):
			var err := ResourceLoader.load_threaded_request(_have[c], "", true)
			if err == OK:
				_pending[c] = _have[c]
			else:
				_failed[c] = _have[c]
				push_warning("World: request failed for chunk " + str(_have[c]))
	for c in _pending.keys():
		var status := ResourceLoader.load_threaded_get_status(_pending[c])
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			var res := ResourceLoader.load_threaded_get(_pending[c])
			if res is ChunkData:
				_attach(c, res as ChunkData)
			else:
				_failed[c] = _pending[c]
				push_warning("World: invalid ChunkData for " + str(_pending[c]))
			_pending.erase(c)
			break
		elif status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			push_warning("World: failed to load chunk " + str(_pending[c]))
			_failed[c] = _pending[c]
			_pending.erase(c)
	var fc := coord_of(_focus.global_position)
	for c in _chunks.keys():
		var d: Vector2i = (c - fc).abs()
		if maxi(d.x, d.y) > near_radius + 2:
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
	_attach_edge_barriers(n, c, d)
	_root.add_child(n)
	_chunks[c] = {node = n, data = d}
	ChunkProps.populate(n, c, d)
	chunk_loaded.emit(c)


func _ensure_barrier_assets() -> void:
	if _barricade_mesh != null:
		return
	# Diagonal orange-white striped retroreflective NYC DOT barricade board texture.
	var img := Image.create(128, 32, false, Image.FORMAT_RGBA8)
	var orange := Color(0.95, 0.36, 0.05)
	var white := Color(0.94, 0.94, 0.92)
	for y in 32:
		for x in 128:
			var band := int((x + y * 1.4) / 16.0) % 2
			img.set_pixel(x, y, orange if band == 0 else white)
	var tex := ImageTexture.create_from_image(img)
	_barricade_mat = StandardMaterial3D.new()
	_barricade_mat.albedo_texture = tex
	_barricade_mat.roughness = 0.45
	_barricade_mat.metallic = 0.08
	_barricade_mat.emission_enabled = true
	_barricade_mat.emission = Color(0.18, 0.07, 0.01)

	var board := BoxMesh.new()
	board.size = Vector3(2.1, 0.38, 0.09)
	board.material = _barricade_mat
	_barricade_mesh = board

	_metal_mat = StandardMaterial3D.new()
	_metal_mat.albedo_color = Color(0.24, 0.26, 0.28)
	_metal_mat.roughness = 0.55
	_metal_mat.metallic = 0.72
	var leg := BoxMesh.new()
	leg.size = Vector3(0.08, 0.95, 0.58)
	leg.material = _metal_mat
	_leg_mesh = leg

	_cone_mat = StandardMaterial3D.new()
	_cone_mat.albedo_color = Color(0.96, 0.31, 0.04)
	_cone_mat.roughness = 0.5
	var cone := CylinderMesh.new()
	cone.top_radius = 0.045
	cone.bottom_radius = 0.17
	cone.height = 0.68
	cone.radial_segments = 8
	cone.material = _cone_mat
	_cone_mesh = cone


func _sample_edge_heights(d: ChunkData, axis_x: bool, fixed_val: float, bins: int) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(bins)
	var counts := PackedInt32Array()
	counts.resize(bins)
	for i in bins:
		h[i] = 0.0
		counts[i] = 0
	if not d.meshes.has("ground"):
		return h
	var gm: ArrayMesh = d.meshes["ground"]
	for s in gm.get_surface_count():
		var arrays := gm.surface_get_arrays(s)
		if arrays.is_empty():
			continue
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for v: Vector3 in verts:
			var dist := absf((v.x if axis_x else v.z) - fixed_val)
			if dist > 9.0:
				continue
			var along := v.z if axis_x else v.x
			var bi := clampi(int(along / CHUNK * bins), 0, bins - 1)
			h[bi] += v.y
			counts[bi] += 1
	var last_valid := 20.0
	for i in bins:
		if counts[i] > 0:
			h[i] /= float(counts[i])
			last_valid = h[i]
	for i in bins:
		if counts[i] == 0:
			h[i] = last_valid
		else:
			last_valid = h[i]
	return h


func _attach_edge_barriers(chunk_node: Node3D, c: Vector2i, d: ChunkData) -> void:
	var dirs: Array[Vector2i] = [
		Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)
	]
	var board_xfs: Array[Transform3D] = []
	var leg_xfs: Array[Transform3D] = []
	var cone_xfs: Array[Transform3D] = []
	var has_any := false
	for dir: Vector2i in dirs:
		if _have.has(c + dir):
			continue
		has_any = true
		var is_x_edge := dir.x != 0
		var fixed := EDGE_INSET if dir.x < 0 or dir.y < 0 else (CHUNK - EDGE_INSET)
		var wall := StaticBody3D.new()
		wall.name = "Boundary_%d_%d" % [dir.x, dir.y]
		wall.collision_layer = 2
		wall.collision_mask = 0
		wall.set_meta(&"map_boundary", true)
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.9, 90.0, CHUNK) if is_x_edge else Vector3(CHUNK, 90.0, 0.9)
		col.shape = box
		col.position = Vector3(fixed, 35.0, CHUNK * 0.5) if is_x_edge else Vector3(CHUNK * 0.5, 35.0, fixed)
		wall.add_child(col)
		chunk_node.add_child(wall)

		var bins := 52
		var heights := _sample_edge_heights(d, is_x_edge, fixed, bins)
		var yaw := PI * 0.5 if is_x_edge else 0.0
		var basis := Basis(Vector3.UP, yaw)
		var step := CHUNK / float(bins)
		for i in bins:
			var along := (float(i) + 0.5) * step
			var y := heights[i]
			var p := Vector3(fixed, y, along) if is_x_edge else Vector3(along, y, fixed)
			# Upper & lower orange-white striped rails + metal A-frame legs
			board_xfs.append(Transform3D(basis, p + Vector3(0.0, 0.88, 0.0)))
			board_xfs.append(Transform3D(basis, p + Vector3(0.0, 0.44, 0.0)))
			leg_xfs.append(Transform3D(basis, p + basis * Vector3(-0.78, 0.47, 0.0)))
			leg_xfs.append(Transform3D(basis, p + basis * Vector3(0.78, 0.47, 0.0)))
			if i % 2 == 0:
				var inward := -Vector3(float(dir.x), 0.0, float(dir.y)) * 1.15
				cone_xfs.append(Transform3D(Basis.IDENTITY, p + inward + Vector3(0.0, 0.34, 0.0)))

	if not has_any:
		return
	_ensure_barrier_assets()
	_add_multimesh(chunk_node, "BoundaryBoards", _barricade_mesh, board_xfs)
	_add_multimesh(chunk_node, "BoundaryLegs", _leg_mesh, leg_xfs)
	_add_multimesh(chunk_node, "BoundaryCones", _cone_mesh, cone_xfs)


func _add_multimesh(parent: Node3D, node_name: String, mesh: Mesh, xfs: Array[Transform3D]) -> void:
	if xfs.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = 260.0
	parent.add_child(mmi)


func _build_horizon_skirt() -> void:
	if _horizon_built:
		return
	_horizon_built = true
	var min_x := 99999.0
	var max_x := -99999.0
	var min_z := 99999.0
	var max_z := -99999.0
	for c: Vector2i in _have.keys():
		min_x = minf(min_x, c.x * CHUNK)
		max_x = maxf(max_x, (c.x + 1) * CHUNK)
		min_z = minf(min_z, c.y * CHUNK)
		max_z = maxf(max_z, (c.y + 1) * CHUNK)
	var center := Vector3((min_x + max_x) * 0.5, 0.0, (min_z + max_z) * 0.5)
	var rx := (max_x - min_x) * 0.5
	var rz := (max_z - min_z) * 0.5

	# Muted continuous ground/river plane so looking beyond any boundary never reveals sky void.
	var skirt := MeshInstance3D.new()
	skirt.name = "HorizonGroundSkirt"
	var pm := PlaneMesh.new()
	pm.size = Vector2(14000.0, 14000.0)
	var smat := StandardMaterial3D.new()
	smat.albedo_color = Color(0.24, 0.26, 0.29)
	smat.roughness = 0.96
	smat.metallic = 0.0
	pm.material = smat
	skirt.mesh = pm
	skirt.position = Vector3(center.x, 1.8, center.z)
	skirt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(skirt)

	# Low-poly distant Manhattan massing ring outside baked chunks (1 draw call via MultiMesh).
	var rng := RandomNumberGenerator.new()
	rng.seed = 4076807
	var tower_xfs: Array[Transform3D] = []
	var tower_colors: Array[Color] = []
	var count := 190
	for i in count:
		var ang := (float(i) / float(count)) * TAU + rng.randf_range(-0.02, 0.02)
		var ring_scale := rng.randf_range(1.18, 1.95)
		var px := center.x + cos(ang) * (rx * ring_scale + 180.0)
		var pz := center.z + sin(ang) * (rz * ring_scale + 180.0)
		var w := rng.randf_range(42.0, 95.0)
		var d_sz := rng.randf_range(42.0, 95.0)
		var h := rng.randf_range(48.0, 210.0)
		var b := Basis(Vector3.UP, rng.randf_range(-0.2, 0.2)).scaled(Vector3(w, h, d_sz))
		tower_xfs.append(Transform3D(b, Vector3(px, h * 0.5, pz)))
		var shade := rng.randf_range(0.32, 0.52)
		tower_colors.append(Color(shade * 0.95, shade * 0.97, shade * 1.04))

	var tbox := BoxMesh.new()
	tbox.size = Vector3.ONE
	var tmat := StandardMaterial3D.new()
	tmat.vertex_color_use_as_albedo = true
	tmat.roughness = 0.82
	tmat.metallic = 0.12
	tbox.material = tmat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = tbox
	mm.instance_count = tower_xfs.size()
	for i in tower_xfs.size():
		mm.set_instance_transform(i, tower_xfs[i])
		mm.set_instance_color(i, tower_colors[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "HorizonSkylineRing"
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(mmi)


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


func nearest_playable_road_point(pos: Vector3) -> Dictionary:
	if _road_graph and _road_graph.loaded:
		var cand := _road_graph.nearest_point(pos, true)
		if cand.has("position") and has_chunk_at(cand.position) and distance_to_missing_edge(cand.position) >= 3.0:
			return cand
	var best_lm := {}
	var best_dist := INF
	for lm: Dictionary in LANDMARKS:
		var lp: Vector3 = lm.get("position", Vector3.ZERO)
		if not has_chunk_at(lp) or distance_to_missing_edge(lp) < 3.0:
			continue
		var d := lp.distance_to(pos)
		if d < best_dist:
			best_dist = d
			best_lm = lm
	if not best_lm.is_empty():
		var lp: Vector3 = best_lm.get("position", Vector3(45.0, 24.3, 0.0))
		if _road_graph and _road_graph.loaded:
			var road := _road_graph.nearest_point(lp, true)
			if road.has("position") and has_chunk_at(road.position):
				return road
		return {"position": lp, "heading": 0.0}
	return {"position": Vector3(45.0, 24.3, 0.0), "heading": 0.0}


func landmarks() -> Array:
	return LANDMARKS.duplicate(true)
