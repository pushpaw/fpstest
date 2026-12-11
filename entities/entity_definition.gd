class_name EntityDefinition
extends Resource
## The data sheet for an entity: body, visual, movement, barks, dialogue, and
## optional AI. Entity reads this at runtime and builds itself from it.

enum BodyShape { CAPSULE, CYLINDER, SPHERE, BOX }
enum MovementMode { GROUNDED, FLYING, SWIMMING, STATIONARY }

@export_group("Identity")
@export var id: StringName = &""
@export var display_name: String = ""
@export var display_name_key: StringName = &""
@export_multiline var description: String = ""
@export var description_key: StringName = &""
@export var tags: Array[StringName] = []

@export_group("Body")
@export var body_shape: BodyShape = BodyShape.CAPSULE
@export_range(0.01, 100.0, 0.01) var body_radius: float = 0.3
@export_range(0.0, 100.0, 0.01) var eye_height: float = 1.5
@export_range(0.0, 10.0, 0.01) var headroom: float = 0.1
@export var body_size: Vector3 = Vector3(0.6, 1.6, 0.6)
@export var body_offset: Vector3 = Vector3.ZERO
## Explicit mass in kilograms. Zero derives it from the collision shape volume
## at 0.5 g/cm^3 (500 kg/m^3).
@export_range(0.0, 100000.0, 0.1) var mass_kg: float = 0.0
@export_flags_3d_physics var collision_layer: int = 1
@export_flags_3d_physics var collision_mask: int = 1
@export_range(0.0, 1.0, 0.01) var bounce_restitution: float = 0.7
@export_range(0.0, 2.0, 0.05) var flammability: float = 0.0
@export_range(0.0, 300.0, 0.5) var fuel_amount: float = 10.0
## Peak fire intensity driver: low = smoldering (thick wood), high =
## fast flare (carpet/paper). Also scales fuel consumption rate.
@export_range(0.05, 3.0, 0.05) var burn_rate: float = 1.0

@export_group("Visual")
@export var model_scene: PackedScene
@export_range(0.01, 100.0, 0.01) var model_scale: float = 1.0
@export var model_offset: Vector3 = Vector3.ZERO
@export var color: Color = Color.WHITE

@export_group("Visibility")
## Reflected-light coefficient used by perception illumination sampling.
@export_range(0.0, 1.0, 0.01) var albedo: float = 0.5
## Self-luminous entities are always visible and ignored by shadow rays.
@export var self_luminous: bool = false

@export_group("Movement")
@export var movement_mode: MovementMode = MovementMode.GROUNDED
@export_range(0.0, 100.0, 0.01) var max_speed: float = 3.0
@export_range(0.0, 500.0, 0.01) var acceleration: float = 20.0
@export_range(0.0, 50.0, 0.01) var turn_speed: float = 8.0
@export_range(0.0, 100.0, 0.01) var jump_velocity: float = 0.0
@export_range(0.0, 10.0, 0.01) var gravity_scale: float = 1.0

@export_group("Camera")
@export var camera_enabled: bool = false
@export var camera_offset: Vector3 = Vector3.ZERO
@export_range(1.0, 179.0, 0.1) var camera_fov: float = 75.0

@export_group("Vision")
## Maximum yaw the head can sweep away from the body during look-around.
@export_range(0.0, 180.0, 1.0) var head_turn_range_degrees: float = 0.0
@export_range(0.0, 180.0, 1.0) var head_pitch_range_degrees: float = 0.0

@export_group("Barks")
@export var bark_set: BarkSet
## Timed ambient barks can be disabled for creatures that only vocalize in reaction to something.
@export var timed_barks: bool = true
@export_range(0.1, 300.0, 0.1) var bark_interval_min: float = 8.0
@export_range(0.1, 300.0, 0.1) var bark_interval_max: float = 18.0
@export var bark_visual: BarkVisualDefinition

@export_group("Conversation")
@export var has_conversation: bool = false
@export_file("*.conv") var conversation_file: String = ""

@export_group("Health")
@export_range(1.0, 100000.0, 1.0) var max_health: float = 100.0
## Optional handmade death clip. Tracks play on the runtime DeathPivot. Leave
## empty to use the shared placeholder fall.
@export var death_animation: Animation

@export_group("AI")
@export var ai_profile: AIProfile

@export_group("Footsteps")
## Leave this empty for a silent entity. Otherwise it supplies gait/sounds/gain.
@export var footstep_profile: FootstepProfile

@export_group("Corpse")
## Small corpses can be picked up into the inventory.
@export var corpse_pickup_enabled: bool = false
## ItemDatabase id used when this corpse is picked up.
@export var corpse_item_id: StringName = &""

func get_localized_display_name() -> String:
	return Localization.t(display_name_key, display_name)

func get_localized_description() -> String:
	return Localization.t(description_key, description)

## Designers usually think in body height, while collision shapes want the total
## vertical size. These helpers bridge the two and keep offsets in one place.
func get_body_height() -> float:
	match body_shape:
		BodyShape.SPHERE:
			return body_radius * 2.0
		BodyShape.BOX:
			return body_size.y
		_:
			return eye_height + headroom

func get_body_center_offset() -> Vector3:
	match body_shape:
		BodyShape.SPHERE:
			return body_offset
		BodyShape.BOX:
			return body_offset + Vector3(0.0, -eye_height + body_size.y * 0.5, 0.0)
		_:
			return body_offset + Vector3(0.0, (headroom - eye_height) * 0.5, 0.0)
