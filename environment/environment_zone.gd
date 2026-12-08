class_name EnvironmentZone
extends Area3D
## A manually placed environment information volume. It supplies gameplay
## ambient light and background noise for anything inside it. Higher priority
## wins; ties prefer the brighter light / louder noise. Outside every zone the
## ambient light is 0.0 (pitch black).

@export_range(0.0, 100000.0, 0.01) var ambient_lux: float = 0.0
@export var ambient_color: Color = Color(0.85, 0.9, 1.0)
## Multiplier applied only to the visual fill, so the render can be dimmer than
## the gameplay ambient_lux without changing perception.
@export_range(0.0, 16.0, 0.01) var visual_fill_scale: float = 1.0
@export_range(0.0, 140.0, 0.1) var ambient_db: float = 35.0
@export_range(0.0, 2.0, 0.05) var wind_speed_multiplier: float = 1.0
@export_range(-180.0, 180.0, 1.0) var wind_direction_offset_degrees: float = 0.0
@export var ambient_priority: int = 0
## Extents used for point/body containment and for the editor gizmo shape.
@export var volume_size: Vector3 = Vector3(6, 4, 6)
@export_flags_3d_physics var listener_mask: int = 1

func _ready() -> void:
	add_to_group("environment_zones")
	# Layer 0 keeps the zone out of interaction/occlusion rays.
	collision_layer = 0
	collision_mask = listener_mask
	monitoring = true
	_sync_shape()

func _sync_shape() -> void:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision == null or not (collision.shape is BoxShape3D):
		return
	var box := collision.shape.duplicate() as BoxShape3D
	box.size = volume_size
	collision.shape = box

func contains_point(world_position: Vector3) -> bool:
	var local := to_local(world_position)
	var half := volume_size * 0.5
	return absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z
