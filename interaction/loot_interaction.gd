class_name LootInteraction
extends Interaction
## Opens a dead entity's inventory as a one-way container.

func _init() -> void:
	display_name = "Open"
	display_name_key = &"interaction.open_container"
	interaction_id = &"open_container"

func can_execute(context: InteractionContext) -> bool:
	if context == null:
		return false
	var entity := context.target as Entity
	return entity != null and entity.is_dead() and entity.get_inventory() != null

func execute(context: InteractionContext) -> bool:
	if not can_execute(context):
		return false
	var entity := context.target as Entity
	return ContainerUI.open(entity, context.actor)
