class_name AIPerception
extends Node
## This is how the AI "senses" the world. We poll sight on a timer and get sound
## stimuli pushed to us. target_sighted only fires when we newly spot something.

signal target_sighted(target: Node3D)
signal target_visible(target: Node3D)
## Fired every scan for each target still in view. Novelty uses these continuous
## samples to accumulate closeness-based familiarity, not just new sightings.
signal target_seen(target: Node3D, distance: float)
## Fired every scan for each target in peripheral vision only: seen, but
## not identified. Carries where it was, whether it moved, and whether it
## appears to be a living creature (motion/life signs, not identity).
signal peripheral_stimulus(target: Node3D, position: Vector3, moving: bool, creature: bool)
## A sound that passed the hearing checks. Carries the distance for novelty.
signal stimulus_heard(event: SoundEvent, distance: float)

## Layer 1 is actors/walls and layer 2 is world items. The LOS ray stops at the
## first thing it hits.
const SIGHT_COLLISION_MASK := 3
## Seeing something is worth more than hearing it, so investigate likes sight more.
const SIGHT_STRENGTH := 2.0
const SIGHT_NONE := 0
const SIGHT_PERIPHERAL := 1
const SIGHT_CENTRAL := 2
## The debug panel only needs a small list of recent sounds; AIMemory holds the
## full TTL history.
const MAX_RECENT_STIMULI := 16

var _body: CharacterBody3D
var _profile: AIProfile
var _memory: AIMemory
var _hearing: HearingComponent
var _scan_timer: float = 0.0
# Latest game time from EntityAI. We reuse it for stimuli so everything freezes
# together when the game is paused.
var _now: float = 0.0
# Last time we refreshed a target we could still see.
var _sight_times: Dictionary = {}
# Who was visible on the previous scan, so we can detect new sightings.
var _visible_last_scan: Dictionary = {}
# Last peripheral position per target instance id, for motion detection.
var _peripheral_last_pos: Dictionary = {}
# Who was peripheral-only on the previous scan.
var _peripheral_last_scan: Dictionary = {}
var _recent_stimuli: Array[Dictionary] = []
var _enabled: bool = true

func setup(body: CharacterBody3D, profile: AIProfile, memory: AIMemory) -> void:
	_body = body
	_profile = profile
	_memory = memory
	# Hearing is its own component so the same audibility rules can be reused by
	# the player later. It lives on the body because it needs a world position.
	_hearing = HearingComponent.new()
	_hearing.name = "Hearing"
	_body.add_child(_hearing)
	_hearing.hearing_range = profile.hearing_range
	_hearing.hearing_threshold_db = profile.hearing_threshold_db
	_hearing.occlusion = profile.hearing_occlusion
	_hearing.ignore_self = true
	_hearing.sound_perceived.connect(_on_sound_perceived)

func set_enabled(value: bool) -> void:
	_enabled = value

## Called from EntityAI on a timer. Sounds arrive through our HearingComponent.
func update(now: float, delta: float) -> void:
	if not _enabled or _body == null or _profile == null or _memory == null:
		return
	_now = now
	_scan_timer -= delta
	if _scan_timer > 0.0:
		return
	_scan_timer = maxf(_profile.perception_interval, 0.05)
	_scan_sight(now)

## The HearingComponent already did range, ambient, distance, and occlusion
## checks for us. Here we just turn the audible event into memory.
func _on_sound_perceived(event: SoundEvent, perceived_db: float, occluded: bool) -> void:
	if _body == null or _profile == null or _memory == null:
		return
	var distance := _body.global_position.distance_to(event.position)
	var remembered := {
		"type": &"sound",
		"position": event.position,
		"source": event.source,
		"source_id": event.source_id,
		"source_name": event.source_name,
		"time": _now,
		"strength": clampf(perceived_db / 50.0, 0.1, 2.5),
		"distance": distance,
		"loudness_db": perceived_db,
		"sound_id": String(event.definition.id) if event.definition != null else "",
		"tags": event.tags.duplicate(),
		"caption": event.get_caption_text(),
		"occluded": occluded,
	}
	_memory.remember(remembered, _now)
	_recent_stimuli.append(remembered.duplicate())
	while _recent_stimuli.size() > MAX_RECENT_STIMULI:
		_recent_stimuli.pop_front()
	stimulus_heard.emit(event, distance)

func get_visible_count() -> int:
	return _visible_last_scan.size()

## Whether a target was visible on the most recent scan. Useful between scans so
## combat does not flicker on and off with the perception timer.
func is_visible(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	return _visible_last_scan.has(target.get_instance_id())

## Recent sounds we actually heard, filtered to the same TTL as memory.
func is_peripheral_visible(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	return _peripheral_last_scan.has(target.get_instance_id())


func get_recent_stimuli() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var cutoff := _now - (_profile.memory_ttl if _profile != null else 8.0)
	for event in _recent_stimuli:
		if float(event.get("time", 0.0)) >= cutoff:
			result.append(event.duplicate())
	return result

func _scan_sight(now: float) -> void:
	var current_visible: Dictionary = {}
	var current_peripheral: Dictionary = {}
	for node in get_tree().get_nodes_in_group("perception_targets"):
		var target := node as Node3D
		if target == null or not is_instance_valid(target) or target == _body:
			continue
		# Held items are still visible, but do not let them become the thing an
		# NPC decides to walk over and inspect.
		if target is WorldItem and target.is_held:
			continue
		var cls := _classify_sight(target)
		if cls == SIGHT_PERIPHERAL:
			current_peripheral[target.get_instance_id()] = true
			_emit_peripheral(target)
			continue
		if cls != SIGHT_CENTRAL:
			continue
		var target_id := target.get_instance_id()
		current_visible[target_id] = true
		var distance := _sight_origin().distance_to(target.global_position)
		# Fear reactions can use every visible scan, not just new acquisitions.
		target_visible.emit(target)
		target_seen.emit(target, distance)
		var last_seen := float(_sight_times.get(target_id, -INF))
		# Record on acquisition, then throttle refreshes so we do not spam memory.
		if now - last_seen < _profile.sight_refresh_interval:
			continue
		_sight_times[target_id] = now
		var newly_visible := not _visible_last_scan.has(target_id)
		_memory.remember({
			"type": &"sight",
			"position": target.global_position,
			"source": target,
			"source_id": target_id,
			"source_name": _target_name(target),
			"time": now,
			"strength": SIGHT_STRENGTH,
			"tags": _target_tags(target),
		})
		# Only shout "I see you" for actual fresh sightings.
		if newly_visible:
			target_sighted.emit(target)
	# Forget refresh timers for anyone who left view, so reacquiring them is instant.
	for target_id in _sight_times.keys():
		if not current_visible.has(target_id):
			_sight_times.erase(target_id)
	for target_id in _peripheral_last_pos.keys():
		if not current_peripheral.has(target_id):
			_peripheral_last_pos.erase(target_id)
	_visible_last_scan = current_visible
	_peripheral_last_scan = current_peripheral

func _emit_peripheral(target: Node3D) -> void:
	var target_id := target.get_instance_id()
	var pos := target.global_position
	var last: Variant = _peripheral_last_pos.get(target_id, null)
	var moving := last is Vector3 and (last as Vector3).distance_to(pos) > 0.05
	_peripheral_last_pos[target_id] = pos
	peripheral_stimulus.emit(target, pos, moving, _is_creature(target))


## Living-creature hint for peripheral stimuli: the player or a living
## entity. Identity detail intentionally stays out of generic memory.
func _is_creature(target: Node3D) -> bool:
	if target.is_in_group(&"player"):
		return true
	if target is Entity:
		return not target.has_method("is_dead") or not bool(target.call("is_dead"))
	return false


func _target_name(target: Node3D) -> String:
	if target.has_method("get_interactable_name"):
		return str(target.call("get_interactable_name"))
	return String(target.name)

func _target_tags(target: Node3D) -> Array[StringName]:
	var result: Array[StringName] = []
	if target.has_method("get_perception_tags"):
		for tag in target.call("get_perception_tags"):
			result.append(StringName(tag))
	return result

func _target_visual_size(target: Node3D) -> float:
	if target.has_method("get_visual_size"):
		return maxf(float(target.call("get_visual_size")), 0.01)
	return 0.1

## Same eye point _can_see uses, exposed so exposure distance matches sight.
func _sight_origin() -> Vector3:
	if _body != null and _body.has_method("get_npc_camera"):
		var camera := _body.call("get_npc_camera") as Camera3D
		if camera != null:
			return camera.global_position
	if _body != null:
		return _body.global_position + Vector3.UP * 0.1
	return Vector3.ZERO

## Classify a target SIGHT_NONE / SIGHT_PERIPHERAL / SIGHT_CENTRAL.
## Central (foveal) sight uses the profile sight angle; peripheral covers
## the wider profile peripheral cone at reduced acuity range. Both are
## gated by range, line of sight, illumination, and smoke optical depth.
func _classify_sight(target: Node3D) -> int:
	var eye := _body.global_position + Vector3.UP * 0.1
	var forward := -_body.global_transform.basis.z
	if _body.has_method("get_npc_camera"):
		var camera := _body.call("get_npc_camera") as Camera3D
		if camera != null:
			eye = camera.global_position
			forward = -camera.global_transform.basis.z
	var to_target := target.global_position - eye
	var distance := to_target.length()
	var size_range := _target_visual_size(target) * _profile.vision_range_factor
	var effective_range := minf(_profile.sight_range, size_range)
	if distance > effective_range or distance < 0.001:
		return SIGHT_NONE
	var foveal_degrees := _profile.sight_angle_degrees
	var peripheral_degrees := maxf(_profile.peripheral_angle_degrees, foveal_degrees)
	var angle := rad_to_deg(forward.normalized().angle_to(to_target.normalized()))
	if angle > peripheral_degrees * 0.5:
		return SIGHT_NONE
	if _profile.require_line_of_sight:
		# The first thing the ray hits has to be our target, not a wall or another body.
		var query := PhysicsRayQueryParameters3D.create(eye, target.global_position)
		query.collision_mask = SIGHT_COLLISION_MASK
		query.collide_with_areas = true
		query.exclude = [_body.get_rid()]
		var hit := _body.get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty():
			return SIGHT_NONE
		var collider := hit.get("collider") as Node
		if collider == null:
			return SIGHT_NONE
		if collider != target and not target.is_ancestor_of(collider):
			return SIGHT_NONE
	# Local illumination scales our effective distance/acuity range. Pitch black
	# yields a factor of 0, so even a point-blank target is invisible.
	var light_factor := Illumination.get_visibility_factor(target)
	var smoke_factor := 1.0
	var medium := get_node_or_null("/root/MediumField")
	if medium != null and medium.has_method("integrate_optical_depth"):
		smoke_factor = exp(-float(medium.call("integrate_optical_depth", eye, target.global_position)))
	var factored_range := effective_range * light_factor * smoke_factor
	if angle <= foveal_degrees * 0.5 and distance <= factored_range:
		return SIGHT_CENTRAL
	if distance <= factored_range * _profile.peripheral_acuity:
		return SIGHT_PERIPHERAL
	return SIGHT_NONE


func _can_see(target: Node3D) -> bool:
	return _classify_sight(target) == SIGHT_CENTRAL
