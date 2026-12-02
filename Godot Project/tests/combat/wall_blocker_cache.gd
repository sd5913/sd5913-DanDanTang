extends "res://tests/combat/camp_recon.gd"

const WALL := Vector2i(30, 122)
const ORIGIN := Vector2i(31, 121)
const TARGET := Vector2i(27, 120)


func run() -> void:
	var ctx := session(4, 12)
	observe_wall(ctx)
	free_session(ctx)
	print("WALL_BLOCKER_CACHE ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func observe_wall(ctx: Dictionary) -> void:
	var world: World = ctx.world
	var forces = ctx.forces
	var spawn := world.cell_at(world.spawn_position())
	position_player(ctx, SAFE_POSITION)
	var a: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", Vector3(31.18, 0.0, 121.18), "test.blocker")
	var b: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", Vector3(31.82, 0.0, 121.82), "test.blocker")
	if not check(a.get("cell") == ORIGIN and b.get("cell") == ORIGIN, "both same-tile positions are legal"):
		return
	check(seen_wall(ctx, b).is_empty(), "prime an empty cache before building")
	if not place(ctx, "wall", WALL, spawn):
		return
	var wall_id: String = ctx.combat.structure_at(WALL).id
	check(seen_wall(ctx, a).is_empty() and seen_wall(ctx, b) == wall_id,
		"A then B both use their actual eye and different occlusion after purchase")
	forces.blocker_cache.clear()
	check(seen_wall(ctx, b) == wall_id and seen_wall(ctx, a).is_empty(),
		"B then A both use their own view with the same cached candidates")
	check(seen_wall(ctx, b, ORIGIN + Vector2i(3, 0)).is_empty(), "the same eye can look away from the candidate")
	forces.blocker_cache.clear()
	forces.plan_motion(a, world.center(TARGET), ctx.run, int(a.serial))
	forces.plan_motion(b, world.center(TARGET), ctx.run, int(b.serial))
	check(a.siege.is_empty() and b.siege == wall_id, "real planning only sends the sighted soldier to the blocker")
	check_radius_edge(ctx, wall_id)
	var opened: Dictionary = ctx.combat.command("toggle_door", WALL, ctx.run)
	check(opened.get("door") == "open" and seen_wall(ctx, b).is_empty(), "opening removes the cached candidate")
	var closing: Dictionary = ctx.combat.command("toggle_door", WALL, ctx.run)
	var close_at: int = ctx.combat.structure_at(WALL).close_at
	ctx.run.tick = close_at - 1
	ctx.combat.tick = ctx.run.tick
	ctx.combat.structures.step(ctx.run)
	check(closing.get("door") == "closing" and ctx.combat.structure_at(WALL).door == "closing"
		and seen_wall(ctx, b).is_empty(), "the pending close stays out of candidates through its last open tick")
	ctx.run.tick = close_at
	ctx.combat.tick = close_at
	ctx.combat.structures.step(ctx.run)
	check(ctx.combat.structure_at(WALL).door == "closed" and seen_wall(ctx, b) == wall_id,
		"the real delayed latch repopulates the candidate cache")
	var b_id: String = b.id
	var saved: Dictionary = ctx.combat.snapshot()
	ctx.combat.damage_structure(wall_id, 10000.0, ctx.run)
	check(ctx.combat.structure_at(WALL).is_empty() and seen_wall(ctx, b).is_empty(),
		"destruction removes a formerly found wall")
	if check(ctx.combat.restore(saved), "the actual combat snapshot restores"):
		var restored_b: Dictionary = forces.units.get(b_id, {})
		check(not restored_b.is_empty() and seen_wall(ctx, restored_b) == wall_id,
			"restoring the paid wall rebuilds candidates from restored live structures")


func check_radius_edge(ctx: Dictionary, wall_id: String) -> void:
	var forces = ctx.forces
	var near_wall: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", Vector3(35.08, 0.0, 122.5), "test.blocker")
	var far_wall: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", Vector3(35.92, 0.0, 122.5), "test.blocker")
	if not check(not near_wall.is_empty() and far_wall.get("cell") == near_wall.get("cell"), "both range-edge poses are legal"):
		return
	check(seen_wall(ctx, far_wall, WALL).is_empty() and seen_wall(ctx, near_wall, WALL) == wall_id,
		"an out-of-range first observer still caches the wall visible from the near edge of the same tile")


func seen_wall(ctx: Dictionary, unit: Dictionary, target: Vector2i = TARGET) -> String:
	return String(ctx.forces.perceived_blocker(unit, target).get("id", ""))
