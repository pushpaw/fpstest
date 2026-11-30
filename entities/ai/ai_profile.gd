class_name AIProfile
extends Resource
## Shared tuning values for one AI archetype. The brain node (EntityAI) owns all
## runtime state; this resource is just the knobs we want to tweak.

@export_group("Perception")
## How far we can see, in metres.
@export var sight_range: float = 9.0
## How wide our horizontal vision cone is.
@export var sight_angle_degrees: float = 120.0
## How far sound can reach us.
@export var hearing_range: float = 14.0
## Sight distance per meter of target height. Small targets become visible much
## closer than large ones; sight_range is still the hard cap.
@export_range(0.0, 1000.0, 0.1) var vision_range_factor: float = 100.0
## Tags that make a visible target count as a threat.
@export var feared_tags: Array[StringName] = []
## Stimuli with these tags are noticed but not worth investigating.
@export var investigate_ignored_tags: Array[StringName] = []
## If this is on, sight also raycasts so walls can actually block us.
@export var require_line_of_sight: bool = true
## How often we scan for targets.
@export var perception_interval: float = 0.2
## How often we refresh the memory entry for someone we keep seeing.
@export var sight_refresh_interval: float = 0.75

@export_group("Vocalization")
## Bark line id for reactive vocalizations, e.g. a rat's "squeak".
@export var reactive_bark_id: StringName = &""
## Sighted tags that can trigger the reactive bark.
@export var reactive_bark_tags: Array[StringName] = []
## Minimum seconds between reactive barks.
@export_range(0.0, 10.0, 0.1) var reactive_bark_cooldown: float = 1.5
## Extra loudness above ambient noise needed before we notice a sound.
@export_range(0.0, 120.0, 0.1) var hearing_threshold_db: float = 10.0
## Whether walls can muffle/block sound for us.
@export var hearing_occlusion: bool = true

@export_group("Memory")
## Memories older than this fall off.
@export var memory_ttl: float = 8.0
## We never keep more than this many events; oldest ones go first.
@export_range(1, 2048, 1) var memory_capacity: int = 128

@export_group("Threat")
## How long a sighted threat keeps flee eligible after it leaves view.
@export_range(0.1, 30.0, 0.1) var threat_memory_duration: float = 4.0

@export_group("Priorities")
## How often we re-score our behaviors.
@export var decision_interval: float = 0.25
## Behavior resources are shared, so they stay stateless. EntityAI keeps the
## per-agent runtime state for us.
@export var behaviors: Array[AIBehavior] = []

@export_group("Movement")
## Wander uses walking speed; this is a fraction of the entity's running speed.
@export_range(0.1, 1.0, 0.01) var walk_speed_multiplier: float = 0.5
## We pick random wander targets inside this radius around spawn.
@export var wander_radius: float = 3.0
## How close (horizontally) counts as "arrived" at a target.
@export var arrive_distance: float = 0.8
