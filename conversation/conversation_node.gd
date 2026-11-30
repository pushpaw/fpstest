class_name ConversationNode
extends Resource
## A single spoken beat in a conversation. It can point at the next node, run
## actions, and offer choices to the player.

@export var id: StringName = &""
@export var speaker: StringName = &"npc"
@export var translations: Dictionary = {}
@export var next_id: StringName = &""
@export var action: String = ""
@export var choices: Array[ConversationChoice] = []

## Pick the right translation for the language we are currently using.
func get_localized_text() -> String:
	return Localization.translate_dict(translations)
