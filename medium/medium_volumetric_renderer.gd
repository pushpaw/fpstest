class_name MediumVolumetricRenderer
extends Node3D

const VOLUME_SIZE := 24.0
## 32^3 (down from 48^3): native bake + upload cost scale with texel
## count, so this cuts rebake cost to ~30% with softer haze detail
## (smoke detail mainly comes from the puff renderer).
const RESOLUTION := 32
const REBAKE_INTERVAL := 2.0
const MOVE_THRESHOLD := 2.5

var _field: Node
var _mesh_instance: MeshInstance3D
var _material: ShaderMaterial
var _texture_rid: RID = RID()
var _texture_b_rid: RID = RID()
var _texture_prev_rid: RID = RID()
var _texture_b_prev_rid: RID = RID()
var _texture_box_min: Vector3 = Vector3.INF
var _blend_timer: float = 1.0
var _texture_light_rid: RID = RID()
var _box_min: Vector3 = Vector3.INF
var _rebake_timer: float = 0.0
var _rebake_last_ms: float = 0.0
var _rebake_avg_ms: float = 0.0
var _bake_last_ms: float = 0.0
var _upload_last_ms: float = 0.0


func _ready() -> void:
	_field = get_node_or_null("/root/MediumField")
	var box := BoxMesh.new()
	box.size = Vector3.ONE * VOLUME_SIZE
	var shader := Shader.new()
	shader.code = _shader_code()
	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.set_shader_parameter("volume_size", Vector3.ONE * VOLUME_SIZE)
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.name = "VolumeBox"
	_mesh_instance.mesh = box
	_mesh_instance.material_override = _material
	_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_instance.extra_cull_margin = VOLUME_SIZE
	add_child(_mesh_instance)
	_update_sun_uniforms()
	_rebake(true)


func _process(delta: float) -> void:
	if _mesh_instance != null and not _mesh_instance.visible:
		return
	if _field == null:
		_field = get_node_or_null("/root/MediumField")
		if _field == null:
			return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	_rebake_timer += delta
	_blend_timer += delta
	if _material != null:
		_material.set_shader_parameter("blend_factor", clampf(_blend_timer / REBAKE_INTERVAL, 0.0, 1.0))
	var snapped := _snapped_box_min(camera.global_position)
	if snapped != _box_min and (snapped.distance_to(_box_min) > MOVE_THRESHOLD or _rebake_timer >= REBAKE_INTERVAL):
		_box_min = snapped
	elif _rebake_timer >= REBAKE_INTERVAL:
		_box_min = snapped
	else:
		return
	_rebake_timer = 0.0
	_rebake(false)


func _snapped_box_min(center: Vector3) -> Vector3:
	var raw := center - Vector3.ONE * VOLUME_SIZE * 0.5
	var snap := VOLUME_SIZE / float(RESOLUTION) * 2.0
	return Vector3(
		floorf(raw.x / snap) * snap,
		floorf(raw.y / snap) * snap,
		floorf(raw.z / snap) * snap
	)


func _rebake(force: bool) -> void:
	var rebake_start := Time.get_ticks_usec()
	if _field == null or not _field.has_method("get_volume_texture_data"):
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	if _box_min == Vector3.INF or force:
		_box_min = _snapped_box_min(camera.global_position)
	var bake_start := Time.get_ticks_usec()
	var data: Variant = _field.call("get_volume_texture_data", _box_min, Vector3.ONE * VOLUME_SIZE, RESOLUTION)
	var bake_end := Time.get_ticks_usec()
	_bake_last_ms = float(bake_end - bake_start) / 1000.0
	if not (data is Array) or (data as Array).size() < 2:
		return
	var meshes: Array = data
	if not (meshes[0] is PackedByteArray) or not (meshes[1] is PackedByteArray):
		return
	var upload_start := Time.get_ticks_usec()
	var moved := _texture_box_min != _box_min
	var new_rid := _upload_volume_texture(meshes[0] as PackedByteArray, _texture_prev_rid)
	var new_b_rid := _upload_volume_texture(meshes[1] as PackedByteArray, _texture_b_prev_rid)
	if moved or _texture_rid == RID():
		_material.set_shader_parameter("volume_texture_prev", new_rid)
		_material.set_shader_parameter("volume_texture_b_prev", new_b_rid)
	else:
		_material.set_shader_parameter("volume_texture_prev", _texture_rid)
		_material.set_shader_parameter("volume_texture_b_prev", _texture_b_rid)
	_texture_rid = new_rid
	_texture_b_rid = new_b_rid
	_texture_box_min = _box_min
	_blend_timer = 0.0
	_material.set_shader_parameter("blend_factor", 0.0)
	_material.set_shader_parameter("volume_texture", _texture_rid)
	_material.set_shader_parameter("volume_texture_b", _texture_b_rid)
	if meshes.size() >= 3 and meshes[2] is PackedByteArray:
		_texture_light_rid = _upload_volume_texture(meshes[2] as PackedByteArray, _texture_light_rid, maxi(RESOLUTION / 2, 1))
		_material.set_shader_parameter("volume_light_texture", _texture_light_rid)
	_upload_last_ms = float(Time.get_ticks_usec() - upload_start) / 1000.0
	_material.set_shader_parameter("volume_min", _box_min)
	_mesh_instance.position = _box_min + Vector3.ONE * VOLUME_SIZE * 0.5
	var elapsed_ms := float(Time.get_ticks_usec() - rebake_start) / 1000.0
	_rebake_last_ms = elapsed_ms
	_rebake_avg_ms = _rebake_avg_ms * 0.8 + elapsed_ms * 0.2
	_update_sun_uniforms()


func _upload_volume_texture(bytes: PackedByteArray, rid: RID, res: int = RESOLUTION) -> RID:
	if bytes.size() != res * res * res * 4:
		return rid
	var slices: Array[Image] = []
	var slice_size := res * res * 4
	for z in res:
		var slice_image := Image.create_empty(res, res, false, Image.FORMAT_RGBA8)
		slice_image.set_data(res, res, false, Image.FORMAT_RGBA8, bytes.slice(z * slice_size, (z + 1) * slice_size))
		slices.append(slice_image)
	if rid == RID():
		return RenderingServer.texture_3d_create(Image.FORMAT_RGBA8, res, res, res, false, slices)
	RenderingServer.texture_3d_update(rid, slices)
	return rid


func _update_sun_uniforms() -> void:
	if _material == null:
		return
	var sun_dir := Vector3.UP
	for node in get_tree().get_nodes_in_group("illumination_lights"):
		var light := node as DirectionalLight3D
		if light != null and light.is_visible_in_tree():
			sun_dir = light.global_transform.basis.z.normalized()
			_material.set_shader_parameter("sun_dir_to_sun", sun_dir)
			_material.set_shader_parameter("sun_color", Color(light.light_color, 1.0) * light.light_energy)
			break
	if _field != null and _field.has_method("set_volume_sun"):
		_field.call("set_volume_sun", sun_dir)
	_push_volume_omnis()


func _push_volume_omnis() -> void:
	if _field == null or _box_min == Vector3.INF:
		return
	var center := _box_min + Vector3.ONE * VOLUME_SIZE * 0.5
	var candidates: Array = []
	for node in get_tree().get_nodes_in_group("illumination_lights"):
		var omni := node as OmniLight3D
		if omni != null and omni.is_visible_in_tree():
			candidates.append(omni)
	candidates.sort_custom(func(a: OmniLight3D, b: OmniLight3D) -> bool:
		return a.global_position.distance_squared_to(center) < b.global_position.distance_squared_to(center))
	var positions := PackedVector3Array()
	var colors := PackedVector3Array()
	var ranges := PackedFloat32Array()
	for i in mini(candidates.size(), 8):
		var omni := candidates[i] as OmniLight3D
		positions.append(omni.global_position)
		var c: Color = omni.light_color * omni.light_energy
		colors.append(Vector3(c.r, c.g, c.b))
		ranges.append(omni.omni_range)
	if _field.has_method("set_volume_omnis"):
		_field.call("set_volume_omnis", positions, colors, ranges)


func _shader_code() -> String:
	return """
shader_type spatial;
render_mode blend_mix, depth_draw_never, depth_test_disabled, cull_front, unshaded, fog_disabled;

uniform sampler3D volume_texture : repeat_disable, filter_linear;
uniform sampler3D volume_texture_b : repeat_disable, filter_linear;
uniform sampler3D volume_texture_prev : repeat_disable, filter_linear;
uniform sampler3D volume_texture_b_prev : repeat_disable, filter_linear;
uniform float blend_factor = 1.0;
uniform sampler3D volume_light_texture : repeat_disable, filter_linear;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec3 volume_min = vec3(0.0);
uniform vec3 volume_size = vec3(24.0);
uniform vec3 sun_dir_to_sun = vec3(0.0, 1.0, 0.0);
uniform vec3 sun_color = vec3(1.2, 1.15, 1.08);
uniform vec4 smoke_color = vec4(0.65, 0.65, 0.65, 1.0);
uniform vec4 fog_color = vec4(0.85, 0.88, 0.9, 1.0);
uniform vec4 dense_color = vec4(0.8, 0.75, 0.3, 1.0);
uniform vec4 carbon_color = vec4(0.75, 0.8, 0.85, 1.0);
uniform vec4 generic_color = vec4(0.7, 0.7, 0.72, 1.0);
uniform float step_count = 64.0;

varying vec3 world_pos;

float hash13(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash13(i), hash13(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(hash13(i + vec3(0.0, 1.0, 0.0)), hash13(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(hash13(i + vec3(0.0, 0.0, 1.0)), hash13(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(hash13(i + vec3(0.0, 1.0, 1.0)), hash13(i + vec3(1.0, 1.0, 1.0)), f.x), f.y),
		f.z);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 ro = CAMERA_POSITION_WORLD;
	vec3 rd = normalize(world_pos - ro);
	vec3 bmin = volume_min;
	vec3 bmax = volume_min + volume_size;
	vec3 inv = 1.0 / rd;
	vec3 t0s = (bmin - ro) * inv;
	vec3 t1s = (bmax - ro) * inv;
	vec3 tsm = min(t0s, t1s);
	vec3 tbg = max(t0s, t1s);
	float t_enter = max(max(tsm.x, tsm.y), tsm.z);
	float t_exit = min(min(tbg.x, tbg.y), tbg.z);
	t_enter = max(t_enter, 0.0);
	if (t_exit <= t_enter) {
		discard;
	}
	float depth = texture(depth_texture, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
	vec4 world = INV_VIEW_MATRIX * INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	vec3 scene_world = world.xyz / world.w;
	float scene_dist = distance(ro, scene_world);
	t_exit = min(t_exit, scene_dist);
	if (t_exit <= t_enter) {
		discard;
	}
	float march_len = t_exit - t_enter;
	float step_len = march_len / step_count;
	float cos_sun = dot(rd, sun_dir_to_sun);
	float phase = 0.35 + 0.65 * pow(max(cos_sun, 0.0), 3.0);
	vec3 accum = vec3(0.0);
	float transmittance = 1.0;
	for (int i = 0; i < 64; i++) {
		if (float(i) >= step_count || transmittance < 0.02) {
			break;
		}
		float t = t_enter + step_len * (float(i) + 0.5);
		vec3 p = ro + rd * t;
		vec3 uvw = (p - volume_min) / volume_size;
		vec4 sample_tex = mix(texture(volume_texture_prev, uvw), texture(volume_texture, uvw), blend_factor);
		vec4 sample_tex_b = mix(texture(volume_texture_b_prev, uvw), texture(volume_texture_b, uvw), blend_factor);
		vec3 sigmas = -log(1.0 - clamp(sample_tex.rgb, 0.0, 0.996)) / 0.35;
		float carbon_sigma = -log(1.0 - clamp(sample_tex_b.r, 0.0, 0.996)) / 0.35;
		float generic_sigma = -log(1.0 - clamp(sample_tex_b.g, 0.0, 0.996)) / 0.35;
		float detail = 0.7 + 0.6 * vnoise(p * 1.6);
		sigmas *= detail;
		carbon_sigma *= detail;
		generic_sigma *= detail;
		float sigma = sigmas.r + sigmas.g + sigmas.b + carbon_sigma + generic_sigma;
		float alpha = 1.0 - exp(-sigma * step_len);
		if (alpha > 0.001) {
			vec3 alb = (sigmas.r * smoke_color.rgb + sigmas.g * fog_color.rgb + sigmas.b * dense_color.rgb + carbon_sigma * carbon_color.rgb + generic_sigma * generic_color.rgb) / max(sigma, 0.0001);
			vec4 light_tex = texture(volume_light_texture, uvw);
			float sun_vis = light_tex.r;
			vec3 omni_baked = light_tex.gba * 2.0;
			vec3 emission = alb * (sun_color * phase * sun_vis * 0.9 + omni_baked * 0.5 + vec3(0.03, 0.032, 0.036));
			float heat_norm = clamp(-log(1.0 - clamp(sample_tex.a, 0.0, 0.996)) / 2.2, 0.0, 1.0);
			emission += vec3(1.0, 0.4, 0.08) * heat_norm * 4.0;
			accum += transmittance * alpha * emission;
		}
		transmittance *= exp(-sigma * step_len);
	}
	ALBEDO = accum;
	ALPHA = clamp(1.0 - transmittance, 0.0, 1.0);
}
"""
