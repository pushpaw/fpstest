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

var _save_layout: VBoxContainer
var _save_list: ItemList
var _preview_rect: TextureRect
var _preview_label: Label
var _save_title: Label
var _new_save_button: Button
var _load_save_button: Button
var _delete_save_button: Button
var _save_back_button: Button
var _dialog_overlay: CenterContainer
var _dialog_label: Label
var _dialog_yes_button: Button
var _dialog_no_button: Button
var _dialog_callback: Callable
var _name_overlay: CenterContainer
var _name_title: Label
var _name_edit: LineEdit
var _name_cancel_button: Button
var _name_accept_button: Button
var _save_entries: Array[Dictionary] = []
var _selected_save_path: String = ""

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
	save_load_button.pressed.connect(_on_save_load_pressed)
	SaveManager.save_completed.connect(_on_save_completed)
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
	_build_save_load_ui()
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
	if _dialog_overlay != null and _dialog_overlay.visible:
		_hide_dialog()
		return
	if _name_overlay != null and _name_overlay.visible:
		_name_overlay.visible = false
		return
	if _save_layout != null and _save_layout.visible:
		_back_to_pause_from_save()
	elif options_layout.visible:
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
	_hide_save_ui()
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
	if _save_layout != null:
		_save_layout.visible = false
	layout.visible = true
	options_button.grab_focus()

func _on_apply_pressed() -> void:
	_apply_graphics_options()

func _build_save_load_ui() -> void:
	_save_layout = VBoxContainer.new()
	_save_layout.anchor_left = 0.5
	_save_layout.anchor_right = 0.5
	_save_layout.offset_left = -560.0
	_save_layout.offset_right = 560.0
	_save_layout.offset_top = 80.0
	_save_layout.offset_bottom = 640.0
	_save_layout.visible = false
	_save_layout.add_theme_constant_override("separation", 16)
	root.add_child(_save_layout)
	_save_title = Label.new()
	_save_title.text = Localization.t("ui.save_load.title", "Save / Load")
	_save_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_save_title, 40)
	_save_layout.add_child(_save_title)
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 16)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_save_layout.add_child(body)
	_save_list = ItemList.new()
	_save_list.custom_minimum_size = Vector2(440, 380)
	_save_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_save_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_save_list.add_theme_font_size_override("font_size", 18)
	_save_list.item_selected.connect(_on_save_selected)
	_save_list.item_activated.connect(_on_save_activated)
	body.add_child(_save_list)
	var buttons := VBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	body.add_child(buttons)
	_new_save_button = _make_save_button(buttons, Localization.t("ui.save_load.new", "New Save"), Callable(self, "_on_new_save_pressed"))
	_load_save_button = _make_save_button(buttons, Localization.t("ui.save_load.load", "Load Save"), Callable(self, "_on_load_save_pressed"))
	_delete_save_button = _make_save_button(buttons, Localization.t("ui.save_load.delete", "Delete Save"), Callable(self, "_on_delete_save_pressed"))
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	buttons.add_child(spacer)
	_save_back_button = _make_save_button(buttons, Localization.t("ui.save_load.back", "Back"), Callable(self, "_on_save_back_pressed"))
	var preview_box := VBoxContainer.new()
	preview_box.add_theme_constant_override("separation", 8)
	body.add_child(preview_box)
	_preview_rect = TextureRect.new()
	_preview_rect.custom_minimum_size = Vector2(300, 220)
	_preview_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_preview_rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview_rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_box.add_child(_preview_rect)
	_preview_label = Label.new()
	_preview_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_preview_label, 16)
	preview_box.add_child(_preview_label)
	_build_save_dialogs()

func _make_save_button(parent: Container, text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(170, 44)
	button.add_theme_font_size_override("font_size", 20)
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func _build_save_dialogs() -> void:
	_dialog_overlay = CenterContainer.new()
	_dialog_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dialog_overlay.visible = false
	root.add_child(_dialog_overlay)
	var dialog_panel := PanelContainer.new()
	_dialog_overlay.add_child(dialog_panel)
	var dialog_box := VBoxContainer.new()
	dialog_box.add_theme_constant_override("separation", 16)
	dialog_panel.add_child(dialog_box)
	_dialog_label = Label.new()
	_dialog_label.custom_minimum_size = Vector2(420, 0)
	_dialog_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_dialog_label, 18)
	dialog_box.add_child(_dialog_label)
	var dialog_row := HBoxContainer.new()
	dialog_row.alignment = BoxContainer.ALIGNMENT_END
	dialog_row.add_theme_constant_override("separation", 12)
	dialog_box.add_child(dialog_row)
	_dialog_no_button = _make_save_button(dialog_row, Localization.t("ui.save_load.no", "No"), Callable(self, "_on_dialog_no_pressed"))
	_dialog_yes_button = _make_save_button(dialog_row, Localization.t("ui.save_load.yes", "Yes"), Callable(self, "_on_dialog_yes_pressed"))
	_name_overlay = CenterContainer.new()
	_name_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_name_overlay.visible = false
	root.add_child(_name_overlay)
	var name_panel := PanelContainer.new()
	_name_overlay.add_child(name_panel)
	var name_box := VBoxContainer.new()
	name_box.add_theme_constant_override("separation", 12)
	name_panel.add_child(name_box)
	_name_title = Label.new()
	_name_title.text = Localization.t("ui.save_load.name_prompt", "Save name:")
	_style_label(_name_title, 18)
	name_box.add_child(_name_title)
	_name_edit = LineEdit.new()
	_name_edit.custom_minimum_size = Vector2(420, 40)
	_name_edit.add_theme_font_size_override("font_size", 20)
	name_box.add_child(_name_edit)
	var name_row := HBoxContainer.new()
	name_row.alignment = BoxContainer.ALIGNMENT_END
	name_row.add_theme_constant_override("separation", 12)
	name_box.add_child(name_row)
	_name_cancel_button = _make_save_button(name_row, Localization.t("ui.save_load.cancel", "Cancel"), Callable(self, "_on_name_cancel_pressed"))
	_name_accept_button = _make_save_button(name_row, Localization.t("ui.save_load.accept", "Accept"), Callable(self, "_on_name_accept_pressed"))

func _hide_save_ui() -> void:
	if _save_layout != null:
		_save_layout.visible = false
	_hide_dialog()
	if _name_overlay != null:
		_name_overlay.visible = false

func _on_save_load_pressed() -> void:
	layout.visible = false
	options_layout.visible = false
	_save_layout.visible = true
	_refresh_save_list()
	_new_save_button.grab_focus()

func _on_save_back_pressed() -> void:
	_back_to_pause_from_save()

func _back_to_pause_from_save() -> void:
	_hide_save_ui()
	_back_to_pause()
	save_load_button.grab_focus()

func _on_save_completed(path: String) -> void:
	if _save_layout != null and _save_layout.visible:
		_refresh_save_list(path)

func _refresh_save_list(select_path: String = "") -> void:
	_save_entries = SaveManager.list_saves()
	_save_list.clear()
	for entry in _save_entries:
		var display := str(entry.get("display_name", "")).strip_edges()
		if display.is_empty():
			display = Localization.t("ui.save_load.no_name", "NO NAME")
		var time_line := str(entry.get("system_time_text", ""))
		var play_line := SaveManager.format_playtime(float(entry.get("playtime_seconds", 0.0)))
		var text := display
		if not time_line.is_empty():
			text += "\n" + time_line + "   " + play_line
		if not bool(entry.get("valid", false)):
			text += "\n(unreadable)"
		var index := _save_list.add_item(text)
		_save_list.set_item_metadata(index, str(entry.get("path", "")))
	if _save_entries.is_empty():
		_selected_save_path = ""
		_update_save_buttons()
		_preview_rect.texture = null
		_preview_label.text = Localization.t("ui.save_load.no_saves", "No saves yet")
		return
	var target_index := 0
	if not select_path.is_empty():
		for i in _save_entries.size():
			if str(_save_entries[i].get("path", "")) == select_path:
				target_index = i
				break
	_save_list.select(target_index)
	_on_save_selected(target_index)

func _on_save_selected(index: int) -> void:
	if index < 0 or index >= _save_entries.size():
		return
	_selected_save_path = str(_save_entries[index].get("path", ""))
	_update_save_buttons()
	_update_preview(_save_entries[index])

func _on_save_activated(index: int) -> void:
	_on_save_selected(index)
	_on_load_save_pressed()

func _selected_save_entry() -> Dictionary:
	for entry in _save_entries:
		if str(entry.get("path", "")) == _selected_save_path:
			return entry
	return {}

func _update_save_buttons() -> void:
	var entry := _selected_save_entry()
	var valid := not entry.is_empty() and bool(entry.get("valid", false))
	_load_save_button.disabled = not valid
	_delete_save_button.disabled = entry.is_empty()

func _entry_display_name(entry: Dictionary) -> String:
	var display := str(entry.get("display_name", "")).strip_edges()
	if display.is_empty():
		return Localization.t("ui.save_load.no_name", "NO NAME")
	return display

func _update_preview(entry: Dictionary) -> void:
	_preview_rect.texture = null
	if entry.is_empty():
		_preview_label.text = Localization.t("ui.save_load.no_saves", "No saves yet")
		return
	var shot := str(entry.get("screenshot_path", ""))
	if not shot.is_empty() and FileAccess.file_exists(shot):
		var image := Image.load_from_file(ProjectSettings.globalize_path(shot))
		if image != null and not image.is_empty():
			_preview_rect.texture = ImageTexture.create_from_image(image)
			_preview_label.text = _entry_display_name(entry)
			return
	_preview_label.text = Localization.t("ui.save_load.no_screenshot", "No screenshot")

func _on_new_save_pressed() -> void:
	_name_edit.text = ""
	_name_overlay.visible = true
	_name_edit.grab_focus()

func _on_name_cancel_pressed() -> void:
	_name_overlay.visible = false

func _on_name_accept_pressed() -> void:
	_name_overlay.visible = false
	var result := SaveManager.save_game(_name_edit.text)
	if not bool(result.get("ok", false)):
		_show_message(_save_error_text(str(result.get("reason", "error"))))

func _save_error_text(reason: String) -> String:
	match reason:
		"dead":
			return Localization.t("ui.save_load.error_dead", "Cannot save: player is dead.")
		"not_grounded":
			return Localization.t("ui.save_load.error_not_grounded", "Cannot save while airborne.")
		"no_player":
			return Localization.t("ui.save_load.error_no_player", "Cannot save: no player found.")
		"write_error":
			return Localization.t("ui.save_load.error_write", "Could not write save file.")
	return Localization.t("ui.save_load.error_generic", "Save failed.")

func _on_load_save_pressed() -> void:
	var entry := _selected_save_entry()
	if entry.is_empty() or not bool(entry.get("valid", false)):
		return
	_show_confirm(Localization.t("ui.save_load.load_confirm", "Unsaved progress will be lost. Load save?"), Callable(self, "_do_load_selected_save"))

func _do_load_selected_save() -> void:
	var path := _selected_save_path
	_hide_dialog()
	SaveManager.load_game(path)

func _on_delete_save_pressed() -> void:
	var entry := _selected_save_entry()
	if entry.is_empty():
		return
	var text := Localization.t("ui.save_load.delete_confirm", "Are you sure you want to delete %s?") % _entry_display_name(entry)
	_show_confirm(text, Callable(self, "_do_delete_selected_save"))

func _do_delete_selected_save() -> void:
	_hide_dialog()
	SaveManager.delete_save(_selected_save_path)
	_refresh_save_list()

func _show_confirm(text: String, callback: Callable) -> void:
	_dialog_callback = callback
	_dialog_label.text = text
	_dialog_yes_button.text = Localization.t("ui.save_load.yes", "Yes")
	_dialog_no_button.text = Localization.t("ui.save_load.no", "No")
	_dialog_no_button.visible = true
	_dialog_overlay.visible = true
	_dialog_no_button.grab_focus()

func _show_message(text: String) -> void:
	_dialog_callback = Callable()
	_dialog_label.text = text
	_dialog_yes_button.text = Localization.t("ui.save_load.ok", "OK")
	_dialog_no_button.visible = false
	_dialog_overlay.visible = true
	_dialog_yes_button.grab_focus()

func _on_dialog_yes_pressed() -> void:
	var callback := _dialog_callback
	_hide_dialog()
	if callback.is_valid():
		callback.call()

func _on_dialog_no_pressed() -> void:
	_hide_dialog()

func _hide_dialog() -> void:
	if _dialog_overlay != null:
		_dialog_overlay.visible = false
	_dialog_callback = Callable()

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
	if _save_title != null:
		_save_title.text = Localization.t("ui.save_load.title", "Save / Load")
		_new_save_button.text = Localization.t("ui.save_load.new", "New Save")
		_load_save_button.text = Localization.t("ui.save_load.load", "Load Save")
		_delete_save_button.text = Localization.t("ui.save_load.delete", "Delete Save")
		_save_back_button.text = Localization.t("ui.save_load.back", "Back")
		_name_title.text = Localization.t("ui.save_load.name_prompt", "Save name:")
		_name_cancel_button.text = Localization.t("ui.save_load.cancel", "Cancel")
		_name_accept_button.text = Localization.t("ui.save_load.accept", "Accept")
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
