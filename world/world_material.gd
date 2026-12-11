class_name WorldMaterial
extends Resource

@export var id: StringName = &""
@export_range(0.0, 1.0, 0.01) var bounce_restitution: float = 0.7
@export var collision_sound: SoundDefinition
@export_range(-40.0, 40.0, 0.1) var footstep_gain_db: float = 0.0
@export var footstep_sounds: Array[SoundDefinition] = []
## >0 means surfaces/items with this material can catch fire and burn for
## fuel_amount (see CombustibleComponent / FireSystem).
@export_range(0.0, 2.0, 0.05) var flammability: float = 0.0
@export_range(0.0, 300.0, 0.5) var fuel_amount: float = 10.0
## Peak fire intensity driver: low = smoldering (thick wood), high =
## fast flare (carpet/paper). Also scales fuel consumption rate.
@export_range(0.05, 3.0, 0.05) var burn_rate: float = 1.0
@export_range(0.1, 10.0, 0.1) var spread_radius: float = 1.2
## Density in kg/m^3 for object buoyancy (water is 1000). Zero derives
## from the item definition / mass instead.
@export_range(0.0, 20000.0, 10.0) var density_kg_m3: float = 0.0
## When true, footsteps on this surface leave visible decals (snow, carpet,
## mud). Footprint trail records are kept regardless of surface.
@export var collects_footnotes: bool = false
