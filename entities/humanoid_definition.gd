class_name HumanoidDefinition
extends EntityDefinition
## A convenient entity preset for human-shaped characters. It starts from the
## player's proportions and adds a few locomotion and crouch knobs.

@export_group("Locomotion")
@export_range(0.0, 1.0, 0.01) var air_acceleration_multiplier: float = 0.5
@export_range(0.0, 20.0, 0.01) var default_static_friction: float = 1.5

@export_group("Crouch")
@export_range(0.0, 2.0, 0.01) var crouch_height_reduction: float = 0.75
@export_range(0.01, 2.0, 0.01) var crouch_transition_time: float = 0.2
@export_range(0.0, 1.0, 0.01) var crouch_speed_multiplier: float = 0.6
@export var crouch_toggle: bool = false

@export_group("Grounding")
@export_range(0.0, 1.0, 0.01) var ground_grace_time: float = 0.15

func _init() -> void:
	# Start with values that match the player so a new humanoid feels familiar.
	body_shape = BodyShape.CYLINDER
	body_radius = 0.3
	mass_kg = 80.0
	eye_height = 1.5
	headroom = 0.1
	body_size = Vector3(0.6, 1.6, 0.6)
	collision_mask = 5
	movement_mode = MovementMode.GROUNDED
	max_speed = 5.0
	acceleration = 40.0
	turn_speed = 8.0
	jump_velocity = 4.0
	gravity_scale = 1.0
	camera_enabled = true
	camera_offset = Vector3.ZERO
	camera_fov = 75.0
	head_turn_range_degrees = 80.0
	head_pitch_range_degrees = 60.0
	color = Color(0.8, 0.75, 0.65, 1.0)
	max_health = 100.0
