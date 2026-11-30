class_name ConversationSet
extends Resource
## Everything parsed from one .conv file. A set can hold several conversations;
## ConversationManager picks the first one whose condition passes.

@export var conversations: Array[ConversationDefinition] = []

func get_conversation(id: StringName) -> ConversationDefinition:
	for conversation in conversations:
		if conversation != null and conversation.id == id:
			return conversation
	return null
