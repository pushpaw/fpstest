class_name EntityAI
extends Node
## Barebones priority AI. Perception writes to memory; each behavior returns a
## priority score; the highest score wins. No feelings, temperament, or novelty.

const GRAVITY := 9.8

var _body: CharacterBody3D
var _profile: AIProfile
var _memory: AIMemory
var _perception: AIPerception
var _behaviors: Array[AIBehavior] = []
# Behavior resources are shared, so per-agent state lives here.
var _behavior_states: Dictionary = {}
var _current: AIBehavior
var _decision_timer: float = 0.0
var _desired_target: Vector3
var _desired_speed_scale: float = 1.0
var _moving: bool = false
var _time: float = 0.0
var _max_speed: float
var _acceleration: float
var _turn_speed: float
var _gravity_scale: float
var _spawn_position: Vector3
var _threat_position: Vector3
var _threat_time: float = -INF
var _has_threat: bool = false
var _last_reactive_bark_time: float = -INF
var _look_around_requested: bool = false

func _ready() -> void:
	add_to_group("ai_agents")

func setup(body: CharacterBody3D, profile: AIProfile, max_speed: float, acceleration: float, turn_speed: float, gravity_scale: float) -> void:
	_body = body
	_profile = profile
	_max_speed = maxf(max_speed, 0.0)
	_acceleration = maxf(acceleration, 0.1)
	_turn_speed = maxf(turn_speed, 0.0)
	_gravity_scale = gravity_scale
	_spawn_position = body.global_position
	_memory = AIMemory.new()
	_memory.setup(profile.memory_capacity, profile.memory_ttl, now())
	_perception = AIPerception.new()
	_perception.name = "Perception"
	add_child(_perception)
	_perception.setup(body, profile, _memory)
	_perception.target_sighted.connect(_on_target_sighted)
	_perception.target_visible.connect(_on_target_visible)
	_behaviors.clear()
	for behavior in profile.behaviors:
		if behavior != null:
			_behaviors.append(behavior)
	_select_behavior()

func _physics_process(delta: float) -> void:
	if _body == null or not is_instance_valid(_body) or _profile == null or _memory == null or _perception == null:
		return
	_time += delta
	if _is_locked():
		_halt(delta)
		return
	_perception.update(now(), delta)
	_decision_timer -= delta
	if _decision_timer <= 0.0:
		_decision_timer = maxf(_profile.decision_interval, 0.05)
		_select_behavior()
	_moving = false
	if _current != null:
		_current.tick(self, delta)
	_apply_movement(delta)

func shutdown() -> void:
	_moving = false
	if _perception != null:
		_perception.set_enabled(false)
	if _body != null and is_instance_valid(_body):
		_body.velocity = Vector3.ZERO
	set_physics_process(false)
	set_process(false)

func get_profile() -> AIProfile:
	return _profile

func notify_threat(position: Vector3) -> void:
	_threat_position = position
	_threat_time = now()
	_has_threat = true

func has_threat() -> bool:
	if not _has_threat:
		return false
	var duration := _profile.threat_memory_duration if _profile != null else 4.0
	return now() - _threat_time <= duration

func get_threat_position() -> Vector3:
	return _threat_position if has_threat() else _spawn_position

func get_perception() -> AIPerception:
	return _perception

func get_memory() -> AIMemory:
	return _memory

func get_latest_perception_event() -> Dictionary:
	return _memory.get_latest() if _memory != null else {}

func get_perception_events() -> Array[Dictionary]:
	return _memory.get_all() if _memory != null else []

func get_behavior_state(id: StringName) -> Dictionary:
	if not _behavior_states.has(id):
		_behavior_states[id] = {}
	return _behavior_states[id]

func get_parent_position() -> Vector3:
	return _body.global_position if _body != null else Vector3.ZERO

func move_to(target: Vector3, speed_scale: float = 1.0) -> void:
	_desired_target = target
	_desired_speed_scale = clampf(speed_scale, 0.0, 1.0)
	_moving = true

func stop() -> void:
	_moving = false
	_desired_speed_scale = 1.0

func is_at_position(target: Vector3) -> bool:
	if _body == null or _profile == null:
		return true
	var delta := target - _body.global_position
	delta.y = 0.0
	return delta.length() <= _profile.arrive_distance

func can_look_around() -> bool:
	return _body != null and _body.has_method("get_head_turn_range_degrees") and _body.has_method("set_head_yaw_degrees") and get_head_turn_range_degrees() > 0.0

func get_head_turn_range_degrees() -> float:
	if _body == null or not _body.has_method("get_head_turn_range_degrees"):
		return 0.0
	return float(_body.call("get_head_turn_range_degrees"))

func set_head_yaw_degrees(value: float) -> void:
	if _body != null and _body.has_method("set_head_yaw_degrees"):
		_body.call("set_head_yaw_degrees", value)

func request_look_around() -> void:
	_look_around_requested = true

func has_look_around_request() -> bool:
	return _look_around_requested

func consume_look_around_request() -> bool:
	var requested := _look_around_requested
	_look_around_requested = false
	return requested

func get_spawn_position() -> Vector3:
	return _spawn_position

func now() -> float:
	return _time

func get_current_behavior_id() -> StringName:
	return _current.id if _current != null else &""

func get_memory_count() -> int:
	return _memory.get_count() if _memory != null else 0

func get_behavior_scores() -> Dictionary:
	var scores := {}
	for behavior in _behaviors:
		if behavior != null:
			scores[String(behavior.id)] = behavior.evaluate(self)
	return scores

func get_debug_snapshot() -> Dictionary:
	var scores := get_behavior_scores()
	var current_id := get_current_behavior_id()
	var state: Dictionary = {}
	if not current_id.is_empty():
		state = get_behavior_state(current_id).duplicate(true)
	return {
		"now": now(),
		"current_behavior": String(current_id),
		"current_priority": float(scores.get(String(current_id), 0.0)),
		"scores": scores,
		"memory": _memory.get_all() if _memory != null else [],
		"memory_count": get_memory_count(),
		"stimuli": _perception.get_recent_stimuli() if _perception != null else [],
		"visible_count": _perception.get_visible_count() if _perception != null else 0,
		"locked": _is_locked(),
		"position": _body.global_position if _body != null else Vector3.ZERO,
		"velocity": _body.velocity if _body != null else Vector3.ZERO,
		"target": _desired_target,
		"moving": _moving,
		"spawn": _spawn_position,
		"threat": has_threat(),
		"threat_position": _threat_position,
		"behavior_state": state,
		"decision_timer": _decision_timer,
		"profile": {
			"sight_range": _profile.sight_range if _profile != null else 0.0,
			"sight_angle_degrees": _profile.sight_angle_degrees if _profile != null else 0.0,
			"hearing_range": _profile.hearing_range if _profile != null else 0.0,
			"hearing_threshold_db": _profile.hearing_threshold_db if _profile != null else 0.0,
			"memory_ttl": _profile.memory_ttl if _profile != null else 0.0,
			"memory_capacity": _profile.memory_capacity if _profile != null else 0,
			"decision_interval": _profile.decision_interval if _profile != null else 0.0,
			"threat_memory_duration": _profile.threat_memory_duration if _profile != null else 0.0,
		},
	}

func _select_behavior() -> void:
	var best: AIBehavior
	var best_score := -INF
	for behavior in _behaviors:
		if behavior == null:
			continue
		var score := behavior.evaluate(self)
		if score > best_score:
			best_score = score
			best = behavior
	if best == _current:
		return
	if _current != null:
		_current.exit(self)
	_current = best
	if _current != null:
		_current.enter(self)

func _apply_movement(delta: float) -> void:
	var desired := Vector3.ZERO
	if _moving:
		var to_target := _desired_target - _body.global_position
		to_target.y = 0.0
		if to_target.length() > 0.001:
			var direction := to_target.normalized()
			_rotate_towards(direction, delta)
			desired = direction * _max_speed * _desired_speed_scale
	var horizontal := Vector3(_body.velocity.x, 0.0, _body.velocity.z)
	horizontal = horizontal.move_toward(desired, _acceleration * delta)
	_body.velocity.x = horizontal.x
	_body.velocity.z = horizontal.z
	_apply_gravity(delta)
	_body.move_and_slide()

func _halt(delta: float) -> void:
	var horizontal := Vector3(_body.velocity.x, 0.0, _body.velocity.z)
	horizontal = horizontal.move_toward(Vector3.ZERO, _acceleration * delta)
	_body.velocity.x = horizontal.x
	_body.velocity.z = horizontal.z
	_apply_gravity(delta)
	_body.move_and_slide()

func _rotate_towards(direction: Vector3, delta: float) -> void:
	if _turn_speed <= 0.0:
		return
	var target_yaw := atan2(-direction.x, -direction.z)
	_body.rotation.y = lerp_angle(_body.rotation.y, target_yaw, clampf(_turn_speed * delta, 0.0, 1.0))

func _apply_gravity(delta: float) -> void:
	if not _body.is_on_floor():
		_body.velocity.y -= GRAVITY * _gravity_scale * delta
	elif _body.velocity.y < 0.0:
		_body.velocity.y = 0.0

func _is_locked() -> bool:
	var locked: Variant = _body.get("ai_locked")
	return locked == true

func _on_target_visible(target: Node3D) -> void:
	if _profile == null or _profile.feared_tags.is_empty() or not is_instance_valid(target):
		return
	if target.has_method("is_alive") and not bool(target.call("is_alive")):
		return
	var tags := _target_tags(target)
	for feared in _profile.feared_tags:
		if tags.has(feared):
			notify_threat(target.global_position)
			return

func _on_target_sighted(target: Node3D) -> void:
	if target == null or _body == null or not is_instance_valid(_body):
		return
	if _profile == null or _profile.reactive_bark_id.is_empty():
		return
	if now() - _last_reactive_bark_time < _profile.reactive_bark_cooldown:
		return
	var tags := _target_tags(target)
	for active_tag in _profile.reactive_bark_tags:
		if tags.has(active_tag):
			if _body.has_method("say_bark"):
				_body.call("say_bark", _profile.reactive_bark_id)
				_last_reactive_bark_time = now()
			return

func _target_tags(target: Node3D) -> Array[StringName]:
	var tags: Array[StringName] = []
	if target.has_method("get_perception_tags"):
		for tag in target.call("get_perception_tags"):
			tags.append(StringName(tag))
	return tags
