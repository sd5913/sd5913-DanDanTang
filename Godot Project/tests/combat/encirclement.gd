extends "res://tests/combat/camp_recon.gd"

const EAST_EXIT := Vector2i(44, 117)
const EXPOSED_TOWER := Vector2i(30, 118)
const START_BEFORE_PHASE := 500
const PRESSURE_RANGERS := 6
const SAMPLE_TICKS := 2500


func run() -> void:
	var encircled := sample(true)
	var open := sample(false)
	check(not encircled.is_empty() and not open.is_empty(), "both field configurations can be prepared")
	if not encircled.is_empty() and not open.is_empty():
		check(encircled.wall_paid == 2 * int(Rules.BUILDINGS.wall.cost) and open.wall_paid == 0
			and encircled.tower_paid == int(Rules.BUILDINGS.tower.cost), "two closing investments and the tower use actual gold")
		check(encircled.last_release == Rules.RAIDER_LIMIT and open.last_release == Rules.RAIDER_LIMIT,
			"initial garrison releases exactly 50 bodies with and without the enclosure")
		check(encircled.front_dps > 0.0 and encircled.peak_front_slots <= Rules.WALL_SLOTS
			and encircled.unattributed_wall_damage == 0.0 and encircled.breach > encircled.release
			and encircled.passages_before_breach == 0 and encircled.walkable_at_breach,
			"real front-rank attacks remove the closed wall without any guard passing through it")
		check(open.crossing >= open.release and open.crossing < encircled.breach,
			"the same lead guard crosses the open mouth before the fortified mouth is breached")
		check(encircled.tower_destroyed > 0 and encircled.ranged_damage >= encircled.tower_start_hp
			and encircled.tower_bolts > 0 and encircled.unattributed_tower_damage == 0.0,
			"actual ranged projectiles clear the exposed paid soil tower")
		check(encircled.before_phase.has("soldier") and encircled.before_phase.size() == 1
			and encircled.after_phase.has("ranged") and encircled.after_phase.has("heavy")
			and encircled.after_phase.has("medium") and encircled.camp_uninjured,
			"remaining in this map adds real specialist births after the elapsed phase threshold")
	print("ENCIRCLEMENT ", JSON.stringify({
		"checks": checks, "failures": failures, "enclosed": encircled, "unwalled_control": open}))
	quit(0 if failures == 0 else 1)


func prepare_context(enclosed: bool) -> Dictionary:
	var context := session()
	var forces = context.forces
	var camp: Dictionary = forces.camp
	var boundary := int(camp.start) + Rules.CAMP_PHASE_TICKS
	context.run.tick = boundary - START_BEFORE_PHASE
	context.combat.tick = context.run.tick
	camp.next_at = int(context.run.tick) + 1
	var gold := int(context.run.gold)
	if enclosed and (not place(context, "wall", WEST_WALL, Vector2i(36, 122))
			or not place(context, "wall", EAST_EXIT, Vector2i(44, 118))):
		free_session(context)
		return {}
	var wall_paid := gold - int(context.run.gold)
	if not place(context, "tower", EXPOSED_TOWER, Vector2i(31, 119)):
		free_session(context)
		return {}
	var tower_paid := gold - wall_paid - int(context.run.gold)
	var guard_pose: Vector3 = forces.free_point(TRAPPED_GUARD, "soldier")
	if not check(guard_pose.is_finite(), "the western mouth contains a free physical stand"):
		free_session(context)
		return {}
	var lead: Dictionary = forces.spawn_enemy("soldier", "camp", "garrison", guard_pose, "camp.reserve")
	if lead.is_empty() or not fill_guards(context, Rules.RAIDER_LIMIT - 1):
		free_session(context)
		return {}
	camp.serial = Rules.RAIDER_LIMIT - 1
	# The witness actually sees the player's last position before the measured interval.
	position_player(context, Vector2i(36, 122))
	var witness: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol",
		context.world.center(Vector2i(35, 122)), "encirclement.witness")
	if not check(not witness.is_empty(), "a local witness is physically present"):
		free_session(context)
		return {}
	forces.observe(witness, context.run)
	check(forces.reports.get("point") == Rules.read_position(context.run.player),
		"a real sight report supplies the west-facing release direction")
	position_player(context, SAFE_POSITION)
	var shooters := seed_pressure(context)
	var tower: Dictionary = context.combat.structure_at(EXPOSED_TOWER)
	if not check(shooters == PRESSURE_RANGERS and tower.support == "soil",
			"existing ranged patrols have actual rays to an exposed paid soil tower"):
		free_session(context)
		return {}
	context.merge({"boundary": boundary, "lead": lead, "wall_paid": wall_paid, "tower_paid": tower_paid,
		"tower": tower, "starting_gold": gold, "rangers": shooters})
	return context


func seed_pressure(context: Dictionary) -> int:
	var forces = context.forces
	var world = context.world
	var muzzles: PackedVector3Array = world.tower_muzzles(EXPOSED_TOWER)
	var amount := 0
	for row: int in range(EXPOSED_TOWER.y - 2, EXPOSED_TOWER.y + 3):
		for column: int in range(EXPOSED_TOWER.x - 2, EXPOSED_TOWER.x + 2):
			var cell := Vector2i(column, row)
			if not world.is_walkable(cell):
				continue
			var position: Vector3 = forces.free_point(cell, "ranged")
			if not position.is_finite():
				continue
			var aim_height := float(Rules.ENEMIES.ranged.height) * 0.64
			var aim := position + Vector3.UP * aim_height
			for muzzle: Vector3 in muzzles:
				if aim.distance_to(muzzle) > Rules.RANGED_RANGE - 0.25 or not world.clear_ray(aim, muzzle):
					continue
				var ranger: Dictionary = forces.spawn_enemy("ranged", "patrol", "patrol", position, "encirclement.ranged")
				if not ranger.is_empty():
					amount += 1
				break
			if amount == PRESSURE_RANGERS:
				return amount
	return amount


func total_hp(structure: Dictionary) -> float:
	return float(structure.get("hp", 0.0)) + (float(structure.high_hp) if structure.get("highland", false) else 0.0)


func observe_births(context: Dictionary, prior_serial: int, record: Dictionary) -> void:
	var forces = context.forces
	if int(forces.camp.serial) == prior_serial:
		return
	var histogram: Dictionary = record.before_phase if int(context.run.tick) < int(context.boundary) else record.after_phase
	for body: Dictionary in forces.units.values():
		if body.source != "camp" or int(body.born) != int(context.run.tick):
			continue
		histogram[body.kind] = int(histogram.get(body.kind, 0)) + 1
		if body.kind not in record.first_birth_by_kind:
			record.first_birth_by_kind[body.kind] = body.born


func wall_contacts(context: Dictionary, wall_id: String) -> Array[String]:
	var contacts: Array[String] = []
	var forces = context.forces
	for unit: Dictionary in forces.nearby(context.world.center(WEST_WALL), 1.2):
		var swing: Dictionary = unit.swing
		if (swing.get("kind") == "structure" and swing.get("id") == wall_id
				and int(swing.at) == int(context.run.tick) + 1 and forces.structure_contact(unit, wall_id)):
			contacts.append(unit.id)
	return contacts


func observe_wall(context: Dictionary, wall_id: String, before: float, contacts: Array,
		incoming: Dictionary, record: Dictionary) -> void:
	if before <= 0.0:
		return
	var forces = context.forces
	var slot_key := "structure:" + wall_id
	var tick := int(context.run.tick)
	var occupied := int(forces.attacks.get(slot_key, 0))
	record.peak_front_slots = maxi(int(record.peak_front_slots), occupied)
	if occupied > 0 and record.first_windup < 0:
		record.first_windup = tick
	var remaining := total_hp(context.combat.structure_at(WEST_WALL))
	if remaining < before:
		var pending := tower_bolts(context, wall_id)
		var bolt_arrived := false
		for bolt: String in incoming:
			if not pending.has(bolt):
				bolt_arrived = true
				break
		var damage := before - remaining
		if contacts.is_empty() or bolt_arrived:
			record.unattributed_wall_damage += damage
		else:
			record.front_damage += damage
			record.front_hits.append({"tick": tick, "damage": damage, "remaining": remaining, "contacts": contacts})
	if remaining == 0.0 and record.breach < 0:
		record.breach = tick


func tower_bolts(context: Dictionary, target: String) -> Dictionary:
	var pending := {}
	for bolt: Dictionary in context.combat.jobs:
		if bolt.kind == "bolt" and bolt.target == target:
			pending[bolt.id] = {"shooter": bolt.source, "launch": bolt.start, "eta": bolt.until}
	return pending


func observe_tower(context: Dictionary, id: String, before: float, incoming: Dictionary, record: Dictionary) -> void:
	if before <= 0.0:
		return
	var pending := tower_bolts(context, id)
	for bolt: String in pending:
		if not incoming.has(bolt):
			record.tower_bolts += 1
			record.shooters[pending[bolt].shooter] = true
	var remaining := total_hp(context.combat.structure_at(EXPOSED_TOWER))
	if remaining < before:
		var contacts := []
		for bolt: String in incoming:
			if not pending.has(bolt):
				contacts.append(incoming[bolt])
		var damage := before - remaining
		if contacts.is_empty():
			record.unattributed_tower_damage += damage
		else:
			record.ranged_damage += damage
			record.tower_contacts.append({"tick": context.run.tick, "damage": damage, "remaining": remaining, "arrived": contacts})
	if remaining == 0.0 and record.tower_destroyed < 0:
		record.tower_destroyed = context.run.tick


func sample(enclosed: bool) -> Dictionary:
	var context := prepare_context(enclosed)
	if context.is_empty():
		return {}
	var forces = context.forces
	var camp: Dictionary = forces.camp
	var wall: Dictionary = context.combat.structure_at(WEST_WALL)
	var tower: Dictionary = context.tower
	var start := int(context.run.tick)
	var record := {"seed": 12, "entered_tick": start, "pressure_phase_tick": context.boundary,
		"gold_before_construction": context.starting_gold, "gold_after_construction": context.run.gold,
		"wall_cells": [[37, 122], [44, 117]] if enclosed else [], "wall_paid": context.wall_paid,
		"tower_cell": [EXPOSED_TOWER.x, EXPOSED_TOWER.y], "tower_paid": context.tower_paid,
		"tower_start_hp": total_hp(tower), "wall_start_hp": total_hp(wall), "staged_ranged": context.rangers,
		"staged_garrison": 49, "release": -1, "last_release": 0, "crossing": -1,
		"first_windup": -1, "breach": -1, "front_hits": [], "front_damage": 0.0, "front_dps": 0.0,
		"unattributed_wall_damage": 0.0, "passages_before_breach": 0, "walkable_at_breach": false,
		"first_passage": -1, "lead_trace": [],
		"peak_front_slots": 0, "tower_destroyed": -1, "tower_bolts": 0, "shooters": {},
		"tower_contacts": [], "ranged_damage": 0.0, "unattributed_tower_damage": 0.0,
		"before_phase": {}, "after_phase": {}, "first_birth_by_kind": {}}
	var right_side: Dictionary = {}
	for sample_step: int in SAMPLE_TICKS:
		var wall_before := total_hp(context.combat.structure_at(WEST_WALL))
		var tower_before := total_hp(context.combat.structure_at(EXPOSED_TOWER))
		var front: Array = wall_contacts(context, wall.id) if wall_before > 0.0 else []
		var wall_incoming := tower_bolts(context, wall.id) if wall_before > 0.0 else {}
		var incoming := tower_bolts(context, tower.id) if tower_before > 0.0 else {}
		var prior_serial := int(camp.serial)
		advance(context)
		if camp.fifty and record.release < 0:
			record.release = context.run.tick
			record.last_release = camp.last_release
		observe_wall(context, wall.get("id", ""), wall_before, front, wall_incoming, record)
		observe_tower(context, tower.id, tower_before, incoming, record)
		observe_births(context, prior_serial, record)
		if record.release > 0:
			observe_passage(context, record, right_side)
	record.camp_uninjured = camp.hp == camp.max_hp
	record.finished_tick = context.run.tick
	record.wall_hits_all = float(context.combat.metrics.get("wall_hits", 0.0))
	record.wall_ms_delay = (record.crossing - record.release) * 10 if record.crossing >= 0 else -1
	if record.breach > record.first_windup and record.first_windup >= 0:
		record.front_dps = float(record.front_damage) / ((record.breach - record.first_windup) * Rules.TICK_SECONDS)
	free_session(context)
	return record


func observe_passage(context: Dictionary, record: Dictionary, right_side: Dictionary) -> void:
	var tick := int(context.run.tick)
	var lead: Dictionary = context.lead
	if record.crossing < 0 and context.forces.units.has(lead.id) and lead.cell.x < WEST_WALL.x:
		record.crossing = tick
	if tick == record.breach:
		record.walkable_at_breach = context.world.is_walkable(WEST_WALL)
	if tick == record.release or (record.breach > 0 and (tick - int(record.breach)) % 100 == 0
			and record.lead_trace.size() < 10):
		record.lead_trace.append({"tick": tick, "position": Rules.write_position(lead.position),
			"goal": Rules.write_position(lead.goal), "siege": lead.siege, "duty": lead.duty})
	for body: Dictionary in context.forces.nearby(context.world.center(WEST_WALL), 3.0):
		if body.source != "camp" or body.cell.y != WEST_WALL.y:
			continue
		if body.cell.x > WEST_WALL.x:
			right_side[body.id] = true
		elif body.cell == WEST_WALL and right_side.has(body.id):
			right_side.erase(body.id)
			if record.breach < 0 and record.wall_paid > 0:
				record.passages_before_breach += 1
			if record.first_passage < 0:
				record.first_passage = tick
