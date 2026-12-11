extends Node
## Fire ignition and spread tick. Unburned combustibles ignite from grid
## heat above threshold, from burning neighbors within spread radius, or
## from heat-emitting sources (torch flames). Burning itself (fuel,
## suppression, visuals) lives in CombustibleComponent.

const IGNITE_HEAT := 2.2


func _physics_process(delta: float) -> void:
	var field := get_node_or_null("/root/MediumField")
	var burning: Array[CombustibleComponent] = []
	var unburned: Array[CombustibleComponent] = []
	for node in get_tree().get_nodes_in_group("combustibles"):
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
	for node in get_tree().get_nodes_in_group("medium_emitters"):
		var emitter := node as Node3D
		if emitter != null and float(emitter.get("heat_rate")) > 0.0 and emitter.get("active") == true:
			heat_sources.append(emitter)
	for comp in unburned:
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
				comp.ignite_progress += delta * 1.5 * other.intensity * comp.flammability * (1.0 - d / radius)
				gained = true
		for source in heat_sources:
			# A flame never ignites its own fuel object via its own heat;
			# external heat sources still can.
			if _is_descendant_of(source, comp.owner_node()):
				continue
			if pos.distance_to(source.global_position) < 0.8:
				comp.ignite_progress += delta * 2.0 * comp.flammability
				gained = true
		if not gained:
			comp.ignite_progress = maxf(0.0, comp.ignite_progress - delta * 0.5)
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
