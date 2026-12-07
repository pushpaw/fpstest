extends CanvasLayer
## Small top-left debug readout: FPS, frame time, and the player's velocity in
## both world space and the player's own local space.

const LIGHT_DECAY_SECONDS := 0.08
const SOUND_DECAY_SECONDS := 1.5
const SOUND_REFERENCE_DB := 100.0

@export var player_path: NodePath = ^"../Player"
@export var enabled: bool = true

@onready var label: Label = $VelocityLabel
@onready var player: CharacterBody3D = get_node_or_null(player_path)

var _light_fill: ColorRect
var _sound_fill: ColorRect
var _light_value: float = 0.0
var _sound_value: float = 0.0

func _ready() -> void:
	add_to_group("gameplay_ui")
	visible = enabled
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 4)
	_build_meters()
	SoundManager.sound_emitted.connect(_on_sound_emitted)
	Localization.language_changed.connect(_on_language_changed)

func _process(_delta: float) -> void:
	_update_meters(_delta)
	_refresh_label()

func _on_language_changed(_locale: String) -> void:
	_refresh_label()

func _refresh_label() -> void:
	if not visible or player == null:
		return
	var fps := Engine.get_frames_per_second()
	var frame_ms := 1000.0 / maxf(float(fps), 1.0)
	var world_velocity := player.velocity
	# Local velocity is handy when you want to know whether W actually means
	# "forward" in the player's current facing.
	var local_velocity := player.global_transform.basis.inverse() * world_velocity
	var fps_line := Localization.t("ui.debug.fps", "FPS: %d   Frame: %.1f ms") % [fps, frame_ms]
	var world_line := Localization.t("ui.debug.world_velocity", "Player World Velocity (m/s)  X %.2f   Y %.2f   Z %.2f") % [world_velocity.x, world_velocity.y, world_velocity.z]
	var local_line := Localization.t("ui.debug.local_velocity", "Player Velocity (m/s)  X %.2f   Y %.2f   Z %.2f") % [local_velocity.x, local_velocity.y, local_velocity.z]
	label.text = "%s\n%s\n%s" % [fps_line, world_line, local_line]

func toggle() -> void:
	enabled = not enabled
	visible = enabled

func _build_meters() -> void:
	var light_track := _make_meter_track("LightMeterTrack", true)
	_light_fill = _make_meter_fill(light_track, Color(1.0, 0.9, 0.55, 0.9))
	var sound_track := _make_meter_track("SoundMeterTrack", false)
	_sound_fill = _make_meter_fill(sound_track, Color(0.3, 0.9, 0.35, 0.9))

func _make_meter_track(track_name: String, left_side: bool) -> ColorRect:
	var track := ColorRect.new()
	track.name = track_name
	track.color = Color(0.0, 0.0, 0.0, 0.35)
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if left_side:
		track.set_anchors_preset(Control.PRESET_LEFT_WIDE)
		track.offset_left = 8.0
		track.offset_right = 20.0
	else:
		track.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
		track.offset_left = -20.0
		track.offset_right = -8.0
	track.offset_top = 64.0
	track.offset_bottom = -64.0
	add_child(track)
	return track

func _make_meter_fill(track: ColorRect, color: Color) -> ColorRect:
	var fill := ColorRect.new()
	fill.name = "Fill"
	fill.color = color
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.anchor_left = 0.0
	fill.anchor_top = 1.0
	fill.anchor_right = 1.0
	fill.anchor_bottom = 1.0
	fill.offset_left = 0.0
	fill.offset_right = 0.0
	fill.offset_top = 0.0
	fill.offset_bottom = 0.0
	track.add_child(fill)
	return fill

func _update_meters(delta: float) -> void:
	var light_target := 0.0
	if player != null and is_instance_valid(player):
		light_target = clampf(Illumination.get_visibility_factor(player), 0.0, 1.0)
	if light_target >= _light_value:
		_light_value = light_target
	else:
		_light_value = move_toward(_light_value, light_target, delta / LIGHT_DECAY_SECONDS)
	_sound_value = move_toward(_sound_value, 0.0, delta / SOUND_DECAY_SECONDS)
	_apply_meter(_light_fill, _light_value)
	_apply_meter(_sound_fill, _sound_value)
	if _sound_fill != null:
		_sound_fill.color = _sound_color(_sound_value)

func _apply_meter(fill: ColorRect, value: float) -> void:
	if fill == null or fill.get_parent() == null:
		return
	var track := fill.get_parent() as Control
	if track == null:
		return
	fill.offset_top = -track.size.y * clampf(value, 0.0, 1.0)

func _sound_color(value: float) -> Color:
	if value >= 0.85:
		return Color(0.95, 0.25, 0.2, 0.9)
	elif value >= 0.6:
		return Color(0.95, 0.8, 0.25, 0.9)
	return Color(0.3, 0.9, 0.35, 0.9)

func _on_sound_emitted(event: SoundEvent) -> void:
	if event == null or player == null or not is_instance_valid(player):
		return
	if event.source_id != player.get_instance_id():
		return
	var pct := clampf(event.loudness_db / SOUND_REFERENCE_DB, 0.0, 1.0)
	_sound_value = maxf(_sound_value, pct)
