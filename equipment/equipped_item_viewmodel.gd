class_name EquippedItemViewmodel
extends Node3D
## Visual holder for whatever is currently in the player's hand. It can show a
## real viewmodel scene or a simple colored placeholder cube.

const PLACEHOLDER_ROUGHNESS := 0.4
const RECOIL_RECOVERY := 9.0

@onready var visual: Node3D = $Visual
@onready var placeholder: MeshInstance3D = $Visual/Placeholder

var _model_instance: Node3D
var _recoil: float = 0.0

func _ready() -> void:
	clear()

func _process(delta: float) -> void:
	if visual == null:
		return
	_recoil = move_toward(_recoil, 0.0, RECOIL_RECOVERY * delta)
	visual.position = Vector3(0.0, 0.0, _recoil * 0.08)
	visual.rotation.x = -_recoil * 0.12

## Play a named clip baked into the current viewmodel scene. If that model has
## no such clip (or no AnimationPlayer), fall back to the old procedural kick.
func play_weapon_animation(animation: StringName, fallback_strength: float = 1.0) -> void:
	var animation_player := _get_animation_player()
	if animation_player != null and animation_player.has_animation(animation):
		animation_player.stop()
		animation_player.play(animation)
		return
	play_recoil(fallback_strength)

## A simple procedural kick. Real animations can replace this later.
func play_recoil(strength: float = 1.0) -> void:
	_recoil = maxf(_recoil, clampf(strength, 0.0, 2.0))

func _get_animation_player() -> AnimationPlayer:
	if _model_instance == null or not is_instance_valid(_model_instance):
		return null
	return _model_instance.get_node_or_null("AnimationPlayer") as AnimationPlayer

func clear() -> void:
	_free_model()
	_reset_offsets()
	if placeholder != null:
		placeholder.visible = false
	if visual != null:
		visual.visible = false

func show_placeholder(color: Color) -> void:
	_free_model()
	_reset_offsets()
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = PLACEHOLDER_ROUGHNESS
	placeholder.material_override = material
	placeholder.visible = true
	visual.visible = true

func show_model(scene: PackedScene) -> void:
	_free_model()
	_reset_offsets()
	if scene == null:
		show_placeholder(Color.WHITE)
		return
	var instance := scene.instantiate() as Node3D
	if instance == null:
		show_placeholder(Color.WHITE)
		return
	_model_instance = instance
	visual.add_child(_model_instance)
	placeholder.visible = false
	visual.visible = true

func _reset_offsets() -> void:
	_recoil = 0.0
	if visual != null:
		visual.position = Vector3.ZERO
		visual.rotation = Vector3.ZERO

func _free_model() -> void:
	# queue_free is enough here; we only keep one viewmodel at a time.
	if _model_instance != null and is_instance_valid(_model_instance):
		_model_instance.queue_free()
	_model_instance = null
