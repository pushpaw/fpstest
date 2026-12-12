class_name ArrowProjectile
extends Node3D
## Ballistic arrow: integrates gravity, raycasts its segment each tick,
## and reacts according to launch draw amount. Draws above 25% embed
## (10% of arrow length at half draw, 40% at full draw) and damage an
## entity for 30 * draw^1.4. Weaker draws bounce off with no damage.
## Embedded arrows in static geometry become pickable arrow WorldItems;
## arrows embedded in a moving entity attach to that entity.

const WORLD_ITEM_SCENE := preload("res://items/world_item.tscn")
const ARROW_INSTANCE := preload("res://items/instances/arrow.tres")
const PICKUP_INTERACTION := preload("res://interaction/pick_up_interaction.tres")
const BASE_DAMAGE := 30.0
const MIN_EMBED_DRAW := 0.25
const ARROW_LENGTH := 0.71
const TIP_OFFSET := 0.485
## Persistent-arrow ceiling (world-item arrows + entity-attached
## projectiles combined). Arrows never time out; only when the count
## exceeds this are the oldest culled (via WorldItem.break_item()).
static var MAX_PERSISTENT_ARROWS := 512

var velocity: Vector3 = Vector3.ZERO
var shooter: Node3D
var draw_amount: float = 1.0
var damage: float = 0.0
var gravity: float = 9.8

var _stuck: bool = false
var _bounced: bool = false
var _converted: bool = false
var _age: float = 0.0


func _ready() -> void:
	add_to_group("arrows")
	_build_mesh()


func _physics_process(delta: float) -> void:
	if _converted:
		return
	_age += delta
	if _stuck:
		# Persistent: stuck arrows live until culled by count (see
		# _cull_excess_arrows) or their owner leaves the tree.
		return
	if _age > 35.0:
		queue_free()
		return
	var prev := global_position
	velocity.y -= gravity * delta
	var next := prev + velocity * delta
	if velocity.length_squared() > 0.0001:
		var up := Vector3.UP if absf(velocity.normalized().dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
		look_at(next, up)
	var query := PhysicsRayQueryParameters3D.create(prev, next)
	query.collision_mask = 7
	query.collide_with_areas = true
	query.collide_with_bodies = true
	var exclude: Array[RID] = []
	if shooter is CollisionObject3D:
		exclude.append((shooter as CollisionObject3D).get_rid())
	query.exclude = exclude
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		global_position = next
		return
	var hit_pos: Vector3 = hit.get("position", next)
	var hit_normal: Vector3 = hit.get("normal", Vector3.UP)
	_handle_hit(hit_pos, hit_normal, hit.get("collider") as Node)


func _handle_hit(hit_pos: Vector3, hit_normal: Vector3, collider: Node) -> void:
	var incoming_dir := velocity.normalized() if velocity.length_squared() > 0.0001 else -global_transform.basis.z.normalized()
	# Direct hit on a stuck arrow: the struck arrow breaks (generic
	# WorldItem.break_item hook) and this arrow continues past it.
	var struck := _find_stuck_arrow(collider)
	if struck != null:
		struck.call("break_item")
		global_position = hit_pos + incoming_dir * 0.05
		return
	if not _bounced and draw_amount <= MIN_EMBED_DRAW:
		_bounce(hit_pos, hit_normal)
		return
	var embed_fraction := 0.0 if _bounced else _embed_fraction_for_draw(draw_amount)
	# Origin such that the tip penetrates embed_fraction of the arrow
	# length past the hit surface along the incoming direction.
	global_position = hit_pos + incoming_dir * (embed_fraction * ARROW_LENGTH - TIP_OFFSET)
	_stuck = true
	_age = 0.0
	var entity := _find_damageable(collider)
	if entity != null and not _bounced:
		var dmg := damage if damage > 0.0 else BASE_DAMAGE * pow(clampf(draw_amount, 0.0, 1.0), 1.4)
		entity.call("take_damage", dmg, shooter)
		call_deferred("_attach_to_entity", entity)
	elif entity == null:
		call_deferred("_convert_to_world_item", embed_fraction, _find_door_panel(collider))


func _bounce(hit_pos: Vector3, hit_normal: Vector3) -> void:
	_bounced = true
	draw_amount = 0.0
	damage = 0.0
	velocity = velocity.bounce(hit_normal) * 0.3
	var out_dir := velocity.normalized() if velocity.length_squared() > 0.0001 else hit_normal
	global_position = hit_pos + hit_normal * 0.02 - out_dir * TIP_OFFSET
	if velocity.length_squared() > 0.0001:
		var up := Vector3.UP if absf(out_dir.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
		look_at(global_position + out_dir, up)


func _embed_fraction_for_draw(value: float) -> float:
	var draw := clampf(value, 0.0, 1.0)
	if draw <= MIN_EMBED_DRAW:
		return 0.0
	if draw < 0.5:
		return lerpf(0.0, 0.1, (draw - MIN_EMBED_DRAW) / 0.25)
	return lerpf(0.1, 0.4, (draw - 0.5) / 0.5)


## The moving door panel an embedded arrow should follow, if the
## hit collider belongs to one (doors animate an AnimatableBody3D
## panel; parenting there makes stuck arrows travel with the door).
func _find_door_panel(collider: Node) -> Node:
	var node := collider
	while node != null:
		if node is AnimatableBody3D:
			return node
		node = node.get_parent()
	return null


func _find_stuck_arrow(collider: Node) -> Node:
	var node := collider
	while node != null:
		if node is WorldItem:
			var wi := node as WorldItem
			if wi.item != null and wi.item.definition != null and wi.item.definition.id == &"arrow":
				return wi
		node = node.get_parent()
	return null


func _find_damageable(collider: Node) -> Node:
	var node := collider
	while node != null:
		if node.has_method("take_damage"):
			return node
		node = node.get_parent()
	return null


func _attach_to_entity(entity: Node) -> void:
	if _converted or entity == null or not is_instance_valid(entity) or not is_inside_tree():
		return
	# Attach to the visual root, not the entity root: on death the
	# visual is reparented under a floor pivot and rotates down, and
	# arrows parented to the root would stay floating in the air.
	var target: Node = entity
	var visual: Variant = entity.get("_visual_root")
	if visual is Node3D and is_instance_valid(visual):
		target = visual
	reparent(target, true)
	call_deferred("_cull_excess_arrows")


func _convert_to_world_item(_embed_fraction: float = 0.0, parent_override: Node = null) -> void:
	if _converted:
		return
	_converted = true
	var parent_node := get_parent()
	if parent_override != null and is_instance_valid(parent_override):
		parent_node = parent_override
	elif parent_node == null:
		parent_node = get_tree().current_scene
	var item_node := WORLD_ITEM_SCENE.instantiate() as WorldItem
	item_node.name = "Arrow"
	item_node.item = ARROW_INSTANCE as ItemInstance
	item_node.can_pick_up = true
	item_node.can_interact = true
	item_node.can_move = false
	item_node.interaction = PICKUP_INTERACTION
	parent_node.add_child(item_node)
	item_node.global_transform = global_transform
	queue_free()
	call_deferred("_cull_excess_arrows")


## Enforce MAX_PERSISTENT_ARROWS across world-item arrows and
## entity-attached projectiles, culling oldest first (group order
## is creation order). World arrows go through break_item().
func _cull_excess_arrows() -> void:
	var world_arrows: Array = []
	for node in get_tree().get_nodes_in_group("world_items"):
		var wi := node as WorldItem
		if wi != null and wi.item != null and wi.item.definition != null and wi.item.definition.id == &"arrow":
			world_arrows.append(wi)
	var stuck: Array = []
	for node in get_tree().get_nodes_in_group("arrows"):
		var ap := node as ArrowProjectile
		if ap != null and ap._stuck and not ap._converted:
			stuck.append(ap)
	var total := world_arrows.size() + stuck.size()
	while total > MAX_PERSISTENT_ARROWS:
		if not world_arrows.is_empty():
			(world_arrows.pop_front() as WorldItem).call("break_item")
		elif not stuck.is_empty():
			(stuck.pop_front() as Node).queue_free()
		else:
			break
		total -= 1


func _build_mesh() -> void:
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.55, 0.4, 0.25)
	wood.roughness = 0.8
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.6, 0.62, 0.65)
	steel.metallic = 0.8
	steel.roughness = 0.4
	var fletch_mat := StandardMaterial3D.new()
	fletch_mat.albedo_color = Color(0.7, 0.15, 0.12)
	fletch_mat.roughness = 0.9
	# Shaft along Z (tip toward -Z).
	var shaft := MeshInstance3D.new()
	shaft.name = "Shaft"
	var shaft_mesh := CylinderMesh.new()
	shaft_mesh.top_radius = 0.004
	shaft_mesh.bottom_radius = 0.004
	shaft_mesh.height = 0.7
	shaft_mesh.radial_segments = 8
	shaft.mesh = shaft_mesh
	shaft.material_override = wood
	shaft.rotation_degrees.x = 90.0
	shaft.position = Vector3(0.0, 0.0, -0.1)
	add_child(shaft)
	# Tip cone pointing forward (-Z).
	var tip := MeshInstance3D.new()
	tip.name = "Tip"
	var tip_mesh := CylinderMesh.new()
	tip_mesh.top_radius = 0.0
	tip_mesh.bottom_radius = 0.009
	tip_mesh.height = 0.035
	tip_mesh.radial_segments = 8
	tip.mesh = tip_mesh
	tip.material_override = steel
	tip.rotation_degrees.x = -90.0
	tip.position = Vector3(0.0, 0.0, -0.4675)
	add_child(tip)
	# Fletching: two crossed thin fins at the nock end.
	for i in 2:
		var fin := MeshInstance3D.new()
		fin.name = "Fletch%d" % i
		var fin_mesh := BoxMesh.new()
		fin_mesh.size = Vector3(0.002, 0.03, 0.09)
		fin.mesh = fin_mesh
		fin.material_override = fletch_mat
		fin.position = Vector3(0.0, 0.0, 0.18)
		fin.rotation_degrees.z = float(i) * 90.0
		add_child(fin)
