extends Node
## The player's hands. E talks/picks up through InteractionComponents, Z grabs
## and releases a world item, G drops the deployed equipment item, and Q swaps
## equipment slots. Held items follow the camera but get pushed out of walls.

const WORLD_ITEM_SCENE := preload("res://items/world_item.tscn")
const PICK_UP_INTERACTION := preload("res://interaction/pick_up_interaction.tres")
const DEFAULT_DROP_SOUND := preload("res://sound/definitions/item_drop.tres")
const Z_HOLD_STOW_REASON := &"z_hold"
## Rotation is split into small steps so a blocked corner halts at the last
## collision-free angle instead of rejecting a whole mouse-motion event.
const MAX_ROTATE_STEP_RADIANS := 0.035
## Probe rotation slightly above the floor so a resting contact does not block
## every attempt; walls and other tall obstacles are still detected.
const ROTATE_TEST_LIFT := 0.03
## Cap on the wall-clock delta between mouse-motion events used for the speed
## limit, so a long pause cannot produce a large rotation burst.
const MAX_ROTATE_INPUT_DT := 0.05
## Ground drags advance in small overlap-tested steps so they cannot tunnel
## through other items and are not left behind when a target is blocked.
const GROUND_DRAG_STEP := 0.1
const MAX_GROUND_DRAG_STEPS := 10
## Tinderbox lob: slow underhand spit, biased upward from the aim dir.
const TINDERBOX_SPEED := 2.5
const TINDERBOX_UP_BIAS := 0.5
const TINDERBOX_SPAWN_DROP := 0.275
const TINDERBOX_SPAWN_FORWARD := 0.4
## Bow: 600 ms to nock (reversible on release), then 2 s to full draw.
const BOW_NOCK_SECONDS := 0.6
const BOW_FULL_DRAW_SECONDS := 1.6
const BOW_MIN_SPEED := 5.0
const BOW_MAX_SPEED := 33.0
## Small hop-up on release: arrows launch ~2 degrees above the aim
## direction (also roughly compensates drop at medium range).
const BOW_HOP_UP_DEGREES := 2.0
const ARROW_DEFINITION := preload("res://items/definitions/arrow.tres")

## Maximum camera-to-target distance for E interactions and Z grabs.
@export var interaction_range: float = 1.0
@export var interaction_ray_length: float = 5.0
@export_flags_3d_physics var interaction_collision_mask: int = 3
@export var max_interaction_angle_degrees: float = 10.0
@export var hold_distance: float = 0.6
@export var hold_surface_clearance: float = 0.05
## Radians of held-object yaw per pixel of horizontal mouse motion.
@export var rotate_sensitivity: float = 0.005
## Yaw speed for a light object, in radians per second.
@export var rotate_base_speed_rad_per_sec: float = 6.0
## Objects at or below this mass use the base speed; heavier objects scale down.
@export var rotate_reference_mass_kg: float = 20.0
## Curvature of the mass speed falloff. 1.0 is inverse-linear.
@export var rotate_mass_speed_exponent: float = 0.75
## Lower bound so very heavy objects still rotate, just very slowly.
@export var rotate_min_mass_speed_factor: float = 0.05
@export var heavy_drag_speed_multiplier: float = 0.2
@export var drag_slide_distance: float = 0.9
@export_flags_3d_physics var hold_collision_mask: int = 3
@export var hold_action: StringName = &"hold"
@export var prevent_illegal_drop: bool = true
@export var interact_action: StringName = &"interact"
## Keep the menu implementation available, but doors currently use item-use mode.
@export var interaction_menu_enabled: bool = false
@export var interaction_menu_hold_time: float = 0.3
@export var stow_action: StringName = &"stow"
@export var drop_action: StringName = &"drop"
@export var quick_switch_action: StringName = &"quick_switch"
@export var world_items_parent_path: NodePath = ^"../../WorldItems"
@export var drop_sound: SoundDefinition
## Same definition, different gain: useful later for quiet vs loud drops.
@export var drop_gain_db: float = 0.0

@onready var player: CharacterBody3D = get_parent() as CharacterBody3D
@onready var camera: Camera3D = get_node_or_null("../Camera") as Camera3D
@onready var inventory_component: InventoryComponent = player.get_node_or_null("InventoryComponent") as InventoryComponent
@onready var equipment_component: EquipmentComponent = player.get_node_or_null("Equipment") as EquipmentComponent
@onready var world_items_parent: Node3D = get_node_or_null(world_items_parent_path) as Node3D
@onready var throw_component: ThrowComponent = player.get_node_or_null("Throw") as ThrowComponent

var held_item: WorldItem
var dragged_corpse: Entity
var _drag_offset: Vector3
var _hold_query: PhysicsShapeQueryParameters3D
var _focused_interaction_distance: float = 0.0
var _interact_holding: bool = false
var _interact_hold_time: float = 0.0
var _pouring: bool = false
var _pour_stream_accum: float = 0.0
var _tinder_ready_at: float = 0.0
enum BowPhase { IDLE, NOCKING, DRAWING, CANCELLING }
var _bow_phase: int = BowPhase.IDLE
var _bow_nock: float = 0.0
var _bow_draw: float = 0.0
var _bow_viewmodel: Node = null
var _z_hold_stowed: bool = false
var _rotation_look_locked: bool = false
var _last_rotate_input_time: float = 0.0
var _menu_component: InteractionComponent
var _menu_actions: Array[Interaction] = []

func _ready() -> void:
	if drop_sound == null:
		drop_sound = DEFAULT_DROP_SOUND
	_ensure_action(stow_action, KEY_F)
	var drips := get_tree().root.get_node_or_null("DripDecals")
	if drips != null and drips.has_signal("landed"):
		drips.connect("landed", _on_droplet_landed)

func _physics_process(delta: float) -> void:
	_update_rotation_lock()
	# Dialogue, inventory, and pause all lock player input; do not fight them.
	if player != null and player.has_method("is_input_locked") and player.is_input_locked():
		_close_menu()
		_release_corpse()
		if held_item != null and held_item.is_heavy():
			_set_heavy_drag(false)
		_sync_z_hold_stow()
		return
	if InteractionMenu.is_open():
		if _menu_component == null or not is_instance_valid(_menu_component) or _find_focused_interaction_component() != _menu_component:
			_close_menu()
	if held_item != null and not is_instance_valid(held_item):
		held_item = null
		_set_heavy_drag(false)
	if dragged_corpse != null and not is_instance_valid(dragged_corpse):
		dragged_corpse = null
		_set_heavy_drag(false)
	if held_item != null:
		_update_hold_position()
		if Input.is_action_just_pressed(hold_action):
			_try_release()
	elif dragged_corpse != null:
		_update_corpse_drag()
		if Input.is_action_just_pressed(hold_action):
			_release_corpse()
	elif Input.is_action_just_pressed(hold_action) and not _is_player_climbing():
		_try_grab()
	_sync_z_hold_stow()
	_handle_interact_input(delta)
	_update_pour(delta)
	_update_bow_draw(delta)
	if Input.is_action_just_pressed(drop_action):
		_try_drop()
	if Input.is_action_just_pressed(quick_switch_action):
		_try_quick_switch()
	if Input.is_action_just_pressed(stow_action) and not ItemUseController.is_active() and not _z_hold_stowed:
		if equipment_component != null:
			equipment_component.toggle_stowed()

func _unhandled_input(event: InputEvent) -> void:
	if _handle_throw_input(event):
		return
	if _handle_rotate_input(event):
		return
	if not InteractionMenu.is_open():
		return
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key_event := event as InputEventKey
	var code := key_event.keycode if key_event.keycode != 0 else key_event.physical_keycode
	if code == KEY_ESCAPE:
		_close_menu()
		get_viewport().set_input_as_handled()
		return
	var index := int(code - KEY_1)
	if index < 0 or index >= _menu_actions.size():
		return
	_execute_action(_menu_component, _menu_actions[index])
	_close_menu()
	get_viewport().set_input_as_handled()

func _handle_interact_input(delta: float) -> void:
	if InteractionMenu.is_open():
		_interact_holding = false
		return
	if _is_player_climbing():
		if Input.is_action_just_pressed(interact_action):
			player.call("exit_climbing", false)
		return
	if Input.is_action_just_pressed(interact_action):
		_interact_holding = true
		_interact_hold_time = 0.0
	if _interact_holding and Input.is_action_pressed(interact_action):
		_interact_hold_time += delta
		if _interact_hold_time >= interaction_menu_hold_time:
			if _try_hold_equip():
				_interact_holding = false
				_interact_hold_time = 0.0
			else:
				_open_action_menu()
	if _interact_holding and Input.is_action_just_released(interact_action):
		_interact_holding = false
		# If we managed to open the multi-action menu, releasing E should not
		# also trigger the default action.
		if not InteractionMenu.is_open():
			_try_interact_default()

func _try_interact_default() -> void:
	var component := _find_focused_interaction_component()
	if component == null:
		_try_enter_climbing()
		return
	var actions := component.get_available_interactions(_make_context())
	if actions.is_empty():
		return
	_execute_action(component, actions[0])


func _is_equippable(item: ItemInstance) -> bool:
	if item == null or item.definition == null:
		return false
	# Equippable iff defined as a weapon. Everything else (corpses,
	# boxes, keys, ammo) can be picked up/held but never equipped.
	return item.definition is WeaponDefinition


## Holding E past the menu threshold on an equippable world item picks it up,
## equips it into the currently deployed slot (unequipping the occupant back
## to inventory-only), and deploys that slot unless a stow mode blocks it.
func _try_hold_equip() -> bool:
	if equipment_component == null or inventory_component == null or inventory_component.inventory == null:
		return false
	var component := _find_focused_interaction_component()
	if component == null:
		return false
	var world_item := component.get_target() as WorldItem
	if world_item == null or not world_item.can_pick_up or not world_item.can_be_removed():
		return false
	var instance := world_item.get_item_instance()
	if not _is_equippable(instance):
		return false
	var context := _make_context()
	if context == null:
		return false
	var picked_up := false
	for action in component.get_available_interactions(context):
		if action is PickUpInteraction:
			_execute_action(component, action)
			picked_up = inventory_component.inventory.items.has(instance)
			break
	if not picked_up:
		return false
	var slot := equipment_component.get_deployed_slot()
	equipment_component.unequip(slot)
	if equipment_component.equip(instance, slot):
		equipment_component.deploy(slot)
		if equipment_component.is_stowed() and not equipment_component.has_any_stow_request():
			equipment_component.set_stowed(false)
	return true

## Continuous pour stream: ballistic fuel droplets from the can
## spout to the aim point, ~50% more volume/sec than the old
## tick-grow-circle pour (0.5 units per 0.22 s). Landings splat the
## fuel mask channel and deposit into small burnable puddles along
## the trail (see _on_droplet_landed).
const POUR_STREAM_DROPLETS_PER_SECOND := 40.0
const POUR_STREAM_SPLAT_AMOUNT := 0.35
const POUR_STREAM_SPLAT_RADIUS := 0.07
const POUR_DEPOSIT_AMOUNT := 0.085
const POUR_DEPOSIT_MERGE_DIST := 0.22
const FUEL_LIQUID := preload("res://world/liquids/fuel.tres")
const CHANNEL_FUEL := 0


func _can_pour() -> bool:
	if equipment_component == null:
		return false
	var item := equipment_component.get_deployed_item()
	return item != null and item.definition != null and item.definition.has_tag(&"pour_fuel") and not equipment_component.is_stowed()


func _update_pour(delta: float) -> void:
	if not _pouring:
		return
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or not _can_pour():
		_pouring = false
		_pour_stream_accum = 0.0
		return
	_pour_stream_accum += delta * POUR_STREAM_DROPLETS_PER_SECOND
	var spawns := 0
	while _pour_stream_accum >= 1.0 and spawns < 4:
		_pour_stream_accum -= 1.0
		spawns += 1
		_spawn_stream_droplet()
	if _pour_stream_accum > 3.0:
		_pour_stream_accum = 3.0


func _can_fire_bow() -> bool:
	if equipment_component == null:
		return false
	var item := equipment_component.get_deployed_item()
	return item != null and item.definition != null and item.definition.has_tag(&"bow") and not equipment_component.is_stowed()


func _has_arrow_ammo() -> bool:
	return inventory_component != null and inventory_component.has_definition(ARROW_DEFINITION, 1)


func _consume_arrow_ammo() -> bool:
	if inventory_component == null or inventory_component.inventory == null:
		return false
	if not _has_arrow_ammo():
		return false
	var remaining := 1
	for stack in inventory_component.inventory.find_definition(ARROW_DEFINITION):
		if remaining <= 0:
			break
		var take := mini(stack.quantity, remaining)
		inventory_component.inventory.remove_item(stack, take)
		remaining -= take
	return remaining == 0


## True while a nock or draw is in progress. Player uses this to cap
## movement at walk speed while the bow is occupied.
func is_bow_occupied() -> bool:
	return _bow_phase == BowPhase.NOCKING or _bow_phase == BowPhase.DRAWING


## Hold LMB to nock, then draw. Releasing during the nock reverses the
## nock animation and cancels without spending ammo; releasing during
## the draw looses the arrow with speed/damage scaled by draw amount.
func _update_bow_draw(delta: float) -> void:
	if _bow_phase == BowPhase.IDLE:
		return
	if not _can_fire_bow():
		_reset_bow_state()
		return
	match _bow_phase:
		BowPhase.NOCKING:
			_bow_nock = minf(_bow_nock + delta / BOW_NOCK_SECONDS, 1.0)
			if _bow_nock >= 1.0:
				_bow_phase = BowPhase.DRAWING
		BowPhase.DRAWING:
			_bow_draw = minf(_bow_draw + delta / BOW_FULL_DRAW_SECONDS, 1.0)
		BowPhase.CANCELLING:
			_bow_nock = maxf(_bow_nock - delta / BOW_NOCK_SECONDS, 0.0)
			_bow_draw = 0.0
			if _bow_nock <= 0.0:
				_bow_phase = BowPhase.IDLE
	_set_bow_visuals()


func _set_bow_visuals() -> void:
	if _bow_viewmodel != null and is_instance_valid(_bow_viewmodel):
		_bow_viewmodel.call("set_nock_amount", _bow_nock)
		_bow_viewmodel.call("set_draw_amount", _bow_draw)


func _reset_bow_state() -> void:
	_bow_phase = BowPhase.IDLE
	_bow_nock = 0.0
	_bow_draw = 0.0
	_set_bow_visuals()


func _release_bow_arrow() -> void:
	var draw_amount := _bow_draw
	_reset_bow_state()
	if camera == null or player == null:
		return
	if not _consume_arrow_ammo():
		return
	var power := pow(draw_amount, 1.4)
	var forward_full := -camera.global_transform.basis.z.normalized()
	# Small angular error on every shot (~1-2 cm deviation at 10 m) so
	# consecutive arrows don't stack longitudinally into the same hole.
	var error_axis := forward_full.cross(Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)))
	if error_axis.length_squared() < 0.0001:
		error_axis = forward_full.cross(Vector3.UP)
	forward_full = forward_full.rotated(error_axis.normalized(), randf_range(0.0008, 0.0022)).normalized()
	# Hop-up: tilt the launch ~2 degrees above the aim direction.
	forward_full = forward_full.rotated(camera.global_transform.basis.x.normalized(), deg_to_rad(BOW_HOP_UP_DEGREES)).normalized()
	# Spawn ON the launch line (not the flattened forward at eye
	# height): the arrow's tail sits 0.225 m behind its origin, so a
	# flat-forward spawn puts the tail above the camera when aiming
	# down at close range. 0.55 m along the launch direction keeps
	# the whole shaft ahead of the eye.
	var spawn_pos := camera.global_position + forward_full * 0.55 + camera.global_transform.basis * Vector3(0.05, -0.06, 0.0)
	var arrow := ArrowProjectile.new()
	arrow.draw_amount = draw_amount
	arrow.damage = 30.0 * power
	arrow.velocity = forward_full * lerpf(BOW_MIN_SPEED, BOW_MAX_SPEED, power)
	arrow.shooter = player
	var parent: Node = world_items_parent if world_items_parent != null else get_tree().current_scene
	parent.add_child(arrow)
	arrow.global_position = spawn_pos
	var up := Vector3.UP if absf(forward_full.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	arrow.look_at(spawn_pos + forward_full, up)


func _can_fire_tinderbox() -> bool:
	if equipment_component == null:
		return false
	var item := equipment_component.get_deployed_item()
	return item != null and item.definition != null and item.definition.has_tag(&"tinderbox") and not equipment_component.is_stowed()


## Primary fire for the tinderbox: spit a single ballistic ember from
## hip height just outside the front of the player's hitbox, lobbed
## upward from the aim direction like an underhand toss (slow arc).
## The ember ignites flammables on contact (EmberSystem), like flame spits.
func _fire_tinderbox() -> void:
	if camera == null or player == null:
		return
	var now_sec := Time.get_ticks_msec() / 1000.0
	if now_sec < _tinder_ready_at:
		return
	_tinder_ready_at = now_sec + 0.3
	var embers := get_node_or_null("/root/EmberSystem")
	if embers == null:
		return
	var forward_full := -camera.global_transform.basis.z.normalized()
	var forward_flat := Vector3(forward_full.x, 0.0, forward_full.z)
	if forward_flat.length_squared() < 0.0001:
		forward_flat = forward_full
	var spawn_pos := Vector3(camera.global_position.x, player.global_position.y - TINDERBOX_SPAWN_DROP, camera.global_position.z) + forward_flat.normalized() * TINDERBOX_SPAWN_FORWARD
	var launch_dir := (forward_full + Vector3.UP * TINDERBOX_UP_BIAS).normalized()
	embers.call("spawn_spitting", spawn_pos, launch_dir * TINDERBOX_SPEED, 1.0)


## One ballistic stream droplet from the can spout (offset from the
## camera like the held jerrycan) to the current aim ground point,
## with slight velocity jitter so the stream reads as liquid, not a
## laser. Flight time scales with distance for a pouring arc.
func _spawn_stream_droplet() -> void:
	if camera == null or player == null:
		return
	var system := get_tree().root.get_node_or_null("DripDecals")
	if system == null:
		return
	var from := camera.global_position
	var to := from + -camera.global_transform.basis.z * 5.0
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return
	var hit_pos: Vector3 = hit.get("position", to)
	var spout := camera.global_position + camera.global_transform.basis * Vector3(0.18, -0.32, -0.45)
	var dist := spout.distance_to(hit_pos)
	var flight := clampf(dist / 7.0, 0.20, 0.50)
	var vel := (hit_pos - spout) / flight + Vector3.UP * (0.5 * 9.8 * flight)
	vel = vel * randf_range(0.97, 1.03) + camera.global_transform.basis.x * randf_range(-0.12, 0.12)
	system.call("spawn_droplet", spout, vel, CHANNEL_FUEL, POUR_STREAM_SPLAT_AMOUNT, POUR_STREAM_SPLAT_RADIUS, hit_pos.y)


## Fuel droplet landed: deposit into the nearest small trail puddle
## (creating one if needed). Deposits stay small (merge radius
## 0.22 m); the elongated trail comes from deposits laid along the
## stream path, and each deposit is a normal fuel CombustibleComponent
## so fire chain-ignites along the trail and evaporation/char burn
## down per deposit as before.
func _on_droplet_landed(pos: Vector3, channel: int) -> void:
	if channel != CHANNEL_FUEL:
		return
	for node in get_tree().get_nodes_in_group("puddles"):
		var existing := node as Puddle
		if existing != null and existing.liquid == FUEL_LIQUID and existing.global_position.distance_to(pos) < POUR_DEPOSIT_MERGE_DIST:
			existing.add_liquid(POUR_DEPOSIT_AMOUNT)
			return
	var puddle := Puddle.new()
	puddle.liquid = FUEL_LIQUID
	puddle.radius = Puddle.START_RADIUS
	get_tree().current_scene.add_child(puddle)
	puddle.global_position = pos + Vector3.UP * 0.01
	puddle.align_to_surface(Vector3.UP, player.rotation.y + PI if player != null else 0.0)


func _is_player_climbing() -> bool:
	return player != null and player.has_method("is_climbing") and bool(player.call("is_climbing"))


func _try_enter_climbing() -> bool:
	var found := _find_focused_climbable()
	if not found.is_empty() and player != null and player.has_method("enter_climbing"):
		if bool(player.call("enter_climbing", found["body"], found["point"], found["normal"])):
			return true
	return _try_begin_climb_descent()


func _find_focused_climbable() -> Dictionary:
	if camera == null or player == null:
		return {}
	var from := camera.global_position
	var to := from + -camera.global_transform.basis.z * interaction_ray_length
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = interaction_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return {}
	var hit_position: Vector3 = hit.get("position", to)
	if from.distance_to(hit_position) > interaction_range:
		return {}
	var hit_normal: Vector3 = hit.get("normal", Vector3.UP)
	var node := hit.get("collider") as Node
	while node != null:
		if node.has_method("is_climbable") and bool(node.call("is_climbable")):
			if node.has_method("is_climbable_face") and not bool(node.call("is_climbable_face", hit_normal)):
				node = node.get_parent()
				continue
			return {"body": node, "point": hit_position, "normal": hit_normal}
		node = node.get_parent()
	return {}


func _try_begin_climb_descent() -> bool:
	if player == null or not player.has_method("begin_climb_descent"):
		return false
	var found := _find_focused_climb_descent()
	if found.is_empty():
		return false
	return bool(player.call("begin_climb_descent", found["body"], found["edge_point"], found["normal"]))


func _find_focused_climb_descent() -> Dictionary:
	if camera == null or player == null:
		return {}
	var from := camera.global_position
	var to := from + -camera.global_transform.basis.z * interaction_ray_length
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = interaction_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return {}
	var hit_position: Vector3 = hit.get("position", to)
	if Vector2(hit_position.x - player.global_position.x, hit_position.z - player.global_position.z).length() > interaction_range:
		return {}
	var hit_normal: Vector3 = hit.get("normal", Vector3.ZERO)
	if hit_normal.normalized().y < 0.7:
		return {}
	var node := hit.get("collider") as Node
	var climb_body: Node3D = null
	while node != null:
		if node.has_method("is_climbable") and bool(node.call("is_climbable")):
			climb_body = node as Node3D
			break
		node = node.get_parent()
	if climb_body == null:
		return {}
	var face_normal: Vector3 = ClimbComponent.resolve_climb_face_normal(climb_body, hit_position)
	if face_normal.length_squared() < 0.0001 or absf(face_normal.y) > 0.7:
		return {}
	var edge_point: Vector3 = ClimbComponent.compute_top_edge_point(climb_body, hit_position, face_normal)
	return {"body": climb_body, "edge_point": edge_point, "normal": face_normal}


func _open_action_menu() -> void:
	if not interaction_menu_enabled:
		return
	var component := _find_focused_interaction_component()
	if component == null:
		return
	var actions := component.get_available_interactions(_make_context())
	if actions.size() <= 1:
		return
	_menu_component = component
	_menu_actions = actions
	InteractionMenu.open(actions, component.get_display_name())

func _close_menu() -> void:
	if InteractionMenu.is_open():
		InteractionMenu.close()
	_menu_component = null
	_menu_actions.clear()

## Drop every transient hand/interaction state when the player dies. The death
## screen calls this before applying the terminal input lock.
func clear_for_death() -> void:
	_close_menu()
	_release_corpse()
	if held_item != null:
		if is_instance_valid(held_item):
			held_item.release_hold()
		held_item = null
	_drag_offset = Vector3.ZERO
	_interact_holding = false
	_interact_hold_time = 0.0
	_set_heavy_drag(false)
	_sync_z_hold_stow()

func _execute_action(component: InteractionComponent, action: Interaction) -> void:
	if component == null or action == null:
		return
	var context := _make_context()
	if context == null:
		return
	var target := component.get_target()
	var executed := component.execute_action(action, context)
	if executed and target == held_item:
		held_item = null
	if executed and dragged_corpse != null and target == dragged_corpse:
		dragged_corpse = null
		_drag_offset = Vector3.ZERO

func _make_context() -> InteractionContext:
	if player == null:
		return null
	return InteractionContext.new(
		player,
		inventory_component.inventory if inventory_component != null else null
	)

func _try_grab() -> void:
	var item := get_focused_item(true)
	if item != null and item.try_hold(player):
		held_item = item
		if held_item.is_heavy():
			_set_heavy_drag(true)
			_drag_offset = _capture_drag_offset(held_item)
		_update_hold_position()
		return
	var corpse := get_focused_corpse()
	if corpse != null:
		dragged_corpse = corpse
		if not _corpse_is_small(corpse):
			_set_heavy_drag(true)
			_drag_offset = _capture_drag_offset(corpse)
		_update_corpse_drag()

## Remember where the body was relative to the cursor at grab time, so dragging
## does not snap the object origin onto the cursor.
func _capture_drag_offset(source: Node3D) -> Vector3:
	if source == null:
		return Vector3.ZERO
	var cursor_point := _get_cursor_ground_point()
	return Vector3(
		source.global_position.x - cursor_point.x,
		0.0,
		source.global_position.z - cursor_point.z
	)



func _find_focused_interaction_component() -> InteractionComponent:
	_focused_interaction_distance = 0.0
	if camera == null or player == null:
		return null
	var from := camera.global_position
	var to := from + -camera.global_transform.basis.z * interaction_ray_length
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = interaction_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	var collider := hit.get("collider") as Node
	if collider == null:
		return null
	var hit_position: Vector3 = hit.get("position", to)
	# Measure the same way the HUD labels it: true camera-to-hit distance.
	# The old horizontal-only check made floor items and corpses feel reachable
	# from well over a metre away.
	var distance := from.distance_to(hit_position)
	if distance > interaction_range:
		return null
	_focused_interaction_distance = distance
	# The ray may hit a collision body or a child of the actual target; walk the
	# component list and match either case.
	for node in get_tree().get_nodes_in_group("interaction_components"):
		var component := node as InteractionComponent
		if component == null:
			continue
		if component.interaction == null and component.interactions.is_empty():
			continue
		var target := component.get_target()
		if target == null:
			continue
		if target == collider or target.is_ancestor_of(collider):
			return component
	return null

func get_focused_interaction_target() -> Node3D:
	var component := _find_focused_interaction_component()
	if component != null:
		return component.get_target() as Node3D
	# Z-grabbable world items without an InteractionComponent still read as
	# focused targets, so the debug overlay can name and measure them.
	return get_focused_item(true)

func get_focused_interaction_distance() -> float:
	return _focused_interaction_distance

func get_interaction_prompt_text() -> String:
	if player == null or camera == null or get_tree().paused:
		return ""
	if player.has_method("is_input_locked") and bool(player.call("is_input_locked")):
		return ""
	if InteractionMenu.is_open() or ItemUseController.is_active():
		return ""
	if _is_player_climbing():
		return _format_prompt_segment(Localization.t(&"interaction.prompt.let_go", "Let Go"), interact_action)
	if held_item != null or dragged_corpse != null:
		var held_prompts: Array[String] = []
		if _can_throw_held() or _can_throw_corpse():
			held_prompts.append(_format_control_prompt_segment(Localization.t(&"interaction.prompt.throw", "Throw"), "LMB"))
		held_prompts.append(_format_prompt_segment(Localization.t(&"interaction.prompt.release", "Release"), hold_action))
		return ", ".join(held_prompts)
	var e_prompt := ""
	var component := _find_focused_interaction_component()
	if component != null:
		var actions := component.get_available_interactions(_make_context())
		if not actions.is_empty():
			e_prompt = _format_prompt_segment(actions[0].get_display_name(), interact_action)
	elif not _find_focused_climbable().is_empty() or not _find_focused_climb_descent().is_empty():
		e_prompt = _format_prompt_segment(Localization.t(&"interaction.prompt.climb", "Climb"), interact_action)
	var z_prompt := ""
	var item := get_focused_item(true)
	if item != null and not item.is_thrown and item.can_be_removed():
		var verb_key: StringName = &"interaction.prompt.drag" if item.is_heavy() else &"interaction.prompt.hold"
		var fallback := "Drag" if item.is_heavy() else "Hold"
		z_prompt = _format_prompt_segment(Localization.t(verb_key, fallback), hold_action)
	if z_prompt.is_empty():
		var corpse := get_focused_corpse()
		if corpse != null:
			var verb_key: StringName = &"interaction.prompt.hold" if _corpse_is_small(corpse) else &"interaction.prompt.drag"
			var fallback := "Hold" if _corpse_is_small(corpse) else "Drag"
			z_prompt = _format_prompt_segment(Localization.t(verb_key, fallback), hold_action)
	var prompts: Array[String] = []
	if not z_prompt.is_empty():
		prompts.append(z_prompt)
	if not e_prompt.is_empty():
		prompts.append(e_prompt)
	if item != null and _is_equippable(item.get_item_instance()):
		prompts.append(_format_prompt_segment(Localization.t(&"interaction.prompt.hold_equip", "Hold to equip"), interact_action))
	return ", ".join(prompts)

func _format_prompt_segment(verb: String, action: StringName) -> String:
	return _format_control_prompt_segment(verb, _format_action_control(action))

func _format_control_prompt_segment(verb: String, control: String) -> String:
	if control.is_empty():
		return verb
	return "%s (%s)" % [verb, control]

func _format_action_control(action: StringName) -> String:
	if not InputMap.has_action(action):
		return ""
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			var key_event := event as InputEventKey
			var keycode := key_event.get_physical_keycode_with_modifiers()
			if int(keycode) == 0:
				keycode = key_event.get_keycode_with_modifiers()
			var text := OS.get_keycode_string(keycode)
			if not text.is_empty():
				return text
	return ""

func _try_drop() -> void:
	if equipment_component == null:
		return
	var slot := equipment_component.get_deployed_slot()
	var item := equipment_component.get_slot(slot)
	if item == null:
		return
	# Unequip first so the dropped item cannot stay attached to the player.
	if equipment_component.unequip(slot):
		drop_item(item)

## LMB throws the Z-held world item first; otherwise it throws the equipped
## throwable. Handle it here so the same click cannot also fire the weapon.
func _handle_throw_input(event: InputEvent) -> bool:
	if throw_component == null or not event is InputEventMouseButton:
		return false
	var mouse_event := event as InputEventMouseButton
	if mouse_event.button_index != MOUSE_BUTTON_LEFT:
		return false
	if _can_fire_bow() and _has_arrow_ammo():
		if mouse_event.pressed:
			if _bow_phase == BowPhase.IDLE:
				_bow_phase = BowPhase.NOCKING
				_bow_nock = 0.0
				_bow_draw = 0.0
				_bow_viewmodel = get_tree().get_first_node_in_group("bow_viewmodels")
				_set_bow_visuals()
				get_viewport().set_input_as_handled()
				return true
			if _bow_phase == BowPhase.CANCELLING:
				_bow_phase = BowPhase.NOCKING
				_set_bow_visuals()
				get_viewport().set_input_as_handled()
				return true
		elif _bow_phase == BowPhase.NOCKING:
			_bow_phase = BowPhase.CANCELLING
			get_viewport().set_input_as_handled()
			return true
		elif _bow_phase == BowPhase.DRAWING:
			_release_bow_arrow()
			get_viewport().set_input_as_handled()
			return true
	if not mouse_event.pressed:
		return false
	if _can_pour():
		_pouring = true
		_pour_stream_accum = 0.0
		get_viewport().set_input_as_handled()
		return true
	if _can_fire_tinderbox():
		_fire_tinderbox()
		get_viewport().set_input_as_handled()
		return true
	if _can_throw_held():
		if not throw_component.throw_world_item(held_item):
			return false
		held_item = null
		_drag_offset = Vector3.ZERO
		_set_heavy_drag(false)
		get_viewport().set_input_as_handled()
		return true
	if _can_throw_corpse():
		if not throw_component.throw_object(dragged_corpse, null, null, dragged_corpse.global_position):
			return false
		dragged_corpse = null
		_drag_offset = Vector3.ZERO
		_set_heavy_drag(false)
		get_viewport().set_input_as_handled()
		return true
	if throw_component.can_throw_equipped():
		throw_component.throw_equipped()
		get_viewport().set_input_as_handled()
		return true
	return false

func _can_throw_held() -> bool:
	if held_item == null or not is_instance_valid(held_item):
		return false
	if held_item.is_heavy():
		return false
	if player == null or get_tree().paused:
		return false
	if player.has_method("is_input_locked") and player.is_input_locked():
		return false
	if Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		return false
	return not ItemUseController.is_active() and not InteractionMenu.is_open()

func _can_throw_corpse() -> bool:
	if dragged_corpse == null or not is_instance_valid(dragged_corpse):
		return false
	if not _corpse_is_small(dragged_corpse):
		return false
	if player == null or get_tree().paused:
		return false
	if player.has_method("is_input_locked") and player.is_input_locked():
		return false
	if Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		return false
	return not ItemUseController.is_active() and not InteractionMenu.is_open()

func _ensure_action(action: StringName, keycode: Key) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action)
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	InputMap.action_add_event(action, event)

func _try_quick_switch() -> void:
	if equipment_component != null:
		equipment_component.quick_switch()

func drop_item(instance: ItemInstance) -> bool:
	if instance == null or inventory_component == null or inventory_component.inventory == null:
		return false
	var inventory := inventory_component.inventory
	if not inventory.items.has(instance):
		return false
	var dropped_quantity := instance.quantity
	var removed := inventory.remove_item(instance)
	if removed <= 0:
		return false
	# remove_item zeroes a fully-removed stack's quantity; the dropped
	# world item reuses this instance, and quantity 0 would make it
	# un-pickupable (can_accept_item rejects quantity <= 0).
	instance.quantity = dropped_quantity
	return _spawn_dropped_item(instance)

func _spawn_dropped_item(instance: ItemInstance) -> bool:
	if instance.definition != null and instance.definition.dropped_entity_scene != null:
		if _spawn_dropped_entity(instance):
			return true
		inventory_component.inventory.add_item(instance)
		return false
	if world_items_parent == null:
		inventory_component.inventory.add_item(instance)
		return false
	var dropped := WORLD_ITEM_SCENE.instantiate() as WorldItem
	if dropped == null:
		inventory_component.inventory.add_item(instance)
		return false
	dropped.name = "DroppedItem"
	dropped.item = instance
	dropped.can_pick_up = true
	dropped.interaction = PICK_UP_INTERACTION
	world_items_parent.add_child(dropped)
	dropped.global_position = _get_hold_position(dropped)
	dropped.snap_to_surface([player.get_rid()])
	_emit_drop_sound(dropped)
	return true

func _spawn_dropped_entity(instance: ItemInstance) -> bool:
	if player == null:
		return false
	var scene := instance.definition.dropped_entity_scene
	var entity := scene.instantiate() as Entity
	if entity == null:
		return false
	var parent := player.get_parent()
	if parent == null:
		entity.queue_free()
		return false
	parent.add_child(entity)
	var forward := -camera.global_transform.basis.z if camera != null else Vector3.FORWARD
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var spawn := player.global_position + forward
	entity.global_position = Vector3(
		spawn.x,
		_get_ground_level() + (entity.definition.eye_height if entity.definition != null else 0.0),
		spawn.z
	)
	var corpse_data: Variant = instance.state.get("corpse", {})
	entity.restore_corpse(corpse_data if corpse_data is Dictionary else {})
	return true

## Dropped items make noise so nearby AI can investigate. The gain lets us reuse
## one drop definition for quiet and loud variants later.
func _emit_drop_sound(dropped: WorldItem) -> void:
	if drop_sound == null:
		return
	SoundManager.emit_sound(drop_sound, dropped, drop_gain_db)

func _release_corpse() -> void:
	if dragged_corpse == null:
		return
	var corpse := dragged_corpse
	dragged_corpse = null
	_drag_offset = Vector3.ZERO
	if is_instance_valid(corpse) and _corpse_is_small(corpse):
		var collision := corpse.get_collision_shape_node()
		if collision != null:
			var exclude: Array[RID] = []
			if player is CollisionObject3D:
				exclude.append((player as CollisionObject3D).get_rid())
			DropUtil.snap_to_surface(corpse, collision, 3, 100.0, exclude)
	elif is_instance_valid(corpse) and corpse.definition != null:
		corpse.global_position.y = _get_ground_level() + corpse.definition.eye_height
	_set_heavy_drag(false)

func _corpse_is_small(corpse: Entity) -> bool:
	return corpse != null and corpse.definition != null and corpse.definition.corpse_pickup_enabled

func _set_heavy_drag(active: bool) -> void:
	if player != null and player.has_method("set_external_speed_multiplier"):
		player.call("set_external_speed_multiplier", heavy_drag_speed_multiplier if active else 1.0)

## Z-grabbing anything stows the weapon for the whole hold. The shared equipment
## stow stack restores whatever state was active before the grab, including when
## item-use targeting is also holding the weapon stowed.
func _sync_z_hold_stow() -> void:
	var active := held_item != null or dragged_corpse != null
	if active == _z_hold_stowed:
		return
	_z_hold_stowed = active
	if equipment_component == null:
		return
	if active:
		equipment_component.push_stow_state(Z_HOLD_STOW_REASON)
	else:
		equipment_component.pop_stow_state(Z_HOLD_STOW_REASON)

func _can_rotate_held() -> bool:
	if held_item == null and dragged_corpse == null:
		return false
	if player == null or get_tree().paused or InteractionMenu.is_open():
		return false
	if player.has_method("is_input_locked") and player.is_input_locked():
		return false
	if Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		return false
	return not ItemUseController.is_active()

## Keep the camera still while RMB is the rotate control. The player checks this
## flag before applying mouse look.
func _update_rotation_lock() -> void:
	var rotating := _can_rotate_held() and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	if rotating == _rotation_look_locked:
		return
	_rotation_look_locked = rotating
	if player != null and player.has_method("set_mouse_look_locked"):
		player.call("set_mouse_look_locked", rotating)

func _handle_rotate_input(event: InputEvent) -> bool:
	if not _can_rotate_held():
		return false
	# Own RMB while holding so secondary fire/debug handlers cannot also react.
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.button_index != MOUSE_BUTTON_RIGHT:
			return false
		_last_rotate_input_time = _now_seconds()
		_update_rotation_lock()
		get_viewport().set_input_as_handled()
		return true
	if not event is InputEventMouseMotion:
		return false
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		return false
	var motion := event as InputEventMouseMotion
	var now := _now_seconds()
	var dt := clampf(now - _last_rotate_input_time, 0.0, MAX_ROTATE_INPUT_DT)
	_last_rotate_input_time = now
	var source := _get_held_source()
	if source == null:
		return true
	var max_step := _get_max_rotation_speed(source) * dt
	var desired := -motion.relative.x * rotate_sensitivity
	_try_rotate_held(clampf(desired, -max_step, max_step))
	get_viewport().set_input_as_handled()
	return true

func _try_rotate_held(delta_yaw: float) -> void:
	var source := _get_held_source()
	if source == null or not is_instance_valid(source):
		return
	# Large corpses and heavy items are dragged by an offset point captured at
	# grab time. Rotate around that same point and rotate the stored offset with
	# the body so the point stays stable. Other held items pivot at origin.
	var uses_drag_offset := false
	if dragged_corpse != null and source == dragged_corpse and not _corpse_is_small(dragged_corpse):
		uses_drag_offset = true
	elif held_item != null and source == held_item and held_item.is_heavy():
		uses_drag_offset = true
	var pivot_offset := Vector3.ZERO
	if uses_drag_offset:
		pivot_offset = Vector3(_drag_offset.x, 0.0, _drag_offset.z)
	var rotated_offset := _try_rotate_source(source, delta_yaw, pivot_offset)
	if uses_drag_offset:
		_drag_offset = Vector3(rotated_offset.x, 0.0, rotated_offset.z)

func _get_held_source() -> Node3D:
	if held_item != null:
		return held_item
	return dragged_corpse

func _now_seconds() -> float:
	return Time.get_ticks_usec() / 1000000.0

## Mass-limited yaw speed. Explicit masses (humanoids, heavy world objects)
## scale the speed down; objects without a mass use the 0.5 g/cm^3 estimate.
func _get_max_rotation_speed(source: Node3D) -> float:
	var base_speed := maxf(rotate_base_speed_rad_per_sec, 0.0)
	if source == null or not source.has_method("get_mass_kg"):
		return base_speed
	var mass := maxf(float(source.call("get_mass_kg")), 0.0)
	var reference := maxf(rotate_reference_mass_kg, 0.01)
	if mass <= 0.0 or mass <= reference:
		return base_speed
	var factor := clampf(reference / mass, rotate_min_mass_speed_factor, 1.0)
	factor = pow(factor, maxf(rotate_mass_speed_exponent, 0.01))
	return base_speed * factor

## Apply yaw in small steps and stop at the last angle that does not overlap
## world geometry, mirroring how the movement resolver stops at obstacles.
## `pivot_offset` is the body-local drag point measured from the origin; zero
## means a normal origin pivot. Returns the rotated offset.
func _try_rotate_source(source: Node3D, delta_yaw: float, pivot_offset: Vector3 = Vector3.ZERO) -> Vector3:
	if source == null or not is_instance_valid(source) or is_zero_approx(delta_yaw):
		return pivot_offset
	var step_count := maxi(1, ceili(absf(delta_yaw) / MAX_ROTATE_STEP_RADIANS))
	var step := delta_yaw / float(step_count)
	var offset := pivot_offset
	var pivot := source.global_position - Vector3(offset.x, 0.0, offset.z)
	for i in step_count:
		var previous := source.global_transform
		var previous_offset := offset
		var step_basis := Basis(Vector3.UP, step)
		offset = step_basis * offset
		source.global_transform = Transform3D(
			step_basis * previous.basis,
			pivot + step_basis * (previous.origin - pivot)
		)
		if _source_overlaps_world(source):
			source.global_transform = previous
			offset = previous_offset
			break
	return offset

func _source_overlaps_world(source: Node3D) -> bool:
	var info := _build_hold_query(source)
	if info.is_empty():
		return false
	var shape_basis: Basis = info["basis"]
	var shape_offset: Vector3 = info["offset"]
	var space: PhysicsDirectSpaceState3D = info["space"]
	var center := source.global_position + shape_offset + Vector3.UP * ROTATE_TEST_LIFT
	_hold_query.transform = Transform3D(shape_basis, center)
	return not space.get_rest_info(_hold_query).is_empty()

func _get_ground_level() -> float:
	if player == null:
		return 0.0
	var eye_height: float = player.standing_eye_height
	if player.has_method("get_eye_height"):
		eye_height = float(player.call("get_eye_height"))
	return player.global_position.y - eye_height

func _update_corpse_drag() -> void:
	if dragged_corpse == null or camera == null or player == null:
		return
	if _corpse_is_small(dragged_corpse):
		dragged_corpse.global_position = _get_hold_position(dragged_corpse)
		return
	_update_cursor_drag(
		dragged_corpse,
		_get_ground_level() + dragged_corpse.definition.eye_height
	)

## Shared cursor-based drag for large corpses and heavy world items. The offset
## captured at grab time keeps the interaction point stable instead of snapping
## the object's origin onto the cursor.
func _update_cursor_drag(source: Node3D, ground_y: float) -> void:
	if source == null or not is_instance_valid(source) or player == null:
		return
	var cursor_point := _get_cursor_ground_point()
	var target := Vector3(cursor_point.x + _drag_offset.x, ground_y, cursor_point.z + _drag_offset.z)
	# Keep the object within the player's reach even if the cursor is aimed well
	# beyond it. Measure horizontally because these objects are ground-locked.
	var from_player := Vector3(target.x - player.global_position.x, 0.0, target.z - player.global_position.z)
	if from_player.length() > interaction_range:
		from_player = from_player.normalized() * interaction_range
		target.x = player.global_position.x + from_player.x
		target.z = player.global_position.z + from_player.z
	_move_ground_drag_toward(source, target)

## Advance a ground-slid body toward the target in short overlap-tested steps.
## This stops at another item/entity instead of stacking on it or tunnelling
## through, while still allowing normal wall push-out at the final position.
func _move_ground_drag_toward(source: Node3D, target: Vector3) -> void:
	var current := source.global_position
	var delta := target - current
	var distance := delta.length()
	if distance < 0.001:
		return
	var step_count := mini(maxi(1, ceili(distance / GROUND_DRAG_STEP)), MAX_GROUND_DRAG_STEPS)
	var step := delta / float(step_count)
	var best := current
	for i in step_count:
		var candidate := best + step
		if _target_overlaps_world_object(source, candidate):
			break
		best = candidate
	var resolved := _resolve_hold_collision(best, source, 0.0)
	if _target_overlaps_world_object(source, resolved):
		resolved = best
	source.global_position = resolved

func _get_cursor_ground_point() -> Vector3:
	var ground := _get_ground_level()
	if camera == null or player == null:
		return Vector3(player.global_position.x if player != null else 0.0, ground, 0.0)
	var from := camera.global_position
	var forward := -camera.global_transform.basis.z
	var flat := Vector3(forward.x, 0.0, forward.z)
	if flat.length_squared() < 0.0001:
		flat = Vector3.FORWARD
	flat = flat.normalized()
	if forward.y >= -0.001:
		return Vector3(
			player.global_position.x + flat.x * drag_slide_distance,
			ground,
			player.global_position.z + flat.z * drag_slide_distance
		)
	var query := PhysicsRayQueryParameters3D.create(from, from + forward * interaction_ray_length)
	query.collision_mask = 1
	query.collide_with_areas = false
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var point: Vector3 = hit.get("position", from)
		return Vector3(point.x, ground, point.z)
	# No surface hit: intersect the cursor ray with the player's ground plane.
	var distance := (ground - from.y) / forward.y
	return Vector3(from.x + forward.x * distance, ground, from.z + forward.z * distance)

func get_focused_corpse() -> Entity:
	if camera == null or player == null:
		return null
	var from := camera.global_position
	var to := from + -camera.global_transform.basis.z * interaction_ray_length
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = interaction_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	var hit_position: Vector3 = hit.get("position", to)
	if from.distance_to(hit_position) > interaction_range:
		return null
	var node := hit.get("collider") as Node
	while node != null:
		var entity := node as Entity
		if entity != null:
			return entity if entity.is_dead() else null
		node = node.get_parent()
	return null

func _try_release() -> bool:
	if held_item == null or not is_instance_valid(held_item):
		return false
	# Heavy world items cannot be picked up, so there is no legal-drop rule to
	# enforce; Z must always let go of them. Normal items keep the overlap guard.
	if prevent_illegal_drop and not held_item.is_heavy():
		var exclude: Array[RID] = [player.get_rid()]
		var target := held_item.get_drop_position(exclude)
		if held_item.overlaps_body_at(target, player):
			return false
	_release()
	return true

func _release() -> void:
	if is_instance_valid(held_item):
		held_item.release_hold()
	held_item = null
	_drag_offset = Vector3.ZERO
	_set_heavy_drag(false)

func _update_hold_position() -> void:
	if not is_instance_valid(held_item):
		return
	if held_item.is_heavy():
		var extents := held_item.get_collision_extents()
		_update_cursor_drag(
			held_item,
			_get_ground_level() + maxf(extents.y, 0.02)
		)
	else:
		held_item.global_position = _get_hold_position(held_item)

func _get_hold_position(source_item: Node3D = null) -> Vector3:
	if camera == null or player == null:
		return Vector3.ZERO
	var from := camera.global_position
	var forward := -camera.global_transform.basis.z
	var position := from + forward * hold_distance
	if source_item == null or not source_item.has_method("get_collision_extents"):
		return position
	var extents: Vector3 = source_item.call("get_collision_extents")
	if extents.is_zero_approx():
		return position
	return _resolve_hold_collision(position, source_item)

## Configure the shared shape query for a held/dragged source. Returns the
## shape's world basis/offset, its half-extents, and the physics space; the
## caller supplies the candidate origin. Empty means the source has no shape.
func _build_hold_query(source: Node3D) -> Dictionary:
	if source == null or not is_instance_valid(source) or player == null:
		return {}
	var shape: Shape3D = null
	if source.has_method("get_collision_shape"):
		shape = source.call("get_collision_shape") as Shape3D
	if shape == null:
		return {}
	var extents := Vector3.ZERO
	if source.has_method("get_collision_extents"):
		extents = source.call("get_collision_extents")
	if extents.is_zero_approx():
		return {}
	var collision: CollisionShape3D = null
	if source.has_method("get_collision_shape_node"):
		collision = source.call("get_collision_shape_node") as CollisionShape3D
	if collision == null:
		collision = source.get_node_or_null("Collision") as CollisionShape3D
	var local_transform := Transform3D.IDENTITY
	if collision != null:
		# Relative transform, so nested hitboxes (e.g. a fallen corpse) work too.
		local_transform = source.global_transform.affine_inverse() * collision.global_transform
	var source_basis := source.global_transform.basis
	var shape_basis := source_basis * local_transform.basis
	var shape_offset := source_basis * local_transform.origin
	if _hold_query == null:
		_hold_query = PhysicsShapeQueryParameters3D.new()
	_hold_query.shape = shape
	_hold_query.collision_mask = hold_collision_mask
	_hold_query.collide_with_areas = true
	var exclude: Array[RID] = [player.get_rid()]
	_append_source_rids(exclude, source)
	_hold_query.exclude = exclude
	_hold_query.margin = 0.0
	var world: Node3D = camera
	if world == null:
		world = player
	return {
		"basis": shape_basis,
		"offset": shape_offset,
		"extents": extents,
		"space": world.get_world_3d().direct_space_state,
	}

## Keep a held object or dragged corpse out of geometry. We ask the physics
## server for the nearest resting contact, then push the object along the contact
## normal by its support distance. A few iterations settle it into open space.
func _resolve_hold_collision(start: Vector3, source: Node3D, surface_clearance: float = -1.0) -> Vector3:
	if surface_clearance < 0.0:
		surface_clearance = hold_surface_clearance
	var info := _build_hold_query(source)
	if info.is_empty():
		return start
	var shape_basis: Basis = info["basis"]
	var shape_offset: Vector3 = info["offset"]
	var extents: Vector3 = info["extents"]
	var space: PhysicsDirectSpaceState3D = info["space"]
	var position := start
	var center := start + shape_offset
	for i in 8:
		_hold_query.transform = Transform3D(shape_basis, center)
		var rest := space.get_rest_info(_hold_query)
		if rest.is_empty():
			break
		var normal: Vector3 = rest.get("normal", Vector3.ZERO)
		if normal.is_zero_approx():
			break
		normal = normal.normalized()
		var local_normal := (shape_basis.inverse() * normal).normalized()
		# How far the approximated box reaches along this normal.
		var support := absf(local_normal.x) * extents.x + absf(local_normal.y) * extents.y + absf(local_normal.z) * extents.z
		var point: Vector3 = rest.get("point", center)
		var push := support + surface_clearance - (center - point).dot(normal)
		if push <= 0.0:
			if surface_clearance <= 0.0:
				break
			push = maxf(minf(extents.x, minf(extents.y, extents.z)), 0.01)
		position += normal * push
		center += normal * push
	return position

## True when `source` at `target` would intersect another world item or entity.
## Static geometry (walls/floor/doors) is left to the push-out resolver.
func _target_overlaps_world_object(source: Node3D, target: Vector3) -> bool:
	var info := _build_hold_query(source)
	if info.is_empty():
		return false
	var shape_basis: Basis = info["basis"]
	var shape_offset: Vector3 = info["offset"]
	var space: PhysicsDirectSpaceState3D = info["space"]
	_hold_query.transform = Transform3D(shape_basis, target + shape_offset)
	var results := space.intersect_shape(_hold_query, 8)
	for result in results:
		var node := result.get("collider") as Node
		if _is_world_object(node, source):
			return true
	return false

func _is_world_object(node: Node, source: Node3D) -> bool:
	var current := node
	while current != null:
		if current == source:
			return false
		if current is WorldItem or current is Entity:
			return true
		current = current.get_parent()
	return false

## Exclude the source and all of its collision bodies/areas. Runtime-created
## children (corpse hitbox, damage regions) are not owned, so search them too.
func _append_source_rids(exclude: Array[RID], source: Node3D) -> void:
	if source == null or not is_instance_valid(source):
		return
	if source is CollisionObject3D:
		var source_rid := (source as CollisionObject3D).get_rid()
		if not exclude.has(source_rid):
			exclude.append(source_rid)
	for node in source.find_children("*", "CollisionObject3D", true, false):
		var body := node as CollisionObject3D
		if body == null:
			continue
		var rid := body.get_rid()
		if not exclude.has(rid):
			exclude.append(rid)

## Pick the movable world item under the crosshair. Using the interaction ray
## (rather than alignment to the item origin) lets large objects be grabbed by
## the surface the player is actually aiming at.
func get_focused_item(require_movable: bool = false) -> WorldItem:
	if camera == null or player == null:
		return null
	var from := camera.global_position
	var to := from + -camera.global_transform.basis.z * interaction_ray_length
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = interaction_collision_mask
	query.collide_with_areas = true
	query.collide_with_bodies = true
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	var hit_position: Vector3 = hit.get("position", to)
	var distance := from.distance_to(hit_position)
	if distance > interaction_range:
		return null
	var node := hit.get("collider") as Node
	while node != null:
		var item := node as WorldItem
		if item != null:
			if item.is_held or not item.can_interact:
				return null
			if require_movable and not item.can_move:
				return null
			_focused_interaction_distance = distance
			return item
		node = node.get_parent()
	return null
