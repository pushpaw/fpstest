class_name ItemDefinition
extends Resource
## Shared data for a kind of item: name, stack size, color, viewmodel, and how
## it looks/handles in the world.

@export var id: StringName = &""
@export var display_name: String = ""
@export var display_name_key: StringName = &""
@export_multiline var description: String = ""
@export var description_key: StringName = &""
@export var icon: Texture2D
## One means unique/non-stackable; anything above one can merge in inventories.
@export_range(1, 9999) var max_stack: int = 1
@export var tags: Array[StringName] = []
## Whether the inventory exposes a Use action for this item.
@export var usable: bool = false
## Non-empty on key items. Doors compare their lock ID against this.
@export var key_id: StringName = &""
@export var color: Color = Color.WHITE
@export var viewmodel_scene: PackedScene
## If set, dropping this item spawns this scene (used by corpse items).
@export var dropped_entity_scene: PackedScene
## Heavy world items slide on the ground instead of being lifted.
@export var heavy: bool = false
@export_range(0.0, 2.0, 0.05) var flammability: float = 0.0
@export_range(0.0, 300.0, 0.5) var fuel_amount: float = 10.0
## Peak fire intensity driver: low = smoldering (thick wood), high =
## fast flare (carpet/paper). Also scales fuel consumption rate.
@export_range(0.05, 3.0, 0.05) var burn_rate: float = 1.0

@export_group("World")
## Full world representation: visible meshes plus a CollisionShape3D named
## "Hitbox" that WorldItem uses for its physics. This is the intended way for
## every item to define how it looks and collides in the world.
@export var world_scene: PackedScene
## Fallback cube size, used only when world_scene is null.
@export_range(0.01, 10.0, 0.01) var world_size: float = 0.1
@export var player_collidable: bool = false
## Explicit mass in kilograms. Zero derives it from the world collision shape
## volume at 0.5 g/cm^3 (500 kg/m^3).
@export_range(0.0, 100000.0, 0.1) var mass_kg: float = 0.0
## Density in kg/m^3 for buoyancy. Zero derives it: assigned world
## material density, else mass divided by collision shape volume
## (500 kg/m^3 when only the default mass derivation applies).
@export_range(0.0, 20000.0, 10.0) var density_kg_m3: float = 0.0

@export_group("Visibility")
## Reflected-light coefficient used by perception illumination sampling.
@export_range(0.0, 1.0, 0.01) var albedo: float = 0.5
## Self-luminous items are always visible and never blocked by shadow rays.
@export var self_luminous: bool = false

@export_group("Throwing")
## Whether LMB can throw this item while it is equipped or held.
@export var throwable: bool = false
## Optional per-item arc. Falls back to ThrowComponent's default trajectory.
@export var throw_trajectory: ThrowTrajectory
## Optional per-item impact effect/damage. Falls back to ThrowComponent's default.
@export var throw_impact_behavior: ThrowImpactBehavior
@export_range(0.0, 1.0, 0.01) var bounce_restitution: float = 0.7

func is_stackable() -> bool:
	return max_stack > 1

func has_tag(tag: StringName) -> bool:
	return tags.has(tag)

func get_localized_display_name() -> String:
	return Localization.t(display_name_key, display_name)

func get_localized_description() -> String:
	return Localization.t(description_key, description)
