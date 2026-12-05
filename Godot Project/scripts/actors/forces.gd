extends RefCounted

const OfficeText := preload("res://scripts/ui/office_text.gd")

const WorldScript := preload("res://scripts/world/world.gd")
const Content := preload("res://scripts/progression/progression_content.gd")

const Rules := preload("res://scripts/combat/combat_rules.gd")
const ShotFeel := preload("res://scripts/combat/shot_feel.gd")
const Flight := preload("res://scripts/core/evacuation.gd")
const ExpeditionStrategy := preload("res://scripts/actors/expedition_strategy.gd")
const PLAN_TICKS := 4
const MAX_MOTION_STEP := 0.0599
const NO_SIDESTEPS: Array[Basis] = []
const EMPTY_BUCKET := {}
const MAX_BLOCKER_CACHE := 512
const SIGHT_SECTOR_SIZE := 4
const SIGHT_CANDIDATE_PADDING := ceili(Rules.VISION_RADIUS + 0.52)
const TERRAIN_BODY_SCALE := 0.72
const SOIL_HAND_REACH := 0.27
const SOIL_CONTACT_MARGIN := 0.03
const CAMP_ALARM_QUIET_TICKS := 1000
const SEARCH_TICKS := 240
const DISTRICT_REPORT_TICKS := 1600
const ASSAULT_REVIEW_TICKS := 125
const FORT_MEMORY_TICKS := 3200
const APPROACH_RECHECK_TICKS := 290
const SIEGE_RETRY_TICKS := 320
const CROWD_RETRY_TICKS := 42
const CROWD_DETOUR_TICKS := 95
const LANE_RETRY_TICKS := 45
const LANE_SETTLE_TICKS := 105
enum MotionResult { BLOCKED, YIELDED, ADVANCED }
const PATROL_PROGRESS_TICKS := 190
const LOCAL_PATROL_RADIUS := 3
const RANGED_LEAD_LIMIT := 2.4
const RANGED_AIM_ADJUSTMENT := 1.05
const REPORT_REACH := 12.0
const SPAWN_RULES_VERSION := 1
const RESTORE_REPAIR_RADIUS := 3
const FIELD_PATROL_LIMIT := 36
const EVENT_GUARD_LIMIT := 5
const FIRST_RAID_WAIT_TICKS := 7000
const REGULAR_RAID_SIZES: Array[int] = [25, 35, 45, Rules.RAIDER_LIMIT]

var game
var diagnostics
var _world: WorldScript
var units: Dictionary = {}
# Keys inside each cell are unit IDs in movement order. The values are the live unit records.
var buckets: Dictionary = {}
# Each row lists only occupied columns in the original left-to-right search order.
var _occupied_columns: Array[Array] = []
var camp: Dictionary = {}
var waves: Dictionary = {}
var reports: Dictionary = {}
var strategy := ExpeditionStrategy.new()
var patrol_routes: Dictionary = {}
var boss_site: Dictionary = {}
var rally: Array[Vector2i] = []
var attacks: Dictionary = {}
var squad_notice: Dictionary = {}
var killed: Dictionary = {}
var path_cache: Dictionary = {}
var _assault_review_at := -1
var _breach_attack_leaders: Dictionary = {}
var blocker_cache: Dictionary = {}
var blocker_revision := -1
var _siege_aim_cache: Dictionary = {}
var _siege_aim_revision := -1
var route_ids: Array[String] = []
var rng := RandomNumberGenerator.new()
var status_cache: Dictionary = {}
var lone_demon := ""
var _stepping := false
var _player_position := Vector3.ZERO
var _sight_candidates_revision := -1
var _sight_sources: Array = []
var _sight_sectors: Dictionary = {}
var _step_tick := 0
var _largest_body := 0.0
var _standing_blocker_position := Vector3.ZERO
var _standing_blocker_clearance_squared := 0.0
var _profiled_wave_arrivals: Dictionary = {}
var _unboosted_moves_on_even_ticks := false
var spawn_failure := ""
var _camp_route: Array[Vector2i] = []
var _camp_route_revision := -1
var _camp_birth_cells: Array[Vector2i] = []
var failed_restore: Dictionary = {}
var spawn_migrations: Array = []
var _sidestep_left: Array[Basis] = [Basis(Vector3.UP, 0.75), Basis(Vector3.UP, -0.75), Basis(Vector3.UP, 1.55)]
var _sidestep_right: Array[Basis] = [Basis(Vector3.UP, -0.75), Basis(Vector3.UP, 0.75), Basis(Vector3.UP, -1.55)]


func setup(owner, run: Dictionary) -> void:
	game = owner
	_world = owner.world
	_siege_aim_cache.clear()
	strategy.setup(_world)
	_reset_occupied_columns()
	for traits: Dictionary in Rules.ENEMIES.values():
		_largest_body = maxf(_largest_body, float(traits["radius"]))
	_unboosted_moves_on_even_ticks = Rules.WATER_MULTIPLIER <= 1.0
	for traits: Dictionary in Rules.ENEMIES.values():
		if float(traits["speed"]) > 3.0:
			_unboosted_moves_on_even_ticks = false
			break
	rng.seed = int(run.get("map_seed", run.get("seed", 12))) ^ (int(run.get("tier", 1)) * 0x10191) ^ 0x45535444
	var tier := clampi(int(run.get("tier", 1)), 1, 3)
	var center: Vector3 = _world.camp_position()
	var cell: Vector2i = _world.cell_at(center)
	var max_hp: float = Rules.CAMP_HEALTH[tier - 1]
	camp = {"cell": cell, "position": center, "hp": max_hp, "max_hp": max_hp, "phase": "muster", "start": game.tick,
		"next_at": game.tick + Rules.FIRST_PRODUCTION, "rest_until": 0, "production_block": "", "serial": 0,
		"emergency": false, "responded": false, "signal_released": false, "frenzy": false,
		"fifty": false, "raid": [], "wave_number": 0, "quiet_since": game.tick, "departed": 0, "last_release": 0, "supply_used": 0,
		"raid_exits": {}, "raid_retry_at": 0, "rest_started_at": -1, "rest_shortened_at": -1,
		"scouts": [], "scout_check_at": game.tick, "known_site": {}, "site_history": {}, "queue": [], "alarm": {}}
	register_camp()
	find_rally()
	seed_patrols()
	camp_patrol_route()
	if _world.has_method("red_zones"):
		for site: Dictionary in _world.red_zones():
			if site["kind"] != "siege_boss":
				continue
			var position: Vector3 = _world.center(site["cell"])
			var warden := spawn_enemy("boss", "red_zone", "sleeping", position, String(site["id"]), true)
			if not warden.is_empty():
				boss_site = {"id": site["id"], "kind": site["kind"], "cell": site["cell"], "zone": site["zone"],
					"reward_ids": site["reward_ids"], "alert_cells": site["alert_cells"], "unit": warden["id"]}
			break
	update_run(run)


func register_camp() -> void:
	if camp_alive():
		_world.set_building(camp["cell"], "camp", true, false, false)


func find_rally() -> void:
	rally = _world.camp_staging_cells()
	_camp_birth_cells = _world.camp_production_cells()


func seed_patrols() -> void:
	var budget := FIELD_PATROL_LIMIT
	var frontier := _world.recipe_version() >= WorldScript.Layout.FRONTIER_RECIPE_VERSION
	var slot := 0
	for site: Dictionary in _world.patrol_sites():
		var cell: Vector2i = site["cell"]
		var group := String(site["id"])
		var steps: Array = site.get("waypoints", [])
		var event_guard := int(site.get("zone", 1)) == 4
		var separate_quota := frontier and event_guard
		var available := EVENT_GUARD_LIMIT if separate_quota else budget
		if steps.size() < 2 or available <= 0:
			continue
		patrol_routes[group] = steps
		route_ids.append(group)
		var roles: Array = site.get("roles", [])
		if roles.is_empty():
			roles = ["soldier", "soldier", "soldier"]
		for role: String in roles:
			if available <= 0:
				break
			var kind := canonical_kind(role)
			var source := "event_guard" if event_guard else "patrol"
			var context := {"anchor": cell, "route": steps}
			var point := open_position(cell, kind, 2, source, "patrol", context)
			if point == Rules.DEFAULT_POSE:
				continue
			var unit := spawn_enemy(kind, source, "patrol", point, group, false, context)
			if not unit.is_empty():
				unit["route_index"] = slot % steps.size()
				available -= 1
				slot += 1
		if not separate_quota:
			budget = available


func canonical_kind(kind: String) -> String:
	if Rules.ENEMIES.has(kind):
		return kind
	if kind in ["breaker", "breacher", "elite"]:
		return "heavy"
	return "soldier"


func camp_alive() -> bool:
	return float(camp.get("hp", 0.0)) > 0.0


func camp_point() -> Vector3:
	var p: Vector3 = camp.get("position", Vector3.ZERO)
	return p + Vector3.UP * 0.54


func campaign_cell(cell: Vector2i) -> bool:
	return (camp_alive() and cell == camp["cell"]) or (not boss_site.is_empty() and cell == boss_site["cell"] and units.has(boss_site.get("unit", "")))


func spawn_enemy(kind: String, source: String, duty: String, position: Vector3, squad: String,
		sleeping: bool = false, context: Dictionary = {}) -> Dictionary:
	if units.size() >= Rules.LIVING_LIMIT or (kind != "demon" and units.size() >= Rules.LIVING_LIMIT - 1 and not demon_alive()):
		spawn_failure = "active_capacity"
		return {}
	spawn_failure = spawn_reason(kind, source, duty, position, context)
	if not spawn_failure.is_empty():
		return {}
	var def: Dictionary = Rules.ENEMIES[kind]
	var cell: Vector2i = _world.cell_at(position)
	var id: String = game.next_id("enemy")
	var rank := 1.0 + 0.12 * float(maxi(0, int(game.run_ref.get("tier", 1)) - 1))
	var base_health := float(def["hp"]) * rank
	var boosted := bool(camp.get("frenzy", false)) and kind not in ["demon", "boss"]
	var max_health := base_health * Rules.CAMP_FRENZY if boosted else base_health
	var ordinal := int(game.serial)
	var data := {"id": id, "kind": kind, "source": source, "squad": squad, "duty": duty, "sleeping": sleeping,
		"position": position, "home": position, "cell": cell, "hp": max_health, "max_hp": max_health, "base_hp": base_health,
		"boosted": boosted, "born": game.tick, "serial": ordinal, "value": mini(3, int(def["gold"])),
		"observed": -Rules.MEMORY_TICKS * 10, "last_seen": position, "visible_at": -1, "noticed": -1, "anger": false,
		"next_look": game.tick + posmod(ordinal - int(game.tick), Rules.VISION_TICKS), "last_strike": -10000, "player_hits": 0,
		"target": "", "goal": position, "route_index": 0, "patrol_wait": game.tick,
		"recover_until": 0, "swing": {}, "slow_until": 0, "fire_next": -1, "fire_until": -1,
		"search_index": 0, "searching": false, "fear_until": 0, "carry": "", "siege": "", "phase": "sleeping" if sleeping else "active"}
	units[id] = data
	if kind == "demon":
		lone_demon = id
	index(data)
	return data


func spawn_reason(kind: String, source: String, duty: String, point: Vector3, context: Dictionary = {}) -> String:
	if not point.is_finite():
		return "no_support"
	var traits: Dictionary = Rules.ENEMIES[kind]
	var cell: Vector2i = _world.cell_at(point)
	var radius := float(traits["radius"])
	var terrain_radius := radius * TERRAIN_BODY_SCALE
	var reason: String = _world.ground_spawn_reason(point, terrain_radius)
	if not reason.is_empty():
		return reason
	if source == "camp" and duty in ["garrison", "defense"] and not _world.camp_contains(cell):
		return "outside_camp"
	if source == "camp" and cell == camp["cell"] and camp_alive():
		return "blocked_building"
	if context.get("offscreen", false) and (_world.is_position_visible(point)
			or Rules.planar_distance_squared(point, game.player_point(game.run_ref)) < 64.0):
		return "visible_entry"
	if not spawn_has_route(kind, source, cell, context):
		return "unreachable_entry"
	if space_left(cell) < int(traits["cells"]):
		return "cell_capacity"
	var player: Vector3 = _player_position if _stepping else game.player_point(game.run_ref)
	if absf(player.y - point.y) < 0.42 and Rules.planar_distance_squared(player, point) < (Rules.PLAYER_RADIUS + terrain_radius) ** 2:
		return "player_overlap"
	if not can_stand(point, radius, ""):
		return "occupied"
	return ""


func spawn_has_route(kind: String, source: String, cell: Vector2i, context: Dictionary) -> bool:
	var radius := float(Rules.ENEMIES[kind]["radius"]) * TERRAIN_BODY_SCALE
	var anchor: Vector2i = context.get("anchor", cell)
	if anchor != cell and not _world.ground_route_exists(anchor, cell, radius):
		return false
	if context.has("route"):
		var route: Array = context["route"]
		if route.size() < 2 or not _world.ground_route_exists(cell, route[0], radius):
			return false
		for i: int in range(1, route.size()):
			if not _world.ground_route_exists(route[i - 1], route[i], radius):
				return false
	if source in ["event_guard", "red_zone"]:
		return _world.ground_route_exists(_world.cell_at(_world.spawn_position()), cell, Rules.PLAYER_RADIUS, 4)
	if context.has("landing"):
		var grade := 4 if float(Rules.ENEMIES[kind]["dig"]) > 0.0 else 0
		return _world.ground_route_exists(cell, context["landing"], radius, grade, true)
	return true


func demon_alive() -> bool:
	return not lone_demon.is_empty()


func open_position(origin: Vector2i, kind: String, extra: int = 0, source: String = "", duty: String = "",
		context: Dictionary = {}) -> Vector3:
	spawn_failure = "no_support"
	for ring: int in range(extra + 1):
		for z: int in range(-ring, ring + 1):
			for x: int in range(-ring, ring + 1):
				if maxi(absi(x), absi(z)) != ring:
					continue
				var cell := origin + Vector2i(x, z)
				var point := free_point(cell, kind, source, duty, context)
				if point != Rules.DEFAULT_POSE:
					return point
	return Rules.DEFAULT_POSE


func free_point(cell: Vector2i, kind: String, source: String = "", duty: String = "", context: Dictionary = {}) -> Vector3:
	if not _world.inside(cell):
		spawn_failure = "no_support"
		return Rules.DEFAULT_POSE
	var floor: Vector3 = _world.center(cell)
	var offsets: Array[Vector2] = [Vector2.ZERO, Vector2(-0.29, -0.29), Vector2(0.28, 0.29), Vector2(0.29, -0.28),
		Vector2(-0.28, 0.29), Vector2(-0.32, 0.0), Vector2(0.0, -0.32), Vector2(0.33, 0.0), Vector2(0.0, 0.32)]
	var start := 0 if int(Rules.ENEMIES[kind]["cells"]) >= 8 else rng.randi_range(0, offsets.size() - 1)
	var ordinal := 0
	var last := offsets.size() - 1
	while ordinal <= last:
		var offset := offsets[(ordinal + start) % offsets.size()]
		var point := floor + Vector3(offset.x, 0.0, offset.y)
		point.y = float(_world.height_at(point))
		spawn_failure = spawn_reason(kind, source, duty, point, context)
		if spawn_failure.is_empty():
			return point
		# Every offset is in this cell. Still evaluate the last one for its terrain or visibility reason.
		if spawn_failure == "cell_capacity" and ordinal < last:
			ordinal = last
		else:
			ordinal += 1
	return Rules.DEFAULT_POSE


func _reset_occupied_columns() -> void:
	_occupied_columns = []
	_occupied_columns.resize(_world.height)
	for row: int in _world.height:
		_occupied_columns[row] = []


func index(unit: Dictionary) -> void:
	var cell: Vector2i = unit["cell"]
	var occupants: Variant = buckets.get(cell)
	if occupants == null:
		buckets[cell] = {unit["id"]: unit}
		var columns := _occupied_columns[cell.y]
		columns.insert(columns.bsearch(cell.x), cell.x)
	else:
		occupants[unit["id"]] = unit


func unindex(unit: Dictionary) -> void:
	var cell: Vector2i = unit["cell"]
	var occupants: Variant = buckets.get(cell)
	if occupants == null:
		return
	occupants.erase(unit["id"])
	if occupants.is_empty():
		buckets.erase(cell)
		var columns := _occupied_columns[cell.y]
		columns.remove_at(columns.bsearch(cell.x))


func space_left(cell: Vector2i) -> int:
	var occupants: Dictionary = buckets.get(cell, EMPTY_BUCKET)
	var used := 0
	for id: String in occupants:
		var unit: Dictionary = occupants[id]
		used += int(Rules.ENEMIES[unit["kind"]]["cells"])
	return Rules.CELL_CAPACITY - used


func nearby(point: Vector3, distance: float) -> Array[Dictionary]:
	var cell: Vector2i = _world.cell_at(point)
	var radius := ceili(distance)
	var limit := distance * distance
	var result: Array[Dictionary] = []
	var left := cell.x - radius
	var right := cell.x + radius
	for z: int in range(maxi(0, cell.y - radius), mini(_occupied_columns.size(), cell.y + radius + 1)):
		var columns := _occupied_columns[z]
		for column_index: int in range(columns.bsearch(left), columns.size()):
			var x: int = columns[column_index]
			if x > right:
				break
			var occupants: Dictionary = buckets[Vector2i(x, z)]
			for id: String in occupants:
				var unit: Dictionary = occupants[id]
				if Rules.planar_distance_squared(point, unit["position"]) <= limit:
					result.append(unit)
	return result


func aim_position(unit: Dictionary) -> Vector3:
	var pos: Vector3 = unit["position"]
	return pos + Vector3.UP * float(Rules.ENEMIES[unit["kind"]]["height"]) * 0.64


func targetable(unit: Dictionary) -> bool:
	return float(unit["hp"]) > 0.0 and not bool(unit["sleeping"]) and unit["duty"] != "garrison"


func can_stand(point: Vector3, radius: float, id: String) -> bool:
	var reach := (radius + 0.40) * 0.63
	var maximum_clearance := (radius + _largest_body) * 0.63
	var maximum_distance := maximum_clearance * maximum_clearance if radius >= 0.0 else INF
	var left := floori(point.x - reach)
	var right := floori(point.x + reach) + 1
	for z: int in range(floori(point.z - reach), floori(point.z + reach) + 1):
		for x: int in range(left, right):
			var occupants: Dictionary = buckets.get(Vector2i(x, z), EMPTY_BUCKET)
			for occupant: String in occupants:
				if occupant == id:
					continue
				var other: Dictionary = occupants[occupant]
				var origin: Vector3 = other["position"]
				if absf(origin.y - point.y) >= 0.43:
					continue
				var dx := origin.x - point.x
				var dz := origin.z - point.z
				var distance := dx * dx + dz * dz
				if distance >= maximum_distance:
					continue
				var clearance := (float(Rules.ENEMIES[other["kind"]]["radius"]) + radius) * 0.63
				var clearance_squared := clearance * clearance
				if distance < clearance_squared:
					_standing_blocker_position = origin
					# Reuse only within the original bucket query's reach.
					_standing_blocker_clearance_squared = minf(clearance_squared, reach * reach)
					return false
	return true


func step(run: Dictionary) -> void:
	_player_position = game.player_point(run)
	_step_tick = int(game.tick)
	_stepping = true
	if _step_tick % 20 == 0 and camp["phase"] == "fighting":
		strategy.recheck_terrain(camp["raid"], units, _step_tick)
	step_camp(run)
	step_waves()
	if _step_tick % 20 == 0:
		assign_carriers(run)
	if _step_tick % 100 == 0:
		for group: String in squad_notice.keys():
			if _step_tick - int(squad_notice[group]["seen"]) >= Rules.MEMORY_TICKS + SEARCH_TICKS:
				squad_notice.erase(group)
	attacks.clear()
	var active := units.values()
	for unit: Dictionary in active:
		if not unit["swing"].is_empty():
			claim_active_swing(unit)
	for unit: Dictionary in active:
		# Damage can retire another member during this pass. The shared record
		# already has zero HP before it leaves the authoritative unit table.
		if float(unit["hp"]) <= 0.0 or bool(unit["sleeping"]):
			continue
		var burn_at := int(unit["fire_next"]) if Content.ELEMENTS_ENABLED else -1
		if burn_at >= 0 and _step_tick >= burn_at:
			var next_burn := _step_tick + Rules.FIRE_INTERVAL
			unit["fire_next"] = next_burn if next_burn <= int(unit["fire_until"]) else -1
			damage_enemy(unit["id"], 1.0, "fire", unit["position"], run)
			if float(unit["hp"]) <= 0.0:
				continue
		step_unit(unit, run)
	_stepping = false
	update_run(run)
	if diagnostics != null:
		diagnostics.sample(self, run)


func step_camp(run: Dictionary) -> void:
	if not camp_alive():
		return
	var t: int = game.tick
	update_camp_alarm()
	if camp["phase"] == "fighting":
		refresh_assault(run, t)
		if t >= int(camp.get("dispatch_at", 0)):
			camp["dispatch_at"] = t + DISTRICT_REPORT_TICKS
			var district := dispatch_district(run, t)
			if strategy.assault_region < 0 and district >= 0:
				strategy.redirect_dispatch(camp["raid"], units, district, t)
		update_raid_lifecycle(t)
	else:
		strategy.assault_region = -1
	if camp["phase"] == "rest" and t >= int(camp["rest_until"]):
		camp["phase"] = "muster"
	var roster := garrison(true)
	var required := next_raid_size()
	if t >= int(camp["next_at"]):
		produce_camp_units(roster, t, required)
	if not camp["alarm"].is_empty():
		return
	if camp["phase"] == "muster" and roster.size() >= required and first_raid_wait(t) == 0:
		# A previous-version save can already have more reserves than the
		# new quota. Leave everyone beyond this wave's roster in the camp.
		roster.resize(required)
		var route := camp_patrol_route()
		var goal: Vector3 = _world.center(route[0]) if not route.is_empty() else roster[0]["home"]
		for member: Dictionary in roster:
			assign_camp_patrol(member, route)
			if not reports.is_empty() and int(reports["seen"]) + Rules.MEMORY_TICKS > t:
				remember(member, reports["point"], int(reports["seen"]), String(reports.get("kind", "report")))
		depart(roster, goal, false, "raid", true)
		strategy.assign_expedition(roster, t, dispatch_district(run, t))
		_assault_review_at = t
		refresh_assault(run, t)
		camp["dispatch_at"] = t + DISTRICT_REPORT_TICKS
		if game.profile_timing:
			game.record_first_metric_tick("camp_first_regular_release_tick")
			var wave: String = "camp_regular_wave_%d" % camp["wave_number"]
			game.record_first_metric_tick(wave + "_release_tick")
			game.record_metric(wave + "_release_size", roster.size())
			if required == Rules.RAIDER_LIMIT and not game.metrics.has("camp_first_full_release_tick"):
				game.record_first_metric_tick("camp_first_full_release_tick")
				for member: Dictionary in roster:
					game.record_metric("camp_full_release_" + member["kind"])
		if required == Rules.RAIDER_LIMIT:
			camp["fifty"] = true
		game.alert(run, "raid_departed", camp["position"], OfficeText.line("第 %d 波驻军出征") % camp["wave_number"])
		return
	step_scouts(roster, t)


func refresh_assault(run: Dictionary, tick: int) -> void:
	if tick < _assault_review_at:
		return
	_assault_review_at = tick + ASSAULT_REVIEW_TICKS
	var point := confirmed_assault_point(tick)
	if float(run.get("hp", 0.0)) <= 0.0 or not point.is_finite():
		strategy.assault_region = -1
		return
	strategy.direct_assault(camp["raid"], units, point, tick)


func confirmed_assault_point(tick: int) -> Vector3:
	var fort: Dictionary = camp["known_site"]
	if not fort.is_empty() and not fort.has("cleared_at") and tick - int(fort["seen"]) < FORT_MEMORY_TICKS:
		return fort["point"]
	if reports.get("kind") == "report" and tick - int(reports["seen"]) < Rules.MEMORY_TICKS + SEARCH_TICKS:
		var observed: Vector3 = reports["point"]
		var region := ExpeditionStrategy.region_at(_world.cell_at(observed))
		if strategy.signals.has(str(region)):
			return observed
	return Vector3.INF


func dispatch_district(run: Dictionary, tick: int) -> int:
	if float(run.get("hp", 0.0)) <= 0.0 \
			or (not reports.is_empty() and tick - int(reports["seen"]) < Rules.MEMORY_TICKS):
		return -1
	# The command team receives only an office-sized district. Individual
	# units still need local sight or an ordinary verified combat report.
	var cell := _world.cell_at(_player_position if _stepping else game.player_point(run))
	return -1 if _world.camp_contains(cell) else ExpeditionStrategy.region_at(cell)


func next_raid_size() -> int:
	return REGULAR_RAID_SIZES[mini(int(camp["wave_number"]), REGULAR_RAID_SIZES.size() - 1)]


func first_raid_wait(tick: int) -> int:
	return maxi(0, int(camp["start"]) + FIRST_RAID_WAIT_TICKS - tick) if camp["wave_number"] == 0 else 0


func update_raid_lifecycle(tick: int) -> void:
	var settled := {}
	for id: String in camp["raid"]:
		var member: Dictionary = units.get(id, {})
		if strategy.completed(member) and not _world.camp_contains(member["cell"]):
			settled[member["squad"]] = member["expedition_task"]
	var active := false
	var recover := tick >= int(camp["raid_retry_at"])
	for id: String in camp["raid"]:
		var member: Dictionary = units.get(id, {})
		if member.get("duty") != "raid":
			continue
		var task: Dictionary = member.get("expedition_task", {})
		var section: Dictionary = settled.get(member["squad"], {})
		var survey_complete: bool = strategy.completed(member) or (not section.is_empty() and not task.is_empty() \
			and section["region"] == task["region"] and section["revision"] == task["revision"])
		var cleared_site := int(member.get("last_field_site", {}).get("cleared_at", -1)) >= int(camp["quiet_since"])
		var contact_pending := raid_contact_pending(member, tick)
		if not contact_pending and (cleared_site or (survey_complete and not _world.camp_contains(member["cell"]))):
			retire_raid_member(member)
			continue
		active = true
		if recover and not contact_pending and not strategy.ongoing(member) and not _world.camp_contains(member["cell"]):
			camp["raid_retry_at"] = tick + ExpeditionStrategy.TERRAIN_RETRY_TICKS
			recover = false
			strategy.recover_section(member, camp["raid"], units, tick)
	if not active:
		camp["phase"] = "rest"
		camp["rest_until"] = tick + Rules.REST_TICKS
		camp["rest_started_at"] = tick
		camp["rest_shortened_at"] = -1


func retire_raid_member(member: Dictionary) -> void:
	# Survivors keep their expedition squad identity and patrol their own district.
	# Only real later reserves may fill the next muster.
	member["duty"] = "patrol"
	var task: Dictionary = member.get("expedition_task", {})
	var route: Array = task.get("route", [])
	if not route.is_empty():
		member["site_patrol"] = route
		var nearest := 0
		var from: Vector2i = member["cell"]
		for index: int in range(1, route.size()):
			if from.distance_squared_to(route[index]) < from.distance_squared_to(route[nearest]):
				nearest = index
		member["route_index"] = nearest
	member.erase("raid_unchecked")
	member.erase("move_to")
	member.erase("march_exit")


func raid_contact_pending(unit: Dictionary, tick: int) -> bool:
	if raid_fighting(unit, tick):
		return true
	var task: Dictionary = unit.get("expedition_task", {})
	if strategy.is_assault_task(unit) and tick < int(task.get("deadline", 0)):
		return true
	if tick - int(unit["observed"]) < Rules.MEMORY_TICKS + SEARCH_TICKS and int(unit["search_index"]) < 8:
		return true
	var site: Dictionary = game.structures.by_id.get(unit["siege"], {})
	return not site.is_empty() and Rules.planar_distance_squared(unit["position"], _world.center(site["cell"])) <= (Rules.VISION_RADIUS + 2.0) ** 2


func raid_fighting(unit: Dictionary, tick: int) -> bool:
	return not (unit["swing"] as Dictionary).is_empty() or unit.has("charge") or bool(unit.get("holds_target", false)) \
		or (int(unit["visible_at"]) >= 0 and tick - int(unit["visible_at"]) < Rules.VISION_TICKS)


func produce_camp_units(roster: Array[Dictionary], tick: int, required: int) -> void:
	var queued: Array = camp["queue"]
	var burst := bool(camp["emergency"]) or int(camp["wave_number"]) > 0
	var reserve_limit := required if camp["alarm"].is_empty() else Rules.RAIDER_LIMIT
	var room := maxi(0, reserve_limit - roster.size())
	if queued.is_empty():
		for order: int in mini(Rules.RESERVE_BURST if burst else 1, room):
			queued.append(next_camp_kind(order))
	var reason := "reserve_full" if room <= 0 else ""
	var normal := ordinary_alive()
	for attempt: int in mini(queued.size(), room):
		if normal >= Rules.NORMAL_LIMIT:
			reason = "active_capacity"
			break
		var kind: String = queued.front()
		var point := find_rally_slot(kind)
		if point == Rules.DEFAULT_POSE:
			reason = spawn_failure
			break
		var soldier := spawn_enemy(kind, "camp", "garrison", point, "camp.reserve")
		if soldier.is_empty():
			reason = spawn_failure
			break
		queued.pop_front()
		camp["serial"] = int(camp["serial"]) + 1
		normal += 1
		if camp["alarm"].is_empty():
			roster.append(soldier)
		else:
			assign_defender(soldier, false)
			if game.profile_timing:
				game.record_metric("camp_defense_newborn")
		if game.profile_timing:
			game.record_metric("camp_born_" + kind)
	camp["production_block"] = reason
	if game.profile_timing and not reason.is_empty():
		game.record_metric("camp_production_" + reason)
	camp["next_at"] = tick + (35 if not reason.is_empty() else (Rules.RESERVE_PRODUCTION if burst else Rules.FIRST_PRODUCTION))


func step_scouts(roster: Array, tick: int) -> void:
	if roster.size() < Rules.CAMP_SCOUT_SIZE or not camp["scouts"].is_empty() or tick < int(camp["scout_check_at"]):
		return
	camp["scout_check_at"] = tick + Rules.CAMP_SCOUT_CHECK_TICKS
	var search := camp_patrol_route()
	if search.size() < 2:
		return
	var team: Array[String] = []
	var squad: String = game.next_id("scout")
	for index: int in range(Rules.CAMP_SCOUT_SIZE):
		var member: Dictionary = roster[index]
		member["duty"] = "patrol"
		member["squad"] = squad
		assign_camp_patrol(member, search)
		member["patrol_wait"] = tick
		team.append(member["id"])
	camp["scouts"] = team
	game.record_metric("camp_scouts_dispatched", float(team.size()))


func camp_patrol_route() -> Array[Vector2i]:
	if _camp_route_revision == _world.terrain_revision:
		return _camp_route
	_camp_route_revision = _world.terrain_revision
	_camp_route = _world.camp_exit_cells()
	if _camp_route.is_empty():
		return _camp_route
	var from: Vector2i = _camp_route.back()
	var radius := float(Rules.ENEMIES["heavy"]["radius"]) * TERRAIN_BODY_SCALE
	var candidates: Array[Vector2i] = []
	# Ground reachability is bidirectional. Keep the camp-side origin as the
	# shared cache destination so all candidates reuse one reachable component.
	if not _world.camp_gate_cells().is_empty():
		var gate: Vector2i = _camp_route[0]
		var forward := Vector2i(signi(from.x - gate.x), 0)
		var side := Vector2i(-forward.y, forward.x)
		for offset: Vector2i in [forward * 4, forward * 3 + side * 3, forward * 3 - side * 3, forward * 2]:
			var cell := from + offset
			if _world.is_walkable(cell) and not _world.camp_contains(cell) and _world.ground_route_exists(cell, from, radius, 0, true):
				_camp_route.append(cell)
				if _camp_route.size() >= 5:
					return _camp_route
	for route: Array in patrol_routes.values():
		if _world.zone_at(route[0]) >= 4:
			continue
		for cell: Vector2i in route:
			if not _world.camp_contains(cell) and cell not in candidates:
				candidates.append(cell)
	candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return from.distance_squared_to(a) < from.distance_squared_to(b))
	for cell: Vector2i in candidates:
		if cell not in _camp_route and _world.ground_route_exists(cell, from, radius, 0, true):
			_camp_route.append(cell)
			if _camp_route.size() >= 5:
				break
	return _camp_route


func assign_camp_patrol(unit: Dictionary, route: Array[Vector2i]) -> void:
	var exits := _world.camp_exit_cells()
	var lanes := _world.camp_gate_cells()
	var external: Array[Vector2i] = []
	for cell: Vector2i in route:
		if not _world.camp_contains(cell):
			external.append(cell)
	if external.is_empty() and not exits.is_empty():
		external.append(exits.back())
	if not external.is_empty():
		unit["site_patrol"] = external
		unit["route_index"] = int(unit["serial"]) % external.size()
	if not lanes.is_empty() and exits.size() > 1:
		var gate: Vector2i = exits[0]
		var outer: Vector2i = exits[1]
		var forward := Vector2i(signi(outer.x - gate.x), 0)
		var current: Vector2i = unit["cell"]
		var lane: Vector2i = lanes[0]
		var smallest := absi(current.y - lane.y)
		# Adjacent parallel mouths do not benefit from soldiers crossing
		# their own column before they reach the opening.
		for candidate: Vector2i in lanes:
			var distance := absi(current.y - candidate.y)
			if distance < smallest:
				smallest = distance
				lane = candidate
		var outside := lane + forward
		unit["march_exit"] = _world.center(outside if _world.is_walkable(outside) else outer)
	elif not exits.is_empty():
		unit["march_exit"] = _world.center(exits[0])


func garrison(at_camp: bool = false) -> Array[Dictionary]:
	var troops: Array[Dictionary] = []
	for body: Dictionary in units.values():
		if body["source"] == "camp" and body["duty"] == "garrison" and (not at_camp or reserve_present(body)):
			troops.append(body)
	return troops


func reserve_present(body: Dictionary) -> bool:
	return not bool(body["sleeping"]) and float(body["hp"]) > 0.0 and _world.camp_contains(body["cell"])


func ordinary_alive() -> int:
	var count := 0
	for body: Dictionary in units.values():
		if body["source"] not in ["pioneer", "main", "demon"]:
			count += 1
	return count


func living_counts() -> Dictionary:
	var sleeping := 0
	var gathering := 0
	for body: Dictionary in units.values():
		if body["sleeping"]:
			sleeping += 1
		elif body["duty"] == "garrison":
			gathering += 1
	return {"living": units.size(), "garrison": gathering, "sleeping": sleeping, "active": units.size() - gathering - sleeping}


func find_rally_slot(kind: String) -> Vector3:
	var required := int(Rules.ENEMIES[kind]["cells"])
	var best := Rules.DEFAULT_POSE
	var best_slots := required - 1
	spawn_failure = "camp_space"
	for cell: Vector2i in _camp_birth_cells:
		var available := space_left(cell)
		if available <= best_slots:
			continue
		var point := free_point(cell, kind, "camp", "garrison")
		if point != Rules.DEFAULT_POSE:
			# A full cluster of waiting reserves can otherwise close a movement
			# cell while the preceding group is still marching out.
			if available == Rules.CELL_CAPACITY:
				return point
			best = point
			best_slots = available
	return best


func next_camp_kind(queued: int = 0) -> String:
	var next := int(camp["serial"]) + 1 + queued
	var stage := floori(float(game.tick - int(camp["start"])) / Rules.CAMP_PHASE_TICKS) + clampi(int(game.run_ref.get("tier", 1)) - 1, 0, 2)
	var vulnerable := float(camp["hp"]) < float(camp["max_hp"]) * 0.5
	if (stage > 0 or vulnerable) and next % (7 if vulnerable else 11) == 0:
		return "heavy"
	if (stage > 0 or vulnerable) and next % (9 if vulnerable else 13) == 0:
		return "ranged"
	if (stage > 0 or vulnerable) and next % (3 if vulnerable else 5) == 0:
		return "medium"
	return "soldier"


func depart(roster: Array, point: Vector3, angry: bool, duty: String, advance_camp: bool) -> void:
	var ids: Array[String] = []
	var group: String = game.next_id(duty)
	for unit: Dictionary in roster:
		if unit["duty"] != "garrison":
			continue
		unit["duty"] = duty
		unit["squad"] = group
		unit["goal"] = point
		unit.erase("local_patrol")
		if duty == "evac":
			unit["event_goal"] = point
		elif advance_camp and duty == "raid":
			unit["raid_unchecked"] = (unit.get("site_patrol", []) as Array).duplicate()
		unit.erase("alarm")
		unit.erase("alarm_until")
		unit["anger"] = angry
		unit["noticed"] = game.tick
		ids.append(unit["id"])
	if ids.is_empty():
		return
	camp["departed"] = int(camp["departed"]) + ids.size()
	camp["last_release"] = ids.size()
	if advance_camp:
		camp["phase"] = "fighting"
		camp["raid"] = ids
		camp["raid_exits"] = {}
		camp["raid_retry_at"] = game.tick
		camp["wave_number"] = int(camp["wave_number"]) + 1
		camp["quiet_since"] = game.tick


func release_garrison(target: Vector3) -> int:
	if not camp_alive() or camp["signal_released"]:
		return 0
	camp["signal_released"] = true
	var actual := garrison()
	depart(actual, target, false, "evac", false)
	report_disturbance(target, target)
	return actual.size()


func damage_camp(amount: float, origin: Vector3, run: Dictionary, source: String = "player", attacker_id: String = "",
		show_damage_text := true) -> void:
	if not camp_alive() or amount <= 0.0:
		return
	var maximum := float(camp["max_hp"])
	var actual := minf(amount, float(camp["hp"]))
	camp["hp"] = float(camp["hp"]) - actual
	if show_damage_text:
		game.visuals.damage_text(camp_point(), actual, game.tick, Color(1.0, 0.84, 0.58))
	if not camp_alive():
		camp["phase"] = "destroyed"
		camp["alarm"] = {}
		camp["queue"] = []
		game.alerts.clear_kind("raid_alerted")
		camp["production_block"] = "camp_destroyed"
		_world.clear_building(camp["cell"], "camp")
		set_frenzy(false)
		run["camp_destroyed"] = true
		game.alert(run, "camp_destroyed", camp["position"], OfficeText.line("敌营已毁，北站解锁"))
		game.credit(run, 8.0, "camp")
		for unit: Dictionary in units.values():
			if unit["source"] == "camp" and unit["duty"] in ["garrison", "defense", "returning"]:
				unit["duty"] = "patrol"
				unit.erase("local_defense")
				unit["site_patrol"] = camp_patrol_route()
				unit["goal"] = unit["home"]
		for item: Dictionary in run.get("items", {}).values():
			if item.get("location") == "stolen" and item.get("state", {}).get("camp_id") == "camp":
				release_item(item, camp["position"])
		return
	if float(camp["hp"]) < maximum * 0.10:
		set_frenzy(true)
	if camp["phase"] == "rest":
		var before := float(camp["rest_until"])
		camp["rest_until"] = maxf(float(game.tick), before - actual / maximum * 10000.0)
		if float(camp["rest_until"]) < before:
			camp["rest_shortened_at"] = game.tick
	refresh_camp_alarm(camp_point(), origin, source, attacker_id, run)


func refresh_camp_alarm(contact: Vector3, origin: Vector3, source: String, attacker_id: String, run: Dictionary) -> void:
	if not camp_alive():
		return
	var alarm: Dictionary = camp["alarm"]
	var first_hit := alarm.is_empty()
	if first_hit:
		alarm = {"started": game.tick, "last_engagement": -1, "squad": game.next_id("defense")}
		camp["alarm"] = alarm
	alarm["last_hit"] = game.tick
	var blocker := _world.trace_hostile_ray(contact, origin) if origin.is_finite() else {}
	var known := origin.is_finite() and blocker.is_empty()
	# Every hit keeps the alarm active. A blocked ray does not erase a recent
	# confirmed lead for the whole camp.
	if known or first_hit or alarm["source"] == "contact" or game.tick - int(alarm["seen"]) >= Rules.MEMORY_TICKS:
		alarm["point"] = origin if known else blocker.get("position", contact)
		alarm["source"] = source if known else "contact"
		alarm["id"] = attacker_id if known else ""
		alarm["seen"] = game.tick
	if game.profile_timing:
		game.record_metric("camp_alarm_started" if first_hit else "camp_alarm_refreshed")
	if not first_hit:
		return
	var angry := not bool(camp["responded"])
	camp["responded"] = true
	camp["emergency"] = true
	var mobilized := 0
	for unit: Dictionary in units.values():
		if unit["source"] == "camp" and float(unit["hp"]) > 0.0 \
				and (unit["duty"] in ["garrison", "returning"] or bool(unit.get("local_defense", false))) \
				and _world.camp_contains(unit["cell"]):
			assign_defender(unit, angry)
			mobilized += 1
	if mobilized > 0 and game.profile_timing:
		game.record_metric("camp_defense_mobilized", float(mobilized))
	game.alert(run, "raid_alerted", camp["position"], OfficeText.line("敌营进入防卫"))


func assign_defender(unit: Dictionary, angry: bool, local: bool = false) -> void:
	unit["duty"] = "defense"
	if local:
		unit["local_defense"] = true
		if game.profile_timing:
			game.record_metric("camp_local_defenders")
			game.record_first_metric_tick("camp_local_defense_first_tick")
	else:
		unit.erase("local_defense")
		unit["squad"] = camp["alarm"]["squad"]
	unit["defense_at"] = game.tick
	unit["defense_origin"] = unit["position"]
	unit["anger"] = angry
	unit["noticed"] = game.tick
	unit.erase("move_to")
	if game.profile_timing:
		game.record_first_metric_tick("camp_defense_first_response_tick")


func update_camp_alarm() -> void:
	var alarm: Dictionary = camp["alarm"]
	if alarm.is_empty() or game.tick - maxi(int(alarm["last_hit"]), int(alarm["last_engagement"])) < CAMP_ALARM_QUIET_TICKS:
		return
	camp["alarm"] = {}
	if game.profile_timing:
		game.record_metric("camp_alarm_cleared")


func set_frenzy(active: bool) -> void:
	if bool(camp["frenzy"]) == active:
		return
	camp["frenzy"] = active
	for unit: Dictionary in units.values():
		if unit["kind"] in ["demon", "boss"]:
			continue
		var ratio := float(unit["hp"]) / float(unit["max_hp"])
		unit["max_hp"] = float(unit["base_hp"]) * (Rules.CAMP_FRENZY if active else 1.0)
		unit["hp"] = ratio * float(unit["max_hp"])
		unit["boosted"] = active


func spawn_wave(kind: String, amount: int, point: Vector3) -> void:
	if not Rules.WAVE_BUDGETS.has(kind) or waves.has(kind) or amount <= 0:
		return
	var count := mini(amount, int(Rules.WAVE_BUDGETS[kind]))
	var entries: Array = []
	if kind == "demon":
		entries = [_world.cell_at(point)]
	else:
		entries = _world.perimeter_spawn_cells(_world.cell_at(point), game.player_point(game.run_ref), 3.0)
	var wave := {"kind": kind, "count": count, "spawned": 0, "killed": 0, "ids": [], "goal": point,
		"entries": entries, "entry_index": 0, "next_at": game.tick, "block_reason": "", "id": game.next_id("wave")}
	waves[kind] = wave
	step_waves()


func redirect_demon(origin: Vector3, earliest_tick: int) -> bool:
	var wave: Dictionary = waves.get("demon", {})
	if wave.is_empty() or int(wave["spawned"]) != 0 or demon_alive() or wave["block_reason"] not in ["entry_occupied", "no_entry"]:
		return false
	var cell: Vector2i = _world.cell_at(origin)
	if not _world.inside(cell) or not _world.is_walkable(cell) or _world.is_landing_core(cell) or game.bodies_in_cell(cell, game.run_ref):
		return false
	var existing: Array = wave["entries"]
	if cell in existing:
		return false
	wave["goal"] = _world.center(cell)
	wave["entries"] = [cell]
	wave["entry_index"] = 0
	wave["next_at"] = maxi(game.tick + 1, earliest_tick)
	wave["block_reason"] = ""
	return true


func step_waves() -> void:
	for wave: Dictionary in waves.values():
		var n := int(wave["spawned"])
		if n >= int(wave["count"]) or game.tick < int(wave["next_at"]):
			continue
		var kind: String = wave["kind"]
		if units.size() >= Rules.LIVING_LIMIT or (kind != "demon" and units.size() >= Rules.LIVING_LIMIT - 1 and not demon_alive()):
			wave["block_reason"] = "active_capacity"
			wave["next_at"] = game.tick + 30
			continue
		var role := "sapper" if kind == "pioneer" or n % 4 == 0 else ("medium" if n % 9 == 0 else "soldier")
		if kind == "demon":
			role = "demon"
		var entries: Array = wave["entries"]
		if entries.is_empty() and kind != "demon":
			entries = _world.perimeter_spawn_cells(_world.cell_at(wave["goal"]), game.player_point(game.run_ref), 3.0)
			wave["entries"] = entries
		var point := Rules.DEFAULT_POSE
		var context := {} if kind == "demon" else {"landing": _world.cell_at(wave["goal"]), "offscreen": true}
		for step_index: int in entries.size():
			var index := (int(wave["entry_index"]) + step_index) % entries.size()
			if kind == "demon" and _world.inside(entries[index]) and game.bodies_in_cell(entries[index], game.run_ref):
				continue
			point = open_position(entries[index], role, 0, kind, "incursion", context)
			if point == Rules.DEFAULT_POSE:
				continue
			wave["entry_index"] = (index + 1) % entries.size()
			break
		if point == Rules.DEFAULT_POSE:
			wave["block_reason"] = "entry_occupied" if not entries.is_empty() else "no_entry"
			wave["next_at"] = game.tick + 40
			continue
		var enemy := spawn_enemy(role, kind, "incursion", point, wave["id"], false, context)
		if enemy.is_empty():
			wave["block_reason"] = "entry_occupied"
			wave["next_at"] = game.tick + 40
			continue
		enemy["goal"] = wave["goal"] if kind != "demon" else point
		enemy["event_goal"] = enemy["goal"]
		if kind == "demon":
			set_demon_patrol(enemy)
		wave["spawned"] = n + 1
		wave["ids"].append(enemy["id"])
		wave["spawn_cell"] = enemy["cell"]
		wave["block_reason"] = ""
		wave["next_at"] = game.tick + Rules.HORDE_TICKS
		if game.profile_timing and kind != "demon":
			var distance := point.distance_to(wave["goal"])
			var nearest_key := kind + "_nearest_birth_to_landing_m"
			game.metrics[nearest_key] = minf(distance, game.metrics.get(nearest_key, INF))
			if n == 0:
				var entrance: Vector2i = enemy["cell"]
				game.record_first_metric_tick(kind + "_first_birth_tick")
				game.metrics[kind + "_first_birth_col"] = entrance.x
				game.metrics[kind + "_first_birth_row"] = entrance.y


func activate_boss(cell: Vector2i, run: Dictionary) -> Dictionary:
	if boss_site.is_empty() or not units.has(boss_site.get("unit", "")) or cell != boss_site["cell"]:
		return Rules.result(false, OfficeText.line("这里没有可唤醒的攻城巨兽"))
	if not _world.is_cell_visible(cell) or not _world.can_reach_near(game.player_point(run), cell):
		return Rules.result(false, OfficeText.line("靠近封印才能开启挑战"))
	var boss: Dictionary = units[boss_site["unit"]]
	if not bool(boss["sleeping"]):
		return Rules.result(false, OfficeText.line("攻城巨兽已经醒来"))
	boss["sleeping"] = false
	boss["duty"] = "boss"
	boss["phase"] = "approach"
	boss["recover_until"] = game.tick + 100
	remember(boss, game.player_point(run), game.tick)
	game.alert(run, "boss_awake", boss["position"], OfficeText.line("攻城巨兽苏醒，注意冲撞标记"))
	return Rules.result(true)


func step_unit(unit: Dictionary, run: Dictionary) -> void:
	var t := _step_tick if _stepping else int(game.tick)
	if unit.has("charge"):
		step_charge(unit, run)
		return
	if t >= int(unit["next_look"]):
		# Fixed per-unit phases keep overdue and restored sight checks spread across ticks.
		var delay := posmod(int(unit["serial"]) - t, Rules.VISION_TICKS)
		if delay == 0:
			var previous_siege: String = unit["siege"]
			observe(unit, run)
			if previous_siege.is_empty() and not unit["siege"].is_empty():
				remember_field_site(unit, t)
			delay = Rules.VISION_TICKS
		unit["next_look"] = t + delay
	var swing: Dictionary = unit["swing"]
	if not swing.is_empty():
		if t >= int(swing["at"]):
			land_attack(unit, swing, run)
		return
	var duty: String = unit["duty"]
	if duty == "garrison":
		return
	if duty == "carrying":
		step_carrier(unit, run)
		return
	if t < int(unit["recover_until"]) and unit["kind"] in ["boss", "demon"]:
		unit["phase"] = "recover"
		return
	# Spaced approach decisions preserve immediate resolution for active swings and held contact.
	var offset_tick := t + int(unit["serial"])
	if offset_tick % PLAN_TICKS != 0 and not bool(unit.get("holds_target", false)):
		# At ordinary speed an odd stride phase cannot move or mutate the waypoint.
		if offset_tick % 2 == 0 or not _unboosted_moves_on_even_ticks or bool(unit["anger"]):
			apply_motion(unit, run)
		return
	if unit.has("field_site"):
		release_cleared_site(unit, t)
	var self_defense := int(unit["player_hits"]) >= 2 and t - int(unit["last_strike"]) <= Rules.SELF_DEFENSE_TICKS
	var target: Dictionary = chosen_target(unit, self_defense)
	if diagnostics != null:
		diagnostics.note_target(unit, target, t)
	var goal: Vector3
	if not target.is_empty():
		var holding := perform_target(unit, target, run)
		unit["holds_target"] = holding
		if holding:
			unit.erase("move_to")
			unit.erase("approach_check")
			return
		if target["kind"] == "structure" and unit["siege"] == target["id"] \
				and stalled_approach(unit, String(target["id"]), target["point"], t):
			unit["suspended_siege"] = target["id"]
			unit["siege_retry_at"] = t + SIEGE_RETRY_TICKS
			unit["siege"] = ""
			unit.erase("move_wait")
			unit.erase("move_to")
			target = chosen_target(unit, self_defense)
			if diagnostics != null:
				diagnostics.note_target(unit, target, t)
	if target.is_empty():
		unit["holds_target"] = false
		if duty in ["defense", "returning"] and (camp["alarm"].is_empty() or bool(unit.get("local_defense", false))):
			if return_to_camp(unit):
				return
		goal = mission(unit)
	else:
		goal = target["point"]
	if unit["kind"] in ["boss", "demon"]:
		unit["phase"] = "approach"
	move_towards(unit, goal, run)


func observe(unit: Dictionary, run: Dictionary) -> void:
	var t: int = game.tick
	var player: Vector3 = _player_position if _stepping else game.player_point(run)
	var from := aim_position(unit) + Vector3.UP * 0.10
	var local_defense := bool(unit.get("local_defense", false))
	if game.structures.feared(unit["position"]):
		unit["fear_until"] = t + 65
	var sees: bool = float(run.get("hp", 0.0)) > 0.0 and Rules.planar_distance_squared(player, from) <= Rules.VISION_RADIUS * Rules.VISION_RADIUS and _world.clear_hostile_ray(from, player + Vector3.UP * 0.53)
	if sees:
		var last_direct: Vector3 = unit.get("seen_player_position", player)
		var elapsed := t - int(unit["visible_at"])
		var velocity := Vector3.ZERO
		if int(unit["visible_at"]) >= 0 and elapsed > 0 and elapsed <= Rules.VISION_TICKS * 2:
			var displacement := player - last_direct
			displacement.y = 0.0
			var time := elapsed * Rules.TICK_SECONDS
			if displacement.length_squared() <= (7.0 * time) ** 2:
				velocity = displacement / time
		unit["seen_player_position"] = player
		unit["last_seen_velocity"] = [velocity.x, velocity.z]
		remember(unit, player, t, "sight")
		unit["visible_at"] = t
		if unit["duty"] == "garrison" and camp_alive() and _world.camp_contains(unit["cell"]) and _world.camp_contains(_world.cell_at(player)):
			local_defense = camp["alarm"].is_empty()
			assign_defender(unit, false, local_defense)
		if game.profile_timing and unit["kind"] == "ranged" and from.distance_squared_to(player + Vector3.UP * 0.46) <= Rules.RANGED_RANGE ** 2:
			game.record_metric("enemy_ranged_sight_ticks", Rules.VISION_TICKS)
		if not local_defense and unit["duty"] != "garrison" and unit["kind"] != "demon":
			record_sighting(unit, player, t)
	elif bool(unit["anger"]) and t - maxi(int(unit["visible_at"]), int(unit["noticed"])) >= Rules.ANGER_BLOCK_TICKS:
		unit["anger"] = false
	# An unalarmed guard acts only on its own local player sight.
	if local_defense:
		return
	if unit["kind"] != "demon" and unit["duty"] != "garrison":
		var notice: Dictionary = squad_notice.get(unit["squad"], {})
		if not notice.is_empty() and int(notice["seen"]) > int(unit["observed"]):
			remember(unit, notice["point"], int(notice["seen"]), String(notice.get("kind", "report")))
	if unit["kind"] == "demon":
		var best := INF
		for other: Dictionary in nearby(from, Rules.VISION_RADIUS):
			if other["kind"] == "demon" or other["sleeping"]:
				continue
			var body_point := aim_position(other)
			var distance := from.distance_squared_to(body_point)
			if distance < best and _world.clear_hostile_ray(from, body_point):
				unit["rival"] = other["id"]
				unit["rival_point"] = other["position"]
				unit["rival_seen"] = t
				best = distance
	if demon_alive() and unit["kind"] != "demon" and unit["duty"] != "garrison":
		var rival: Dictionary = units[lone_demon]
		if Rules.planar_distance_squared(from, rival["position"]) <= Rules.VISION_RADIUS * Rules.VISION_RADIUS and _world.clear_hostile_ray(from, aim_position(rival)):
			unit["rival"] = lone_demon
			unit["rival_point"] = rival["position"]
			unit["rival_seen"] = t
	var tracks := t - int(unit["observed"]) < Rules.MEMORY_TICKS
	if unit["duty"] == "raid" and camp_alive():
		observe_reported_fort(from, t)
	if not tracks and unit.has("field_site") and unit["duty"] in ["patrol", "raid"]:
		observe_field_site(unit, from, t)
	if tracks or not String(unit["siege"]).is_empty() or unit["duty"] in ["garrison", "carrying", "returning"]:
		return
	var distance := INF
	var ranged: bool = unit["kind"] == "ranged"
	for building: Dictionary in structures_in_sight_sector(from):
		# A visible door is only a siege target if it blocks an actual approach.
		if building.has("door_axis") or siege_retry_pending(unit, building["id"], t):
			continue
		var bcell: Vector2i = building["cell"]
		var soil: bool = building["support"] == "soil"
		if soil and not ranged:
			continue
		var x := bcell.x + 0.5 - from.x
		var z := bcell.y + 0.5 - from.z
		# A soil tower can expose a muzzle just beyond its tile edge.
		var extent: Vector2i = building.get("extent", Vector2i.ZERO)
		var broad_radius := Rules.VISION_RADIUS + (1.0 if extent != Vector2i.ZERO else (0.52 if soil else 0.0001))
		if x * x + z * z > broad_radius * broad_radius:
			continue
		var target := structure_aim(unit, building, from, Rules.VISION_RADIUS * Rules.VISION_RADIUS)
		var gap := from.distance_squared_to(target)
		if gap < distance and gap <= Rules.VISION_RADIUS * Rules.VISION_RADIUS and visible_structure(from, target, structure_aim_cell(building, target), String(building["kind"])):
			unit["siege"] = building["id"]
			distance = gap


func structures_in_sight_sector(from: Vector3) -> Array:
	var revision: int = _world.terrain_revision
	if revision != _sight_candidates_revision:
		_sight_candidates_revision = revision
		_sight_sources = game.structures.by_id.values()
		_sight_sectors.clear()
	var sector := Vector2i(floori(from.x / SIGHT_SECTOR_SIZE), floori(from.z / SIGHT_SECTOR_SIZE))
	var cached: Variant = _sight_sectors.get(sector)
	if cached != null:
		return cached
	var padding := Vector2i.ONE * SIGHT_CANDIDATE_PADDING
	var bounds := Rect2i(sector * SIGHT_SECTOR_SIZE - padding, Vector2i.ONE * SIGHT_SECTOR_SIZE + 2 * padding)
	var candidates: Array[Dictionary] = []
	# Keep insertion order for the exact closest-target tie behavior.
	for building: Dictionary in _sight_sources:
		var anchor: Vector2i = building["cell"]
		if bounds.has_point(anchor) or bounds.has_point(anchor + building.get("extent", Vector2i.ZERO)):
			candidates.append(building)
	_sight_sectors[sector] = candidates
	return candidates


func remember(unit: Dictionary, point: Vector3, time: int, source: String = "event") -> void:
	if time < int(unit["observed"]):
		return
	unit["observed"] = time
	unit["last_seen"] = point
	unit["last_seen_source"] = source
	unit["search_index"] = 0
	unit["searching"] = false
	unit.erase("search_step_until")
	if unit.get("approach_check", {}).get("key") == "observation":
		unit.erase("approach_check")


func remember_field_site(unit: Dictionary, tick: int) -> void:
	if unit["source"] not in ["camp", "patrol"] or unit["duty"] == "defense":
		return
	var building: Dictionary = game.structures.by_id.get(unit["siege"], {})
	if building.get("kind", "") not in ["tower", "base"]:
		return
	var cell: Vector2i = building["cell"]
	var site := {"id":building["id"], "point":_world.center(cell), "seen":tick}
	unit["field_site"] = site
	unit.erase("suspended_siege")
	unit.erase("siege_retry_at")
	unit["site_patrol"] = site_patrol(cell, unit["cell"])
	unit.erase("local_patrol")
	unit["route_index"] = 0
	unit.erase("retired_site")
	unit.erase("march_exit")
	if camp_receives_report(unit):
		remember_reported_fort(site)


func remember_reported_fort(site: Dictionary) -> void:
	var previous: Dictionary = camp["known_site"]
	if not previous.is_empty() and previous["id"] != site["id"]:
		var previous_region := ExpeditionStrategy.region_at(_world.cell_at(previous["point"]))
		var new_region := ExpeditionStrategy.region_at(_world.cell_at(site["point"]))
		if previous_region == new_region and not previous.has("cleared_at") \
				and int(site["seen"]) - int(previous["seen"]) < ASSAULT_REVIEW_TICKS:
			return
		camp["site_history"][previous["id"]] = previous.duplicate()
	camp["known_site"] = site.duplicate()


func observe_reported_fort(from: Vector3, tick: int) -> void:
	var fort: Dictionary = camp["known_site"]
	if fort.is_empty() or fort.has("cleared_at") or tick - int(fort["seen"]) < 100:
		return
	var cell: Vector2i = _world.cell_at(fort["point"])
	var point: Vector3 = _world.center(cell) + Vector3.UP * 0.43
	if from.distance_squared_to(point) > Rules.VISION_RADIUS ** 2:
		return
	var building: Dictionary = game.structures.by_cell.get(cell, {})
	if not building.is_empty() and building["id"] == fort["id"]:
		if building["support"] != "soil" and visible_structure(from, point, cell, building["kind"]):
			fort["seen"] = tick
	elif building.is_empty() and _world.clear_hostile_ray(from, point):
		fort["cleared_at"] = tick
		camp["site_history"][fort["id"]] = fort.duplicate()


func observe_field_site(unit: Dictionary, from: Vector3, tick: int) -> void:
	var site: Dictionary = unit["field_site"]
	if site.get("released", false) or (not String(unit["siege"]).is_empty() and unit["siege"] != site["id"]):
		return
	var cell: Vector2i = _world.cell_at(site["point"])
	var point := _world.center(cell) + Vector3.UP * 0.43
	var maximum := Rules.VISION_RADIUS ** 2
	if Rules.planar_distance_squared(from, point) > (Rules.VISION_RADIUS + 1.52) ** 2:
		return
	# Check the remembered site and its immediate footprint through real sight.
	# A visible replacement is evidence of a live site, even when the old ID is gone.
	for offset: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var candidate := cell + offset
		var building: Dictionary = game.structures.by_cell.get(candidate, {})
		var kind: String = building.get("kind", "")
		if kind not in ["base", "tower"]:
			continue
		var aim := structure_aim(unit, building, from, maximum)
		if from.distance_squared_to(aim) > maximum or not visible_structure(from, aim, candidate, kind):
			continue
		if building["id"] != site["id"] or site.has("cleared_at"):
			unit["siege"] = building["id"]
			remember_field_site(unit, tick)
		elif tick - int(site["seen"]) >= 100:
			site["seen"] = tick
			if camp_receives_report(unit) and camp["known_site"].get("id") == site["id"]:
				camp["known_site"]["seen"] = tick
		return
	if site.has("cleared_at") or from.distance_squared_to(point) > maximum or not _world.clear_hostile_ray(from, point):
		return
	if not game.structures.by_cell.get(cell, {}).is_empty():
		return
	site["cleared_at"] = tick
	if unit["siege"] == site["id"]:
		unit["siege"] = ""
	if camp_receives_report(unit) and camp["known_site"].get("id") == site["id"]:
		var known: Dictionary = camp["known_site"]
		if not known.has("cleared_at"):
			known["cleared_at"] = tick
		camp["site_history"][site["id"]] = known.duplicate()


func release_cleared_site(unit: Dictionary, tick: int) -> void:
	var site: Dictionary = unit["field_site"]
	if site.get("released", false):
		return
	var reported: Dictionary = camp["site_history"].get(site["id"], {})
	var local := int(site.get("cleared_at", -1))
	var shared := int(reported.get("cleared_at", -1))
	var cleared := mini(local, shared) if local >= 0 and shared >= 0 else maxi(local, shared)
	if cleared < 0 or tick < cleared + SEARCH_TICKS:
		return
	site["cleared_at"] = cleared
	site["released"] = true
	unit["last_field_site"] = site
	unit.erase("field_site")
	var cell: Vector2i = _world.cell_at(site["point"])
	unit["retired_site"] = cell
	unit.erase("site_patrol")
	unit["route_index"] = 0
	if unit["source"] in ["camp", "patrol"]:
		resume_regional_patrol(unit, cell)
	if unit["siege"] == site["id"]:
		unit["siege"] = ""
	var goal_cell: Vector2i = _world.cell_at(unit["goal"])
	if absi(goal_cell.x - cell.x) + absi(goal_cell.y - cell.y) <= 1 and not unit.get("holds_target", false):
		unit.erase("move_to")
		unit.erase("move_wait")


func resume_regional_patrol(unit: Dictionary, retired: Vector2i) -> void:
	var current: Vector2i = unit["cell"]
	var from_camp: bool = unit["source"] == "camp"
	var known: Array = camp_patrol_route() if from_camp else patrol_routes.get(unit["squad"], [])
	var radius := float(Rules.ENEMIES[unit["kind"]]["radius"]) * TERRAIN_BODY_SCALE
	var stay_outside := from_camp and not _world.camp_contains(current)
	var route: Array[Vector2i] = []
	for candidate: Vector2i in known:
		if candidate not in route and regional_target_reachable(candidate, current, retired, radius, stay_outside):
			route.append(candidate)
			if route.size() == 5:
				break
	# A route cut off by recent building needs another point in the same area.
	if route.size() < 2:
		var district: Vector2i = current if from_camp else _world.cell_at(unit["home"])
		if not from_camp and not known.is_empty():
			district = known[0]
		var zone: int = _world.zone_at(district)
		for distance: int in range(1, 4):
			for direction: Vector2i in Rules.DIRECTIONS:
				var candidate := current + direction * distance
				if candidate not in route and _world.inside(candidate) and _world.zone_at(candidate) == zone \
						and regional_target_reachable(candidate, current, retired, radius, stay_outside):
					route.append(candidate)
			if route.size() >= 2:
				break
	route.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return current.distance_squared_to(a) < current.distance_squared_to(b))
	unit["regional_patrol"] = route
	unit.erase("local_patrol")
	unit["route_index"] = 0
	unit["patrol_wait"] = game.tick
	unit.erase("patrol_check_at")
	unit.erase("patrol_check_pos")


func regional_target_reachable(candidate: Vector2i, current: Vector2i, retired: Vector2i, radius: float, stay_outside: bool) -> bool:
	if candidate == current or absi(candidate.x - retired.x) + absi(candidate.y - retired.y) <= 1:
		return false
	if not _world.is_walkable(candidate) or (stay_outside and _world.camp_contains(candidate)):
		return false
	# The ground graph is bidirectional. Reuse the component anchored at this unit.
	return _world.ground_spawn_reason(_world.center(candidate), radius).is_empty() \
		and _world.ground_route_exists(candidate, current, radius, 0, false)


func site_patrol(cell: Vector2i, fallback: Vector2i) -> Array[Vector2i]:
	var route: Array[Vector2i] = []
	if _world.is_walkable(cell):
		route.append(cell)
	var center: Vector3 = _world.center(cell)
	for direction: Vector2i in Rules.DIRECTIONS:
		var adjacent := cell + direction
		if _world.is_walkable(adjacent) and absf(_world.center(adjacent).y - center.y) < 0.55:
			route.append(adjacent)
	if route.is_empty():
		route.append(fallback)
	return route


func record_sighting(unit: Dictionary, point: Vector3, time: int) -> void:
	var id: String = unit["squad"]
	var previous: Dictionary = squad_notice.get(id, {})
	squad_notice[id] = {"point": point, "seen": time, "kind": "report"}
	if camp_receives_report(unit):
		reports = squad_notice[id].duplicate()
	if time - int(previous.get("alarm_at", -1000)) < 300:
		squad_notice[id]["alarm_at"] = previous["alarm_at"]
		return
	squad_notice[id]["alarm_at"] = time
	var chosen: Dictionary = {}
	for other: Dictionary in nearby(unit["position"], REPORT_REACH):
		var group: String = other["squad"]
		if group == id or other["duty"] != "patrol" or time - int(other["observed"]) < Rules.MEMORY_TICKS or chosen.has(group):
			continue
		chosen[group] = true
		squad_notice[group] = {"point": point, "seen": time, "alarm_at": time, "kind": "report"}
		if chosen.size() >= 2:
			break


func report_paid_region(cell: Vector2i) -> void:
	if not camp_alive():
		return
	var region := ExpeditionStrategy.region_at(cell)
	strategy.announce(region)
	strategy.retask_expedition(camp["raid"], units, region, game.tick)


func camp_receives_report(unit: Dictionary) -> bool:
	return camp_alive() and (unit["source"] == "camp" or Rules.planar_distance_squared(unit["position"], camp["position"]) <= REPORT_REACH ** 2)


func hear_player_shot(point: Vector3) -> void:
	report_disturbance(point, point, "gunshot", 8.0)


func report_disturbance(point: Vector3, origin: Vector3, source: String = "combat", distance: float = REPORT_REACH) -> void:
	var squads: Dictionary = {}
	for body: Dictionary in nearby(point, distance):
		var group: String = body["squad"]
		var prior: Dictionary = squad_notice.get(group, {})
		if body["duty"] != "patrol" or squads.has(group) or game.tick - int(prior.get("seen", -10000)) < 200:
			continue
		squads[group] = true
		squad_notice[group] = {"point": origin, "seen": game.tick, "kind": source, "alarm_at": game.tick}
		if squads.size() >= 2:
			break


func extraction_alert(unit: Dictionary, origin: Vector3) -> void:
	if unit["duty"] == "garrison":
		var asleep := nearby(unit["position"], 2.0).filter(func(body: Dictionary) -> bool: return body["duty"] == "garrison")
		depart(asleep, origin, true, "patrol", false)
		for member: Dictionary in asleep:
			member["alarm"] = origin
			member["alarm_until"] = game.tick + 600
	unit["alarm"] = origin
	unit["alarm_until"] = game.tick + 600
	report_disturbance(unit["position"], origin)


func chosen_target(unit: Dictionary, self_defense: bool) -> Dictionary:
	var age: int = game.tick - int(unit["observed"])
	var tracks := age < Rules.MEMORY_TICKS
	var sees: bool = game.tick - int(unit["visible_at"]) < Rules.VISION_TICKS and int(unit["visible_at"]) >= 0
	if bool(unit.get("local_defense", false)):
		if sees and _world.camp_contains(unit["cell"]):
			var sighting: Vector3 = unit["seen_player_position"]
			if _world.camp_contains(_world.cell_at(sighting)):
				return {"kind": "player", "id": "player", "point": sighting}
		return {}
	var alarm: Dictionary = camp["alarm"] if unit["duty"] == "defense" else {}
	var current: Dictionary = game.structures.by_id.get(unit["siege"], {})
	if not current.is_empty() and not self_defense:
		var cell: Vector2i = current["cell"]
		var extent: Vector2i = current.get("extent", Vector2i.ZERO)
		if extent != Vector2i.ZERO:
			cell = siege_aim_cell(unit, current, extent)
		var focus: Vector3 = _world.center(cell)
		var target_is_closed := true
		if current.has("door_axis"):
			target_is_closed = current["door"] in ["closed", "opening"]
			focus = door_approach(current, unit)
		if target_is_closed and Rules.planar_distance_squared(unit["position"], focus) <= (Rules.VISION_RADIUS + 2.0) ** 2:
			return {"kind": "structure", "id": current["id"], "point": focus, "cell": cell}
	unit["siege"] = ""
	var rival: Dictionary = units.get(unit.get("rival", ""), {})
	if not rival.is_empty() and unit.has("rival_point") and game.tick - int(unit.get("rival_seen", -10000)) < Rules.MEMORY_TICKS:
		var rival_point: Vector3 = unit["rival_point"]
		var knows: bool = game.tick - int(unit["rival_seen"]) < Rules.VISION_TICKS
		if (knows or Rules.planar_distance(unit["position"], rival_point) >= 0.32) and Rules.planar_distance(unit["position"], rival_point) <= Rules.VISION_RADIUS:
			if not sees or Rules.planar_distance(unit["position"], rival_point) < Rules.planar_distance(unit["position"], unit["last_seen"]):
				return {"kind": "enemy", "id": rival["id"], "point": rival_point}
	if sees and tracks:
		return {"kind": "player", "id": "player", "point": unit.get("seen_player_position", unit["last_seen"])}
	if alarm.get("source") == "tower" and not self_defense:
		var tower_target := camp_alarm_tower_target(unit, String(alarm["id"]))
		if not tower_target.is_empty():
			return tower_target
	if age < Rules.MEMORY_TICKS + SEARCH_TICKS:
		if not alarm.is_empty() and alarm["source"] != "tower" and int(alarm["seen"]) > int(unit["observed"]):
			return {}
		return search_last_observation(unit, tracks)
	return {}


func camp_alarm_tower_target(unit: Dictionary, id: String) -> Dictionary:
	var tower: Dictionary = game.structures.by_id.get(id, {})
	if tower.get("kind") != "tower" or siege_retry_pending(unit, id, int(game.tick)):
		return {}
	var cell: Vector2i = tower["cell"]
	var point: Vector3 = _world.center(cell)
	if unit["kind"] == "ranged":
		var from := aim_position(unit)
		var aim := structure_aim(unit, tower, from)
		if from.distance_squared_to(aim) <= Rules.RANGED_RANGE ** 2 and visible_structure(from, aim, cell, "tower"):
			return {"kind": "structure", "id": id, "point": point, "cell": cell}
	# Diggers may route through the furniture supporting an elevated tower.
	if not camp_defense_route_exists(unit, cell):
		return {}
	unit["siege"] = id
	return {"kind": "structure", "id": id, "point": point, "cell": cell}


func camp_defense_route_exists(unit: Dictionary, cell: Vector2i) -> bool:
	var traits: Dictionary = Rules.ENEMIES[unit["kind"]]
	var grade := 4 if float(traits["dig"]) > 0.0 else 0
	return _world.ground_route_exists(unit["cell"], cell, float(traits["radius"]) * TERRAIN_BODY_SCALE, grade, true)


func search_last_observation(unit: Dictionary, chase: bool) -> Dictionary:
	var anchor: Vector3 = unit["last_seen"]
	var position: Vector3 = unit["position"]
	if chase and not bool(unit.get("searching", false)) and Rules.planar_distance(position, anchor) > 0.30 \
			and not stalled_approach(unit, "observation", anchor, game.tick):
		return {"kind": "search", "point": anchor}
	unit["searching"] = true
	var next := int(unit["search_index"])
	if unit.has("search_step_until") and game.tick >= int(unit["search_step_until"]):
		next += 1
		unit.erase("search_step_until")
	while next < 8:
		var direction := Rules.DIRECTIONS[(next + int(unit["serial"])) % 4]
		var cell: Vector2i = _world.cell_at(anchor) + direction * (1 if next < 4 else 2)
		if _world.is_walkable(cell):
			var point: Vector3 = _world.center(cell)
			if absf(point.y - anchor.y) < 0.55 and Rules.planar_distance(position, point) > 0.20:
				if not unit.has("search_step_until"):
					unit["search_step_until"] = game.tick + 100
				unit["search_index"] = next
				return {"kind": "search", "point": point}
		unit.erase("search_step_until")
		next += 1
	unit["search_index"] = 8
	return {}


func mission(unit: Dictionary) -> Vector3:
	if unit.has("event_goal") and unit["kind"] != "demon":
		return unit["event_goal"]
	if int(unit.get("alarm_until", -1)) >= game.tick:
		return unit["alarm"]
	if unit["duty"] == "defense" and not camp["alarm"].is_empty():
		var alarm: Dictionary = camp["alarm"]
		var point: Vector3 = alarm["point"]
		# A tower that was eligible would already be a tactical target. Search
		# nearby reachable floor when the report itself cannot be acted on.
		if alarm["source"] != "tower" and camp_defense_route_exists(unit, _world.cell_at(point)):
			return point
		var patrol: Dictionary = unit.get("local_patrol", {})
		if patrol.get("revision", -1) != _world.terrain_revision:
			local_patrol_route(unit, Rules.NO_CELL)
		return patrol_investigation(unit)
	if unit["duty"] == "returning":
		return unit.get("return_to", unit["home"])
	if unit["kind"] == "boss":
		return unit["home"]
	var site: Dictionary = unit.get("field_site", {})
	if unit["duty"] == "raid" and unit.has("expedition_task") \
			and (site.is_empty() or site.get("id") == unit.get("suspended_siege")):
		var destination: Variant = strategy.investigate(unit, game.tick)
		if destination != null:
			return destination
	return patrol_investigation(unit)


func return_to_camp(unit: Dictionary) -> bool:
	if not camp_alive():
		unit["duty"] = "patrol"
		unit.erase("local_defense")
		return false
	unit["duty"] = "returning"
	var point: Vector3 = unit.get("return_to", unit["home"])
	var radius := float(Rules.ENEMIES[unit["kind"]]["radius"]) * TERRAIN_BODY_SCALE
	var is_reached := Rules.planar_distance_squared(unit["position"], point) < 0.35 ** 2
	if is_reached and _world.camp_contains(unit["cell"]):
		unit.erase("return_to")
		unit.erase("move_to")
		unit.erase("local_defense")
		if garrison().size() < Rules.RAIDER_LIMIT:
			unit["duty"] = "garrison"
			unit["squad"] = "camp.reserve"
		else:
			unit["duty"] = "patrol"
			unit["site_patrol"] = camp_patrol_route()
		return true
	if game.tick >= int(unit.get("return_check_at", 0)):
		unit["return_check_at"] = game.tick + 100
		if not _world.ground_spawn_reason(point, radius).is_empty() \
				or not _world.ground_route_exists(unit["cell"], _world.cell_at(point), radius, 0, true):
			var route := camp_patrol_route()
			if route.is_empty():
				return true
			var alternative := find_rally_slot(unit["kind"])
			if alternative == Rules.DEFAULT_POSE:
				unit["duty"] = "patrol"
				unit.erase("local_defense")
				unit["site_patrol"] = route
			else:
				unit["return_to"] = alternative
	return false


func set_demon_patrol(unit: Dictionary) -> void:
	var from: Vector3 = unit["position"]
	var nearest := INF
	for id: String in patrol_routes:
		var path: Array = patrol_routes[id]
		if path.is_empty():
			continue
		var point: Vector3 = _world.center(path[0])
		var distance := from.distance_squared_to(point)
		if distance < nearest:
			nearest = distance
			unit["wandering_route"] = id


func patrol_investigation(unit: Dictionary) -> Vector3:
	if unit.has("march_exit"):
		if _world.camp_contains(unit["cell"]):
			return unit["march_exit"]
		unit.erase("march_exit")
	var excluded: Vector2i = unit.get("retired_site", Rules.NO_CELL)
	var local: Dictionary = unit.get("local_patrol", {})
	if not local.is_empty() and int(local["revision"]) != _world.terrain_revision:
		unit.erase("local_patrol")
		local = {}
	var route: Array
	if not local.is_empty():
		route = local["points"]
		if route.is_empty():
			if diagnostics != null:
				diagnostics.note_block(unit, "patrol_area_sealed", int(game.tick))
			return unit["position"]
	elif unit.has("site_patrol"):
		route = unit["site_patrol"]
	elif unit.has("regional_patrol"):
		route = unit["regional_patrol"]
	else:
		route = patrol_routes.get(unit.get("wandering_route", unit["squad"]), [])
	if route.is_empty():
		if unit["duty"] == "raid":
			# When a raid has finished its assignment it must not inherit a
			# randomly indexed patrol on another part of the map.
			route = local_patrol_route(unit, excluded)
			if route.is_empty():
				return unit["position"]
		elif unit.has("regional_patrol"):
			return unit["position"]
		else:
			var group_count := route_ids.size()
			if group_count == 0:
				return unit["position"] if _world.cell_at(unit["home"]) == excluded else unit["home"]
			var district: String = route_ids[int(unit["serial"]) % group_count]
			route = patrol_routes[district]
	var index := int(unit["route_index"]) % route.size()
	if route[index] == excluded:
		index = next_regional_index(route, index, excluded)
		if index < 0:
			return unit["position"]
		unit["route_index"] = index
	var goal: Vector3 = _world.center(route[index])
	var pos: Vector3 = unit["position"]
	var reached := Rules.planar_distance_squared(pos, goal) < 0.36 ** 2
	var check_at: int = unit.get("patrol_check_at", 0)
	var stalled := false
	if game.tick >= check_at:
		stalled = check_at > 0 and Rules.planar_distance_squared(pos, unit.get("patrol_check_pos", pos)) < 0.30 ** 2
		unit["patrol_check_pos"] = pos
		unit["patrol_check_at"] = game.tick + PATROL_PROGRESS_TICKS
	if (reached or stalled) and game.tick >= int(unit["patrol_wait"]):
		if unit["duty"] == "raid" and unit.has("raid_unchecked") and not _world.camp_contains(unit["cell"]):
			var waypoint: Vector2i = route[index]
			var unchecked: Array = unit["raid_unchecked"]
			if waypoint in unchecked and (reached or not raid_can_investigate(unit, waypoint)):
				unchecked.erase(waypoint)
		if stalled and unit["duty"] == "raid" and not unit.has("local_patrol"):
			var usable := false
			for waypoint: Vector2i in route:
				if waypoint != excluded and raid_can_investigate(unit, waypoint):
					usable = true
					break
			if not usable:
				var alternate := local_patrol_route(unit, excluded)
				return _world.center(alternate[0]) if not alternate.is_empty() else pos
		var next := (index + 1) % route.size()
		if route[next] == excluded:
			next = next_regional_index(route, next, excluded)
		unit["route_index"] = next
		unit["patrol_wait"] = game.tick + 60
		goal = _world.center(route[int(unit["route_index"])])
	return goal


func local_patrol_route(unit: Dictionary, excluded: Vector2i) -> Array[Vector2i]:
	var origin: Vector2i = unit["cell"]
	var visited := {origin: true}
	var frontier: Array[Vector2i] = [origin]
	var candidates: Array[Vector2i] = []
	var radius := float(Rules.ENEMIES[unit["kind"]]["radius"]) * TERRAIN_BODY_SCALE
	var facing := int(unit["serial"]) % Rules.DIRECTIONS.size()
	var confined := bool(unit.get("local_defense", false))
	while not frontier.is_empty():
		var cell: Vector2i = frontier.pop_front()
		var position: Vector3 = unit["position"] if cell == origin else _world.center(cell)
		for index: int in Rules.DIRECTIONS.size():
			var next := cell + Rules.DIRECTIONS[(facing + index) % Rules.DIRECTIONS.size()]
			if visited.has(next) or absi(next.x - origin.x) + absi(next.y - origin.y) > LOCAL_PATROL_RADIUS:
				continue
			if not _world.is_walkable(next) or (confined and not _world.camp_contains(next)) \
					or not _world.can_move(position, _world.center(next), radius):
				continue
			visited[next] = true
			frontier.append(next)
			if absi(next.x - excluded.x) + absi(next.y - excluded.y) > 1:
				candidates.append(next)
	# Prefer the outer points so units cover the nearby room, not one tile.
	var points: Array[Vector2i] = []
	points.assign(candidates.slice(maxi(0, candidates.size() - 4)))
	unit["local_patrol"] = {"revision": _world.terrain_revision, "points": points}
	unit["route_index"] = 0
	unit["patrol_wait"] = game.tick
	unit.erase("patrol_check_at")
	unit.erase("patrol_check_pos")
	return points


func raid_can_investigate(unit: Dictionary, cell: Vector2i) -> bool:
	var traits: Dictionary = Rules.ENEMIES[unit["kind"]]
	var grade := 4 if float(traits["dig"]) > 0.0 else 0
	return _world.ground_route_exists(unit["cell"], cell, float(traits["radius"]) * TERRAIN_BODY_SCALE, grade, true)


func next_regional_index(route: Array, start: int, excluded: Vector2i) -> int:
	for offset: int in range(1, route.size()):
		var candidate := (start + offset) % route.size()
		if route[candidate] != excluded:
			return candidate
	return -1


func stalled_approach(unit: Dictionary, key: String, point: Vector3, tick: int) -> bool:
	var check: Dictionary = unit.get("approach_check", {})
	if check.get("key") != key:
		unit["approach_check"] = {"key": key, "at": tick + APPROACH_RECHECK_TICKS,
			"distance": Rules.planar_distance(unit["position"], point)}
		return false
	if tick < int(check["at"]):
		return false
	var gap := Rules.planar_distance(unit["position"], point)
	var stalled := gap > float(check["distance"]) - 0.24
	check["distance"] = gap
	check["at"] = tick + APPROACH_RECHECK_TICKS
	return stalled


func siege_retry_pending(unit: Dictionary, id: String, tick: int) -> bool:
	return id == unit.get("suspended_siege") and tick < int(unit.get("siege_retry_at", 0))


func perform_target(unit: Dictionary, target: Dictionary, run: Dictionary) -> bool:
	if target["kind"] == "search":
		return false
	var kind: String = target["kind"]
	var id := String(target.get("id", ""))
	var at: Vector3 = target["point"]
	var unit_kind: String = unit["kind"]
	var ready: bool = game.tick >= int(unit["recover_until"])
	if unit_kind in ["boss", "demon"]:
		return ready and try_major_attack(unit, target, run)
	if unit_kind == "ranged":
		if ready:
			return try_ranged_attack(unit, target, run)
		if (int(game.tick) + int(unit["serial"])) % PLAN_TICKS != 0:
			return unit.get("holds_target", false)
		var from := aim_position(unit)
		if kind == "structure":
			var structure: Dictionary = game.structures.by_id.get(id, {})
			if structure.is_empty():
				return false
			var aim := structure_aim(unit, structure, from)
			return from.distance_squared_to(aim) < Rules.RANGED_RANGE ** 2 and visible_structure(from, aim, structure_aim_cell(structure, aim), structure["kind"])
		return from.distance_squared_to(at + Vector3.UP * 0.46) < Rules.RANGED_RANGE ** 2 \
			and _world.clear_hostile_ray(from, at + Vector3.UP * 0.46)
	if (kind == "player" and player_contact(unit, run)) or (kind == "enemy" and enemy_contact(unit, id)) \
			or (kind == "structure" and structure_contact(unit, id)):
		if not ready:
			if diagnostics != null:
				diagnostics.note_block(unit, "attack_cooldown", int(game.tick))
			return true
		if start_attack(unit, kind, id, at):
			return true
		# A full claim is not an attack windup. Keep a lane assignment instead
		# of holding the same waypoint and alternating tiny side steps.
		return not queue_attack_lane(unit, at, kind + ":" + id)
	return false


func queue_attack_lane(unit: Dictionary, target: Vector3, attack_key: String = "") -> bool:
	var t := _step_tick if _stepping else int(game.tick)
	var pocket: Variant = active_crowd_waypoint(unit, target, t)
	if pocket != null:
		unit["move_to"] = pocket
		return true
	var serial := int(unit["serial"])
	if (t + serial) % PLAN_TICKS != 0 or t < int(unit.get("lane_retry_at", 0)):
		if diagnostics != null:
			diagnostics.note_block(unit, "attack_waiting_slot", t)
		return false
	var position: Vector3 = unit["position"]
	if not choose_crowd_detour(unit, target - position, Rules.ENEMIES[unit["kind"]], t, target, true):
		unit["lane_retry_at"] = t + LANE_RETRY_TICKS + serial % 13
		if diagnostics != null:
			diagnostics.note_block(unit, "attack_no_clear_lane", t)
		return false
	unit["lane_retry_at"] = t + LANE_SETTLE_TICKS + serial % 13
	unit["crowd_detour"]["attack_key"] = attack_key
	unit["move_to"] = unit["crowd_detour"]["point"]
	return true


func player_contact(unit: Dictionary, run: Dictionary) -> bool:
	var size := float(Rules.ENEMIES[unit["kind"]]["radius"]) + Rules.PLAYER_RADIUS + Rules.MELEE_HAND_REACH
	var point: Vector3 = game.player_point(run)
	if bool(unit.get("local_defense", false)) and not _world.camp_contains(_world.cell_at(point)):
		return false
	return reach_body(unit, point, point + Vector3.UP * 0.46, size)


func enemy_contact(unit: Dictionary, id: String) -> bool:
	var target: Dictionary = units.get(id, {})
	if target.is_empty():
		return false
	var size := float(Rules.ENEMIES[unit["kind"]]["radius"]) + float(Rules.ENEMIES[target["kind"]]["radius"]) + Rules.MELEE_HAND_REACH
	return reach_body(unit, target["position"], aim_position(target), size)


func reach_body(unit: Dictionary, floor: Vector3, aim: Vector3, distance: float) -> bool:
	var from: Vector3 = unit["position"]
	return absf(from.y - floor.y) < 0.45 and Rules.planar_distance_squared(from, floor) <= distance * distance and _world.clear_hostile_ray(aim_position(unit), aim)


func touches_soil_face(unit: Dictionary, cell: Vector2i) -> bool:
	var traits: Dictionary = Rules.ENEMIES[unit["kind"]]
	var position: Vector3 = unit["position"]
	# Allow one short movement step between the body collider and a soil face.
	var reach := maxf(SOIL_HAND_REACH, float(traits["radius"]) * TERRAIN_BODY_SCALE + SOIL_CONTACT_MARGIN)
	if float(traits["dig"]) <= 0.0 or not _world.can_dig_from(position, cell, reach):
		return false
	var start := Vector2(position.x, position.z)
	var face := Vector2(clampf(start.x, cell.x, cell.x + 1.0), clampf(start.y, cell.y, cell.y + 1.0))
	var player: Vector3 = _player_position if _stepping else game.player_point(game.run_ref)
	if soil_front_occupied(start, face, position.y, player, Rules.PLAYER_RADIUS):
		return false
	for other: Dictionary in nearby(position, reach + 0.40):
		if other["id"] == unit["id"]:
			continue
		var radius := float(Rules.ENEMIES[other["kind"]]["radius"]) * TERRAIN_BODY_SCALE
		if soil_front_occupied(start, face, position.y, other["position"], radius):
			return false
	return true


func soil_front_occupied(start: Vector2, face: Vector2, level: float, body: Vector3, radius: float) -> bool:
	if absf(body.y - level) >= 0.43:
		return false
	var point := Vector2(body.x, body.z)
	var along := (point - start).dot(face - start)
	return along > 0.0 and along <= start.distance_squared_to(face) \
		and point.distance_squared_to(Geometry2D.get_closest_point_to_segment(point, start, face)) < radius * radius


func structure_contact(unit: Dictionary, id: String) -> bool:
	var structure: Dictionary = game.structures.by_id.get(id, {})
	if structure.is_empty() or structure["support"] == "soil":
		return false
	var anchor: Vector2i = structure["cell"]
	if structure.has("door_axis"):
		if structure["door"] not in ["closed", "opening"]:
			return false
		var axis: int = structure["door_axis"]
		var center := _world.door_center(anchor, axis)
		var normal: Vector2i = WorldScript.DOOR_EDGE_NORMALS[axis]
		var position: Vector3 = unit["position"]
		var local := position - center
		var lateral := clampf(local.x * normal.y - local.z * normal.x, -0.5, 0.5)
		var point := center + Vector3(normal.y * lateral, 0.0, -normal.x * lateral)
		var reach := float(Rules.ENEMIES[unit["kind"]]["radius"]) + Rules.MELEE_HAND_REACH
		return absf(local.y) <= 0.4 and Rules.planar_distance_squared(position, point) <= reach * reach \
			and visible_structure(aim_position(unit), point + Vector3.UP * 0.42, anchor, "wall")
	if contact_at(unit, structure["kind"], anchor):
		return true
	var extent: Vector2i = structure.get("extent", Vector2i.ZERO)
	return extent != Vector2i.ZERO and contact_at(unit, structure["kind"], anchor + extent)


func contact_at(unit: Dictionary, kind: String, cell: Vector2i) -> bool:
	var point: Vector3 = _world.center(cell)
	var unit_pos: Vector3 = unit["position"]
	var radius := float(Rules.ENEMIES[unit["kind"]]["radius"]) + Rules.MELEE_HAND_REACH
	var edge := 0.46 if kind == "wall" else (0.35 if kind == "base" else 0.29)
	var nearest := Vector3(clampf(unit_pos.x, point.x - edge, point.x + edge), point.y, clampf(unit_pos.z, point.z - edge, point.z + edge))
	return absf(point.y - unit_pos.y) <= 0.40 and Rules.planar_distance_squared(nearest, unit_pos) <= radius * radius and visible_structure(aim_position(unit), nearest + Vector3.UP * 0.42, cell, kind)


func visible_structure(from: Vector3, target: Vector3, cell: Vector2i, kind: String) -> bool:
	if target == Rules.DEFAULT_POSE:
		return false
	if kind in ["base", "wall"]:
		return _world.trace_hostile_ray(from, target, cell).is_empty()
	return _world.clear_hostile_ray(from, target)


func door_approach(structure: Dictionary, unit: Dictionary) -> Vector3:
	var from: Vector3 = unit["position"]
	var axis: int = structure["door_axis"]
	var edge := _world.door_center(structure["cell"], axis)
	var normal: Vector2i = WorldScript.DOOR_EDGE_NORMALS[axis]
	var out := Vector3(normal.x, 0.0, normal.y)
	var side := 1.0 if (from - edge).dot(out) > 0.0 else -1.0
	var radius := float(Rules.ENEMIES[unit["kind"]]["radius"])
	return edge + out * (side * (radius + 0.035))


func structure_aim(unit: Dictionary, structure: Dictionary, from: Vector3, max_distance_squared: float = INF) -> Vector3:
	var point: Vector3 = _world.center(structure["cell"]) + Vector3.UP * 0.43
	if structure.has("door_axis"):
		return _world.door_center(structure["cell"], structure["door_axis"]) + Vector3.UP * 0.43
	var extent: Vector2i = structure.get("extent", Vector2i.ZERO)
	if extent != Vector2i.ZERO:
		var other: Vector2i = structure["cell"] + extent
		var side: Vector3 = _world.center(other) + Vector3.UP * 0.43
		var best := from.distance_squared_to(point)
		if not visible_structure(from, point, structure["cell"], structure["kind"]):
			best = INF
			point = Rules.DEFAULT_POSE
		var side_gap := from.distance_squared_to(side)
		if side_gap <= max_distance_squared and side_gap < best and visible_structure(from, side, other, structure["kind"]):
			return side
		return point
	if structure["support"] != "soil":
		return point
	if unit["kind"] != "ranged":
		return Rules.DEFAULT_POSE
	var best := INF
	var seen := Rules.DEFAULT_POSE
	for muzzle: Vector3 in structure["muzzles"]:
		var gap := from.distance_squared_to(muzzle)
		if gap <= max_distance_squared and gap < best and _world.clear_hostile_ray(from, muzzle):
			best = gap
			seen = muzzle
	return seen


func structure_aim_cell(structure: Dictionary, point: Vector3) -> Vector2i:
	if point.is_finite() and structure.get("extent", Vector2i.ZERO) != Vector2i.ZERO:
		return _world.cell_at(point)
	return structure["cell"]


func siege_aim_cell(unit: Dictionary, structure: Dictionary, extent: Vector2i) -> Vector2i:
	var revision: int = _world.terrain_revision
	if _siege_aim_revision != revision:
		_siege_aim_cache.clear()
		_siege_aim_revision = revision
	var id: String = unit["id"]
	var from := aim_position(unit)
	var anchor: Vector2i = structure["cell"]
	var known: Variant = _siege_aim_cache.get(id)
	# Only this unit's previous rays can answer from an unchanged point and terrain revision.
	if known != null and known["from"] == from and known["target"] == structure["id"] \
			and known["anchor"] == anchor and known["extent"] == extent:
		return known["cell"]
	var seen := structure_aim(unit, structure, from)
	var cell := _world.cell_at(seen) if seen.is_finite() else anchor
	_siege_aim_cache[id] = {"from": from, "target": structure["id"], "anchor": anchor, "extent": extent, "cell": cell}
	return cell


func attack_capacity(kind: String) -> int:
	return Rules.PLAYER_SLOTS if kind == "player" else (1 if kind == "soil" else Rules.WALL_SLOTS)


func start_attack(unit: Dictionary, kind: String, id: String, point: Vector3, cell: Vector2i = Rules.NO_CELL) -> bool:
	var data: Dictionary = Rules.ENEMIES[unit["kind"]]
	var key := kind + ":" + id
	var cap := attack_capacity(kind)
	var size := mini(int(data["slots"]), cap)
	var occupied := int(attacks.get(key, 0))
	var reserve := kind == "structure" and not breach_slot_ready(unit, id)
	if diagnostics != null:
		diagnostics.note_slot(unit, key, occupied, size, cap, int(game.tick), reserve)
	if reserve or occupied + size > cap:
		return false
	if kind == "structure" and unit["kind"] == "heavy":
		_breach_attack_leaders.erase(id)
	attacks[key] = occupied + size
	var windup := int(data["windup"])
	if kind in ["ranged", "major"]:
		windup = int(data["windup"])
	unit["swing"] = {"kind": kind, "id": id, "at": game.tick + windup, "point": point, "cell": cell, "slot": key, "size": size}
	unit.erase("move_to")
	unit.erase("crowd_detour")
	unit.erase("crowd_since")
	unit.erase("lane_retry_at")
	note_defense_engagement(unit)
	if game.profile_timing:
		if kind == "ranged":
			game.record_metric("enemy_ranged_windups")
		elif kind == "player":
			game.record_metric("enemy_melee_player_windups")
	if kind == "soil" or (kind == "structure" and unit["kind"] == "heavy"):
		game.visuals.pulse(point, 0.32, Color(1.0, 0.47, 0.22), game.tick, windup)
	return true


func breach_slot_ready(unit: Dictionary, id: String) -> bool:
	if unit["duty"] != "raid" or game.structures.by_id.get(id, {}).get("kind") != "wall":
		return true
	var leader: Dictionary = units.get(_breach_attack_leaders.get(id, ""), {})
	if not leader.is_empty() and leader["id"] != unit["id"] and leader["duty"] == "raid" \
			and float(leader["hp"]) > 0.0 and leader["siege"] == id \
			and game.tick >= int(leader["recover_until"]) and structure_contact(leader, id):
		# Existing windups may finish. Reserve the next free structure slots
		# for the demolition unit that has physically reached this face.
		return false
	_breach_attack_leaders.erase(id)
	if unit["kind"] == "heavy":
		_breach_attack_leaders[id] = unit["id"]
	return true


func note_defense_engagement(unit: Dictionary) -> void:
	if unit["duty"] == "defense" and not camp["alarm"].is_empty() and _world.camp_contains(unit["cell"]):
		camp["alarm"]["last_engagement"] = game.tick
	if game.profile_timing and unit["duty"] == "defense":
		game.record_first_metric_tick("camp_defense_first_threat_tick")


func claim_active_swing(unit: Dictionary) -> void:
	var swing: Dictionary = unit["swing"]
	if not swing.is_empty() and game.tick <= int(swing["at"]):
		var key: String = swing["slot"]
		attacks[key] = int(attacks.get(key, 0)) + int(swing["size"])


func land_attack(unit: Dictionary, swing: Dictionary, run: Dictionary) -> void:
	unit["swing"] = {}
	var kind: String = swing["kind"]
	var id: String = swing["id"]
	var attrs: Dictionary = Rules.ENEMIES[unit["kind"]]
	var attack := float(attrs["player"]) * (Rules.CAMP_FRENZY if bool(unit["boosted"]) else 1.0)
	var wall := float(attrs["wall"]) * (Rules.CAMP_FRENZY if bool(unit["boosted"]) else 1.0)
	if int(unit.get("fear_until", 0)) > game.tick or game.structures.feared(unit["position"]):
		wall *= Rules.FEAR_WALL_MULTIPLIER
	unit["recover_until"] = game.tick + maxi(1, int(attrs["player_period"] if kind in ["player", "enemy", "ranged"] else attrs["wall_period"]) - int(attrs["windup"]))
	match kind:
		"player":
			if player_contact(unit, run):
				var previous_hp := float(run["hp"]) if game.profile_timing or diagnostics != null else 0.0
				game.damage_player(attack, unit["position"], run, unit["kind"])
				if float(run["hp"]) < previous_hp:
					if diagnostics != null:
						diagnostics.note_attack(unit, kind, id, int(game.tick), true)
					if game.profile_timing:
						game.record_metric("enemy_melee_hits_player")
						if unit["source"] in ["pioneer", "main"]:
							game.record_first_metric_tick(unit["source"] + "_first_defense_engagement_tick")
		"enemy":
			if enemy_contact(unit, id):
				var victim: Dictionary = units[id] if diagnostics != null else {}
				var previous_hp := float(victim.get("hp", 0.0))
				damage_enemy(id, attack, "enemy", aim_position(unit), run, String(unit["id"]))
				if diagnostics != null and float(victim.get("hp", 0.0)) < previous_hp:
					diagnostics.note_attack(unit, kind, id, int(game.tick), true)
		"structure":
			if structure_contact(unit, id):
				if game.profile_timing and unit["source"] in ["pioneer", "main"]:
					var structure: Dictionary = game.structures.by_id.get(id, {})
					game.record_first_metric_tick(unit["source"] + "_first_defense_engagement_tick")
					if structure.get("kind") == "wall":
						game.record_metric(unit["source"] + "_wall_hits")
						game.record_first_metric_tick(unit["source"] + "_first_wall_hit_tick")
				var building: Dictionary = game.structures.by_id.get(id, {}) if diagnostics != null else {}
				var previous_hp := float(building.get("hp", 0.0)) + float(building.get("high_hp", 0.0))
				game.damage_structure(id, wall, run, "", unit["position"])
				if diagnostics != null and (not game.structures.by_id.has(id) \
						or float(building.get("hp", 0.0)) + float(building.get("high_hp", 0.0)) < previous_hp):
					diagnostics.note_attack(unit, kind, id, int(game.tick), true)
		"soil":
			if touches_soil_face(unit, swing["cell"]):
				var dug: Dictionary = game.damage_soil(swing["cell"], float(attrs["dig"]), "demon" if unit["kind"] == "demon" else "horde", run)
				if diagnostics != null and dug.get("ok", false):
					diagnostics.note_attack(unit, kind, id, int(game.tick), true)
				if game.profile_timing and dug.get("ok", false) and unit["source"] in ["pioneer", "main"]:
					game.record_metric(unit["source"] + "_soil_hits")
					game.record_first_metric_tick(unit["source"] + "_first_soil_hit_tick")
					if dug.get("destroyed", false):
						game.record_metric(unit["source"] + "_soil_destroyed")
						game.record_first_metric_tick(unit["source"] + "_first_soil_destroyed_tick")
		"ranged":
			var from := aim_position(unit)
			var point: Vector3 = swing["point"]
			var target: Dictionary = game.structures.by_id.get(id, {})
			if target.is_empty() and swing.get("focus_kind") == "structure":
				return
			if id == "player" and int(unit["visible_at"]) > int(swing.get("look_at", game.tick)) \
					and game.tick - int(unit["visible_at"]) < Rules.VISION_TICKS:
				var direct: Vector3 = unit["seen_player_position"] + Vector3.UP * 0.46
				var adjustment := aimed_lead(unit, from, direct, 0.0) - point
				var candidate := point + adjustment.limit_length(RANGED_AIM_ADJUSTMENT)
				if _world.clear_hostile_ray(from, candidate):
					point = candidate
			game.launch_ranged(from, point, id, attack if target.is_empty() else wall, String(unit["id"]))
			if diagnostics != null:
				diagnostics.note_attack(unit, kind, id, int(game.tick), true)
			if game.profile_timing:
				game.record_metric("enemy_ranged_launched")
		"major":
			if unit["kind"] == "boss":
				unit["charge"] = {"from": unit["position"], "until": game.tick + 13, "swing": swing, "wall": wall, "attack": attack}
				unit["phase"] = "charge"
			else:
				resolve_major_attack(unit, swing, wall, attack, run, unit["position"])
				unit["phase"] = "recover"


func try_ranged_attack(unit: Dictionary, target: Dictionary, run: Dictionary) -> bool:
	var from := aim_position(unit)
	var aim: Vector3 = target["point"] + Vector3.UP * 0.46
	var id := String(target.get("id", ""))
	if target["kind"] == "structure":
		var structure: Dictionary = game.structures.by_id[id]
		aim = structure_aim(unit, structure, from)
		if not visible_structure(from, aim, structure_aim_cell(structure, aim), structure["kind"]):
			return false
	elif not _world.clear_hostile_ray(from, aim):
		return false
	if from.distance_to(aim) > Rules.RANGED_RANGE:
		return false
	if id == "player":
		aim = aimed_lead(unit, from, aim, 0.25)
	if not start_attack(unit, "ranged", id, aim):
		return false
	unit["swing"]["look_at"] = unit["visible_at"]
	unit["swing"]["focus_kind"] = target["kind"]
	if id == "player" and not _world.is_position_visible(unit["position"]):
		game.alert(run, "ranged_windup", unit["position"], OfficeText.line("远程敌人正在瞄准"))
	game.visuals.tracer(from, aim, Color(1.0, 0.32, 0.35), game.tick, int(Rules.ENEMIES["ranged"]["windup"]))
	game.visuals.pulse(aim, 0.36, Color(1.0, 0.36, 0.33), game.tick, int(Rules.ENEMIES["ranged"]["windup"]))
	return true


func aimed_lead(unit: Dictionary, from: Vector3, observed: Vector3, prelaunch: float) -> Vector3:
	var seen: Array = unit.get("last_seen_velocity", [0.0, 0.0])
	var velocity := Vector3(float(seen[0]), 0.0, float(seen[1]))
	var flight_time := from.distance_to(observed) / Rules.RANGED_SPEED
	var prediction := observed + (velocity * (prelaunch + flight_time)).limit_length(RANGED_LEAD_LIMIT)
	prediction = from + (prediction - from).limit_length(Rules.RANGED_RANGE)
	return prediction if _world.clear_hostile_ray(from, prediction) else observed


func try_major_attack(unit: Dictionary, target: Dictionary, run: Dictionary) -> bool:
	var source: Vector3 = unit["position"]
	var point: Vector3 = target["point"]
	var range_limit := 2.55 if unit["kind"] == "boss" else 1.75
	if Rules.planar_distance(source, point) > range_limit or absf(source.y - point.y) > 0.50:
		return false
	var id := String(target.get("id", ""))
	var from := aim_position(unit)
	var building: Dictionary = game.structures.by_id.get(id, {})
	var aim := point + Vector3.UP * 0.45
	if not building.is_empty():
		if not visible_structure(from, aim, structure_aim_cell(building, aim), building["kind"]):
			return false
	elif not _world.clear_hostile_ray(from, aim):
		return false
	if target["kind"] == "player" and not _world.clear_hostile_ray(from, game.player_point(run) + Vector3.UP * 0.53):
		return false
	var trajectory := Vector3(point.x - source.x, 0.0, point.z - source.z).normalized()
	if trajectory.length_squared() < 0.001:
		trajectory = Vector3.FORWARD
	var locked := source + trajectory * range_limit
	if not start_attack(unit, "major", id, locked):
		return false
	unit["swing"]["original"] = point
	unit["phase"] = "windup"
	var duration := int(Rules.ENEMIES[unit["kind"]]["windup"])
	var tint := Color(0.99, 0.39, 0.20) if unit["kind"] == "boss" else Color(0.87, 0.32, 0.98)
	game.visuals.tracer(source + Vector3.UP * 0.13, locked + Vector3.UP * 0.13, tint, game.tick, duration, 0.22)
	game.visuals.pulse(locked + Vector3.UP * 0.12, 0.61, tint, game.tick, duration)
	return true


func step_charge(unit: Dictionary, run: Dictionary) -> void:
	var charge: Dictionary = unit["charge"]
	var end: Vector3 = charge["swing"]["point"]
	var position: Vector3 = unit["position"]
	var forward := Vector3(end.x - position.x, 0.0, end.z - position.z).limit_length(0.135)
	if game.tick < int(charge["until"]) and forward.length_squared() > 0.0001 and try_move(unit, forward, run):
		return
	resolve_major_attack(unit, charge["swing"], float(charge["wall"]), float(charge["attack"]), run, charge["from"])
	unit.erase("charge")
	unit["phase"] = "recover"
	unit["recover_until"] = game.tick + int(Rules.ENEMIES["boss"]["wall_period"]) - int(Rules.ENEMIES["boss"]["windup"])


func resolve_major_attack(unit: Dictionary, swing: Dictionary, wall: float, attack: float, run: Dictionary, source: Vector3) -> void:
	var end: Vector3 = swing["point"]
	var width := 0.61 if unit["kind"] == "boss" else 0.73
	var from := source + Vector3.UP * float(Rules.ENEMIES[unit["kind"]]["height"]) * 0.64
	var target_id: String = swing["id"]
	for building: Dictionary in game.structures.by_id.values():
		if building["support"] == "soil" or (target_id != building["id"] and building["kind"] != "wall"):
			continue
		for cell: Vector2i in game.structures.cells_for(building):
			var point: Vector3 = _world.center(cell)
			if building.has("door_axis"):
				if building["door"] not in ["closed", "opening"] \
						or (target_id != building["id"] and not _world.door_intersects_lane(cell, building["door_axis"], source, end)):
					continue
				point = _world.door_center(cell, building["door_axis"])
			if lane_contact(source, end, point, width + 0.35) and visible_structure(from, point + Vector3.UP * 0.43, cell, building["kind"]):
				game.damage_structure(building["id"], wall, run, String(unit["kind"]), source)
				break
	var player: Vector3 = game.player_point(run)
	if lane_contact(source, end, player, width) and _world.clear_hostile_ray(from, player + Vector3.UP * 0.43):
		game.damage_player(attack, source, run, String(unit["kind"]))
	if unit["kind"] == "demon":
		for body: Dictionary in nearby(source, 3.0):
			if body["id"] != unit["id"] and not body["sleeping"] and lane_contact(source, end, body["position"], width) and _world.clear_hostile_ray(from, aim_position(body)):
				damage_enemy(body["id"], attack * 3.0, "demon", source, run)
	game.visuals.pulse(end, width, Color(1.0, 0.26, 0.31), game.tick, 28)


func lane_contact(a: Vector3, b: Vector3, point: Vector3, width: float) -> bool:
	if absf(a.y - point.y) > 0.53:
		return false
	var flat := Vector3(point.x, a.y, point.z)
	return a.lerp(b, Rules.closest_segment_parameter(a, b, flat)).distance_to(flat) <= width


func move_towards(unit: Dictionary, goal: Vector3, run: Dictionary) -> void:
	var serial := int(unit["serial"])
	var t := _step_tick if _stepping else int(game.tick)
	if (t + serial) % PLAN_TICKS == 0 and t >= int(unit.get("move_wait", 0)):
		plan_motion(unit, goal, run, serial)
	apply_motion(unit, run)


func plan_motion(unit: Dictionary, goal: Vector3, run: Dictionary, serial: int) -> void:
	var previous: Variant = unit.get("move_to")
	var previous_goal: Vector3 = unit["goal"]
	unit.erase("move_to")
	unit["goal"] = goal
	var position: Vector3 = unit["position"]
	var from_cell: Vector2i = unit["cell"]
	var target: Vector2i = _world.cell_at(goal)
	var pocket: Variant = active_crowd_waypoint(unit, goal, int(game.tick))
	if pocket != null:
		unit["move_to"] = pocket
		return
	if not _world.inside(target) or Rules.planar_distance_squared(position, goal) < 0.0036:
		return
	var def: Dictionary = Rules.ENEMIES[unit["kind"]]
	var dig := float(def["dig"])
	var dig_dps := dig * 100.0 / float(def["wall_period"])
	var local_defense: bool = unit["duty"] == "defense" and bool(unit.get("local_defense", false))
	var next := target
	if from_cell != target and (maxi(absi(target.x - from_cell.x), absi(target.y - from_cell.y)) > 1 or not _world.can_move(position, goal)):
		next = path_step(unit, target, dig_dps, float(def["speed"]))
		if next == WorldScript.NAVIGATION_PENDING:
			keep_pending_waypoint(unit, previous, previous_goal, goal, def)
			return
	if next == from_cell and target != from_cell:
		if local_defense:
			return
		if unit["duty"] == "raid":
			if not plan_breach(unit, target, run, dig_dps, float(def["speed"]), previous, previous_goal):
				if diagnostics != null:
					diagnostics.note_block(unit, "no_assault_route", int(game.tick))
				unit["move_wait"] = game.tick + 8 + serial % 7
			return
		var wall := perceived_blocker(unit, target)
		if not wall.is_empty():
			unit["siege"] = wall["id"]
			target = wall["cell"]
			goal = _world.center(target)
			if wall.has("door_axis"):
				goal = door_approach(wall, unit)
				target = _world.cell_at(goal)
				if structure_contact(unit, wall["id"]):
					perform_target(unit, {"kind": "structure", "id": wall["id"], "point": goal, "cell": wall["cell"]}, run)
					return
			next = path_step(unit, target, dig_dps, float(def["speed"]))
			if next == WorldScript.NAVIGATION_PENDING:
				return
		else:
			if diagnostics != null:
				diagnostics.note_block(unit, "no_route", int(game.tick))
			unit["move_wait"] = game.tick + 8 + serial % 7
			return
	if next == from_cell and target != from_cell:
		if diagnostics != null:
			diagnostics.note_block(unit, "no_route_to_blocker", int(game.tick))
		unit["move_wait"] = game.tick + 8 + serial % 7
		return
	if local_defense and not _world.camp_contains(next):
		return
	var neighbor: Dictionary = game.structures.by_cell.get(next, {})
	var solid_wall: bool = neighbor.get("kind") == "wall" and neighbor.get("door") == "closed" and not neighbor.has("door_axis")
	if solid_wall and structure_contact(unit, String(neighbor["id"])):
		if game.tick >= int(unit["recover_until"]):
			var danger := {"kind": "structure", "id": neighbor["id"], "point": _world.center(next), "cell": next}
			perform_target(unit, danger, run)
		return
	if dig > 0.0 and next != from_cell and _world.cell_kind(next) == "soil" and touches_soil_face(unit, next):
		if game.tick >= int(unit["recover_until"]):
			var point: Vector3 = _world.center(next)
			if not start_attack(unit, "soil", str(next), point + Vector3.UP * 0.17, next):
				queue_attack_lane(unit, point)
		return
	var destination: Vector3 = goal if next == target else _world.center(next)
	if next != target:
		var lane := float((serial % 5) - 2) * 0.09
		var step_direction := next - from_cell
		destination += Vector3(-step_direction.y * lane, 0.0, step_direction.x * lane)
	unit["move_to"] = destination


func plan_breach(unit: Dictionary, goal: Vector2i, run: Dictionary, dig_dps: float, speed: float,
		previous: Variant, previous_goal: Vector3) -> bool:
	var from_cell: Vector2i = unit["cell"]
	var step: Vector2i = _world.breach_next_step(from_cell, goal, dig_dps, speed)
	if step == WorldScript.NAVIGATION_PENDING:
		keep_pending_waypoint(unit, previous, previous_goal, _world.center(goal), Rules.ENEMIES[unit["kind"]])
		return true
	if step == from_cell:
		return false
	var door: Vector2i = _world.directional_door_cell(from_cell, step)
	var block_cell := step if door == Rules.NO_CELL else door
	var wall: Dictionary = game.structures.by_cell.get(block_cell, {})
	var solid: bool = wall.get("kind") == "wall" and wall.get("door") == "closed" and not wall.has("door_axis")
	if door != Rules.NO_CELL or solid:
		if wall.get("kind") != "wall":
			return false
		var id: String = wall["id"]
		var door_point: Vector3 = door_approach(wall, unit) if wall.has("door_axis") else _world.center(block_cell)
		var face: Vector3 = _world.door_center(wall["cell"], wall["door_axis"]) if wall.has("door_axis") else door_point
		if diagnostics != null:
			diagnostics.note_breach(unit, goal, block_cell, id, int(game.tick))
		var contact := structure_contact(unit, id)
		if not contact and not visible_structure(aim_position(unit), face + Vector3.UP * 0.41, block_cell, "wall"):
			return false
		# The predicted route never crosses the shut edge. Take the ordinary
		# attack action from its near side, then let terrain revision replan.
		unit["siege"] = id
		if contact:
			unit["holds_target"] = perform_target(unit, {"kind": "structure", "id": id,
				"point": door_point, "cell": block_cell}, run)
		elif wall.has("door_axis"):
			unit["move_to"] = door_point
		else:
			unit["move_to"] = _world.center(from_cell).lerp(face, 0.43)
		return true
	if _world.cell_kind(step) == "soil":
		if dig_dps <= 0.0:
			return false
		if touches_soil_face(unit, step):
			if game.tick >= int(unit["recover_until"]):
				var soil_point: Vector3 = _world.center(step)
				if not start_attack(unit, "soil", str(step), soil_point + Vector3.UP * 0.17, step):
					queue_attack_lane(unit, soil_point)
			return true
	var position: Vector3 = unit["position"]
	var destination: Vector3 = _world.center(step)
	var radius := float(Rules.ENEMIES[unit["kind"]]["radius"]) * TERRAIN_BODY_SCALE
	if _world.cell_kind(step) == "soil" or _world.can_move(position, destination, radius):
		unit["move_to"] = destination
		return true
	return false


func keep_pending_waypoint(unit: Dictionary, previous: Variant, previous_goal: Vector3, goal: Vector3, traits: Dictionary) -> void:
	if diagnostics != null:
		diagnostics.note_block(unit, "path_pending", int(game.tick))
	# Continue a nearby proven segment while the shared field finishes a slightly
	# changed goal. A new task or a closed edge may not inherit that segment.
	if previous == null or Rules.planar_distance_squared(previous_goal, goal) > 1.30 ** 2:
		return
	var position: Vector3 = unit["position"]
	var point: Vector3 = previous
	var radius := float(traits["radius"]) * TERRAIN_BODY_SCALE
	if Rules.planar_distance_squared(position, point) <= 1.50 ** 2 and _world.can_move(position, point, radius):
		unit["move_to"] = point


func apply_motion(unit: Dictionary, run: Dictionary) -> void:
	var waypoint: Variant = unit.get("move_to")
	var t := _step_tick if _stepping else int(game.tick)
	if waypoint == null or t < int(unit.get("move_wait", 0)):
		return
	var serial := int(unit["serial"])
	var traits: Dictionary = Rules.ENEMIES[unit["kind"]]
	var speed := float(traits["speed"])
	if unit["anger"]:
		speed *= 2.0
	if Content.ELEMENTS_ENABLED and t < int(unit["slow_until"]):
		speed *= Rules.WATER_MULTIPLIER
	if unit["duty"] == "carrying":
		speed *= 0.60
	var stride_ticks := 1 if speed > 3.0 else 2
	if (t + serial) % stride_ticks != 0:
		return
	var position: Vector3 = unit["position"]
	var destination: Vector3 = waypoint
	var direction := Vector3(destination.x - position.x, 0.0, destination.z - position.z)
	if direction.length_squared() < 0.00001:
		unit.erase("move_to")
		return
	var stride := speed * Rules.TICK_SECONDS * stride_ticks
	var delta := direction.limit_length(stride)
	var sidesteps := _sidestep_left if serial % 2 == 0 else _sidestep_right
	var motion := _move_with_sidestep_options(unit, position, delta, run, MAX_MOTION_STEP, traits, sidesteps)
	if motion == MotionResult.ADVANCED:
		unit.erase("crowd_since")
		return
	# A nearly perpendicular move avoids immediate contact but does not clear
	# a congested approach. Let that unit choose another route through local space.
	var since := int(unit.get("crowd_since", t))
	unit["crowd_since"] = since
	if t >= since + CROWD_RETRY_TICKS and not unit.has("crowd_detour"):
		unit["crowd_since"] = t
		var close_to_goal := Rules.planar_distance_squared(position, unit["goal"]) <= 1.20 ** 2
		if choose_crowd_detour(unit, direction, traits, t, unit["goal"], false, stride if close_to_goal else 0.0):
			unit["move_to"] = unit["crowd_detour"]["point"]
			return
		if close_to_goal and motion == MotionResult.BLOCKED \
				and not can_stand(position + delta, float(traits["radius"]), unit["id"]):
			# A nearby ally can block the first stride of an otherwise clear
			# lane. A legal shoulder step gives pursuit room to turn back in.
			var side := Vector3(-delta.z, 0.0, delta.x)
			if serial % 2 == 0:
				side = -side
			var along := delta * 0.32
			var step_length := delta.length()
			if try_move(unit, (along + side).normalized() * step_length, run, MAX_MOTION_STEP) \
					or try_move(unit, (along - side).normalized() * step_length, run, MAX_MOTION_STEP):
				return
	if diagnostics != null and motion == MotionResult.YIELDED:
		diagnostics.note_block(unit, "crowd_yield_no_progress", t)
	if motion == MotionResult.BLOCKED:
		unit["move_wait"] = t + 4 + serial % 4
		unit.erase("move_to")


func active_crowd_waypoint(unit: Dictionary, goal: Vector3, tick: int) -> Variant:
	var detour: Dictionary = unit.get("crowd_detour", {})
	if detour.is_empty():
		return null
	var point: Vector3 = detour["point"]
	var position: Vector3 = unit["position"]
	if tick >= int(detour["until"]) or Rules.planar_distance_squared(goal, detour.get("goal", goal)) > 0.60 ** 2:
		unit.erase("crowd_detour")
		return null
	var revision := _world.terrain_revision
	if revision != int(detour.get("revision", revision)):
		var radius := float(Rules.ENEMIES[unit["kind"]]["radius"]) * TERRAIN_BODY_SCALE
		if not _world.can_move(position, point, radius):
			unit.erase("crowd_detour")
			return null
		detour["revision"] = revision
	if Rules.planar_distance_squared(position, point) <= 0.10 ** 2:
		var key: String = detour.get("attack_key", "")
		if not key.is_empty():
			var capacity := attack_capacity(key.get_slice(":", 0))
			var needed := mini(int(Rules.ENEMIES[unit["kind"]]["slots"]), capacity)
			if int(attacks.get(key, 0)) + needed > capacity:
				if diagnostics != null:
					diagnostics.note_block(unit, "attack_waiting_slot", tick)
				return position
		unit.erase("crowd_detour")
		return null
	return point


func choose_crowd_detour(unit: Dictionary, direction: Vector3, traits: Dictionary, tick: int,
		goal: Vector3 = Rules.DEFAULT_POSE, waiting_for_slot: bool = false, first_stride: float = 0.0) -> bool:
	var position: Vector3 = unit["position"]
	var radius := float(traits["radius"])
	var cell: Vector2i = unit["cell"]
	var heading := Vector3(direction.x, 0.0, direction.z).normalized()
	if heading.is_zero_approx():
		return false
	var tangent := Vector3(-heading.z, 0.0, heading.x)
	if (int(unit["serial"]) + floori(float(tick) / CROWD_RETRY_TICKS)) % 2 == 0:
		tangent = -tangent
	var offsets: Array[Vector3] = [tangent, -tangent, -heading]
	if not waiting_for_slot:
		offsets = [(tangent + heading * 0.40).normalized(), (-tangent + heading * 0.40).normalized(),
			tangent, -tangent, -heading]
	# Sample only local clear space. The normal movement step still enforces
	# capacity, occupied points and terrain on every stride.
	for offset: Vector3 in offsets:
		var candidate := position + offset * 0.74
		var slot := _world.cell_at(candidate)
		if not _world.inside(slot) or (slot != cell and space_left(slot) < int(traits["cells"])) \
				or (unit.get("local_defense", false) and not _world.camp_contains(slot)) \
				or not _world.can_move(position, candidate, radius * TERRAIN_BODY_SCALE):
			continue
		candidate.y = float(_world.height_at_cell(slot, candidate))
		if first_stride > 0.0 and not can_stand(position + offset * minf(first_stride, 0.74), radius, unit["id"]):
			continue
		if not can_stand(position.lerp(candidate, 0.5), radius, unit["id"]) \
				or not can_stand(candidate, radius, unit["id"]):
			continue
		unit["crowd_detour"] = {"point": candidate, "until": tick + CROWD_DETOUR_TICKS,
			"goal": goal if goal.is_finite() else candidate, "revision": _world.terrain_revision}
		return true
	return false


func perceived_blocker(unit: Dictionary, target: Vector2i) -> Dictionary:
	var from := aim_position(unit)
	var direction: Vector3 = _world.center(target) - from
	direction.y = 0.0
	var line := direction.normalized()
	var best := Rules.VISION_RADIUS * Rules.VISION_RADIUS
	var result: Dictionary = {}
	for structure: Dictionary in nearby_closed_walls(from):
		if siege_retry_pending(unit, structure["id"], game.tick):
			continue
		for cell: Vector2i in game.structures.cells_for(structure):
			var point: Vector3 = _world.center(cell)
			if structure.has("door_axis"):
				if not _world.door_intersects_lane(cell, structure["door_axis"], from, _world.center(target)):
					continue
				point = _world.door_center(cell, structure["door_axis"])
			var gap := point - from
			gap.y = 0.0
			var distance := gap.length_squared()
			var along := gap.dot(line)
			if distance >= best or along <= 0.0 or distance - along * along > 1.25 \
					or not visible_structure(from, point + Vector3.UP * 0.40, cell, "wall"):
				continue
			best = distance
			result = structure if cell == structure["cell"] else {"id": structure["id"], "cell": cell}
	return result


func nearby_closed_walls(from: Vector3) -> Array:
	var revision: int = _world.terrain_revision
	if blocker_revision != revision:
		blocker_cache.clear()
		blocker_revision = revision
	var cell := _world.cell_at(from)
	var cached: Variant = blocker_cache.get(cell)
	if cached != null:
		return cached
	if blocker_cache.size() >= MAX_BLOCKER_CACHE:
		blocker_cache.clear()
	var candidates: Array[Dictionary] = []
	var radius_squared := Rules.VISION_RADIUS * Rules.VISION_RADIUS
	# Minimum planar distance from the wall center to any point in this tile.
	# The sector supplies candidates in original structure insertion order.
	for structure: Dictionary in structures_in_sight_sector(from):
		if structure["kind"] != "wall" or (structure["door"] != "closed" \
				and not (structure.has("door_axis") and structure["door"] == "opening")):
			continue
		for occupied: Vector2i in game.structures.cells_for(structure):
			var offset := occupied - cell
			var x := maxf(0.0, float(absi(offset.x)) - 0.5)
			var z := maxf(0.0, float(absi(offset.y)) - 0.5)
			if x * x + z * z <= radius_squared:
				candidates.append(structure)
				break
	blocker_cache[cell] = candidates
	return candidates


func path_step(unit: Dictionary, target: Vector2i, dig_dps: float, speed: float) -> Vector2i:
	var id: String = unit["id"]
	var from: Vector2i = unit["cell"]
	var revision: int = _world.terrain_revision
	var known: Dictionary = path_cache.get(id, {})
	if known.get("from") == from and known.get("goal") == target and int(known["revision"]) == revision and game.tick < int(known["until"]):
		return known["next"]
	var shared_speed := speed if dig_dps > 0.0 else 2.0
	var next: Vector2i = _world.next_step(from, target, dig_dps, shared_speed, true)
	if diagnostics != null:
		diagnostics.note_path(unit, target, known, revision, next, int(game.tick))
	if next == WorldScript.NAVIGATION_PENDING:
		# Retry at the normal planning cadence when the shared field has more work.
		return next
	path_cache[id] = {"from": from, "goal": target, "next": next, "revision": revision, "until": game.tick + 7 + int(unit["serial"]) % 6}
	return next


func try_move(unit: Dictionary, delta: Vector3, run: Dictionary, max_step: float = INF) -> bool:
	return _move_with_sidestep_options(unit, unit["position"], delta, run, max_step,
		Rules.ENEMIES[unit["kind"]], NO_SIDESTEPS) != MotionResult.BLOCKED


func _move_with_sidestep_options(unit: Dictionary, position: Vector3, delta: Vector3, run: Dictionary, max_step: float,
		traits: Dictionary, sidesteps: Array[Basis]) -> MotionResult:
	var from_cell: Vector2i = unit["cell"]
	var id: String = unit["id"]
	var radius := float(traits["radius"])
	var required := int(traits["cells"])
	var collision_radius := radius * TERRAIN_BODY_SCALE
	var player: Vector3 = _player_position if _stepping else game.player_point(run)
	var player_clearance := Rules.PLAYER_RADIUS + radius * 0.72
	var max_step_squared := max_step * max_step
	var full_cell: Variant = null
	var blocker_position := Vector3.ZERO
	var blocker_clearance_squared := 0.0
	var reason := ""
	for attempt: int in range(sidesteps.size() + 1):
		var next := position + (delta if attempt == 0 else sidesteps[attempt - 1] * delta)
		# Failed attempts leave the live buckets intact. A sidestep keeps the tested height.
		if blocker_clearance_squared > 0.0:
			var gap_x := blocker_position.x - next.x
			var gap_z := blocker_position.z - next.z
			if gap_x * gap_x + gap_z * gap_z < blocker_clearance_squared:
				continue
		var cell := _world.cell_at(next)
		if cell != from_cell:
			if bool(unit.get("local_defense", false)) and unit["duty"] == "defense" and not _world.camp_contains(cell):
				reason = "local_boundary"
				continue
			if cell == full_cell:
				continue
			if space_left(cell) < required:
				full_cell = cell
				reason = "cell_full"
				continue
		if not can_stand(next, radius, id):
			reason = "unit_occupied"
			blocker_position = _standing_blocker_position
			blocker_clearance_squared = _standing_blocker_clearance_squared
			continue
		if cell != from_cell or minf(position.x, next.x) < cell.x + collision_radius \
				or maxf(position.x, next.x) > cell.x + 1.0 - collision_radius \
				or minf(position.z, next.z) < cell.y + collision_radius \
				or maxf(position.z, next.z) > cell.y + 1.0 - collision_radius:
			if not _world.can_move(position, next, collision_radius):
				reason = "terrain_blocked"
				continue
		var dx := next.x - player.x
		var dz := next.z - player.z
		var distance := dx * dx + dz * dz
		if absf(next.y - player.y) < 0.42 and distance < player_clearance * player_clearance and Rules.planar_distance_squared(position, player) > distance:
			reason = "player_occupied"
			continue
		next.y = float(_world.height_at_cell(cell, next))
		var actual := position.distance_squared_to(next)
		if actual > max_step_squared:
			next = position.lerp(next, max_step / sqrt(actual))
			cell = _world.cell_at(next)
			next.y = float(_world.height_at_cell(cell, next))
			if position.distance_squared_to(next) > max_step_squared + 0.000001:
				reason = "height_step"
				continue
		unit["position"] = next
		if cell != from_cell:
			unindex(unit)
			unit["cell"] = cell
			index(unit)
			if unit["duty"] == "raid" and _world.camp_contains(from_cell) and not _world.camp_contains(cell):
				if id in camp["raid"] and not camp["raid_exits"].has(id):
					camp["raid_exits"][id] = _step_tick if _stepping else int(game.tick)
		if game.profile_timing and unit["source"] in ["pioneer", "main"]:
			_profile_wave_arrival(unit, next)
		if game.profile_timing and unit["duty"] == "defense" and not game.metrics.has("camp_defense_first_advance_tick") \
				and Rules.planar_distance_squared(unit["defense_origin"], next) >= 0.20 ** 2:
			game.record_first_metric_tick("camp_defense_first_advance_tick")
		if attempt == 0 or (next - position).dot(delta) >= 0.25 * delta.length_squared():
			return MotionResult.ADVANCED
		return MotionResult.YIELDED
	if diagnostics != null and not reason.is_empty():
		diagnostics.note_block(unit, reason, _step_tick if _stepping else int(game.tick))
	return MotionResult.BLOCKED


func _profile_wave_arrival(unit: Dictionary, point: Vector3) -> void:
	if _profiled_wave_arrivals.has(unit["id"]):
		return
	var source: String = unit["source"]
	var wave: Dictionary = waves.get(source, {})
	if wave.is_empty() or unit["squad"] != wave["id"] or point.distance_squared_to(wave["goal"]) > Flight.HOLD_RADIUS * Flight.HOLD_RADIUS:
		return
	_profiled_wave_arrivals[unit["id"]] = true
	var count_key := source + "_arrivals_in_hold_area"
	game.record_metric(count_key)
	game.record_first_metric_tick(source + "_first_arrival_tick")
	if int(game.metrics[count_key]) * 2 >= int(wave["count"]):
		game.record_first_metric_tick(source + "_half_wave_arrived_tick")


func assign_carriers(run: Dictionary) -> void:
	if not camp_alive() or not run.has("items"):
		return
	var available := 2
	for unit: Dictionary in units.values():
		if unit["duty"] == "carrying":
			available -= 1
	if available <= 0:
		return
	for item: Dictionary in run["items"].values():
		if item.get("location") != "ground" or item.get("kind") in ["container", "capacity"] or not Content.item_available(item):
			continue
		var point := Rules.read_position(item.get("position", []))
		for unit: Dictionary in nearby(point, 0.44):
			if unit["duty"] != "patrol" or game.tick - int(unit["observed"]) < Rules.MEMORY_TICKS or not String(unit["siege"]).is_empty() or unit["kind"] != "soldier":
				continue
			if not _world.clear_hostile_ray(aim_position(unit), point + Vector3.UP * 0.30):
				continue
			item["location"] = "carried"
			if not item.has("state"):
				item["state"] = {}
			item["state"]["carrier_id"] = unit["id"]
			unit["carry"] = item["id"]
			unit["carry_until"] = game.tick + 2200
			unit["duty"] = "carrying"
			game.alert(run, "carrying", point, OfficeText.line("这是俺拾嘞"))
			available -= 1
			break
		if available <= 0:
			return


func step_carrier(unit: Dictionary, run: Dictionary) -> void:
	var item: Dictionary = run.get("items", {}).get(unit["carry"], {})
	if not Content.item_available(item) or item.get("location") != "carried" or not camp_alive() or game.tick >= int(unit.get("carry_until", -1)):
		drop_carry(unit, run)
		return
	var center: Vector3 = camp["position"]
	var origin: Vector3 = unit["position"]
	if absf(origin.y - center.y) <= 0.40 and Rules.planar_distance(origin, center) <= 1.05 \
			and _world.clear_hostile_ray(aim_position(unit), camp_point()):
		item["location"] = "stolen"
		item["state"].erase("carrier_id")
		item["state"]["camp_id"] = "camp"
		unit["carry"] = ""
		unit["duty"] = "patrol"
		unit.erase("move_to")
		return
	var serial := int(unit["serial"])
	if (game.tick + serial) % PLAN_TICKS != 0 or game.tick < int(unit.get("move_wait", 0)):
		apply_motion(unit, run)
		return
	var camp_cell: Vector2i = camp["cell"]
	var from_cell: Vector2i = unit["cell"]
	var target := Rules.DEFAULT_POSE
	var shortest := INF
	var radius := float(Rules.ENEMIES[unit["kind"]]["radius"])
	var aim_height := float(Rules.ENEMIES[unit["kind"]]["height"]) * 0.64
	var player: Vector3 = game.player_point(run)
	# A mustering point can be several cells away from the camp's item handoff.
	for direction: Vector2i in Rules.DIRECTIONS:
		var edge := camp_cell + direction
		if not _world.is_walkable(edge) or (edge != from_cell and space_left(edge) <= 0):
			continue
		if edge != from_cell:
			var next: Vector2i = _world.next_step(from_cell, edge, 0.0, 2.0)
			if next == from_cell or space_left(next) <= 0:
				continue
		var shore: Vector3 = _world.center(edge)
		if absf(shore.y - center.y) > 0.40:
			continue
		var inward := Vector3(-direction.x, 0.0, -direction.y) * 0.15
		var lateral := Vector3(-direction.y, 0.0, direction.x)
		for offset: float in [0.0, 0.22, -0.22]:
			# Keep the handoff inside its contact radius even at the movement stop margin.
			var approach := shore + inward + lateral * offset
			var cost := Rules.planar_distance_squared(origin, approach)
			var player_blocks := absf(approach.y - player.y) < 0.42 \
				and Rules.planar_distance_squared(approach, player) < (Rules.PLAYER_RADIUS + radius * 0.72) ** 2
			if cost >= shortest or player_blocks or not can_stand(approach, radius, String(unit["id"])) \
					or not _world.clear_hostile_ray(approach + Vector3.UP * aim_height, camp_point()):
				continue
			target = approach
			shortest = cost
	if target == Rules.DEFAULT_POSE:
		unit.erase("move_to")
		return
	move_towards(unit, target, run)


func release_item(item: Dictionary, point: Vector3) -> void:
	item["location"] = "ground"
	item["position"] = Rules.write_position(point)
	item["state"].erase("carrier_id")
	item["state"].erase("camp_id")


func drop_carry(unit: Dictionary, run: Dictionary) -> void:
	var item: Dictionary = run.get("items", {}).get(unit["carry"], {})
	if item.get("location") == "carried" and item.get("state", {}).get("carrier_id") == unit["id"]:
		release_item(item, unit["position"])
	unit["carry"] = ""
	unit["duty"] = "patrol"
	unit.erase("move_to")


func damage_enemy(id: String, amount: float, source: String, origin: Vector3, run: Dictionary, attacker_id: String = "",
		show_damage_text := true) -> void:
	var unit: Dictionary = units.get(id, {})
	if unit.is_empty() or bool(unit["sleeping"]) or amount <= 0.0:
		return
	var damage := minf(float(unit["hp"]), amount)
	unit["hp"] = float(unit["hp"]) - damage
	if game.profile_timing and unit["source"] in ["pioneer", "main"] and source in ["player", "tower", "fire", "explosive"]:
		game.record_metric(unit["source"] + "_defense_damage_received", damage)
		game.record_first_metric_tick(unit["source"] + "_first_defense_engagement_tick")
	if source == "demon" and unit["kind"] != "demon":
		game.record_metric("demon_vs_enemy_hits")
	elif source == "enemy" and unit["kind"] == "demon":
		game.record_metric("enemy_vs_demon_hits")
	if unit["duty"] == "carrying":
		drop_carry(unit, run)
	var point := aim_position(unit)
	if source != "fire":
		if unit["source"] == "camp" and unit["duty"] in ["garrison", "defense"] and _world.camp_contains(unit["cell"]):
			refresh_camp_alarm(point, origin, source, attacker_id, run)
		elif unit["source"] == "camp" and unit["duty"] in ["raid", "patrol"] and source in ["player", "tower", "explosive"]:
			report_disturbance(unit["position"], origin)
			if source == "tower" and camp_alive():
				var tower: Dictionary = game.structures.by_id.get(attacker_id, {})
				if tower.get("kind") == "tower" and _world.clear_hostile_ray(point, origin):
					var previous: Dictionary = camp["known_site"]
					if previous.get("id") != attacker_id or int(game.tick) - int(previous.get("seen", -1000)) >= 100:
						remember_reported_fort({"id": attacker_id, "point": _world.center(tower["cell"]), "seen": game.tick})
	if source == "player" or source == "explosive":
		if game.tick - int(unit["last_strike"]) > Rules.SELF_DEFENSE_TICKS:
			unit["player_hits"] = 0
		if game.tick != int(unit["last_strike"]):
			unit["player_hits"] = int(unit["player_hits"]) + 1
			unit["last_strike"] = game.tick
		if _world.clear_hostile_ray(point, origin):
			remember(unit, origin, game.tick, "combat")
	var lethal := float(unit["hp"]) <= 0.0
	var tier := ShotFeel.tier(damage, lethal)
	var cell: Vector2i = unit["cell"]
	# 伤害数字样式按分档区分：普通 / 暴击 / 击杀。
	var style := "normal"
	if tier == "critical":
		style = "critical"
	elif tier == "kill":
		style = "kill"
	if show_damage_text:
		game.visuals.damage_text(point, damage, game.tick, game.visuals.float_style_color(style),
			Rules.ENEMIES[unit["kind"]]["radius"], style, cell, String(unit["id"]))
	# 统一命中反馈管线。致命一击也**必须**走这里 —— 否则击杀时没有迸裂碎片、
	# 没有创伤值震动，击杀的打击感反而比普通命中弱。
	#
	# 玩家开火已有 visuals.shot() 的精细路径，不重复触发。
	if source != "player":
		game.visuals.impact("enemy", tier, point, point - origin, cell, String(unit["id"]), unit["kind"])
	if float(unit["hp"]) > 0.0:
		return
	game.enemy_died.emit(unit["position"], source)
	game.visuals.enemy_fall(unit["position"], float(Rules.ENEMIES[unit["kind"]]["radius"]), game.tick, int(unit["serial"]))
	if source in ["player", "tower", "fire", "explosive"]:
		var gold := float(Rules.ENEMIES[unit["kind"]]["gold"])
		if gold > 0.0:
			game.credit(run, gold + float(game.level(run, "kill_reward")), "kills")
		if unit["kind"] in ["medium", "heavy", "ranged"] and rng.randf() < 0.13:
			var zone: int = _world.zone_at(unit["cell"])
			var danger := maxi(2 if unit["kind"] == "heavy" else 1, zone)
			game.drop_fragment(run, unit["position"], "form.blueprint", String(unit["id"]), danger)
	if unit["kind"] == "boss":
		boss_site["cleared"] = true
		if source in ["player", "tower", "fire", "explosive"]:
			game.drop_fragment(run, unit["position"], "boss.reward", String(unit["id"]))
			game.alert(run, "boss_defeated", unit["position"], OfficeText.line("攻城巨兽败退，奖励已掉落"))
	if waves.has(unit["source"]):
		var wave: Dictionary = waves[unit["source"]]
		wave["killed"] = int(wave["killed"]) + 1
	killed[unit["source"]] = int(killed.get(unit["source"], 0)) + 1
	unindex(unit)
	units.erase(id)
	path_cache.erase(id)
	_siege_aim_cache.erase(id)
	if id == lone_demon:
		lone_demon = ""


func apply_elements(id: String, fire: bool, water: bool) -> void:
	if not Content.ELEMENTS_ENABLED:
		return
	var unit: Dictionary = units.get(id, {})
	if unit.is_empty() or unit["sleeping"]:
		return
	if fire:
		if int(unit["fire_next"]) < 0:
			unit["fire_next"] = game.tick + Rules.FIRE_INTERVAL
		unit["fire_until"] = game.tick + Rules.FIRE_TIME
	if water:
		unit["slow_until"] = game.tick + Rules.WATER_TIME


func update_run(run: Dictionary) -> void:
	run["camp_hp"] = float(camp.get("hp", 0.0))
	run["camp_max_hp"] = float(camp.get("max_hp", 0.0))
	run["camp_destroyed"] = not camp_alive()
	if game.tick % 10 != 0 and not status_cache.is_empty():
		return
	status_cache = {"phase": camp.get("phase", "destroyed"), "last_release": camp.get("last_release", 0),
		"scouts_dispatched": camp.get("scouts", []).size(),
		"rest_in": maxf(0.0, float(camp.get("rest_until", 0)) - game.tick), "departed": camp.get("departed", 0),
		"blocked": camp.get("production_block", ""), "frenzy": camp.get("frenzy", false), "waves": {},
		"defending": not camp["alarm"].is_empty(), "production_queued": camp["queue"].size()}
	status_cache.merge(living_counts(), true)
	for key: String in waves:
		var wave: Dictionary = waves[key]
		status_cache["waves"][key] = {"queued": int(wave["count"]) - int(wave["spawned"]), "spawned": wave["spawned"], "killed": wave["killed"], "reason": wave["block_reason"]}
	run["combat_status"] = status_cache


func wave_hud_state() -> Dictionary:
	var number := int(camp.get("wave_number", 0))
	var required := next_raid_size()
	var phase := "destroyed"
	var camp_state := "destroyed"
	var active := 0
	var raid_living := 0
	var reserves := 0
	var forecast := {}
	var rest_ticks := 0
	var tick: int = game.tick
	var searching := false
	var fighting := false
	for id: String in camp.get("raid", []):
		var member: Dictionary = units.get(id, {})
		if not member.is_empty() and float(member["hp"]) > 0.0:
			raid_living += 1
		if member.get("duty") != "raid":
			continue
		active += 1
		fighting = fighting or raid_fighting(member, tick)
		if not searching:
			searching = (tick - int(member["observed"]) < Rules.MEMORY_TICKS + SEARCH_TICKS and int(member["search_index"]) < 8) \
				or (strategy.searching(member) if strategy.has_assignment(member) else not _world.camp_contains(member["cell"]))
	if camp_alive():
		phase = "gathering"
		if camp["phase"] == "fighting":
			phase = "fighting" if fighting else ("searching" if searching else "marching")
		elif camp["phase"] == "rest":
			phase = "resting"
			rest_ticks = maxi(0, ceili(float(camp["rest_until"]) - tick))
		var defending := false
		for unit: Dictionary in units.values():
			if unit["source"] != "camp":
				continue
			if unit["duty"] == "garrison" and reserve_present(unit):
				reserves += 1
				if reserves <= required:
					var kind: String = unit["kind"]
					forecast[kind] = int(forecast.get(kind, 0)) + 1
			elif unit["duty"] == "defense":
				defending = true
		var queued: Array = camp["queue"]
		for index: int in maxi(0, required - reserves):
			var kind: String = queued[index] if index < queued.size() else next_camp_kind(index)
			forecast[kind] = int(forecast.get(kind, 0)) + 1
		camp_state = "defending" if defending else ("under_attack" if not camp["alarm"].is_empty() else "normal")
	var first_gate := first_raid_wait(tick) if camp_alive() else 0
	var production_block: String = camp["production_block"]
	var departure_block := "none"
	if camp_state == "destroyed":
		departure_block = "camp_destroyed"
	elif phase == "resting":
		departure_block = "rest"
	elif camp["phase"] == "fighting":
		departure_block = "active_raid"
	elif not camp["alarm"].is_empty():
		departure_block = "camp_alarm"
	elif first_gate > 0:
		departure_block = "first_gate"
	elif reserves < required:
		departure_block = "capacity" if production_block == "active_capacity" else "mustering"
	return {"wave": maxi(1, number + int(phase == "gathering")), "phase": phase, "active": active, "garrison": reserves,
		"next_wave": number + 1, "required": required, "released": camp["raid"].size(),
		"first_departure_wait_ticks": first_gate, "raid_living": raid_living, "raid_assigned": active,
		"raid_departed": camp["raid_exits"].size(), "departure_block": departure_block,
		"reinforcement_queued": camp["queue"].size(), "production_block": production_block,
		"rest_ticks": rest_ticks, "forecast": forecast, "camp_state": camp_state,
		"rest_started_tick": camp["rest_started_at"], "rest_shortening_tick": camp["rest_shortened_at"],
		"last_departure_tick": int(camp["quiet_since"]) if number > 0 else -1}


func state() -> Dictionary:
	return {"units": units, "camp": camp, "waves": waves, "reports": reports, "routes": patrol_routes, "boss": boss_site,
		"rally": rally, "squad_notice": squad_notice, "kills": killed, "rng": str(rng.state),
		"spawn_rules_version": SPAWN_RULES_VERSION, "spawn_migrations": spawn_migrations,
		"expedition_signals": strategy.signals, "expedition_cursor": strategy.allocation_cursor}


func restore(data: Dictionary) -> bool:
	var previous_camp := camp
	var previous_units := units
	var previous_buckets := buckets
	var previous_columns := _occupied_columns
	_world.clear_building(camp["cell"], "camp")
	units = data["units"].duplicate(true)
	buckets = {}
	_reset_occupied_columns()
	camp = data.get("camp", {})
	camp["alarm"] = camp.get("alarm", {})
	camp["queue"] = camp.get("queue", [])
	camp["scouts"] = camp.get("scouts", [])
	camp["scout_check_at"] = camp.get("scout_check_at", game.tick)
	camp["known_site"] = camp.get("known_site", {})
	camp["site_history"] = camp.get("site_history", {})
	register_camp()
	var migrations: Array = data.get("spawn_migrations", []).duplicate(true)
	if not restore_positions(data, migrations):
		_world.clear_building(camp["cell"], "camp")
		camp = previous_camp
		units = previous_units
		buckets = previous_buckets
		_occupied_columns = previous_columns
		register_camp()
		return false
	restore_legacy_raid()
	if not camp.has("raid_exits"):
		camp["raid_exits"] = {}
		for id: String in camp["raid"]:
			if units.has(id) and not _world.camp_contains(units[id]["cell"]):
				# Outside is established at load. Older saves don't give a crossing tick.
				camp["raid_exits"][id] = -1
	camp["raid_retry_at"] = camp.get("raid_retry_at", game.tick)
	camp["rest_started_at"] = camp.get("rest_started_at", -1)
	camp["rest_shortened_at"] = camp.get("rest_shortened_at", -1)
	spawn_migrations = migrations
	waves = data.get("waves", {})
	reports = data.get("reports", {})
	patrol_routes = data.get("routes", {})
	route_ids.assign(patrol_routes.keys())
	_camp_route_revision = -1
	restore_legacy_field_sites()
	boss_site = data.get("boss", {})
	find_rally()
	squad_notice = data.get("squad_notice", {})
	killed = data.get("kills", {})
	rng.state = int(data.get("rng", "0"))
	path_cache.clear()
	_breach_attack_leaders.clear()
	_assault_review_at = -1
	_siege_aim_cache.clear()
	blocker_cache.clear()
	blocker_revision = -1
	lone_demon = ""
	for unit: Dictionary in units.values():
		unit.erase("local_patrol")
		if unit["kind"] == "demon":
			lone_demon = unit["id"]
	restore_expedition_strategy(data)
	status_cache.clear()
	update_run(game.run_ref)
	return true


func restore_expedition_strategy(data: Dictionary) -> void:
	strategy.restore(data.get("expedition_signals", {}), int(data.get("expedition_cursor", -1)))
	if data.has("expedition_signals") or not camp_alive():
		return
	# Older saves have no signal ledger. A live building from an actual
	# purchase made on this map can restore its district, without its position.
	var prefix: String = "%s.building." % String(game.run_ref.get("map_instance_id", "map.local"))
	for building: Dictionary in game.structures.by_id.values():
		var id: String = building["id"]
		if building["kind"] in ["base", "tower"] and int(building["recover_at"]) < 0 \
				and id == building["source_id"] and id.begins_with(prefix):
			strategy.announce(ExpeditionStrategy.region_at(building["cell"]))
	var roster: Array[Dictionary] = []
	for id: String in camp["raid"]:
		if units.has(id):
			roster.append(units[id])
	strategy.assign_expedition(roster, game.tick)


func restore_legacy_raid() -> void:
	if camp.has("wave_number"):
		return
	# Legacy saves marked only whether a full wave ever departed. Signal evac
	# orders could also occupy the old raid list, without being a full wave.
	camp["wave_number"] = 1 if bool(camp["fifty"]) else 0
	var legacy: Array = camp["raid"]
	var still_expedition: bool = camp["phase"] == "fighting" and bool(camp["fifty"]) and legacy.size() == Rules.RAIDER_LIMIT
	for id: String in legacy:
		if units.get(id, {}).get("duty") == "evac":
			still_expedition = false
			break
	for id: String in legacy:
		var unit: Dictionary = units.get(id, {})
		if unit.get("duty") != "raid":
			continue
		if still_expedition:
			unit["raid_unchecked"] = (unit.get("site_patrol", []) as Array).duplicate()
		elif camp["phase"] != "destroyed":
			retire_raid_member(unit)
	if not still_expedition and camp["phase"] == "fighting":
		camp["phase"] = "muster"
		camp["raid"] = []


func restore_legacy_field_sites() -> void:
	var known: Dictionary = camp["known_site"]
	var anchor: Vector2i = Rules.NO_CELL if known.is_empty() else _world.cell_at(known["point"])
	for unit: Dictionary in units.values():
		if unit["duty"] not in ["patrol", "raid"] or unit["source"] not in ["camp", "patrol"] or unit.has("field_site"):
			continue
		if unit.has("last_field_site"):
			if unit.has("retired_site") and not unit.has("regional_patrol"):
				resume_regional_patrol(unit, unit["retired_site"])
			continue
		if known.is_empty():
			continue
		var route: Array = unit.get("site_patrol", [])
		var local := not route.is_empty() and route.all(func(cell: Vector2i) -> bool:
			return absi(cell.x - anchor.x) + absi(cell.y - anchor.y) <= 1)
		if local or unit["siege"] == known["id"]:
			unit["field_site"] = known.duplicate()


func restore_positions(data: Dictionary, migrations: Array) -> bool:
	failed_restore = {}
	var legacy := int(data.get("spawn_rules_version", 0)) < SPAWN_RULES_VERSION
	var repair: Array[Dictionary] = []
	for unit: Dictionary in units.values():
		var point: Vector3 = unit["position"]
		var reason := saved_position_reason(unit, legacy)
		if reason.is_empty():
			index(unit)
		else:
			var record := {"id": unit["id"], "source": unit["source"], "squad": unit["squad"],
				"reason": reason, "from": point, "hp": unit["hp"]}
			if not legacy:
				failed_restore = record
				return false
			repair.append(record)
	for record: Dictionary in repair:
		var unit: Dictionary = units[record["id"]]
		var corrected := legacy_restored_pose(unit, data)
		if not corrected.is_finite():
			record["repair_block"] = "no_legal_same_source_point"
			failed_restore = record
			return false
		unit["position"] = corrected
		unit["cell"] = _world.cell_at(corrected)
		unit["swing"] = {}
		for key: String in ["move_to", "move_wait", "holds_target", "charge"]:
			unit.erase(key)
		record["to"] = corrected
		migrations.append(record)
		index(unit)
	return true


func saved_position_reason(unit: Dictionary, check_legacy_overlap: bool) -> String:
	var point: Vector3 = unit["position"]
	var cell: Vector2i = unit["cell"]
	var traits: Dictionary = Rules.ENEMIES[unit["kind"]]
	if _world.cell_kind(cell) != "ground":
		return _world.cell_kind(cell)
	if absf(point.y - _world.height_at(point)) > 0.02:
		return "height"
	if not _world.can_move(point, point, float(traits["radius"]) * TERRAIN_BODY_SCALE):
		return "clearance"
	if unit["source"] == "camp" and unit["duty"] == "garrison" and not _world.camp_contains(cell):
		return "outside_camp"
	if space_left(cell) < int(traits["cells"]):
		return "cell_capacity"
	if check_legacy_overlap and not can_stand(point, float(traits["radius"]), String(unit["id"])):
		return "overlap"
	return ""


func legacy_restored_pose(unit: Dictionary, data: Dictionary) -> Vector3:
	var source: String = unit["source"]
	var duty: String = unit["duty"]
	var kind: String = unit["kind"]
	var origin: Vector2i = unit["cell"]
	var old: Vector3 = unit["position"]
	var home: Vector3 = unit["home"]
	var anchor := _world.cell_at(home)
	var route: Array = data["routes"].get(unit["squad"], [])
	if not _world.is_walkable(anchor) and not route.is_empty():
		anchor = route[0]
	var camp_guard := source == "camp" and duty == "garrison"
	if camp_guard:
		var cells := _world.camp_production_cells()
		if cells.is_empty():
			return Rules.DEFAULT_POSE
		if not _world.camp_contains(anchor) or not _world.is_walkable(anchor):
			anchor = cells[0]
	if not _world.is_walkable(anchor):
		return Rules.DEFAULT_POSE
	if _world.is_walkable(origin) and (not camp_guard or _world.camp_contains(origin)):
		var traits: Dictionary = Rules.ENEMIES[kind]
		var radius := float(traits["radius"]) * TERRAIN_BODY_SCALE
		var grade := 4 if source in ["event_guard", "red_zone"] or float(traits["dig"]) > 0.0 else 0
		# Only narrow the search to the original column after establishing
		# that the saved unit's real source can reach that terrain.
		if not _world.ground_route_exists(anchor, origin, radius, grade, true):
			return Rules.DEFAULT_POSE
		anchor = origin
	var context := {"anchor": anchor}
	var point := old
	point.y = _world.height_at(point)
	if spawn_reason(kind, source, duty, point, context).is_empty():
		return point
	var radius := RESTORE_REPAIR_RADIUS
	for ring: int in range(radius + 1):
		for dz: int in range(-ring, ring + 1):
			for dx: int in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				var cell := origin + Vector2i(dx, dz)
				if not _world.inside(cell):
					continue
				point = _world.center(cell)
				if spawn_reason(kind, source, duty, point, context).is_empty():
					return point
	return Rules.DEFAULT_POSE
