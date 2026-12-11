@tool
class_name SurfaceLiquidVolume
extends Node3D
## A flat floor volume for the surface liquid mask: registers an
## AABB region with the SurfaceLiquid autoload and renders its mask
## texture on a quad just above the floor. Node position is the volume
## center at floor height; volume_size.x/z is the footprint.

@export var volume_size: Vector3 = Vector3(24.0, 0.0, 20.0)
@export var cell_size: float = 0.05

var _volume_id: int = -1
var _quad: MeshInstance3D


func _ready() -> void:
	for child in get_children():
		remove_child(child)
		child.free()
	var sys := get_node_or_null("/root/SurfaceLiquid")
	if sys == null:
		return
	var min_corner := Vector3(global_position.x - volume_size.x * 0.5, global_position.y, global_position.z - volume_size.z * 0.5)
	_volume_id = int(sys.call("register_volume", String(get_path()), min_corner, volume_size, cell_size))
	if _volume_id < 0:
		return
	_quad = MeshInstance3D.new()
	_quad.name = "MaskQuad"
	var plane := PlaneMesh.new()
	plane.size = Vector2(volume_size.x, volume_size.z)
	_quad.mesh = plane
	_quad.position = Vector3(0.0, 0.01, 0.0)
	_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	var shader := Shader.new()
	shader.code = _shader_code()
	mat.shader = shader
	mat.set_shader_parameter("mask_texture", sys.call("volume_texture", _volume_id))
	mat.set_shader_parameter("volume_min", Vector2(min_corner.x, min_corner.z))
	mat.set_shader_parameter("volume_size", Vector2(volume_size.x, volume_size.z))
	_quad.material_override = mat
	add_child(_quad)


func _shader_code() -> String:
	return """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, fog_disabled;

uniform sampler2D mask_texture : filter_linear;
uniform vec2 volume_min;
uniform vec2 volume_size;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = (world_pos.xz - volume_min) / volume_size;
	if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
		discard;
	}
	vec4 m = texture(mask_texture, uv);
	float water = smoothstep(0.05, 0.11, m.g);
	float mud = smoothstep(0.06, 0.14, m.a);
	float blood = smoothstep(0.05, 0.12, m.b);
	float fuel = smoothstep(0.04, 0.10, m.r);
	vec3 col = vec3(0.0);
	float alpha = 0.0;
	col = mix(col, vec3(0.05, 0.06, 0.07), water * 0.55);
	alpha = max(alpha, water * 0.55);
	col = mix(col, vec3(0.16, 0.11, 0.07), mud * 0.9);
	alpha = max(alpha, mud * 0.9);
	col = mix(col, vec3(0.32, 0.03, 0.03), blood * 0.95);
	alpha = max(alpha, blood * 0.95);
	float swirl = sin(atan(world_pos.z, world_pos.x) * 3.0 + length(world_pos.xz) * 1.3) * 0.5 + 0.5;
	vec3 rainbow = mix(vec3(0.06, 0.05, 0.05), vec3(0.4, 0.55, 0.75), swirl * 0.45);
	col = mix(col, rainbow, fuel * 0.85);
	alpha = max(alpha, fuel * 0.85);
	ALBEDO = col;
	ALPHA = alpha;
}
"""
