class_name WorldMaterials
extends RefCounted

const DEFAULT_MATERIAL := preload("res://world/default_material.tres")


static func query(node: Node) -> WorldMaterial:
	var assigned := query_assigned(node)
	return assigned if assigned != null else DEFAULT_MATERIAL


static func query_water_body_at(space: PhysicsDirectSpaceState3D, point: Vector3) -> Node3D:
	if space == null:
		return null
	var query := PhysicsPointQueryParameters3D.new()
	query.position = point
	query.collision_mask = 16
	query.collide_with_areas = true
	query.collide_with_bodies = false
	var hits := space.intersect_point(query, 4)
	for hit in hits:
		var node := hit.get("collider") as Node
		while node != null:
			if node.has_method("get_water_top_y"):
				return node as Node3D
			node = node.get_parent()
	return null


static func query_assigned(node: Node) -> WorldMaterial:
	var current := node
	while current != null:
		if current.has_method("get_assigned_world_material"):
			var value: Variant = current.call("get_assigned_world_material")
			if value is WorldMaterial:
				return value
		var prop: Variant = current.get("material")
		if prop is WorldMaterial:
			return prop
		current = current.get_parent()
	return null
