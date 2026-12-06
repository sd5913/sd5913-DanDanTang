extends "res://tests/combat/player_targeting.gd"

const Art := preload("res://scripts/core/art.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const Layout := preload("res://scripts/world/world_layout.gd")
const FOOT := Vector3(31.5, 0.0, 122.5)
const DESK := Vector2i(31, 123)
const SCREEN_CASES := {
	"weapon.pistol": [Vector2(1494, 738), Vector2i(33, 121)],
	"weapon.smg": [Vector2(1672, 789), Vector2i(33, 121)],
	"weapon.shotgun": [Vector2(1463, 547), Vector2i(32, 121)],
	"weapon.sniper_rifle": [Vector2(57, 78), Vector2i(28, 122)],
	"weapon.machine_gun": [Vector2(1842, 839), Vector2i(33, 121)],
}
const AIM_FRACTIONS := [0.25, 0.60, 0.90, 0.99, 1.0, 1.01, 1.50]


func run_suite() -> void:
	if DisplayServer.get_name() != "headless" or not Array(OS.get_cmdline_user_args()).any(is_test_profile):
		quit(2)
		return
	root.size = Vector2i(1920, 1080)
	game = Main.instantiate()
	root.add_child(game)
	game.set_process(false)
	game.set_physics_process(false)
	if not check(game.resume_data.is_empty() and game.perform("deploy", {"seed": 12}).ok,
			"Deploy the signed Windows reproduction layout in a fresh profile."):
		quit(2)
		return
	game.warming_frames = 0
	game.run.player = Rules.write_position(FOOT)
	game.actor.position = FOOT
	game.configure_field_camera(53, 35, false)
	game.world.tick_visibility(FOOT, 4.0, 0)
	game.combat.player_shot_resolved.connect(func(shot: Dictionary): shots.append(shot))
	check_fog_screen()
	check_range()
	check_covered_body()
	print("FOG_RANGE_CONTACT ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func check_fog_screen() -> void:
	for weapon: String in SCREEN_CASES:
		var row: Array = SCREEN_CASES[weapon]
		var sample: Dictionary = game.sample_aim(row[0])
		check(not sample.visible and is_equal_approx(sample.target.y, FOOT.y),
			"%s uses the local floor plane when the screen point is in fog." % weapon)
		var shot := fire_device(weapon, sample.target, sample.mining)
		check(shot.get("kind") == "soil" and shot.get("terrain", {}).get("cell") == row[1]
			and float(shot.get("contact_damage", 0.0)) > 0.0 and shot.get("impact_cue") == "soil",
			"%s stops at the real foreground desktop and reports actual damage." % weapon)


func check_range() -> void:
	var pivot := FOOT + Vector3.UP * Art.PLAYER_BORE_HEIGHT
	# This line intersects the outer desk leg at 1.119 m. Changing only
	# cursor distance isolates range clipping from shot pitch and geometry.
	var direction := (Vector3(30.95722, 0.0, 123.71072) - pivot).normalized()
	# Keep the same mounted desk in place for every independent trigger in this matrix.
	game.world._soil[Layout.index(DESK)] = 120.0
	for weapon: String in SCREEN_CASES:
		var range_m := float(Rules.WEAPONS[weapon].range)
		for ratio: float in AIM_FRACTIONS:
			var before: float = game.world.soil_hp(DESK)
			var shot := fire_device(weapon, pivot + direction * (ratio * range_m), false)
			var contact: Dictionary = shot.terrain
			check(contact.get("kind") == "soil" and contact.get("cell") == DESK
				and is_equal_approx(pivot.distance_to(shot.end), range_m),
				"%s at %.0f%% retains the configured range and the same first contact." % [weapon, ratio * 100.0])
			check(bool(shot.range_clamped) == (ratio > 1.0),
				"%s at %.0f%% only clamps the aim marker past maximum range." % [weapon, ratio * 100.0])
			check(is_equal_approx(before - game.world.soil_hp(DESK), Rules.WEAPONS[weapon].soil),
				"%s at %.0f%% damages the desk once, including the nine-pellet phone." % [weapon, ratio * 100.0])


func check_covered_body() -> void:
	var world: Node = game.world
	var forces = game.combat.forces
	var leg_height: float = Rules.ENEMIES.heavy.height * 0.21
	for z in range(107, 126):
		for x in range(23, 50):
			var cell := Vector2i(x, z)
			if String(world.furniture_at(cell).get("kind", "")) != "table_1":
				continue
			for axis: Vector2i in Rules.DIRECTIONS:
				if not world.is_walkable(cell - axis) or not world.is_walkable(cell + axis):
					continue
				var start: Vector3 = world.center(cell - axis)
				var rear: Vector3 = world.center(cell + axis)
				var aim := rear + Vector3.UP * leg_height
				var cover: Dictionary = world.trace_player_ray(start + Vector3.UP * Art.PLAYER_BORE_HEIGHT, aim)
				if cover.get("cell") != cell or cover.get("kind") != "soil":
					continue
				var enemy: Dictionary = forces.spawn_enemy("heavy", "patrol", "patrol", rear, "range.cover")
				if enemy.is_empty():
					continue
				game.run.player = Rules.write_position(start)
				world.tick_visibility(start, 4.0, game.run.tick)
				world.dig(cell, world.soil_hp(cell) - 1.0, "horde")
				var hp: float = enemy.hp
				var shot := fire_device("weapon.pistol", aim, false)
				check(bool(shot.get("soil_destroyed", false)) and enemy.hp == hp,
					"The shot that breaks the desk leaves the enemy behind it unharmed.")
				shot = fire_device("weapon.pistol", aim, false)
				check(shot.get("hit_id") == enemy.id and enemy.hp < hp,
					"The next trigger can reach the enemy through the opened line.")
				return
	check(false, "The natural layout provides a desk with a legal enemy position behind it.")


func fire_device(weapon: String, aim: Vector3, mining: bool) -> Dictionary:
	var held: Dictionary = game.combat.weapon_record(game.run)
	var rule: Dictionary = Rules.WEAPONS[weapon]
	held["content_id"] = weapon
	held["state"] = {"ammo": rule.magazine, "reserve": rule.reserve, "reload_until": 0, "shot_until": 0, "heat": 0.0}
	game.run.tick += 240
	game.combat.tick = game.run.tick
	var previous := shots.size()
	game.combat.step_weapon(game.run, {"fire": true, "aim_world": aim, "aim_mining": mining})
	return shots.back() if shots.size() > previous else {}
