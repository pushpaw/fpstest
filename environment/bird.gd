class_name Bird
extends Node3D

const DESPAWN_DISTANCE := 320.0
const GLIDE_DIHEDRAL := 0.18

var _speed: float = 10.0
var _goal: Vector3 = Vector3.ZERO
var _cruise_y: float = 80.0
var _heading_yaw: float = 0.0
var _flapping: bool = false
var _state_timer: float = 3.0
var _flap_phase: float = 0.0
var _flap_amount: float = 0.0
var _wander_phase: float = 0.0
var _seed: float = 0.0

var _shoulder_r: Node3D
var _elbow_r: Node3D
var _shoulder_l: Node3D
var _elbow_l: Node3D


func _ready() -> void:
	_seed = randf_range(0.0, TAU)
	_state_timer = randf_range(2.0, 5.0)
	_build_mesh()


func setup(start_pos: Vector3, goal: Vector3, speed: float) -> void:
	global_position = start_pos
	_cruise_y = start_pos.y
	_goal = goal
	_goal.y = _cruise_y
	_speed = speed
	var to_goal := goal - start_pos
	to_goal.y = 0.0
	if to_goal.length_squared() > 0.001:
		_heading_yaw = atan2(to_goal.x, to_goal.z)
		rotation.y = _heading_yaw


func _build_mesh() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.07, 0.07, 0.09, 1.0)
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(0.09, 0.07, 0.36)
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = body_mesh
	body.material_override = mat
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(body)
	var tail_mesh := BoxMesh.new()
	tail_mesh.size = Vector3(0.2, 0.02, 0.14)
	var tail := MeshInstance3D.new()
	tail.name = "Tail"
	tail.mesh = tail_mesh
	tail.material_override = mat
	tail.position = Vector3(0.0, 0.0, -0.24)
	tail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(tail)
	_shoulder_r = _build_arm(1.0, mat)
	_shoulder_l = _build_arm(-1.0, mat)


func _build_arm(side: float, mat: Material) -> Node3D:
	var shoulder := Node3D.new()
	shoulder.name = "ShoulderR" if side > 0.0 else "ShoulderL"
	add_child(shoulder)
	var inner_mesh := BoxMesh.new()
	inner_mesh.size = Vector3(0.45, 0.03, 0.15)
	var inner := MeshInstance3D.new()
	inner.mesh = inner_mesh
	inner.material_override = mat
	inner.position = Vector3(side * 0.225, 0.0, 0.0)
	inner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shoulder.add_child(inner)
	var elbow := Node3D.new()
	elbow.name = "Elbow"
	elbow.position = Vector3(side * 0.45, 0.0, 0.0)
	shoulder.add_child(elbow)
	var outer_mesh := BoxMesh.new()
	outer_mesh.size = Vector3(0.45, 0.025, 0.11)
	var outer := MeshInstance3D.new()
	outer.mesh = outer_mesh
	outer.material_override = mat
	outer.position = Vector3(side * 0.225, 0.0, 0.0)
	outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	elbow.add_child(outer)
	if side > 0.0:
		_elbow_r = elbow
	else:
		_elbow_l = elbow
	return shoulder


func _process(delta: float) -> void:
	_state_timer -= delta
	if _state_timer <= 0.0:
		_flapping = not _flapping
		_state_timer = randf_range(3.0, 4.0) if _flapping else randf_range(4.0, 6.0)
	_flap_amount = move_toward(_flap_amount, 1.0 if _flapping else 0.0, delta / 0.4)
	if _flapping:
		_flap_phase += delta * TAU * 2.2
	var shoulder_angle := GLIDE_DIHEDRAL + _flap_amount * sin(_flap_phase) * 0.55
	var elbow_angle := shoulder_angle + _flap_amount * (sin(_flap_phase - 0.7) * 0.7 + 0.15)
	if _shoulder_r != null:
		_shoulder_r.rotation.z = shoulder_angle
		_elbow_r.rotation.z = elbow_angle
	if _shoulder_l != null:
		_shoulder_l.rotation.z = -shoulder_angle
		_elbow_l.rotation.z = -elbow_angle
	var to_goal := _goal - global_position
	to_goal.y = 0.0
	if to_goal.length_squared() > 0.01:
		var target_yaw := atan2(to_goal.x, to_goal.z)
		_heading_yaw = lerp_angle(_heading_yaw, target_yaw, clampf(delta * 0.5, 0.0, 1.0))
	_wander_phase += delta * 0.23
	var heading := _heading_yaw + sin(_wander_phase * 1.7 + _seed) * 0.12
	rotation.y = heading
	var forward := Vector3(sin(heading), 0.0, cos(heading))
	global_position += forward * _speed * delta
	global_position.y = _cruise_y + sin(_wander_phase * 2.3 + _seed) * 0.8
	if Vector2(global_position.x, global_position.z).length() > DESPAWN_DISTANCE:
		queue_free()
