extends Node
## Fire ignition and spread tick. Unburned combustibles ignite from grid
## heat above threshold, from burning neighbors within spread radius, or
## from heat-emitting sources (torch flames). Burning itself (fuel,
## suppression, visuals) lives in CombustibleComponent.

const IGNITE_HEAT := 2.2
## Unburned components are heat-polled in 4 rotating slices (each
## component every 4th tick, with 4x delta) so hundreds of deposit
## puddles don't cost a sample_heat call each per tick.
const HEAT_SLICES := 4

var _frame_idx: int = 0
var _combustibles_cache: Array = []
var _emitters_cache: Array = []
var _cache_timer: float = 0.0


func _physics_process(delta: float) -> void:
	var field := get_node_or_null("/root/MediumField")
	_cache_timer += delta
	if _cache_timer >= 1.0 or _combustibles_cache.is_empty():
		_cache_timer = 0.0
		_combustibles_cache = get_tree().get_nodes_in_group("combustibles")
		_emitters_cache = get_tree().get_nodes_in_group("medium_emitters")
	var burning: Array[CombustibleComponent] = []
	var unburned: Array[CombustibleComponent] = []
	for node in _combustibles_cache:
		if not is_instance_valid(node):
			continue
		var comp := node as CombustibleComponent
		if comp == null or comp.is_spent or comp.flammability <= 0.0:
			continue
		if comp.ignited:
			if comp.intensity > 0.3:
				burning.append(comp)
		else:
			unburned.append(comp)
	if unburned.is_empty():
		return
	var heat_sources: Array[Node3D] = []
	for node in _emitters_cache:
		if not is_instance_valid(node):
			continue
		var emitter := node as Node3D
		if emitter != null and float(emitter.get("heat_rate")) > 0.0 and emitter.get("active") == true:
			heat_sources.append(emitter)
	_frame_idx += 1
	var slice := _frame_idx % HEAT_SLICES
	var idx := 0
	for comp in unburned:
		var my_idx := idx
		idx += 1
		if my_idx % HEAT_SLICES != slice:
			continue
		var dt4 := delta * float(HEAT_SLICES)
		var pos := comp.owner_pos() + Vector3.UP * 0.3
		var gained := false
		# Low flammability needs proportionally higher field heat to catch
		# instantly; otherwise exposure accumulates via the branches below.
		if field != null and float(field.call("sample_heat", pos)) > IGNITE_HEAT / pow(maxf(comp.flammability, 0.05), 0.7) and not _owner_has_lit_flame(comp.owner_node()):
			comp.ignite()
			continue
		for other in burning:
			var radius := comp.spread_radius + other.spread_radius * 0.5
			var d := pos.distance_to(other.owner_pos())
			if d < radius:
				comp.ignite_progress += dt4 * 1.5 * other.intensity * comp.flammability * (1.0 - d / radius)
				gained = true
		for source in heat_sources:
			# A flame never ignites its own fuel object via its own heat;
			# external heat sources still can.
			if _is_descendant_of(source, comp.owner_node()):
				continue
			if pos.distance_to(source.global_position) < 0.8:
				comp.ignite_progress += dt4 * 2.0 * comp.flammability
				gained = true
		if not gained:
			comp.ignite_progress = maxf(0.0, comp.ignite_progress - dt4 * 0.5)
		elif comp.ignite_progress >= 1.0:
			comp.ignite()


func _is_descendant_of(node: Node, ancestor: Node) -> bool:
	var current: Node = node
	while current != null:
		if current == ancestor:
			return true
		current = current.get_parent()
	return false


## A lit torch's own tip heat must not ignite its own combustible;
## the proximity branch (external burning neighbors) still can.
func _owner_has_lit_flame(owner: Node) -> bool:
	if owner == null:
		return false
	for node in owner.find_children("*", "TorchFlame", true, false):
		var flame := node as TorchFlame
		if flame != null and flame.lit:
			return true
	return false
