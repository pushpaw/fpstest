extends CanvasLayer
## Bottom-center ammo readout. Polls the player's WeaponComponent so it can stay
## simple and never needs to know about inventory/equipment internals.

var _label: Label

func _ready() -> void:
	add_to_group("gameplay_ui")
	layer = 75
	process_mode = Node.PROCESS_MODE_ALWAYS
	_label = Label.new()
	_label.name = "WeaponLabel"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_label.offset_left = -180.0
	_label.offset_right = 180.0
	_label.offset_top = -96.0
	_label.offset_bottom = -24.0
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_label.add_theme_font_size_override("font_size", 18)
	_label.add_theme_color_override("font_color", Color.WHITE)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 4)
	add_child(_label)

func _process(_delta: float) -> void:
	var player := get_tree().get_first_node_in_group("player")
	var weapon := player.get_node_or_null("Weapon") as WeaponComponent if player != null else null
	if weapon == null:
		_label.visible = false
		return
	var text := weapon.get_hud_text()
	_label.visible = not text.is_empty()
	if _label.visible:
		_label.text = text
