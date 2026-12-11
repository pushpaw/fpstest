extends Node3D
## Pooled water-drip decals shed by a wet player. One reusable Decal per
## pool slot assigned round-robin, so drips never grow the scene tree.
##
## Drips share the water-puddle visibility mask: the identical procedural
## water texture/ORM as water Puddles. A drip landing inside an existing
## water puddle (or on another drip) is absorbed instead of stamping a
## second dark spot on top. (Godot 4.7 Decal has no render_priority, so
## absorption is the mechanism that prevents double-darkening.)

const POOL_SIZE := 256
const DRIP_RADIUS_MIN := 0.005 # 1 cm diameter
const DRIP_RADIUS_MAX := 0.010 # 2 cm diameter
const CLUSTER_SPREAD := 0.035

var _pool: Array[Decal] = []
var _positions: Array[Vector3] = []
var _radii: Array[float] = []
var _cursor: int = 0


func _ready() -> void:
	var water := load("res://world/liquids/water.tres") as PuddleLiquid
	var texture := Puddle.texture_for(water)
	var orm := Puddle.orm_texture()
	for i in POOL_SIZE:
		var decal := Decal.new()
		decal.texture_albedo = texture
		decal.texture_orm = orm
		decal.normal_fade = 0.85
		decal.visible = false
		add_child(decal)
		_pool.append(decal)
		_positions.append(Vector3(0.0, -999.0, 0.0))
		_radii.append(0.0)


## Stamp one drip (radius in meters). Returns false when absorbed by an
## existing water puddle or another drip — the shared-mask rule.
func try_spawn_drip(pos: Vector3, normal: Vector3, yaw: float, radius: float) -> bool:
	if _pool.is_empty():
		return false
	if _is_absorbed_by_puddle(pos, radius) or _overlaps_existing_drip(pos, radius):
		return false
	var decal := _pool[_cursor]
	var place := pos + normal.normalized() * 0.02
	decal.global_transform = Transform3D(_surface_basis(normal, yaw), place)
	decal.size = Vector3(radius * 2.0, 0.15, radius * 2.0)
	decal.modulate = Color(1.0, 1.0, 1.0, 1.0)
	decal.visible = true
	_positions[_cursor] = pos
	_radii[_cursor] = radius
	_cursor = (_cursor + 1) % POOL_SIZE
	return true


## Stamp a close group of 1-3 drips around a surface point.
func spawn_cluster(center: Vector3, normal: Vector3, yaw: float) -> void:
	var count := randi_range(1, 3)
	for i in count:
		var angle := randf() * TAU
		var dist := sqrt(randf()) * CLUSTER_SPREAD
		var pos := center + Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)
		var radius := randf_range(DRIP_RADIUS_MIN, DRIP_RADIUS_MAX)
		try_spawn_drip(pos, normal, yaw, radius)


func active_drip_count() -> int:
	var total := 0
	for r in _radii:
		if r > 0.0:
			total += 1
	return total


func _is_absorbed_by_puddle(pos: Vector3, radius: float) -> bool:
	for node in get_tree().get_nodes_in_group("puddles"):
		var puddle := node as Puddle
		if puddle == null or puddle.liquid == null or puddle.liquid.id != &"water":
			continue
		if absf(pos.y - puddle.global_position.y) > 0.5:
			continue
		var flat := Vector2(pos.x - puddle.global_position.x, pos.z - puddle.global_position.z)
		if flat.length() < puddle.radius + radius * 0.5:
			return true
	return false


func _overlaps_existing_drip(pos: Vector3, radius: float) -> bool:
	for i in _positions.size():
		if _radii[i] <= 0.0:
			continue
		var other := _positions[i]
		if absf(pos.y - other.y) > 0.5:
			continue
		var flat := Vector2(pos.x - other.x, pos.z - other.z)
		if flat.length() < (_radii[i] + radius) * 0.8:
			return true
	return false


func _surface_basis(normal_v: Vector3, yaw: float) -> Basis:
	var forward := Vector3(sin(yaw), 0.0, cos(yaw))
	var y_axis := normal_v.normalized()
	var z_axis := -forward - y_axis * (-forward).dot(y_axis)
	if z_axis.length_squared() < 0.001:
		z_axis = Vector3(0.0, 0.0, -1.0) - y_axis * y_axis.z
	z_axis = z_axis.normalized()
	var x_axis := y_axis.cross(z_axis).normalized()
	return Basis(x_axis, y_axis, z_axis)
