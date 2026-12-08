extends Node
## Global bark display service. Entities hand us a BarkLine and a source; we
## show the bubble and send the audio/caption payload to SoundManager. We no
## longer own audio players ourselves.

const BARK_BUBBLE_SCENE := preload("res://bark/bark_bubble.tscn")
const DEFAULT_VISUAL := preload("res://bark/default_bark_visual.tres")
const DEFAULT_BARK_SOUND := preload("res://sound/definitions/bark.tres")

@export var default_visual: BarkVisualDefinition
@export var bark_sound: SoundDefinition
@export var bark_gain_db: float = 0.0
@export var max_distance: float = 20.0
@export var max_active_barks: int = 8
@export var log_to_console: bool = true

var _suppressed: bool = false
# Keyed by source instance id so one speaker only has one bubble at a time.
var _bubbles: Dictionary = {}
var _order: int = 0

func _ready() -> void:
	if default_visual == null:
		default_visual = DEFAULT_VISUAL
	if bark_sound == null:
		bark_sound = DEFAULT_BARK_SOUND
	Localization.language_changed.connect(_on_language_changed)
	get_tree().scene_changed.connect(_clear_all)

func _process(delta: float) -> void:
	_update_bubbles(delta)

func emit_bark(source: Node3D, line: BarkLine, visual_override: BarkVisualDefinition = null) -> void:
	if _suppressed or source == null or line == null or not is_instance_valid(source):
		return
	var visual := visual_override if visual_override != null else default_visual
	if visual == null:
		return
	# Skip distant speakers entirely; they are not visible to the player anyway.
	var camera := get_viewport().get_camera_3d()
	if camera != null and camera.global_position.distance_to(source.global_position) > max_distance:
		return
	var text := line.get_localized_text()
	if log_to_console:
		var source_name := str(source.name)
		if source.has_method("get_interactable_name"):
			source_name = str(source.call("get_interactable_name"))
		print("[Bark] %s: %s" % [source_name, text])
	if not text.is_empty():
		_show_bubble(source, line, visual)
	if bark_sound != null:
		# Barks carry their own optional audio stream; the sound definition gives
		# us the loudness/caption defaults for AI hearing and future captions.
		SoundManager.emit_sound(bark_sound, source, bark_gain_db, {
			"stream": line.audio,
			"caption_text": text,
		})

func set_suppressed(value: bool) -> void:
	_suppressed = value
	# Conversation mode uses this so NPCs stop interrupting dialogue.
	if value:
		_clear_all()

func _on_language_changed(_locale: String) -> void:
	# Re-render any bubbles that are already on screen.
	for key in _bubbles:
		var entry: Dictionary = _bubbles[key]
		var bubble_variant: Variant = entry.get("node")
		var line := entry["line"] as BarkLine
		var style := entry["style"] as BarkVisualDefinition
		if is_instance_valid(bubble_variant) and line != null and style != null:
			(bubble_variant as BarkBubble).setup(line.get_localized_text(), style)

func _show_bubble(source: Node3D, line: BarkLine, visual: BarkVisualDefinition) -> void:
	var parent := source.get_parent() as Node3D
	if parent == null:
		parent = get_tree().current_scene as Node3D
	if parent == null:
		return
	var source_id := source.get_instance_id()
	_remove_bubble(source_id)
	# If we are at the cap, evict the oldest bubble so new barks still show.
	if max_active_barks > 0 and _bubbles.size() >= max_active_barks:
		var oldest_id := -1
		var oldest_order := INF
		for key in _bubbles:
			var entry: Dictionary = _bubbles[key]
			if float(entry["order"]) < oldest_order:
				oldest_order = float(entry["order"])
				oldest_id = int(key)
		if oldest_id != -1:
			_remove_bubble(oldest_id)
	var bubble := BARK_BUBBLE_SCENE.instantiate() as BarkBubble
	if bubble == null:
		return
	bubble.name = "BarkBubble"
	parent.add_child(bubble)
	bubble.setup(line.get_localized_text(), visual)
	bubble.global_position = _get_anchor(source) + visual.world_offset
	_bubbles[source_id] = {
		"node": bubble,
		"source": source,
		"line": line,
		"style": visual,
		"remaining": visual.duration,
		"order": _order,
	}
	_order += 1

func _update_bubbles(delta: float) -> void:
	var expired: Array[int] = []
	for key in _bubbles:
		var entry: Dictionary = _bubbles[key]
		var source_variant: Variant = entry.get("source")
		var bubble_variant: Variant = entry.get("node")
		var style_variant: Variant = entry.get("style")
		if not is_instance_valid(source_variant) or not is_instance_valid(bubble_variant) or not (style_variant is BarkVisualDefinition):
			expired.append(int(key))
			continue
		var source := source_variant as Node3D
		var bubble := bubble_variant as BarkBubble
		var style := style_variant as BarkVisualDefinition
		if not bubble.is_inside_tree() or not source.is_inside_tree():
			expired.append(int(key))
			continue
		entry["remaining"] = float(entry["remaining"]) - delta
		if float(entry["remaining"]) <= 0.0:
			expired.append(int(key))
			continue
		# Follow the speaker if they are moving.
		bubble.global_position = _get_anchor(source) + style.world_offset
		_bubbles[key] = entry
	for source_id in expired:
		_remove_bubble(source_id)

func _remove_bubble(source_id: int) -> void:
	if not _bubbles.has(source_id):
		return
	var entry: Dictionary = _bubbles[source_id]
	var bubble_variant: Variant = entry.get("node")
	if is_instance_valid(bubble_variant):
		(bubble_variant as BarkBubble).queue_free()
	_bubbles.erase(source_id)

func _clear_all() -> void:
	for source_id in _bubbles.keys():
		_remove_bubble(int(source_id))

func _get_anchor(source: Node3D) -> Vector3:
	if not source.is_inside_tree():
		return Vector3.ZERO
	if source.has_method("get_bark_anchor"):
		return source.call("get_bark_anchor")
	return source.global_position + Vector3.UP
