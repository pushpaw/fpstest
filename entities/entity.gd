class_name Entity
extends CharacterBody3D
## Runtime body for an NPC or creature. Entity reads its EntityDefinition, builds
## the collision and visual bits, then hands optional work off to small helpers:
## timed barks, a talk interaction, and the AI brain.

const DEFAULT_DEATH_ANIMATION := preload("res://entities/death_fall.tres")
const HUMANOID_BODY_SCENE := preload("res://entities/humanoid_body.tscn")
const DEATH_PIVOT_NAME := "DeathPivot"
const DEATH_PLAYER_NAME := "DeathAnimation"

signal health_changed(health: float, max_health: float)
signal damage_region_hit(region_id: StringName, amount: float, position: Vector3)
signal died

@export var definition: EntityDefinition
@export var save_id: StringName = &""
@export var start_dead: bool = false

var health: float = 0.0

## ConversationManager flips this while the player is talking to us.
var ai_locked: bool = false

@onready var inventory_component: InventoryComponent = get_node_or_null("InventoryComponent") as InventoryComponent

var _ai: EntityAI
var _ai_weapon: AIWeaponComponent
var _bark_timer: Timer
var _last_bark_index: int = -1
var _rng := RandomNumberGenerator.new()
var _dead: bool = false
var _last_attacker: Node3D
var _in_water: bool = false
var _water_top_y: float = 0.0
var _is_swimming: bool = false
var _is_submerged: bool = false
var _visual_root: Node3D
var _head_pivot: Node3D
var _npc_camera: Camera3D
var _vision_cone: MeshInstance3D
var _vision_cone_peripheral: MeshInstance3D
var _death_pivot: Node3D
var _death_player: AnimationPlayer

func _ready() -> void:
	add_to_group("entities")
	add_to_group("perception_targets")
	_apply_definition()
	_setup_barks()
	_setup_interaction()
	_setup_ai()
	_setup_ai_weapon()
	_setup_climbing()
	_setup_interactor()
	_setup_footsteps()
	if start_dead:
		_mark_dead()
		_apply_immediate_death_pose()

func _apply_definition() -> void:
	if definition == null:
		return
	health = definition.max_health
	collision_layer = definition.collision_layer
	collision_mask = definition.collision_mask
	var offset := definition.get_body_center_offset()
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision == null:
		collision = CollisionShape3D.new()
		collision.name = "Collision"
		add_child(collision)
	collision.position = offset
	collision.shape = _build_shape()
	if definition is HumanoidDefinition:
		_apply_humanoid_body()
		return
	var visual := get_node_or_null("Visual") as Node3D
	if visual == null:
		visual = Node3D.new()
		visual.name = "Visual"
		add_child(visual)
	_visual_root = visual
	var placeholder := visual.get_node_or_null("Placeholder") as MeshInstance3D
	if definition.model_scene != null:
		# A real model wins; hide the placeholder so we do not draw both.
		var model := definition.model_scene.instantiate() as Node3D
		if model != null:
			model.scale = Vector3.ONE * definition.model_scale
			model.position = definition.model_offset
			visual.add_child(model)
		if placeholder != null:
			placeholder.visible = false
		return
	if placeholder == null:
		placeholder = MeshInstance3D.new()
		placeholder.name = "Placeholder"
		visual.add_child(placeholder)
	placeholder.visible = true
	placeholder.position = offset
	placeholder.mesh = _build_mesh()
	var material := StandardMaterial3D.new()
	material.albedo_color = definition.color
	material.roughness = 0.5
	placeholder.material_override = material

func _apply_humanoid_body() -> void:
	var old_visual := get_node_or_null("Visual") as Node3D
	if old_visual != null:
		old_visual.queue_free()
	var body := get_node_or_null("HumanoidBody") as Node3D
	if body == null:
		body = HUMANOID_BODY_SCENE.instantiate() as Node3D
		body.name = "HumanoidBody"
		add_child(body)
	body.position = Vector3(0.0, -definition.eye_height, 0.0)
	body.scale = Vector3.ONE * maxf(definition.eye_height / 1.5, 0.1)
	_visual_root = body.get_node_or_null("Visual") as Node3D
	_head_pivot = body.get_node_or_null("Visual/HeadPivot") as Node3D
	_npc_camera = body.get_node_or_null("Visual/HeadPivot/NpcCamera") as Camera3D
	var sight_range := 9.0
	var foveal_degrees := definition.camera_fov
	var peripheral_degrees := 240.0
	var peripheral_acuity := 0.45
	if _npc_camera != null:
		var fov := definition.camera_fov
		if definition.ai_profile != null:
			fov = definition.ai_profile.sight_angle_degrees
			foveal_degrees = fov
			peripheral_degrees = definition.ai_profile.peripheral_angle_degrees
			peripheral_acuity = definition.ai_profile.peripheral_acuity
			sight_range = definition.ai_profile.sight_range
		_npc_camera.fov = clampf(fov, 1.0, 179.0)
	var material := StandardMaterial3D.new()
	material.albedo_color = definition.color
	material.roughness = 0.55
	for mesh in body.find_children("*", "MeshInstance3D", true, false):
		(mesh as MeshInstance3D).material_override = material
	if _npc_camera != null:
		_build_vision_cones(_npc_camera, foveal_degrees, peripheral_degrees, peripheral_acuity, sight_range)

## Debug vision cones: foveal cone at full sight range and a wider,
## shorter peripheral cone at half the foveal opacity. Both fade alpha
## linearly to zero at far range (vertex colors along the cone).
func _build_vision_cones(camera: Camera3D, foveal_degrees: float, peripheral_degrees: float, peripheral_acuity: float, sight_range: float) -> void:
	_vision_cone = _make_vision_cone(camera, "VisionConeFovea", foveal_degrees, sight_range, Color(1.0, 1.0, 0.2, 0.15), 24)
	var peripheral_range := maxf(sight_range * peripheral_acuity, 0.1)
	_vision_cone_peripheral = _make_vision_cone(camera, "VisionConePeripheral", peripheral_degrees, peripheral_range, Color(1.0, 0.55, 0.15, 0.075), 48)


func _make_vision_cone(camera: Camera3D, node_name: String, total_degrees: float, length: float, color: Color, segments: int) -> MeshInstance3D:
	var cone := MeshInstance3D.new()
	cone.name = node_name
	cone.mesh = _cone_mesh(total_degrees, length, color, segments)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.no_depth_test = false
	cone.material_override = material
	cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cone.visible = false
	camera.add_child(cone)
	return cone


## Cone surface from the apex along -Z: ring centers sit at axial depth
## s*cos(half-angle), so cones wider than 180° correctly fold backward.
func _cone_mesh(total_degrees: float, length: float, color: Color, segments: int) -> ArrayMesh:
	var half := deg_to_rad(clampf(total_degrees, 1.0, 359.0) * 0.5)
	var rings := 4
	var ring_points: Array = []
	for ring in range(1, rings + 1):
		var t := float(ring) / float(rings)
		var s := t * length
		var center := Vector3(0.0, 0.0, -s * cos(half))
		var radius := s * sin(half)
		var pts: Array[Vector3] = []
		for j in segments:
			var a := float(j) / float(segments) * TAU
			pts.append(center + Vector3(cos(a) * radius, sin(a) * radius, 0.0))
		ring_points.append(pts)
	var apex_col := Color(color.r, color.g, color.b, color.a)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ring_idx in ring_points.size():
		var pts: Array = ring_points[ring_idx]
		var t := float(ring_idx + 1) / float(rings)
		var col := Color(color.r, color.g, color.b, color.a * (1.0 - t))
		for j in segments:
			var j2 := (j + 1) % segments
			if ring_idx == 0:
				st.set_color(apex_col)
				st.add_vertex(Vector3.ZERO)
				st.set_color(col)
				st.add_vertex(pts[j])
				st.set_color(col)
				st.add_vertex(pts[j2])
			else:
				var prev: Array = ring_points[ring_idx - 1]
				var pt := float(ring_idx) / float(rings)
				var pcol := Color(color.r, color.g, color.b, color.a * (1.0 - pt))
				st.set_color(pcol)
				st.add_vertex(prev[j])
				st.set_color(pcol)
				st.add_vertex(prev[j2])
				st.set_color(col)
				st.add_vertex(pts[j2])
				st.set_color(pcol)
				st.add_vertex(prev[j])
				st.set_color(col)
				st.add_vertex(pts[j2])
				st.set_color(col)
				st.add_vertex(pts[j])
	st.generate_normals()
	return st.commit()

func _setup_barks() -> void:
	if definition == null or not definition.timed_barks or definition.bark_set == null or definition.bark_set.barks.is_empty():
		return
	_rng.randomize()
	_bark_timer = Timer.new()
	_bark_timer.name = "BarkTimer"
	_bark_timer.one_shot = true
	_bark_timer.timeout.connect(_on_bark_timeout)
	add_child(_bark_timer)
	_schedule_next_bark()

func get_bark_anchor() -> Vector3:
	if definition == null:
		return global_position + Vector3.UP * 2.0
	# Put the bubble just above the top of the body, with a little breathing room.
	var top := definition.get_body_height() * 0.5 + definition.get_body_center_offset().y
	return global_position + Vector3.UP * (top + 0.4)

func _setup_interaction() -> void:
	if definition == null or not definition.has_conversation or definition.conversation_file.is_empty():
		return
	var component := _ensure_interaction_component()
	component.interaction = TalkInteraction.new()

func _ensure_interaction_component() -> InteractionComponent:
	var component := get_node_or_null("Interaction") as InteractionComponent
	if component == null:
		component = InteractionComponent.new()
		component.name = "Interaction"
		add_child(component)
	return component

func get_inventory() -> Inventory:
	if inventory_component == null:
		return null
	return inventory_component.inventory

func get_corpse_item_definition() -> ItemDefinition:
	if definition == null or definition.corpse_item_id.is_empty():
		return null
	return ItemDatabase.get_definition(definition.corpse_item_id)

func can_pick_up_corpse() -> bool:
	return _dead and definition != null and definition.corpse_pickup_enabled and get_corpse_item_definition() != null

func create_corpse_item() -> ItemInstance:
	var corpse_definition := get_corpse_item_definition()
	if corpse_definition == null:
		return null
	var result := ItemInstance.new()
	result.definition = corpse_definition
	result.state["corpse"] = {
		"save_id": String(get_save_id()),
		"inventory": _serialize_inventory(),
	}
	return result

func _serialize_inventory() -> Array:
	var result: Array = []
	if inventory_component == null or inventory_component.inventory == null:
		return result
	for item in inventory_component.inventory.items:
		if item != null:
			result.append(item.duplicate(true))
	return result

func _restore_inventory(items: Array) -> void:
	if inventory_component == null or inventory_component.inventory == null:
		return
	inventory_component.inventory.clear()
	for item in items:
		if item is ItemInstance:
			inventory_component.inventory.add_item(item)

func restore_corpse(corpse_data: Dictionary) -> void:
	if corpse_data.has("save_id"):
		save_id = StringName(str(corpse_data["save_id"]))
	var saved_inventory: Variant = corpse_data.get("inventory", [])
	if saved_inventory is Array:
		_restore_inventory(saved_inventory)
	_mark_dead()
	_apply_immediate_death_pose()

func get_npc_camera() -> Camera3D:
	return _npc_camera

func get_head_turn_range_degrees() -> float:
	return definition.head_turn_range_degrees if definition != null else 0.0

func set_head_yaw_degrees(value: float) -> void:
	if _head_pivot != null:
		_head_pivot.rotation.y = deg_to_rad(value)


func get_head_pitch_range_degrees() -> float:
	return definition.head_pitch_range_degrees if definition != null else 0.0


func set_head_pitch_degrees(value: float) -> void:
	if _head_pivot != null:
		_head_pivot.rotation.x = deg_to_rad(value)


func get_head_yaw_degrees() -> float:
	return rad_to_deg(_head_pivot.rotation.y) if _head_pivot != null else 0.0


func get_head_pitch_degrees() -> float:
	return rad_to_deg(_head_pivot.rotation.x) if _head_pivot != null else 0.0


func get_head_pivot_global_position() -> Vector3:
	return _head_pivot.global_position if _head_pivot != null else global_position


func look_at_point(point: Vector3) -> void:
	if _head_pivot == null:
		return
	var to_target := (global_transform.basis.inverse() * (point - _head_pivot.global_position))
	if to_target.length_squared() < 0.0001:
		return
	var yaw_deg := rad_to_deg(atan2(-to_target.x, -to_target.z))
	var pitch_deg := rad_to_deg(asin(clampf(to_target.normalized().y, -1.0, 1.0)))
	var turn_range := get_head_turn_range_degrees()
	var pitch_range := get_head_pitch_range_degrees()
	set_head_yaw_degrees(clampf(yaw_deg, -turn_range, turn_range))
	set_head_pitch_degrees(clampf(pitch_deg, -pitch_range, pitch_range))


func is_looking_at(point: Vector3) -> bool:
	var from := global_position
	var forward := -global_transform.basis.z
	if _head_pivot != null:
		from = _head_pivot.global_position
		forward = -_head_pivot.global_transform.basis.z
	var to_target := point - from
	if to_target.length_squared() < 0.0001:
		return true
	return forward.normalized().dot(to_target.normalized()) > 0.85


func reset_head_look() -> void:
	set_head_yaw_degrees(0.0)
	set_head_pitch_degrees(0.0)

func set_vision_debug_visible(value: bool) -> void:
	if _vision_cone != null:
		_vision_cone.visible = value
	if _vision_cone_peripheral != null:
		_vision_cone_peripheral.visible = value

func get_interactable_name() -> String:
	if definition != null:
		return definition.get_localized_display_name()
	return name

func get_health() -> float:
	return health

func get_max_health() -> float:
	return definition.max_health if definition != null else 0.0

func is_alive() -> bool:
	return not _dead and health > 0.0

func is_dead() -> bool:
	return _dead


func get_last_attacker() -> Node3D:
	return _last_attacker

## Apply damage from combat, traps, scripts, etc. Returns the amount actually lost.
func take_damage(amount: float, attacker: Node = null) -> float:
	if amount <= 0.0 or _dead:
		return 0.0
	if attacker != null:
		_last_attacker = attacker as Node3D
	var before := health
	health = maxf(health - amount, 0.0)
	var applied := before - health
	if applied > 0.0:
		health_changed.emit(health, get_max_health())
		_notify_attacked(attacker)
		if health <= 0.0:
			_die()
	return applied

## Heal a living entity. Dead entities stay dead for now.
func heal(amount: float) -> float:
	if amount <= 0.0 or _dead or health <= 0.0:
		return 0.0
	var before := health
	health = minf(health + amount, get_max_health())
	var applied := health - before
	if applied > 0.0:
		health_changed.emit(health, get_max_health())
	return applied

## Directly clamp health to the valid range. Useful for save/load and debug tools.
func set_health(value: float) -> void:
	if _dead:
		return
	var clamped := clampf(value, 0.0, get_max_health())
	if is_equal_approx(clamped, health):
		return
	health = clamped
	health_changed.emit(health, get_max_health())
	if health <= 0.0:
		_die()

func apply_region_damage(region, base_damage: float, hit_position: Vector3 = Vector3.ZERO, attacker: Node = null) -> float:
	if region == null or _dead or base_damage <= 0.0:
		return 0.0
	var applied := take_damage(base_damage * maxf(region.damage_multiplier, 0.0), attacker)
	if applied > 0.0:
		damage_region_hit.emit(region.region_id, applied, hit_position)
	return applied

## Combat damage carries the attacker so the AI can turn hostile toward whoever
## hurt it. Non-Entity attackers are ignored safely.
func _notify_attacked(attacker: Node) -> void:
	if attacker == null or attacker == self or not is_instance_valid(attacker):
		return
	if not attacker is Node3D:
		return
	if _ai != null and _ai.has_method("notify_attacked"):
		_ai.call("notify_attacked", attacker as Node3D)

func _die() -> void:
	if _dead:
		return
	_mark_dead()
	_play_death_animation()
	died.emit()

func _mark_dead() -> void:
	_dead = true
	health = 0.0
	velocity = Vector3.ZERO
	ai_locked = true
	_shutdown_ai()
	_shutdown_barks()
	_shutdown_footsteps()
	_set_death_interaction()
	_setup_death_pose()
	if definition != null and definition.flammability > 0.0 and get_node_or_null("Combustible") == null:
		var comp := CombustibleComponent.new()
		comp.name = "Combustible"
		comp.flammability = definition.flammability
		comp.fuel_amount = definition.fuel_amount
		comp.burn_rate = definition.burn_rate
		# Corpses are wet/fleshy: far harder to ignite than the living body.
		comp.flammability = definition.flammability * 0.15
		comp.spread_radius = 1.2
		comp.visual_size = 0.7
		add_child(comp)

func _shutdown_ai() -> void:
	if _ai != null:
		_ai.shutdown()
	if _ai_weapon != null:
		_ai_weapon.shutdown()

func _shutdown_barks() -> void:
	if _bark_timer != null:
		_bark_timer.stop()

func _shutdown_footsteps() -> void:
	var footsteps := get_node_or_null("Footsteps")
	if footsteps != null:
		footsteps.set_physics_process(false)

func _set_death_interaction() -> void:
	var component := get_node_or_null("Interaction") as InteractionComponent
	if can_pick_up_corpse():
		component = _ensure_interaction_component()
		component.interactions.clear()
		component.interaction = CorpsePickupInteraction.new()
		return
	if get_inventory() == null:
		if component != null:
			component.queue_free()
		return
	if component == null:
		component = _ensure_interaction_component()
	component.interactions.clear()
	component.interaction = LootInteraction.new()

func _setup_death_pose() -> void:
	if definition == null:
		return
	if _death_pivot == null:
		_death_pivot = get_node_or_null(DEATH_PIVOT_NAME) as Node3D
	if _death_pivot == null:
		_death_pivot = Node3D.new()
		_death_pivot.name = DEATH_PIVOT_NAME
		add_child(_death_pivot)
	# Entity origins sit at eye height; this puts the fall pivot on the floor.
	_death_pivot.position = Vector3(0.0, -definition.eye_height, 0.0)
	var visual := _visual_root
	if visual == null or not is_instance_valid(visual):
		visual = get_node_or_null("Visual") as Node3D
	if visual != null and visual.get_parent() != _death_pivot:
		visual.reparent(_death_pivot, true)
	# The upright body collider would leave an invisible obstacle. Replace it with
	# a low corpse hitbox so the fallen body is what the player aims at.
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision != null:
		collision.disabled = true
	_setup_corpse_hitbox()

func _setup_corpse_hitbox() -> void:
	var area := get_node_or_null("CorpseHitbox") as Area3D
	if area == null:
		area = Area3D.new()
		area.name = "CorpseHitbox"
		area.collision_layer = 1
		area.collision_mask = 0
		area.monitoring = false
		add_child(area)
	var body_height := definition.get_body_height()
	var width := maxf(definition.body_radius * 2.0, 0.2)
	var shape := BoxShape3D.new()
	shape.size = Vector3(maxf(body_height, 0.1), width, width)
	var collision_shape := area.get_node_or_null("Collision") as CollisionShape3D
	if collision_shape == null:
		collision_shape = CollisionShape3D.new()
		collision_shape.name = "Collision"
		area.add_child(collision_shape)
	collision_shape.shape = shape
	# Entity origins are at eye height. The box spans from the feet to the fallen
	# body's far side, making the corpse easy to aim at from standing height.
	collision_shape.position = Vector3(
		shape.size.x * 0.5,
		-definition.eye_height + width * 0.5,
		0.0
	)

func _play_death_animation() -> void:
	if _death_pivot == null:
		return
	var animation := DEFAULT_DEATH_ANIMATION
	if definition != null and definition.death_animation != null:
		animation = definition.death_animation
	if animation == null:
		_fall_back_death_pose()
		return
	_death_player = get_node_or_null(DEATH_PLAYER_NAME) as AnimationPlayer
	if _death_player == null:
		_death_player = AnimationPlayer.new()
		_death_player.name = DEATH_PLAYER_NAME
		_death_player.root_node = ^".."
		add_child(_death_player)
	var library := AnimationLibrary.new()
	library.add_animation(&"death", animation)
	_death_player.add_animation_library(&"", library)
	_death_player.animation_finished.connect(_on_death_animation_finished, CONNECT_ONE_SHOT)
	_death_player.play(&"death")

func _fall_back_death_pose() -> void:
	var tween := create_tween()
	tween.tween_property(_death_pivot, "rotation", Vector3(0.0, 0.0, -PI * 0.5), 0.6)

func _apply_immediate_death_pose() -> void:
	if _death_pivot == null:
		return
	var animation := DEFAULT_DEATH_ANIMATION
	if definition != null and definition.death_animation != null:
		animation = definition.death_animation
	if animation == null:
		_death_pivot.rotation = Vector3(0.0, 0.0, -PI * 0.5)
		return
	_death_player = get_node_or_null(DEATH_PLAYER_NAME) as AnimationPlayer
	if _death_player == null:
		_death_player = AnimationPlayer.new()
		_death_player.name = DEATH_PLAYER_NAME
		_death_player.root_node = ^".."
		add_child(_death_player)
	var library := AnimationLibrary.new()
	library.add_animation(&"death", animation)
	_death_player.add_animation_library(&"", library)
	_death_player.play(&"death")
	_death_player.seek(animation.length, true)
	_death_player.pause()

func _on_death_animation_finished(animation_name: StringName) -> void:
	if animation_name != &"death" or _death_player == null:
		return
	var animation := _death_player.get_animation(&"death")
	if animation != null:
		_death_player.seek(animation.length, true)
		_death_player.pause()

func get_perception_tags() -> Array[StringName]:
	if definition != null:
		return definition.tags
	return []

## Used by sight checks: a rat is a much smaller visual target than a humanoid.
func get_visual_size() -> float:
	if definition != null:
		return maxf(definition.get_body_height(), 0.01)
	return 0.1

## Shape used when this entity is dragged like a held item. Death disables the
## upright movement collider and swaps in the low corpse hitbox, so dragging has
## to follow the fallen body's footprint instead of the old standing cylinder.
func get_collision_shape_node() -> CollisionShape3D:
	if _dead:
		var corpse_collision := get_node_or_null("CorpseHitbox/Collision") as CollisionShape3D
		if corpse_collision != null and corpse_collision.shape != null:
			return corpse_collision
	return get_node_or_null("Collision") as CollisionShape3D

func get_collision_shape() -> Shape3D:
	var collision := get_collision_shape_node()
	return collision.shape if collision != null else null

## Half-extents approximating the movement shape for hold/drag collision pushes.
func get_collision_extents() -> Vector3:
	var shape := get_collision_shape()
	if shape is BoxShape3D:
		return (shape as BoxShape3D).size * 0.5
	if shape is CylinderShape3D:
		var cylinder := shape as CylinderShape3D
		return Vector3(cylinder.radius, cylinder.height * 0.5, cylinder.radius)
	if shape is CapsuleShape3D:
		var capsule := shape as CapsuleShape3D
		return Vector3(capsule.radius, capsule.height * 0.5, capsule.radius)
	if shape is SphereShape3D:
		return Vector3.ONE * (shape as SphereShape3D).radius
	return Vector3.ZERO

## Explicit definition mass wins; otherwise derive from the upright movement
## collider volume. Deliberately not the CorpseHitbox, so mass does not change
## when the entity falls.
func get_mass_kg() -> float:
	if definition != null and definition.mass_kg > 0.0:
		return definition.mass_kg
	var collision := get_node_or_null("Collision") as CollisionShape3D
	if collision == null:
		return 0.0
	return MassUtil.mass_from_shape(collision.shape)

func get_bounce_restitution() -> float:
	if definition != null:
		return definition.bounce_restitution
	return -1.0

func get_surface_bounciness() -> float:
	return get_bounce_restitution()

func wants_item(instance: ItemInstance) -> bool:
	if instance == null or instance.definition == null:
		return false
	if instance.definition is WeaponDefinition:
		return _ai_weapon != null and not _ai_weapon.has_weapon() and _ai != null and bool(_ai.call("is_threatened"))
	return false


func can_climb() -> bool:
	return not _dead and definition != null and definition.tags.has(&"can_climb")


func can_swim() -> bool:
	return not _dead and definition != null and definition.tags.has(&"can_swim")


func is_swimming() -> bool:
	return _is_swimming


func is_submerged() -> bool:
	return _is_submerged


func is_in_water() -> bool:
	return _in_water


func is_swim_active() -> bool:
	return _is_swimming or _is_submerged


func update_water_state() -> void:
	if not can_swim():
		_in_water = false
		_is_swimming = false
		_is_submerged = false
		return
	var feet := global_position - Vector3.UP * definition.eye_height
	var water := WorldMaterials.query_water_body_at(get_world_3d().direct_space_state, feet)
	_in_water = water != null
	_water_top_y = float(water.call("get_water_top_y")) if water != null else 0.0
	if _in_water:
		var cam_y := global_position.y
		_is_submerged = cam_y < _water_top_y
		_is_swimming = absf(cam_y - _water_top_y) <= 0.3
	else:
		_is_swimming = false
		_is_submerged = false


func get_albedo() -> float:
	return clampf(definition.albedo, 0.0, 1.0) if definition != null else 0.5

func is_self_luminous() -> bool:
	return definition != null and definition.self_luminous

## Four light samples: head, left, right, and the midpoint between the legs.
func get_illumination_points() -> Array[Vector3]:
	var points: Array[Vector3] = []
	var body := get_node_or_null("HumanoidBody") as Node3D
	if body != null:
		var head := body.get_node_or_null("Visual/HeadPivot") as Node3D
		var arm_left := body.get_node_or_null("Visual/ArmLeft") as Node3D
		var arm_right := body.get_node_or_null("Visual/ArmRight") as Node3D
		var leg_left := body.get_node_or_null("Visual/LegLeft") as Node3D
		var leg_right := body.get_node_or_null("Visual/LegRight") as Node3D
		if head != null:
			points.append(head.global_position)
		if arm_left != null:
			points.append(arm_left.global_position)
		if arm_right != null:
			points.append(arm_right.global_position)
		if leg_left != null and leg_right != null:
			points.append((leg_left.global_position + leg_right.global_position) * 0.5)
		if points.size() >= 4:
			return points
	# Generic bodies: derive approximate points from eye height and radius.
	var origin := global_position
	var right := global_transform.basis.x.normalized()
	var eye := definition.eye_height if definition != null else 1.5
	var radius := maxf(definition.body_radius if definition != null else 0.3, 0.05)
	points.clear()
	points.append(origin + Vector3.UP * 0.05)
	points.append(origin - Vector3.UP * eye * 0.35 - right * radius)
	points.append(origin - Vector3.UP * eye * 0.35 + right * radius)
	points.append(origin - Vector3.UP * eye * 0.75)
	return points

func get_save_id() -> StringName:
	# Prefer an explicit scene id, then the definition id, then the node name.
	if not save_id.is_empty():
		return save_id
	if definition != null and not definition.id.is_empty():
		return definition.id
	return StringName(name)

func get_conversation_file() -> String:
	if definition == null:
		return ""
	return definition.conversation_file

func get_ai() -> EntityAI:
	return _ai

func is_weapon_stowed() -> bool:
	return _ai_weapon != null and _ai_weapon.is_stowed()


func set_weapon_stowed(value: bool) -> bool:
	if _ai_weapon == null:
		return false
	_ai_weapon.set_stowed(value)
	return true


func toggle_weapon_stowed() -> bool:
	if _ai_weapon == null:
		return false
	_ai_weapon.toggle_stowed()
	return true


func set_ai_locked(value: bool) -> void:
	ai_locked = value

func is_ai_locked() -> bool:
	return ai_locked

func _setup_ai() -> void:
	if definition == null or definition.ai_profile == null:
		return
	# The AI brain is a child node so it can use its own _physics_process and
	# hold perception/memory state without bloating Entity itself.
	var ai := EntityAI.new()
	ai.name = "AI"
	add_child(ai)
	ai.setup(
		self,
		definition.ai_profile,
		definition.max_speed,
		definition.acceleration,
		definition.turn_speed,
		definition.gravity_scale
	)
	_ai = ai

func _setup_interactor() -> void:
	if get_node_or_null("InventoryComponent") == null:
		return
	var interactor := NpcInteractor.new()
	interactor.name = "NpcInteractor"
	add_child(interactor)


func equip_item(instance: ItemInstance) -> bool:
	if _ai_weapon == null:
		return false
	return _ai_weapon.equip_instance(instance)


func use_item_on(item: ItemInstance, target: Node) -> bool:
	var node := target
	while node != null:
		if node.has_method("use_item"):
			return bool(node.call("use_item", item, self))
		node = node.get_parent()
	return false


func _setup_climbing() -> void:
	if definition == null or not definition.tags.has(&"can_climb"):
		return
	var component := ClimbComponent.new()
	component.name = "ClimbComponent"
	add_child(component)
	component.setup(self)
	component.eye_height = definition.eye_height
	component.climb_speed = maxf(definition.max_speed * 0.5, 0.1)
	component.entered_climbing.connect(_on_climb_started)
	component.exited_climbing.connect(_on_climb_stopped)


func _on_climb_started() -> void:
	if _ai_weapon != null:
		_ai_weapon.push_stow_state(&"climbing")


func _on_climb_stopped() -> void:
	if _ai_weapon != null:
		_ai_weapon.pop_stow_state(&"climbing")


func _setup_ai_weapon() -> void:
	if _ai == null:
		return
	# The controller pulls its weapon from this entity's inventory, so a corpse
	# can still be looted for the gun and any remaining ammo.
	var weapon := AIWeaponComponent.new()
	weapon.name = "AIWeapon"
	add_child(weapon)
	weapon.setup(self, get_inventory(), definition.ai_profile)
	_ai.set_weapon_controller(weapon)
	_ai_weapon = weapon

func _setup_footsteps() -> void:
	if definition == null or definition.footstep_profile == null:
		return
	var footsteps := FootstepComponent.new()
	footsteps.name = "Footsteps"
	footsteps.profile = definition.footstep_profile
	add_child(footsteps)

func _schedule_next_bark() -> void:
	if _bark_timer == null or _dead or definition == null:
		return
	var minimum := maxf(definition.bark_interval_min, 0.1)
	var maximum := maxf(definition.bark_interval_max, minimum)
	if definition is HumanoidDefinition:
		minimum *= 2.0
		maximum *= 2.0
	_bark_timer.start(_rng.randf_range(minimum, maximum))

func say_bark(bark_id: StringName) -> bool:
	if _dead or definition == null or definition.bark_set == null:
		return false
	var bark := definition.bark_set.get_bark(bark_id)
	if bark == null:
		return false
	BarkManager.emit_bark(self, bark, definition.bark_visual)
	_schedule_next_bark()
	return true

func _on_bark_timeout() -> void:
	if _dead or definition == null or definition.bark_set == null or definition.bark_set.barks.is_empty():
		return
	if definition is HumanoidDefinition and not _is_idle_for_timed_bark():
		_schedule_next_bark()
		return
	var bark := _pick_bark()
	if bark == null:
		return
	BarkManager.emit_bark(self, bark, definition.bark_visual)
	_schedule_next_bark()

func _is_idle_for_timed_bark() -> bool:
	var ai := get_ai()
	if ai == null:
		return true
	if ai.is_hostile():
		return false
	return ai.get_current_behavior_id() == &"idle"

func _pick_bark() -> BarkLine:
	var barks := definition.bark_set.barks
	var total := 0.0
	for line in barks:
		if line != null:
			total += maxf(line.chance_modifier, 0.0)
	if total <= 0.0:
		return null
	# Weighted pick: chance_modifier is the weight, so bigger values win more.
	var roll := _rng.randf_range(0.0, total)
	var index := -1
	for i in barks.size():
		var line := barks[i]
		if line == null:
			continue
		var weight := maxf(line.chance_modifier, 0.0)
		if roll < weight:
			index = i
			break
		roll -= weight
	if index == -1:
		for i in range(barks.size() - 1, -1, -1):
			var line := barks[i]
			if line != null and line.chance_modifier > 0.0:
				index = i
				break
	if index == -1:
		return null
	# Avoid repeating the exact same line twice in a row when we can.
	if barks.size() > 1 and index == _last_bark_index:
		for step in range(1, barks.size()):
			var next_index := (index + step) % barks.size()
			var next_line := barks[next_index]
			if next_line != null and next_line.chance_modifier > 0.0:
				index = next_index
				break
	_last_bark_index = index
	return barks[index]

func _build_shape() -> Shape3D:
	match definition.body_shape:
		EntityDefinition.BodyShape.CAPSULE:
			var capsule := CapsuleShape3D.new()
			capsule.radius = definition.body_radius
			capsule.height = definition.get_body_height()
			return capsule
		EntityDefinition.BodyShape.CYLINDER:
			var cylinder := CylinderShape3D.new()
			cylinder.radius = definition.body_radius
			cylinder.height = definition.get_body_height()
			return cylinder
		EntityDefinition.BodyShape.SPHERE:
			var sphere := SphereShape3D.new()
			sphere.radius = definition.body_radius
			return sphere
		EntityDefinition.BodyShape.BOX:
			var box := BoxShape3D.new()
			box.size = definition.body_size
			return box
	return null

func _build_mesh() -> Mesh:
	match definition.body_shape:
		EntityDefinition.BodyShape.CAPSULE:
			var capsule := CapsuleMesh.new()
			capsule.radius = definition.body_radius
			capsule.height = definition.get_body_height()
			return capsule
		EntityDefinition.BodyShape.CYLINDER:
			var cylinder := CylinderMesh.new()
			cylinder.top_radius = definition.body_radius
			cylinder.bottom_radius = definition.body_radius
			cylinder.height = definition.get_body_height()
			return cylinder
		EntityDefinition.BodyShape.SPHERE:
			var sphere := SphereMesh.new()
			sphere.radius = definition.body_radius
			sphere.height = definition.body_radius * 2.0
			return sphere
		EntityDefinition.BodyShape.BOX:
			var box := BoxMesh.new()
			box.size = definition.body_size
			return box
	return null
