class_name BarkVisualDefinition
extends Resource
## Shared look and feel for bark bubbles. Make one .tres per style (default,
## shout, whisper, and so on) and point an entity at it.

@export_group("Text")
@export var font: Font
@export var font_size: int = 56
@export var text_color: Color = Color.WHITE
@export var outline_color: Color = Color.BLACK
@export_range(0, 64, 1) var outline_size: int = 10
@export var pixel_size: float = 0.003
@export var billboard: BaseMaterial3D.BillboardMode = BaseMaterial3D.BILLBOARD_ENABLED
@export var fixed_size: bool = false
## Barks are UI-like feedback, so default to drawing in front of world geometry.
@export var no_depth_test: bool = true
@export var render_priority: int = 0

@export_group("Placement")
## Offset from the speaker's bark anchor; handy for nudging bubbles upward.
@export var world_offset: Vector3 = Vector3.ZERO
## How long the bubble stays on screen before BarkManager cleans it up.
@export_range(0.1, 60.0, 0.1) var duration: float = 3.0
