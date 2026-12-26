class_name TrafficSignals
extends Node
## Deterministic Manhattan N-S / E-W traffic signal phase clock indexed by RoadGraph nodes.
## Cycle: 42 s (18 s NS green, 3 s NS amber, 18 s EW green, 3 s EW amber).

const CYCLE := 42.0
const GREEN_DUR := 18.0
const AMBER_DUR := 3.0

enum Light { GREEN, AMBER, RED }

var _time := 0.0
var _rg: RoadGraph


func setup(road_graph: RoadGraph) -> void:
	_rg = road_graph


func _process(delta: float) -> void:
	_time = fmod(_time + delta, CYCLE * 100.0)


func is_signalized(node_id: int) -> bool:
	return _rg != null and _rg.loaded and node_id >= 0 and node_id < _rg.node_signals.size() and _rg.node_signals[node_id] != 0


## Returns Light.GREEN / AMBER / RED for a vehicle approaching `node_id` traveling along `dir_xz`.
func state_for(node_id: int, dir_xz: Vector3) -> int:
	if not is_signalized(node_id):
		return Light.GREEN
	var is_ns := absf(dir_xz.z) >= absf(dir_xz.x)
	# Gentle staggered green-wave phase offset based on intersection position
	var npos := _rg.nodes[node_id]
	var phase := fposmod(_time + (npos.z * 0.06 + npos.x * 0.02), CYCLE)
	var ns_len := GREEN_DUR + AMBER_DUR
	if is_ns:
		if phase < GREEN_DUR:
			return Light.GREEN
		if phase < ns_len:
			return Light.AMBER
		return Light.RED
	else:
		var ep := phase - ns_len
		if ep >= 0.0 and ep < GREEN_DUR:
			return Light.GREEN
		if ep >= GREEN_DUR and ep < ns_len:
			return Light.AMBER
		return Light.RED


## True when pedestrians crossing along `cross_dir` have a safe green walk interval.
func ped_can_cross(node_id: int, cross_dir: Vector3) -> bool:
	if not is_signalized(node_id):
		return true
	return state_for(node_id, cross_dir) == Light.GREEN
