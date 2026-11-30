class_name ItemDefinition
extends Resource
## Shared data for a kind of item: name, stack size, color, viewmodel, and how
## it looks/handles in the world.

@export var id: StringName = &""
@export var display_name: String = ""
@export var display_name_key: StringName = &""
@export_multiline var description: String = ""
@export var description_key: StringName = &""
@export var icon: Texture2D
## One means unique/non-stackable; anything above one can merge in inventories.
@export_range(1, 9999) var max_stack: int = 1
@export var tags: Array[StringName] = []
## Non-empty on key items. Doors compare their lock ID against this.
@export var key_id: StringName = &""
@export var color: Color = Color.WHITE
@export var viewmodel_scene: PackedScene

@export_group("World")
## Physical size used by WorldItem for its mesh, collision, and drop shapes.
@export_range(0.01, 10.0, 0.01) var world_size: float = 0.1
@export var player_collidable: bool = false

func is_stackable() -> bool:
	return max_stack > 1

func has_tag(tag: StringName) -> bool:
	return tags.has(tag)

func get_localized_display_name() -> String:
	return Localization.t(display_name_key, display_name)

func get_localized_description() -> String:
	return Localization.t(description_key, description)
