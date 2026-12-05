extends "res://tests/combat/camp_recon.gd"

const ORIGIN := Vector2i(34, 122)
const WALL := Vector2i(36, 122)
const GOAL := Vector2i(38, 122)
const POCKET := Vector2i(36, 122)
const POCKET_WALLS := [Vector2i(35, 122), Vector2i(36, 121), Vector2i(37, 122), Vector2i(36, 123)]
const TRIAL_TICKS := 170


func run() -> void:
	var cold := trial(false)
	var warm := trial(true)
	check(cold.get("cells", []) == warm.get("cells", []) and warm.get("cells", []).size() >= 4,
		"cold and prewarmed routes take the same natural north detour")
	var blocked := blocked_trial()
	print("PENDING_WALL_ROUTE ", JSON.stringify({"checks": checks, "failures": failures,
		"cold": cold, "warm": warm, "blocked": blocked}))
	quit(0 if failures == 0 else 1)


func empty_camp() -> Dictionary:
	var ctx := session(4, 38)
	for unit: Dictionary in ctx.forces.units.values():
		ctx.forces.unindex(unit)
	ctx.forces.units.clear()
	ctx.world.clear_building(ctx.forces.camp.cell, "camp")
	ctx.forces.camp.hp = 0.0
	ctx.forces.camp.phase = "destroyed"
	return ctx


func trial(prewarm: bool) -> Dictionary:
	var ctx := empty_camp()
	var world: World = ctx.world
	var forces = ctx.forces
	ctx.run.gold = Rules.BUILDINGS.wall.cost
	position_player(ctx, GOAL)
	var unit: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", world.center(ORIGIN),
		"test.pending", false, {"anchor": GOAL})
	if not check(not unit.is_empty(), "soldier starts from a supported pose with a real route to the player"):
		free_session(ctx)
		return {}
	forces.observe(unit, ctx.run)
	if not check(int(unit.visible_at) == int(ctx.run.tick), "the soldier actually saw the player before the wall went up") \
			or not place(ctx, "wall", WALL, WALL + Vector2i.UP):
		free_session(ctx)
		return {}
	position_player(ctx, GOAL)
	check(ctx.run.gold == 0 and not world.can_move(world.center(ORIGIN), world.center(GOAL), Rules.PLAYER_RADIUS)
		and world.ground_route_exists(ORIGIN, GOAL, Rules.PLAYER_RADIUS), "the paid wall blocks the direct route and leaves a detour")
	if prewarm:
		check(settle(world, GOAL) == ORIGIN + Vector2i.UP, "the same settled route directs the soldier north")
	var starting_hp: float = ctx.combat.structure_at(WALL).hp
	var first: Dictionary = {}
	var cells: Array[Vector2i] = [ORIGIN]
	for step: int in range(1, TRIAL_TICKS + 1):
		advance(ctx)
		if first.is_empty() and (int(ctx.run.tick) + int(unit.serial)) % int(forces.PLAN_TICKS) == 0:
			first = {"step": step, "siege": unit.siege, "has_waypoint": unit.has("move_to"),
				"cached": forces.path_cache.has(unit.id)}
		if unit.cell != cells.back():
			cells.append(unit.cell)
	check(not first.is_empty() and first.siege.is_empty() and first.has_waypoint == prewarm and first.cached == prewarm,
		"the cold first plan waits uncached and the warm first plan moves; neither acquires a wall")
	var final_hp: float = ctx.combat.structure_at(WALL).get("hp", 0.0)
	check(final_hp == starting_hp and unit.siege.is_empty(), "the soldier never commits to or damages the paid wall")
	var result := {"cells": cells, "first": first, "wall_hp": final_hp}
	free_session(ctx)
	return result


func blocked_trial() -> Dictionary:
	var ctx := empty_camp()
	var world: World = ctx.world
	var forces = ctx.forces
	ctx.run.gold = Rules.BUILDINGS.wall.cost * POCKET_WALLS.size()
	for cell: Vector2i in POCKET_WALLS:
		if not place(ctx, "wall", cell, cell + (cell - POCKET)):
			free_session(ctx)
			return {}
	position_player(ctx, SAFE_POSITION)
	var unit: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", world.center(ORIGIN), "test.pending")
	if not check(not unit.is_empty() and not world.ground_route_exists(ORIGIN, POCKET, Rules.PLAYER_RADIUS),
			"all four paid walls make the destination actually unreachable"):
		free_session(ctx)
		return {}
	var next := settle(world, POCKET)
	forces.plan_motion(unit, world.center(POCKET), ctx.run, int(unit.serial))
	var wall_id: String = ctx.combat.structure_at(POCKET_WALLS[0]).id
	check(next == ORIGIN and unit.siege == wall_id, "the settled unreachable route still picks the visible closed wall")
	var result := {"next": next, "expected_wall": wall_id, "siege": unit.siege}
	free_session(ctx)
	return result


func settle(world: World, goal: Vector2i) -> Vector2i:
	world.next_step(ORIGIN, goal, 0.0, 2.0)
	for tick: int in range(60):
		if world.tick_navigation() == 0:
			return world.next_step(ORIGIN, goal, 0.0, 2.0)
	check(false, "the single requested navigation field settles within its real work budget")
	return ORIGIN
