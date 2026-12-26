class_name BikeCamera
extends Node3D
## Seamless dual-view camera system: First-Person (rider eyes seeing hands, bars, computer)
## and Third-Person (critically-damped follow with collision avoidance, mouse orbit, zoom and look-back).

signal view_changed(first_person: bool)

const MIN_DISTANCE := 2.2
const MAX_DISTANCE := 6.5
const DEFAULT_DISTANCE := 3.6
const OCCLUSION_MASK := 1 | 2
const OCCLUSION_MARGIN := 0.28
const MOUSE_SENS := 0.0028
const RECENTER_DELAY := 1.6

var camera: Camera3D
var bike: Bike
var bike_visual: BikeVisual
var rider_ik: RiderIK

var first_person := false
var distance := DEFAULT_DISTANCE
var paused := false

var _orbit_yaw := 0.0
var _orbit_pitch := 0.14
var _orbit_idle := 0.0
var _fp_yaw := 0.0
var _fp_pitch := 0.0
var _fp_idle := 0.0

var _smooth_yaw := 0.0
var _smooth_target := Vector3.ZERO
var _smooth_pos := Vector3.ZERO
var _current_fov := 75.0
var _brake_pitch := 0.0
var _initialized := false
var _last_looking_back := false


func _ready() -> void:
	top_level = true
	Settings.ensure_loaded()
	camera = Camera3D.new()
	camera.name = "Camera3D"
	camera.near = 0.05
	camera.far = 1100.0
	camera.fov = Settings.fov
	camera.current = true
	add_child(camera)
	first_person = Settings.first_person
	_current_fov = Settings.fov
	_apply_rider_visibility()
	if not paused and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func setup(target_bike: Bike, target_visual: BikeVisual = null, target_rider: RiderIK = null) -> void:
	bike = target_bike
	bike_visual = target_visual
	rider_ik = target_rider
	_apply_rider_visibility()
	_initialized = false
	if bike:
		_snap()


func set_paused(is_paused: bool) -> void:
	paused = is_paused
	if DisplayServer.get_name() == "headless":
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if paused else Input.MOUSE_MODE_CAPTURED


func toggle_view() -> void:
	set_first_person(not first_person)


func set_first_person(enabled: bool) -> void:
	if first_person == enabled:
		return
	first_person = enabled
	Settings.first_person = enabled
	Settings.save_settings()
	_fp_yaw = 0.0
	_fp_pitch = 0.0
	_orbit_yaw = 0.0
	_apply_rider_visibility()
	if bike and camera:
		_snap()
		if first_person:
			_update_first_person(0.0, false)
		else:
			_update_third_person(1.0, false)
	view_changed.emit(first_person)


func _apply_rider_visibility() -> void:
	if rider_ik:
		rider_ik.set_first_person(first_person)


func _unhandled_input(event: InputEvent) -> void:
	if paused:
		return
	if event.is_action_pressed("view") and not event.is_echo():
		toggle_view()
		return
	if event is InputEventMouseMotion and (Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or DisplayServer.get_name() == "headless"):
		var mm := event as InputEventMouseMotion
		if first_person:
			_fp_yaw = clampf(_fp_yaw - mm.relative.x * MOUSE_SENS * 0.8, -1.15, 1.15)
			_fp_pitch = clampf(_fp_pitch - mm.relative.y * MOUSE_SENS * 0.7, -0.65, 0.55)
			_fp_idle = 0.0
		else:
			_orbit_yaw = wrapf(_orbit_yaw - mm.relative.x * MOUSE_SENS, -PI, PI)
			_orbit_pitch = clampf(_orbit_pitch + mm.relative.y * MOUSE_SENS, -0.22, 0.68)
			_orbit_idle = 0.0
	elif event is InputEventMouseButton and event.pressed and not first_person:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = clampf(distance - 0.35, MIN_DISTANCE, MAX_DISTANCE)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = clampf(distance + 0.35, MIN_DISTANCE, MAX_DISTANCE)


func _snap() -> void:
	var xf := _bike_transform()
	_smooth_yaw = xf.basis.get_euler().y
	_smooth_target = xf.origin + Vector3(0.0, 1.25, 0.0)
	_smooth_pos = _smooth_target + Vector3(sin(_smooth_yaw), 0.35, cos(_smooth_yaw)) * distance
	_initialized = true


func _bike_transform() -> Transform3D:
	if bike_visual:
		return bike_visual.global_transform
	if bike:
		var xf := bike.render_transform()
		xf.basis = xf.basis * Basis(Vector3.BACK, -bike.render_lean())
		return xf
	return Transform3D.IDENTITY


func _process(delta: float) -> void:
	if bike == null or camera == null:
		return
	if not _initialized:
		_snap()
	var looking_back := Input.is_action_pressed("look_back") and not paused
	if first_person:
		_update_first_person(delta, looking_back)
	else:
		_update_third_person(delta, looking_back)
	_last_looking_back = looking_back


func _update_first_person(delta: float, looking_back: bool) -> void:
	var d := bike.dynamics
	var speed := absf(d.speed)
	var shake := Settings.camera_shake
	var lean_factor := Settings.camera_lean

	_fp_idle += delta
	if _fp_idle > RECENTER_DELAY * 0.75 and speed > 0.3:
		var rate := 1.0 - exp(-3.5 * delta)
		_fp_yaw = lerpf(_fp_yaw, 0.0, rate)
		_fp_pitch = lerpf(_fp_pitch, 0.0, rate)

	var bike_xf := _bike_transform()
	var eye_xf := rider_ik.head_eye_transform() if (rider_ik and rider_ik.has_model()) else Transform3D(bike_xf.basis, bike_xf * Vector3(0.0, 1.50, -0.04))

	# Subtle pedaling bob and bump absorption scaled by camera_shake.
	var cadence_amp := smoothstep(0.5, 4.0, speed) * (0.012 + d.sprint * 0.022) * shake
	var bob_y := sin(d.crank_angle * 2.0) * cadence_amp + bike.body_sag * 0.65 * shake
	var bob_x := sin(d.crank_angle) * cadence_amp * 0.9
	# Offset slightly forward and up to clear the jacket collar while framing the bars and cycling computer below.
	var cockpit_offset := -bike_xf.basis.z * 0.12 + bike_xf.basis.y * 0.08
	var eye_pos := eye_xf.origin + cockpit_offset + bike_xf.basis.x * bob_x + Vector3.UP * bob_y

	# Braking forward pitch feel.
	var target_brake_pitch := -clampf(maxf(d.front_brake, d.rear_brake) * 0.045, 0.0, 0.055) * shake
	_brake_pitch = lerpf(_brake_pitch, target_brake_pitch, 1.0 - exp(-9.0 * delta))

	# Build level heading basis, then apply configured fraction of bike lean.
	var base_xf := bike.render_transform()
	var base_euler := base_xf.basis.get_euler()
	var lean := bike.render_lean()
	var view_yaw := base_euler.y + (PI if looking_back else _fp_yaw)
	var default_pitch := -0.38 if not looking_back else -0.08
	var view_pitch := clampf(default_pitch + base_euler.x * 0.55 + _fp_pitch + _brake_pitch, -0.95, 0.75)
	var view_roll := -lean * lean_factor

	var cam_basis := Basis(Vector3.UP, view_yaw) * Basis(Vector3.RIGHT, view_pitch) * Basis(Vector3.BACK, view_roll)
	global_transform = Transform3D(cam_basis, eye_pos)

	var target_fov := clampf(Settings.fov + smoothstep(0.0, 15.0, speed) * 10.0, 60.0, 110.0)
	_current_fov = lerpf(_current_fov, target_fov, 1.0 - exp(-6.0 * delta))
	camera.fov = _current_fov


func _update_third_person(delta: float, looking_back: bool) -> void:
	var d := bike.dynamics
	var speed := absf(d.speed)

	_orbit_idle += delta
	if _orbit_idle > RECENTER_DELAY and speed > 0.6 and not looking_back:
		var recenter := 1.0 - exp(-2.8 * delta)
		_orbit_yaw = lerp_angle(_orbit_yaw, 0.0, recenter)
		_orbit_pitch = lerpf(_orbit_pitch, 0.14, recenter)

	var bike_xf := bike.render_transform()
	var bike_yaw := bike_xf.basis.get_euler().y

	# Turn look-ahead shifts focus slightly into the direction of steering.
	var look_ahead := clampf(d.steer_angle * 0.65 + d.lean * 0.35, -0.5, 0.5)
	var target_yaw := bike_yaw + (PI if looking_back else _orbit_yaw - look_ahead * 0.35)
	var follow_rate := 1.0 - exp(-(18.0 if (looking_back != _last_looking_back) else 7.5) * delta)
	_smooth_yaw = lerp_angle(_smooth_yaw, target_yaw, follow_rate)

	var ahead_offset := bike_xf.basis.x * (look_ahead * 0.55)
	var target := bike_xf.origin + Vector3(0.0, 1.25 + bike.body_sag * 0.25 * Settings.camera_shake, 0.0) + ahead_offset
	_smooth_target = _smooth_target.lerp(target, 1.0 - exp(-12.0 * delta))

	var pitch := clampf(_orbit_pitch if not looking_back else 0.10, -0.22, 0.68)
	var dir_back := Basis(Vector3.UP, _smooth_yaw) * Basis(Vector3.RIGHT, -pitch) * Vector3.BACK
	var desired_pos := _smooth_target + dir_back * distance

	# Raycast occlusion avoidance against ground (1) and solid buildings (2).
	var safe_pos := _avoid_occlusion(_smooth_target, desired_pos)
	var pos_rate := 1.0 - exp(-18.0 * delta)
	_smooth_pos = _smooth_pos.lerp(safe_pos, pos_rate)
	if _smooth_pos.distance_squared_to(_smooth_target) < 0.2:
		_smooth_pos = safe_pos

	global_position = _smooth_pos
	var look_dir := _smooth_target - global_position
	if look_dir.length_squared() > 0.001:
		var look_basis := Basis.looking_at(look_dir.normalized(), Vector3.UP)
		var roll := -bike.render_lean() * Settings.camera_lean * 0.18
		global_basis = look_basis * Basis(Vector3.BACK, roll)

	var target_fov := clampf(Settings.fov + smoothstep(0.0, 15.0, speed) * 7.0, 60.0, 108.0)
	_current_fov = lerpf(_current_fov, target_fov, 1.0 - exp(-6.0 * delta))
	camera.fov = _current_fov


func _avoid_occlusion(origin: Vector3, desired: Vector3) -> Vector3:
	var world := get_world_3d()
	if world == null:
		return desired
	var space := world.direct_space_state
	if space == null:
		return desired
	var query := PhysicsRayQueryParameters3D.create(origin, desired, OCCLUSION_MASK)
	if bike:
		query.exclude = [bike.get_rid()]
	var hit := space.intersect_ray(query)
	if not hit.is_empty():
		var hit_pos: Vector3 = hit.position
		var hit_normal: Vector3 = hit.normal
		var to_hit := hit_pos - origin
		var dist := maxf(to_hit.length() - OCCLUSION_MARGIN, 0.75)
		return origin + to_hit.normalized() * dist + hit_normal * 0.05
	# Keep a small floor clearance above ground directly beneath the camera.
	var down_q := PhysicsRayQueryParameters3D.create(desired + Vector3.UP * 0.6, desired + Vector3.DOWN * 0.5, 1)
	if bike:
		down_q.exclude = [bike.get_rid()]
	var floor_hit := space.intersect_ray(down_q)
	if not floor_hit.is_empty():
		var min_y: float = (floor_hit.position as Vector3).y + 0.35
		if desired.y < min_y:
			desired.y = min_y
	return desired
