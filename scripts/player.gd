class_name Player
extends CharacterBody3D
## Mr. Mole: walking, jumping, and a third-person camera.

const SPEED := 4.5
const JUMP_VELOCITY := 5.5
const GRAVITY := 16.0
const CAMERA_TURN_SPEED := 2.5

var model: BedrockModel
var frozen := false  ## true while talking or shopping
var jump_requested := false
var camera: Camera3D
var spawn_point := Vector3.ZERO

var _camera_yaw := 0.0
var _camera_pitch := -0.35
var _pivot := Node3D.new()


func setup(mole: BedrockModel) -> void:
	set_model(mole)
	collision_layer = 2
	collision_mask = 1 | 4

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
	var arm := SpringArm3D.new()
	arm.spring_length = 4.5
	arm.margin = 0.2
	arm.collision_mask = 1  # only the world blocks the camera
	_pivot.add_child(arm)
	camera = Camera3D.new()
	camera.fov = 60
	arm.add_child(camera)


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
	velocity.x = direction.x * SPEED
	velocity.z = direction.z * SPEED
	if is_on_floor():
		if jump_requested:
			velocity.y = JUMP_VELOCITY
	else:
		velocity.y -= GRAVITY * delta
	jump_requested = false
	move_and_slide()

	if direction.length() > 0.1:
		model.rotation.y = lerp_angle(model.rotation.y, atan2(-direction.x, -direction.z), 12.0 * delta)
	model.animate(delta, clampf(direction.length(), 0.0, 1.0))

	if global_position.y < -10.0:
		global_position = spawn_point
		velocity = Vector3.ZERO


func _process(_delta: float) -> void:
	_pivot.global_position = global_position + Vector3(0, 0.6, 0)
	_pivot.rotation = Vector3(_camera_pitch, _camera_yaw, 0)


## Swap in a different character model, keeping which way it faces.
func set_model(new_model: BedrockModel) -> void:
	var facing := model.rotation.y if model else 0.0
	if model:
		model.queue_free()
	model = new_model
	model.rotation.y = facing
	add_child(model)


## Turn the mole to face a point (used when talking to someone).
func face(point: Vector3) -> void:
	var d := point - global_position
	model.rotation.y = atan2(-d.x, -d.z)
