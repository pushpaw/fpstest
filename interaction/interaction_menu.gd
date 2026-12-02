extends CanvasLayer
## Small hold-E action picker. The player interactor owns selection; this node only
## displays the available actions.

var _panel: PanelContainer
var _label: Label

func _ready() -> void:
	add_to_group("gameplay_ui")
	layer = 85
	process_mode = Node.PROCESS_MODE_ALWAYS
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.offset_left = -220.0
	_panel.offset_right = 220.0
	_panel.offset_top = -110.0
	_panel.offset_bottom = 110.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.04, 0.06, 0.9)
	style.border_color = Color(0.6, 0.8, 1.0, 0.8)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_bottom", 14)
	_panel.add_child(margin)
	_label = Label.new()
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_label.add_theme_font_size_override("font_size", 18)
	_label.add_theme_color_override("font_color", Color.WHITE)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 3)
	margin.add_child(_label)
	_panel.visible = false

func open(actions: Array[Interaction], target_name: String) -> void:
	var lines: Array[String] = [target_name, ""]
	for i in actions.size():
		lines.append("%d. %s" % [i + 1, actions[i].get_display_name()])
	lines.append("")
	lines.append("Esc: cancel")
	_label.text = "\n".join(lines)
	_panel.visible = true

func close() -> void:
	_panel.visible = false

func is_open() -> bool:
	return _panel.visible
