class_name TestCourse
extends Node3D
## A closed riding course with a hill, cobbles, a hairpin and a plaza of obstacles.
## Stands in for the city until the map is integrated, and hosts the physics tests.

const START := Vector3(2.0, 0.3, 90.0)
const START_YAW := 0.0
const HALF_ROAD := 4.0
const KERB := 0.13
const STEP := 1.25

const PATH: Array[Vector3] = [
	Vector3(0, 0.1, 100), Vector3(0, 0.1, 0), Vector3(0, 0.1, -100), Vector3(38, 0.1, -150), Vector3(110, 2.0, -152),
	Vector3(185, 7.6, -125), Vector3(216, 9.0, -76), Vector3(196, 9.0, -36), Vector3(156, 8.0, -30),
	Vector3(140, 7.5, -17), Vector3(156, 6.9, -4), Vector3(205, 3.4, 4), Vector3(232, 0.8, 44),
	Vector3(196, 0.1, 82), Vector3(136, 0.1, 62), Vector3(84, 0.1, 96), Vector3(48, 0.1, 146), Vector3(10, 0.1, 148),
]

var curve := Curve3D.new()
var _materials := {}
var _noise: NoiseTexture2D
var _noise_normal: NoiseTexture2D
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 7
	_make_textures()
	_build_curve()
	_build_base()
	_build_road()
	_build_plaza()
	_build_scenery()


func path_length() -> float:
	return curve.get_baked_length()


func _make_textures() -> void:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.03
	noise.fractal_octaves = 5
	_noise = NoiseTexture2D.new()
	_noise.noise = noise
	_noise.seamless = true
	_noise.generate_mipmaps = true
	_noise_normal = NoiseTexture2D.new()
	_noise_normal.noise = noise
	_noise_normal.seamless = true
	_noise_normal.as_normal_map = true
	_noise_normal.bump_strength = 6.0
	_noise_normal.generate_mipmaps = true


func ground_material(kind: StringName) -> ShaderMaterial:
	if _materials.has(kind):
		return _materials[kind]
	var looks := {
		&"asphalt": [Color(0.23, 0.23, 0.24), Color(0.17, 0.17, 0.18), 1.6, {}],
		&"road": [Color(0.23, 0.23, 0.24), Color(0.17, 0.17, 0.18), 1.6, {markings = 1.0}],
		&"bike_lane": [Color(0.16, 0.34, 0.22), Color(0.13, 0.27, 0.18), 1.6, {}],
		&"concrete": [Color(0.50, 0.49, 0.46), Color(0.42, 0.41, 0.39), 1.1, {slab = 1.0}],
		&"sidewalk": [Color(0.55, 0.54, 0.51), Color(0.47, 0.46, 0.44), 1.1, {slab = 1.0}],
		&"cobble": [Color(0.38, 0.36, 0.34), Color(0.30, 0.28, 0.27), 1.2, {cobble = 1.0, relief = 1.0}],
		&"grass": [Color(0.20, 0.29, 0.10), Color(0.13, 0.20, 0.07), 0.9, {relief = 1.0}],
		&"dirt": [Color(0.42, 0.34, 0.24), Color(0.32, 0.25, 0.17), 0.8, {relief = 1.0}],
		&"metal": [Color(0.33, 0.33, 0.35), Color(0.25, 0.24, 0.24), 2.5, {roughness_dry = 0.5}],
		&"kerb": [Color(0.58, 0.57, 0.55), Color(0.50, 0.49, 0.47), 1.4, {}],
	}
	var look: Array = looks[kind]
	var material := ShaderMaterial.new()
	material.shader = preload("res://core/course/course_ground.gdshader")
	material.set_shader_parameter("base_color", look[0])
	material.set_shader_parameter("spot_color", look[1])
	material.set_shader_parameter("grain_scale", look[2])
	material.set_shader_parameter("noise_tex", _noise)
	material.set_shader_parameter("noise_normal", _noise_normal)
	for key: String in look[3]:
		material.set_shader_parameter(key, look[3][key])
	_materials[kind] = material
	return material


func _build_curve() -> void:
	var count := PATH.size()
	for i in count + 1:
		var here := PATH[i % count]
		var tangent := (PATH[(i + 1) % count] - PATH[(i - 1 + count) % count]) / 6.0
		curve.add_point(here, -tangent, tangent)
	curve.bake_interval = 0.5


func _build_base() -> void:
	_slab(Vector3(100, -0.6, 0), Vector3(700, 1.0, 700), &"grass", &"grass", 0.0)


func _road_surface(at: float) -> StringName:
	var p := curve.sample_baked(at)
	if p.x > 200.0 and p.z > -105.0 and p.z < -45.0:
		return &"cobble"
	if p.z > 55.0 and p.x > 105.0 and p.x < 190.0:
		return &"bike_lane"
	return &"road"


func _build_road() -> void:
	var length := path_length()
	var steps := int(length / STEP)
	# Cross-section bands: from offset, to offset, from height, to height, material, surface.
	var bands := [
		[-12.5, -6.6, -INF, KERB, &"grass", &"grass"],
		[-6.6, -HALF_ROAD - 0.05, KERB, KERB, &"sidewalk", &"sidewalk"],
		[-HALF_ROAD - 0.05, -HALF_ROAD, KERB, 0.0, &"kerb", &"concrete"],
		[-HALF_ROAD, HALF_ROAD, 0.0, 0.0, &"", &""],
		[HALF_ROAD, HALF_ROAD + 0.05, 0.0, KERB, &"kerb", &"concrete"],
		[HALF_ROAD + 0.05, 6.6, KERB, KERB, &"sidewalk", &"sidewalk"],
		[6.6, 12.5, KERB, -INF, &"grass", &"grass"],
	]
	var tools := {}
	for i in steps:
		var a := length * i / steps
		var b := length * (i + 1) / steps
		var fa := _frame(a)
		var fb := _frame(b)
		for band: Array in bands:
			var look: StringName = band[4] if band[4] != &"" else _road_surface(a)
			var surface: StringName = band[5] if band[5] != &"" else (&"asphalt" if look == &"road" else look)
			var key := "%s|%s|%d" % [look, surface, i / 60]
			if not tools.has(key):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				tools[key] = st
			_quad(tools[key], fa, fb, band, a, b)
	for key: String in tools:
		var st: SurfaceTool = tools[key]
		st.generate_normals()
		st.generate_tangents()
		var parts := key.split("|")
		_static_mesh(st.commit(), StringName(parts[0]), StringName(parts[1]))


func _frame(at: float) -> Transform3D:
	var here := curve.sample_baked(at, true)
	var ahead := curve.sample_baked(fmod(at + 0.4, path_length()), true)
	var direction := (ahead - here)
	direction.y = 0.0
	return Transform3D(Basis.looking_at(direction.normalized()), here)


func _quad(st: SurfaceTool, fa: Transform3D, fb: Transform3D, band: Array, a: float, b: float) -> void:
	var points: Array[Vector3] = []
	for frame: Transform3D in [fa, fb]:
		for side in 2:
			var offset: float = band[side]
			var height: float = band[2 + side]
			var point := frame.origin + frame.basis.x * offset
			point.y = frame.origin.y + height if height > -INF else -0.25
			points.append(point)
	var uv := [Vector2(band[0], a), Vector2(band[1], a), Vector2(band[0], b), Vector2(band[1], b)]
	for index: int in [0, 2, 1, 1, 2, 3]:
		st.set_uv(uv[index])
		st.add_vertex(points[index])


func _static_mesh(mesh: ArrayMesh, look: StringName, surface: StringName) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = ground_material(look)
	add_child(node)
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.set_meta(&"surface", surface)
	var shape := CollisionShape3D.new()
	shape.shape = mesh.create_trimesh_shape()
	body.add_child(shape)
	add_child(body)


## Box with its centre at `at`. Layer 1 when `solid` is 0, otherwise layer 2.
func _slab(at: Vector3, size: Vector3, look: StringName, surface: StringName, solid := 0.0, tilt := 0.0) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 2 if solid > 0.0 else 1
	body.set_meta(&"surface", surface)
	body.position = at
	body.rotation.x = tilt
	var mesh := BoxMesh.new()
	mesh.size = size
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = ground_material(look)
	body.add_child(node)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	add_child(body)
	return body


func _build_plaza() -> void:
	# Main slab, top at 0.12.
	_slab(Vector3(59, -0.18, -25), Vector3(88, 0.6, 120), &"concrete", &"concrete")
	var top := 0.12
	# Kerb heights to ride over: 5, 10 and 15 cm with square edges.
	for i in 3:
		var h := 0.05 * (i + 1)
		_slab(Vector3(24 + i * 6, top + h * 0.5 - 0.05, -10), Vector3(4, h + 0.1, 8), &"sidewalk", &"sidewalk")
	# Slab joints: 20 plates with 2 cm gaps.
	for i in 20:
		_slab(Vector3(46, top + 0.015, 10 - i * 1.5), Vector3(3, 0.03, 1.48), &"concrete", &"concrete")
	# Steel plates and a speed hump.
	_slab(Vector3(24, top + 0.01, 14), Vector3(2.4, 0.02, 1.8), &"metal", &"metal")
	_slab(Vector3(24, top + 0.01, 18), Vector3(2.4, 0.02, 1.8), &"metal", &"metal")
	for i in 6:
		var x := -0.75 + i * 0.3
		_slab(Vector3(30, top - 0.05 + 0.075 * cos(x * 1.9) * 0.9, 16 + x), Vector3(4, 0.1, 0.32), &"asphalt", &"asphalt", 0.0, 0.0)
	# Patches of loose and rough ground.
	_slab(Vector3(40, top + 0.0, -40), Vector3(8, 0.03, 18), &"cobble", &"cobble")
	_slab(Vector3(52, top + 0.0, -40), Vector3(8, 0.03, 18), &"dirt", &"dirt")
	_slab(Vector3(64, top + 0.0, -40), Vector3(8, 0.03, 18), &"grass", &"grass")
	# Ramp up to a 70 cm platform and a drop on the far side.
	_slab(Vector3(76, top + 0.32, -4.0), Vector3(5, 0.12, 6.2), &"asphalt", &"asphalt", 0.0, atan(0.7 / 6.0))
	_slab(Vector3(76, top + 0.35, -10.0), Vector3(5, 0.7, 6), &"concrete", &"concrete")
	# A narrow passage, 1.4 m wide, and a building-sized block to test the camera.
	_slab(Vector3(62.0, 1.4, 4), Vector3(0.4, 2.6, 14), &"kerb", &"concrete", 1.0)
	_slab(Vector3(63.8, 1.4, 4), Vector3(0.4, 2.6, 14), &"kerb", &"concrete", 1.0)
	_slab(Vector3(92, 6, -50), Vector3(12, 12, 24), &"kerb", &"concrete", 1.0)
	_slab(Vector3(92, 6, -18), Vector3(12, 12, 24), &"kerb", &"concrete", 1.0)
	for i in 8:
		_cone(Vector3(33.0 + (0.6 if i % 2 else -0.6), top, -52 - i * 3.6))
	for i in 5:
		_bollard(Vector3(18.5, top, -30 + i * 2.2))


func _cone(at: Vector3) -> void:
	var body := RigidBody3D.new()
	body.collision_layer = 1 << 5
	body.collision_mask = 1 | (1 << 4)
	body.mass = 1.5
	body.position = at + Vector3.UP * 0.24
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = Vector3(0, -0.18, 0)
	var shape := CollisionShape3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = 0.13
	cylinder.height = 0.46
	shape.shape = cylinder
	body.add_child(shape)
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.025
	mesh.bottom_radius = 0.13
	mesh.height = 0.46
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _plain(Color(0.85, 0.28, 0.07))
	body.add_child(node)
	add_child(body)


func _bollard(at: Vector3) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 2
	body.position = at + Vector3.UP * 0.5
	var shape := CollisionShape3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = 0.1
	cylinder.height = 1.0
	shape.shape = cylinder
	body.add_child(shape)
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.1
	mesh.bottom_radius = 0.1
	mesh.height = 1.0
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _plain(Color(0.12, 0.14, 0.13))
	body.add_child(node)
	add_child(body)


func _plain(color: Color, rough := 0.8) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = rough
	return material


func _build_scenery() -> void:
	var trunks: Array[Transform3D] = []
	var crowns: Array[Transform3D] = []
	var posts: Array[Transform3D] = []
	var length := path_length()
	var at := 6.0
	while at < length:
		var frame := _frame(at)
		var side := 1.0 if int(at / 14.0) % 2 == 0 else -1.0
		var spot := frame.origin + frame.basis.x * side * _rng.randf_range(9.0, 10.5)
		spot.y = frame.origin.y * 0.45 - 0.1
		if not _near_plaza(spot):
			var size := _rng.randf_range(0.85, 1.25)
			trunks.append(Transform3D(Basis().scaled(Vector3(size, size, size)), spot + Vector3.UP * 2.0 * size))
			for i in 5:
				var offset := Vector3(_rng.randf_range(-1.2, 1.2), _rng.randf_range(3.8, 6.2), _rng.randf_range(-1.2, 1.2)) * size
				crowns.append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * size * _rng.randf_range(1.0, 1.6)), spot + offset))
			var blocker := StaticBody3D.new()
			blocker.collision_layer = 2
			blocker.position = spot + Vector3.UP * 2.0
			var shape := CollisionShape3D.new()
			var cylinder := CylinderShape3D.new()
			cylinder.radius = 0.2 * size
			cylinder.height = 4.0
			shape.shape = cylinder
			blocker.add_child(shape)
			add_child(blocker)
		var post := frame.origin + frame.basis.x * -side * 6.2
		posts.append(Transform3D(frame.basis, post + Vector3.UP * 2.6))
		at += 14.0
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.12
	trunk.bottom_radius = 0.2
	trunk.height = 4.2
	var crown := SphereMesh.new()
	crown.radius = 1.3
	crown.height = 2.2
	crown.radial_segments = 14
	crown.rings = 8
	var pole := CylinderMesh.new()
	pole.top_radius = 0.045
	pole.bottom_radius = 0.07
	pole.height = 5.2
	_scatter(trunk, _plain(Color(0.23, 0.18, 0.13)), trunks)
	_scatter(crown, _plain(Color(0.17, 0.27, 0.09), 0.95), crowns)
	_scatter(pole, _plain(Color(0.08, 0.10, 0.09), 0.5), posts)


func _near_plaza(p: Vector3) -> bool:
	return p.x > 13.0 and p.x < 105.0 and p.z > -87.0 and p.z < 37.0


func _scatter(mesh: Mesh, material: Material, places: Array[Transform3D]) -> void:
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.mesh = mesh
	multi.instance_count = places.size()
	for i in places.size():
		multi.set_instance_transform(i, places[i])
	var node := MultiMeshInstance3D.new()
	node.multimesh = multi
	node.material_override = material
	add_child(node)
