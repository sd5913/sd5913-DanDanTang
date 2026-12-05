extends RefCounted

const Rules := preload("res://scripts/combat/combat_rules.gd")
const Layout := preload("res://scripts/world/world_layout.gd")
const ExpeditionStrategy := preload("res://scripts/actors/expedition_strategy.gd")
const LEGACY_VERSION := 1
const EXTENDED_WALL_VERSION := 2
const DIRECTIONAL_DOOR_VERSION := 3
const VERSION := DIRECTIONAL_DOOR_VERSION
const MAX_TICK := 9007199254740991


static func validate(value: Variant) -> bool:
	if not value is Dictionary or not integer(value.get("version"), LEGACY_VERSION, VERSION) or not packed_shape(value):
		return false
	var data: Dictionary = value
	if not fields(data, ["serial", "tick", "drop_rng"], [], [], ["structures", "forces", "fallback_weapons"], ["jobs"]):
		return false
	if int(data["serial"]) < 0 or int(data["tick"]) < 0 or not integer(data["drop_rng"], 0, 0xffffffff):
		return false
	if not valid_structures(data["structures"], int(data["version"])) or not valid_forces(data["forces"], int(data["tick"])) or not valid_jobs(data["jobs"]):
		return false
	for id: Variant in data["fallback_weapons"]:
		var weapon: Variant = data["fallback_weapons"][id]
		if not Rules.WEAPONS.has(id) or not weapon is Dictionary or not fields(weapon, ["ammo", "reserve", "reload_until", "shot_until"], ["heat"], [], [], []):
			return false
		if not integer(weapon["ammo"], 0, int(Rules.WEAPONS[id]["magazine"])) or int(weapon["reserve"]) < -1:
			return false
	return true


static func valid_structures(data: Dictionary, version: int = VERSION) -> bool:
	if not fields(data, [], [], [], ["retired", "extraction"], ["buildings", "modules", "lookout_fields"]):
		return false
	if data["buildings"].size() + data["modules"].size() > Layout.SIZE:
		return false
	var occupied := {}
	var ids := {}
	var door_edges := {}
	for value: Variant in data["buildings"]:
		if not value is Dictionary or not fields(value, ["close_at", "ready_at", "produce_at", "lookout_at", "aura_at", "recover_at"],
			["hp", "max_hp", "high_hp", "high_max"], ["id", "source_id", "kind", "form", "support", "door", "reason", "expedition_id"], ["groups", "group_errors"], [], ["highland"]):
			return false
		var row: Dictionary = value
		if not allow_spatial(row.get("cell"), occupied) or String(row["id"]).is_empty() or ids.has(row["id"]):
			return false
		if not Rules.BUILDINGS.has(row["kind"]) or not Rules.FORMS.has(row["form"]) or row["support"] not in ["soil", "ground"] or row["door"] not in ["closed", "open", "closing", "opening"]:
			return false
		if float(row["hp"]) <= 0.0 or float(row["hp"]) > float(row["max_hp"]) or float(row["high_hp"]) < 0.0 or float(row["high_hp"]) > float(row["high_max"]):
			return false
		if row.has("wall_base_hp"):
			var base_hp: Variant = row["wall_base_hp"]
			if row["kind"] != "wall" or not number(base_hp) or not float(base_hp) in [Rules.LEGACY_WALL_HP, Rules.BUILDINGS.wall.hp]:
				return false
		if row["door"] == "opening" and not row.has("door_axis"):
			return false
		if row.has("door_axis"):
			if version < DIRECTIONAL_DOOR_VERSION or row["kind"] != "wall" or row.has("extent") or not integer(row["door_axis"], 0, 3):
				return false
			var anchor := Rules.read_cell(row["cell"]["@cell"])
			var axis := int(row["door_axis"])
			var next := anchor + Rules.DIRECTIONS[(axis + 2) % 4]
			if not Layout.inside(next):
				return false
			var first := Layout.index(anchor)
			var second_id := Layout.index(next)
			var edge := Vector2i(mini(first, second_id), maxi(first, second_id))
			if door_edges.has(edge):
				return false
			door_edges[edge] = true
		if row.has("extent"):
			var extent: Variant = row["extent"]
			if version == LEGACY_VERSION or row["kind"] != "wall" or not valid_extent(extent):
				return false
			var second := Rules.read_cell(row["cell"]["@cell"]) + Rules.read_cell(extent)
			if not Layout.inside(second) or occupied.has(second):
				return false
			occupied[second] = true
		ids[row["id"]] = row
	var host_groups := {}
	for value: Variant in data["modules"]:
		if not value is Dictionary or not fields(value, [], [], ["id", "source_id", "element", "host"], [], []):
			return false
		var row: Dictionary = value
		if not allow_spatial(row.get("cell"), occupied) or String(row["id"]).is_empty() or ids.has(row["id"]) or row["element"] not in Rules.ELEMENTS:
			return false
		var host: Dictionary = ids.get(row["host"], {})
		if host.get("kind") != "tower" or not Rules.FORMS[host["form"]]["modules"]:
			return false
		var groups: Dictionary = host_groups.get(row["host"], {})
		groups[row["element"]] = int(groups.get(row["element"], 0)) + 1
		if groups.size() > 2 or int(groups[row["element"]]) > 4:
			return false
		host_groups[row["host"]] = groups
		ids[row["id"]] = row
	for field: Variant in data["lookout_fields"]:
		if not field is Dictionary or not fields(field, ["until"], ["radius"], ["id"], [], []) or not position(field.get("center")):
			return false
		if float(field["radius"]) <= 0.0 or float(field["radius"]) > 5.5:
			return false
	return valid_cell_keys(data["retired"], TYPE_INT) and valid_cell_keys(data["extraction"], TYPE_BOOL)


static func valid_extent(value: Variant) -> bool:
	return value is Array and value.size() == 2 and integer(value[0], -1, 1) and integer(value[1], -1, 1) \
		and absi(int(value[0])) + absi(int(value[1])) == 1


static func valid_forces(data: Dictionary, tick: int = MAX_TICK) -> bool:
	if not fields(data, [], [], ["rng"], ["units", "camp", "waves", "reports", "routes", "boss", "squad_notice", "kills"], ["rally"]):
		return false
	if not String(data["rng"]).is_valid_int() or str(int(data["rng"])) != data["rng"]:
		return false
	if data.has("spawn_rules_version") and not integer(data["spawn_rules_version"], 1, 1):
		return false
	var migrations: Variant = data.get("spawn_migrations", [])
	if not migrations is Array or migrations.size() > Rules.LIVING_LIMIT:
		return false
	for migration: Variant in migrations:
		if not migration is Dictionary or not fields(migration, [], ["hp"], ["id", "source", "reason"], [], []) \
				or not position(migration.get("from")) or not position(migration.get("to")):
			return false
	var camp: Dictionary = data["camp"]
	if not fields(camp, ["start", "next_at", "serial", "quiet_since", "departed", "last_release"], ["hp", "max_hp", "rest_until"],
		["phase", "production_block"], [], ["raid"], ["emergency", "responded", "signal_released", "frenzy", "fifty"]):
		return false
	if not cell(camp.get("cell")) or not position(camp.get("position")) or camp["phase"] not in ["muster", "fighting", "rest", "destroyed"]:
		return false
	if float(camp["hp"]) < 0.0 or float(camp["hp"]) > float(camp["max_hp"]) or float(camp["max_hp"]) <= 0.0 or (float(camp["hp"]) == 0.0) != (camp["phase"] == "destroyed"):
		return false
	if not ids(camp["raid"], Rules.RAIDER_LIMIT) or not cells(data["rally"]):
		return false
	if camp.has("wave_number") and not integer(camp["wave_number"], 0, MAX_TICK):
		return false
	var departures: Variant = camp.get("raid_exits", {})
	if not departures is Dictionary or departures.size() > camp["raid"].size():
		return false
	for id: Variant in departures:
		if id not in camp["raid"] or not integer(departures[id], -1, tick):
			return false
	if not integer(camp.get("raid_retry_at", 0), 0, MAX_TICK) \
			or not integer(camp.get("rest_started_at", -1), -1, tick) \
			or not integer(camp.get("rest_shortened_at", -1), -1, tick):
		return false
	var scouts: Variant = camp.get("scouts", [])
	if not scouts is Array or not ids(scouts, Rules.CAMP_SCOUT_SIZE):
		return false
	if camp.has("scout_check_at") and not integer(camp["scout_check_at"], 0, MAX_TICK):
		return false
	var queued: Variant = camp.get("queue", [])
	if not queued is Array or queued.size() > Rules.RESERVE_BURST:
		return false
	for kind: Variant in queued:
		if kind not in ["soldier", "medium", "heavy", "ranged"]:
			return false
	var alarm: Variant = camp.get("alarm", {})
	if not alarm is Dictionary:
		return false
	if not alarm.is_empty() and (camp["phase"] == "destroyed" \
			or not fields(alarm, ["started", "last_hit", "last_engagement", "seen"], [], ["squad", "source", "id"], [], []) \
			or not position(alarm.get("point")) or alarm["squad"].is_empty()):
		return false
	var known_site: Variant = camp.get("known_site", {})
	if not known_site is Dictionary:
		return false
	if not known_site.is_empty() and not valid_field_site(known_site):
		return false
	var history: Variant = camp.get("site_history", {})
	if not history is Dictionary:
		return false
	for id: Variant in history:
		if not valid_field_site(history[id]) or history[id]["id"] != id:
			return false
	if not valid_expedition_signals(data.get("expedition_signals", {})) \
			or not integer(data.get("expedition_cursor", -1), -1, ExpeditionStrategy.REGION_COUNT - 1):
		return false
	var units: Dictionary = data["units"]
	if units.size() > Rules.LIVING_LIMIT:
		return false
	for id: Variant in units:
		if not id is String or not valid_unit(units[id]) or units[id]["id"] != id:
			return false
	for id: String in scouts:
		if id in camp["raid"]:
			return false
		if units.has(id) and (units[id]["source"] != "camp" or units[id]["duty"] not in ["patrol", "carrying"]):
			return false
	var waves: Dictionary = data["waves"]
	for key: Variant in waves:
		if not Rules.WAVE_BUDGETS.has(key) or not valid_wave(waves[key], String(key)):
			return false
	var warden: Dictionary = data["boss"]
	if not warden.is_empty():
		if not fields(warden, [], [], ["id", "kind", "unit"], [], []) or not cell(warden.get("cell")) or warden["kind"] != "siege_boss":
			return false
		if warden.get("cleared", false):
			if units.has(warden["unit"]):
				return false
		elif units.get(warden["unit"], {}).get("kind") != "boss":
			return false
	for route: Variant in data["routes"].values():
		if not cells(route):
			return false
	if not data["reports"].is_empty() and not valid_notice(data["reports"]):
		return false
	for report: Variant in data["squad_notice"].values():
		if not report is Dictionary or not valid_notice(report):
			return false
	for count: Variant in data["kills"].values():
		if not integer(count, 0, MAX_TICK):
			return false
	return true


static func valid_expedition_signals(value: Variant) -> bool:
	if not value is Dictionary or value.size() > ExpeditionStrategy.REGION_COUNT:
		return false
	for key: String in value:
		var region := int(key)
		var report: Variant = value[key]
		if str(region) != key or region < 0 or region >= ExpeditionStrategy.REGION_COUNT \
				or not report is Dictionary or report.size() != 2 \
				or not integer(report.get("revision"), 1, MAX_TICK) or not report.get("surveyed") is bool:
			return false
	return true


static func valid_expedition_task(value: Variant) -> bool:
	if not value is Dictionary or not fields(value, ["region", "revision", "cursor", "deadline", "probe_at", "arrived"], \
			[], [], [], ["route"], ["entered", "incomplete", "done", "retargeted"]):
		return false
	var region := int(value["region"])
	var route: Array = value["route"]
	if not integer(region, -1, ExpeditionStrategy.REGION_COUNT - 1) \
			or not integer(value["revision"], 0, MAX_TICK) \
			or not integer(value["deadline"], 0, MAX_TICK) or not integer(value["probe_at"], 0, MAX_TICK) \
			or not integer(value["arrived"], -1, MAX_TICK) or not position(value.get("probe_from")) \
			or not integer(value["cursor"], 0, route.size()) or not cells(route) \
			or route.size() > ExpeditionStrategy.MAX_POINTS or (region < 0) != route.is_empty():
		return false
	if value.has("gate_retried") and not value["gate_retried"] is bool:
		return false
	if not integer(value.get("issued", 0), 0, MAX_TICK) or not integer(value.get("verified", 0), 0, route.size()):
		return false
	if value.has("result") and value["result"] not in ["assigned", "unreachable", "search_timeout", "incomplete_search", "surveyed"]:
		return false
	if not value["done"] and int(value["cursor"]) == route.size():
		return false
	for waypoint: Dictionary in route:
		if ExpeditionStrategy.region_at(Rules.read_cell(waypoint["@cell"])) != region:
			return false
	return true


static func valid_unit(value: Variant) -> bool:
	if not value is Dictionary or not fields(value, ["born", "serial", "value", "observed", "visible_at", "noticed", "next_look", "last_strike", "player_hits", "route_index", "patrol_wait", "recover_until", "slow_until", "fire_next", "fire_until", "search_index"],
		["hp", "max_hp", "base_hp"], ["id", "kind", "source", "squad", "duty", "target", "carry", "siege", "phase"], ["swing"], [], ["sleeping", "boosted", "anger"]):
		return false
	var row: Dictionary = value
	if not Rules.ENEMIES.has(row["kind"]) or row["duty"] not in ["sleeping", "garrison", "defense", "returning", "patrol", "raid", "evac", "incursion", "carrying", "boss"]:
		return false
	if not cell(row.get("cell")) or float(row["hp"]) <= 0.0 or float(row["hp"]) > float(row["max_hp"]) or float(row["base_hp"]) <= 0.0:
		return false
	if not integer(row["route_index"], 0, MAX_TICK) or not integer(row["search_index"], 0, 8):
		return false
	for key: String in ["position", "home", "last_seen", "goal"]:
		if not position(row.get(key)):
			return false
	var coords: Vector3 = Rules.read_position(row["position"]["@position"])
	if Vector2i(floori(coords.x), floori(coords.z)) != Rules.read_cell(row["cell"]["@cell"]):
		return false
	for key: String in ["alarm", "event_goal", "rival_point", "move_to", "defense_origin", "seen_player_position", "return_to", "patrol_check_pos", "march_exit"]:
		if row.has(key) and not position(row[key]):
			return false
	for key: String in ["alarm_until", "carry_until", "rival_seen", "move_wait", "defense_at", "return_check_at", "patrol_check_at", "search_step_until"]:
		if row.has(key) and not integer(row[key], -MAX_TICK, MAX_TICK):
			return false
	if row.has("wandering_route") and not row["wandering_route"] is String:
		return false
	if row["duty"] == "defense" and (not row.has("defense_origin") or not row.has("defense_at") or row["source"] != "camp"):
		return false
	if row.has("local_defense") and (not row["local_defense"] is bool or row["source"] != "camp" or row["duty"] not in ["defense", "returning"]):
		return false
	var velocity: Variant = row.get("last_seen_velocity", [0.0, 0.0])
	if not velocity is Array or velocity.size() != 2 or not number(velocity[0]) or not number(velocity[1]) \
			or Vector2(velocity[0], velocity[1]).length_squared() > 49.01:
		return false
	if row.has("site_patrol") and (not cells(row["site_patrol"]) or row["site_patrol"].is_empty() or row["site_patrol"].size() > 5):
		return false
	if row.has("raid_unchecked") and (not cells(row["raid_unchecked"]) or row["raid_unchecked"].size() > 5):
		return false
	for key: String in ["field_site", "last_field_site"]:
		if row.has(key) and not valid_field_site(row[key]):
			return false
	if row.has("retired_site") and not cell(row["retired_site"]):
		return false
	if row.has("regional_patrol") and (not cells(row["regional_patrol"]) or row["regional_patrol"].size() > 5):
		return false
	if row.has("expedition_task") and not valid_expedition_task(row["expedition_task"]):
		return false
	if row.has("charge"):
		var charge: Variant = row["charge"]
		if row["kind"] != "boss" or not charge is Dictionary or not fields(charge, ["until"], ["wall", "attack"], [], ["swing"], []):
			return false
		if not position(charge.get("from")) or not valid_swing(charge["swing"], true):
			return false
	var swing: Dictionary = row["swing"]
	if swing.is_empty():
		return true
	return valid_swing(swing)


static func valid_swing(swing: Dictionary, major_only: bool = false) -> bool:
	if not fields(swing, ["at", "size"], [], ["kind", "id", "slot"], [], []) or not position(swing.get("point"), 4.0 if swing.get("kind") == "major" else 0.0):
		return false
	if major_only:
		return swing["kind"] == "major"
	if swing["kind"] == "soil":
		return cell(swing.get("cell"))
	return swing["kind"] in ["player", "enemy", "structure", "major", "ranged"] and (not swing.has("original") or position(swing["original"]))


static func valid_wave(value: Variant, kind: String) -> bool:
	if not value is Dictionary or not fields(value, ["count", "spawned", "killed", "entry_index", "next_at"], [], ["id", "kind", "block_reason"], [], ["entries", "ids"]):
		return false
	var wave: Dictionary = value
	return wave["kind"] == kind and position(wave.get("goal")) and cells(wave["entries"]) and integer(wave["count"], 1, int(Rules.WAVE_BUDGETS[kind])) and integer(wave["spawned"], 0, int(wave["count"])) and integer(wave["killed"], 0, int(wave["spawned"])) and ids(wave["ids"], int(wave["count"])) and wave["ids"].size() == int(wave["spawned"]) and int(wave["entry_index"]) >= 0


static func valid_jobs(jobs: Array) -> bool:
	var seen := {}
	if jobs.size() > Rules.LIVING_LIMIT * 4:
		return false
	for value: Variant in jobs:
		if not value is Dictionary or not fields(value, ["start", "until"], [], ["id", "kind"], [], []):
			return false
		var row: Dictionary = value
		if row["kind"] not in ["blast", "bolt"] or String(row["id"]).is_empty() or seen.has(row["id"]) or int(row["until"]) < int(row["start"]):
			return false
		if not position(row.get("from")) or not position(row.get("to")) or not position(row.get("last")):
			return false
		if row["kind"] == "bolt" and not fields(row, [], ["damage"], ["target", "source"], [], []):
			return false
		seen[row["id"]] = true
	return true


static func valid_field_site(value: Variant) -> bool:
	if not value is Dictionary or not value.get("id") is String or value["id"].is_empty() or not valid_notice(value):
		return false
	if value.has("cleared_at") and not integer(value["cleared_at"], int(value["seen"]), MAX_TICK):
		return false
	return not value.has("released") or (value["released"] is bool and (not value["released"] or value.has("cleared_at")))


static func valid_notice(row: Dictionary) -> bool:
	return integer(row.get("seen"), -MAX_TICK, MAX_TICK) and position(row.get("point")) and (not row.has("alarm_at") or integer(row["alarm_at"], -MAX_TICK, MAX_TICK))


static func fields(row: Dictionary, ints: Array, nums: Array, texts: Array, maps: Array, arrays: Array, bools: Array = []) -> bool:
	for name: String in ints:
		if not integer(row.get(name), -MAX_TICK, MAX_TICK): return false
	for name: String in nums:
		if not number(row.get(name)): return false
	for name: String in texts:
		if not row.get(name) is String: return false
	for name: String in maps:
		if not row.get(name) is Dictionary: return false
	for name: String in arrays:
		if not row.get(name) is Array: return false
	for name: String in bools:
		if not row.get(name) is bool: return false
	return true


static func position(value: Variant, margin: float = 0.0) -> bool:
	if not value is Dictionary or not value.get("@position") is Array:
		return false
	var coordinates: Array = value["@position"]
	if coordinates.size() != 3 or not number(coordinates[0]) or not number(coordinates[1]) or not number(coordinates[2]):
		return false
	return float(coordinates[0]) >= -margin and float(coordinates[0]) < Layout.WIDTH + margin and float(coordinates[2]) >= -margin and float(coordinates[2]) < Layout.HEIGHT + margin and absf(float(coordinates[1])) < 100.0


static func cell(value: Variant) -> bool:
	if not value is Dictionary or not value.get("@cell") is Array:
		return false
	var coordinates: Array = value["@cell"]
	return coordinates.size() == 2 and integer(coordinates[0], 0, Layout.WIDTH - 1) and integer(coordinates[1], 0, Layout.HEIGHT - 1)


static func cells(values: Variant) -> bool:
	if not values is Array or values.size() > Layout.SIZE:
		return false
	for value: Variant in values:
		if not cell(value): return false
	return true


static func ids(values: Array, maximum: int) -> bool:
	if values.size() > maximum:
		return false
	var unique := {}
	for value: Variant in values:
		if not value is String or String(value).is_empty() or unique.has(value): return false
		unique[value] = true
	return true


static func allow_spatial(value: Variant, occupied: Dictionary) -> bool:
	if not cell(value):
		return false
	var where := Rules.read_cell(value["@cell"])
	if occupied.has(where):
		return false
	occupied[where] = true
	return true


static func valid_cell_keys(values: Dictionary, type: int) -> bool:
	if values.size() > Layout.SIZE:
		return false
	for key: Variant in values:
		if not key is String or not String(key).begins_with("@cell/"):
			return false
		var parts := String(key).split("/")
		if parts.size() != 3 or not parts[1].is_valid_int() or not parts[2].is_valid_int() or not Layout.inside(Vector2i(int(parts[1]), int(parts[2]))):
			return false
		if type == TYPE_INT and not integer(values[key], 0, MAX_TICK): return false
		if type == TYPE_BOOL and not values[key] is bool: return false
	return true


static func number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


static func integer(value: Variant, minimum: int, maximum: int) -> bool:
	return number(value) and float(value) >= float(minimum) and float(value) <= float(maximum) and floorf(float(value)) == float(value)


static func packed_shape(value: Variant, depth: int = 0) -> bool:
	if depth > 16:
		return false
	if value is Array:
		for child: Variant in value:
			if not packed_shape(child, depth + 1): return false
		return true
	if value is Dictionary:
		if value.has("@cell"):
			var coordinates: Variant = value["@cell"]
			var sentinel: bool = coordinates is Array and coordinates.size() == 2 and integer(coordinates[0], -1, -1) and integer(coordinates[1], -1, -1)
			return value.size() == 1 and (cell(value) or sentinel)
		if value.has("@position"):
			return value.size() == 1 and position(value, 4.0)
		for key: Variant in value:
			if not key is String or not packed_shape(value[key], depth + 1): return false
		return true
	return value == null or value is bool or value is String or number(value)
