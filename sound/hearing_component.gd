class_name HearingComponent
extends Node
## Local hearing for one listener. SoundManager broadcasts raw events; this node
## decides whether this particular listener actually hears them.

signal sound_perceived(event: SoundEvent, perceived_db: float, occluded: bool)

const OCCLUSION_ENDPOINT_EPSILON := 0.1

@export var hearing_range: float = 14.0
## Extra loudness above ambient noise needed before this listener notices a sound.
@export_range(0.0, 120.0, 0.1) var hearing_threshold_db: float = 10.0
@export var occlusion: bool = true
@export_flags_3d_physics var occlusion_collision_mask: int = 1
@export var listener_eye_offset: Vector3 = Vector3(0.0, 0.1, 0.0)
## AI should ignore its own noises; the player may want to caption their own.
@export var ignore_self: bool = true

func _ready() -> void:
	add_to_group("sound_listeners")

func on_sound_event(event: SoundEvent) -> void:
	if event == null or event.definition == null:
		return
	var listener := get_parent() as Node3D
	if listener == null:
		return
	if ignore_self and event.source_id == listener.get_instance_id():
		return
	var from := listener.global_position + listener_eye_offset
	var distance := from.distance_to(event.position)
	if distance > hearing_range or distance > event.max_distance:
		return
	var ambient_db := SoundManager.get_ambient_db_at(listener)
	var threshold := ambient_db + hearing_threshold_db
	var distance_db := linear_to_db(1.0 / maxf(distance, 1.0))
	var occluded := occlusion and _is_occluded(listener, from, event)
	var perceived_db := event.loudness_db + distance_db - (event.occlusion_db if occluded else 0.0)
	if perceived_db < threshold:
		return
	sound_perceived.emit(event, perceived_db, occluded)

func _is_occluded(listener: Node3D, from: Vector3, event: SoundEvent) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from, event.position)
	query.collision_mask = occlusion_collision_mask
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var exclude: Array[RID] = []
	if listener is CollisionObject3D:
		exclude.append((listener as CollisionObject3D).get_rid())
	if event.source is CollisionObject3D:
		exclude.append((event.source as CollisionObject3D).get_rid())
	query.exclude = exclude
	var hit := listener.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return false
	# A hit right at the source is usually the floor/table the sound came from,
	# not a wall between us. Treat that as unoccluded.
	var hit_position: Vector3 = hit.get("position", event.position)
	if from.distance_to(hit_position) >= from.distance_to(event.position) - OCCLUSION_ENDPOINT_EPSILON:
		return false
	return true
