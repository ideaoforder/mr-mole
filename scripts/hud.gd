class_name Hud
extends CanvasLayer
## On-screen stuff: coins, "press A" prompts, dialogue, toasts, and the hat shop.

const CREAM := Color(1.0, 0.97, 0.88)
const BROWN := Color(0.35, 0.24, 0.17)

var _coins := Label.new()
var _prompt := Label.new()
var _toast := Label.new()
var _dialog := PanelContainer.new()
var _dialog_name := Label.new()
var _dialog_text := Label.new()
var _shop := PanelContainer.new()
var _shop_title := Label.new()
var _shop_item := Label.new()
var _shop_info := Label.new()
var _shop_hint := Label.new()
var _fade := ColorRect.new()
var _toast_tween: Tween
var _type_tween: Tween


func _ready() -> void:
	var root := Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(root, 0, 0, 1, 1)
	add_child(root)

	_style(_coins, 34, Color(1, 0.85, 0.25), true)
	_place(_coins, 0, 0, 0, 0, 24, 16, 400, 70)
	root.add_child(_coins)

	_style(_prompt, 30, Color.WHITE, true)
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_place(_prompt, 0, 1, 1, 1, 0, -90, 0, -40)
	root.add_child(_prompt)

	_style(_toast, 36, Color.WHITE, true)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_place(_toast, 0, 0, 1, 0, 0, 70, 0, 130)
	_toast.modulate.a = 0.0
	root.add_child(_toast)

	# Dialogue box along the bottom.
	_dialog.add_theme_stylebox_override("panel", _panel_style())
	_place(_dialog, 0, 1, 1, 1, 120, -230, -120, -30)
	var box := VBoxContainer.new()
	_style(_dialog_name, 26, Color(0.55, 0.3, 0.6))
	_style(_dialog_text, 32, BROWN)
	_dialog_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dialog_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var hint := Label.new()
	_style(hint, 20, Color(0.55, 0.45, 0.35))
	hint.text = "A / Space: next"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	box.add_child(_dialog_name)
	box.add_child(_dialog_text)
	box.add_child(hint)
	_dialog.add_child(box)
	_dialog.visible = false
	root.add_child(_dialog)

	# Hat shop in the middle.
	_shop.add_theme_stylebox_override("panel", _panel_style())
	_place(_shop, 0.5, 0, 0.5, 0, -320, 60, 320, 330)
	var shop_box := VBoxContainer.new()
	shop_box.alignment = BoxContainer.ALIGNMENT_CENTER
	for l: Label in [_shop_title, _shop_item, _shop_info]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		shop_box.add_child(l)
	_style(_shop_title, 28, Color(0.55, 0.3, 0.6))
	_style(_shop_item, 44, BROWN)
	_style(_shop_info, 28, BROWN)
	_style(_shop_hint, 20, Color(0.55, 0.45, 0.35))
	_shop_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	shop_box.add_child(_shop_hint)
	_shop.add_child(shop_box)
	_shop.visible = false
	root.add_child(_shop)

	# Full-screen fade, used when tunnelling between molehills.
	_fade.color = Color(0.08, 0.05, 0.03, 0.0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(_fade, 0, 0, 1, 1)
	root.add_child(_fade)

	set_coins(GameState.coins)
	GameState.coins_changed.connect(set_coins)


func set_coins(total: int) -> void:
	_coins.text = "Coins: %d" % total


func set_prompt(text: String) -> void:
	_prompt.text = text


func toast(text: String) -> void:
	_toast.text = text
	if _toast_tween:
		_toast_tween.kill()
	_toast.modulate.a = 1.0
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.8)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.6)


func show_line(speaker: String, text: String) -> void:
	_dialog.visible = true
	_dialog_name.text = speaker
	_dialog_text.text = text
	_dialog_text.visible_ratio = 0.0
	if _type_tween:
		_type_tween.kill()
	_type_tween = create_tween()
	_type_tween.tween_property(_dialog_text, "visible_ratio", 1.0, text.length() * 0.025)


## True while the text is still typing out; calling it again finishes it.
func finish_typing() -> bool:
	if _type_tween and _type_tween.is_running():
		_type_tween.kill()
		_dialog_text.visible_ratio = 1.0
		return true
	return false


func hide_dialog() -> void:
	_dialog.visible = false


## A "pick one with left/right" panel, used by the hat shop and the tunnels.
func show_picker(title: String, item: String, info: String, hint: String) -> void:
	_shop.visible = true
	_shop_title.text = title
	_shop_item.text = "<  %s  >" % item
	_shop_info.text = info
	_shop_hint.text = hint


func hide_picker() -> void:
	_shop.visible = false


## Go dark instantly (arriving from a tunnel), then fade() back in.
func set_dark() -> void:
	_fade.color.a = 1.0


## Fade the screen to dark (1.0) or back (0.0). Await the result to wait for it.
func fade(to: float, duration := 0.3) -> Signal:
	var tween := create_tween()
	tween.tween_property(_fade, "color:a", to, duration)
	return tween.finished


func _style(label: Label, size: int, color: Color, outline := false) -> void:
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	if outline:
		label.add_theme_color_override("font_outline_color", Color(0.1, 0.07, 0.05))
		label.add_theme_constant_override("outline_size", 10)


func _panel_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = CREAM
	s.border_color = BROWN
	s.set_border_width_all(5)
	s.set_corner_radius_all(18)
	s.set_content_margin_all(22)
	return s


func _place(c: Control, al: float, at: float, ar: float, ab: float, ol := 0.0, ot := 0.0, o_r := 0.0, ob := 0.0) -> void:
	c.anchor_left = al
	c.anchor_top = at
	c.anchor_right = ar
	c.anchor_bottom = ab
	c.offset_left = ol
	c.offset_top = ot
	c.offset_right = o_r
	c.offset_bottom = ob
