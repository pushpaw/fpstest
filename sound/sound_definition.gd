class_name SoundDefinition
extends Resource
## Shared data for one sound. Gameplay loudness is separate from audio mix volume
## so muting a bus or lowering SFX volume never changes what NPCs can hear.

@export var id: StringName = &""
@export var stream: AudioStream
@export var bus: StringName = &"Master"
## Audio mix level. This does not affect gameplay audibility.
@export_range(-80.0, 24.0, 0.1) var volume_db: float = 0.0
@export_range(-24.0, 24.0, 0.1) var pitch_scale: float = 1.0
## Gameplay loudness at one metre. Emission gain is added to this.
@export_range(0.0, 140.0, 0.1) var base_loudness_db: float = 55.0
## Hard cutoff for both playback and hearing.
@export_range(0.1, 300.0, 0.1) var max_distance: float = 30.0
@export_range(0.0, 100.0, 0.1) var unit_size: float = 5.0
@export var attenuation_model: AudioStreamPlayer3D.AttenuationModel = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
## How much loudness is lost when a wall blocks the source-listener ray.
@export_range(0.0, 80.0, 0.1) var occlusion_db: float = 6.0
## Keep the emitter following a moving source. Useful for loops and long sounds.
@export var follow_source: bool = false
## Lower values are more likely to be stolen when the voice pool is full.
@export_range(-128, 128, 1) var priority: int = 0

@export_group("Caption")
@export var caption_key: StringName = &""
@export_multiline var caption_text: String = ""
@export var caption_category: StringName = &""
@export_range(0, 10, 1) var caption_priority: int = 0

@export_group("Semantics")
## AI and future systems can inspect these, e.g. "footsteps", "water", "glass".
@export var tags: Array[StringName] = []
