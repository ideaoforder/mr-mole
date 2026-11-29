class_name Airship
extends AnimatableBody3D
## A flying ship you can walk around on. It waits at its dock tower, and when
## someone boards it flies one big loop around the kingdom and comes back.
## Set it up in an area file:
##   "airship": { "dock": [14, 0], "height": 9, "loop_radius": 14, "loop_seconds": 45 }

signal departed
signal landed

const DECK_SIZE := Vector3(7.0, 0.4, 3.4)

var flying := false
var docked_at := Vector3.ZERO  ## where the ship's deck sits when tied up
var _center := Vector3.ZERO
var _radius := 14.0
var _seconds := 45.0
var _t := 0.0
var _propeller := Node3D.new()
var _bob := 0.0


func setup(dock: Vector3, height: float, radius: float, seconds: float) -> void:
	# The ship ties up on the outside of its tower. Its loop is a circle that
	# passes through the dock and swings back across the middle of the map.
	var inward := Vector3(-dock.x, 0, -dock.z).normalized() if dock.length() > 0.1 else Vector3.LEFT
	docked_at = dock - inward * (DECK_SIZE.z / 2 + 1.3) + Vector3(0, height, 0)
	_radius = radius
	_seconds = seconds
	_center = docked_at + inward * radius
	_center.y = 0
	sync_to_physics = true
	collision_layer = 8  # its own layer, so the camera doesn't bump into the railings
	position = docked_at
	_build()
	_place(0.0)


func depart() -> void:
	if flying:
		return
	flying = true
	_t = 0.0
	departed.emit()


## Where to put someone who climbs aboard.
func deck_point() -> Vector3:
	return global_transform * Vector3(-1.5, DECK_SIZE.y / 2 + 0.3, 0)


func is_on_board(point: Vector3) -> bool:
	var local := global_transform.affine_inverse() * point
	return absf(local.x) < DECK_SIZE.x / 2 + 0.3 and absf(local.z) < DECK_SIZE.z / 2 + 0.3 and local.y > -0.5 and local.y < 3.0


func _physics_process(delta: float) -> void:
	_propeller.rotate_x(delta * (14.0 if flying else 2.0))
	_bob += delta
	if not flying:
		_place(0.0)
		return
	_t += delta / _seconds
	if _t >= 1.0:
		flying = false
		_place(0.0)
		landed.emit()
		return
	_place(_t)


## Position along the loop: 0 and 1 are both at the dock.
func _place(t: float) -> void:
	var eased := t * t * (3.0 - 2.0 * t)  # gentle start and stop
	var start_angle := atan2(docked_at.z - _center.z, docked_at.x - _center.x)
	var angle := start_angle + eased * TAU
	var lift := sin(eased * PI) * 5.0  # climb higher out over the kingdom
	var pos := Vector3(_center.x + cos(angle) * _radius, docked_at.y + lift + sin(_bob * 1.3) * 0.08, _center.z + sin(angle) * _radius)
	var tangent := Vector3(-sin(angle), 0, cos(angle))
	global_transform = Transform3D(Basis(Vector3.UP, atan2(-tangent.z, tangent.x)), pos)  # bow (+X) points along the loop


func _build() -> void:
	var wood := Color(0.55, 0.36, 0.2)
	var trim := Color(0.85, 0.65, 0.3)
	var balloon := Color(0.85, 0.3, 0.35)
	var stripe := Color(0.98, 0.92, 0.8)

	# Deck you can walk on, with railings so nobody falls off by accident.
	_solid(Vector3(0, 0, 0), DECK_SIZE, wood)
	_solid(Vector3(0, -0.5, 0), Vector3(DECK_SIZE.x - 0.6, 0.6, DECK_SIZE.z - 0.6), wood.darkened(0.15))
	for side in [-1.0, 1.0]:
		_solid(Vector3(0, 0.6, side * (DECK_SIZE.z / 2 - 0.05)), Vector3(DECK_SIZE.x, 0.8, 0.1), trim, true)
		_solid(Vector3(side * (DECK_SIZE.x / 2 - 0.05), 0.6, 0), Vector3(0.1, 0.8, DECK_SIZE.z), trim, true)
	_visual(Vector3(DECK_SIZE.x / 2 + 0.5, 0.1, 0), Vector3(1.0, 0.5, 1.6), wood)  # bow
	_visual(Vector3(DECK_SIZE.x / 2 + 1.1, 0.3, 0), Vector3(0.4, 0.4, 0.8), trim)

	# Ropes up to the balloon.
	for x in [-2.6, 2.6]:
		for z in [-1.5, 1.5]:
			_visual(Vector3(x, 2.4, z), Vector3(0.05, 4.4, 0.05), Color(0.9, 0.85, 0.7))

	# The balloon: layered blocks for a puffy shape, with stripes.
	_visual(Vector3(0, 5.6, 0), Vector3(8.5, 2.6, 3.6), balloon)
	_visual(Vector3(0, 5.6, 0), Vector3(7.0, 3.4, 3.0), balloon.lightened(0.05))
	_visual(Vector3(0, 5.6, 0), Vector3(9.4, 1.6, 2.6), balloon.darkened(0.05))
	for x in [-2.5, 0.0, 2.5]:
		_visual(Vector3(x, 5.6, 0), Vector3(0.5, 3.45, 3.65), stripe)
	_visual(Vector3(-4.9, 5.6, 0), Vector3(0.8, 1.6, 0.1), balloon.darkened(0.2))  # tail fins
	_visual(Vector3(-4.9, 5.6, 0), Vector3(0.8, 0.1, 1.6), balloon.darkened(0.2))

	# Propeller at the back.
	_visual(Vector3(-DECK_SIZE.x / 2 - 0.3, 0.6, 0), Vector3(0.6, 0.3, 0.3), Color(0.4, 0.4, 0.45))
	_propeller.position = Vector3(-DECK_SIZE.x / 2 - 0.65, 0.6, 0)
	add_child(_propeller)
	for size in [Vector3(0.08, 1.6, 0.25), Vector3(0.08, 0.25, 1.6)]:
		var mesh := BoxMesh.new()
		mesh.size = size
		var blade := MeshInstance3D.new()
		blade.mesh = mesh
		blade.material_override = _material(Color(0.75, 0.75, 0.8))
		_propeller.add_child(blade)

	# Captain's wheel.
	_visual(Vector3(-2.2, 0.75, 0), Vector3(0.15, 1.1, 0.15), wood.darkened(0.2))
	_visual(Vector3(-2.2, 1.3, 0), Vector3(0.1, 0.7, 0.7), trim)


func _solid(center: Vector3, size: Vector3, color: Color, invisible_extra := false) -> void:
	_visual(center, size, color)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size + (Vector3(0, 0.6, 0) if invisible_extra else Vector3.ZERO)  # rails block a bit higher than they look
	shape.shape = box
	shape.position = center + (Vector3(0, 0.3, 0) if invisible_extra else Vector3.ZERO)
	add_child(shape)


func _visual(center: Vector3, size: Vector3, color: Color) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _material(color)
	mi.position = center
	add_child(mi)


func _material(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 1.0
	return m
