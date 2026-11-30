extends Control
## Draws the little interaction circle in the middle of the screen and labels
## whatever the player's interactor is currently looking at.

@export var interactor_path: NodePath = ^"../../Player/Interactor"
@export var camera_path: NodePath = ^"../../Player/Camera"
@export var line_color: Color = Color(1.0, 1.0, 1.0, 0.8)
@export var line_width: float = 2.0
@export var label_gap: float = 10.0
@export var label_font_size: int = 16
@export var label_line_height: float = 20.0

@onready var interactor: Node = get_node_or_null(interactor_path)
@onready var camera: Camera3D = get_node_or_null(camera_path) as Camera3D

var _radius: float = 0.0
var _name_label: Label
var _distance_label: Label

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_name_label = _create_label()
	_distance_label = _create_label()
	add_child(_name_label)
	add_child(_distance_label)
	resized.connect(_update_geometry)
	_update_geometry()

func _process(_delta: float) -> void:
	_update_geometry()

func _create_label() -> Label:
	var label := Label.new()
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", label_font_size)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 3)
	label.visible = false
	return label

func _update_geometry() -> void:
	var angle := _get_angle_degrees()
	var fov := camera.fov if camera != null else 75.0
	var half_fov := deg_to_rad(fov * 0.5)
	var radius := 0.0
	# Project the interactor's 3D cone angle into a 2D pixel radius so the
	# circle matches what the player can actually aim at.
	if size.y > 0.0 and half_fov > 0.0:
		radius = tan(deg_to_rad(angle)) / tan(half_fov) * size.y * 0.5
	radius = maxf(radius, 0.0)
	if not is_equal_approx(radius, _radius):
		_radius = radius
		queue_redraw()
	_update_labels()

func _update_labels() -> void:
	var target := _get_focused_target()
	if target == null:
		_name_label.visible = false
		_distance_label.visible = false
		return
	_name_label.visible = true
	_distance_label.visible = true
	_name_label.text = _get_target_name(target)
	_distance_label.text = "%.2f m" % float(interactor.call("get_focused_interaction_distance"))
	var center := size * 0.5
	var top := center.y + _radius + label_gap
	_name_label.position = Vector2(0.0, top)
	_name_label.size = Vector2(size.x, label_line_height)
	_distance_label.position = Vector2(0.0, top + label_line_height)
	_distance_label.size = Vector2(size.x, label_line_height)

func _get_focused_target() -> Node3D:
	if interactor == null:
		return null
	return interactor.call("get_focused_interaction_target") as Node3D

func _get_target_name(target: Node3D) -> String:
	if target.has_method("get_interactable_name"):
		return target.call("get_interactable_name")
	return target.name

func _get_angle_degrees() -> float:
	if interactor == null:
		return 0.0
	return float(interactor.get("max_interaction_angle_degrees"))

func _draw() -> void:
	var center := size * 0.5
	draw_arc(center, _radius, 0.0, TAU, 64, line_color, line_width, true)
	draw_circle(center, maxf(line_width, 2.0), line_color)
