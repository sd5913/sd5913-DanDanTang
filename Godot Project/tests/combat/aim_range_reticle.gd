extends "res://tests/combat/player_targeting.gd"

const EPSILON := 0.0001


func run_suite() -> void:
	if DisplayServer.get_name() != "headless" or not Array(OS.get_cmdline_user_args()).any(is_test_profile):
		quit(2)
		return
	game = Main.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	if not check(game.resume_data.is_empty() and game.perform("deploy", {"seed": 12}).ok,
			"deploy an empty isolated profile on the real map"):
		finish()
		return
	game.set_process(false)
	var combat = game.combat
	combat.player_shot_resolved.connect(func(shot: Dictionary): shots.append(shot))
	var player: Vector3 = game.world.spawn_position()
	var pivot: Vector3 = player + Vector3.UP * game.Art.PLAYER_BORE_HEIGHT
	var slant := Vector3(0.56, 0.48, -0.34).normalized()
	var rules: Dictionary = game.CombatScript.Rules.WEAPONS
	game.aim_available = true
	game.aim_visible = true
	for id: String in rules:
		var range_m := float(rules[id]["range"])
		var held: Dictionary = combat.weapon_record(game.run)
		held["content_id"] = id
		var profile_mesh: Mesh
		for fraction: float in [0.25, 0.73, 1.0, 1.45]:
			var raw: Vector3 = pivot + slant * fraction * range_m
			game.aim = raw
			game.update_actor_aim(player)
			game.update_range_reticle(true, player, 1.0 / 60)
			var shot: Dictionary = game.shot_preview
			var reach: Vector3 = shot["aim_reach"]
			var reference := game.aim_reticle.get_node("RangeReference") as MeshInstance3D
			var marker := game.aim_reticle.get_node("AimRing") as MeshInstance3D
			check(shot.weapon == id and reference.is_visible_in_tree() and is_equal_approx(reference.scale.x, range_m),
				"%s uses its own rule range and updates the reference immediately" % id)
			check(shot.pivot.distance_to(pivot) < EPSILON and absf(pivot.distance_to(shot.end) - range_m) < EPSILON,
				"%s preserves the bore pivot and actual three-dimensional trace" % id)
			check(reach.distance_to(pivot + slant * minf(fraction, 1.0) * range_m) < EPSILON
				and absf(shot.range_ratio - minf(fraction, 1.0)) < EPSILON and shot.range_clamped == (fraction > 1.0),
				"%s displays the picked point or clamps to the actual endpoint" % id)
			check(marker.is_visible_in_tree() and marker.position.distance_to(reach + Vector3.UP * game.AimRangeReticle.TARGET_LIFT) < EPSILON,
				"%s positions the actual rendered mesh at the reachable point" % id)
			check(game.shot_input().aim_world == raw, "%s keeps the same player input and aim direction" % id)
			if fraction == 0.73:
				profile_mesh = marker.mesh
			if fraction == 1.45:
				var input: Dictionary = game.shot_input()
				input["fire"] = true
				game.run.tick += 240
				combat.tick = game.run.tick
				var previous := shots.size()
				combat.step_weapon(game.run, input)
				check(shots.size() == previous + 1 and shots.back().target == raw
					and shots.back().end.distance_to(reach) < EPSILON, "%s actually fires to the displayed boundary" % id)
		check(profile_mesh != null, "%s has a loaded reticle mesh" % id)
	game.update_range_reticle(false, player, 0.0)
	check(not game.aim_reticle.visible, "the weapon reticle hides for UI-owned input")
	game.mode = "build_tower"
	game.update_range_reticle(true, player, 0.0)
	check(not game.aim_reticle.visible, "build mode uses only its own cursor")
	game.mode = "explosive_target"
	game.update_range_reticle(true, player, 0.0)
	check(not game.aim_reticle.visible, "explosive targeting retains its own cursor")
	print("AIM_RANGE_RETICLE ", {"checks": checks, "failures": failures})
	game.queue_free()
	quit(0 if failures == 0 else 1)
