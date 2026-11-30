class_name FootstepProfile
extends Resource
## Per-entity footstep setup. The same movement/audibility code is reused; this
## resource decides the gait, gain, and which sounds belong to this creature.

@export_range(0.02, 10.0, 0.01) var gait_length: float = 0.6
## Do not step while barely moving or sliding into a wall.
@export_range(0.0, 20.0, 0.01) var min_speed: float = 0.4
## Entity-specific loudness. Quiet feet can use a negative gain.
@export_range(-40.0, 40.0, 0.1) var base_gain_db: float = 0.0
## Extra gain while crouching; the gait length stays the same.
@export_range(-40.0, 0.0, 0.1) var crouch_gain_db: float = -6.0
## Footstep audio is usually better at the feet than at the entity's eye origin.
@export var sound_offset: Vector3 = Vector3(0.0, -1.5, 0.0)
## Pick one of these per step. More variants make repeated steps less obvious.
@export var step_sounds: Array[SoundDefinition] = []
