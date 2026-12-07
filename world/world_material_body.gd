class_name WorldMaterialBody
extends StaticBody3D

@export var material: WorldMaterial
@export var climbable: bool = false
@export var climb_face_normal: Vector3 = Vector3.ZERO


func get_world_material() -> WorldMaterial:
	return material if material != null else WorldMaterials.DEFAULT_MATERIAL


func get_assigned_world_material() -> WorldMaterial:
	return material


func is_climbable() -> bool:
	return climbable


func get_climb_face_normal() -> Vector3:
	if climb_face_normal.length_squared() < 0.0001:
		return Vector3.ZERO
	var n := global_transform.basis * climb_face_normal
	return n.normalized() if n.length_squared() > 0.0001 else Vector3.ZERO


func is_climbable_face(world_normal: Vector3) -> bool:
	if not climbable:
		return false
	var face := get_climb_face_normal()
	if face == Vector3.ZERO:
		return true
	return world_normal.normalized().dot(face) > 0.7
