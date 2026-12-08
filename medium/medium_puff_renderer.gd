class_name MediumPuffRenderer
extends Node3D

const MAX_PUFFS := 384
const SPAWN_INTERVAL := 0.07

var _field: Node
var _multimesh: MultiMesh
var _puffs: Array = []
var _spawn_timer: float = 0.0
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	_rng.randomize()
	_field = get_node_or_null("/root/MediumField")
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_texture = _make_radial_texture()
	mat.vertex_color_use_as_albedo = true
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	quad.material = mat
	_multimesh = MultiMesh.new()
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.use_colors = true
	_multimesh.mesh = quad
	_multimesh.instance_count = MAX_PUFFS
	var instance := MultiMeshInstance3D.new()
	instance.name = "Puffs"
	instance.multimesh = _multimesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	_clear_instances()

func _process(delta: float) -> void:
	if _field == null:
		_field = get_node_or_null("/root/MediumField")
		if _field == null:
			return
	_spawn_timer += delta
	if _spawn_timer >= SPAWN_INTERVAL:
		_spawn_timer = 0.0
		_spawn_puffs()
	_update_puffs(delta)

func _make_radial_texture() -> ImageTexture:
	var size := 128
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size, size) * 0.5
	for y in size:
		for x in size:
			var d := Vector2(x, y).distance_to(center) / (float(size) * 0.5)
			var a := clampf(1.0 - d, 0.0, 1.0)
			a = a * a
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(image)

func _spawn_puffs() -> void:
	for node in get_tree().get_nodes_in_group("medium_emitters"):
		var emitter := node as MediumEmitter
		if emitter == null or not emitter.active:
			continue
		var mat := _field.call("get_material", emitter.material_id) as GasMaterial
		if mat == null or mat.extinction <= 0.0:
			continue
		if _puffs.size() >= MAX_PUFFS:
			return
		var chance := clampf(emitter.emission_rate * SPAWN_INTERVAL * 1.5, 0.0, 1.0)
		if _rng.randf() > chance:
			continue
		var pos: Vector3 = emitter.global_position + Vector3(
			_rng.randf_range(-emitter.radius, emitter.radius) * 0.5,
			_rng.randf_range(-emitter.radius, emitter.radius) * 0.5,
			_rng.randf_range(-emitter.radius, emitter.radius) * 0.5
		)
		var vel: Vector3 = emitter.initial_velocity + _field.call("sample_velocity", pos)
		_puffs.append({
			"pos": pos,
			"vel": vel,
			"life": 0.0,
			"max_life": _rng.randf_range(2.5, 5.0),
			"scale": _rng.randf_range(0.8, 1.6) * (0.6 + emitter.radius),
			"material_id": emitter.material_id,
			"color": mat.color,
			"buoyancy": mat.buoyancy,
		})

func _update_puffs(delta: float) -> void:
	var write_index := 0
	var i := 0
	while i < _puffs.size():
		var puff: Dictionary = _puffs[i]
		puff["life"] = float(puff["life"]) + delta
		if float(puff["life"]) >= float(puff["max_life"]):
			_puffs.remove_at(i)
			continue
		var pos: Vector3 = puff["pos"]
		var field_vel: Vector3 = _field.call("sample_velocity", pos)
		var vel: Vector3 = puff["vel"]
		vel = vel.lerp(field_vel, clampf(delta * 1.5, 0.0, 1.0))
		vel.y += float(puff["buoyancy"]) * 0.25 * delta
		pos += vel * delta
		puff["pos"] = pos
		puff["vel"] = vel
		_puffs[i] = puff
		var material_id := puff["material_id"] as StringName
		var density := float(_field.call("sample_gas", pos, material_id))
		var age_ratio := float(puff["life"]) / float(puff["max_life"])
		var fade := sin(clampf(age_ratio, 0.0, 1.0) * PI)
		var alpha := clampf(density * 0.1, 0.0, 0.5) * fade
		var s := float(puff["scale"]) * (0.6 + age_ratio * 1.6)
		var basis := Basis(Vector3(s, 0, 0), Vector3(0, s, 0), Vector3(0, 0, s))
		_multimesh.set_instance_transform(write_index, Transform3D(basis, pos))
		var base_color: Color = puff["color"]
		_multimesh.set_instance_color(write_index, Color(base_color.r, base_color.g, base_color.b, alpha))
		write_index += 1
		i += 1
	for j in range(write_index, MAX_PUFFS):
		_multimesh.set_instance_transform(j, Transform3D(Basis.IDENTITY, Vector3(0, -100, 0)))
		_multimesh.set_instance_color(j, Color(1, 1, 1, 0))

func _clear_instances() -> void:
	if _multimesh == null:
		return
	for j in MAX_PUFFS:
		_multimesh.set_instance_transform(j, Transform3D(Basis.IDENTITY, Vector3(0, -100, 0)))
		_multimesh.set_instance_color(j, Color(1, 1, 1, 0))
