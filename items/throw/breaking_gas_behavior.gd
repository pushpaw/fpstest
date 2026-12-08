class_name BreakingGasBehavior
extends ThrowImpactBehavior

@export var gas_material_id: StringName = &"carbon_tet"
@export var emission_rate: float = 2.2
@export var radius: float = 0.45
@export var heat_rate: float = 0.0
@export var initial_velocity: Vector3 = Vector3.ZERO

func apply(data: Dictionary) -> void:
	super.apply(data)
	var point: Vector3 = data.get("point", Vector3.ZERO)
	var parent := data.get("parent") as Node3D
	if parent != null and is_instance_valid(parent):
		var emitter := MediumEmitter.new()
		emitter.name = "ExtinguisherGas"
		emitter.material_id = gas_material_id
		emitter.emission_rate = emission_rate
		emitter.radius = radius
		emitter.initial_velocity = initial_velocity
		emitter.heat_rate = heat_rate
		emitter.lifetime_seconds = 10.0
		emitter.taper_seconds = 10.0
		parent.add_child(emitter)
		emitter.global_position = point + Vector3.UP * 0.15
	var payload := data.get("payload") as Node
	if payload != null and is_instance_valid(payload):
		payload.queue_free()
