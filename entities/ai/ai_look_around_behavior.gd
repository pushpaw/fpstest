class_name AILookAroundBehavior
extends AIBehavior
## Sweeps the head left, then right, then back to center over four seconds.

const DURATION := 4.0

func evaluate(brain) -> float:
	if not brain.can_look_around():
		return 0.0
	if brain.get_current_behavior_id() == id:
		var elapsed := float(brain.get_behavior_state(id).get("elapsed", 0.0))
		return base_score if elapsed < DURATION else 0.0
	if brain.has_look_around_request():
		return base_score
	return 0.0

func enter(brain) -> void:
	brain.consume_look_around_request()
	var state: Dictionary = brain.get_behavior_state(id)
	state["elapsed"] = 0.0
	brain.stop()
	brain.set_head_yaw_degrees(0.0)
	brain.set_head_pitch_degrees(0.0)
	brain.set_head_pitch_degrees(0.0)

func tick(brain, delta: float) -> void:
	var state: Dictionary = brain.get_behavior_state(id)
	var elapsed: float = float(state.get("elapsed", 0.0)) + delta
	state["elapsed"] = elapsed
	var head_range: float = brain.get_head_turn_range_degrees()
	var yaw := 0.0
	if elapsed < 1.0:
		yaw = lerpf(0.0, -head_range, elapsed)
	elif elapsed < 3.0:
		yaw = lerpf(-head_range, head_range, (elapsed - 1.0) * 0.5)
	elif elapsed < DURATION:
		yaw = lerpf(head_range, 0.0, elapsed - 3.0)
	brain.set_head_yaw_degrees(yaw)
	brain.stop()

func exit(brain) -> void:
	brain.set_head_yaw_degrees(0.0)
	brain.set_head_pitch_degrees(0.0)
