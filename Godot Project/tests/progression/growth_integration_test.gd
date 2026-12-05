extends SceneTree

const Main := preload("res://scripts/core/main.gd")
const Store := preload("res://scripts/persistence/store.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const Pack := preload("res://scripts/inventory/pack_grid.gd")
const DIRECTIONS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]

var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var game := Main.new()
	game.storage = Store.new("user://qa-growth-path-" + Crypto.new().generate_random_bytes(8).hex_encode())
	root.add_child(game)
	var entered := game.dispatch("deploy", {"seed": "12"})
	_check(entered.get("ok", false) and game.phase == "FIELD", "Isolated Main starts an actual field from the normal entry.")
	if game.phase == "FIELD":
		_research_without_landing(game)
		_combat_reward_footprints(game)
	game.free()
	print("GROWTH_INTEGRATION checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _research_without_landing(game: Node) -> void:
	var origin: Vector3 = game.point(game.run.player)
	var actor_cell: Vector2i = game.world.cell_at(origin)
	game.run.gold = 120
	var base := Vector2i(-1, -1)
	for offset: Vector2i in DIRECTIONS:
		var cell := actor_cell + offset
		if game.world.cell_kind(cell) == "soil":
			game.world.dig(cell, 999.0, "horde")
		game.world.tick_visibility(origin, 5.0)
		if game.dispatch("build_base", {"cell": cell}).get("ok", false):
			base = cell
			break
	_check(base.x >= 0 and game.near_base(), "Normal paid build finds a reachable service base.")
	if base.x < 0:
		return
	# Occupied, non-blocking footprints deny delivery without walling off the player.
	for x: int in range(-1, 2):
		for y: int in range(-1, 2):
			var cell := base + Vector2i(x, y)
			if cell != base and game.world.inside(cell):
				game.world.set_building(cell, "test.delivery.%d.%d" % [x, y])
	var spot: Vector3 = game.base_delivery(origin)
	_check(game.near_base() and not spot.is_finite(), "Fixture has a reachable base and no legal delivery space.")
	game.profile.knowledge["element.wood"] = {"a": true, "b": true, "c": true, "d": true}
	_check(game.dispatch("research_buy", {"pool": "tower"}).get("ok", false) and int(game.run.gold) == 70
		and int(game.run.research.pools.tower.paid) == 10,
		"After paying 40 for the base, Main charges 10 funds for the first tower research without a drop tile.")
	var still_attributes := true
	for option: Dictionary in game.run.research.pools.tower.pending:
		still_attributes = still_attributes and not option.has("content_id")
	_check(still_attributes and game.run.research.pools.tower.pending.size() == 3, "Ineligible physical options are filtered.")


func _combat_reward_footprints(game: Node) -> void:
	var origin: Vector3 = game.point(game.run.player)
	var spawn: Vector2i = game.world.cell_at(origin)
	var at: Vector3 = game.combat.forces.open_position(spawn + Vector2i(0, -3), "heavy", 5)
	var enemy: Dictionary = {} if not at.is_finite() else game.combat.forces.spawn_enemy("heavy", "patrol", "patrol", at, "test.rarity")
	_check(not enemy.is_empty() and int(game.world.zone_at(enemy.get("cell", spawn))) < 4, "Heavy rarity fixture is outside danger four.")
	if not enemy.is_empty():
		var picker := RandomNumberGenerator.new()
		for seed: int in range(64):
			picker.seed = seed
			if picker.randf() < 0.13:
				game.combat.forces.rng.seed = seed
				break
		game.combat.forces.damage_enemy(enemy.id, enemy.hp, "player", origin, game.run)
		var source := "%s.combat.%s.0" % [game.run.map_instance_id, enemy.id]
		game.growth.receive_drops(game.run, game.profile)
		var drop := _by_source(game.run.items, source)
		_check(not drop.is_empty() and drop.get("kind") == "blueprint" and Pack.dimensions(drop) == Vector2i(1, 2),
			"An actual eligible heavy kill emits a medium-size physical blueprint.")
		game.combat.forces.damage_enemy(enemy.id, 1.0, "player", origin, game.run)
		_check(game.growth.receive_drops(game.run, game.profile).is_empty(), "Repeated lethal callback cannot emit a second physical source.")
	var high_soil := Vector2i(-1, -1)
	for z: int in range(1, game.world.height - 1):
		for x: int in range(1, game.world.width - 1):
			var cell := Vector2i(x, z)
			if game.world.soil_grade(cell) == 4:
				high_soil = cell
				break
		if high_soil.x >= 0:
			break
	_check(high_soil.x >= 0, "Generation contains real grade-four soil.")
	if high_soil.x >= 0:
		var state := 0
		while float(Content.next_random(state)) / 4294967296.0 >= 0.035:
			state += 1
		game.combat.drop_rng = state
		var cleared: Dictionary = game.combat.damage_soil(high_soil, 999.0, "player", game.run)
		var source := "%s.combat.soil.%d.%d.0" % [game.run.map_instance_id, high_soil.x, high_soil.y]
		game.growth.receive_drops(game.run, game.profile)
		var drop := _by_source(game.run.items, source)
		_check(cleared.get("destroyed", false) and not drop.is_empty() and Pack.dimensions(drop) == Vector2i(2, 2),
			"A genuine soil destruction reward retains grade four before the ground transition.")


func _by_source(items: Dictionary, source: String) -> Dictionary:
	for item: Dictionary in items.values():
		if item.source_id == source:
			return item
	return {}


func _check(condition: bool, message: String) -> void:
	checks += 1
	if condition:
		print("PASS " + message)
	else:
		failures += 1
		printerr("FAIL " + message)
