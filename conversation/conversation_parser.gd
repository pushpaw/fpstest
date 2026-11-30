class_name ConversationParser
extends RefCounted
## Reads our hand-written .conv files into ConversationSet/Definition/Node/Choice
## resources. The format is intentionally line-oriented and forgiving: bad lines
## warn and are skipped instead of taking down the whole conversation.

static func parse_file(path: String) -> ConversationSet:
	var result := ConversationSet.new()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_warning("ConversationParser: cannot open %s" % path)
		return result
	var current_conversation: ConversationDefinition
	var current_node: ConversationNode
	var current_choice: ConversationChoice
	var line_number := 0
	while not file.eof_reached():
		var raw := file.get_line()
		line_number += 1
		var line := raw.strip_edges()
		if line.is_empty() or line.begins_with("#") or line.begins_with("//"):
			continue
		# Section headers switch the current parsing context: conversation vs node.
		if line.begins_with("[") and line.ends_with("]"):
			var header := line.substr(1, line.length() - 2).strip_edges()
			var split_index := header.find(" ")
			if split_index == -1:
				_warn(path, line_number, "Invalid section header: %s" % line)
				continue
			var kind := header.substr(0, split_index)
			var id_text := header.substr(split_index + 1).strip_edges()
			match kind:
				"conversation":
					current_conversation = ConversationDefinition.new()
					current_conversation.id = StringName(id_text)
					result.conversations.append(current_conversation)
					current_node = null
					current_choice = null
				"node":
					if current_conversation == null:
						_warn(path, line_number, "Node '%s' has no conversation section" % id_text)
						continue
					current_node = ConversationNode.new()
					current_node.id = StringName(id_text)
					current_conversation.nodes.append(current_node)
					current_choice = null
				_:
					_warn(path, line_number, "Unknown section type: %s" % kind)
			continue
		# Choices live under the node that was parsed most recently.
		if line.begins_with("choice "):
			if current_node == null:
				_warn(path, line_number, "Choice declared outside a node")
				continue
			var choice_text := line.substr(7).strip_edges()
			var arrow := choice_text.find("->")
			if arrow == -1:
				_warn(path, line_number, "Choice must use '->': %s" % line)
				continue
			var choice_id_text := choice_text.substr(0, arrow).strip_edges()
			var target_text := choice_text.substr(arrow + 2).strip_edges()
			var choice := ConversationChoice.new()
			choice.id = StringName(choice_id_text)
			if not target_text.is_empty() and target_text != "END":
				choice.next_id = StringName(target_text)
			current_node.choices.append(choice)
			current_choice = choice
			continue
		# Everything else is key = value. Unknown keys on a node/choice become
		# inline translations, so "en = ..." and "ja = ..." just work.
		var equals := line.find("=")
		if equals == -1:
			_warn(path, line_number, "Expected key = value: %s" % line)
			continue
		var key := line.substr(0, equals).strip_edges()
		var value := line.substr(equals + 1).strip_edges()
		match key:
			"start":
				if current_conversation != null:
					current_conversation.start_node_id = StringName(value)
			"speaker":
				if current_node != null:
					current_node.speaker = StringName(value)
			"next":
				if current_node != null:
					current_node.next_id = &"" if value == "END" else StringName(value)
			"condition":
				if current_choice != null:
					current_choice.condition = value
				elif current_node == null and current_conversation != null:
					current_conversation.condition = value
				else:
					_warn(path, line_number, "condition must follow a choice or a conversation header")
			"action":
				if current_choice != null:
					current_choice.action = value
				elif current_node != null:
					current_node.action = value
				else:
					_warn(path, line_number, "action must follow a node or choice")
			_:
				if current_choice != null:
					current_choice.translations[key] = value
				elif current_node != null:
					current_node.translations[key] = value
				else:
					_warn(path, line_number, "Unknown conversation property: %s" % key)
	file.close()
	_validate(path, result)
	return result

## Catch the mistakes that would otherwise show up as silent dead ends:
## duplicate ids, missing start nodes, and links to nodes that do not exist.
static func _validate(path: String, result: ConversationSet) -> void:
	var conversation_ids: Dictionary = {}
	for conversation in result.conversations:
		if conversation == null:
			continue
		if conversation_ids.has(conversation.id):
			_warn(path, 0, "Duplicate conversation id: %s" % conversation.id)
		conversation_ids[conversation.id] = true
		if conversation.start_node_id.is_empty() or conversation.get_node_by_id(conversation.start_node_id) == null:
			_warn(path, 0, "Conversation '%s' has an invalid start node '%s'" % [conversation.id, conversation.start_node_id])
		var node_ids: Dictionary = {}
		for node in conversation.nodes:
			if node == null:
				continue
			if node_ids.has(node.id):
				_warn(path, 0, "Duplicate node id '%s' in conversation '%s'" % [node.id, conversation.id])
			node_ids[node.id] = true
		for node in conversation.nodes:
			if node == null:
				continue
			if not node.next_id.is_empty() and conversation.get_node_by_id(node.next_id) == null:
				_warn(path, 0, "Node '%s' points to missing node '%s'" % [node.id, node.next_id])
			var choice_ids: Dictionary = {}
			for choice in node.choices:
				if choice == null:
					continue
				if choice_ids.has(choice.id):
					_warn(path, 0, "Duplicate choice id '%s' in node '%s'" % [choice.id, node.id])
				choice_ids[choice.id] = true
				if not choice.next_id.is_empty() and conversation.get_node_by_id(choice.next_id) == null:
					_warn(path, 0, "Choice '%s' points to missing node '%s'" % [choice.id, choice.next_id])

## Validation warnings use line 0 when they are about the whole file.
static func _warn(path: String, line_number: int, message: String) -> void:
	if line_number > 0:
		push_warning("ConversationParser [%s:%d] %s" % [path, line_number, message])
	else:
		push_warning("ConversationParser [%s] %s" % [path, message])
