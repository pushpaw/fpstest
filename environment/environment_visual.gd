extends Node3D
## Drives the global WorldEnvironment ambient from the EnvironmentZone the player
## is standing in. Per-zone probe boxes kept creating seams around shared walls
## and ceilings, so this gives one flat, uniform ambient per view with a hard
## transition at zone boundaries.

@export var world_environment_path: NodePath = ^"../WorldEnvironment"
@export var player_path: NodePath = ^"../Player"
## Toggle off when a GI system (SDFGI) is providing rendering ambient instead.
@export var enabled: bool = true

var _environment: Environment
var _player: Node3D

func _ready() -> void:
	var world_environment := get_node_or_null(world_environment_path) as WorldEnvironment
	if world_environment != null:
		_environment = world_environment.environment
	_player = get_node_or_null(player_path) as Node3D
	_apply()

func _process(_delta: float) -> void:
	_apply()

func _apply() -> void:
	if _environment == null or _player == null or not is_instance_valid(_player):
		return
	if not enabled:
		# GI owns rendering ambient; keep the zones as gameplay-only data.
		_environment.ambient_light_energy = 0.0
		return
	var zone := _zone_at(_player.global_position)
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	if zone == null:
		_environment.ambient_light_energy = 0.0
		return
	_environment.ambient_light_color = zone.ambient_color
	_environment.ambient_light_energy = maxf(zone.ambient_lux, 0.0) * zone.visual_fill_scale

func _zone_at(point: Vector3) -> EnvironmentZone:
	var best: EnvironmentZone = null
	var best_priority := -2147483648
	for node in get_tree().get_nodes_in_group("environment_zones"):
		var zone := node as EnvironmentZone
		if zone == null or not zone.contains_point(point):
			continue
		if best == null or zone.ambient_priority > best_priority or (zone.ambient_priority == best_priority and zone.ambient_lux > best.ambient_lux):
			best = zone
			best_priority = zone.ambient_priority
	return best
