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
var _smell_timer: float = 0.0
var _smell_cooldown: float = 0.0
var _footprint_cooldown: float = 0.0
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
var _last_novelty_bark_time: float = -INF
var _look_around_requested: bool = false
# Hostility is permanent once someone damages us. The last position is updated
# whenever the target is visible so combat can chase after losing sight.
var _hostile: bool = false
var _threatened: bool = false
var _hostile_permanent: bool = false
var _last_alert_time: float = -INF
var _alert_start_time: float = -INF
var _hostile_was_alive: bool = false
var _last_kill_time: float = -INF
var _last_kill_by_me: bool = false
var _saw_kill_time: float = -INF
var _hostile_target: Node3D
var _hostile_last_position: Vector3
var _watcher_alert: bool = false
var _watcher_last_seen: float = -INF
var _watcher_last_pos: Vector3 = Vector3.ZERO
var _peripheral_stimuli: Array = []
var _attention_slew_ready_at: float = 0.0
var _head_override_pos: Vector3 = Vector3.ZERO
var _head_override_until: float = -INF
var _head_override_stimulus_id: int = 0
var _weapon_controller: AIWeaponComponent
var _climb_component: ClimbComponent
var _npc_interactor: NpcInteractor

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
	_perception.peripheral_stimulus.connect(_on_peripheral_stimulus)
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
	if _body.has_method("update_water_state"):
		_body.call("update_water_state")
	if _is_locked():
		_halt(delta)
		return
	_perception.update(now(), delta)
	if _profile.watcher_mode:
		_tick_watcher(delta)
		_halt(delta)
		return
	_novelty.update(now(), delta)
	_poll_hostile_kill()
	_check_alert_timeout()
	_smell_timer -= delta
	_smell_cooldown -= delta
	_footprint_cooldown -= delta
	if _smell_timer <= 0.0:
		_smell_timer = 0.5
		_poll_smell()
		_poll_footprints()
	_decision_timer -= delta
	if _decision_timer <= 0.0:
		_decision_timer = maxf(_profile.decision_interval, 0.05)
		_select_behavior()
		_try_contextual_interact()
	_moving = false
	if _current != null:
		_current.tick(self, delta)
	_apply_head_override(delta)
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
	_hostile_permanent = true
	_hostile_target = attacker
	_hostile_last_position = attacker.global_position
	_become_threatened(attacker)
	notify_threat(attacker.global_position)

func is_threatened() -> bool:
	return _threatened


func _become_threatened(attacker: Node3D = null) -> void:
	if attacker != null and is_instance_valid(attacker) and not _hostile:
		_hostile = true
		_hostile_target = attacker
		_hostile_last_position = attacker.global_position
	_last_alert_time = now()
	if _threatened:
		return
	_threatened = true
	_alert_start_time = now()
	if _weapon_controller != null:
		_weapon_controller.pop_stow_state(&"alert")
	if _profile == null or _profile.alarm_bark_id.is_empty() or _body == null:
		return
	var definition: Variant = _body.get("definition")
	if not (definition is HumanoidDefinition):
		return
	if _body.has_method("say_bark"):
		_body.call("say_bark", _profile.alarm_bark_id)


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
	var hostile_path := ""
	var scene := get_tree().current_scene if is_inside_tree() else null
	if _hostile_target != null and is_instance_valid(_hostile_target) and scene != null:
		hostile_path = str(scene.get_path_to(_hostile_target))
		if hostile_path.begins_with(".."):
			hostile_path = ""
	var behavior_copy := {}
	for key in _behavior_states.keys():
		var state_value: Variant = _behavior_states[key]
		if state_value is Dictionary:
			var state_copy := (state_value as Dictionary).duplicate(true)
			state_copy.erase("rng")
			behavior_copy[key] = state_copy
	return {
		"memory": _memory.get_save_data() if _memory != null else [],
		"novelty": _novelty.get_save_data() if _novelty != null else {},
		"hostile": _hostile,
		"hostile_permanent": _hostile_permanent,
		"threatened": _threatened,
		"alert_age": _age_since(_last_alert_time),
		"alert_start_age": _age_since(_alert_start_time),
		"last_kill_age": _age_since(_last_kill_time),
		"saw_kill_age": _age_since(_saw_kill_time),
		"last_kill_by_me": _last_kill_by_me,
		"hostile_target_path": hostile_path,
		"hostile_position": _hostile_last_position,
		"desired_target": _desired_target,
		"desired_speed_scale": _desired_speed_scale,
		"moving": _moving,
		"current_behavior": String(get_current_behavior_id()),
		"behavior_states": behavior_copy,
	}

func apply_save_data(data: Dictionary) -> void:
	var saved_memory: Variant = data.get("memory", [])
	if _memory != null and saved_memory is Array:
		_memory.apply_save_data(saved_memory)
	var saved_novelty: Variant = data.get("novelty", {})
	if _novelty != null and saved_novelty is Dictionary:
		_novelty.apply_save_data(saved_novelty)
	_hostile = bool(data.get("hostile", false))
	_hostile_permanent = bool(data.get("hostile_permanent", false))
	_threatened = bool(data.get("threatened", false))
	_last_alert_time = _time_from_age(float(data.get("alert_age", -1.0)))
	_alert_start_time = _time_from_age(float(data.get("alert_start_age", -1.0)))
	_last_kill_time = _time_from_age(float(data.get("last_kill_age", -1.0)))
	_saw_kill_time = _time_from_age(float(data.get("saw_kill_age", -1.0)))
	_last_kill_by_me = bool(data.get("last_kill_by_me", false))
	_hostile_target = null
	var target_path := str(data.get("hostile_target_path", ""))
	if not target_path.is_empty():
		var scene := get_tree().current_scene if is_inside_tree() else null
		if scene != null:
			_hostile_target = scene.get_node_or_null(NodePath(target_path)) as Node3D
	var hostile_position: Variant = data.get("hostile_position", Vector3.ZERO)
	_hostile_last_position = hostile_position if hostile_position is Vector3 else Vector3.ZERO
	var desired: Variant = data.get("desired_target", _spawn_position)
	_desired_target = desired if desired is Vector3 else _spawn_position
	_desired_speed_scale = float(data.get("desired_speed_scale", 1.0))
	_moving = bool(data.get("moving", false))
	_behavior_states.clear()
	var states: Variant = data.get("behavior_states", {})
	if states is Dictionary:
		for key in states.keys():
			var value: Variant = states[key]
			if value is Dictionary:
				var state_copy := (value as Dictionary).duplicate(true)
				state_copy.erase("rng")
				_behavior_states[StringName(str(key))] = state_copy
			else:
				_behavior_states[StringName(str(key))] = {}

func _age_since(timestamp: float) -> float:
	if timestamp <= -1.0e30:
		return -1.0
	return maxf(_time - timestamp, 0.0)

func _time_from_age(age: float) -> float:
	if age < 0.0:
		return -INF
	return _time - age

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


func set_head_pitch_degrees(value: float) -> void:
	if _body != null and _body.has_method("set_head_pitch_degrees"):
		_body.call("set_head_pitch_degrees", value)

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

func _is_body_swim_active() -> bool:
	return _body != null and _body.has_method("is_swimming") and (bool(_body.call("is_swimming")) or bool(_body.call("is_submerged")))


func _scale_desired_for_water(desired: Vector3) -> Vector3:
	if _body == null or not _body.has_method("can_swim") or not bool(_body.call("can_swim")):
		return desired
	if _is_body_swim_active():
		var forward := -_body.global_transform.basis.z
		forward.y = 0.0
		if forward.length_squared() < 0.0001:
			return desired * 0.25
		forward = forward.normalized()
		var right := forward.cross(Vector3.UP)
		var fwd_comp := desired.dot(forward)
		var side_comp := desired.dot(right)
		var fwd_scale := 0.5 if fwd_comp >= 0.0 else 0.25
		return right * side_comp * 0.25 + forward * fwd_comp * fwd_scale
	if _body.has_method("is_in_water") and bool(_body.call("is_in_water")):
		return desired * 0.5
	return desired


func _get_npc_interactor() -> NpcInteractor:
	if _npc_interactor == null and _body != null:
		_npc_interactor = _body.get_node_or_null("NpcInteractor") as NpcInteractor
	return _npc_interactor


func _try_contextual_interact() -> void:
	var interactor := _get_npc_interactor()
	if interactor != null:
		interactor.try_interact()


func _get_climb_component() -> ClimbComponent:
	if _climb_component == null and _body != null:
		_climb_component = _body.get_node_or_null("ClimbComponent") as ClimbComponent
	return _climb_component


func _apply_climb_movement(delta: float, climb: ClimbComponent) -> void:
	var desired3d := Vector3.ZERO
	if _moving:
		var to_target := _desired_target - _body.global_position
		if to_target.length_squared() > 0.001:
			var flat := to_target
			flat.y = 0.0
			if flat.length_squared() > 0.001:
				_rotate_towards(flat.normalized(), delta)
			desired3d = to_target.normalized() * _max_speed * _desired_speed_scale
	climb.update_climbing(delta, desired3d)


func _try_auto_enter_climb(desired: Vector3) -> bool:
	var climb := _get_climb_component()
	if climb == null or _body == null or desired.length_squared() < 0.0001:
		return false
	if _is_body_swim_active():
		return false
	if _body.has_method("is_dead") and bool(_body.call("is_dead")):
		return false
	var dir := desired.normalized()
	var from := _body.global_position + Vector3.UP * 0.2
	var space := _body.get_world_3d().direct_space_state
	if space == null:
		return false
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * 1.2)
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [_body.get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return false
	var hit_normal: Vector3 = hit.get("normal", Vector3.UP)
	var n := hit_normal.normalized()
	if n.length_squared() < 0.0001 or absf(n.y) > 0.7:
		return false
	var hit_position: Vector3 = hit.get("position", from)
	var node := hit.get("collider") as Node
	var climb_body: Node3D = null
	while node != null:
		if node.has_method("is_climbable") and bool(node.call("is_climbable")):
			climb_body = node as Node3D
			break
		node = node.get_parent()
	if climb_body == null:
		return false
	var target_above := _desired_target.y > _body.global_position.y + 0.5
	var target_beyond := _body.global_position.distance_to(_desired_target) > from.distance_to(hit_position) + 0.3
	if not target_above and not target_beyond:
		return false
	return climb.try_enter(climb_body, hit_position, n)


func _try_auto_enter_climb_descent() -> bool:
	var climb := _get_climb_component()
	if climb == null or _body == null or _is_body_swim_active():
		return false
	if _body.has_method("is_dead") and bool(_body.call("is_dead")):
		return false
	if _desired_target.y > _body.global_position.y - 0.3:
		return false
	var space := _body.get_world_3d().direct_space_state
	if space == null:
		return false
	var from := _body.global_position + Vector3.UP * 0.1
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 2.2)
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
	var hit_position: Vector3 = hit.get("position", from)
	var node := hit.get("collider") as Node
	var climb_body: Node3D = null
	while node != null:
		if node.has_method("is_climbable") and bool(node.call("is_climbable")):
			climb_body = node as Node3D
			break
		node = node.get_parent()
	if climb_body == null:
		return false
	var face_normal: Vector3 = ClimbComponent.resolve_climb_face_normal(climb_body, hit_position)
	if face_normal.length_squared() < 0.0001 or absf(face_normal.y) > 0.7:
		return false
	var edge_point: Vector3 = ClimbComponent.compute_top_edge_point(climb_body, hit_position, face_normal)
	return climb.begin_descent(climb_body, edge_point, face_normal)


func _apply_movement(delta: float) -> void:
	var climb := _get_climb_component()
	if climb != null and climb.is_climbing():
		_apply_climb_movement(delta, climb)
		return
	var desired := Vector3.ZERO
	if _moving:
		var to_target := _desired_target - _body.global_position
		to_target.y = 0.0
		if to_target.length() > 0.001:
			var direction := to_target.normalized()
			_rotate_towards(direction, delta)
			desired = direction * _max_speed * _desired_speed_scale
	desired = _scale_desired_for_water(desired)
	if _moving and desired.length_squared() > 0.001 and _try_auto_enter_climb(desired):
		_apply_climb_movement(delta, _get_climb_component())
		return
	if _moving and _try_auto_enter_climb_descent():
		_apply_climb_movement(delta, _get_climb_component())
		return
	var horizontal := Vector3(_body.velocity.x, 0.0, _body.velocity.z)
	horizontal = horizontal.move_toward(desired, _acceleration * delta)
	_body.velocity.x = horizontal.x
	_body.velocity.z = horizontal.z
	_apply_gravity(delta)
	if _body.is_on_floor():
		DropUtil.try_step_up(_body, _body.velocity * delta)
	_body.move_and_slide()

func _halt(delta: float) -> void:
	var climb := _get_climb_component()
	if climb != null and climb.is_climbing():
		climb.update_climbing(delta, Vector3.ZERO)
		return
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
	if _is_body_swim_active():
		_body.velocity.y = 0.0
		return
	if not _body.is_on_floor():
		_body.velocity.y -= GRAVITY * _gravity_scale * delta
	elif _body.velocity.y < 0.0:
		_body.velocity.y = 0.0

func _is_locked() -> bool:
	var locked: Variant = _body.get("ai_locked")
	return locked == true

## Watcher test NPC: stationary, sweeps its head while scanning, barks
## the alarm line once on sighting the player and stares (head tracking)
## until sight is lost for watcher_lose_sight_seconds. No movement or
## other interests; the caller halts the body right after.
func _tick_watcher(delta: float) -> void:
	var player := get_tree().get_first_node_in_group("player") as Node3D
	var sees_player := player != null and is_instance_valid(player) and _perception.is_visible(player)
	if sees_player:
		if not _watcher_alert:
			_watcher_alert = true
			if _body.has_method("say_bark"):
				_body.call("say_bark", _profile.alarm_bark_id)
		_watcher_last_seen = now()
		_watcher_last_pos = player.global_position
	elif _watcher_alert and now() - _watcher_last_seen > _profile.watcher_lose_sight_seconds:
		_watcher_alert = false
	if _watcher_alert:
		_slew_head_toward(_watcher_last_pos, delta)
	elif player != null and is_instance_valid(player) and _perception.is_peripheral_visible(player):
		# Peripheral pre-turn: start slewing toward the intruder at aim
		# speed as soon as they enter the peripheral cone, instead of
		# snapping onto them when they cross into the fovea. Alert and
		# bark still wait for central identification.
		_slew_head_toward(player.global_position, delta)
	elif now() <= _head_override_until:
		_slew_head_toward(_head_override_pos, delta)
	else:
		var yaw := sin(now() * _profile.watcher_scan_speed) * _profile.watcher_scan_range_degrees
		set_head_yaw_degrees(yaw)
		set_head_pitch_degrees(0.0)


func _poll_hostile_kill() -> void:
	if _hostile_target == null or not is_instance_valid(_hostile_target):
		_hostile_was_alive = false
		return
	var alive := true
	if _hostile_target.has_method("is_dead"):
		alive = not bool(_hostile_target.call("is_dead"))
	if alive:
		_hostile_was_alive = true
		return
	if _hostile_was_alive:
		_last_kill_time = now()
		var killer: Variant = null
		if _hostile_target.has_method("get_last_attacker"):
			killer = _hostile_target.call("get_last_attacker")
		_last_kill_by_me = killer == _body
		if not _last_kill_by_me:
			_saw_kill_time = now()
	_hostile_was_alive = false


func _check_alert_timeout() -> void:
	if not _threatened or _profile == null:
		return
	if now() - _last_alert_time >= _profile.alert_timeout_seconds:
		_exit_alert()


func _exit_alert() -> void:
	if not _threatened:
		return
	_threatened = false
	var victory := _last_kill_time >= _alert_start_time or _saw_kill_time >= _alert_start_time or _sees_trigger_corpse()
	if _body != null and _body.has_method("say_bark"):
		if victory and _profile != null and not _profile.victory_bark_id.is_empty():
			_body.call("say_bark", _profile.victory_bark_id)
		elif _profile != null and not _profile.relief_bark_id.is_empty():
			_body.call("say_bark", _profile.relief_bark_id)
	if _weapon_controller != null:
		_weapon_controller.push_stow_state(&"alert")
	if not _hostile_permanent:
		_hostile = false
		_hostile_target = null
		_hostile_last_position = Vector3.ZERO


func _sees_trigger_corpse() -> bool:
	if _perception == null or _body == null:
		return false
	for node in get_tree().get_nodes_in_group("entities"):
		var entity := node as Entity
		if entity == null or entity == _body or not is_instance_valid(entity):
			continue
		if not entity.is_dead():
			continue
		if not bool(_perception.call("is_visible", entity)):
			continue
		var tags := _target_tags(entity)
		if tags.has(&"rat"):
			return true
		if _profile != null:
			for feared in _profile.feared_tags:
				if tags.has(feared):
					return true
	return false


func _on_target_visible(target: Node3D) -> void:
	if not is_instance_valid(target):
		return
	# Combat target tracking is separate from the fear reaction below.
	if target == _hostile_target:
		_hostile_last_position = target.global_position
		if not target.has_method("is_alive") or bool(target.call("is_alive")):
			_hostile_was_alive = true
			_become_threatened(target)
	var visible_tags := _target_tags(target)
	if visible_tags.has(&"rat") and (not target.has_method("is_alive") or bool(target.call("is_alive"))):
		_become_threatened(target)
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

## Peripheral attention: a stimulus must persist for a couple of scans,
## then rolls a catch probability (distance/motion/creature weighted;
## always caught for high-interest profiles). Caught stimuli slew the
## head toward them (cooldown-gated) and, for living creatures only, may
## provoke the novelty bark. Identification happens through normal
## central sight, which replaces the generic memory entry and, for
## ordinary entities, familiarizes the stimulus (curiosity satisfied).
func _on_peripheral_stimulus(target: Node3D, pos: Vector3, moving: bool, creature: bool) -> void:
	if target == null or not is_instance_valid(target) or _profile == null:
		return
	if not can_look_around():
		return
	var now_t := now()
	var stim := _find_peripheral_stimulus(target.get_instance_id())
	if stim.is_empty():
		stim = {"id": target.get_instance_id(), "pos": pos, "time": now_t, "scans": 0, "creature": creature, "moving": moving, "caught": false, "memory_logged": false, "suppressed_until": 0.0}
		_peripheral_stimuli.append(stim)
	stim["pos"] = pos
	stim["time"] = now_t
	stim["moving"] = moving
	stim["creature"] = creature
	stim["scans"] = int(stim.get("scans", 0)) + 1
	if not bool(stim.get("memory_logged", false)):
		_memory.remember({"type": &"peripheral", "position": pos, "time": now_t, "strength": 0.3, "source_name": "unknown", "tags": []})
		stim["memory_logged"] = true
	if bool(stim.get("caught", false)) or float(stim.get("suppressed_until", 0.0)) > now_t:
		return
	if int(stim.get("scans", 0)) < 2 or now_t < _attention_slew_ready_at:
		return
	var dist := _body.global_position.distance_to(pos)
	var p_catch := 0.2 + 0.3 * clampf(1.0 - dist / maxf(_profile.sight_range, 1.0), 0.0, 1.0)
	if moving:
		p_catch += 0.35
	if creature:
		p_catch += 0.15
	if _profile.high_interest:
		p_catch = 1.0
	if randf() >= clampf(p_catch, 0.0, 1.0):
		stim["suppressed_until"] = now_t + 8.0
		return
	stim["caught"] = true
	stim["suppressed_until"] = now_t + 8.0
	_attention_slew_ready_at = now_t + 2.5
	_head_override_pos = pos
	_head_override_stimulus_id = target.get_instance_id()
	_head_override_until = now_t + 2.5
	# High-interest entities (watchers/guards) only vocalize for the
	# player; ordinary entities huh at any caught creature.
	var player_interest := _profile.watcher_mode or _profile.high_interest
	var bark_ok := creature and (not player_interest or target.is_in_group(&"player"))
	if bark_ok and not _profile.novelty_bark_id.is_empty() and now_t - _last_novelty_bark_time >= _profile.reactive_bark_cooldown:
		if _body.has_method("say_bark") and bool(_body.call("say_bark", _profile.novelty_bark_id)):
			_last_novelty_bark_time = now_t


func _find_peripheral_stimulus(id: int) -> Dictionary:
	for stim_var in _peripheral_stimuli:
		var stim := stim_var as Dictionary
		if int(stim.get("id", 0)) == id:
			return stim
	return {}


func _resolve_peripheral_identification(target: Node3D) -> void:
	var tid := target.get_instance_id()
	var found := -1
	var was_caught := false
	for i in _peripheral_stimuli.size():
		var stim := _peripheral_stimuli[i] as Dictionary
		if int(stim.get("id", 0)) == tid:
			found = i
			was_caught = bool(stim.get("caught", false))
			break
	if found < 0:
		return
	var stim_pos: Vector3 = (_peripheral_stimuli[found] as Dictionary).get("pos", target.global_position)
	_peripheral_stimuli.remove_at(found)
	if _memory != null:
		_memory.remove_matching(&"peripheral", stim_pos, 1.5)
	if _head_override_stimulus_id == tid:
		_head_override_stimulus_id = 0
		_head_override_until = -INF
	if was_caught and _novelty != null and not _profile.high_interest:
		for tag in _target_tags(target):
			_novelty.familiarize_by_tag(tag, 0.65, now())


func _apply_head_override(delta: float) -> void:
	_prune_peripheral_stimuli()
	if now() > _head_override_until:
		return
	_slew_head_toward(_head_override_pos, delta)


## Turn the head toward a world point at the combat aim slew rate
## (profile max_aim_speed_rad_s), clamped to head ranges. Shared by the
## peripheral attention override and watcher tracking.
func _slew_head_toward(target_pos: Vector3, delta: float) -> void:
	if _body == null or not can_look_around():
		return
	if not _body.has_method("get_head_pivot_global_position"):
		return
	var eye: Vector3 = _body.call("get_head_pivot_global_position")
	var to_target := _body.global_transform.basis.inverse() * (target_pos - eye)
	if to_target.length_squared() < 0.0001:
		return
	var turn_range := get_head_turn_range_degrees()
	var pitch_range := float(_body.call("get_head_pitch_range_degrees")) if _body.has_method("get_head_pitch_range_degrees") else 60.0
	var target_yaw := clampf(rad_to_deg(atan2(-to_target.x, -to_target.z)), -turn_range, turn_range)
	var target_pitch := clampf(rad_to_deg(asin(clampf(to_target.normalized().y, -1.0, 1.0))), -pitch_range, pitch_range)
	var cur_yaw := float(_body.call("get_head_yaw_degrees"))
	var cur_pitch := float(_body.call("get_head_pitch_degrees"))
	var slew_deg_per_sec := rad_to_deg(maxf(_profile.max_aim_speed_rad_s, 0.1)) if _profile != null else 300.0
	var step_yaw := clampf(wrapf(target_yaw - cur_yaw, -180.0, 180.0), -slew_deg_per_sec * delta, slew_deg_per_sec * delta)
	var step_pitch := clampf(target_pitch - cur_pitch, -slew_deg_per_sec * delta, slew_deg_per_sec * delta)
	set_head_yaw_degrees(cur_yaw + step_yaw)
	set_head_pitch_degrees(cur_pitch + step_pitch)


func _prune_peripheral_stimuli() -> void:
	var now_t := now()
	for i in range(_peripheral_stimuli.size() - 1, -1, -1):
		var stim := _peripheral_stimuli[i] as Dictionary
		if now_t - float(stim.get("time", 0.0)) > 2.0:
			_peripheral_stimuli.remove_at(i)


func _is_creature_target(target: Node3D) -> bool:
	if target == null:
		return false
	if target.is_in_group(&"player"):
		return true
	if target is Entity:
		return not target.has_method("is_dead") or not bool(target.call("is_dead"))
	return false


func _poll_smell() -> void:
	if _smell_cooldown > 0.0 or _body == null or not is_instance_valid(_body):
		return
	var medium := get_node_or_null("/root/MediumField")
	if medium == null or not medium.has_method("sample_gas"):
		return
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player == null or not player.has_method("is_alive") or not bool(player.call("is_alive")):
		return
	var nose := _body.global_position + Vector3(0.0, -0.4, 0.0)
	var forward := -_body.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.0001 else Vector3.FORWARD
	var right := forward.cross(Vector3.UP)
	var best_pos := nose
	var best_conc := 0.0
	for offset in [Vector3.ZERO, forward * 0.8, -forward * 0.8, right * 0.8, -right * 0.8]:
		var sample_pos: Vector3 = nose + offset
		var conc := float(medium.call("sample_gas", sample_pos, &"scent_player"))
		if conc > best_conc:
			best_conc = conc
			best_pos = sample_pos
	if best_conc < 0.35:
		return
	_smell_cooldown = 2.0
	var distance := _body.global_position.distance_to(player.global_position)
	if _novelty != null:
		_novelty.observe_sound_source(player.get_instance_id(), "scent_player", [&"player", &"scent_player"], best_pos, distance, now(), "player")
	if _memory != null:
		_memory.remember({"type": "sound", "source_id": player.get_instance_id(), "sound_id": "scent_player", "position": best_pos, "strength": best_conc, "time": now()}, now())
	move_to(player.global_position)


func _poll_footprints() -> void:
	if _footprint_cooldown > 0.0 or _body == null or not is_instance_valid(_body):
		return
	var best_pos := Vector3.ZERO
	var best_interest := 0.0
	var best_owner: Node3D = null
	var best_contaminant := &""
	var now_wall := Time.get_ticks_msec() / 1000.0
	var sources: Array = []
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player != null:
		sources.append(player)
	for node in get_tree().get_nodes_in_group("entities"):
		if node != _body:
			sources.append(node)
	for source in sources:
		var feet := (source as Node).get_node_or_null("Footsteps") as FootstepComponent
		if feet == null:
			continue
		for rec in feet.get_footprint_records():
			var record := rec as Dictionary
			if not bool(record.get("visible", false)):
				continue
			var pos_v: Vector3 = record.get("pos", Vector3.ZERO)
			var dist := _body.global_position.distance_to(pos_v)
			if dist > 18.0:
				continue
			var age := maxf(now_wall - float(record.get("time", now_wall)), 0.0)
			var kind := StringName(str(record.get("contaminant", "")))
			var base := 0.15
			match kind:
				&"blood":
					base = 1.0
				&"mud":
					base = 0.6
				&"water":
					base = 0.35
			var interest := base * exp(-age / 90.0) * (1.0 - 0.5 * dist / 18.0)
			if interest > best_interest:
				best_interest = interest
				best_pos = pos_v
				best_owner = source as Node3D
				best_contaminant = kind
	if best_interest < 0.3 or best_owner == null:
		return
	_footprint_cooldown = 2.0
	var distance := _body.global_position.distance_to(best_pos)
	if _novelty != null:
		_novelty.observe_sound_source(best_owner.get_instance_id(), "footprints_%s" % String(best_contaminant), [&"footprints", best_contaminant], best_pos, distance, now(), "footprints")
	if _memory != null:
		_memory.remember({"type": "footprints", "source_id": best_owner.get_instance_id(), "contaminant": String(best_contaminant), "position": best_pos, "strength": best_interest, "time": now()}, now())
	move_to(best_pos)

func _on_target_seen(target: Node3D, distance: float) -> void:
	if _novelty == null or target == null or not is_instance_valid(target):
		return
	_resolve_peripheral_identification(target)
	var key := _novelty.sight_key(target.get_instance_id())
	var is_new := not _novelty.has_key(key)
	_novelty.observe_sight(
		target.get_instance_id(),
		_target_tags(target),
		distance,
		now(),
		_target_name(target)
	)
	if is_new:
		_maybe_bark_novelty(key, _is_creature_target(target))

## High-interest entities (watchers/guards) vocalize "huh?" on catching
## the player peripherally or hearing a player-generated sound.
func _is_player_interest_profile() -> bool:
	return _profile != null and (_profile.watcher_mode or _profile.high_interest)


func _sound_from_player(event: SoundEvent) -> bool:
	if event == null:
		return false
	if event.has_tag(&"player"):
		return true
	var current: Node = event.source
	while current != null:
		if current.is_in_group(&"player"):
			return true
		current = current.get_parent()
	return false


func _bark_interest_huh() -> void:
	if _profile == null or _profile.novelty_bark_id.is_empty() or _body == null or not is_instance_valid(_body):
		return
	if now() - _last_novelty_bark_time < _profile.reactive_bark_cooldown:
		return
	if _body.has_method("say_bark") and bool(_body.call("say_bark", _profile.novelty_bark_id)):
		_last_novelty_bark_time = now()


func _on_stimulus_heard(event: SoundEvent, distance: float) -> void:
	if _novelty == null or event == null:
		return
	if _is_player_interest_profile() and _sound_from_player(event):
		_bark_interest_huh()
		# Also turn the head toward the sound to investigate, even with
		# nothing visible yet (watcher tick consumes this override too).
		_head_override_pos = event.position
		_head_override_until = now() + 2.0
		_head_override_stimulus_id = 0
	var key := _novelty.sound_key(event)
	var is_new := not _novelty.has_key(key)
	_novelty.observe_sound(event, distance, now())
	if is_new:
		_maybe_bark_novelty(key)


func _maybe_bark_novelty(key: String, creature: bool = true) -> void:
	if key.is_empty() or _novelty == null or _profile == null or _body == null or not is_instance_valid(_body):
		return
	if _profile.novelty_bark_id.is_empty():
		return
	# Vision novelty only vocalizes for living creatures; objects and
	# sounds keep their own rules (sounds pass creature=true).
	if not creature:
		return
	var definition: Variant = _body.get("definition")
	if not (definition is HumanoidDefinition):
		return
	if _novelty.current_for_key(key) < _profile.novelty_bark_threshold:
		return
	if now() - _last_novelty_bark_time < _profile.reactive_bark_cooldown:
		return
	if _body.has_method("say_bark") and bool(_body.call("say_bark", _profile.novelty_bark_id)):
		_last_novelty_bark_time = now()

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
