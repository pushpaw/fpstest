class_name ClimbComponent
extends Node

signal entered_climbing
signal exited_climbing

const TOP_EXIT_DURATION := 0.35
const TOP_EXIT_INWARD := 0.2
const TOP_EDGE_EPSILON := 0.05

@export var climb_speed: float = 2.0
@export var eye_height: float = 1.5

var _body: CharacterBody3D
var _climb_body: Node3D
var _climb_normal: Vector3 = Vector3.UP
var _climb_last_hit_point: Vector3 = Vector3.ZERO
var _climbing: bool = false
var _top_halt: bool = false
var _transition_active: bool = false
var _transition_is_descent: bool = false
var _transition_time: float = 0.0
var _exit_start: Vector3 = Vector3.ZERO
var _exit_control: Vector3 = Vector3.ZERO
var _exit_target: Vector3 = Vector3.ZERO


func setup(body: CharacterBody3D) -> void:
	_body = body


func is_climbing() -> bool:
	return _climbing


func is_top_halt() -> bool:
	return _top_halt


func is_transition_active() -> bool:
	return _transition_active


func climb_velocity_from_input(input: Vector2) -> Vector3:
	var frame := _get_frame()
	if frame.is_empty():
		return Vector3.ZERO
	var up: Vector3 = frame["up"]
	var right: Vector3 = frame["right"]
	return (right * input.x + up * input.y) * climb_speed


func try_enter(body: Node3D, point: Vector3, normal: Vector3) -> bool:
	if _climbing or _body == null or body == null or not is_instance_valid(body):
		return false
	var n := normal.normalized()
	if n.length_squared() < 0.0001 or absf(n.y) > 0.9:
		return false
	if body.has_method("is_climbable") and not bool(body.call("is_climbable")):
		return false
	if body.has_method("is_climbable_face") and not bool(body.call("is_climbable_face", n)):
		return false
	_climb_body = body
	_climb_normal = n
	_climb_last_hit_point = point
	_top_halt = false
	_transition_active = false
	_climbing = true
	_body.velocity = Vector3.ZERO
	_body.global_position = point + n * (_get_support_along(n) + 0.01)
	entered_climbing.emit()
	return true


func begin_descent(body: Node3D, edge_point: Vector3, normal: Vector3) -> bool:
	if _climbing or _transition_active or _body == null or body == null or not is_instance_valid(body):
		return false
	var n := normal.normalized()
	if n.length_squared() < 0.0001 or absf(n.y) > 0.7:
		return false
	if body.has_method("is_climbable") and not bool(body.call("is_climbable")):
		return false
	if body.has_method("is_climbable_face") and not bool(body.call("is_climbable_face", n)):
		return false
	_climb_body = body
	_climb_normal = n
	_climb_last_hit_point = edge_point
	_top_halt = false
	_exit_start = _body.global_position
	_exit_target = edge_point + n * (_get_support_along(n) + 0.01)
	_exit_target.y -= 0.05
	_exit_control = _exit_start + Vector3.UP * eye_height
	_transition_time = 0.0
	_transition_active = true
	_transition_is_descent = true
	_climbing = true
	_body.velocity = Vector3.ZERO
	entered_climbing.emit()
	return true


func exit_climbing(with_jump: bool, jump_speed: float = 0.0) -> void:
	if not _climbing:
		return
	_climbing = false
	_top_halt = false
	_transition_active = false
	_transition_is_descent = false
	_climb_body = null
	if _body != null and is_instance_valid(_body):
		_body.velocity = _climb_normal * jump_speed if with_jump else Vector3.ZERO
	exited_climbing.emit()


func update_climbing(delta: float, planar_velocity: Vector3) -> bool:
	if not _climbing:
		return false
	if _body == null or not is_instance_valid(_body) or not is_instance_valid(_climb_body):
		exit_climbing(false)
		return false
	if _transition_active:
		_advance_top_exit(delta)
		return _climbing
	var frame := _get_frame()
	if frame.is_empty():
		exit_climbing(false)
		return false
	var up: Vector3 = frame["up"]
	var n: Vector3 = frame["normal"]
	if _top_halt:
		_body.velocity = Vector3.ZERO
		if planar_velocity.dot(up) > climb_speed * 0.5:
			_begin_top_exit()
		return true
	var v := planar_velocity - n * planar_velocity.dot(n)
	if v.length() > climb_speed:
		v = v.normalized() * climb_speed
	_body.velocity = v
	_body.move_and_slide()
	if not _resnap_climb():
		if v.dot(up) > climb_speed * 0.5:
			_top_halt = true
			_body.velocity = Vector3.ZERO
		else:
			exit_climbing(false)
	return _climbing


func _get_frame() -> Dictionary:
	var n := _climb_normal.normalized()
	if n.length_squared() < 0.0001:
		return {}
	var up := Vector3.UP - n * Vector3.UP.dot(n)
	if up.length_squared() < 0.01:
		return {}
	up = up.normalized()
	return {"normal": n, "up": up, "right": up.cross(n)}


func _resnap_climb() -> bool:
	var space := _body.get_world_3d().direct_space_state
	if space == null:
		return false
	var from := _body.global_position
	var query := PhysicsRayQueryParameters3D.create(from, from - _climb_normal * (_get_support_along(_climb_normal) + 0.8))
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [_body.get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return false
	var found := false
	var node := hit.get("collider") as Node
	while node != null:
		if node == _climb_body:
			found = true
			break
		node = node.get_parent()
	if not found:
		return false
	var hit_normal: Vector3 = hit.get("normal", _climb_normal)
	var hit_point: Vector3 = hit.get("position", from)
	var n := hit_normal.normalized()
	if n.length_squared() < 0.0001:
		return false
	_climb_last_hit_point = hit_point
	if n.y > 0.7:
		return false
	if _climb_body.has_method("is_climbable_face") and not bool(_climb_body.call("is_climbable_face", n)):
		return false
	_climb_normal = n
	_body.global_position = hit_point + n * (_get_support_along(n) + 0.01)
	return true


func _begin_top_exit() -> void:
	var n := _climb_normal.normalized()
	var base := _climb_last_hit_point
	var target := base - n * TOP_EXIT_INWARD
	target.y = base.y + eye_height + TOP_EDGE_EPSILON
	for offset in [TOP_EXIT_INWARD, 0.1, 0.0]:
		var candidate: Vector3 = base - n * float(offset)
		candidate.y = target.y
		if _is_climb_top_candidate(candidate):
			target = candidate
			break
	_exit_start = _body.global_position
	_exit_target = target
	_exit_control = _exit_start + Vector3.UP * eye_height
	_transition_time = 0.0
	_transition_active = true
	_top_halt = false
	_body.velocity = Vector3.ZERO


func _is_climb_top_candidate(candidate: Vector3) -> bool:
	var space := _body.get_world_3d().direct_space_state
	if space == null:
		return false
	var from := candidate + Vector3.UP * 1.0
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0)
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [_body.get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return false
	var hit_normal: Vector3 = hit.get("normal", Vector3.ZERO)
	if hit_normal.normalized().y < 0.7:
		return false
	var node := hit.get("collider") as Node
	while node != null:
		if node == _climb_body:
			return true
		node = node.get_parent()
	return false


func _advance_top_exit(delta: float) -> void:
	_transition_time += delta / TOP_EXIT_DURATION
	var t := clampf(_transition_time, 0.0, 1.0)
	var e := t * t * (3.0 - 2.0 * t)
	var a := _exit_start.lerp(_exit_control, e)
	var b := _exit_control.lerp(_exit_target, e)
	_body.global_position = a.lerp(b, e)
	if t >= 1.0:
		if _transition_is_descent:
			_transition_is_descent = false
			_transition_active = false
			_body.velocity = Vector3.ZERO
		else:
			exit_climbing(false)


static func resolve_climb_face_normal(body: Node3D, hit_point: Vector3) -> Vector3:
	if body != null and body.has_method("get_climb_face_normal"):
		var face: Variant = body.call("get_climb_face_normal")
		if face is Vector3 and (face as Vector3).length_squared() > 0.0001:
			return (face as Vector3).normalized()
	var collision := DropUtil.find_collision_shape_node(body)
	if collision == null or not (collision.shape is BoxShape3D):
		var d := hit_point - body.global_position
		d.y = 0.0
		return d.normalized() if d.length_squared() > 0.0001 else Vector3.FORWARD
	var box := collision.shape as BoxShape3D
	var aabb := collision.global_transform * AABB(-box.size * 0.5, box.size)
	var center := aabb.get_center()
	var delta_x := hit_point.x - center.x
	var delta_z := hit_point.z - center.z
	if absf(delta_x) > absf(delta_z):
		return Vector3(signf(delta_x), 0, 0)
	return Vector3(0, 0, signf(delta_z))


static func compute_top_edge_point(body: Node3D, hit_point: Vector3, face_normal: Vector3) -> Vector3:
	var collision := DropUtil.find_collision_shape_node(body)
	if collision == null or not (collision.shape is BoxShape3D):
		return hit_point
	var box := collision.shape as BoxShape3D
	var aabb := collision.global_transform * AABB(-box.size * 0.5, box.size)
	var f := face_normal.normalized()
	var plane_offset := -INF
	for x in [aabb.position.x, aabb.end.x]:
		for y in [aabb.position.y, aabb.end.y]:
			for z in [aabb.position.z, aabb.end.z]:
				plane_offset = maxf(plane_offset, Vector3(x, y, z).dot(f))
	var target := hit_point
	target.y = aabb.end.y
	target += f * (plane_offset - target.dot(f))
	return target


func _get_support_along(normal: Vector3) -> float:
	var collision := _body.get_node_or_null("Collision") as CollisionShape3D if _body != null else null
	if collision == null or collision.shape == null:
		return 0.3
	var extents := DropUtil.get_shape_extents(collision.shape)
	if extents.is_zero_approx():
		return 0.3
	var local_normal := (collision.global_transform.basis.inverse() * normal).normalized()
	return absf(local_normal.x) * extents.x + absf(local_normal.y) * extents.y + absf(local_normal.z) * extents.z
