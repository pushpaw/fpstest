class_name AIBehavior
extends Resource
## One priority behavior. These resources are shared, so they stay stateless;
## EntityAI keeps each agent's mutable state in a dictionary keyed by id.

## Unique inside a profile. Also the key for runtime state and the debug panel.
@export var id: StringName = &""
## Default score for behaviors that do not override evaluate().
@export var base_score: float = 0.0

## This is where a behavior decides how important it is right now. Highest wins.
func evaluate(_brain) -> float:
	return base_score

## Called once when we switch to this behavior.
func enter(_brain) -> void:
	pass

## Called every physics tick while we are the current behavior.
func tick(_brain, _delta: float) -> void:
	pass

## Called once when we switch away from this behavior.
func exit(_brain) -> void:
	pass
