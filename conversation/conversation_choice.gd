class_name ConversationChoice
extends Resource
## A player response. The parser fills in the text plus optional condition and
## action strings, and ConversationManager decides whether it is available.

@export var id: StringName = &""
@export var translations: Dictionary = {}
@export var next_id: StringName = &""
@export var condition: String = ""
@export var action: String = ""

func get_localized_text() -> String:
	return Localization.translate_dict(translations)
