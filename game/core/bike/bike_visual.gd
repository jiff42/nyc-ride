class_name BikeVisual
extends Node3D
## Visual representation of the bicycle: loads bike_city.glb (with optional LOD1/LOD2),
## interpolates pose from Bike, and drives steering, wheels, crank, level pedals,
## brake levers, bell lever, chain UV scroll, handlebar computer screen and lights.

const DEFAULT_MODEL_PATH := "res://assets/models/bikes/bike_city.glb"
const FONT_BOLD_PATH := "res://ui/fonts/NotoSansSC-Bold.otf"
const FONT_REG_PATH := "res://ui/fonts/NotoSansSC-Regular.otf"
const MAX_BRAKE_LEVER_RAD := deg_to_rad(20.0)
const CHAIN_UV_CYCLES_PER_REV := 2.4

const RIG_NAMES: Array[StringName] = [
	&"Frame", &"Steer", &"Fork", &"Handlebar",
	&"WheelFront", &"WheelRear", &"Crank",
	&"PedalL", &"PedalR", &"PedalTopL", &"PedalTopR",
	&"BrakeLeverL", &"BrakeLeverR", &"BellLever",
	&"ComputerScreen", &"GripL", &"GripR",
	&"Chain", &"SaddleTop", &"LightFront", &"LightRear",
	&"Kickstand",
]

@export var model_path := DEFAULT_MODEL_PATH
@export var paint_color := Color(0.16, 0.36, 0.56)

var bike: Bike
var _model_root: Node3D
var _lod_roots: Array[Node3D] = []
var _nodes := {}
var _rest_basis := {}

var _chain_material: Material
var _chain_uv_offset := 0.0
var _last_crank_angle := 0.0
var _bell_pulse := 0.0
var _kickstand_deploy := 0.0

var _computer_viewport: SubViewport
var _computer_speed_lbl: Label
var _computer_gear_lbl: Label
var _computer_dist_lbl: Label
var _computer_light_dot: ColorRect
var _computer_timer := 0.0
var _last_computer_key := ""

var _front_light: SpotLight3D
var _rear_light: OmniLight3D
var _front_emissive_mats: Array[StandardMaterial3D] = []
var _rear_emissive_mats: Array[StandardMaterial3D] = []
var _last_lights_on := false
var _lights_initialized := false

var _paint_mats: Array[StandardMaterial3D] = []
var _lod_nodes: Array[Dictionary] = []
var _lod_rest: Array[Dictionary] = []


func _ready() -> void:
	top_level = true
	if bike == null and get_parent() is Bike:
		set_bike(get_parent() as Bike)
	if model_path != "" and _model_root == null:
		load_model(model_path)


func set_bike(target: Bike) -> void:
	if bike and bike.bell_rung.is_connected(_on_bell_rung):
		bike.bell_rung.disconnect(_on_bell_rung)
	bike = target
	if bike:
		if not bike.bell_rung.is_connected(_on_bell_rung):
			bike.bell_rung.connect(_on_bell_rung)
		_last_crank_angle = bike.dynamics.crank_angle
		_sync_transform()


func has_model() -> bool:
	return _model_root != null


func load_model(path: String) -> bool:
	_clear_model()
	model_path = path
	if path == "" or not ResourceLoader.exists(path):
		return false
	var packed := ResourceLoader.load(path) as PackedScene
	if packed == null:
		return false
	_model_root = packed.instantiate() as Node3D
	if _model_root == null:
		return false
	_model_root.name = "BikeLOD0"
	add_child(_model_root)
	_lod_roots.append(_model_root)

	var base := path.get_basename()
	var lod1_path := base + "_lod1.glb"
	var lod2_path := base + "_lod2.glb"
	var has_lod1 := ResourceLoader.exists(lod1_path)
	var has_lod2 := ResourceLoader.exists(lod2_path)

	if has_lod1:
		_set_visibility_range(_model_root, 0.0, 22.0, 2.0)
		var l1 := _instantiate_lod(lod1_path, "BikeLOD1", 20.0, 65.0 if has_lod2 else 0.0, 2.0)
		if l1:
			_lod_roots.append(l1)
	if has_lod2:
		if not has_lod1:
			_set_visibility_range(_model_root, 0.0, 45.0, 3.0)
		var l2 := _instantiate_lod(lod2_path, "BikeLOD2", 62.0 if has_lod1 else 42.0, 0.0, 4.0)
		if l2:
			_lod_roots.append(l2)

	_cache_rig_nodes(_model_root)
	_setup_chain()
	_setup_computer()
	_setup_lights()
	_collect_paint_materials(_model_root)
	for lod_idx in range(1, _lod_roots.size()):
		var extra := _lod_roots[lod_idx]
		_collect_paint_materials(extra)
		var map := {}
		var rest := {}
		for rig_name: StringName in [&"Steer", &"WheelFront", &"WheelRear", &"Crank", &"PedalL", &"PedalR", &"Kickstand"]:
			var n := _find_node(extra, rig_name)
			if n:
				map[rig_name] = n
				rest[rig_name] = n.basis
		_lod_nodes.append(map)
		_lod_rest.append(rest)
	set_paint_color(paint_color)
	_lights_initialized = false
	_apply_lights(bike.lights_on if bike else false)
	return true


func _clear_model() -> void:
	for r in _lod_roots:
		if is_instance_valid(r):
			r.queue_free()
	_lod_roots.clear()
	_model_root = null
	_nodes.clear()
	_rest_basis.clear()
	_lod_nodes.clear()
	_lod_rest.clear()
	_paint_mats.clear()
	_front_emissive_mats.clear()
	_rear_emissive_mats.clear()
	_chain_material = null
	_front_light = null
	_rear_light = null
	if is_instance_valid(_computer_viewport):
		_computer_viewport.queue_free()
	_computer_viewport = null


func _instantiate_lod(path: String, node_name: String, begin_dist: float, end_dist: float, margin: float) -> Node3D:
	var packed := ResourceLoader.load(path) as PackedScene
	if packed == null:
		return null
	var root := packed.instantiate() as Node3D
	if root == null:
		return null
	root.name = node_name
	add_child(root)
	_set_visibility_range(root, begin_dist, end_dist, margin)
	return root


func _set_visibility_range(root: Node, begin_dist: float, end_dist: float, margin: float) -> void:
	if root is GeometryInstance3D:
		var geo := root as GeometryInstance3D
		geo.visibility_range_begin = begin_dist
		geo.visibility_range_begin_margin = margin if begin_dist > 0.0 else 0.0
		geo.visibility_range_end = end_dist
		geo.visibility_range_end_margin = margin if end_dist > 0.0 else 0.0
	for child in root.get_children():
		_set_visibility_range(child, begin_dist, end_dist, margin)


func _cache_rig_nodes(root: Node) -> void:
	for rig_name: StringName in RIG_NAMES:
		var found := _find_node(root, rig_name)
		if found:
			_nodes[rig_name] = found
			_rest_basis[rig_name] = found.basis


func _find_node(root: Node, target_name: StringName) -> Node3D:
	var exact := String(target_name)
	var queue: Array[Node] = [root]
	while not queue.is_empty():
		var cur: Node = queue.pop_front()
		if cur is Node3D and cur.name == exact:
			return cur as Node3D
		for child in cur.get_children():
			queue.append(child)
	return null


func _setup_chain() -> void:
	var chain := get_marker(&"Chain")
	if chain == null:
		return
	var mesh_node := _find_first_mesh(chain)
	if mesh_node == null:
		return
	var mat := mesh_node.get_active_material(0)
	if mat == null:
		return
	var dup := mat.duplicate()
	mesh_node.set_surface_override_material(0, dup)
	_chain_material = dup


func _setup_computer() -> void:
	var screen := get_marker(&"ComputerScreen")
	if screen == null:
		return
	var mesh_node := _find_first_mesh(screen)
	if mesh_node == null:
		return

	_computer_viewport = SubViewport.new()
	_computer_viewport.name = "ComputerViewport"
	_computer_viewport.size = Vector2i(256, 204)
	_computer_viewport.disable_3d = true
	_computer_viewport.transparent_bg = false
	_computer_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_computer_viewport)

	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.08, 0.11, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_computer_viewport.add_child(bg)

	var border := Panel.new()
	border.set_anchors_preset(Control.PRESET_FULL_RECT)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.09, 0.12, 1.0)
	sb.border_color = Color(0.24, 0.62, 0.85, 0.85)
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(10)
	border.add_theme_stylebox_override("panel", sb)
	_computer_viewport.add_child(border)

	var bold_font: Font = ResourceLoader.load(FONT_BOLD_PATH) if ResourceLoader.exists(FONT_BOLD_PATH) else null
	var reg_font: Font = ResourceLoader.load(FONT_REG_PATH) if ResourceLoader.exists(FONT_REG_PATH) else null

	var top_bar := HBoxContainer.new()
	top_bar.position = Vector2(14, 10)
	top_bar.size = Vector2(228, 28)
	border.add_child(top_bar)

	_computer_gear_lbl = Label.new()
	_computer_gear_lbl.text = "G1 自动"
	_computer_gear_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if reg_font:
		_computer_gear_lbl.add_theme_font_override("font", reg_font)
	_computer_gear_lbl.add_theme_font_size_override("font_size", 20)
	_computer_gear_lbl.add_theme_color_override("font_color", Color(0.55, 0.88, 0.98))
	top_bar.add_child(_computer_gear_lbl)

	_computer_light_dot = ColorRect.new()
	_computer_light_dot.custom_minimum_size = Vector2(14, 14)
	_computer_light_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_computer_light_dot.color = Color(0.2, 0.25, 0.28)
	top_bar.add_child(_computer_light_dot)

	_computer_speed_lbl = Label.new()
	_computer_speed_lbl.text = "0.0"
	_computer_speed_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_computer_speed_lbl.position = Vector2(8, 38)
	_computer_speed_lbl.size = Vector2(240, 96)
	if bold_font:
		_computer_speed_lbl.add_theme_font_override("font", bold_font)
	_computer_speed_lbl.add_theme_font_size_override("font_size", 76)
	_computer_speed_lbl.add_theme_color_override("font_color", Color(0.95, 0.99, 1.0))
	border.add_child(_computer_speed_lbl)

	var unit_lbl := Label.new()
	unit_lbl.text = "km/h"
	unit_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	unit_lbl.position = Vector2(8, 128)
	unit_lbl.size = Vector2(240, 26)
	if reg_font:
		unit_lbl.add_theme_font_override("font", reg_font)
	unit_lbl.add_theme_font_size_override("font_size", 18)
	unit_lbl.add_theme_color_override("font_color", Color(0.60, 0.72, 0.80))
	border.add_child(unit_lbl)

	_computer_dist_lbl = Label.new()
	_computer_dist_lbl.text = "里程 0.00 km"
	_computer_dist_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_computer_dist_lbl.position = Vector2(10, 162)
	_computer_dist_lbl.size = Vector2(236, 30)
	if reg_font:
		_computer_dist_lbl.add_theme_font_override("font", reg_font)
	_computer_dist_lbl.add_theme_font_size_override("font_size", 20)
	_computer_dist_lbl.add_theme_color_override("font_color", Color(0.75, 0.86, 0.92))
	border.add_child(_computer_dist_lbl)

	var screen_mat := StandardMaterial3D.new()
	screen_mat.albedo_texture = _computer_viewport.get_texture()
	screen_mat.emission_enabled = true
	screen_mat.emission_texture = _computer_viewport.get_texture()
	screen_mat.emission_energy_multiplier = 0.75
	screen_mat.roughness = 0.18
	screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh_node.set_surface_override_material(0, screen_mat)


func _setup_lights() -> void:
	var front := get_marker(&"LightFront")
	if front:
		_front_light = SpotLight3D.new()
		_front_light.name = "BikeFrontSpot"
		_front_light.light_color = Color(1.0, 0.94, 0.80)
		_front_light.light_energy = 2.4
		_front_light.spot_range = 24.0
		_front_light.spot_angle = 28.0
		_front_light.spot_attenuation = 1.4
		_front_light.shadow_enabled = false
		front.add_child(_front_light)
		_collect_emissive_materials(front, _front_emissive_mats, Color(1.0, 0.95, 0.82))

	var rear := get_marker(&"LightRear")
	if rear:
		_rear_light = OmniLight3D.new()
		_rear_light.name = "BikeRearOmni"
		_rear_light.light_color = Color(1.0, 0.14, 0.08)
		_rear_light.light_energy = 0.32
		_rear_light.omni_range = 1.6
		_rear_light.omni_attenuation = 2.2
		_rear_light.shadow_enabled = false
		rear.add_child(_rear_light)
		_collect_emissive_materials(rear, _rear_emissive_mats, Color(1.0, 0.12, 0.08))


func _collect_emissive_materials(root: Node, target: Array[StandardMaterial3D], color: Color) -> void:
	if root is MeshInstance3D:
		var mi := root as MeshInstance3D
		if mi.mesh:
			for s in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(s)
				if mat is StandardMaterial3D:
					var dup := mat.duplicate() as StandardMaterial3D
					dup.emission = color
					mi.set_surface_override_material(s, dup)
					target.append(dup)
	for child in root.get_children():
		_collect_emissive_materials(child, target, color)


func _collect_paint_materials(root: Node) -> void:
	if root is MeshInstance3D:
		var mi := root as MeshInstance3D
		if mi.mesh:
			for s in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(s)
				if mat is StandardMaterial3D and mat.resource_name.to_lower() == "paint":
					var dup := mat.duplicate() as StandardMaterial3D
					mi.set_surface_override_material(s, dup)
					_paint_mats.append(dup)
	for child in root.get_children():
		_collect_paint_materials(child)


func _find_first_mesh(root: Node) -> MeshInstance3D:
	if root is MeshInstance3D:
		return root as MeshInstance3D
	for child in root.get_children():
		var found := _find_first_mesh(child)
		if found:
			return found
	return null


func _on_bell_rung() -> void:
	_bell_pulse = 1.0


func _process(delta: float) -> void:
	if bike == null:
		return
	_sync_transform()
	if _model_root == null:
		return
	_update_parts(delta)
	_update_computer(delta)
	_apply_lights(bike.lights_on)


func _sync_transform() -> void:
	var xf := bike.render_transform()
	var lean := bike.render_lean()
	# +X right, +Y up, -Z forward: rolling right tilts +Y toward +X, which is negative around +Z.
	xf.basis = xf.basis * Basis(Vector3.BACK, -lean)
	global_transform = xf


func _update_parts(delta: float) -> void:
	var d := bike.dynamics
	var steer_rot := Basis(Vector3.UP, -d.steer_angle)
	var wheel_rot := Basis(Vector3.RIGHT, -bike.wheel_angle)
	var crank_rot := Basis(Vector3.RIGHT, -d.crank_angle)
	var pedal_counter := Basis(Vector3.RIGHT, d.crank_angle)

	_apply_basis(&"Steer", steer_rot)
	_apply_basis(&"WheelFront", wheel_rot)
	_apply_basis(&"WheelRear", wheel_rot)
	_apply_basis(&"Crank", crank_rot)
	_apply_basis(&"PedalL", pedal_counter)
	_apply_basis(&"PedalR", pedal_counter)

	_apply_basis(&"BrakeLeverL", Basis(Vector3.UP, -d.rear_brake * MAX_BRAKE_LEVER_RAD))
	_apply_basis(&"BrakeLeverR", Basis(Vector3.UP, d.front_brake * MAX_BRAKE_LEVER_RAD))

	var parked := d.holding and absf(d.speed) < 0.08 and d.in_pedal < 0.05
	var stand_target := 1.0 if parked else 0.0
	_kickstand_deploy = lerpf(_kickstand_deploy, stand_target, 1.0 - exp(-14.0 * delta))
	# Stowed (0.0) points forward along left chainstay (-Z); deployed (1.0) swings down (-X/+Y->-Y) and slightly left (-X).
	var stand_rot := Basis(Vector3.RIGHT, -deg_to_rad(82.0) * _kickstand_deploy) * Basis(Vector3.BACK, -deg_to_rad(18.0) * _kickstand_deploy)
	_apply_basis(&"Kickstand", stand_rot)

	if _bell_pulse > 0.0:
		_bell_pulse = maxf(0.0, _bell_pulse - delta * 6.5)
		_apply_basis(&"BellLever", Basis(Vector3.UP, sin(_bell_pulse * PI) * deg_to_rad(28.0)))

	for i in _lod_nodes.size():
		var map: Dictionary = _lod_nodes[i]
		var rest: Dictionary = _lod_rest[i]
		if map.has(&"Steer"):
			(map[&"Steer"] as Node3D).basis = (rest[&"Steer"] as Basis) * steer_rot
		if map.has(&"WheelFront"):
			(map[&"WheelFront"] as Node3D).basis = (rest[&"WheelFront"] as Basis) * wheel_rot
		if map.has(&"WheelRear"):
			(map[&"WheelRear"] as Node3D).basis = (rest[&"WheelRear"] as Basis) * wheel_rot
		if map.has(&"Crank"):
			(map[&"Crank"] as Node3D).basis = (rest[&"Crank"] as Basis) * crank_rot
		if map.has(&"PedalL"):
			(map[&"PedalL"] as Node3D).basis = (rest[&"PedalL"] as Basis) * pedal_counter
		if map.has(&"PedalR"):
			(map[&"PedalR"] as Node3D).basis = (rest[&"PedalR"] as Basis) * pedal_counter
		if map.has(&"Kickstand"):
			(map[&"Kickstand"] as Node3D).basis = (rest[&"Kickstand"] as Basis) * stand_rot

	if _chain_material:
		var crank_delta := fposmod(d.crank_angle - _last_crank_angle + PI, TAU) - PI
		_last_crank_angle = d.crank_angle
		_chain_uv_offset = fposmod(_chain_uv_offset + crank_delta / TAU * CHAIN_UV_CYCLES_PER_REV, 1.0)
		if _chain_material is StandardMaterial3D:
			(_chain_material as StandardMaterial3D).uv1_offset.x = _chain_uv_offset
		elif _chain_material is ShaderMaterial:
			(_chain_material as ShaderMaterial).set_shader_parameter(&"scroll_offset", _chain_uv_offset)


func _apply_basis(node_name: StringName, local_rot: Basis) -> void:
	if not _nodes.has(node_name):
		return
	var node := _nodes[node_name] as Node3D
	node.basis = (_rest_basis[node_name] as Basis) * local_rot


func _update_computer(delta: float) -> void:
	if _computer_viewport == null:
		return
	_computer_timer -= delta
	if _computer_timer > 0.0:
		return
	_computer_timer = 0.1
	var spd := bike.speed_kmh()
	var gear := bike.dynamics.gear
	var auto_txt := "自动" if bike.dynamics.auto_shift else "手动"
	var km := bike.distance / 1000.0
	var key := "%.1f|%d|%s|%.2f|%d" % [spd, gear, auto_txt, km, 1 if bike.lights_on else 0]
	if key == _last_computer_key:
		return
	_last_computer_key = key
	_computer_speed_lbl.text = "%.1f" % spd
	_computer_gear_lbl.text = "G%d %s" % [gear, auto_txt]
	_computer_dist_lbl.text = "里程 %.2f km" % km
	_computer_light_dot.color = Color(1.0, 0.88, 0.35) if bike.lights_on else Color(0.2, 0.25, 0.28)
	_computer_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func _apply_lights(on: bool) -> void:
	if _lights_initialized and _last_lights_on == on:
		return
	_lights_initialized = true
	_last_lights_on = on
	if _front_light:
		_front_light.visible = on
	if _rear_light:
		_rear_light.visible = on
	for mat in _front_emissive_mats:
		mat.emission_enabled = on
		mat.emission_energy_multiplier = 2.0 if on else 0.0
	for mat in _rear_emissive_mats:
		mat.emission_enabled = on
		mat.emission_energy_multiplier = 2.2 if on else 0.0


func set_paint_color(color: Color) -> void:
	paint_color = color
	for mat in _paint_mats:
		mat.albedo_color = color


func get_marker(marker_name: StringName) -> Node3D:
	return _nodes.get(marker_name, null) as Node3D


func grip_l() -> Node3D:
	return get_marker(&"GripL")


func grip_r() -> Node3D:
	return get_marker(&"GripR")


func pedal_top_l() -> Node3D:
	var n := get_marker(&"PedalTopL")
	return n if n else get_marker(&"PedalL")


func pedal_top_r() -> Node3D:
	var n := get_marker(&"PedalTopR")
	return n if n else get_marker(&"PedalR")


func saddle_top() -> Node3D:
	return get_marker(&"SaddleTop")


func computer_screen() -> Node3D:
	return get_marker(&"ComputerScreen")
