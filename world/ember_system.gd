extends Node
## Ember particles for all flames (burning combustibles and lit torches).
## Two pooled MultiMesh point sets updated on the CPU:
## - Rising embers: small glowing points that drift up lazily and
##   chaotically (sinusoidal sway) and fade out over a few seconds.
## - Spitting embers: larger, brighter points occasionally ejected on a
##   ballistic arc; they vanish on surface contact and can ignite the
##   flammable object they land on.
## Spawn rates scale with flame strength (burn intensity / torch flicker).

const RISING_POOL := 384
const SPIT_POOL := 128
const SPIT_GRAVITY := 9.8
## Direct ember contact only ignites readily-flammable things; low-
## flammability materials (wood, corpses) need sustained exposure.
const EMBER_MIN_FLAMMABILITY := 0.5
const HOT_COLOR := Color(1.0, 0.62, 0.18)
const COOL_COLOR := Color(0.55, 0.12, 0.02)
const HIDDEN_POS := Vector3(0.0, -999.0, 0.0)

var _time: float = 0.0
var _rising_mm: MultiMesh
var _spit_mm: MultiMesh
var _rising: Array = []
var _spit: Array = []
var _rising_cursor: int = 0
var _spit_cursor: int = 0


func _ready() -> void:
	_rising_mm = _make_pool(RISING_POOL, "RisingEmbers")
	_spit_mm = _make_pool(SPIT_POOL, "SpittingEmbers")
	for i in RISING_POOL:
		_rising.append(_blank())
	for i in SPIT_POOL:
		_spit.append(_blank())


func _make_pool(count: int, node_name: String) -> MultiMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = 6
	mesh.rings = 3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(1.0, 1.0, 1.0)
	mesh.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = count
	var inst := MultiMeshInstance3D.new()
	inst.name = node_name
	inst.multimesh = mm
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(inst)
	for i in count:
		mm.set_instance_transform(i, Transform3D(Basis(), HIDDEN_POS))
		mm.set_instance_color(i, HOT_COLOR)
	return mm


func _blank() -> Dictionary:
	return {"active": false, "pos": Vector3.ZERO, "vel": Vector3.ZERO, "age": 0.0, "life": 1.0, "phase": 0.0, "scale": 0.01, "rise": 0.4}


func _physics_process(delta: float) -> void:
	_time += delta
	_emit_from_sources(delta)
	_update_rising(delta)
	_update_spitting(delta)


func _flame_sources() -> Array:
	var sources: Array = []
	var burning_owners: Array = []
	for node in get_tree().get_nodes_in_group("combustibles"):
		var comp := node as CombustibleComponent
		if comp == null or not comp.is_burning():
			continue
		var owner := comp.owner_node()
		burning_owners.append(owner)
		var pos := comp.owner_pos() + Vector3.UP * comp.visual_size * 0.6
		sources.append({"pos": pos, "strength": comp.intensity, "size": comp.visual_size, "spit": true})
	for node in get_tree().get_nodes_in_group("illumination_lights"):
		var light := node as OmniLight3D
		if light == null or not light.visible:
			continue
		var script := light.get_script() as GDScript
		if script == null or not script.resource_path.ends_with("torch_flicker.gd"):
			continue
		if _has_ancestor_in(light, burning_owners):
			continue
		var tip := light.get_parent().get_node_or_null("Tip") as Node3D
		var pos := tip.global_position if tip != null else light.global_position + Vector3.UP * 0.3
		var strength := clampf(light.light_energy / 1.2, 0.2, 1.15)
		sources.append({"pos": pos, "strength": strength, "size": 0.3, "spit": false})
	return sources


func _has_ancestor_in(node: Node, candidates: Array) -> bool:
	var current: Node = node
	while current != null:
		if candidates.has(current):
			return true
		current = current.get_parent()
	return false


func _emit_from_sources(delta: float) -> void:
	for source in _flame_sources():
		var data := source as Dictionary
		var pos: Vector3 = data.get("pos", Vector3.ZERO)
		var strength := float(data.get("strength", 0.0))
		var size := float(data.get("size", 0.3))
		var rising_rate := 16.0 * strength * (0.4 + size)
		for i in _poisson_count(rising_rate, delta):
			spawn_rising(pos, size, strength)
		# Torches shed rising embers only; spitting is for burning objects.
		if bool(data.get("spit", true)):
			var spit_rate := 0.5 * strength
			for i in _poisson_count(spit_rate, delta):
				spawn_spitting(pos, _spit_velocity(), strength)


func _poisson_count(rate: float, delta: float) -> int:
	var expected := rate * delta
	var count := int(expected)
	if randf() < expected - float(count):
		count += 1
	return count


func spawn_rising(pos: Vector3, size: float, strength: float = 1.0) -> void:
	var e := _rising[_rising_cursor] as Dictionary
	_rising_cursor = (_rising_cursor + 1) % RISING_POOL
	var angle := randf() * TAU
	var dist := randf() * size * 0.35
	e["active"] = true
	e["pos"] = pos + Vector3(cos(angle) * dist, 0.0, sin(angle) * dist)
	e["vel"] = Vector3.ZERO
	e["age"] = 0.0
	e["life"] = randf_range(2.0, 5.0)
	e["phase"] = randf() * TAU
	e["scale"] = randf_range(0.004, 0.009) * (0.7 + size) * (0.55 + 0.55 * strength)
	e["rise"] = randf_range(0.25, 0.6)


func spawn_spitting(pos: Vector3, velocity: Vector3, strength: float = 1.0) -> void:
	var e := _spit[_spit_cursor] as Dictionary
	_spit_cursor = (_spit_cursor + 1) % SPIT_POOL
	e["active"] = true
	e["pos"] = pos
	e["vel"] = velocity
	e["age"] = 0.0
	e["life"] = 3.5
	e["phase"] = randf() * TAU
	e["scale"] = randf_range(0.014, 0.028) * (0.65 + 0.45 * strength)
	e["rise"] = 0.0


func _spit_velocity() -> Vector3:
	var dir := Vector3(randf_range(-0.45, 0.45), randf_range(0.8, 1.3), randf_range(-0.45, 0.45)).normalized()
	return dir * randf_range(1.6, 3.2)


func _update_rising(delta: float) -> void:
	for i in _rising.size():
		var e := _rising[i] as Dictionary
		if not bool(e.get("active", false)):
			continue
		e["age"] = float(e["age"]) + delta
		var life := float(e["life"])
		if float(e["age"]) >= life:
			e["active"] = false
			_rising_mm.set_instance_transform(i, Transform3D(Basis(), HIDDEN_POS))
			continue
		var phase := float(e["phase"])
		var sway := Vector3(sin(_time * 2.1 + phase), 0.0, cos(_time * 1.7 + phase * 1.3)) * 0.18
		var extra := sin(_time * 3.1 + phase * 2.0) * 0.06
		var vel := sway + Vector3(0.0, float(e["rise"]) + extra, 0.0)
		e["vel"] = vel
		e["pos"] = (e["pos"] as Vector3) + vel * delta
		var t := float(e["age"]) / life
		var scale := float(e["scale"]) * (1.0 - smoothstep(0.7, 1.0, t))
		var col := HOT_COLOR.lerp(COOL_COLOR, t)
		var pos: Vector3 = e["pos"]
		_rising_mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * maxf(scale, 0.0001)), pos))
		_rising_mm.set_instance_color(i, col)


func _update_spitting(delta: float) -> void:
	var space := get_tree().root.get_world_3d().direct_space_state
	for i in _spit.size():
		var e := _spit[i] as Dictionary
		if not bool(e.get("active", false)):
			continue
		e["age"] = float(e["age"]) + delta
		var vel: Vector3 = e["vel"]
		vel.y -= SPIT_GRAVITY * delta
		e["vel"] = vel
		var pos: Vector3 = e["pos"]
		var new_pos := pos + vel * delta
		var dead := false
		if float(e["age"]) > 0.08:
			var query := PhysicsRayQueryParameters3D.create(pos, new_pos)
			query.collision_mask = 1
			query.collide_with_areas = false
			query.collide_with_bodies = true
			var hit := space.intersect_ray(query)
			if not hit.is_empty():
				_try_ignite_at(hit.get("position", new_pos))
				dead = true
		if float(e["age"]) >= float(e["life"]):
			dead = true
		if dead:
			e["active"] = false
			_spit_mm.set_instance_transform(i, Transform3D(Basis(), HIDDEN_POS))
			continue
		e["pos"] = new_pos
		var scale := float(e["scale"])
		var flick := 0.85 + 0.3 * sin(_time * 31.0 + float(e["phase"]) * 7.0)
		_spit_mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * scale * flick), new_pos))
		_spit_mm.set_instance_color(i, Color(1.0, 0.72, 0.3))


func _try_ignite_at(point: Vector3) -> void:
	# Ground fuel field (native fire system): embers also ignite
	# deposited fuel cells directly, independent of puddle actors.
	var field := get_node_or_null("/root/MediumField")
	if field != null and field.has_method("ignite_at"):
		field.call("ignite_at", point, 0.6, 1.0)
	var best: CombustibleComponent = null
	var best_dist := INF
	for node in get_tree().get_nodes_in_group("combustibles"):
		var comp := node as CombustibleComponent
		if comp == null or comp.ignited or comp.is_spent or comp.flammability < EMBER_MIN_FLAMMABILITY:
			continue
		# A lit torch's own embers must not ignite its fuel component.
		if _owner_has_lit_flame(comp.owner_node()):
			continue
		var sample := comp.owner_pos() + Vector3.UP * 0.3
		var d := sample.distance_to(point)
		if d < best_dist and d < 0.35 + comp.visual_size * 0.6:
			best_dist = d
			best = comp
	if best != null:
		best.ignite()


func _owner_has_lit_flame(owner: Node) -> bool:
	if owner == null:
		return false
	for node in owner.find_children("*", "TorchFlame", true, false):
		var flame := node as TorchFlame
		if flame != null and flame.lit:
			return true
	return false


func active_rising_count() -> int:
	var total := 0
	for e in _rising:
		if bool((e as Dictionary).get("active", false)):
			total += 1
	return total


func active_spitting_count() -> int:
	var total := 0
	for e in _spit:
		if bool((e as Dictionary).get("active", false)):
			total += 1
	return total
