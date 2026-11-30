class_name AIInvestigateBehavior
extends AIBehavior
## Walks toward the strongest recent memory. No novelty, fear, or temperament:
## this is just "what did I notice most recently/intensely?"

func evaluate(brain) -> float:
	var event := _select_event(brain)
	if event.is_empty():
		return 0.0
	var age: float = brain.now() - float(event.get("time", 0.0))
	return base_score + float(event.get("strength", 1.0)) - age * 0.05

func enter(brain) -> void:
	var event := _select_event(brain)
	if not event.is_empty():
		brain.get_behavior_state(id)["target"] = event.get("position", brain.get_parent_position())

func tick(brain, _delta: float) -> void:
	var event := _select_event(brain)
	if event.is_empty():
		brain.stop()
		return
	var target: Vector3 = event.get("position", brain.get_parent_position())
	brain.get_behavior_state(id)["target"] = target
	if brain.is_at_position(target):
		brain.stop()
	else:
		brain.move_to(target)

func _select_event(brain) -> Dictionary:
	var profile: AIProfile = brain.get_profile()
	if profile == null:
		return {}
	var now: float = brain.now()
	var best: Dictionary = {}
	var best_score := -INF
	for event in brain.get_perception_events():
		var age: float = now - float(event.get("time", 0.0))
		if age > profile.memory_ttl or _is_ignored(event, profile):
			continue
		var score := float(event.get("strength", 1.0)) - age * 0.05
		if score > best_score:
			best_score = score
			best = event
	return best

## Some entities notice things they have no interest in chasing.
func _is_ignored(event: Dictionary, profile: AIProfile) -> bool:
	var tags: Array = event.get("tags", [])
	for blocked in profile.investigate_ignored_tags:
		if tags.has(blocked):
			return true
	return false
