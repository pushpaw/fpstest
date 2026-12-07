extends CanvasLayer
## Temporary inventory-item targeting mode. The inventory closes, the equipped
## weapon is stowed, and the player picks a world target with left click.

@export var use_range: float = 1.0
@export var use_ray_length: float = 5.0
@export_flags_3d_physics var use_collision_mask: int = 3

var _active: bool = false
var _item: ItemInstance
var _player: CharacterBody3D
var _equipment: EquipmentComponent
var _prompt: Label

func _ready() -> void:
	add_to_group("gameplay_ui")
	layer = 84
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("item_use_controller")
	_build_ui()

func is_active() -> bool:
	return _active

func _process(_delta: float) -> void:
	if _active or _prompt == null:
		return
	var text := _get_interaction_prompt_text()
	_prompt.visible = not text.is_empty()
	if _prompt.visible:
		_prompt.text = text

func _get_interaction_prompt_text() -> String:
	var player := get_tree().get_first_node_in_group("player")
	if player == null:
		return ""
	var interactor := player.get_node_or_null("Interactor")
	if interactor == null or not interactor.has_method("get_interaction_prompt_text"):
		return ""
	return str(interactor.call("get_interaction_prompt_text"))

func begin(item: ItemInstance, player: CharacterBody3D = null) -> bool:
	if item == null or item.definition == null or not item.definition.usable:
		return false
	if player == null:
		player = get_tree().get_first_node_in_group("player") as CharacterBody3D
	if player == null:
		return false
	_player = player
	_equipment = player.get_node_or_null("Equipment") as EquipmentComponent
	if _equipment == null:
		return false
	_item = item
	_equipment.push_stow_state(&"item_use")
	_active = true
	_prompt.text = Localization.t(
		"ui.item_use.prompt",
		"Use %s — LMB: target   RMB: cancel"
	) % item.get_display_name()
	_prompt.visible = true
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	return true

func cancel() -> void:
	_finish()

func _unhandled_input(event: InputEvent) -> void:
	if not _active or not event is InputEventMouseButton or not event.pressed:
		return
	var mouse_event := event as InputEventMouseButton
	if mouse_event.button_index == MOUSE_BUTTON_RIGHT:
		cancel()
		get_viewport().set_input_as_handled()
	elif mouse_event.button_index == MOUSE_BUTTON_LEFT:
		_try_use_at_cursor()
		get_viewport().set_input_as_handled()

func _finish() -> void:
	if not _active:
		return
	_active = false
	_item = null
	_prompt.visible = false
	if _equipment != null and is_instance_valid(_equipment):
		_equipment.pop_stow_state(&"item_use")
	_equipment = null
	_player = null
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

func _try_use_at_cursor() -> bool:
	if _player == null or _item == null:
		return false
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return false
	var from := camera.global_position
	var query := PhysicsRayQueryParameters3D.create(
		from,
		from + -camera.global_transform.basis.z * use_ray_length
	)
	query.collision_mask = use_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = [_player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return false
	var hit_position: Vector3 = hit.get("position", from)
	if from.distance_to(hit_position) > use_range:
		return false
	var target := _find_use_target(hit.get("collider") as Node)
	if target == null:
		return false
	if not bool(target.call("use_item", _item, _player)):
		return false
	_finish()
	return true

func _find_use_target(node: Node) -> Node:
	var current := node
	while current != null:
		if current.has_method("use_item"):
			return current
		current = current.get_parent()
	return null

func _build_ui() -> void:
	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	margin.offset_left = 20.0
	margin.offset_right = -20.0
	margin.offset_top = -96.0
	margin.offset_bottom = -24.0
	add_child(margin)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(center)
	_prompt = Label.new()
	_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.add_theme_font_size_override("font_size", 18)
	_prompt.add_theme_color_override("font_color", Color(1.0, 0.95, 0.7, 1.0))
	_prompt.add_theme_color_override("font_outline_color", Color.BLACK)
	_prompt.add_theme_constant_override("outline_size", 4)
	_prompt.visible = false
	center.add_child(_prompt)
