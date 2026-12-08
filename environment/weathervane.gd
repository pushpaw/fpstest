class_name Weathervane
extends Node3D

var _arrow: Node3D


func _ready() -> void:
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.45, 0.32, 0.2)
	wood.roughness = 0.9
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.45, 0.45, 0.47)
	stone.roughness = 0.95
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.55, 0.57, 0.6)
	metal.metallic = 0.7
	metal.roughness = 0.4
	var accent := StandardMaterial3D.new()
	accent.albedo_color = Color(0.85, 0.35, 0.12)
	accent.roughness = 0.6
	var stick_mesh := CylinderMesh.new()
	stick_mesh.top_radius = 0.03
	stick_mesh.bottom_radius = 0.03
	stick_mesh.height = 3.0
	_add_part(stick_mesh, wood, self, Vector3(0.0, 1.5, 0.0), Vector3.ZERO)
	var base_mesh := CylinderMesh.new()
	base_mesh.top_radius = 0.28
	base_mesh.bottom_radius = 0.38
	base_mesh.height = 0.25
	_add_part(base_mesh, stone, self, Vector3(0.0, 0.125, 0.0), Vector3.ZERO)
	_arrow = Node3D.new()
	_arrow.name = "Arrow"
	_arrow.position = Vector3(0.0, 3.02, 0.0)
	add_child(_arrow)
	var shaft_mesh := BoxMesh.new()
	shaft_mesh.size = Vector3(0.045, 0.045, 0.95)
	_add_part(shaft_mesh, metal, _arrow, Vector3.ZERO, Vector3.ZERO)
	var head_mesh := CylinderMesh.new()
	head_mesh.top_radius = 0.0
	head_mesh.bottom_radius = 0.09
	head_mesh.height = 0.28
	_add_part(head_mesh, accent, _arrow, Vector3(0.0, 0.0, 0.58), Vector3(PI * 0.5, 0.0, 0.0))
	var fin_v_mesh := BoxMesh.new()
	fin_v_mesh.size = Vector3(0.02, 0.2, 0.26)
	_add_part(fin_v_mesh, accent, _arrow, Vector3(0.0, 0.0, -0.42), Vector3.ZERO)
	var fin_h_mesh := BoxMesh.new()
	fin_h_mesh.size = Vector3(0.22, 0.02, 0.22)
	_add_part(fin_h_mesh, accent, _arrow, Vector3(0.0, 0.0, -0.42), Vector3.ZERO)


func _add_part(mesh: Mesh, material: Material, parent: Node3D, pos: Vector3, rot: Vector3) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.position = pos
	instance.rotation = rot
	parent.add_child(instance)
	return instance


func _process(delta: float) -> void:
	if _arrow == null:
		return
	var field := get_node_or_null("/root/MediumField")
	if field == null or not field.has_method("sample_wind"):
		return
	var wind: Vector3 = field.call("sample_wind", global_position + Vector3.UP * 3.0)
	var speed := Vector2(wind.x, wind.z).length()
	if speed > 0.02:
		var target_yaw := atan2(wind.x, wind.z)
		var rate := clampf(1.0 + speed * 0.8, 1.0, 4.0)
		_arrow.rotation.y = lerp_angle(_arrow.rotation.y, target_yaw, clampf(delta * rate, 0.0, 1.0))
	var droop := clampf(0.35 - speed * 0.12, 0.0, 0.35)
	_arrow.rotation.x = lerpf(_arrow.rotation.x, droop, clampf(delta * 3.0, 0.0, 1.0))
