class_name InventoryComponent
extends Node
## Node wrapper so an Inventory resource can live on a player or entity. We
## duplicate the exported resource so scene instances do not share the same bag.

signal changed
signal item_added(item: ItemInstance, amount: int)
signal item_removed(item: ItemInstance, amount: int)

@export var inventory: Inventory

func _ready() -> void:
	if inventory == null:
		inventory = Inventory.new()
	else:
		# Each actor gets its own copy of the starting inventory.
		inventory = inventory.duplicate(true) as Inventory
	inventory.inventory_changed.connect(_on_inventory_changed)
	inventory.item_added.connect(_on_item_added)
	inventory.item_removed.connect(_on_item_removed)

func add_item(item: ItemInstance, amount: int = -1) -> int:
	return inventory.add_item(item, amount)

func remove_item(item: ItemInstance, amount: int = -1) -> int:
	return inventory.remove_item(item, amount)

func has_item(item: ItemInstance, amount: int = 1) -> bool:
	return inventory.has_item(item, amount)

func has_definition(definition: ItemDefinition, amount: int = 1) -> bool:
	return inventory.has_definition(definition, amount)

func transfer_to(target: InventoryComponent, item: ItemInstance, amount: int = -1) -> int:
	if target == null:
		return 0
	return inventory.transfer_to(target.inventory, item, amount)

## Re-broadcast the resource signals so sibling components can listen to this
## node without poking into the Inventory resource directly.
func _on_inventory_changed() -> void:
	changed.emit()

func _on_item_added(item: ItemInstance, amount: int) -> void:
	item_added.emit(item, amount)

func _on_item_removed(item: ItemInstance, amount: int) -> void:
	item_removed.emit(item, amount)
