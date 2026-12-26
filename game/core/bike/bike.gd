class_name Bike
extends CharacterBody3D
## The player's bicycle: reads input, runs the dynamics, rolls both wheels over the ground
## and resolves collisions. The node's origin is on the ground midway between the wheels.

signal bumped(strength: float, front: bool)
signal collided(strength: float)
signal shifted(gear: int)
signal bell_rung
signal recovered
signal boundary_reached

const SUBSTEPS := 2
const GROUND_MASK := 1
const SOLID_MASK := 1 | 2 | 4 | 8
## Layer 6: light props such as cones, which the bike knocks over but never stops for.
const PROP_MASK := 1 << 5
const HALF_BASE := BikeDynamics.WHEELBASE * 0.5
const SAFE_INTERVAL := 1.0

var dynamics := BikeDynamics.new()
var front_wheel := WheelContact.new()
var rear_wheel := WheelContact.new()
var heading := 0.0
var pitch := 0.0
var surface: StringName = &"asphalt"
var roughness := 0.0
var wheel_angle := 0.0
var distance := 0.0
var top_speed := 0.0
var lights_on := false
## When false the bike ignores the keyboard; tests and demos write to `dynamics` directly.
var player_control := true
## Rider body offset from bumps: metres of vertical travel left in arms and legs.
var body_sag := 0.0
var frozen := false

var _body_velocity := 0.0
var _noise := FastNoiseLite.new()
var _back_timer := 0.0
var _stuck_timer := 0.0
var _air_time := 0.0
var _safe_spots: Array[Transform3D] = []
var _safe_timer := 0.0
var _grade_smooth := 0.0
var _bump_cooldown := 0.0
var _boundary_cooldown := 0.0
var _previous := Transform3D.IDENTITY
var _current := Transform3D.IDENTITY
var _previous_lean := 0.0
var _world: Node


func _ready() -> void:
	collision_layer = 1 << 4
	collision_mask = SOLID_MASK | PROP_MASK
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	_add_capsule(0.26, 1.72, Vector3(0, 0.78, 0), true)
	_add_capsule(0.26, 1.05, Vector3(0, 1.25, 0.1), false)
	var exclude: Array[RID] = [get_rid()]
	front_wheel.setup(GROUND_MASK, exclude)
	rear_wheel.setup(GROUND_MASK, exclude)
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_noise.frequency = 1.0
	dynamics.shifted.connect(func(g: int) -> void: shifted.emit(g))
	_world = get_node_or_null("/root/World")
	_current = global_transform
	_previous = _current


func _add_capsule(radius: float, height: float, offset: Vector3, along: bool) -> void:
	var shape := CapsuleShape3D.new()
	shape.radius = radius
	shape.height = height
	var node := CollisionShape3D.new()
	node.shape = shape
	node.position = offset
	if along:
		node.rotation.x = PI / 2.0
	add_child(node)


func forward() -> Vector3:
	return Vector3(-sin(heading), 0.0, -cos(heading))


func right() -> Vector3:
	return Vector3(cos(heading), 0.0, -sin(heading))


func speed_kmh() -> float:
	return absf(dynamics.speed) * 3.6


## Puts the bike at rest on the ground at a position, facing `yaw` (0 = north, -Z).
func place(at: Vector3, yaw: float, speed := 0.0) -> void:
	heading = yaw
	pitch = 0.0
	dynamics.reset(speed)
	velocity = Vector3.ZERO
	global_position = at
	front_wheel.place(at.y)
	rear_wheel.place(at.y)
	_air_time = 0.0
	_stuck_timer = 0.0
	body_sag = 0.0
	_body_velocity = 0.0
	_grade_smooth = 0.0
	_probe_wheels()
	for wheel: WheelContact in [front_wheel, rear_wheel]:
		if wheel.has_ground:
			wheel.place(wheel.ground)
	_apply_pose()
	_current = global_transform
	_previous = _current
	_previous_lean = 0.0


## Pose between the last two physics ticks, for smooth rendering at any frame rate.
func render_transform() -> Transform3D:
	return _previous.interpolate_with(_current, Engine.get_physics_interpolation_fraction())


func render_lean() -> float:
	return lerpf(_previous_lean, dynamics.lean, Engine.get_physics_interpolation_fraction())


func recover() -> void:
	var spot := global_transform
	var found := false
	var world_active: bool = _world != null and _world.has_method("is_active") and _world.is_active()
	# Prefer a spot some way back so the bike does not return to the same trouble.
	for i in range(_safe_spots.size() - 1, -1, -1):
		var cand := _safe_spots[i]
		if world_active and _world.has_method("distance_to_missing_edge"):
			if not _world.has_chunk_at(cand.origin) or _world.distance_to_missing_edge(cand.origin) < 2.0:
				continue
		spot = cand
		found = true
		if cand.origin.distance_to(global_position) > 4.0:
			_safe_spots.resize(i + 1)
			break
	if not found and _world:
		if world_active and _world.has_method("nearest_playable_road_point"):
			var road: Dictionary = _world.nearest_playable_road_point(global_position)
			if not road.is_empty():
				spot = Transform3D(Basis(Vector3.UP, road.heading), road.position)
				found = true
		elif _world.has_method("nearest_road_point"):
			var road: Dictionary = _world.nearest_road_point(global_position)
			if not road.is_empty():
				spot = Transform3D(Basis(Vector3.UP, road.heading), road.position)
				found = true
	place(spot.origin + Vector3.UP * 0.1, spot.basis.get_euler().y)
	recovered.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not player_control or frozen or event.is_echo():
		return
	if event.is_action_pressed("bell"):
		bell_rung.emit()
	elif event.is_action_pressed("light"):
		lights_on = not lights_on
	elif event.is_action_pressed("recover"):
		recover()
	elif event.is_action_pressed("gear_up"):
		dynamics.request_shift(1)
		dynamics.shift_cooldown = 2.5
	elif event.is_action_pressed("gear_down"):
		dynamics.request_shift(-1)
		dynamics.shift_cooldown = 2.5


func _read_input(delta: float) -> void:
	var d := dynamics
	d.in_pedal = Input.get_action_strength("pedal")
	d.in_sprint = Input.is_action_pressed("sprint")
	if d.in_sprint:
		d.in_pedal = 1.0
	d.in_steer = Input.get_axis("steer_left", "steer_right")
	var brake := Input.get_action_strength("brake")
	var hard := Input.get_action_strength("hard_brake")
	var front_only := Input.get_action_strength("front_brake")
	var rear_only := Input.get_action_strength("rear_brake")
	# The regular brake leans on the rear wheel; the hard brake uses everything the front can hold.
	d.in_front_brake = maxf(maxf(brake * 0.36, hard), front_only * 0.8)
	d.in_rear_brake = maxf(maxf(brake * 0.58, hard * 0.8), rear_only)
	d.brake_assist = not (rear_only > 0.0 and brake + hard + front_only == 0.0)
	if brake > 0.0 and d.speed < 0.1:
		_back_timer += delta
	else:
		_back_timer = 0.0
	d.in_walk_back = _back_timer > 0.4
	if d.in_walk_back:
		d.in_front_brake = 0.0
		d.in_rear_brake = 0.0


func _physics_process(delta: float) -> void:
	_previous = _current
	_previous_lean = dynamics.lean
	if frozen:
		return
	_boundary_cooldown = maxf(0.0, _boundary_cooldown - delta)
	if _world and _world.has_method("is_active") and _world.is_active():
		var state: int = _world.chunk_state_at(global_position)
		if state == 2 or state == 3: # MISSING or FAILED
			recover()
			return
		elif state == 1: # LOADING
			return
		if _world.has_method("distance_to_missing_edge") and _world.distance_to_missing_edge(global_position) < 12.0 and _boundary_cooldown <= 0.0:
			_boundary_cooldown = 4.5
			boundary_reached.emit()
	elif _world and _world.has_method("is_ready_at") and not _world.is_ready_at(global_position):
		return
	if player_control:
		_read_input(delta)
	_bump_cooldown -= delta
	for i in SUBSTEPS:
		_substep(delta / SUBSTEPS)
	_update_body(delta)
	_check_rescue(delta)
	_current = global_transform
	top_speed = maxf(top_speed, dynamics.speed)


func _substep(dt: float) -> void:
	var d := dynamics
	var props := Surfaces.props(surface)
	d.rolling = props.rolling
	d.grip = props.grip
	d.grade = _grade_smooth
	d.wetness = _wetness()
	var grounded := front_wheel.on_ground or rear_wheel.on_ground
	if grounded:
		d.step(dt)
	else:
		d.driving = false

	# The rear wheel rolls along the heading; the front swings around it.
	var travel := d.speed * dt
	var rear := global_position - forward() * HALF_BASE
	if grounded:
		heading = wrapf(heading - travel * d.curvature, -PI, PI)
	rear += forward() * travel
	var target := rear + forward() * HALF_BASE
	var before := global_position
	_move(target - global_position)
	var moved := (global_position - before) * Vector3(1, 0, 1)
	distance += moved.length()
	wheel_angle = fmod(wheel_angle + travel / BikeDynamics.WHEEL_RADIUS, TAU)

	_probe_wheels()
	var slope_velocity := d.speed * tan(pitch)
	var front_hit := front_wheel.settle(dt, d.speed, slope_velocity)
	var rear_hit := rear_wheel.settle(dt, d.speed, slope_velocity)
	d.edge_force = _edge_force(front_wheel) + _edge_force(rear_wheel)
	_report_bump(front_hit, true)
	_report_bump(rear_hit, false)
	_update_surface()
	_apply_pose()


func _probe_wheels() -> void:
	var space := get_world_3d().direct_space_state
	front_wheel.probe(space, global_position + forward() * HALF_BASE, forward())
	rear_wheel.probe(space, global_position - forward() * HALF_BASE, forward())


## Climbing over an edge costs speed: the contact point ahead of the axle pushes back.
func _edge_force(wheel: WheelContact) -> float:
	if not wheel.on_ground or wheel.ground - wheel.height < 0.004:
		return 0.0
	var ahead := wheel.contact_ahead * signf(dynamics.speed)
	if ahead < 0.05:
		return 0.0
	var angle := asin(clampf(ahead / WheelContact.RADIUS, 0.0, 0.95)) - pitch
	var force := 0.5 * BikeDynamics.MASS * BikeDynamics.GRAVITY * tan(clampf(angle, 0.0, 1.1))
	# At walking pace the rider lifts the bars over the edge.
	return minf(force, 520.0) * smoothstep(0.6, 3.0, absf(dynamics.speed)) * 0.55


func _report_bump(hit: float, front: bool) -> void:
	if hit < 0.35:
		return
	var strength := clampf(hit / 4.0, 0.0, 1.0)
	_body_velocity += strength * (0.55 if front else 0.4)
	if _bump_cooldown <= 0.0:
		_bump_cooldown = 0.07
		bumped.emit(strength, front)


func _update_surface() -> void:
	var wheel := rear_wheel
	var found: StringName = surface
	if wheel.has_ground and wheel.collider and wheel.collider.has_meta(&"surface"):
		found = wheel.collider.get_meta(&"surface")
	elif _world and _world.has_method("surface_at"):
		found = _world.surface_at(global_position)
	surface = found


func _wetness() -> float:
	return Weather.wetness


func _apply_pose() -> void:
	var rise := front_wheel.height - rear_wheel.height
	pitch = atan2(rise, BikeDynamics.WHEELBASE)
	var props := Surfaces.props(surface)
	var grain: float = props.grain
	var fade := smoothstep(0.5, 4.0, absf(dynamics.speed))
	var bump: float = _noise.get_noise_1d(distance / grain) * props.rough * fade
	roughness = lerpf(roughness, props.rough * fade, 0.1)
	global_position.y = (front_wheel.height + rear_wheel.height) * 0.5 + bump
	global_basis = Basis(Vector3.UP, heading) * Basis(Vector3.RIGHT, pitch + bump * 0.6)
	# Speed reacts to the hill, not to each stone.
	_grade_smooth = lerpf(_grade_smooth, clampf(sin(pitch), -0.45, 0.45), 0.10)


func _move(motion: Vector3) -> void:
	for i in 3:
		if motion.length_squared() < 1e-10:
			return
		var hit := move_and_collide(motion, false, 0.02, true)
		if hit == null:
			return
		var body := hit.get_collider()
		if body is CollisionObject3D and (body.collision_layer & PROP_MASK) != 0:
			_push_prop(body, hit)
			motion = hit.get_remainder() * 0.95
			continue
		var normal := (hit.get_normal() * Vector3(1, 0, 1))
		if normal.length_squared() < 0.04:
			global_position.y += 0.01
			motion = hit.get_remainder()
			continue
		normal = normal.normalized()
		_deflect(normal, hit)
		motion = hit.get_remainder().slide(normal)


## Knocks a light prop out of the way and keeps rolling.
func _push_prop(body: Object, hit: KinematicCollision3D) -> void:
	var direction := forward() * signf(dynamics.speed)
	var into := -direction.dot(hit.get_normal())
	if body is RigidBody3D and into * absf(dynamics.speed) > 0.3:
		var impulse := direction * maxf(absf(dynamics.speed), 0.5) * minf(body.mass, 30.0) * 0.6
		body.apply_impulse(impulse, hit.get_position() - body.global_position)
	dynamics.speed *= 0.985
	if _bump_cooldown <= 0.0:
		_bump_cooldown = 0.15
		bumped.emit(0.2, true)


## Glancing contact turns the bike along the obstacle; a head-on hit stops it with a small rebound.
func _deflect(normal: Vector3, hit: KinematicCollision3D) -> void:
	var d := dynamics
	var direction := forward() * signf(d.speed)
	var into := -direction.dot(normal)
	if into <= 0.0 or absf(d.speed) < 0.01:
		return
	var impact := into * absf(d.speed)
	if impact > 0.4:
		collided.emit(clampf(impact / 7.0, 0.05, 1.0))
		_body_velocity -= minf(impact * 0.06, 0.4)
	var body := hit.get_collider()
	if body is Node and (body as Node).has_meta(&"map_boundary") and _boundary_cooldown <= 0.0:
		_boundary_cooldown = 4.5
		boundary_reached.emit()
	if body is RigidBody3D:
		(body as RigidBody3D).apply_central_impulse(-normal * impact * minf(body.mass, 40.0))
	if into > 0.8:
		d.speed = -minf(0.5, impact * 0.12) * signf(d.speed) if impact > 1.0 else 0.0
		d.effort = 0.0
		d.curvature = 0.0
		d.curvature_rate = 0.0
		return
	d.speed *= 1.0 - 0.75 * into * into - 0.05 * into
	var along := direction.slide(normal).normalized() * signf(d.speed)
	var turn := wrapf(atan2(-along.x, -along.z) - heading, -PI, PI)
	heading = wrapf(heading + clampf(turn, -0.12, 0.12), -PI, PI)
	d.curvature *= 0.5


## Arms and legs soak up bumps: a damped spring between bike and rider.
func _update_body(delta: float) -> void:
	_body_velocity += (-body_sag * 210.0 - _body_velocity * 17.0) * delta
	body_sag = clampf(body_sag - _body_velocity * delta, -0.07, 0.07)


func _check_rescue(delta: float) -> void:
	var grounded := front_wheel.has_ground and rear_wheel.has_ground
	_air_time = 0.0 if front_wheel.on_ground or rear_wheel.on_ground else _air_time + delta
	if _air_time > 2.5 or global_position.y < -60.0:
		recover()
		return
	_safe_timer += delta
	if _safe_timer < SAFE_INTERVAL:
		return
	_safe_timer = 0.0
	var level := absf(pitch) < 0.25 and surface not in [&"grass", &"water", &"dirt"]
	if grounded and level and _air_time == 0.0 and dynamics.speed > 0.8:
		if _safe_spots.is_empty() or _safe_spots[-1].origin.distance_to(global_position) > 3.0:
			_safe_spots.append(global_transform)
			if _safe_spots.size() > 30:
				_safe_spots.pop_front()
