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

## Emitted when break_item() destroys this world item. Future
## downstream behavior (gibs, debris, sounds, drops) hooks here or
## overrides break_item() in a subclass without touching callers.
signal broken(item: WorldItem)

var is_held: bool = false
var is_thrown: bool = false
var holder: Node3D
var _world_model: Node3D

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
	if item != null and item.definition != null and item.definition.flammability > 0.0:
		var comp := CombustibleComponent.new()
		comp.flammability = item.definition.flammability
		comp.fuel_amount = item.definition.fuel_amount
		comp.burn_rate = item.definition.burn_rate
		comp.spread_radius = 1.0
		comp.visual_size = clampf(item.definition.world_size * 1.2, 0.25, 0.7)
		add_child(comp)
	if interaction != null:
		var component := InteractionComponent.new()
		component.name = "Interaction"
		component.interaction = interaction
		add_child(component)

## Editor-only preview. We show the item's real world scene if it has one, but
## we never resize shared collision resources just by opening the scene.
func _apply_editor_preview() -> void:
	if item == null or item.definition == null:
		return
	if item.definition.world_scene != null:
		_show_world_scene(item.definition.world_scene, false)
	else:
		_show_placeholder_cube(item.definition)

func _apply_world_properties() -> void:
	if item == null or item.definition == null:
		return
	var definition := item.definition
	if definition.world_scene != null:
		_show_world_scene(definition.world_scene, true)
	else:
		_show_placeholder_cube(definition)
		_apply_scalar_collision(definition)
	# Definitions can opt into blocking the player, and scenes can force it on.
	player_collidable = player_collidable or definition.player_collidable
	_update_player_collision()

## Instance a per-item world representation. The scene supplies the visible
## meshes and a CollisionShape3D named "Hitbox" used for the item's physics.
func _show_world_scene(scene: PackedScene, apply_hitbox: bool) -> void:
	_free_world_model()
	var visual := get_node_or_null("Visual") as Node3D
	if visual == null:
		return
	var model := scene.instantiate() as Node3D
	if model == null:
		return
	_world_model = model
	visual.add_child(model)
	var placeholder := get_node_or_null("Visual/Placeholder") as MeshInstance3D
	if placeholder != null:
		placeholder.visible = false
	if apply_hitbox:
		_apply_scene_hitbox(model)

## The built-in cube used by items that have no custom world scene yet.
func _show_placeholder_cube(definition: ItemDefinition) -> void:
	_free_world_model()
	var factor := maxf(definition.world_size, 0.01) / BASE_SIZE
	var placeholder := get_node_or_null("Visual/Placeholder") as MeshInstance3D
	if placeholder != null:
		placeholder.scale = Vector3.ONE * factor
		placeholder.visible = true
	_apply_visual_color()

## Fallback cube items size their collision from world_size. The editor preview
## only scales the visual, so this runs at runtime to keep the physics box in
## sync with what the player sees (and with drop/stack queries).
func _apply_scalar_collision(definition: ItemDefinition) -> void:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision == null:
		return
	var box: BoxShape3D
	if collision.shape is BoxShape3D:
		# Duplicate so per-item edits never mutate the shared scene resource.
		box = collision.shape.duplicate() as BoxShape3D
	else:
		box = BoxShape3D.new()
	box.size = Vector3.ONE * maxf(definition.world_size, 0.01)
	collision.shape = box
	var player_collision := get_node_or_null("PlayerCollision/Collision") as CollisionShape3D
	if player_collision != null:
		player_collision.shape = box

func _apply_scene_hitbox(model: Node) -> void:
	if model == null:
		return
	var hitbox := model.get_node_or_null("Hitbox") as CollisionShape3D
	if hitbox == null or hitbox.shape == null:
		return
	# Duplicate so per-item edits never mutate the shared scene resource.
	var shape := hitbox.shape.duplicate()
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision != null:
		collision.shape = shape
	var player_collision := get_node_or_null("PlayerCollision/Collision") as CollisionShape3D
	if player_collision != null:
		player_collision.shape = shape

## Remove any instanced world model (including preview nodes left by the @tool
## editor path) while keeping the built-in Placeholder cube intact.
func _free_world_model() -> void:
	_world_model = null
	var visual := get_node_or_null("Visual") as Node3D
	if visual == null:
		return
	for child in visual.get_children():
		if child.name == "Placeholder":
			continue
		child.queue_free()

func _update_player_collision() -> void:
	var body := get_node_or_null("PlayerCollision") as StaticBody3D
	if body == null:
		return
	# Disable the solid body while held or in flight so it does not fight the
	# player or the throw sweep.
	var solid := player_collidable and not is_held and not is_thrown
	body.set_deferred("collision_layer", PLAYER_COLLISION_LAYER if solid else 0)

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


var _broken: bool = false


## Generic destruction: breaks this world item (currently: emit
## `broken`, then free). Callers (arrows striking arrows, future
## explosions/decay) go through here so downstream effects have one
## hook to attach to.
func break_item() -> void:
	if _broken:
		return
	_broken = true
	broken.emit(self)
	queue_free()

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

func get_albedo() -> float:
	if item != null and item.definition != null:
		return clampf(item.definition.albedo, 0.0, 1.0)
	return 0.5

func is_self_luminous() -> bool:
	return item != null and item.definition != null and item.definition.self_luminous

## Four light samples around the item: head/top, left, right, and bottom/legs.
func get_illumination_points() -> Array[Vector3]:
	var extents := get_collision_extents()
	if extents.is_zero_approx():
		extents = Vector3.ONE * maxf(get_visual_size() * 0.5, 0.025)
	var origin := global_position
	var right := global_transform.basis.x.normalized()
	var height := maxf(extents.y * 2.0, 0.05)
	var side := maxf(extents.x, 0.02)
	var points: Array[Vector3] = []
	points.append(origin + Vector3.UP * height * 0.35)
	points.append(origin - Vector3.UP * height * 0.05 - right * side)
	points.append(origin - Vector3.UP * height * 0.05 + right * side)
	points.append(origin - Vector3.UP * height * 0.4)
	return points

func get_collision_extents() -> Vector3:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision != null and collision.shape is BoxShape3D:
		return (collision.shape as BoxShape3D).size * 0.5
	if collision != null and collision.shape is SphereShape3D:
		return Vector3.ONE * (collision.shape as SphereShape3D).radius
	var placeholder := get_node_or_null("Visual/Placeholder") as MeshInstance3D
	if placeholder == null or placeholder.mesh == null:
		return Vector3.ZERO
	return placeholder.mesh.get_aabb().size * 0.5 * placeholder.scale.abs()

func is_heavy() -> bool:
	return item != null and item.definition != null and item.definition.heavy

func get_collision_shape() -> Shape3D:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision == null:
		return null
	return collision.shape

## Explicit definition mass wins; otherwise derive it from the world collision
## shape volume.
func get_mass_kg() -> float:
	if item != null and item.definition != null and item.definition.mass_kg > 0.0:
		return item.definition.mass_kg
	return MassUtil.mass_from_shape(get_collision_shape())

## Buoyancy density: explicit definition density wins, then the assigned
## world material's density, then mass / collision volume, else neutral.
func get_density_kg_m3() -> float:
	if item != null and item.definition != null and item.definition.density_kg_m3 > 0.0:
		return item.definition.density_kg_m3
	var assigned := WorldMaterials.query_assigned(self)
	if assigned != null and assigned.density_kg_m3 > 0.0:
		return assigned.density_kg_m3
	var volume := MassUtil.volume_of_shape(get_collision_shape())
	var mass := get_mass_kg()
	if volume > 0.0 and mass > 0.0:
		return clampf(mass / volume, 50.0, 20000.0)
	return 1000.0

func get_bounce_restitution() -> float:
	if item != null and item.definition != null:
		return item.definition.bounce_restitution
	return -1.0

func get_surface_bounciness() -> float:
	return get_bounce_restitution()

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
	if is_held or is_thrown or not can_interact or not can_move or not can_be_removed():
		return false
	holder = new_holder
	is_held = true
	_update_player_collision()
	return true

## Detach from the hand without dropping to the floor. ThrownObject owns the
## flight path and settles the item when it hits something.
func begin_throw() -> bool:
	if is_thrown or not can_be_removed():
		return false
	is_held = false
	holder = null
	is_thrown = true
	_update_player_collision()
	return true

func end_throw() -> void:
	if not is_thrown:
		return
	is_thrown = false
	_update_player_collision()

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
	var collision := get_node_or_null("Collision") as CollisionShape3D
	return DropUtil.get_drop_position(self, collision, drop_collision_mask, drop_distance, exclude)

func snap_to_surface(exclude: Array[RID] = []) -> void:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	DropUtil.snap_to_surface(self, collision, drop_collision_mask, drop_distance, exclude)
	_apply_float_rest()

## If this item floats (density < water) and the water here is deep
## enough for its draft, rest it at floating depth instead of the floor.
func _apply_float_rest() -> void:
	var density := get_density_kg_m3()
	if density >= 1000.0:
		return
	var space := get_world_3d().direct_space_state
	if space == null:
		return
	var water := WorldMaterials.query_water_body_at(space, global_position)
	if water == null:
		return
	var top := float(water.call("get_water_top_y"))
	var half_h := get_collision_extents().y
	if half_h <= 0.001:
		half_h = item.definition.world_size * 0.5 if item != null and item.definition != null else 0.05
	var draft := 2.0 * half_h * clampf(density / 1000.0, 0.0, 1.0)
	if top - (global_position.y - half_h) < draft:
		return
	global_position.y = top - draft + half_h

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
