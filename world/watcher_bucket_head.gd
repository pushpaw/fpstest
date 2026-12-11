@tool
class_name WatcherBucketHead
extends Node3D
## "Follow-me eye" head for Watchers: a hollow bucket (vase profile —
## mouth smaller than the bottom disk) whose interior communicates the
## watcher's vision cones. The bottom disk is emissive red; a black
## pupil disk sits just in front of it.
##
## Dimensions solved from far-field sight-line geometry (viewer angle
## theta from the bucket axis, rim radius R, depth D):
## - Pupil (radius r) fully visible iff (R - r) / D >= tan(theta):
##   with the values below, (0.0482 - 0.040) / 0.01428 = 0.574 ~ tan(30°),
##   so the full pupil shows only inside the 60° foveal cone.
## - Red bottom (radius Rb) any-visible iff (R + Rb) / D >= tan(theta):
##   (0.0482 + 0.115) / 0.01428 = 11.44 ~ tan(85°), the physical limit
##   for a forward-facing bucket (~90°); comfortably inside the 240°
##   peripheral cone. The pupil thins to a far crescent between 30° and
##   ~81° before vanishing.
## Local frame: opening faces -Z (head forward), bottom at z=0.

const BOTTOM_RADIUS := 0.115
const PUPIL_RADIUS := 0.040
const RIM_RADIUS := 0.0482
const DEPTH := 0.01428
const SEGMENTS := 48

func _ready() -> void:
	for child in get_children():
		remove_child(child)
		child.free()
	var wall_mat := StandardMaterial3D.new()
	wall_mat.albedo_color = Color(0.09, 0.09, 0.10)
	wall_mat.roughness = 0.55
	wall_mat.metallic = 0.35
	wall_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var red_mat := StandardMaterial3D.new()
	red_mat.albedo_color = Color(0.35, 0.02, 0.02)
	red_mat.emission_enabled = true
	red_mat.emission = Color(1.0, 0.06, 0.04)
	red_mat.emission_energy_multiplier = 2.5
	red_mat.roughness = 0.4
	red_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var pupil_mat := StandardMaterial3D.new()
	pupil_mat.albedo_color = Color(0.015, 0.015, 0.018)
	pupil_mat.roughness = 0.25
	pupil_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_build_wall(wall_mat)
	_build_disk(BOTTOM_RADIUS, -0.0015, red_mat, "BottomRed")
	_build_disk(PUPIL_RADIUS, -0.0035, pupil_mat, "Pupil")
	# Rim lip.
	var rim := MeshInstance3D.new()
	rim.name = "Rim"
	var torus := TorusMesh.new()
	torus.inner_radius = RIM_RADIUS - 0.004
	torus.outer_radius = RIM_RADIUS + 0.004
	torus.rings = SEGMENTS
	torus.ring_segments = 12
	rim.mesh = torus
	rim.material_override = wall_mat
	rim.rotation_degrees.x = 90.0
	rim.position = Vector3(0.0, 0.0, -DEPTH)
	add_child(rim)
	# Exterior back shell behind the bottom disk.
	var shell := MeshInstance3D.new()
	shell.name = "BackShell"
	var cyl := CylinderMesh.new()
	cyl.top_radius = BOTTOM_RADIUS * 0.9
	cyl.bottom_radius = BOTTOM_RADIUS
	cyl.height = 0.055
	cyl.radial_segments = 32
	shell.mesh = cyl
	shell.material_override = wall_mat
	shell.rotation_degrees.x = 90.0
	shell.position = Vector3(0.0, 0.0, 0.0275)
	add_child(shell)


func _build_wall(mat: Material) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SEGMENTS:
		var a0 := float(i) / float(SEGMENTS) * TAU
		var a1 := float(i + 1) / float(SEGMENTS) * TAU
		var rim0 := Vector3(cos(a0) * RIM_RADIUS, sin(a0) * RIM_RADIUS, -DEPTH)
		var rim1 := Vector3(cos(a1) * RIM_RADIUS, sin(a1) * RIM_RADIUS, -DEPTH)
		var bot0 := Vector3(cos(a0) * BOTTOM_RADIUS, sin(a0) * BOTTOM_RADIUS, 0.0)
		var bot1 := Vector3(cos(a1) * BOTTOM_RADIUS, sin(a1) * BOTTOM_RADIUS, 0.0)
		st.add_vertex(rim0)
		st.add_vertex(bot0)
		st.add_vertex(bot1)
		st.add_vertex(rim0)
		st.add_vertex(bot1)
		st.add_vertex(rim1)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = "Wall"
	mi.mesh = st.commit()
	mi.material_override = mat
	add_child(mi)


func _build_disk(radius: float, z: float, mat: Material, node_name: String) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center := Vector3(0.0, 0.0, z)
	for i in SEGMENTS:
		var a0 := float(i) / float(SEGMENTS) * TAU
		var a1 := float(i + 1) / float(SEGMENTS) * TAU
		var p0 := Vector3(cos(a0) * radius, sin(a0) * radius, z)
		var p1 := Vector3(cos(a1) * radius, sin(a1) * radius, z)
		st.add_vertex(center)
		st.add_vertex(p1)
		st.add_vertex(p0)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = st.commit()
	mi.material_override = mat
	add_child(mi)
