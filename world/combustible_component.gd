class_name CombustibleComponent
extends Node
## Burn state for one combustible object (item, surface body, corpse, or
## fuel puddle). Burning injects heat/smoke into the medium field, which is
## what lets fire cascade via grid heat as well as direct proximity (see
## FireSystem). Suppression (submersion or carbon-tet enveloping) pauses
## fuel consumption without ending the fire; it reignites when suppression
## lifts, until fuel runs out and the object chars.

signal started_burning(component: CombustibleComponent)
signal spent(component: CombustibleComponent)

const IGNITE_HEAT := 2.2
const SUPPRESS_CARBON_TET := 0.08
## HDR multiplier for billboard albedo/emission so flames glow into the
## tonemap/bloom pass instead of capping at display white.
const GLOW_ENERGY := 2.5

@export var flammability: float = 1.0
@export var fuel_amount: float = 10.0
## Peak fire intensity driver: low = smoldering (thick wood), high =
## fast flare (carpet/paper). Also scales fuel consumption rate.
@export_range(0.05, 3.0, 0.05) var burn_rate: float = 1.0
@export var spread_radius: float = 1.2
@export var visual_size: float = 0.4

var fuel_remaining: float = -1.0
var intensity: float = 0.0
var ignite_progress: float = 0.0
var ignited: bool = false
var suppressed: bool = false
var is_spent: bool = false

var _phase: float = 0.0
var _time: float = 0.0
var _anchored: Array[MeshInstance3D] = []
var _anchored_mats: Array[StandardMaterial3D] = []
var _rising_nodes: Array[MeshInstance3D] = []
var _rising_mats: Array[StandardMaterial3D] = []
var _rising_state: Array = []
var _rise_accum: float = 0.0
var _rise_cursor: int = 0
var _external_strength: float = 0.0
var _external_size: float = 0.0
var _eff_intensity: float = 0.0
var _eff_size: float = 0.0
var _light: OmniLight3D
var _char_material: StandardMaterial3D
var _orig_materials: Dictionary = {}


func _ready() -> void:
	add_to_group("combustibles")
	_phase = randf_range(0.0, TAU)
	if fuel_remaining < 0.0:
		fuel_remaining = fuel_amount
	_build_visuals()


func owner_node() -> Node3D:
	return get_parent() as Node3D


func owner_pos() -> Vector3:
	var owner := owner_node()
	return owner.global_position if owner != null else Vector3.ZERO


func is_burning() -> bool:
	return ignited and not is_spent and intensity > 0.02


func ignite() -> void:
	if ignited or is_spent or flammability <= 0.0:
		return
	ignited = true
	intensity = maxf(intensity, 0.05)
	started_burning.emit(self)


func apply_state(saved_fuel: float, saved_ignited: bool, saved_intensity: float) -> void:
	fuel_remaining = saved_fuel
	ignited = saved_ignited
	intensity = clampf(saved_intensity, 0.0, 1.6)
	if fuel_remaining <= 0.0 and ignited:
		_spend()
	elif is_spent and fuel_remaining > 0.0:
		_restore_materials()
		is_spent = false


func _physics_process(delta: float) -> void:
	_time += delta
	if not ignited or is_spent:
		return
	var pos := owner_pos()
	var field := get_node_or_null("/root/MediumField")
	suppressed = false
	if field != null:
		var owner := owner_node()
		var space: PhysicsDirectSpaceState3D = owner.get_world_3d().direct_space_state if owner != null else null
		if space != null and WorldMaterials.query_water_body_at(space, pos + Vector3.UP * 0.2) != null:
			suppressed = true
		elif _carbon_tet_at(pos, field) > SUPPRESS_CARBON_TET:
			suppressed = true
	if suppressed:
		intensity = maxf(0.0, intensity - delta * 1.5)
	else:
		# Peak intensity is set by burn rate (dim smolder for wood, bright
		# flare for carpet), tapering as fuel runs out; consumption scales
		# with burn rate too, so fast fuels burn hot and brief.
		var fuel_fraction := clampf(fuel_remaining / maxf(fuel_amount, 0.001), 0.0, 1.0)
		# Burn rate scales with local grid heat: hotter surroundings
		# (adjacent fires, heated air) burn faster and hotter, boundedly.
		var local_heat := float(field.call("sample_heat", pos + Vector3.UP * 0.3)) if field != null else 0.0
		var heat_scale := clampf(0.75 + local_heat * 0.08, 0.75, 1.8)
		var effective_burn_rate := burn_rate * heat_scale
		var target_intensity := clampf(effective_burn_rate, 0.15, 1.6) * sqrt(fuel_fraction)
		intensity = move_toward(intensity, target_intensity, delta * 1.5)
		fuel_remaining -= delta * effective_burn_rate * (0.4 + 0.6 * intensity)
		if field != null:
			var up := Vector3.UP * visual_size * 0.5
			# Direct-deposit smoke clone: the particle-transported "smoke"
			# starves once the global particle pool saturates, leaving
			# burning objects smokeless. Same extinction/buoyancy/decay.
			field.call("inject", pos + up, &"smoke_direct", 14.0 * intensity * delta, visual_size * 0.55, Vector3.UP * (0.25 + 0.55 * intensity), 9.0 * intensity * delta)
		if fuel_remaining <= 0.0:
			_spend()
	_update_visuals(delta)


func _carbon_tet_at(pos: Vector3, field: Node) -> float:
	var best := 0.0
	for off in [Vector3(0.0, 0.15, 0.0), Vector3(0.5, 0.15, 0.0), Vector3(-0.5, 0.15, 0.0), Vector3(0.0, 0.15, 0.5), Vector3(0.0, 0.15, -0.5)]:
		best = maxf(best, float(field.call("sample_gas", pos + off, &"carbon_tet")))
	return best


func _spend() -> void:
	is_spent = true
	intensity = 0.0
	fuel_remaining = 0.0
	_apply_char()
	_update_visuals()
	spent.emit(self)


func _build_visuals() -> void:
	_char_material = StandardMaterial3D.new()
	_char_material.albedo_color = Color(0.07, 0.06, 0.05)
	_char_material.roughness = 1.0
	# Flame billboards: plain colored rectangles for now (flame-temperature
	# colors; textures will replace the flat colors later). Anchored set
	# oscillates in height/skew; rising set climbs and rotates.
	var anchor_colors := [Color(1.0, 0.38, 0.08, 0.5), Color(1.0, 0.5, 0.13, 0.5), Color(1.0, 0.66, 0.24, 0.55)]
	for i in anchor_colors.size():
		var made := _make_quad(anchor_colors[i])
		var node := made[0] as MeshInstance3D
		node.name = "FlameAnchor%d" % i
		add_child(node)
		_anchored.append(node)
		_anchored_mats.append(made[1] as StandardMaterial3D)
	for i in 8:
		var made_r := _make_quad(Color(1.0, 0.55, 0.16, 0.45))
		var rnode := made_r[0] as MeshInstance3D
		rnode.name = "FlameRise%d" % i
		add_child(rnode)
		_rising_nodes.append(rnode)
		_rising_mats.append(made_r[1] as StandardMaterial3D)
		_rising_state.append({"active": false, "age": 0.0, "life": 1.0, "pos": Vector3.ZERO, "speed": 0.5, "roll": 0.0, "spin": 0.0, "phase": 0.0, "w": 0.3, "alpha": 0.45})
	_light = OmniLight3D.new()
	_light.name = "FireLight"
	_light.light_color = Color(1.0, 0.45, 0.12)
	_light.light_energy = 0.0
	_light.omni_range = 10.0
	_light.shadow_enabled = true
	_light.shadow_blur = 2.0
	# Top-level like the billboards: this component is a plain Node, so a
	# child light would otherwise inherit only its local offset and sit
	# at the world origin instead of at the burning object.
	_light.top_level = true
	add_child(_light)
	_light.position = Vector3.UP * visual_size * 0.8
	# Hidden until actually burning: _update_visuals only runs once
	# ignited/spent, so a visible-but-energy-0 shadow-casting omni per
	# unburned object (e.g. every fuel deposit puddle) otherwise stays
	# in the renderer light list indefinitely.
	_light.visible = false


## Drive the flame billboards from an external flame source (e.g. a lit
## torch) without igniting this component: strength/size override the
## visual intensity and region size; the component light stays off
## unless the component itself is burning.
func set_external_flame(strength: float, size: float, delta: float) -> void:
	_external_strength = strength
	_external_size = size
	_update_visuals(delta)


func _update_visuals(delta: float = 0.0) -> void:
	if _anchored.is_empty():
		return
	var flick := 1.0 + (sin(_time * 11.0 + _phase) * 0.5 + sin(_time * 23.7 + _phase * 1.7) * 0.3 + sin(_time * 5.3 + _phase * 0.6) * 0.2) * 0.2
	var burning_shown := intensity > 0.02 and not is_spent
	var eff := intensity
	var eff_size := visual_size
	if _external_strength > 0.0:
		eff = maxf(eff, _external_strength)
		if _external_size > 0.0:
			eff_size = _external_size
	_eff_intensity = eff
	_eff_size = eff_size
	var shown := burning_shown or eff > 0.02
	_light.visible = burning_shown
	for node in _anchored:
		node.visible = shown
	for node in _rising_nodes:
		node.visible = shown
	if not shown:
		return
	# Overall flame size scales with intensity (plus flicker).
	var isf := (0.25 + 0.85 * eff) * flick
	var origin := owner_pos() + Vector3.UP * eff_size * 0.22
	var cam := _camera_pos(origin)
	_light.light_energy = 2.2 * intensity * flick
	_light.global_position = origin + Vector3.UP * eff_size * 0.5
	# Anchored set: oscillate height and in-plane skew (roll) per quad.
	var widths := [0.62, 0.46, 0.32]
	var heights := [1.55, 1.18, 0.82]
	var base_alphas := [0.5, 0.5, 0.55]
	for i in _anchored.size():
		var h: float = eff_size * heights[i] * isf * (0.86 + 0.22 * sin(_time * (2.1 + float(i) * 0.7) + _phase + float(i) * 1.7))
		var w: float = eff_size * widths[i] * isf
		var roll := sin(_time * (1.3 + float(i) * 0.5) + _phase * 1.3 + float(i) * 2.1) * 0.16
		var center := origin + Vector3.UP * (h * 0.5)
		_anchored[i].global_transform = Transform3D(_billboard_basis(cam, center, roll, w, h), center)
		var c := _anchored_mats[i].albedo_color
		c.a = base_alphas[i] * (0.35 + 0.65 * eff)
		_anchored_mats[i].albedo_color = c
	# Rising set: spawn rate scales with intensity; quads rise, rotate in
	# plane, grow and fade over their life.
	_rise_accum += delta
	var interval := 1.0 / maxf(7.0 * eff, 0.001)
	while _rise_accum >= interval:
		_rise_accum -= interval
		_spawn_rising_quad(origin)
	for i in _rising_nodes.size():
		var st := _rising_state[i] as Dictionary
		if not bool(st.get("active", false)):
			_rising_nodes[i].visible = false
			continue
		st["age"] = float(st["age"]) + delta
		var life := float(st["life"])
		var t := float(st["age"]) / life
		if t >= 1.0:
			st["active"] = false
			_rising_nodes[i].visible = false
			continue
		var pos: Vector3 = st["pos"]
		pos.y += float(st["speed"]) * delta
		pos += Vector3(sin(_time * 3.0 + float(st["phase"])), 0.0, cos(_time * 2.4 + float(st["phase"]))) * 0.08 * delta
		st["pos"] = pos
		st["roll"] = float(st["roll"]) + float(st["spin"]) * delta
		var w := eff_size * float(st["w"]) * isf * lerpf(0.7, 1.7, t)
		var h := w * 1.35
		_rising_nodes[i].visible = true
		_rising_nodes[i].global_transform = Transform3D(_billboard_basis(cam, pos, float(st["roll"]), w, h), pos)
		var rc := _rising_mats[i].albedo_color
		rc.a = float(st["alpha"]) * (1.0 - t) * (1.0 - t) * clampf(eff + 0.3, 0.0, 1.0)
		_rising_mats[i].albedo_color = rc


func _make_quad(color: Color) -> Array:
	var node := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	node.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(color.r * GLOW_ENERGY, color.g * GLOW_ENERGY, color.b * GLOW_ENERGY, color.a)
	mat.emission_enabled = true
	mat.emission = Color(color.r, color.g, color.b)
	mat.emission_energy_multiplier = GLOW_ENERGY
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.top_level = true
	node.visible = false
	return [node, mat]


func _camera_pos(fallback: Vector3) -> Vector3:
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		return cam.global_position
	return fallback + Vector3(0.0, 1.0, -5.0)


## Camera-facing basis scaled to (w, h), with an in-plane roll (the skew
## placeholder for future flame animation). Manual billboarding because
## the material billboard mode cannot roll or skew per quad.
func _billboard_basis(cam_pos: Vector3, center: Vector3, roll: float, w: float, h: float) -> Basis:
	var z_axis := cam_pos - center
	if z_axis.length_squared() < 0.0001:
		z_axis = Vector3(0.0, 0.0, -1.0)
	z_axis = z_axis.normalized()
	var x_axis := Vector3.UP.cross(z_axis)
	if x_axis.length_squared() < 0.001:
		x_axis = Vector3.RIGHT
	else:
		x_axis = x_axis.normalized()
	var y_axis := z_axis.cross(x_axis).normalized()
	if absf(roll) > 0.0001:
		var rot := Basis(z_axis, roll)
		x_axis = rot * x_axis
		y_axis = rot * y_axis
	# NOTE: Basis.scaled() mixes axes in this build, so build the scaled
	# basis directly from the scaled axis vectors instead.
	return Basis(x_axis * w, y_axis * h, z_axis)


func _spawn_rising_quad(origin: Vector3) -> void:
	if _rising_nodes.is_empty():
		return
	var i := _rise_cursor
	_rise_cursor = (_rise_cursor + 1) % _rising_nodes.size()
	var st := _rising_state[i] as Dictionary
	var spread := _eff_size * 0.4
	st["active"] = true
	st["age"] = 0.0
	st["life"] = randf_range(0.8, 1.4)
	st["pos"] = origin + Vector3(randf_range(-spread, spread), 0.05, randf_range(-spread, spread))
	st["speed"] = (0.45 + _eff_size * 0.55) * randf_range(0.8, 1.25) * (0.6 + 0.6 * _eff_intensity)
	st["roll"] = randf() * TAU
	st["spin"] = randf_range(-3.5, 3.5)
	st["phase"] = randf() * TAU
	st["w"] = randf_range(0.22, 0.4)
	st["alpha"] = randf_range(0.35, 0.55)


func _apply_char() -> void:
	var owner := owner_node()
	if owner == null:
		return
	for node in owner.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.get_parent() == self:
			continue
		if not _orig_materials.has(mesh_instance.get_instance_id()):
			_orig_materials[mesh_instance.get_instance_id()] = mesh_instance.material_override
		mesh_instance.material_override = _char_material


func _restore_materials() -> void:
	var owner := owner_node()
	if owner == null:
		return
	for node in owner.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if _orig_materials.has(mesh_instance.get_instance_id()):
			mesh_instance.material_override = _orig_materials[mesh_instance.get_instance_id()]
