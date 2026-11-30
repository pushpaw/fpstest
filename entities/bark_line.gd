class_name BarkLine
extends Resource
## One line an NPC can say. Translations live inline so writers can add content
## without touching code; audio is optional.

@export var id: StringName = &""
@export var translations: Dictionary = {}
@export var audio: AudioStream
## This is really a selection weight, not a literal chance. Bigger lines get
## picked more often by Entity._pick_bark().
@export_range(0.0, 100.0, 0.01) var chance_modifier: float = 1.0

## Pull the best translation for the current language.
func get_localized_text() -> String:
	return Localization.translate_dict(translations)
