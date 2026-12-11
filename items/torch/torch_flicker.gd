extends OmniLight3D
## Gentle brightness-only guttering flicker for torch lights: energy noise
## around a constant base. Per-instance phase so multiple torches never
## flicker in sync. Color temperature is set here because Godot does not
## persist light_temperature in .tscn files.

const BASE_ENERGY := 1.2
## ~3200 K blackbody as linear RGB (warm yellow). Applied at runtime because
## light_temperature does not drive render color in this build.
const FLAME_COLOR := Color(1.0, 0.52, 0.17)

var _time: float = 0.0
var _phase: float = 0.0


func _ready() -> void:
	light_color = FLAME_COLOR
	_phase = randf_range(0.0, TAU)


func _process(delta: float) -> void:
	_time += delta
	var n := sin(_time * 11.0 + _phase) * 0.5 + sin(_time * 23.7 + _phase * 1.7) * 0.3 + sin(_time * 5.3 + _phase * 0.6) * 0.2
	light_energy = BASE_ENERGY * (1.0 + n * 0.14)
