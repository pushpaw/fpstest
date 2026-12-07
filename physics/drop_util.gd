class_name DropUtil
extends RefCounted
## Shared downward sweep used when dropping or settling a physics object on a
## surface. WorldItem and thrown objects both use this so the drop rules stay
## identical.


static func find_collision_shape_node(source: Node) -> CollisionShape3D:
	if source == null:
		return null
	if source.has_method("get_collision_shape_node"):
		var provided := source.call("get_collision_shape_node") as CollisionShape3D
		if provided != null:
			return provided
	var direct := source.get_node_or_null("Collision") as CollisionShape3D
	if direct != null:
		return direct
	for child in source.find_children("*", "CollisionShape3D", true, false):
		var shape_node := child as CollisionShape3D
		if shape_node != null and shape_node.shape != null:
			return shape_node
	return null


static func get_shape(source: Node) -> Shape3D:
	if source != null and source.has_method("get_collision_shape"):
		var provided := source.call("get_collision_shape") as Shape3D
		if provided != null:
			return provided
	var shape_node := find_collision_shape_node(source)
	return shape_node.shape if shape_node != null else null


static func get_shape_extents(shape: Shape3D) -> Vector3:
	if shape is BoxShape3D:
		return (shape as BoxShape3D).size * 0.5
	if shape is SphereShape3D:
		return Vector3.ONE * (shape as SphereShape3D).radius
	if shape is CylinderShape3D:
		var cylinder := shape as CylinderShape3D
		return Vector3(cylinder.radius, cylinder.height * 0.5, cylinder.radius)
	if shape is CapsuleShape3D:
		var capsule := shape as CapsuleShape3D
		return Vector3(capsule.radius, capsule.height * 0.5, capsule.radius)
	return Vector3.ZERO


## Exclude the source and all of its collision bodies/areas. Runtime-created
## children (corpse hitbox, damage regions) are not owned, so search them too.
static func append_collision_rids(exclude: Array[RID], source: Node) -> void:
	if source == null or not is_instance_valid(source):
		return
	if source is CollisionObject3D:
		var source_rid := (source as CollisionObject3D).get_rid()
		if not exclude.has(source_rid):
			exclude.append(source_rid)
	for node in source.find_children("*", "CollisionObject3D", true, false):
		var body := node as CollisionObject3D
		if body == null:
			continue
		var rid := body.get_rid()
		if not exclude.has(rid):
			exclude.append(rid)


## Sweep the source's collision shape downward and return the last position
## before a hit. `collision` supplies the world transform; `source` supplies the
## position that is reported back to callers.
static func get_drop_position(
	source: Node3D,
	collision: CollisionShape3D,
	collision_mask: int,
	drop_distance: float,
	exclude: Array[RID] = []
) -> Vector3:
	if source == null or collision == null or collision.shape == null:
		return source.global_position if source != null else Vector3.ZERO
	var space := source.get_world_3d().direct_space_state
	if space == null:
		return source.global_position
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = collision.shape
	params.collision_mask = collision_mask
	params.collide_with_areas = true
	params.collide_with_bodies = true
	var excluded := exclude.duplicate()
	append_collision_rids(excluded, source)
	params.exclude = excluded
	params.margin = 0.0
	params.transform = collision.global_transform
	params.motion = Vector3.DOWN * drop_distance
	var result := space.cast_motion(params)
	if result.size() < 1:
		return source.global_position
	var safe_fraction := result[0]
	if safe_fraction >= 1.0:
		return source.global_position
	return source.global_position + params.motion * safe_fraction


static func snap_to_surface(
	source: Node3D,
	collision: CollisionShape3D,
	collision_mask: int,
	drop_distance: float,
	exclude: Array[RID] = []
) -> void:
	if source == null:
		return
	source.global_position = get_drop_position(source, collision, collision_mask, drop_distance, exclude)


## Lift a character body over a small ledge (up to step_height) when its
## horizontal motion is blocked. Returns true when the body was raised; the
## caller's subsequent move_and_slide() then moves forward and snaps down
## onto the step via floor snapping. Larger obstacles still block.
static func try_step_up(body: CharacterBody3D, motion: Vector3, step_height: float = 0.1) -> bool:
	if body == null or step_height <= 0.0:
		return false
	var horizontal := Vector3(motion.x, 0.0, motion.z)
	if horizontal.length_squared() < 0.000001:
		return false
	if not body.test_move(body.global_transform, motion):
		return false
	var up := Vector3.UP * step_height
	if body.test_move(body.global_transform, up):
		return false
	var stepped := Transform3D(body.global_transform.basis, body.global_position + up)
	if body.test_move(stepped, horizontal):
		return false
	body.global_transform = stepped
	return true
