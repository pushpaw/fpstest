extends Node

const TICK_INTERVAL := 0.05
const MAX_CHUNKS_PER_FRAME := 10
const HEAT_DAMAGE_THRESHOLD := 1.0
const MATERIALS_DIR := "res://medium/materials"

var wind: Vector3 = Vector3.ZERO

var _materials: Dictionary = {}
var _blockers: Array[AABB] = []
var _water_aabbs: Array[AABB] = []
var _door_blockers: Array[AABB] = []
var _blocker_refresh_timer: float = 0.0
var _solver: Object = null
var _time: float = 0.0
var _tick_accum: float = 0.0
var _scent_accum: float = 0.0
var _chunk_budget: int = 2
var _wind_zones: Array = []
var _rng := RandomNumberGenerator.new()
var _wind_yaw: float = 0.6
var _wind_target_yaw: float = 0.6
var _gust_speed: float = 0.0
var _gust_timer: float = 8.0
var _shift_timer: float = 20.0
var _pending_injections: Array = []
var _emitters_cache: Array = []
var _emitter_refresh_timer: float = 0.0
var _last_door_blockers: Array[AABB] = []
## GDScript-side section timings (EMA ms) for _physics_process, exposed
## via get_debug_stats so the wrapper cost around the native tick is
## visible next to the native tick itself.
var _gd_weather_ms: float = 0.0
var _gd_blockers_ms: float = 0.0
var _gd_inject_ms: float = 0.0
var _gd_tick_ms: float = 0.0
var _gd_heat_ms: float = 0.0


func _ready() -> void:
	_rng.randomize()
	_solver = ClassDB.instantiate("MediumSolver") as Object
	if _solver == null:
		push_warning("MediumSolver native extension unavailable; medium field inert")
	_register_builtin_materials()
	get_tree().scene_changed.connect(_on_scene_changed)
	call_deferred("_scan_material_resources")
	call_deferred("_scan_blockers")
	var renderer := MediumPuffRenderer.new()
	renderer.name = "PuffRenderer"
	add_child(renderer)
	var volumetric := MediumVolumetricRenderer.new()
	volumetric.name = "VolumetricRenderer"
	add_child(volumetric)
	var fire_renderer := MediumFireRenderer.new()
	fire_renderer.name = "FireRenderer"
	add_child(fire_renderer)


func _on_scene_changed() -> void:
	if _solver != null:
		_solver.call("clear_chunks")
	_blockers.clear()
	_water_aabbs.clear()
	call_deferred("_scan_blockers")


func register_material(mat: GasMaterial) -> void:
	if mat == null or mat.id.is_empty():
		return
	_materials[mat.id] = mat
	if _solver != null:
		_solver.call("register_material", mat.id, mat.extinction, mat.buoyancy, _decay_from_half_life(mat.half_life_seconds), mat.diffusion_scale, mat.particle_transport)


func get_material(id: StringName) -> GasMaterial:
	var existing := _materials.get(id) as GasMaterial
	if existing != null:
		return existing
	var created := _make_default_material(id)
	_materials[id] = created
	if _solver != null:
		_solver.call("register_material", created.id, created.extinction, created.buoyancy, _decay_from_half_life(created.half_life_seconds), created.diffusion_scale, created.particle_transport)
	return created


func get_material_color(id: StringName) -> Color:
	return get_material(id).color


func _decay_from_half_life(half_life_seconds: float) -> float:
	if half_life_seconds <= 0.0:
		return 0.0
	return log(2.0) / half_life_seconds


func _register_builtin_materials() -> void:
	for id in [&"smoke", &"fog", &"dense_gas"]:
		get_material(id)


func _make_default_material(id: StringName) -> GasMaterial:
	var mat := GasMaterial.new()
	mat.id = id
	if id == &"smoke":
		mat.color = Color(0.65, 0.65, 0.65, 1.0)
		mat.extinction = 1.2
		mat.buoyancy = 0.5
		mat.half_life_seconds = 6.0
		mat.diffusion_scale = 1.0
	elif id == &"fog":
		mat.color = Color(0.85, 0.88, 0.9, 1.0)
		mat.extinction = 2.5
		mat.buoyancy = 0.0
		mat.half_life_seconds = 25.0
		mat.diffusion_scale = 0.6
	elif id == &"dense_gas":
		mat.color = Color(0.8, 0.75, 0.3, 1.0)
		mat.extinction = 0.8
		mat.buoyancy = -1.5
		mat.half_life_seconds = 5.0
		mat.diffusion_scale = 0.8
	elif String(id).begins_with("scent_"):
		mat.color = Color(1.0, 1.0, 1.0, 0.0)
		mat.extinction = 0.0
		mat.buoyancy = 0.05
		mat.half_life_seconds = 8.0
		mat.diffusion_scale = 0.7
	return mat


func _scan_material_resources() -> void:
	var dir := DirAccess.open(MATERIALS_DIR)
	if dir == null:
		return
	for file in dir.get_files():
		if not file.ends_with(".tres"):
			continue
		var res := load(MATERIALS_DIR + "/" + file) as GasMaterial
		if res != null:
			register_material(res)


func _scan_blockers() -> void:
	_blockers.clear()
	_water_aabbs.clear()
	var scene := get_tree().current_scene
	if scene != null:
		for body in scene.find_children("*", "StaticBody3D", true, false):
			var mat: Variant = body.call("get_assigned_world_material") if body.has_method("get_assigned_world_material") else null
			if mat is WorldMaterial and (mat as WorldMaterial).id == &"glass":
				continue
			for shape_node in body.find_children("*", "CollisionShape3D", true, false):
				_append_shape_aabb(shape_node as CollisionShape3D, _blockers)
		for water in scene.find_children("*", "WaterBody", true, false):
			for shape_node in water.find_children("*", "CollisionShape3D", true, false):
				_append_shape_aabb(shape_node as CollisionShape3D, _water_aabbs)
	if _solver != null:
		_collect_door_blockers()
		_last_door_blockers = _door_blockers.duplicate()
		_solver.call("set_blockers", _blockers, _water_aabbs, _door_blockers)
	_scan_wind_zones()


func _collect_door_blockers() -> void:
	_door_blockers.clear()
	for door in get_tree().get_nodes_in_group("doors"):
		var root := door.get_parent()
		if root == null:
			continue
		for shape_node in root.find_children("*", "CollisionShape3D", true, false):
			_append_shape_aabb(shape_node as CollisionShape3D, _door_blockers)


func _append_shape_aabb(shape_node: CollisionShape3D, out_list: Array[AABB]) -> void:
	if shape_node == null or shape_node.shape == null or shape_node.disabled:
		return
	var local := _shape_local_aabb(shape_node.shape)
	if local.size == Vector3.ZERO:
		return
	out_list.append(shape_node.global_transform * local)


func _shape_local_aabb(shape: Shape3D) -> AABB:
	if shape is BoxShape3D:
		var size := (shape as BoxShape3D).size
		return AABB(-size * 0.5, size)
	if shape is CylinderShape3D:
		var cyl := shape as CylinderShape3D
		return AABB(Vector3(-cyl.radius, -cyl.height * 0.5, -cyl.radius), Vector3(cyl.radius * 2.0, cyl.height, cyl.radius * 2.0))
	if shape is SphereShape3D:
		var r := (shape as SphereShape3D).radius
		return AABB(Vector3.ONE * -r, Vector3.ONE * r * 2.0)
	if shape is CapsuleShape3D:
		var cap := shape as CapsuleShape3D
		return AABB(Vector3(-cap.radius, -cap.height * 0.5, -cap.radius), Vector3(cap.radius * 2.0, cap.height, cap.radius * 2.0))
	return AABB()


func _physics_process(delta: float) -> void:
	var t_mark := Time.get_ticks_usec()
	_time += delta
	_update_weather(delta)
	var t_weather := Time.get_ticks_usec()
	if _solver == null:
		return
	_blocker_refresh_timer += delta
	if _blocker_refresh_timer >= 0.4:
		_blocker_refresh_timer = 0.0
		_collect_door_blockers()
		# Static blockers/water only change at scene scan; re-marshaling
		# them to native every 0.4 s is wasted work while doors are idle.
		if _door_blockers != _last_door_blockers:
			_last_door_blockers = _door_blockers.duplicate()
			_solver.call("set_blockers", _blockers, _water_aabbs, _door_blockers)
	var t_blockers := Time.get_ticks_usec()
	var injections: Array = []
	injections.append_array(_pending_injections)
	_pending_injections.clear()
	_emitter_refresh_timer += delta
	if _emitter_refresh_timer >= 1.0 or _emitters_cache.is_empty():
		_emitter_refresh_timer = 0.0
		_emitters_cache = get_tree().get_nodes_in_group("medium_emitters")
	for node in _emitters_cache:
		if not is_instance_valid(node):
			continue
		var emitter := node as MediumEmitter
		if emitter == null or not emitter.active:
			continue
		var envelope := 1.0
		if emitter.has_method("get_envelope"):
			envelope = float(emitter.call("get_envelope"))
		if envelope <= 0.0:
			emitter.queue_free()
			continue
		injections.append({
			"pos": emitter.global_position,
			"material": String(emitter.material_id),
			"amount": emitter.emission_rate * delta * envelope,
			"radius": emitter.radius,
			"velocity": emitter.initial_velocity,
			"heat": emitter.heat_rate * delta * envelope,
		})
	var t_inject := Time.get_ticks_usec()
	_scent_accum += delta
	if _scent_accum >= 0.5:
		injections.append_array(_collect_scent_injections(_scent_accum))
		_scent_accum = 0.0
		var stats_variant: Variant = _solver.call("get_debug_stats")
		if stats_variant is Dictionary:
			_chunk_budget = clampi(int(stats_variant.get("active_chunks", 0)) / 40, 2, MAX_CHUNKS_PER_FRAME)
	_solver.call("tick", delta, injections, wind, _chunk_budget)
	var t_tick := Time.get_ticks_usec()
	_apply_heat_damage(delta)
	var t_end := Time.get_ticks_usec()
	_gd_weather_ms = lerpf(_gd_weather_ms, float(t_weather - t_mark) / 1000.0, 0.05)
	_gd_blockers_ms = lerpf(_gd_blockers_ms, float(t_blockers - t_weather) / 1000.0, 0.05)
	_gd_inject_ms = lerpf(_gd_inject_ms, float(t_inject - t_blockers) / 1000.0, 0.05)
	_gd_tick_ms = lerpf(_gd_tick_ms, float(t_tick - t_inject) / 1000.0, 0.05)
	_gd_heat_ms = lerpf(_gd_heat_ms, float(t_end - t_tick) / 1000.0, 0.05)


func _scan_wind_zones() -> void:
	_wind_zones.clear()
	var scene := get_tree().current_scene
	if scene != null:
		for node in scene.find_children("*", "EnvironmentZone", true, false):
			var zone := node as EnvironmentZone
			if zone == null:
				continue
			var aabb := zone.global_transform * AABB(-zone.volume_size * 0.5, zone.volume_size)
			_wind_zones.append({
				"min": aabb.position,
				"max": aabb.position + aabb.size,
				"mult": zone.wind_speed_multiplier,
				"offset": deg_to_rad(zone.wind_direction_offset_degrees),
				"priority": zone.ambient_priority,
			})
	if _solver != null:
		_solver.call("set_wind_zones", _wind_zones)


func sample_wind(pos: Vector3) -> Vector3:
	var local := wind
	var best_priority := -2147483648
	var best_mult := -1.0
	var found := false
	for zone_data in _wind_zones:
		var mn: Vector3 = zone_data["min"]
		var mx: Vector3 = zone_data["max"]
		if pos.x < mn.x or pos.y < mn.y or pos.z < mn.z or pos.x > mx.x or pos.y > mx.y or pos.z > mx.z:
			continue
		var priority := int(zone_data["priority"])
		var mult := float(zone_data["mult"])
		if not found or priority > best_priority or (priority == best_priority and mult > best_mult):
			found = true
			best_priority = priority
			best_mult = mult
			local = (Basis(Vector3.UP, float(zone_data["offset"])) * wind) * mult
	return local


func _update_weather(delta: float) -> void:
	_gust_speed *= exp(-delta / 4.0)
	_gust_timer -= delta
	if _gust_timer <= 0.0:
		var bell := (_rng.randf() + _rng.randf() + _rng.randf()) / 3.0
		_gust_speed += 0.6 + bell * 3.2
		_gust_timer = _rng.randf_range(12.0, 30.0)
	_shift_timer -= delta
	if _shift_timer <= 0.0:
		var tri := (_rng.randf() + _rng.randf() + _rng.randf() - 1.5) / 1.5
		_wind_target_yaw += tri * deg_to_rad(150.0)
		_shift_timer = _rng.randf_range(15.0, 35.0)
	var wander := _rng.randf_range(-1.0, 1.0) * 0.22 * delta
	_wind_yaw += wander
	_wind_target_yaw += wander
	_wind_yaw = lerp_angle(_wind_yaw, _wind_target_yaw, clampf(delta * 0.6, 0.0, 1.0))
	var baseline := 0.22 + 0.13 * sin(_time * 0.13)
	var speed := clampf(maxf(baseline, 0.0) + _gust_speed, 0.0, 4.0)
	wind = Vector3(sin(_wind_yaw), 0.0, cos(_wind_yaw)) * speed


func _collect_scent_injections(dt: float) -> Array:
	var result: Array = []
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player != null and player.has_method("is_alive") and bool(player.call("is_alive")):
		result.append({
			"pos": player.global_position + Vector3(0.0, -0.6, 0.0),
			"material": "scent_player",
			"amount": 0.9 * dt,
			"radius": 0.5,
			"velocity": Vector3.ZERO,
			"heat": 0.0,
		})
	for node in get_tree().get_nodes_in_group("entities"):
		var entity := node as Entity
		if entity == null:
			continue
		var rate := 0.08 if entity.is_dead() else 0.35
		result.append({
			"pos": entity.global_position + Vector3(0.0, -0.6, 0.0),
			"material": "scent_" + str(entity.get_save_id()),
			"amount": rate * dt,
			"radius": 0.5,
			"velocity": Vector3.ZERO,
			"heat": 0.0,
		})
	return result


func inject(pos: Vector3, material_id: StringName, amount: float, radius: float, velocity: Vector3, heat_amount: float) -> void:
	get_material(material_id)
	_pending_injections.append({
		"pos": pos,
		"material": String(material_id),
		"amount": amount,
		"radius": radius,
		"velocity": velocity,
		"heat": heat_amount,
	})


func sample_gas(pos: Vector3, material_id: StringName) -> float:
	if _solver == null:
		return 0.0
	get_material(material_id)
	return float(_solver.call("sample_gas", pos, String(material_id)))


func sample_heat(pos: Vector3) -> float:
	if _solver == null:
		return 0.0
	return float(_solver.call("sample_heat", pos))


func sample_velocity(pos: Vector3) -> Vector3:
	if _solver == null:
		return Vector3.ZERO
	var result: Variant = _solver.call("sample_velocity", pos)
	return result if result is Vector3 else Vector3.ZERO


func is_solid_at(pos: Vector3) -> bool:
	if _solver == null:
		return false
	return bool(_solver.call("is_solid_at", pos))


## One-call puff sample: [velocity, heat, density] for a material.
## Puff update needs all three at the same point; batching avoids three
## GDScript-call round trips per puff per frame.
func sample_puff_state(pos: Vector3, material_id: StringName) -> Array:
	if _solver == null:
		return [Vector3.ZERO, 0.0, 0.0]
	var vel: Variant = _solver.call("sample_velocity", pos)
	var heat := float(_solver.call("sample_heat", pos))
	var density := float(_solver.call("sample_gas", pos, String(material_id)))
	return [vel if vel is Vector3 else Vector3.ZERO, heat, density]


func sample_visible_density(pos: Vector3) -> float:
	if _solver == null:
		return 0.0
	return float(_solver.call("sample_visible_density", pos))


func integrate_optical_depth(from: Vector3, to: Vector3) -> float:
	if _solver == null:
		return 0.0
	return float(_solver.call("integrate_optical_depth", from, to))


func get_volume_texture_data(box_min: Vector3, box_size: Vector3, resolution: int) -> Array:
	if _solver == null:
		return [PackedByteArray(), PackedByteArray(), PackedByteArray()]
	var result: Variant = _solver.call("get_volume_texture_data", box_min, box_size, resolution)
	return result if result is Array else [PackedByteArray(), PackedByteArray(), PackedByteArray()]


## Fire field (native): ground fuel deposits, ignition, and the
## active burning-cell list consumed by FireRenderer. Fuel splash
## amounts mirror SurfaceLiquid mask concentrations (~0-1.5).
func add_fuel(pos: Vector3, amount: float, radius: float) -> void:
	if _solver != null and amount != 0.0:
		# Medium cells are 0.25 m: a mask splat radius (0.05-0.07 m) can
		# miss every cell center, so widen the deposit to guarantee the
		# nearest cell receives it.
		_solver.call("add_fuel", pos, amount, maxf(radius, 0.28))


func ignite_at(pos: Vector3, radius: float, strength: float) -> void:
	if _solver != null:
		_solver.call("ignite_at", pos, radius, strength)


func get_active_fires() -> Array:
	if _solver == null:
		return [[], []]
	var result: Variant = _solver.call("get_active_fires")
	return result if result is Array and result.size() >= 2 else [[], []]


func set_volume_sun(dir: Vector3) -> void:
	if _solver != null:
		_solver.call("set_sun_direction", dir)


func set_volume_omnis(positions: PackedVector3Array, colors: PackedVector3Array, ranges: PackedFloat32Array) -> void:
	if _solver != null:
		_solver.call("set_volume_omnis", positions, colors, ranges)


func get_debug_stats() -> Dictionary:
	var stats: Dictionary = {"active_chunks": 0, "materials": _materials.size(), "time": _time, "wind": wind, "tick_ms": 0.0, "tick_avg_ms": 0.0, "tick_max_ms": 0.0, "chunks_updated": 0, "cells_active": 0}
	if _solver != null:
		var result: Variant = _solver.call("get_debug_stats")
		if result is Dictionary:
			stats = result
	var renderer := get_node_or_null("VolumetricRenderer")
	if renderer != null:
		stats["rebake_ms"] = float(renderer.get("_rebake_last_ms"))
		stats["rebake_avg_ms"] = float(renderer.get("_rebake_avg_ms"))
		stats["rebake_bake_ms"] = float(renderer.get("_bake_last_ms"))
		stats["rebake_upload_ms"] = float(renderer.get("_upload_last_ms"))
	stats["gd_weather_ms"] = _gd_weather_ms
	stats["gd_blockers_ms"] = _gd_blockers_ms
	stats["gd_inject_ms"] = _gd_inject_ms
	stats["gd_tick_ms"] = _gd_tick_ms
	stats["gd_heat_ms"] = _gd_heat_ms
	stats["voxel_size"] = 0.25
	stats["chunks_per_frame"] = _chunk_budget
	return stats


func _apply_heat_damage(dt: float) -> void:
	var player := get_tree().get_first_node_in_group("player") as Node3D
	_damage_if_hot(player, dt)
	for node in get_tree().get_nodes_in_group("entities"):
		_damage_if_hot(node as Node3D, dt)


func _damage_if_hot(target: Node3D, dt: float) -> void:
	if target == null or not is_instance_valid(target):
		return
	if target.has_method("is_alive") and not bool(target.call("is_alive")):
		return
	if not target.has_method("take_damage"):
		return
	var heat := sample_heat(target.global_position + Vector3(0.0, -0.8, 0.0))
	if heat <= HEAT_DAMAGE_THRESHOLD:
		return
	var dps := clampf((heat - HEAT_DAMAGE_THRESHOLD) * 5.0, 0.0, 25.0)
	target.call("take_damage", dps * dt, null)


func get_save_data() -> Dictionary:
	var chunk_records: Array = []
	if _solver != null:
		var serialized: Variant = _solver.call("serialize_chunks")
		if serialized is Array:
			for rec in serialized:
				if not (rec is Dictionary):
					continue
				var mats := {}
				var rec_mats: Dictionary = rec.get("materials", {})
				for id in rec_mats.keys():
					mats[str(id)] = Marshalls.raw_to_base64(rec_mats[id])
				var out_rec := {
					"coord": rec.get("coord", [0, 0, 0]),
					"materials": mats,
					"heat": Marshalls.raw_to_base64(rec.get("heat", PackedByteArray())),
					"vel_x": Marshalls.raw_to_base64(rec.get("vel_x", PackedByteArray())),
					"vel_y": Marshalls.raw_to_base64(rec.get("vel_y", PackedByteArray())),
					"vel_z": Marshalls.raw_to_base64(rec.get("vel_z", PackedByteArray())),
				}
				if rec.has("fuel"):
					out_rec["fuel"] = Marshalls.raw_to_base64(rec.get("fuel", PackedByteArray()))
				if rec.has("burn"):
					out_rec["burn"] = Marshalls.raw_to_base64(rec.get("burn", PackedByteArray()))
				chunk_records.append(out_rec)
	var mat_records: Array = []
	for id in _materials.keys():
		var m := get_material(id)
		mat_records.append({
			"id": str(id),
			"extinction": m.extinction,
			"buoyancy": m.buoyancy,
			"half_life": m.half_life_seconds,
			"diffusion_scale": m.diffusion_scale,
			"color": [m.color.r, m.color.g, m.color.b, m.color.a],
		})
	return {"chunks": chunk_records, "materials": mat_records, "wind": [wind.x, wind.y, wind.z], "wind_state": {"yaw": _wind_yaw, "target_yaw": _wind_target_yaw, "gust_speed": _gust_speed, "gust_timer": _gust_timer, "shift_timer": _shift_timer}, "time": _time}


func apply_save_data(data: Dictionary) -> void:
	if data.is_empty() or _solver == null:
		return
	_scan_blockers()
	var mat_records: Variant = data.get("materials", [])
	if mat_records is Array:
		for rec in mat_records:
			if not (rec is Dictionary):
				continue
			var m := GasMaterial.new()
			m.id = StringName(str(rec.get("id", "")))
			m.extinction = float(rec.get("extinction", 0.0))
			m.buoyancy = float(rec.get("buoyancy", 0.0))
			if rec.has("half_life"):
				m.half_life_seconds = float(rec.get("half_life", 12.0))
			elif rec.has("decay"):
				var old_decay := float(rec.get("decay", 0.05))
				m.half_life_seconds = log(2.0) / old_decay if old_decay > 0.0 else 0.0
			m.diffusion_scale = float(rec.get("diffusion_scale", 1.0))
			var col: Array = rec.get("color", [1.0, 1.0, 1.0, 1.0])
			if col.size() >= 4:
				m.color = Color(float(col[0]), float(col[1]), float(col[2]), float(col[3]))
			register_material(m)
	var wind_arr: Array = data.get("wind", [0.0, 0.0, 0.0])
	if wind_arr.size() >= 3:
		wind = Vector3(float(wind_arr[0]), float(wind_arr[1]), float(wind_arr[2]))
	var wind_state: Variant = data.get("wind_state", {})
	if wind_state is Dictionary:
		_wind_yaw = float(wind_state.get("yaw", _wind_yaw))
		_wind_target_yaw = float(wind_state.get("target_yaw", _wind_yaw))
		_gust_speed = float(wind_state.get("gust_speed", 0.0))
		_gust_timer = float(wind_state.get("gust_timer", 8.0))
		_shift_timer = float(wind_state.get("shift_timer", 20.0))
	_time = float(data.get("time", 0.0))
	var chunk_records: Variant = data.get("chunks", [])
	if not (chunk_records is Array):
		return
	var decoded: Array = []
	for rec in chunk_records:
		if not (rec is Dictionary):
			continue
		var mats := {}
		var rec_mats: Dictionary = rec.get("materials", {})
		for id in rec_mats.keys():
			mats[id] = Marshalls.base64_to_raw(str(rec_mats[id]))
		var out_rec := {
			"coord": rec.get("coord", [0, 0, 0]),
			"materials": mats,
			"heat": Marshalls.base64_to_raw(str(rec.get("heat", ""))),
			"vel_x": Marshalls.base64_to_raw(str(rec.get("vel_x", ""))),
			"vel_y": Marshalls.base64_to_raw(str(rec.get("vel_y", ""))),
			"vel_z": Marshalls.base64_to_raw(str(rec.get("vel_z", ""))),
		}
		if str(rec.get("fuel", "")) != "":
			out_rec["fuel"] = Marshalls.base64_to_raw(str(rec.get("fuel", "")))
		if str(rec.get("burn", "")) != "":
			out_rec["burn"] = Marshalls.base64_to_raw(str(rec.get("burn", "")))
		decoded.append(out_rec)
	_solver.call("apply_chunks", decoded)
