class_name AIWeaponComponent
extends Node
## AI-side weapon controller. It finds the first WeaponDefinition in the actor's
## inventory, keeps a WeaponState for ammo/reload timing, aims at a combat target,
## and applies the same region/body damage as the player's weapon. It also builds
## a small world-space weapon prop so shots visibly come from the actor's hand.

const IMPACT_EFFECT_SCENE := preload("res://items/weapons/effects/impact_effect.tscn")
const IMPACT_DECAL_SCENE := preload("res://items/weapons/effects/impact_decal.tscn")
const IMPACT_SOUND := preload("res://sound/definitions/weapon_impact.tres")

const WORLD_COLLISION_MASK := 1
const DAMAGE_REGION_MASK := 8
const UNARMED_DAMAGE := 8.0
const UNARMED_RANGE := 1.8
const UNARMED_COOLDOWN := 0.8
const FLASH_TIME := 0.05

signal stowed_changed(stowed: bool)

## The AI will not try to shoot farther than this, even if the attack data does.
@export_range(1.0, 100.0, 0.1) var max_engage_range: float = 18.0

var _body: CharacterBody3D
var _inventory: Inventory
var _profile: AIProfile
var _item: ItemInstance
var _definition: WeaponDefinition
var _state: WeaponState
var _time: float = 0.0
var _next_unarmed_time: float = -INF
var _next_shot_time: float = -INF
var _muzzle: Node3D
var _weapon_model: Node3D
var _flash: MeshInstance3D
var _flash_time: float = -INF
var _exclude_rids: Array[RID] = []
var _enabled: bool = true
var _stowed: bool = false
var _stow_requests: Dictionary = {}
var _stowed_before_requests: bool = false
# Combat skill state lives here so each actor can track a target separately even
# though the AIProfile resource is shared.
var _tracked_target: Node3D
var _target_acquired_time: float = -INF
var _aim_direction: Vector3
var _has_aim_direction: bool = false
var _burst_remaining: int = 0
var _burst_pause_until: float = -INF

func setup(body: CharacterBody3D, inventory: Inventory, profile: AIProfile = null) -> void:
	_body = body
	_inventory = inventory
	_profile = profile
	_exclude_rids = _collect_collision_rids(body)
	_equip_from_inventory()
	if _inventory != null and not _inventory.item_added.is_connected(_on_inventory_item_added):
		_inventory.item_added.connect(_on_inventory_item_added)
		_inventory.item_removed.connect(_on_inventory_item_removed)
	set_physics_process(true)

func shutdown() -> void:
	_enabled = false
	if _flash != null:
		_flash.visible = false
	set_physics_process(false)

func _physics_process(delta: float) -> void:
	if not _enabled or _body == null or not is_instance_valid(_body):
		return
	_time += delta
	if _is_body_swimming():
		push_stow_state(&"swimming")
	elif has_stow_state(&"swimming"):
		pop_stow_state(&"swimming")
	if _state != null and _inventory != null:
		if _state.process(_time, _inventory):
			_sync_item()
	if _tracked_target != null:
		if not is_instance_valid(_tracked_target):
			clear_combat_target()
		elif _tracked_target.has_method("is_alive") and not bool(_tracked_target.call("is_alive")):
			clear_combat_target()
		else:
			_update_aim(_tracked_target, delta)
	if _flash != null and _time - _flash_time > FLASH_TIME:
		_flash.visible = false

## Begin tracking a target. A different target restarts the reaction and burst
## windows so re-acquisition is not instant.
func set_combat_target(target: Node3D) -> void:
	if target == null or not is_instance_valid(target):
		clear_combat_target()
		return
	if target == _tracked_target:
		return
	_tracked_target = target
	_target_acquired_time = _time
	_burst_remaining = maxi(_profile.burst_shots, 0) if _profile != null else 0
	_burst_pause_until = -INF

func clear_combat_target() -> void:
	_tracked_target = null
	_target_acquired_time = -INF
	_burst_remaining = 0
	_burst_pause_until = -INF

## Rotate the virtual aim direction toward the target at the profile's limited
## aim speed. Body facing uses the same value, so low-skill actors physically
## lag as well as shooting late.
func _update_aim(target: Node3D, delta: float) -> void:
	if not _has_aim_direction:
		_aim_direction = _muzzle_forward()
		_has_aim_direction = true
	var speed := _get_aim_speed()
	if speed <= 0.0:
		return
	var desired := (_target_point(target) - _muzzle_position()).normalized()
	var angle := _aim_direction.angle_to(desired)
	if angle <= 0.0001:
		return
	var step := minf(speed * delta, angle)
	_aim_direction = _aim_direction.slerp(desired, step / angle).normalized()

func _muzzle_forward() -> Vector3:
	if _muzzle != null:
		return -_muzzle.global_transform.basis.z
	if _body != null:
		return -_body.global_transform.basis.z
	return Vector3.FORWARD

func _get_aim_speed() -> float:
	return maxf(_profile.max_aim_speed_rad_s, 0.0) if _profile != null else 8.0

func _get_reaction_time() -> float:
	return maxf(_profile.reaction_time, 0.0) if _profile != null else 0.0

func _get_fire_rate_multiplier() -> float:
	return maxf(_profile.fire_rate_multiplier, 0.05) if _profile != null else 1.0

func _get_damage_multiplier() -> float:
	return maxf(_profile.damage_multiplier, 0.0) if _profile != null else 1.0

func _get_aim_error(from: Vector3, aim: Vector3) -> float:
	if _profile == null:
		return 0.0
	var error := maxf(_profile.aim_error_radians, 0.0)
	var distance := from.distance_to(aim)
	var extra_start := maxf(_profile.aim_error_start_distance, 0.0)
	error += maxf(distance - extra_start, 0.0) * maxf(_profile.aim_error_per_meter, 0.0)
	return error

func _apply_aim_error(direction: Vector3, max_angle: float) -> Vector3:
	var right := _body.global_transform.basis.x if _body != null else Vector3.RIGHT
	var result := direction.rotated(Vector3.UP, randf_range(-max_angle, max_angle))
	return result.rotated(right, randf_range(-max_angle, max_angle)).normalized()

## Returns false while the burst pause is active. A completed burst starts a new
## pause; the next burst is refilled automatically when that pause expires.
func _burst_ready() -> bool:
	if _profile == null or _profile.burst_shots <= 0:
		return true
	return _time >= _burst_pause_until

func _record_burst_shot() -> void:
	if _profile == null or _profile.burst_shots <= 0:
		return
	if _burst_remaining <= 0:
		_burst_remaining = _profile.burst_shots
	_burst_remaining -= 1
	if _burst_remaining <= 0:
		_burst_pause_until = _time + maxf(_profile.burst_pause, 0.0)

func has_weapon() -> bool:
	return _definition != null and _state != null

func get_weapon_name() -> String:
	return _definition.get_localized_display_name() if _definition != null else ""

func get_weapon_range() -> float:
	if _definition == null or _definition.primary_attack == null:
		return 0.0
	return minf(max_engage_range, maxf(_definition.primary_attack.max_range, 0.5))

func is_reloading() -> bool:
	return _state.is_reloading() if _state != null else false

## True while a ranged shot is worth attempting: loaded ammo, or reserve ammo that
## can be loaded. Infinite-ammo weapons always return true.
func has_ranged_ammo() -> bool:
	if _definition == null or _state == null or _definition.primary_attack == null:
		return false
	var attack := _definition.primary_attack
	if attack.ammo_cost <= 0:
		return true
	match _definition.ammo_mode:
		WeaponDefinition.AmmoMode.MAGAZINE:
			return _state.get_ammo_in_magazine() >= attack.ammo_cost or _state.get_ammo_in_reserve(_inventory) > 0
		WeaponDefinition.AmmoMode.INVENTORY:
			return _state.get_ammo_in_reserve(_inventory) >= attack.ammo_cost
	return true

func is_stowed() -> bool:
	return _stowed


func set_stowed(value: bool) -> void:
	if _stowed == value:
		return
	_stowed = value
	if _weapon_model != null:
		_weapon_model.visible = not _stowed
	if _stowed and _flash != null:
		_flash.visible = false
	stowed_changed.emit(_stowed)


func toggle_stowed() -> void:
	set_stowed(not _stowed)


func push_stow_state(reason: StringName) -> void:
	if reason.is_empty() or _stow_requests.has(reason):
		return
	if _stow_requests.is_empty():
		_stowed_before_requests = _stowed
	_stow_requests[reason] = true
	set_stowed(true)


func pop_stow_state(reason: StringName) -> void:
	if not _stow_requests.has(reason):
		return
	_stow_requests.erase(reason)
	if _stow_requests.is_empty():
		set_stowed(_stowed_before_requests)


func has_stow_state(reason: StringName) -> bool:
	return _stow_requests.has(reason)


func _is_body_swimming() -> bool:
	return _body != null and _body.has_method("is_swimming") and (bool(_body.call("is_swimming")) or bool(_body.call("is_submerged")))


func try_primary_at(target: Node3D) -> bool:
	if not _enabled or target == null or not is_instance_valid(target):
		return false
	if _stowed or _is_body_swimming():
		return false
	if _definition == null or _state == null or _definition.primary_attack == null:
		return false
	set_combat_target(target)
	var attack := _definition.primary_attack
	if _state.is_reloading() or not _has_line_of_sight(target):
		return false
	if not has_ranged_ammo():
		return false
	if _time - _target_acquired_time < _get_reaction_time():
		return false
	if _time < _next_shot_time:
		return false
	if not _burst_ready():
		return false
	# Start a reload as soon as the magazine cannot pay for a shot.
	if _definition.uses_magazine() and _state.get_ammo_in_magazine() < maxi(attack.ammo_cost, 1):
		_try_reload()
		return false
	if not _state.primary_attack(_time, _inventory):
		return false
	_next_shot_time = _time + maxf(attack.cooldown, 0.0) / maxf(_get_fire_rate_multiplier(), 0.05)
	_record_burst_shot()
	_sync_item()
	_announce_attack(attack, true)
	_perform_ray_attack(attack, target, true)
	return true

func try_melee_at(target: Node3D) -> bool:
	if not _enabled or target == null or not is_instance_valid(target):
		return false
	if _stowed or _is_body_swimming():
		return false
	if _definition != null and _definition.melee_attack != null and _state != null:
		if not _state.melee_attack(_time):
			return false
		_announce_attack(_definition.melee_attack, false)
		_perform_ray_attack(_definition.melee_attack, target, false)
		return true
	if _time < _next_unarmed_time:
		return false
	_next_unarmed_time = _time + UNARMED_COOLDOWN
	_announce_unarmed_melee()
	_ray_damage(UNARMED_DAMAGE, UNARMED_RANGE, 0.0, 1, target, false)
	return true

func get_debug_state() -> Dictionary:
	return {
		"weapon": get_weapon_name(),
		"range": get_weapon_range(),
		"loaded": _state.get_ammo_in_magazine() if _state != null else 0,
		"reserve": _state.get_ammo_in_reserve(_inventory) if _state != null else 0,
		"reloading": is_reloading(),
		"has_ranged_ammo": has_ranged_ammo(),
		"aim_speed": _get_aim_speed(),
		"aim_error_deg": rad_to_deg(_profile.aim_error_radians) if _profile != null else 0.0,
		"aim_error_per_meter_deg": rad_to_deg(_profile.aim_error_per_meter) if _profile != null else 0.0,
		"reaction_time": _get_reaction_time(),
		"fire_rate": _get_fire_rate_multiplier(),
		"burst_shots": _profile.burst_shots if _profile != null else 0,
		"burst_remaining": _burst_remaining,
		"tracking": _tracked_target != null,
	}

func equip_instance(instance: ItemInstance) -> bool:
	if instance == null or _inventory == null or not _inventory.items.has(instance):
		return false
	if not (instance.definition is WeaponDefinition):
		return false
	if _item == instance:
		return true
	_clear_weapon()
	_item = instance
	_definition = instance.definition as WeaponDefinition
	_state = WeaponState.new()
	_state.setup(_definition)
	if instance.state.has("magazine_ammo"):
		_state.set_magazine_ammo(int(instance.state["magazine_ammo"]))
	_burst_remaining = 0
	_build_weapon_model()
	return true


func unequip() -> void:
	_clear_weapon()


func _clear_weapon() -> void:
	_sync_item()
	if _weapon_model != null and is_instance_valid(_weapon_model):
		if _weapon_model.get_parent() != null:
			_weapon_model.get_parent().remove_child(_weapon_model)
		_weapon_model.free()
	_weapon_model = null
	_muzzle = null
	_flash = null
	_item = null
	_definition = null
	_state = null
	clear_combat_target()


func _on_inventory_item_added(item: ItemInstance, _amount: int) -> void:
	if item != null and item.definition is WeaponDefinition and _item != item:
		equip_instance(item)


func _on_inventory_item_removed(item: ItemInstance, _amount: int) -> void:
	if _item != null and item == _item:
		_clear_weapon()
		_equip_from_inventory()


func _equip_from_inventory() -> void:
	if _inventory == null:
		return
	for item in _inventory.items:
		if equip_instance(item):
			return

func _sync_item() -> void:
	if _item != null and _state != null:
		_item.state["magazine_ammo"] = _state.get_ammo_in_magazine()

func _try_reload() -> bool:
	if _state == null or _inventory == null:
		return false
	if not _state.reload(_time, _inventory):
		return false
	_sync_item()
	return true

func _announce_attack(attack: WeaponAttack, muzzle_flash: bool) -> void:
	if attack == null:
		return
	if attack.sound != null:
		SoundManager.emit_sound(attack.sound, _body)
	if muzzle_flash:
		_show_flash()

func _announce_unarmed_melee() -> void:
	if _body != null and _body.has_method("get_perception_tags"):
		SoundManager.emit_sound(IMPACT_SOUND, _body)

func _show_flash() -> void:
	if _flash == null:
		return
	_flash.visible = true
	_flash_time = _time

func _perform_ray_attack(attack: WeaponAttack, target: Node3D, use_combat_aim: bool) -> void:
	_ray_damage(
		attack.damage,
		attack.max_range,
		attack.spread_degrees,
		maxi(attack.pellets, 1),
		target,
		use_combat_aim
	)

func _ray_damage(damage: float, max_range: float, spread_degrees: float, pellets: int, target: Node3D, use_combat_aim: bool = false) -> void:
	if _body == null or target == null:
		return
	var from := _muzzle_position()
	var aim := _target_point(target)
	var base_direction := (aim - from).normalized()
	if use_combat_aim and _has_aim_direction:
		base_direction = _aim_direction
	var aim_error := _get_aim_error(from, aim) if use_combat_aim else 0.0
	var scaled_damage := damage * _get_damage_multiplier()
	for i in pellets:
		var direction := _spread_direction(base_direction, spread_degrees)
		if aim_error > 0.0:
			direction = _apply_aim_error(direction, aim_error)
		var to := from + direction * maxf(max_range, 0.5)
		var world_hit := _raycast(from, to, WORLD_COLLISION_MASK, false)
		var region_hit := _raycast(from, to, DAMAGE_REGION_MASK, true)
		var region := region_hit.get("collider") as DamageRegion
		if region != null and _region_hit_wins(region_hit, world_hit):
			var point: Vector3 = region_hit.get("position", aim)
			var normal: Vector3 = region_hit.get("normal", Vector3.UP)
			var damage_target := region.get_damageable()
			if damage_target != null and damage_target != _body:
				damage_target.call("apply_region_damage", region, scaled_damage, point, _body)
			_spawn_impact(point, normal, false)
			continue
		if world_hit.is_empty():
			continue
		var point: Vector3 = world_hit.get("position", aim)
		var normal: Vector3 = world_hit.get("normal", Vector3.UP)
		var damage_target := _find_damageable(world_hit.get("collider") as Node)
		_spawn_impact(point, normal, damage_target == null)
		if damage_target != null and damage_target != _body:
			damage_target.call("take_damage", scaled_damage, _body)

func _raycast(from: Vector3, to: Vector3, mask: int, areas: bool) -> Dictionary:
	if _body == null:
		return {}
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = mask
	query.collide_with_areas = areas
	query.collide_with_bodies = not areas
	query.exclude = _exclude_rids
	return _body.get_world_3d().direct_space_state.intersect_ray(query)

func _region_hit_wins(region_hit: Dictionary, world_hit: Dictionary) -> bool:
	if region_hit.is_empty():
		return false
	if world_hit.is_empty():
		return true
	var region := region_hit.get("collider") as DamageRegion
	if region == null:
		return false
	var region_target := region.get_damageable()
	var world_target := _find_damageable(world_hit.get("collider") as Node)
	if region_target != null and region_target == world_target:
		return true
	var from := _muzzle_position()
	var region_distance := from.distance_to(region_hit.get("position", from))
	var world_distance := from.distance_to(world_hit.get("position", from))
	return region_distance <= world_distance + 0.05

func _has_line_of_sight(target: Node3D) -> bool:
	if _body == null or target == null:
		return false
	var from := _muzzle_position()
	var to := _target_point(target)
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = WORLD_COLLISION_MASK
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = _exclude_rids
	var hit := _body.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return false
	var collider := hit.get("collider") as Node
	if collider == null:
		return false
	return collider == target or target.is_ancestor_of(collider)

func _find_damageable(node: Node) -> Node3D:
	var current := node
	while current != null:
		if current.has_method("take_damage"):
			return current as Node3D
		current = current.get_parent()
	return null

func _target_point(target: Node3D) -> Vector3:
	if target == null:
		return Vector3.ZERO
	# Prefer a real torso/chest node so humanoids are hit in the body, not the
	# eye point that the entity origin represents.
	var torso := target.get_node_or_null("HumanoidBody/Visual/Torso") as Node3D
	if torso != null:
		return torso.global_position
	var player_body := target.get_node_or_null("PlayerBody/DamageRegion") as Node3D
	if player_body != null:
		return player_body.global_position
	var collision := target.get_node_or_null("Collision") as CollisionShape3D
	if collision != null:
		return collision.global_position
	return target.global_position + Vector3.DOWN * 0.35

func _muzzle_position() -> Vector3:
	if _muzzle != null:
		return _muzzle.global_position
	if _body != null:
		return _body.global_position + Vector3.DOWN * 0.35 - _body.global_transform.basis.z * 0.4
	return Vector3.ZERO

func _spread_direction(direction: Vector3, degrees: float) -> Vector3:
	if degrees <= 0.0:
		return direction
	var spread := deg_to_rad(degrees)
	var result := direction.rotated(Vector3.UP, randf_range(-spread, spread))
	return result.rotated(_body.global_transform.basis.x, randf_range(-spread, spread)).normalized()

func _spawn_impact(point: Vector3, normal: Vector3, allow_decal: bool) -> void:
	var parent := _body.get_parent() if _body != null else null
	if parent == null:
		parent = get_tree().current_scene
	if parent == null:
		return
	var effect := IMPACT_EFFECT_SCENE.instantiate() as Node3D
	if effect != null:
		parent.add_child(effect)
		effect.global_position = point
		if effect.has_method("setup"):
			effect.call("setup", normal)
	if allow_decal:
		var decal := IMPACT_DECAL_SCENE.instantiate() as Node3D
		if decal != null:
			parent.add_child(decal)
			decal.global_position = point
			if decal.has_method("setup"):
				decal.call("setup", point, normal)
	SoundManager.emit_sound(IMPACT_SOUND, null, 0.0, {"position": point})

func _collect_collision_rids(root: Node) -> Array[RID]:
	var rids: Array[RID] = []
	if root is CollisionObject3D:
		rids.append((root as CollisionObject3D).get_rid())
	for child in root.find_children("*", "CollisionObject3D", true, false):
		rids.append((child as CollisionObject3D).get_rid())
	return rids

func _build_weapon_model() -> void:
	if _body == null or _weapon_model != null:
		return
	var parent: Node3D = _body
	var arm := _body.get_node_or_null("HumanoidBody/Visual/ArmRight") as Node3D
	if arm != null:
		parent = arm
	_weapon_model = Node3D.new()
	_weapon_model.name = "WeaponModel"
	if arm != null:
		_weapon_model.position = Vector3(0.0, -0.32, -0.12)
	else:
		_weapon_model.position = Vector3(0.3, -0.55, -0.35)
	parent.add_child(_weapon_model)
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.18, 0.22, 0.28, 1.0)
	metal.metallic = 0.5
	metal.roughness = 0.45
	var grip := StandardMaterial3D.new()
	grip.albedo_color = Color(0.08, 0.08, 0.09, 1.0)
	grip.roughness = 0.8
	_add_box(Vector3(0.10, 0.09, 0.30), Vector3(0.0, 0.0, -0.10), metal)
	_add_box(Vector3(0.04, 0.04, 0.20), Vector3(0.0, 0.01, -0.30), metal)
	_add_box(Vector3(0.05, 0.13, 0.07), Vector3(0.0, -0.10, 0.02), grip)
	_muzzle = Node3D.new()
	_muzzle.name = "Muzzle"
	_muzzle.position = Vector3(0.0, 0.01, -0.42)
	_weapon_model.add_child(_muzzle)
	_flash = MeshInstance3D.new()
	_flash.name = "MuzzleFlash"
	var flash_mesh := SphereMesh.new()
	flash_mesh.radius = 0.05
	flash_mesh.height = 0.1
	_flash.mesh = flash_mesh
	var flash_material := StandardMaterial3D.new()
	flash_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flash_material.albedo_color = Color(1.0, 0.8, 0.3, 1.0)
	_flash.material_override = flash_material
	_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_flash.visible = false
	_muzzle.add_child(_flash)
	_weapon_model.visible = not _stowed

func _add_box(size: Vector3, position: Vector3, material: Material) -> void:
	var mesh_instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh_instance.mesh = box
	mesh_instance.material_override = material
	mesh_instance.position = position
	_weapon_model.add_child(mesh_instance)
