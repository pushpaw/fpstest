@tool
extends Node3D
## Watcher test wing east of the arena (world coords, node at origin).
## Four visibility lanes run west→east; each ends with a stationary
## Watcher facing the entry. Lane smoke densities increase southward:
## clear control, light, medium, dense. Rebuilds its Generated subtree
## on every _ready so editor and runtime always match; safe to save.

const LANE_Z := [-6.0, -2.0, 2.0, 6.0]
const LANE_SMOKE_RATES := [0.0, 6.0, 20.0, 55.0]
const WATCHER_X := 32.5


func _ready() -> void:
	_build()


func _build() -> void:
	if has_node("Generated"):
		var old := get_node("Generated")
		remove_child(old)
		old.free()
	var root := Node3D.new()
	root.name = "Generated"
	add_child(root)
	var stone := load("res://world/materials/stone.tres") as Material
	var metal := load("res://world/materials/metal.tres") as Material
	# Shell: floor, ceiling, east/north/south walls (west is the arena wall,
	# split by hand with a doorway gap at z=0).
	_box(root, "Floor", Vector3(22.1, -0.25, 0.0), Vector3(24.3, 0.5, 16.5), stone)
	_box(root, "Ceiling", Vector3(22.1, 4.25, 0.0), Vector3(24.3, 0.5, 16.5), stone)
	_box(root, "WallEastEnd", Vector3(34.25, 2.0, 0.0), Vector3(0.5, 4.0, 16.5), stone)
	_box(root, "WallNorthEnd", Vector3(22.1, 2.0, -8.25), Vector3(24.3, 4.0, 0.5), stone)
	_box(root, "WallSouthEnd", Vector3(22.1, 2.0, 8.25), Vector3(24.3, 4.0, 0.5), stone)
	# Door assembly: MediumField treats every collision shape under a
	# door's parent as a door blocker, so the door and jambs get their
	# own parent (never the wing root, or the zone/floor shapes leak in).
	var assembly := Node3D.new()
	assembly.name = "WingDoorAssembly"
	root.add_child(assembly)
	# Doorway trim matching the arena's other doorways: posts flanking
	# the panel (inner faces flush at z=±0.4572) and a header whose
	# underside sits exactly on the panel top (y=2.032) — no light leaks.
	_box(assembly, "PostNorth", Vector3(10.0, 1.016, -0.5072), Vector3(0.54, 2.032, 0.1), stone)
	_box(assembly, "PostSouth", Vector3(10.0, 1.016, 0.5072), Vector3(0.54, 2.032, 0.1), stone)
	_box(assembly, "Header", Vector3(10.0, 2.082, 0.0), Vector3(0.54, 0.1, 1.1144), stone)
	# Lane dividers (z=0 starts east of the entry plaza).
	_box(root, "DividerNorth", Vector3(20.5, 1.3, -4.0), Vector3(15.0, 2.6, 0.3), stone)
	_box(root, "DividerSouth", Vector3(20.5, 1.3, 4.0), Vector3(15.0, 2.6, 0.3), stone)
	_box(root, "DividerMid", Vector3(22.0, 1.3, 0.0), Vector3(12.0, 2.6, 0.3), stone)
	# Door (unlocked by default) in the gap.
	var door_scene := load("res://doors/door.tscn") as PackedScene
	if door_scene != null:
		var door := door_scene.instantiate() as Node3D
		door.name = "WingDoor"
		door.position = Vector3(10.0, 0.0, 0.4572)
		door.rotation.y = PI * 0.5
		assembly.add_child(door)
	# Per-lane contents.
	var watcher_def := load("res://entities/definitions/watcher.tres") as EntityDefinition
	var humanoid_scene := load("res://entities/chudley.tscn") as PackedScene
	for i in LANE_Z.size():
		var zc: float = LANE_Z[i]
		_box(root, "PillarA%d" % i, Vector3(18.5, 2.0, zc + 0.9), Vector3(0.5, 4.0, 0.5), metal)
		_box(root, "PillarB%d" % i, Vector3(26.0, 2.0, zc - 0.9), Vector3(0.5, 4.0, 0.5), metal)
		if i == 1:
			_box(root, "LowBlock%d" % i, Vector3(24.0, 0.55, zc - 0.8), Vector3(1.4, 1.1, 2.2), stone)
		if i == 2:
			_box(root, "LowBlock%d" % i, Vector3(24.0, 0.55, zc + 0.8), Vector3(1.4, 1.1, 2.2), stone)
		var rate: float = LANE_SMOKE_RATES[i]
		if rate > 0.0:
			_smoke_emitter(root, "SmokeLane%dA" % i, Vector3(21.0, 0.45, zc), rate * 0.5)
			_smoke_emitter(root, "SmokeLane%dB" % i, Vector3(24.5, 0.45, zc), rate * 0.5)
		if watcher_def != null and humanoid_scene != null:
			var watcher := humanoid_scene.instantiate() as Node3D
			watcher.name = "WatcherLane%d" % i
			watcher.set("definition", watcher_def)
			watcher.position = Vector3(WATCHER_X, 1.5, zc)
			watcher.rotation.y = PI * 0.5
			root.add_child(watcher)
			# Replace the placeholder head with the follow-me eye bucket:
			# hide head meshes (keep the camera), mount the bucket on the
			# head pivot so it turns with the watcher's gaze. (Pivot only
			# exists after the entity's _ready builds its visual, hence
			# this runs after add_child.)
			var pivot := watcher.get_node_or_null("HumanoidBody/Visual/HeadPivot") as Node3D
			if pivot != null:
				for child in pivot.get_children():
					if child is MeshInstance3D:
						(child as MeshInstance3D).visible = false
				var bucket := Node3D.new()
				bucket.name = "BucketHead"
				bucket.set_script(load("res://world/watcher_bucket_head.gd"))
				pivot.add_child(bucket)
	# Torches: entry corners + far end.
	# Torches: entry corners + far end. Use real WorldItem instances
	# (like the hall torch) so they are pickable/interactable.
	var torch_scene := load("res://items/world_item.tscn") as PackedScene
	var torch_item := load("res://items/instances/torch.tres")
	var torch_interaction := load("res://interaction/pick_up_interaction.tres")
	if torch_scene != null and torch_item != null:
		var torch_specs := [[11.8, -7.4], [11.8, -2.0], [11.8, 2.0], [11.8, 7.4], [33.3, 0.0]]
		for ti in torch_specs.size():
			var spec: Array = torch_specs[ti]
			var torch := torch_scene.instantiate() as Node3D
			torch.name = "WingTorch%d" % ti
			torch.set("can_pick_up", true)
			torch.set("item", torch_item)
			torch.set("interaction", torch_interaction)
			# WorldItem origin is the torch body center (0.5 m tall), so
			# y=0.25 rests it flush on the floor like a dropped torch.
			torch.position = Vector3(spec[0], 0.25, spec[1])
			root.add_child(torch)
	# Still-air indoor zone over the whole wing.
	var zone := Area3D.new()
	zone.name = "WingAmbient"
	zone.position = Vector3(22.0, 2.0, 0.0)
	zone.collision_layer = 0
	zone.collision_mask = 0
	zone.set_script(load("res://environment/environment_zone.gd"))
	zone.set("ambient_lux", 0.12)
	zone.set("ambient_color", Color(1.0, 0.85, 0.65))
	zone.set("visual_fill_scale", 0.5)
	zone.set("ambient_db", 30.0)
	zone.set("wind_speed_multiplier", 0.0)
	zone.set("ambient_priority", 1)
	zone.set("volume_size", Vector3(24.0, 4.0, 16.0))
	var zone_col := CollisionShape3D.new()
	var zone_shape := BoxShape3D.new()
	zone_shape.size = Vector3(24.0, 4.0, 16.0)
	zone_col.shape = zone_shape
	zone.add_child(zone_col)
	root.add_child(zone)
	# Surface liquid mask volume over the wing floor.
	var liquid_vol := Node3D.new()
	liquid_vol.name = "WingLiquidMask"
	liquid_vol.set_script(load("res://world/surface_liquid_volume.gd"))
	liquid_vol.set("volume_size", Vector3(24.0, 0.0, 16.0))
	liquid_vol.position = Vector3(22.0, 0.0, 0.0)
	root.add_child(liquid_vol)


func _box(parent: Node3D, node_name: String, center: Vector3, size: Vector3, mat: Material) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = node_name
	body.position = center
	body.collision_layer = 1
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	if mat != null:
		mesh.material_override = mat
	body.add_child(mesh)
	parent.add_child(body)
	return body


func _smoke_emitter(parent: Node3D, node_name: String, pos: Vector3, rate: float) -> void:
	var emitter := Node3D.new()
	emitter.name = node_name
	emitter.set_script(load("res://medium/medium_emitter.gd"))
	emitter.set("material_id", &"smoke")
	emitter.set("emission_rate", rate)
	emitter.set("radius", 0.9)
	emitter.set("heat_rate", 0.0)
	emitter.position = pos
	parent.add_child(emitter)
