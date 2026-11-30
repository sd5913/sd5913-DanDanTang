extends "res://tests/combat/combat_scenarios.gd"

# Section D04 expectations are independent of the production content table.
const EXPECTED := {
	"form.shotgun": {"price": 10, "levels": {"attack": 3}},
	"form.extractor": {"price": 10, "levels": {"speed": 3}},
	"form.lookout": {"price": 10, "levels": {"range": 3}},
	"form.gatling": {"price": 20, "levels": {"attack": 5, "speed": 5}},
	"form.sniper": {"price": 20, "levels": {"attack": 5, "range": 5}},
}

var growth := Growth.new()


func run_scenarios() -> void:
	for form: String in EXPECTED:
		var session := make_session()
		check_form(session, form, EXPECTED[form])
		dispose(session)
	print("FORM_GATES checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func check_form(session: Dictionary, form: String, expected: Dictionary) -> void:
	var field: World = session.world
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	var profile: Dictionary = session.profile
	var levels: Dictionary = expected.levels
	var price: int = expected.price
	var cell := field.cell_at(field.spawn_position()) + Vector2i.RIGHT
	field.tick_visibility(field.spawn_position(), 3.5, 0)
	run.gold = 5
	var tower := combat.command("build_tower", cell, run)
	check(tower.ok and run.gold == 0, form + " uses a normal paid tower host")
	if not tower.ok:
		return

	# Funds, levels, and source placement are isolated fixture inputs. Every
	# pickup, manufacture, application, recovery, and transfer uses real rules.
	run.stats.merge(levels, true)
	run.gold = price
	var purchase := {"id": form, "drop_position": run.player}
	for index: int in 3:
		collect_source(form, index, run, profile)
	assert_rejected_purchase(form + " with three unique sources", purchase, run, profile)
	collect_source(form, 3, run, profile)
	var duplicate := growth.add_drop(run, {"content_id": form, "source_id": source_id(form, 3), "position": run.player})
	check(duplicate.is_empty() and growth.knowledge_count(form, run, profile) == 4, form + " reads four physical sources once")
	for stat: String in levels:
		run.stats[stat] = int(levels[stat]) - 1
		assert_rejected_purchase(form + " one level below " + stat, purchase, run, profile)
		run.stats[stat] = levels[stat]
	run.gold = price - 1
	assert_rejected_purchase(form + " one gold below its authored price", purchase, run, profile)

	run.gold = price
	var research: Dictionary = run.research.duplicate(true)
	var paid := growth.command("craft", purchase, run, profile)
	var card_id := ""
	for item: Dictionary in run.items.values():
		if item.location == "bag" and item.kind == "form" and item.content_id == form:
			card_id = item.id
			break
	check(paid.ok and run.gold == 0 and run.ledger.get("craft." + form) == price
		and research == run.research and not card_id.is_empty(), form + " takes exactly the expected price and emits a real card")
	if card_id.is_empty():
		return
	var use := {"id": card_id, "cell": cell}
	var gate: String = levels.keys()[0]
	run.stats[gate] = int(levels[gate]) - 1
	var premature := combat.use_item("item_use", use, run, profile)
	check(not premature.ok and run.items.get(card_id, {}).get("location") == "bag"
		and combat.structure_at(cell).form == "form.basic",
		form + " below gate keeps both card and untampered host")
	run.stats[gate] = levels[gate]
	var attached := combat.use_item("item_use", use, run, profile)
	var upgraded := combat.structure_at(cell)
	check(attached.ok and upgraded.form == form and upgraded.id == tower.id and not run.items.has(card_id),
		form + " with exact qualifying levels consumes the card and keeps the host identity")
	if not attached.ok:
		return

	var recovered := combat.command("recover", cell, run)
	check(recovered.ok, form + " can enter ordinary nearby recovery")
	if not recovered.ok:
		return
	advance(session, Rules.SALVAGE_TICKS)
	growth.receive_drops(run, profile)
	var picked := growth.command("collect_nearby", {"item_ids": [tower.id]}, run, profile)
	if not picked.ok:
		check(false, form + " is a physical collectible after actual recovery")
		return
	var archived := growth.archive(run, profile, "test.form.return", combat.structures.by_id)
	check(archived.ok and profile.warehouse.has(tower.id) and profile.knowledge.get(form, {}).size() == 4,
		form + " recovery returns the original tower and four carried sources")
	if not archived.ok or not profile.warehouse.has(tower.id):
		return

	growth.end_expedition(run, profile)
	var fresh := make_session()
	var next: Dictionary = fresh.run
	next.expedition_id = "test.new.expedition"
	next.map_instance_id = "test.new.expedition/1"
	next.items.clear()
	next.equipped.clear()
	growth.setup(next, profile)
	next.phase = "SHELTER"
	var taken := growth.command("item_take", {"id": tower.id}, next, profile)
	check(taken.ok and next.items.has(tower.id) and not profile.warehouse.has(tower.id),
		form + " is withdrawn as the same physical tower for a fresh expedition")
	next.phase = "FIELD"
	var next_world: World = fresh.world
	var next_combat: Combat = fresh.combat
	next_world.tick_visibility(next_world.spawn_position(), 3.5, 0)
	var deploy := {"id": tower.id, "cell": cell}
	var refused := next_combat.use_item("item_use", deploy, next, profile)
	var physical: Dictionary = next.items.get(tower.id, {})
	check(not refused.ok and physical.get("location") == "bag" and physical.get("state", {}).get("form") == form
		and next_combat.structure_at(cell).is_empty() and growth.knowledge_count(form, next, profile) == 4,
		form + " cannot bypass new-expedition research by re-carrying an archived tower")
	next.stats.merge(levels, true)
	var legal := next_combat.use_item("item_use", deploy, next, profile)
	check(legal.ok and next_combat.structure_at(cell).id == tower.id and next.items[tower.id].location == "deployed",
		form + " recovered tower redeploys the same ID when current research qualifies")
	dispose(fresh)


func assert_rejected_purchase(label: String, purchase: Dictionary, run: Dictionary, profile: Dictionary) -> void:
	var before := [run.gold, run.items.size(), run.item_sequence, run.research.duplicate(true), run.ledger.duplicate(true)]
	var refused := growth.command("craft", purchase, run, profile)
	check(not refused.ok and before == [run.gold, run.items.size(), run.item_sequence, run.research, run.ledger],
		label + " rejects without spending or issuing a card")


func source_id(form: String, index: int) -> String:
	return "gate.%s.%d" % [form, index]


func collect_source(form: String, index: int, run: Dictionary, profile: Dictionary) -> void:
	var part := growth.add_drop(run, {"content_id": form, "source_id": source_id(form, index), "position": run.player})
	check(not part.is_empty() and growth.command("collect_nearby", {"item_ids": [part.id]}, run, profile).ok,
		form + " picks up unique physical source %d" % (index + 1))
