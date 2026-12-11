extends Node
## Gameplay-side illumination sampling. Forward+ does not expose a per-point
## "how lit is this" query, so this service mirrors the registered lights and
## EnvironmentZones to estimate reflected light for perception code.

## Only world bodies/architecture occlude light for gameplay visibility.
const OCCLUSION_COLLISION_MASK := 3
const DIRECTIONAL_PROBE_DISTANCE := 100.0
const MIN_CONTRIBUTION := 0.001
const DEFAULT_ALBEDO := 0.5

## Reflected luminance that counts as "fully lit" for the perception multiplier.
## Tuned so a mid-albedo object in direct sunlight reaches (near) full range.
@export var reference_lux: float = 0.6

func get_ambient_lux_at(point: Vector3) -> float:
	var chosen_lux := 0.0
	var chosen_priority := -2147483648
	for node in get_tree().get_nodes_in_group("environment_zones"):
		var zone := node as EnvironmentZone
		if zone == null or not zone.contains_point(point):
			continue
		if zone.ambient_priority > chosen_priority or (zone.ambient_priority == chosen_priority and zone.ambient_lux > chosen_lux):
			chosen_priority = zone.ambient_priority
			chosen_lux = zone.ambient_lux
	return chosen_lux

## Ambient plus every registered light that still contributes at this point.
func get_incident_lux(point: Vector3, exclude: Array = [], normal: Vector3 = Vector3.UP) -> float:
	var total := get_ambient_lux_at(point)
	for node in get_tree().get_nodes_in_group("illumination_lights"):
		var light := node as Light3D
		if light == null or not light.is_visible_in_tree() or light.light_energy <= 0.0:
			continue
		total += _light_contribution(light, point, exclude, normal)
	return total

## Reflected luminance for one target, using the brightest of its sample points.
## Self-luminous targets ignore all lighting and shadowing.
func get_target_luminance(target: Node3D) -> float:
	if target == null or not is_instance_valid(target):
		return 0.0
	if node_is_self_luminous(target):
		return reference_lux
	var albedo := node_albedo(target)
	var exclude := node_rids(target)
	var brightest := 0.0
	for point in target_points(target):
		brightest = maxf(brightest, get_incident_lux(point, exclude) * albedo)
	return brightest

## 0..1 multiplier for distance/acuity checks. Pitch black yields 0.
func get_visibility_factor(target: Node3D) -> float:
	if target == null or not is_instance_valid(target):
		return 0.0
	if node_is_self_luminous(target):
		return 1.0
	return clampf(get_target_luminance(target) / maxf(reference_lux, 0.0001), 0.0, 1.0)

func node_albedo(target: Node3D) -> float:
	if target != null and target.has_method("get_albedo"):
		return clampf(float(target.call("get_albedo")), 0.0, 1.0)
	return DEFAULT_ALBEDO

func node_is_self_luminous(target: Node3D) -> bool:
	return target != null and target.has_method("is_self_luminous") and bool(target.call("is_self_luminous"))

## The four sample points requested for targets: head, left, right, legs.
func target_points(target: Node3D) -> Array[Vector3]:
	var points: Array[Vector3] = []
	if target.has_method("get_illumination_points"):
		for point in target.call("get_illumination_points"):
			points.append(point)
		if not points.is_empty():
			return points
	var size := 0.5
	if target.has_method("get_visual_size"):
		size = maxf(float(target.call("get_visual_size")), 0.1)
	var origin := target.global_position
	var right := target.global_transform.basis.x.normalized()
	points.append(origin + Vector3.UP * size * 0.35)
	points.append(origin - Vector3.UP * size * 0.1 - right * size * 0.25)
	points.append(origin - Vector3.UP * size * 0.1 + right * size * 0.25)
	points.append(origin - Vector3.UP * size * 0.6)
	return points

func node_rids(target: Node3D) -> Array:
	var rids: Array = []
	if target is CollisionObject3D:
		rids.append((target as CollisionObject3D).get_rid())
	return rids

func _light_contribution(light: Light3D, point: Vector3, exclude: Array, normal: Vector3) -> float:
	var luminance := light.light_color.get_luminance()
	if light is DirectionalLight3D:
		# DirectionalLight3D shines along -Z, so +Z points toward the source.
		var to_light := light.global_transform.basis.z.normalized()
		var n_dot_l := maxf(normal.dot(to_light), 0.0)
		if n_dot_l <= 0.0:
			return 0.0
		var directional_energy := light.light_energy * luminance * n_dot_l
		if directional_energy < MIN_CONTRIBUTION:
			return 0.0
		if light.shadow_enabled and _is_occluded(point, point + to_light * DIRECTIONAL_PROBE_DISTANCE, exclude):
			return 0.0
		return directional_energy
	if light is SpotLight3D:
		var spot := light as SpotLight3D
		var to_light := spot.global_position - point
		var distance := to_light.length()
		if distance < 0.0001:
			return 0.0
		var forward := -spot.global_transform.basis.z.normalized()
		var angle := forward.angle_to(-to_light / distance)
		var half_angle := deg_to_rad(clampf(spot.spot_angle, 0.0, 179.0) * 0.5)
		if angle > half_angle:
			return 0.0
		var cone := 1.0 - angle / maxf(half_angle, 0.0001)
		var spot_energy := spot.light_energy * luminance * _distance_attenuation(distance, spot.spot_range) * cone
		if spot_energy < MIN_CONTRIBUTION:
			return 0.0
		if spot.shadow_enabled and _is_occluded(point, spot.global_position, exclude):
			return 0.0
		return spot_energy
	if light is OmniLight3D:
		var omni := light as OmniLight3D
		var distance := point.distance_to(omni.global_position)
		var omni_energy := omni.light_energy * luminance * _distance_attenuation(distance, omni.omni_range)
		if omni_energy < MIN_CONTRIBUTION:
			return 0.0
		if omni.shadow_enabled and _is_occluded(point, omni.global_position, exclude):
			return 0.0
		return omni_energy
	return 0.0

## Soft range falloff. Within range this is the established quartic
## window; beyond it an exponential tail keeps distant sources
## contributing faintly instead of cutting off hard at light_range
## (many far torches can then sum to meaningful visibility light).
## The tail (0.35 * exp(-d / (0.55 * range))) is set so it never exceeds
## the window inside range — it only takes over near/past the edge.
## Callers still skip contributions below MIN_CONTRIBUTION.
func _distance_attenuation(distance: float, light_range: float) -> float:
	if light_range <= 0.0:
		return 0.0
	var normalized := distance / light_range
	var window := 0.0
	if normalized < 1.0:
		window = maxf(1.0 - normalized * normalized * normalized * normalized, 0.0)
		window *= window
	var tail := 0.35 * exp(-distance / (0.55 * light_range))
	return maxf(window, tail)

func _is_occluded(from: Vector3, to: Vector3, exclude: Array) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = OCCLUSION_COLLISION_MASK
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = exclude
	var hit := get_tree().root.world_3d.direct_space_state.intersect_ray(query)
	return not hit.is_empty()
