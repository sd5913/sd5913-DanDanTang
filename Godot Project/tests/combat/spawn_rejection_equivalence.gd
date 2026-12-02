extends "res://tests/combat/camp_recon.gd"

const Forces := preload("res://scripts/actors/forces.gd")
const OFFSETS: Array[Vector2] = [Vector2.ZERO, Vector2(-0.29, -0.29), Vector2(0.28, 0.29),
	Vector2(0.29, -0.28), Vector2(-0.28, 0.29), Vector2(-0.32, 0.0), Vector2(0.0, -0.32),
	Vector2(0.33, 0.0), Vector2(0.0, 0.32)]
const SOURCE := "main"
const DUTY := "incursion"
const SQUAD := "spawn.equivalence"
const FULL := 8

var evidence := {}


func run() -> void:
	last_geometry_precedes_capacity()
	last_rotated_visibility_precedes_capacity()
	released_capacity_allows_birth()
	occupied_first_still_searches_middle()
	print("SPAWN_REJECTION_EQUIVALENCE ", JSON.stringify({"checks": checks, "failures": failures, "evidence": evidence}))
	quit(0 if failures == 0 else 1)


func pose(field: World, cell: Vector2i, index: int) -> Vector3:
	var offset := OFFSETS[index]
	var point := field.center(cell) + Vector3(offset.x, 0.0, offset.y)
	point.y = field.height_at(point)
	return point


func fixture_cell(context: Dictionary) -> Vector2i:
	var world: World = context.world
	var forces: Forces = context.forces
	var anchor := world.cell_at(world.spawn_position())
	var radius := float(Rules.ENEMIES.soldier.radius) * Forces.TERRAIN_BODY_SCALE
	for dz: int in range(-10, 11):
		for dx: int in range(-10, 11):
			var cell := anchor + Vector2i(dx, dz)
			var player := cell + Vector2i(9, 0)
			if not world.is_walkable(player) or not world.is_walkable(cell) or forces.space_left(cell) != FULL:
				continue
			if not world.is_walkable(cell + Vector2i.DOWN) or not world.building_at(cell + Vector2i.DOWN).is_empty():
				continue
			var supported := true
			for i: int in OFFSETS.size():
				var point := pose(world, cell, i)
				if world.cell_at(point) != cell or not world.ground_spawn_reason(point, radius).is_empty():
					supported = false
					break
			if supported:
				position_player(context, player)
				return cell
	return Rules.NO_CELL


func fill_at(context: Dictionary, cell: Vector2i, order: Array) -> Array[Dictionary]:
	var forces: Forces = context.forces
	var added: Array[Dictionary] = []
	for index: int in order:
		var unit := forces.spawn_enemy("soldier", SOURCE, DUTY, pose(context.world, cell, index), SQUAD)
		if unit.is_empty():
			return []
		added.append(unit)
	return added


func rng_for_starts(forces: Forces, starts: Array) -> Array[int]:
	var reference := RandomNumberGenerator.new()
	for seed: int in range(4096):
		reference.seed = seed
		var states: Array[int] = []
		for expected: int in starts:
			if reference.randi_range(0, OFFSETS.size() - 1) != expected:
				break
			states.append(reference.state)
		if states.size() == starts.size():
			forces.rng.seed = seed
			return states
	assert(false, "A short, fixed RNG seed sequence must exist")
	return []


func last_geometry_precedes_capacity() -> void:
	var c := session(4)
	var field: World = c.world
	var forces: Forces = c.forces
	var cell := fixture_cell(c)
	if not check(field.inside(cell), "an ordinary ground cell supports all nine soldier poses"):
		free_session(c)
		return
	var occupants := fill_at(c, cell, range(FULL))
	var neighbor := cell + Vector2i.DOWN
	field.set_building(neighbor, "spawn.case.south_wall", true)
	var first := forces.spawn_reason("heavy", SOURCE, DUTY, pose(field, cell, 0))
	var last := forces.spawn_reason("heavy", SOURCE, DUTY, pose(field, cell, OFFSETS.size() - 1))
	check(occupants.size() == FULL and forces.space_left(cell) == 0, "all eight occupied slots are real births")
	check(first == "cell_capacity" and last == "clearance",
		"same full cell: center passes terrain, last offset clips the south wall before checking capacity")
	var before := forces.rng.state
	var rejected := forces.free_point(cell, "heavy", SOURCE, DUTY)
	check(rejected == Rules.DEFAULT_POSE and forces.spawn_failure == last and forces.rng.state == before,
		"the heavy search retains its final geometric reason and takes no RNG draw")
	evidence["geometry"] = {"cell": str(cell), "first": first, "last": last, "result": forces.spawn_failure,
		"rng": str(forces.rng.state)}
	free_session(c)


func last_rotated_visibility_precedes_capacity() -> void:
	var c := session(4)
	var field: World = c.world
	var forces: Forces = c.forces
	var cell := fixture_cell(c)
	if not check(field.inside(cell), "a clear cell lies beyond the offscreen entry radius"):
		free_session(c)
		return
	check(fill_at(c, cell, range(FULL)).size() == FULL, "the rotated case is filled by ordinary births")
	# Start 8 means the final visited offset is 7, precisely not the array tail.
	var expected := rng_for_starts(forces, [8])
	var first_point := pose(field, cell, 8)
	var last_point := pose(field, cell, 7)
	var player: Vector3 = c.combat.player_point(c.run)
	field.reveal_area(last_point, 0.10, c.run.tick + 10)
	var context := {"offscreen": true}
	var first := forces.spawn_reason("soldier", SOURCE, DUTY, first_point, context)
	var last := forces.spawn_reason("soldier", SOURCE, DUTY, last_point, context)
	check(Rules.planar_distance_squared(player, first_point) >= 64.0
		and Rules.planar_distance_squared(player, last_point) >= 64.0
		and field.is_position_visible(last_point) and not field.is_position_visible(first_point),
		"a small real reveal covers only the final offset, both outside the distance limit")
	check(first == "cell_capacity" and last == "visible_entry", "the final rotated fog rejection precedes capacity")
	var rejected := forces.free_point(cell, "soldier", SOURCE, DUTY, context)
	check(rejected == Rules.DEFAULT_POSE and forces.spawn_failure == last and forces.rng.state == expected[0],
		"the final rotated reason and exactly one RNG draw survive the failed search")
	evidence["rotated_visibility"] = {"cell": str(cell), "start": 8, "last_offset": 7, "first": first,
		"last": last, "result": forces.spawn_failure, "rng": str(forces.rng.state)}
	free_session(c)


func released_capacity_allows_birth() -> void:
	var c := session(4)
	var field: World = c.world
	var forces: Forces = c.forces
	var cell := fixture_cell(c)
	if not check(field.inside(cell), "the reopened-capacity case has a clean native cell"):
		free_session(c)
		return
	var occupants := fill_at(c, cell, range(FULL))
	if not check(occupants.size() == FULL, "the reopened-capacity case begins at all eight real slots"):
		free_session(c)
		return
	var states := rng_for_starts(forces, [0, 0])
	check(forces.free_point(cell, "soldier", SOURCE, DUTY) == Rules.DEFAULT_POSE
		and forces.spawn_failure == "cell_capacity" and forces.rng.state == states[0],
		"a fully clear cell still rejects all candidates when its body slots are consumed")
	var released := occupants[2]
	forces.damage_enemy(released.id, released.hp, "fire", released.position, c.run)
	check(forces.space_left(cell) == 1 and not forces.units.has(released.id) and forces.rng.state == states[0],
		"the ordinary death path releases exactly one slot without a new birth draw")
	var position := forces.free_point(cell, "soldier", SOURCE, DUTY)
	var born := forces.spawn_enemy("soldier", SOURCE, DUTY, position, SQUAD)
	check(position == pose(field, cell, 2) and not born.is_empty() and forces.spawn_failure.is_empty()
		and forces.rng.state == states[1] and forces.space_left(cell) == 0,
		"the next search finds the newly opened middle pose, commits the body, and takes one draw")
	evidence["released"] = {"cell": str(cell), "pose": str(position), "birth": born.get("id", ""),
		"rng": str(forces.rng.state), "capacity": forces.space_left(cell)}
	free_session(c)


func occupied_first_still_searches_middle() -> void:
	var c := session(4)
	var field: World = c.world
	var forces: Forces = c.forces
	var cell := fixture_cell(c)
	if not check(field.inside(cell) and fill_at(c, cell, [0, 8]).size() == 2,
			"the first and last pose are physically occupied in an under-capacity cell"):
		free_session(c)
		return
	var states := rng_for_starts(forces, [0])
	var first := forces.spawn_reason("soldier", SOURCE, DUTY, pose(field, cell, 0))
	var last := forces.spawn_reason("soldier", SOURCE, DUTY, pose(field, cell, 8))
	check(forces.space_left(cell) == 6 and first == "occupied" and last == "occupied"
		and forces.spawn_reason("soldier", SOURCE, DUTY, pose(field, cell, 1)).is_empty(),
		"temporary overlap rejects the end poses, leaving an actual intermediate birth")
	var position := forces.free_point(cell, "soldier", SOURCE, DUTY)
	check(position == pose(field, cell, 1) and forces.spawn_failure.is_empty() and forces.rng.state == states[0],
		"a non-capacity rejection still searches the middle in the original order")
	evidence["occupied"] = {"cell": str(cell), "first": first, "last": last, "position": str(position),
		"rng": str(forces.rng.state)}
	free_session(c)
