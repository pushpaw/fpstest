class_name TorchFlame
extends Node3D
## Lit/unlit state for a torch flame (attached to the torch model root).
## Lit gates everything flame-like: the flicker light, the tip smoke/heat
## emitter, the emissive tip mesh, and (via light visibility) the ember
## channel. A lit flame goes out when submerged or enveloped in carbon
## tet above threshold; an unlit torch reignites only from an external
## ignition source nearby (field heat, another lit flame, or a burning
## object) — never on its own.

const EXTINGUISH_CARBON_TET := 0.08
const REIGNITE_HEAT := 1.5
const REIGNITE_FLAME_RADIUS := 1.0
const REIGNITE_BURNING_RADIUS := 1.2
const FLAME_VISUAL_STRENGTH := 0.9
const FLAME_VISUAL_SIZE := 0.22

@export var starts_lit: bool = true

var lit: bool = true

var _light: OmniLight3D
var _tip: MeshInstance3D
var _tip_mat: StandardMaterial3D
var _emitter: Node
var _field: Node
var _visual_comp: CombustibleComponent


func _ready() -> void:
	add_to_group("torch_flames")
	_light = get_node_or_null("Light") as OmniLight3D
	_tip = get_node_or_null("Tip") as MeshInstance3D
	_emitter = get_node_or_null("Tip/SmokeEmitter")
	if _tip != null and _tip.material_override is StandardMaterial3D:
		# Per-instance copy so toggling emission never affects other torches.
		_tip_mat = (_tip.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
		_tip.material_override = _tip_mat
	_field = get_node_or_null("/root/MediumField")
	# Passive flame-visual component (flammability 0: never ignites or
	# burns fuel) driven as an external flame so lit torches show the
	# fire billboards at a small region size.
	_visual_comp = CombustibleComponent.new()
	_visual_comp.name = "FlameVisual"
	_visual_comp.flammability = 0.0
	_visual_comp.fuel_amount = 3600.0
	_visual_comp.spread_radius = 0.0
	_visual_comp.visual_size = FLAME_VISUAL_SIZE
	# Parent to the Tip so the flame's center point is the center of the
	# emissive head, not the torch body center (the model root).
	var comp_parent: Node3D = _tip if _tip != null else self
	comp_parent.add_child(_visual_comp)
	lit = starts_lit
	_apply_state()


func tip_pos() -> Vector3:
	return _tip.global_position if _tip != null else global_position + Vector3.UP * 0.3


func set_lit(value: bool) -> void:
	lit = value
	_apply_state()


func _apply_state() -> void:
	if _light != null:
		_light.visible = lit
		_light.set_process(lit)
		if not lit:
			_light.light_energy = 0.0
	if _emitter != null:
		_emitter.set("active", lit)
	if _tip_mat != null:
		_tip_mat.emission_enabled = lit


func _physics_process(delta: float) -> void:
	if _field == null:
		_field = get_node_or_null("/root/MediumField")
		if _field == null:
			return
	if lit:
		_check_extinguish()
	else:
		_check_reignite()
	if _visual_comp != null:
		_visual_comp.set_external_flame(FLAME_VISUAL_STRENGTH if lit else 0.0, FLAME_VISUAL_SIZE, delta)


func _check_extinguish() -> void:
	var tip := tip_pos()
	var space := get_world_3d().direct_space_state
	if space != null and WorldMaterials.query_water_body_at(space, tip) != null:
		set_lit(false)
		return
	if _carbon_tet_at(tip) > EXTINGUISH_CARBON_TET:
		set_lit(false)


func _check_reignite() -> void:
	var tip := tip_pos()
	if float(_field.call("sample_heat", tip)) > REIGNITE_HEAT:
		set_lit(true)
		return
	for node in get_tree().get_nodes_in_group("torch_flames"):
		var other := node as TorchFlame
		if other != null and other != self and other.lit and other.tip_pos().distance_to(tip) < REIGNITE_FLAME_RADIUS:
			set_lit(true)
			return
	for node in get_tree().get_nodes_in_group("combustibles"):
		var comp := node as CombustibleComponent
		if comp != null and comp.is_burning() and comp.owner_pos().distance_to(tip) < REIGNITE_BURNING_RADIUS:
			set_lit(true)
			return


func _carbon_tet_at(pos: Vector3) -> float:
	var best := 0.0
	for off in [Vector3(0.0, 0.15, 0.0), Vector3(0.5, 0.15, 0.0), Vector3(-0.5, 0.15, 0.0), Vector3(0.0, 0.15, 0.5), Vector3(0.0, 0.15, -0.5)]:
		best = maxf(best, float(_field.call("sample_gas", pos + off, &"carbon_tet")))
	return best
