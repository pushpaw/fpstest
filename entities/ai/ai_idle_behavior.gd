class_name AIIdleBehavior
extends AIBehavior
## The fallback behavior: just stand still when nothing more interesting wins.

func tick(brain, _delta: float) -> void:
	brain.stop()
