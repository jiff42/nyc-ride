class_name ChunkProps
extends RefCounted
## Deterministic, spatially-aware per-chunk MultiMesh prop & tree instancer.
## Places NYC traffic signals at RoadGraph signalized intersections, mounts
## storefront awnings & sidewalk cafes against real building facades (layer 2),
## aligns curbside furniture facing the carriageway (+Z local front from glTF),
## and enables backlit foliage scattering on street and park trees.

const CHUNK := 256.0
const PROP_DEFS := {
	&"lamp_cobra": {"path": "res://assets/models/props/lamp_cobra.glb", "vis_end": 340.0, "shadow": false},
	&"lamp_park": {"path": "res://assets/models/props/lamp_park.glb", "vis_end": 220.0, "shadow": false},
	&"hydrant": {"path": "res://assets/models/props/hydrant.glb", "vis_end": 160.0, "shadow": false},
	&"bench_park": {"path": "res://assets/models/props/bench_park.glb", "vis_end": 160.0, "shadow": false},
	&"signal_mast": {"path": "res://assets/models/props/signal_mast.glb", "vis_end": 320.0, "shadow": true},
	&"trash_basket": {"path": "res://assets/models/props/trash_basket.glb", "vis_end": 140.0, "shadow": false},
	&"bus_shelter": {"path": "res://assets/models/props/bus_shelter.glb", "vis_end": 260.0, "shadow": true},
	&"subway_entrance": {"path": "res://assets/models/props/subway_entrance.glb", "vis_end": 260.0, "shadow": true},
	&"awning_store": {"path": "res://assets/models/props/awning_store.glb", "vis_end": 220.0, "shadow": true},
	&"bike_rack": {"path": "res://assets/models/props/bike_rack.glb", "vis_end": 130.0, "shadow": false},
	&"muni_meter": {"path": "res://assets/models/props/muni_meter.glb", "vis_end": 140.0, "shadow": false},
	&"cafe_table": {"path": "res://assets/models/props/cafe_table.glb", "vis_end": 180.0, "shadow": true},
	&"tree_plane": {"path": "res://assets/models/props/tree_plane.glb", "vis_end": 380.0, "shadow": true, "alpha_cut": true},
	&"tree_elm": {"path": "res://assets/models/props/tree_elm.glb", "vis_end": 380.0, "shadow": true, "alpha_cut": true},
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
							bm.alpha_scissor_threshold = 0.38
							bm.cull_mode = BaseMaterial3D.CULL_DISABLED
							bm.backlight_enabled = true
							bm.backlight = Color(0.24, 0.34, 0.10)
							bm.roughness = 0.72
						mesh.surface_set_material(si, bm)
			elif key == &"bus_shelter":
				for si in mesh.get_surface_count():
					var mat := mesh.surface_get_material(si)
					if mat is BaseMaterial3D and String(mat.resource_name).to_lower().contains("glass"):
						var bm := mat.duplicate() as BaseMaterial3D
						bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
						bm.albedo_color = Color(0.56, 0.70, 0.76, 0.36)
						bm.roughness = 0.08
						bm.metallic = 0.15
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


## Blender (-Y front) exports via glTF Y-up to Godot (+Z front).
## Basis(UP, yaw) maps local +Z to (sin(yaw), 0, cos(yaw)).
static func _yaw_toward(dir: Vector3) -> float:
	return atan2(dir.x, dir.z)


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

	# Collect candidate ground points grouped into spatial cells (8 m grid for richer street cadence).
	var sidewalk_cells := {}  # Vector2i -> Vector3(local)
	var grass_cells := {}     # Vector2i -> Vector3(local)
	var path_cells := {}      # Vector2i -> Vector3(local)
	var road_cells := {}      # Vector2i -> Vector3(local)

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
			if c.x < 4.5 or c.x > CHUNK - 4.5 or c.z < 4.5 or c.z > CHUNK - 4.5:
				continue
			var cell := Vector2i(int(floorf(c.x / 8.0)), int(floorf(c.z / 8.0)))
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
		ground_ray.from = Vector3(wp.x, wp.y + 4.0, wp.z)
		ground_ray.to = Vector3(wp.x, wp.y - 4.0, wp.z)
		var ghit := space.intersect_ray(ground_ray)
		if ghit.is_empty():
			return null
		var gy: float = ghit.position.y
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
		var best := Vector3.INF
		var best_d2 := INF
		var ref: Vector3 = sidewalk_cells.get(cell, grass_cells.get(cell, Vector3.ZERO))
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var k := cell + Vector2i(dx, dz)
				if dict.has(k):
					var q: Vector3 = dict[k]
					var d2 := q.distance_squared_to(ref)
					if d2 < best_d2:
						best_d2 = d2
						best = q
		return best

	var lists := {}
	for key: StringName in PROP_DEFS:
		lists[key] = [] as Array[Transform3D]

	var used_sw := {}

	# 1. Place yellow NYC traffic signal masts at real signalized RoadGraph intersections.
	if world_node != null and world_node._road_graph != null and world_node._road_graph.loaded:
		var rg: RoadGraph = world_node._road_graph
		var placed_sig := {}
		for ni in rg.nodes.size():
			if ni >= rg.node_signals.size() or rg.node_signals[ni] == 0:
				continue
			if lists[&"signal_mast"].size() >= 16:
				break
			var wn: Vector3 = rg.nodes[ni]
			var ln := wn - chunk_origin
			if ln.x < 6.0 or ln.x > CHUNK - 6.0 or ln.z < 6.0 or ln.z > CHUNK - 6.0:
				continue
			var ncell := Vector2i(int(floorf(ln.x / 8.0)), int(floorf(ln.z / 8.0)))
			var corner_count := 0
			for dz in range(-2, 3):
				for dx in range(-2, 3):
					if corner_count >= 2:
						break
					var sc := ncell + Vector2i(dx, dz)
					if not sidewalk_cells.has(sc) or used_sw.has(sc):
						continue
					var slp: Vector3 = sidewalk_cells[sc]
					var dist := Vector2(slp.x - ln.x, slp.z - ln.z).length()
					if dist < 2.2 or dist > 16.0:
						continue
					# Avoid clustering two signals from the same node right next to each other
					var bucket := Vector2i(int(floorf(slp.x / 10.0)), int(floorf(slp.z / 10.0)))
					if placed_sig.has(bucket):
						continue
					var p = validate_spot.call(slp, 0.75)
					if p == null:
						continue
					var dir := (ln - slp) * Vector3(1, 0, 1)
					if dir.length_squared() < 0.25:
						continue
					lists[&"signal_mast"].append(Transform3D(Basis(Vector3.UP, _yaw_toward(dir.normalized())), p))
					used_sw[sc] = true
					placed_sig[bucket] = true
					corner_count += 1

	# 2. Storefront awnings & sidewalk cafe bistro sets anchored against real building facades (layer 2).
	var awning_buckets := {}
	var cafe_buckets := {}
	for cell: Vector2i in sidewalk_cells:
		if lists[&"awning_store"].size() >= 52 and lists[&"cafe_table"].size() >= 16:
			break
		var lp: Vector3 = sidewalk_cells[cell]
		var wp := chunk_origin + lp
		ground_ray.from = Vector3(wp.x, wp.y + 4.0, wp.z)
		ground_ray.to = Vector3(wp.x, wp.y - 4.0, wp.z)
		var ghit := space.intersect_ray(ground_ray)
		if ghit.is_empty():
			continue
		var gy: float = ghit.position.y
		var found_wall := false
		for dir_card: Vector3 in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]:
			if found_wall:
				break
			solid_ray.from = Vector3(wp.x, gy + 3.15, wp.z)
			solid_ray.to = Vector3(wp.x, gy + 3.15, wp.z) + dir_card * 10.5
			var whit := space.intersect_ray(solid_ray)
			if whit.is_empty():
				continue
			var nrm: Vector3 = whit.normal
			if absf(nrm.y) > 0.20:
				continue
			var wall_p: Vector3 = whit.position
			var horiz_n := Vector3(nrm.x, 0.0, nrm.z).normalized()
			# Verify this is a real multi-storey facade (not a low bollard or fence)
			solid_ray.from = Vector3(wp.x, gy + 5.2, wp.z)
			solid_ray.to = wall_p + Vector3(0.0, 2.05, 0.0) - horiz_n * 0.6
			if space.intersect_ray(solid_ray).is_empty():
				continue
			# Verify sidewalk clearance 1.5 m out from the facade
			var front_check := wall_p + horiz_n * 1.55
			ground_ray.from = Vector3(front_check.x, gy + 2.5, front_check.z)
			ground_ray.to = Vector3(front_check.x, gy - 2.5, front_check.z)
			if space.intersect_ray(ground_ray).is_empty():
				continue
			solid_ray.from = Vector3(wall_p.x, gy + 3.05, wall_p.z) + horiz_n * 0.15
			solid_ray.to = Vector3(wall_p.x, gy + 3.05, wall_p.z) + horiz_n * 1.45
			if not space.intersect_ray(solid_ray).is_empty():
				continue
			var ab := Vector2i(int(floorf((wall_p.x - chunk_origin.x) / 8.5)), int(floorf((wall_p.z - chunk_origin.z) / 8.5)))
			var ah := absi((ab.x * 41 + ab.y * 83) ^ coord.x)
			if not awning_buckets.has(ab) and lists[&"awning_store"].size() < 52 and (ah % 2 == 0):
				var mount := Vector3(wall_p.x, gy + 3.05, wall_p.z) + horiz_n * 0.04 - chunk_origin
				lists[&"awning_store"].append(Transform3D(Basis(Vector3.UP, _yaw_toward(horiz_n)), mount))
				awning_buckets[ab] = true
				found_wall = true
			# Place sidewalk cafe sets outside storefronts on wider sidewalks
			var wall_dist := Vector2(wall_p.x - wp.x, wall_p.z - wp.z).length()
			if wall_dist >= 2.8 and lists[&"cafe_table"].size() < 16 and (ah % 4 == 1):
				var cb := Vector2i(int(floorf((wall_p.x - chunk_origin.x) / 14.0)), int(floorf((wall_p.z - chunk_origin.z) / 14.0)))
				if not cafe_buckets.has(cb):
					var cwp := Vector3(wall_p.x, gy, wall_p.z) + horiz_n * 1.95
					var cp = validate_spot.call(cwp - chunk_origin, 1.05)
					if cp != null:
						lists[&"cafe_table"].append(Transform3D(Basis(Vector3.UP, _yaw_toward(horiz_n) + rng.randf_range(-0.18, 0.18)), cp))
						cafe_buckets[cb] = true

	# 3. Curbside NYC street furniture aligned accurately to road edge.
	var shelter_buckets := {}
	var subway_buckets := {}
	for cell: Vector2i in sidewalk_cells:
		if used_sw.has(cell):
			continue
		var lp: Vector3 = sidewalk_cells[cell]
		var rpos: Vector3 = near_cell.call(road_cells, cell, 2)
		if rpos == Vector3.INF:
			continue
		var dir := (rpos - lp) * Vector3(1, 0, 1)
		if dir.length_squared() < 0.04:
			continue
		var dir_n := dir.normalized()
		var yaw := _yaw_toward(dir_n)
		var h := absi((cell.x * 73 + cell.y * 37) ^ (coord.x * 13 + coord.y * 29))
		var slot := h % 14
		if slot in [0, 7] and lists[&"lamp_cobra"].size() < 26:
			var p = validate_spot.call(lp, 0.65)
			if p != null:
				lists[&"lamp_cobra"].append(Transform3D(Basis(Vector3.UP, yaw), p))
				used_sw[cell] = true
		elif slot in [1, 8] and lists[&"tree_plane"].size() < 24:
			var p = validate_spot.call(lp, 1.45)
			if p != null:
				var sc := rng.randf_range(0.76, 1.12)
				var b := Basis(Vector3.UP, rng.randf() * TAU)
				b = b.rotated(Vector3.RIGHT, rng.randf_range(-0.032, 0.032))
				b = b.rotated(Vector3.FORWARD, rng.randf_range(-0.032, 0.032))
				lists[&"tree_plane"].append(Transform3D(b.scaled(Vector3.ONE * sc), p))
				used_sw[cell] = true
		elif slot == 2 and lists[&"hydrant"].size() < 10:
			var p = validate_spot.call(lp, 0.55)
			if p != null:
				lists[&"hydrant"].append(Transform3D(Basis(Vector3.UP, yaw), p))
				used_sw[cell] = true
		elif slot in [3, 9] and lists[&"trash_basket"].size() < 18:
			var p = validate_spot.call(lp, 0.55)
			if p != null:
				lists[&"trash_basket"].append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU), p))
				used_sw[cell] = true
		elif slot == 4 and lists[&"muni_meter"].size() < 12:
			var p = validate_spot.call(lp, 0.55)
			if p != null:
				lists[&"muni_meter"].append(Transform3D(Basis(Vector3.UP, yaw), p))
				used_sw[cell] = true
		elif slot == 5 and lists[&"bike_rack"].size() < 10:
			var p = validate_spot.call(lp, 0.70)
			if p != null:
				lists[&"bike_rack"].append(Transform3D(Basis(Vector3.UP, yaw + PI * 0.5), p))
				used_sw[cell] = true
		elif slot == 6 and lists[&"bus_shelter"].size() < 4:
			var sb := Vector2i(int(floorf(lp.x / 72.0)), int(floorf(lp.z / 72.0)))
			if not shelter_buckets.has(sb):
				var p = validate_spot.call(lp, 2.10)
				if p != null:
					lists[&"bus_shelter"].append(Transform3D(Basis(Vector3.UP, yaw), p))
					shelter_buckets[sb] = true
					used_sw[cell] = true
		elif slot == 10 and lists[&"subway_entrance"].size() < 2 and coord.length() <= 3.0:
			var ub := Vector2i(int(floorf(lp.x / 110.0)), int(floorf(lp.z / 110.0)))
			if not subway_buckets.has(ub):
				var p = validate_spot.call(lp, 2.40)
				if p != null:
					lists[&"subway_entrance"].append(Transform3D(Basis(Vector3.UP, yaw + PI * 0.5), p))
					subway_buckets[ub] = true
					used_sw[cell] = true

	# 4. Central Park / greenway trees, heritage globe lamps, benches, and park litter baskets.
	for cell: Vector2i in grass_cells:
		var lp: Vector3 = grass_cells[cell]
		var ppos: Vector3 = near_cell.call(path_cells, cell, 1)
		var h := absi((cell.x * 53 + cell.y * 97) ^ coord.y)
		if ppos != Vector3.INF:
			var dir := (ppos - lp) * Vector3(1, 0, 1)
			var yaw := _yaw_toward(dir.normalized()) if dir.length_squared() > 1e-4 else 0.0
			if h % 5 == 0 and lists[&"lamp_park"].size() < 22:
				var p = validate_spot.call(lp, 0.6)
				if p != null:
					lists[&"lamp_park"].append(Transform3D(Basis(Vector3.UP, yaw), p))
			elif h % 5 == 2 and lists[&"bench_park"].size() < 16:
				var p = validate_spot.call(lp, 1.0)
				if p != null:
					lists[&"bench_park"].append(Transform3D(Basis(Vector3.UP, yaw), p))
			elif h % 11 == 4 and lists[&"trash_basket"].size() < 24:
				var p = validate_spot.call(lp, 0.55)
				if p != null:
					lists[&"trash_basket"].append(Transform3D(Basis(Vector3.UP, yaw), p))
		elif lists[&"tree_elm"].size() < 38 and h % 3 == 0:
			var p = validate_spot.call(lp, 1.6)
			if p != null:
				var sc := rng.randf_range(0.74, 1.22)
				var b := Basis(Vector3.UP, rng.randf() * TAU)
				b = b.rotated(Vector3.RIGHT, rng.randf_range(-0.038, 0.038))
				b = b.rotated(Vector3.FORWARD, rng.randf_range(-0.038, 0.038))
				lists[&"tree_elm"].append(Transform3D(b.scaled(Vector3.ONE * sc), p))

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
