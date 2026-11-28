class_name TouchControls
extends CanvasLayer
## On-screen controls for playing on an iPad without a controller. Hidden until
## the screen is touched, so they stay out of the way with a controller or keyboard.
##
##   Left half:  a thumbstick that appears wherever your thumb lands.
##   Right side: A and B buttons; drag anywhere else on the right to turn the camera.
##
## They work by pressing the same input actions the keyboard and controller use.

const STICK_RADIUS := 90.0
const DEADZONE := 0.25
const BUTTON_RADIUS := 62.0

var player: Player

var _stick_touch := -1
var _stick_base := Vector2.ZERO
var _stick_knob := Vector2.ZERO
var _camera_touch := -1
var _button_touches := {}  ## touch index -> action name
var _canvas := Control.new()


func _ready() -> void:
	layer = 5
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.anchor_right = 1.0
	_canvas.anchor_bottom = 1.0
	_canvas.draw.connect(_draw_controls)
	_canvas.visible = false
	add_child(_canvas)


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		_canvas.visible = true
		if touch.pressed:
			_touch_down(touch.index, touch.position)
		else:
			_touch_up(touch.index)
		_canvas.queue_redraw()
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _stick_touch:
			_stick_knob = drag.position
			_update_stick()
		elif drag.index == _camera_touch and player:
			player.turn_camera(drag.relative)
		_canvas.queue_redraw()
		get_viewport().set_input_as_handled()


func _touch_down(index: int, pos: Vector2) -> void:
	var size := _canvas.size
	var buttons := _buttons(size)
	for action: String in buttons:
		var reach := 50.0 if action == "menu" else BUTTON_RADIUS * 1.3
		if pos.distance_to(buttons[action]) < reach:
			_button_touches[index] = action
			Input.action_press(action)
			return
	if pos.x < size.x * 0.45 and _stick_touch == -1:
		_stick_touch = index
		_stick_base = pos
		_stick_knob = pos
	elif _camera_touch == -1:
		_camera_touch = index


func _touch_up(index: int) -> void:
	if _button_touches.has(index):
		Input.action_release(_button_touches[index])
		_button_touches.erase(index)
	elif index == _stick_touch:
		_stick_touch = -1
		_stick_knob = _stick_base
		_update_stick()
	elif index == _camera_touch:
		_camera_touch = -1


func _update_stick() -> void:
	var v := (_stick_knob - _stick_base) / STICK_RADIUS
	if v.length() > 1.0:
		v = v.normalized()
		_stick_knob = _stick_base + v * STICK_RADIUS
	_set_axis("move_left", "move_right", v.x)
	_set_axis("move_forward", "move_back", v.y)


func _set_axis(negative: String, positive: String, value: float) -> void:
	for pair: Array in [[negative, -value], [positive, value]]:
		if pair[1] > DEADZONE:
			Input.action_press(pair[0], minf(1.0, pair[1]))
		else:
			Input.action_release(pair[0])


func _buttons(size: Vector2) -> Dictionary:
	return {
		"action": Vector2(size.x - 110, size.y - 120),
		"back": Vector2(size.x - 250, size.y - 70),
		"menu": Vector2(size.x - 60, 60),
	}


func _draw_controls() -> void:
	var size := _canvas.size
	var b := _buttons(size)
	_draw_button(b["action"], "A", Color(0.3, 0.75, 0.35), _button_touches.values().has("action"))
	_draw_button(b["back"], "B", Color(0.85, 0.35, 0.35), _button_touches.values().has("back"))
	# Menu button: three lines in a small circle, top right.
	var m: Vector2 = b["menu"]
	_canvas.draw_circle(m, 34, Color(0, 0, 0, 0.35))
	for dy in [-10, 0, 10]:
		_canvas.draw_line(m + Vector2(-14, dy), m + Vector2(14, dy), Color.WHITE, 4.0)
	if _stick_touch != -1:
		_canvas.draw_circle(_stick_base, STICK_RADIUS, Color(1, 1, 1, 0.18))
		_canvas.draw_arc(_stick_base, STICK_RADIUS, 0, TAU, 48, Color(1, 1, 1, 0.5), 4.0)
		_canvas.draw_circle(_stick_knob, 42, Color(1, 1, 1, 0.6))
	else:
		var hint := Vector2(170, size.y - 170)
		_canvas.draw_arc(hint, STICK_RADIUS * 0.8, 0, TAU, 48, Color(1, 1, 1, 0.25), 4.0)


func _draw_button(center: Vector2, label: String, color: Color, pressed: bool) -> void:
	_canvas.draw_circle(center, BUTTON_RADIUS, Color(color, 0.85 if pressed else 0.55))
	_canvas.draw_arc(center, BUTTON_RADIUS, 0, TAU, 48, Color(1, 1, 1, 0.7), 4.0)
	var font := ThemeDB.fallback_font
	var font_size := 48
	var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
	_canvas.draw_string(font, center + Vector2(-text_size.x / 2, text_size.y / 3), label,
		HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.WHITE)
