class_name AIWanderBehavior
extends AIBehavior
## Wanders around the spawn point: pick a spot, walk there, pause, repeat.
## The target math lives here because it is wander-specific, not brain-specific.

const WAIT_TIME := 1.5

func enter(brain) -> void:
	# Pick a fresh destination as soon as this behavior takes over.
	var state: Dictionary = brain.get_behavior_state(id)
	state["target"] = _pick_target(brain, state)
	state["wait"] = 0.0
	state["look_requested"] = false

func tick(brain, delta: float) -> void:
	# EntityAI owns this dictionary and keys it by our behavior id.
	var state: Dictionary = brain.get_behavior_state(id)
	if not state.has("target"):
		state["target"] = _pick_target(brain, state)
		state["wait"] = 0.0
	var target: Vector3 = state["target"]
	if brain.is_at_position(target):
		brain.stop()
		# One look-around per destination, then hang out and pick a new target.
		if not bool(state.get("look_requested", false)) and brain.has_method("can_look_around") and bool(brain.call("can_look_around")):
			brain.call("request_look_around")
			state["look_requested"] = true
		state["wait"] = float(state.get("wait", 0.0)) + delta
		if float(state["wait"]) >= WAIT_TIME:
			state["target"] = _pick_target(brain, state)
			state["wait"] = 0.0
			state["look_requested"] = false
	else:
		var profile: AIProfile = brain.get_profile()
		var walk_scale := profile.walk_speed_multiplier if profile != null else 0.5
		brain.move_to(target, walk_scale)

## Pick a point in a disc around spawn. We keep our own RNG in behavior state so
## the shared behavior resource stays stateless. sqrt spreads points evenly over
## the area instead of clustering them near the middle.
func _pick_target(brain, state: Dictionary) -> Vector3:
	var rng: RandomNumberGenerator = state.get("rng")
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
		state["rng"] = rng
	var profile: AIProfile = brain.get_profile()
	if profile == null or profile.wander_radius <= 0.0:
		return brain.get_parent_position()
	var angle := rng.randf_range(0.0, TAU)
	var radius := sqrt(rng.randf()) * profile.wander_radius
	return brain.get_spawn_position() + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
