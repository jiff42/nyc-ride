class_name WheelContact
extends RefCounted
## One wheel rolling over the ground. Samples the ground under the rim so the axle
## follows kerbs, seams and holes the way a round wheel does.

const RADIUS := BikeDynamics.WHEEL_RADIUS
const SAMPLES: Array[float] = [-0.27, -0.16, -0.07, 0.0, 0.07, 0.16, 0.24, 0.30]
const PROBE_UP := 0.75
const PROBE_DOWN := 1.6

## Height of the tyre's lowest point.
var height := 0.0
var velocity := 0.0
var ground := 0.0
var on_ground := true
var has_ground := false
## Horizontal offset of the touching point ahead of the axle.
var contact_ahead := 0.0
var surface: StringName = &"asphalt"
var normal := Vector3.UP
var collider: Object

var _query := PhysicsRayQueryParameters3D.new()


func setup(mask: int, exclude: Array[RID]) -> void:
	_query.collision_mask = mask
	_query.exclude = exclude


func place(y: float) -> void:
	height = y
	ground = y
	velocity = 0.0
	on_ground = true


func probe(space: PhysicsDirectSpaceState3D, axle: Vector3, forward: Vector3) -> void:
	has_ground = false
	var best := -INF
	for offset in SAMPLES:
		var from := Vector3(axle.x, height + PROBE_UP, axle.z) + forward * offset
		_query.from = from
		_query.to = from + Vector3.DOWN * (PROBE_UP + PROBE_DOWN)
		var hit := space.intersect_ray(_query)
		if hit.is_empty():
			continue
		var rise: float = hit.position.y + sqrt(RADIUS * RADIUS - offset * offset) - RADIUS
		if rise > best:
			best = rise
			contact_ahead = offset
			normal = hit.normal
			if hit.collider != collider or not has_ground:
				collider = hit.collider
		has_ground = true
	ground = best if has_ground else -INF


## Moves the wheel vertically. Returns the upward speed of a hit, 0 when rolling smoothly.
func settle(dt: float, speed: float, slope_velocity: float) -> float:
	velocity -= BikeDynamics.GRAVITY * dt
	var next := height + velocity * dt
	on_ground = has_ground and next <= ground + 0.004
	if not on_ground:
		height = next
		return 0.0
	var climb := minf(ground - height, maxf(1.6, absf(speed) * 1.3) * dt)
	var rate := climb / dt
	height += climb
	# Tyre and arms absorb most of a hit; only a small hop is left.
	velocity = slope_velocity + clampf((rate - slope_velocity) * 0.22, 0.0, 0.7)
	if height > ground:
		velocity = minf(velocity, slope_velocity)
	return maxf(0.0, rate - slope_velocity)
