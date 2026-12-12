class_name EquipmentComponent
extends Node
## Two equipment slots and one "deployed" hand. The deployed slot decides which
## item is visible in the viewmodel and which one tools act through.

signal equipment_changed
signal deployed_changed(slot: int)
signal stowed_changed(stowed: bool)

enum Slot { PRIMARY, SECONDARY }

@export var viewmodel_path: NodePath = ^"../Camera/EquippedItem"

@onready var inventory_component: InventoryComponent = get_parent().get_node_or_null("InventoryComponent") as InventoryComponent
@onready var viewmodel: EquippedItemViewmodel = get_node_or_null(viewmodel_path) as EquippedItemViewmodel

var primary: ItemInstance
var secondary: ItemInstance
var deployed_slot: int = Slot.PRIMARY
var stowed: bool = false
## Systems that currently require the weapon to be stowed (item use, Z hold).
## The stow value from before the first request is restored when the last leaves.
var _stow_requests: Dictionary = {}
var _stowed_before_requests: bool = false

func _ready() -> void:
	if inventory_component != null:
		inventory_component.changed.connect(_on_inventory_changed)
	_refresh_viewmodel()

func equip(item: ItemInstance, slot: int) -> bool:
	if item == null or item.definition == null:
		return false
	# Only weapon definitions are equippable (single rule, enforced
	# here so every path — long-press, inventory UI, quick-swap —
	# agrees). Non-weapons can be carried/held but never equipped.
	if not (item.definition is WeaponDefinition):
		return false
	if inventory_component == null or inventory_component.inventory == null:
		return false
	if not inventory_component.inventory.items.has(item):
		return false
	if slot == Slot.PRIMARY:
		# An instance can only live in one slot at a time.
		if secondary == item:
			secondary = null
		primary = item
	elif slot == Slot.SECONDARY:
		if primary == item:
			primary = null
		secondary = item
	else:
		return false
	equipment_changed.emit()
	_refresh_viewmodel()
	return true

func unequip(slot: int) -> bool:
	if slot == Slot.PRIMARY:
		if primary == null:
			return false
		primary = null
	elif slot == Slot.SECONDARY:
		if secondary == null:
			return false
		secondary = null
	else:
		return false
	equipment_changed.emit()
	_refresh_viewmodel()
	return true

func get_slot(slot: int) -> ItemInstance:
	if slot == Slot.PRIMARY:
		return primary
	if slot == Slot.SECONDARY:
		return secondary
	return null

func is_equipped(item: ItemInstance) -> bool:
	return item != null and (item == primary or item == secondary)

## Q swaps which slot is in hand.
func quick_switch() -> int:
	return deploy(Slot.SECONDARY if deployed_slot == Slot.PRIMARY else Slot.PRIMARY)

func deploy(slot: int) -> int:
	if slot != Slot.PRIMARY and slot != Slot.SECONDARY:
		return deployed_slot
	if deployed_slot == slot:
		return deployed_slot
	deployed_slot = slot
	deployed_changed.emit(deployed_slot)
	_refresh_viewmodel()
	return deployed_slot

func get_deployed_slot() -> int:
	return deployed_slot

func is_stowed() -> bool:
	return stowed

func set_stowed(value: bool) -> void:
	if stowed == value:
		return
	stowed = value
	stowed_changed.emit(stowed)
	_refresh_viewmodel()

func toggle_stowed() -> void:
	set_stowed(not stowed)

## Ask for the weapon to stay stowed while a temporary mode is active. Multiple
## systems can hold the same state; the pre-request value returns after the last
## one releases. This replaces each caller saving and restoring stowed itself.
func push_stow_state(reason: StringName) -> void:
	if reason.is_empty() or _stow_requests.has(reason):
		return
	if _stow_requests.is_empty():
		_stowed_before_requests = stowed
	_stow_requests[reason] = true
	set_stowed(true)

func pop_stow_state(reason: StringName) -> void:
	if not _stow_requests.has(reason):
		return
	_stow_requests.erase(reason)
	if _stow_requests.is_empty():
		set_stowed(_stowed_before_requests)

func has_stow_state(reason: StringName) -> bool:
	return _stow_requests.has(reason)

func has_any_stow_request() -> bool:
	return not _stow_requests.is_empty()

func get_deployed_item() -> ItemInstance:
	return get_slot(deployed_slot)

func is_deployed(slot: int) -> bool:
	return deployed_slot == slot

func _on_inventory_changed() -> void:
	# Items can disappear through dropping or other systems; automatically clear
	# any slot that no longer points at something in the inventory.
	var changed := false
	var inventory := inventory_component.inventory if inventory_component != null else null
	if primary != null and (inventory == null or not inventory.items.has(primary)):
		primary = null
		changed = true
	if secondary != null and (inventory == null or not inventory.items.has(secondary)):
		secondary = null
		changed = true
	if changed:
		equipment_changed.emit()
		_refresh_viewmodel()

func _refresh_viewmodel() -> void:
	if viewmodel == null:
		return
	if stowed:
		viewmodel.clear()
		return
	var item := get_deployed_item()
	if item == null or item.definition == null:
		viewmodel.clear()
		return
	# Prefer a real viewmodel scene, otherwise fall back to a colored cube so the
	# player still gets feedback for data-only items.
	if item.definition.viewmodel_scene != null:
		viewmodel.show_model(item.definition.viewmodel_scene)
	else:
		viewmodel.show_placeholder(item.definition.color)
