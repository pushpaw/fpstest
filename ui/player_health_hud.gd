extends CanvasLayer
## Minimal bottom-left player health readout. Polls the player group so it stays
## independent of how the player scene is assembled.

const BAR_WIDTH := 240.0
const BAR_HEIGHT := 22.0
const MARGIN := 24.0

var _bar: ProgressBar
var _label: Label
var _fill: StyleBoxFlat

func _ready() -> void:
	add_to_group("gameplay_ui")
	layer = 75
	process_mode = Node.PROCESS_MODE_ALWAYS
	_bar = ProgressBar.new()
	_bar.name = "HealthBar"
	_bar.show_percentage = false
	_bar.min_value = 0.0
	_bar.max_value = 100.0
	_bar.value = 100.0
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_bar.offset_left = MARGIN
	_bar.offset_top = -(MARGIN + BAR_HEIGHT)
	_bar.offset_right = MARGIN + BAR_WIDTH
	_bar.offset_bottom = -MARGIN
	var background := StyleBoxFlat.new()
	background.bg_color = Color(0.05, 0.05, 0.06, 0.75)
	background.border_width_left = 1
	background.border_width_top = 1
	background.border_width_right = 1
	background.border_width_bottom = 1
	background.border_color = Color(0.0, 0.0, 0.0, 0.8)
	background.set_corner_radius_all(3)
	_bar.add_theme_stylebox_override("background", background)
	_fill = StyleBoxFlat.new()
	_fill.bg_color = Color(0.35, 0.75, 0.35, 0.95)
	_fill.set_corner_radius_all(3)
	_bar.add_theme_stylebox_override("fill", _fill)
	add_child(_bar)
	_label = Label.new()
	_label.name = "HealthLabel"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", Color.WHITE)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 3)
	_bar.add_child(_label)
	_bar.visible = false

func _process(_delta: float) -> void:
	var player := get_tree().get_first_node_in_group("player")
	if player == null or not player.has_method("get_health"):
		if _bar != null:
			_bar.visible = false
		return
	var health: float = float(player.call("get_health"))
	var max_health: float = maxf(float(player.call("get_max_health")), 1.0)
	var alive: bool = not player.has_method("is_alive") or bool(player.call("is_alive"))
	_bar.visible = true
	_bar.max_value = max_health
	_bar.value = clampf(health, 0.0, max_health)
	var ratio := clampf(health / max_health, 0.0, 1.0)
	if ratio > 0.5:
		_fill.bg_color = Color(0.35, 0.75, 0.35, 0.95)
	elif ratio > 0.25:
		_fill.bg_color = Color(0.9, 0.75, 0.25, 0.95)
	else:
		_fill.bg_color = Color(0.85, 0.25, 0.25, 0.95)
	_label.text = Localization.t(&"hud.player_dead", "DEAD") if not alive else "%s %d / %d" % [
		Localization.t(&"hud.player_health", "HP"),
		int(ceil(health)),
		int(max_health),
	]
