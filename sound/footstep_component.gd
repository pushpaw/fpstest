class_name FootstepComponent
extends Node
## Watches actual grounded movement and emits one footstep per gait length.
## Distance-based timing means faster movement automatically means faster steps.

@export var surface_gain_db: float = 0.0

@export var profile: FootstepProfile

var _last_position: Vector3
var _distance_since_step: float = 0.0
var _last_sound_index: int = -1
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	_rng.randomize()
	var body := _get_body()
	if body != null:
		_last_position = body.global_position

func _physics_process(_delta: float) -> void:
	if profile == null or profile.step_sounds.is_empty():
		return
	var body := _get_body()
	if body == null:
		return
	var position := body.global_position
	var moved := Vector2(position.x - _last_position.x, position.z - _last_position.z).length()
	_last_position = position
	# A teleport should not dump a pile of footsteps at the destination.
	if moved > 2.0:
		_distance_since_step = 0.0
		return
	if not body.is_on_floor():
		return
	var speed := Vector2(body.velocity.x, body.velocity.z).length()
	if speed < profile.min_speed:
		return
	_distance_since_step += moved
	while _distance_since_step >= profile.gait_length:
		_distance_since_step -= profile.gait_length
		_emit_step(body)

func _emit_step(body: CharacterBody3D) -> void:
	var material := _query_ground_material(body)
	var step := _pick_sound(material)
	if step == null:
		return
	var gain := profile.base_gain_db + _get_crouch_gain(body) + _get_surface_gain_db(material)
	var overrides := {"position": body.global_position + profile.sound_offset}
	if material != null and not material.id.is_empty():
		overrides["tags"] = [material.id]
	SoundManager.emit_sound(step, body, gain, overrides)

func _pick_sound(material: WorldMaterial) -> SoundDefinition:
	var sounds := profile.step_sounds
	if material != null and not material.footstep_sounds.is_empty():
		sounds = material.footstep_sounds
	var index := _rng.randi_range(0, sounds.size() - 1)
	# Avoid repeating the same variant back-to-back when we have options.
	if sounds.size() > 1 and index == _last_sound_index:
		index = (index + 1) % sounds.size()
	_last_sound_index = index
	return sounds[index]

func _get_crouch_gain(body: CharacterBody3D) -> float:
	if not body.has_method("get_crouch_amount"):
		return 0.0
	var amount := clampf(float(body.call("get_crouch_amount")), 0.0, 1.0)
	return lerpf(0.0, profile.crouch_gain_db, amount)

func _get_surface_gain_db(material: WorldMaterial) -> float:
	var gain := surface_gain_db
	if material != null:
		gain += material.footstep_gain_db
	return gain


func _query_ground_material(body: CharacterBody3D) -> WorldMaterial:
	if body == null:
		return null
	var space := body.get_world_3d().direct_space_state
	if space == null:
		return null
	if profile != null:
		var water := WorldMaterials.query_water_body_at(space, body.global_position + profile.sound_offset)
		if water != null:
			var water_material: Variant = water.call("get_world_material")
			if water_material is WorldMaterial:
				return water_material
	var from := body.global_position + Vector3.UP * 1.0
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0)
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [body.get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return null
	return WorldMaterials.query_assigned(hit.get("collider") as Node)

func _get_body() -> CharacterBody3D:
	return get_parent() as CharacterBody3D
