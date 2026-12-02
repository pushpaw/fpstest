extends CanvasLayer
## Small top-left debug readout: FPS, frame time, and the player's velocity in
## both world space and the player's own local space.

@export var player_path: NodePath = ^"../Player"
@export var enabled: bool = true

@onready var label: Label = $VelocityLabel
@onready var player: CharacterBody3D = get_node_or_null(player_path)

func _ready() -> void:
	add_to_group("gameplay_ui")
	visible = enabled
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 4)
	Localization.language_changed.connect(_on_language_changed)

func _process(_delta: float) -> void:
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
