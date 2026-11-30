extends Decal
## Placeholder bullet mark. It generates a soft circular alpha texture at runtime
## so the project needs no art assets; replace this scene with a real decal later.

@export var lifetime: float = 30.0
## Assign a handmade decal texture here later; otherwise a soft circle is generated.
@export var texture_override: Texture2D
@export_range(16, 128, 1) var texture_size: int = 32

var _started := false

func _ready() -> void:
	texture_albedo = texture_override if texture_override != null else _make_mark_texture()
	var timer := Timer.new()
	timer.one_shot = true
	timer.wait_time = maxf(lifetime, 0.1)
	add_child(timer)
	timer.timeout.connect(queue_free)
	timer.start()

func setup(position: Vector3, normal: Vector3) -> void:
	if _started:
		return
	_started = true
	var surface_normal := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	global_position = position + surface_normal * 0.006
	global_transform = Transform3D(_basis_from_normal(surface_normal), global_position)

func _make_mark_texture() -> ImageTexture:
	var image := Image.create(texture_size, texture_size, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	var center := Vector2(texture_size, texture_size) * 0.5
	var radius := float(texture_size) * 0.5
	for y in texture_size:
		for x in texture_size:
			var distance := (Vector2(x, y) - center).length() / radius
			var alpha := clampf(1.0 - distance, 0.0, 1.0)
			alpha = alpha * alpha * 0.82
			if alpha <= 0.0:
				continue
			image.set_pixel(x, y, Color(0.035, 0.03, 0.025, alpha))
	return ImageTexture.create_from_image(image)

func _basis_from_normal(normal: Vector3) -> Basis:
	var y_axis := normal.normalized()
	var x_axis := y_axis.cross(Vector3.UP)
	if x_axis.length_squared() < 0.0001:
		x_axis = y_axis.cross(Vector3.RIGHT)
	x_axis = x_axis.normalized()
	var z_axis := x_axis.cross(y_axis).normalized()
	return Basis(x_axis, y_axis, z_axis)
