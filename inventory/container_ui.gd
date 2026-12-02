extends CanvasLayer
## Simple one-way loot panel for dead entities. It is intentionally separate from
## the player inventory so corpse containers can be added without a full dual-pane
## inventory rewrite.

var _panel: PanelContainer
var _title: Label
var _items: VBoxContainer
var _container_entity: Entity
var _container_inventory: Inventory
var _actor: Node3D
var _player_inventory: Inventory

func _ready() -> void:
	add_to_group("gameplay_ui")
	layer = 86
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("container_ui")
	_build_ui()

func is_open() -> bool:
	return _panel != null and _panel.visible

func open(entity: Entity, actor: Node3D) -> bool:
	if entity == null or not is_instance_valid(entity) or actor == null:
		return false
	var container := entity.get_inventory()
	if container == null:
		return false
	var component := actor.get_node_or_null("InventoryComponent") as InventoryComponent
	if component == null or component.inventory == null:
		return false
	_container_entity = entity
	_container_inventory = container
	_actor = actor
	_player_inventory = component.inventory
	if actor.has_method("set_input_locked"):
		actor.call("set_input_locked", true)
	if actor.has_method("set_crouch_locked"):
		actor.call("set_crouch_locked", true)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_panel.visible = true
	_refresh()
	return true

func close() -> void:
	if not is_open():
		return
	_panel.visible = false
	_container_entity = null
	_container_inventory = null
	_player_inventory = null
	if _actor != null and is_instance_valid(_actor):
		if _actor.has_method("set_input_locked"):
			_actor.call("set_input_locked", false)
		if _actor.has_method("set_crouch_locked"):
			_actor.call("set_crouch_locked", false)
	_actor = null
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

func _input(event: InputEvent) -> void:
	if not is_open():
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("inventory"):
		close()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_RIGHT:
			close()
			get_viewport().set_input_as_handled()

func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.offset_left = -240.0
	_panel.offset_right = 240.0
	_panel.offset_top = -180.0
	_panel.offset_bottom = 180.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.04, 0.06, 0.94)
	style.border_color = Color(0.6, 0.8, 1.0, 0.8)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_bottom", 16)
	_panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	margin.add_child(box)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 26)
	_title.add_theme_color_override("font_color", Color.WHITE)
	_title.add_theme_color_override("font_outline_color", Color.BLACK)
	_title.add_theme_constant_override("outline_size", 4)
	box.add_child(_title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 230)
	box.add_child(scroll)
	_items = VBoxContainer.new()
	_items.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_items.add_theme_constant_override("separation", 8)
	scroll.add_child(_items)
	var hint := Label.new()
	hint.text = "Esc / Tab / Right Click: Close"
	hint.add_theme_font_size_override("font_size", 14)
	hint.add_theme_color_override("font_color", Color(0.75, 0.8, 0.9, 1))
	box.add_child(hint)
	_panel.visible = false

func _refresh() -> void:
	for child in _items.get_children():
		_items.remove_child(child)
		child.queue_free()
	if _container_inventory == null:
		_add_empty()
		return
	_title.text = "%s Inventory" % _container_entity.get_interactable_name()
	if _container_inventory.items.is_empty():
		_add_empty()
		return
	for instance in _container_inventory.items:
		if instance == null:
			continue
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var label := Label.new()
		label.text = instance.get_display_name()
		if instance.quantity > 1:
			label.text += " x%d" % instance.quantity
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.add_theme_font_size_override("font_size", 18)
		row.add_child(label)
		var take := Button.new()
		take.text = Localization.t("ui.container.take", "Take")
		take.add_theme_font_size_override("font_size", 16)
		take.pressed.connect(_take.bind(instance))
		row.add_child(take)
		_items.add_child(row)

func _add_empty() -> void:
	var label := Label.new()
	label.text = Localization.t("ui.container.empty", "Empty")
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", Color.WHITE)
	_items.add_child(label)

func _take(instance: ItemInstance) -> void:
	if _container_inventory == null or _player_inventory == null or instance == null:
		return
	if _container_inventory.transfer_to(_player_inventory, instance) > 0:
		_refresh()
