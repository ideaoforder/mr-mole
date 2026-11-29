class_name Player
extends CharacterBody3D
## Mr. Mole: walking, jumping, and a third-person camera.

const CAMERA_TURN_SPEED := 2.5

var speed := 4.5
var jump_velocity := 5.5
var gravity := 16.0
var model: BedrockModel
var frozen := false  ## true while talking or shopping
var jump_requested := false
var camera: Camera3D
var spawn_point := Vector3.ZERO
## How far back the camera sits; it eases toward this (further out on the airship).
var camera_distance := 4.5

var _camera_yaw := 0.0
var _camera_pitch := -0.35
var _pivot := Node3D.new()
var _arm: SpringArm3D


func setup(mole: BedrockModel) -> void:
	set_model(mole)
	collision_layer = 2
	collision_mask = 1 | 4 | 8  # world, creatures, airship

	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.3
	capsule.height = 0.7
	shape.shape = capsule
	shape.position.y = 0.35
	add_child(shape)

	# The camera rig floats free of the mole so it doesn't spin when he turns.
	_pivot.top_level = true
	add_child(_pivot)
	_arm = SpringArm3D.new()
	_arm.spring_length = camera_distance
	_arm.margin = 0.2
	_arm.collision_mask = 1  # only the world blocks the camera
	_pivot.add_child(_arm)
	camera = Camera3D.new()
	camera.fov = 60
	_arm.add_child(camera)


func _ready() -> void:
	camera.make_current()
	spawn_point = global_position


func _unhandled_input(event: InputEvent) -> void:
	# Drag with the mouse/trackpad to look around.
	if event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_LEFT:
		turn_camera((event as InputEventMouseMotion).relative)


## Orbit the camera by a drag distance in pixels (mouse or touch).
func turn_camera(drag: Vector2) -> void:
	_camera_yaw -= drag.x * 0.008
	_camera_pitch = clampf(_camera_pitch - drag.y * 0.005, -1.1, -0.05)


func _physics_process(delta: float) -> void:
	var input := Vector2.ZERO
	if not frozen:
		input = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		_camera_yaw -= Input.get_axis("camera_left", "camera_right") * CAMERA_TURN_SPEED * delta

	var direction := Vector3(input.x, 0, input.y).rotated(Vector3.UP, _camera_yaw)
	velocity.x = direction.x * speed
	velocity.z = direction.z * speed
	if is_on_floor():
		if jump_requested:
			velocity.y = jump_velocity
	else:
		velocity.y -= gravity * delta
	jump_requested = false
	move_and_slide()

	if direction.length() > 0.1:
		model.rotation.y = lerp_angle(model.rotation.y, atan2(-direction.x, -direction.z), 12.0 * delta)
	model.animate(delta, clampf(direction.length(), 0.0, 1.0))

	if global_position.y < -10.0:
		global_position = spawn_point
		velocity = Vector3.ZERO


func _process(delta: float) -> void:
	_arm.spring_length = lerpf(_arm.spring_length, camera_distance, 2.0 * delta)
	_pivot.global_position = global_position + Vector3(0, 0.6, 0)
	_pivot.rotation = Vector3(_camera_pitch, _camera_yaw, 0)


## Under the sea: slower, floatier, and wrapped in a bubble so you can breathe.
func set_underwater(on: bool) -> void:
	speed = 3.3 if on else 4.5
	jump_velocity = 4.0 if on else 5.5
	gravity = 5.0 if on else 16.0
	if on and not has_node("Bubble"):
		var bubble := MeshInstance3D.new()
		bubble.name = "Bubble"
		var sphere := SphereMesh.new()
		sphere.radius = 0.6
		sphere.height = 1.2
		bubble.mesh = sphere
		var m := StandardMaterial3D.new()
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color = Color(0.75, 0.92, 1.0, 0.22)
		m.metallic_specular = 1.0
		m.roughness = 0.05
		m.rim_enabled = true
		m.rim = 1.0
		bubble.material_override = m
		add_child(bubble)
		_fit_bubble()
		var wobble := bubble.create_tween().set_loops()
		wobble.tween_property(bubble, "scale", Vector3(1.05, 0.95, 1.05), 0.8).set_trans(Tween.TRANS_SINE)
		wobble.tween_property(bubble, "scale", Vector3(0.96, 1.04, 0.96), 0.8).set_trans(Tween.TRANS_SINE)


## Size the bubble so whoever's inside fits (the worm is a lot longer than the mole).
func _fit_bubble() -> void:
	var bubble := get_node_or_null("Bubble") as MeshInstance3D
	if bubble == null or model == null:
		return
	var box := model.aabb
	var radius := maxf(0.5, maxf(box.size.x, maxf(box.size.y, box.size.z)) * 0.5 + 0.15)
	var sphere := bubble.mesh as SphereMesh
	sphere.radius = radius
	sphere.height = radius * 2.0
	bubble.position = Vector3(0, box.get_center().y, 0)


## Swap in a different character model, keeping which way it faces.
func set_model(new_model: BedrockModel) -> void:
	var facing := model.rotation.y if model else 0.0
	if model:
		model.queue_free()
	model = new_model
	model.rotation.y = facing
	add_child(model)
	_fit_bubble()


## Turn the mole to face a point (used when talking to someone).
func face(point: Vector3) -> void:
	var d := point - global_position
	model.rotation.y = atan2(-d.x, -d.z)
