class_name ThrowImpactBehavior
extends Resource
## Data-driven impact response for a thrown object. The scene/audio/damage are
## optional, and the `impacted` signal lets game code add bespoke reactions
## without subclassing the controller.

signal impacted(data: Dictionary)

@export var effect_scene: PackedScene
@export var sound: SoundDefinition
@export_range(-80.0, 24.0, 0.1) var sound_gain_db: float = 0.0
@export_range(0.0, 10000.0, 0.1) var damage: float = 0.0
## Zero damages only the object that was hit; above zero uses a sphere query.
@export_range(0.0, 100.0, 0.05) var damage_radius: float = 0.0
@export_flags_3d_physics var damage_collision_mask: int = 9
## When true, the thrown object settles (and this behavior applies) on its
## first contact instead of bouncing.
@export var break_on_impact: bool = false


func apply(data: Dictionary) -> void:
	var point: Vector3 = data.get("point", Vector3.ZERO)
	var normal: Vector3 = data.get("normal", Vector3.UP)
	_spawn_effect(point, normal, data.get("parent") as Node3D)
	if damage > 0.0:
		_apply_damage(data, point)
	if sound != null:
		SoundManager.emit_sound(sound, null, sound_gain_db, {"position": point})
	impacted.emit(data)


func _spawn_effect(point: Vector3, normal: Vector3, parent: Node3D) -> void:
	if effect_scene == null or parent == null:
		return
	var effect := effect_scene.instantiate() as Node3D
	if effect == null:
		return
	parent.add_child(effect)
	effect.global_position = point
	if effect.has_method("setup"):
		effect.call("setup", normal)


func _apply_damage(data: Dictionary, point: Vector3) -> void:
	if damage_radius <= 0.0:
		_damage_collider(data.get("collider") as Node, data, point)
		return
	var space := data.get("space") as PhysicsDirectSpaceState3D
	if space == null:
		return
	var sphere := SphereShape3D.new()
	sphere.radius = maxf(damage_radius, 0.01)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, point)
	query.collision_mask = damage_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.margin = 0.0
	var exclude: Array[RID] = []
	var raw_exclude: Variant = data.get("exclude", [])
	if raw_exclude is Array:
		for rid in raw_exclude:
			exclude.append(rid)
	query.exclude = exclude
	var seen: Dictionary = {}
	for result in space.intersect_shape(query, 32):
		var entity := _find_entity(result.get("collider") as Node)
		if entity == null or seen.has(entity):
			continue
		seen[entity] = true
		_damage_entity(entity, result.get("collider") as Node, data, point)


func _damage_collider(collider: Node, data: Dictionary, point: Vector3) -> void:
	var entity := _find_entity(collider)
	if entity == null:
		return
	_damage_entity(entity, collider, data, point)


func _damage_entity(entity: Entity, collider: Node, data: Dictionary, point: Vector3) -> void:
	var attacker := data.get("thrower") as Node
	var region := collider as DamageRegion
	if region != null:
		entity.apply_region_damage(region, damage, point, attacker)
	else:
		entity.take_damage(damage, attacker)


func _find_entity(node: Node) -> Entity:
	var current := node
	while current != null:
		var entity := current as Entity
		if entity != null:
			return entity
		current = current.get_parent()
	return null
