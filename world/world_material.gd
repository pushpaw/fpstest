class_name WorldMaterial
extends Resource

@export var id: StringName = &""
@export_range(0.0, 1.0, 0.01) var bounce_restitution: float = 0.7
@export var collision_sound: SoundDefinition
@export_range(-40.0, 40.0, 0.1) var footstep_gain_db: float = 0.0
@export var footstep_sounds: Array[SoundDefinition] = []
## When true, footsteps on this surface leave visible decals (snow, carpet,
## mud). Footprint trail records are kept regardless of surface.
@export var collects_footnotes: bool = false
