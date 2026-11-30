extends Node
## Autoload "GameState": coins, hats, quest progress, and the save file.
## Also sets up the controls, so they live in code instead of project.godot.

signal coins_changed(total: int)

const SAVE_PATH := "user://save.json"
const STARTER_HAT := "miner_helmet"
const STARTER_CHARACTER := "mr_mole"
const STARTER_AREA := "meadow"

var coins := 0
var owned_hats: Array = [STARTER_HAT]
var equipped_hat := STARTER_HAT
## which folder in characters/ you play as
var character := STARTER_CHARACTER
## which areas/<id>.json you're in
var area := STARTER_AREA
## molehill to pop out of after tunnelling into another area (not saved)
var arrival := ""
## creature id -> "active" or "done" (missing means not started)
var quests := {}
## creature id -> how many quest items collected so far
var progress := {}
## pickup key -> true, for coins and quest items already picked up
var picked := {}
## creature id that's following you home ("" if nobody)
var following := ""
## creature id -> {area, at}: creatures who've moved house (like a found duckling)
var moved := {}


func _ready() -> void:
	_setup_controls()
	load_game()


func quest_state(id: String) -> String:
	return quests.get(id, "new")


func set_quest_state(id: String, state: String) -> void:
	quests[id] = state
	save_game()


func add_progress(id: String) -> int:
	progress[id] = int(progress.get(id, 0)) + 1
	save_game()
	return progress[id]


func get_progress(id: String) -> int:
	return int(progress.get(id, 0))


func add_coins(amount: int) -> void:
	coins += amount
	coins_changed.emit(coins)
	save_game()


func is_picked(key: String) -> bool:
	return picked.has(key)


func mark_picked(key: String) -> void:
	picked[key] = true
	save_game()


func buy_hat(id: String, price: int) -> bool:
	if coins < price:
		return false
	coins -= price
	owned_hats.append(id)
	coins_changed.emit(coins)
	save_game()
	return true


func equip_hat(id: String) -> void:
	equipped_hat = id
	save_game()


func set_following(id: String) -> void:
	following = id
	save_game()


func set_character(id: String) -> void:
	character = id
	save_game()


## Tunnel to another area: load it and pop out of the named molehill there.
func travel(to_area: String, molehill: String) -> void:
	area = to_area
	arrival = molehill
	save_game()
	get_tree().reload_current_scene.call_deferred()


func save_game() -> void:
	var data := {
		"coins": coins, "owned_hats": owned_hats, "equipped_hat": equipped_hat, "character": character, "area": area,
		"quests": quests, "progress": progress, "picked": picked,
		"following": following, "moved": moved,
	}
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data, "  "))


func load_game() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if typeof(data) != TYPE_DICTIONARY:
		return
	coins = int(data.get("coins", 0))
	owned_hats = data.get("owned_hats", [STARTER_HAT])
	equipped_hat = str(data.get("equipped_hat", STARTER_HAT))
	character = str(data.get("character", STARTER_CHARACTER))
	area = str(data.get("area", STARTER_AREA))
	quests = data.get("quests", {})
	progress = data.get("progress", {})
	picked = data.get("picked", {})
	following = str(data.get("following", ""))
	moved = data.get("moved", {})


## Wipe the save and start over (F9 in game).
func reset() -> void:
	DirAccess.remove_absolute(SAVE_PATH)
	coins = 0
	owned_hats = [STARTER_HAT]
	equipped_hat = STARTER_HAT
	character = STARTER_CHARACTER
	area = STARTER_AREA
	arrival = ""
	quests = {}
	progress = {}
	picked = {}
	following = ""
	moved = {}
	get_tree().reload_current_scene()


func _setup_controls() -> void:
	_bind("move_left", [KEY_A, KEY_LEFT], [JOY_BUTTON_DPAD_LEFT], JOY_AXIS_LEFT_X, -1.0)
	_bind("move_right", [KEY_D, KEY_RIGHT], [JOY_BUTTON_DPAD_RIGHT], JOY_AXIS_LEFT_X, 1.0)
	_bind("move_forward", [KEY_W, KEY_UP], [JOY_BUTTON_DPAD_UP], JOY_AXIS_LEFT_Y, -1.0)
	_bind("move_back", [KEY_S, KEY_DOWN], [JOY_BUTTON_DPAD_DOWN], JOY_AXIS_LEFT_Y, 1.0)
	_bind("camera_left", [KEY_Q], [JOY_BUTTON_LEFT_SHOULDER], JOY_AXIS_RIGHT_X, -1.0)
	_bind("camera_right", [KEY_E], [JOY_BUTTON_RIGHT_SHOULDER], JOY_AXIS_RIGHT_X, 1.0)
	# One friendly button: talk to whoever's nearby, otherwise jump.
	_bind("action", [KEY_SPACE, KEY_ENTER, KEY_J], [JOY_BUTTON_A])
	_bind("back", [KEY_ESCAPE, KEY_BACKSPACE, KEY_K], [JOY_BUTTON_B])
	_bind("menu", [KEY_TAB, KEY_P], [JOY_BUTTON_START])
	_bind("reset_save", [KEY_F9], [])


func _bind(action: String, keys: Array, buttons: Array, axis := -1, direction := 0.0) -> void:
	if InputMap.has_action(action):
		InputMap.erase_action(action)
	InputMap.add_action(action, 0.3)
	for k in keys:
		var e := InputEventKey.new()
		e.physical_keycode = k
		InputMap.action_add_event(action, e)
	for b in buttons:
		var e := InputEventJoypadButton.new()
		e.button_index = b
		InputMap.action_add_event(action, e)
	if axis >= 0:
		var e := InputEventJoypadMotion.new()
		e.axis = axis as JoyAxis
		e.axis_value = direction
		InputMap.action_add_event(action, e)
