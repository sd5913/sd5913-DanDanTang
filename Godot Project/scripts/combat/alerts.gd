extends RefCounted

const OfficeText := preload("res://scripts/ui/office_text.gd")

const CAPACITY := 8
const RECENT_CAPACITY := 64
const COALESCE_TICKS := 90
const DEFAULT_LIFETIME := 1500
const PRIORITY := {
	"player_low": 50,
	"wall_breached": 40, "tower_lost": 35,
	"demon_warning": 34, "demon_landed": 34,
	"ranged_windup": 32, "boss_awake": 32,
	"base_lost": 30, "wall_under_attack": 28, "base_under_attack": 27, "tower_under_attack": 26,
	"raid_departed": 24, "raid_alerted": 24, "camp_destroyed": 24,
	"boss_defeated": 16, "carrying": 14, "gain": 10,
}
const REPLACES := {"wall_breached": "wall_under_attack", "base_lost": "base_under_attack", "tower_lost": "tower_under_attack"}

var queue: Array[Dictionary] = []
var recent: Dictionary = {}
var sequence: int = 0


func post(kind: String, cell: Vector2i, tick: int, message: String, direction: String) -> void:
	if message.is_empty():
		return
	expire(tick)
	var key := location_key(kind, cell)
	if REPLACES.has(kind):
		var previous := location_key(REPLACES[kind], cell)
		for index: int in range(queue.size() - 1, -1, -1):
			if queue[index]["key"] == previous:
				queue.remove_at(index)
	for record: Dictionary in queue:
		if record["key"] == key:
			record["count"] = mini(99, int(record["count"]) + 1)
			if kind == "gain" and record["text"] != message:
				record["text"] = OfficeText.line("金币已入账")
			return
	if tick - int(recent.get(key, -COALESCE_TICKS)) < COALESCE_TICKS:
		return
	var priority := 20 if kind.begins_with("evacuation") else int(PRIORITY.get(kind, 10))
	var index := 0
	while index < queue.size() and int(queue[index]["priority"]) >= priority:
		index += 1
	if index >= CAPACITY:
		return
	if queue.size() >= CAPACITY:
		queue.pop_back()
	sequence += 1
	var lifetime := 112 if kind == "ranged_windup" else (450 if kind == "player_low" else DEFAULT_LIFETIME)
	queue.insert(index, {"id": sequence, "kind": kind, "key": key, "tick": tick, "expiry": tick + lifetime,
		"priority": priority, "text": message, "direction": direction, "count": 1})
	recent.erase(key)
	if recent.size() >= RECENT_CAPACITY:
		recent.erase(recent.keys()[0])
	recent[key] = tick


func pop(tick: int, minimum_priority: int) -> Dictionary:
	expire(tick)
	if queue.is_empty() or int(queue[0]["priority"]) < minimum_priority:
		return {}
	var entry: Dictionary = queue.pop_front()
	if recent.has(entry["key"]):
		recent[entry["key"]] = tick
	entry.erase("key")
	entry.erase("expiry")
	return entry


func clear_kind(kind: String) -> void:
	for index: int in range(queue.size() - 1, -1, -1):
		if queue[index]["kind"] == kind:
			queue.remove_at(index)


func expire(tick: int) -> void:
	for index: int in range(queue.size() - 1, -1, -1):
		if int(queue[index]["expiry"]) <= tick:
			queue.remove_at(index)


func location_key(kind: String, cell: Vector2i) -> String:
	return "%s/%d/%d" % [kind, cell.x, cell.y]
