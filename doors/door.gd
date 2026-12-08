class_name Door
extends Node3D
## A collidable door that can swing around a hinge or slide to a target marker.
## Interactions are added at runtime so their availability can follow the door's
## current locked/open state and the player's inventory.

enum DoorType { HINGED, SLIDING }

const LOCKED_BARK := preload("res://bark/locked_bark.tres")

@export var door_type: DoorType = DoorType.HINGED
@export var panel_path: NodePath = ^"Panel"
@export var hinge_path: NodePath = ^"Hinge"
@export var slide_target_path: NodePath = ^"SlideTarget"
@export_range(1.0, 180.0, 0.1) var open_angle_degrees: float = 90.0
@export_range(0.05, 10.0, 0.01) var open_duration: float = 0.8
@export var key_id: StringName = &""
@export var starts_locked: bool = false
@export_range(0.1, 10.0, 0.1) var pick_lock_time: float = 1.5
@export var display_name_key: StringName = &"interaction.door.name"
## Optional override for the "*Locked*" bark line.
@export var locked_bark: BarkLine
## When set, toggling the door teleports through it instead of opening:
## fade to black, switch to teleport_scene_path, and spawn at the
## TeleportArrival matching teleport_arrival_id in the new scene.
@export var teleport_scene_path: String = ""
@export var teleport_arrival_id: StringName = &""

@onready var panel: AnimatableBody3D = get_node_or_null(panel_path) as AnimatableBody3D
@onready var hinge: Node3D = get_node_or_null(hinge_path) as Node3D
@onready var slide_target: Node3D = get_node_or_null(slide_target_path) as Node3D
@onready var _knob_front: Node3D = get_node_or_null(^"Panel/DoorknobFront") as Node3D
@onready var _knob_back: Node3D = get_node_or_null(^"Panel/DoorknobBack") as Node3D

var is_locked: bool = false
var _picking: bool = false
var _open_target: bool = false
var _moving: bool = false
var _progress: float = 0.0
var _closed_transform: Transform3D
var _open_transform: Transform3D
var _hinge_pivot: Vector3
var _pick_timer: Timer
var _teleporting: bool = false

func _ready() -> void:
	add_to_group("doors")
	is_locked = starts_locked
	_setup_motion()
	_setup_interactions()

func get_interactable_name() -> String:
	return Localization.t(display_name_key, "Door")

func is_open() -> bool:
	return _progress >= 0.999

func is_fully_closed() -> bool:
	return _progress <= 0.001 and not _open_target

func can_toggle() -> bool:
	return not is_locked and not _picking

func toggle_open() -> bool:
	if is_locked:
		_show_locked_feedback()
		return false
	if _picking:
		return false
	if not teleport_scene_path.is_empty():
		return _enter_teleport()
	_open_target = _target_progress() < 0.5
	_moving = true
	return true

func lock() -> bool:
	if is_locked or not is_fully_closed():
		return false
	is_locked = true
	return true

func unlock() -> bool:
	if not is_locked:
		return false
	is_locked = false
	return true

func can_lock(inventory: Inventory) -> bool:
	return key_id != &"" and not is_locked and is_fully_closed() and has_key(inventory)

func can_unlock(inventory: Inventory) -> bool:
	return key_id != &"" and is_locked and has_key(inventory)

func can_pick_lock() -> bool:
	return is_locked and not _picking

func pick_lock() -> bool:
	if not can_pick_lock():
		return false
	_picking = true
	_pick_timer = Timer.new()
	_pick_timer.one_shot = true
	_pick_timer.wait_time = pick_lock_time
	add_child(_pick_timer)
	_pick_timer.timeout.connect(_finish_pick_lock)
	_pick_timer.start()
	return true

func _show_locked_feedback() -> void:
	BarkManager.emit_bark(self, locked_bark if locked_bark != null else LOCKED_BARK)

func get_bark_anchor() -> Vector3:
	var camera := get_viewport().get_camera_3d()
	var best: Node3D
	var best_distance := INF
	for path in [^"Panel/DoorknobFront", ^"Panel/DoorknobBack"]:
		var knob := get_node_or_null(path) as Node3D
		if knob == null:
			continue
		if camera == null:
			best = knob
			break
		var distance := camera.global_position.distance_squared_to(knob.global_position)
		if distance < best_distance:
			best_distance = distance
			best = knob
	if best != null:
		return best.global_position + Vector3.UP * 0.22
	if panel != null:
		return panel.global_position + Vector3.UP * 0.5
	return global_position + Vector3.UP

func use_item(item: ItemInstance, _actor: Node3D) -> bool:
	if item == null or item.definition == null:
		return false
	var is_matching_key := key_id != &"" and item.definition.key_id == key_id
	var is_lockpick := item.definition.has_tag(&"lockpick")
	if not is_matching_key and not is_lockpick:
		if is_locked:
			_show_locked_feedback()
		return false
	if is_locked:
		return unlock()
	if not is_fully_closed():
		return false
	return lock()

func has_key(inventory: Inventory) -> bool:
	if key_id == &"" or inventory == null:
		return false
	for item in inventory.items:
		if item != null and item.definition != null and item.definition.key_id == key_id:
			return true
	return false

func _physics_process(delta: float) -> void:
	if not _moving or panel == null:
		return
	var target := 1.0 if _open_target else 0.0
	_progress = move_toward(_progress, target, delta / maxf(open_duration, 0.01))
	_apply_panel_transform()
	if is_equal_approx(_progress, target):
		_moving = false

func _apply_panel_transform() -> void:
	if panel == null:
		return
	var eased := _progress * _progress * (3.0 - 2.0 * _progress)
	if door_type == DoorType.SLIDING:
		panel.global_transform = _closed_transform.interpolate_with(_open_transform, eased)
	else:
		var angle := deg_to_rad(open_angle_degrees) * eased
		var about_hinge := (
			Transform3D(Basis.IDENTITY, _hinge_pivot)
			* Transform3D(Basis(Vector3.UP, angle), Vector3.ZERO)
			* Transform3D(Basis.IDENTITY, -_hinge_pivot)
		)
		panel.global_transform = about_hinge * _closed_transform
	var knob_angle := -1.2 * eased
	if _knob_front != null:
		_knob_front.rotation.z = knob_angle
	if _knob_back != null:
		_knob_back.rotation.z = knob_angle

func apply_saved_state(saved_locked: bool, saved_progress: float, saved_open_target: bool) -> void:
	is_locked = saved_locked
	_progress = clampf(saved_progress, 0.0, 1.0)
	_open_target = saved_open_target
	_moving = false
	_picking = false
	if _pick_timer != null and is_instance_valid(_pick_timer):
		_pick_timer.queue_free()
		_pick_timer = null
	_apply_panel_transform()

func _target_progress() -> float:
	return 1.0 if _open_target else 0.0

func _setup_motion() -> void:
	if panel == null:
		return
	_closed_transform = panel.global_transform
	if door_type == DoorType.SLIDING:
		if slide_target != null:
			_open_transform = Transform3D(_closed_transform.basis, slide_target.global_position)
		else:
			_open_transform = _closed_transform
		return
	_hinge_pivot = hinge.global_position if hinge != null else global_position
	var rotate := Basis(Vector3.UP, deg_to_rad(open_angle_degrees))
	var about_pivot := Transform3D(Basis.IDENTITY, _hinge_pivot) * Transform3D(rotate, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -_hinge_pivot)
	_open_transform = about_pivot * _closed_transform

func _setup_interactions() -> void:
	var component := InteractionComponent.new()
	component.name = "Interaction"
	add_child(component)
	component.interactions = [
		_make_action(DoorInteraction.Action.TOGGLE, "Enter" if not teleport_scene_path.is_empty() else "Open/Close", &"interaction.door.toggle"),
		_make_action(DoorInteraction.Action.LOCK, "Lock", &"interaction.door.lock"),
		_make_action(DoorInteraction.Action.UNLOCK, "Unlock", &"interaction.door.unlock"),
		_make_action(DoorInteraction.Action.PICK_LOCK, "Pick Lock", &"interaction.door.pick_lock"),
	]

func _make_action(action: DoorInteraction.Action, fallback: String, key: StringName) -> DoorInteraction:
	var result := DoorInteraction.new()
	result.action = action
	result.display_name = fallback
	result.display_name_key = key
	result.interaction_id = StringName("door_%d" % action)
	return result

func _finish_pick_lock() -> void:
	if not is_instance_valid(self):
		return
	_picking = false
	is_locked = false
	if _pick_timer != null:
		_pick_timer.queue_free()
		_pick_timer = null

func _set_teleport_open(value: float) -> void:
	_progress = value
	_apply_panel_transform()

func _enter_teleport() -> bool:
	if _teleporting:
		return true
	_teleporting = true
	_perform_teleport()
	return true

func _perform_teleport() -> void:
	var save_manager := get_node_or_null("/root/SaveManager")
	var scene := get_tree().current_scene
	if save_manager != null and scene != null and not scene.scene_file_path.is_empty():
		var data: Variant = save_manager.call("_collect_save_data", "")
		if data is Dictionary and not (data as Dictionary).is_empty():
			SceneFader.set_scene_snapshot(scene.scene_file_path, data)
	var player := get_tree().get_first_node_in_group("player")
	if player != null and save_manager != null:
		var record: Variant = save_manager.call("_collect_player", get_tree().current_scene, player, {}, {})
		if record is Dictionary and not (record as Dictionary).is_empty():
			SceneFader.set_pending_player_record(record)
	SceneFader.set_pending_spawn(teleport_arrival_id)
	var door_tween := create_tween()
	door_tween.tween_method(_set_teleport_open, _progress, maxf(_progress, 0.1), SceneFader.FADE_OUT_SECONDS)
	var fader := get_tree().get_first_node_in_group("scene_fader") as SceneFader
	if fader != null:
		await fader.fade_out()
	get_tree().change_scene_to_file(teleport_scene_path)
