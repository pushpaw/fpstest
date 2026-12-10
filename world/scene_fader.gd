class_name SceneFader
extends CanvasLayer
## Black fade overlay placed in each map scene. On door teleports the old
## scene fades out, the scene changes, and the new scene's fader applies any
## pending arrival spawn and fades back in. Pending spawn state is static so
## it survives the scene change without an autoload.

const FADE_OUT_SECONDS := 0.48
const FADE_IN_SECONDS := 0.68
const FADE_IN_DELAY_SECONDS := 0.2

const _SHADER_CODE := """
shader_type canvas_item;
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform float burn : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec3 base = clamp(texture(screen_texture, SCREEN_UV).rgb, 0.0, 1.0);
	vec3 blend_col = vec3(1.0 - burn);
	COLOR = vec4(clamp(base + blend_col - 1.0, 0.0, 1.0), 1.0);
}
"""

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
var _backing: ColorRect
var _material: ShaderMaterial
var _tween: Tween


func _ready() -> void:
	add_to_group("scene_fader")
	layer = 1000
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rect = ColorRect.new()
	_rect.name = "FadeRect"
	_rect.color = Color(0.0, 0.0, 0.0, 0.0)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backing = ColorRect.new()
	_backing.name = "FadeBacking"
	_backing.color = Color(0.0, 0.0, 0.0, 1.0 if _has_pending_spawn else 0.0)
	_backing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backing.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_backing)
	var shader := Shader.new()
	shader.code = _SHADER_CODE
	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.set_shader_parameter("burn", 1.0 if _has_pending_spawn else 0.0)
	_rect.material = _material
	_rect.visible = true
	add_child(_rect)
	if _has_pending_spawn:
		_apply_pending_spawn_deferred()


func _process(_delta: float) -> void:
	if _backing != null and _material != null:
		_backing.color.a = float(_material.get_shader_parameter("burn"))


func fade_out() -> void:
	_rect.visible = true
	if _tween != null and _tween.is_running():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(_material, "shader_parameter/burn", 1.0, FADE_OUT_SECONDS)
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
	await get_tree().create_timer(FADE_IN_DELAY_SECONDS).timeout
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
	_tween.tween_property(_material, "shader_parameter/burn", 0.0, FADE_IN_SECONDS)
