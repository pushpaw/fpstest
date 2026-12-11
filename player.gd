extends CharacterBody3D
## First-person player controller. We handle mouse look, WASD movement, jumping,
## crouching, and the input locks that dialogue/inventory use to take control.

signal health_changed(health: float, max_health: float)
signal damaged(amount: float, attacker: Node)
signal died

const SWIM_DRAG_DECELERATION := 12.0
const CAMERA_KEEP_OUT_DISTANCE := 0.1

@export var max_speed: float = 5.0
@export_range(0.1, 1.0, 0.01) var walk_speed_multiplier: float = 0.5
@export var acceleration: float = 40.0
@export var air_acceleration_multiplier: float = 0.5
@export var jump_velocity: float = 4.0
@export var step_height: float = 0.1
@export var climb_speed: float = 2.0
@export var gravity: float = 9.8
@export var fall_damage_safe_height: float = 5.0
@export var fall_damage_per_meter: float = 10.0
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
@onready var _equipment_component: EquipmentComponent = get_node_or_null("Equipment") as EquipmentComponent

var _pitch: float = 0.0
var _crouch_amount: float = 0.0
var _crouch_target: bool = false
var _crouch_toggled: bool = false
var _eye_height: float = 0.0
var _ground_grace: float = 0.0
var _airborne_speed_multiplier: float = 1.0
var _fall_peak_feet_y: float = 0.0
var _falling: bool = false
var _climb_component: ClimbComponent
var _in_water: bool = false
var _water_top_y: float = 0.0
var _is_swimming: bool = false
var _is_submerged: bool = false

const WET_HALF_LIFE_SECONDS := 45.0
const WET_EPSILON := 0.02
const DRIP_STILL_DELAY := 3.0
const DRIP_GROW_RATE := 0.7
const DRIP_MOVE_SPEED_MIN := 0.15
const DRIP_MAX_CLUSTERS_PER_SECOND := 16.0
const DRIP_RATE_EXPONENT := 2.0

var _wet_feet_level: float = 0.0
var _wet_body_level: float = 0.0
var _mud_feet_level: float = 0.0
var _blood_feet_level: float = 0.0
var _wet_time: float = -1.0
var _mud_time: float = -1.0
var _blood_time: float = -1.0
var _drip_credit: float = 0.0
var _still_wet_time: float = 0.0
var _standing_puddle: Puddle
var _water_liquid: PuddleLiquid
var _swim_stow_active: bool = false
var _shape: CylinderShape3D
var _player_body: Node3D
var _death_pivot: Node3D
var _death_tween: Tween
var _camera_keep_out: Area3D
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
	_climb_component = ClimbComponent.new()
	_climb_component.climb_speed = climb_speed
	_climb_component.eye_height = standing_eye_height
	add_child(_climb_component)
	_climb_component.setup(self)
	_climb_component.entered_climbing.connect(_on_climb_entered)
	_climb_component.exited_climbing.connect(_on_climb_exited)
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_shape = collision.shape as CylinderShape3D
	_water_liquid = load("res://world/liquids/water.tres") as PuddleLiquid
	health = max_health
	_eye_height = standing_eye_height
	_reset_fall_tracking()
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
	## you can't die if you're already dead
	if _dead:
		return
	## but when you die you're dead
	_dead = true
	exit_climbing(false)
	if _swim_stow_active:
		_swim_stow_active = false
		if _equipment_component != null:
			_equipment_component.pop_stow_state(&"swimming")
	## and you ain't gettin' any deader
	health = 0.0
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
		_setup_camera_keep_out()
	_death_tween = create_tween()
	_death_tween.tween_property(_death_pivot, "rotation:z", -PI * 0.5, 0.6)
	_death_tween.set_trans(Tween.TRANS_CUBIC)
	_death_tween.set_ease(Tween.EASE_OUT)

func _setup_camera_keep_out() -> void:
	if _camera_keep_out != null or camera == null or not is_instance_valid(camera):
		return
	_camera_keep_out = Area3D.new()
	_camera_keep_out.name = "CameraKeepOut"
	_camera_keep_out.collision_layer = 0
	_camera_keep_out.collision_mask = 7
	_camera_keep_out.monitoring = true
	_camera_keep_out.monitorable = false
	camera.add_child(_camera_keep_out)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3.ONE * CAMERA_KEEP_OUT_DISTANCE * 2.0
	shape.shape = box
	_camera_keep_out.add_child(shape)

func _update_camera_keep_out() -> void:
	if _camera_keep_out == null or camera == null or not is_instance_valid(camera):
		return
	var blocked := false
	for body in _camera_keep_out.get_overlapping_bodies():
		if body != self and body is StaticBody3D:
			blocked = true
			break
	if not blocked:
		return
	var from := camera.global_position + Vector3.UP * 0.25
	var query := PhysicsRayQueryParameters3D.create(from, camera.global_position - Vector3.UP * 0.25)
	query.collision_mask = 7
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return
	var hit_position: Vector3 = hit.get("position", from)
	var distance := camera.global_position.y - hit_position.y
	if distance >= CAMERA_KEEP_OUT_DISTANCE:
		return
	var camera_position := camera.global_position
	var collider := hit.get("collider") as Node
	if collider == null or not (collider is StaticBody3D):
		return
	var normal: Vector3 = hit.get("normal", Vector3.ZERO)
	if normal.y < 0.7 or distance < -0.02:
		return
	camera_position.y += CAMERA_KEEP_OUT_DISTANCE - distance
	camera.global_position = camera_position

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
		if not is_on_floor():
			velocity.y -= gravity * delta
		move_and_slide()
		for i in get_slide_collision_count():
			if absf(get_slide_collision(i).get_normal().y) < 0.7:
				velocity.x = 0.0
				velocity.z = 0.0
				break
		if is_on_floor() and (_death_tween == null or not _death_tween.is_running()):
			velocity = Vector3.ZERO
		_update_camera_keep_out()
		return
	_update_water_state()
	_update_wetness(delta)
	if is_climbing():
		_update_climbing(delta)
		return
	if _is_swimming or _is_submerged:
		_update_swimming(delta)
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

	# Walking caps at half running speed; crouching stacks on top of that. The
	# combined multiplier is snapshotted while grounded and frozen for the
	# whole airborne period, so mid-air stance changes do not alter air control.
	var walk_multiplier := walk_speed_multiplier if Input.is_action_pressed("walk") else 1.0
	var crouch_multiplier := lerpf(1.0, crouch_speed_multiplier, _crouch_amount)
	if grounded:
		_airborne_speed_multiplier = walk_multiplier * crouch_multiplier
	var speed_limit := max_speed * _airborne_speed_multiplier * external_speed_multiplier
	if _in_water:
		speed_limit *= 0.5
	var horizontal := Vector2(velocity.x, velocity.z)
	if horizontal.length() > speed_limit:
		horizontal = horizontal.normalized() * speed_limit
		velocity.x = horizontal.x
		velocity.z = horizontal.y

	if grounded:
		DropUtil.try_step_up(self, velocity * delta, step_height)
	_update_fall_tracking()
	move_and_slide()
	_resolve_fall_tracking()
	_update_dripping(delta)

func _on_climb_entered() -> void:
	_reset_fall_tracking()
	if _equipment_component != null:
		_equipment_component.push_stow_state(&"climbing")


func _on_climb_exited() -> void:
	if _equipment_component != null:
		_equipment_component.pop_stow_state(&"climbing")


func is_climbing() -> bool:
	return _climb_component != null and _climb_component.is_climbing()


func enter_climbing(body: Node3D, point: Vector3, normal: Vector3) -> bool:
	if _dead or input_locked or _climb_component == null:
		return false
	return _climb_component.try_enter(body, point, normal)


func begin_climb_descent(body: Node3D, edge_point: Vector3, normal: Vector3) -> bool:
	if _dead or input_locked or _climb_component == null:
		return false
	return _climb_component.begin_descent(body, edge_point, normal)


func exit_climbing(with_jump: bool) -> void:
	if _climb_component != null:
		_climb_component.exit_climbing(with_jump, jump_velocity)


func is_swimming() -> bool:
	return _is_swimming


func is_submerged() -> bool:
	return _is_submerged


func is_in_water() -> bool:
	return _in_water


func is_wet_feet() -> bool:
	return _wet_feet_level > WET_EPSILON


func is_body_wet() -> bool:
	return _wet_body_level > WET_EPSILON


func get_wet_feet_level() -> float:
	return _wet_feet_level


func get_body_wetness_level() -> float:
	return _wet_body_level


## Standing in a water puddle tops up wet feet (same refresh as wading).
func apply_puddle_wetness(level: float) -> void:
	_wet_feet_level = maxf(_wet_feet_level, clampf(level, 0.0, 1.0))
	_wet_time = Time.get_ticks_msec() / 1000.0


func is_muddy_feet() -> bool:
	return _mud_feet_level > WET_EPSILON


func is_bloody_feet() -> bool:
	return _blood_feet_level > WET_EPSILON


func get_mud_feet_level() -> float:
	return _mud_feet_level


func get_blood_feet_level() -> float:
	return _blood_feet_level


## Blood pools are not implemented yet; future blood volumes will call this.
func contaminate_blood_feet(amount: float) -> void:
	_blood_feet_level = clampf(amount, 0.0, 1.0)
	_blood_time = Time.get_ticks_msec() / 1000.0


## The last-acquired active contaminant dominates print color; all three
## levels decay independently underneath (water washes mud/blood off).
func get_foot_contamination() -> Dictionary:
	var best_kind := &""
	var best_level := 0.0
	var best_time := -1.0
	if _wet_feet_level > WET_EPSILON and _wet_time > best_time:
		best_kind = &"water"
		best_level = _wet_feet_level
		best_time = _wet_time
	if _mud_feet_level > WET_EPSILON and _mud_time > best_time:
		best_kind = &"mud"
		best_level = _mud_feet_level
		best_time = _mud_time
	if _blood_feet_level > WET_EPSILON and _blood_time > best_time:
		best_kind = &"blood"
		best_level = _blood_feet_level
		best_time = _blood_time
	return {"kind": best_kind, "level": best_level}


func _update_wetness(delta: float) -> void:
	var factor := exp(-delta * log(2.0) / WET_HALF_LIFE_SECONDS)
	if not _in_water:
		_wet_feet_level *= factor
		if _wet_feet_level <= WET_EPSILON:
			_wet_feet_level = 0.0
	if not _is_submerged and not _is_swimming:
		_wet_body_level *= factor
		if _wet_body_level <= WET_EPSILON:
			_wet_body_level = 0.0
	_mud_feet_level *= factor
	_blood_feet_level *= factor
	if is_on_floor() and not _in_water:
		var space := get_world_3d().direct_space_state
		var from := global_position + Vector3.UP * 1.0
		var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0)
		query.collision_mask = 1
		query.collide_with_areas = false
		query.collide_with_bodies = true
		query.exclude = [get_rid()]
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			var ground_mat := WorldMaterials.query(hit.get("collider") as Node)
			if ground_mat != null and ground_mat.id == &"mud":
				_mud_feet_level = minf(1.0, _mud_feet_level + delta * 0.67)
				_mud_time = Time.get_ticks_msec() / 1000.0
	if _mud_feet_level <= WET_EPSILON and _mud_time < Time.get_ticks_msec() / 1000.0 - delta:
		_mud_feet_level = 0.0
	if _blood_feet_level <= WET_EPSILON:
		_blood_feet_level = 0.0


## Body wetness is stored as a scalar level with exponential decay in
## _update_wetness. This normalized scalar drives water shedding: moving
## drip emission is a continuous rate proportional to its square, so a
## soaked player sheds many clusters per second and emission tapers
## naturally as they dry. Standing still wet for DRIP_STILL_DELAY
## seconds then grows a water puddle underfoot (growth also scaled by
## the scalar) to full size while the player remains wet. Drips land
## within the hitbox disc and are absorbed by existing water (see
## DripDecals).
func _body_wetness_scalar() -> float:
	return clampf((_wet_body_level - WET_EPSILON) / (1.0 - WET_EPSILON), 0.0, 1.0)


func _update_dripping(delta: float) -> void:
	if _dead or not is_on_floor() or _wet_body_level <= WET_EPSILON:
		_drip_credit = 0.0
		_still_wet_time = 0.0
		_standing_puddle = null
		return
	var hspeed := Vector2(velocity.x, velocity.z).length()
	var wet_scalar := _body_wetness_scalar()
	if hspeed > DRIP_MOVE_SPEED_MIN:
		_still_wet_time = 0.0
		_standing_puddle = null
		var drip_rate := DRIP_MAX_CLUSTERS_PER_SECOND * pow(wet_scalar, DRIP_RATE_EXPONENT)
		_drip_credit += drip_rate * delta
		var spawns := 0
		while _drip_credit >= 1.0 and spawns < 4:
			_drip_credit -= 1.0
			spawns += 1
			_spawn_drip_cluster()
		if _drip_credit > 1.0:
			_drip_credit = 1.0
	else:
		_drip_credit = 0.0
		_still_wet_time += delta
		if _still_wet_time >= DRIP_STILL_DELAY:
			_grow_standing_puddle(delta)


func _spawn_drip_cluster() -> void:
	var system := get_tree().root.get_node_or_null("DripDecals")
	if system == null:
		return
	var hitbox_radius := _shape.radius if _shape != null else 0.35
	var angle := randf() * TAU
	var dist := sqrt(randf()) * hitbox_radius
	var candidate := global_position + Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)
	var hit := _raycast_ground(candidate)
	if hit.is_empty():
		return
	var pos: Vector3 = hit.get("position", candidate)
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	system.call("spawn_cluster", pos, normal, rotation.y)


func _grow_standing_puddle(delta: float) -> void:
	if _water_liquid == null:
		return
	if _standing_puddle != null and not is_instance_valid(_standing_puddle):
		_standing_puddle = null
	if _standing_puddle == null:
		for node in get_tree().get_nodes_in_group("puddles"):
			var existing := node as Puddle
			if existing == null or existing.liquid == null or existing.liquid.id != &"water":
				continue
			var flat := Vector2(existing.global_position.x - global_position.x, existing.global_position.z - global_position.z)
			if flat.length() < maxf(existing.radius, 0.3) + 0.25:
				_standing_puddle = existing
				break
	if _standing_puddle == null:
		var hit := _raycast_ground(global_position)
		if hit.is_empty():
			return
		var puddle := Puddle.new()
		puddle.liquid = _water_liquid
		puddle.radius = Puddle.START_RADIUS
		get_tree().current_scene.add_child(puddle)
		var pos: Vector3 = hit.get("position", global_position)
		puddle.global_position = pos + Vector3.UP * 0.01
		puddle.align_to_surface(hit.get("normal", Vector3.UP), rotation.y + PI)
		_standing_puddle = puddle
	_standing_puddle.add_liquid(DRIP_GROW_RATE * delta * _body_wetness_scalar())


func _raycast_ground(at: Vector3) -> Dictionary:
	var from := Vector3(at.x, global_position.y + 1.0, at.z)
	var to := Vector3(at.x, global_position.y - 3.0, at.z)
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(query)


func _update_water_state() -> void:
	var feet := global_position - Vector3.UP * standing_eye_height
	var water := WorldMaterials.query_water_body_at(get_world_3d().direct_space_state, feet)
	_in_water = water != null
	_water_top_y = float(water.call("get_water_top_y")) if water != null else 0.0
	if _in_water:
		var cam_y := camera.global_position.y
		_is_submerged = cam_y < _water_top_y
		_is_swimming = absf(cam_y - _water_top_y) <= 0.3
		_wet_feet_level = 1.0
		_wet_time = Time.get_ticks_msec() / 1000.0
		_mud_feet_level = 0.0
		_blood_feet_level = 0.0
		if _is_submerged or _is_swimming:
			_wet_body_level = 1.0
	else:
		_is_swimming = false
		_is_submerged = false
	var swim_active := _is_swimming or _is_submerged
	if swim_active:
		_reset_fall_tracking()
	if swim_active and not _swim_stow_active:
		_swim_stow_active = true
		if _equipment_component != null:
			_equipment_component.push_stow_state(&"swimming")
	elif not swim_active and _swim_stow_active:
		_swim_stow_active = false
		if _equipment_component != null:
			_equipment_component.pop_stow_state(&"swimming")
	if swim_active and is_climbing():
		exit_climbing(false)


func _update_swimming(delta: float) -> void:
	var input_dir := Vector2.ZERO
	if not input_locked:
		input_dir = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var desired_velocity := Vector3.ZERO
	if _is_submerged:
		desired_velocity = _submerged_swim_velocity(input_dir)
		desired_velocity.y -= 0.1
	else:
		desired_velocity = _surface_swim_velocity(input_dir, delta)
	velocity = velocity.move_toward(desired_velocity, SWIM_DRAG_DECELERATION * delta)
	move_and_slide()


func _vertical_key_velocity() -> float:
	var v := 0.0
	if not input_locked:
		if Input.is_action_pressed("jump"):
			v += max_speed * 0.5
		if Input.is_action_pressed("crouch"):
			v -= max_speed * 0.25
	return v


func _surface_swim_velocity(input_dir: Vector2, delta: float) -> Vector3:
	var forward3d := -camera.global_transform.basis.z
	var forward := forward3d
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = -transform.basis.z
		forward.y = 0.0
	forward = forward.normalized()
	var right := forward.cross(Vector3.UP)
	var horizontal := right * input_dir.x * max_speed * 0.25
	if forward3d.normalized().y < -0.7071 and input_dir.y < -0.1:
		horizontal += forward3d.normalized() * -input_dir.y * max_speed * 0.5
		return horizontal + Vector3.UP * _vertical_key_velocity()
	var cam_y := camera.global_position.y
	var tangential := Vector2(input_dir.x, input_dir.y).length() > 0.1
	var fade := clampf((_water_top_y + 0.35 - cam_y) / 0.15, 0.0, 1.0)
	var boost := 0.35 * fade if tangential else 0.0
	var spring_down := clampf((cam_y - (_water_top_y + 0.2)) * 3.0, 0.0, 1.5)
	var desired_vy := -0.05 + boost - spring_down + _vertical_key_velocity()
	horizontal += forward * -input_dir.y * max_speed * 0.5
	return horizontal + Vector3.UP * desired_vy


func _submerged_swim_velocity(input_dir: Vector2) -> Vector3:
	var forward3d := -camera.global_transform.basis.z
	var right3d := camera.global_transform.basis.x
	var fwd_input := -input_dir.y
	var fwd_speed := max_speed * 0.5 if fwd_input >= 0.0 else max_speed * 0.25
	return right3d * input_dir.x * max_speed * 0.25 + forward3d * fwd_input * fwd_speed + Vector3.UP * _vertical_key_velocity()


func _update_climbing(delta: float) -> void:
	if input_locked or _dead or _climb_component == null:
		exit_climbing(false)
		return
	if _climb_component.is_transition_active():
		if Input.is_action_just_pressed("jump"):
			exit_climbing(false)
			return
		_climb_component.update_climbing(delta, Vector3.ZERO)
		return
	if _climb_component.is_top_halt():
		if Input.is_action_just_pressed("jump"):
			exit_climbing(false)
			return
		var halt_input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		_climb_component.update_climbing(delta, _climb_component.climb_velocity_from_input(Vector2(halt_input.x, -halt_input.y)))
		return
	if Input.is_action_just_pressed("jump"):
		exit_climbing(true)
		return
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	_climb_component.update_climbing(delta, _climb_component.climb_velocity_from_input(Vector2(input_dir.x, -input_dir.y)))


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

func _reset_fall_tracking() -> void:
	_falling = false
	_fall_peak_feet_y = global_position.y - _eye_height

func _update_fall_tracking() -> void:
	if is_on_floor():
		_reset_fall_tracking()
		return
	var feet_y := global_position.y - _eye_height
	if not _falling:
		_falling = true
		_fall_peak_feet_y = feet_y
		return
	_fall_peak_feet_y = maxf(_fall_peak_feet_y, feet_y)

func _resolve_fall_tracking() -> void:
	if not _falling or not is_on_floor():
		return
	var feet_y := global_position.y - _eye_height
	var fall_height := snappedf(maxf(_fall_peak_feet_y - feet_y, 0.0), 0.01)
	_falling = false
	if fall_height <= fall_damage_safe_height:
		return
	var damage := (fall_height - fall_damage_safe_height) * fall_damage_per_meter
	if damage > 0.0:
		take_damage(damage, null)

func _get_floor_friction() -> float:
	return default_static_friction
