extends "res://tests/combat/camp_recon.gd"

const SEED := 271828
const CORNER_APPROACH := Vector2i(30, 125)
const DOOR := Vector2i(28, 126)
const INSIDE := Vector2i(27, 126)
const HIDDEN_GOAL := Vector2i(24, 126)


func run() -> void:
	check_corner_breach("soldier", 600)
	check_corner_breach("heavy", 2400)
	print("RAID_CORNER_BREACH ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func check_corner_breach(kind: String, limit: int) -> void:
	var ctx := session(World.Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION, SEED)
	var world: World = ctx.world
	ctx.run.gold = 50
	ctx.run.hp = 5.0
	ctx.run.max_hp = 5.0
	position_player(ctx, INSIDE)
	var purchase: Dictionary = ctx.combat.command("build_wall", DOOR, ctx.run, Vector2i.DOWN)
	if not check(purchase.get("ok", false) and ctx.run.gold == 50 - int(Rules.BUILDINGS.wall.cost),
			"the directional office door is visible, legal and paid"):
		free_session(ctx)
		return
	var barrier: Dictionary = purchase.structure
	var target_id: String = barrier.id
	var full_hp := float(barrier.hp)
	position_player(ctx, HIDDEN_GOAL)
	var forces = ctx.forces
	var unit: Dictionary = forces.spawn_enemy(kind, "camp", "raid", world.center(CORNER_APPROACH), "raid.corner")
	if not check(not unit.is_empty(), "%s starts at a supported approach" % kind):
		free_session(ctx)
		return
	# Hold the same reported district waypoint for both units. Damage, target
	# acquisition and movement run through the normal combat simulation.
	unit["event_goal"] = world.center(HIDDEN_GOAL)
	check(not world.ground_route_exists(CORNER_APPROACH, HIDDEN_GOAL, 0.2)
		and world.ground_route_exists(CORNER_APPROACH, HIDDEN_GOAL, 0.2, 0, true),
		"the closed door is real and the route can open by breaching")
	check(forces.perceived_blocker(unit, HIDDEN_GOAL).is_empty(),
		"the district waypoint does not identify the door along its straight ray")
	var first_damage := 0.0
	var crossed := false
	for tick in limit:
		advance(ctx)
		if first_damage == 0.0 and float(barrier.hp) < full_hp:
			first_damage = full_hp - float(barrier.hp)
		if unit.cell == INSIDE and not ctx.combat.structures.by_id.has(target_id):
			crossed = true
			break
	check(is_equal_approx(first_damage, float(Rules.ENEMIES[kind].wall)),
		"%s reaches the real blocking door and removes HP through a normal windup" % kind)
	if kind == "heavy":
		check(crossed and world.ground_route_exists(CORNER_APPROACH, HIDDEN_GOAL, 0.2),
			"demolition crew destroys the door and moves into the office on the reopened route")
	free_session(ctx)
