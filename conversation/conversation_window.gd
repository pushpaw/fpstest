class_name ConversationWindow
extends CanvasLayer
## The UI shell for dialogue. It does not know about flags or conditions; it just
## displays the line ConversationManager hands it and emits button presses back.

signal advance_requested
signal choice_selected(index: int)

@onready var root: Control = $Root
@onready var player_label: Label = $Root/Panel/Margin/VBox/PlayerLine
@onready var speaker_label: Label = $Root/Panel/Margin/VBox/Speaker
@onready var text_label: Label = $Root/Panel/Margin/VBox/Text
@onready var choices_box: VBoxContainer = $Root/Panel/Margin/VBox/Choices
@onready var hint_label: Label = $Root/Panel/Margin/VBox/Hint

func _ready() -> void:
	# Conversation UI should keep working while the game itself is paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	root.visible = false
	for label in [player_label, speaker_label, text_label, hint_label]:
		label.add_theme_color_override("font_outline_color", Color.BLACK)
		label.add_theme_constant_override("outline_size", 3)
	player_label.add_theme_font_size_override("font_size", 18)
	player_label.add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
	speaker_label.add_theme_font_size_override("font_size", 24)
	speaker_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.6))
	text_label.add_theme_font_size_override("font_size", 20)
	hint_label.add_theme_font_size_override("font_size", 14)
	hint_label.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))

func show_line(player_text: String, speaker: String, text: String, choices: Array[String]) -> void:
	root.visible = true
	# The player line is optional; we only show it after a choice was made.
	player_label.visible = not player_text.is_empty()
	if not player_text.is_empty():
		player_label.text = "%s: %s" % [Localization.t("conversation.player_name", "You"), player_text]
	speaker_label.text = speaker
	text_label.text = text
	_clear_choices()
	if choices.is_empty():
		# No choices means a plain continue beat; E/Space also advances it.
		var continue_button := Button.new()
		continue_button.text = Localization.t("ui.conversation.continue", "Continue")
		continue_button.add_theme_font_size_override("font_size", 18)
		continue_button.pressed.connect(_on_advance_pressed)
		choices_box.add_child(continue_button)
		continue_button.grab_focus()
		hint_label.text = Localization.t("ui.conversation.continue_hint", "E / Space: continue   Esc: end")
	else:
		for i in choices.size():
			var button := Button.new()
			button.text = choices[i]
			button.add_theme_font_size_override("font_size", 18)
			button.pressed.connect(_on_choice_pressed.bind(i))
			choices_box.add_child(button)
		if choices_box.get_child_count() > 0:
			choices_box.get_child(0).grab_focus()
		hint_label.text = Localization.t("ui.conversation.choice_hint", "Choose a response   Esc: end")

func hide_window() -> void:
	root.visible = false
	_clear_choices()

func _clear_choices() -> void:
	# Choices are built on the fly, so we remove them whenever the node changes.
	for child in choices_box.get_children():
		choices_box.remove_child(child)
		child.queue_free()

func _on_advance_pressed() -> void:
	advance_requested.emit()

func _on_choice_pressed(index: int) -> void:
	choice_selected.emit(index)
