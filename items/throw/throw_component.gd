class_name ThrowComponent
extends Node
## Launches an equipped item, a held WorldItem, or any Node3D payload along a
## configurable arc. It owns aim/spawn placement and builds the ThrownObject;
## impact effects and damage come from the item's ThrowImpactBehavior.

signal threw(payload: Node3D, thrown_object: ThrownObject)
signal throw_failed(reason: StringName)

const WORLD_ITEM_SCENE := preload("res://items/world_item.tscn")
const PICK_UP_INTERACTION := preload("res://interaction/pick_up_interaction.tres")

@export var trajectory: ThrowTrajectory
@export var impact_behavior: ThrowImpactBehavior
@export_flags_3d_physics var collision_mask: int = 11
@export_range(0.0, 5.0, 0.01) var spawn_distance: float = 0.6
@export_range(0.0, 2.0, 0.01) var min_spawn_distance: float = 0.2
@export var world_parent_path: NodePath = ^"../../WorldItems"
@export var item_scene: PackedScene
@export var pickup_interaction: Interaction

var _owner_body: Node3D
var _inventory_component: InventoryComponent
var _equipment_component: EquipmentComponent
var _fallback_trajectory: ThrowTrajectory


func _ready() -> void:
	_owner_body = get_parent() as Node3D
	if _owner_body == null:
		return
	_inventory_component = _owner_body.get_node_or_null("InventoryComponent") as InventoryComponent
	_equipment_component = _owner_body.get_node_or_null("Equipment") as EquipmentComponent


func can_throw_equipped() -> bool:
	if _equipment_component == null or _inventory_component == null:
		return false
	if _is_input_blocked() or _equipment_component.is_stowed():
		return false
	var item := _equipment_component.get_deployed_item()
	if not _is_throwable(item):
		return false
	var inventory := _get_inventory()
	return inventory != null and inventory.items.has(item)


func throw_equipped() -> bool:
	if not can_throw_equipped():
		throw_failed.emit(&"not_ready")
		return false
	return throw_inventory_item(_equipment_component.get_deployed_item())


func throw_inventory_item(instance: ItemInstance) -> bool:
	if not _is_throwable(instance):
		throw_failed.emit(&"not_throwable")
		return false
	if _inventory_component == null or _inventory_component.inventory == null:
		throw_failed.emit(&"no_inventory")
		return false
	if not _inventory_component.inventory.items.has(instance):
		throw_failed.emit(&"not_in_inventory")
		return false
	var thrown_instance := _take_one(instance)
	if thrown_instance == null:
		throw_failed.emit(&"not_in_inventory")
		return false
	var payload := _build_world_item(thrown_instance)
	if payload == null:
		_restore_instance(thrown_instance)
		throw_failed.emit(&"no_payload")
		return false
	if not _launch(payload, thrown_instance):
		_free_payload(payload)
		_restore_instance(thrown_instance)
		throw_failed.emit(&"no_world_parent")
		return false
	return true


func throw_world_item(world_item: WorldItem) -> bool:
	if world_item == null or not is_instance_valid(world_item):
		throw_failed.emit(&"no_item")
		return false
	if _is_payload_heavy(world_item):
		throw_failed.emit(&"too_heavy")
		return false
	if world_item.is_thrown:
		throw_failed.emit(&"already_thrown")
		return false
	if world_item.is_held and world_item.holder != null and world_item.holder != _owner_body:
		throw_failed.emit(&"not_holding")
		return false
	var spawn_origin: Variant = world_item.global_position if world_item.is_inside_tree() else null
	if not world_item.begin_throw():
		throw_failed.emit(&"cannot_throw")
		return false
	if not _launch(world_item, world_item.get_item_instance(), null, null, spawn_origin):
		world_item.end_throw()
		throw_failed.emit(&"no_world_parent")
		return false
	return true


## Generic entry point for non-item payloads (props, projectiles, etc.).
func throw_object(
	payload: Node3D,
	trajectory_override: ThrowTrajectory = null,
	behavior_override: ThrowImpactBehavior = null,
	spawn_origin: Variant = null
) -> bool:
	if payload == null or not is_instance_valid(payload):
		throw_failed.emit(&"no_payload")
		return false
	if _is_payload_heavy(payload):
		throw_failed.emit(&"too_heavy")
		return false
	if not _launch(payload, null, trajectory_override, behavior_override, spawn_origin):
		throw_failed.emit(&"no_world_parent")
		return false
	return true


func get_aim_origin() -> Vector3:
	var camera := _find_camera()
	if camera != null:
		return camera.global_position
	if _owner_body != null:
		return _owner_body.global_position
	return Vector3.ZERO


func get_aim_direction() -> Vector3:
	var camera := _find_camera()
	var basis := camera.global_transform.basis if camera != null else Basis.IDENTITY
	if camera == null and _owner_body != null:
		basis = _owner_body.global_transform.basis
	var direction := -basis.z
	if direction.length_squared() < 0.0001:
		return Vector3.FORWARD
	return direction.normalized()


func get_spawn_position(_payload: Node3D, direction: Vector3) -> Vector3:
	var dir := direction.normalized() if direction.length_squared() > 0.0001 else Vector3.FORWARD
	var origin := get_aim_origin()
	var distance := maxf(_get_spawn_distance(), min_spawn_distance)
	return origin + dir * distance


func _get_spawn_distance() -> float:
	if _owner_body != null:
		var interactor := _owner_body.get_node_or_null("Interactor")
		if interactor != null:
			var value: Variant = interactor.get("hold_distance")
			if value != null:
				return float(value)
	return spawn_distance


func _launch(
	payload: Node3D,
	instance: ItemInstance,
	trajectory_override: ThrowTrajectory = null,
	behavior_override: ThrowImpactBehavior = null,
	spawn_origin: Variant = null
) -> bool:
	var parent := _get_world_parent()
	if parent == null:
		return false
	var arc := _resolve_trajectory(instance, trajectory_override)
	var behavior := _resolve_behavior(instance, behavior_override)
	var direction := get_aim_direction()
	var origin := get_spawn_position(payload, direction)
	if typeof(spawn_origin) == TYPE_VECTOR3:
		origin = spawn_origin
	var velocity := arc.get_velocity(direction) + _get_thrower_velocity()
	var thrown := ThrownObject.new()
	thrown.name = "ThrownObject"
	parent.add_child(thrown)
	var payload_basis := payload.global_transform.basis if payload.is_inside_tree() else payload.transform.basis
	thrown.global_transform = Transform3D(payload_basis, origin)
	thrown.setup(payload, velocity, arc.get_gravity(), collision_mask, behavior, parent, _owner_body)
	threw.emit(payload, thrown)
	return true


func _get_thrower_velocity() -> Vector3:
	if _owner_body is CharacterBody3D:
		return (_owner_body as CharacterBody3D).velocity
	return Vector3.ZERO


func _resolve_trajectory(instance: ItemInstance, override: ThrowTrajectory) -> ThrowTrajectory:
	if instance != null and instance.definition != null and instance.definition.throw_trajectory != null:
		return instance.definition.throw_trajectory
	if override != null:
		return override
	if trajectory != null:
		return trajectory
	if _fallback_trajectory == null:
		_fallback_trajectory = ThrowTrajectory.new()
	return _fallback_trajectory


func _resolve_behavior(instance: ItemInstance, override: ThrowImpactBehavior) -> ThrowImpactBehavior:
	if override != null:
		return override
	if instance != null and instance.definition != null and instance.definition.throw_impact_behavior != null:
		return instance.definition.throw_impact_behavior
	return impact_behavior


func _build_world_item(instance: ItemInstance) -> WorldItem:
	var scene := item_scene if item_scene != null else WORLD_ITEM_SCENE
	if scene == null:
		return null
	var payload := scene.instantiate() as WorldItem
	if payload == null:
		return null
	payload.name = "ThrownItem"
	payload.item = instance
	payload.can_interact = true
	payload.can_move = true
	payload.can_pick_up = true
	payload.interaction = pickup_interaction if pickup_interaction != null else PICK_UP_INTERACTION
	return payload


func _take_one(item: ItemInstance) -> ItemInstance:
	var inventory := _get_inventory()
	if inventory == null or item == null:
		return null
	if not inventory.items.has(item):
		return null
	if item.quantity > 1:
		var one := ItemInstance.new()
		one.definition = item.definition
		one.quantity = 1
		one.instance_id = item.instance_id
		one.state = item.state.duplicate(true)
		if inventory.remove_item(item, 1) <= 0:
			return null
		return one
	if inventory.remove_item(item) <= 0:
		return null
	return item


func _restore_instance(instance: ItemInstance) -> void:
	var inventory := _get_inventory()
	if inventory != null and instance != null:
		inventory.add_item(instance)


func _free_payload(payload: Node3D) -> void:
	if payload == null or not is_instance_valid(payload):
		return
	if payload.is_inside_tree():
		payload.queue_free()
	else:
		payload.free()


func _get_inventory() -> Inventory:
	return _inventory_component.inventory if _inventory_component != null else null


func _is_throwable(item: ItemInstance) -> bool:
	return item != null and item.definition != null and item.definition.throwable and not item.definition.heavy


func _is_payload_heavy(payload: Node3D) -> bool:
	if payload is WorldItem:
		return (payload as WorldItem).is_heavy()
	if payload != null and payload.has_method("is_heavy"):
		return bool(payload.call("is_heavy"))
	return false


func _is_input_blocked() -> bool:
	if _owner_body == null:
		return true
	if get_tree() != null and get_tree().paused:
		return true
	if not _owner_body.is_in_group("player"):
		return false
	if _owner_body.has_method("is_input_locked") and _owner_body.is_input_locked():
		return true
	if Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		return true
	if InteractionMenu.is_open():
		return true
	if ItemUseController.is_active():
		return true
	return false


func _find_camera() -> Camera3D:
	if _owner_body == null:
		return null
	if _owner_body.has_method("get_npc_camera"):
		var npc_camera := _owner_body.call("get_npc_camera") as Camera3D
		if npc_camera != null:
			return npc_camera
	return _owner_body.get_node_or_null("Camera") as Camera3D


func _get_world_parent() -> Node3D:
	if not world_parent_path.is_empty():
		var resolved := get_node_or_null(world_parent_path) as Node3D
		if resolved != null:
			return resolved
	if _owner_body != null:
		var owner_parent := _owner_body.get_parent()
		if owner_parent is Node3D:
			return owner_parent
	var scene := get_tree().current_scene
	return scene as Node3D
