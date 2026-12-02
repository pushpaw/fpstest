extends CanvasLayer
## The red-cube AI debug tool. While it is the deployed item, LMB captures the
## AI under the crosshair and RMB clears it. The right-side panel then keeps
## reading EntityAI.get_debug_snapshot() until we clear or the entity disappears.

const TOOL_TAG := &"ai_debug_tool"
const MAX_MEMORY_ROWS := 8
const MAX_STIMULUS_ROWS := 8
const MAX_NOVELTY_ROWS := 8
## Text is expensive to rebuild every frame; 10 Hz is plenty for debug reading.
const REFRESH_INTERVAL := 0.1

@export var panel_width: float = 400.0
@export var screen_margin: float = 16.0
@export var ray_length: float = 50.0
@export_flags_3d_physics var ray_collision_mask: int = 1

var _player: CharacterBody3D
var _camera: Camera3D
var _equipment: EquipmentComponent
var _panel: PanelContainer
var _text: RichTextLabel
var _captured_entity: Entity
var _vision_entity: Entity
var _captured_id: StringName = &""
var _missing: bool = false
var _status_text: String = ""
var _status_until: float = 0.0
var _refresh_timer: float = 0.0

func _ready() -> void:
	# Sit above normal 3D UI but below inventory/pause/conversation panels.
	layer = 80
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("ai_debug_tool")
	_build_ui()

func _process(delta: float) -> void:
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = REFRESH_INTERVAL
	_update_panel()

## LMB captures, RMB clears. We only take the click if the tool is usable, so
## menus, dialogue, and normal mouse-look clicks are unaffected.
func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	if not _can_use_tool():
		return
	var mouse_event := event as InputEventMouseButton
	if mouse_event.button_index == MOUSE_BUTTON_LEFT:
		if not _is_tool_active():
			return
		_try_capture()
		get_viewport().set_input_as_handled()
	elif mouse_event.button_index == MOUSE_BUTTON_RIGHT:
		# RMB belongs to the active weapon when the debug tool is holstered.
		if not _is_tool_active():
			return
		if _captured_entity == null and not _missing:
			return
		clear_capture()
		get_viewport().set_input_as_handled()

func get_captured_id() -> StringName:
	return _captured_id

func get_captured_entity() -> Entity:
	return _captured_entity

func is_tool_active() -> bool:
	return _is_tool_active()

## Store a live entity reference plus its stable save id. The panel keeps reading
## from the entity, so it is fine if the player looks away afterward.
func capture_entity(entity: Entity) -> void:
	if entity == null or not is_instance_valid(entity):
		_set_status("Target is not a valid entity")
		_refresh_now()
		return
	if entity.get_ai() == null:
		_set_status("Target has no AI")
		_refresh_now()
		return
	_captured_entity = entity
	_captured_id = entity.get_save_id()
	_missing = false
	_set_vision_entity(entity)
	_set_status("Captured %s" % String(_captured_id))
	_refresh_now()

## RMB also works after the tool is put away, so the panel is easy to dismiss.
func clear_capture() -> void:
	_captured_entity = null
	_captured_id = &""
	_missing = false
	_set_vision_entity(null)
	_set_status("Cleared")
	_refresh_now()

func _set_vision_entity(entity: Entity) -> void:
	if _vision_entity != null and is_instance_valid(_vision_entity):
		_vision_entity.set_vision_debug_visible(false)
	_vision_entity = entity
	if _vision_entity != null and is_instance_valid(_vision_entity):
		_vision_entity.set_vision_debug_visible(true)

## Show the panel while the tool is out or a capture exists. A captured entity
## that got freed becomes a "missing" message instead of a crash.
func _update_panel() -> void:
	_resolve_player()
	if _player == null:
		_panel.visible = false
		return
	if _captured_entity != null and not is_instance_valid(_captured_entity):
		_captured_entity = null
		_missing = true
		_set_vision_entity(null)
	var active := _is_tool_active()
	var visible := active or _captured_entity != null or _missing
	_panel.visible = visible
	if visible:
		_text.text = _build_text(active)

func _refresh_now() -> void:
	_refresh_timer = 0.0
	_update_panel()

## Autoloads wake up before the main scene, so find the player lazily and keep
## the references cached once they exist.
func _resolve_player() -> void:
	if _player != null and is_instance_valid(_player):
		return
	_player = get_tree().get_first_node_in_group("player") as CharacterBody3D
	if _player == null:
		_camera = null
		_equipment = null
		return
	_camera = _player.get_node_or_null("Camera") as Camera3D
	_equipment = _player.get_node_or_null("Equipment") as EquipmentComponent

## The tag on the red cube definition is what marks it as this tool, so we do not
## need a special ItemDefinition subclass just for debugging.
func _is_tool_active() -> bool:
	if _equipment == null:
		return false
	var item := _equipment.get_deployed_item()
	return item != null and item.definition != null and item.definition.has_tag(TOOL_TAG)

## Only take mouse input when the player actually has control. Dialogue,
## inventory, pause, and unlocked cursors all keep clicks for themselves.
func _can_use_tool() -> bool:
	if get_tree().paused:
		return false
	if Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		return false
	if _player == null or (_player.has_method("is_input_locked") and _player.is_input_locked()):
		return false
	var conversation_manager := get_node_or_null("/root/ConversationManager")
	if conversation_manager != null and conversation_manager.has_method("is_open") and conversation_manager.is_open():
		return false
	var inventory_ui := get_tree().get_first_node_in_group("inventory_ui")
	if inventory_ui != null and inventory_ui.has_method("is_open") and inventory_ui.is_open():
		return false
	var pause_menu := get_tree().get_first_node_in_group("pause_menu")
	if pause_menu != null and pause_menu.has_method("is_open") and pause_menu.is_open():
		return false
	return true

## Ray straight out of the crosshair. We hit bodies only, then walk up its parent
## chain looking for an Entity that actually has an AI brain attached.
func _try_capture() -> void:
	if _camera == null or _player == null:
		return
	var from := _camera.global_position
	var to := from + -_camera.global_transform.basis.z * ray_length
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = ray_collision_mask
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [_player.get_rid()]
	var hit := _camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		_set_status("No AI under crosshair")
		_refresh_now()
		return
	var collider := hit.get("collider") as Node
	var entity := _find_ai_entity(collider)
	if entity == null:
		_set_status("No AI under crosshair")
		_refresh_now()
		return
	capture_entity(entity)

func _find_ai_entity(node: Node) -> Entity:
	var current := node
	while current != null:
		var entity := current as Entity
		if entity != null and entity.get_ai() != null:
			return entity
		current = current.get_parent()
	return null

## Short-lived feedback line ("Captured ...", "No AI under crosshair").
func _set_status(text: String) -> void:
	_status_text = text
	_status_until = Time.get_ticks_msec() / 1000.0 + 2.0

## Turn the AI snapshot into the readable panel. Memory/stimuli are newest-first
## and capped so the panel stays useful without becoming a wall of text.
func _build_text(active: bool) -> String:
	var lines: Array[String] = []
	lines.append("[font_size=18][b]AI DEBUG TOOL[/b][/font_size]")
	lines.append("[color=#8fd3ff]LMB: capture    RMB: clear[/color]")
	lines.append("")
	if not active:
		lines.append("[color=#ffd479]Tool not deployed[/color]")
	if Time.get_ticks_msec() / 1000.0 < _status_until and not _status_text.is_empty():
		lines.append("[color=#b8ffb8]%s[/color]" % _escape(_status_text))
	if _missing:
		lines.append("")
		lines.append("[color=#ff8a8a]Captured entity '%s' no longer exists.[/color]" % _escape(String(_captured_id)))
		lines.append("Right-click to clear.")
		return "\n".join(lines)
	if _captured_entity == null:
		lines.append("")
		if active:
			lines.append("Aim at an AI under the crosshair and left-click.")
		else:
			lines.append("Deploy the AI Debug Tool (red cube) to capture an AI.")
		return "\n".join(lines)
	var ai := _captured_entity.get_ai()
	if ai == null:
		lines.append("")
		lines.append("[color=#ff8a8a]Captured entity has no AI component.[/color]")
		return "\n".join(lines)
	var snapshot := ai.get_debug_snapshot()
	var entity_name := _captured_entity.get_interactable_name()
	lines.append("[b]%s[/b]  [color=#9fb3c8]id: %s[/color]" % [_escape(entity_name), _escape(String(_captured_id))])
	lines.append("State: [b]%s[/b]   priority: %.2f   locked: %s" % [
		_escape(String(snapshot.get("current_behavior", ""))),
		float(snapshot.get("current_priority", 0.0)),
		"yes" if bool(snapshot.get("locked", false)) else "no",
	])
	var scores: Dictionary = snapshot.get("scores", {})
	var score_parts: Array[String] = []
	for key in scores:
		score_parts.append("%s %.2f" % [String(key), float(scores[key])])
	lines.append("Scores: %s" % " | ".join(score_parts))
	var profile: Dictionary = snapshot.get("profile", {})
	lines.append("Visible: %d   sight %.1fm / %.0f°   hearing %.1fm (+%.0fdB)" % [
		int(snapshot.get("visible_count", 0)),
		float(profile.get("sight_range", 0.0)),
		float(profile.get("sight_angle_degrees", 0.0)),
		float(profile.get("hearing_range", 0.0)),
		float(profile.get("hearing_threshold_db", 0.0)),
	])
	lines.append("Threat: %s   memory %.1fs / %d slots" % [
		"yes" if bool(snapshot.get("threat", false)) else "no",
		float(profile.get("memory_ttl", 0.0)),
		int(profile.get("memory_capacity", 0)),
	])
	lines.append("Hostile: %s   target: %s   visible: %s" % [
		"yes" if bool(snapshot.get("hostile", false)) else "no",
		_escape(String(snapshot.get("hostile_target", ""))),
		"yes" if bool(snapshot.get("hostile_visible", false)) else "no",
	])
	var weapon: Dictionary = snapshot.get("weapon", {})
	if not weapon.is_empty():
		lines.append("Weapon: %s   %.1fm   ammo %d / %d%s" % [
			_escape(String(weapon.get("weapon", ""))),
			float(weapon.get("range", 0.0)),
			int(weapon.get("loaded", 0)),
			int(weapon.get("reserve", 0)),
			"   reloading" if bool(weapon.get("reloading", false)) else "",
		])
		lines.append("Skill: aim %.1f rad/s   error %.1f° (+%.1f°/m)   react %.1fs" % [
			float(weapon.get("aim_speed", 0.0)),
			float(weapon.get("aim_error_deg", 0.0)),
			float(weapon.get("aim_error_per_meter_deg", 0.0)),
			float(weapon.get("reaction_time", 0.0)),
		])
		lines.append("Fire rate: %.2fx   burst %d / %d" % [
			float(weapon.get("fire_rate", 1.0)),
			int(weapon.get("burst_remaining", 0)),
			int(weapon.get("burst_shots", 0)),
		])
	lines.append("")
	lines.append("[b]SHORT-TERM MEMORY[/b]  (%d / %d)" % [
		int(snapshot.get("memory_count", 0)),
		int(profile.get("memory_capacity", 0)),
	])
	var memory: Array = snapshot.get("memory", [])
	var memory_start := maxi(memory.size() - MAX_MEMORY_ROWS, 0)
	var now := float(snapshot.get("now", 0.0))
	if memory.is_empty():
		lines.append("  (none)")
	for i in range(memory.size() - 1, memory_start - 1, -1):
		var event: Dictionary = memory[i]
		lines.append("  %5.1fs  %-5s  str %.2f  %s  %s" % [
			maxf(now - float(event.get("time", now)), 0.0),
			String(event.get("type", "")).to_upper(),
			float(event.get("strength", 0.0)),
			_vec(event.get("position", Vector3.ZERO)),
			_escape(String(event.get("source_name", ""))),
		])
	lines.append("")
	var stimuli: Array = snapshot.get("stimuli", [])
	lines.append("[b]RECENT STIMULI[/b]  (%d)" % stimuli.size())
	var stimulus_start := maxi(stimuli.size() - MAX_STIMULUS_ROWS, 0)
	if stimuli.is_empty():
		lines.append("  (none)")
	for i in range(stimuli.size() - 1, stimulus_start - 1, -1):
		var stimulus: Dictionary = stimuli[i]
		lines.append("  %5.1fs  %-5s  str %.2f  dist %.1fm  %s" % [
			maxf(now - float(stimulus.get("time", now)), 0.0),
			String(stimulus.get("type", "")).to_upper(),
			float(stimulus.get("strength", 0.0)),
			float(stimulus.get("distance", 0.0)),
			_escape(String(stimulus.get("source_name", ""))),
		])
	lines.append("")
	var novelty: Array = snapshot.get("novelty", [])
	lines.append("[b]NOVELTY[/b]  (%d)" % novelty.size())
	if novelty.is_empty():
		lines.append("  (none)")
	for i in range(mini(novelty.size(), MAX_NOVELTY_ROWS)):
		var record: Dictionary = novelty[i]
		lines.append("  %-22s %.2f / %.2f  dist %.1fm  age %.1fs" % [
			_escape(String(record.get("label", record.get("key", "")))),
			float(record.get("current", 0.0)),
			float(record.get("preset", 0.0)),
			float(record.get("distance", 0.0)),
			float(record.get("age", 0.0)),
		])
	lines.append("")
	lines.append("[b]MOVEMENT[/b]")
	lines.append("pos %s   target %s   moving %s" % [
		_vec(snapshot.get("position", Vector3.ZERO)),
		_vec(snapshot.get("target", Vector3.ZERO)),
		"yes" if bool(snapshot.get("moving", false)) else "no",
	])
	lines.append("vel %s   spawn %s" % [
		_vec(snapshot.get("velocity", Vector3.ZERO)),
		_vec(snapshot.get("spawn", Vector3.ZERO)),
	])
	lines.append("decision timer: %.2fs" % float(snapshot.get("decision_timer", 0.0)))
	var state: Dictionary = snapshot.get("behavior_state", {})
	if not state.is_empty():
		lines.append("state: %s" % _escape(JSON.stringify(state, "", false)))
	return "\n".join(lines)

func _vec(value: Vector3) -> String:
	return "(%.2f, %.2f, %.2f)" % [value.x, value.y, value.z]

func _escape(text: String) -> String:
	return text.replace("[", "[lb]")

## Build the right-side panel in code; it is simple enough that a dedicated scene
## would add more file overhead than it saves.
func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	_panel.offset_left = -panel_width - screen_margin
	_panel.offset_right = -screen_margin
	_panel.offset_top = screen_margin
	_panel.offset_bottom = -screen_margin
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.03, 0.05, 0.84)
	style.border_color = Color(0.35, 0.75, 1.0, 0.8)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	_panel.add_child(margin)
	_text = RichTextLabel.new()
	_text.name = "Text"
	_text.bbcode_enabled = true
	_text.fit_content = false
	_text.scroll_active = true
	_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.add_theme_font_size_override("normal_font_size", 13)
	_text.add_theme_font_size_override("bold_font_size", 14)
	_text.add_theme_font_size_override("mono_font_size", 13)
	_text.add_theme_color_override("default_color", Color(0.88, 0.93, 1.0, 1.0))
	margin.add_child(_text)
	_panel.visible = false
	_text.text = "AI DEBUG TOOL"
