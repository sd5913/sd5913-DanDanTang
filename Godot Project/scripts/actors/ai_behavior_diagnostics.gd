extends RefCounted
## Read-only behavior evidence for an explicitly enabled isolated QA session.

const Rules := preload("res://scripts/combat/combat_rules.gd")
const ROUTE_PENDING := preload("res://scripts/world/world_layout.gd").INVALID

const WATCH_TICKS := 10
const SNAPSHOT_TICKS := 50
const LONG_IDLE_TICKS := 600
const MIN_PROGRESS_SQUARED := 0.20 ** 2
const RECENT_DECISION_TICKS := 20
const AUTO_WITNESSES := 12
const AUTO_PER_SQUAD := 2
const MAX_FOLLOW_IDS := 32
const MAX_ROWS := 24000

var _output: FileAccess
var _records: Dictionary = {}
var _requested_ids: Dictionary = {}
var _witnesses: Dictionary = {}
var _last_wave: Dictionary = {}
var _last_watch := -1
var _last_snapshot := -SNAPSHOT_TICKS
var _rows := 0


func configure(output_path: String, selected_ids: Variant = []) -> bool:
	if _output != null or not output_path.is_absolute_path() or output_path.begins_with("res://") \
			or output_path.get_extension().to_lower() != "jsonl" or FileAccess.file_exists(output_path):
		return false
	_output = FileAccess.open(output_path, FileAccess.WRITE)
	if _output == null:
		return false
	if selected_ids is Array or selected_ids is PackedStringArray:
		for id: Variant in selected_ids:
			if _requested_ids.size() >= MAX_FOLLOW_IDS:
				break
			var name := String(id)
			if not name.is_empty():
				_requested_ids[name] = true
	_output.store_line(JSON.stringify({
		"event": "header", "version": 2, "watch_ticks": WATCH_TICKS,
		"snapshot_ticks": SNAPSHOT_TICKS, "idle_threshold_ticks": LONG_IDLE_TICKS,
		"movement_threshold_m": sqrt(MIN_PROGRESS_SQUARED), "row_limit": MAX_ROWS,
		"requested_ids": _requested_ids.keys()
	}))
	_output.flush()
	return true


func note_target(unit: Dictionary, target: Dictionary, tick: int) -> void:
	if _output == null:
		return
	var entry := _entry(unit, tick)
	var last: Dictionary = entry.get("target", {})
	var kind := String(target.get("kind", ""))
	var id := String(target.get("id", ""))
	entry["target"] = {"kind": kind, "id": id, "point": target.get("point"), "cell": target.get("cell"),
		"decision_tick": tick, "changed_tick": last.get("changed_tick", tick)
		if last.get("kind") == kind and last.get("id") == id else tick}


func note_path(unit: Dictionary, target: Vector2i, known: Dictionary, revision: int,
		next: Vector2i, tick: int) -> void:
	if _output == null:
		return
	var reason := "new_request"
	if not known.is_empty():
		if int(known.get("revision", -1)) != revision:
			reason = "terrain_revision"
		elif known.get("goal") != target:
			reason = "goal_changed"
		elif known.get("from") != unit["cell"]:
			reason = "entered_other_cell"
		elif int(known.get("until", -1)) <= tick:
			reason = "cache_expired"
		else:
			reason = "replan_requested"
	var state := "navigation_pending" if next == ROUTE_PENDING else ("no_next_cell" if next == unit["cell"] else "next_cell")
	var entry := _entry(unit, tick)
	entry["path_request"] = {"tick": tick, "reason": reason, "state": state,
		"from": _cell(unit["cell"]), "goal": _cell(target), "next": _cell(next), "terrain_revision": revision}


func note_breach(unit: Dictionary, goal: Vector2i, blocker: Vector2i, id: String, tick: int) -> void:
	if _output != null:
		_entry(unit, tick)["breach"] = {"tick": tick, "goal": _cell(goal), "blocker": _cell(blocker),
			"target": id}


func note_slot(unit: Dictionary, key: String, occupied: int, needed: int, capacity: int, tick: int,
		reserved: bool = false) -> void:
	if _output != null:
		var entry := _entry(unit, tick)
		entry["slot_request"] = {"tick": tick, "key": key, "occupied": occupied,
			"needed": needed, "capacity": capacity, "reserved": reserved,
			"available": not reserved and occupied + needed <= capacity}


func note_attack(unit: Dictionary, kind: String, id: String, tick: int, successful: bool) -> void:
	if _output == null:
		return
	var entry := _entry(unit, tick)
	entry["attack_result"] = {"tick": tick, "kind": kind, "id": id, "successful": successful,
		"outcome": ("projectile_launched" if kind == "ranged" else "contact") if successful else "no_contact"}
	if successful:
		entry["last_successful_attack"] = tick


func note_block(unit: Dictionary, reason: String, tick: int) -> void:
	if _output != null:
		var entry := _entry(unit, tick)
		entry["blocked"] = {"tick": tick, "reason": reason}


func sample(forces, run: Dictionary) -> void:
	if _output == null:
		return
	var tick := int(forces.game.tick)
	if _last_watch >= 0 and tick < _last_watch:
		_records.clear()
		_witnesses.clear()
		_last_wave.clear()
		_last_watch = -1
		_last_snapshot = tick - SNAPSHOT_TICKS
	if tick % WATCH_TICKS != 0 or tick == _last_watch:
		return
	_last_watch = tick
	var periodic := tick >= _last_snapshot + SNAPSHOT_TICKS
	if periodic:
		_last_snapshot = tick
	var lines := PackedStringArray()
	var raid: Array = forces.camp["raid"]
	var wave := {"number": forces.camp["wave_number"], "phase": forces.camp["phase"],
		"births": forces.camp["serial"], "garrison": forces.garrison(true).size(),
		"queued": forces.camp["queue"].size(), "production_block": forces.camp["production_block"],
		"exits": forces.camp["raid_exits"].size(), "rest_until": forces.camp["rest_until"],
		"rest_started_at": forces.camp["rest_started_at"], "rest_shortened_at": forces.camp["rest_shortened_at"]}
	if wave != _last_wave:
		var event := wave.duplicate()
		event["event"] = "wave_lifecycle"
		event["tick"] = tick
		event["roster"] = raid
		lines.append(JSON.stringify(event))
		_last_wave = wave
	_release_absent(forces.units, tick, lines)
	for unit: Dictionary in forces.units.values():
		var id := String(unit["id"])
		var entry := _entry(unit, tick)
		var active: bool = not unit["sleeping"] and float(unit["hp"]) > 0.0 and unit["duty"] != "garrison"
		_observe_progress(entry, unit, tick, active)
		var task := _task(unit)
		_observe_task(entry, task, tick)
		if active and _requested_ids.is_empty():
			_follow(id, String(unit["squad"]))
		var reason := _reason(unit, task, entry, tick, active)
		var idle_ticks := tick - maxi(int(entry["last_progress"]), int(entry["last_successful_attack"]))
		var idle: bool = active and idle_ticks >= LONG_IDLE_TICKS
		var watch_raid := tick % 100 == 0 and id in raid
		var event := _snapshot_event(entry, reason, tick, idle, periodic and (_requested_ids.has(id) or _witnesses.has(id) or watch_raid))
		if not event.is_empty():
			lines.append(JSON.stringify(_snapshot(event, forces, run, unit, task, entry, reason, tick, idle_ticks)))
	if not lines.is_empty():
		for line: String in lines:
			if _rows >= MAX_ROWS:
				_output.store_line(JSON.stringify({"event": "row_limit", "tick": tick, "rows": _rows}))
				_output = null
				return
			_output.store_line(line)
			_rows += 1
		if tick % 100 == 0:
			_output.flush()


func _snapshot_event(entry: Dictionary, reason: String, tick: int, idle: bool, periodic: bool) -> String:
	var previous := String(entry.get("idle_reason", ""))
	var since_report := tick - int(entry.get("last_idle_report", tick))
	if idle:
		var event := ""
		if previous.is_empty():
			event = "idle_started"
		elif reason != previous and since_report >= SNAPSHOT_TICKS:
			event = "idle_reason_changed"
		elif since_report >= LONG_IDLE_TICKS:
			event = "idle_continues"
		if not event.is_empty():
			entry["idle_reason"] = reason
			entry["last_idle_report"] = tick
			return event
	elif not previous.is_empty():
		entry["idle_reason"] = ""
		return "idle_ended"
	return "sample" if periodic else ""


func _entry(unit: Dictionary, tick: int) -> Dictionary:
	var id := String(unit["id"])
	if not _records.has(id):
		_records[id] = {"anchor": unit["position"], "last_progress": tick,
			"last_successful_attack": -1, "active": false}
	return _records[id]


func _release_absent(units: Dictionary, tick: int, lines: PackedStringArray) -> void:
	for id: String in _records.keys():
		if units.has(id):
			continue
		if _witnesses.has(id) or _requested_ids.has(id) or not String(_records[id].get("idle_reason", "")).is_empty():
			lines.append(JSON.stringify({"event": "unit_removed", "tick": tick, "id": id,
				"squad": _records[id].get("task", {}).get("squad", "")}))
		_witnesses.erase(id)
		_records.erase(id)


func _follow(id: String, squad: String) -> void:
	if _witnesses.has(id) or _witnesses.size() >= AUTO_WITNESSES:
		return
	var same_squad := 0
	for followed_squad: String in _witnesses.values():
		if followed_squad == squad:
			same_squad += 1
	if same_squad < AUTO_PER_SQUAD:
		_witnesses[id] = squad


func _observe_progress(entry: Dictionary, unit: Dictionary, tick: int, active: bool) -> void:
	var at: Vector3 = unit["position"]
	if not active or not bool(entry["active"]) or Rules.planar_distance_squared(entry["anchor"], at) >= MIN_PROGRESS_SQUARED:
		entry["anchor"] = at
		entry["last_progress"] = tick
	entry["active"] = active


func _task(unit: Dictionary) -> Dictionary:
	var order: Dictionary = unit.get("expedition_task", {})
	var route: Array = order.get("route", [])
	var cursor := int(order.get("cursor", -1))
	return {"duty": unit["duty"], "squad": unit["squad"], "region": order.get("region", -1),
		"revision": order.get("revision", -1), "deadline": order.get("deadline", -1),
		"cursor": cursor, "waypoint": _cell(route[cursor]) if cursor >= 0 and cursor < route.size() else null,
		"waypoint_count": route.size(), "arrived": order.get("arrived", -1), "entered": order.get("entered", false),
		"incomplete": order.get("incomplete", false), "done": order.get("done", false),
		"issued_tick": order.get("issued", -1), "verified_points": order.get("verified", 0), "result": order.get("result", ""),
		"coarse_report": order.get("dispatch_lead", false)}


func _observe_task(entry: Dictionary, task: Dictionary, tick: int) -> void:
	var previous: Dictionary = entry.get("task", {})
	if previous == task:
		return
	var cause := "first_observed"
	if not previous.is_empty():
		if previous["duty"] != task["duty"] or previous["squad"] != task["squad"]:
			cause = "duty_or_squad_changed"
		elif previous["region"] != task["region"] or previous["revision"] != task["revision"] or previous["deadline"] != task["deadline"]:
			cause = "district_assignment_changed"
		elif previous["cursor"] != task["cursor"] or previous["waypoint"] != task["waypoint"]:
			cause = "waypoint_changed"
		else:
			cause = "task_progress_changed"
	entry["task"] = task
	entry["task_update"] = {"observed_tick": tick, "reason": cause}


func _recent(record: Dictionary, tick: int) -> bool:
	return not record.is_empty() and tick - int(record.get("tick", -1)) <= RECENT_DECISION_TICKS


func _reason(unit: Dictionary, task: Dictionary, entry: Dictionary, tick: int, active: bool) -> String:
	if not active:
		return "inactive"
	if unit.has("charge"):
		return "charging"
	if not (unit["swing"] as Dictionary).is_empty():
		return "attack_windup"
	if int(entry["last_progress"]) == tick:
		return "advancing"
	if tick < int(unit["recover_until"]):
		return "attack_recovery"
	var slot: Dictionary = entry.get("slot_request", {})
	if _recent(slot, tick) and not bool(slot["available"]):
		return "attack_demolition_reserved" if slot.get("reserved", false) else "attack_slot_occupied"
	var path: Dictionary = entry.get("path_request", {})
	if _recent(path, tick) and path["state"] == "navigation_pending":
		return "navigation_pending"
	var blocked: Dictionary = entry.get("blocked", {})
	if _recent(blocked, tick):
		return String(blocked["reason"])
	if unit.has("crowd_since"):
		return "repeated_movement_collision"
	if _recent(path, tick) and path["state"] == "no_next_cell":
		return "no_next_cell"
	if int(task["arrived"]) >= 0 and tick < int(task["arrived"]) + 2 * Rules.VISION_TICKS and not bool(task["done"]):
		return "district_observation"
	if tick < int(unit.get("patrol_wait", -1)):
		return "patrol_wait"
	if tick < int(unit.get("move_wait", -1)):
		return "movement_retry_wait"
	if unit.has("move_to"):
		return "waypoint_without_progress"
	if entry.get("target", {}).get("kind") == "search" and tick - int(entry["target"]["decision_tick"]) <= RECENT_DECISION_TICKS:
		return "local_search_wait"
	if unit.get("holds_target", false):
		return "holding_target_without_action"
	return "no_executable_action"


func _assessment(reason: String, idle_ticks: int) -> String:
	if idle_ticks < LONG_IDLE_TICKS or reason == "inactive":
		return "normal_interval"
	if reason in ["attack_windup", "attack_recovery", "charging", "district_observation", "patrol_wait"]:
		return "scheduled_action"
	if reason in ["attack_slot_occupied", "attack_demolition_reserved", "navigation_pending", "movement_retry_wait", "local_search_wait"]:
		return "prolonged_wait"
	return "investigate"


func _snapshot(event: String, forces, run: Dictionary, unit: Dictionary, task: Dictionary, entry: Dictionary,
		reason: String, tick: int, idle_ticks: int) -> Dictionary:
	var id := String(unit["id"])
	var position: Vector3 = unit["position"]
	var goal: Vector3 = unit.get("goal", position)
	var waypoint: Variant = unit.get("move_to")
	var desired: Vector3 = waypoint if waypoint is Vector3 else goal
	var direction := Vector2(desired.x - position.x, desired.z - position.z).normalized()
	var swing: Dictionary = unit["swing"]
	var target := _target(forces, run, unit, entry, swing, tick)
	var known: Dictionary = forces.path_cache.get(id, {})
	var slot: Dictionary = entry.get("slot_request", {})
	var slot_key := String(swing.get("slot", slot.get("key", "")))
	return {"event": event, "tick": tick, "id": id, "squad": unit["squad"], "kind": unit["kind"],
		"source": unit["source"], "hp": unit["hp"], "position": _point(position), "cell": _cell(unit["cell"]),
		"regular_wave": forces.camp["wave_number"] if id in forces.camp["raid"] else 0,
		"inside_camp": forces._world.camp_contains(unit["cell"]), "first_exit_tick": forces.camp["raid_exits"].get(id),
		"task": task, "task_update": entry["task_update"],
		"tactical_state": unit["phase"], "holds_target": unit.get("holds_target", false), "target": target,
		"seen_tick": unit["visible_at"], "observed_tick": unit["observed"],
		"goal": _point(goal), "waypoint": _point(waypoint), "planned_direction_xz": [direction.x, direction.y],
		"direction_source": "waypoint" if waypoint is Vector3 else "last_goal",
		"path_cache": _cached_route(known, int(forces._world.terrain_revision), tick),
		"path_request": entry.get("path_request"), "block": entry.get("blocked"),
		"breach": entry.get("breach"), "assault_region": forces.strategy.assault_region,
		"attack_slot": {"key": slot_key, "occupied_now": forces.attacks.get(slot_key, 0),
			"position": _point(swing.get("point", position)), "position_source": "swing_point" if not swing.is_empty() else "unit",
			"request": slot},
		"attack_due_tick": swing.get("at", -1), "recovery_until_tick": unit["recover_until"],
		"attack_result": entry.get("attack_result"), "last_successful_attack_tick": entry["last_successful_attack"],
		"last_effective_move_tick": entry["last_progress"], "idle_ticks": idle_ticks,
		"stop_reason": reason, "assessment": _assessment(reason, idle_ticks)}


func _target(forces, run: Dictionary, unit: Dictionary, entry: Dictionary, swing: Dictionary, tick: int) -> Dictionary:
	var selected: Dictionary = entry.get("target", {})
	var kind := String(swing.get("focus_kind", swing.get("kind", selected.get("kind", ""))))
	var id := String(swing.get("id", selected.get("id", "")))
	if kind.is_empty() and not String(unit["siege"]).is_empty():
		kind = "structure"
		id = unit["siege"]
	var cell: Variant = swing.get("cell", selected.get("cell"))
	var attack_ready := tick >= int(unit["recover_until"])
	var status := "no_target"
	match kind:
		"player":
			status = "player_defeated" if float(run.get("hp", 0.0)) <= 0.0 else (
				"local_sight_current" if int(unit["visible_at"]) >= 0 and tick - int(unit["visible_at"]) < Rules.VISION_TICKS else "no_current_local_sight")
		"enemy":
			status = "present" if forces.units.has(id) and float(forces.units[id]["hp"]) > 0.0 else "invalid_enemy"
		"structure":
			var structure: Dictionary = forces.game.structures.by_id.get(id, {})
			status = "invalid_structure" if structure.is_empty() else ("open_door" if structure.get("door") == "open" else "present")
		"soil":
			status = "present" if cell is Vector2i and forces._world.inside(cell) and forces._world.cell_kind(cell) == "soil" else "invalid_soil"
		"search":
			status = "last_known_position"
		"ranged", "major":
			status = "committed_attack"
	return {"kind": kind, "id": id, "eligibility": status, "decision_tick": selected.get("decision_tick", -1),
		"changed_tick": selected.get("changed_tick", -1), "attack_ready": attack_ready,
		"current_contact_hold": unit.get("holds_target", false), "cell": _cell(cell),
		"point": _point(swing.get("point", selected.get("point")))}


func _cached_route(known: Dictionary, revision: int, tick: int) -> Dictionary:
	if known.is_empty():
		return {"state": "no_cached_route", "current_terrain_revision": revision}
	var current := int(known.get("revision", -1)) == revision and int(known.get("until", -1)) > tick
	return {"state": "current" if current else "stale", "from": _cell(known.get("from")),
		"goal": _cell(known.get("goal")), "next": _cell(known.get("next")),
		"revision": known.get("revision"), "expires_tick": known.get("until"), "current_terrain_revision": revision}


func _point(value: Variant) -> Variant:
	if value is Vector3 and value.is_finite():
		return [value.x, value.y, value.z]
	return null


func _cell(value: Variant) -> Variant:
	if value is Vector2i:
		return [value.x, value.y]
	return null
