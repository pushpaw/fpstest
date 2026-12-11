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

const MAX_FOOTPRINT_RECORDS := 512

var _footprints: Array = []
var _foot_side: bool = false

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
	var hit := _query_ground_hit(body)
	var material := hit.get("material") as WorldMaterial
	var step := _pick_sound(material)
	if step == null:
		return
	var gain := profile.base_gain_db + _get_crouch_gain(body) + _get_surface_gain_db(material)
	var overrides := {"position": body.global_position + profile.sound_offset}
	if material != null and not material.id.is_empty():
		overrides["tags"] = [material.id]
	SoundManager.emit_sound(step, body, gain, overrides)
	_record_footprint(body, hit)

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


func _query_ground_hit(body: CharacterBody3D) -> Dictionary:
	if body == null:
		return {}
	var space := body.get_world_3d().direct_space_state
	if space == null:
		return {}
	if profile != null:
		var water := WorldMaterials.query_water_body_at(space, body.global_position + profile.sound_offset)
		if water != null:
			var water_material := water.call("get_world_material") as WorldMaterial
			if water_material != null:
				return {"material": water_material, "effective": water_material, "position": body.global_position + profile.sound_offset, "normal": Vector3.UP, "footprint_ok": false}
	var from := body.global_position + Vector3.UP * 1.0
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0)
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [body.get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return {"material": null}
	var collider := hit.get("collider") as Node
	return {
		"material": WorldMaterials.query_assigned(collider),
		"effective": WorldMaterials.query(collider),
		"position": hit.get("position", body.global_position),
		"normal": hit.get("normal", Vector3.UP),
		"footprint_ok": true,
	}


## Every audible step leaves a trail record (for later visual/olfactory NPC
## detection and save/load). A visible decal is spawned only when the surface
## collects footprints; wet/dirty-foot bypass arrives with that condition.
func _record_footprint(body: CharacterBody3D, hit: Dictionary) -> void:
	_foot_side = not _foot_side
	var pos_v: Vector3 = hit.get("position", body.global_position)
	var normal_v: Vector3 = hit.get("normal", Vector3.UP)
	var vel := Vector2(body.velocity.x, body.velocity.z)
	var yaw := atan2(vel.x, vel.y) if vel.length() > 0.05 else body.rotation.y + PI
	var effective := hit.get("effective") as WorldMaterial
	var wet_level := 0.0
	var contaminant := &""
	var contaminant_level := 0.0
	if body.has_method("get_foot_contamination"):
		var contamination := body.call("get_foot_contamination") as Dictionary
		if contamination != null:
			contaminant = StringName(str(contamination.get("kind", "")))
			contaminant_level = clampf(float(contamination.get("level", 0.0)), 0.0, 1.0)
	elif body.has_method("get_wet_feet_level"):
		wet_level = clampf(float(body.call("get_wet_feet_level")), 0.0, 1.0)
		if wet_level > 0.02:
			contaminant = &"water"
			contaminant_level = wet_level
	if contaminant == &"water":
		wet_level = contaminant_level
	var surface_collects: bool = effective != null and effective.get("collects_footprints") == true
	var has_contaminant := contaminant != &"" and contaminant_level > 0.02
	var footprint_visible := bool(hit.get("footprint_ok", false)) and (surface_collects or has_contaminant)
	_footprints.append({
		"pos": pos_v,
		"normal": normal_v,
		"yaw": yaw,
		"side": _foot_side,
		"material_id": effective.id if effective != null else &"",
		"wetness": wet_level,
		"contaminant": contaminant,
		"contaminant_level": contaminant_level,
		"visible": footprint_visible,
		"time": Time.get_ticks_msec() / 1000.0,
	})
	# Wet/contaminated steps also deposit into the surface liquid mask.
	if has_contaminant:
		var liquid_sys := get_node_or_null("/root/SurfaceLiquid")
		if liquid_sys != null:
			liquid_sys.call("add_splat_liquid", pos_v, contaminant, 0.35 * contaminant_level, 0.16)
	while _footprints.size() > MAX_FOOTPRINT_RECORDS:
		_footprints.remove_at(0)
	if footprint_visible:
		var pool := get_node_or_null("/root/FootprintDecals")
		if pool != null:
			var tint := Color(0.12, 0.12, 0.12)
			var intensity := 1.0
			match contaminant:
				&"water":
					tint = Color(0.16, 0.17, 0.19)
					intensity = clampf(contaminant_level, 0.12, 1.0)
				&"mud":
					tint = Color(0.42, 0.28, 0.13)
					intensity = clampf(contaminant_level, 0.12, 1.0)
				&"blood":
					tint = Color(0.55, 0.06, 0.06)
					intensity = clampf(contaminant_level, 0.12, 1.0)
			pool.call("spawn_footprint", pos_v, normal_v, yaw, _foot_side, intensity, tint)


func get_footprint_records() -> Array:
	return _footprints.duplicate()


func clear_footprints() -> void:
	_footprints.clear()

func _get_body() -> CharacterBody3D:
	return get_parent() as CharacterBody3D
