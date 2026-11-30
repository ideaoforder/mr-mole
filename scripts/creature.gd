class_name Creature
extends CharacterBody3D
## Anyone who lives in the world: villagers, shopkeepers, and creatures your
## kid makes. Each is a folder in creatures/ with a creature.json.

const GRAVITY := 16.0

var id: String
var info: Dictionary
var model: BedrockModel
var talking := false
## Someone to follow (a found friend tagging along behind you), or null.
var leader: Node3D
var talk_target := Vector3.ZERO

var _home := Vector3.ZERO
var _floats := false  ## fish and the like: no gravity, they bob in place
var _t := randf() * TAU
var _facing := 0.0
var _wander_radius := 0.0
var _speed := 1.0
var _target := Vector3.ZERO
var _wait := 0.0
var _stuck := 0.0
var _name_label := Label3D.new()
var _marker := Label3D.new()


func setup(folder: String, creature_id: String, creature_info: Dictionary, home: Vector3) -> void:
	id = creature_id
	info = creature_info
	name = id.to_pascal_case()
	_home = home
	position = home + Vector3(0, 0.5, 0)
	_facing = deg_to_rad(float(info.get("facing", randf_range(0, 360))))
	_wander_radius = float(info.get("wander_radius", 0.0)) if info.get("behavior", "stay") == "wander" else 0.0
	_speed = float(info.get("speed", 1.0))
	_floats = bool(info.get("floats", false))
	collision_layer = 4
	collision_mask = 1 | 2 | 4 | 8

	model = BedrockModel.from_folder(folder, str(info.get("geometry", "")))
	var s := float(info.get("scale", 1.0))
	model.scale = Vector3.ONE * s
	model.rotation.y = _facing
	add_child(model)

	var box := AABB(model.aabb.position * s, model.aabb.size * s)
	var shape := CollisionShape3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = maxf(0.15, minf(box.size.x, box.size.z) * 0.4)
	cylinder.height = maxf(0.2, box.size.y)
	shape.shape = cylinder
	shape.position.y = box.size.y * 0.5 + box.position.y
	add_child(shape)

	var top := box.end.y
	_name_label.text = str(info.get("name", id.capitalize()))
	if info.get("shop", false):
		_name_label.text += "\n(Hat Shop)"
	_name_label.position.y = top + 0.3
	_style_label(_name_label, 40, Color.WHITE)
	add_child(_name_label)
	_marker.position.y = top + 0.75
	_style_label(_marker, 110, Color(1, 0.85, 0.2))
	add_child(_marker)
	_pick_target()


## Move house: new home, and wander around there from now on.
func set_home(home: Vector3) -> void:
	_home = home
	_pick_target()
	if _wander_radius <= 0.0:
		_wander_radius = 1.5


func set_marker(text: String) -> void:
	_marker.text = text


## Lines this creature says when there's nothing special going on.
func chatter() -> Array:
	var says: Variant = info.get("says", ["..."])
	return says if says is Array else [str(says)]


func _physics_process(delta: float) -> void:
	_t += delta
	if _floats:
		velocity.y = (_home.y + 0.5 + sin(_t * 1.5) * 0.25 - global_position.y) * 2.0
	else:
		velocity.y = velocity.y - GRAVITY * delta if not is_on_floor() else -0.1
	var moving := 0.0
	var flat_to := Vector3.ZERO
	if talking:
		flat_to = talk_target - global_position
		velocity.x = 0
		velocity.z = 0
	elif leader:
		var to := leader.global_position - global_position
		to.y = 0
		if to.length() > 12.0:  # left behind (a tunnel, the airship): catch up
			global_position = leader.global_position + Vector3(0.8, 0.5, 0.8)
		elif to.length() > 1.6:
			var d := to.normalized()
			var hurry := maxf(_speed * 1.5, 3.8)
			velocity.x = d.x * hurry
			velocity.z = d.z * hurry
			flat_to = d
			moving = 1.0
		else:
			velocity.x = 0
			velocity.z = 0
	elif _wander_radius > 0.0:
		_wait -= delta
		var to := _target - global_position
		to.y = 0
		if _wait > 0.0:
			velocity.x = 0
			velocity.z = 0
		elif to.length() < 0.3 or _stuck > 1.0:
			_wait = randf_range(1.0, 4.0)
			_pick_target()
		else:
			var d := to.normalized()
			velocity.x = d.x * _speed
			velocity.z = d.z * _speed
			flat_to = d
			moving = 1.0
	move_and_slide()

	if moving > 0.0 and Vector2(get_real_velocity().x, get_real_velocity().z).length() < _speed * 0.2:
		_stuck += delta
	else:
		_stuck = 0.0

	var want := _facing
	if flat_to.length() > 0.01:
		want = atan2(-flat_to.x, -flat_to.z)
		if moving > 0.0:
			_facing = want
	model.rotation.y = lerp_angle(model.rotation.y, want, 8.0 * delta)
	model.animate(delta, moving * clampf(_speed / 2.0, 0.3, 1.0))


func _pick_target() -> void:
	var a := randf() * TAU
	var r := sqrt(randf()) * _wander_radius
	_target = _home + Vector3(cos(a) * r, 0, sin(a) * r)


func _style_label(label: Label3D, size: int, color: Color) -> void:
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = size
	label.pixel_size = 0.004
	label.outline_size = 14
	label.modulate = color
	label.outline_modulate = Color(0.1, 0.07, 0.05)
	label.no_depth_test = true
	label.render_priority = 10
	label.outline_render_priority = 9
