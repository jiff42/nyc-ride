class_name CourseDriver
extends RefCounted
## Rides the test course using only the inputs a player has. Used by tests and demo recordings.

var lane := 1.8
var sprint_on_straights := false
var travelled := 0.0
var offset_error := 0.0

var _bike: Bike
var _course: TestCourse
var _last := 0.0


func _init(bike: Bike, course: TestCourse) -> void:
	_bike = bike
	_course = course
	_last = course.curve.get_closest_offset(bike.global_position)


func steer(_delta: float) -> void:
	var curve := _course.curve
	var length := _course.path_length()
	var here := curve.get_closest_offset(_bike.global_position)
	var step := here - _last
	if step < -length * 0.5:
		step += length
	elif step > length * 0.5:
		step -= length
	travelled += step
	_last = here
	var d := _bike.dynamics
	var speed := d.speed
	var ahead := clampf(speed * 0.95, 3.0, 10.0)
	var target := _lane_point(fmod(here + ahead, length))
	offset_error = absf(_lane_offset(here) - lane)
	var to_target := target - _bike.global_position
	var side := to_target.dot(_bike.right())
	var wanted := 2.0 * side / maxf(to_target.length_squared(), 1.0)
	var available := minf(1.0 / BikeDynamics.MIN_RADIUS, BikeDynamics.LATERAL_ACCEL / maxf(speed * speed, 0.1))
	var push := clampf(wanted / available, -1.0, 1.0)
	d.in_steer = signf(push) * pow(absf(push), 0.8)

	var safe := 14.0
	for i in 12:
		var at := here + 2.0 + i * 2.5
		var a := _direction(fmod(at, length))
		var b := _direction(fmod(at + 4.0, length))
		var bend := absf(a.signed_angle_to(b, Vector3.UP)) / 4.0
		var corner := sqrt(3.2 / maxf(bend, 0.005))
		safe = minf(safe, sqrt(corner * corner + 2.0 * 2.2 * i * 2.5))
	d.in_pedal = 1.0 if speed < safe else 0.0
	d.in_sprint = sprint_on_straights and safe > 12.0
	var braking := speed > safe + 0.5
	d.in_front_brake = 0.36 if braking else 0.0
	d.in_rear_brake = 0.58 if braking else 0.0


func _direction(at: float) -> Vector3:
	var a := _course.curve.sample_baked(at, true)
	var b := _course.curve.sample_baked(fmod(at + 0.5, _course.path_length()), true)
	return ((b - a) * Vector3(1, 0, 1)).normalized()


func _lane_point(at: float) -> Vector3:
	var along := _direction(at)
	return _course.curve.sample_baked(at, true) + along.cross(Vector3.UP) * lane


func _lane_offset(at: float) -> float:
	var along := _direction(at)
	return (_bike.global_position - _course.curve.sample_baked(at, true)).dot(along.cross(Vector3.UP))
