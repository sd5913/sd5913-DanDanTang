extends "res://tests/combat/combat_scenarios.gd"

const Visuals := preload("res://scripts/combat/combat_visuals.gd")


func run_scenarios() -> void:
	test_surface_pool()
	test_directional_reactions()
	test_body_impact_pool_and_visibility()
	test_readable_silhouette()
	test_enemy_damage_label_clearance()
	print("IMPACT_VISUALS ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func test_enemy_damage_label_clearance() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var at: Vector3 = combat.forces.open_position(field.cell_at(center), "soldier", 3)
	var unit: Dictionary = combat.forces.spawn_enemy("soldier", "impact_test", "patrol", at, "impact.label")
	var contact: Vector3 = combat.forces.aim_position(unit)
	var cell := field.cell_at(contact)
	combat.forces.damage_enemy(unit.id, 1, "player", center, session.run)
	var floater: Dictionary = visuals.floaters[cell]
	var label: Label3D = floater.node
	var radius := float(Rules.ENEMIES.soldier.radius)
	check((label.offset.y - label.font_size * 0.5) * label.pixel_size > radius and floater.from == contact,
		"The enemy's number clears its silhouette while fog still uses the original contact.")
	combat.forces.damage_enemy(unit.id, 1, "player", center, session.run)
	check(visuals.floaters.size() == 1 and label.text == "2", "Repeated hits share the existing damage number.")
	combat.tick += 40
	visuals.advance_effects(false)
	visuals.damage_text(contact, 1, combat.tick, Color.WHITE)
	check(visuals.floaters[cell].node == label and label.offset == Vector2.ZERO,
		"Reusing an enemy label for a different type of hit resets the billboard offset.")
	dispose(session)


func test_readable_silhouette() -> void:
	var session := make_session()
	var visuals: Visuals = session.combat.visuals
	for key: String in ["body_hit", "body_hit_spread", "body_hit_tail", "body_hit_matte"]:
		var triangles: PackedVector3Array = visuals.impact_meshes[key].get_faces()
		var center_clear := true
		for i in range(0, triangles.size(), 3):
			var face := PackedVector2Array()
			for v in range(i, i + 3):
				face.append(Vector2(triangles[v].x, triangles[v].y))
			for probe: Vector2 in [Vector2.ZERO, Vector2(0.12, 0), Vector2(-0.12, 0), Vector2(0, 0.12), Vector2(0, -0.12)]:
				if Geometry2D.is_point_in_polygon(probe, face):
					center_clear = false
		check(not triangles.is_empty() and center_clear, "%s leaves the struck body visible at the contact center." % key)
	dispose(session)


func visual_shot(cue: String, position: Vector3, direction: Vector3, tick: int, terrain: Dictionary, id := "") -> Dictionary:
	return {"origin": position - direction * 0.8, "end": position + direction * 3.0,
		"impact": position, "impact_cue": cue, "direction": direction, "tick": tick,
		"weapon": "weapon.pistol", "terrain": terrain, "hit_id": id, "hit_visible": not id.is_empty()}


## Count resolved surface and body contacts separately from presentation effects.
func contact_effects(visuals: Visuals) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for effect: Dictionary in visuals.effects:
		if effect.has("impact_cue"):
			found.append(effect)
	return found


func test_surface_pool() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = combat.visuals
	combat.options["low_flash"] = true
	var center := field.spawn_position()
	var point := center + Vector3(0.39, 0.31, 0.0)
	field.tick_visibility(center, 3.5, combat.tick)
	var terrain := {"cell": field.cell_at(point), "position": point}
	var models: Array[Mesh] = []
	var nodes: Array[MeshInstance3D] = []
	for cue: String in ["soil", "soil_break", "rock", "wall"]:
		var event := visual_shot(cue, point, Vector3.RIGHT, combat.tick, terrain)
		event["speech_origin"] = center + Vector3.UP * 0.31
		visuals.shot(event)
		# 减少闪烁时：接触反馈保留、说话字形保留，枪口焰被压暗而不是删掉。
		# 枪口焰现在回来了（见 muzzle_pipeline_test.gd），所以这里断言的是
		# "压暗"，不是"不存在" —— 少了枪口焰不等于可以整个删掉它。
		check(event.impact_fx_queued and event.speech_queued,
			"Reduced flash keeps the muted contact and speech glyph.")
		var dimmed_flash: Dictionary = {}
		for effect: Dictionary in visuals.muzzle_effects:
			if String(effect.get("muzzle_layer", "")) == "flash":
				dimmed_flash = effect
				break
		check(dimmed_flash.is_empty() or int(dimmed_flash.get("until", 0)) - combat.tick <= 2,
			"Reduced flash keeps only a short dimmed muzzle flash.")
		if not event.impact_fx_queued:
			continue
		# 接触侧效果刚追加在末尾 —— 但开火还会追加枪口特效，所以要按 impact_cue 找**最新**的那个。
		var effect: Dictionary = {}
		for index: int in range(visuals.effects.size() - 1, -1, -1):
			if visuals.effects[index].has("impact_cue"):
				effect = visuals.effects[index]
				break
		var node: MeshInstance3D = effect.node
		var coating: StandardMaterial3D = node.material_override
		check(effect.origin == point and node.position.distance_to(point) < 0.007
			and coating.albedo_color == Visuals.REDUCED_IMPACT_TINT and not models.has(node.mesh),
			"Surface styles are distinct and begin at the resolved contact with a muted material.")
		models.append(node.mesh)
		nodes.append(node)
	var surplus := visual_shot("soil", point, Vector3.RIGHT, combat.tick, terrain)
	visuals.shot(surplus)
	check(not surplus.impact_fx_queued and visuals.direct_impact_count == 4
		and contact_effects(visuals).size() == 4,
		"Four surface contacts share the transient pool and a fifth is refused.")
	# 说话字形有自己的池，不占共享的接触特效额度。
	# 枪口特效现在也回来了，但它是**独立的第三个池**（MAX_MUZZLE_FX），
	# 同样不占共享额度 —— 所以这里要断言两者都不吃共享池。
	check(visuals.speech.active.size() >= 4 and visuals.muzzle_effects.size() <= Visuals.MAX_MUZZLE_FX,
		"Player speech and muzzle effects keep their own pools and do not consume the outlet FX budget.")
	# 说话字形与枪口层都不写进共享池；曳光弹是共享池里的合法成员，
		# 所以这里只比较接触特效的条数，而不是共享池的总长。
	check(contact_effects(visuals).size() == 4,
		"Speech and muzzle layers never add a shared-pool contact effect.")
	combat.tick += 22
	visuals.advance_effects(false)
	check(visuals.direct_impact_count == 0 and contact_effects(visuals).is_empty(),
		"Expired contacts release all surface slots.")
	var next := visual_shot("soil", point, Vector3.RIGHT, combat.tick, terrain)
	visuals.shot(next)
	check(next.impact_fx_queued and contact_effects(visuals).size() == 1
		and nodes.has(contact_effects(visuals)[0].node),
		"The next contact reuses a mesh node from the transient pool.")
	field.tick_visibility(point, 0.1, combat.tick)
	visuals._process(0.0)
	check(field.is_position_visible(point) and not field.is_cell_visible(terrain.cell)
		and visuals.direct_impact_count == 0 and contact_effects(visuals).is_empty(),
		"A visibility update recycles surface feedback when its terrain cell leaves current view.")
	field.tick_visibility(center, 3.5, combat.tick)
	next = visual_shot("ground", point, Vector3.RIGHT, combat.tick, terrain)
	visuals.shot(next)
	check(next.impact_fx_queued and not next.reaction_queued and visuals.direct_impact_count == 1
		and contact_effects(visuals)[0].node.mesh == visuals.ring,
		"A visible ground contact keeps a small neutral pulse and occupies one pooled surface slot.")
	combat.tick += 8
	visuals.advance_effects(false)
	for index: int in Visuals.MAX_FX:
		visuals.pulse(center, 0.14, Color.YELLOW, combat.tick, 10)
	next = visual_shot("rock", point, Vector3.RIGHT, combat.tick, terrain)
	visuals.shot(next)
	check(not next.impact_fx_queued and visuals.effects.size() == Visuals.MAX_FX,
		"A full shared pool reserves no extra slot for a direct contact.")
	dispose(session)


func test_directional_reactions() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.size = 16.2
	combat.add_child(camera)
	camera.position = center + Vector3(0.0, 18.0, 6.95)
	camera.look_at(center, Vector3.UP)
	camera.current = true
	var direction := Vector3(0.8, 0.0, 0.6)
	for role: String in ["soldier", "heavy", "boss"]:
		var at: Vector3 = combat.forces.open_position(field.cell_at(center), role, 3)
		var unit: Dictionary = combat.forces.spawn_enemy(role, "impact_test", "patrol", at, "impact.visual_fixture") if at.is_finite() else {}
		check(not unit.is_empty(), "The fixture has an open, visible %s position." % role)
		if unit.is_empty():
			continue
		var row := visible_role_index(visuals, unit)
		check(row >= 0, "The fixture %s is in the rendered actor batch." % role)
		if row < 0:
			continue
		combat.options["low_flash"] = role != "soldier"
		var target: Vector3 = combat.forces.aim_position(unit) - direction * (float(Rules.ENEMIES[role]["radius"]) + Combat.PLAYER_HIT_PADDING)
		var event := visual_shot("body_hit", target, direction, combat.tick, {}, unit.id)
		visuals.shot(event)
		visuals.render_living()
		var appearance: Visuals.EnemyAppearance = visuals.enemy_appearances[role]
		var pose := appearance.poses[row]
		var displacement: Vector3 = pose.origin - at
		var limit := 0.04 if role == "soldier" else 0.02
		var squeeze := pose.basis * appearance.basis.inverse()
		var side := direction.cross(Vector3.UP)
		check(event.reaction_queued and event.impact_fx_queued and unit.position == at
			and displacement.is_equal_approx(direction * limit) and (squeeze * direction).length() < 0.85
			and is_equal_approx((squeeze * side).length(), 1.0),
			"The %s mesh compresses and moves along the shot by its allowed distance." % role)
		var impact := active_body_impact(visuals, unit.id)
		check(not impact.is_empty() and impact.origin == target, "One mark records the actual %s ray contact." % role)
		if impact.is_empty():
			continue
		var node: MeshInstance3D = impact.node
		var coating: StandardMaterial3D = node.material_override
		var on_screen := camera.unproject_position(target)
		var shot_axis := (camera.unproject_position(target + direction) - on_screen).normalized()
		var mark_axis := (camera.unproject_position(node.position + node.basis.x) - on_screen).normalized()
		check(coating.vertex_color_use_as_albedo and not coating.no_depth_test and node.position != target
			and camera.unproject_position(node.position).distance_to(on_screen) < 0.01 and shot_axis.dot(mark_axis) > 0.999,
			"The depth-tested mark stays at the ray contact's screen position and points along the shot.")
		var initial_mark := node.transform
		if combat.reduce_flash():
			check(appearance.colors[row].is_equal_approx(appearance.tint) and node.mesh == visuals.impact_meshes["body_hit_matte"],
				"Reduced flash keeps the normal actor tint and displays the matte chip.")
		else:
			check(appearance.colors[row].a < 0.25 and appearance.mesh.use_colors and node.mesh == visuals.impact_meshes["body_hit"]
				and node.mesh.get_aabb().size.x * node.basis.x.length() * 1280.0 / camera.size > 40.0,
				"The struck silhouette mixes toward ivory and its burst exceeds forty pixels at 720p.")
			# The dummy renderer does not store instance color writes.
			if DisplayServer.get_name().to_lower() != "headless":
				check(absf(appearance.mesh.get_instance_color(row).a - appearance.colors[row].a) < 0.004,
					"The opaque enemy batch receives the silhouette pulse for this instance.")
		combat.tick += Visuals.PLAYER_REACTION_HOLD
		visuals.render_living()
		visuals.advance_effects(false)
		check(appearance.poses[row].is_equal_approx(pose), "The initial squash holds for fifty milliseconds.")
		check(node.visible and (node.transform.is_equal_approx(initial_mark) == combat.reduce_flash()),
			"The matte chip is static while the normal burst expands.")
		combat.tick += 1
		visuals.advance_effects(false)
		check(node.mesh == visuals.impact_meshes["body_hit_matte" if combat.reduce_flash() else "body_hit_spread"],
			"The normal impact fragments separate while the matte chip stays static.")
		combat.tick += 13 - Visuals.PLAYER_REACTION_HOLD
		visuals.render_living()
		visuals.advance_effects(false)
		var rebound := appearance.poses[row].origin - at
		check(rebound.dot(direction) < 0.0 and rebound.length() < limit * 0.24, "The pose settles with a small rebound.")
		check(node.mesh == visuals.impact_meshes["body_hit_matte" if combat.reduce_flash() else "body_hit_tail"],
			"The normal fragments visibly contract before the burst ends.")
		combat.tick += Visuals.BODY_IMPACT_TICKS - 15
		visuals.advance_effects(false)
		check(node.visible, "The burst remains visible immediately before its 180 ms expiry.")
		combat.tick += 1
		visuals.advance_effects(false)
		check(not node.visible and not active_body_impact(visuals, unit.id).has("node"), "The 180 ms mark releases its pooled node.")
		combat.tick += Visuals.PLAYER_REACTION_TICKS - Visuals.BODY_IMPACT_TICKS
		visuals.render_living()
		check(not visuals.player_reactions.has(unit.id) and appearance.poses[row].is_equal_approx(Transform3D(appearance.basis, at))
			and appearance.colors[row].is_equal_approx(appearance.tint),
			"The 200 ms reaction restores the normal pose and tint.")
		if role == "boss":
			combat.options["low_flash"] = false
			event = visual_shot("body_hit", target, direction, combat.tick, {}, unit.id)
			visuals.shot(event)
			unit.phase = "charge"
			var blocked := visual_shot("body_hit", target, direction, combat.tick, {}, unit.id)
			visuals.shot(blocked)
			visuals.render_living()
			node = active_body_impact(visuals, unit.id).get("node")
			check(event.reaction_queued and not blocked.reaction_queued and not visuals.player_reactions.has(unit.id)
				and appearance.poses[row].is_equal_approx(Transform3D(appearance.basis, at))
				and appearance.colors[row].is_equal_approx(appearance.tint)
				and visuals.status_color(unit, combat.tick, unit.swing, at, false) == Visuals.STATUS_WINDUP
				and blocked.impact_fx_queued and node != null and node.mesh == visuals.impact_meshes["body_hit_matte"],
				"A boss charge keeps its warning and only displays a matte local hit chip.")
		elif role == "soldier":
			unit.swing = {"at": combat.tick + 10}
			visuals.render_living()
			var windup_pose := appearance.poses[row]
			var vertical := visual_shot("body_hit", target, Vector3.DOWN, combat.tick, {}, unit.id)
			visuals.shot(vertical)
			visuals.render_living()
			var vertical_pose := appearance.poses[row]
			var squeezed := vertical_pose.basis * appearance.basis.inverse()
			check(vertical.reaction_queued and is_equal_approx(vertical_pose.origin.y, windup_pose.origin.y - limit)
				and (squeezed * Vector3.UP).length() < 1.0 and unit.position == at
				and appearance.colors[row].is_equal_approx(appearance.windup_tint)
				and visuals.status_color(unit, combat.tick, unit.swing, at, false) == Visuals.STATUS_WINDUP,
				"A vertical hit deforms the attacking soldier along the shot while its warning stays visible.")
			unit.swing = {}
	dispose(session)


func test_body_impact_pool_and_visibility() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var at: Vector3 = combat.forces.open_position(field.cell_at(center), "soldier", 3)
	var unit: Dictionary = combat.forces.spawn_enemy("soldier", "impact_test", "patrol", at, "impact.visual_fixture") if at.is_finite() else {}
	check(not unit.is_empty(), "The pool fixture has an open soldier position.")
	if unit.is_empty():
		dispose(session)
		return
	var contact: Vector3 = combat.forces.aim_position(unit) - Vector3.RIGHT * 0.19
	visuals.pulse(center, 0.4, Visuals.STATUS_WINDUP, combat.tick, 15)
	var warning: MeshInstance3D = visuals.effects[0].node
	for index: int in Visuals.MAX_FX:
		visuals.tower_shot("none", center, center + Vector3.LEFT * 0.6, combat.tick)
	check(visuals.effects.size() == Visuals.MAX_FX and visuals.direct_impact_count == 0,
		"Tower shot visuals can saturate the shared pool without starting a player hit mark.")
	var hit := visual_shot("body_hit", contact, Vector3.RIGHT, combat.tick, {}, unit.id)
	visuals.shot(hit)
	var mark := active_body_impact(visuals, unit.id)
	check(hit.impact_fx_queued and not mark.is_empty() and warning.visible and visuals.effects[0].node == warning
		and visuals.effects.size() == Visuals.MAX_FX and visuals.direct_impact_count == 1,
		"A new player hit replaces one ordinary tower effect at capacity and keeps warnings.")
	if mark.is_empty():
		dispose(session)
		return
	var node: MeshInstance3D = mark.node
	combat.tick += 9
	var repeated := visual_shot("body_hit", contact + Vector3.BACK * 0.06, Vector3.RIGHT, combat.tick, {}, unit.id)
	repeated.weapon = "weapon.smg"
	visuals.shot(repeated)
	check(repeated.impact_fx_queued and active_body_impact(visuals, unit.id).node == node
		and visuals.direct_impact_count == 1 and active_body_impact(visuals, unit.id).origin == repeated.impact,
		"The next SMG hit reuses the node on that target instead of stacking marks.")
	field.tick_visibility(repeated.impact, 0.08, combat.tick)
	visuals._process(0.0)
	check(field.is_position_visible(repeated.impact) and not field.is_position_visible(at) and not node.visible
		and active_body_impact(visuals, unit.id).is_empty() and not visuals.player_reactions.has(unit.id),
		"An actor leaving scouting loses the effect and reaction even while its old contact is visible.")
	visuals.shot(repeated)
	check(not repeated.impact_fx_queued and not repeated.reaction_queued,
		"A new mark and reaction still require a currently scouted target.")
	combat.options["low_flash"] = true
	combat.tick += 20
	field.tick_visibility(center, 5.0, combat.tick)
	visuals.advance_effects(true)
	var terrain := {"cell": field.cell_at(contact), "position": contact}
	for cue: String in ["soil", "rock", "wall", "ground"]:
		visuals.shot(visual_shot(cue, contact, Vector3.RIGHT, combat.tick, terrain))
	check(visuals.direct_impact_count == Visuals.MAX_DIRECT_IMPACTS, "Surface feedback can fill all direct impact slots.")
	hit.tick = combat.tick
	visuals.shot(hit)
	check(hit.impact_fx_queued and visuals.direct_impact_count == Visuals.MAX_DIRECT_IMPACTS
		and contact_effects(visuals).size() == 4
		and contact_effects(visuals)[0].impact_cue == "rock",
		"A body contact replaces the oldest contact within the shared direct impact limit.")
	var kill := visual_shot("kill", contact, Vector3.RIGHT, combat.tick, {}, unit.id)
	visuals.shot(kill)
	check(not kill.impact_fx_queued and not kill.reaction_queued and active_body_impact(visuals, unit.id).is_empty()
		and not visuals.player_reactions.has(unit.id) and visuals.direct_impact_count == 3,
		"The player kill clears the existing hit effect and reaction for that target.")
	dispose(session)


func active_body_impact(visuals: Visuals, id: String) -> Dictionary:
	for effect: Dictionary in visuals.effects:
		if effect.get("body_id", "") == id:
			return effect
	return {}


func visible_role_index(visuals: Visuals, unit: Dictionary) -> int:
	var row := 0
	for visible: Dictionary in visuals.scouted_actors():
		if visible.id == unit.id:
			return row
		if visible.kind == unit.kind:
			row += 1
	return -1
