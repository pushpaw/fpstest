class_name WeaponAttack
extends Resource
## Data for one attack mode. Runtime cooldowns/ammo live in WeaponState, not in
## this shared resource.

enum AttackType { HITSCAN, PROJECTILE, MELEE }

@export var id: StringName = &""
@export var display_name: String = ""
@export var attack_type: AttackType = AttackType.HITSCAN
@export_range(0.01, 30.0, 0.01) var cooldown: float = 0.2
@export_range(0, 999, 1) var ammo_cost: int = 1
@export_range(0.0, 100000.0, 1.0) var damage: float = 10.0
@export_range(0.0, 1000.0, 0.1) var max_range: float = 100.0
@export_range(0.0, 180.0, 0.1) var spread_degrees: float = 0.0
@export_range(1, 100, 1) var pellets: int = 1
@export var projectile_scene: PackedScene
@export var sound: SoundDefinition
## AnimationPlayer clip to play on the equipped viewmodel. Falls back to the
## simple procedural recoil when the current model does not provide it.
@export var viewmodel_animation: StringName = &"fire"
