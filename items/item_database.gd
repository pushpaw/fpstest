extends Node
## Autoload item lookup. On startup we scan items/definitions and index every
## ItemDefinition by id so gameplay code can ask for one without knowing paths.

const DEFINITIONS_PATH := "res://items/definitions"

var _definitions: Dictionary[StringName, ItemDefinition] = {}

func _ready() -> void:
	reload()

func reload() -> void:
	_definitions.clear()
	var dir := DirAccess.open(DEFINITIONS_PATH)
	if dir == null:
		return
	for file in dir.get_files():
		var extension := file.get_extension()
		if extension != "tres" and extension != "res":
			continue
		var resource := ResourceLoader.load(DEFINITIONS_PATH + "/" + file)
		if resource is ItemDefinition:
			register(resource)

func register(definition: ItemDefinition) -> void:
	if definition == null or definition.id.is_empty():
		return
	_definitions[definition.id] = definition

func unregister(id: StringName) -> void:
	_definitions.erase(id)

func get_definition(id: StringName) -> ItemDefinition:
	return _definitions.get(id) as ItemDefinition

func has_definition(id: StringName) -> bool:
	return _definitions.has(id)

func get_all_definitions() -> Array[ItemDefinition]:
	var result: Array[ItemDefinition] = []
	for definition in _definitions.values():
		result.append(definition)
	return result
