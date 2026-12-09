extends CanvasLayer
## The blue-cube fluidics debug tool. While it is the deployed item, LMB
## toggles the volumetric smoke layer and RMB toggles the puff billboards.
## Deliberately much smaller than the AI debug tool: a short status panel
## with the two visibility switches plus a couple of sim stats.

const TOOL_TAG := &"fluidics_debug_tool"
const REFRESH_INTERVAL := 0.1

var _player: CharacterBody3D
var _camera: Camera3D
var _equipment: EquipmentComponent
var _panel: PanelContainer
var _text: RichTextLabel
var _refresh_timer: float = 0.0
var _volumetrics_on: bool = true
var _billboards_on: bool = true

func _ready() -> void:
	layer = 80
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("fluidics_debug_tool")
	_build_ui()


func _process(delta: float) -> void:
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = REFRESH_INTERVAL
	_update_panel()


func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	_resolve_player()
	if not _is_tool_active() or not _can_use_tool():
		return
	var mouse_event := event as InputEventMouseButton
	if mouse_event.button_index == MOUSE_BUTTON_LEFT:
		_set_volumetrics(not _volumetrics_on)
		get_viewport().set_input_as_handled()
	elif mouse_event.button_index == MOUSE_BUTTON_RIGHT:
		_set_billboards(not _billboards_on)
		get_viewport().set_input_as_handled()


func _set_volumetrics(on: bool) -> void:
	_volumetrics_on = on
	var box := get_node_or_null("/root/MediumField/VolumetricRenderer/VolumeBox") as Node3D
	if box != null:
		box.visible = on
	_refresh_timer = 0.0
	_update_panel()


func _set_billboards(on: bool) -> void:
	_billboards_on = on
	var puffs := get_node_or_null("/root/MediumField/PuffRenderer/Puffs") as Node3D
	if puffs != null:
		puffs.visible = on
	_refresh_timer = 0.0
	_update_panel()


func _update_panel() -> void:
	_resolve_player()
	if _player == null:
		_panel.visible = false
		return
	var active := _is_tool_active()
	_panel.visible = active
	if active:
		_text.text = _build_text()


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


func _is_tool_active() -> bool:
	if _equipment == null:
		return false
	var item := _equipment.get_deployed_item()
	return item != null and item.definition != null and item.definition.has_tag(TOOL_TAG)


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


func _build_text() -> String:
	var lines: Array[String] = []
	lines.append("[font_size=16][b]FLUIDICS DEBUG TOOL[/b][/font_size]")
	lines.append("[color=#8fd3ff]LMB: volumetrics    RMB: billboards[/color]")
	lines.append("")
	lines.append("Volumetrics: [b]%s[/b]" % ("ON" if _volumetrics_on else "OFF"))
	lines.append("Billboards:  [b]%s[/b]" % ("ON" if _billboards_on else "OFF"))
	var field := get_node_or_null("/root/MediumField")
	if field != null and field.has_method("get_debug_stats"):
		var stats := field.call("get_debug_stats") as Dictionary
		if stats != null:
			lines.append("")
			lines.append("Particles %d   chunks %d" % [int(stats.get("particles", 0)), int(stats.get("active_chunks", 0))])
	return "\n".join(lines)


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_panel.offset_left = 16.0
	_panel.offset_right = 296.0
	_panel.offset_top = 96.0
	_panel.offset_bottom = 300.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.03, 0.05, 0.84)
	style.border_color = Color(0.35, 0.75, 1.0, 0.8)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	_panel.add_child(margin)
	_text = RichTextLabel.new()
	_text.name = "Text"
	_text.bbcode_enabled = true
	_text.fit_content = false
	_text.scroll_active = false
	_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_text.add_theme_font_size_override("normal_font_size", 13)
	_text.add_theme_font_size_override("bold_font_size", 14)
	_text.add_theme_color_override("default_color", Color(0.88, 0.93, 1.0, 1.0))
	margin.add_child(_text)
	_panel.visible = false
	_text.text = "FLUIDICS DEBUG TOOL"
