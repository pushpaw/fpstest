extends CanvasLayer
## The inventory panel. We rebuild the item rows each time it opens or something
## changes, show action buttons for the selected item, and keep the equipment
## summary in sync with EquipmentComponent.

@export var player_path: NodePath = ^"../Player"
@export var inventory_action: StringName = &"inventory"

@onready var root: Control = $Root
@onready var title: Label = $Root/Center/Panel/Margin/VBox/Title
@onready var items_list: VBoxContainer = $Root/Center/Panel/Margin/VBox/Items
@onready var margin: MarginContainer = $Root/Center/Panel/Margin
@onready var vbox: VBoxContainer = $Root/Center/Panel/Margin/VBox

@onready var player: CharacterBody3D = get_node_or_null(player_path) as CharacterBody3D
@onready var inventory_component: InventoryComponent = player.get_node_or_null("InventoryComponent") as InventoryComponent if player != null else null
@onready var interactor: Node = player.get_node_or_null("Interactor") if player != null else null
@onready var equipment_component: EquipmentComponent = player.get_node_or_null("Equipment") as EquipmentComponent if player != null else null
@onready var equipment_label: Label = $Root/Center/Panel/Margin/VBox/Equipment/EquipmentLabel
@onready var primary_label: Label = $Root/Center/Panel/Margin/VBox/Equipment/PrimaryRow/PrimaryLabel
@onready var secondary_label: Label = $Root/Center/Panel/Margin/VBox/Equipment/SecondaryRow/SecondaryLabel
@onready var unequip_primary_button: Button = $Root/Center/Panel/Margin/VBox/Equipment/PrimaryRow/UnequipPrimaryButton
@onready var unequip_secondary_button: Button = $Root/Center/Panel/Margin/VBox/Equipment/SecondaryRow/UnequipSecondaryButton

var _active_item: ItemInstance

func _ready() -> void:
	# Inventory should still work while paused, so it does not inherit pause.
	process_mode = PROCESS_MODE_ALWAYS
	add_to_group("inventory_ui")
	add_to_group("gameplay_ui")
	Localization.language_changed.connect(_on_language_changed)
	root.visible = false
	if inventory_component != null:
		inventory_component.changed.connect(_on_inventory_changed)
	if equipment_component != null:
		equipment_component.equipment_changed.connect(_on_equipment_changed)
		equipment_component.deployed_changed.connect(_on_equipment_changed)
	unequip_primary_button.pressed.connect(_on_unequip_pressed.bind(EquipmentComponent.Slot.PRIMARY))
	unequip_secondary_button.pressed.connect(_on_unequip_pressed.bind(EquipmentComponent.Slot.SECONDARY))
	# A little styling here keeps the panel readable without making a new theme.
	title.add_theme_font_size_override("font_size", 32)
	title.add_theme_color_override("font_color", Color.WHITE)
	title.add_theme_color_override("font_outline_color", Color.BLACK)
	title.add_theme_constant_override("outline_size", 4)
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_bottom", 16)
	vbox.add_theme_constant_override("separation", 12)
	items_list.add_theme_constant_override("separation", 8)
	equipment_label.add_theme_font_size_override("font_size", 22)
	equipment_label.add_theme_color_override("font_color", Color.WHITE)
	equipment_label.add_theme_color_override("font_outline_color", Color.BLACK)
	equipment_label.add_theme_constant_override("outline_size", 3)
	for label in [primary_label, secondary_label]:
		label.add_theme_font_size_override("font_size", 18)
		label.add_theme_color_override("font_color", Color.WHITE)
		label.add_theme_color_override("font_outline_color", Color.BLACK)
		label.add_theme_constant_override("outline_size", 3)
	_refresh_text()

func _input(event: InputEvent) -> void:
	# Death is terminal: no inventory toggling while the death screen is active.
	if player != null and player.has_method("is_dead") and bool(player.call("is_dead")):
		return
	# Dialogue and corpse containers own the keyboard while they are open.
	var conversation_manager := get_node_or_null("/root/ConversationManager")
	if conversation_manager != null and conversation_manager.is_open():
		return
	var container_ui := get_node_or_null("/root/ContainerUI")
	if container_ui != null and container_ui.is_open():
		return
	if event.is_action_pressed(inventory_action):
		if _pause_menu_is_open():
			return
		if is_open():
			close()
		else:
			open()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel") and is_open():
		close()
		get_viewport().set_input_as_handled()

func is_open() -> bool:
	return root.visible

func open() -> void:
	var item_use := get_node_or_null("/root/ItemUseController")
	if item_use != null:
		item_use.cancel()
	if player != null:
		player.call("set_input_locked", true)
		player.call("set_crouch_locked", true)
	root.visible = true
	_active_item = null
	_refresh_list()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func close() -> void:
	_active_item = null
	_refresh_list()
	root.visible = false
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if player != null:
		player.call("set_input_locked", false)
		player.call("set_crouch_locked", false)

func _pause_menu_is_open() -> bool:
	var pause_menu := get_tree().get_first_node_in_group("pause_menu")
	return pause_menu != null and pause_menu.is_open()

func _refresh_list() -> void:
	_refresh_equipment()
	# Rows are disposable; rebuild the whole list from the current inventory.
	for child in items_list.get_children():
		items_list.remove_child(child)
		child.queue_free()
	if inventory_component == null or inventory_component.inventory == null:
		_add_empty_label()
		return
	var items := inventory_component.inventory.items
	if _active_item != null and not items.has(_active_item):
		_active_item = null
	if items.is_empty():
		_add_empty_label()
		return
	for instance in items:
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var item_button := Button.new()
		item_button.text = instance.get_display_name()
		item_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		item_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		item_button.add_theme_font_size_override("font_size", 18)
		item_button.pressed.connect(_on_item_pressed.bind(instance))
		row.add_child(item_button)
		# These action buttons only show for the selected row, keeping the list tidy.
		var use_button := Button.new()
		use_button.text = Localization.t("ui.inventory.use", "Use")
		use_button.add_theme_font_size_override("font_size", 16)
		use_button.visible = instance == _active_item and instance.definition != null and instance.definition.usable
		use_button.pressed.connect(_on_use_pressed.bind(instance))
		row.add_child(use_button)
		var drop_button := Button.new()
		drop_button.text = Localization.t("ui.inventory.drop", "Drop")
		drop_button.add_theme_font_size_override("font_size", 16)
		drop_button.visible = instance == _active_item
		drop_button.pressed.connect(_on_drop_pressed.bind(instance))
		row.add_child(drop_button)
		var equip_primary_button := Button.new()
		equip_primary_button.text = Localization.t("ui.inventory.equip_primary", "Equip Primary")
		equip_primary_button.add_theme_font_size_override("font_size", 16)
		equip_primary_button.visible = instance == _active_item and instance.definition is WeaponDefinition
		equip_primary_button.disabled = equipment_component != null and equipment_component.get_slot(EquipmentComponent.Slot.PRIMARY) == instance
		equip_primary_button.pressed.connect(_on_equip_pressed.bind(instance, EquipmentComponent.Slot.PRIMARY))
		row.add_child(equip_primary_button)
		var equip_secondary_button := Button.new()
		equip_secondary_button.text = Localization.t("ui.inventory.equip_secondary", "Equip Secondary")
		equip_secondary_button.add_theme_font_size_override("font_size", 16)
		equip_secondary_button.visible = instance == _active_item and instance.definition is WeaponDefinition
		equip_secondary_button.disabled = equipment_component != null and equipment_component.get_slot(EquipmentComponent.Slot.SECONDARY) == instance
		equip_secondary_button.pressed.connect(_on_equip_pressed.bind(instance, EquipmentComponent.Slot.SECONDARY))
		row.add_child(equip_secondary_button)
		items_list.add_child(row)

func _add_empty_label() -> void:
	var label := Label.new()
	label.text = Localization.t("ui.inventory.empty", "Empty")
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 3)
	items_list.add_child(label)

func _on_item_pressed(instance: ItemInstance) -> void:
	_active_item = instance
	_refresh_list()

func _on_inventory_changed() -> void:
	if is_open():
		_refresh_list()

func _on_use_pressed(instance: ItemInstance) -> void:
	if instance == null:
		return
	close()
	var item_use := get_node_or_null("/root/ItemUseController")
	if item_use != null:
		item_use.begin(instance, player)

func _on_drop_pressed(instance: ItemInstance) -> void:
	if interactor == null:
		return
	var dropped = interactor.call("drop_item", instance)
	if dropped == true and _active_item == instance:
		_active_item = null
	_refresh_list()

func _refresh_text() -> void:
	title.text = Localization.t("ui.inventory.title", "Inventory")
	equipment_label.text = Localization.t("ui.inventory.equipment", "Equipment")
	unequip_primary_button.text = Localization.t("ui.inventory.unequip", "Unequip")
	unequip_secondary_button.text = Localization.t("ui.inventory.unequip", "Unequip")

func _on_language_changed(_locale: String) -> void:
	_refresh_text()
	if is_open():
		_refresh_list()

func _refresh_equipment() -> void:
	var primary_prefix := Localization.t("ui.inventory.primary", "Primary")
	var secondary_prefix := Localization.t("ui.inventory.secondary", "Secondary")
	if equipment_component == null:
		primary_label.text = _slot_text(primary_prefix, null, false)
		secondary_label.text = _slot_text(secondary_prefix, null, false)
		unequip_primary_button.visible = false
		unequip_secondary_button.visible = false
		return
	var primary := equipment_component.get_slot(EquipmentComponent.Slot.PRIMARY)
	var secondary := equipment_component.get_slot(EquipmentComponent.Slot.SECONDARY)
	primary_label.text = _slot_text(primary_prefix, primary, equipment_component.is_deployed(EquipmentComponent.Slot.PRIMARY))
	secondary_label.text = _slot_text(secondary_prefix, secondary, equipment_component.is_deployed(EquipmentComponent.Slot.SECONDARY))
	unequip_primary_button.visible = primary != null
	unequip_secondary_button.visible = secondary != null

func _slot_name(instance: ItemInstance) -> String:
	if instance == null or instance.definition == null:
		return Localization.t("ui.inventory.empty", "Empty")
	return instance.get_display_name()

func _slot_text(prefix: String, instance: ItemInstance, deployed: bool) -> String:
	var text := "%s: %s" % [prefix, _slot_name(instance)]
	if deployed:
		text += "  " + Localization.t("ui.inventory.deployed", "[Deployed]")
	return text

func _on_equipment_changed(_slot: int = 0) -> void:
	if is_open():
		_refresh_list()

func _on_equip_pressed(instance: ItemInstance, slot: int) -> void:
	if equipment_component == null:
		return
	equipment_component.equip(instance, slot)
	_refresh_list()

func _on_unequip_pressed(slot: int) -> void:
	if equipment_component == null:
		return
	equipment_component.unequip(slot)
	_refresh_list()
