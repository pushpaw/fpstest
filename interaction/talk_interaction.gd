class_name TalkInteraction
extends Interaction
## Starts a conversation with an entity that has dialogue assigned.

func _init() -> void:
	display_name = "Talk"
	display_name_key = &"interaction.talk"
	interaction_id = &"talk"

func can_execute(context: InteractionContext) -> bool:
	if context == null:
		return false
	var entity := context.target as Entity
	return entity != null and entity.is_alive() and entity.definition != null and entity.definition.has_conversation and not entity.definition.conversation_file.is_empty()

func execute(context: InteractionContext) -> bool:
	if not can_execute(context):
		return false
	var entity := context.target as Entity
	return ConversationManager.start_conversation(entity)
