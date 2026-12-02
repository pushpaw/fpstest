class_name AIAttackBehavior
extends AIBehavior
## Hostile combat. Once the brain is angry it chases its target, keeps line of
## sight, shoots through the AI weapon controller when in range, and falls back
## to a weapon/unarmed melee at close range or when the gun is dry.

@export_range(0.0, 100.0, 0.1) var attack_score: float = 20.0
## Stop closing and start shooting inside this distance.
@export_range(0.5, 50.0, 0.1) var preferred_range: float = 7.0
## Melee whenever the target is this close, even if the gun is loaded.
@export_range(0.5, 10.0, 0.1) var melee_range: float = 1.9

func evaluate(brain) -> float:
	var target := _get_target(brain)
	if target == null:
		return 0.0
	var score := base_score + attack_score
	if brain.is_hostile_target_visible():
		score += 5.0
	return score

func enter(brain) -> void:
	var state: Dictionary = brain.get_behavior_state(id)
	state["entered_at"] = brain.now()
	brain.stop()

func exit(brain) -> void:
	var weapon: AIWeaponComponent = brain.get_weapon_controller()
	if weapon != null:
		weapon.clear_combat_target()

func tick(brain, delta: float) -> void:
	var target := _get_target(brain)
	var weapon: AIWeaponComponent = brain.get_weapon_controller()
	if target == null:
		if weapon != null:
			weapon.clear_combat_target()
		brain.stop()
		return
	var body_position: Vector3 = brain.get_parent_position()
	var target_position: Vector3 = target.global_position
	var distance := _horizontal_distance(body_position, target_position)
	var visible: bool = brain.is_hostile_target_visible()
	if not visible:
		# Chase the last place we saw them; perception will re-acquire on arrival.
		if weapon != null:
			weapon.clear_combat_target()
		brain.move_to(brain.get_hostile_last_position(), 1.0)
		return
	var profile: AIProfile = brain.get_profile()
	var aim_speed := profile.max_aim_speed_rad_s if profile != null else 8.0
	if weapon != null:
		weapon.set_combat_target(target)
	brain.face_position(target_position, delta, aim_speed)
	var ranged_ready := weapon != null and weapon.has_weapon() and weapon.has_ranged_ammo()
	var weapon_range := weapon.get_weapon_range() if weapon != null else 0.0
	if distance <= melee_range or not ranged_ready:
		if distance > melee_range:
			brain.move_to(target_position, 1.0)
			return
		brain.stop()
		if weapon != null:
			weapon.try_melee_at(target)
		return
	# Stay at a useful shooting distance, and fire while closing if already in range.
	var stand_off := minf(preferred_range, maxf(weapon_range, melee_range))
	if distance > stand_off:
		brain.move_to(target_position, 1.0)
		if distance <= weapon_range:
			weapon.try_primary_at(target)
		return
	brain.stop()
	weapon.try_primary_at(target)

func _get_target(brain) -> Node3D:
	if not brain.is_hostile():
		return null
	var target: Node3D = brain.get_hostile_target()
	if target == null or not is_instance_valid(target):
		return null
	if target.has_method("is_alive") and not bool(target.call("is_alive")):
		return null
	return target

func _horizontal_distance(a: Vector3, b: Vector3) -> float:
	var delta := b - a
	delta.y = 0.0
	return delta.length()
