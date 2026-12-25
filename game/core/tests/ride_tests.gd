extends Node3D
## Drives the real bike through the real physics server and measures it.
##   godot --headless --fixed-fps 60 --path game res://core/tests/ride_tests.tscn
## Prints one line per measurement and exits with 1 if any is out of range.

const DT := 1.0 / 60.0

var bike: Bike
var course: TestCourse
var _failures := 0
var _bumps := 0
var _results := {}


func _ready() -> void:
	Bindings.install()
	course = TestCourse.new()
	add_child(course)
	_flat(Vector3(0, 199.5, 3000), Vector3(4000, 1, 5000), 0.0)
	_flat(Vector3(6000, 199.5, 0), Vector3(200, 1, 6000), 0.05)
	bike = Bike.new()
	bike.player_control = false
	add_child(bike)
	bike.bumped.connect(func(_s: float, _f: bool) -> void: _bumps += 1)
	await _ticks(3)
	await _run()
	print("RIDE TESTS: %d failed" % _failures)
	if OS.has_environment("RIDE_RESULTS"):
		var file := FileAccess.open(OS.get_environment("RIDE_RESULTS"), FileAccess.WRITE)
		file.store_string(JSON.stringify(_results, "\t"))
		file.close()
	get_tree().quit(1 if _failures else 0)


func _flat(at: Vector3, size: Vector3, slope: float) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = at
	body.rotation.x = atan(slope)
	body.set_meta(&"surface", &"asphalt")
	add_child(body)


func _ticks(count: int) -> void:
	for i in count:
		await get_tree().physics_frame


func _clear() -> void:
	var d := bike.dynamics
	d.in_pedal = 0.0
	d.in_sprint = false
	d.in_front_brake = 0.0
	d.in_rear_brake = 0.0
	d.in_steer = 0.0
	d.in_walk_back = false
	d.brake_assist = true
	d.auto_shift = true


func _start(kmh := 0.0, at := Vector3(0, 200, 5000), yaw := 0.0) -> void:
	_clear()
	bike.place(at, yaw, kmh / 3.6)
	bike.surface = &"asphalt"
	bike.dynamics.holding = kmh == 0.0
	bike.dynamics.gear = 1
	for i in 7:
		if bike.dynamics.wheel_cadence_rpm() > 80.0:
			bike.dynamics.gear += 1
	bike.distance = 0.0
	_bumps = 0
	await _ticks(2)


func _check(label: String, value: float, low: float, high: float, unit: String) -> void:
	var ok := value >= low and value <= high
	_results[label] = {value = snappedf(value, 0.01), min = low, max = high, unit = unit, ok = ok}
	if not ok:
		_failures += 1
	print("%s  %-44s %8.2f %-5s (%.1f to %.1f)" % ["ok  " if ok else "FAIL", label, value, unit, low, high])


func _run() -> void:
	await _test_speed()
	await _test_coast()
	await _test_brakes()
	await _test_turns()
	await _test_slopes()
	await _test_plaza()
	await _test_walls()
	await _test_course_lap()


func _hold_until(condition: Callable, limit: float) -> float:
	var time := 0.0
	while time < limit and not condition.call():
		await _ticks(1)
		time += DT
	return time


func _test_speed() -> void:
	var d := bike.dynamics
	await _start()
	d.in_pedal = 1.0
	var t10 := await _hold_until(func() -> bool: return bike.speed_kmh() >= 10.0, 20)
	_check("0 to 10 km/h", t10, 1.2, 3.2, "s")
	_check("0 to 20 km/h", t10 + await _hold_until(func() -> bool: return bike.speed_kmh() >= 20.0, 30), 4.0, 11.0, "s")
	await _ticks(60 * 45)
	_check("cruise speed, W held", bike.speed_kmh(), 26.0, 31.0, "km/h")
	_check("cruise cadence", d.cadence_rpm(), 60.0, 95.0, "rpm")
	d.in_sprint = true
	_check("cruise to 38 km/h sprinting", await _hold_until(func() -> bool: return bike.speed_kmh() >= 38.0, 30), 2.0, 9.0, "s")
	await _ticks(60 * 20)
	_check("top speed, sprint", bike.speed_kmh(), 39.0, 46.0, "km/h")
	await _start()
	d.auto_shift = false
	d.gear = 1
	d.in_pedal = 1.0
	await _ticks(60 * 15)
	_check("spin-out speed in gear 1", bike.speed_kmh(), 12.0, 19.0, "km/h")
	await _start()
	d.auto_shift = false
	d.gear = 8
	d.in_pedal = 1.0
	_check("0 to 10 km/h in gear 8", await _hold_until(func() -> bool: return bike.speed_kmh() >= 10.0, 20), 3.0, 9.0, "s")


func _test_coast() -> void:
	await _start(25.0)
	var from := bike.global_position
	await _hold_until(func() -> bool: return bike.speed_kmh() < 10.0, 200)
	_check("coast 25 to 10 km/h", bike.global_position.distance_to(from), 90.0, 220.0, "m")
	await _hold_until(func() -> bool: return bike.speed_kmh() < 0.1, 200)
	_check("coast 25 to 0 km/h", bike.global_position.distance_to(from), 140.0, 320.0, "m")
	await _ticks(60)
	_check("standing still, drift", bike.speed_kmh(), 0.0, 0.0, "km/h")


func _brake_from(kmh: float, front: float, rear: float, assist := true) -> float:
	await _start(kmh)
	var from := bike.global_position
	bike.dynamics.in_front_brake = front
	bike.dynamics.in_rear_brake = rear
	bike.dynamics.brake_assist = assist
	await _hold_until(func() -> bool: return bike.speed_kmh() < 0.1, 60)
	return bike.global_position.distance_to(from)


func _test_brakes() -> void:
	_check("regular brake from 25 km/h", await _brake_from(25, 0.36, 0.58), 6.0, 11.0, "m")
	_check("hard brake from 25 km/h", await _brake_from(25, 1.0, 0.8), 4.0, 6.5, "m")
	_check("hard brake from 40 km/h", await _brake_from(40, 1.0, 0.8), 10.0, 16.0, "m")
	_check("front only from 25 km/h", await _brake_from(25, 0.8, 0.0), 5.0, 9.5, "m")
	_check("rear only from 25 km/h (slides)", await _brake_from(25, 0.0, 1.0, false), 7.5, 15.0, "m")
	Weather.wetness = 1.0
	_check("hard brake from 25 km/h, wet", await _brake_from(25, 1.0, 0.8), 5.5, 9.5, "m")
	Weather.wetness = 0.0


func _test_turns() -> void:
	var d := bike.dynamics
	for case: Array in [[8.0, 2.2, 3.2], [15.0, 3.5, 5.5], [20.0, 6.0, 8.5], [25.0, 9.5, 13.0], [35.0, 18.0, 26.0]]:
		await _start(case[0])
		d.in_steer = 1.0
		var lean_time := 0.0
		var peak := 0.0
		var settled := 0.0
		for i in 120:
			d.speed = case[0] / 3.6
			await _ticks(1)
			peak = maxf(peak, d.lean)
			settled = d.lean
			if lean_time == 0.0 and i > 1 and d.curvature > 0.63 * 1.0 / case[1] * 0.75:
				lean_time = (i + 1) * DT
		_check("turn radius at %d km/h" % case[0], 1.0 / d.curvature, case[1], case[2], "m")
		_check("  lean", rad_to_deg(d.lean), 1.0, 28.0, "deg")
		_check("  lean overshoot", rad_to_deg(peak - settled), 0.0, 1.0, "deg")
		_check("  time to build the turn", lean_time, 0.1, 0.65, "s")
	await _start(25.0)
	d.in_steer = 1.0
	await _ticks(60)
	d.in_steer = 0.0
	var time := await _hold_until(func() -> bool: return absf(rad_to_deg(d.lean)) < 1.0, 5)
	_check("time to straighten at 25 km/h", time, 0.3, 1.0, "s")
	await _start(25.0)
	d.in_steer = 1.0
	await _ticks(3)
	_check("lean 50 ms after a key press", rad_to_deg(d.lean), 0.0, 1.5, "deg")


func _test_slopes() -> void:
	var d := bike.dynamics
	var on_slope := func(z: float) -> Vector3: return Vector3(6000, 200.0 - z * 0.05, z)
	# The 5% slope rises towards -Z.
	await _start(20.0, on_slope.call(2500.0))
	d.in_pedal = 1.0
	await _ticks(60 * 40)
	_check("5% climb, W held", bike.speed_kmh(), 11.0, 18.0, "km/h")
	d.in_sprint = true
	await _ticks(60 * 20)
	_check("5% climb, sprint", bike.speed_kmh(), 22.0, 34.0, "km/h")
	await _start(5.0, on_slope.call(-2500.0), PI)
	d.in_pedal = 0.0
	await _ticks(60 * 60)
	_check("5% descent, coasting", bike.speed_kmh(), 36.0, 48.0, "km/h")
	await _start(0.0, on_slope.call(0.0), PI)
	await _ticks(120)
	_check("parked on 5%, roll", bike.distance, 0.0, 0.01, "m")


func _test_plaza() -> void:
	var d := bike.dynamics
	for i in 3:
		await _start(18.0, Vector3(24 + i * 6, 0.2, 2), 0.0)
		var top_y := bike.global_position.y
		var worst := 0.0
		d.in_pedal = 0.4
		for t in 110:
			await _ticks(1)
			worst = maxf(worst, bike.global_position.y - top_y)
		_check("%d cm kerb at 18 km/h, speed after" % (5 * (i + 1)), bike.speed_kmh(), 11.0, 24.0, "km/h")
		_check("  highest point above ground", worst * 100, 4.0 * (i + 1), 5.0 * (i + 1) + 14.0, "cm")
		_check("  sideways drift", absf(bike.global_position.x - (24 + i * 6)), 0.0, 0.05, "m")
	await _start(0.0, Vector3(36, 0.2, -4.7), 0.0)
	d.in_pedal = 1.0
	await _ticks(60 * 5)
	_check("15 cm kerb from standstill, progress", bike.distance, 6.0, 60.0, "m")
	await _start(20.0, Vector3(46, 0.2, 14), 0.0)
	var speed_before := bike.speed_kmh()
	await _ticks(60 * 5)
	_check("20 seams coasting, speed lost", speed_before - bike.speed_kmh(), 0.0, 6.0, "km/h")
	await _start(22.0, Vector3(76, 0.2, 4), 0.0)
	d.in_pedal = 1.0
	await _ticks(60 * 4)
	_check("ramp and 70 cm drop, landed at", bike.global_position.y, 0.05, 0.2, "m")
	_check("  speed after", bike.speed_kmh(), 12.0, 34.0, "km/h")
	await _start(15.0, Vector3(24, 0.2, 20), 0.0)
	await _ticks(60)
	_check("steel plates, 2 cm edges, speed after", bike.speed_kmh(), 11.0, 15.0, "km/h")


func _test_walls() -> void:
	var d := bike.dynamics
	# Head-on into the building block's west face at x = 86.
	await _start(25.0, Vector3(74, 0.2, -50), -PI / 2.0)
	d.in_pedal = 1.0
	await _ticks(60 * 4)
	_check("wall head-on, nose stays outside", bike.global_position.x, 82.0, 85.3, "m")
	_check("  height unchanged", bike.global_position.y, 0.08, 0.2, "m")
	d.in_pedal = 0.0
	await _ticks(30)
	d.in_walk_back = true
	await _ticks(90)
	_check("  can back away", 85.2 - bike.global_position.x, 0.8, 4.0, "m")
	# Glancing hit at 20 degrees: keep rolling along the wall.
	await _start(20.0, Vector3(84.0, 0.2, -40), -deg_to_rad(20.0))
	d.in_pedal = 1.0
	await _ticks(60 * 2)
	_check("wall at 20 degrees, speed kept", bike.speed_kmh(), 10.0, 26.0, "km/h")
	_check("  still outside", bike.global_position.x, 80.0, 86.0, "m")
	# Cones never stop the bike.
	await _start(20.0, Vector3(32.4, 0.2, -47), 0.0)
	await _ticks(60 * 3)
	_check("through cones, speed after", bike.speed_kmh(), 15.0, 20.0, "km/h")


## Follows the course with a simple look-ahead steering driver, using only the player's inputs.
func _test_course_lap() -> void:
	var d := bike.dynamics
	await _start(0.0, TestCourse.START, 0.0)
	var driver := CourseDriver.new(bike, course)
	driver.lane = 1.8
	var length := course.path_length()
	var worst_gap := 0.0
	var worst_offset := 0.0
	var air := 0
	var stalled := 0.0
	var time := 0.0
	while driver.travelled < length and time < 260.0:
		driver.steer(DT)
		await _ticks(1)
		time += DT
		var gap := bike.front_wheel.ground - bike.front_wheel.height
		worst_gap = maxf(worst_gap, gap)
		worst_offset = maxf(worst_offset, driver.offset_error)
		if not bike.front_wheel.on_ground and not bike.rear_wheel.on_ground:
			air += 1
		stalled = stalled + DT if d.speed < 0.5 else 0.0
	_check("lap completed", driver.travelled / length * 100.0, 100.0, 102.0, "%")
	_check("lap time", time, 60.0, 200.0, "s")
	_check("worst line error", worst_offset, 0.0, 2.0, "m")
	_check("deepest wheel penetration", worst_gap * 100.0, 0.0, 3.0, "cm")
	_check("ticks with both wheels off the ground", air, 0.0, 12.0, "")
	_check("bumps reported on the lap", _bumps, 0.0, 40.0, "")
