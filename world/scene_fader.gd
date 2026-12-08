class_name SceneFader
extends CanvasLayer
## Black fade overlay placed in each map scene. On door teleports the old
## scene fades out, the scene changes, and the new scene's fader applies any
## pending arrival spawn and fades back in. Pending spawn state is static so
## it survives the scene change without an autoload.

const FADE_OUT_SECONDS := 0.32
const FADE_IN_SECONDS := 0.45

static var _pending_arrival_id: StringName = &""
static var _has_pending_spawn: bool = false
static var _pending_player_record: Dictionary = {}
static var _scene_snapshots: Dictionary = {}


static func set_pending_spawn(arrival_id: StringName) -> void:
	_pending_arrival_id = arrival_id
	_has_pending_spawn = true


static func set_pending_player_record(record: Dictionary) -> void:
	_pending_player_record = record.duplicate(true)


static func set_scene_snapshot(scene_path: String, data: Dictionary) -> void:
	_scene_snapshots[scene_path] = data.duplicate(true)


static func clear_scene_snapshots() -> void:
	_scene_snapshots.clear()


static func clear_pending_spawn() -> void:
	_pending_arrival_id = &""
	_has_pending_spawn = false
	_pending_player_record = {}


static func has_pending_spawn() -> bool:
	return _has_pending_spawn


var _rect: ColorRect
var _tween: Tween


func _ready() -> void:
	add_to_group("scene_fader")
	layer = 200
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rect = ColorRect.new()
	_rect.name = "FadeRect"
	_rect.color = Color(0.0, 0.0, 0.0, 0.0)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_rect)
	if _has_pending_spawn:
		_rect.color.a = 1.0
		_apply_pending_spawn_deferred()


func fade_out() -> void:
	if _tween != null and _tween.is_running():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(_rect, "color:a", 1.0, FADE_OUT_SECONDS)
	await _tween.finished


func _apply_pending_spawn_deferred() -> void:
	for i in 3:
		await get_tree().process_frame
	var arrival_id := _pending_arrival_id
	var record := _pending_player_record
	clear_pending_spawn()
	var marker := _find_arrival(arrival_id)
	var player := get_tree().get_first_node_in_group("player") as Node3D
	var scene_path := ""
	var current := get_tree().current_scene
	if current != null:
		scene_path = current.scene_file_path
	var snapshot := _scene_snapshots.get(scene_path, {}) as Dictionary
	if not snapshot.is_empty():
		var save_manager := get_node_or_null("/root/SaveManager")
		var bark_manager := get_node_or_null("/root/BarkManager")
		if bark_manager != null and bark_manager.has_method("set_suppressed"):
			bark_manager.call("set_suppressed", true)
		if save_manager != null:
			save_manager.call("_apply_save_data", snapshot)
		if bark_manager != null and bark_manager.has_method("set_suppressed"):
			bark_manager.call("set_suppressed", false)
	if player != null and not record.is_empty():
		var save_manager := get_node_or_null("/root/SaveManager")
		if save_manager != null:
			save_manager.call("_apply_player", get_tree().current_scene, record, {}, {})
	if marker != null and player != null:
		player.global_position = marker.global_position
		player.global_rotation.y = marker.global_rotation.y
		var camera := player.get_node_or_null("Camera") as Camera3D
		if camera != null:
			camera.rotation.x = 0.0
		player.set("_pitch", 0.0)
		var body := player as CharacterBody3D
		if body != null:
			body.velocity = Vector3.ZERO
	_fade_in()


func _find_arrival(arrival_id: StringName) -> TeleportArrival:
	var fallback: TeleportArrival = null
	for node in get_tree().get_nodes_in_group("teleport_arrival"):
		var marker := node as TeleportArrival
		if marker == null:
			continue
		if fallback == null:
			fallback = marker
		if marker.arrival_id == arrival_id:
			return marker
	return fallback


func _fade_in() -> void:
	if _tween != null and _tween.is_running():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(_rect, "color:a", 0.0, FADE_IN_SECONDS)
