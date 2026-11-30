class_name PickUpInteraction
extends Interaction
## Moves a WorldItem's item instance into the player's inventory.

func can_execute(context: InteractionContext) -> bool:
	if context == null or context.inventory == null:
		return false
	var item := context.target as WorldItem
	if item == null or not item.can_pick_up:
		return false
	# Do not allow pulling an item out from under a stack.
	if not item.can_be_removed():
		return false
	var instance := item.get_item_instance()
	return instance != null and context.inventory.can_accept_item(instance)

func execute(context: InteractionContext) -> bool:
	if not can_execute(context):
		return false
	var item := context.target as WorldItem
	var instance := item.get_item_instance()
	var expected := instance.quantity
	var added := context.inventory.add_item(instance)
	# If the inventory could only take part of the stack, put that part back and
	# leave the world item alone. Picking up is all-or-nothing for now.
	if added != expected:
		if added > 0:
			context.inventory.remove_item(instance, added)
		return false
	item.queue_free()
	return true
