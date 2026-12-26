class_name PedestrianManager
extends Node3D
## Living articulated NYC pedestrians & Central Park joggers walking along RoadGraph walk_edges.
## Uses pooled ped_adult.glb instances with varied heights, coats/shirts, skin/hair/shoe palettes,
## smooth limb swing animation, crosswalk signal pausing, and gentle player avoidance.

const MAX_PEDS := 64
const SPAWN_RADIUS := 145.0
const DESPAWN_RADIUS := 190.0

const JACKET_COLORS: Array[Color] = [
	Color(0.14, 0.22, 0.36), # navy coat
	Color(0.68, 0.56, 0.40), # camel trench
	Color(0.24, 0.30, 0.20), # olive parka
	Color(0.48, 0.16, 0.18), # burgundy knit
	Color(0.18, 0.19, 0.21), # charcoal blazer
	Color(0.24, 0.38, 0.54), # denim jacket
	Color(0.72, 0.54, 0.18), # mustard hoodie
	Color(0.14, 0.28, 0.24), # forest shell
	Color(0.80, 0.78, 0.72), # cream sweater
	Color(0.32, 0.36, 0.40), # slate windbreaker
]

const PANTS_COLORS: Array[Color] = [
	Color(0.14, 0.20, 0.32), # indigo jeans
	Color(0.10, 0.10, 0.12), # black slacks
	Color(0.56, 0.48, 0.36), # khaki chinos
	Color(0.28, 0.29, 0.32), # grey wool
	Color(0.20, 0.24, 0.18), # olive cargo
	Color(0.20, 0.26, 0.34), # washed denim
]

const SKIN_COLORS: Array[Color] = [
	Color(0.88, 0.74, 0.64),
	Color(0.80, 0.63, 0.50),
	Color(0.68, 0.50, 0.38),
	Color(0.50, 0.35, 0.25),
	Color(0.34, 0.23, 0.17),
]

const HAIR_COLORS: Array[Color] = [
	Color(0.08, 0.07, 0.06),
	Color(0.20, 0.13, 0.08),
	Color(0.36, 0.22, 0.12),
	Color(0.64, 0.52, 0.34),
	Color(0.42, 0.18, 0.10),
	Color(0.52, 0.52, 0.54),
]

const SHOE_COLORS: Array[Color] = [
	Color(0.14, 0.14, 0.15),
	Color(0.32, 0.22, 0.14),
	Color(0.76, 0.76, 0.74),
	Color(0.24, 0.26, 0.32),
]

var bike: Bike
var signals: TrafficSignals

var _rg: RoadGraph
var _ped_scene: PackedScene
var _walk_paths: Array[Dictionary] = []
var _peds: Array[Dictionary] = []

var _mat_jackets: Array[StandardMaterial3D] = []
var _mat_pants: Array[StandardMaterial3D] = []
var _mat_skins: Array[StandardMaterial3D] = []
var _mat_hairs: Array[StandardMaterial3D] = []
var _mat_shoes: Array[StandardMaterial3D] = []

var _rng := RandomNumberGenerator.new()
var _repop_timer := 0.0
var _last_center := Vector3(1e9, 0.0, 1e9)


func _ready() -> void:
	_rng.seed = 20260402
	var path := "res://assets/models/traffic/ped_adult.glb"
	if ResourceLoader.exists(path):
		_ped_scene = ResourceLoader.load(path) as PackedScene
	for c: Color in JACKET_COLORS:
		_mat_jackets.append(_mk(c, 0.82))
	for c: Color in PANTS_COLORS:
		_mat_pants.append(_mk(c, 0.86))
	for c: Color in SKIN_COLORS:
		_mat_skins.append(_mk(c, 0.64))
	for c: Color in HAIR_COLORS:
		_mat_hairs.append(_mk(c, 0.74))
	for c: Color in SHOE_COLORS:
		_mat_shoes.append(_mk(c, 0.68))


func _mk(col: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	return m


func setup(road_graph: RoadGraph, sig: TrafficSignals, player_bike: Bike) -> void:
	_rg = road_graph
	signals = sig
	bike = player_bike
	_build_walk_cache()
	if bike:
		populate_around(bike.global_position, true)


func _build_walk_cache() -> void:
	_walk_paths.clear()
	if _rg == null or not _rg.loaded or _rg.walk_edges.is_empty():
		return
	var ec := _rg.walk_edge_count()
	for e in ec:
		var b := e * 5
		var p_off := _rg.walk_edges[b + 2]
		var p_len := _rg.walk_edges[b + 3]
		var cls := _rg.walk_edges[b + 4]
		if p_len < 2 or cls == 12: # skip steps
			continue
		var pts := PackedVector3Array()
		var cum := PackedFloat32Array([0.0])
		var total := 0.0
		for k in p_len:
			var pt := _rg.walk_points[p_off + k]
			pts.append(pt)
			if k > 0:
				total += pt.distance_to(pts[k - 1])
				cum.append(total)
		if total < 4.0:
			continue
		var mid := pts[pts.size() / 2]
		var world_n := get_node_or_null("/root/World")
		if world_n and world_n.has_method("has_chunk_at") and not bool(world_n.call("has_chunk_at", mid)):
			continue
		_walk_paths.append({
			"pts": pts,
			"cum": cum,
			"len": total,
			"cls": cls,
			"mid": mid,
		})


func active_count() -> int:
	return _peds.size()


func populate_around(center: Vector3, force := false) -> void:
	if _ped_scene == null or _walk_paths.is_empty():
		return
	if not force and center.distance_to(_last_center) < 16.0:
		return
	_last_center = center

	var scale := lerpf(1.0, 0.36, Weather.night) * lerpf(1.0, 0.55, Weather.wetness)
	var target := clampi(int(roundf(MAX_PEDS * scale)), 14, MAX_PEDS)

	for i in range(_peds.size() - 1, -1, -1):
		if (_peds[i].root as Node3D).global_position.distance_to(center) > DESPAWN_RADIUS:
			(_peds[i].root as Node3D).queue_free()
			_peds.remove_at(i)

	var near: Array[int] = []
	for i in _walk_paths.size():
		if _walk_paths[i].mid.distance_to(center) < SPAWN_RADIUS:
			near.append(i)
	if near.is_empty():
		return

	var tries := 0
	while _peds.size() < target and tries < 100:
		tries += 1
		var wi: int = near[_rng.randi_range(0, near.size() - 1)]
		var wp: Dictionary = _walk_paths[wi]
		var s := _rng.randf_range(0.5, maxf(1.0, wp.len - 0.5))
		var samp := TrafficManager._sample_lane(wp.pts, wp.cum, s)
		if samp.pos.distance_to(center) < 5.0:
			continue
		_spawn_ped(wi, s, wp.cls)


func _spawn_ped(wi: int, s: float, cls: int) -> void:
	var wp: Dictionary = _walk_paths[wi]
	var samp := TrafficManager._sample_lane(wp.pts, wp.cum, s)
	var root := _ped_scene.instantiate() as Node3D
	var hips := root.get_node_or_null("Hips") as Node3D
	var arm_l := root.find_child("ArmL", true, false) as MeshInstance3D
	var arm_r := root.find_child("ArmR", true, false) as MeshInstance3D
	var leg_l := root.find_child("LegL", true, false) as MeshInstance3D
	var leg_r := root.find_child("LegR", true, false) as MeshInstance3D
	var torso := root.find_child("Torso", true, false) as MeshInstance3D
	var head := root.find_child("Head", true, false) as MeshInstance3D

	var jmat := _mat_jackets[_rng.randi_range(0, _mat_jackets.size() - 1)]
	var pmat := _mat_pants[_rng.randi_range(0, _mat_pants.size() - 1)]
	var smat := _mat_skins[_rng.randi_range(0, _mat_skins.size() - 1)]
	var hmat := _mat_hairs[_rng.randi_range(0, _mat_hairs.size() - 1)]
	var shmat := _mat_shoes[_rng.randi_range(0, _mat_shoes.size() - 1)]

	for m: MeshInstance3D in [torso, arm_l, arm_r, leg_l, leg_r, head]:
		if m == null or m.mesh == null:
			continue
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for si in m.mesh.get_surface_count():
			var orig := m.mesh.surface_get_material(si)
			if orig == null:
				continue
			var nm := String(orig.resource_name)
			if nm.contains("Jacket"):
				m.set_surface_override_material(si, jmat)
			elif nm.contains("Pants"):
				m.set_surface_override_material(si, pmat)
			elif nm.contains("Skin"):
				m.set_surface_override_material(si, smat)
			elif nm.contains("Hair"):
				m.set_surface_override_material(si, hmat)
			elif nm.contains("Shoe"):
				m.set_surface_override_material(si, shmat)

	var h_scale := _rng.randf_range(0.90, 1.07)
	var w_scale := _rng.randf_range(0.92, 1.06)
	root.scale = Vector3(w_scale, h_scale, w_scale)

	var jogger := (cls == 7 and _rng.randf() < 0.28)
	var idle := (cls == 7 or cls == 9) and (not jogger) and (_rng.randf() < 0.14)
	var dir_sgn := 1.0 if _rng.randf() < 0.5 else -1.0
	var lat_off := _rng.randf_range(-0.65, 0.65)
	var speed := 0.0 if idle else (_rng.randf_range(2.6, 3.3) if jogger else _rng.randf_range(1.15, 1.55))

	var right := Vector3(-samp.dir.z, 0.0, samp.dir.x)
	root.position = samp.pos + right * lat_off
	var face_d: Vector3 = samp.dir * dir_sgn
	root.rotation = Vector3(0.0, atan2(face_d.x, face_d.z), 0.0)
	add_child(root)

	_peds.append({
		"root": root,
		"hips": hips,
		"arm_l": arm_l,
		"arm_r": arm_r,
		"leg_l": leg_l,
		"leg_r": leg_r,
		"torso": torso,
		"wi": wi,
		"s": s,
		"dir_sgn": dir_sgn,
		"lat": lat_off,
		"speed": speed,
		"jogger": jogger,
		"idle": idle,
		"phase": _rng.randf() * TAU,
	})


func prepopulate(center: Vector3) -> void:
	populate_around(center, true)


func _process(delta: float) -> void:
	if bike == null or not is_instance_valid(bike):
		return
	var ppos := bike.global_position
	_repop_timer += delta
	if _repop_timer > 1.5:
		_repop_timer = 0.0
		populate_around(ppos, false)

	for p: Dictionary in _peds:
		var root := p.root as Node3D
		var wp: Dictionary = _walk_paths[p.wi]
		var spd: float = p.speed
		var waiting_light := false
		if not p.idle and wp.cls == 11 and signals and _rg and _rg.loaded:
			var pts_arr: PackedVector3Array = wp.pts
			var edge_end: Vector3 = pts_arr[pts_arr.size() - 1] if float(p.dir_sgn) > 0.0 else pts_arr[0]
			var dist_end: float = (float(wp.len) - float(p.s)) if float(p.dir_sgn) > 0.0 else float(p.s)
			if dist_end < 1.8 or float(p.s) < 1.2 or float(p.s) > float(wp.len) - 1.2:
				var walk_dir: Vector3 = (pts_arr[pts_arr.size() - 1] - pts_arr[0]) * Vector3(1, 0, 1)
				if walk_dir.length_squared() > 1e-4:
					for ni in _rg.nodes.size():
						if _rg.node_signals[ni] != 0 and _rg.nodes[ni].distance_squared_to(edge_end) < 256.0:
							if not signals.ped_can_cross(ni, walk_dir.normalized()):
								waiting_light = true
							break
		if not p.idle and not waiting_light:
			p.s = float(p.s) + spd * float(p.dir_sgn) * delta
			if float(p.s) >= float(wp.len) - 0.3:
				p.s = float(wp.len) - 0.3
				p.dir_sgn = -1.0
			elif float(p.s) <= 0.3:
				p.s = 0.3
				p.dir_sgn = 1.0

		var samp := TrafficManager._sample_lane(wp.pts, wp.cum, float(p.s))
		var right := Vector3(-samp.dir.z, 0.0, samp.dir.x)
		var target_pos: Vector3 = samp.pos + right * float(p.lat)

		# Gently step aside if player rides close
		var d_bike := target_pos.distance_to(ppos)
		if d_bike < 2.6:
			var push := (target_pos - ppos) * Vector3(1, 0, 1)
			if push.length_squared() > 1e-4:
				target_pos += push.normalized() * (2.6 - d_bike) * 0.45

		root.position = target_pos
		var face_d: Vector3 = samp.dir * float(p.dir_sgn)
		root.rotation.y = lerp_angle(root.rotation.y, atan2(face_d.x, face_d.z), minf(1.0, delta * 6.0))

		# Smooth limb gait animation
		if p.idle or waiting_light:
			p.phase += delta * 1.4
			if p.hips:
				(p.hips as Node3D).position.y = 0.90 + sin(p.phase) * 0.008
			if p.arm_l: (p.arm_l as Node3D).rotation.x = 0.04 * sin(p.phase)
			if p.arm_r: (p.arm_r as Node3D).rotation.x = -0.04 * sin(p.phase)
			if p.leg_l: (p.leg_l as Node3D).rotation.x = 0.0
			if p.leg_r: (p.leg_r as Node3D).rotation.x = 0.0
		else:
			var freq := 8.8 if p.jogger else 5.2
			var amp := 0.62 if p.jogger else 0.42
			p.phase += delta * freq * (spd / (2.8 if p.jogger else 1.35))
			var sw := sin(p.phase) * amp
			if p.leg_l: (p.leg_l as Node3D).rotation.x = sw
			if p.leg_r: (p.leg_r as Node3D).rotation.x = -sw
			if p.arm_l: (p.arm_l as Node3D).rotation.x = -sw * 0.85
			if p.arm_r: (p.arm_r as Node3D).rotation.x = sw * 0.85
			if p.hips:
				(p.hips as Node3D).position.y = 0.90 + absf(sin(p.phase)) * (0.045 if p.jogger else 0.022)
				(p.hips as Node3D).rotation.x = 0.12 if p.jogger else 0.02
