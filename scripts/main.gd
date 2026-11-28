extends Node3D
## Builds the world from data files, then runs talking, quests and the hat shop.
##
## Folders the game reads at startup (add to them, no code changes needed):
##   creatures/<id>/  creature.json + model.geo.json + texture.png
##   hats/<id>/       hat.json + model.geo.json + texture.png
##   items/<id>/      model.geo.json + texture.png  (things quests ask for)
##   data/world.json  trees, coins, the pond, where everyone lives

const TALK_RANGE := 2.0
const DIG_RANGE := 1.5
const MENU_CHOICES := ["Keep playing", "Switch character", "Start over"]
const CONFIRM_CHOICES := ["No, keep my stuff", "Yes, start over"]

var player: Player
var hud: Hud
var creatures := {}  ## id -> Creature
var hats: Array[Dictionary] = []  ## sorted by price; index 0 is "no hat"
var characters: Array[Dictionary] = []  ## {id, name} for each folder in characters/
var world := {}
var molehills: Array[Dictionary] = []  ## {name, position}; dig into one, pop out of another

var _lines: Array = []
var _speaker: Creature
var _after_dialog := Callable()
var _shop_open := false
var _shop_index := 0
var _nearby: Creature
var _busy := false  ## mid-animation: ignore input
var _tunnel_open := false
var _tunnel_from := 0
var _tunnel_index := 0
var _menu := ""  ## "", "menu", "character" or "confirm"
var _menu_index := 0
var _materials := {}


func _ready() -> void:
	world = _read_json("res://data/world.json")
	_build_sky()
	_build_world()
	_load_hats()
	_load_characters()

	player = Player.new()
	player.name = "Player"
	player.setup(_character_model(GameState.character))
	player.position = _ground(world.get("player_start", [0, 0]))
	add_child(player)
	_wear(GameState.equipped_hat)

	_load_creatures()
	_spawn_coins()
	for id: String in creatures:
		if GameState.quest_state(id) == "active":
			_spawn_quest_items(id)

	hud = Hud.new()
	add_child(hud)
	var touch := TouchControls.new()
	touch.player = player
	add_child(touch)
	_refresh_markers()


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("reset_save"):
		GameState.reset()
		return
	if _busy:
		return
	if _menu != "":
		_menu_input()
		return
	if Input.is_action_just_pressed("menu") and not _shop_open and not _tunnel_open and _lines.is_empty():
		_open_menu()
		return
	if _shop_open:
		_shop_input()
	elif _tunnel_open:
		_tunnel_input()
	elif not _lines.is_empty():
		if Input.is_action_just_pressed("action"):
			_next_line()
	else:
		_nearby = _find_nearby()
		var hill := _find_molehill() if not _nearby else -1
		if _nearby:
			hud.set_prompt("A / Space: talk to %s" % _nearby.info.get("name", _nearby.id))
		elif hill >= 0:
			hud.set_prompt("A / Space: dig into the tunnels")
		else:
			hud.set_prompt("")
		if Input.is_action_just_pressed("action"):
			if _nearby:
				_talk_to(_nearby)
			elif hill >= 0:
				_dig_down(hill)
			else:
				player.jump_requested = true


# --- Talking & quests -------------------------------------------------------

func _talk_to(c: Creature) -> void:
	# Deliveries addressed to this creature come first.
	for giver_id: String in creatures:
		var gq: Dictionary = creatures[giver_id].info.get("quest", {})
		if gq.get("type") == "deliver" and gq.get("to") == c.id and GameState.quest_state(giver_id) == "active":
			_say(c, gq.get("delivered", ["Oh, a letter for me? Thank you!"]), _complete_quest.bind(giver_id))
			return

	var q: Dictionary = c.info.get("quest", {})
	if q.is_empty():
		_say(c, c.chatter(), _open_shop if c.info.get("shop", false) else Callable())
		return
	match GameState.quest_state(c.id):
		"new":
			_say(c, q.get("intro", ["Can you help me?"]), _start_quest.bind(c.id))
		"active":
			if q.get("type") == "collect" and GameState.get_progress(c.id) >= int(q.get("count", 1)):
				_say(c, q.get("done", ["You found them all! Thank you!"]), _complete_quest.bind(c.id))
			else:
				_say(c, q.get("waiting", ["Still looking?"]))
		_:
			_say(c, q.get("after", c.chatter()), _open_shop if c.info.get("shop", false) else Callable())


func _start_quest(id: String) -> void:
	var q: Dictionary = creatures[id].info.quest
	GameState.set_quest_state(id, "active")
	if q.get("type") == "collect":
		_spawn_quest_items(id)
		hud.toast("Find %d %s!" % [int(q.get("count", 1)), _plural(str(q.item), int(q.get("count", 1)))])
	elif q.get("type") == "deliver":
		var to: Creature = creatures.get(str(q.to))
		hud.toast("Got a %s for %s!" % [q.get("item", "letter"), to.info.get("name", q.to) if to else q.to])
	_refresh_markers()


func _complete_quest(id: String) -> void:
	var reward := int(creatures[id].info.quest.get("reward", 0))
	GameState.set_quest_state(id, "done")
	if reward > 0:
		GameState.add_coins(reward)
		hud.toast("+%d coins!" % reward)
	_refresh_markers()


func _spawn_quest_items(id: String) -> void:
	var q: Dictionary = creatures[id].info.quest
	if q.get("type") != "collect":
		return
	var spots: Array = q.get("spots", [])
	for i in mini(int(q.get("count", 1)), spots.size()):
		var key := "%s:%s:%d" % [q.item, id, i]
		if GameState.is_picked(key):
			continue
		var pickup := Pickup.new()
		pickup.setup(BedrockModel.from_folder("res://items/%s" % q.item), key, id)
		pickup.position = _ground(spots[i])
		pickup.collected.connect(_on_quest_item)
		add_child(pickup)


func _on_quest_item(p: Pickup) -> void:
	GameState.mark_picked(p.key)
	var q: Dictionary = creatures[p.kind].info.quest
	var count := GameState.add_progress(p.kind)
	var total := int(q.get("count", 1))
	var message := "%s %d / %d" % [str(q.item).capitalize(), count, total]
	if count >= total:
		message += "  - go tell %s!" % creatures[p.kind].info.get("name", p.kind)
	hud.toast(message)
	_refresh_markers()


func _refresh_markers() -> void:
	for id: String in creatures:
		var c: Creature = creatures[id]
		var q: Dictionary = c.info.get("quest", {})
		var mark := ""
		var state := GameState.quest_state(id)
		if not q.is_empty() and state == "new":
			mark = "!"
		elif state == "active" and q.get("type") == "collect" and GameState.get_progress(id) >= int(q.get("count", 1)):
			mark = "?"
		c.set_marker(mark)
	for id: String in creatures:
		var q: Dictionary = creatures[id].info.get("quest", {})
		if q.get("type") == "deliver" and GameState.quest_state(id) == "active" and creatures.has(str(q.to)):
			creatures[str(q.to)].set_marker("?")


# --- Dialogue ---------------------------------------------------------------

func _say(c: Creature, lines: Variant, after := Callable()) -> void:
	_lines = (lines if lines is Array else [str(lines)]).duplicate()
	if _lines.is_empty():
		_lines = ["..."]
	_speaker = c
	_after_dialog = after
	c.talking = true
	c.talk_target = player.global_position
	player.frozen = true
	player.face(c.global_position)
	hud.set_prompt("")
	_show_current_line()


func _show_current_line() -> void:
	var line := str(_lines[0]).replace("{player}", player_name())
	hud.show_line(str(_speaker.info.get("name", _speaker.id)), line)


## The name of whoever you're playing as; write {player} in dialogue to use it.
func player_name() -> String:
	for c in characters:
		if c["id"] == GameState.character:
			return str(c["name"])
	return "Mr. Mole"


func _next_line() -> void:
	if hud.finish_typing():
		return
	_lines.pop_front()
	if not _lines.is_empty():
		_show_current_line()
		return
	hud.hide_dialog()
	_speaker.talking = false
	player.frozen = false
	var after := _after_dialog
	_after_dialog = Callable()
	if after.is_valid():
		after.call()


# --- Hat shop ---------------------------------------------------------------

func _load_hats() -> void:
	hats.append({"id": "", "name": "No hat", "price": 0})
	for id in DirAccess.get_directories_at("res://hats"):
		var info := _read_json("res://hats/%s/hat.json" % id)
		info["id"] = id
		hats.append(info)
	hats.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.get("price", 0)) != int(b.get("price", 0)):
			return int(a.get("price", 0)) < int(b.get("price", 0))
		return str(a.get("name")) < str(b.get("name")))


func _wear(hat_id: String) -> void:
	if hat_id == "" or not DirAccess.dir_exists_absolute("res://hats/" + hat_id):
		player.model.wear(null)
	else:
		player.model.wear(BedrockModel.from_folder("res://hats/" + hat_id))


func _open_shop() -> void:
	_shop_open = true
	player.frozen = true
	_shop_index = maxi(0, hats.find_custom(func(h: Dictionary) -> bool: return h["id"] == GameState.equipped_hat))
	_show_shop_item()


func _shop_input() -> void:
	if Input.is_action_just_pressed("move_left"):
		_shop_index = posmod(_shop_index - 1, hats.size())
		_show_shop_item()
	elif Input.is_action_just_pressed("move_right"):
		_shop_index = posmod(_shop_index + 1, hats.size())
		_show_shop_item()
	elif Input.is_action_just_pressed("action"):
		var hat := hats[_shop_index]
		var id: String = hat["id"]
		var price := int(hat.get("price", 0))
		if id == "" or GameState.owned_hats.has(id) or price == 0:
			if id != "" and not GameState.owned_hats.has(id):
				GameState.owned_hats.append(id)
			GameState.equip_hat(id)
			hud.toast("Looking sharp!" if id != "" else "Hat off!")
			_close_shop()
		elif GameState.buy_hat(id, price):
			GameState.equip_hat(id)
			hud.toast("You bought the %s!" % hat["name"])
			_close_shop()
		else:
			hud.toast("You need %d more coins." % (price - GameState.coins))
	elif Input.is_action_just_pressed("back"):
		_close_shop()


func _show_shop_item() -> void:
	var hat := hats[_shop_index]
	var id: String = hat["id"]
	var owned := id == "" or GameState.owned_hats.has(id) or int(hat.get("price", 0)) == 0
	var status := "Wearing it!" if id == GameState.equipped_hat else ("You own this one" if owned else "%d coins" % int(hat["price"]))
	hud.show_picker("Hatty's Hats  -  you have %d coins" % GameState.coins, str(hat["name"]), status,
		"Left/Right: look   A: buy or wear   B: leave")
	_wear(id)  # try it on


func _close_shop() -> void:
	_shop_open = false
	player.frozen = false
	hud.hide_picker()
	_wear(GameState.equipped_hat)


# --- Digging ----------------------------------------------------------------
# Every molehill connects to every other one. Dig into one, pick where to go,
# and pop out over there.

func _find_molehill() -> int:
	for i in molehills.size():
		var p: Vector3 = molehills[i].position
		if Vector2(p.x - player.global_position.x, p.z - player.global_position.z).length() < DIG_RANGE:
			return i
	return -1


func _dig_down(from: int) -> void:
	_busy = true
	player.frozen = true
	hud.set_prompt("")
	player.face(molehills[from].position)
	_dirt_burst(molehills[from].position)
	var sink := create_tween()
	sink.tween_property(player.model, "position:y", -0.9, 0.45).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	await sink.finished
	_busy = false
	if molehills.size() < 2:
		_pop_up()
		return
	_tunnel_open = true
	_tunnel_from = from
	_tunnel_index = posmod(from + 1, molehills.size())
	_show_tunnel_choice()


func _tunnel_input() -> void:
	var step := 0
	if Input.is_action_just_pressed("move_left"):
		step = -1
	elif Input.is_action_just_pressed("move_right"):
		step = 1
	if step != 0:
		_tunnel_index = posmod(_tunnel_index + step, molehills.size())
		if _tunnel_index == _tunnel_from:
			_tunnel_index = posmod(_tunnel_index + step, molehills.size())
		_show_tunnel_choice()
	elif Input.is_action_just_pressed("action"):
		_travel_to(_tunnel_index)
	elif Input.is_action_just_pressed("back"):
		_tunnel_open = false
		hud.hide_picker()
		_pop_up()


func _show_tunnel_choice() -> void:
	hud.show_picker("Where should %s dig to?" % player_name(), str(molehills[_tunnel_index].name), "",
		"Left/Right: choose   A: dig there   B: stay here")


func _travel_to(index: int) -> void:
	_tunnel_open = false
	_busy = true
	hud.hide_picker()
	await hud.fade(1.0, 0.35)
	var exit_point: Vector3 = molehills[index]["position"]
	player.global_position = exit_point + Vector3(0, 0.6, 0)
	player.velocity = Vector3.ZERO
	await get_tree().create_timer(0.25).timeout
	await hud.fade(0.0, 0.35)
	_pop_up()


func _pop_up() -> void:
	_busy = true
	_dirt_burst(player.global_position)
	var rise := create_tween()
	rise.tween_property(player.model, "position:y", 0.0, 0.45).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	await rise.finished
	player.frozen = false
	_busy = false


func _dirt_burst(at: Vector3) -> void:
	var p := CPUParticles3D.new()
	var clod := BoxMesh.new()
	clod.size = Vector3.ONE * 0.09
	p.mesh = clod
	p.material_override = _material(Color(0.42, 0.3, 0.2))
	p.amount = 28
	p.lifetime = 0.9
	p.one_shot = true
	p.explosiveness = 0.95
	p.direction = Vector3.UP
	p.spread = 45.0
	p.initial_velocity_min = 2.5
	p.initial_velocity_max = 4.5
	p.gravity = Vector3(0, -12, 0)
	p.position = Vector3(at.x, 0.45, at.z)
	add_child(p)
	p.emitting = true
	get_tree().create_timer(1.5).timeout.connect(p.queue_free)


# --- Menu -------------------------------------------------------------------

func _open_menu() -> void:
	_menu = "menu"
	_menu_index = 0
	player.frozen = true
	hud.set_prompt("")
	_show_menu()


func _menu_input() -> void:
	var count: int = {"menu": MENU_CHOICES.size(), "confirm": CONFIRM_CHOICES.size(), "character": characters.size()}[_menu]
	var step := 0
	if Input.is_action_just_pressed("move_left"):
		step = -1
	elif Input.is_action_just_pressed("move_right"):
		step = 1
	if step != 0:
		_menu_index = posmod(_menu_index + step, count)
		if _menu == "character":
			player.set_model(_character_model(characters[_menu_index]["id"]))  # try them out
		_show_menu()
	elif Input.is_action_just_pressed("back") or Input.is_action_just_pressed("menu"):
		if _menu == "character":
			player.set_model(_character_model(GameState.character))
		_close_menu()
	elif Input.is_action_just_pressed("action"):
		match [_menu, _menu_index]:
			["menu", 1]:
				_menu = "character"
				_menu_index = maxi(0, characters.find_custom(func(c: Dictionary) -> bool: return c["id"] == GameState.character))
				_show_menu()
			["menu", 2]:
				_menu = "confirm"
				_menu_index = 0  # default to "no", so a stray button press is safe
				_show_menu()
			["confirm", 1]:
				GameState.reset()
			_:
				if _menu == "character":
					GameState.set_character(characters[_menu_index]["id"])
					hud.toast("You're playing as %s!" % player_name())
				_close_menu()


func _show_menu() -> void:
	if _menu == "menu":
		hud.show_picker("Menu", MENU_CHOICES[_menu_index], "",
			"Left/Right: choose   A: pick   B: back")
	elif _menu == "character":
		hud.show_picker("Who do you want to be?", str(characters[_menu_index]["name"]), "",
			"Left/Right: choose   A: play as them   B: back")
	else:
		hud.show_picker("Start over?", CONFIRM_CHOICES[_menu_index],
			"This erases your coins, hats and quests.", "Left/Right: choose   A: pick   B: back")


func _close_menu() -> void:
	_menu = ""
	hud.hide_picker()
	player.frozen = false

# --- Characters -------------------------------------------------------------

func _load_characters() -> void:
	for id in DirAccess.get_directories_at("res://characters"):
		var info := _read_json("res://characters/%s/character.json" % id)
		characters.append({"id": id, "name": info.get("name", id.capitalize())})
	characters.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["id"] < b["id"])
	if not characters.any(func(c: Dictionary) -> bool: return c["id"] == GameState.character):
		GameState.character = GameState.STARTER_CHARACTER


## Builds a character's model, wearing whatever hat you have on.
func _character_model(id: String) -> BedrockModel:
	var m := BedrockModel.from_folder("res://characters/" + id)
	var hat := GameState.equipped_hat
	if hat != "" and DirAccess.dir_exists_absolute("res://hats/" + hat):
		m.wear(BedrockModel.from_folder("res://hats/" + hat))
	return m

# --- Loading creatures ------------------------------------------------------

func _load_creatures() -> void:
	var size := float(world.get("size", 40))
	for id in DirAccess.get_directories_at("res://creatures"):
		var folder := "res://creatures/" + id
		var info := _read_json(folder + "/creature.json")
		if info.is_empty():
			info = {"name": id.capitalize(), "behavior": "wander", "wander_radius": 5}
		var spawn: Array = info.get("spawn", [])
		if spawn.size() < 2:
			# No spot picked yet: choose one from the name, so it's the same every time.
			var rng := RandomNumberGenerator.new()
			rng.seed = hash(id)
			var half := size * 0.4
			spawn = [rng.randf_range(-half, half), rng.randf_range(-half, half)]
		var c := Creature.new()
		var home := _ground(spawn)
		home.y += float(info.get("height", 0.0))
		c.setup(folder, id, info, home)
		add_child(c)
		creatures[id] = c


func _spawn_coins() -> void:
	var coins: Array = world.get("coins", [])
	for i in coins.size():
		var key := "coin:%d" % i
		if GameState.is_picked(key):
			continue
		var pickup := Pickup.new()
		pickup.setup(BedrockModel.from_folder("res://items/coin"), key, "coin", 1.2)
		pickup.position = _ground(coins[i])
		pickup.collected.connect(func(p: Pickup) -> void:
			GameState.mark_picked(p.key)
			GameState.add_coins(1)
			hud.toast("+1 coin"))
		add_child(pickup)


func _find_nearby() -> Creature:
	var best: Creature = null
	var best_d := TALK_RANGE
	for c: Creature in creatures.values():
		var d := Vector2(c.global_position.x - player.global_position.x, c.global_position.z - player.global_position.z).length()
		if d < best_d:
			best_d = d
			best = c
	return best


# --- Building the world -----------------------------------------------------

func _build_sky() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.58, 0.95)
	sky_mat.sky_horizon_color = Color(0.78, 0.9, 1.0)
	sky_mat.ground_horizon_color = Color(0.78, 0.9, 1.0)
	sky_mat.ground_bottom_color = Color(0.35, 0.55, 0.3)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.8, 0.9)
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -30, 0)
	sun.light_energy = 0.9
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 40.0
	add_child(sun)


func _build_world() -> void:
	var size := float(world.get("size", 40))
	var half := size / 2.0

	# Grass, with a tiny pixel texture so it feels blocky like the characters.
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for y in 16:
		for x in 16:
			img.set_pixel(x, y, Color(0.36, 0.66, 0.3).darkened(rng.randf_range(0.0, 0.12)))
	var grass := StandardMaterial3D.new()
	grass.albedo_texture = ImageTexture.create_from_image(img)
	grass.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	grass.uv1_scale = Vector3(size, size, 1)
	grass.roughness = 1.0
	var plane := PlaneMesh.new()
	plane.size = Vector2(size, size)
	var ground := MeshInstance3D.new()
	ground.mesh = plane
	ground.material_override = grass
	add_child(ground)
	_add_collider(Vector3(0, -1, 0), Vector3(size, 2, size))

	# A hedge all the way around so nobody wanders off the edge of the world.
	var hedge := Color(0.18, 0.42, 0.2)
	for side in [-1.0, 1.0]:
		_block(Vector3(0, 0.6, side * (half + 0.5)), Vector3(size + 2, 1.2, 1), hedge, true)
		_block(Vector3(side * (half + 0.5), 0.6, 0), Vector3(1, 1.2, size), hedge, true)

	var pond: Dictionary = world.get("pond", {})
	if not pond.is_empty():
		var p := _ground(pond["center"])
		var ps: Array = pond["size"]
		_block(p + Vector3(0, 0.02, 0), Vector3(float(ps[0]) + 0.6, 0.04, float(ps[1]) + 0.6), Color(0.5, 0.45, 0.35), false)
		_block(p + Vector3(0, 0.03, 0), Vector3(float(ps[0]), 0.05, float(ps[1])), Color(0.3, 0.6, 0.9), false)
		_block(p + Vector3(0, 0.07, 0), Vector3(1.4, 0.04, 1.4), Color(0.3, 0.6, 0.25), false)  # lily pad

	for t: Array in world.get("trees", []):
		var pos := _ground(t)
		var tall := 1.6 + fmod(absf(pos.x * 7.3 + pos.z * 3.1), 1.2)
		_block(pos + Vector3(0, tall / 2, 0), Vector3(0.5, tall, 0.5), Color(0.45, 0.3, 0.18), true)
		_block(pos + Vector3(0, tall + 0.6, 0), Vector3(2.2, 1.4, 2.2), Color(0.25, 0.55, 0.25), false)
		_block(pos + Vector3(0, tall + 1.5, 0), Vector3(1.3, 0.6, 1.3), Color(0.3, 0.62, 0.28), false)

	for s: Array in world.get("stumps", []):
		_block(_ground(s) + Vector3(0, 0.3, 0), Vector3(0.9, 0.6, 0.9), Color(0.5, 0.35, 0.2), true)

	for m: Variant in world.get("molehills", []):
		var hill := {"name": "Molehill %d" % (molehills.size() + 1), "position": Vector3.ZERO}
		if m is Dictionary:
			hill.name = str(m.get("name", hill.name))
			hill.position = _ground(m.get("at", [0, 0]))
		else:
			hill.position = _ground(m)
		molehills.append(hill)
		var pos: Vector3 = hill.position
		_block(pos + Vector3(0, 0.12, 0), Vector3(1.4, 0.24, 1.4), Color(0.42, 0.3, 0.2), true)
		_block(pos + Vector3(0, 0.3, 0), Vector3(0.9, 0.16, 0.9), Color(0.46, 0.33, 0.22), true)
		_block(pos + Vector3(0, 0.385, 0), Vector3(0.45, 0.02, 0.45), Color(0.08, 0.05, 0.03), false)

	var stall: Dictionary = world.get("stall", {})
	if not stall.is_empty():
		var pos := _ground(stall["position"])
		_block(pos + Vector3(0, 0.45, 0), Vector3(2.4, 0.9, 0.8), Color(0.7, 0.5, 0.3), true)
		for x in [-1.1, 1.1]:
			_block(pos + Vector3(x, 1.1, 0.25), Vector3(0.15, 2.2, 0.15), Color(0.6, 0.42, 0.25), true)
		for i in 6:
			var col := Color(0.85, 0.3, 0.45) if i % 2 == 0 else Color(1, 0.95, 0.9)
			_block(pos + Vector3(-1.25 + i * 0.5, 2.25, 0.1), Vector3(0.5, 0.12, 1.4), col, false)

	rng.seed = 42
	var flower_colors := [Color(1, 0.85, 0.2), Color(1, 0.5, 0.7), Color(0.7, 0.6, 1), Color(1, 1, 1)]
	for i in int(world.get("flowers", 0)):
		var pos := Vector3(rng.randf_range(-half + 1, half - 1), 0, rng.randf_range(-half + 1, half - 1))
		_block(pos + Vector3(0, 0.1, 0), Vector3(0.05, 0.2, 0.05), Color(0.2, 0.5, 0.2), false)
		_block(pos + Vector3(0, 0.22, 0), Vector3(0.16, 0.08, 0.16), flower_colors[i % flower_colors.size()], false)


func _block(center: Vector3, size: Vector3, color: Color, solid: bool) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _material(color)
	mi.position = center
	add_child(mi)
	if solid:
		_add_collider(center, size)


func _add_collider(center: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = center
	add_child(body)


func _material(color: Color) -> StandardMaterial3D:
	if not _materials.has(color):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 1.0
		_materials[color] = m
	return _materials[color]


func _ground(xz: Array) -> Vector3:
	return Vector3(float(xz[0]), 0, float(xz[1]))


func _plural(word: String, n: int) -> String:
	return word if n == 1 else word + "s"


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		push_error("Couldn't read %s - check for a missing comma or bracket." % path)
		return {}
	return data
