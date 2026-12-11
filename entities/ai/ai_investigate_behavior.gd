class_name AIInvestigateBehavior
extends AIBehavior
## Walks toward the most interesting recent memory. Novelty gates and scales the
## score; repeated exposure wears it down. A per-target latch with a lower exit
## threshold keeps behavior from flip-flopping at the boundary.

## A stimulus must be at least this novel to start pulling us in.
@export_range(0.0, 1.0, 0.01) var novelty_enter_threshold: float = 0.5
## Once engaged with a stimulus, keep it until novelty falls below this lower bar.
@export_range(0.0, 1.0, 0.01) var novelty_exit_threshold: float = 0.3

func evaluate(brain) -> float:
	var event := _select_event(brain)
	if event.is_empty():
		return 0.0
	var age: float = brain.now() - float(event.get("time", 0.0))
	var novelty: float = _event_novelty(brain, event)
	return base_score + float(event.get("strength", 1.0)) * novelty - age * 0.05

func enter(brain) -> void:
	var state: Dictionary = brain.get_behavior_state(id)
	var event := _select_event(brain)
	if not event.is_empty():
		state["target"] = event.get("position", brain.get_parent_position())
		state["latch_key"] = _event_key(brain, event)
	else:
		state["latch_key"] = ""

func tick(brain, _delta: float) -> void:
	var state: Dictionary = brain.get_behavior_state(id)
	var event := _select_event(brain)
	if event.is_empty():
		state["latch_key"] = ""
		brain.stop()
		return
	state["latch_key"] = _event_key(brain, event)
	var target: Vector3 = event.get("position", brain.get_parent_position())
	state["target"] = target
	if brain.is_at_position(target):
		brain.stop()
	else:
		brain.move_to(target)

func exit(brain) -> void:
	if brain != null:
		brain.get_behavior_state(id)["latch_key"] = ""

func _select_event(brain) -> Dictionary:
	var profile: AIProfile = brain.get_profile()
	if profile == null:
		return {}
	var state: Dictionary = brain.get_behavior_state(id)
	var latched_key := String(state.get("latch_key", ""))
	var is_current: bool = brain.get_current_behavior_id() == id
	var novelty_enabled: bool = profile.novelty_enabled
	var now: float = brain.now()
	var best: Dictionary = {}
	var best_score := -INF
	for event in brain.get_perception_events():
		var age: float = now - float(event.get("time", 0.0))
		if age > profile.memory_ttl or _is_ignored(event, profile):
			continue
		var novelty: float = _event_novelty(brain, event)
		if novelty_enabled:
			var key: String = _event_key(brain, event)
			var threshold := novelty_enter_threshold
			if is_current and not latched_key.is_empty() and key == latched_key:
				threshold = novelty_exit_threshold
			if novelty < threshold:
				continue
		var score := float(event.get("strength", 1.0)) * novelty - age * 0.05
		if score > best_score:
			best_score = score
			best = event
	return best

func _event_key(brain, event: Dictionary) -> String:
	if brain.has_method("get_event_key"):
		return String(brain.get_event_key(event))
	return ""

func _event_novelty(brain, event: Dictionary) -> float:
	if brain.has_method("get_event_novelty"):
		return float(brain.get_event_novelty(event))
	return 1.0

## Some entities notice things they have no interest in chasing.
func _is_ignored(event: Dictionary, profile: AIProfile) -> bool:
	# Generic peripheral stimuli are head-turn business only, never a
	# reason to walk somewhere; identification replaces them first.
	if StringName(event.get("type", &"")) == &"peripheral":
		return true
	var tags: Array = event.get("tags", [])
	for blocked in profile.investigate_ignored_tags:
		if tags.has(blocked):
			return true
	return false
