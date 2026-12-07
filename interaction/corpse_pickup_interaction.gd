class_name CorpsePickupInteraction
extends Interaction
## Picks a small corpse up as a unique inventory item. The item carries enough
## corpse state to recreate the same dead entity if it is dropped later.

func _init() -> void:
	display_name = "Pick Up"
	display_name_key = &"interaction.pick_up"
	interaction_id = &"pick_up_corpse"

func can_execute(context: InteractionContext) -> bool:
	if context == null or context.inventory == null:
		return false
	var entity := context.target as Entity
	if entity == null or not entity.can_pick_up_corpse():
		return false
	var probe := ItemInstance.new()
	probe.definition = entity.get_corpse_item_definition()
	return context.inventory.can_accept_item(probe)

func execute(context: InteractionContext) -> bool:
	if not can_execute(context):
		return false
	var entity := context.target as Entity
	var item := entity.create_corpse_item()
	if item == null or context.inventory.add_item(item) <= 0:
		return false
	entity.queue_free()
	return true
