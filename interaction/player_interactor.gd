extends Node
## The player's hands. E talks/picks up through InteractionComponents, Z grabs
## and releases a world item, G drops the deployed equipment item, and Q swaps
## equipment slots. Held items follow the camera but get pushed out of walls.

const WORLD_ITEM_SCENE := preload("res://items/world_item.tscn")
const PICK_UP_INTERACTION := preload("res://interaction/pick_up_interaction.tres")
const DEFAULT_DROP_SOUND := preload("res://sound/definitions/item_drop.tres")

## Maximum camera-to-target distance for E interactions and Z grabs.
@export var interaction_range: float = 1.0
@export var interaction_ray_length: float = 5.0
@export_flags_3d_physics var interaction_collision_mask: int = 3
@export var max_interaction_angle_degrees: float = 10.0
@export var hold_distance: float = 0.6
@export var hold_surface_clearance: float = 0.05
@export var heavy_drag_speed_multiplier: float = 0.125
@export var corpse_slide_distance: float = 0.9
@export_flags_3d_physics var hold_collision_mask: int = 3
@export var hold_action: StringName = &"hold"
@export var prevent_illegal_drop: bool = true
@export var interact_action: StringName = &"interact"
## Keep the menu implementation available, but doors currently use item-use mode.
@export var interaction_menu_enabled: bool = false
@export var interaction_menu_hold_time: float = 0.3
@export var stow_action: StringName = &"stow"
@export var drop_action: StringName = &"drop"
@export var quick_switch_action: StringName = &"quick_switch"
@export var world_items_parent_path: NodePath = ^"../../WorldItems"
@export var drop_sound: SoundDefinition
## Same definition, different gain: useful later for quiet vs loud drops.
@export var drop_gain_db: float = 0.0

@onready var player: CharacterBody3D = get_parent() as CharacterBody3D
@onready var camera: Camera3D = get_node_or_null("../Camera") as Camera3D
@onready var inventory_component: InventoryComponent = player.get_node_or_null("InventoryComponent") as InventoryComponent
@onready var equipment_component: EquipmentComponent = player.get_node_or_null("Equipment") as EquipmentComponent
@onready var world_items_parent: Node3D = get_node_or_null(world_items_parent_path) as Node3D

var held_item: WorldItem
var dragged_corpse: Entity
var _corpse_drag_offset: Vector3
var _hold_query: PhysicsShapeQueryParameters3D
var _focused_interaction_distance: float = 0.0
var _interact_holding: bool = false
var _interact_hold_time: float = 0.0
var _menu_component: InteractionComponent
var _menu_actions: Array[Interaction] = []

func _ready() -> void:
	if drop_sound == null:
		drop_sound = DEFAULT_DROP_SOUND
	_ensure_action(stow_action, KEY_F)

func _physics_process(delta: float) -> void:
	# Dialogue, inventory, and pause all lock player input; do not fight them.
	if player != null and player.has_method("is_input_locked") and player.is_input_locked():
		_close_menu()
		_release_corpse()
		if held_item != null and held_item.is_heavy():
			_set_heavy_drag(false)
		return
	if InteractionMenu.is_open():
		if _menu_component == null or not is_instance_valid(_menu_component) or _find_focused_interaction_component() != _menu_component:
			_close_menu()
	if held_item != null and not is_instance_valid(held_item):
		held_item = null
		_set_heavy_drag(false)
	if dragged_corpse != null and not is_instance_valid(dragged_corpse):
		dragged_corpse = null
		_set_heavy_drag(false)
	if held_item != null:
		_update_hold_position()
		if Input.is_action_just_pressed(hold_action):
			_try_release()
	elif dragged_corpse != null:
		_update_corpse_drag()
		if Input.is_action_just_pressed(hold_action):
			_release_corpse()
	elif Input.is_action_just_pressed(hold_action):
		_try_grab()
	_handle_interact_input(delta)
	if Input.is_action_just_pressed(drop_action):
		_try_drop()
	if Input.is_action_just_pressed(quick_switch_action):
		_try_quick_switch()
	if Input.is_action_just_pressed(stow_action) and not ItemUseController.is_active():
		if equipment_component != null:
			equipment_component.toggle_stowed()

func _unhandled_input(event: InputEvent) -> void:
	if not InteractionMenu.is_open():
		return
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key_event := event as InputEventKey
	var code := key_event.keycode if key_event.keycode != 0 else key_event.physical_keycode
	if code == KEY_ESCAPE:
		_close_menu()
		get_viewport().set_input_as_handled()
		return
	var index := int(code - KEY_1)
	if index < 0 or index >= _menu_actions.size():
		return
	_execute_action(_menu_component, _menu_actions[index])
	_close_menu()
	get_viewport().set_input_as_handled()

func _handle_interact_input(delta: float) -> void:
	if InteractionMenu.is_open():
		_interact_holding = false
		return
	if Input.is_action_just_pressed(interact_action):
		_interact_holding = true
		_interact_hold_time = 0.0
	if _interact_holding and Input.is_action_pressed(interact_action):
		_interact_hold_time += delta
		if _interact_hold_time >= interaction_menu_hold_time:
			_open_action_menu()
	if _interact_holding and Input.is_action_just_released(interact_action):
		_interact_holding = false
		# If we managed to open the multi-action menu, releasing E should not
		# also trigger the default action.
		if not InteractionMenu.is_open():
			_try_interact_default()

func _try_interact_default() -> void:
	var component := _find_focused_interaction_component()
	if component == null:
		return
	var actions := component.get_available_interactions(_make_context())
	if actions.is_empty():
		return
	_execute_action(component, actions[0])

func _open_action_menu() -> void:
	if not interaction_menu_enabled:
		return
	var component := _find_focused_interaction_component()
	if component == null:
		return
	var actions := component.get_available_interactions(_make_context())
	if actions.size() <= 1:
		return
	_menu_component = component
	_menu_actions = actions
	InteractionMenu.open(actions, component.get_display_name())

func _close_menu() -> void:
	if InteractionMenu.is_open():
		InteractionMenu.close()
	_menu_component = null
	_menu_actions.clear()

func _execute_action(component: InteractionComponent, action: Interaction) -> void:
	if component == null or action == null:
		return
	var context := _make_context()
	if context == null:
		return
	var target := component.get_target()
	if component.execute_action(action, context) and target == held_item:
		held_item = null

func _make_context() -> InteractionContext:
	if player == null:
		return null
	return InteractionContext.new(
		player,
		inventory_component.inventory if inventory_component != null else null
	)

func _try_grab() -> void:
	var item := get_focused_item(true)
	if item != null and item.try_hold(player):
		held_item = item
		if held_item.is_heavy():
			_set_heavy_drag(true)
		_update_hold_position()
		return
	var corpse := get_focused_corpse()
	if corpse != null:
		dragged_corpse = corpse
		if not _corpse_is_small(corpse):
			_set_heavy_drag(true)
			var cursor_point := _get_cursor_ground_point()
			_corpse_drag_offset = Vector3(
				corpse.global_position.x - cursor_point.x,
				0.0,
				corpse.global_position.z - cursor_point.z
			)
		_update_corpse_drag()



func _find_focused_interaction_component() -> InteractionComponent:
	_focused_interaction_distance = 0.0
	if camera == null or player == null:
		return null
	var from := camera.global_position
	var to := from + -camera.global_transform.basis.z * interaction_ray_length
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = interaction_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	var collider := hit.get("collider") as Node
	if collider == null:
		return null
	var hit_position: Vector3 = hit.get("position", to)
	# Measure the same way the HUD labels it: true camera-to-hit distance.
	# The old horizontal-only check made floor items and corpses feel reachable
	# from well over a metre away.
	var distance := from.distance_to(hit_position)
	if distance > interaction_range:
		return null
	_focused_interaction_distance = distance
	# The ray may hit a collision body or a child of the actual target; walk the
	# component list and match either case.
	for node in get_tree().get_nodes_in_group("interaction_components"):
		var component := node as InteractionComponent
		if component == null:
			continue
		if component.interaction == null and component.interactions.is_empty():
			continue
		var target := component.get_target()
		if target == null:
			continue
		if target == collider or target.is_ancestor_of(collider):
			return component
	return null

func get_focused_interaction_target() -> Node3D:
	var component := _find_focused_interaction_component()
	if component == null:
		return null
	return component.get_target() as Node3D

func get_focused_interaction_distance() -> float:
	return _focused_interaction_distance

func _try_drop() -> void:
	if equipment_component == null:
		return
	var slot := equipment_component.get_deployed_slot()
	var item := equipment_component.get_slot(slot)
	if item == null:
		return
	# Unequip first so the dropped item cannot stay attached to the player.
	if equipment_component.unequip(slot):
		drop_item(item)

func _ensure_action(action: StringName, keycode: Key) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action)
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	InputMap.action_add_event(action, event)

func _try_quick_switch() -> void:
	if equipment_component != null:
		equipment_component.quick_switch()

func drop_item(instance: ItemInstance) -> bool:
	if instance == null or inventory_component == null or inventory_component.inventory == null:
		return false
	var inventory := inventory_component.inventory
	if not inventory.items.has(instance):
		return false
	var removed := inventory.remove_item(instance)
	if removed <= 0:
		return false
	return _spawn_dropped_item(instance)

func _spawn_dropped_item(instance: ItemInstance) -> bool:
	if instance.definition != null and instance.definition.dropped_entity_scene != null:
		if _spawn_dropped_entity(instance):
			return true
		inventory_component.inventory.add_item(instance)
		return false
	if world_items_parent == null:
		inventory_component.inventory.add_item(instance)
		return false
	var dropped := WORLD_ITEM_SCENE.instantiate() as WorldItem
	if dropped == null:
		inventory_component.inventory.add_item(instance)
		return false
	dropped.name = "DroppedItem"
	dropped.item = instance
	dropped.can_pick_up = true
	dropped.interaction = PICK_UP_INTERACTION
	world_items_parent.add_child(dropped)
	dropped.global_position = _get_hold_position(dropped)
	dropped.snap_to_surface([player.get_rid()])
	_emit_drop_sound(dropped)
	return true

func _spawn_dropped_entity(instance: ItemInstance) -> bool:
	if player == null:
		return false
	var scene := instance.definition.dropped_entity_scene
	var entity := scene.instantiate() as Entity
	if entity == null:
		return false
	var parent := player.get_parent()
	if parent == null:
		entity.queue_free()
		return false
	parent.add_child(entity)
	var forward := -camera.global_transform.basis.z if camera != null else Vector3.FORWARD
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var spawn := player.global_position + forward
	entity.global_position = Vector3(
		spawn.x,
		_get_ground_level() + (entity.definition.eye_height if entity.definition != null else 0.0),
		spawn.z
	)
	var corpse_data: Variant = instance.state.get("corpse", {})
	entity.restore_corpse(corpse_data if corpse_data is Dictionary else {})
	return true

## Dropped items make noise so nearby AI can investigate. The gain lets us reuse
## one drop definition for quiet and loud variants later.
func _emit_drop_sound(dropped: WorldItem) -> void:
	if drop_sound == null:
		return
	SoundManager.emit_sound(drop_sound, dropped, drop_gain_db)

func _release_corpse() -> void:
	if dragged_corpse == null:
		return
	var corpse := dragged_corpse
	dragged_corpse = null
	_corpse_drag_offset = Vector3.ZERO
	if is_instance_valid(corpse) and corpse.definition != null:
		corpse.global_position.y = _get_ground_level() + corpse.definition.eye_height
	_set_heavy_drag(false)

func _corpse_is_small(corpse: Entity) -> bool:
	return corpse != null and corpse.definition != null and corpse.definition.corpse_pickup_enabled

func _set_heavy_drag(active: bool) -> void:
	if player != null and player.has_method("set_external_speed_multiplier"):
		player.call("set_external_speed_multiplier", heavy_drag_speed_multiplier if active else 1.0)

func _get_ground_level() -> float:
	if player == null:
		return 0.0
	var eye_height: float = player.standing_eye_height
	if player.has_method("get_eye_height"):
		eye_height = float(player.call("get_eye_height"))
	return player.global_position.y - eye_height

func _update_corpse_drag() -> void:
	if dragged_corpse == null or camera == null or player == null:
		return
	var forward := -camera.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		return
	forward = forward.normalized()
	if _corpse_is_small(dragged_corpse):
		dragged_corpse.global_position = camera.global_position + forward * hold_distance
	else:
		var cursor_point := _get_cursor_ground_point()
		var target := Vector3(
			cursor_point.x + _corpse_drag_offset.x,
			_get_ground_level() + dragged_corpse.definition.eye_height,
			cursor_point.z + _corpse_drag_offset.z
		)
		# Keep the corpse within the player's reach even if the cursor is aimed
		# well beyond it. Measure horizontally because the corpse is ground-locked.
		var from_player := Vector3(target.x - player.global_position.x, 0.0, target.z - player.global_position.z)
		if from_player.length() > interaction_range:
			from_player = from_player.normalized() * interaction_range
			target.x = player.global_position.x + from_player.x
			target.z = player.global_position.z + from_player.z
		dragged_corpse.global_position = target

func _get_cursor_ground_point() -> Vector3:
	var ground := _get_ground_level()
	if camera == null or player == null:
		return Vector3(player.global_position.x if player != null else 0.0, ground, 0.0)
	var from := camera.global_position
	var forward := -camera.global_transform.basis.z
	var flat := Vector3(forward.x, 0.0, forward.z)
	if flat.length_squared() < 0.0001:
		flat = Vector3.FORWARD
	flat = flat.normalized()
	if forward.y >= -0.001:
		return Vector3(
			player.global_position.x + flat.x * corpse_slide_distance,
			ground,
			player.global_position.z + flat.z * corpse_slide_distance
		)
	var query := PhysicsRayQueryParameters3D.create(from, from + forward * interaction_ray_length)
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var point: Vector3 = hit.get("position", from)
		return Vector3(point.x, ground, point.z)
	# No surface hit: intersect the cursor ray with the player's ground plane.
	var distance := (ground - from.y) / forward.y
	return Vector3(from.x + forward.x * distance, ground, from.z + forward.z * distance)

func get_focused_corpse() -> Entity:
	if camera == null or player == null:
		return null
	var from := camera.global_position
	var to := from + -camera.global_transform.basis.z * interaction_ray_length
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = interaction_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	var hit_position: Vector3 = hit.get("position", to)
	if from.distance_to(hit_position) > interaction_range:
		return null
	var node := hit.get("collider") as Node
	while node != null:
		var entity := node as Entity
		if entity != null:
			return entity if entity.is_dead() else null
		node = node.get_parent()
	return null

func _try_release() -> bool:
	if held_item == null or not is_instance_valid(held_item):
		return false
	if prevent_illegal_drop:
		var exclude: Array[RID] = [player.get_rid()]
		var target := held_item.get_drop_position(exclude)
		if held_item.overlaps_body_at(target, player):
			return false
	_release()
	return true

func _release() -> void:
	if is_instance_valid(held_item):
		held_item.release_hold()
	held_item = null
	_set_heavy_drag(false)

func _update_hold_position() -> void:
	if not is_instance_valid(held_item):
		return
	if held_item.is_heavy():
		held_item.global_position = _get_heavy_hold_position(held_item)
	else:
		held_item.global_position = _get_hold_position(held_item)

func _get_heavy_hold_position(source_item: WorldItem) -> Vector3:
	if camera == null or player == null:
		return Vector3.ZERO
	var forward := -camera.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		return source_item.global_position
	forward = forward.normalized()
	var extents := source_item.get_collision_extents()
	var target := player.global_position + forward * hold_distance
	target.y = _get_ground_level() + maxf(extents.y, 0.02) + hold_surface_clearance
	return target

func _get_hold_position(source_item: WorldItem = null) -> Vector3:
	if camera == null or player == null:
		return Vector3.ZERO
	var from := camera.global_position
	var forward := -camera.global_transform.basis.z
	var position := from + forward * hold_distance
	var extents := Vector3.ZERO
	if source_item != null:
		extents = source_item.get_collision_extents()
	if extents.is_zero_approx():
		return position
	return _resolve_hold_collision(position, extents, source_item)

## Keep a held object out of geometry. We ask the physics server for the nearest
## resting contact, then push the object along the contact normal by its support
## distance. A few iterations are enough to settle it into open space.
func _resolve_hold_collision(start: Vector3, extents: Vector3, source_item: WorldItem = null) -> Vector3:
	if source_item == null:
		return start
	var shape := source_item.get_collision_shape()
	if shape == null:
		return start
	if _hold_query == null:
		_hold_query = PhysicsShapeQueryParameters3D.new()
	_hold_query.shape = shape
	_hold_query.collision_mask = hold_collision_mask
	_hold_query.collide_with_areas = true
	var exclude: Array[RID] = [player.get_rid()]
	if source_item != null:
		exclude.append(source_item.get_rid())
	_hold_query.exclude = exclude
	_hold_query.margin = 0.0
	var space := camera.get_world_3d().direct_space_state
	var position := start
	for i in 8:
		_hold_query.transform = Transform3D(Basis.IDENTITY, position)
		var rest := space.get_rest_info(_hold_query)
		if rest.is_empty():
			break
		var normal: Vector3 = rest.get("normal", Vector3.ZERO)
		if normal.is_zero_approx():
			break
		normal = normal.normalized()
		# How far the box reaches along this normal; this is the support radius.
		var support := absf(normal.x) * extents.x + absf(normal.y) * extents.y + absf(normal.z) * extents.z
		var point: Vector3 = rest.get("point", position)
		var push := support + hold_surface_clearance - (position - point).dot(normal)
		if push <= 0.0:
			push = maxf(minf(extents.x, minf(extents.y, extents.z)), 0.01)
		position += normal * push
	return position

## Pick the world item that best matches where we are aiming. Alignment wins,
## with distance breaking ties.
func get_focused_item(require_movable: bool = false) -> WorldItem:
	if camera == null or player == null:
		return null
	var forward := -camera.global_transform.basis.z
	var min_dot := cos(deg_to_rad(max_interaction_angle_degrees))
	var best: WorldItem
	var best_alignment := -1.0
	var best_distance := INF
	for node in get_tree().get_nodes_in_group("world_items"):
		var item := node as WorldItem
		if item == null or item.is_held or not item.can_interact:
			continue
		if require_movable and not item.can_move:
			continue
		var to_item := item.global_position - camera.global_position
		var distance := to_item.length()
		if distance > interaction_range or is_zero_approx(distance):
			continue
		var alignment := forward.dot(to_item.normalized())
		if alignment < min_dot:
			continue
		if alignment > best_alignment or (is_equal_approx(alignment, best_alignment) and distance < best_distance):
			best = item
			best_alignment = alignment
			best_distance = distance
	return best
