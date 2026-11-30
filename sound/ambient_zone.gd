class_name AmbientZone
extends Area3D
## An area that overrides the background noise level for listeners inside it.
## Higher priority wins; ties go to the loudest ambient value.

@export_range(0.0, 140.0, 0.1) var ambient_db: float = 35.0
@export var ambient_priority: int = 0
@export_flags_3d_physics var listener_mask: int = 1

func _ready() -> void:
	add_to_group("ambient_zones")
	# Layer 0 keeps the zone out of interaction/occlusion rays while the mask
	# still lets it detect player and entity bodies.
	collision_layer = 0
	collision_mask = listener_mask
	monitoring = true
