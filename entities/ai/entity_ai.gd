class_name EntityAI
extends Node
## Priority AI. Perception writes to memory; each behavior returns a priority
## score; the highest score wins. A separate long-lived novelty table lets the
## investigate behavior lose interest in repeated stimuli. No feelings/temperament.

const GRAVITY := 9.8

var _body: CharacterBody3D
var _profile: AIProfile
var _memory: AIMemory
var _novelty: AINoveltyMemory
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
# Hostility is permanent once someone damages us. The last position is updated
# whenever the target is visible so combat can chase after losing sight.
var _hostile: bool = false
var _hostile_target: Node3D
var _hostile_last_position: Vector3
var _weapon_controller: AIWeaponComponent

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
	_novelty = AINoveltyMemory.new()
	_novelty.setup(profile)
	_perception = AIPerception.new()
	_perception.name = "Perception"
	add_child(_perception)
	_perception.setup(body, profile, _memory)
	_perception.target_sighted.connect(_on_target_sighted)
	_perception.target_visible.connect(_on_target_visible)
	_perception.target_seen.connect(_on_target_seen)
	_perception.stimulus_heard.connect(_on_stimulus_heard)
	# A finished conversation is a big familiarity event. The autoload may be
	# absent in stripped test scenes, so connect defensively.
	var conversations := get_node_or_null("/root/ConversationManager")
	if conversations != null and conversations.has_signal("conversation_ended"):
		conversations.conversation_ended.connect(_on_conversation_ended)
	_behaviors.clear()
	for behavior in profile.behaviors:
		if behavior != null:
			_behaviors.append(behavior)
	_select_behavior()

func _physics_process(delta: float) -> void:
	if _body == null or not is_instance_valid(_body) or _profile == null or _memory == null or _perception == null or _novelty == null:
		return
	_time += delta
	if _is_locked():
		_halt(delta)
		return
	_perception.update(now(), delta)
	_novelty.update(now(), delta)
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

## Called by Entity when damage is applied. Any living attacker makes us hostile
## permanently; this is intentionally stronger than the short-term threat memory.
func notify_attacked(attacker: Node3D) -> void:
	if attacker == null or not is_instance_valid(attacker) or attacker == _body:
		return
	if attacker.has_method("is_alive") and not bool(attacker.call("is_alive")):
		return
	_hostile = true
	_hostile_target = attacker
	_hostile_last_position = attacker.global_position
	notify_threat(attacker.global_position)

func is_hostile() -> bool:
	return _hostile

func get_hostile_target() -> Node3D:
	if _hostile_target != null and not is_instance_valid(_hostile_target):
		_hostile_target = null
	return _hostile_target

func get_hostile_last_position() -> Vector3:
	return _hostile_last_position

func is_hostile_target_visible() -> bool:
	if _hostile_target == null or _perception == null:
		return false
	return _perception.is_visible(_hostile_target)

func set_weapon_controller(controller: AIWeaponComponent) -> void:
	_weapon_controller = controller

func get_weapon_controller() -> AIWeaponComponent:
	return _weapon_controller

## Turn the body toward a world position without moving. Combat passes a lower
## speed override so aim tracking is not as fast as normal locomotion turning.
func face_position(position: Vector3, delta: float, speed_override: float = -1.0) -> void:
	if _body == null:
		return
	var to_position := position - _body.global_position
	to_position.y = 0.0
	if to_position.length_squared() < 0.001:
		return
	_rotate_towards(to_position.normalized(), delta, speed_override)

func get_perception() -> AIPerception:
	return _perception

func get_memory() -> AIMemory:
	return _memory

## Bundle short-term memory and novelty together: both belong to this entity and
## should be restored as one unit when save/load is added.
func get_save_data() -> Dictionary:
	return {
		"memory": _memory.get_save_data() if _memory != null else [],
		"novelty": _novelty.get_save_data() if _novelty != null else {},
	}

func apply_save_data(data: Dictionary) -> void:
	var saved_memory: Variant = data.get("memory", [])
	if _memory != null and saved_memory is Array:
		_memory.apply_save_data(saved_memory)
	var saved_novelty: Variant = data.get("novelty", {})
	if _novelty != null and saved_novelty is Dictionary:
		_novelty.apply_save_data(saved_novelty)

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
		"novelty": get_novelty_snapshot(),
		"visible_count": _perception.get_visible_count() if _perception != null else 0,
		"locked": _is_locked(),
		"position": _body.global_position if _body != null else Vector3.ZERO,
		"velocity": _body.velocity if _body != null else Vector3.ZERO,
		"target": _desired_target,
		"moving": _moving,
		"spawn": _spawn_position,
		"threat": has_threat(),
		"threat_position": _threat_position,
		"hostile": _hostile,
		"hostile_target": String(_hostile_target.name) if _hostile_target != null and is_instance_valid(_hostile_target) else "",
		"hostile_visible": is_hostile_target_visible(),
		"hostile_position": _hostile_last_position,
		"weapon": _weapon_controller.get_debug_state() if _weapon_controller != null else {},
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
			"max_aim_speed_rad_s": _profile.max_aim_speed_rad_s if _profile != null else 0.0,
			"aim_error_radians": _profile.aim_error_radians if _profile != null else 0.0,
			"reaction_time": _profile.reaction_time if _profile != null else 0.0,
			"fire_rate_multiplier": _profile.fire_rate_multiplier if _profile != null else 1.0,
			"burst_shots": _profile.burst_shots if _profile != null else 0,
			"damage_multiplier": _profile.damage_multiplier if _profile != null else 1.0,
		},
	}

func _select_behavior() -> void:
	var best: AIBehavior
	var best_score := -INF
	var current_score := -INF
	for behavior in _behaviors:
		if behavior == null:
			continue
		var score := behavior.evaluate(self)
		if behavior == _current:
			current_score = score
		if score > best_score:
			best_score = score
			best = behavior
	if best == _current:
		return
	# Hysteresis: a challenger must clear the current score by a margin. A
	# finished behavior scores 0 and always yields immediately.
	if _current != null and current_score > 0.0:
		var margin := _profile.behavior_switch_margin if _profile != null else 0.0
		if best_score < current_score + margin:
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

func _rotate_towards(direction: Vector3, delta: float, speed_override: float = -1.0) -> void:
	var speed := _turn_speed if speed_override < 0.0 else speed_override
	if speed <= 0.0:
		return
	var target_yaw := atan2(-direction.x, -direction.z)
	_body.rotation.y = lerp_angle(_body.rotation.y, target_yaw, clampf(speed * delta, 0.0, 1.0))

func _apply_gravity(delta: float) -> void:
	if not _body.is_on_floor():
		_body.velocity.y -= GRAVITY * _gravity_scale * delta
	elif _body.velocity.y < 0.0:
		_body.velocity.y = 0.0

func _is_locked() -> bool:
	var locked: Variant = _body.get("ai_locked")
	return locked == true

func _on_target_visible(target: Node3D) -> void:
	if not is_instance_valid(target):
		return
	# Combat target tracking is separate from the fear reaction below.
	if target == _hostile_target:
		_hostile_last_position = target.global_position
	if _profile == null or _profile.feared_tags.is_empty():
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

func get_event_key(event: Dictionary) -> String:
	return _novelty.event_key(event) if _novelty != null else ""

func get_event_novelty(event: Dictionary) -> float:
	if _novelty == null or not _novelty.is_enabled():
		return 1.0
	return _novelty.current_for_event(event)

func get_novelty_snapshot() -> Array[Dictionary]:
	return _novelty.get_snapshot(now()) if _novelty != null else []

func _on_target_seen(target: Node3D, distance: float) -> void:
	if _novelty == null or target == null or not is_instance_valid(target):
		return
	_novelty.observe_sight(
		target.get_instance_id(),
		_target_tags(target),
		distance,
		now(),
		_target_name(target)
	)

func _on_stimulus_heard(event: SoundEvent, distance: float) -> void:
	if _novelty == null or event == null:
		return
	_novelty.observe_sound(event, distance, now())

## ConversationManager emits this after unlocking us. Lower familiarity for the
## player so a talk has a lasting effect even though the AI was paused throughout.
func _on_conversation_ended(entity: Node3D) -> void:
	if _novelty == null or _body == null or entity != _body or not is_instance_valid(_body):
		return
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player == null or not is_instance_valid(player):
		return
	var distance := _body.global_position.distance_to(player.global_position)
	_novelty.observe_sight(
		player.get_instance_id(),
		_target_tags(player),
		distance,
		now(),
		_target_name(player)
	)
	_novelty.familiarize_by_tag(&"player", _profile.novelty_conversation_amount, now())

func _target_name(target: Node3D) -> String:
	if target.has_method("get_interactable_name"):
		return str(target.call("get_interactable_name"))
	return String(target.name)

func _target_tags(target: Node3D) -> Array[StringName]:
	var tags: Array[StringName] = []
	if target.has_method("get_perception_tags"):
		for tag in target.call("get_perception_tags"):
			tags.append(StringName(tag))
	return tags
