shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

uniform vec4 deep_color : source_color = vec4(0.012, 0.14, 0.24, 1.0);
uniform vec4 scatter_color : source_color = vec4(0.05, 0.34, 0.4, 1.0);
uniform vec3 absorption_sigma = vec3(0.55, 0.14, 0.09);
uniform float base_alpha : hint_range(0.0, 1.0) = 0.42;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.4;
uniform float wave_height : hint_range(0.0, 0.1) = 0.015;
uniform float refraction_strength : hint_range(0.0, 0.3) = 0.06;
uniform float roughness_base : hint_range(0.0, 1.0) = 0.07;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.7;

varying vec3 world_pos;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash12(i), hash12(i + vec2(1.0, 0.0)), f.x),
		mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), f.x),
		f.y);
}

vec3 water_normal_world(vec2 p, float t) {
	vec2 grad = vec2(0.0);
	grad += vec2(0.98, 0.2) * cos(dot(p, vec2(0.98, 0.2)) * 2.0 + t * 1.2) * 2.0 * 0.16;
	grad += vec2(-0.51, 0.86) * cos(dot(p, vec2(-0.51, 0.86)) * 3.1 + t * 1.7) * 3.1 * 0.11;
	grad += vec2(0.37, -0.93) * cos(dot(p, vec2(0.37, -0.93)) * 5.3 + t * 2.3) * 5.3 * 0.06;
	grad += vec2(-0.93, -0.37) * cos(dot(p, vec2(-0.93, -0.37)) * 9.0 + t * 3.1) * 9.0 * 0.03;
	return normalize(vec3(-grad.x * normal_strength, 1.0, -grad.y * normal_strength));
}

float wave_height_at(vec3 wp) {
	float t = TIME;
	return (sin(wp.x * 2.0 + t * 1.2) * 0.5
		+ sin(wp.z * 3.1 - t * 1.7) * 0.3
		+ sin((wp.x + wp.z) * 1.3 + t * 0.7) * 0.2) * wave_height;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX.y += wave_height_at(world_pos);
}

void fragment() {
	vec3 ro = CAMERA_POSITION_WORLD;
	vec3 world_n = water_normal_world(world_pos.xz, TIME);
	bool backface = !FRONT_FACING;
	if (backface) {
		world_n = -world_n;
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);
	vec3 view_dir_world = normalize(ro - world_pos);
	float fresnel = pow(1.0 - clamp(dot(view_dir_world, abs(world_n)), 0.0, 1.0), 3.0);

	float depth = texture(depth_texture, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
	vec4 scene_world4 = INV_VIEW_MATRIX * INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	vec3 scene_world = scene_world4.xyz / scene_world4.w;
	float scene_dist = distance(ro, scene_world);
	float surface_dist = distance(ro, world_pos);
	float thickness = max(scene_dist - surface_dist, 0.0);

	vec2 refr_uv = clamp(SCREEN_UV + NORMAL.xy * refraction_strength, vec2(0.001), vec2(0.999));
	vec3 behind = texture(screen_texture, refr_uv).rgb;
	vec3 absorb = exp(-absorption_sigma * thickness);
	vec3 in_scatter = scatter_color.rgb * (1.0 - exp(-thickness * 0.45));
	vec3 col = behind * absorb + in_scatter;
	col = mix(col, deep_color.rgb, clamp(thickness * 0.12, 0.0, 0.65));

	float foam_band = smoothstep(0.5, 0.06, thickness);
	float foam_noise = vnoise2(world_pos.xz * 3.0 + vec2(TIME * 0.25, -TIME * 0.18));
	float foam = foam_band * smoothstep(0.55, 0.85, foam_noise);
	col = mix(col, vec3(0.85, 0.92, 0.95), foam * 0.55);

	ALBEDO = col;
	METALLIC = 0.0;
	ROUGHNESS = roughness_base + vnoise2(world_pos.xz * 6.0 - vec2(TIME * 0.4)) * 0.18;
	SPECULAR = specular_amount;
	float alpha = clamp(base_alpha + thickness * 0.16 + fresnel * 0.45 + foam * 0.3, 0.0, 0.96);
	if (backface) {
		alpha *= 0.45;
	}
	ALPHA = alpha;
}
