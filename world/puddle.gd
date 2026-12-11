class_name Puddle
extends Node3D
## A puddle of liquid resting on a surface, rendered as a Decal rather than
## a mesh so it conforms to the ground. Radius grows as more liquid is added
## (area grows linearly with volume). Flammable liquids (fuel) carry a
## CombustibleComponent; water/blood puddles contaminate the player's feet
## while stood in.

const START_RADIUS := 0.12
const GROWTH_AREA_PER_UNIT := 0.02

@export var liquid: PuddleLiquid
var radius: float = 0.0
var surface_normal: Vector3 = Vector3.UP
var surface_yaw: float = 0.0
var combustible: CombustibleComponent

var _decal: Decal
var _evap_base_radius: float = 0.0
var _evap_base_fuel: float = 0.0
var _char_radius: float = 0.0
var _charred: bool = false

static var _textures: Dictionary = {}
static var _orm_texture: ImageTexture
static var _char_texture_cache: ImageTexture


func _ready() -> void:
	add_to_group("puddles")
	if radius <= 0.0:
		radius = START_RADIUS
	_decal = Decal.new()
	_decal.name = "Decal"
	_decal.texture_albedo = _texture_for(liquid)
	_decal.texture_orm = _orm()
	_decal.normal_fade = 0.85
	add_child(_decal)
	_update_decal_size()
	if liquid != null and liquid.flammable:
		combustible = CombustibleComponent.new()
		combustible.name = "Combustible"
		combustible.flammability = 1.2
		combustible.burn_rate = 2.0
		combustible.fuel_amount = _fuel_for_radius()
		combustible.fuel_remaining = combustible.fuel_amount
		combustible.spread_radius = liquid.spread_radius
		combustible.visual_size = 0.5
		add_child(combustible)


func _physics_process(_delta: float) -> void:
	if liquid == null:
		return
	_update_burn_evaporation()
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player == null or not _player_inside(player):
		return
	match liquid.id:
		&"blood":
			if player.has_method("contaminate_blood_feet"):
				player.call("contaminate_blood_feet", 1.0)
		&"water":
			if player.has_method("apply_puddle_wetness"):
				player.call("apply_puddle_wetness", 1.0)


## While burning, the fuel decal shrinks with remaining fuel (area
## proportional to fuel), so the puddle visibly evaporates as it burns.
## On burnout the decal swaps to a dark char mark at the ignition
## footprint and stays.
func _update_burn_evaporation() -> void:
	if combustible == null:
		return
	if combustible.is_spent and not _charred:
		_charred = true
		if _char_radius <= 0.0:
			_char_radius = radius
		radius = _char_radius
		_decal.texture_albedo = _make_char_texture()
		_decal.visible = true
		_update_decal_size()
		return
	if not combustible.ignited or combustible.is_spent:
		return
	if _evap_base_fuel <= 0.0:
		_evap_base_fuel = combustible.fuel_remaining
		_evap_base_radius = radius
		_char_radius = radius * 0.9
	if _evap_base_fuel > 0.0:
		var frac := clampf(combustible.fuel_remaining / _evap_base_fuel, 0.0, 1.0)
		radius = _evap_base_radius * sqrt(frac)
		_update_decal_size()


static func _make_char_texture() -> ImageTexture:
	if _char_texture_cache != null:
		return _char_texture_cache
	var size := 128
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size, size) * 0.5
	for y in size:
		for x in size:
			var uv := (Vector2(x, y) - center) / center
			var d := uv.length()
			var falloff := clampf(1.0 - smoothstep(0.55, 1.0, d), 0.0, 1.0)
			var ang := atan2(uv.y, uv.x)
			var blotch := 0.75 + 0.25 * sin(ang * 3.0 + d * 16.0) * sin(ang * 7.0 - d * 9.0)
			image.set_pixel(x, y, Color(0.05, 0.04, 0.03, falloff * blotch))
	_char_texture_cache = ImageTexture.create_from_image(image)
	return _char_texture_cache


func _player_inside(player: Node3D) -> bool:
	var flat := Vector2(player.global_position.x - global_position.x, player.global_position.z - global_position.z)
	return flat.length() < radius + 0.25 and absf(player.global_position.y - global_position.y) < 2.0


func align_to_surface(normal_v: Vector3, yaw: float) -> void:
	surface_normal = normal_v.normalized()
	surface_yaw = yaw
	var forward := Vector3(sin(yaw), 0.0, cos(yaw))
	var y_axis := surface_normal
	var z_axis := -forward - y_axis * (-forward).dot(y_axis)
	if z_axis.length_squared() < 0.001:
		z_axis = Vector3(0.0, 0.0, -1.0) - y_axis * y_axis.z
	z_axis = z_axis.normalized()
	var x_axis := y_axis.cross(z_axis).normalized()
	transform = Transform3D(Basis(x_axis, y_axis, z_axis), global_position)


func add_liquid(amount: float) -> void:
	if liquid == null:
		return
	var old_radius := radius
	radius = minf(liquid.max_radius, sqrt(maxf(radius * radius + amount * GROWTH_AREA_PER_UNIT, 0.0)))
	_update_decal_size()
	if combustible != null:
		var new_max := _fuel_for_radius()
		if combustible.ignited:
			combustible.fuel_remaining += maxf(new_max - combustible.fuel_amount, 0.0)
		combustible.fuel_amount = new_max
		if not combustible.ignited:
			combustible.fuel_remaining = new_max
		if combustible.ignited and not combustible.is_spent:
			_evap_base_fuel = combustible.fuel_remaining
			_evap_base_radius = radius
			_char_radius = radius * 0.9


func _fuel_for_radius() -> float:
	if liquid == null:
		return 0.0
	return liquid.fuel_amount * clampf(radius / maxf(liquid.max_radius, 0.001), 0.0, 1.0)


func _update_decal_size() -> void:
	if _decal != null:
		_decal.size = Vector3(radius * 2.0, 0.3, radius * 2.0)


static func _texture_for(liquid_res: PuddleLiquid) -> ImageTexture:
	if liquid_res == null:
		return null
	if _textures.has(liquid_res.id):
		return _textures[liquid_res.id] as ImageTexture
	var tex := _make_texture(liquid_res.id)
	_textures[liquid_res.id] = tex
	return tex


## Public accessors so the drip decal pool shares the exact same
## textures (the water visibility mask) as puddles.
static func texture_for(liquid_res: PuddleLiquid) -> ImageTexture:
	return _texture_for(liquid_res)


static func orm_texture() -> ImageTexture:
	return _orm()


static func _make_texture(kind: StringName) -> ImageTexture:
	var size := 128
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size, size) * 0.5
	for y in size:
		for x in size:
			var uv := (Vector2(x, y) - center) / center
			var d := uv.length()
			var falloff := clampf(1.0 - smoothstep(0.72, 1.0, d), 0.0, 1.0)
			var col := Color(0.08, 0.08, 0.08)
			var alpha := falloff * 0.9
			match kind:
				&"water":
					col = Color(0.05, 0.06, 0.07)
					alpha = falloff * 0.5
				&"blood":
					col = Color(0.32, 0.03, 0.03)
					alpha = falloff
				&"fuel":
					var ang := atan2(uv.y, uv.x)
					var swirl := sin(ang * 3.0 + d * 9.0) * 0.5 + 0.5
					var hue := fmod(0.55 + swirl * 0.45 + d * 0.3, 1.0)
					var rainbow := Color.from_hsv(hue, 0.4, 0.62)
					col = Color(0.06, 0.05, 0.05).lerp(rainbow, clampf(1.0 - d, 0.0, 1.0) * 0.4)
					alpha = falloff * 0.85
			image.set_pixel(x, y, Color(col.r, col.g, col.b, alpha))
	return ImageTexture.create_from_image(image)


static func _orm() -> ImageTexture:
	if _orm_texture != null:
		return _orm_texture
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color(1.0, 0.15, 0.0, 1.0))
	_orm_texture = ImageTexture.create_from_image(image)
	return _orm_texture
