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

## Any ancestor that opts into region damage, not just Entity bodies. This lets
## the player (a CharacterBody3D, not an Entity) share the same hitbox pipeline.
func get_damageable() -> Node3D:
	var node := get_parent()
	while node != null:
		var target := node as Node3D
		if target != null and target.has_method("apply_region_damage"):
			return target
		node = node.get_parent()
	return null

func apply_damage(base_damage: float, attacker: Node = null) -> float:
	var target := get_damageable()
	if target == null:
		return 0.0
	return float(target.call("apply_region_damage", self, base_damage, global_position, attacker))
