class_name AIProfile
extends Resource
## Shared tuning values for one AI archetype. The brain node (EntityAI) owns all
## runtime state; this resource is just the knobs we want to tweak.

@export_group("Perception")
## How far we can see, in metres.
@export var sight_range: float = 9.0
## How wide our horizontal vision cone is.
@export var sight_angle_degrees: float = 120.0
## Total peripheral cone width in degrees (outside the foveal cone).
## Peripheral detections are generic stimuli at reduced acuity range,
## not identifications; see AIPerception._classify_sight.
@export var peripheral_angle_degrees: float = 160.0
## Peripheral effective-range multiplier relative to foveal sight.
@export_range(0.05, 1.0, 0.05) var peripheral_acuity: float = 0.45
## High-interest entities always slew to peripheral stimuli and do not
## familiarize (shed novelty) after identifying them.
@export var high_interest: bool = false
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
@export var alarm_bark_id: StringName = &""
@export var relief_bark_id: StringName = &""
@export var victory_bark_id: StringName = &""
@export_range(0.0, 120.0, 0.1) var alert_timeout_seconds: float = 8.0
@export var novelty_bark_id: StringName = &""
@export_range(0.0, 1.0, 0.01) var novelty_bark_threshold: float = 0.5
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

@export_group("Watcher")
## Stationary test NPC: scans its head, barks the alarm line and stares
## when the player is visible, then resumes scanning. No movement, no
## other behaviors/interests (EntityAI short-circuits its whole tick).
@export var watcher_mode: bool = false
## Scan oscillation speed (sin frequency scale).
@export_range(0.05, 3.0, 0.05) var watcher_scan_speed: float = 0.45
## Head yaw sweep amplitude in degrees (clamped by head turn range).
@export_range(0.0, 180.0, 1.0) var watcher_scan_range_degrees: float = 60.0
## Seconds without sight before alert cancels (absorbs scan flicker).
@export_range(0.0, 5.0, 0.05) var watcher_lose_sight_seconds: float = 0.75

@export_group("Novelty")
## Master switch. Profiles that leave this off keep the old memory-only AI.
@export var novelty_enabled: bool = true
## Novelty used when no tag in novelty_by_tag matches the stimulus.
@export_range(0.0, 1.0, 0.01) var novelty_default: float = 0.4
## Per-tag preset novelty. A stimulus with several matching tags uses the highest.
## Example: { &"player": 1.0, &"humanoid": 0.6, &"rat": 0.35 }.
@export var novelty_by_tag: Dictionary = {}
## Sounds are a weaker novelty signal than seeing the same source.
@export_range(0.0, 1.0, 0.01) var novelty_sound_scale: float = 0.6
## Lowest value familiarity can reach through repeat exposure.
@export_range(0.0, 1.0, 0.01) var novelty_floor: float = 0.0
## Base familiarity lost per second while the stimulus is at or inside
## novelty_close_range. Farther stimuli lose less, scaled by distance.
@export_range(0.0, 5.0, 0.01) var novelty_decay_rate: float = 0.12
## Familiarity regained per second while the stimulus is absent.
@export_range(0.0, 5.0, 0.01) var novelty_recovery_rate: float = 0.06
## Inside this distance, novelty decays at the full rate.
@export_range(0.1, 20.0, 0.1) var novelty_close_range: float = 2.5
## Lower bound on the distance scale so far stimuli still slowly become familiar.
@export_range(0.0, 1.0, 0.01) var novelty_min_proximity_scale: float = 0.1
## How long after the last exposure novelty still decays before it recovers. Also
## absorbs momentary line-of-sight flicker.
@export_range(0.0, 10.0, 0.1) var novelty_absence_grace: float = 1.0
## Flat familiarity drop applied to the conversation partner when a conversation
## ends. Large enough to beat the investigate exit threshold on its own.
@export_range(0.0, 1.0, 0.01) var novelty_conversation_amount: float = 0.75
## Hard cap on tracked stimuli; oldest records are dropped first.
@export_range(1, 256, 1) var novelty_capacity: int = 64

@export_group("Priorities")
## How often we re-score our behaviors.
@export var decision_interval: float = 0.25
## A challenger must beat the current behavior by this much before we switch,
## which stops close scores from flipping back and forth every decision tick.
@export_range(0.0, 2.0, 0.01) var behavior_switch_margin: float = 0.15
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

@export_group("Combat")
## Radians per second the body and aim direction can turn toward a target.
## Low values cannot snap-aim; high values track almost instantly.
@export_range(0.1, 30.0, 0.1) var max_aim_speed_rad_s: float = 8.0
## Base random angular error per shot, in radians. Because this is an angle,
## the same error covers more world distance at long range.
@export_range(0.0, 1.5, 0.001) var aim_error_radians: float = 0.0
## Extra angular error per metre past aim_error_start_distance.
@export_range(0.0, 0.1, 0.0005) var aim_error_per_meter: float = 0.0
## Distance at which the per-metre aim error starts growing.
@export_range(0.0, 100.0, 0.1) var aim_error_start_distance: float = 5.0
## Seconds after acquiring a target before the AI may fire. Re-acquiring after
## losing sight starts a fresh reaction window.
@export_range(0.0, 10.0, 0.05) var reaction_time: float = 0.0
## Multiplies attack cooldown. Below 1.0 fires slower; above 1.0 is capped by the
## weapon's own base cooldown in WeaponState.
@export_range(0.05, 3.0, 0.05) var fire_rate_multiplier: float = 1.0
## Shots per burst before a pause. 0 means continuous fire.
@export_range(0, 50, 1) var burst_shots: int = 0
## Seconds to stop shooting after completing a burst.
@export_range(0.0, 10.0, 0.05) var burst_pause: float = 1.0
## Scales all damage this AI deals, including melee and unarmed attacks.
@export_range(0.0, 5.0, 0.05) var damage_multiplier: float = 1.0
