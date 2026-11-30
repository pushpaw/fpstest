extends CanvasLayer
## Pause/options screen. We stop the tree, let the mouse free, and keep the menu
## in PROCESS_MODE_ALWAYS so it can still respond while everything else is frozen.

const LANGUAGE_NAMES: Array[String] = ["English", "日本語"]
const LANGUAGE_CODES: Array[String] = ["en", "ja"]

@export var camera_path: NodePath = ^"../Player/Camera"

@onready var root: Control = $Root
@onready var layout: VBoxContainer = $Root/Layout
@onready var paused_label: Label = $Root/Layout/PausedLabel
@onready var resume_button: Button = $Root/Layout/ResumeButton
@onready var save_load_button: Button = $Root/Layout/SaveLoadButton
@onready var options_button: Button = $Root/Layout/OptionsButton
@onready var quit_button: Button = $Root/Layout/QuitButton
@onready var options_layout: VBoxContainer = $Root/OptionsLayout
@onready var options_label: Label = $Root/OptionsLayout/OptionsLabel
@onready var settings_grid: GridContainer = $Root/OptionsLayout/SettingsGrid
@onready var vsync_label: Label = $Root/OptionsLayout/SettingsGrid/VSyncLabel
@onready var vsync_option: OptionButton = $Root/OptionsLayout/SettingsGrid/VSyncOption
@onready var window_mode_label: Label = $Root/OptionsLayout/SettingsGrid/WindowModeLabel
@onready var window_mode_option: OptionButton = $Root/OptionsLayout/SettingsGrid/WindowModeOption
@onready var resolution_label: Label = $Root/OptionsLayout/SettingsGrid/ResolutionLabel
@onready var resolution_option: OptionButton = $Root/OptionsLayout/SettingsGrid/ResolutionOption
@onready var options_buttons: HBoxContainer = $Root/OptionsLayout/OptionsButtons
@onready var back_button: Button = $Root/OptionsLayout/OptionsButtons/BackButton
@onready var apply_button: Button = $Root/OptionsLayout/OptionsButtons/ApplyButton
@onready var fov_label: Label = $Root/OptionsLayout/SettingsGrid/FOVLabel
@onready var fov_slider: HSlider = $Root/OptionsLayout/SettingsGrid/FOVRow/FOVSlider
@onready var fov_value_label: Label = $Root/OptionsLayout/SettingsGrid/FOVRow/FOVValueLabel
@onready var language_label: Label = $Root/OptionsLayout/SettingsGrid/LanguageLabel
@onready var language_option: OptionButton = $Root/OptionsLayout/SettingsGrid/LanguageOption
@onready var player_camera: Camera3D = get_node_or_null(camera_path) as Camera3D

var _resolutions: Array[Vector2i] = []

func _ready() -> void:
	# Menus keep running while the rest of the game is paused.
	process_mode = PROCESS_MODE_ALWAYS
	add_to_group("pause_menu")
	root.visible = false
	layout.visible = true
	options_layout.visible = false
	resume_button.pressed.connect(_on_resume_pressed)
	quit_button.pressed.connect(_on_quit_pressed)
	options_button.pressed.connect(_on_options_pressed)
	back_button.pressed.connect(_on_back_pressed)
	apply_button.pressed.connect(_on_apply_pressed)
	fov_slider.value_changed.connect(_on_fov_changed)
	window_mode_option.item_selected.connect(_on_window_mode_selected)
	language_option.item_selected.connect(_on_language_selected)
	Localization.language_changed.connect(_on_language_changed)
	# A bit of runtime styling keeps the UI legible over any scene.
	_style_label(paused_label, 40)
	_style_label(options_label, 40)
	for label in [vsync_label, window_mode_label, resolution_label, fov_label, language_label]:
		_style_label(label, 20)
	_style_label(fov_value_label, 18)
	for button in [resume_button, save_load_button, options_button, quit_button, back_button, apply_button]:
		button.add_theme_font_size_override("font_size", 20)
	for option in [vsync_option, window_mode_option, resolution_option, language_option]:
		option.add_theme_font_size_override("font_size", 18)
	layout.add_theme_constant_override("separation", 12)
	options_layout.add_theme_constant_override("separation", 16)
	settings_grid.add_theme_constant_override("h_separation", 20)
	settings_grid.add_theme_constant_override("v_separation", 12)
	options_buttons.add_theme_constant_override("separation", 16)
	_build_language_options()
	_build_graphics_options()
	_refresh_graphics_options()
	_refresh_text()

func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return
	# Esc belongs to dialogue and inventory first when they are open.
	var conversation_manager := get_node_or_null("/root/ConversationManager")
	if conversation_manager != null and conversation_manager.is_open():
		return
	var inventory_ui := get_tree().get_first_node_in_group("inventory_ui")
	if inventory_ui != null and inventory_ui.is_open():
		return
	var interaction_menu := get_node_or_null("/root/InteractionMenu")
	if interaction_menu != null and interaction_menu.is_open():
		return
	var container_ui := get_node_or_null("/root/ContainerUI")
	if container_ui != null and container_ui.is_open():
		return
	get_viewport().set_input_as_handled()
	if options_layout.visible:
		_back_to_pause()
	elif get_tree().paused:
		_resume()
	else:
		_open_menu()

func is_open() -> bool:
	return root.visible

func _open_menu() -> void:
	# Freeze gameplay and hand the mouse to the UI.
	get_tree().paused = true
	root.visible = true
	layout.visible = true
	options_layout.visible = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	resume_button.grab_focus()

func _resume() -> void:
	root.visible = false
	get_tree().paused = false
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

func _on_resume_pressed() -> void:
	_resume()

func _on_quit_pressed() -> void:
	get_tree().quit()

func _on_options_pressed() -> void:
	layout.visible = false
	options_layout.visible = true
	_refresh_graphics_options()
	vsync_option.grab_focus()

func _on_back_pressed() -> void:
	_back_to_pause()

func _back_to_pause() -> void:
	_refresh_graphics_options()
	options_layout.visible = false
	layout.visible = true
	options_button.grab_focus()

func _on_apply_pressed() -> void:
	_apply_graphics_options()

func _build_language_options() -> void:
	language_option.clear()
	for i in LANGUAGE_CODES.size():
		language_option.add_item(LANGUAGE_NAMES[i], i)

## Build the option lists once. Resolution candidates are de-duplicated and sorted
## so the dropdown is stable across window sizes.
func _build_graphics_options() -> void:
	fov_slider.min_value = 60.0
	fov_slider.max_value = 120.0
	fov_slider.step = 1.0
	vsync_option.clear()
	vsync_option.add_item(_vsync_text(DisplayServer.VSYNC_DISABLED), DisplayServer.VSYNC_DISABLED)
	vsync_option.add_item(_vsync_text(DisplayServer.VSYNC_ENABLED), DisplayServer.VSYNC_ENABLED)
	vsync_option.add_item(_vsync_text(DisplayServer.VSYNC_ADAPTIVE), DisplayServer.VSYNC_ADAPTIVE)
	vsync_option.add_item(_vsync_text(DisplayServer.VSYNC_MAILBOX), DisplayServer.VSYNC_MAILBOX)

	window_mode_option.clear()
	window_mode_option.add_item(_window_mode_text(DisplayServer.WINDOW_MODE_WINDOWED), DisplayServer.WINDOW_MODE_WINDOWED)
	window_mode_option.add_item(_window_mode_text(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN), DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
	window_mode_option.add_item(_window_mode_text(DisplayServer.WINDOW_MODE_FULLSCREEN), DisplayServer.WINDOW_MODE_FULLSCREEN)

	_resolutions.clear()
	var candidates: Array[Vector2i] = [
		Vector2i(1280, 720),
		Vector2i(1600, 900),
		Vector2i(1920, 1080),
		Vector2i(2560, 1440),
		Vector2i(3840, 2160),
		DisplayServer.window_get_size(),
		DisplayServer.screen_get_size(),
	]
	for size in candidates:
		if size.x > 0 and size.y > 0 and not _resolutions.has(size):
			_resolutions.append(size)
	_resolutions.sort_custom(_sort_resolution)
	resolution_option.clear()
	for size in _resolutions:
		resolution_option.add_item(_resolution_text(size))

## Push the current DisplayServer/language state back into the widgets.
func _refresh_graphics_options() -> void:
	if player_camera != null:
		fov_slider.set_value_no_signal(clampf(player_camera.fov, fov_slider.min_value, fov_slider.max_value))
		_update_fov_label(fov_slider.value)
	_select_id(vsync_option, DisplayServer.window_get_vsync_mode())
	var mode := DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
		_select_id(window_mode_option, mode)
	else:
		_select_id(window_mode_option, DisplayServer.WINDOW_MODE_WINDOWED)
	_update_resolution_enabled()
	var current_size := DisplayServer.window_get_size()
	var index := _resolutions.find(current_size)
	if index != -1:
		resolution_option.select(index)
	var language_index := LANGUAGE_CODES.find(Localization.language)
	if language_index != -1:
		language_option.select(language_index)

## Apply the chosen window/VSync/FOV settings right away. We only change
## resolution in windowed mode; fullscreen picks the desktop size.
func _apply_graphics_options() -> void:
	var mode := int(window_mode_option.get_selected_id())
	DisplayServer.window_set_mode(mode)
	if mode == DisplayServer.WINDOW_MODE_WINDOWED:
		var index := resolution_option.selected
		if index >= 0 and index < _resolutions.size():
			DisplayServer.window_set_size(_resolutions[index])
	DisplayServer.window_set_vsync_mode(vsync_option.get_selected_id())
	_on_fov_changed(fov_slider.value)
	_refresh_graphics_options()

func _on_fov_changed(value: float) -> void:
	if player_camera != null:
		player_camera.fov = value
	_update_fov_label(value)

func _update_fov_label(value: float) -> void:
	fov_value_label.text = "%d°" % roundi(value)

func _on_language_selected(index: int) -> void:
	if index >= 0 and index < LANGUAGE_CODES.size():
		Localization.set_language(LANGUAGE_CODES[index])

func _on_language_changed(_locale: String) -> void:
	_refresh_text()
	var language_index := LANGUAGE_CODES.find(Localization.language)
	if language_index != -1:
		language_option.select(language_index)

## Every visible label goes through Localization.t; the fallbacks keep the menu
## readable even before a locale JSON is loaded.
func _refresh_text() -> void:
	paused_label.text = Localization.t("ui.pause.title", "Paused")
	resume_button.text = Localization.t("ui.pause.resume", "Resume")
	save_load_button.text = Localization.t("ui.pause.save_load", "Save / Load")
	options_button.text = Localization.t("ui.pause.options", "Options")
	quit_button.text = Localization.t("ui.pause.quit", "Quit")
	options_label.text = Localization.t("ui.options.title", "Options")
	vsync_label.text = Localization.t("ui.options.vsync", "VSync")
	window_mode_label.text = Localization.t("ui.options.window_mode", "Window Mode")
	resolution_label.text = Localization.t("ui.options.resolution", "Resolution")
	fov_label.text = Localization.t("ui.options.field_of_view", "Field of View")
	language_label.text = Localization.t("ui.options.language", "Language")
	back_button.text = Localization.t("ui.options.back", "Back")
	apply_button.text = Localization.t("ui.options.apply", "Apply")
	_localize_option_items()

func _localize_option_items() -> void:
	for i in vsync_option.get_item_count():
		vsync_option.set_item_text(i, _vsync_text(vsync_option.get_item_id(i)))
	for i in window_mode_option.get_item_count():
		window_mode_option.set_item_text(i, _window_mode_text(window_mode_option.get_item_id(i)))
	for i in resolution_option.get_item_count():
		if i < _resolutions.size():
			resolution_option.set_item_text(i, _resolution_text(_resolutions[i]))

func _vsync_text(id: int) -> String:
	match id:
		DisplayServer.VSYNC_DISABLED:
			return Localization.t("ui.options.vsync.disabled", "Disabled")
		DisplayServer.VSYNC_ENABLED:
			return Localization.t("ui.options.vsync.enabled", "Enabled")
		DisplayServer.VSYNC_ADAPTIVE:
			return Localization.t("ui.options.vsync.adaptive", "Adaptive")
		DisplayServer.VSYNC_MAILBOX:
			return Localization.t("ui.options.vsync.mailbox", "Mailbox")
	return str(id)

func _window_mode_text(id: int) -> String:
	match id:
		DisplayServer.WINDOW_MODE_WINDOWED:
			return Localization.t("ui.options.window_mode.windowed", "Windowed")
		DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
			return Localization.t("ui.options.window_mode.fullscreen", "Fullscreen")
		DisplayServer.WINDOW_MODE_FULLSCREEN:
			return Localization.t("ui.options.window_mode.borderless", "Borderless Windowed")
	return str(id)

func _resolution_text(size: Vector2i) -> String:
	return Localization.t("ui.options.resolution_format", "%d x %d") % [size.x, size.y]

func _on_window_mode_selected(_index: int) -> void:
	_update_resolution_enabled()

func _update_resolution_enabled() -> void:
	resolution_option.disabled = int(window_mode_option.get_selected_id()) != DisplayServer.WINDOW_MODE_WINDOWED

func _select_id(option: OptionButton, id: int) -> void:
	for i in option.get_item_count():
		if option.get_item_id(i) == id:
			option.select(i)
			return

func _sort_resolution(a: Vector2i, b: Vector2i) -> bool:
	if a.x == b.x:
		return a.y < b.y
	return a.x < b.x

func _style_label(label: Label, font_size: int) -> void:
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 4)
