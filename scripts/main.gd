extends Node3D
## Builds the world from data files, then runs talking, quests and the hat shop.
##
## Folders the game reads at startup (add to them, no code changes needed):
##   areas/<id>.json  each kingdom: its look, trees, props, coins, molehills
##   creatures/<id>/  creature.json + model.geo.json + texture.png
##   characters/<id>/ character.json + model.geo.json + texture.png
##   hats/<id>/       hat.json + model.geo.json + texture.png
##   items/<id>/      model.geo.json + texture.png  (things quests ask for)

const TALK_RANGE := 2.0
const DIG_RANGE := 1.5
const MENU_CHOICES := ["Keep playing", "Switch character", "Start over"]
const CONFIRM_CHOICES := ["No, keep my stuff", "Yes, start over"]

var player: Player
var hud: Hud
var creatures := {}  ## id -> Creature, for the ones living in this area
var book := QuestBook.new()  ## every creature.json, and the rules for their quests
var dig_spots: Array[Node3D] = []  ## X marks in this area
var fix_sites := {}  ## quest id -> {node, position, marker} for broken things in this area
var hats: Array[Dictionary] = []  ## sorted by price; index 0 is "no hat"
var characters: Array[Dictionary] = []  ## {id, name} for each folder in characters/
var world: WorldBuilder
var area := {}  ## this area's areas/<id>.json
## Every molehill in every area, this area's first: {area, area_name, name, position}.
## Dig into one, pop out of another - even in a different kingdom.
var tunnels: Array[Dictionary] = []
var airship: Airship  ## only in areas that have one

var _lines: Array = []
var _speaker: Creature
var _after_dialog := Callable()
var _shop_open := false
var _shop_index := 0
var _shop_list: Array = []  ## hats on offer right now
var _nearby: Creature
var _busy := false  ## mid-animation: ignore input
var _tunnel_open := false
var _tunnel_from := 0
var _tunnel_index := 0
var _menu := ""  ## "", "menu", "character" or "confirm"
var _menu_index := 0


func _ready() -> void:
	var test_spot := _apply_test_url()
	if not FileAccess.file_exists("res://areas/%s.json" % GameState.area):
		GameState.area = GameState.STARTER_AREA
	area = _read_json("res://areas/%s.json" % GameState.area)
	world = WorldBuilder.new()
	world.name = "World"
	add_child(world)
	world.build(area)
	_load_tunnels()
	_load_hats()
	_load_characters()

	player = Player.new()
	player.name = "Player"
	player.setup(_character_model(GameState.character))
	player.position = _ground(test_spot if not test_spot.is_empty() else area.get("player_start", [0, 0]))
	add_child(player)
	_wear(GameState.equipped_hat)
	player.set_underwater(bool(world.theme.underwater))
	_build_airship()

	_load_creatures()
	_spawn_coins()
	_build_fix_sites()
	for q_id in book.active_ids():
		match book.type_of(q_id):
			"collect", "fix":
				_spawn_quest_items(q_id)
			"dig":
				_spawn_dig_spots(q_id)

	hud = Hud.new()
	add_child(hud)
	var touch := TouchControls.new()
	touch.player = player
	add_child(touch)
	_refresh_markers()
	if GameState.arrival != "":
		_arrive.call_deferred(GameState.arrival)
	GameState.arrival = ""


func _process(_delta: float) -> void:
	world.follow(player.global_position)
	player.camera_distance = 8.0 if airship and airship.is_on_board(player.global_position) else 4.5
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
		var can_climb_down := airship != null and not airship.flying and airship.is_on_board(player.global_position)
		var treasure := _find_dig_spot() if not _nearby else null
		var to_fix := _find_fix_site()  # beats talking: someone often stands right by the broken thing
		if to_fix != "":
			hud.set_prompt("A / Space: fix the %s" % book.quest(to_fix).get("site", {}).get("build", "thing"))
		elif _nearby:
			hud.set_prompt("A / Space: talk to %s" % _nearby.info.get("name", _nearby.id))
		elif treasure:
			hud.set_prompt("A / Space: dig here!")
		elif can_climb_down:
			hud.set_prompt("A / Space: climb down the ladder")
		elif hill >= 0:
			hud.set_prompt("A / Space: dig into the tunnels")
		else:
			hud.set_prompt("")
		if Input.is_action_just_pressed("action"):
			if to_fix != "":
				_fix(to_fix)
			elif _nearby:
				_talk_to(_nearby)
			elif treasure:
				_dig_treasure(treasure)
			elif can_climb_down:
				_climb_down()
			elif hill >= 0:
				_dig_down(hill)
			else:
				player.jump_requested = true


# --- Talking & quests -------------------------------------------------------
# The rules live in QuestBook (scripts/quest_book.gd); this part makes them
# happen in the world: what creatures say, items to pick up, X marks to dig,
# broken things to fix, and friends who follow you home.

func _talk_to(c: Creature) -> void:
	# Someone else's quest that ends with this creature comes first.
	for q_id in book.active_ids():
		var q := book.quest(q_id)
		if book.type_of(q_id) == "deliver" and q.get("to") == c.id:
			_say(c, q.get("delivered", ["Oh, is that for me? Thank you!"]), _complete_quest.bind(q_id))
			return
		if book.type_of(q_id) == "find" and q.get("target") == c.id and GameState.following != c.id:
			_say(c, q.get("found", ["You found me! I'll follow you."]), _start_following.bind(c.id))
			return

	var current := book.current(c.id)
	if current == "":
		var last := book.last_done(c.id)
		_say(c, book.quest(last).get("after", c.chatter()) if last != "" else c.chatter(), _after_chat(c))
		return
	var cq := book.quest(current)
	if GameState.quest_state(current) == "new":
		_say(c, cq.get("intro", ["Can you help me?"]), _start_quest.bind(current))
	elif book.is_ready(current):
		_say(c, cq.get("done", ["You did it! Thank you!"]), _complete_quest.bind(current))
	else:
		_say(c, cq.get("waiting", ["How's it going?"]))


## What happens after chatting: Hatty opens her shop, the captain offers a ride...
func _after_chat(c: Creature) -> Callable:
	if c.info.get("shop", false):
		return _open_shop
	if c.info.get("airship", false) and airship:
		return _board_airship
	return Callable()


func _start_quest(q_id: String) -> void:
	var q := book.quest(q_id)
	var count := book.count_of(q_id)
	GameState.set_quest_state(q_id, "active")
	match book.type_of(q_id):
		"collect", "fix":
			_spawn_quest_items(q_id)
			hud.toast("Find %d %s!" % [count, _plural(str(q.get("item", "thing")), count)])
		"dig":
			_spawn_dig_spots(q_id)
			hud.toast("Dig up %d %s! Look for the X marks." % [count, _plural(str(q.get("item", "treasure")), count)])
		"deliver":
			hud.toast("Got a %s for %s!" % [q.get("item", "letter"), _name_of(str(q.get("to")))])
		"find":
			hud.toast("Find %s!" % _name_of(str(q.get("target"))))
	_refresh_markers()


func _complete_quest(q_id: String) -> void:
	var q := book.quest(q_id)
	GameState.set_quest_state(q_id, "done")
	var reward := int(q.get("reward", 0))
	if reward > 0:
		GameState.add_coins(reward)
		hud.toast("+%d coins!" % reward)
	if book.type_of(q_id) == "find":
		_settle_follower(q_id)
	var hat := str(q.get("reward_hat", ""))
	if hat != "" and not GameState.owned_hats.has(hat):
		GameState.owned_hats.append(hat)
		GameState.equip_hat(hat)
		_wear(hat)
		if reward > 0:
			await get_tree().create_timer(2.2).timeout
		hud.toast("You got the %s! There's only one in the world." % _hat_name(hat))
	_refresh_markers()


func _spawn_quest_items(q_id: String) -> void:
	var q := book.quest(q_id)
	var spots: Array = q.get("spots", [])
	for i in mini(book.count_of(q_id), spots.size()):
		var key := "%s:%s:%d" % [q.get("item"), q_id, i]
		var where := book.spot(q_id, spots[i])
		if GameState.is_picked(key) or where[0] != GameState.area:
			continue
		var pickup := Pickup.new()
		pickup.setup(BedrockModel.from_folder("res://items/%s" % q.get("item")), key, q_id)
		pickup.position = _ground(where[1])
		pickup.collected.connect(_on_quest_item)
		add_child(pickup)


func _on_quest_item(p: Pickup) -> void:
	GameState.mark_picked(p.key)
	var q_id := p.kind
	var q := book.quest(q_id)
	var count := GameState.add_progress(q_id)
	var total := book.count_of(q_id)
	var message := "%s %d / %d" % [str(q.get("item")).capitalize(), count, total]
	if count >= total:
		if book.type_of(q_id) == "fix":
			message += "  - now go fix the %s!" % q.get("site", {}).get("build", "thing")
		else:
			message += "  - go tell %s!" % _name_of(book.giver(q_id))
	hud.toast(message)
	_refresh_markers()


func _refresh_markers() -> void:
	for id: String in creatures:
		var current := book.current(id)
		var mark := ""
		if current != "" and GameState.quest_state(current) == "new":
			mark = "!"
		elif current != "" and book.is_ready(current):
			mark = "?"
		creatures[id].set_marker(mark)
	for q_id in book.active_ids():
		var q := book.quest(q_id)
		var target := str(q.get("to", q.get("target", "")))
		if creatures.has(target) and (book.type_of(q_id) == "deliver" or (book.type_of(q_id) == "find" and GameState.following != target)):
			creatures[target].set_marker("?")
	for q_id: String in fix_sites:
		var ready := GameState.quest_state(q_id) == "active" and GameState.get_progress(q_id) >= book.count_of(q_id) \
			and not GameState.is_picked("fixed:" + q_id)
		(fix_sites[q_id]["marker"] as Label3D).text = "?" if ready else ""


# --- Find: friends who follow you home -----------------------------------------

func _start_following(id: String) -> void:
	GameState.set_following(id)
	creatures[id].leader = player
	hud.toast("%s is following you!" % _name_of(id))
	_refresh_markers()


## The lost friend moves in next to whoever was looking for them.
func _settle_follower(q_id: String) -> void:
	var target := str(book.quest(q_id).get("target"))
	var home_of: String = book.giver(q_id)
	var spawn: Array = book.infos.get(home_of, {}).get("spawn", [0, 0])
	GameState.moved[target] = {"area": book.area_of(home_of), "at": [float(spawn[0]) + 1.4, float(spawn[1]) + 0.8]}
	GameState.set_following("")
	if creatures.has(target):
		var c: Creature = creatures[target]
		c.leader = null
		c.set_home(_ground(GameState.moved[target]["at"]))


# --- Dig: treasure under X marks ------------------------------------------------

func _spawn_dig_spots(q_id: String) -> void:
	var spots: Array = book.quest(q_id).get("spots", [])
	for i in mini(book.count_of(q_id), spots.size()):
		var key := "dug:%s:%d" % [q_id, i]
		var where := book.spot(q_id, spots[i])
		if GameState.is_picked(key) or where[0] != GameState.area:
			continue
		var mark := Node3D.new()
		mark.position = _ground(where[1])
		mark.set_meta("key", key)
		mark.set_meta("quest", q_id)
		for turn in [45.0, -45.0]:
			var bar := MeshInstance3D.new()
			var mesh := BoxMesh.new()
			mesh.size = Vector3(1.1, 0.03, 0.22)
			bar.mesh = mesh
			bar.material_override = world.material(Color(0.55, 0.12, 0.1))
			bar.rotation_degrees.y = turn
			bar.position.y = 0.02
			mark.add_child(bar)
		add_child(mark)
		dig_spots.append(mark)


func _find_dig_spot() -> Node3D:
	for mark in dig_spots:
		if not is_instance_valid(mark):
			continue
		if Vector2(mark.position.x - player.global_position.x, mark.position.z - player.global_position.z).length() < 1.2:
			return mark
	return null


func _dig_treasure(mark: Node3D) -> void:
	_busy = true
	player.frozen = true
	hud.set_prompt("")
	var q_id: String = mark.get_meta("quest")
	var q := book.quest(q_id)
	dig_spots.erase(mark)
	_dirt_burst(mark.position)
	var sink := create_tween()
	sink.tween_property(player.model, "position:y", -0.5, 0.3)
	sink.tween_property(player.model, "position:y", 0.0, 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	await sink.finished
	# The treasure pops up out of the hole, then you pocket it.
	var found := BedrockModel.from_folder("res://items/%s" % q.get("item"))
	found.position = mark.position
	found.scale = Vector3.ONE * 1.5
	add_child(found)
	mark.queue_free()
	var pop := create_tween()
	pop.tween_property(found, "position:y", 1.6, 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	pop.parallel().tween_property(found, "rotation:y", TAU, 0.5)
	pop.tween_interval(0.4)
	pop.tween_property(found, "scale", Vector3.ZERO, 0.2)
	pop.tween_callback(found.queue_free)
	GameState.mark_picked(str(mark.get_meta("key")))
	var count := GameState.add_progress(q_id)
	var total := book.count_of(q_id)
	var message := "Found a %s! %d / %d" % [q.get("item"), count, total]
	if count >= total:
		message += "  - go tell %s!" % _name_of(book.giver(q_id))
	hud.toast(message)
	player.frozen = false
	_busy = false
	_refresh_markers()


# --- Fix: build something back up ------------------------------------------------

func _build_fix_sites() -> void:
	for q_id in book.all_ids():
		if book.type_of(q_id) != "fix":
			continue
		var site: Dictionary = book.quest(q_id).get("site", {})
		var where := book.spot(q_id, site)
		if where[0] != GameState.area:
			continue
		var fixed := GameState.is_picked("fixed:" + q_id) or GameState.quest_state(q_id) == "done"
		var pos := _ground(where[1])
		var thing := world.structure(str(site.get("build", "bridge")), pos, float(site.get("facing", 0)), fixed)
		var marker := Label3D.new()
		marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		marker.font_size = 110
		marker.pixel_size = 0.004
		marker.outline_size = 14
		marker.modulate = Color(1, 0.85, 0.2)
		marker.no_depth_test = true
		marker.position = pos + Vector3(0, 2.0, 0)
		add_child(marker)
		fix_sites[q_id] = {"node": thing, "position": pos, "marker": marker}


func _find_fix_site() -> String:
	for q_id: String in fix_sites:
		var p: Vector3 = fix_sites[q_id]["position"]
		var close := Vector2(p.x - player.global_position.x, p.z - player.global_position.z).length() < 4.5
		if close and GameState.quest_state(q_id) == "active" and GameState.get_progress(q_id) >= book.count_of(q_id) \
				and not GameState.is_picked("fixed:" + q_id):
			return q_id
	return ""


func _fix(q_id: String) -> void:
	_busy = true
	player.frozen = true
	hud.set_prompt("")
	var site: Dictionary = fix_sites[q_id]
	var pos: Vector3 = site["position"]
	player.face(pos)
	for i in 3:
		_dirt_burst(pos + Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)))
		await get_tree().create_timer(0.3).timeout
	(site["node"] as Node3D).queue_free()
	var q := book.quest(q_id)
	var build := str(q.get("site", {}).get("build", "bridge"))
	site["node"] = world.structure(build, pos, float(q.get("site", {}).get("facing", 0)), true)
	GameState.mark_picked("fixed:" + q_id)
	hud.toast("You fixed the %s! Go tell %s." % [build, _name_of(book.giver(q_id))])
	player.frozen = false
	_busy = false
	_refresh_markers()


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


func _name_of(id: String) -> String:
	return str(book.infos.get(id, {}).get("name", id.capitalize()))


func _hat_name(id: String) -> String:
	for h in hats:
		if h["id"] == id:
			return str(h["name"])
	return id.capitalize()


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
	# One-of-a-kind hats from quests only show up here once you own them.
	_shop_list = hats.filter(func(h: Dictionary) -> bool:
		return h.get("shop", true) or GameState.owned_hats.has(h["id"]))
	_shop_open = true
	player.frozen = true
	_shop_index = maxi(0, _shop_list.find_custom(func(h: Dictionary) -> bool: return h["id"] == GameState.equipped_hat))
	_show_shop_item()


func _shop_input() -> void:
	if Input.is_action_just_pressed("move_left"):
		_shop_index = posmod(_shop_index - 1, _shop_list.size())
		_show_shop_item()
	elif Input.is_action_just_pressed("move_right"):
		_shop_index = posmod(_shop_index + 1, _shop_list.size())
		_show_shop_item()
	elif Input.is_action_just_pressed("action"):
		var hat: Dictionary = _shop_list[_shop_index]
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
	var hat: Dictionary = _shop_list[_shop_index]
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

func _load_tunnels() -> void:
	var others: Array[Dictionary] = []
	for file in DirAccess.get_files_at("res://areas"):
		if not file.ends_with(".json"):
			continue
		var id := file.get_basename()
		var data := world.area if id == GameState.area else _read_json("res://areas/" + file)
		for m: Variant in data.get("molehills", []):
			var hill_name := str(m.get("name", "Molehill")) if m is Dictionary else "Molehill"
			var at: Array = m.get("at", [0, 0]) if m is Dictionary else m
			var tunnel := {"area": id, "area_name": str(data.get("name", id.capitalize())),
				"name": hill_name, "position": _ground(at)}
			if id == GameState.area:
				tunnels.append(tunnel)
			else:
				others.append(tunnel)
	tunnels.append_array(others)


func _find_molehill() -> int:
	for i in tunnels.size():
		if tunnels[i]["area"] != GameState.area:
			break
		var p: Vector3 = tunnels[i]["position"]
		if Vector2(p.x - player.global_position.x, p.z - player.global_position.z).length() < DIG_RANGE:
			return i
	return -1


func _dig_down(from: int) -> void:
	_busy = true
	player.frozen = true
	hud.set_prompt("")
	player.face(tunnels[from]["position"])
	_dirt_burst(tunnels[from]["position"])
	var sink := create_tween()
	sink.tween_property(player.model, "position:y", -0.9, 0.45).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	await sink.finished
	_busy = false
	if tunnels.size() < 2:
		_pop_up()
		return
	_tunnel_open = true
	_tunnel_from = from
	_tunnel_index = posmod(from + 1, tunnels.size())
	_show_tunnel_choice()


func _tunnel_input() -> void:
	var step := 0
	if Input.is_action_just_pressed("move_left"):
		step = -1
	elif Input.is_action_just_pressed("move_right"):
		step = 1
	if step != 0:
		_tunnel_index = posmod(_tunnel_index + step, tunnels.size())
		if _tunnel_index == _tunnel_from:
			_tunnel_index = posmod(_tunnel_index + step, tunnels.size())
		_show_tunnel_choice()
	elif Input.is_action_just_pressed("action"):
		_travel_to(_tunnel_index)
	elif Input.is_action_just_pressed("back"):
		_tunnel_open = false
		hud.hide_picker()
		_pop_up()


func _show_tunnel_choice() -> void:
	var t := tunnels[_tunnel_index]
	var place := "here in %s" % t["area_name"] if t["area"] == GameState.area else "in %s" % t["area_name"]
	hud.show_picker("Where should %s dig to?" % player_name(), str(t["name"]), place,
		"Left/Right: choose   A: dig there   B: stay here")


func _travel_to(index: int) -> void:
	_tunnel_open = false
	_busy = true
	hud.hide_picker()
	await hud.fade(1.0, 0.35)
	var t := tunnels[index]
	if t["area"] != GameState.area:
		GameState.travel(t["area"], t["name"])  # loads the other kingdom; _arrive() takes over there
		return
	var exit_point: Vector3 = t["position"]
	player.global_position = exit_point + Vector3(0, 0.6, 0)
	player.velocity = Vector3.ZERO
	await get_tree().create_timer(0.25).timeout
	await hud.fade(0.0, 0.35)
	_pop_up()


## Coming out of a tunnel into this area, after loading it.
func _arrive(molehill_name: String) -> void:
	for t in tunnels:
		if t["area"] == GameState.area and t["name"] == molehill_name:
			var exit_point: Vector3 = t["position"]
			player.global_position = exit_point + Vector3(0, 0.6, 0)
	_busy = true
	player.frozen = true
	player.model.position.y = -0.9
	hud.set_dark()
	await get_tree().create_timer(0.2).timeout
	await hud.fade(0.0, 0.4)
	hud.toast(str(area.get("name", GameState.area.capitalize())))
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
	p.material_override = world.material(Color(0.42, 0.3, 0.2))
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


# --- Airship ----------------------------------------------------------------

func _build_airship() -> void:
	var data: Dictionary = area.get("airship", {})
	if data.is_empty():
		return
	airship = Airship.new()
	airship.name = "Airship"
	add_child(airship)
	airship.setup(_ground(data["dock"]), float(data.get("height", 9)),
		float(data.get("loop_radius", 14)), float(data.get("loop_seconds", 45)))
	airship.landed.connect(func() -> void:
		if airship.is_on_board(player.global_position):
			hud.toast("We're back! Press A to climb down."))
	# Coins that can only be grabbed from the deck.
	for i in int(data.get("deck_coins", 0)):
		var key := "coin:%s:sky:%d" % [GameState.area, i]
		if GameState.is_picked(key):
			continue
		var pickup := Pickup.new()
		pickup.setup(BedrockModel.from_folder("res://items/coin"), key, "coin", 1.0)
		pickup.position = Vector3(1.8 - i * 1.4, 0.3, 0.9 if i % 2 == 0 else -0.9)
		pickup.collected.connect(func(p: Pickup) -> void:
			GameState.mark_picked(p.key)
			GameState.add_coins(1)
			hud.toast("+1 sky coin!"))
		airship.add_child(pickup)


func _board_airship() -> void:
	if airship.flying:
		hud.toast("The airship is already flying!")
		return
	_busy = true
	player.frozen = true
	await hud.fade(1.0, 0.35)
	player.global_position = airship.deck_point()
	player.velocity = Vector3.ZERO
	airship.depart()  # leave right away, so a mashed A can't climb straight back down
	await get_tree().create_timer(0.2).timeout
	await hud.fade(0.0, 0.35)
	player.frozen = false
	_busy = false
	hud.toast("All aboard! Up, up and away!")


func _climb_down() -> void:
	_busy = true
	player.frozen = true
	await hud.fade(1.0, 0.35)
	var dock := _ground(area["airship"]["dock"])
	var inward := Vector3(-dock.x, 0, -dock.z).normalized()
	player.global_position = dock + inward * 2.0 + Vector3(0, 0.5, 0)
	player.velocity = Vector3.ZERO
	await get_tree().create_timer(0.2).timeout
	await hud.fade(0.0, 0.35)
	player.frozen = false
	_busy = false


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
	var size := float(area.get("size", 40))
	for id in DirAccess.get_directories_at("res://creatures"):
		var folder := "res://creatures/" + id
		var info := _read_json(folder + "/creature.json")
		if info.is_empty():
			info = {"name": id.capitalize(), "behavior": "wander", "wander_radius": 5}
		book.infos[id] = info
	for id: String in book.infos:
		var info: Dictionary = book.infos[id]
		var folder := "res://creatures/" + id
		var following := GameState.following == id
		if book.area_of(id) != GameState.area and not following:
			continue  # lives in another kingdom
		var spawn: Array = GameState.moved.get(id, {}).get("at", info.get("spawn", []))
		if following:
			spawn = [player.position.x + 1.0, player.position.z + 1.0]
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
		if following:
			c.leader = player


func _spawn_coins() -> void:
	var coins: Array = area.get("coins", [])
	for i in coins.size():
		var key := "coin:%d" % i if GameState.area == GameState.STARTER_AREA else "coin:%s:%d" % [GameState.area, i]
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
		if c.leader:
			continue  # a friend tagging along shouldn't steal the talk button
		var d := Vector2(c.global_position.x - player.global_position.x, c.global_position.z - player.global_position.z).length()
		if d < best_d and absf(c.global_position.y - player.global_position.y) < 2.5:
			best_d = d
			best = c
	return best


# --- Helpers ------------------------------------------------------------------

## Testing shortcut: ?area=savanna&at=9,2 on the web build (or "-- area=savanna"
## on the command line) starts you in that kingdom at that spot. Returns the
## [x, z] spot, or [] if none was given.
func _apply_test_url() -> Array:
	var pairs: Array = []
	if OS.has_feature("web"):
		pairs = Array(str(JavaScriptBridge.eval("location.search", true)).trim_prefix("?").split("&", false))
		JavaScriptBridge.eval("history.replaceState(null, '', location.pathname)", true)  # only once
	else:
		pairs = Array(OS.get_cmdline_user_args())
	var spot: Array = []
	for pair: String in pairs:
		var kv := pair.trim_prefix("--").split("=")
		if kv.size() != 2:
			continue
		if kv[0] == "area" and FileAccess.file_exists("res://areas/%s.json" % kv[1]):
			GameState.area = kv[1]
		elif kv[0] == "at" and kv[1].split(",").size() == 2:
			spot = [kv[1].split(",")[0].to_float(), kv[1].split(",")[1].to_float()]
	return spot


func _ground(xz: Array) -> Vector3:
	return Vector3(float(xz[0]), 0, float(xz[1]))


func _plural(word: String, n: int) -> String:
	if n == 1:
		return word
	return word.left(-1) + "ies" if word.ends_with("y") else word + "s"


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		push_error("Couldn't read %s - check for a missing comma or bracket." % path)
		return {}
	return data
