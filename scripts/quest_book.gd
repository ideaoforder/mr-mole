class_name QuestBook
extends RefCounted
## The rules for every quest in the game, separate from what they look like.
##
## A creature can have one "quest" or a list of "quests" that unlock in order
## (a chain). Each quest has an id: the creature's id for its first quest, then
## "id#2", "id#3"... A quest can also wait for others with "requires".
##
## Quest types:
##   collect  find N items lying around (any kingdom) and bring them back
##   deliver  take something to another creature
##   find     find a creature who's hiding; they follow you back
##   fix      collect parts, then fix something broken at a spot ("site")
##   dig      dig up N buried things at X marks

## creature id -> its creature.json
var infos := {}


func quests_of(id: String) -> Array:
	var info: Dictionary = infos.get(id, {})
	if info.has("quests"):
		return info["quests"]
	return [info["quest"]] if info.has("quest") else []


func qid(id: String, index: int) -> String:
	return id if index == 0 else "%s#%d" % [id, index + 1]


func giver(quest_id: String) -> String:
	return quest_id.get_slice("#", 0)


func quest(quest_id: String) -> Dictionary:
	var list := quests_of(giver(quest_id))
	var i := 0 if not quest_id.contains("#") else quest_id.get_slice("#", 1).to_int() - 1
	return list[i] if i >= 0 and i < list.size() else {}


func type_of(quest_id: String) -> String:
	return str(quest(quest_id).get("type", "collect"))


func count_of(quest_id: String) -> int:
	return int(quest(quest_id).get("count", 1))


## Every quest in the game.
func all_ids() -> Array[String]:
	var out: Array[String] = []
	for id: String in infos:
		for i in quests_of(id).size():
			out.append(qid(id, i))
	return out


func active_ids() -> Array[String]:
	return all_ids().filter(func(q: String) -> bool: return GameState.quest_state(q) == "active")


## The quest this creature is on now: its first unfinished one, if it's
## unlocked yet. "" when there's nothing (all done, or still locked).
func current(id: String) -> String:
	var list := quests_of(id)
	for i in list.size():
		var q := qid(id, i)
		if GameState.quest_state(q) == "done":
			continue
		var needs: Variant = list[i].get("requires", [])
		for r in (needs if needs is Array else [needs]):
			if GameState.quest_state(str(r)) != "done":
				return ""
		return q
	return ""


## The most recently finished quest for this creature, or "".
func last_done(id: String) -> String:
	var found := ""
	for i in quests_of(id).size():
		if GameState.quest_state(qid(id, i)) == "done":
			found = qid(id, i)
	return found


## Has the player done everything needed to hand this quest in?
func is_ready(quest_id: String) -> bool:
	if GameState.quest_state(quest_id) != "active":
		return false
	match type_of(quest_id):
		"collect", "dig":
			return GameState.get_progress(quest_id) >= count_of(quest_id)
		"fix":
			return GameState.is_picked("fixed:" + quest_id)
		"find":
			return GameState.following == str(quest(quest_id).get("target"))
	return false


## Which kingdom a creature lives in right now (some move house after a quest).
func area_of(id: String) -> String:
	var moved: Dictionary = GameState.moved.get(id, {})
	return str(moved.get("area", infos.get(id, {}).get("area", GameState.STARTER_AREA)))


## A spot in a quest: [x, z] in the giver's kingdom, or {"area": ..., "at": [x, z]}.
## Returns [area, [x, z]].
func spot(quest_id: String, s: Variant) -> Array:
	if s is Dictionary:
		return [str(s.get("area", area_of(giver(quest_id)))), s.get("at", [0, 0])]
	return [area_of(giver(quest_id)), s]
