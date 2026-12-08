class_name TeleportArrival
extends Marker3D
## Arrival point for door teleports. The player spawns here facing the
## marker's forward direction (-Z). Matches a Door by arrival_id.
## Marker Y is the player origin height (capsule center): use ~1.0 m,
## never floor level, or the capsule embeds in the floor slab.

@export var arrival_id: StringName = &""


func _enter_tree() -> void:
	add_to_group("teleport_arrival")
