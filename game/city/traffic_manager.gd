class_name TrafficManager
extends Node3D
## Living NYC road traffic, curb-parked vehicles, and bike-lane cyclists.
## Driven directly by RoadGraph (lanes kind 0=drive, 1=bike, 2=park) and TrafficSignals.

signal vehicle_passed(world_pos: Vector3, speed_mps: float)

const MAX_MOVING := 32
const MAX_PARKED := 26
const MAX_CYCLISTS := 7
const SPAWN_RADIUS := 185.0
const DESPAWN_RADIUS := 230.0
const PASS_SOUND_DIST := 9.0

const SEDAN_PAINTS: Array[Color] = [
	Color(0.76, 0.78, 0.80), # silver
	Color(0.16, 0.18, 0.21), # charcoal
	Color(0.12, 0.20, 0.34), # midnight navy
	Color(0.42, 0.12, 0.14), # burgundy
	Color(0.86, 0.85, 0.82), # pearl white
	Color(0.16, 0.26, 0.22), # slate green
]

const SUV_PAINTS: Array[Color] = [
	Color(0.15, 0.17, 0.19),
	Color(0.72, 0.74, 0.77),
	Color(0.24, 0.27, 0.32),
	Color(0.85, 0.84, 0.80),
	Color(0.28, 0.16, 0.14),
]

var bike: Bike
var signals: TrafficSignals

var _rg: RoadGraph
var _scenes := {}
var _bike_mesh: Mesh
var _paint_mats := {}
var _shared_head_mat: StandardMaterial3D
var _shared_tail_mat: StandardMaterial3D
var _shared_taxi_mat: StandardMaterial3D
var _shared_marquee_mat: StandardMaterial3D

var _drive_lanes: Array[Dictionary] = []
var _bike_lanes: Array[Dictionary] = []
var _park_spots: Array[Dictionary] = []
var _node_out_lanes := {}  # node_id -> Array[int] (indices into _drive_lanes)

var _moving: Array[Dictionary] = []
var _parked: Array[Dictionary] = []
var _cyclists: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()
var _repop_timer := 0.0
var _last_center := Vector3(1e9, 0.0, 1e9)
var _last_night := -1.0
var _pass_cooldown := 0.0


func _ready() -> void:
	_rng.seed = 20260401
	_load_assets()


func setup(road_graph: RoadGraph, sig: TrafficSignals, player_bike: Bike) -> void:
	_rg = road_graph
	signals = sig
	bike = player_bike
	_build_lane_cache()
	if bike:
		populate_around(bike.global_position, true)


func _load_assets() -> void:
	for id: String in ["veh_taxi", "veh_sedan", "veh_suv", "veh_van", "veh_bus"]:
		var path := "res://assets/models/traffic/%s.glb" % id
		if ResourceLoader.exists(path):
			_scenes[id] = ResourceLoader.load(path)
	var bpath := "res://assets/models/bikes/bike_city_lod1.glb"
	if ResourceLoader.exists(bpath):
		_bike_mesh = null
		_scenes["bike_ai"] = ResourceLoader.load(bpath)
	# Pre-cache realistic metallic clearcoat car paint materials
	_paint_mats["sedan"] = []
	for col: Color in SEDAN_PAINTS:
		_paint_mats["sedan"].append(_make_car_paint(col))
	_paint_mats["suv"] = []
	for col: Color in SUV_PAINTS:
		_paint_mats["suv"].append(_make_car_paint(col))
	_paint_mats["van"] = [
		_make_car_paint(Color(0.86, 0.87, 0.88), 0.18, 0.34),
		_make_car_paint(Color(0.22, 0.25, 0.30), 0.30, 0.32),
		_make_car_paint(Color(0.16, 0.28, 0.48), 0.26, 0.34),
	]
	_shared_head_mat = _make_emissive_mat(Color(0.98, 0.96, 0.86), Color(1.0, 0.96, 0.82), 0.25)
	_shared_tail_mat = _make_emissive_mat(Color(0.85, 0.08, 0.06), Color(1.0, 0.12, 0.08), 0.30)
	_shared_taxi_mat = _make_emissive_mat(Color(0.96, 0.92, 0.68), Color(1.0, 0.90, 0.56), 0.35)
	_shared_marquee_mat = _make_emissive_mat(Color(0.96, 0.68, 0.14), Color(1.0, 0.68, 0.12), 0.45)


func _make_emissive_mat(base: Color, emit: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = base
	m.roughness = 0.18
	m.emission_enabled = true
	m.emission = emit
	m.emission_energy_multiplier = energy
	return m


func _make_car_paint(col: Color, metallic := 0.72, roughness := 0.22) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = metallic
	m.roughness = roughness
	m.clearcoat_enabled = true
	m.clearcoat = 0.8
	m.clearcoat_roughness = 0.08
	return m


func _find_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.get_children():
		var f := _find_mesh(c)
		if f:
			return f
	return null


func _build_lane_cache() -> void:
	_drive_lanes.clear()
	_bike_lanes.clear()
	_park_spots.clear()
	_node_out_lanes.clear()
	if _rg == null or not _rg.loaded or _rg.lanes.is_empty():
		return

	var ec := _rg.edge_count()
	for e in ec:
		var b := e * 13
		var cls := _rg.edges_i[b + 6]
		var elevated := _rg.edges_i[b + 11]
		if elevated != 0 or cls > 6:
			continue
		var node_a := _rg.edges_i[b]
		var node_b := _rg.edges_i[b + 1]
		var pt_off := _rg.edges_i[b + 2]
		var pt_len := _rg.edges_i[b + 3]
		var ln_off := _rg.edges_i[b + 4]
		var ln_len := _rg.edges_i[b + 5]
		var speed_mph := maxf(float(_rg.edges_i[b + 12]), 18.0)
		var road_len := _rg.edges_f[e * 4 + 1]
		if pt_len < 2 or road_len < 8.0:
			continue

		var base_pts := PackedVector3Array()
		for k in pt_len:
			base_pts.append(_rg.points[pt_off + k])

		for li in ln_len:
			var lb := (ln_off + li) * 4
			var off := _rg.lanes[lb]
			var lw := _rg.lanes[lb + 1]
			var dir_sgn := _rg.lanes[lb + 2]
			var kind := int(_rg.lanes[lb + 3] + 0.5)

			var lpts := _offset_polyline(base_pts, off)
			var start_node := node_a
			var end_node := node_b
			if dir_sgn < 0.0:
				lpts.reverse()
				start_node = node_b
				end_node = node_a

			var cum := PackedFloat32Array([0.0])
			var total := 0.0
			for k in range(1, lpts.size()):
				total += lpts[k].distance_to(lpts[k - 1])
				cum.append(total)
			if total < 8.0:
				continue

			var mid := lpts[lpts.size() / 2]
			var world_n := get_node_or_null("/root/World")
			if world_n and world_n.has_method("has_chunk_at") and not bool(world_n.call("has_chunk_at", mid)):
				continue

			if kind == 0 and cls <= 4 and lw >= 2.2:
				var idx := _drive_lanes.size()
				_drive_lanes.append({
					"edge": e,
					"cls": cls,
					"start_node": start_node,
					"end_node": end_node,
					"pts": lpts,
					"cum": cum,
					"len": total,
					"speed_mps": minf(speed_mph * 0.447, 13.0),
					"mid": mid,
				})
				if not _node_out_lanes.has(start_node):
					_node_out_lanes[start_node] = [] as Array[int]
				(_node_out_lanes[start_node] as Array[int]).append(idx)
			elif kind == 1 or cls == 6:
				_bike_lanes.append({
					"pts": lpts,
					"cum": cum,
					"len": total,
					"mid": mid,
				})
			elif kind == 2 and cls <= 3 and total >= 16.0:
				# Curb parking spots spaced naturally, skipping 6.5 m near intersections
				var s := 7.0
				while s < total - 7.0:
					var samp := _sample_lane(lpts, cum, s)
					_park_spots.append({
						"pos": samp.pos,
						"dir": samp.dir,
						"edge": e,
					})
					s += _rng.randf_range(7.2, 11.5)


func _offset_polyline(pts: PackedVector3Array, off: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n := pts.size()
	for i in n:
		var t := Vector3.ZERO
		if i == 0:
			t = pts[1] - pts[0]
		elif i == n - 1:
			t = pts[n - 1] - pts[n - 2]
		else:
			t = pts[i + 1] - pts[i - 1]
		t.y = 0.0
		if t.length_squared() < 1e-6:
			t = Vector3.FORWARD
		else:
			t = t.normalized()
		# Right-hand perpendicular in Godot Y-up (north (0,0,-1) -> east (1,0,0))
		var right := Vector3(-t.z, 0.0, t.x)
		out.append(pts[i] + right * off)
	return out


static func _sample_lane(pts: PackedVector3Array, cum: PackedFloat32Array, s: float) -> Dictionary:
	var total := cum[cum.size() - 1]
	var cs := clampf(s, 0.0, total)
	for i in range(1, pts.size()):
		if cs <= cum[i] or i == pts.size() - 1:
			var seg := maxf(cum[i] - cum[i - 1], 1e-4)
			var u := clampf((cs - cum[i - 1]) / seg, 0.0, 1.0)
			var d := (pts[i] - pts[i - 1]) * Vector3(1, 0, 1)
			d = d.normalized() if d.length_squared() > 1e-6 else Vector3.FORWARD
			return {"pos": pts[i - 1].lerp(pts[i], u), "dir": d}
	return {"pos": pts[0], "dir": Vector3.FORWARD}


func _density_scale() -> float:
	var night_v := Weather.night
	var wet_v := Weather.wetness
	var time_f := lerpf(1.0, 0.48, night_v)
	var wet_f := lerpf(1.0, 0.76, wet_v)
	return time_f * wet_f


func populate_around(center: Vector3, force := false) -> void:
	if _drive_lanes.is_empty():
		return
	if not force and center.distance_to(_last_center) < 18.0:
		return
	_last_center = center

	var scale := _density_scale()
	var target_moving := clampi(int(roundf(MAX_MOVING * scale)), 10, MAX_MOVING)
	var target_parked := clampi(int(roundf(MAX_PARKED * lerpf(1.0, 0.85, Weather.night))), 10, MAX_PARKED)
	var target_cyclists := clampi(int(roundf(MAX_CYCLISTS * lerpf(1.0, 0.25, maxf(Weather.night, Weather.wetness)))), 1, MAX_CYCLISTS)

	# Despawn distant moving cars (and any too close on spawn/teleport)
	for i in range(_moving.size() - 1, -1, -1):
		var v: Dictionary = _moving[i]
		var dist := (v.node as Node3D).global_position.distance_to(center)
		if dist > DESPAWN_RADIUS or (force and dist < 18.0):
			(v.node as Node3D).queue_free()
			_moving.remove_at(i)

	# Gather candidate driving lanes near player
	var near_drive: Array[int] = []
	for i in _drive_lanes.size():
		if _drive_lanes[i].mid.distance_to(center) < SPAWN_RADIUS:
			near_drive.append(i)
	if not near_drive.is_empty():
		var tries := 0
		while _moving.size() < target_moving and tries < 90:
			tries += 1
			var li: int = near_drive[_rng.randi_range(0, near_drive.size() - 1)]
			var lane: Dictionary = _drive_lanes[li]
			var s := _rng.randf_range(2.0, maxf(2.5, lane.len - 6.0))
			var samp := _sample_lane(lane.pts, lane.cum, s)
			if _too_close_to_any(samp.pos, 10.5, center):
				continue
			_spawn_moving_vehicle(li, s, samp.pos, samp.dir)

	# Parked cars (refresh only when player moved significantly or forced)
	for i in range(_parked.size() - 1, -1, -1):
		var pdist := (_parked[i].node as Node3D).global_position.distance_to(center)
		if pdist > DESPAWN_RADIUS or (force and pdist < 10.0):
			(_parked[i].node as Node3D).queue_free()
			_parked.remove_at(i)
	if _parked.size() < target_parked and not _park_spots.is_empty():
		var near_p: Array[Dictionary] = []
		for sp: Dictionary in _park_spots:
			if sp.pos.distance_to(center) < SPAWN_RADIUS:
				near_p.append(sp)
		var ptries := 0
		while _parked.size() < target_parked and ptries < 90 and not near_p.is_empty():
			ptries += 1
			var sp: Dictionary = near_p[_rng.randi_range(0, near_p.size() - 1)]
			if sp.pos.distance_to(center) < 6.0:
				continue
			if _too_close_to_parked(sp.pos, 6.2):
				continue
			_spawn_parked_vehicle(sp.pos, sp.dir)

	# Other cyclists on bike lanes
	for i in range(_cyclists.size() - 1, -1, -1):
		if (_cyclists[i].node as Node3D).global_position.distance_to(center) > DESPAWN_RADIUS:
			(_cyclists[i].node as Node3D).queue_free()
			_cyclists.remove_at(i)
	if _cyclists.size() < target_cyclists and not _bike_lanes.is_empty():
		var near_b: Array[int] = []
		for i in _bike_lanes.size():
			if _bike_lanes[i].mid.distance_to(center) < SPAWN_RADIUS:
				near_b.append(i)
		var btries := 0
		while _cyclists.size() < target_cyclists and btries < 30 and not near_b.is_empty():
			btries += 1
			var bi: int = near_b[_rng.randi_range(0, near_b.size() - 1)]
			var bl: Dictionary = _bike_lanes[bi]
			var s := _rng.randf_range(0.0, maxf(1.0, bl.len - 2.0))
			_spawn_cyclist(bi, s)


func _too_close_to_any(pos: Vector3, min_d: float, player_pos: Vector3) -> bool:
	if pos.distance_to(player_pos) < 16.0:
		return true
	var d2 := min_d * min_d
	for v: Dictionary in _moving:
		if (v.node as Node3D).global_position.distance_squared_to(pos) < d2:
			return true
	return false


func _too_close_to_parked(pos: Vector3, min_d: float) -> bool:
	var d2 := min_d * min_d
	for p: Dictionary in _parked:
		if (p.node as Node3D).global_position.distance_squared_to(pos) < d2:
			return true
	return false


func _pick_vehicle_kind(allow_bus := true) -> String:
	var r := _rng.randf()
	if r < 0.38:
		return "veh_taxi"
	if r < 0.64:
		return "veh_sedan"
	if r < 0.80:
		return "veh_suv"
	if r < 0.92 or not allow_bus:
		return "veh_van"
	return "veh_bus"


func _instantiate_vehicle(kind: String, add_col := true) -> Node3D:
	var packed := _scenes.get(kind) as PackedScene
	if packed == null:
		return null
	var root := Node3D.new()
	var vis := packed.instantiate() as Node3D
	root.add_child(vis)

	var mi := _find_mesh(vis)
	if mi and mi.mesh:
		if kind == "veh_sedan" or kind == "veh_suv" or kind == "veh_van":
			var key := kind.trim_prefix("veh_")
			var pal: Array = _paint_mats.get(key, [])
			if not pal.is_empty():
				mi.set_surface_override_material(0, pal[_rng.randi_range(0, pal.size() - 1)])
		# Assign shared headlight/taillight/sign materials (zero per-vehicle duplication)
		for si in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(si)
			if mat is BaseMaterial3D:
				var mn := String(mat.resource_name).to_lower()
				if mn.contains("headlight"):
					mi.set_surface_override_material(si, _shared_head_mat)
				elif mn.contains("taxisign"):
					mi.set_surface_override_material(si, _shared_taxi_mat)
				elif mn.contains("marquee"):
					mi.set_surface_override_material(si, _shared_marquee_mat)
				elif mn.contains("taillight"):
					mi.set_surface_override_material(si, _shared_tail_mat)

	if add_col:
		var body := StaticBody3D.new()
		body.collision_layer = 2
		body.collision_mask = 0
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		match kind:
			"veh_bus":
				box.size = Vector3(2.55, 2.8, 11.6)
				col.position = Vector3(0.0, 1.45, 0.0)
			"veh_van":
				box.size = Vector3(2.05, 2.15, 5.1)
				col.position = Vector3(0.0, 1.15, 0.0)
			"veh_suv":
				box.size = Vector3(1.98, 1.65, 4.7)
				col.position = Vector3(0.0, 0.90, 0.0)
			_:
				box.size = Vector3(1.88, 1.38, 4.6)
				col.position = Vector3(0.0, 0.78, 0.0)
		col.shape = box
		body.add_child(col)
		root.add_child(body)
	return root


func _spawn_moving_vehicle(lane_idx: int, s: float, pos: Vector3, dir: Vector3) -> void:
	var lane: Dictionary = _drive_lanes[lane_idx]
	var kind := _pick_vehicle_kind(lane.cls <= 1 and lane.len > 28.0)
	var node := _instantiate_vehicle(kind, true)
	if node == null:
		return
	node.position = pos
	node.rotation = Vector3(0.0, atan2(dir.x, dir.z), 0.0)
	add_child(node)
	var half_len := 5.9 if kind == "veh_bus" else (2.6 if kind == "veh_van" else 2.35)
	_moving.append({
		"node": node,
		"kind": kind,
		"lane": lane_idx,
		"s": s,
		"speed": lane.speed_mps * _rng.randf_range(0.75, 1.05),
		"max_speed": lane.speed_mps * _rng.randf_range(0.80, 1.12),
		"half_len": half_len,
		"dir": dir,
		"pass_fired": false,
	})


func _spawn_parked_vehicle(pos: Vector3, dir: Vector3) -> void:
	var kind := _pick_vehicle_kind(false)
	if kind == "veh_taxi" and _rng.randf() < 0.65:
		kind = "veh_sedan"
	var node := _instantiate_vehicle(kind, true)
	if node == null:
		return
	for mi: Node in node.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.position = pos
	node.rotation = Vector3(0.0, atan2(dir.x, dir.z), 0.0)
	add_child(node)
	_parked.append({"node": node})


func _spawn_cyclist(lane_idx: int, s: float) -> void:
	var bscene := _scenes.get("bike_ai") as PackedScene
	if bscene == null:
		return
	var bl: Dictionary = _bike_lanes[lane_idx]
	var samp := _sample_lane(bl.pts, bl.cum, s)
	var root := Node3D.new()
	var bnode := bscene.instantiate() as Node3D
	# bike_city_lod1 faces -Z in local space; rotate 180 deg so front aligns with +Z
	bnode.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	for mi: Node in bnode.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(bnode)
	# Simplified seated rider silhouette on commuter bike
	var jacket := StandardMaterial3D.new()
	jacket.albedo_color = SEDAN_PAINTS[_rng.randi_range(0, SEDAN_PAINTS.size() - 1)].lightened(0.22)
	jacket.roughness = 0.82
	var torso := MeshInstance3D.new()
	var tbox := CapsuleMesh.new()
	tbox.radius = 0.145
	tbox.height = 0.54
	tbox.material = jacket
	torso.mesh = tbox
	torso.position = Vector3(0.0, 1.24, -0.06)
	torso.rotation_degrees = Vector3(26.0, 0.0, 0.0)
	torso.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(torso)
	var head := MeshInstance3D.new()
	var hs := SphereMesh.new()
	hs.radius = 0.115
	hs.height = 0.23
	var hm := StandardMaterial3D.new()
	hm.albedo_color = Color(0.18, 0.34, 0.52) if _rng.randf() < 0.5 else Color(0.76, 0.22, 0.16)
	hm.roughness = 0.45
	hs.material = hm
	head.mesh = hs
	head.position = Vector3(0.0, 1.58, 0.10)
	head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(head)

	root.position = samp.pos
	root.rotation = Vector3(0.0, atan2(samp.dir.x, samp.dir.z), 0.0)
	add_child(root)
	_cyclists.append({
		"node": root,
		"lane": lane_idx,
		"s": s,
		"speed": _rng.randf_range(3.8, 6.2),
		"dir": samp.dir,
	})


func prepopulate(center: Vector3) -> void:
	populate_around(center, true)


func _process(delta: float) -> void:
	if bike == null or not is_instance_valid(bike):
		return
	var ppos := bike.global_position
	_repop_timer += delta
	if _repop_timer > 1.2:
		_repop_timer = 0.0
		populate_around(ppos, false)

	_pass_cooldown = maxf(0.0, _pass_cooldown - delta)

	# Update shared headlight/taillight emissive scaling when night factor shifts
	if absf(Weather.night - _last_night) > 0.04:
		_last_night = Weather.night
		if _shared_head_mat:
			_shared_head_mat.emission_energy_multiplier = lerpf(0.25, 2.2, _last_night)
		if _shared_tail_mat:
			_shared_tail_mat.emission_energy_multiplier = lerpf(0.30, 1.9, _last_night)
		if _shared_taxi_mat:
			_shared_taxi_mat.emission_energy_multiplier = lerpf(0.35, 1.6, _last_night)
		if _shared_marquee_mat:
			_shared_marquee_mat.emission_energy_multiplier = lerpf(0.45, 1.8, _last_night)

	# Advance moving vehicles
	for i in _moving.size():
		var v: Dictionary = _moving[i]
		var node := v.node as Node3D
		var lane: Dictionary = _drive_lanes[v.lane]
		var cur_pos := node.position
		var dir: Vector3 = v.dir
		var want_speed: float = float(v.max_speed)
		var v_half: float = float(v.half_len)

		# 1. Obey TrafficSignals near the end of this lane
		var dist_to_end: float = float(lane.len) - float(v.s)
		if signals and dist_to_end < 16.0 and dist_to_end > 2.2:
			var light := signals.state_for(int(lane.end_node), dir)
			if light != TrafficSignals.Light.GREEN:
				want_speed = minf(want_speed, maxf(0.0, (dist_to_end - (v_half + 2.8)) * 1.1))

		# 2. Safe following gap behind ahead vehicles
		for j in _moving.size():
			if i == j:
				continue
			var o: Dictionary = _moving[j]
			var to_o := (o.node as Node3D).position - cur_pos
			var d := to_o.length()
			if d > 24.0:
				continue
			var fwd := to_o.dot(dir)
			if fwd <= 0.0:
				continue
			var lat := absf(to_o.dot(Vector3(-dir.z, 0.0, dir.x)))
			if lat < 2.2:
				var gap: float = fwd - (v_half + float(o.half_len))
				if gap < 3.2:
					want_speed = 0.0
				elif gap < 11.0:
					want_speed = minf(want_speed, float(o.speed) * clampf((gap - 3.2) / 7.8, 0.0, 1.0))

		# 3. Yield / brake for player cyclist ahead in lane
		var to_p := ppos - cur_pos
		var pfwd := to_p.dot(dir)
		if pfwd > 0.0 and pfwd < 14.0:
			var plat := absf(to_p.dot(Vector3(-dir.z, 0.0, dir.x)))
			if plat < 2.1:
				var pgap: float = pfwd - v_half
				if pgap < 3.0:
					want_speed = 0.0
				elif pgap < 10.0:
					want_speed = minf(want_speed, clampf((pgap - 3.0) / 7.0, 0.0, 1.0) * float(v.max_speed))

		var cur_speed: float = float(v.speed)
		var accel: float = 4.2 if want_speed > cur_speed else 7.8
		v.speed = move_toward(cur_speed, want_speed, accel * delta)
		v.s = float(v.s) + float(v.speed) * delta

		if float(v.s) >= float(lane.len) - 0.5:
			var outs: Array = _node_out_lanes.get(lane.end_node, [])
			var next_li := -1
			if not outs.is_empty():
				next_li = outs[_rng.randi_range(0, outs.size() - 1)]
			if next_li >= 0:
				v.lane = next_li
				v.s = 0.5
				v.pass_fired = false
				lane = _drive_lanes[next_li]
			else:
				v.s = 0.5
				v.pass_fired = false

		var samp := _sample_lane(lane.pts, lane.cum, v.s)
		node.position = samp.pos
		var target_yaw := atan2(samp.dir.x, samp.dir.z)
		node.rotation.y = lerp_angle(node.rotation.y, target_yaw, minf(1.0, delta * 8.0))
		v.dir = samp.dir

		# Emit passing vehicle audio hook for CityAudio
		var pdist := cur_pos.distance_to(ppos)
		if pdist < PASS_SOUND_DIST and v.speed > 4.0 and not v.pass_fired and _pass_cooldown <= 0.0:
			v.pass_fired = true
			_pass_cooldown = 1.6
			vehicle_passed.emit(cur_pos, v.speed)

	# Advance cyclists on bike lanes
	for c: Dictionary in _cyclists:
		var bl: Dictionary = _bike_lanes[c.lane]
		c.s = fposmod(c.s + c.speed * delta, bl.len)
		var samp := _sample_lane(bl.pts, bl.cum, c.s)
		var cn := c.node as Node3D
		cn.position = samp.pos
		cn.rotation.y = lerp_angle(cn.rotation.y, atan2(samp.dir.x, samp.dir.z), minf(1.0, delta * 7.0))
		c.dir = samp.dir
