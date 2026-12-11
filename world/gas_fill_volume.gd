class_name GasFillVolume
extends Node3D
## Fills an axis-aligned volume with a target average density of a gas,
## spread evenly over the volume's floor area instead of clumping around
## a point emitter. Every tick it measures the average density by probing
## a grid, then injects the deficit (× inject_gain) distributed over a
## uniform injection grid covering the volume — a feedback loop that
## converges to target_density and, in maintain mode, keeps topping up
## whatever leaks/diffuses out. The volume is box_size centered on this
## node's position.

@export var material_id: StringName = &"ground_fog"
@export var target_density: float = 0.7
@export var box_size: Vector3 = Vector3(23.0, 0.55, 19.0)
@export var maintain: bool = true
@export var tick_seconds: float = 0.25
@export var inject_gain: float = 0.5
@export var grid_spacing: float = 0.75
@export var probe_spacing: float = 1.0

var _field: Node
var _timer: float = 0.0


func _ready() -> void:
	add_to_group("gas_fill_volumes")
	_field = get_node_or_null("/root/MediumField")
	_timer = tick_seconds # first tick promptly after load


func _physics_process(delta: float) -> void:
	if _field == null:
		_field = get_node_or_null("/root/MediumField")
		if _field == null:
			return
	_timer += delta
	if _timer < tick_seconds:
		return
	_timer = 0.0
	var deficit := target_density - measure_average()
	if deficit <= 0.004:
		if not maintain:
			set_physics_process(false)
		return
	_inject_deficit(deficit)


func measure_average() -> float:
	var bounds := _bounds()
	var total := 0.0
	var count := 0
	var y := bounds.position.y + minf(0.3, probe_spacing * 0.5)
	while y < bounds.end.y:
		var x := bounds.position.x + probe_spacing * 0.5
		while x < bounds.end.x:
			var z := bounds.position.z + probe_spacing * 0.5
			while z < bounds.end.z:
				total += float(_field.call("sample_gas", Vector3(x, y, z), material_id))
				count += 1
				z += probe_spacing
			x += probe_spacing
		y += probe_spacing
	if count == 0:
		return 0.0
	return total / float(count)


func _inject_deficit(deficit: float) -> void:
	# Density semantics: inject adds amount*falloff to each cell in the
	# sphere, so per-point amount is the desired density increment
	# (times gain); overlapping points are handled by the feedback loop.
	var amount := deficit * inject_gain
	var radius := grid_spacing * 1.0
	var bounds := _bounds()
	var ys: Array[float] = []
	if box_size.y <= 1.0:
		ys.append(global_position.y)
	else:
		var y := bounds.position.y + grid_spacing * 0.5
		while y < bounds.end.y:
			ys.append(y)
			y += grid_spacing
	for y in ys:
		var x := bounds.position.x + grid_spacing * 0.5
		while x < bounds.end.x:
			var z := bounds.position.z + grid_spacing * 0.5
			while z < bounds.end.z:
				_field.call("inject", Vector3(x, y, z), material_id, amount, radius, Vector3.ZERO, 0.0)
				z += grid_spacing
			x += grid_spacing


func _bounds() -> AABB:
	var half := box_size * 0.5
	return AABB(global_position - half, box_size)
