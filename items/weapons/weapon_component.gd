class_name WeaponComponent
extends Node
## Player-side weapon controller. It owns the current WeaponState, reads mouse and
## keyboard input, applies hitscan/melee damage, and feeds the ammo HUD.

const IMPACT_EFFECT_SCENE := preload("res://items/weapons/effects/impact_effect.tscn")
const IMPACT_DECAL_SCENE := preload("res://items/weapons/effects/impact_decal.tscn")
const IMPACT_SOUND := preload("res://sound/definitions/weapon_impact.tres")
const RELOAD_SOUND := preload("res://sound/definitions/weapon_reload.tres")
const EMPTY_SOUND := preload("res://sound/definitions/weapon_empty.tres")

@export_flags_3d_physics var hit_collision_mask: int = 1
## Layer 4 is reserved for non-solid DamageRegion areas.
@export_flags_3d_physics var hitbox_collision_mask: int = 8
@export var melee_width: float = 1.2
@export var melee_height: float = 1.8
@export var melee_floor_offset: float = 0.75

@onready var player: CharacterBody3D = get_parent() as CharacterBody3D
@onready var camera: Camera3D = player.get_node_or_null("Camera") as Camera3D if player != null else null
@onready var equipment: EquipmentComponent = player.get_node_or_null("Equipment") as EquipmentComponent if player != null else null
@onready var inventory_component: InventoryComponent = player.get_node_or_null("InventoryComponent") as InventoryComponent if player != null else null
@onready var viewmodel: EquippedItemViewmodel = player.get_node_or_null("Camera/EquippedItem") as EquippedItemViewmodel if player != null else null

var _current_item: ItemInstance
var _definition: WeaponDefinition
var _state: WeaponState
var _time: float = 0.0
var _last_empty_time: float = -INF
var _exclude_rids: Array[RID] = []

func _ready() -> void:
	_ensure_action(&"reload", KEY_R)
	_ensure_action(&"melee", KEY_V)

func _physics_process(delta: float) -> void:
	if player == null:
		return
	_time += delta
	_refresh_weapon()
	if _state == null:
		return
	# Reload completion is time-based; poll it every physics tick.
	if _state.process(_time, _get_inventory()):
		_sync_to_item()
	if not _can_use():
		return
	if Input.is_action_just_pressed(&"reload"):
		_try_reload()
	if Input.is_action_just_pressed(&"melee"):
		_try_melee()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var press_event := event as InputEventMouseButton
		if press_event.button_index == MOUSE_BUTTON_LEFT and _throw_takes_primary():
			return
		# Attack-less weapons (bow, tinderbox, jerrycan pour, debug
		# tools) are timed/held tools owned by PlayerInteractor or the
		# throw system; never swallow their mouse input here.
		if _tool_takes_primary():
			return
	if not _can_use() or _definition == null or _state == null:
		return
	if not event is InputEventMouseButton or not event.pressed:
		return
	var mouse_event := event as InputEventMouseButton
	if mouse_event.button_index == MOUSE_BUTTON_LEFT:
		_try_primary()
		get_viewport().set_input_as_handled()
	elif mouse_event.button_index == MOUSE_BUTTON_RIGHT:
		_try_secondary()
		get_viewport().set_input_as_handled()

func _tool_takes_primary() -> bool:
	return _definition != null and _definition.primary_attack == null


## A throwable equipped item owns LMB, even if it is also a WeaponDefinition.
func _throw_takes_primary() -> bool:
	if player == null:
		return false
	var thrower := player.get_node_or_null("Throw") as ThrowComponent
	return thrower != null and thrower.can_throw_equipped()

func has_weapon() -> bool:
	return _definition != null and _state != null

func get_ammo_in_magazine() -> int:
	return _state.get_ammo_in_magazine() if _state != null else 0

func get_ammo_in_reserve() -> int:
	return _state.get_ammo_in_reserve(_get_inventory()) if _state != null else 0

func get_magazine_size() -> int:
	return _state.get_magazine_size() if _state != null else 0

func is_reloading() -> bool:
	return _state.is_reloading() if _state != null else false

func get_hud_text() -> String:
	if _current_item == null or _definition == null or _state == null:
		return ""
	var text := ""
	if _definition.uses_magazine():
		text = "%d / %d" % [_state.get_ammo_in_magazine(), _state.get_ammo_in_reserve(_get_inventory())]
		if _state.is_reloading():
			text += "\nReloading..."
	elif _definition.ammo_mode == WeaponDefinition.AmmoMode.INVENTORY:
		text = "%d" % _state.get_ammo_in_reserve(_get_inventory())
	elif _definition.ammo_mode == WeaponDefinition.AmmoMode.INFINITE:
		text = "∞"
	return text

func _refresh_weapon() -> void:
	var item := equipment.get_deployed_item() if equipment != null else null
	if item == _current_item:
		return
	_sync_to_item()
	_current_item = item
	_definition = null
	_state = null
	if item == null or not item.definition is WeaponDefinition:
		return
	_definition = item.definition as WeaponDefinition
	_state = WeaponState.new()
	_state.setup(_definition)
	if item.state.has("magazine_ammo"):
		_state.set_magazine_ammo(int(item.state["magazine_ammo"]))
	_sync_to_item()

func _sync_to_item() -> void:
	if _current_item != null and _state != null:
		_current_item.state["magazine_ammo"] = _state.get_ammo_in_magazine()

func _get_inventory() -> Inventory:
	return inventory_component.inventory if inventory_component != null else null

func _can_use() -> bool:
	if _definition == null or _state == null or player == null:
		return false
	if equipment != null and equipment.is_stowed():
		return false
	if get_tree().paused:
		return false
	if Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		return false
	if player.has_method("is_input_locked") and player.is_input_locked():
		return false
	return true

func _try_primary() -> void:
	var attack := _definition.primary_attack
	if attack == null:
		return
	if _state.primary_attack(_time, _get_inventory()):
		_on_attack_started(attack)
	elif _is_out_of_ammo(attack):
		_play_empty()

func _try_secondary() -> void:
	var attack := _definition.secondary_attack
	if attack == null:
		return
	if _state.secondary_attack(_time, _get_inventory()):
		_on_attack_started(attack)
	elif _is_out_of_ammo(attack):
		_play_empty()

func _try_melee() -> void:
	if _definition.melee_attack == null:
		return
	if _state.melee_attack(_time):
		_on_attack_started(_definition.melee_attack)

func _try_reload() -> void:
	if _state.reload(_time, _get_inventory()):
		_sync_to_item()
		if viewmodel != null:
			viewmodel.play_weapon_animation(&"reload", 0.25)
		SoundManager.emit_sound(RELOAD_SOUND, player)

func _on_attack_started(attack: WeaponAttack) -> void:
	_sync_to_item()
	if viewmodel != null:
		viewmodel.play_weapon_animation(attack.viewmodel_animation, 1.0)
	if attack.sound != null:
		SoundManager.emit_sound(attack.sound, player)
	_perform_attack(attack)

func _perform_attack(attack: WeaponAttack) -> void:
	match attack.attack_type:
		WeaponAttack.AttackType.HITSCAN:
			_fire_hitscan(attack)
		WeaponAttack.AttackType.MELEE:
			_perform_melee(attack)
		WeaponAttack.AttackType.PROJECTILE:
			_fire_projectile(attack)

func _fire_hitscan(attack: WeaponAttack) -> void:
	if camera == null:
		return
	var pellets := maxi(attack.pellets, 1)
	for i in pellets:
		var direction := _spread_direction(attack.spread_degrees)
		var from := camera.global_position
		var to := from + direction * attack.max_range
		var world_hit := _raycast_world(from, to)
		var region_hit := _raycast_damage_regions(from, to)
		var region := _get_damage_region(region_hit.get("collider"))
		if region != null and _region_hit_wins(region_hit, world_hit):
			var region_point: Vector3 = region_hit.get("position", to)
			var region_normal: Vector3 = region_hit.get("normal", Vector3.UP)
			var region_entity := region.get_entity()
			if region_entity != null:
				region_entity.apply_region_damage(region, attack.damage, region_point, player)
			_spawn_impact(region_point, region_normal, false)
			continue
		if world_hit.is_empty():
			continue
		var point: Vector3 = world_hit.get("position", to)
		var normal: Vector3 = world_hit.get("normal", Vector3.UP)
		var entity := _find_entity(world_hit.get("collider") as Node)
		_spawn_impact(point, normal, entity == null)
		if entity != null:
			entity.take_damage(attack.damage, player)

func _raycast_world(from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = hit_collision_mask
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = _get_exclude_rids()
	return camera.get_world_3d().direct_space_state.intersect_ray(query)

func _raycast_damage_regions(from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = hitbox_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = false
	query.exclude = _get_exclude_rids()
	return camera.get_world_3d().direct_space_state.intersect_ray(query)

func _get_damage_region(collider: Variant) -> DamageRegion:
	return collider as DamageRegion

func _region_hit_wins(region_hit: Dictionary, world_hit: Dictionary) -> bool:
	if region_hit.is_empty():
		return false
	if world_hit.is_empty():
		return true
	var region := _get_damage_region(region_hit.get("collider"))
	if region == null:
		return false
	var region_entity := region.get_entity()
	var world_entity := _find_entity(world_hit.get("collider") as Node)
	# The solid body capsule can sit in front of the actual region areas. If both
	# hits belong to the same entity, trust the region.
	if region_entity != null and region_entity == world_entity:
		return true
	var from := camera.global_position
	var region_distance := from.distance_to(region_hit.get("position", from))
	var world_distance := from.distance_to(world_hit.get("position", from))
	return region_distance <= world_distance + 0.05

func _perform_melee(attack: WeaponAttack) -> void:
	if player == null:
		return
	# A box from the floor up to chest height, so small creatures and low objects
	# are hittable without requiring pixel-perfect aim.
	var reach := maxf(attack.max_range, 0.1)
	var yaw := player.rotation.y
	var forward := -Vector3(sin(yaw), 0.0, cos(yaw))
	var center := player.global_position + forward * reach * 0.5 - Vector3(0.0, melee_floor_offset, 0.0)
	var box := BoxShape3D.new()
	box.size = Vector3(melee_width, melee_height, reach)
	var region_query := PhysicsShapeQueryParameters3D.new()
	region_query.shape = box
	region_query.collision_mask = hitbox_collision_mask
	region_query.collide_with_areas = true
	region_query.collide_with_bodies = false
	region_query.exclude = _get_exclude_rids()
	region_query.margin = 0.0
	region_query.transform = Transform3D(Basis(Vector3.UP, yaw), center)
	var region := _select_melee_region(
		player.get_world_3d().direct_space_state.intersect_shape(region_query, 16),
		center
	)
	if region != null:
		var region_entity := region.get_entity()
		if region_entity != null:
			region_entity.apply_region_damage(region, attack.damage, region.global_position, player)
			_spawn_impact(region.global_position, -forward, false)
			return
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.collision_mask = hit_collision_mask
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = _get_exclude_rids()
	query.margin = 0.0
	query.transform = Transform3D(Basis(Vector3.UP, yaw), center)
	var results := player.get_world_3d().direct_space_state.intersect_shape(query, 8)
	for result in results:
		var entity := _find_entity(result.get("collider") as Node)
		if entity != null:
			entity.take_damage(attack.damage, player)
			var hit_height := maxf(entity.get_visual_size() * 0.5, 0.1)
			_spawn_impact(entity.global_position + Vector3.UP * hit_height, -forward, false)
			break

func _select_melee_region(results: Array[Dictionary], center: Vector3) -> DamageRegion:
	var best: DamageRegion
	var best_distance := INF
	for result in results:
		var region := result.get("collider") as DamageRegion
		if region == null:
			continue
		var entity := region.get_entity()
		if entity == null or not entity.is_alive():
			continue
		var distance := center.distance_squared_to(region.global_position)
		if distance < best_distance:
			best_distance = distance
			best = region
	return best

func _spawn_impact(point: Vector3, normal: Vector3, allow_decal: bool) -> void:
	var parent := player.get_parent() if player != null else get_tree().current_scene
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

func _is_out_of_ammo(attack: WeaponAttack) -> bool:
	if _definition == null or _state == null or attack == null or attack.ammo_cost <= 0:
		return false
	match _definition.ammo_mode:
		WeaponDefinition.AmmoMode.MAGAZINE:
			return _state.get_ammo_in_magazine() < attack.ammo_cost
		WeaponDefinition.AmmoMode.INVENTORY:
			return _state.get_ammo_in_reserve(_get_inventory()) < attack.ammo_cost
	return false

func _play_empty() -> void:
	if _time - _last_empty_time < 0.25:
		return
	_last_empty_time = _time
	SoundManager.emit_sound(EMPTY_SOUND, player)

func _fire_projectile(attack: WeaponAttack) -> void:
	if attack.projectile_scene == null or player == null:
		return
	var projectile := attack.projectile_scene.instantiate()
	if projectile == null:
		return
	var parent := player.get_parent()
	if parent == null:
		return
	parent.add_child(projectile)
	if projectile is Node3D:
		(projectile as Node3D).global_position = camera.global_position
		if projectile.has_method("launch"):
			projectile.call("launch", _spread_direction(attack.spread_degrees))

func _spread_direction(degrees: float) -> Vector3:
	var forward := -camera.global_transform.basis.z
	if degrees <= 0.0:
		return forward
	var spread := deg_to_rad(degrees)
	var offset := camera.global_transform.basis.x * randf_range(-spread, spread)
	offset += camera.global_transform.basis.y * randf_range(-spread, spread)
	return (forward + offset).normalized()

func _find_entity(node: Node) -> Entity:
	var current := node
	while current != null:
		var entity := current as Entity
		if entity != null:
			return entity
		current = current.get_parent()
	return null

func _get_exclude_rids() -> Array[RID]:
	if _exclude_rids.is_empty() and player != null:
		if player is CollisionObject3D:
			_exclude_rids.append((player as CollisionObject3D).get_rid())
		for child in player.find_children("*", "CollisionObject3D", true, false):
			_exclude_rids.append((child as CollisionObject3D).get_rid())
	return _exclude_rids

func _ensure_action(action: StringName, keycode: Key) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action)
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	InputMap.action_add_event(action, event)
