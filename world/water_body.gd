class_name WaterBody
extends Area3D

@export var material: WorldMaterial


func get_world_material() -> WorldMaterial:
	return material if material != null else WorldMaterials.DEFAULT_MATERIAL


func get_assigned_world_material() -> WorldMaterial:
	return material


func get_water_top_y() -> float:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision != null and collision.shape is BoxShape3D:
		return collision.global_position.y + (collision.shape as BoxShape3D).size.y * 0.5
	return global_position.y
