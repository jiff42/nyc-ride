class_name RiderIK
extends Node3D
## Loads rider_default.glb (with optional LOD1/LOD2) and drives procedural full-body IK
## in pure GDScript: feet locked to pedals (left foot plants when stopped), hands locked
## to handlebar grips with finger curl, pelvis/spine posture reacting to sprint, lean and braking.

const DEFAULT_MODEL_PATH := "res://assets/models/riders/rider_default.glb"

const FINGER_BONES_L: Array[StringName] = [
	&"LeftThumbMetacarpal", &"LeftThumbProximal", &"LeftThumbDistal",
	&"LeftIndexProximal", &"LeftIndexIntermediate", &"LeftIndexDistal",
	&"LeftMiddleProximal", &"LeftMiddleIntermediate", &"LeftMiddleDistal",
	&"LeftRingProximal", &"LeftRingIntermediate", &"LeftRingDistal",
	&"LeftLittleProximal", &"LeftLittleIntermediate", &"LeftLittleDistal",
]

const FINGER_BONES_R: Array[StringName] = [
	&"RightThumbMetacarpal", &"RightThumbProximal", &"RightThumbDistal",
	&"RightIndexProximal", &"RightIndexIntermediate", &"RightIndexDistal",
	&"RightMiddleProximal", &"RightMiddleIntermediate", &"RightMiddleDistal",
	&"RightRingProximal", &"RightRingIntermediate", &"RightRingDistal",
	&"RightLittleProximal", &"RightLittleIntermediate", &"RightLittleDistal",
]

@export var model_path := DEFAULT_MODEL_PATH

var bike: Bike
var bike_visual: BikeVisual

var _model_root: Node3D
var _lod_roots: Array[Node3D] = []
var _skeleton: Skeleton3D
var _head_meshes: Array[GeometryInstance3D] = []
var _first_person := false

var _bones := {}
var _rest_global := {}
var _rest_local_rot := {}
var _rest_local_pos := {}
var _rest_lengths := {}

var _foot_down_blend := 1.0
var _sprint_smooth := 0.0
var _brake_smooth := 0.0
var _steer_smooth := 0.0
var _initialized_pose := false


func _ready() -> void:
	top_level = true
	if model_path != "" and _model_root == null:
		load_model(model_path)


func setup(target_bike: Bike, target_visual: BikeVisual) -> void:
	bike = target_bike
	bike_visual = target_visual
	if bike:
		_foot_down_blend = 1.0 if bike.dynamics.holding else 0.0
	_sync_transform()


func has_model() -> bool:
	return _model_root != null and _skeleton != null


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
	_model_root.name = "RiderLOD0"
	add_child(_model_root)
	_lod_roots.append(_model_root)

	var base := path.get_basename()
	var lod1_path := base + "_lod1.glb"
	var lod2_path := base + "_lod2.glb"
	var has_lod1 := ResourceLoader.exists(lod1_path)
	var has_lod2 := ResourceLoader.exists(lod2_path)
	if has_lod1:
		_set_visibility_range(_model_root, 0.0, 22.0, 2.0)
		var l1 := _instantiate_lod(lod1_path, "RiderLOD1", 20.0, 65.0 if has_lod2 else 0.0, 2.0)
		if l1:
			_lod_roots.append(l1)
	if has_lod2:
		if not has_lod1:
			_set_visibility_range(_model_root, 0.0, 45.0, 3.0)
		var l2 := _instantiate_lod(lod2_path, "RiderLOD2", 62.0 if has_lod1 else 42.0, 0.0, 4.0)
		if l2:
			_lod_roots.append(l2)

	_skeleton = _find_skeleton(_model_root)
	_collect_head_meshes(_model_root)
	if _skeleton:
		_cache_rest_pose()
	set_first_person(_first_person)
	return _skeleton != null


func _clear_model() -> void:
	for r in _lod_roots:
		if is_instance_valid(r):
			r.queue_free()
	_lod_roots.clear()
	_model_root = null
	_skeleton = null
	_head_meshes.clear()
	_bones.clear()
	_rest_global.clear()
	_rest_local_rot.clear()
	_rest_local_pos.clear()
	_rest_lengths.clear()
	_initialized_pose = false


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


func _find_skeleton(root: Node) -> Skeleton3D:
	if root is Skeleton3D:
		return root as Skeleton3D
	for child in root.get_children():
		var found := _find_skeleton(child)
		if found:
			return found
	return null


func _collect_head_meshes(root: Node) -> void:
	if root is GeometryInstance3D:
		var n := String(root.name).to_lower()
		if n == "head" or n.begins_with("head") or n.contains("helmet") or n.contains("hair") or n.contains("glasses") or n.contains("face"):
			_head_meshes.append(root as GeometryInstance3D)
	for child in root.get_children():
		_collect_head_meshes(child)


func _cache_rest_pose() -> void:
	var count := _skeleton.get_bone_count()
	for i in count:
		var bname := StringName(_skeleton.get_bone_name(i))
		_bones[bname] = i
		_rest_global[i] = _skeleton.get_bone_global_rest(i)
		var local_rest := _skeleton.get_bone_rest(i)
		_rest_local_rot[i] = local_rest.basis.get_rotation_quaternion().normalized()
		_rest_local_pos[i] = local_rest.origin
	_cache_length(&"leg_l_1", &"LeftUpperLeg", &"LeftLowerLeg")
	_cache_length(&"leg_l_2", &"LeftLowerLeg", &"LeftFoot")
	_cache_length(&"leg_r_1", &"RightUpperLeg", &"RightLowerLeg")
	_cache_length(&"leg_r_2", &"RightLowerLeg", &"RightFoot")
	_cache_length(&"arm_l_1", &"LeftUpperArm", &"LeftLowerArm")
	_cache_length(&"arm_l_2", &"LeftLowerArm", &"LeftHand")
	_cache_length(&"arm_r_1", &"RightUpperArm", &"RightLowerArm")
	_cache_length(&"arm_r_2", &"RightLowerArm", &"RightHand")


func _cache_length(key: StringName, a_name: StringName, b_name: StringName) -> void:
	var a := _bone_idx(a_name)
	var b := _bone_idx(b_name)
	if a >= 0 and b >= 0:
		_rest_lengths[key] = (_rest_global[a] as Transform3D).origin.distance_to((_rest_global[b] as Transform3D).origin)


func _bone_idx(bname: StringName) -> int:
	return int(_bones.get(bname, -1))


func set_first_person(enabled: bool) -> void:
	_first_person = enabled
	var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if enabled else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for geo in _head_meshes:
		if is_instance_valid(geo):
			geo.cast_shadow = mode


func is_first_person() -> bool:
	return _first_person


func head_eye_transform() -> Transform3D:
	if _skeleton:
		var bone_name := &"Head" if _bones.has(&"Head") else (&"Neck" if _bones.has(&"Neck") else &"")
		if bone_name != &"":
			var idx := _bone_idx(bone_name)
			var skel_xf := _skeleton.global_transform
			var bone_global := skel_xf * _skeleton.get_bone_global_pose(idx)
			var fwd := -global_transform.basis.z
			var up := global_transform.basis.y
			var eye_pos := bone_global.origin + (up * 0.14 + fwd * 0.04 if bone_name == &"Head" else up * 0.27 + fwd * 0.06)
			return Transform3D(global_transform.basis, eye_pos)
	var base_xf := bike_visual.global_transform if bike_visual else (bike.render_transform() if bike else global_transform)
	return Transform3D(base_xf.basis, base_xf * Vector3(0.0, 1.50, -0.18))


func _process(delta: float) -> void:
	if bike == null:
		return
	_sync_transform()
	if _skeleton == null:
		return
	_solve_pose(delta)


func _sync_transform() -> void:
	if bike_visual:
		global_transform = bike_visual.global_transform
	elif bike:
		var xf := bike.render_transform()
		xf.basis = xf.basis * Basis(Vector3.BACK, -bike.render_lean())
		global_transform = xf


func _solve_pose(delta: float) -> void:
	var d := bike.dynamics
	var blend_rate := 1.0 - exp(-10.0 * delta) if _initialized_pose else 1.0
	_initialized_pose = true

	var target_foot_down := 1.0 if d.holding and absf(d.speed) < 0.25 else 0.0
	_foot_down_blend = lerpf(_foot_down_blend, target_foot_down, 1.0 - exp(-8.0 * delta))
	_sprint_smooth = lerpf(_sprint_smooth, d.sprint, blend_rate)
	var brake_target := clampf(maxf(d.front_brake, d.rear_brake), 0.0, 1.0)
	_brake_smooth = lerpf(_brake_smooth, brake_target, blend_rate)
	_steer_smooth = lerpf(_steer_smooth, d.steer_angle, blend_rate)

	var skel_inv := _skeleton.global_transform.affine_inverse()

	# Start from clean rest pose each frame so rotations never accumulate.
	for i in _skeleton.get_bone_count():
		_skeleton.set_bone_pose_rotation(i, _rest_local_rot[i])
		_skeleton.set_bone_pose_position(i, _rest_local_pos[i])

	var hips_idx := _bone_idx(&"Hips")
	if hips_idx >= 0:
		var saddle_world := _target_saddle_world()
		var saddle_skel := skel_inv * saddle_world
		var sway := sin(d.crank_angle) * (0.012 + _sprint_smooth * 0.055) * (1.0 - _foot_down_blend)
		var stand_lift := _sprint_smooth * 0.14
		var stand_fwd := -_sprint_smooth * 0.09
		var sag := bike.body_sag * 0.65
		var stop_drop := -_foot_down_blend * 0.03
		var hips_target := saddle_skel + Vector3(sway, 0.025 + stand_lift + sag + stop_drop, -0.065 + stand_fwd)
		_set_bone_global_origin(hips_idx, hips_target)
		var hip_roll := -sway * 1.4
		var hip_pitch := -(0.34 + _sprint_smooth * 0.10 + _brake_smooth * 0.05)
		var hip_delta := Basis(Vector3.BACK, hip_roll) * Basis(Vector3.RIGHT, hip_pitch)
		_set_bone_global_basis(hips_idx, hip_delta * (_rest_global[hips_idx] as Transform3D).basis.orthonormalized())

	# Spine / Chest / UpperChest lean forward naturally so hands lock solidly onto the grips.
	var total_forward := 0.58 + _sprint_smooth * 0.14 + _brake_smooth * 0.06 - _foot_down_blend * 0.02
	var counter_roll := sin(d.crank_angle) * (0.015 + _sprint_smooth * 0.06) * (1.0 - _foot_down_blend)
	_apply_spine_delta(&"Spine", Basis(Vector3.RIGHT, -total_forward * 0.40) * Basis(Vector3.BACK, counter_roll * 0.5))
	_apply_spine_delta(&"Chest", Basis(Vector3.RIGHT, -total_forward * 0.35) * Basis(Vector3.BACK, counter_roll * 0.5))
	_apply_spine_delta(&"UpperChest", Basis(Vector3.RIGHT, -total_forward * 0.25))
	_apply_spine_delta(&"LeftShoulder", Basis(Vector3.UP, 0.25) * Basis(Vector3.RIGHT, -0.14))
	_apply_spine_delta(&"RightShoulder", Basis(Vector3.UP, -0.25) * Basis(Vector3.RIGHT, -0.14))

	# Neck and head look level down the road and turn slightly into corners.
	var look_yaw := clampf(-_steer_smooth * 0.6 - d.lean * 0.35, -0.38, 0.38)
	var look_up := (0.34 + total_forward) * 0.78 + 0.10
	_apply_spine_delta(&"Neck", Basis(Vector3.UP, look_yaw * 0.4) * Basis(Vector3.RIGHT, look_up * 0.45))
	_apply_spine_delta(&"Head", Basis(Vector3.UP, look_yaw * 0.6) * Basis(Vector3.RIGHT, look_up * 0.55))

	# Legs: right foot locked to PedalTopR, left foot blends to ground when holding.
	var pedal_r_skel := skel_inv * _target_pedal_world(false)
	var pedal_l_skel := skel_inv * _target_pedal_world(true)
	var ground_l_skel := skel_inv * (global_transform * Vector3(-0.26, 0.02, -0.02))
	var foot_l_target := pedal_l_skel.lerp(ground_l_skel, _foot_down_blend)
	var ankle_offset := Vector3(0.0, 0.085, 0.03)

	_solve_two_bone(
		&"LeftUpperLeg", &"LeftLowerLeg", &"LeftFoot",
		foot_l_target + ankle_offset, Vector3(-0.18, 0.25, -1.0),
		float(_rest_lengths.get(&"leg_l_1", 0.43)),
		float(_rest_lengths.get(&"leg_l_2", 0.43))
	)
	_solve_two_bone(
		&"RightUpperLeg", &"RightLowerLeg", &"RightFoot",
		pedal_r_skel + ankle_offset, Vector3(0.18, 0.25, -1.0),
		float(_rest_lengths.get(&"leg_r_1", 0.43)),
		float(_rest_lengths.get(&"leg_r_2", 0.43))
	)
	_orient_foot(&"LeftFoot", Basis(Vector3.RIGHT, lerpf(-0.08, 0.0, _foot_down_blend)))
	_orient_foot(&"RightFoot", Basis(Vector3.RIGHT, -0.08))

	# Arms: hands locked cleanly to handlebar grips.
	var grip_l_skel := skel_inv * _target_grip_world(true)
	var grip_r_skel := skel_inv * _target_grip_world(false)
	_solve_two_bone(
		&"LeftUpperArm", &"LeftLowerArm", &"LeftHand",
		grip_l_skel, Vector3(-0.85, -0.45, 0.55),
		float(_rest_lengths.get(&"arm_l_1", 0.28)),
		float(_rest_lengths.get(&"arm_l_2", 0.26))
	)
	_solve_two_bone(
		&"RightUpperArm", &"RightLowerArm", &"RightHand",
		grip_r_skel, Vector3(0.85, -0.45, 0.55),
		float(_rest_lengths.get(&"arm_r_1", 0.28)),
		float(_rest_lengths.get(&"arm_r_2", 0.26))
	)
	# Orient palms downward over the horizontal grips so fingers wrap naturally.
	_orient_hand(&"LeftHand", true)
	_orient_hand(&"RightHand", false)

	_curl_fingers(FINGER_BONES_L, 0.58 + d.rear_brake * 0.22, -1.0)
	_curl_fingers(FINGER_BONES_R, 0.58 + d.front_brake * 0.22, 1.0)


func _target_saddle_world() -> Vector3:
	if bike_visual and bike_visual.saddle_top():
		return bike_visual.saddle_top().global_position
	return global_transform * Vector3(0.0, 0.95, 0.19)


func _target_grip_world(left: bool) -> Vector3:
	if bike_visual:
		var marker := bike_visual.grip_l() if left else bike_visual.grip_r()
		if marker:
			# Pull the wrist target slightly back toward the rider and down so the palm wraps around the grip.
			var b := bike_visual.global_basis
			return marker.global_position + b.z * 0.046 - b.y * 0.008
	var side := -0.29 if left else 0.29
	return global_transform * Vector3(side, 1.04, -0.34)


func _target_pedal_world(left: bool) -> Vector3:
	if bike_visual:
		var marker := bike_visual.pedal_top_l() if left else bike_visual.pedal_top_r()
		if marker:
			return marker.global_position
	var angle := bike.dynamics.crank_angle + (PI if left else 0.0)
	var side := -0.145 if left else 0.145
	var crank_len := 0.17
	var local_p := Vector3(side, 0.28 - sin(angle) * crank_len, -0.02 - cos(angle) * crank_len)
	return global_transform * local_p


func _apply_spine_delta(bname: StringName, delta_basis: Basis) -> void:
	var idx := _bone_idx(bname)
	if idx < 0:
		return
	var rest_b := (_rest_global[idx] as Transform3D).basis.orthonormalized()
	var parent_idx := _skeleton.get_bone_parent(idx)
	var parent_cur := _bone_global_basis(parent_idx)
	var parent_rest := (_rest_global[parent_idx] as Transform3D).basis.orthonormalized() if parent_idx >= 0 else Basis.IDENTITY
	var new_global := parent_cur * parent_rest.inverse() * delta_basis * rest_b
	_set_bone_global_basis(idx, new_global)


func _orient_foot(bname: StringName, tilt: Basis) -> void:
	var idx := _bone_idx(bname)
	if idx < 0:
		return
	var rest_b := (_rest_global[idx] as Transform3D).basis.orthonormalized()
	_set_bone_global_basis(idx, tilt * rest_b)


func _orient_hand(bname: StringName, left: bool) -> void:
	var idx := _bone_idx(bname)
	if idx < 0:
		return
	var rest_b := (_rest_global[idx] as Transform3D).basis.orthonormalized()
	var s := -1.0 if left else 1.0
	var tilt := Basis(Vector3.RIGHT, -0.35) * Basis(Vector3.UP, s * 0.15) * Basis(Vector3.BACK, s * 0.15)
	_set_bone_global_basis(idx, tilt * rest_b)


func _curl_fingers(names: Array[StringName], curl_amount: float, side_sign: float) -> void:
	for bname: StringName in names:
		var idx := _bone_idx(bname)
		if idx < 0:
			continue
		var s := String(bname)
		var angle := curl_amount
		if s.contains("Thumb"):
			angle = curl_amount * 0.55
		elif s.contains("Distal"):
			angle = curl_amount * 0.72
		elif s.contains("Intermediate"):
			angle = curl_amount * 0.88
		var rest_q := _rest_local_rot[idx] as Quaternion
		var curl_q := Quaternion(Vector3.RIGHT, -angle) if not s.contains("Thumb") else Quaternion(Vector3.UP, side_sign * angle * 0.5) * Quaternion(Vector3.RIGHT, -angle * 0.6)
		_skeleton.set_bone_pose_rotation(idx, (rest_q * curl_q).normalized())


func _solve_two_bone(
	a_name: StringName,
	b_name: StringName,
	c_name: StringName,
	target: Vector3,
	pole_dir: Vector3,
	l1: float,
	l2: float
) -> void:
	var a := _bone_idx(a_name)
	var b := _bone_idx(b_name)
	var c := _bone_idx(c_name)
	if a < 0 or b < 0 or c < 0 or l1 < 0.01 or l2 < 0.01:
		return

	var root := _skeleton.get_bone_global_pose(a).origin
	var to_target := target - root
	var min_d := maxf(absf(l1 - l2) + 0.005, 0.02)
	var max_d := maxf(min_d + 0.01, (l1 + l2) * 0.998)
	var raw_len := to_target.length()
	var dir := to_target / raw_len if raw_len > 1e-5 else Vector3.DOWN
	var dist := clampf(raw_len, min_d, max_d)

	var cos_a := clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))

	var bend := pole_dir - dir * pole_dir.dot(dir)
	if bend.length_squared() < 1e-6:
		bend = Vector3.FORWARD.cross(dir)
		if bend.length_squared() < 1e-6:
			bend = Vector3.RIGHT.cross(dir)
	bend = bend.normalized()

	var mid := root + dir * (l1 * cos_a) + bend * (l1 * sin_a)
	var end_pos := root + dir * dist

	var pa_r := (_rest_global[a] as Transform3D).origin
	var pb_r := (_rest_global[b] as Transform3D).origin
	var pc_r := (_rest_global[c] as Transform3D).origin
	var rest_dir_a := (pb_r - pa_r).normalized()
	var rest_dir_b := (pc_r - pb_r).normalized()
	var rest_basis_a := (_rest_global[a] as Transform3D).basis.orthonormalized()
	var rest_basis_b := (_rest_global[b] as Transform3D).basis.orthonormalized()

	var new_dir_a := (mid - root).normalized()
	var q_a := _quat_from_to(rest_dir_a, new_dir_a)
	var rot_a := Basis(q_a)
	var new_global_a := (rot_a * rest_basis_a).orthonormalized()
	_set_bone_global_basis(a, new_global_a)

	var carried_dir_b := (rot_a * rest_dir_b).normalized()
	var new_dir_b := (end_pos - mid).normalized()
	var q_b := _quat_from_to(carried_dir_b, new_dir_b)
	var new_global_b := (Basis(q_b) * rot_a * rest_basis_b).orthonormalized()
	_set_bone_global_basis(b, new_global_b)


func _bone_global_basis(idx: int) -> Basis:
	if idx < 0:
		return Basis.IDENTITY
	return _skeleton.get_bone_global_pose(idx).basis.orthonormalized()


func _set_bone_global_basis(idx: int, global_basis: Basis) -> void:
	var parent_idx := _skeleton.get_bone_parent(idx)
	var parent_basis := _bone_global_basis(parent_idx)
	var local_basis := parent_basis.inverse() * global_basis
	_skeleton.set_bone_pose_rotation(idx, local_basis.get_rotation_quaternion().normalized())


func _set_bone_global_origin(idx: int, global_origin: Vector3) -> void:
	var parent_idx := _skeleton.get_bone_parent(idx)
	var parent_xf := _skeleton.get_bone_global_pose(parent_idx) if parent_idx >= 0 else Transform3D.IDENTITY
	_skeleton.set_bone_pose_position(idx, parent_xf.affine_inverse() * global_origin)


func _quat_from_to(from_dir: Vector3, to_dir: Vector3) -> Quaternion:
	var f := from_dir.normalized()
	var t := to_dir.normalized()
	var dot := clampf(f.dot(t), -1.0, 1.0)
	if dot > 0.99999:
		return Quaternion.IDENTITY
	if dot < -0.99999:
		var axis := f.cross(Vector3.RIGHT)
		if axis.length_squared() < 1e-5:
			axis = f.cross(Vector3.UP)
		return Quaternion(axis.normalized(), PI)
	var cross := f.cross(t)
	return Quaternion(cross.x, cross.y, cross.z, 1.0 + dot).normalized()
