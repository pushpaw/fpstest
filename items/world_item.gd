@tool

class_name WorldItem
extends Area3D
## A physical item in the world. It can size/color itself from an ItemInstance,
## act as an interaction target, be held, and stack on top of other items.
## The @tool path is just so the editor preview matches the item data.

const BASE_SIZE := 0.1
const STACK_PROBE_HEIGHT := 0.02
const STACK_PROBE_INSET := 0.01
# Layer 4 in 1-based terms (1 << 2). Player collides with this while the item is
# resting in the world, but not while we are carrying it.
const PLAYER_COLLISION_LAYER := 1 << 2

@export var can_interact: bool = true
@export var can_move: bool = true
@export var can_pick_up: bool = false
@export var player_collidable: bool = false
@export var item: ItemInstance:
	set(value):
		item = value
		# In the editor, refresh the preview whenever we point at a different item.
		if Engine.is_editor_hint() and is_inside_tree():
			_apply_editor_preview()
@export var interaction: Interaction
@export var drop_distance: float = 100.0
@export_flags_3d_physics var drop_collision_mask: int = 3

var is_held: bool = false
var holder: Node3D

func _ready() -> void:
	if Engine.is_editor_hint():
		_apply_editor_preview()
		return
	add_to_group("world_items")
	# AI sight scans this group, so boxes and other items can become novel things
	# to investigate. Only runtime nodes join; the editor preview stays quiet.
	add_to_group("perception_targets")
	if item != null:
		# Give this world copy its own quantity/state so picking it up cannot
		# mutate the shared item instance resource.
		item = item.duplicate(true) as ItemInstance
		_apply_world_properties()
	_apply_visual_color()
	if interaction != null:
		var component := InteractionComponent.new()
		component.name = "Interaction"
		component.interaction = interaction
		add_child(component)

## Editor-only preview. We only touch the visual here so we do not resize shared
## collision resources just by opening the scene.
func _apply_editor_preview() -> void:
	if item == null or item.definition == null:
		return
	var factor := maxf(item.definition.world_size, 0.01) / BASE_SIZE
	var visual := get_node_or_null("Visual/Placeholder") as Node3D
	if visual != null:
		visual.scale = Vector3.ONE * factor
	_apply_visual_color()

func _apply_world_properties() -> void:
	if item == null or item.definition == null:
		return
	var definition := item.definition
	var factor := maxf(definition.world_size, 0.01) / BASE_SIZE
	var visual := get_node_or_null("Visual/Placeholder") as Node3D
	if visual != null:
		visual.scale = Vector3.ONE * factor
	var collision := get_node_or_null("Collision") as CollisionShape3D
	var collision_shape: Shape3D = null
	if collision != null:
		var shape := collision.shape
		if shape is BoxShape3D:
			# Duplicate the shape so changing this item's size does not change
			# every other WorldItem in the scene.
			var box := shape.duplicate() as BoxShape3D
			box.size = Vector3.ONE * definition.world_size
			collision.shape = box
			collision_shape = box
	var player_collision_shape := get_node_or_null("PlayerCollision/Collision") as CollisionShape3D
	if player_collision_shape != null and collision_shape != null:
		player_collision_shape.shape = collision_shape
	# Definitions can opt into blocking the player, and scenes can force it on.
	player_collidable = player_collidable or definition.player_collidable
	_update_player_collision()

func _update_player_collision() -> void:
	var body := get_node_or_null("PlayerCollision") as StaticBody3D
	if body == null:
		return
	# Disable the solid body while held so it does not fight the player.
	body.set_deferred("collision_layer", PLAYER_COLLISION_LAYER if player_collidable and not is_held else 0)

func _apply_visual_color() -> void:
	if item == null or item.definition == null:
		return
	var placeholder := get_node_or_null("Visual/Placeholder") as MeshInstance3D
	if placeholder == null:
		return
	var material := StandardMaterial3D.new()
	material.albedo_color = item.definition.color
	material.roughness = 0.4
	placeholder.material_override = material

func get_item_instance() -> ItemInstance:
	return item

func get_interactable_name() -> String:
	var instance := get_item_instance()
	if instance != null and instance.definition != null:
		return instance.get_display_name()
	return name

func get_perception_tags() -> Array[StringName]:
	var result: Array[StringName] = [&"object"]
	var instance := get_item_instance()
	if instance != null and instance.definition != null:
		for tag in instance.definition.tags:
			if not result.has(tag):
				result.append(tag)
	return result

func get_visual_size() -> float:
	var instance := get_item_instance()
	if instance != null and instance.definition != null:
		return maxf(instance.definition.world_size, 0.01)
	return 0.1

func get_collision_extents() -> Vector3:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision != null and collision.shape is BoxShape3D:
		return (collision.shape as BoxShape3D).size * 0.5
	var placeholder := get_node_or_null("Visual/Placeholder") as MeshInstance3D
	if placeholder == null or placeholder.mesh == null:
		return Vector3.ZERO
	return placeholder.mesh.get_aabb().size * 0.5 * placeholder.scale.abs()

func get_collision_shape() -> Shape3D:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision == null:
		return null
	return collision.shape

## Probe a thin slab just above our top. If another item is there, we are part of
## a stack and should not be removed (picked up/dropped) out from under it.
func get_stacked_item() -> WorldItem:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision == null:
		return null
	var extents := get_collision_extents()
	if extents.x <= STACK_PROBE_INSET * 2.0 or extents.z <= STACK_PROBE_INSET * 2.0:
		return null
	var slab := BoxShape3D.new()
	slab.size = Vector3(
		extents.x * 2.0 - STACK_PROBE_INSET * 2.0,
		STACK_PROBE_HEIGHT,
		extents.z * 2.0 - STACK_PROBE_INSET * 2.0
	)
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = slab
	params.collision_mask = collision_layer
	params.collide_with_areas = true
	params.collide_with_bodies = false
	params.exclude = [get_rid()]
	params.margin = 0.0
	var center := collision.global_position
	center.y += extents.y + STACK_PROBE_HEIGHT * 0.5
	params.transform = Transform3D(Basis.IDENTITY, center)
	var results := get_world_3d().direct_space_state.intersect_shape(params, 8)
	for result in results:
		var other := result.get("collider") as WorldItem
		if other != null and other != self:
			return other
	return null

func has_stacked_item() -> bool:
	return get_stacked_item() != null

func can_be_removed() -> bool:
	return not has_stacked_item()

func try_hold(new_holder: Node3D) -> bool:
	if is_held or not can_interact or not can_move or not can_be_removed():
		return false
	holder = new_holder
	is_held = true
	_update_player_collision()
	return true

func release_hold() -> void:
	if not is_held:
		return
	var previous_holder := holder
	holder = null
	is_held = false
	var exclude: Array[RID] = []
	if previous_holder is CollisionObject3D:
		exclude.append((previous_holder as CollisionObject3D).get_rid())
	# Drop back down to whatever surface is below us after release.
	snap_to_surface(exclude)
	_update_player_collision()

## Sweep our collision shape downward and return the last position before a hit.
func get_drop_position(exclude: Array[RID] = []) -> Vector3:
	var shape := get_collision_shape()
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if shape == null or collision == null:
		return global_position
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = shape
	params.collision_mask = drop_collision_mask
	params.collide_with_areas = true
	var excluded := exclude.duplicate()
	excluded.append(get_rid())
	params.exclude = excluded
	params.margin = 0.0
	params.transform = collision.global_transform
	params.motion = Vector3.DOWN * drop_distance
	var result := get_world_3d().direct_space_state.cast_motion(params)
	if result.size() < 1:
		return global_position
	var safe_fraction := result[0]
	if safe_fraction >= 1.0:
		return global_position
	return global_position + params.motion * safe_fraction

func snap_to_surface(exclude: Array[RID] = []) -> void:
	global_position = get_drop_position(exclude)

## Used before releasing a held item to make sure it will not end up inside the
## player's body.
func overlaps_body_at(target_position: Vector3, body: CollisionObject3D) -> bool:
	if body == null:
		return false
	var shape := get_collision_shape()
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if shape == null or collision == null:
		return false
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = shape
	params.collision_mask = body.collision_layer
	params.collide_with_areas = false
	params.collide_with_bodies = true
	params.exclude = [get_rid()]
	params.margin = 0.0
	params.transform = Transform3D(global_transform.basis, target_position) * collision.transform
	var results := get_world_3d().direct_space_state.intersect_shape(params, 8)
	for result in results:
		if result.get("collider") == body:
			return true
	return false
