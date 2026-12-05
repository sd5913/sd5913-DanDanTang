extends RefCounted

const World := preload("res://scripts/world/world.gd")
const Layout := preload("res://scripts/world/world_layout.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")

const REGION_SIDE := 8
const REGION_COLUMNS := ceili(float(Layout.WIDTH) / REGION_SIDE)
const REGION_COUNT := REGION_COLUMNS * ceili(float(Layout.HEIGHT) / REGION_SIDE)
const MAX_SECTIONS := 4
const MAX_POINTS := 5
const SEARCH_PAUSE := 2 * Rules.VISION_TICKS
const PROGRESS_TICKS := 620
const TERRAIN_RETRY_TICKS := 100
const MISSION_TICKS := 18000
const BODY_RADIUS := 0.31 * 0.72
const PROBES: Array[Vector2i] = [Vector2i(3, 3), Vector2i(1, 1), Vector2i(6, 1), Vector2i(1, 6), Vector2i(6, 6)]

var world: World
var signals: Dictionary = {}
var allocation_cursor := -1
var revision_checked := -1
var next_retry_at := 0
var retry_queue: Array[int] = []
var assault_region := -1
var assault_anchor := Rules.NO_CELL
var assault_terrain_revision := -1
var assault_lanes: Array[Vector2i] = []


func setup(field: World) -> void:
	world = field


static func region_at(cell: Vector2i) -> int:
	if not Layout.inside(cell):
		return -1
	return floori(float(cell.y) / REGION_SIDE) * REGION_COLUMNS + floori(float(cell.x) / REGION_SIDE)


static func region_origin(region: int) -> Vector2i:
	return Vector2i(region % REGION_COLUMNS, floori(float(region) / REGION_COLUMNS)) * REGION_SIDE


func announce(region: int) -> void:
	if region < 0 or region >= REGION_COUNT:
		return
	var key := str(region)
	var previous: Dictionary = signals.get(key, {})
	signals[key] = {"revision": int(previous.get("revision", 0)) + 1, "surveyed": false}


func assign_expedition(roster: Array, tick: int, district: int = -1) -> void:
	var bodies := roster.filter(func(unit: Dictionary) -> bool: return unit["duty"] == "raid")
	if bodies.is_empty():
		return
	bodies.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["serial"]) < int(b["serial"]))
	var origin: Vector2i = bodies[0]["cell"]
	var plans: Array[Dictionary] = []
	for region: int in open_regions():
		if append_plan(plans, region, origin, int(signals[str(region)]["revision"])):
			allocation_cursor = region
			if plans.size() == MAX_SECTIONS:
				break
	if plans.is_empty():
		var lead := dispatch_plan(district, origin)
		if not lead.is_empty():
			plans.append(lead)
	if plans.size() == 1 and int(plans[0]["revision"]) > 0:
		add_paid_approaches(plans)
	retry_queue.clear()
	next_retry_at = tick
	revision_checked = world.terrain_revision
	# Leave a section scouting ordinary ground when there is room. It can
	# investigate one subsequently reported district without recalling another team.
	var wanted := mini(MAX_SECTIONS, maxi(2, plans.size() + 1))
	for region: int in ordinary_regions(origin):
		if plans.size() >= wanted:
			break
		if not plans.any(func(plan: Dictionary) -> bool: return plan["region"] == region):
			append_plan(plans, region, origin, 0)
	if plans.size() < wanted:
		# The camp district can be all enclosed ground, and map patrols need
		# not be connected to its access corridor. Use nearby walkable offices
		# to keep a real independent section available for later reports.
		var nearby := world.reachable_district_floor(Rect2i(origin - Vector2i(12, 12), Vector2i(25, 25)), origin, BODY_RADIUS)
		for cell: Vector2i in nearby:
			var region := region_at(cell)
			if not plans.any(func(plan: Dictionary) -> bool: return plan["region"] == region):
				append_plan(plans, region, origin, 0)
				if plans.size() == wanted:
					break
	var group: String = bodies[0]["squad"]
	for index: int in bodies.size():
		var unit: Dictionary = bodies[index]
		if plans.is_empty():
			assign(unit, {"region": -1, "revision": 0, "route": []}, tick, false)
			continue
		var section := index % plans.size()
		unit["squad"] = "%s.section%d" % [group, section]
		assign(unit, plans[section], tick, false)


func add_paid_approaches(plans: Array[Dictionary]) -> void:
	var lead: Dictionary = plans[0]
	var route: Array = lead["route"]
	var entrances: Array[Vector2i] = [route[0]]
	# Only coarse paid intelligence is available. Distinct surveyed floor
	# approaches justify extra sections; keep room for the ordinary scout.
	for probe: Vector2i in route:
		if entrances.any(func(entry: Vector2i) -> bool: return entry.distance_squared_to(probe) < 9):
			continue
		var approach := route.duplicate()
		approach.erase(probe)
		approach.push_front(probe)
		plans.append({"region": lead["region"], "revision": lead["revision"], "route": approach})
		entrances.append(probe)
		if plans.size() == MAX_SECTIONS - 1:
			break


func has_pending_reports() -> bool:
	for report: Dictionary in signals.values():
		if not report["surveyed"]:
			return true
	return false


func open_regions() -> Array[int]:
	var regions: Array[int] = []
	for key: String in signals:
		if not signals[key]["surveyed"]:
			regions.append(int(key))
	regions.sort_custom(func(a: int, b: int) -> bool:
		return posmod(a - allocation_cursor - 1, REGION_COUNT) < posmod(b - allocation_cursor - 1, REGION_COUNT))
	return regions


func restore(signals_saved: Dictionary, cursor: int) -> void:
	assault_region = -1
	assault_anchor = Rules.NO_CELL
	assault_terrain_revision = -1
	assault_lanes.clear()
	signals = signals_saved.duplicate(true)
	allocation_cursor = cursor
	revision_checked = -1
	next_retry_at = 0
	retry_queue.clear()


func recheck_terrain(ids: Array, units: Dictionary, tick: int) -> void:
	if tick < next_retry_at:
		return
	if retry_queue.is_empty():
		if revision_checked == world.terrain_revision:
			return
		revision_checked = world.terrain_revision
		retry_queue = open_regions()
		for id: String in ids:
			var unit: Dictionary = units.get(id, {})
			if unit.get("duty") != "raid" or not ongoing(unit):
				continue
			var region: int = unit["expedition_task"]["region"]
			if region >= 0 and region not in retry_queue:
				retry_queue.append(region)
		if retry_queue.is_empty():
			return
	# Check one district at a time when doors or solid terrain change.
	# This includes assigned searches whose destination was never a paid report.
	var region: int = retry_queue.pop_front()
	next_retry_at = tick + TERRAIN_RETRY_TICKS
	retask_expedition(ids, units, region, tick, true)


func dispatch_plan(district: int, origin: Vector2i) -> Dictionary:
	var origin_region := region_at(origin)
	if district < 0 or district >= REGION_COUNT:
		return {}
	var route := survey_route(district, origin)
	if not route.is_empty():
		return {"region": district, "revision": 0, "route": route, "dispatch_lead": true}
	# A sealed office still supplies a direction of travel. Survey the nearest
	# reachable district, without choosing any exact point from the report.
	var corner := region_origin(district)
	var closest := -1
	var gap := INF
	var floor_cells := world.reachable_district_floor(Rect2i(0, 0, Layout.WIDTH, Layout.HEIGHT), origin, BODY_RADIUS)
	for cell: Vector2i in floor_cells:
		var region := region_at(cell)
		if region == origin_region:
			continue
		var distance := float(region_origin(region).distance_squared_to(corner))
		if distance < gap:
			closest = region
			gap = distance
	route = survey_route(closest, origin)
	if route.is_empty():
		return {}
	return {"region": closest, "revision": 0, "route": route, "dispatch_lead": true}


func direct_assault(ids: Array, units: Dictionary, point: Vector3, tick: int) -> bool:
	if not point.is_finite():
		return false
	var observed_cell := world.cell_at(point)
	var district := region_at(observed_cell)
	if district < 0:
		return false

	# Keep the wave's actual sections. Direct confirmed contact toward an office
	# without converting outside defenders, patrols or evacuation enemies.
	var sections: Dictionary = {}
	var origins: Array[Vector2i] = []
	for id: String in ids:
		var unit: Dictionary = units.get(id, {})
		if not has_assignment(unit) or unit["duty"] not in ["raid", "patrol"]:
			continue
		var task: Dictionary = unit["expedition_task"]
		# ids is the still-active wave's original roster. A former survey
		# member can answer a new contact without counting as a new dispatch.
		if tick >= int(task["deadline"]) or (completed(unit) and int(task["region"]) == district):
			continue
		if unit["duty"] == "patrol" and int(task["region"]) == district:
			continue
		var section: String = unit["squad"]
		if not sections.has(section):
			sections[section] = []
			origins.append(assault_origin(unit))
		sections[section].append(unit)
	if sections.is_empty():
		return false

	if assault_region != district or observed_cell.distance_squared_to(assault_anchor) > 4 \
			or assault_terrain_revision != world.terrain_revision:
		var lanes := confirmed_lanes(district, observed_cell, origins)
		if lanes.is_empty():
			return false
		assault_region = district
		assault_anchor = observed_cell
		assault_terrain_revision = world.terrain_revision
		assault_lanes = lanes

	var order := sections.keys()
	order.sort()
	for slot: int in order.size():
		var members: Array = sections[order[slot]]
		for unit: Dictionary in members:
			if is_assault_task(unit) or not can_redirect_assault(unit, tick):
				continue
			var origin := assault_origin(unit)
			for offset: int in assault_lanes.size():
				var lane: Vector2i = assault_lanes[(slot + offset) % assault_lanes.size()]
				if not world.ground_route_exists(origin, lane, BODY_RADIUS, 0, true):
					continue
				var previous: Dictionary = unit["expedition_task"]
				var revision := int(previous["revision"]) if int(previous["region"]) == district else 0
				if unit["duty"] == "patrol":
					unit["duty"] = "raid"
					unit.erase("site_patrol")
					unit.erase("local_patrol")
				assign(unit, {"region": district, "revision": revision, "route": [lane]}, tick, true)
				var task: Dictionary = unit["expedition_task"]
				task["deadline"] = previous["deadline"]
				task["gate_retried"] = previous.get("gate_retried", false)
				unit.erase("move_to")
				unit.erase("move_wait")
				break
	return true


func is_assault_task(unit: Dictionary) -> bool:
	if assault_region < 0 or not ongoing(unit):
		return false
	var task: Dictionary = unit["expedition_task"]
	var route: Array = task["route"]
	return int(task["region"]) == assault_region and route.size() == 1 and route[0] in assault_lanes


func can_redirect_assault(unit: Dictionary, tick: int) -> bool:
	var site: Dictionary = unit.get("field_site", {})
	var active_site: bool = not site.is_empty() and not site.get("released", false) and not site.has("cleared_at")
	return not active_site and String(unit["siege"]).is_empty() and unit["swing"].is_empty() \
		and tick - int(unit["observed"]) >= Rules.MEMORY_TICKS


func assault_origin(unit: Dictionary) -> Vector2i:
	if unit.has("march_exit") and world.camp_contains(unit["cell"]):
		return world.cell_at(unit["march_exit"])
	return unit["cell"]


func confirmed_lanes(district: int, observed_cell: Vector2i, origins: Array[Vector2i]) -> Array[Vector2i]:
	var lanes: Array[Vector2i] = []
	var nearby: Array[Vector2i] = []
	var first := region_origin(district)
	for local_y: int in REGION_SIDE:
		for local_x: int in REGION_SIDE:
			var cell := first + Vector2i(local_x, local_y)
			if cell.distance_squared_to(observed_cell) <= 17 and world.is_walkable(cell):
				nearby.append(cell)
	nearby.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.distance_squared_to(observed_cell) < b.distance_squared_to(observed_cell))
	if nearby.is_empty():
		return lanes

	# Use a ground anchor beside the *observed* object or player, so an easy
	# survey spot just outside a closed office does not count as entering it.
	var anchor: Vector2i = nearby[0]
	if not origins.any(func(origin: Vector2i) -> bool: return world.ground_route_exists(origin, anchor, BODY_RADIUS, 0, true)):
		return lanes
	for cell: Vector2i in nearby:
		if lanes.any(func(lane: Vector2i) -> bool: return lane.distance_squared_to(cell) < 4):
			continue
		if world.ground_route_exists(cell, anchor, BODY_RADIUS):
			lanes.append(cell)
		if lanes.size() == MAX_SECTIONS:
			break
	return lanes


func redirect_dispatch(ids: Array, units: Dictionary, district: int, tick: int) -> bool:
	if assault_region >= 0 or district < 0 or assigned_report_is_actionable(ids, units):
		return false
	var available: Array[Dictionary] = []
	var has_lead := false
	for id: String in ids:
		var unit: Dictionary = units.get(id, {})
		if unit.get("duty") != "raid" or not has_assignment(unit):
			continue
		var task: Dictionary = unit["expedition_task"]
		if int(task["region"]) == district and ongoing(unit):
			return true
		has_lead = has_lead or bool(task.get("dispatch_lead", false))
		if int(task["revision"]) == 0 and tick < int(task["deadline"]) \
				and not unit.has("field_site") and String(unit["siege"]).is_empty() \
				and (unit["swing"] as Dictionary).is_empty() and tick - int(unit["observed"]) >= Rules.MEMORY_TICKS:
			available.append(unit)
	var attempted: Dictionary = {}
	for lead: Dictionary in available:
		var section: String = lead["squad"]
		if attempted.has(section) or (has_lead and not lead["expedition_task"].get("dispatch_lead", false)):
			continue
		attempted[section] = true
		var origin: Vector2i = lead["cell"]
		var plan := dispatch_plan(district, origin)
		if plan.is_empty():
			continue
		for unit: Dictionary in available:
			var previous: Dictionary = unit["expedition_task"]
			if unit["squad"] != lead["squad"] or (ongoing(unit) and int(previous["region"]) == int(plan["region"])):
				continue
			assign(unit, plan, tick, false)
			var task: Dictionary = unit["expedition_task"]
			task["deadline"] = previous["deadline"]
			task["gate_retried"] = previous.get("gate_retried", false)
			unit.erase("move_to")
			unit.erase("move_wait")
		return true
	return false


func assigned_report_is_actionable(ids: Array, units: Dictionary) -> bool:
	for id: String in ids:
		var unit: Dictionary = units.get(id, {})
		if unit.get("duty") != "raid" or not ongoing(unit):
			continue
		var task: Dictionary = unit["expedition_task"]
		var report: Dictionary = signals.get(str(int(task["region"])), {})
		if not report.is_empty() and int(task["revision"]) == int(report["revision"]) and not bool(report["surveyed"]):
			return true
	return false


func append_plan(plans: Array[Dictionary], region: int, origin: Vector2i, revision: int) -> bool:
	var route := survey_route(region, origin)
	if route.is_empty():
		return false
	plans.append({"region": region, "revision": revision, "route": route})
	return true


func ordinary_regions(origin: Vector2i) -> Array[int]:
	var sites := world.patrol_sites()
	sites.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_cell: Vector2i = a["cell"]
		var b_cell: Vector2i = b["cell"]
		var a_distance := origin.distance_squared_to(a_cell)
		var b_distance := origin.distance_squared_to(b_cell)
		return a_distance < b_distance if a_distance != b_distance else String(a["id"]) < String(b["id"]))
	var result: Array[int] = [region_at(origin)]
	for site: Dictionary in sites:
		var region := region_at(site["cell"])
		if region >= 0 and region not in result:
			result.append(region)
	return result


func survey_route(region: int, origin: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if region < 0 or region >= REGION_COUNT:
		return result
	var corner := region_origin(region)
	# Only walkable, reachable ground is considered. Probe positions are fixed
	# by the public grid, without consulting any structure or player location.
	var bounds := Rect2i(corner, Vector2i(REGION_SIDE, REGION_SIDE))
	var candidates := world.reachable_district_floor(bounds, origin, BODY_RADIUS)
	for probe: Vector2i in PROBES:
		var anchor := corner + probe
		var best := Rules.NO_CELL
		var distance := 2 * REGION_SIDE * REGION_SIDE
		for cell: Vector2i in candidates:
			var gap := anchor.distance_squared_to(cell)
			if gap < distance and cell not in result:
				distance = gap
				best = cell
		if best != Rules.NO_CELL:
			result.append(best)
	# Start with the side of this district the army can approach first.
	var first := 0
	for index: int in range(1, result.size()):
		if origin.distance_squared_to(result[index]) < origin.distance_squared_to(result[first]):
			first = index
	if first != 0:
		var entry: Vector2i = result.pop_at(first)
		result.push_front(entry)
	return result


func retask_expedition(ids: Array, units: Dictionary, region: int, tick: int, terrain_retry: bool = false) -> void:
	var report: Dictionary = signals.get(str(region), {})
	var pending_report := not report.is_empty() and not bool(report["surveyed"])
	var active_here := false
	var available: Array[Dictionary] = []
	for id: String in ids:
		var unit: Dictionary = units.get(id, {})
		if unit.is_empty() or unit["duty"] != "raid" or not has_assignment(unit) or is_assault_task(unit):
			continue
		var task: Dictionary = unit["expedition_task"]
		var same_region := int(task["region"]) == region
		if ongoing(unit) and same_region:
			active_here = true
			if not terrain_retry:
				# An ordinary patrol already investigating this office can accept
				# the paid report without throwing away the ground it inspected.
				if pending_report and int(task["revision"]) != int(report["revision"]):
					task["revision"] = report["revision"]
					task["retargeted"] = true
				continue
		var same_after_change := terrain_retry and same_region
		var ordinary: bool = pending_report and not task["retargeted"] and (not ongoing(unit) or int(task["revision"]) == 0)
		if (same_after_change or ordinary) and tick < int(task["deadline"]) \
				and not unit.has("field_site") and String(unit["siege"]).is_empty() \
				and (unit["swing"] as Dictionary).is_empty() and tick - int(unit["observed"]) >= Rules.MEMORY_TICKS:
			available.append(unit)
	if active_here and not terrain_retry:
		return
	var attempted: Dictionary = {}
	for lead: Dictionary in available:
		var section: String = lead["squad"]
		var prior: Dictionary = lead["expedition_task"]
		if attempted.has(section) or (active_here and int(prior["region"]) != region):
			continue
		attempted[section] = true
		var origin: Vector2i = lead["cell"]
		var route := survey_route(region, origin)
		if route.is_empty():
			continue
		if int(prior["region"]) == region and ongoing(lead):
			var old_route: Array = prior["route"]
			var new_probes := not route.all(func(point: Vector2i) -> bool: return point in old_route)
			# Removing an inaccessible branch may leave a strict subset of the
			# original survey. The next waypoint must still be reachable.
			if not pending_report or not new_probes:
				var current_point: Vector2i = old_route[int(prior["cursor"])]
				if current_point in route or (world.is_walkable(current_point)
						and world.ground_route_exists(origin, current_point, BODY_RADIUS)):
					continue
		var plan := {"region": region, "revision": report["revision"] if pending_report else prior["revision"],
			"route": route, "dispatch_lead": not pending_report and bool(prior.get("dispatch_lead", false))}
		for unit: Dictionary in available:
			if unit["squad"] != section:
				continue
			var old: Dictionary = unit["expedition_task"]
			assign(unit, plan, tick, pending_report or bool(old["retargeted"]))
			var current: Dictionary = unit["expedition_task"]
			current["deadline"] = old["deadline"]
			current["gate_retried"] = old.get("gate_retried", false)
			unit.erase("move_to")
			unit.erase("move_wait")
		return

func assign(unit: Dictionary, plan: Dictionary, tick: int, retargeted: bool) -> void:
	unit["expedition_task"] = {"region": plan["region"], "revision": plan["revision"],
		"route": plan["route"], "cursor": 0, "deadline": tick + MISSION_TICKS,
		"probe_at": tick + PROGRESS_TICKS, "probe_from": unit["position"], "arrived": -1,
		"entered": false, "incomplete": false, "done": plan["route"].is_empty(), "retargeted": retargeted,
		"verified": 0, "issued": tick, "result": "unreachable" if plan["route"].is_empty() else "assigned"}
	if plan.get("dispatch_lead", false):
		unit["expedition_task"]["dispatch_lead"] = true


func has_assignment(unit: Dictionary) -> bool:
	return unit.has("expedition_task")


func ongoing(unit: Dictionary) -> bool:
	return has_assignment(unit) and not unit["expedition_task"]["done"]


func searching(unit: Dictionary) -> bool:
	return ongoing(unit) and unit["expedition_task"]["entered"]


func completed(unit: Dictionary) -> bool:
	var task: Dictionary = unit.get("expedition_task", {})
	return task.get("result") == "surveyed"


func recover_section(lead: Dictionary, ids: Array, units: Dictionary, tick: int) -> void:
	var prior: Dictionary = lead.get("expedition_task", {})
	var origin: Vector2i = lead["cell"]
	var previous_region := int(prior.get("region", -1))
	var candidates: Array[int] = open_regions()
	for region: int in ordinary_regions(origin):
		if region not in candidates:
			candidates.append(region)
	# Prefer an unfinished paid lead. Otherwise rotate the region we just failed
	# behind another reachable patrol, including a nearby office on this side.
	if previous_region in candidates and not candidates.is_empty() and previous_region not in open_regions():
		candidates.erase(previous_region)
		candidates.append(previous_region)
	var plans: Array[Dictionary] = []
	for region: int in candidates:
		var report: Dictionary = signals.get(str(region), {})
		var revision := int(report.get("revision", 0)) if not report.get("surveyed", false) else 0
		if append_plan(plans, region, origin, revision):
			break
	if plans.is_empty():
		return
	for id: String in ids:
		var unit: Dictionary = units.get(id, {})
		if unit.get("duty") != "raid" or unit["squad"] != lead["squad"] or ongoing(unit) or completed(unit):
			continue
		if unit.has("field_site") or not String(unit["siege"]).is_empty() or not unit["swing"].is_empty():
			continue
		assign(unit, plans[0], tick, false)
		unit.erase("local_patrol")
		unit.erase("move_to")
		unit.erase("move_wait")


func investigate(unit: Dictionary, tick: int) -> Variant:
	var task: Dictionary = unit["expedition_task"]
	var current: Vector2i = unit["cell"]
	var position: Vector3 = unit["position"]
	if unit.has("march_exit"):
		if world.camp_contains(current):
			if stalled(task, position, tick) and choose_alternative_gate(unit, current):
				task["gate_retried"] = true
			return unit["march_exit"]
		unit.erase("march_exit")
		reset_progress(task, position, tick)
	if not ongoing(unit):
		return null
	if tick >= int(task["deadline"]):
		finish(task, false, "search_timeout")
		return null
	if not task["entered"] and region_at(current) == int(task["region"]) and not world.camp_contains(current):
		task["entered"] = true
	var route: Array = task["route"]
	var retired: Vector2i = unit.get("retired_site", Rules.NO_CELL)
	while int(task["cursor"]) < route.size():
		var cell: Vector2i = route[int(task["cursor"])]
		var near_retired := retired != Rules.NO_CELL and absi(cell.x - retired.x) + absi(cell.y - retired.y) <= 1
		if not near_retired:
			var target := world.center(cell)
			if world.is_walkable(cell) and Rules.planar_distance_squared(position, target) <= 0.34 ** 2:
				if int(task["arrived"]) < 0:
					task["arrived"] = tick
				if tick < int(task["arrived"]) + SEARCH_PAUSE:
					return target
				task["verified"] = int(task.get("verified", 0)) + 1
			elif not stalled(task, position, tick):
				task["arrived"] = -1
				return target
			elif is_assault_task(unit) and world.is_walkable(cell) \
					and not world.ground_route_exists(current, cell, BODY_RADIUS) \
					and world.ground_route_exists(current, cell, BODY_RADIUS, 0, true):
				# The movement layer still has to break or legally go around the barrier.
				task["arrived"] = -1
				return target
			else:
				# A blocked or crowded waypoint is skipped, without declaring
				# that the district was inspected. Reuse a reachable planned point.
				task["incomplete"] = true
				task["cursor"] = int(task["cursor"]) + 1
				var radius := float(Rules.ENEMIES[unit["kind"]]["radius"]) * 0.72
				while int(task["cursor"]) < route.size():
					var alternative: Vector2i = route[int(task["cursor"])]
					if world.is_walkable(alternative) and world.ground_route_exists(current, alternative, radius):
						break
					task["cursor"] = int(task["cursor"]) + 1
				reset_progress(task, position, tick)
				continue
		task["cursor"] = int(task["cursor"]) + 1
		reset_progress(task, position, tick)
	finish(task, task["entered"] and not task["incomplete"] and int(task.get("verified", 0)) > 0)
	return null


func choose_alternative_gate(unit: Dictionary, current: Vector2i) -> bool:
	var exits := world.camp_exit_cells()
	if exits.size() < 2:
		return false
	var forward := Vector2i(signi(exits[1].x - exits[0].x), 0)
	var previous := world.cell_at(unit["march_exit"])
	for lane: Vector2i in world.camp_gate_cells():
		var outside := lane + forward
		if outside != previous and world.is_walkable(outside) and world.ground_route_exists(current, outside, BODY_RADIUS):
			unit["march_exit"] = world.center(outside)
			return true
	return false


func stalled(task: Dictionary, position: Vector3, tick: int) -> bool:
	if tick < int(task["probe_at"]):
		return false
	var failed := Rules.planar_distance_squared(position, task["probe_from"]) < 0.35 ** 2
	reset_progress(task, position, tick)
	return failed


func reset_progress(task: Dictionary, position: Vector3, tick: int) -> void:
	task["probe_at"] = tick + PROGRESS_TICKS
	task["probe_from"] = position
	task["arrived"] = -1


func finish(task: Dictionary, surveyed: bool, failure: String = "incomplete_search") -> void:
	task["done"] = true
	task["result"] = "surveyed" if surveyed else failure
	var report: Dictionary = signals.get(str(int(task["region"])), {})
	if surveyed and not report.is_empty() and int(report["revision"]) == int(task["revision"]):
		report["surveyed"] = true
