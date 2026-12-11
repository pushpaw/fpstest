extends Node

signal save_completed(path: String)
signal load_completed

const SAVE_DIR := "res://saves"
const SAVE_VERSION := 1

var _playtime_seconds: float = 0.0
var _loading: bool = false
var _pending_load_data: Dictionary = {}

func _ready() -> void:
	_ensure_save_dir()

func _process(delta: float) -> void:
	if not get_tree().paused:
		_playtime_seconds += delta

func _ensure_save_dir() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SAVE_DIR))

func format_playtime(seconds: float) -> String:
	var total := int(maxf(seconds, 0.0))
	return "%d:%02d" % [total / 3600, (total % 3600) / 60]

func list_saves() -> Array[Dictionary]:
	_ensure_save_dir()
	var result: Array[Dictionary] = []
	var dir := DirAccess.open(SAVE_DIR)
	if dir == null:
		return result
	for file in dir.get_files():
		if not file.ends_with(".json"):
			continue
		var base := file.trim_suffix(".json")
		var path := SAVE_DIR + "/" + file
		var meta := _read_save_metadata(path, base)
		meta["path"] = path
		meta["base"] = base
		meta["screenshot_path"] = SAVE_DIR + "/" + base + ".png"
		result.append(meta)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("system_time_unix", 0.0)) > float(b.get("system_time_unix", 0.0)))
	return result

func _read_save_metadata(path: String, base: String) -> Dictionary:
	var meta := {
		"display_name": "",
		"system_time_text": "",
		"system_time_unix": _filename_unix(base),
		"playtime_seconds": 0.0,
		"valid": false,
	}
	var data := _read_json_file(path)
	if data.is_empty():
		return meta
	meta["display_name"] = str(data.get("display_name", ""))
	meta["system_time_text"] = str(data.get("system_time_text", ""))
	meta["system_time_unix"] = float(data.get("system_time_unix", _filename_unix(base)))
	meta["playtime_seconds"] = float(data.get("playtime_seconds", 0.0))
	meta["valid"] = int(data.get("version", 0)) == SAVE_VERSION and data.has("player")
	return meta

func _filename_unix(base: String) -> float:
	var digits := base.trim_prefix("save_")
	if digits.is_valid_int():
		return float(int(digits)) / 1000000.0
	return 0.0

func get_save_rejection() -> Dictionary:
	var player := _get_player()
	if player == null:
		return {"ok": false, "reason": &"no_player"}
	if player.has_method("is_alive") and not bool(player.call("is_alive")):
		return {"ok": false, "reason": &"dead"}
	var body := player as CharacterBody3D
	if body == null or not _is_on_solid_ground(player):
		return {"ok": false, "reason": &"not_grounded"}
	return {"ok": true, "reason": &""}

func _is_on_solid_ground(player: Node3D) -> bool:
	var body := player as CharacterBody3D
	if body == null:
		return false
	var eye_height := float(player.get("_eye_height"))
	if eye_height <= 0.0:
		eye_height = float(player.get("standing_eye_height"))
	var feet := player.global_position - Vector3.UP * eye_height
	var shape := CylinderShape3D.new()
	shape.radius = 0.3
	shape.height = 0.1
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = shape
	params.collision_mask = 7
	params.collide_with_areas = false
	params.collide_with_bodies = true
	params.exclude = [body.get_rid()]
	params.margin = 0.12
	params.transform = Transform3D(Basis.IDENTITY, feet + Vector3.UP * 0.06)
	var info: Dictionary = player.get_world_3d().direct_space_state.get_rest_info(params)
	return not info.is_empty()

func save_game(display_name: String) -> Dictionary:
	var rejection := get_save_rejection()
	if not bool(rejection.get("ok", false)):
		return {"ok": false, "reason": rejection.get("reason", &"error")}
	_ensure_save_dir()
	var file_base := _make_save_base()
	var json_path := SAVE_DIR + "/" + file_base + ".json"
	var png_path := SAVE_DIR + "/" + file_base + ".png"
	var data := _collect_save_data(display_name.strip_edges())
	var json_text := JSON.stringify(_to_json_safe(data), "\t")
	var file := FileAccess.open(json_path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "reason": &"write_error"}
	file.store_string(json_text)
	file.close()
	var has_screenshot := _capture_screenshot(png_path)
	save_completed.emit(json_path)
	return {"ok": true, "path": json_path, "screenshot_path": png_path, "has_screenshot": has_screenshot}

func _make_save_base() -> String:
	var usec := int(Time.get_unix_time_from_system() * 1000000.0)
	var base := "save_%d" % usec
	while FileAccess.file_exists(SAVE_DIR + "/" + base + ".json"):
		usec += 1
		base = "save_%d" % usec
	return base

func _capture_screenshot(path: String) -> bool:
	var pause_root: Control = null
	var pause_layer := get_tree().get_first_node_in_group("pause_menu") as CanvasLayer
	if pause_layer != null:
		pause_root = pause_layer.get_node_or_null("Root") as Control
	if pause_root != null:
		pause_root.visible = false
	RenderingServer.force_draw(true)
	var image := get_viewport().get_texture().get_image()
	if pause_root != null:
		pause_root.visible = true
	if image == null or image.is_empty():
		return false
	if image.get_width() > 640:
		var new_height := int(round(float(image.get_height()) * 640.0 / float(image.get_width())))
		image.resize(640, maxi(new_height, 1))
	return image.save_png(ProjectSettings.globalize_path(path)) == OK

func delete_save(path: String) -> bool:
	if path.is_empty():
		return false
	var base := path.get_file().trim_suffix(".json")
	var ok := true
	for target in [path, SAVE_DIR + "/" + base + ".png", SAVE_DIR + "/" + base + ".png.import"]:
		if FileAccess.file_exists(target):
			if DirAccess.remove_absolute(ProjectSettings.globalize_path(target)) != OK:
				ok = false
	return ok

func load_game(path: String) -> bool:
	if _loading or path.is_empty():
		return false
	var raw := _read_json_file(path)
	if raw.is_empty() or int(raw.get("version", 0)) != SAVE_VERSION:
		return false
	_loading = true
	_pending_load_data = _from_json_safe(raw)
	SceneFader.clear_pending_spawn()
	SceneFader.clear_scene_snapshots()
	var was_paused := get_tree().paused
	var bark_manager := get_node_or_null("/root/BarkManager")
	if bark_manager != null and bark_manager.has_method("set_suppressed"):
		bark_manager.call("set_suppressed", true)
	get_tree().paused = true
	var scene_path := str(_pending_load_data.get("scene_path", ""))
	var err := OK
	var current := get_tree().current_scene
	if scene_path.is_empty() or current == null or current.scene_file_path == scene_path:
		err = get_tree().reload_current_scene()
	else:
		err = get_tree().change_scene_to_file(scene_path)
	if err != OK:
		_pending_load_data = {}
		if bark_manager != null and bark_manager.has_method("set_suppressed"):
			bark_manager.call("set_suppressed", false)
		get_tree().paused = was_paused
		_loading = false
		return false
	for i in 30:
		if _get_player() != null:
			break
		await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var data := _pending_load_data
	_pending_load_data = {}
	_apply_save_data(data)
	if bark_manager != null and bark_manager.has_method("set_suppressed"):
		bark_manager.call("set_suppressed", false)
	get_tree().paused = false
	_loading = false
	load_completed.emit()
	return true

func _read_json_file(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Dictionary:
		return parsed
	return {}

func _format_system_time() -> String:
	var dt := Time.get_datetime_dict_from_system()
	return "%04d-%02d-%02d %02d:%02d" % [
		int(dt.get("year", 0)),
		int(dt.get("month", 0)),
		int(dt.get("day", 0)),
		int(dt.get("hour", 0)),
		int(dt.get("minute", 0)),
	]

func _get_player() -> Node3D:
	return get_tree().get_first_node_in_group("player") as Node3D

func _relative_path(scene: Node, node: Node) -> String:
	if scene == null or node == null:
		return ""
	var rel := str(scene.get_path_to(node))
	if rel.begins_with(".."):
		return ""
	return rel

func _resolve_relative(scene: Node, rel: String) -> Node:
	if scene == null:
		return null
	if rel.is_empty() or rel == ".":
		return scene
	return scene.get_node_or_null(NodePath(rel))

func _collect_save_data(short_name: String) -> Dictionary:
	var scene := get_tree().current_scene
	_sync_weapon_states(scene)
	var world_result := _collect_world_items(scene)
	var entity_result := _collect_entities(scene)
	var player := _get_player()
	return {
		"version": SAVE_VERSION,
		"display_name": short_name,
		"system_time_unix": Time.get_unix_time_from_system(),
		"system_time_text": _format_system_time(),
		"playtime_seconds": _playtime_seconds,
		"scene_path": scene.scene_file_path if scene != null else "",
		"world_variables": _collect_world_variables(scene),
		"player": _collect_player(scene, player, world_result.get("uid_by_node", {}), entity_result.get("uid_by_node", {})),
		"entities": entity_result.get("records", []),
		"world_items": world_result.get("records", []),
		"doors": _collect_doors(scene),
		"combustibles": _collect_combustibles(scene),
		"puddles": _collect_puddles(scene),
		"surface_liquids": _surface_liquid_data(),
		"medium": _get_medium_save_data(),
	}

func _get_medium_save_data() -> Dictionary:
	var medium := get_node_or_null("/root/MediumField")
	if medium != null and medium.has_method("get_save_data"):
		var result: Variant = medium.call("get_save_data")
		if result is Dictionary:
			return result
	return {}

func _sync_weapon_states(scene: Node) -> void:
	if scene == null:
		return
	var player := _get_player()
	if player != null:
		var weapon := player.get_node_or_null("Weapon")
		if weapon != null and weapon.has_method("_sync_to_item"):
			weapon.call("_sync_to_item")
	for node in get_tree().get_nodes_in_group("entities"):
		var ai_weapon := node.get_node_or_null("AIWeapon")
		if ai_weapon != null and ai_weapon.has_method("_sync_item"):
			ai_weapon.call("_sync_item")

func _collect_world_variables(scene: Node) -> Dictionary:
	var vars := {}
	if scene != null:
		var env := scene.get_node_or_null("Environment")
		if env != null and env.get("time_of_day") != null:
			vars["time_of_day"] = float(env.get("time_of_day"))
	return vars

func _apply_world_variables(scene: Node, data: Dictionary) -> void:
	if scene == null:
		return
	var env := scene.get_node_or_null("Environment")
	if env != null and data.has("time_of_day") and env.has_method("_set_time"):
		env.call("_set_time", float(data["time_of_day"]))

func _serialize_inventory_items(comp: InventoryComponent) -> Array:
	var result: Array = []
	if comp == null or comp.inventory == null:
		return result
	for item in comp.inventory.items:
		if item != null:
			result.append(item)
	return result

func _inventory_index(items: Array, instance: ItemInstance) -> int:
	if instance == null:
		return -1
	for i in items.size():
		if items[i] == instance:
			return i
	return -1

func _collect_player(_scene: Node, player: Node3D, world_uids: Dictionary, entity_uids: Dictionary) -> Dictionary:
	if player == null:
		return {}
	var body := player as CharacterBody3D
	var inv_comp := player.get_node_or_null("InventoryComponent") as InventoryComponent
	var equip := player.get_node_or_null("Equipment") as EquipmentComponent
	var camera := player.get_node_or_null("Camera") as Camera3D
	var interactor := player.get_node_or_null("Interactor")
	var items := _serialize_inventory_items(inv_comp)
	var held_uid := ""
	var dragged_uid := ""
	if interactor != null:
		var held := interactor.get("held_item") as Node
		if held != null and world_uids.has(held):
			held_uid = str(world_uids[held])
		var dragged := interactor.get("dragged_corpse") as Node
		if dragged != null and entity_uids.has(dragged):
			dragged_uid = str(entity_uids[dragged])
	return {
		"position": player.global_position,
		"rotation": player.global_rotation,
		"velocity": body.velocity if body != null else Vector3.ZERO,
		"camera_pitch": camera.rotation.x if camera != null else 0.0,
		"health": player.call("get_health") if player.has_method("get_health") else 0.0,
		"max_health": player.call("get_max_health") if player.has_method("get_max_health") else 0.0,
		"crouch_amount": float(player.get("_crouch_amount")),
		"inventory": items,
		"equipment_primary_index": _inventory_index(items, equip.primary if equip != null else null),
		"equipment_secondary_index": _inventory_index(items, equip.secondary if equip != null else null),
		"deployed_slot": equip.deployed_slot if equip != null else 0,
		"stowed": equip.is_stowed() if equip != null else false,
		"held_item_uid": held_uid,
		"dragged_corpse_uid": dragged_uid,
	}

func _collect_entities(scene: Node) -> Dictionary:
	var records: Array = []
	var uid_by_node := {}
	var nodes: Array[Node] = []
	for node in get_tree().get_nodes_in_group("entities"):
		nodes.append(node)
	nodes.sort_custom(func(a: Node, b: Node) -> bool: return str(a.get_path()) < str(b.get_path()))
	var dyn_index := 0
	for node in nodes:
		var entity := node as Entity
		if entity == null:
			continue
		var rel := _relative_path(scene, entity)
		var uid := ""
		if not rel.is_empty():
			uid = "path:" + rel
		else:
			uid = "dyn:%d" % dyn_index
			dyn_index += 1
		uid_by_node[entity] = uid
		var inv_comp := entity.get_node_or_null("InventoryComponent") as InventoryComponent
		var inv_items := _serialize_inventory_items(inv_comp)
		var weapon_index := -1
		var ai_weapon_node := entity.get_node_or_null("AIWeapon")
		if ai_weapon_node != null:
			var equipped := ai_weapon_node.get("_item") as ItemInstance
			weapon_index = _inventory_index(inv_items, equipped)
		var ai := entity.get_ai()
		records.append({
			"uid": uid,
			"node_path": rel,
			"parent_path": _relative_path(scene, entity.get_parent()),
			"node_name": String(entity.name),
			"scene_path": entity.scene_file_path,
			"save_id": String(entity.get_save_id()),
			"definition_id": String(entity.definition.id) if entity.definition != null else "",
			"position": entity.global_position,
			"rotation": entity.global_rotation,
			"velocity": entity.velocity,
			"health": entity.health,
			"dead": entity.is_dead(),
			"has_inventory": inv_comp != null,
			"inventory": inv_items,
			"weapon_index": weapon_index,
			"weapon_stowed": entity.is_weapon_stowed(),
			"combustible": _combustible_state(entity),
			"ai": ai.get_save_data() if ai != null else {},
		})
	return {"records": records, "uid_by_node": uid_by_node}

func _collect_world_items(scene: Node) -> Dictionary:
	var records: Array = []
	var uid_by_node := {}
	var nodes: Array[Node] = []
	for node in get_tree().get_nodes_in_group("world_items"):
		nodes.append(node)
	nodes.sort_custom(func(a: Node, b: Node) -> bool: return str(a.get_path()) < str(b.get_path()))
	var dyn_index := 0
	for node in nodes:
		var item := node as WorldItem
		if item == null:
			continue
		var rel := _relative_path(scene, item)
		var uid := ""
		if not rel.is_empty():
			uid = "path:" + rel
		else:
			uid = "dyn:%d" % dyn_index
			dyn_index += 1
		uid_by_node[item] = uid
		records.append({
			"uid": uid,
			"node_path": rel,
			"parent_path": _relative_path(scene, item.get_parent()),
			"node_name": String(item.name),
			"scene_path": item.scene_file_path,
			"item": item.get_item_instance(),
			"position": item.global_position,
			"rotation": item.global_rotation,
			"can_pick_up": item.can_pick_up,
			"can_move": item.can_move,
			"can_interact": item.can_interact,
			"player_collidable": item.player_collidable,
			"combustible": _combustible_state(item),
			"torch_lit": _torch_lit_state(item),
		})
	return {"records": records, "uid_by_node": uid_by_node}

func _collect_doors(scene: Node) -> Array:
	var records: Array = []
	for node in get_tree().get_nodes_in_group("doors"):
		var door := node as Door
		if door == null:
			continue
		records.append({
			"node_path": _relative_path(scene, door),
			"is_locked": door.is_locked,
			"progress": float(door.get("_progress")),
			"open_target": bool(door.get("_open_target")),
		})
	return records


## Surface liquid mask snapshot (quantized grids keyed by volume node
## path). Applied after puddles so restored masks overwrite the
## initial splats puddles make on load (no double-counting).
func _surface_liquid_data() -> Dictionary:
	var sys := get_node_or_null("/root/SurfaceLiquid")
	if sys == null or not sys.has_method("get_snapshot_data"):
		return {}
	var result: Variant = sys.call("get_snapshot_data")
	return result as Dictionary if result is Dictionary else {}


func _apply_surface_liquids(data: Variant) -> void:
	if not (data is Dictionary):
		return
	var sys := get_node_or_null("/root/SurfaceLiquid")
	if sys != null and sys.has_method("apply_snapshot_data"):
		sys.call("apply_snapshot_data", data)


func _torch_lit_state(owner: Node) -> Dictionary:
	var flame := _find_torch_flame(owner)
	if flame == null:
		return {}
	return {"lit": flame.lit}


func _apply_torch_state(owner: Node, state: Variant) -> void:
	if not (state is Dictionary):
		return
	var flame := _find_torch_flame(owner)
	if flame != null:
		flame.set_lit(bool((state as Dictionary).get("lit", true)))


func _find_torch_flame(owner: Node) -> TorchFlame:
	for node in owner.find_children("*", "TorchFlame", true, false):
		var flame := node as TorchFlame
		if flame != null:
			return flame
	return null


func _combustible_state(owner: Node) -> Dictionary:
	for node in get_tree().get_nodes_in_group("combustibles"):
		var comp := node as CombustibleComponent
		if comp != null and comp.get_parent() == owner:
			return {"fuel": comp.fuel_remaining, "ignited": comp.ignited, "intensity": comp.intensity}
	return {}


func _apply_combustible_state(owner: Node, state: Variant) -> void:
	if not (state is Dictionary) or (state as Dictionary).is_empty():
		return
	for node in get_tree().get_nodes_in_group("combustibles"):
		var comp := node as CombustibleComponent
		if comp != null and comp.get_parent() == owner:
			var data := state as Dictionary
			comp.apply_state(float(data.get("fuel", comp.fuel_amount)), bool(data.get("ignited", false)), float(data.get("intensity", 0.0)))
			return


func _collect_combustibles(scene: Node) -> Array:
	var records: Array = []
	for node in get_tree().get_nodes_in_group("combustibles"):
		var comp := node as CombustibleComponent
		if comp == null:
			continue
		var owner := comp.get_parent()
		if owner == null or not (owner is StaticBody3D):
			continue
		records.append({
			"node_path": _relative_path(scene, owner),
			"fuel": comp.fuel_remaining,
			"ignited": comp.ignited,
			"intensity": comp.intensity,
		})
	return records


func _apply_combustibles(scene: Node, records: Variant) -> void:
	if not (records is Array):
		return
	for record in records:
		if not (record is Dictionary):
			continue
		var owner := _resolve_relative(scene, str(record.get("node_path", "")))
		if owner != null:
			_apply_combustible_state(owner, record)


func _collect_puddles(_scene: Node) -> Array:
	var records: Array = []
	for node in get_tree().get_nodes_in_group("puddles"):
		var puddle := node as Puddle
		if puddle == null:
			continue
		var record := {
			"liquid_id": String(puddle.liquid.id) if puddle.liquid != null else "",
			"position": puddle.global_position,
			"normal": puddle.surface_normal,
			"yaw": puddle.surface_yaw,
			"radius": puddle.radius,
		}
		if puddle.combustible != null:
			record["fuel"] = puddle.combustible.fuel_remaining
			record["ignited"] = puddle.combustible.ignited
			record["intensity"] = puddle.combustible.intensity
		records.append(record)
	return records


func _apply_puddles(scene: Node, records: Variant) -> void:
	if not (records is Array):
		return
	for record in records:
		if not (record is Dictionary):
			continue
		var data := record as Dictionary
		var liquid_id := str(data.get("liquid_id", ""))
		if liquid_id.is_empty():
			continue
		var liquid := load("res://world/liquids/%s.tres" % liquid_id) as PuddleLiquid
		if liquid == null:
			continue
		var puddle := Puddle.new()
		puddle.liquid = liquid
		puddle.radius = float(data.get("radius", Puddle.START_RADIUS))
		scene.add_child(puddle)
		var pos: Variant = data.get("position", Vector3.ZERO)
		if pos is Vector3:
			puddle.global_position = pos
		var nrm: Variant = data.get("normal", Vector3.UP)
		puddle.align_to_surface(nrm if nrm is Vector3 else Vector3.UP, float(data.get("yaw", 0.0)))
		if puddle.combustible != null:
			_apply_combustible_state(puddle, data)


func _to_json_safe(value: Variant) -> Variant:
	match typeof(value):
		TYPE_DICTIONARY:
			var out := {}
			for key in value.keys():
				out[str(key)] = _to_json_safe(value[key])
			return out
		TYPE_ARRAY:
			var out_arr: Array = []
			for entry in value:
				out_arr.append(_to_json_safe(entry))
			return out_arr
		TYPE_OBJECT:
			if value is ItemInstance:
				return _serialize_item(value as ItemInstance)
			return str(value)
		TYPE_VECTOR3:
			var v3 := value as Vector3
			return {"__vec3": [v3.x, v3.y, v3.z]}
		TYPE_VECTOR2:
			var v2 := value as Vector2
			return {"__vec2": [v2.x, v2.y]}
		TYPE_COLOR:
			var col := value as Color
			return {"__color": [col.r, col.g, col.b, col.a]}
		TYPE_STRING_NAME:
			return {"__string_name": String(value)}
		TYPE_INT, TYPE_FLOAT, TYPE_BOOL, TYPE_STRING, TYPE_NIL:
			return value
		_:
			return str(value)

func _from_json_safe(value: Variant) -> Variant:
	match typeof(value):
		TYPE_DICTIONARY:
			if value.has("__item"):
				return _deserialize_item(value)
			if value.size() == 1 and value.has("__vec3"):
				var a: Array = value["__vec3"]
				return Vector3(float(a[0]), float(a[1]), float(a[2]))
			if value.size() == 1 and value.has("__vec2"):
				var a2: Array = value["__vec2"]
				return Vector2(float(a2[0]), float(a2[1]))
			if value.size() == 1 and value.has("__color"):
				var a3: Array = value["__color"]
				return Color(float(a3[0]), float(a3[1]), float(a3[2]), float(a3[3]))
			if value.size() == 1 and value.has("__string_name"):
				return StringName(str(value["__string_name"]))
			var out := {}
			for key in value.keys():
				out[key] = _from_json_safe(value[key])
			return out
		TYPE_ARRAY:
			var out_arr: Array = []
			for entry in value:
				out_arr.append(_from_json_safe(entry))
			return out_arr
		_:
			return value

func _serialize_item(instance: ItemInstance) -> Dictionary:
	return {
		"__item": true,
		"definition_id": String(instance.definition.id) if instance.definition != null else "",
		"quantity": instance.quantity,
		"instance_id": String(instance.instance_id),
		"state": _to_json_safe(instance.state),
	}

func _deserialize_item(data: Dictionary) -> ItemInstance:
	var definition := ItemDatabase.get_definition(StringName(str(data.get("definition_id", ""))))
	if definition == null:
		return null
	var instance := ItemInstance.new()
	instance.definition = definition
	instance.quantity = maxi(int(data.get("quantity", 1)), 1)
	instance.instance_id = StringName(str(data.get("instance_id", "")))
	var state: Variant = data.get("state", {})
	instance.state = state if state is Dictionary else {}
	return instance

func _apply_save_data(data: Dictionary) -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	_playtime_seconds = float(data.get("playtime_seconds", 0.0))
	var vars: Variant = data.get("world_variables", {})
	if vars is Dictionary:
		_apply_world_variables(scene, vars)
	_apply_doors(scene, data.get("doors", []))
	_apply_combustibles(scene, data.get("combustibles", []))
	var medium_data: Variant = data.get("medium", {})
	if medium_data is Dictionary:
		var medium := get_node_or_null("/root/MediumField")
		if medium != null and medium.has_method("apply_save_data"):
			medium.call("apply_save_data", medium_data)
	var world_map := _apply_world_items(scene, data.get("world_items", []))
	_apply_puddles(scene, data.get("puddles", []))
	_apply_surface_liquids(data.get("surface_liquids", {}))
	var entity_map := _apply_entities(scene, data.get("entities", []))
	_apply_player(scene, data.get("player", {}), world_map, entity_map)

func _apply_doors(scene: Node, records: Variant) -> void:
	if not (records is Array):
		return
	var by_path := {}
	for node in get_tree().get_nodes_in_group("doors"):
		by_path[_relative_path(scene, node)] = node
	for record in records:
		if not (record is Dictionary):
			continue
		var door := by_path.get(str(record.get("node_path", "")), null) as Door
		if door == null:
			continue
		door.apply_saved_state(bool(record.get("is_locked", false)), float(record.get("progress", 0.0)), bool(record.get("open_target", false)))

func _restore_inventory(inventory: Inventory, items_variant: Variant) -> Array:
	var by_index: Array = []
	if inventory == null:
		return by_index
	inventory.items.clear()
	if items_variant is Array:
		for entry in items_variant:
			if entry is ItemInstance:
				inventory.items.append(entry as ItemInstance)
				by_index.append(entry)
			else:
				by_index.append(null)
	inventory.inventory_changed.emit()
	return by_index

func _apply_world_items(scene: Node, records: Variant) -> Dictionary:
	var result := {}
	if not (records is Array):
		return result
	var by_path := {}
	for node in get_tree().get_nodes_in_group("world_items"):
		by_path[_relative_path(scene, node)] = node
	var matched := {}
	for record in records:
		if not (record is Dictionary):
			continue
		var node := by_path.get(str(record.get("node_path", "")), null) as WorldItem
		var spawned := false
		if node == null:
			var packed := load(str(record.get("scene_path", ""))) as PackedScene
			if packed == null:
				continue
			node = packed.instantiate() as WorldItem
			if node == null:
				continue
			spawned = true
		else:
			matched[str(record.get("node_path", ""))] = true
		var instance: Variant = record.get("item", null)
		if instance is ItemInstance:
			node.item = instance as ItemInstance
		node.can_pick_up = bool(record.get("can_pick_up", node.can_pick_up))
		node.can_move = bool(record.get("can_move", node.can_move))
		node.can_interact = bool(record.get("can_interact", node.can_interact))
		node.player_collidable = bool(record.get("player_collidable", node.player_collidable))
		node.set("is_held", false)
		node.set("is_thrown", false)
		node.holder = null
		if spawned:
			var parent := _resolve_relative(scene, str(record.get("parent_path", "Entities")))
			if parent == null:
				parent = scene.get_node_or_null("Entities")
			if parent == null:
				parent = scene
			var desired_name := str(record.get("node_name", ""))
			if not desired_name.is_empty():
				node.name = desired_name
			parent.add_child(node)
		var pos: Variant = record.get("position", node.global_position)
		if pos is Vector3:
			node.global_position = pos
		var rot: Variant = record.get("rotation", node.global_rotation)
		if rot is Vector3:
			node.global_rotation = rot
		_apply_combustible_state(node, record.get("combustible", {}))
		_apply_torch_state(node, record.get("torch_lit", {}))
		result[str(record.get("uid", ""))] = node
	for rel in by_path.keys():
		if not matched.has(rel):
			(by_path[rel] as Node).queue_free()
	return result

func _apply_entities(scene: Node, records: Variant) -> Dictionary:
	var result := {}
	if not (records is Array):
		return result
	var by_path := {}
	for node in get_tree().get_nodes_in_group("entities"):
		by_path[_relative_path(scene, node)] = node
	var matched := {}
	for record in records:
		if not (record is Dictionary):
			continue
		var target := by_path.get(str(record.get("node_path", "")), null) as Entity
		var spawned := false
		if target != null and String(target.definition.id if target.definition != null else &"") != str(record.get("definition_id", "")):
			target = null
		if target == null:
			var packed := load(str(record.get("scene_path", ""))) as PackedScene
			if packed == null:
				continue
			target = packed.instantiate() as Entity
			if target == null:
				continue
			spawned = true
		else:
			matched[str(record.get("node_path", ""))] = true
		if spawned:
			var parent := _resolve_relative(scene, str(record.get("parent_path", "Entities")))
			if parent == null:
				parent = scene.get_node_or_null("Entities")
			if parent == null:
				parent = scene
			var desired_name := str(record.get("node_name", ""))
			if not desired_name.is_empty():
				target.name = desired_name
			parent.add_child(target)
		_restore_entity(target, record)
		result[str(record.get("uid", ""))] = target
	for rel in by_path.keys():
		if not matched.has(rel):
			(by_path[rel] as Node).queue_free()
	return result

func _restore_entity(entity: Entity, record: Dictionary) -> void:
	entity.set("save_id", StringName(str(record.get("save_id", ""))))
	var inventory := entity.get_inventory()
	var by_index: Array = []
	if bool(record.get("has_inventory", false)) and inventory != null:
		by_index = _restore_inventory(inventory, record.get("inventory", []))
	var pos: Variant = record.get("position", entity.global_position)
	if pos is Vector3:
		entity.global_position = pos
	var rot: Variant = record.get("rotation", entity.global_rotation)
	if rot is Vector3:
		entity.global_rotation = rot
	var dead := bool(record.get("dead", false))
	var ai := entity.get_ai()
	if not dead and ai != null:
		var ai_data: Variant = record.get("ai", {})
		if ai_data is Dictionary:
			ai.apply_save_data(ai_data)
	if dead:
		_mark_entity_dead(entity)
		_apply_combustible_state(entity, record.get("combustible", {}))
		return
	var health_value := float(record.get("health", entity.get_max_health()))
	if health_value <= 0.0:
		_mark_entity_dead(entity)
		return
	entity.set_health(health_value)
	var vel: Variant = record.get("velocity", Vector3.ZERO)
	if vel is Vector3:
		entity.velocity = vel
	var weapon_index := int(record.get("weapon_index", -1))
	if weapon_index >= 0 and weapon_index < by_index.size() and by_index[weapon_index] is ItemInstance:
		entity.equip_item(by_index[weapon_index] as ItemInstance)
		entity.set_weapon_stowed(bool(record.get("weapon_stowed", false)))

func _mark_entity_dead(entity: Entity) -> void:
	if entity.is_dead():
		return
	entity.call("_mark_dead")
	if entity.has_method("_apply_immediate_death_pose"):
		entity.call("_apply_immediate_death_pose")

func _apply_player(_scene: Node, record: Dictionary, world_map: Dictionary, entity_map: Dictionary) -> void:
	var player := _get_player()
	if player == null or record.is_empty():
		return
	var body := player as CharacterBody3D
	var pos: Variant = record.get("position", player.global_position)
	if pos is Vector3:
		player.global_position = pos
	var rot: Variant = record.get("rotation", player.global_rotation)
	if rot is Vector3:
		player.global_rotation = rot
	var camera := player.get_node_or_null("Camera") as Camera3D
	var pitch := float(record.get("camera_pitch", 0.0))
	if camera != null:
		camera.rotation.x = pitch
	player.set("_pitch", pitch)
	if body != null:
		var vel: Variant = record.get("velocity", Vector3.ZERO)
		if vel is Vector3:
			body.velocity = vel
	var max_health := float(record.get("max_health", 0.0))
	if max_health > 0.0:
		player.set("max_health", max_health)
	if player.has_method("set_health"):
		player.call("set_health", float(record.get("health", 0.0)))
	var crouch_amount := clampf(float(record.get("crouch_amount", 0.0)), 0.0, 1.0)
	player.set("_crouch_amount", crouch_amount)
	var eye := float(player.get("standing_eye_height")) - float(player.get("crouch_height_reduction")) * crouch_amount
	player.set("_eye_height", eye)
	if player.has_method("_apply_crouch_shape"):
		player.call("_apply_crouch_shape")
	var inv_comp := player.get_node_or_null("InventoryComponent") as InventoryComponent
	var by_index: Array = []
	if inv_comp != null and inv_comp.inventory != null:
		by_index = _restore_inventory(inv_comp.inventory, record.get("inventory", []))
	var equip := player.get_node_or_null("Equipment") as EquipmentComponent
	if equip != null:
		_equip_by_index(equip, 0, int(record.get("equipment_primary_index", -1)), by_index)
		_equip_by_index(equip, 1, int(record.get("equipment_secondary_index", -1)), by_index)
		equip.deploy(int(record.get("deployed_slot", 0)))
		equip.set_stowed(bool(record.get("stowed", false)))
	var interactor := player.get_node_or_null("Interactor")
	if interactor != null:
		var held_uid := str(record.get("held_item_uid", ""))
		if not held_uid.is_empty() and world_map.has(held_uid):
			var held := world_map[held_uid] as WorldItem
			if held != null and is_instance_valid(held) and held.try_hold(player):
				interactor.set("held_item", held)
		var dragged_uid := str(record.get("dragged_corpse_uid", ""))
		if not dragged_uid.is_empty() and entity_map.has(dragged_uid):
			var dragged := entity_map[dragged_uid] as Entity
			if dragged != null and is_instance_valid(dragged):
				interactor.set("dragged_corpse", dragged)

func _equip_by_index(equip: EquipmentComponent, slot: int, index: int, by_index: Array) -> void:
	if index < 0 or index >= by_index.size():
		return
	if by_index[index] is ItemInstance:
		equip.equip(by_index[index] as ItemInstance, slot)
