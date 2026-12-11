extends Node
## Surface liquid mask autoload: owns the native SurfaceLiquidSolver,
## per-volume mask textures, diffusion/evaporation ticking, and the
## save snapshot. Volumes (SurfaceLiquidVolume nodes) register
## themselves; sources (puddles, drips, footprints, pours) splat into
## the shared channel grid instead of stamping individual decals.
## Channels are independent additive concentrations:
## 0 fuel, 1 water, 2 blood, 3 generic (mud/char).

const CHANNEL_FUEL := 0
const CHANNEL_WATER := 1
const CHANNEL_BLOOD := 2
const CHANNEL_GENERIC := 3
## Concentration -> texture byte scale for rendering/snapshots.
const TEXTURE_SCALE := 128.0
## Per-channel evaporation rates (1/s exponential decay).
var EVAP_RATES := PackedFloat32Array([0.003, 0.02, 0.0015, 0.0005])
const DIFFUSION := 1.4
const TICK_INTERVAL := 0.05
const REBAKE_INTERVAL := 0.1
const FULL_REBAKE_INTERVAL := 1.0
const FLOOR_TOLERANCE := 1.5

# Untyped on purpose: the editor only learns the native class after a
# restart with the rebuilt extension; runtime resolves it fine.
var _solver
var _volumes: Dictionary = {}
var _path_to_id: Dictionary = {}
var _tick_accum: float = 0.0
var _rebake_accum: float = 0.0
var _tick_last_ms: float = 0.0
var _rebake_last_ms: float = 0.0
var _force_rebake: bool = true


func _ready() -> void:
	_solver = ClassDB.instantiate("SurfaceLiquidSolver")


func register_volume(path: String, min_corner: Vector3, size: Vector3, cell_size: float) -> int:
	if _solver == null:
		return -1
	var id: int = _solver.create_volume(min_corner, size, cell_size)
	var w: int = _solver.volume_width(id)
	var h: int = _solver.volume_height(id)
	var image := Image.create(w, h, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var tex := ImageTexture.create_from_image(image)
	_volumes[id] = {"path": path, "image": image, "texture": tex, "w": w, "h": h, "dirty": true, "floor_y": min_corner.y}
	_path_to_id[path] = id
	return id


func volume_texture(volume_id: int) -> Texture2D:
	var vol: Dictionary = _volumes.get(volume_id, {})
	return vol.get("texture", null) as Texture2D


func volume_at(pos: Vector3) -> int:
	if _solver == null:
		return -1
	var id: int = _solver.volume_at(pos)
	if id < 0:
		return -1
	var vol: Dictionary = _volumes.get(id, {})
	if vol.is_empty() or absf(pos.y - float(vol.get("floor_y", 0.0))) > FLOOR_TOLERANCE:
		return -1
	return id


func has_volume_at(pos: Vector3) -> bool:
	return volume_at(pos) >= 0


func channel_for_liquid(liquid_id: StringName) -> int:
	match liquid_id:
		&"fuel":
			return CHANNEL_FUEL
		&"water":
			return CHANNEL_WATER
		&"blood":
			return CHANNEL_BLOOD
	return CHANNEL_GENERIC


func add_splat_liquid(pos: Vector3, liquid_id: StringName, amount: float, radius: float) -> bool:
	return add_splat(pos, channel_for_liquid(liquid_id), amount, radius)


func add_splat(pos: Vector3, channel: int, amount: float, radius: float) -> bool:
	var id := volume_at(pos)
	if id < 0:
		return false
	_solver.splat(id, pos, channel, amount, radius)
	var vol: Dictionary = _volumes[id]
	vol["dirty"] = true
	_volumes[id] = vol
	# Bridge fuel/water into the medium fire field: fuel deposits feed
	# burnable cells, water deposits douse them. Negative fuel splats
	# (legacy puddle evaporation) remove fuel symmetrically.
	if channel == CHANNEL_FUEL or channel == CHANNEL_WATER:
		var field := get_node_or_null("/root/MediumField")
		if field != null and field.has_method("add_fuel"):
			var bridge_amount := amount if channel == CHANNEL_FUEL else -amount * 0.5
			field.call("add_fuel", pos, bridge_amount, radius)
	return true


## Concentration at a point, or -1.0 when no volume covers it.
func sample(pos: Vector3, channel: int) -> float:
	var id := volume_at(pos)
	if id < 0:
		return -1.0
	return float(_solver.sample(id, pos, channel))


func sample_liquid(pos: Vector3, liquid_id: StringName) -> float:
	return sample(pos, channel_for_liquid(liquid_id))


func _physics_process(delta: float) -> void:
	if _solver == null:
		return
	_tick_accum += delta
	if _tick_accum >= TICK_INTERVAL:
		var tick_start := Time.get_ticks_usec()
		_solver.tick(_tick_accum, EVAP_RATES, DIFFUSION)
		_tick_last_ms = float(Time.get_ticks_usec() - tick_start) / 1000.0
		_tick_accum = 0.0


func _process(delta: float) -> void:
	if _solver == null:
		return
	_rebake_accum += delta
	if _rebake_accum < REBAKE_INTERVAL:
		return
	_force_rebake = _rebake_accum >= FULL_REBAKE_INTERVAL
	_rebake_accum = 0.0
	var rebake_start := Time.get_ticks_usec()
	for id in _volumes.keys():
		var vol: Dictionary = _volumes[id]
		if not bool(vol.get("dirty", false)) and not _force_rebake:
			continue
		var bytes: PackedByteArray = _solver.get_texture_bytes(int(id), TEXTURE_SCALE)
		var image: Image = vol["image"]
		image.set_data(int(vol["w"]), int(vol["h"]), false, Image.FORMAT_RGBA8, bytes)
		(vol["texture"] as ImageTexture).update(image)
		vol["dirty"] = false
		_volumes[id] = vol
	_rebake_last_ms = float(Time.get_ticks_usec() - rebake_start) / 1000.0
	_force_rebake = false


func get_perf_stats() -> Dictionary:
	return {"tick_ms": _tick_last_ms, "rebake_ms": _rebake_last_ms, "volumes": _volumes.size()}


## Snapshot keyed by volume node path (base64 quantized mask bytes).
func get_snapshot_data() -> Dictionary:
	var out: Dictionary = {}
	if _solver == null:
		return out
	for id in _volumes.keys():
		var vol: Dictionary = _volumes[id]
		var bytes: PackedByteArray = _solver.get_texture_bytes(int(id), TEXTURE_SCALE)
		out[String(vol.get("path", ""))] = Marshalls.raw_to_base64(bytes)
	return out


func apply_snapshot_data(data: Dictionary) -> void:
	if _solver == null:
		return
	for path in data.keys():
		var id: int = int(_path_to_id.get(String(path), -1))
		if id < 0:
			continue
		_solver.restore_quantized(id, Marshalls.base64_to_raw(String(data[path])), TEXTURE_SCALE)
		var vol: Dictionary = _volumes[id]
		vol["dirty"] = true
		_volumes[id] = vol
