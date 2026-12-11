class_name ThrownObject
extends Node3D
## Ballistic carrier for one thrown payload. It sweeps the payload's collision
## shape each physics tick, reports the hit, then hands the payload back to the
## normal drop/settle path so thrown and dropped items behave the same way.

signal impacted(data: Dictionary)

const DEFAULT_COLLISION_SOUND := preload("res://sound/definitions/item_drop.tres")

@export_flags_3d_physics var collision_mask: int = 11
@export_range(0.0, 1.0, 0.005) var settle_clearance: float = 0.02
@export_range(0.0, 1.0, 0.005) var default_object_restitution: float = 0.7
@export_range(0.0, 1.0, 0.005) var default_surface_restitution: float = 0.7
@export_range(0, 20, 1) var max_bounces: int = 6
@export_range(0.0, 5.0, 0.05) var min_bounce_normal_speed: float = 0.7
@export_range(0.1, 60.0, 0.1) var max_lifetime: float = 10.0

const WATER_DENSITY := 1000.0
## Densest objects sink at most this fast — only slightly faster than
## the player's crouch-sink speed (max_speed * 0.25 = 1.25 m/s).
const OBJECT_TERMINAL_SINK := 1.6
const WATER_DRAG := 1.4

var _payload: Node3D
var _shape: Shape3D
var _shape_node: CollisionShape3D
var _fallback_shape: SphereShape3D
var _shape_basis: Basis = Basis.IDENTITY
var _shape_offset: Vector3 = Vector3.ZERO
var _velocity: Vector3 = Vector3.ZERO
var _initial_speed: float = 0.0
var _object_restitution: float = 0.7
var _gravity: float = 9.8
var _density: float = 1000.0
var _water_frac: float = 0.0
var _exclude: Array[RID] = []
var _behavior: ThrowImpactBehavior
var _world_parent: Node3D
var _thrower: Node3D
var _spawn_time: float = 0.0
var _bounce_count: int = 0
var _done: bool = false


func setup(
	payload: Node3D,
	velocity: Vector3,
	gravity: float,
	physics_mask: int,
	behavior: ThrowImpactBehavior,
	world_parent: Node3D,
	thrower: Node3D
) -> void:
	_payload = payload
	_velocity = velocity
	_initial_speed = velocity.length()
	_gravity = maxf(gravity, 0.0)
	collision_mask = physics_mask
	_behavior = behavior
	_world_parent = world_parent
	_thrower = thrower
	_exclude = []
	DropUtil.append_collision_rids(_exclude, thrower)
	DropUtil.append_collision_rids(_exclude, payload)
	_resolve_shape()
	_object_restitution = _resolve_object_restitution(payload)
	_density = WATER_DENSITY
	if _payload != null and _payload.has_method("get_density_kg_m3"):
		_density = clampf(float(_payload.call("get_density_kg_m3")), 50.0, 20000.0)
	_spawn_time = Time.get_ticks_msec() / 1000.0
	if _payload.get_parent() != null:
		_payload.reparent(self, false)
	else:
		add_child(_payload)
	_payload.transform = Transform3D.IDENTITY


func _physics_process(delta: float) -> void:
	if _done:
		return
	if _payload == null or not is_instance_valid(_payload):
		_done = true
		queue_free()
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - _spawn_time >= max_lifetime:
		_expire()
		return
	_apply_water_physics(delta)
	_velocity.y -= _gravity * delta
	var motion := _velocity * delta
	if motion.length_squared() < 0.0000001:
		return
	var space := get_world_3d().direct_space_state
	if space == null:
		global_position += motion
		return
	var params := _make_query()
	params.transform = Transform3D(_shape_basis, global_position + _shape_offset)
	params.motion = motion
	var fractions := space.cast_motion(params)
	if fractions.is_empty():
		global_position += motion
		return
	var safe_fraction := fractions[0]
	if safe_fraction >= 1.0:
		global_position += motion
		return
	global_position += motion * safe_fraction
	var impact := _get_impact(space, motion)
	if _is_water_collider(impact.get("collider")):
		# Water surfaces are not impact surfaces; buoyancy handles entry.
		global_position += motion * (1.0 - safe_fraction)
		return
	var impact_normal := impact["normal"] as Vector3
	var n := impact_normal.normalized() if impact_normal.length_squared() > 0.0001 else Vector3.UP
	var normal_speed := -_velocity.dot(n)
	if _try_bounce(impact_normal, impact["collider"] as Node):
		_emit_collision_sound(impact["point"], normal_speed, impact["collider"] as Node)
	else:
		_settle(impact["point"], impact_normal, impact["collider"] as Node)


func _resolve_shape() -> void:
	_shape_node = DropUtil.find_collision_shape_node(_payload)
	_shape = DropUtil.get_shape(_payload)
	if _shape == null:
		_fallback_shape = SphereShape3D.new()
		_fallback_shape.radius = 0.05
		_shape = _fallback_shape
	var local := Transform3D.IDENTITY
	if _shape_node != null:
		var payload_transform := _payload.global_transform if _payload.is_inside_tree() else _payload.transform
		var shape_transform := _shape_node.global_transform if _shape_node.is_inside_tree() else _shape_node.transform
		local = payload_transform.affine_inverse() * shape_transform
	_shape_basis = local.basis
	_shape_offset = local.origin


func _make_query() -> PhysicsShapeQueryParameters3D:
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = _shape
	params.collision_mask = collision_mask
	params.collide_with_areas = true
	params.collide_with_bodies = true
	params.exclude = _exclude
	params.margin = 0.0
	return params


func _get_impact(space: PhysicsDirectSpaceState3D, motion: Vector3) -> Dictionary:
	var direction := motion.normalized()
	var impact := {
		"point": global_position,
		"normal": -direction,
		"collider": null,
	}
	var probe := _make_query()
	probe.transform = Transform3D(_shape_basis, global_position + _shape_offset + direction * 0.02)
	var rest := space.get_rest_info(probe)
	if not rest.is_empty():
		impact["point"] = rest.get("point", global_position)
		impact["normal"] = rest.get("normal", -direction)
		impact["collider"] = rest.get("collider")
		return impact
	var results := space.intersect_shape(probe, 1)
	if not results.is_empty():
		impact["collider"] = results[0].get("collider")
	return impact


func _try_bounce(normal: Vector3, collider: Node = null) -> bool:
	if _water_frac > 0.4:
		return false
	if _behavior != null and _behavior.break_on_impact:
		return false
	if _bounce_count >= max_bounces:
		return false
	var n := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	if -_velocity.dot(n) <= min_bounce_normal_speed:
		return false
	var combined := clampf(_object_restitution * _resolve_surface_restitution(collider), 0.0, 1.0)
	_velocity = _velocity.bounce(n) * combined
	_bounce_count += 1
	global_position += n * settle_clearance
	return true


func _resolve_object_restitution(payload: Node3D) -> float:
	if payload != null and payload.has_method("get_bounce_restitution"):
		var value := float(payload.call("get_bounce_restitution"))
		if value >= 0.0:
			return clampf(value, 0.0, 1.0)
	if payload != null:
		var prop: Variant = payload.get("bounce_restitution")
		if prop != null:
			return clampf(float(prop), 0.0, 1.0)
	return default_object_restitution


func _resolve_surface_restitution(collider: Node) -> float:
	var node := collider
	while node != null:
		if node.has_method("get_surface_bounciness"):
			var value := float(node.call("get_surface_bounciness"))
			if value >= 0.0:
				return clampf(value, 0.0, 1.0)
		node = node.get_parent()
	var assigned := WorldMaterials.query_assigned(collider)
	if assigned != null:
		return clampf(assigned.bounce_restitution, 0.0, 1.0)
	node = collider
	while node != null:
		var prop: Variant = node.get("bounce_restitution")
		if prop != null:
			return clampf(float(prop), 0.0, 1.0)
		if node is CollisionObject3D:
			var material: PhysicsMaterial = (node as CollisionObject3D).physics_material_override
			if material != null:
				return clampf(material.bounce, 0.0, 1.0)
		node = node.get_parent()
	return default_surface_restitution


func _emit_collision_sound(point: Vector3, normal_speed: float, surface: Node = null) -> void:
	var definition := DEFAULT_COLLISION_SOUND
	var base_gain := 0.0
	if _behavior != null:
		if _behavior.sound != null:
			definition = _behavior.sound
		base_gain = _behavior.sound_gain_db
	var assigned := WorldMaterials.query_assigned(surface)
	if assigned != null and assigned.collision_sound != null:
		definition = assigned.collision_sound
	var ratio := clampf(normal_speed / maxf(_initial_speed, 0.001), 0.08, 1.0)
	var overrides := {"position": point}
	if assigned != null and not assigned.id.is_empty():
		overrides["tags"] = [assigned.id]
	SoundManager.emit_sound(definition, _payload, base_gain + linear_to_db(ratio), overrides)


func _settle(point: Vector3, normal: Vector3, collider: Node) -> void:
	if _done:
		return
	_done = true
	var parent := _world_parent
	if parent == null or not is_instance_valid(parent):
		parent = get_parent() as Node3D
	var data := {
		"thrown_object": self,
		"payload": _payload,
		"thrower": _thrower,
		"point": point,
		"normal": normal,
		"collider": collider,
		"velocity": _velocity,
		"space": get_world_3d().direct_space_state,
		"parent": parent,
		"exclude": _exclude.duplicate(),
	}
	if _behavior != null:
		_behavior.apply(data)
	if _behavior == null or _behavior.sound == null:
		var settle_dir := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
		_emit_collision_sound(point, -_velocity.dot(settle_dir), collider)
	impacted.emit(data)
	_settle_payload(point, normal)
	queue_free()


func _expire() -> void:
	if _done:
		return
	_done = true
	_settle_payload(global_position, Vector3.UP)
	queue_free()


func _settle_payload(point: Vector3, normal: Vector3) -> void:
	if _payload == null or not is_instance_valid(_payload):
		return
	var target := _world_parent
	if target == null or not is_instance_valid(target):
		target = get_parent() as Node3D
	if target == null:
		return
	var direction := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	var candidate := point + direction * (_support_along(direction) + settle_clearance)
	_payload.reparent(target, true)
	_payload.global_position = candidate
	if _payload is WorldItem:
		var world_item := _payload as WorldItem
		world_item.end_throw()
		world_item.snap_to_surface(_exclude)
		return
	var collision := DropUtil.find_collision_shape_node(_payload)
	if collision != null:
		DropUtil.snap_to_surface(_payload, collision, collision_mask, 100.0, _exclude)


## Buoyancy for the payload: submerged fraction from the water surface
## height, upward acceleration g * (water_density / object_density) *
## fraction, exponential water drag, and a terminal sink clamp for
## objects denser than water. Runs before gravity is applied.
func _apply_water_physics(delta: float) -> void:
	_water_frac = 0.0
	if _payload == null or not is_instance_valid(_payload):
		return
	var space := get_world_3d().direct_space_state
	if space == null:
		return
	var center := global_position + _shape_offset
	var water := WorldMaterials.query_water_body_at(space, center)
	if water == null:
		return
	var top := float(water.call("get_water_top_y"))
	var half_h := _support_along(Vector3.UP)
	if half_h <= 0.001:
		half_h = 0.05
	_water_frac = clampf((top - (center.y - half_h)) / (half_h * 2.0), 0.0, 1.0)
	if _water_frac <= 0.0:
		return
	_velocity.y += _gravity * (WATER_DENSITY / _density) * _water_frac * delta
	var drag := exp(-WATER_DRAG * _water_frac * delta)
	_velocity.x *= drag
	_velocity.z *= drag
	_velocity.y *= exp(-0.9 * _water_frac * delta)
	if _density > WATER_DENSITY and _velocity.y < -OBJECT_TERMINAL_SINK:
		_velocity.y = -OBJECT_TERMINAL_SINK


func _is_water_collider(node: Variant) -> bool:
	var current := node as Node
	while current != null:
		if current.has_method("get_water_top_y"):
			return true
		current = current.get_parent()
	return false


func _support_along(normal: Vector3) -> float:
	var extents := DropUtil.get_shape_extents(_shape)
	if extents.is_zero_approx():
		return 0.05
	var local_normal := (_shape_basis.inverse() * normal).normalized()
	return absf(local_normal.x) * extents.x \
		+ absf(local_normal.y) * extents.y \
		+ absf(local_normal.z) * extents.z
