extends SceneTree

const Main := preload("res://scenes/main.tscn")
const Layout := preload("res://scripts/world/world_layout.gd")
const World := preload("res://scripts/world/world.gd")
const Combat := preload("res://scripts/combat/combat.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const Strategy := preload("res://tests/acceptance/night_strategy.gd")
const CONTROLS := [&"move_left", &"move_right", &"move_up", &"move_down"]
const MAX_TICKS := 18000
const MAX_WALL_MS := 120000

var game: Node
var policy: Strategy
var known: Dictionary = {}
var enemy_memory: Dictionary = {}
var camp_memory: Dictionary = {}
var observation_queue: Array[Dictionary] = []
var cohort: Dictionary = {}
var starting: Dictionary = {}
var applied_keys := 0
var pressing_fire := false
var first: Dictionary = {}
var tally: Dictionary = {}
var history: Array[Dictionary] = []
var commands: Array[Dictionary] = []
var decisions: Array[Array] = []
var movement: Array[Array] = []
var encounters: Array[Dictionary] = []
var shot_log: Array[Array] = []
var previous_aim := Vector3.INF
var previous_focus := ""
var previous_phase := ""
var previous_hp := 0.0
var previous_position := Vector3.ZERO
var distance_moved := 0.0
var last_contact := 0
var quiet_ticks := 0
var no_exploration_ticks := 0
var explored_at := 0
var engaged := false
var started_ms := 0
var outside_samples: Dictionary = {}
var first_camp_hit_context: Dictionary = {}
var tracked_escape: Array[Dictionary] = []
var fixture: Dictionary = {}


func _initialize() -> void:
	call_deferred("replay")


func option(prefix: String, fallback := "") -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return fallback


func replay() -> void:
	var profile := option("--test-profile=")
	var scenario := option("--strategy=")
	var variant := option("--variant=")
	var seed_text := option("--seed=")
	var destination := option("--result=")
	var final_tick := int(option("--last-tick=", str(MAX_TICKS)))
	var camera_width := float(option("--camera-width=", "16.2"))
	var manifest_path := option("--fixture-manifest=")
	if DisplayServer.get_name() != "headless" or not profile.begins_with("night_l2_") or not profile.is_valid_identifier() \
			or not scenario in ["S1", "S2", "S3", "S4", "S5", "S6"] or not variant in ["", "A", "B", "C"] \
			or (scenario != "S3" and not variant.is_empty()) or not seed_text.is_valid_int() \
			or not destination.is_absolute_path() or FileAccess.file_exists(destination) or final_tick < 60 or final_tick > 30000:
		printerr("Expected headless, a fresh isolated night_l2_ profile, S1–S6, 32-bit seed and unused absolute output.")
		quit(2)
		return
	# The headless window has no display aspect. Keep the stock logical field size
	# so camera conversion and pointer ownership still run against a 16:9 view.
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	game = Main.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	if not manifest_path.is_empty():
		fixture = read_fixture(manifest_path, profile, int(seed_text))
	if not game.writable or (not manifest_path.is_empty() and fixture.is_empty()) \
			or (manifest_path.is_empty() and not game.resume_data.is_empty()):
		printerr("Expected an empty, writable profile ", profile, " (", game.summary, ").")
		await close(2)
		return
	var deployed: Dictionary = game.perform("deploy", {"seed": int(seed_text)}) if fixture.is_empty() else game.perform("resume")
	if not deployed.ok or game.phase != "FIELD":
		printerr("Could not deploy a fresh expedition: ", deployed, " phase=", game.phase, " HUD=", game.hud.feedback.text)
		var diagnostic := {"status": "BLOCKED", "layer": "L2", "scenario": scenario, "variant": variant,
			"seed": int(seed_text), "phase": game.phase, "message": game.hud.feedback.text, "profile": profile}
		if is_instance_valid(game.world) and is_instance_valid(game.combat.forces):
			var state: Dictionary = game.state_dict()
			diagnostic.world_valid = World.validate_snapshot(state.world)
			diagnostic.combat_valid = Combat.validate_snapshot(state.combat)
			diagnostic.layout = game.world.layout_validation()
			diagnostic.non_json_paths = []
			check_json(state, "", diagnostic.non_json_paths)
			printerr(diagnostic)
		var failed := FileAccess.open(destination, FileAccess.WRITE)
		if failed != null:
			failed.store_string(JSON.stringify(diagnostic))
			failed.close()
		await close(2)
		return
	if not is_instance_valid(game.combat.forces):
		printerr("The field rules did not initialize.")
		await close(2)
		return
	while game.warming_frames > 0:
		await process_frame
	game.set_process(false)
	game.camera.size = camera_width
	var offsets: Vector3 = game.offsets
	offsets.x += float(option("--camera-x-offset=", "0"))
	game.offsets = offsets
	game.combat.profile_timing = true
	game.combat.player_shot_resolved.connect(on_shot)
	policy = Strategy.new(scenario, variant)
	policy.prepared = not fixture.is_empty()
	cohort = fixture.get("cohort", {}).duplicate()
	var snapshot: Dictionary = game.world.snapshot()
	var start_tick: int = game.run.tick
	starting = {"tick": start_tick, "hp": game.run.hp, "max_hp": game.run.max_hp, "gold": game.run.gold,
		"player": xyz(game.point(game.run.player)), "camp_hp": game.run.camp_hp,
		"world": {"requested_seed": snapshot.get("requested_seed", int(seed_text)),
			"effective_seed": snapshot.get("effective_seed", game.run.map_seed),
			"recipe": snapshot.get("recipe_version"), "generator": snapshot.get("generator_version"),
			"fallback": snapshot.get("used_fallback", false), "fingerprint": game.world.layout_fingerprint},
		"rng": current_rng(), "living": game.combat.forces.living_counts(),
		"forces": group_sizes(), "camp_position": xyz(game.world.camp_position()),
		"initial_profile": "fresh_zero_resource" if fixture.is_empty() else "controlled_signed_preparation", "fixture": fixture}
	previous_hp = float(game.run.hp)
	previous_position = game.point(game.run.player)
	started_ms = Time.get_ticks_msec()
	var decision := {"move": Strategy.NO_CELL, "aim": Vector3.INF, "focus": "", "phase": "wait", "action": {}}
	var status := "TIMEOUT"
	var detail := "simulated time budget reached"
	last_contact = start_tick
	while int(game.run.tick) < start_tick + final_tick and game.phase == "FIELD":
		var tick: int = game.run.tick
		var elapsed := tick - start_tick
		if elapsed % Strategy.INPUT_PERIOD_TICKS == 0:
			var observation := observe(tick)
			observation_queue.append(observation)
			if elapsed >= Strategy.REACTION_TICKS:
				var delayed: Dictionary = observation_queue.pop_front()
				decision = policy.decide(delayed)
				record_decision(tick, delayed.tick, decision)
				if cohort.is_empty() and policy.combat_started >= 0 and scenario in ["S3", "S4"]:
					freeze_cohort(delayed.enemies)
				var command: Dictionary = decision.action
				if not command.is_empty():
					apply_command(tick, command)
			apply_pointer(decision.aim)
		apply_movement(decision.move, tick)
		if scenario == "S2" and game.aim_on_camp and game.firing and not first.has("camp_hit"):
			first_camp_hit_context = camp_roster_before_shot()
		game.physics_step()
		record_tick()
		if float(game.run.hp) <= 0.0:
			status = "DEFEAT"
			detail = String(game.run.get("last_damage_source", "unknown"))
			break
		if tick % 25 == 0:
			store_trace()
			if completed(scenario):
				status = "COMPLETE"
				detail = "strategy completion condition reached"
				break
			if Time.get_ticks_msec() - started_ms > MAX_WALL_MS:
				status = "BLOCKED"
				detail = "wall-clock replay budget reached"
				break
	var battle_outcome := "DEFEAT" if float(game.run.hp) <= 0.0 else "ALIVE"
	if status in ["TIMEOUT", "DEFEAT"] and scenario == "S3" and policy.ring_origin == Strategy.NO_CELL and not (policy.prepared and variant == "C"):
		status = "NOT_APPLICABLE"
		detail = "a scouted accessible ring and visible group of three were never simultaneously reached"
	if status == "TIMEOUT" and scenario == "S5" and policy.built.size() < 2:
		status = "NOT_APPLICABLE"
		detail = "both buildings could not be afforded and sited through normal inputs"
	if status == "TIMEOUT" and scenario == "S6" and policy.first_enemy_id.is_empty():
		status = "NOT_APPLICABLE"
		detail = "the strategy did not discover a hostile group to disengage from"
	var result := collect_result(scenario, variant, status, detail, camera_width, final_tick)
	result.battle_outcome = battle_outcome
	var written := FileAccess.open(destination, FileAccess.WRITE)
	if written == null:
		printerr("Could not write replay output ", destination)
		await close(2)
		return
	written.store_string(JSON.stringify(result))
	written.close()
	print("NIGHT_REPLAY ", scenario, variant, " seed=", seed_text, " ", status, " tick=", game.run.tick,
		" gold=", game.run.gold, " hp=", game.run.hp, " first=", first)
	await close(0)


func read_fixture(path: String, profile: String, seed: int) -> Dictionary:
	if not path.is_absolute_path() or not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or data.get("profile") != profile or data.get("seed") != seed:
		return {}
	var slot: String = data.get("save_slot", "")
	if not slot in ["profile-a.json", "profile-b.json"]:
		return {}
	var original := ProjectSettings.globalize_path("user://qa/%s/%s" % [profile, slot])
	if FileAccess.get_sha256(original) != data.get("save_sha256") or game.resume_data.get("phase", "") != "FIELD":
		return {}
	return data


# Only these snapshots enter the strategy. Observed facts are replaced, so older
# delayed snapshots and old terrain memory cannot be changed by unseen activity.
func observe(tick: int) -> Dictionary:
	var world: Node = game.world
	var own: Vector3 = game.point(game.run.player)
	var visible: Array[Vector2i] = []
	var buildable: Dictionary = {}
	var check_build: bool = policy.name == "S5" or policy.variant == "C"
	for id: int in world.visible_indices():
		var cell := Layout.coordinate(id)
		visible.append(cell)
		var at: Vector3 = world.center(cell)
		var kind: String = world.cell_kind(cell)
		var occupant: Dictionary = game.combat.structures.by_cell.get(cell, {})
		var building: String = occupant.get("kind", "")
		var edges: Array[Vector2i] = []
		if kind == "ground":
			for direction: Vector2i in Strategy.DIRECTIONS:
				var next: Vector2i = cell + direction
				if world.is_cell_visible(next):
					if world.cell_kind(next) == "ground" and world.can_move(at, world.center(next), Rules.PLAYER_RADIUS):
						edges.append(next)
				elif next in known.get(cell, {}).get("edges", []):
					edges.append(next)
		var occupied: bool = not building.is_empty() and not bool(occupant.get("open", false))
		var recover_here: bool = check_build and occupied and world.can_reach_near(own, cell)
		known[cell] = {"kind": kind, "hp": world.soil_hp(cell), "floor": at, "top": world.surface_center(cell),
			"edges": edges, "building": building, "occupied": occupied, "recover_here": recover_here}
		if check_build and int(game.run.gold) >= 5 and kind == "ground" and not occupied:
			var allowed: Array[String] = []
			for option_name: String in ["tower", "wall"]:
				if game.combat.structures.check_site(option_name, cell, game.run, true).ok:
					allowed.append(option_name)
			if not allowed.is_empty():
				buildable[cell] = allowed
	var seen: Array[Dictionary] = []
	for unit: Dictionary in game.combat.forces.nearby(own, 10.0):
		var position: Vector3 = unit.position
		if not world.is_position_visible(position) or not game.combat.forces.targetable(unit):
			continue
		var previous: Dictionary = enemy_memory.get(unit.id, {})
		var velocity := Vector3.ZERO
		if not previous.is_empty() and int(previous.tick) == tick - Strategy.INPUT_PERIOD_TICKS:
			velocity = (position - Vector3(previous.position)) / (float(Strategy.INPUT_PERIOD_TICKS) * 0.01)
		var data := {"id": unit.id, "kind": unit.kind, "position": position, "velocity": velocity,
			"aim": game.combat.forces.aim_position(unit), "windup": not unit.get("swing", {}).is_empty(), "tick": tick}
		enemy_memory[unit.id] = data
		seen.append(data)
	if not seen.is_empty():
		if not first.has("enemy_sighted"):
			first.enemy_sighted = tick
			encounters.append({"tick": tick, "id": seen[0].id, "kind": seen[0].kind, "cell": xy(world.cell_at(own))})
		last_contact = tick
	quiet_ticks = maxi(quiet_ticks, tick - last_contact)
	if known.size() != explored_at:
		explored_at = known.size()
	elif not seen.is_empty():
		no_exploration_ticks += Strategy.INPUT_PERIOD_TICKS
	var camp_point: Vector3 = world.camp_position()
	var may_see_camp: bool = world.is_cell_visible(world.cell_at(camp_point))
	if may_see_camp:
		camp_memory = {"position": camp_point, "aim": camp_point + Rules.CAMP_FLAG_OFFSET,
			"hp": game.run.camp_hp, "destroyed": game.run.camp_destroyed}
		if not first.has("camp_seen"):
			first.camp_seen = tick
	var camp := camp_memory.duplicate()
	if not camp.is_empty():
		camp.visible = may_see_camp
	return {"tick": tick, "position": own, "cell": world.cell_at(own), "gold": game.run.gold,
		"cells": known.duplicate(), "visible": visible, "enemies": seen, "camp": camp, "buildable": buildable}


func apply_movement(goal: Vector2i, tick: int) -> void:
	var wanted := 0
	if goal != Strategy.NO_CELL:
		var player: Vector3 = game.point(game.run.player)
		var change: Vector3 = policy.floor_point(goal) - player
		if change.x < -0.08:
			wanted |= 1
		elif change.x > 0.08:
			wanted |= 2
		if change.z < -0.08:
			wanted |= 4
		elif change.z > 0.08:
			wanted |= 8
	if wanted == applied_keys:
		return
	var changes := wanted ^ applied_keys
	for i in CONTROLS.size():
		var bit := 1 << i
		if changes & bit:
			if wanted & bit:
				Input.action_press(CONTROLS[i])
			else:
				Input.action_release(CONTROLS[i])
	applied_keys = wanted
	movement.append([tick, wanted])


func apply_pointer(aim: Vector3) -> void:
	var player: Vector3 = game.point(game.run.player)
	game.actor.position = player
	game.update_field_camera(0.06, Vector2.ZERO, false)
	game.world.update_foreground_view(game.camera, player, 0.06)
	var screen: Vector2 = game.camera.unproject_position(aim) if aim.is_finite() else Vector2.INF
	var desired: bool = screen.is_finite() and game.field_pointer_available(screen)
	if desired:
		game.update_aim(screen)
		desired = game.aim_available
		if desired:
			game.update_actor_aim(player)
	if desired != pressing_fire:
		var mouse := InputEventMouseButton.new()
		mouse.button_index = MOUSE_BUTTON_LEFT
		mouse.position = screen if screen.is_finite() else root.get_visible_rect().get_center()
		mouse.pressed = desired
		root.push_input(mouse, true)
		pressing_fire = desired
		if desired and not game.firing:
			count("pointer_rejected")
	elif aim.is_finite() and not desired:
		count("pointer_unavailable")


func apply_command(tick: int, command: Dictionary) -> void:
	var before_gold := int(game.run.gold)
	var result: Dictionary = game.perform(command.name, {"cell": command.cell})
	policy.on_action(command, result, tick)
	commands.append({"tick": tick, "action": command.name, "cell": xy(command.cell), "ok": result.get("ok", false),
		"before_gold": before_gold, "after_gold": game.run.gold, "message": result.get("message", "")})


func record_decision(tick: int, observed_tick: int, decision: Dictionary) -> void:
	var aim: Vector3 = decision.aim
	if aim == previous_aim and decision.focus == previous_focus and decision.phase == previous_phase \
			and (not decisions.is_empty() and decisions.back()[2] == xy(decision.move)):
		return
	decisions.append([tick, observed_tick, xy(decision.move), xyz(aim), decision.focus, decision.phase])
	previous_aim = aim
	previous_focus = decision.focus
	previous_phase = decision.phase


func on_shot(shot: Dictionary) -> void:
	shot_log.append([shot.tick, shot.kind, xyz(shot.target), xyz(shot.impact), shot.hit_id])
	count("pistol_shots")
	count("pistol_" + String(shot.kind))
	if shot.get("blocked", false):
		count("pistol_blocked")
	if shot.get("soil_destroyed", false):
		count("soil_destroyed")
		if shot.terrain.get("cell", Strategy.NO_CELL) == policy.first_soil_target:
			policy.opened_shortcut = true
	if shot.kind == "camp":
		set_first("camp_hit", int(shot.tick))
	if shot.kind == "enemy":
		set_first("actual_exchange", int(shot.tick))
		engaged = true
		last_contact = int(shot.tick)
	if shot.get("killed", false):
		count("pistol_kills")


func record_tick() -> void:
	var tick: int = game.run.tick
	var position: Vector3 = game.point(game.run.player)
	distance_moved += policy.planar(position, previous_position)
	previous_position = position
	var hp: float = game.run.hp
	if hp < previous_hp:
		count("hits_received")
		set_first("actual_exchange", tick)
		set_first("damage_received", tick)
		engaged = true
		last_contact = tick
		encounters.append({"tick": tick, "damage": previous_hp - hp, "remaining_hp": hp,
			"kind": game.run.get("last_damage_source", "unknown"), "cell": xy(game.world.cell_at(position))})
	previous_hp = hp
	var metrics: Dictionary = game.combat.metrics
	if not first.has("enemy_windup") and (int(metrics.get("enemy_ranged_windups", 0)) > 0 or int(metrics.get("enemy_melee_player_windups", 0)) > 0):
		first.enemy_windup = tick
		set_first("actual_exchange", tick)
		last_contact = tick
		engaged = true
	if game.run.camp_destroyed:
		set_first("camp_destroyed", tick)
	quiet_ticks = maxi(quiet_ticks, tick - last_contact)


func completed(scenario: String) -> bool:
	var tick: int = game.run.tick
	match scenario:
		"S1": return engaged and distance_moved >= 24.0 and known.size() >= 170 and tick >= 4500
		"S2": return bool(game.run.camp_destroyed) or (first.has("camp_hit") and policy.camp_bursts >= 2 and tick > int(first.camp_hit) + 900)
		"S3": return not cohort.is_empty() and cohort_live() == 0 and (policy.ring_laps > 0 or (policy.prepared and policy.built.size() == 2))
		"S4": return not cohort.is_empty() and cohort_live() == 0 and policy.dodge_commands > 0
		"S5": return policy.opened_shortcut and policy.last_building_gone >= 0 and tick >= policy.last_building_gone + 500 \
				and game.combat.structures.by_id.is_empty()
		"S6": return policy.reacquired and policy.separated_for >= 1050
	return false


func freeze_cohort(visible: Array) -> void:
	var group := ""
	for seen: Dictionary in visible:
		if game.combat.forces.units.has(seen.id):
			var unit: Dictionary = game.combat.forces.units[seen.id]
			group = String(unit.squad)
			if not group.is_empty():
				break
	if group.is_empty():
		return
	for unit: Dictionary in game.combat.forces.units.values():
		if String(unit.squad) == group and game.combat.forces.targetable(unit):
			cohort[unit.id] = unit.kind


func cohort_live() -> int:
	var live := 0
	for id: String in cohort:
		if game.combat.forces.units.has(id):
			live += 1
	return live


func group_sizes() -> Dictionary:
	var groups: Dictionary = {}
	for unit: Dictionary in game.combat.forces.units.values():
		var tag := "%s/%s/%s" % [unit.source, unit.duty, unit.kind]
		groups[tag] = int(groups.get(tag, 0)) + 1
	return groups


func camp_roster_before_shot() -> Dictionary:
	var roster: Array[Dictionary] = []
	var camp: Dictionary = game.combat.forces.camp
	for unit: Dictionary in game.combat.forces.units.values():
		if unit.source == "camp" and unit.duty in ["garrison", "defense", "returning"]:
			roster.append({"id": unit.id, "kind": unit.kind, "duty": unit.duty, "position": xyz(unit.position)})
	return {"tick_before": game.run.tick, "camp_phase": camp.phase, "rest_until": camp.rest_until,
		"queued": camp.queue.duplicate(), "eligible_units": roster, "player": xyz(game.point(game.run.player))}


func store_trace() -> void:
	var pos: Vector3 = game.point(game.run.player)
	var tick: int = game.run.tick
	var units: Array[Dictionary] = []
	var pursuer: Dictionary = game.combat.forces.units.get(policy.first_enemy_id, {})
	if not pursuer.is_empty() and policy.name == "S6":
		tracked_escape.append({"tick": tick, "visible_at": pursuer.visible_at, "observed_at": pursuer.observed,
			"last_seen": xyz(pursuer.last_seen), "position": xyz(pursuer.position), "goal": xyz(pursuer.goal),
			"duty": pursuer.duty, "knows": tick - int(pursuer.observed) <= Rules.MEMORY_TICKS,
			"on_camera": game.camera.is_position_in_frustum(pursuer.position),
			"player": xyz(pos), "player_can_see": game.world.is_position_visible(pursuer.position)})
	for unit: Dictionary in game.combat.forces.units.values():
		if unit.sleeping or game.camera.is_position_in_frustum(unit.position):
			outside_samples.erase(unit.id)
			continue
		if outside_samples.has(unit.id) and outside_samples[unit.id] != unit.position:
			count("offcamera_moves_in_250ms_sample")
		outside_samples[unit.id] = unit.position
	for unit: Dictionary in game.combat.forces.nearby(pos, 8.0):
		if units.size() == 8:
			break
		units.append({"id": unit.id, "source": unit.source, "kind": unit.kind, "duty": unit.duty, "squad": unit.squad,
			"position": xyz(unit.position), "goal": xyz(unit.get("goal", Vector3.INF)),
			"visible_at": unit.visible_at, "observed_at": unit.observed, "last_seen": xyz(unit.last_seen),
			"path_endpoint": cell_variant(unit.get("path_goal")), "in_camera": game.camera.is_position_in_frustum(unit.position)})
	var alarm: Dictionary = game.combat.forces.camp.get("alarm", {}).duplicate()
	if alarm.has("point"):
		alarm.point = xyz(alarm.point)
	var state := {"tick": tick, "position": xyz(pos), "hp": game.run.hp, "gold": game.run.gold,
		"camp_hp": game.run.camp_hp, "alarm": alarm, "nearby": units, "phase": previous_phase}
	history.append(state)
	if history.size() > 40:
		history.pop_front()


func collect_result(scenario: String, variant: String, status: String, detail: String, width: float, final_tick: int) -> Dictionary:
	var wall_ms := Time.get_ticks_msec() - started_ms
	var buildings: Array[Dictionary] = []
	for structure: Dictionary in game.combat.structures.by_id.values():
		buildings.append({"id": structure.id, "kind": structure.kind, "cell": xy(structure.cell), "hp": structure.hp, "max_hp": structure.max_hp})
	return {"layer": "L2", "scenario": scenario, "variant": variant, "status": status,
		"result_detail": detail, "simulated_ticks": int(game.run.tick) - int(starting.tick), "last_tick": game.run.tick, "final_tick_budget": final_tick,
		"wall_ms": wall_ms, "fixed_step_ms": 10, "pid": OS.get_process_id(), "engine": Engine.get_version_info().string,
		"seed_group": option("--seed-group=", "development"), "source_signature": option("--source-signature=", "unfrozen-development"),
		"profile": option("--test-profile="), "viewport": xy(Vector2i(root.get_visible_rect().size)), "camera_width": width,
		"camera_x_offset": float(option("--camera-x-offset=", "0")),
		"strategy": {"version": Strategy.VERSION, "reaction_ms": Strategy.REACTION_TICKS * 10, "decision_period_ms": Strategy.INPUT_PERIOD_TICKS * 10,
			"aim": "authorized camera projection of delayed sightings with velocity estimated from two past samples",
			"ring_origin": xy(policy.ring_origin), "ring_laps": policy.ring_laps, "cohort": cohort,
			"cohort_alive": cohort_live(), "camp_bursts": policy.camp_bursts, "dodge_commands": policy.dodge_commands,
			"search_separation_ticks": policy.separated_for, "reacquired_same_unit": policy.reacquired,
			"opened_shortcut": policy.opened_shortcut, "recoveries": policy.recovered},
		"start": starting, "end": {"hp": game.run.hp, "gold": game.run.gold, "camp_hp": game.run.camp_hp,
			"player": xyz(game.point(game.run.player)), "living": game.combat.forces.living_counts(), "forces": group_sizes(),
			"rng": current_rng(), "ledger": game.run.ledger, "buildings": buildings, "structure_losses": game.run.get("structure_losses", {})},
		"first_ticks": first, "tally": tally, "combat": game.combat.metrics_snapshot(), "distance_m": distance_moved,
		"before_first_camp_hit": first_camp_hit_context,
		"observed_cells": known.size(), "longest_quiet_ticks": quiet_ticks, "engaged_without_exploring_ticks": no_exploration_ticks,
		"encounters": encounters, "commands": commands, "decision_log": decisions, "input_key_log": movement, "shot_log": shot_log,
		"escape_trace": tracked_escape, "last_trace": history}


func current_rng() -> Dictionary:
	return {"forces": str(game.combat.forces.rng.state), "main": str(game.rng.state), "drops": game.combat.drop_rng}


func check_json(value: Variant, path: String, bad: Array) -> void:
	if value is Dictionary:
		for key: Variant in value:
			var nested := path + "/" + str(key)
			if not key is String and not key is StringName:
				bad.append(nested)
			else:
				check_json(value[key], nested, bad)
	elif value is Array:
		for i in value.size():
			check_json(value[i], path + "/" + str(i), bad)
	elif not (value == null or value is String or value is StringName or value is bool
			or (value is int and absi(value) <= 9007199254740991) or (value is float and is_finite(value))):
		bad.append(path)


func count(key: String) -> void:
	tally[key] = int(tally.get(key, 0)) + 1


func set_first(key: String, tick: int) -> void:
	if not first.has(key):
		first[key] = tick


func cell_variant(value: Variant) -> Array:
	return xy(value) if value is Vector2i else []


func xy(value: Vector2i) -> Array:
	return [value.x, value.y]


func xyz(value: Vector3) -> Array:
	return [snappedf(value.x, 0.00001), snappedf(value.y, 0.00001), snappedf(value.z, 0.00001)] if value.is_finite() else []


func close(code: int) -> void:
	for action in CONTROLS:
		Input.action_release(action)
	if is_instance_valid(game):
		if game.transition_active:
			game.finish_transition(true)
		game.queue_free()
		# Match the existing fixture's headless audio/scene cleanup window.
		var cleanup_until := Time.get_ticks_msec() + 250
		while Time.get_ticks_msec() < cleanup_until:
			await process_frame
	quit(code)
