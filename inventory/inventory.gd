class_name Inventory
extends Resource
## Plain data container for items. It knows stack rules and emits signals for
## the UI and gameplay systems; it does not know anything about the player.

signal inventory_changed
signal item_added(item: ItemInstance, amount: int)
signal item_removed(item: ItemInstance, amount: int)

@export var items: Array[ItemInstance] = []

func can_accept_item(item: ItemInstance) -> bool:
	if item == null or item.definition == null or item.quantity <= 0:
		return false
	return true

## Add up to the item's quantity (or a specific amount). Returns how many were
## actually accepted so callers can detect full/partial failures.
func add_item(item: ItemInstance, amount: int = -1) -> int:
	if not can_accept_item(item):
		return 0
	var requested := item.quantity if amount < 0 else mini(amount, item.quantity)
	if requested <= 0:
		return 0

	# Unique and non-stackable items live as their own entry. No merging.
	if item.is_unique() or not item.definition.is_stackable():
		if items.has(item):
			return 0
		item.quantity = 1
		items.append(item)
		item_added.emit(item, 1)
		inventory_changed.emit()
		return 1

	# Fill existing stacks first, then spill whatever is left into a new stack.
	var remaining := requested
	for existing in items:
		if remaining <= 0:
			break
		if not existing.can_stack_with(item):
			continue
		var space := item.definition.max_stack - existing.quantity
		if space <= 0:
			continue
		var moved := mini(space, remaining)
		existing.quantity += moved
		remaining -= moved

	if remaining > 0:
		var stack := ItemInstance.new()
		stack.definition = item.definition
		stack.quantity = remaining
		items.append(stack)
		remaining = 0

	var added := requested - remaining
	if added > 0:
		item_added.emit(item, added)
		inventory_changed.emit()
	return added

## Remove up to the requested amount. Returns how many were actually removed.
func remove_item(item: ItemInstance, amount: int = -1) -> int:
	if item == null or item.definition == null:
		return 0
	var requested := item.quantity if amount < 0 else amount
	if requested <= 0:
		return 0

	if item.is_unique() or not item.definition.is_stackable():
		if not items.has(item):
			return 0
		items.erase(item)
		item_removed.emit(item, 1)
		inventory_changed.emit()
		return 1

	# Walk backwards so removing an empty stack does not disturb our index.
	var remaining := requested
	for i in range(items.size() - 1, -1, -1):
		var existing := items[i]
		if not existing.can_stack_with(item):
			continue
		var removed := mini(existing.quantity, remaining)
		existing.quantity -= removed
		remaining -= removed
		if existing.quantity <= 0:
			items.remove_at(i)
		if remaining <= 0:
			break

	var removed_total := requested - remaining
	if removed_total > 0:
		item_removed.emit(item, removed_total)
		inventory_changed.emit()
	return removed_total

func has_item(item: ItemInstance, amount: int = 1) -> bool:
	if item == null or item.definition == null or amount <= 0:
		return false
	if item.is_unique() or not item.definition.is_stackable():
		return items.has(item) and amount == 1
	var total := 0
	for existing in items:
		if existing.can_stack_with(item):
			total += existing.quantity
	return total >= amount

func has_definition(definition: ItemDefinition, amount: int = 1) -> bool:
	return count_definition(definition) >= amount

func count_definition(definition: ItemDefinition) -> int:
	if definition == null:
		return 0
	var total := 0
	for item in items:
		if item.definition == definition:
			total += item.quantity
	return total

func find_definition(definition: ItemDefinition) -> Array[ItemInstance]:
	var result: Array[ItemInstance] = []
	if definition == null:
		return result
	for item in items:
		if item.definition == definition:
			result.append(item)
	return result

## Move items between inventories. We add first, then remove only what the target
## actually accepted, so a full target cannot eat the source stack.
func transfer_to(target: Inventory, item: ItemInstance, amount: int = -1) -> int:
	if target == null or target == self or item == null:
		return 0
	var moved := target.add_item(item, amount)
	if moved > 0:
		remove_item(item, moved)
	return moved

func clear() -> void:
	if items.is_empty():
		return
	items.clear()
	inventory_changed.emit()

func is_empty() -> bool:
	return items.is_empty()
