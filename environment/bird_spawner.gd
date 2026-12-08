class_name BirdSpawner
extends Node3D

const MAX_BIRDS := 15

var _timer: float = 6.0
var _birds: Array[Node3D] = []
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()


func _process(delta: float) -> void:
	for i in range(_birds.size() - 1, -1, -1):
		if not is_instance_valid(_birds[i]):
			_birds.remove_at(i)
	_timer -= delta
	if _timer <= 0.0 and _birds.size() < MAX_BIRDS:
		spawn_flock()
		_timer = _rng.randf_range(16.7, 36.7)


func spawn_flock() -> void:
	var count := _rng.randi_range(1, 3)
	var angle := _rng.randf_range(0.0, TAU)
	var dir := Vector3(sin(angle), 0.0, cos(angle))
	var side := Vector3(-dir.z, 0.0, dir.x)
	var start_dist := _rng.randf_range(150.0, 220.0)
	var height := _rng.randf_range(60.0, 100.0)
	var side_offset := _rng.randf_range(-70.0, 70.0)
	var start_base := dir * start_dist + side * side_offset * 0.5
	var goal_base := -dir * 260.0 + side * side_offset
	for i in count:
		if _birds.size() >= MAX_BIRDS:
			break
		var bird := Bird.new()
		add_child(bird)
		var behind := float(i) * _rng.randf_range(2.0, 4.0)
		var lateral := (float(i) - float(count - 1) * 0.5) * _rng.randf_range(2.0, 4.0)
		var start_pos := start_base - dir * behind + side * lateral + Vector3(0.0, height + _rng.randf_range(-3.0, 3.0), 0.0)
		var goal := goal_base + side * lateral
		bird.setup(start_pos, goal, _rng.randf_range(8.0, 13.0))
		_birds.append(bird)
