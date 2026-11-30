class_name ItemInstance
extends Resource
## A concrete item in an inventory or in the world. It points at a shared
## ItemDefinition and adds the bits that can differ per copy: quantity, id, state.

@export var definition: ItemDefinition
@export_range(1, 9999) var quantity: int = 1
@export var instance_id: StringName = &""
@export var state: Dictionary = {}

## A unique instance has an id or custom state, so it should not merge with others.
func is_unique() -> bool:
	return not instance_id.is_empty() or not state.is_empty()

## True when the definition is embedded in the instance instead of loaded from
## disk; useful for test items created at runtime.
func has_inline_definition() -> bool:
	return definition != null and definition.resource_path.is_empty()

func can_stack_with(other: ItemInstance) -> bool:
	if other == null or definition == null or other.definition == null:
		return false
	if definition != other.definition:
		return false
	if not definition.is_stackable():
		return false
	return not is_unique() and not other.is_unique()

func get_display_name() -> String:
	if definition == null:
		return Localization.t("item.unknown.name", "Unknown Item")
	return definition.get_localized_display_name()
