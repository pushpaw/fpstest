extends Node
## Central sound service. Playback and event broadcast live together so AI
## hearing, future captions, and actual audio all describe the same moment.

signal sound_emitted(event: SoundEvent)

@export var voice_count: int = 24
@export var ambient_noise_db: float = 30.0

var _voices: Array[AudioStreamPlayer3D] = []
var _active: Dictionary = {}
var _order: int = 0
var _time: float = 0.0

func _ready() -> void:
	# A fixed pool avoids creating/freeing audio nodes for every footstep or bark.
	for i in voice_count:
		var voice := AudioStreamPlayer3D.new()
		voice.name = "Voice%d" % i
		voice.finished.connect(_on_voice_finished.bind(voice))
		add_child(voice)
		_voices.append(voice)

func _process(delta: float) -> void:
	# Pausable by default, so this is game time rather than wall-clock time.
	_time += delta
	for voice in _active.keys():
		var entry: Dictionary = _active[voice]
		var event := entry.get("event") as SoundEvent
		if event == null or event.definition == null or not event.definition.follow_source:
			continue
		if event.source != null and is_instance_valid(event.source):
			event.position = event.source.global_position
			(voice as AudioStreamPlayer3D).global_position = event.position

## Emit a sound. `overrides` can replace the stream, caption, or position for
## one-off cases such as bark lines that carry their own audio.
func emit_sound(definition: SoundDefinition, source: Node3D = null, gain_db: float = 0.0, overrides: Dictionary = {}) -> SoundEvent:
	if definition == null:
		return null
	var event := SoundEvent.new()
	event.definition = definition
	event.source = source
	event.source_id = source.get_instance_id() if source != null else 0
	event.source_name = String(source.name) if source != null else ""
	event.position = overrides.get("position", source.global_position if source != null else Vector3.ZERO)
	event.stream = overrides.get("stream", definition.stream) as AudioStream
	event.gain_db = gain_db
	event.loudness_db = definition.base_loudness_db + gain_db
	event.max_distance = definition.max_distance
	event.occlusion_db = definition.occlusion_db
	event.caption_key = StringName(overrides.get("caption_key", definition.caption_key))
	event.caption_text = str(overrides.get("caption_text", definition.caption_text))
	event.caption_category = StringName(overrides.get("caption_category", definition.caption_category))
	event.caption_priority = int(overrides.get("caption_priority", definition.caption_priority))
	event.tags = definition.tags.duplicate()
	# Add source tags too, so a rat's bark is tagged "rat" and humanoids can
	# decide they are not interested in investigating it.
	if source != null and source.has_method("get_perception_tags"):
		for tag in source.call("get_perception_tags"):
			var source_tag := StringName(tag)
			if not event.tags.has(source_tag):
				event.tags.append(source_tag)
	var extra_tags: Variant = overrides.get("tags", [])
	if extra_tags is Array:
		for tag in extra_tags:
			var extra_tag := StringName(tag)
			if not event.tags.has(extra_tag):
				event.tags.append(extra_tag)
	event.time = _time
	if event.stream != null:
		_play_voice(event)
	sound_emitted.emit(event)
	_broadcast(event)
	return event

func get_ambient_db_at(listener: Node3D) -> float:
	if listener == null:
		return ambient_noise_db
	var chosen_db := ambient_noise_db
	var chosen_priority := -INF
	for node in get_tree().get_nodes_in_group("environment_zones"):
		var zone := node as EnvironmentZone
		if zone == null or not zone.contains_point(listener.global_position):
			continue
		if float(zone.ambient_priority) > chosen_priority or (float(zone.ambient_priority) == chosen_priority and zone.ambient_db > chosen_db):
			chosen_priority = float(zone.ambient_priority)
			chosen_db = zone.ambient_db
	return chosen_db

func get_time() -> float:
	return _time

func _broadcast(event: SoundEvent) -> void:
	for node in get_tree().get_nodes_in_group("sound_listeners"):
		if node.has_method("on_sound_event"):
			node.call("on_sound_event", event)

func _play_voice(event: SoundEvent) -> void:
	var voice := _get_voice()
	if voice == null:
		return
	var definition := event.definition
	voice.stop()
	voice.stream = event.stream
	voice.global_position = event.position
	voice.volume_db = definition.volume_db + event.gain_db
	voice.pitch_scale = definition.pitch_scale
	voice.bus = definition.bus
	voice.max_distance = definition.max_distance
	voice.unit_size = definition.unit_size
	voice.attenuation_model = definition.attenuation_model
	_active[voice] = {"event": event, "order": _order}
	_order += 1
	voice.play()

func _get_voice() -> AudioStreamPlayer3D:
	for voice in _voices:
		if not voice.playing and not _active.has(voice):
			return voice
	# Pool is full: prefer stealing the lowest-priority voice, then the oldest.
	var stolen: AudioStreamPlayer3D
	var stolen_priority := INF
	var stolen_order := INF
	for voice in _active.keys():
		var entry: Dictionary = _active[voice]
		var event := entry.get("event") as SoundEvent
		var priority := event.definition.priority if event != null and event.definition != null else 0
		var order := float(entry["order"])
		if priority < stolen_priority or (priority == stolen_priority and order < stolen_order):
			stolen_priority = priority
			stolen_order = order
			stolen = voice as AudioStreamPlayer3D
	if stolen == null:
		return null
	stolen.stop()
	_active.erase(stolen)
	return stolen

func _on_voice_finished(voice: AudioStreamPlayer3D) -> void:
	# A stolen voice may already be playing a newer sound; do not drop that entry.
	if voice.playing:
		return
	_active.erase(voice)
