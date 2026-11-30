class_name Interaction
extends Resource
## Base class for a data-driven interaction verb. The interactor only sees an
## InteractionComponent; the resource decides whether and how the action runs.

@export var display_name: String = "Interact"
@export var display_name_key: StringName = &""
@export var interaction_id: StringName = &""

func get_display_name() -> String:
	return Localization.t(display_name_key, display_name)

## Override this when the action needs a certain target, inventory state, etc.
func can_execute(_context: InteractionContext) -> bool:
	return true

## Do the thing. Return true only if the interaction actually happened.
func execute(_context: InteractionContext) -> bool:
	return false
