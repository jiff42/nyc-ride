class_name ChunkProps
extends RefCounted
## Deterministic, fast per-chunk MultiMesh prop & tree instancer.
## Samples ChunkData.meshes["ground"] triangle centroids (material ID in COLOR.r)
## and verifies exact ground height and building clearance via physics.

const CHUNK := 256.0
const PROP_DEFS := {
	&"lamp_cobra": {"path": "res://assets/models/props/lamp_cobra.glb", "vis_end": 340.0, "shadow": false},
	&"lamp_park": {"path": "res://assets/models/props/lamp_park.glb", "vis_end": 220.0, "shadow": false},
	&"hydrant": {"path": "res://assets/models/props/hydrant.glb", "vis_end": 160.0, "shadow": false},
	&"bench_park": {"path": "res://assets/models/props/bench_park.glb", "vis_end": 160.0, "shadow": false},
	&"tree_plane": {"path": "res://assets/models/props/tree_plane.glb", "vis_end": 360.0, "shadow": true, "alpha_cut": true},
	&"tree_elm": {"path": "res://assets/models/props/tree_elm.glb", "vis_end": 360.0, "shadow": true, "alpha_cut": true},
}

static var _meshes := {}
static var _loaded := false


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	for key: StringName in PROP_DEFS:
		var def: Dictionary = PROP_DEFS[key]
		var path: String = def.path
		if not ResourceLoader.exists(path):
			continue
		var packed := ResourceLoader.load(path) as PackedScene
		if packed == null:
			continue
		var inst := packed.instantiate()
		var mi := _find_mesh(inst)
		if mi and mi.mesh:
			var mesh := mi.mesh.duplicate() as Mesh
			if def.get("alpha_cut", false):
				for si in mesh.get_surface_count():
					var mat := mesh.surface_get_material(si)
					if mat is BaseMaterial3D:
						var bm := mat.duplicate() as BaseMaterial3D
						if String(bm.resource_name).to_lower().contains("leaf"):
							bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
							bm.alpha_scissor_threshold = 0.42
							bm.cull_mode = BaseMaterial3D.CULL_DISABLED
						mesh.surface_set_material(si, bm)
			_meshes[key] = mesh
		inst.free()


static func _find_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.get_children():
		var found := _find_mesh(c)
		if found:
			return found
	return null


static func populate(chunk_node: Node3D, coord: Vector2i, data: ChunkData) -> void:
	_ensure_loaded()
	if _meshes.is_empty() or data == null:
		return
	var gmesh: ArrayMesh = data.meshes.get("ground")
	if gmesh == null or gmesh.get_surface_count() == 0:
		return

	# Defer one physics frame so SolidCol & GroundCol are registered in Jolt.
	var tree := chunk_node.get_tree()
	if tree == null:
		return
	await tree.physics_frame
	if not is_instance_valid(chunk_node):
		return
	var space := chunk_node.get_world_3d().direct_space_state
	if space == null:
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = (coord.x * 73856093) ^ (coord.y * 19349663) ^ 0x51A7BEEF
	var world_node := chunk_node.get_tree().root.get_node_or_null("World")
	var chunk_origin := chunk_node.position

	# Collect candidate ground points grouped into coarse spatial cells to guarantee clean spacing.
	var sidewalk_cells := {}  # Vector2i(cell) -> Vector3(local)
	var grass_cells := {}     # Vector2i(cell) -> Vector3(local)
	var path_cells := {}      # Vector2i(cell) -> Vector3(local)
	var road_cells := {}      # Vector2i(cell) -> Vector3(local)

	for si in gmesh.get_surface_count():
		var arr := gmesh.surface_get_arrays(si)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nrms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		var idxs: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		if verts.is_empty() or cols.is_empty():
			continue
		var tri_count := idxs.size() / 3 if not idxs.is_empty() else verts.size() / 3
		for ti in tri_count:
			var i0 := idxs[ti * 3] if not idxs.is_empty() else ti * 3
			var i1 := idxs[ti * 3 + 1] if not idxs.is_empty() else ti * 3 + 1
			var i2 := idxs[ti * 3 + 2] if not idxs.is_empty() else ti * 3 + 2
			var ny := (nrms[i0].y + nrms[i1].y + nrms[i2].y) / 3.0
			if ny < 0.88:
				continue
			var m0 := int(cols[i0].r * 255.0 + 0.5)
			var c := (verts[i0] + verts[i1] + verts[i2]) / 3.0
			if c.x < 4.0 or c.x > CHUNK - 4.0 or c.z < 4.0 or c.z > CHUNK - 4.0:
				continue
			var cell := Vector2i(int(floorf(c.x / 10.0)), int(floorf(c.z / 10.0)))
			if m0 == 0 or m0 == 1 or m0 == 12:
				if not road_cells.has(cell):
					road_cells[cell] = c
			elif m0 == 3 or m0 == 4 or m0 == 7:
				if not sidewalk_cells.has(cell):
					sidewalk_cells[cell] = c
			elif m0 == 5:
				if not path_cells.has(cell):
					path_cells[cell] = c
			elif m0 == 6:
				if not grass_cells.has(cell):
					grass_cells[cell] = c

	var solid_ray := PhysicsRayQueryParameters3D.new()
	solid_ray.collision_mask = 2
	var ground_ray := PhysicsRayQueryParameters3D.new()
	ground_ray.collision_mask = 1

	var validate_spot := func(lp: Vector3, clearance_r := 0.8) -> Variant:
		var wp := chunk_origin + lp
		# Snap accurately onto physics ground to avoid triangle-slope hover.
		ground_ray.from = Vector3(wp.x, wp.y + 4.0, wp.z)
		ground_ray.to = Vector3(wp.x, wp.y - 4.0, wp.z)
		var ghit := space.intersect_ray(ground_ray)
		if ghit.is_empty():
			return null
		var gy: float = ghit.position.y
		# Ensure clear of buildings/walls above and beside the spot.
		solid_ray.from = Vector3(wp.x, gy + 14.0, wp.z)
		solid_ray.to = Vector3(wp.x, gy + 0.25, wp.z)
		if not space.intersect_ray(solid_ray).is_empty():
			return null
		if clearance_r > 0.1:
			for off: Vector3 in [Vector3(clearance_r, 1.5, 0), Vector3(-clearance_r, 1.5, 0), Vector3(0, 1.5, clearance_r), Vector3(0, 1.5, -clearance_r)]:
				solid_ray.from = Vector3(wp.x, gy + 1.5, wp.z)
				solid_ray.to = Vector3(wp.x, gy, wp.z) + off
				if not space.intersect_ray(solid_ray).is_empty():
					return null
		return Vector3(wp.x, gy, wp.z) - chunk_origin

	var near_cell := func(dict: Dictionary, cell: Vector2i, r: int) -> Vector3:
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var k := cell + Vector2i(dx, dz)
				if dict.has(k):
					return dict[k]
		return Vector3.INF

	var lists := {
		&"lamp_cobra": [] as Array[Transform3D],
		&"lamp_park": [] as Array[Transform3D],
		&"hydrant": [] as Array[Transform3D],
		&"bench_park": [] as Array[Transform3D],
		&"tree_plane": [] as Array[Transform3D],
		&"tree_elm": [] as Array[Transform3D],
	}

	var used_sw := {}
	for cell: Vector2i in sidewalk_cells:
		var lp: Vector3 = sidewalk_cells[cell]
		var rpos: Vector3 = near_cell.call(road_cells, cell, 2)
		if rpos == Vector3.INF:
			continue
		var h := absi((cell.x * 73 + cell.y * 37) ^ coord.x)
		var mode := h % 5
		if mode == 0 and lists[&"lamp_cobra"].size() < 26:
			var p = validate_spot.call(lp, 0.7)
			if p == null:
				continue
			var dir := (rpos - lp) * Vector3(1, 0, 1)
			if dir.length_squared() < 1e-4:
				continue
			var yaw := atan2(-dir.x, -dir.z)
			lists[&"lamp_cobra"].append(Transform3D(Basis(Vector3.UP, yaw), p))
			used_sw[cell] = true
		elif mode == 1 and lists[&"tree_plane"].size() < 22 and not used_sw.has(cell):
			var p = validate_spot.call(lp, 1.5)
			if p == null:
				continue
			var sc := rng.randf_range(0.76, 1.08)
			lists[&"tree_plane"].append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * sc), p))
			used_sw[cell] = true
		elif mode == 2 and lists[&"hydrant"].size() < 10 and (cell.x + cell.y) % 2 == 0:
			var p = validate_spot.call(lp, 0.6)
			if p == null:
				continue
			var dir := (rpos - lp) * Vector3(1, 0, 1)
			var yaw := atan2(-dir.x, -dir.z) if dir.length_squared() > 1e-4 else rng.randf() * TAU
			lists[&"hydrant"].append(Transform3D(Basis(Vector3.UP, yaw), p))

	for cell: Vector2i in grass_cells:
		var lp: Vector3 = grass_cells[cell]
		var ppos: Vector3 = near_cell.call(path_cells, cell, 1)
		var h := absi((cell.x * 53 + cell.y * 97) ^ coord.y)
		if ppos != Vector3.INF:
			if h % 4 == 0 and lists[&"lamp_park"].size() < 18:
				var p = validate_spot.call(lp, 0.6)
				if p == null:
					continue
				var dir := (ppos - lp) * Vector3(1, 0, 1)
				var yaw := atan2(-dir.x, -dir.z) if dir.length_squared() > 1e-4 else 0.0
				lists[&"lamp_park"].append(Transform3D(Basis(Vector3.UP, yaw), p))
			elif h % 4 == 2 and lists[&"bench_park"].size() < 12:
				var p = validate_spot.call(lp, 1.0)
				if p == null:
					continue
				var dir := (ppos - lp) * Vector3(1, 0, 1)
				var yaw := atan2(-dir.x, -dir.z) if dir.length_squared() > 1e-4 else 0.0
				lists[&"bench_park"].append(Transform3D(Basis(Vector3.UP, yaw), p))
		elif lists[&"tree_elm"].size() < 34 and h % 3 == 0:
			var p = validate_spot.call(lp, 1.6)
			if p == null:
				continue
			var sc := rng.randf_range(0.72, 1.18)
			lists[&"tree_elm"].append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * sc), p))

	var props_root := Node3D.new()
	props_root.name = "Props"
	for key: StringName in lists:
		var xforms: Array[Transform3D] = lists[key]
		if xforms.is_empty() or not _meshes.has(key):
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _meshes[key]
		mm.instance_count = xforms.size()
		for i in xforms.size():
			mm.set_instance_transform(i, xforms[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = String(key)
		mmi.multimesh = mm
		var def: Dictionary = PROP_DEFS[key]
		mmi.visibility_range_end = float(def.vis_end)
		mmi.visibility_range_end_margin = 20.0
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if def.shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		props_root.add_child(mmi)
	chunk_node.add_child(props_root)
