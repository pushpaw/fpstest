extends Node
## Scroll-wheel time of day. We rotate the sun around a chosen axis instead of
## rebuilding a full sky setup; it is cheap and gives a nice moving shadow.

@export var sun_path: NodePath = ^"../Sun"
@export_range(0.0, 1.0, 0.001) var time_of_day: float = 0.25
@export var orbit_axis: Vector3 = Vector3(1.0, 0.0, 0.35)
@export_range(0.001, 0.25, 0.001) var scroll_step: float = 0.02

@onready var sun: DirectionalLight3D = get_node_or_null(sun_path) as DirectionalLight3D

func _ready() -> void:
	_apply_time_of_day()

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mouse_event := event as InputEventMouseButton
	# Only drive time while the mouse is captured; otherwise UI scrolling wins.
	if not mouse_event.pressed or Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		return
	if mouse_event.button_index == MOUSE_BUTTON_WHEEL_UP:
		_set_time(time_of_day + scroll_step)
	elif mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_set_time(time_of_day - scroll_step)
	else:
		return
	get_viewport().set_input_as_handled()

func _set_time(value: float) -> void:
	# fposmod keeps the value wrapped into 0..1 as we scroll past midnight.
	time_of_day = fposmod(value, 1.0)
	_apply_time_of_day()

func _apply_time_of_day() -> void:
	if sun == null:
		return
	var axis := orbit_axis.normalized()
	if axis.is_zero_approx():
		axis = Vector3.RIGHT
	# Map 0..1 onto a full turn. The -PI offset puts 0.25 in the morning.
	var angle := time_of_day * TAU - PI
	sun.basis = Basis(axis, angle)
