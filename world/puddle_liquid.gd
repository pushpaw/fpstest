class_name PuddleLiquid
extends Resource
## Design data for a liquid that can form puddles (fuel, water, blood, ...).

@export var id: StringName = &""
@export var flammable: bool = false
## Burn time at maximum radius.
@export var fuel_amount: float = 12.0
## Maximum puddle radius in metres (diameter up to 1 m at the default 0.5).
@export var max_radius: float = 0.5
@export var spread_radius: float = 0.9
