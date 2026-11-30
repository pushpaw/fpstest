class_name InteractionComponent
extends Node
## Attaches an Interaction resource to a target node. The player's interactor
## finds these in the "interaction_components" group and asks them what they do.

## Primary/legacy action. Pickups and talking use this.
@export var interaction: Interaction
## Extra actions for targets such as doors. The player's hold-E menu shows these.
@export var interactions: Array[Interaction] = []

func _ready() -> void:
	add_to_group("interaction_components")

func get_target() -> Node:
	# The component lives as a child of the thing you actually interact with.
	return get_parent()

func get_display_name() -> String:
	var target := get_target()
	if target != null and target.has_method("get_interactable_name"):
		return target.call("get_interactable_name")
	if target != null:
		return target.name
	return ""

func get_available_interactions(context: InteractionContext) -> Array[Interaction]:
	var result: Array[Interaction] = []
	if context == null:
		return result
	var all: Array[Interaction] = []
	if interaction != null:
		all.append(interaction)
	for extra in interactions:
		if extra != null and not all.has(extra):
			all.append(extra)
	for action in all:
		context.target = get_target()
		if action.can_execute(context):
			result.append(action)
	return result

func can_interact(context: InteractionContext) -> bool:
	if context == null or interaction == null:
		return false
	# Fill in the target for this call so resources do not need to know how they
	# are attached to the scene.
	context.target = get_target()
	return interaction.can_execute(context)

func interact(context: InteractionContext) -> bool:
	if context == null or interaction == null:
		return false
	context.target = get_target()
	return interaction.execute(context)

func execute_action(action: Interaction, context: InteractionContext) -> bool:
	if action == null or context == null:
		return false
	context.target = get_target()
	return action.execute(context)
