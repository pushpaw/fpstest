class_name BarkBubble
extends Node3D
## A single floating bark bubble. BarkManager spawns these, keeps them positioned
## above their speaker, and removes them when their timer runs out.

@onready var label: Label3D = $Label

## Copy a visual style onto our Label3D. A null style is fine; we just keep
## whatever defaults the scene already has.
func setup(text: String, style: BarkVisualDefinition) -> void:
	label.text = text
	if style == null:
		return
	if style.font != null:
		label.font = style.font
	label.font_size = style.font_size
	label.outline_size = style.outline_size
	label.modulate = style.text_color
	label.outline_modulate = style.outline_color
	label.pixel_size = style.pixel_size
	label.billboard = style.billboard
	label.fixed_size = style.fixed_size
	label.no_depth_test = style.no_depth_test
	label.render_priority = style.render_priority
