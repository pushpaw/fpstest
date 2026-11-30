extends Node3D
## Placeholder hit spark. Replace this scene with a particle effect later; the
## weapon only needs setup(position, normal) and a self-freeing lifetime.

const SPARK_LIFETIME := 0.18

@onready var flash: MeshInstance3D = $Flash
@onready var sparks: Array[MeshInstance3D] = [
	$Sparks/Spark1,
	$Sparks/Spark2,
	$Sparks/Spark3,
	$Sparks/Spark4,
]

var _started := false

func setup(normal: Vector3) -> void:
	if _started:
		return
	_started = true
	var surface_normal := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	global_transform = Transform3D(_basis_from_normal(surface_normal), global_position)
	var tween := create_tween().set_parallel(true)
	tween.tween_property(flash, "scale", Vector3.ONE * 0.25, 0.1)
	tween.tween_property(flash, "transparency", 1.0, 0.14)
	var directions: Array[Vector3] = [
		Vector3(0.7, 0.35, -0.25),
		Vector3(-0.65, 0.3, -0.3),
		Vector3(0.2, 0.5, -0.6),
		Vector3(-0.25, 0.45, -0.55),
	]
	for i in sparks.size():
		var spark := sparks[i]
		spark.transparency = 0.0
		tween.tween_property(spark, "position", directions[i] * 0.16, SPARK_LIFETIME)
		tween.tween_property(spark, "transparency", 1.0, SPARK_LIFETIME)
	tween.chain().tween_callback(queue_free)

func _basis_from_normal(normal: Vector3) -> Basis:
	var y_axis := normal.normalized()
	var x_axis := y_axis.cross(Vector3.UP)
	if x_axis.length_squared() < 0.0001:
		x_axis = y_axis.cross(Vector3.RIGHT)
	x_axis = x_axis.normalized()
	var z_axis := x_axis.cross(y_axis).normalized()
	return Basis(x_axis, y_axis, z_axis)
