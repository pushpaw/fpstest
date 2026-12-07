class_name ThrowTrajectory
extends Resource
## Launch data for a thrown object. Speed is in metres per second; gravity is
## local to the throw, so a resource can make a floaty or heavy arc without
## changing the project's global gravity.

@export_range(0.0, 100.0, 0.1) var speed: float = 6.0
## Multiplies the chosen gravity value. Zero makes a straight-line throw.
@export_range(0.0, 10.0, 0.05) var gravity_multiplier: float = 1.0
## When true, borrow physics/3d/default_gravity from ProjectSettings.
@export var use_project_gravity: bool = true
## Used only when use_project_gravity is false.
@export_range(0.0, 100.0, 0.1) var gravity: float = 9.8
## Optional upward kick added to the aim direction, in m/s.
@export_range(-50.0, 50.0, 0.1) var upward_speed: float = 0.0


func get_gravity() -> float:
	var base := gravity
	if use_project_gravity:
		base = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	return maxf(base, 0.0) * maxf(gravity_multiplier, 0.0)


func get_velocity(direction: Vector3) -> Vector3:
	var dir := direction.normalized() if direction.length_squared() > 0.0001 else Vector3.FORWARD
	return dir * maxf(speed, 0.0) + Vector3.UP * upward_speed
