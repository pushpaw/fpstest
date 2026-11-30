class_name InteractionContext
extends RefCounted
## Small bag of context passed to interactions: who is acting, their inventory,
## and whatever target the component fills in.

var actor: Node3D
var inventory: Inventory
var target: Node

func _init(actor_node: Node3D = null, inventory_ref: Inventory = null) -> void:
	actor = actor_node
	inventory = inventory_ref
