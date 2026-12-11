extends Node3D
## Bow viewmodel animation. Nocking (0..1) brings the arrow into place
## on the string and can reverse; drawing (0..1) pulls the nocked arrow
## and string back while flexing the limbs. Driven by PlayerInteractor.

const UPPER_BASE := 0.35
const LOWER_BASE := -0.35
const FLEX := 0.3
const ARROW_BASE_Z := 0.16
const ARROW_PULL := 0.22
const STRING_BASE_Z := 0.19
const STRING_PULL := 0.11

var _nock_amount: float = 0.0
var _draw_amount: float = 0.0
var _arrow_pivot: Node3D
var _upper_limb: Node3D
var _lower_limb: Node3D
var _string_mesh: MeshInstance3D


func _ready() -> void:
	add_to_group("bow_viewmodels")
	_arrow_pivot = get_node_or_null("ArrowPivot") as Node3D
	_upper_limb = get_node_or_null("UpperLimbPivot") as Node3D
	_lower_limb = get_node_or_null("LowerLimbPivot") as Node3D
	_string_mesh = get_node_or_null("String") as MeshInstance3D
	set_nock_amount(0.0)
	set_draw_amount(0.0)


func set_nock_amount(value: float) -> void:
	_nock_amount = clampf(value, 0.0, 1.0)
	_apply_visuals()


func set_draw_amount(value: float) -> void:
	_draw_amount = clampf(value, 0.0, 1.0)
	_apply_visuals()


func _apply_visuals() -> void:
	var nock_pose := _nock_amount * _nock_amount * (3.0 - 2.0 * _nock_amount)
	if _arrow_pivot != null:
		_arrow_pivot.visible = _nock_amount > 0.002
		_arrow_pivot.position = Vector3(
			lerpf(0.1, 0.0, nock_pose),
			lerpf(-0.22, 0.0, nock_pose),
			ARROW_BASE_Z + _draw_amount * ARROW_PULL + lerpf(-0.05, 0.0, nock_pose)
		)
		_arrow_pivot.rotation = Vector3(
			lerpf(-0.45, 0.0, nock_pose),
			0.0,
			lerpf(0.25, 0.0, nock_pose)
		)
	if _upper_limb != null:
		_upper_limb.rotation.x = UPPER_BASE + _draw_amount * FLEX
	if _lower_limb != null:
		_lower_limb.rotation.x = LOWER_BASE - _draw_amount * FLEX
	if _string_mesh != null:
		_string_mesh.position.z = STRING_BASE_Z + _draw_amount * STRING_PULL
