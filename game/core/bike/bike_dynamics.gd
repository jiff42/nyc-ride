class_name BikeDynamics
extends RefCounted
## Longitudinal and steering dynamics of a bicycle and rider, independent of the scene.
## Speed is in m/s along the heading. Curvature is in 1/m, positive to the right.

const GRAVITY := 9.81
const MASS := 86.0
## Extra mass equivalent of the spinning wheels.
const WHEEL_INERTIA := 2.2
const WHEELBASE := 1.05
const WHEEL_RADIUS := 0.34
const AIR := 0.5 * 1.2

## Metres travelled per crank revolution, gears 1 to 8.
const GEARS: Array[float] = [2.3, 2.85, 3.5, 4.2, 5.0, 5.9, 6.9, 8.0]

const POWER := 205.0
const POWER_SPRINT := 540.0
const TORQUE := 68.0
const TORQUE_SPRINT := 112.0
const CDA := 0.46
const SPIN_OUT_LOW := 108.0
const SPIN_OUT_HIGH := 132.0

const SHIFT_UP_RPM := 86.0
const SHIFT_DOWN_RPM := 61.0
const SHIFT_TIME := 0.22

const FRONT_BRAKE := 4.7
const REAR_BRAKE := 3.1
## Rear share of the static load, including the rider moving back under braking.
const REAR_LOAD := 0.64
const COM_HEIGHT_RATIO := 1.0

const MIN_RADIUS := 2.3
const LATERAL_ACCEL := 4.6
const LATERAL_ACCEL_SPRINT := 3.6
const LEAN_RATE := 1.9
const WALK_BACK_SPEED := 1.1

var speed := 0.0
var curvature := 0.0
var curvature_rate := 0.0
var lean := 0.0
var steer_angle := 0.0

var gear := 1
var auto_shift := true
var shift_timer := 0.0
var shift_cooldown := 0.0

var effort := 0.0
var sprint := 0.0
var crank_angle := 0.0
var crank_speed := 0.0
var driving := false
var front_brake := 0.0
var rear_brake := 0.0
var skid := 0.0
var holding := true
var accel := 0.0

# Inputs, set by the owner before each step.
var in_pedal := 0.0
var in_sprint := false
var in_front_brake := 0.0
var in_rear_brake := 0.0
var in_steer := 0.0
var in_walk_back := false
## Rear brake modulated to keep the wheel just rolling. Off for a deliberate rear-only slide.
var brake_assist := true

# Environment, set by the owner before each step.
var grade := 0.0
var rolling := 0.006
var grip := 0.85
var wetness := 0.0
var edge_force := 0.0

var _steer := 0.0

signal shifted(gear: int)


func reset(new_speed := 0.0) -> void:
	speed = new_speed
	curvature = 0.0
	curvature_rate = 0.0
	lean = 0.0
	steer_angle = 0.0
	effort = 0.0
	sprint = 0.0
	crank_speed = 0.0
	front_brake = 0.0
	rear_brake = 0.0
	skid = 0.0
	_steer = 0.0
	accel = 0.0
	edge_force = 0.0
	holding = is_zero_approx(new_speed)


func cadence_rpm() -> float:
	return crank_speed * 60.0 / TAU


func wheel_cadence_rpm(in_gear := gear) -> float:
	return absf(speed) / GEARS[in_gear - 1] * 60.0


func effective_grip() -> float:
	return grip * lerpf(1.0, 0.72, wetness)


func request_shift(direction: int) -> void:
	_set_gear(gear + direction)


func step(dt: float) -> void:
	_update_controls(dt)
	if auto_shift:
		_auto_shift(dt)
	shift_timer = maxf(0.0, shift_timer - dt)
	_step_steering(dt)
	_step_speed(dt)


func _update_controls(dt: float) -> void:
	var pedal := in_pedal if in_front_brake + in_rear_brake < 0.05 else 0.0
	effort = move_toward(effort, pedal, dt * (2.6 if pedal > effort else 7.0))
	sprint = move_toward(sprint, 1.0 if in_sprint and pedal > 0.1 else 0.0, dt * 2.2)
	front_brake = move_toward(front_brake, in_front_brake, dt * (4.5 if in_front_brake > front_brake else 9.0))
	rear_brake = move_toward(rear_brake, in_rear_brake, dt * (5.0 if in_rear_brake > rear_brake else 9.0))


func _set_gear(value: int) -> void:
	value = clampi(value, 1, GEARS.size())
	if value == gear:
		return
	gear = value
	shift_timer = SHIFT_TIME
	shifted.emit(gear)


func _auto_shift(dt: float) -> void:
	shift_cooldown -= dt
	if shift_cooldown > 0.0:
		return
	var rpm := wheel_cadence_rpm()
	var up_at := SHIFT_UP_RPM + 12.0 * sprint + 60.0 * maxf(0.0, grade)
	var down_at := SHIFT_DOWN_RPM + 8.0 * sprint
	if rpm > up_at and gear < GEARS.size():
		_set_gear(gear + 1)
		shift_cooldown = 0.55
	elif rpm < down_at and gear > 1:
		_set_gear(gear - 1)
		shift_cooldown = 0.35 if speed > 1.0 else 0.12


func _step_steering(dt: float) -> void:
	var v := absf(speed)
	# Key presses become a hand movement: quick at walking pace, calmer at speed.
	var turning_in := absf(in_steer) > absf(_steer) and in_steer * _steer >= 0.0
	var rate := lerpf(4.6, 2.9, smoothstep(2.0, 10.0, v)) if turning_in else lerpf(6.0, 4.6, smoothstep(2.0, 10.0, v))
	_steer = move_toward(_steer, in_steer, rate * dt)

	var lateral_limit := lerpf(LATERAL_ACCEL, LATERAL_ACCEL_SPRINT, sprint)
	var tyre_limit := effective_grip() * GRAVITY
	var braking := minf(absf(minf(accel, 0.0)), tyre_limit * 0.95)
	lateral_limit = minf(lateral_limit, 0.8 * sqrt(tyre_limit * tyre_limit - braking * braking))
	var tightest := 1.0 / MIN_RADIUS
	# Smooth minimum of the steering lock and the lateral limit.
	var by_grip := lateral_limit / maxf(v * v, 0.01)
	var limit := 1.0 / pow(pow(1.0 / tightest, 3.0) + pow(1.0 / by_grip, 3.0), 1.0 / 3.0)
	var shaped := signf(_steer) * pow(absf(_steer), 1.25)
	var target := shaped * limit

	# Second-order follow gives the turn-in its weight without overshoot.
	var omega := lerpf(9.0, 7.0, smoothstep(3.0, 12.0, v))
	var wanted_rate := curvature_rate + (omega * omega * (target - curvature) - 2.0 * omega * curvature_rate) * dt
	# How fast the bike can roll limits how fast a turn can build at speed.
	var max_rate := minf(1.6, LEAN_RATE * GRAVITY / maxf(v * v, 0.5))
	curvature_rate = clampf(wanted_rate, -max_rate, max_rate)
	curvature = clampf(curvature + curvature_rate * dt, -tightest, tightest)

	if skid > 0.05 and v > 2.0:
		curvature += signf(curvature) * skid * 0.10 * dt

	lean = atan(speed * speed * curvature / GRAVITY)
	var counter := curvature_rate * smoothstep(3.0, 7.0, v) * 0.06
	steer_angle = atan(WHEELBASE * (curvature - counter))


func _step_speed(dt: float) -> void:
	var weight := MASS * GRAVITY
	var cosine := sqrt(maxf(0.0, 1.0 - grade * grade))
	var inertia := MASS + WHEEL_INERTIA
	var braking_input := maxf(in_front_brake, in_rear_brake)

	# A stopped rider holds the bike with a foot down, also on a slope.
	if holding:
		speed = 0.0
		accel = 0.0
		_spin_crank(dt, false)
		if in_pedal > 0.0 and braking_input < 0.05:
			holding = false
		elif in_walk_back:
			holding = false
		else:
			return

	if in_walk_back and speed <= 0.05:
		var walk := move_toward(speed, -WALK_BACK_SPEED, 1.6 * dt)
		accel = (walk - speed) / dt
		speed = walk
		_spin_crank(dt, false)
		return
	if speed < 0.0:
		speed = move_toward(speed, 0.0, 3.0 * dt)
		accel = 0.0
		_spin_crank(dt, false)
		if speed == 0.0 and in_pedal <= 0.0:
			holding = true
		return

	var drive := _drive_force(dt)
	var v := speed
	var drag_area := CDA + 0.03 * sprint - 0.03 * (1.0 - effort)
	var resist := AIR * drag_area * v * v
	resist += (rolling + 0.0015 * wetness) * weight * cosine * minf(1.0, v / 0.25)
	resist += edge_force

	var free_accel := (drive - resist - weight * grade) / inertia
	var brake := _brake_decel(maxf(0.0, -free_accel))
	var next := v + free_accel * dt
	if brake > 0.0:
		next = maxf(0.0, next - brake * dt) if next > 0.0 else 0.0
	accel = lerpf(accel, (next - v) / dt, minf(1.0, 18.0 * dt))
	speed = next
	if speed <= 0.12 and effort < 0.05 and (braking_input > 0.05 or absf(grade) < 0.012 or free_accel < 0.0):
		speed = 0.0
		holding = true
	elif speed < 0.0:
		speed = 0.0
		if in_pedal <= 0.0:
			holding = true


func _drive_force(dt: float) -> float:
	driving = _spin_crank(dt, effort > 0.02)
	if not driving:
		return 0.0
	var rpm := wheel_cadence_rpm()
	var power := lerpf(POWER, POWER_SPRINT, sprint) * effort
	var torque := lerpf(TORQUE, TORQUE_SPRINT, sprint) * effort * clampf(1.15 - rpm / 220.0, 0.0, 1.0)
	var by_torque := torque * TAU / GEARS[gear - 1]
	var by_power := power / maxf(speed, 0.4)
	var force := minf(by_torque, by_power)
	force *= 1.0 - smoothstep(SPIN_OUT_LOW, SPIN_OUT_HIGH, rpm)
	if shift_timer > 0.0:
		force *= 0.4
	# Legs push hardest with the cranks level.
	return force * (1.0 + 0.28 * cos(2.0 * crank_angle))


## Turns the crank and returns true when it drives the wheel.
func _spin_crank(dt: float, pedalling: bool) -> bool:
	var wheel_rate := maxf(speed, 0.0) / GEARS[gear - 1] * TAU
	if pedalling:
		var target := minf(wheel_rate, SPIN_OUT_HIGH * TAU / 60.0)
		crank_speed = move_toward(crank_speed, target, 34.0 * dt)
	else:
		crank_speed = move_toward(crank_speed, 0.0, 26.0 * dt)
		# Coast with the cranks level, the natural resting position.
		if crank_speed < 1.2 and speed > 0.6:
			var level := roundf(crank_angle / PI) * PI
			crank_angle = lerpf(crank_angle, level, 1.0 - exp(-4.0 * dt))
	crank_angle = fmod(crank_angle + crank_speed * dt, TAU)
	return pedalling and crank_speed >= wheel_rate * 0.96


func _brake_decel(other_decel: float) -> float:
	if front_brake <= 0.0 and rear_brake <= 0.0:
		skid = move_toward(skid, 0.0, 0.08)
		return 0.0
	var mu := effective_grip()
	var pads := lerpf(1.0, 0.55, wetness)
	var lateral := speed * speed * absf(curvature)
	var along := sqrt(maxf(0.0, pow(mu * GRAVITY, 2.0) - lateral * lateral)) / (mu * GRAVITY)
	var tip_limit := REAR_LOAD * GRAVITY / COM_HEIGHT_RATIO * 0.96
	# Two passes settle the weight transfer.
	var total := other_decel
	var front := 0.0
	var rear := 0.0
	var rear_wanted := rear_brake * REAR_BRAKE * pads
	for i in 2:
		var front_load := (1.0 - REAR_LOAD) * GRAVITY + total * COM_HEIGHT_RATIO
		var rear_load := maxf(0.0, REAR_LOAD * GRAVITY - total * COM_HEIGHT_RATIO)
		front = minf(front_brake * FRONT_BRAKE * pads, 0.95 * mu * front_load * along)
		rear = minf(rear_wanted, mu * rear_load * along)
		total = minf(front + rear + other_decel, tip_limit)
	var slip := clampf((rear_wanted - rear) / maxf(rear_wanted, 0.01), 0.0, 1.0)
	if brake_assist:
		slip *= 0.35
	elif slip > 0.05:
		rear *= 0.85
	skid = move_toward(skid, slip if speed > 0.8 else 0.0, 0.08)
	return maxf(0.0, minf(front + rear, tip_limit))
