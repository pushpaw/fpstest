extends Node3D
## Pooled footprint decals. One reusable Decal node per pool slot is assigned
## round-robin as steps land on footprint-collecting surfaces, so visible
## footprints never grow the scene tree. Trail records themselves live in
## each entity's FootstepComponent.

const POOL_SIZE := 256

var _pool: Array[Decal] = []
var _cursor: int = 0


func _ready() -> void:
	var texture := _make_footprint_texture()
	for i in POOL_SIZE:
		var decal := Decal.new()
		decal.size = Vector3(0.24, 0.3, 0.32)
		decal.texture_albedo = texture
		decal.normal_fade = 0.85
		decal.visible = false
		add_child(decal)
		_pool.append(decal)


## Stamp one footprint. `right_side` offsets the print laterally the way
## alternating feet do; `forward` is the step heading encoded as yaw.
## Decals project along local -Y, so local +Y aligns with the surface normal
## and local +Z with the step heading (texture toe points along +Z... the
## generated texture's toe sits at low V, which maps to -Z; mirrored here by
## using -forward for Z so the toe points along travel).
func spawn_footprint(pos: Vector3, normal: Vector3, yaw: float, right_side: bool, intensity: float = 1.0, tint: Color = Color(1.0, 1.0, 1.0)) -> void:
	if _pool.is_empty():
		return
	var decal := _pool[_cursor]
	_cursor = (_cursor + 1) % POOL_SIZE
	var forward := Vector3(sin(yaw), 0.0, cos(yaw))
	var y_axis := normal.normalized()
	var z_axis := -forward - y_axis * (-forward).dot(y_axis)
	if z_axis.length_squared() < 0.001:
		z_axis = Vector3(0.0, 0.0, -1.0) - y_axis * y_axis.z
	z_axis = z_axis.normalized()
	var x_axis := y_axis.cross(z_axis).normalized()
	var place := pos + normal * 0.03
	place += x_axis * (-0.07 if right_side else 0.07)
	decal.global_transform = Transform3D(Basis(x_axis, y_axis, z_axis), place)
	decal.modulate = Color(tint.r, tint.g, tint.b, clampf(intensity, 0.0, 1.0))
	decal.visible = true


func _make_footprint_texture() -> ImageTexture:
	var size := 128
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size, size) * 0.5
	for y in size:
		for x in size:
			var uv := (Vector2(x, y) - center) / center
			var d_main := Vector2(uv.x * 1.7, uv.y * 1.25).length()
			var d_toe := (Vector2(uv.x * 2.2, (uv.y + 0.55) * 1.6)).length()
			var falloff := clampf(1.0 - d_main, 0.0, 1.0)
			var toe := clampf(1.0 - d_toe, 0.0, 1.0)
			var a := clampf(falloff * falloff * 0.85 + toe * toe * 0.55, 0.0, 1.0)
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(image)
