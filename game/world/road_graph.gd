class_name RoadGraph
extends RefCounted
## Compact runtime loader for game/world/data/roads.bin (magic "NYRG", version 1).
## Format produced by tools/map/roads.py.

const MAGIC := "NYRG"
const CLASSES: Array[StringName] = [
	&"avenue", &"street", &"local", &"service", &"drive", &"highway",
	&"cycleway", &"path", &"bridleway", &"pedestrian", &"sidewalk", &"crossing", &"steps",
]
const SURFACES: Array[StringName] = [&"asphalt", &"concrete", &"park_path", &"dirt"]

var loaded := false
var nodes := PackedVector3Array()
var node_signals := PackedInt32Array()
var edges_i := PackedInt32Array()       ## stride 13: a,b,pt_off,pt_len,ln_off,ln_len,cls,oneway,fac,surf,name_idx,elevated,speed_mph
var edges_f := PackedFloat32Array()     ## stride 4: width,length,trim0,trim1
var points := PackedVector3Array()
var lanes := PackedFloat32Array()       ## stride 4: offset,width,dir_sgn,kind (0=lane,1=bike,2=park)
var crosswalks_f := PackedFloat32Array()## stride 5: x0,z0,x1,z1,width
var crosswalks_i := PackedInt32Array()  ## stride 2: flags(1=marked|2=sig),edge_id
var walk_nodes := PackedFloat32Array()  ## stride 2: x,z
var walk_edges := PackedInt32Array()    ## stride 5: a,b,wp_off,wp_len,cls
var walk_points := PackedVector3Array()
var names := PackedStringArray()


static func load_from(path := "res://world/data/roads.bin") -> RoadGraph:
	var g := RoadGraph.new()
	if not FileAccess.file_exists(path):
		push_warning("RoadGraph: missing " + path)
		return g
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_warning("RoadGraph: cannot open " + path)
		return g
	var magic := f.get_buffer(4).get_string_from_ascii()
	var ver := f.get_32()
	if magic != MAGIC or ver != 1:
		push_warning("RoadGraph: bad header %s v%d" % [magic, ver])
		return g
	var n_nodes := f.get_32()
	g.nodes = f.get_buffer(n_nodes * 4).to_vector3_array()
	var n_sig := f.get_32()
	g.node_signals = f.get_buffer(n_sig * 4).to_int32_array()
	var n_ei := f.get_32()
	g.edges_i = f.get_buffer(n_ei * 4).to_int32_array()
	var n_ef := f.get_32()
	g.edges_f = f.get_buffer(n_ef * 4).to_float32_array()
	var n_pts := f.get_32()
	g.points = f.get_buffer(n_pts * 4).to_vector3_array()
	var n_ln := f.get_32()
	g.lanes = f.get_buffer(n_ln * 4).to_float32_array()
	var n_cf := f.get_32()
	g.crosswalks_f = f.get_buffer(n_cf * 4).to_float32_array()
	var n_ci := f.get_32()
	g.crosswalks_i = f.get_buffer(n_ci * 4).to_int32_array()
	var n_wn := f.get_32()
	g.walk_nodes = f.get_buffer(n_wn * 4).to_float32_array()
	var n_we := f.get_32()
	g.walk_edges = f.get_buffer(n_we * 4).to_int32_array()
	var n_wp := f.get_32()
	g.walk_points = f.get_buffer(n_wp * 4).to_vector3_array()
	var nb := f.get_32()
	var raw_names := f.get_buffer(nb).get_string_from_utf8()
	g.names = raw_names.split("\n")
	g.loaded = true
	return g


func edge_count() -> int:
	return edges_i.size() / 13


func lane_count() -> int:
	return lanes.size() / 4


func crosswalk_count() -> int:
	return crosswalks_i.size() / 2


func walk_edge_count() -> int:
	return walk_edges.size() / 5


func edge_name(edge_id: int) -> String:
	var idx := edges_i[edge_id * 13 + 10]
	return names[idx] if idx >= 0 and idx < names.size() else ""


func edge_class(edge_id: int) -> StringName:
	var idx := edges_i[edge_id * 13 + 6]
	return CLASSES[idx] if idx >= 0 and idx < CLASSES.size() else &"street"


func edge_surface(edge_id: int) -> StringName:
	var idx := edges_i[edge_id * 13 + 9]
	return SURFACES[idx] if idx >= 0 and idx < SURFACES.size() else &"asphalt"


## Returns {position: Vector3, heading: float, edge_id: int, name: String, surface: StringName}
## using the game's heading convention (0 = north / -Z, +PI/2 = west or wrapf(atan2(-dir.x, -dir.z))).
func nearest_point(pos: Vector3, rideable_only := true) -> Dictionary:
	if not loaded or edge_count() == 0:
		return {}
	var best_d2 := INF
	var best_p := pos
	var best_dir := Vector3.FORWARD
	var best_edge := -1
	var p2 := Vector2(pos.x, pos.z)
	for e in edge_count():
		var base := e * 13
		var cls := edges_i[base + 6]
		if rideable_only and cls > 6 and cls != 4: # motor roads + drive + cycleway
			continue
		var p_off := edges_i[base + 2]
		var p_len := edges_i[base + 3]
		if p_len < 2:
			continue
		for k in p_len - 1:
			var a3 := points[p_off + k]
			var b3 := points[p_off + k + 1]
			var a2 := Vector2(a3.x, a3.z)
			var b2 := Vector2(b3.x, b3.z)
			var ab := b2 - a2
			var len2 := ab.length_squared()
			var t := clampf((p2 - a2).dot(ab) / len2, 0.0, 1.0) if len2 > 1e-6 else 0.0
			var q2 := a2 + ab * t
			var d2 := q2.distance_squared_to(p2)
			if d2 < best_d2:
				best_d2 = d2
				best_p = a3.lerp(b3, t)
				var dir3 := (b3 - a3) * Vector3(1.0, 0.0, 1.0)
				if dir3.length_squared() > 1e-6:
					best_dir = dir3.normalized()
				best_edge = e
	if best_edge < 0:
		return {}
	return {
		"position": best_p,
		"heading": atan2(-best_dir.x, -best_dir.z),
		"edge_id": best_edge,
		"name": edge_name(best_edge),
		"surface": edge_surface(best_edge),
	}
