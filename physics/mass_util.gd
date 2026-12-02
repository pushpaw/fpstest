class_name MassUtil
extends RefCounted
## Shared mass estimation for held objects. Definitions can set an explicit
## mass; when they do not, we derive it from the collision shape volume at
## 0.5 g per cubic centimetre (500 kg/m^3).

## 0.5 g/cm^3 converted to kg/m^3.
const DENSITY_KG_PER_M3 := 500.0

static func mass_from_shape(shape: Shape3D) -> float:
	if shape == null:
		return 0.0
	return volume_of_shape(shape) * DENSITY_KG_PER_M3

static func volume_of_shape(shape: Shape3D) -> float:
	if shape is BoxShape3D:
		var box := shape as BoxShape3D
		return maxf(box.size.x, 0.0) * maxf(box.size.y, 0.0) * maxf(box.size.z, 0.0)
	if shape is SphereShape3D:
		var sphere_radius := maxf((shape as SphereShape3D).radius, 0.0)
		return 4.0 / 3.0 * PI * sphere_radius * sphere_radius * sphere_radius
	if shape is CylinderShape3D:
		var cylinder := shape as CylinderShape3D
		var cylinder_radius := maxf(cylinder.radius, 0.0)
		return PI * cylinder_radius * cylinder_radius * maxf(cylinder.height, 0.0)
	if shape is CapsuleShape3D:
		var capsule := shape as CapsuleShape3D
		var capsule_radius := maxf(capsule.radius, 0.0)
		var straight_height := maxf(capsule.height - capsule_radius * 2.0, 0.0)
		var cylinder_volume := PI * capsule_radius * capsule_radius * straight_height
		var caps_volume := 4.0 / 3.0 * PI * capsule_radius * capsule_radius * capsule_radius
		return cylinder_volume + caps_volume
	return 0.0
