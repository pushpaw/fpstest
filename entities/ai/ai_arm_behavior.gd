class_name AIArmBehavior
extends AIBehavior

func evaluate(brain) -> float:
	if not bool(brain.call("is_threatened")):
		return 0.0
	var weapon: AIWeaponComponent = brain.get_weapon_controller()
	if weapon != null and weapon.has_weapon():
		return 0.0
	if _find_weapon_item(brain) == null:
		return 0.0
	return base_score


func tick(brain, _delta: float) -> void:
	var item := _find_weapon_item(brain)
	if item == null:
		brain.stop()
		return
	var body_position: Vector3 = brain.get_parent_position()
	var item_position: Vector3 = item.global_position
	var flat := Vector3(item_position.x - body_position.x, 0.0, item_position.z - body_position.z)
	if flat.length() <= 1.0:
		brain.stop()
		return
	brain.move_to(item_position, 1.0)


func _find_weapon_item(brain) -> Node3D:
	var perception: Variant = brain.call("get_perception")
	if perception == null:
		return null
	var body_position: Vector3 = brain.get_parent_position()
	var best: Node3D = null
	var best_distance := INF
	for node in brain.get_tree().get_nodes_in_group("world_items"):
		var item := node as WorldItem
		if item == null or not is_instance_valid(item) or not item.can_pick_up:
			continue
		var instance := item.get_item_instance()
		if instance == null or not (instance.definition is WeaponDefinition):
			continue
		var flat_dist := Vector2(item.global_position.x - body_position.x, item.global_position.z - body_position.z).length()
		if flat_dist > 1.0 and not bool(perception.call("is_visible", item)):
			continue
		var distance := body_position.distance_to(item.global_position)
		if distance < best_distance:
			best = item
			best_distance = distance
	return best
