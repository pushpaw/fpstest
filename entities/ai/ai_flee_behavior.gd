class_name AIFleeBehavior
extends AIBehavior
## Simple retreat: while a recent sighted threat exists, score above normal
## behaviors and move away from the last threat position.

@export_range(1.0, 50.0, 0.1) var flee_distance: float = 8.0
@export_range(0.0, 50.0, 0.1) var flee_score: float = 10.0

func evaluate(brain) -> float:
	if not brain.has_threat():
		return 0.0
	return base_score + flee_score

func enter(brain) -> void:
	brain.get_behavior_state(id)["target"] = _pick_flee_target(brain)

func tick(brain, _delta: float) -> void:
	if not brain.has_threat():
		brain.stop()
		return
	var target := _pick_flee_target(brain)
	brain.get_behavior_state(id)["target"] = target
	if brain.is_at_position(target):
		brain.stop()
	else:
		brain.move_to(target)

func _pick_flee_target(brain) -> Vector3:
	var current: Vector3 = brain.get_parent_position()
	var threat: Vector3 = brain.get_threat_position()
	var away := current - threat
	away.y = 0.0
	if away.length_squared() < 0.001:
		away = Vector3.RIGHT
	return current + away.normalized() * flee_distance
