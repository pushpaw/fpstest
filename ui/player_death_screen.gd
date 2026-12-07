extends CanvasLayer
## Terminal player-death presentation. When the player dies it clears transient
## actions, hides normal gameplay UI, applies a permanent input lock, and fades in
## a full-screen red overlay. No respawn is wired yet.

const OVERLAY_COLOR := Color(0.45, 0.02, 0.02, 0.55)
const FADE_TIME := 0.45
const GAMEPLAY_UI_GROUP := &"gameplay_ui"

var _overlay: ColorRect
var _player: Node
var _player_id: int = 0
var _active: bool = false
var _fade_tween: Tween

func _ready() -> void:
	layer = 95
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_overlay()
	set_process(true)

func _process(_delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		_bind_player()
	if _player == null:
		return
	if not _active and _player.has_method("is_dead") and bool(_player.call("is_dead")):
		_enter_death_state()

func _bind_player() -> void:
	var candidate := get_tree().get_first_node_in_group("player")
	if candidate == null:
		return
	var candidate_id := candidate.get_instance_id()
	if candidate_id == _player_id:
		return
	var had_previous := _player_id != 0
	_player_id = candidate_id
	_player = candidate
	if _player.has_signal("died") and not _player.is_connected("died", _on_player_died):
		_player.connect("died", _on_player_died)
	if had_previous:
		_reset_death_state()

func _reset_death_state() -> void:
	_active = false
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	if _overlay != null:
		_overlay.visible = false
		_overlay.modulate.a = 1.0
	for node in get_tree().get_nodes_in_group(GAMEPLAY_UI_GROUP):
		if node == self:
			continue
		if node is CanvasLayer or node is CanvasItem:
			node.set("visible", true)

func _on_player_died() -> void:
	_enter_death_state()

func _enter_death_state() -> void:
	if _active or _player == null:
		return
	_active = true
	_clear_player_states()
	_hide_gameplay_ui()
	_lock_player()
	_show_overlay()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func _clear_player_states() -> void:
	var interactor := _player.get_node_or_null("Interactor")
	if interactor != null and interactor.has_method("clear_for_death"):
		interactor.call("clear_for_death")
	var item_use := get_node_or_null("/root/ItemUseController")
	if item_use != null and item_use.has_method("cancel"):
		item_use.call("cancel")
	var conversation := get_node_or_null("/root/ConversationManager")
	if conversation != null and conversation.has_method("is_open") and bool(conversation.call("is_open")):
		conversation.call("end_conversation")
	var inventory_ui := get_tree().get_first_node_in_group("inventory_ui")
	if inventory_ui != null and inventory_ui.has_method("is_open") and bool(inventory_ui.call("is_open")):
		inventory_ui.call("close")
	var container_ui := get_node_or_null("/root/ContainerUI")
	if container_ui != null and container_ui.has_method("is_open") and bool(container_ui.call("is_open")):
		container_ui.call("close")
	var interaction_menu := get_node_or_null("/root/InteractionMenu")
	if interaction_menu != null and interaction_menu.has_method("is_open") and bool(interaction_menu.call("is_open")):
		interaction_menu.call("close")
	var equipment := _player.get_node_or_null("Equipment") as EquipmentComponent
	if equipment != null:
		equipment.push_stow_state(&"death")

func _hide_gameplay_ui() -> void:
	for node in get_tree().get_nodes_in_group(GAMEPLAY_UI_GROUP):
		if node == self:
			continue
		if node is CanvasLayer or node is CanvasItem:
			node.set("visible", false)

func _lock_player() -> void:
	if _player.has_method("set_input_locked"):
		_player.call("set_input_locked", true)
	if _player.has_method("set_crouch_locked"):
		_player.call("set_crouch_locked", true)
	if _player.has_method("set_mouse_look_locked"):
		_player.call("set_mouse_look_locked", true)

func _show_overlay() -> void:
	if _overlay == null:
		return
	_overlay.visible = true
	_overlay.modulate.a = 0.0
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween()
	_fade_tween.tween_property(_overlay, "modulate:a", 1.0, FADE_TIME)

func _build_overlay() -> void:
	_overlay = ColorRect.new()
	_overlay.name = "RedOverlay"
	_overlay.color = OVERLAY_COLOR
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.visible = false
	add_child(_overlay)
