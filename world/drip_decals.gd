extends Node3D
## Falling droplets shed by a wet player and the fuel pour stream.
## Droplets are pooled stretched-sphere meshes under gravity; when one
## lands it splats its liquid channel into the surface mask with no
## absorption check — overlapping deposits simply stack in the mask.
## Fuel-channel landings emit `landed` so the interactor can maintain
## small burnable deposit puddles along the pour trail.

signal landed(pos: Vector3, channel: int)

const MAX_DROPLETS := 160
const GRAVITY := 9.8
const DROP_PEAK_CONC := 0.45
const DROP_RADIUS := 0.05
const CHANNEL_WATER := 1
const CHANNEL_FUEL := 0
const CLUSTER_SPREAD := 0.035
const FALL_HEIGHT_MIN := 0.25
const FALL_HEIGHT_MAX := 1.25
const MAX_AIR_TIME := 2.0

var _drops: Array = []
var _splats_made: int = 0


func _ready() -> void:
	var water_mat := StandardMaterial3D.new()
	water_mat.albedo_color = Color(0.75, 0.85, 1.0, 0.7)
	water_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water_mat.roughness = 0.15
	var fuel_mat := StandardMaterial3D.new()
	fuel_mat.albedo_color = Color(0.85, 0.55, 0.15, 0.85)
	fuel_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fuel_mat.roughness = 0.25
	for i in MAX_DROPLETS:
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.name = "Drop%d" % i
		var sphere := SphereMesh.new()
		sphere.radius = 0.011
		sphere.height = 0.022
		sphere.radial_segments = 8
		sphere.rings = 6
		mesh_instance.mesh = sphere
		mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mesh_instance)
		_drops.append({
			"node": mesh_instance,
			"water_mat": water_mat,
			"fuel_mat": fuel_mat,
			"active": false,
			"vel": Vector3.ZERO,
			"channel": CHANNEL_WATER,
			"amount": DROP_PEAK_CONC,
			"radius": DROP_RADIUS,
			"floor_y": 0.0,
			"age": 0.0,
		})
		mesh_instance.visible = false


func _process(delta: float) -> void:
	if delta <= 0.0:
		return
	var sys := get_node_or_null("/root/SurfaceLiquid")
	for drop in _drops:
		if not bool(drop["active"]):
			continue
		drop["age"] = float(drop["age"]) + delta
		var vel: Vector3 = drop["vel"]
		vel.y -= GRAVITY * delta
		drop["vel"] = vel
		var node := drop["node"] as MeshInstance3D
		var pos := node.global_position + vel * delta
		var stretch := clampf(1.0 + vel.length() * 0.12, 1.0, 2.4)
		node.scale = Vector3(1.0, stretch, 1.0)
		if pos.y <= float(drop["floor_y"]) + 0.005 or float(drop["age"]) > MAX_AIR_TIME:
			if pos.y <= float(drop["floor_y"]) + 0.005:
				pos.y = float(drop["floor_y"])
				node.global_position = pos
				if sys != null:
					if bool(sys.call("add_splat", pos, int(drop["channel"]), float(drop["amount"]), float(drop["radius"]))):
						if int(drop["channel"]) == CHANNEL_WATER:
							_splats_made += 1
				landed.emit(pos, int(drop["channel"]))
			drop["active"] = false
			node.visible = false
			continue
		node.global_position = pos


## Spawn one falling droplet at a position with an initial velocity.
## It splats `amount` of `channel` at radius `radius` when it reaches
## `floor_y`. Returns false when the pool is exhausted.
func spawn_droplet(pos: Vector3, vel: Vector3, channel: int, amount: float, radius: float, floor_y: float) -> bool:
	for drop in _drops:
		if bool(drop["active"]):
			continue
		drop["active"] = true
		drop["vel"] = vel
		drop["channel"] = channel
		drop["amount"] = amount
		drop["radius"] = radius
		drop["floor_y"] = floor_y
		drop["age"] = 0.0
		var node := drop["node"] as MeshInstance3D
		node.material_override = drop["fuel_mat"] if channel == CHANNEL_FUEL else drop["water_mat"]
		node.global_position = pos
		node.scale = Vector3.ONE
		node.visible = true
		return true
	return false


## Shed a close group of 1-3 water drops from around the body at
## `center` (a ground point under the player). Drops start at random
## heights above the surface and fall semi-randomly in the cluster.
func spawn_cluster(center: Vector3, _normal: Vector3, _yaw: float) -> void:
	var count := randi_range(1, 3)
	for i in count:
		var angle := randf() * TAU
		var dist := sqrt(randf()) * CLUSTER_SPREAD
		var xz := center + Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)
		var start := xz + Vector3.UP * randf_range(FALL_HEIGHT_MIN, FALL_HEIGHT_MAX)
		spawn_droplet(start, Vector3.ZERO, CHANNEL_WATER, DROP_PEAK_CONC, DROP_RADIUS, center.y)


## Legacy API (radius kept for compatibility): one falling water drop
## that lands at `pos`. No absorption check.
func try_spawn_drip(pos: Vector3, _normal: Vector3, _yaw: float, _radius: float) -> bool:
	return spawn_droplet(pos + Vector3.UP * 0.4, Vector3.ZERO, CHANNEL_WATER, DROP_PEAK_CONC, DROP_RADIUS, pos.y)


## Cumulative water splats landed (retained for debug/tests).
func active_drip_count() -> int:
	return _splats_made
