shader_type spatial;
render_mode blend_mix, depth_draw_never, depth_test_disabled, cull_front, unshaded, fog_disabled;

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

uniform vec3 volume_min = vec3(-9.0, -4.0, -1.0);
uniform vec3 volume_size = vec3(4.0, 3.9, 8.0);
uniform float water_level_y = -0.1;
uniform vec3 sun_dir_to_sun = vec3(0.0, 1.0, 0.0);
uniform vec3 sun_color = vec3(1.2, 1.15, 1.08);
uniform vec4 scatter_color : source_color = vec4(0.06, 0.36, 0.42, 1.0);
uniform float density : hint_range(0.0, 2.0) = 0.3;
uniform float max_alpha : hint_range(0.0, 1.0) = 0.92;
uniform float depth_attenuation : hint_range(0.0, 2.0) = 0.32;

varying vec3 world_pos;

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
	float path = t_exit - t_enter;
	vec3 mid = ro + rd * (t_enter + path * 0.5);
	float depth_below = max(water_level_y - mid.y, 0.0);
	float light_at_depth = exp(-depth_below * depth_attenuation);
	float cos_sun = dot(rd, sun_dir_to_sun);
	float phase = 0.35 + 0.85 * pow(max(cos_sun, 0.0), 3.0);
	float shafts = 0.92 + 0.08 * sin(mid.x * 2.6 + TIME * 0.6) * sin(mid.z * 2.2 - TIME * 0.45);
	vec3 col = scatter_color.rgb * (sun_color * 0.55 + vec3(0.35)) * phase * light_at_depth * shafts;
	ALBEDO = col;
	ALPHA = clamp(1.0 - exp(-density * path), 0.0, 1.0) * max_alpha;
}
