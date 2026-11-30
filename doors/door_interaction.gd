class_name DoorInteraction
extends Interaction
## One door action. The door provides several of these and the player's interaction
## menu filters them by current state/inventory.

enum Action { TOGGLE, LOCK, UNLOCK, PICK_LOCK }

@export var action: Action = Action.TOGGLE

func can_execute(context: InteractionContext) -> bool:
	if context == null:
		return false
	var door := context.target as Door
	if door == null:
		return false
	match action:
		Action.TOGGLE:
			# Keep this visible so tapping E still means "open/close", even if a
			# locked door then refuses to move.
			return true
		Action.LOCK:
			return door.can_lock(context.inventory)
		Action.UNLOCK:
			return door.can_unlock(context.inventory)
		Action.PICK_LOCK:
			return door.can_pick_lock()
	return false

func execute(context: InteractionContext) -> bool:
	if not can_execute(context):
		return false
	var door := context.target as Door
	match action:
		Action.TOGGLE:
			return door.toggle_open()
		Action.LOCK:
			return door.lock()
		Action.UNLOCK:
			return door.unlock()
		Action.PICK_LOCK:
			return door.pick_lock()
	return false
