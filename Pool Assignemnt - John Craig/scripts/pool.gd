extends Node3D

const HALF_W := 0.635
const HALF_L := 1.27
const BALL_RADIUS := 0.028575
const BALL_MASS := 0.165
const CUE_MASS := 0.550
const CUE_LENGTH := 1.45
const MAX_IMPULSE := 2.2 
const MIN_IMPULSE := 0.22
const CHARGE_TIME := 1.5
const STROKE_DISTANCE := 0.26
const POCKET_RADIUS := 0.083
const TABLE_LAYER := 1
const BALL_LAYER := 2
const CUE_LAYER := 4

@export var table_model: PackedScene
@export var cue_model: PackedScene
@export var ball_model: PackedScene
@export var cue_ball_model: PackedScene

var cue: RigidBody3D
var white: RigidBody3D
var cue_tri: Array[CollisionShape3D] = []
var cue_convex: Array[CollisionShape3D] = []
var ball_material: PhysicsMaterial
var cue_material: PhysicsMaterial
var pocket_positions: Array[Vector2] = []
var tip := Vector3(0, BALL_RADIUS, 0.76)
var yaw := 0.0
var pitch := 0.0
var charge := 0.0
var shooting := false
var shot_start := Vector3.ZERO
var shot_time := 0.0
var sunk := 0
var respawn_pending := false
var meter: ProgressBar
var status: Label
var help: Label

func _ready() -> void:
	_register_inputs()
	for x in [-HALF_W, HALF_W]:
		for z in [-HALF_L, 0.0, HALF_L]:
			pocket_positions.append(Vector2(x, z))
	ball_material = _physics_material(0.06, 0.46)
	cue_material = _physics_material(0.25, 0.25)
	_make_table()
	_make_cue()
	_spawn_ball(Vector3(0, BALL_RADIUS + 0.001, 0.65), Color(0.98, 0.98, 0.94), true)
	_rack()
	_make_view()
	_make_hud()
	_aim_pose()

func _register_inputs() -> void:
	var bindings := {"move_left": KEY_A, "move_right": KEY_D, "move_up": KEY_W,
		"move_down": KEY_S, "aim_left": KEY_LEFT, "aim_right": KEY_RIGHT,
		"aim_up": KEY_UP, "aim_down": KEY_DOWN, "strike": KEY_SPACE, "recenter": KEY_R}
	for action in bindings:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		var event := InputEventKey.new()
		event.physical_keycode = bindings[action]
		InputMap.action_add_event(action, event)

func _physics_material(friction: float, bounce: float, rough := false, absorbent := false) -> PhysicsMaterial:
	var m := PhysicsMaterial.new()
	m.friction = friction
	m.bounce = bounce
	m.rough = rough
	m.absorbent = absorbent
	return m

func _visual_material(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.72
	return m

func _visual(parent: Node3D, mesh: Mesh, color: Color, local := Transform3D.IDENTITY) -> MeshInstance3D:
	var v := MeshInstance3D.new()
	v.mesh = mesh
	v.material_override = _visual_material(color)
	v.transform = local
	parent.add_child(v)
	return v

func _asset(explicit: PackedScene, filename: String) -> PackedScene:
	if explicit != null:
		return explicit
	for extension in [".blend", ".glb"]:
		var path :String= "res://models/" + filename + extension
		if ResourceLoader.exists(path, "PackedScene"):
			return load(path) as PackedScene
	return null


func _mesh_nodes(node: Node, results: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		var mesh_node := node as MeshInstance3D
		if mesh_node.mesh != null:
			results.append(mesh_node)
	for child in node.get_children():
		_mesh_nodes(child, results)

func _shape_from_mesh(body: PhysicsBody3D, mesh_node: MeshInstance3D, concave: bool) -> CollisionShape3D:
	var c := CollisionShape3D.new()
	var t := body.global_transform.affine_inverse() * mesh_node.global_transform
	var faces := mesh_node.mesh.get_faces()
	for i in range(faces.size()):
		faces[i] = t * faces[i]
	if concave:
		var s := ConcavePolygonShape3D.new()
		s.set_faces(faces)
		s.backface_collision = true
		c.shape = s
	else:
		var s := ConvexPolygonShape3D.new()
		s.points = faces
		c.shape = s
	body.add_child(c)
	return c

func _make_table() -> void:
	var bed := RigidBody3D.new()
	bed.name = "Table"
	bed.freeze = true
	bed.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	bed.collision_layer = TABLE_LAYER
	bed.collision_mask = BALL_LAYER
	bed.physics_material_override = _physics_material(0.19, 0.40, true, true)
	add_child(bed)
	var imported := _asset(table_model, "table")
	if imported != null:
		bed.add_child(imported.instantiate())
		var meshes: Array[MeshInstance3D] = []
		_mesh_nodes(bed, meshes)
		for m in meshes:
			var mesh_name := String(m.name).to_lower()
			if mesh_name.begins_with("cloth_") or mesh_name.begins_with("side_cushion_") or mesh_name.begins_with("end_cushion_"):
				_shape_from_mesh(bed, m, true)
			elif not mesh_name.begins_with("slate_") and not mesh_name.begins_with("side_rail_") and not mesh_name.begins_with("end_rail_") and not mesh_name.begins_with("side_sight_") and not mesh_name.begins_with("end_sight_") and not mesh_name.begins_with("long_") and not mesh_name.begins_with("end_apron_") and not mesh_name.begins_with("end_trim_") and not mesh_name.begins_with("open_pocket_") and not mesh_name.begins_with("pocket_bottom_") and not mesh_name.begins_with("turned_leg_") and not mesh_name.begins_with("foot_"):
				_shape_from_mesh(bed, m, true)
	else:
		var cloth := _visual(bed, _cloth_mesh(), Color(0.055, 0.36, 0.24))
		_shape_from_mesh(bed, cloth, true)
		_make_rails()
		for p in pocket_positions:
			var cup := CylinderMesh.new()
			cup.top_radius = POCKET_RADIUS
			cup.bottom_radius = POCKET_RADIUS * 0.85
			cup.height = 0.085
			_visual(bed, cup, Color(0.024, 0.028, 0.026), Transform3D(Basis.IDENTITY, Vector3(p.x, -0.11, p.y)))
	for p in pocket_positions:
		var rim := TorusMesh.new()
		rim.inner_radius = 0.083
		rim.outer_radius = 0.115
		rim.rings = 64
		rim.ring_segments = 32

		_visual(bed, rim, Color(0.025, 0.025, 0.025),
			Transform3D(Basis.IDENTITY,
			Vector3(p.x, 0.025, p.y)))

		_make_pocket(p)

func _cloth_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var nx := 100
	var nz := 200
	for ix in range(nx):
		var x0: float = -HALF_W + 2.0 * HALF_W * ix / nx
		var x1: float = -HALF_W + 2.0 * HALF_W * (ix + 1) / nx
		for iz in range(nz):
			var z0: float = -HALF_L + 2.0 * HALF_L * iz / nz
			var z1: float = -HALF_L + 2.0 * HALF_L * (iz + 1) / nz
			var mid := Vector2((x0+x1)*0.5, (z0+z1)*0.5)
			var hole := false
			for p in pocket_positions:
				if mid.distance_to(p) < POCKET_RADIUS:
					hole = true
					break
			if hole:
				continue
			# Godot front faces use clockwise winding.
			for v in [Vector3(x0,0,z0), Vector3(x1,0,z0), Vector3(x1,0,z1),
				Vector3(x0,0,z0), Vector3(x1,0,z1), Vector3(x0,0,z1)]:
				st.set_normal(Vector3.UP)
				st.add_vertex(v)
	return st.commit()

func _rail(center: Vector3, dimensions: Vector3) -> void:
	var rail := StaticBody3D.new()
	rail.collision_layer = TABLE_LAYER
	rail.collision_mask = BALL_LAYER
	rail.physics_material_override = _physics_material(0.15, 0.21, true)
	add_child(rail)
	rail.position = center
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	var v := _visual(rail, mesh, Color(0.12, 0.23, 0.17))
	_shape_from_mesh(rail, v, true)
	# Decorative wood trim outside the cushions.
	var trim := BoxMesh.new()
	trim.size = dimensions + Vector3(0.025, 0.028, 0.025)
	_visual(rail, trim, Color(0.25, 0.115, 0.055), Transform3D(Basis.IDENTITY, Vector3(0, -0.065, 0)))

func _make_rails() -> void:
	var gap := 0.095
	var side_len := HALF_L - 2.0 * gap
	for sign_x in [-1.0, 1.0]:
		for sign_z in [-1.0, 1.0]:
			_rail(Vector3(sign_x*(HALF_W+0.038), 0.023, sign_z*HALF_L*0.5), Vector3(0.076, 0.065, side_len))
	for sign_z in [-1.0, 1.0]:
		_rail(Vector3(0, 0.023, sign_z*(HALF_L+0.038)), Vector3(2.0*(HALF_W-gap), 0.065, 0.076))

func _make_pocket(p: Vector2) -> void:
	var a := Area3D.new()
	a.name = "Pocket"
	a.collision_layer = 0
	a.collision_mask = BALL_LAYER
	add_child(a)
	a.position = Vector3(p.x, -0.10, p.y)
	var shape := CylinderShape3D.new()
	shape.radius = POCKET_RADIUS + 0.015
	shape.height = 0.12
	var c := CollisionShape3D.new()
	c.shape = shape
	a.add_child(c)
	a.body_entered.connect(_pocketed)

func _spawn_ball(at: Vector3, color: Color, is_white := false, number := 0) -> RigidBody3D:
	var b := RigidBody3D.new()
	b.name = "CueBall" if is_white else "ObjectBall"
	b.mass = BALL_MASS
	b.physics_material_override = ball_material
	b.collision_layer = BALL_LAYER
	b.collision_mask = TABLE_LAYER | BALL_LAYER | CUE_LAYER
	b.continuous_cd = true
	b.linear_damp = 0.18
	b.angular_damp = 0.35
	b.set_meta("is_white", is_white)
	add_child(b)
	b.position = at
	b.add_to_group("balls")
	var collision := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = BALL_RADIUS
	collision.shape = sphere
	b.add_child(collision)
	var imported: PackedScene
	if is_white:
		imported = _asset(cue_ball_model, "cue_ball")
	else:
		imported = _asset(ball_model, "ball_%02d" % number) if number > 0 else null
		if imported == null:
			imported = _asset(ball_model, "ball")
	if imported != null:
		b.add_child(imported.instantiate())
	else:
		var mesh := SphereMesh.new()
		mesh.radius = BALL_RADIUS
		mesh.height = BALL_RADIUS * 2.0
		var visual := _visual(b, mesh, color)
		(visual.material_override as StandardMaterial3D).roughness = 0.2
	if is_white:
		white = b
	return b

func _rack() -> void:
	var colors := [Color.GOLD, Color.ROYAL_BLUE, Color.CRIMSON, Color.PURPLE, Color.ORANGE, Color.SEA_GREEN, Color.MAROON, Color(0.045,0.045,0.045)]
	var diameter := 2.0 * BALL_RADIUS + 0.001
	var i := 0
	for row in range(5):
		for column in range(row+1):
			var x: float = (column - row * 0.5) * diameter
			var z: float = -0.52 - row * diameter * sqrt(3.0) * 0.5
			_spawn_ball(Vector3(x, BALL_RADIUS+0.001, z), colors[i % colors.size()], false, i + 1)
			i += 1

func _make_cue() -> void:
	cue = RigidBody3D.new()
	cue.name = "Cue"
	cue.mass = CUE_MASS
	cue.gravity_scale = 0.0
	cue.freeze = true
	cue.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	cue.lock_rotation = true
	cue.axis_lock_linear_y = true
	cue.continuous_cd = true
	cue.can_sleep = false
	cue.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	cue.linear_damp = 0.0
	cue.physics_material_override = cue_material
	cue.collision_layer = 0
	cue.collision_mask = 0
	add_child(cue)
	var imported := _asset(cue_model, "cue")
	if imported != null:
		cue.add_child(imported.instantiate())
	else:
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.0065
		mesh.bottom_radius = 0.015
		mesh.height = CUE_LENGTH
		_visual(cue, mesh, Color(0.77, 0.54, 0.29), Transform3D(Basis(Vector3.RIGHT, -PI/2.0), Vector3.ZERO))
	var meshes: Array[MeshInstance3D] = []
	_mesh_nodes(cue, meshes)
	for m in meshes:
		cue_tri.append(_shape_from_mesh(cue, m, true))
		var convex := _shape_from_mesh(cue, m, false)
		convex.disabled = true
		cue_convex.append(convex)

func _forward() -> Vector3:
	return Vector3(-sin(yaw), 0.0, -cos(yaw))

func _aim_pose() -> void:
	var basis := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -pitch)
	cue.transform = Transform3D(basis, tip + basis.z * CUE_LENGTH * 0.5)

func _physics_process(delta: float) -> void:
	if shooting:
		shot_time += delta
		if cue.position.distance_to(shot_start) >= STROKE_DISTANCE or shot_time >= 0.40:
			_finish_shot()
	else:
		var move := Input.get_vector("move_left", "move_right", "move_up", "move_down")
		tip += Vector3(move.x, 0, move.y) * 0.48 * delta
		tip.x = clampf(tip.x, -HALF_W-0.15, HALF_W+0.15)
		tip.z = clampf(tip.z, -HALF_L-0.15, HALF_L+0.15)
		yaw += Input.get_axis("aim_right", "aim_left") * 1.6 * delta
		pitch = clampf(pitch + Input.get_axis("aim_down", "aim_up") * 0.55 * delta, 0.0, deg_to_rad(12.0))
		if Input.is_action_just_pressed("recenter") and is_instance_valid(white):
			tip = white.position - _forward() * 0.11
			tip.y = BALL_RADIUS
		_aim_pose()
		if Input.is_action_pressed("strike"):
			charge = minf(CHARGE_TIME, charge + delta)
		if Input.is_action_just_released("strike"):
			_start_shot()
	for node in get_tree().get_nodes_in_group("balls"):
		if node.position.y < -0.30:
			_pocketed(node)
	meter.value = 100.0 * charge / CHARGE_TIME
	status.text = "Pocketed: %d / 15    |    %s" % [sunk, "Shooting" if shooting else "Aim / charge"]

func _start_shot() -> void:
	for c in cue_tri:
		c.disabled = true
	for c in cue_convex:
		c.disabled = false
	cue.collision_layer = CUE_LAYER
	cue.collision_mask = BALL_LAYER
	cue.freeze = false
	cue.linear_velocity = Vector3.ZERO
	cue.angular_velocity = Vector3.ZERO
	shot_start = cue.position
	shot_time = 0.0
	shooting = true
	var impulse := lerpf(MIN_IMPULSE, MAX_IMPULSE, charge / CHARGE_TIME)
	cue.apply_central_impulse(_forward() * impulse)
	charge = 0.0

func _finish_shot() -> void:
	cue.freeze = true
	cue.linear_velocity = Vector3.ZERO
	cue.angular_velocity = Vector3.ZERO
	cue.collision_layer = 0
	cue.collision_mask = 0
	for c in cue_convex:
		c.disabled = true
	for c in cue_tri:
		c.disabled = false
	shooting = false
	_aim_pose()

func _pocketed(body: Node3D) -> void:
	if not body.is_in_group("balls") or body.is_queued_for_deletion():
		return
	var is_white: bool = body.get_meta("is_white", false)
	body.remove_from_group("balls")
	body.queue_free()
	if is_white:
		white = null
		if not respawn_pending:
			respawn_pending = true
			call_deferred("_respawn_white")
	else:
		sunk += 1

func _respawn_white() -> void:
	await get_tree().process_frame
	var spot := Vector3(0, BALL_RADIUS+0.001, 0.65)
	var found := false
	for z in [0.65, 0.80, 0.50, 0.95, 0.35]:
		for x in [0.0, 0.15, -0.15, 0.30, -0.30, 0.45, -0.45]:
			var candidate := Vector3(x, BALL_RADIUS+0.001, z)
			var clear := true
			for b in get_tree().get_nodes_in_group("balls"):
				if b.position.distance_to(candidate) < BALL_RADIUS * 2.2:
					clear = false
					break
			if clear:
				spot = candidate
				found = true
				break
		if found:
			break
	if not found:
		await get_tree().create_timer(0.25).timeout
		call_deferred("_respawn_white")
		return
	_spawn_ball(spot, Color(0.98,0.98,0.94), true)
	respawn_pending = false

func _make_view() -> void:
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = Vector3(0, 4.4, 2.5)
	camera.look_at(Vector3(0, 0, 0.22), Vector3.UP)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 3.7
	camera.current = true
	var light := DirectionalLight3D.new()
	add_child(light)
	light.rotation_degrees = Vector3(-65, -25, 0)
	light.light_energy = 1.0
	light.shadow_enabled = false
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.055, 0.075, 0.085)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.8, 0.86, 0.9)
	e.ambient_light_energy = 0.65
	env.environment = e
	add_child(env)

func _make_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var margin := MarginContainer.new()
	canvas.add_child(margin)
	margin.position = Vector2(18, 16)
	var box := VBoxContainer.new()
	margin.add_child(box)
	var heading := Label.new()
	heading.text = "Billiards Attempt - John Craig "
	heading.add_theme_font_size_override("font_size", 23)
	box.add_child(heading)
	status = Label.new()
	box.add_child(status)
	help = Label.new()
	help.text = "WASD: move   •   ← →: yaw   •   ↑ ↓: pitch\nHold / release SPACE: strike   •   R: align tip near cue ball"
	box.add_child(help)
	var caption := Label.new()
	caption.text = "Shot power"
	box.add_child(caption)
	meter = ProgressBar.new()
	meter.custom_minimum_size = Vector2(260, 20)
	meter.max_value = 100.0
	meter.show_percentage = true
	box.add_child(meter)
