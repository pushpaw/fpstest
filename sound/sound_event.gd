class_name SoundEvent
extends RefCounted
## One emitted sound. Listeners receive this and decide whether it is audible to
## them. Caption and semantic data ride along, but HearingComponent never needs
## to interpret it.

var definition: SoundDefinition
var stream: AudioStream
var position: Vector3
var source: Node3D
var source_id: int = 0
var source_name: String = ""
var time: float = 0.0
var gain_db: float = 0.0
var loudness_db: float = 0.0
var max_distance: float = 0.0
var occlusion_db: float = 0.0
var caption_key: StringName = &""
var caption_text: String = ""
var caption_category: StringName = &""
var caption_priority: int = 0
var tags: Array[StringName] = []

func get_caption_text() -> String:
	if not caption_key.is_empty():
		return Localization.t(caption_key, caption_text)
	return caption_text

func has_tag(tag: StringName) -> bool:
	return tags.has(tag)
