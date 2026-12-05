extends Control

const OfficeText := preload("res://scripts/ui/office_text.gd")

const Content := preload("res://scripts/progression/progression_content.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const ACTIVE := Color("#9bebc8")
const INACTIVE := Color("#efc47e")
const INVALID := Color("#f88678")

var game:Node
var cached_cell:=Vector2i(-1,-1)
var cached_mode:=""
var cached_item:=""
var last_draw_tick:=-100
var construction_view: Array = []
var blast_key:Array=[]
var cached_blast:Dictionary={}
var delivery_id := ""
var delivery_until := 0

func _process(_delta:float) -> void:
	if not is_visible_in_tree() or not is_instance_valid(game.world): return
	var tick:int=game.run.tick
	var item_id:=targeting_id()
	var build_view_changed := false
	if game.construction_active:
		# The combat clock is frozen while the camera, visibility and door preview can change.
		var view := construction_view_state()
		build_view_changed = view != construction_view
		construction_view = view
	elif not construction_view.is_empty():
		construction_view.clear()
		build_view_changed = true
	if build_view_changed or tick<last_draw_tick or tick>=last_draw_tick+10 or game.selected!=cached_cell or game.mode!=cached_mode or item_id!=cached_item:
		cached_cell=game.selected
		cached_mode=game.mode
		cached_item=item_id
		last_draw_tick=tick
		queue_redraw()

func construction_view_state() -> Array:
	return [game.wall_extension, game.camera.get_camera_transform(), get_viewport_rect().size,
		game.world.terrain_revision, game.world.scouting_revision, game.paused_sim,
		game.hud.blocks_world_pointer(get_viewport().get_mouse_position())]


func _draw() -> void:
	var capture=game.capture if is_instance_valid(game) else null
	var started:int=Time.get_ticks_usec() if capture else 0
	draw_preview()
	draw_delivery()
	if capture: capture.range_view_us+=Time.get_ticks_usec()-started

func draw_preview() -> void:
	if not is_instance_valid(game) or not is_instance_valid(game.world) or not is_instance_valid(game.camera) or game.paused_sim: return
	if game.hud.blocks_world_pointer(get_viewport().get_mouse_position()): return
	var cell:Vector2i=game.selected
	if not game.world.inside(cell): return
	var item:Dictionary=game.run.items.get(targeting_id(),{})
	if item.get("kind")=="explosive" or game.mode=="explosive_target":
		draw_explosive(cell)
		return
	var is_building: bool = game.is_previewing_build() and not game.hud.panels.visible
	if (game.mode == "build_wall" and is_building) or item.get("kind") == "wall":
		draw_wall_neighbours(is_building and game.mode == "build_wall")
	if not game.world.is_cell_visible(cell):
		return
	if not item.is_empty():
		draw_card_preview(cell, item)
		return
	if game.hud.panels.visible:
		return
	if is_building:
		var preview: Dictionary = game.build_preview(cell)
		draw_site(cell, preview.ok)
		if game.mode == "build_tower" and preview.ok:
			draw_tower_range(cell, "form.basic")
		return
	var built:Dictionary=game.combat.structures.by_cell.get(cell,{})
	if built.get("kind", "") == "tower":
		draw_tower_range(cell, String(built.form))


func show_delivery(id: String) -> void:
	delivery_id = id
	delivery_until = int(game.run.get("tick", 0)) + 500
	queue_redraw()


func draw_delivery() -> void:
	if delivery_id.is_empty() or not is_instance_valid(game) or not is_instance_valid(game.world) or not is_instance_valid(game.camera):
		return
	var item: Dictionary = game.run.get("items", {}).get(delivery_id, {})
	if int(game.run.tick) >= delivery_until or item.get("location", "") != "ground":
		delivery_id = ""
		return
	var at: Vector3 = game.point(item.position)
	var cell: Vector2i = game.world.cell_at(at)
	if not game.world.is_position_visible(at):
		return
	var p: Vector2 = game.camera.unproject_position(at + Vector3.UP * .28)
	draw_colored_polygon(PackedVector2Array([p - Vector2(0, 8), p + Vector2(6, 0), p + Vector2(0, 8), p - Vector2(6, 0)]), ACTIVE)
	draw_caption(cell, Content.label(item.content_id) + OfficeText.line(" · 交付物资"), ACTIVE)


func draw_tower_range(cell: Vector2i, form: String) -> void:
	var stats:Dictionary=game.combat.structures.tower_stats({"form":form,"highland":false,"high_hp":0},game.run)
	for muzzle:Vector3 in game.world.tower_muzzles(cell):
		if game.world.is_cell_visible(game.world.cell_at(muzzle)):
			draw_band(muzzle,float(stats.range))

func targeting_id() -> String:
	return game.hud.panels.targeting_id() if is_instance_valid(game.hud.panels) else ""

func draw_card_preview(cell: Vector2i, card: Dictionary) -> void:
	var kind := String(card.kind)
	if kind == "capacity":
		var at: Vector3 = game.world.center(cell)
		var accessible: bool = game.world.is_walkable(cell) and game.world.building_at(cell).is_empty() \
			and game.accessible_point(game.point(game.run.player), at, Growth.COLLECT_DISTANCE)
		draw_site(cell, accessible)
		draw_caption(cell, OfficeText.line("放置储物箱") if accessible else OfficeText.line("需要身边可到达的空地"), ACTIVE if accessible else INVALID)
		return
	var form := String(card.content_id) if kind == "form" else String(card.get("state", {}).get("form", "form.basic"))
	if kind in ["form", "tower"] and not game.growth.form_eligible(form, game.run, game.profile):
		draw_site(cell, false)
		draw_caption(cell, OfficeText.line("蓝图或当局研究尚不足"), INVALID)
		return
	var preview: Dictionary = game.combat.structures.card_target_preview(cell, card, game.run)
	if not preview.get("ok",false):
		draw_site(cell, false)
		draw_caption(cell,String(preview.get("reason",OfficeText.line("没有可连接的塔"))),INVALID)
		return
	if kind == "module":
		if Content.ELEMENTS_ENABLED:
			draw_modules(cell, preview)
		return
	draw_site(cell, true)
	match kind:
		"form":
			draw_caption(cell, Content.label(preview.form) + " · " + String(Content.FORMS[form].effect), ACTIVE)
			draw_tower_range(cell, form)
		"repair":
			draw_caption(cell, OfficeText.line("修复 %s 生命") % String.num(float(preview.repair_amount), 2), ACTIVE)
		"tower":
			draw_caption(cell, OfficeText.line("部署 ") + Content.label(form), ACTIVE)
			draw_tower_range(cell, form)
		_:
			draw_caption(cell, OfficeText.line("部署 ") + Content.label(card.content_id), ACTIVE)


func draw_wall_neighbours(uses_build_preview: bool) -> void:
	var player: Vector3 = game.point(game.run.player)
	var origin: Vector2i = game.world.cell_at(player)
	for y: int in range(-1, 2):
		for x: int in range(-1, 2):
			var cell := origin + Vector2i(x, y)
			if cell == origin or not game.world.is_cell_visible(cell):
				continue
			var site: Dictionary = game.build_preview(cell) if uses_build_preview \
				else game.combat.structures.check_site("wall", cell, game.run, true)
			if site.ok:
				draw_tile(cell, Color(ACTIVE, .36), 1.3)


func draw_site(cell: Vector2i, allowed: bool) -> void:
	var tint := ACTIVE if allowed else INVALID
	draw_tile(cell, tint, 2.5)
	var p: Vector2 = game.camera.unproject_position(game.world.surface_center(cell) + Vector3.UP * .12)
	if allowed:
		draw_polyline(PackedVector2Array([p + Vector2(-6, 0), p + Vector2(-2, 4), p + Vector2(7, -5)]), tint, 2.0, true)
	else:
		draw_line(p + Vector2(-5, -5), p + Vector2(5, 5), tint, 2.0, true)
		draw_line(p + Vector2(-5, 5), p + Vector2(5, -5), tint, 2.0, true)


func draw_modules(cell: Vector2i, preview: Dictionary) -> void:
	var shape:=String(preview.shape)
	var active:=shape in ["square","line","connected"]
	var tint:=ACTIVE if active else INACTIVE
	var host:Vector2i=preview.host_cell
	var element:=String(preview.element)
	var group:Array=preview.cells
	for member:Vector2i in group:
		if game.world.is_cell_visible(member):
			draw_tile(member, tint, 2.5 if member == cell else 1.5)
			if game.world.is_cell_visible(host):
				draw_connection(member, host, tint)
	if game.world.is_cell_visible(host):
		draw_tile(host, ACTIVE, 2.0)
	var mount:Dictionary=game.combat.structures.by_cell[host]
	var words:=""
	match shape:
		"square": words=OfficeText.line("方阵 · ")+Content.module_effect(element,shape)
		"line": words=OfficeText.line("直线 · ")+Content.module_effect(element,shape)
		"connected": words=Content.module_effect(element,shape)
		"pattern": words=OfficeText.line("未激活 · 需要 2×2 方阵或四格直线")
		_: words=OfficeText.line("未激活 · %d/4 块 · 需要正交连通") % group.size()
	draw_caption(cell,Content.label(mount.form)+"  "+words,tint)


func draw_connection(source: Vector2i, target: Vector2i, tint: Color) -> void:
	var a: Vector3 = game.world.surface_center(source) + Vector3.UP * .13
	var b: Vector3 = game.world.surface_center(target) + Vector3.UP * .13
	var steps := ceili(a.distance_to(b) * 8.0)
	if steps == 0:
		return
	var current := a
	for index: int in range(1, steps + 1):
		var next := a.lerp(b, float(index) / steps)
		if visible_segment(current, next):
			draw_line(game.camera.unproject_position(current), game.camera.unproject_position(next), Color(tint, .65), 1.5, true)
		current = next

func draw_explosive(cell: Vector2i) -> void:
	if not game.world.is_cell_visible(cell):
		return
	if game.combat.bag_explosive_id(game.run).is_empty():
		draw_caption(cell, OfficeText.line("背包里没有炸药，可到基地制造"), INVALID)
		return
	var key: Array = [game.run.map_instance_id, cell, game.run.player.duplicate(),
		game.world.terrain_revision, game.world.visibility_revision]
	if key != blast_key:
		blast_key = key
		cached_blast = game.combat.explosive_preview(cell, game.run)
	var preview := cached_blast
	if not preview.get("ok", false):
		draw_caption(cell, String(preview.get("reason", OfficeText.line("无法投掷"))), INVALID)
		return
	var path: PackedVector3Array = preview.path
	var projected := PackedVector2Array([game.camera.unproject_position(path[0])])
	var clipped := false
	for index: int in range(1, path.size()):
		if not visible_segment(path[index - 1], path[index]):
			clipped = true
			break
		projected.append(game.camera.unproject_position(path[index]))
	if projected.size() >= 2:
		draw_polyline(projected, INACTIVE, 2.4, true)
	if clipped:
		draw_caption(cell, OfficeText.line("有部分弹道离开视野"), INACTIVE)
		return
	var impact: Vector3 = preview.impact
	var radius := float(preview.radius)
	var boundary := PackedVector2Array()
	for index: int in 48:
		var radians := TAU * float(index) / 48.0
		var next_radians := TAU * float(index + 1) / 48.0
		var from := impact + Vector3(cos(radians) * radius, 0, sin(radians) * radius)
		var to := impact + Vector3(cos(next_radians) * radius, 0, sin(next_radians) * radius)
		if visible_segment(from, to):
			boundary.append(game.camera.unproject_position(from))
			boundary.append(game.camera.unproject_position(to))
	if not boundary.is_empty():
		draw_multiline(boundary, INVALID, 2.1, true)
	var at: Vector2 = game.camera.unproject_position(impact)
	draw_circle(at, 4.0, INVALID)
	draw_caption(game.world.cell_at(impact), OfficeText.line("爆炸落点"), INVALID)


func visible_segment(from: Vector3, to: Vector3) -> bool:
	var interval: Vector2 = game.world.scouted_line_interval(from, to)
	return is_zero_approx(interval.x) and is_equal_approx(interval.y, 1.0)


func draw_tile(cell:Vector2i,tint:Color,width:float) -> void:
	var origin:Vector3=game.world.surface_center(cell)+Vector3.UP*0.08
	var outline:=PackedVector2Array()
	for corner:Vector3 in [Vector3(-.46,0,-.46),Vector3(.46,0,-.46),Vector3(.46,0,.46),Vector3(-.46,0,.46),Vector3(-.46,0,-.46)]:
		outline.append(game.camera.unproject_position(origin+corner))
	draw_polyline(outline,tint,width,true)

func draw_caption(cell:Vector2i,words:String,tint:Color) -> void:
	if words.is_empty() or not game.world.inside(cell): return
	var origin:Vector3=game.world.surface_center(cell)+Vector3.UP*0.32
	var point:Vector2=game.camera.unproject_position(origin)+Vector2(12,-16)
	var font:=get_theme_default_font()
	var point_size := roundi(18.0 * float(game.hud.ui_scale))
	var text_size:=font.get_string_size(words,HORIZONTAL_ALIGNMENT_LEFT,-1,point_size)
	point.x=clampf(point.x,12.0,maxf(12.0,size.x-text_size.x-18.0))
	var ascent := font.get_ascent(point_size)
	draw_rect(Rect2(point+Vector2(-6,-ascent-3),text_size+Vector2(12,6)),Color("#15252ded"))
	draw_string(font,point,words,HORIZONTAL_ALIGNMENT_LEFT,-1,point_size,tint)

func draw_band(muzzle:Vector3,radius:float) -> void:
	for i in 60:
		var start:=TAU*float(i)/60.0
		var end:=start+TAU/90.0
		var a:=muzzle+Vector3(cos(start)*radius,0,sin(start)*radius)
		var b:=muzzle+Vector3(cos(end)*radius,0,sin(end)*radius)
		draw_line(game.camera.unproject_position(a),game.camera.unproject_position(b),Color("#96dcd9b8"),1.6,true)
	var center:Vector2=game.camera.unproject_position(muzzle)
	draw_circle(center,3,Color("#bcf4e9"))
