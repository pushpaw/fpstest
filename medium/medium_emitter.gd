class_name MediumEmitter
extends Node3D

@export var material_id: StringName = &"smoke"
@export var emission_rate: float = 3.0
@export var radius: float = 0.6
@export var initial_velocity: Vector3 = Vector3.ZERO
@export var heat_rate: float = 0.0
@export var active: bool = true
## Seconds at full emission before tapering (0 = emit forever).
@export var lifetime_seconds: float = 0.0
## Seconds over which emission ramps linearly to zero after the lifetime.
@export var taper_seconds: float = 0.0

var _emit_age: float = 0.0

func _ready() -> void:
	add_to_group("medium_emitters")

func _physics_process(delta: float) -> void:
	_emit_age += delta

func get_envelope() -> float:
	if lifetime_seconds <= 0.0:
		return 1.0
	if _emit_age <= lifetime_seconds:
		return 1.0
	if taper_seconds <= 0.0:
		return 0.0
	return clampf(1.0 - (_emit_age - lifetime_seconds) / taper_seconds, 0.0, 1.0)
