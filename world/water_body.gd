class_name WaterBody
extends Area3D

@export var material: WorldMaterial

var _volume_material: ShaderMaterial
var _sun: DirectionalLight3D


func get_world_material() -> WorldMaterial:
	return material if material != null else WorldMaterials.DEFAULT_MATERIAL


func get_assigned_world_material() -> WorldMaterial:
	return material


func get_water_top_y() -> float:
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision != null and collision.shape is BoxShape3D:
		return collision.global_position.y + (collision.shape as BoxShape3D).size.y * 0.5
	return global_position.y


func _ready() -> void:
	var volume := get_node_or_null("Volume") as MeshInstance3D
	if volume != null and volume.mesh != null:
		var aabb := volume.global_transform * volume.mesh.get_aabb()
		if volume.material_override is ShaderMaterial:
			_volume_material = volume.material_override as ShaderMaterial
			_volume_material.set_shader_parameter("volume_min", aabb.position)
			_volume_material.set_shader_parameter("volume_size", aabb.size)
			_volume_material.set_shader_parameter("water_level_y", aabb.end.y)
	_update_sun_uniforms()


func _process(_delta: float) -> void:
	_update_sun_uniforms()


func _update_sun_uniforms() -> void:
	if _volume_material == null:
		return
	if _sun == null or not is_instance_valid(_sun):
		_sun = null
		for node in get_tree().get_nodes_in_group("illumination_lights"):
			var light := node as DirectionalLight3D
			if light != null and light.is_visible_in_tree():
				_sun = light
				break
	if _sun != null:
		_volume_material.set_shader_parameter("sun_dir_to_sun", _sun.global_transform.basis.z.normalized())
		_volume_material.set_shader_parameter("sun_color", Color(_sun.light_color, 1.0) * _sun.light_energy)
