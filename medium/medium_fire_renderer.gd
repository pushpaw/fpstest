class_name MediumFireRenderer
extends Node3D
## Global renderer for the native fire field: one MultiMesh of
## shader-animated flame billboards fed by MediumSolver burning
## cells, plus a pooled set of clustered shadowless omni lights
## (max 8). No per-flame nodes — cost scales with active cells in
## one buffer upload, not with scene node count.

const MAX_INSTANCES := 2048
const MAX_LIGHTS := 8
const CLUSTER_RADIUS := 3.5
const HIDDEN_POS := Vector3(0.0, -100.0, 0.0)

var _field: Node
var _multimesh: MultiMesh
var _lights: Array[OmniLight3D] = []
var _toggle: bool = false
var _prev_count: int = 0


func _ready() -> void:
	_field = get_node_or_null("/root/MediumField")
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var shader := Shader.new()
	shader.code = _shader_code()
	var mat := ShaderMaterial.new()
	mat.shader = shader
	quad.material = mat
	_multimesh = MultiMesh.new()
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.use_colors = true
	_multimesh.mesh = quad
	_multimesh.instance_count = MAX_INSTANCES
	var instance := MultiMeshInstance3D.new()
	instance.name = "Fires"
	instance.multimesh = _multimesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.extra_cull_margin = 64.0
	add_child(instance)
	for i in MAX_INSTANCES:
		_multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, HIDDEN_POS))
		_multimesh.set_instance_color(i, Color(0, 0, 0, 0))
	for i in MAX_LIGHTS:
		var light := OmniLight3D.new()
		light.name = "FireLight%d" % i
		light.light_color = Color(1.0, 0.45, 0.12)
		light.omni_range = 7.0
		light.shadow_enabled = false
		light.light_energy = 0.0
		light.visible = false
		add_child(light)
		_lights.append(light)


func _process(_delta: float) -> void:
	# Poll + upload at 30 Hz; shader TIME animation stays smooth.
	_toggle = not _toggle
	if _toggle:
		return
	if _field == null:
		_field = get_node_or_null("/root/MediumField")
		if _field == null:
			return
	var data: Array = _field.call("get_active_fires")
	if data.size() < 2:
		return
	var positions: PackedVector3Array = data[0]
	var intensities: PackedFloat32Array = data[1]
	var count := mini(mini(positions.size(), intensities.size()), MAX_INSTANCES)
	for i in count:
		var pos: Vector3 = positions[i]
		var inten := clampf(float(intensities[i]), 0.0, 3.0)
		var seed := fposmod(sin(pos.x * 12.9898 + pos.z * 78.233 + pos.y * 37.719) * 43758.5453, 1.0)
		var w := 0.55 * (0.7 + inten * 0.25)
		var h := 0.9 * (0.5 + inten * 0.45)
		var basis := Basis(Vector3(w, 0, 0), Vector3(0, h, 0), Vector3(0, 0, 1))
		_multimesh.set_instance_transform(i, Transform3D(basis, pos + Vector3.UP * 0.18))
		_multimesh.set_instance_color(i, Color(seed, seed, seed, inten / 3.0))
	for j in range(count, _prev_count):
		_multimesh.set_instance_transform(j, Transform3D(Basis.IDENTITY, HIDDEN_POS))
		_multimesh.set_instance_color(j, Color(0, 0, 0, 0))
	_prev_count = count
	_update_lights(positions, intensities, count)


func _update_lights(positions: PackedVector3Array, intensities: PackedFloat32Array, count: int) -> void:
	var clusters: Array = []
	for i in count:
		var pos: Vector3 = positions[i]
		var inten := float(intensities[i])
		var best := -1
		var best_d := CLUSTER_RADIUS * CLUSTER_RADIUS
		for c in clusters.size():
			var cc: Dictionary = clusters[c]
			var d: float = pos.distance_squared_to(cc["pos"])
			if d < best_d:
				best_d = d
				best = c
		if best < 0:
			if clusters.size() < MAX_LIGHTS:
				clusters.append({"pos": pos, "weight": inten, "sum": pos * inten})
			elif not clusters.is_empty():
				# Fold overflow cells into the strongest existing cluster.
				var strongest := 0
				for c in clusters.size():
					if float(clusters[c]["weight"]) > float(clusters[strongest]["weight"]):
						strongest = c
				var cc2: Dictionary = clusters[strongest]
				cc2["pos"] = (cc2["sum"] as Vector3 + pos * inten) / (float(cc2["weight"]) + inten + 0.001)
				cc2["sum"] = (cc2["sum"] as Vector3) + pos * inten
				cc2["weight"] = float(cc2["weight"]) + inten
				clusters[strongest] = cc2
		else:
			var cc3: Dictionary = clusters[best]
			var new_weight := float(cc3["weight"]) + inten
			cc3["sum"] = (cc3["sum"] as Vector3) + pos * inten
			cc3["pos"] = (cc3["sum"] as Vector3) / maxf(new_weight, 0.001)
			cc3["weight"] = new_weight
			clusters[best] = cc3
	var t := Time.get_ticks_msec() * 0.001
	for i in _lights.size():
		var light := _lights[i]
		if i < clusters.size():
			var cc4: Dictionary = clusters[i]
			var weight := float(cc4["weight"])
			light.global_position = (cc4["pos"] as Vector3) + Vector3.UP * 0.5
			var flick := 0.85 + 0.3 * sin(t * 11.0 + float(i) * 1.7)
			light.light_energy = clampf(0.35 + weight * 0.08, 0.0, 2.5) * flick
			light.visible = true
		else:
			light.light_energy = 0.0
			light.visible = false


func _shader_code() -> String:
	return """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, fog_disabled;

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform float soft_distance : hint_range(0.05, 3.0) = 0.6;

varying float view_depth;
varying float seed_v;
varying float inten_v;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash12(i), hash12(i + vec2(1.0, 0.0)), f.x),
		mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), f.x),
		f.y);
}

void vertex() {
	vec3 center = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float scale_x = length(MODELVIEW_MATRIX[0].xyz);
	float scale_y = length(MODELVIEW_MATRIX[1].xyz);
	vec3 billboard_pos = center + vec3(VERTEX.x * scale_x, VERTEX.y * scale_y, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(billboard_pos, 1.0);
	view_depth = -billboard_pos.z;
	seed_v = COLOR.r * 137.0;
	inten_v = COLOR.a;
}

void fragment() {
	float raw_depth = texture(depth_texture, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	view_pos /= view_pos.w;
	float scene_depth = -view_pos.z;
	float soft = clamp((scene_depth - view_depth) / soft_distance, 0.0, 1.0);
	float h = 1.0 - UV.y;
	float sway = sin(TIME * 2.3 + seed_v + h * 3.5) * 0.09 * h + (vnoise(vec2(seed_v, TIME * 0.7)) - 0.5) * 0.12 * h;
	float u = UV.x - 0.5 + sway;
	float half_w = 0.30 * pow(max(1.0 - h, 0.0), 0.65) + 0.02;
	float d = abs(u) / half_w;
	float n = vnoise(vec2(UV.x * 3.0 + seed_v, h * 2.5 - TIME * 1.9));
	float n2 = vnoise(vec2(UV.x * 7.0 - seed_v, h * 5.0 - TIME * 3.1));
	float flame = smoothstep(1.0, 0.15, d + (n - 0.5) * 0.8 + (n2 - 0.5) * 0.35 + h * 0.6);
	vec3 deep = vec3(0.85, 0.22, 0.02);
	vec3 mid = vec3(1.0, 0.52, 0.07);
	vec3 hot = vec3(1.0, 0.85, 0.42);
	float tcol = clamp(flame * 0.75 + (1.0 - h) * 0.45, 0.0, 1.0);
	vec3 col = mix(deep, mid, smoothstep(0.0, 0.55, tcol));
	col = mix(col, hot, smoothstep(0.55, 0.95, tcol));
	float bright = 0.8 + inten_v * 2.6;
	ALBEDO = col * bright;
	ALPHA = flame * soft * clamp(inten_v * 1.6 + 0.25, 0.0, 1.0);
}
"""
