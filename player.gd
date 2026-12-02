extends CharacterBody3D
## First-person player controller. We handle mouse look, WASD movement, jumping,
## crouching, and the input locks that dialogue/inventory use to take control.

@export var max_speed: float = 5.0
@export_range(0.1, 1.0, 0.01) var walk_speed_multiplier: float = 0.5
@export var acceleration: float = 40.0
@export var air_acceleration_multiplier: float = 0.5
@export var jump_velocity: float = 4.0
@export var gravity: float = 9.8
@export var mouse_sensitivity: float = 0.0025
## Push the camera slightly forward so looking down clears the placeholder chest.
@export var camera_forward_offset: float = 0.10
@export var default_static_friction: float = 1.5
@export var standing_eye_height: float = 1.5
@export var headroom: float = 0.1
@export var crouch_height_reduction: float = 0.75
@export var crouch_transition_time: float = 0.2
@export var crouch_speed_multiplier: float = 0.6
@export var crouch_toggle: bool = false
@export var ground_grace_time: float = 0.15
@export_range(0.0, 1.0, 0.01) var albedo: float = 0.5
@export var self_luminous: bool = false
## First-person placeholder body. A dedicated scene (not the NPC body) so it can
## omit AI cameras and per-part damage regions.
@export var player_body_scene: PackedScene = preload("res://entities/player_body.tscn")
@export var show_player_body: bool = true

@onready var camera: Camera3D = $Camera
@onready var collision: CollisionShape3D = $Collision

var _pitch: float = 0.0
var _crouch_amount: float = 0.0
var _crouch_target: bool = false
var _crouch_toggled: bool = false
var _eye_height: float = 0.0
var _ground_grace: float = 0.0
var _shape: CylinderShape3D
var _player_body: Node3D
var input_locked: bool = false
var crouch_locked: bool = false
var external_speed_multiplier: float = 1.0

func _ready() -> void:
	add_to_group("player")
	# AI uses this group when looking for things it can see.
	add_to_group("perception_targets")
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_shape = collision.shape as CylinderShape3D
	_eye_height = standing_eye_height
	camera.position = Vector3(0.0, 0.0, -camera_forward_offset)
	_apply_crouch_shape()
	_setup_player_body()

func set_input_locked(locked: bool) -> void:
	input_locked = locked

func set_crouch_locked(locked: bool) -> void:
	crouch_locked = locked

func is_input_locked() -> bool:
	return input_locked

func set_external_speed_multiplier(value: float) -> void:
	external_speed_multiplier = clampf(value, 0.01, 1.0)

func get_crouch_amount() -> float:
	return _crouch_amount

func get_eye_height() -> float:
	return _eye_height

func get_perception_tags() -> Array[StringName]:
	return [&"humanoid", &"player"]

func get_visual_size() -> float:
	return standing_eye_height + headroom

func get_albedo() -> float:
	return albedo

func is_self_luminous() -> bool:
	return self_luminous

## Four light samples: head/eye, left torso, right torso, and legs.
func get_illumination_points() -> Array[Vector3]:
	var basis := global_transform.basis
	var origin := global_position
	var points: Array[Vector3] = []
	points.append(origin + basis * Vector3(0.0, 0.05, 0.0))
	points.append(origin + basis * Vector3(-0.3, -0.55, 0.0))
	points.append(origin + basis * Vector3(0.3, -0.55, 0.0))
	points.append(origin + basis * Vector3(0.0, -1.15, 0.0))
	return points

func _unhandled_input(event: InputEvent) -> void:
	if input_locked:
		return
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		_pitch = clampf(_pitch - event.relative.y * mouse_sensitivity, -PI / 2.0 + 0.01, PI / 2.0 - 0.01)
		camera.rotation.x = _pitch
	elif event is InputEventMouseButton and event.pressed and Input.get_mouse_mode() == Input.MOUSE_MODE_VISIBLE:
		# Click back into the game after closing a menu.
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

func _physics_process(delta: float) -> void:
	# A tiny grace window keeps us "grounded" for a moment after stepping off a
	# ledge, which makes jumping and crouch checks feel less twitchy.
	if is_on_floor():
		_ground_grace = ground_grace_time
	else:
		_ground_grace = maxf(_ground_grace - delta, 0.0)
	var grounded := _ground_grace > 0.0

	_update_crouch(delta)

	if not is_on_floor():
		velocity.y -= gravity * delta

	if not input_locked and Input.is_action_just_pressed("jump") and grounded:
		velocity.y = jump_velocity
		_ground_grace = 0.0
		grounded = false

	var input_dir := Vector2.ZERO
	if not input_locked:
		input_dir = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()

	if direction != Vector3.ZERO:
		var current_acceleration := acceleration if grounded else acceleration * air_acceleration_multiplier
		velocity.x += direction.x * current_acceleration * delta
		velocity.z += direction.z * current_acceleration * delta
	elif grounded:
		# No input: bleed off horizontal speed using a simple friction value.
		var deceleration := _get_floor_friction() * gravity * delta
		velocity.x = move_toward(velocity.x, 0.0, deceleration)
		velocity.z = move_toward(velocity.z, 0.0, deceleration)

	# Walking caps at half running speed; crouching stacks on top of that.
	var walk_multiplier := walk_speed_multiplier if Input.is_action_pressed("walk") else 1.0
	var speed_limit := max_speed * walk_multiplier * external_speed_multiplier * lerpf(1.0, crouch_speed_multiplier, _crouch_amount)
	var horizontal := Vector2(velocity.x, velocity.z)
	if horizontal.length() > speed_limit:
		horizontal = horizontal.normalized() * speed_limit
		velocity.x = horizontal.x
		velocity.z = horizontal.y

	move_and_slide()

func _update_crouch(delta: float) -> void:
	if not crouch_locked and not input_locked:
		if crouch_toggle:
			if Input.is_action_just_pressed("crouch"):
				_crouch_toggled = not _crouch_toggled
			_crouch_target = _crouch_toggled
		else:
			_crouch_target = Input.is_action_pressed("crouch")

	var previous_amount := _crouch_amount
	var previous_eye_height := _eye_height
	var next_amount := move_toward(previous_amount, 1.0 if _crouch_target else 0.0, delta / crouch_transition_time)
	var next_eye_height := standing_eye_height - crouch_height_reduction * next_amount
	var height_gain := next_eye_height - previous_eye_height

	# Standing up under a low ceiling would clip us into it, so test first and
	# stay crouched if there is not enough room.
	if height_gain > 0.0 and _ground_grace > 0.0 and velocity.y <= 0.0:
		var full_gain := standing_eye_height - previous_eye_height
		if full_gain > 0.0 and test_move(global_transform, Vector3.UP * full_gain):
			next_amount = previous_amount
			next_eye_height = previous_eye_height
			height_gain = 0.0
		else:
			global_position.y += height_gain

	_crouch_amount = next_amount
	_eye_height = next_eye_height
	_apply_crouch_shape()

func _apply_crouch_shape() -> void:
	var body_height := _eye_height + headroom
	_shape.height = body_height
	# Keep the cylinder centered between the floor and eye height.
	collision.position.y = (headroom - _eye_height) * 0.5
	_update_player_body()

## Visual-only first-person body. Uses its own scene so it deliberately lacks an
## NPC camera and per-part hitboxes; it has a single body-wide DamageRegion and
## the head mesh is shadow-only in that scene.
func _setup_player_body() -> void:
	if not show_player_body or player_body_scene == null:
		return
	var body := player_body_scene.instantiate() as Node3D
	if body == null:
		return
	body.name = "PlayerBody"
	add_child(body)
	_player_body = body
	_update_player_body()

func _update_player_body() -> void:
	if _player_body == null or not is_instance_valid(_player_body):
		return
	var scale_factor := maxf(_eye_height / 1.5, 0.1)
	_player_body.position = Vector3(0.0, -_eye_height, 0.0)
	_player_body.scale = Vector3.ONE * scale_factor

func _get_floor_friction() -> float:
	return default_static_friction
