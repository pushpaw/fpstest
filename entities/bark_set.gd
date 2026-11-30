class_name BarkSet
extends Resource
## A bag of bark lines for one NPC. Entity uses the whole set for timed barks;
## individual lines can also be requested by id for reactive moments.

@export var barks: Array[BarkLine] = []

## Find a specific line, such as "sees_you", by id.
func get_bark(id: StringName) -> BarkLine:
	for bark in barks:
		if bark != null and bark.id == id:
			return bark
	return null
