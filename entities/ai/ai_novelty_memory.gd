class_name AINoveltyMemory
extends RefCounted
## Long-lived familiarity for individual stimuli. AIMemory forgets quickly (TTL),
## but novelty has to survive an absence so repeated exposure can wear off and
## then recover toward its preset. EntityAI owns one of these per agent.

const KIND_SIGHT := &"sight"
const KIND_SOUND := &"sound"
## Sounds without a stable source node cluster by position so repeated ambient
## noises at the same spot still share familiarity.
const SOUND_POSITION_BUCKET := 0.25

var _profile: AIProfile
## key -> {key, kind, label, preset, current, last_seen, distance, tags}
var _records: Dictionary = {}

func setup(profile: AIProfile) -> void:
	_profile = profile

func is_enabled() -> bool:
	return _profile != null and _profile.novelty_enabled

## Record that a sighted stimulus is currently visible. Called every sight scan,
## so the decay rate can follow the latest distance without touching current in
## this function (update() owns all rate-limited changes).
func observe_sight(source_id: int, tags: Array[StringName], distance: float, now: float, label: String = "") -> void:
	if not is_enabled() or source_id == 0:
		return
	_observe(_source_key(source_id), tags, distance, now, KIND_SIGHT, label)

func observe_sound(event: SoundEvent, distance: float, now: float) -> void:
	if not is_enabled() or event == null:
		return
	var sound_id := String(event.definition.id) if event.definition != null else ""
	observe_sound_source(
		event.source_id,
		sound_id,
		event.tags,
		event.position,
		distance,
		now,
		_sound_label(event)
	)

## Field-based form of observe_sound; keeps the familiarity rules testable without
## constructing the full sound/autoload stack.
func observe_sound_source(source_id: int, sound_id: String, tags: Array[StringName], position: Vector3, distance: float, now: float, label: String = "") -> void:
	if not is_enabled():
		return
	_observe(_sound_key(source_id, sound_id, position), tags, distance, now, KIND_SOUND, label)

## Sights and sounds from the same source share one familiarity record. Only
## source-less sounds fall back to a positional key.
func sound_key(event: SoundEvent) -> String:
	if event == null:
		return ""
	var sound_id := String(event.definition.id) if event.definition != null else ""
	return _sound_key(event.source_id, sound_id, event.position)

func _source_key(source_id: int) -> String:
	return "source:%d" % source_id

func _sound_key(source_id: int, sound_id: String, position: Vector3) -> String:
	if source_id != 0:
		return _source_key(source_id)
	return "sound:%s:%d:%d:%d" % [
		sound_id,
		roundi(position.x / SOUND_POSITION_BUCKET),
		roundi(position.y / SOUND_POSITION_BUCKET),
		roundi(position.z / SOUND_POSITION_BUCKET),
	]

func _sound_label(event: SoundEvent) -> String:
	if not event.source_name.is_empty():
		return event.source_name
	return event.get_caption_text()

func _observe(key: String, tags: Array[StringName], distance: float, now: float, kind: StringName, label: String) -> void:
	if key.is_empty():
		return
	var record: Dictionary = _records.get(key, {})
	if record.is_empty():
		var preset := _preset_for(tags, kind)
		record = {
			"key": key,
			"kind": kind,
			"label": label,
			"preset": preset,
			"current": preset,
			"last_seen": now,
			"distance": distance,
			"tags": tags.duplicate(),
		}
		_records[key] = record
		_trim_capacity()
		return
	record["last_seen"] = now
	record["distance"] = distance
	record["tags"] = tags.duplicate()
	if not label.is_empty():
		record["label"] = label
	# A source first heard (sound-scaled preset) then seen must adopt the stronger
	# sight preset without resetting the familiarity already earned.
	var observed_preset := _preset_for(tags, kind)
	if observed_preset > float(record.get("preset", 0.0)):
		record["preset"] = observed_preset

## Rate-limited decay while a stimulus was seen recently, recovery once it has
## been absent for the grace period. move_toward keeps this frame-rate independent
## and stops all values from jumping between decisions.
func update(now: float, delta: float) -> void:
	if not is_enabled() or delta <= 0.0:
		return
	var grace := maxf(_profile.novelty_absence_grace, 0.0)
	var floor_value := clampf(_profile.novelty_floor, 0.0, 1.0)
	for key in _records.keys():
		var record: Dictionary = _records[key]
		var since := now - float(record.get("last_seen", now))
		if since <= grace:
			var rate := _decay_rate(record)
			record["current"] = move_toward(float(record["current"]), floor_value, rate * delta)
		else:
			var preset := float(record.get("preset", _profile.novelty_default))
			var recovery := maxf(_profile.novelty_recovery_rate, 0.0)
			record["current"] = move_toward(float(record["current"]), preset, recovery * delta)

## Close stimuli wear off faster. Beyond close_range the rate falls off with
## distance down to a configurable floor so a far target still becomes familiar,
## just much more slowly.
func _decay_rate(record: Dictionary) -> float:
	var distance := maxf(float(record.get("distance", _profile.novelty_close_range)), 0.01)
	var proximity := clampf(
		_profile.novelty_close_range / distance,
		_profile.novelty_min_proximity_scale,
		1.0
	)
	return maxf(_profile.novelty_decay_rate, 0.0) * proximity

## A conversation is a big familiarity event. We lower every record carrying the
## partner's tag and restart its absence timer.
func familiarize_by_tag(tag: StringName, amount: float, now: float) -> void:
	if not is_enabled():
		return
	var floor_value := clampf(_profile.novelty_floor, 0.0, 1.0)
	for record in _records.values():
		var tags: Array = record.get("tags", [])
		if tags.has(tag):
			record["current"] = maxf(floor_value, float(record["current"]) - maxf(amount, 0.0))
			record["last_seen"] = now

func has_key(key: String) -> bool:
	return _records.has(key)


func sight_key(source_id: int) -> String:
	return _source_key(source_id)


func current_for_key(key: String) -> float:
	var record: Dictionary = _records.get(key, {})
	return float(record.get("current", 0.0))

## Memory events store enough data to rebuild the same key we used on observation.
func event_key(event: Dictionary) -> String:
	var kind := StringName(event.get("type", &""))
	if kind == KIND_SIGHT:
		return _source_key(int(event.get("source_id", 0)))
	var source_id := int(event.get("source_id", 0))
	var sound_id := String(event.get("sound_id", ""))
	var position: Vector3 = event.get("position", Vector3.ZERO)
	return _sound_key(source_id, sound_id, position)

func current_for_event(event: Dictionary) -> float:
	return current_for_key(event_key(event))

func get_snapshot(now: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for record in _records.values():
		result.append({
			"key": String(record.get("key", "")),
			"label": String(record.get("label", "")),
			"kind": String(record.get("kind", "")),
			"preset": float(record.get("preset", 0.0)),
			"current": float(record.get("current", 0.0)),
			"distance": float(record.get("distance", 0.0)),
			"age": now - float(record.get("last_seen", now)),
		})
	result.sort_custom(func(a, b): return float(a["current"]) > float(b["current"]))
	return result

## Serialization hook. Novelty belongs with the entity's memory/state so a future
## save system can round-trip it; the save system itself is not implemented yet.
func get_save_data() -> Dictionary:
	var records: Array = []
	for record in _records.values():
		records.append(record.duplicate(true))
	return {"version": 1, "records": records}

func apply_save_data(data: Dictionary) -> void:
	_records.clear()
	var records: Variant = data.get("records", [])
	if not records is Array:
		return
	for entry in records:
		if entry is Dictionary and entry.has("key"):
			var record: Dictionary = entry.duplicate(true)
			_records[String(record["key"])] = record

func _preset_for(tags: Array[StringName], kind: StringName) -> float:
	var preset := clampf(_profile.novelty_default, 0.0, 1.0)
	var matched := false
	for tag in tags:
		if _profile.novelty_by_tag.has(tag):
			var value := clampf(float(_profile.novelty_by_tag[tag]), 0.0, 1.0)
			if not matched or value > preset:
				preset = value
				matched = true
	if kind == KIND_SOUND:
		preset *= clampf(_profile.novelty_sound_scale, 0.0, 1.0)
	return clampf(preset, 0.0, 1.0)

## Keep the oldest-seen records from growing without bound. A dropped record just
## means that stimulus will feel novel again next time.
func _trim_capacity() -> void:
	var capacity := maxi(_profile.novelty_capacity, 1)
	while _records.size() > capacity:
		var oldest_key := ""
		var oldest_time := INF
		for key in _records.keys():
			var seen := float(_records[key].get("last_seen", 0.0))
			if seen < oldest_time:
				oldest_time = seen
				oldest_key = key
		if oldest_key.is_empty():
			return
		_records.erase(oldest_key)
