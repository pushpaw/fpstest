class_name MediumFireRenderer
extends Node3D
## Global renderer for the native fire field. Visuals replicate the
## old per-component billboards (three anchored oscillating quads +
## a rising pool, flat flame-temperature colors at HDR x2.5) but
## batched: two MultiMeshes (anchored, rising) fed from the native
## active-cell list, with oscillation/roll/rise motion in the vertex
## shaders. Slot + per-cell seed are packed into the instance basis
## z-scale (unused by the billboard expansion). Plus up to 8 pooled
## clustered shadowless lights.

const MAX_VISUAL_CELLS := 384
const MAX_LIGHTS := 8
const CLUSTER_RADIUS := 3.5
const HIDDEN_POS := Vector3(0.0, -100.0, 0.0)
const EFF_SIZE := 0.34
const GLOW_ENERGY := 1.7
const ANCHOR_WIDTHS := [0.62, 0.46, 0.32]
const ANCHOR_HEIGHTS := [1.55, 1.18, 0.82]
const ANCHOR_ALPHAS := [0.5, 0.5, 0.55]
const ANCHOR_COLORS := [Color(1.0, 0.38, 0.08), Color(1.0, 0.5, 0.13), Color(1.0, 0.66, 0.24)]
const RISING_COLOR := Color(1.0, 0.55, 0.16)

var _field: Node
var _anchored_mm: MultiMesh
var _rising_mm: MultiMesh
var _lights: Array[OmniLight3D] = []
var _toggle: bool = false
var _prev_anchored: int = 0
var _prev_rising: int = 0


func _ready() -> void:
	_field = get_node_or_null("/root/MediumField")
	_anchored_mm = _make_multimesh(MAX_VISUAL_CELLS * 3, _anchored_shader())
	_rising_mm = _make_multimesh(MAX_VISUAL_CELLS * 2, _rising_shader())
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


func _make_multimesh(count: int, shader_code: String) -> MultiMesh:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var shader := Shader.new()
	shader.code = shader_code
	var mat := ShaderMaterial.new()
	mat.shader = shader
	quad.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = quad
	mm.instance_count = count
	var instance := MultiMeshInstance3D.new()
	instance.name = "Instances%d" % count
	instance.multimesh = mm
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.extra_cull_margin = 64.0
	add_child(instance)
	for i in count:
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, HIDDEN_POS))
		mm.set_instance_color(i, Color(0, 0, 0, 0))
	return mm


func _hash1(a: float) -> float:
	# Stable per-cell pseudo-random in (0,1) from position components.
	return fposmod(sin(a * 127.1 + 311.7) * 43758.5453, 1.0)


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
	var total := mini(positions.size(), intensities.size())
	var visual_count := mini(total, MAX_VISUAL_CELLS)
	var stride := 1
	if total > visual_count and visual_count > 0:
		stride = int(ceil(float(total) / float(visual_count)))
	var anchored_written := 0
	var rising_written := 0
	var picked_positions := PackedVector3Array()
	var picked_intensities := PackedFloat32Array()
	var vi := 0
	var idx := 0
	while idx < total and vi < MAX_VISUAL_CELLS:
		var pos: Vector3 = positions[idx]
		var inten01 := clampf(float(intensities[idx]) / 3.0, 0.0, 1.0)
		var eff := inten01 * 1.6
		var isf := 0.25 + 0.85 * eff
		var seed := _hash1(pos.x * 3.1 + pos.z * 7.7 + pos.y * 13.3)
		var origin := pos + Vector3.UP * (EFF_SIZE * 0.22)
		for slot in 3:
			var w: float = EFF_SIZE * float(ANCHOR_WIDTHS[slot]) * isf
			var h: float = EFF_SIZE * float(ANCHOR_HEIGHTS[slot]) * isf * 0.86
			var center := origin + Vector3.UP * (h * 0.5)
			var basis := Basis(Vector3(w, 0, 0), Vector3(0, h, 0), Vector3(0, 0, float(slot) + seed))
			_anchored_mm.set_instance_transform(anchored_written, Transform3D(basis, center))
			var col: Color = ANCHOR_COLORS[slot]
			var alpha: float = float(ANCHOR_ALPHAS[slot]) * (0.35 + 0.65 * eff)
			_anchored_mm.set_instance_color(anchored_written, Color(col.r * GLOW_ENERGY, col.g * GLOW_ENERGY, col.b * GLOW_ENERGY, alpha))
			anchored_written += 1
		for r in 2:
			var rseed := _hash1(seed * 91.7 + float(r) * 37.3)
			var spread := EFF_SIZE * 0.4
			var rpos := origin + Vector3(
				(_hash1(rseed * 17.1) - 0.5) * 2.0 * spread,
				0.05,
				(_hash1(rseed * 23.7) - 0.5) * 2.0 * spread)
			var rw: float = EFF_SIZE * lerpf(0.22, 0.4, _hash1(rseed * 29.3)) * isf
			var rbasis := Basis(Vector3(rw, 0, 0), Vector3(0, rw * 1.35, 0), Vector3(0, 0, rseed))
			_rising_mm.set_instance_transform(rising_written, Transform3D(rbasis, rpos))
			var ralpha: float = lerpf(0.35, 0.55, _hash1(rseed * 41.9)) * clampf(eff + 0.3, 0.0, 1.0)
			_rising_mm.set_instance_color(rising_written, Color(RISING_COLOR.r * GLOW_ENERGY, RISING_COLOR.g * GLOW_ENERGY, RISING_COLOR.b * GLOW_ENERGY, ralpha))
			rising_written += 1
		picked_positions.append(pos)
		picked_intensities.append(float(intensities[idx]))
		vi += 1
		idx += stride
	for j in range(anchored_written, _prev_anchored):
		_anchored_mm.set_instance_transform(j, Transform3D(Basis.IDENTITY, HIDDEN_POS))
		_anchored_mm.set_instance_color(j, Color(0, 0, 0, 0))
	for j in range(rising_written, _prev_rising):
		_rising_mm.set_instance_transform(j, Transform3D(Basis.IDENTITY, HIDDEN_POS))
		_rising_mm.set_instance_color(j, Color(0, 0, 0, 0))
	_prev_anchored = anchored_written
	_prev_rising = rising_written
	_update_lights(picked_positions, picked_intensities, picked_positions.size())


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
			light.light_energy = clampf(0.5 + weight * 0.12, 0.0, 3.0) * flick
			light.visible = true
		else:
			light.light_energy = 0.0
			light.visible = false


func _anchored_shader() -> String:
	return """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, fog_disabled;

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform float soft_distance : hint_range(0.05, 3.0) = 0.6;

varying float view_depth;

void vertex() {
	vec3 center = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float scale_x = length(MODELVIEW_MATRIX[0].xyz);
	float scale_y = length(MODELVIEW_MATRIX[1].xyz);
	float scale_z = length(MODELVIEW_MATRIX[2].xyz);
	float slot = floor(scale_z);
	float seed = fract(scale_z);
	float hscale = 0.86 + 0.22 * sin(TIME * (2.1 + slot * 0.7) + seed * 39.0 + slot * 1.7);
	float roll = sin(TIME * (1.3 + slot * 0.5) + seed * 17.0 + slot * 2.1) * 0.16;
	vec2 corner = VERTEX.xy * vec2(scale_x, scale_y * hscale);
	float cr = cos(roll);
	float sr = sin(roll);
	corner = vec2(corner.x * cr - corner.y * sr, corner.x * sr + corner.y * cr);
	vec3 bp = center + vec3(corner, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(bp, 1.0);
	view_depth = -bp.z;
}

void fragment() {
	float raw_depth = texture(depth_texture, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	view_pos /= view_pos.w;
	float scene_depth = -view_pos.z;
	float soft = clamp((scene_depth - view_depth) / soft_distance, 0.0, 1.0);
	# Flame shaping: taper toward the tip so quads read as tongues,
	# not tiles (the old per-component quads were sparse enough to
	# hide their square edges; per-cell quads are not).
	float hgt = 1.0 - UV.y;
	float ax = abs(UV.x - 0.5) * 2.0;
	float halfw = mix(0.9, 0.12, hgt);
	float shape = (1.0 - smoothstep(halfw - 0.65, halfw, ax)) * (1.0 - smoothstep(0.5, 1.0, hgt));
	ALBEDO = COLOR.rgb * (0.8 + 0.35 * (1.0 - hgt));
	ALPHA = COLOR.a * soft * shape;
}
"""


func _rising_shader() -> String:
	return """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, fog_disabled;

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform float soft_distance : hint_range(0.05, 3.0) = 0.6;

varying float view_depth;
varying float age_v;

float hash1(float n) {
	return fract(sin(n * 127.1 + 311.7) * 43758.5453);
}

void vertex() {
	vec3 center = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float scale_x = length(MODELVIEW_MATRIX[0].xyz);
	float scale_y = length(MODELVIEW_MATRIX[1].xyz);
	float seed = fract(length(MODELVIEW_MATRIX[2].xyz));
	float r1 = hash1(seed * 17.0);
	float r2 = hash1(seed * 29.0);
	float r3 = hash1(seed * 43.0);
	float life = 0.8 + 0.6 * r1;
	float age = fract(TIME / life + seed * 7.0);
	age_v = age;
	float speed = (0.45 + 0.55 * 0.55) * (0.8 + 0.45 * r2) * 1.2;
	vec3 up_view = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	vec3 right_view = normalize((VIEW_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xyz);
	vec3 fwd_view = normalize((VIEW_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
	float age_t = age * life;
	vec3 drift = (right_view * sin(TIME * 3.0 + seed * 40.0) + fwd_view * cos(TIME * 2.4 + seed * 40.0)) * 0.08 * age_t;
	center += up_view * (age_t * speed) + drift;
	float roll = seed * 6.2831 + age_t * (r3 * 7.0 - 3.5);
	float grow = mix(0.7, 1.7, age);
	vec2 corner = VERTEX.xy * vec2(scale_x * grow, scale_y * grow);
	float cr = cos(roll);
	float sr = sin(roll);
	corner = vec2(corner.x * cr - corner.y * sr, corner.x * sr + corner.y * cr);
	vec3 bp = center + vec3(corner, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(bp, 1.0);
	view_depth = -bp.z;
}

void fragment() {
	float raw_depth = texture(depth_texture, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	view_pos /= view_pos.w;
	float scene_depth = -view_pos.z;
	float soft = clamp((scene_depth - view_depth) / soft_distance, 0.0, 1.0);
	float fade = (1.0 - age_v) * (1.0 - age_v);
	float hgt = 1.0 - UV.y;
	float ax = abs(UV.x - 0.5) * 2.0;
	float halfw = mix(0.9, 0.12, hgt);
	float shape = (1.0 - smoothstep(halfw - 0.65, halfw, ax)) * (1.0 - smoothstep(0.5, 1.0, hgt));
	ALBEDO = COLOR.rgb * (0.8 + 0.35 * (1.0 - hgt));
	ALPHA = COLOR.a * fade * soft * shape;
}
"""
