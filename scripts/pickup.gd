class_name Pickup
extends Area3D
## Something shiny Mr. Mole collects by walking into it (coins, acorns, ...).

signal collected(pickup: Pickup)

var key: String
var kind: String
var model: Node3D
var _t := randf() * TAU


func setup(item_model: Node3D, pickup_key: String, pickup_kind: String, size := 1.5) -> void:
	key = pickup_key
	kind = pickup_kind
	model = item_model
	model.scale = Vector3.ONE * size
	add_child(model)
	collision_layer = 0
	collision_mask = 2  # the player
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.55
	shape.shape = sphere
	shape.position.y = 0.4
	add_child(shape)
	body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	_t += delta
	model.rotation.y += delta * 2.0
	model.position.y = 0.2 + sin(_t * 2.5) * 0.08


func _on_body_entered(body: Node3D) -> void:
	if body is Player:
		set_deferred("monitoring", false)
		collected.emit(self)
		var tween := create_tween()
		tween.tween_property(model, "scale", Vector3.ZERO, 0.2)
		tween.tween_callback(queue_free)
