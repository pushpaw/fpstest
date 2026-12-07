class_name NpcInteractor
extends Node

@export var interaction_range: float = 1.0
@export var attempt_cooldown: float = 1.0
@export var look_dwell_seconds: float = 0.4

var _attempt_times: Dictionary = {}
var _look_target_id: int = 0
var _look_started_ms: int = 0
var _aim_direction: Vector3 = Vector3.FORWARD
var _has_aim_direction: bool = false
var _aim_target_id: int = 0
var _aim_last_ms: int = 0


func try_interact() -> bool:
	var body := get_parent() as CharacterBody3D
	if body == null:
		return false
	var inventory := _get_inventory(body)
	if inventory == null:
		return false
	var component := _find_focused_component(body)
	if component == null:
		return false
	var target := component.get_target()
	if target == null:
		return false
	var context := InteractionContext.new(body, inventory)
	context.target = target
	var actions: Array = []
	if component.interaction != null:
		actions.append(component.interaction)
	for extra in component.interactions:
		if not actions.has(extra):
			actions.append(extra)
	for action in actions:
		if (action is PickUpInteraction or action is CorpsePickupInteraction) and action.can_execute(context) and _body_wants_item(body, target):
			return _try_pickup_with_look(body, component, action, context, target)
	var target_id := target.get_instance_id()
	var now_ms := Time.get_ticks_msec()
	if _attempt_times.has(target_id) and now_ms - int(_attempt_times[target_id]) < int(attempt_cooldown * 1000.0):
		return false
	_attempt_times[target_id] = now_ms
	for action in actions:
		if action is PickUpInteraction or action is CorpsePickupInteraction:
			continue
		if action is TalkInteraction or action is LootInteraction:
			continue
		if action is DoorInteraction:
			var door_action := action as DoorInteraction
			if door_action.action == DoorInteraction.Action.PICK_LOCK:
				continue
			var door := target as Door
			if door != null and door_action.action == DoorInteraction.Action.TOGGLE and door.is_open():
				continue
		if component.execute_action(action, context):
			return true
	return false


func _try_pickup_with_look(body: CharacterBody3D, component: InteractionComponent, action: Interaction, context: InteractionContext, target: Node) -> bool:
	if not (target is Node3D):
		return false
	var target_id := target.get_instance_id()
	var target_pos := (target as Node3D).global_position
	if body.has_method("look_at_point"):
		body.call("look_at_point", target_pos)
	if not _is_target_noticed(body, target):
		return false
	if not _update_pickup_aim(body, target, target_pos):
		_look_target_id = 0
		return false
	var now_ms := Time.get_ticks_msec()
	var facing := true
	if body.has_method("is_looking_at"):
		facing = bool(body.call("is_looking_at", target_pos))
	if not facing:
		_look_target_id = target_id
		_look_started_ms = now_ms
		return false
	if _look_target_id != target_id:
		_look_target_id = target_id
		_look_started_ms = now_ms
		return false
	if now_ms - _look_started_ms < int(look_dwell_seconds * 1000.0):
		return false
	if _attempt_times.has(target_id) and now_ms - int(_attempt_times[target_id]) < int(attempt_cooldown * 1000.0):
		return false
	_attempt_times[target_id] = now_ms
	if not component.execute_action(action, context):
		return false
	_look_target_id = 0
	if body.has_method("reset_head_look"):
		body.call("reset_head_look")
	return true


func _is_target_noticed(body: CharacterBody3D, target: Node) -> bool:
	if body.has_method("get_ai"):
		var ai: Variant = body.call("get_ai")
		if ai != null and ai.has_method("get_perception"):
			var perception: Variant = ai.call("get_perception")
			if perception != null and perception.has_method("is_visible"):
				return bool(perception.call("is_visible", target))
	return true


func _update_pickup_aim(body: CharacterBody3D, target: Node, target_pos: Vector3) -> bool:
	var target_id := target.get_instance_id()
	var now_ms := Time.get_ticks_msec()
	if not _has_aim_direction or _aim_target_id != target_id:
		_aim_direction = -body.global_transform.basis.z
		_has_aim_direction = true
		_aim_target_id = target_id
		_aim_last_ms = now_ms
	var desired := (target_pos - body.global_position).normalized()
	var dt := float(now_ms - _aim_last_ms) / 1000.0
	_aim_last_ms = now_ms
	var angle := _aim_direction.angle_to(desired)
	if angle > 0.0001:
		var step := minf(_get_aim_speed(body) * dt, angle)
		_aim_direction = _aim_direction.slerp(desired, step / angle).normalized()
	return _aim_direction.dot(desired) > 0.98


func _get_aim_speed(body: CharacterBody3D) -> float:
	if body.has_method("get_ai"):
		var ai: Variant = body.call("get_ai")
		if ai != null and ai.has_method("get_profile"):
			var profile: Variant = ai.call("get_profile")
			if profile != null:
				return maxf(float(profile.get("max_aim_speed_rad_s")), 0.0)
	return 8.0


func _body_wants_item(body: CharacterBody3D, target: Node) -> bool:
	if not body.has_method("wants_item"):
		return true
	var instance: ItemInstance = null
	if target is WorldItem:
		instance = (target as WorldItem).get_item_instance()
	elif target is Entity:
		instance = (target as Entity).create_corpse_item()
	if instance == null:
		return false
	return bool(body.call("wants_item", instance))


func _find_focused_component(body: CharacterBody3D) -> InteractionComponent:
	var forward := -body.global_transform.basis.z
	forward.y = 0.0
	var best: InteractionComponent = null
	var best_distance := INF
	for node in get_tree().get_nodes_in_group("interaction_components"):
		var component := node as InteractionComponent
		if component == null:
			continue
		var target := component.get_target()
		if target == null or not is_instance_valid(target) or not (target is Node3D):
			continue
		if target == body:
			continue
		var to_target: Vector3 = (target as Node3D).global_position - body.global_position
		if absf(to_target.y) > 1.6:
			continue
		var flat := Vector3(to_target.x, 0.0, to_target.z)
		var distance := flat.length()
		if distance > interaction_range:
			continue
		if flat.length_squared() > 0.0001 and forward.length_squared() > 0.0001:
			if flat.normalized().dot(forward.normalized()) < -0.35:
				continue
		if distance < best_distance:
			best = component
			best_distance = distance
	return best


func _get_inventory(body: CharacterBody3D) -> Inventory:
	if body.has_method("get_inventory"):
		return body.call("get_inventory") as Inventory
	return null
