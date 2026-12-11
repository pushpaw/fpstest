class_name MediumPuffRenderer
extends Node3D

const MAX_PUFFS := 384
const SPAWN_INTERVAL := 0.10
## Puff illumination sampling is shelved: it was both costly (per-puff
## lux queries with occlusion rays) and saturating to full bright.
## Puffs render at their stored/default brightness while disabled.
const USE_PUFF_ILLUMINATION := false

var _field: Node
var _multimesh: MultiMesh
var _puffs: Array = []
var _spawn_timer: float = 0.0
var _rng := RandomNumberGenerator.new()
var _illumination: Node
var _frame_idx: int = 0

func _ready() -> void:
	_rng.randomize()
	_field = get_node_or_null("/root/MediumField")
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var shader := Shader.new()
	shader.code = _shader_code()
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("puff_texture", _make_radial_texture())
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

func _shader_code() -> String:
	return """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

uniform sampler2D puff_texture : repeat_disable, filter_linear;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform float soft_distance : hint_range(0.05, 3.0) = 0.6;

varying float view_depth;

void vertex() {
	vec3 center = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float scale_x = length(MODELVIEW_MATRIX[0].xyz);
	float scale_y = length(MODELVIEW_MATRIX[1].xyz);
	vec3 billboard_pos = center + vec3(VERTEX.x * scale_x, VERTEX.y * scale_y, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(billboard_pos, 1.0);
	view_depth = -billboard_pos.z;
}

void fragment() {
	float raw_depth = texture(depth_texture, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	view_pos /= view_pos.w;
	float scene_depth = -view_pos.z;
	float soft = clamp((scene_depth - view_depth) / soft_distance, 0.0, 1.0);
	vec4 tex = texture(puff_texture, UV);
	ALBEDO = COLOR.rgb;
	ALPHA = COLOR.a * tex.a * soft;
}
"""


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
		var chance := clampf(emitter.emission_rate * SPAWN_INTERVAL * 1.05, 0.0, 1.0)
		if _rng.randf() > chance:
			continue
		var pos: Vector3 = emitter.global_position + Vector3(
			_rng.randf_range(-emitter.radius, emitter.radius) * 0.5,
			_rng.randf_range(-emitter.radius, emitter.radius) * 0.5,
			_rng.randf_range(-emitter.radius, emitter.radius) * 0.5
		)
		if bool(_field.call("is_solid_at", pos)):
			continue
		var vel: Vector3 = emitter.initial_velocity + _field.call("sample_velocity", pos)
		_puffs.append({
			"pos": pos,
			"vel": vel,
			"life": 0.0,
			"max_life": _rng.randf_range(3.5, 7.0),
			"scale": _rng.randf_range(0.8, 1.6) * (0.6 + emitter.radius),
			"material_id": emitter.material_id,
			"color": mat.color,
			"buoyancy": mat.buoyancy,
		})

func _update_puffs(delta: float) -> void:
	_frame_idx += 1
	var write_index := 0
	var i := 0
	if _illumination == null:
		_illumination = get_node_or_null("/root/Illumination")
	var bright_cache := {}
	while i < _puffs.size():
		var puff: Dictionary = _puffs[i]
		puff["life"] = float(puff["life"]) + delta
		if float(puff["life"]) >= float(puff["max_life"]):
			_puffs.remove_at(i)
			continue
		var pos: Vector3 = puff["pos"]
		var field_vel: Vector3 = _field.call("sample_velocity", pos)
		var heat: float = float(_field.call("sample_heat", pos))
		var vel: Vector3 = puff["vel"]
		var target: Vector3 = field_vel
		target.y += tanh(float(puff["buoyancy"])) * 1.0 + minf(heat, 2.0) * 0.35
		vel = vel.lerp(target, 1.0 - exp(-3.0 * delta))
		vel.x += _rng.randf_range(-0.6, 0.6) * delta
		vel.z += _rng.randf_range(-0.6, 0.6) * delta
		var trial := pos
		trial.x += vel.x * delta
		if not _field.call("is_solid_at", trial):
			pos.x = trial.x
		else:
			vel.x = 0.0
		trial = pos
		trial.z += vel.z * delta
		if not _field.call("is_solid_at", trial):
			pos.z = trial.z
		else:
			vel.z = 0.0
		trial = pos
		trial.y += vel.y * delta
		if not _field.call("is_solid_at", trial):
			pos.y = trial.y
		else:
			vel.y = 0.0
		puff["pos"] = pos
		puff["vel"] = vel
		_puffs[i] = puff
		var material_id := puff["material_id"] as StringName
		var density := float(_field.call("sample_gas", pos, material_id))
		var age_ratio := float(puff["life"]) / float(puff["max_life"])
		var fade := sin(clampf(age_ratio, 0.0, 1.0) * PI)
		var alpha := clampf(0.26 + sqrt(maxf(density, 0.0)) * 0.32, 0.0, 0.6) * fade
		var s := float(puff["scale"]) * (0.6 + age_ratio * 1.6)
		var basis := Basis(Vector3(s, 0, 0), Vector3(0, s, 0), Vector3(0, 0, s))
		_multimesh.set_instance_transform(write_index, Transform3D(basis, pos))
		var base_color: Color = puff["color"]
		var bright: float = float(puff.get("bright", 0.7))
		if USE_PUFF_ILLUMINATION and (i + _frame_idx) % 4 == 0:
			var cell_key := Vector3i(pos.round())
			var cached: float = bright_cache.get(cell_key, -1.0)
			if cached >= 0.0:
				bright = cached
			elif _illumination != null:
				var lux := float(_illumination.call("get_incident_lux", pos + Vector3(0.0, -0.35, 0.0), []))
				var ref := maxf(float(_illumination.get("reference_lux")), 0.001)
				bright = clampf(clampf(lux / ref, 0.0, 1.0) * 0.85, 0.05, 1.0)
				bright_cache[cell_key] = bright
			puff["bright"] = bright
		_multimesh.set_instance_color(write_index, Color(base_color.r * bright, base_color.g * bright, base_color.b * bright, alpha))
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
