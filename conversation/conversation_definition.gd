class_name ConversationDefinition
extends Resource
## One conversation: a start node, an optional condition for choosing it, and
## all the nodes that belong to it.

@export var id: StringName = &""
@export var start_node_id: StringName = &""
@export var condition: String = ""
@export var nodes: Array[ConversationNode] = []

# We build this lazily so lookups stay cheap without maintaining a second list
# by hand whenever the parser adds nodes.
var _node_index: Dictionary = {}

func get_node_by_id(node_id: StringName) -> ConversationNode:
	if _node_index.size() != nodes.size():
		_node_index.clear()
		for node in nodes:
			if node != null:
				_node_index[String(node.id)] = node
	return _node_index.get(String(node_id)) as ConversationNode
