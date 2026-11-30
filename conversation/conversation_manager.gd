extends Node
## Runs dialogue end to end: picks a conversation, walks its node graph, evaluates
## conditions/actions, and keeps the player and NPC locked while the UI is open.
## Conversation state is in memory; a future save system can grab it via
## get_save_data() and restore it with apply_save_data().

const WINDOW_SCENE := preload("res://conversation/conversation_window.tscn")

signal conversation_started(entity: Node3D)
signal conversation_ended(entity: Node3D)
signal node_changed(node: ConversationNode)

var _window: ConversationWindow
var _sets: Dictionary = {}
var _active: bool = false
var _entity: Node3D
var _definition: ConversationDefinition
var _current_node: ConversationNode
var _current_choices: Array[ConversationChoice] = []
var _save_id: String = ""
var _conversation_id: StringName = &""
var _state: Dictionary = {}
var _last_player_translations: Dictionary = {}
var _states: Dictionary = {}
var _flags: Dictionary = {}

func _ready() -> void:
	# Dialogue should keep working if the rest of the game gets paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_window = WINDOW_SCENE.instantiate() as ConversationWindow
	if _window != null:
		add_child(_window)
		_window.advance_requested.connect(advance)
		_window.choice_selected.connect(select_choice)
	Localization.language_changed.connect(_on_language_changed)

func is_open() -> bool:
	return _active

## Start dialogue with an entity. Passing a conversation_id forces a specific
## entry; otherwise we pick the first conversation whose condition passes.
func start_conversation(entity: Node3D, conversation_id: StringName = &"") -> bool:
	if _active or _window == null or entity == null or not is_instance_valid(entity):
		return false
	var definition_file := _get_entity_conversation_file(entity)
	if definition_file.is_empty():
		return false
	var conversation_set := _get_conversation_set(definition_file)
	if conversation_set == null:
		return false
	var save_id := _get_entity_save_id(entity)
	var definition: ConversationDefinition
	if not conversation_id.is_empty():
		definition = conversation_set.get_conversation(conversation_id)
	else:
		# File order matters here: put fallback conversations later.
		for candidate in conversation_set.conversations:
			if candidate == null:
				continue
			var candidate_state := _get_state(save_id, candidate.id)
			if _evaluate_condition(candidate.condition, save_id, candidate.id, candidate_state):
				definition = candidate
				break
	if definition == null:
		return false
	var state := _get_state(save_id, definition.id)
	var last_id := str(state.get("last_node_id", ""))
	var node_to_show: ConversationNode
	var resumed := false
	# If we left a conversation mid-node, pick up there. Completed conversations
	# restart from their start node the next time they are selected.
	if not bool(state.get("completed", false)) and not last_id.is_empty():
		node_to_show = definition.get_node_by_id(StringName(last_id))
		resumed = node_to_show != null
	if node_to_show == null:
		node_to_show = definition.get_node_by_id(definition.start_node_id)
	if node_to_show == null:
		return false
	_save_id = save_id
	_conversation_id = definition.id
	_definition = definition
	_state = state
	_last_player_translations = state.get("last_player_translations", {}) if resumed else {}
	_active = true
	_entity = entity
	# Stop the NPC from wandering off, lock player controls, and mute timed barks.
	_set_entity_ai_locked(entity, true)
	_set_player_locked(true)
	BarkManager.set_suppressed(true)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_show_node(node_to_show)
	conversation_started.emit(entity)
	return true

## Advance a non-choice line. Choice nodes wait for select_choice() instead.
func advance() -> void:
	if not _active or _current_node == null:
		return
	if not _current_choices.is_empty():
		return
	if not _current_node.next_id.is_empty():
		var next := _definition.get_node_by_id(_current_node.next_id)
		if next != null:
			_show_node(next)
			return
	_finish(true)

## Pick from the currently visible choices. We remember the player's line so the
## next node can show it back to them.
func select_choice(index: int) -> void:
	if not _active or _current_node == null:
		return
	if index < 0 or index >= _current_choices.size():
		return
	var choice := _current_choices[index]
	if choice == null:
		return
	_last_player_translations = choice.translations.duplicate(true)
	_state["last_player_translations"] = _last_player_translations
	_execute_actions(choice.action)
	if not choice.next_id.is_empty():
		var next := _definition.get_node_by_id(choice.next_id)
		if next != null:
			_show_node(next)
			return
	_finish(true)

func end_conversation() -> void:
	if _active:
		_finish(false)

## Conversation state lives in memory until a save system asks for it.
## The save system should embed this in its file when saving.
func get_save_data() -> Dictionary:
	return {
		"flags": _flags.duplicate(true),
		"conversations": _states.duplicate(true),
	}

## Restore conversation state from a save file. Call this when loading a save.
func apply_save_data(data: Dictionary) -> void:
	_flags.clear()
	_states.clear()
	var flags: Variant = data.get("flags", {})
	if typeof(flags) == TYPE_DICTIONARY:
		_flags = (flags as Dictionary).duplicate(true)
	var conversations: Variant = data.get("conversations", {})
	if typeof(conversations) == TYPE_DICTIONARY:
		_states = (conversations as Dictionary).duplicate(true)

## Convenience query for scripts that want to know whether a node was ever seen.
func has_visited(entity: Node3D, node_id: StringName) -> bool:
	if entity == null:
		return false
	var save_id := _get_entity_save_id(entity)
	var conversations: Dictionary = _states.get(save_id, {})
	for state in conversations.values():
		if typeof(state) == TYPE_DICTIONARY:
			var visited: Dictionary = state.get("visited", {})
			if visited.has(String(node_id)):
				return true
	return false

## Parse each .conv file once and cache the result by path.
func _get_conversation_set(path: String) -> ConversationSet:
	if _sets.has(path):
		return _sets[path] as ConversationSet
	var conversation_set := ConversationParser.parse_file(path)
	_sets[path] = conversation_set
	return conversation_set

func _get_entity_conversation_file(entity: Node3D) -> String:
	if entity.has_method("get_conversation_file"):
		return str(entity.call("get_conversation_file"))
	return ""

func _get_entity_save_id(entity: Node3D) -> String:
	if entity.has_method("get_save_id"):
		return str(entity.call("get_save_id"))
	return str(entity.name)

## Lazily create per-entity/per-conversation state. Entity ids keep save data
## stable even if the node gets renamed or reparented.
func _get_state(save_id: String, conversation_id: StringName) -> Dictionary:
	var entity_id := String(save_id)
	var conversation_key := String(conversation_id)
	if not _states.has(entity_id):
		_states[entity_id] = {}
	var entity_states: Dictionary = _states[entity_id]
	if not entity_states.has(conversation_key):
		entity_states[conversation_key] = {
			"visited": {},
			"last_node_id": "",
			"completed": false,
			"last_player_translations": {},
		}
		_states[entity_id] = entity_states
	return entity_states[conversation_key]

## Make a node current: record the visit, run its action, rebuild choices, and
## hand the text to the window.
func _show_node(node: ConversationNode) -> void:
	_current_node = node
	var visited: Dictionary = _state.get("visited", {})
	visited[String(node.id)] = true
	_state["visited"] = visited
	_state["last_node_id"] = String(node.id)
	_state["completed"] = false
	_state["last_player_translations"] = _last_player_translations
	_execute_actions(node.action)
	_rebuild_choices()
	_render_node(node)
	node_changed.emit(node)

## Re-evaluate choice conditions every time the node changes. Conditions can
## depend on flags, inventory, or things that happened earlier in this talk.
func _rebuild_choices() -> void:
	_current_choices.clear()
	if _current_node == null:
		return
	for choice in _current_node.choices:
		if choice != null and _evaluate_condition(choice.condition, _save_id, _conversation_id, _state):
			_current_choices.append(choice)

func _render_node(node: ConversationNode) -> void:
	if _window == null:
		return
	# Speaker id "player" is special; everything else is the NPC's display name.
	var speaker := Localization.t("conversation.player_name", "You") if node.speaker == &"player" else _entity_name()
	var choice_texts: Array[String] = []
	for choice in _current_choices:
		choice_texts.append(choice.get_localized_text())
	var player_text := Localization.translate_dict(_last_player_translations)
	_window.show_line(player_text, speaker, node.get_localized_text(), choice_texts)

func _entity_name() -> String:
	if _entity != null and _entity.has_method("get_interactable_name"):
		return str(_entity.call("get_interactable_name"))
	if _entity != null:
		return _entity.name
	return ""

## Close the dialogue and restore control. `completed` also drives conditions
## such as "completed:intro" on later conversations.
func _finish(completed: bool) -> void:
	if not _active:
		return
	var entity := _entity
	_state["completed"] = completed
	if _current_node != null:
		_state["last_node_id"] = String(_current_node.id)
	_state["last_player_translations"] = _last_player_translations
	_set_entity_ai_locked(entity, false)
	_active = false
	_entity = null
	_definition = null
	_current_node = null
	_current_choices.clear()
	_state = {}
	_last_player_translations = {}
	_save_id = ""
	_conversation_id = &""
	if _window != null:
		_window.hide_window()
	call_deferred("_set_player_locked", false)
	BarkManager.set_suppressed(false)
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	conversation_ended.emit(entity)

## We call these by method name so the manager does not depend on the player or
## entity class directly.
func _set_player_locked(locked: bool) -> void:
	var player := get_tree().get_first_node_in_group("player")
	if player == null:
		return
	if player.has_method("set_input_locked"):
		player.call("set_input_locked", locked)
	if player.has_method("set_crouch_locked"):
		player.call("set_crouch_locked", locked)

func _set_entity_ai_locked(entity: Node3D, locked: bool) -> void:
	if entity == null or not is_instance_valid(entity):
		return
	if entity.has_method("set_ai_locked"):
		entity.call("set_ai_locked", locked)

## Dialogue has first crack at input while it is open: Esc ends, E/Space advances.
func _input(event: InputEvent) -> void:
	if not _active:
		return
	if event.is_action_pressed("ui_cancel"):
		_finish(false)
		get_viewport().set_input_as_handled()
		return
	if _current_node == null or not _current_choices.is_empty():
		return
	if event.is_action_pressed("interact") or event.is_action_pressed("ui_accept"):
		advance()
		get_viewport().set_input_as_handled()

func _on_language_changed(_locale: String) -> void:
	if _active and _current_node != null:
		_render_node(_current_node)

## Conditions are semicolon-separated terms; every term must pass. A leading
## "not " negates a single term.
func _evaluate_condition(expression: String, save_id: String, conversation_id: StringName, state: Dictionary) -> bool:
	var cleaned := expression.strip_edges()
	if cleaned.is_empty():
		return true
	for raw_term in cleaned.split(";", false):
		var term := raw_term.strip_edges()
		if term.is_empty():
			continue
		var negate := false
		if term.begins_with("not "):
			negate = true
			term = term.substr(4).strip_edges()
		var result := _evaluate_term(term, save_id, conversation_id, state)
		if negate:
			result = not result
		if not result:
			return false
	return true

## Supported terms:
## flag:name, has_item:item_id, visited:node_id, completed:conversation_id.
func _evaluate_term(term: String, save_id: String, conversation_id: StringName, state: Dictionary) -> bool:
	var colon := term.find(":")
	if colon == -1:
		push_warning("ConversationManager: invalid condition term '%s'" % term)
		return false
	var kind := term.substr(0, colon).strip_edges()
	var value := term.substr(colon + 1).strip_edges()
	match kind:
		"flag":
			return _flags.has(value)
		"has_item":
			return _player_has_item(value)
		"visited":
			var visited: Dictionary = state.get("visited", {})
			return visited.has(value)
		"completed":
			var target := _get_state(save_id, StringName(value))
			return bool(target.get("completed", false))
	push_warning("ConversationManager: unknown condition '%s'" % kind)
	return false

## Actions use the same semicolon syntax as conditions, but mutate state:
## set_flag:x, clear_flag:x, give_item:item_id.
func _execute_actions(expression: String) -> void:
	var cleaned := expression.strip_edges()
	if cleaned.is_empty():
		return
	for raw_term in cleaned.split(";", false):
		var term := raw_term.strip_edges()
		if term.is_empty():
			continue
		var colon := term.find(":")
		if colon == -1:
			push_warning("ConversationManager: invalid action term '%s'" % term)
			continue
		var kind := term.substr(0, colon).strip_edges()
		var value := term.substr(colon + 1).strip_edges()
		match kind:
			"set_flag":
				_flags[value] = true
			"clear_flag":
				_flags.erase(value)
			"give_item":
				_give_item(value)
			_:
				push_warning("ConversationManager: unknown action '%s'" % kind)

func _player_has_item(item_id: String) -> bool:
	var inventory := _get_player_inventory()
	if inventory == null:
		return false
	var definition := ItemDatabase.get_definition(StringName(item_id))
	return definition != null and inventory.has_definition(definition)

func _give_item(item_id: String) -> void:
	var inventory := _get_player_inventory()
	if inventory == null:
		return
	var definition := ItemDatabase.get_definition(StringName(item_id))
	if definition == null:
		return
	var instance := ItemInstance.new()
	instance.definition = definition
	inventory.add_item(instance)

func _get_player_inventory() -> Inventory:
	var player := get_tree().get_first_node_in_group("player")
	if player == null:
		return null
	var component := player.get_node_or_null("InventoryComponent") as InventoryComponent
	if component == null:
		return null
	return component.inventory
