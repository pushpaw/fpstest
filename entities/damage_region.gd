class_name DamageRegion
extends Area3D
## A non-solid damage hitbox. The multiplier is applied before the entity's
## normal health/damage handling, so regions can share one health pool.

@export var region_id: StringName = &"torso"
@export_range(0.0, 20.0, 0.01) var damage_multiplier: float = 1.0

func get_entity() -> Entity:
	var node := get_parent()
	while node != null:
		var entity := node as Entity
		if entity != null:
			return entity
		node = node.get_parent()
	return null

func apply_damage(base_damage: float) -> float:
	var entity := get_entity()
	if entity == null:
		return 0.0
	return entity.apply_region_damage(self, base_damage, global_position)
