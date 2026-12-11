class_name AIMemory
extends RefCounted
## Our short-term memory: a time-ordered list of perception events. Each event is
## just a dictionary with type, position, time, strength, and source info.

var _events: Array[Dictionary] = []
var _capacity: int = 128
var _ttl: float = 8.0

## Apply the profile's memory settings and clear anything already expired.
func setup(capacity: int, ttl: float, current_time: float = 0.0) -> void:
	_capacity = maxi(capacity, 1)
	_ttl = maxf(ttl, 0.1)
	prune(current_time)

## Add an event, then trim by TTL and by our hard capacity limit. Callers can
## leave "time" out and pass current_time instead.
func remember(event: Dictionary, current_time: float = 0.0) -> void:
	if event.is_empty():
		return
	var entry := event.duplicate()
	if not entry.has("time"):
		entry["time"] = current_time
	_events.append(entry)
	prune(float(entry["time"]))
	while _events.size() > _capacity:
		_events.pop_front()

## Drop anything older than our TTL. Events are appended in time order, so we
## can just keep eating from the front.
func prune(current_time: float) -> void:
	var cutoff := current_time - _ttl
	while not _events.is_empty() and float(_events[0].get("time", 0.0)) < cutoff:
		_events.pop_front()

## Remove events of a type within radius of a position (used when a generic
## peripheral stimulus gets identified and replaced by a real sighting).
func remove_matching(type: StringName, pos: Vector3, radius: float) -> int:
	var removed := 0
	for i in range(_events.size() - 1, -1, -1):
		var event := _events[i]
		if StringName(event.get("type", &"")) != type:
			continue
		var p: Variant = event.get("position", null)
		if p is Vector3 and (p as Vector3).distance_to(pos) <= radius:
			_events.remove_at(i)
			removed += 1
	return removed


## Newest event, optionally filtered by type.
func get_latest(type: StringName = &"") -> Dictionary:
	for i in range(_events.size() - 1, -1, -1):
		var event := _events[i]
		if type == &"" or StringName(event.get("type", &"")) == type:
			return event.duplicate()
	return {}

## A copy of the whole history for the debug panel and tests.
func get_all() -> Array[Dictionary]:
	var copy: Array[Dictionary] = []
	for event in _events:
		copy.append(event.duplicate())
	return copy

func get_count() -> int:
	return _events.size()

## Serialization hooks so the entity's memory can ride along with a future save.
func get_save_data() -> Array[Dictionary]:
	return get_all()

func apply_save_data(events: Array) -> void:
	_events.clear()
	for event in events:
		if event is Dictionary:
			_events.append(event.duplicate())

func clear() -> void:
	_events.clear()
