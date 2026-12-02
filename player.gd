extends CharacterBody3D
## First-person player controller. We handle mouse look, WASD movement, jumping,
## crouching, and the input locks that dialogue/inventory use to take control.

signal health_changed(health: float, max_health: float)
signal damaged(amount: float, attacker: Node)
signal died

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
@export_range(1.0, 10000.0, 1.0) var max_health: float = 100.0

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
var _death_pivot: Node3D
var _death_tween: Tween
var health: float = 0.0
var _dead: bool = false
var input_locked: bool = false
var crouch_locked: bool = false
## Set by the interactor while RMB is rotating a held item/corpse, so mouse
## motion turns the object instead of the camera.
var mouse_look_locked: bool = false
var external_speed_multiplier: float = 1.0

func _ready() -> void:
	add_to_group("player")
	# AI uses this group when looking for things it can see.
	add_to_group("perception_targets")
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_shape = collision.shape as CylinderShape3D
	health = max_health
	_eye_height = standing_eye_height
	camera.position = Vector3(0.0, 0.0, -camera_forward_offset)
	_apply_crouch_shape()
	_setup_player_body()

func set_input_locked(locked: bool) -> void:
	# Death is a terminal lock: late close/deferred callbacks must not unlock us.
	if _dead and not locked:
		return
	input_locked = locked
	if locked and not _dead:
		mouse_look_locked = false

func set_mouse_look_locked(locked: bool) -> void:
	if _dead and not locked:
		return
	mouse_look_locked = locked

func set_crouch_locked(locked: bool) -> void:
	if _dead and not locked:
		return
	crouch_locked = locked

func is_input_locked() -> bool:
	return input_locked

func set_external_speed_multiplier(value: float) -> void:
	external_speed_multiplier = clampf(value, 0.01, 1.0)

func get_crouch_amount() -> float:
	return _crouch_amount

func get_eye_height() -> float:
	return _eye_height

func get_health() -> float:
	return health

func get_max_health() -> float:
	return max_health

func is_alive() -> bool:
	return not _dead and health > 0.0

func is_dead() -> bool:
	return _dead

## Combat damage entry point. The attacker is accepted for parity with Entity so
## AI, traps, and scripted damage can all use the same call shape.
func take_damage(amount: float, attacker: Node = null) -> float:
	if amount <= 0.0 or _dead:
		return 0.0
	var before := health
	health = maxf(health - amount, 0.0)
	var applied := before - health
	if applied > 0.0:
		health_changed.emit(health, max_health)
		damaged.emit(applied, attacker)
		if health <= 0.0:
			_die()
	return applied

func heal(amount: float) -> float:
	if amount <= 0.0 or _dead or health <= 0.0:
		return 0.0
	var before := health
	health = minf(health + amount, max_health)
	var applied := health - before
	if applied > 0.0:
		health_changed.emit(health, max_health)
	return applied

func set_health(value: float) -> void:
	if _dead:
		return
	var clamped := clampf(value, 0.0, max_health)
	if is_equal_approx(clamped, health):
		return
	health = clamped
	health_changed.emit(health, max_health)
	if health <= 0.0:
		_die()

## The player body has one body-wide DamageRegion, so the multiplier only matters
## if that scene changes later. Keeping the method makes the player work with the
## same hitscan/region lookup as NPCs.
func apply_region_damage(region, base_damage: float, _hit_position: Vector3 = Vector3.ZERO, attacker: Node = null) -> float:
	if region == null:
		return 0.0
	return take_damage(base_damage * maxf(region.damage_multiplier, 0.0), attacker)

func _die() -> void:
	if _dead:
		return
	_dead = true
	health = 0.0
	velocity = Vector3.ZERO
	input_locked = true
	crouch_locked = true
	mouse_look_locked = true
	_apply_death_pose()
	died.emit()

## Mirror the NPC death pose: rotate the visual body and camera 90 degrees to the
## right around a foot-level pivot. The camera keeps its current local transform
## until the pivot rotates it with the body. No respawn is wired yet.
func _apply_death_pose() -> void:
	if _death_pivot != null:
		return
	var has_body := _player_body != null and is_instance_valid(_player_body)
	var has_camera := camera != null and is_instance_valid(camera)
	if not has_body and not has_camera:
		return
	_death_pivot = Node3D.new()
	_death_pivot.name = "DeathPivot"
	_death_pivot.position = Vector3(0.0, -_eye_height, 0.0)
	add_child(_death_pivot)
	if has_body:
		_player_body.reparent(_death_pivot, true)
		_player_body.position = Vector3.ZERO
	if has_camera:
		camera.reparent(_death_pivot, true)
	_death_tween = create_tween()
	_death_tween.tween_property(_death_pivot, "rotation:z", -PI * 0.5, 0.6)
	_death_tween.set_trans(Tween.TRANS_CUBIC)
	_death_tween.set_ease(Tween.EASE_OUT)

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
	if event is InputEventMouseMotion and not mouse_look_locked and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		_pitch = clampf(_pitch - event.relative.y * mouse_sensitivity, -PI / 2.0 + 0.01, PI / 2.0 - 0.01)
		camera.rotation.x = _pitch
	elif event is InputEventMouseButton and event.pressed and Input.get_mouse_mode() == Input.MOUSE_MODE_VISIBLE:
		# Click back into the game after closing a menu.
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

func _physics_process(delta: float) -> void:
	if _dead:
		# Keep falling to the floor, but no locomotion or crouch updates once dead.
		if not is_on_floor():
			velocity.y -= gravity * delta
		velocity.x = 0.0
		velocity.z = 0.0
		move_and_slide()
		return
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
	if _dead or _player_body == null or not is_instance_valid(_player_body):
		return
	var scale_factor := maxf(_eye_height / 1.5, 0.1)
	_player_body.position = Vector3(0.0, -_eye_height, 0.0)
	_player_body.scale = Vector3.ONE * scale_factor

func _get_floor_friction() -> float:
	return default_static_friction
