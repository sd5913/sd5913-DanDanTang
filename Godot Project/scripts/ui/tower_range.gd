extends Control

const Content := preload("res://scripts/progression/progression_content.gd")
const ACTIVE := Color("#9bebc8")
const INACTIVE := Color("#efc47e")
const INVALID := Color("#f88678")

var game:Node
var cached_cell:=Vector2i(-1,-1)
var cached_mode:=""
var cached_item:=""
var last_draw_tick:=-100
var blast_key:Array=[]
var cached_blast:Dictionary={}

func _process(_delta:float) -> void:
	if not is_visible_in_tree() or not is_instance_valid(game.world): return
	var tick:int=game.run.tick
	var item_id:=targeting_id()
	if tick<last_draw_tick or tick>=last_draw_tick+10 or game.selected!=cached_cell or game.mode!=cached_mode or item_id!=cached_item:
		cached_cell=game.selected
		cached_mode=game.mode
		cached_item=item_id
		last_draw_tick=tick
		queue_redraw()

func _draw() -> void:
	var capture=game.capture if is_instance_valid(game) else null
	var started:int=Time.get_ticks_usec() if capture else 0
	draw_preview()
	if capture: capture.range_view_us+=Time.get_ticks_usec()-started

func draw_preview() -> void:
	if not is_instance_valid(game) or not is_instance_valid(game.world) or not is_instance_valid(game.camera) or game.paused_sim: return
	var cell:Vector2i=game.selected
	if not game.world.inside(cell): return
	var item:Dictionary=game.run.items.get(targeting_id(),{})
	if (not item.is_empty() or game.mode=="explosive_target") and not game.hud.panels._world_target_allowed(get_viewport().get_mouse_position()):
		return
	if item.get("kind")=="explosive" or game.mode=="explosive_target":
		draw_explosive(cell)
		return
	if not game.world.is_cell_visible(cell): return
	if item.get("kind")=="module":
		draw_modules(cell,item)
		return
	var built:Dictionary=game.combat.structures.by_cell.get(cell,{})
	var form:String=built.get("form","form.basic")
	var shown:bool=built.get("kind","")=="tower"
	if item.get("kind")=="form" and shown:
		form=item.content_id
	elif item.get("kind")=="tower":
		form=item.state.get("form","form.basic")
		shown=bool(game.combat.structures.check_site("tower",cell,game.run).ok)
	elif not shown and game.mode=="build_tower":
		shown=bool(game.combat.structures.check_site("tower",cell,game.run).ok)
	elif game.hud.panels.visible and item.is_empty(): return
	if not shown: return
	var stats:Dictionary=game.combat.structures.tower_stats({"form":form,"highland":false,"high_hp":0},game.run)
	for muzzle:Vector3 in game.world.tower_muzzles(cell):
		draw_band(muzzle,float(stats.range))

func targeting_id() -> String:
	return game.hud.panels.targeting_id() if is_instance_valid(game.hud.panels) else ""

func draw_modules(cell:Vector2i,card:Dictionary) -> void:
	var preview:Dictionary=game.combat.structures.module_placement_preview(cell,card)
	if not preview.get("ok",false):
		draw_tile(cell,INVALID,2.5)
		draw_caption(cell,String(preview.get("reason","没有可连接的塔")),INVALID)
		return
	var shape:=String(preview.shape)
	var active:=shape in ["square","line","connected"]
	var tint:=ACTIVE if active else INACTIVE
	var host:Vector2i=preview.host_cell
	var element:=String(preview.element)
	var group:Array=preview.cells
	for member:Vector2i in group:
		if game.world.is_cell_visible(member): draw_tile(member,tint,2.5 if member==cell else 1.5)
	draw_tile(host,ACTIVE,2.0)
	var mount:Dictionary=game.combat.structures.by_cell[host]
	var words:=""
	match shape:
		"square": words="方阵 · "+Content.module_effect(element,shape)
		"line": words="直线 · "+Content.module_effect(element,shape)
		"connected": words=Content.module_effect(element,shape)
		"pattern": words="未激活 · 需要 2×2 方阵或四格直线"
		_: words="未激活 · %d/4 块 · 需要正交连通" % group.size()
	draw_caption(cell,Content.label(mount.form)+"  "+words,tint)

func draw_explosive(cell:Vector2i) -> void:
	if game.combat.bag_explosive_id(game.run).is_empty():
		draw_caption(cell,"背包里没有炸药，可到基地制造",INVALID)
		return
	var key:Array=[game.run.map_instance_id,cell,game.run.player.duplicate(),game.world.terrain_revision,game.world.is_explored(cell)]
	if key!=blast_key:
		blast_key=key
		cached_blast=game.combat.explosive_preview(cell,game.run)
	var preview:=cached_blast
	if not preview.get("ok",false):
		draw_caption(cell,String(preview.get("reason","无法投掷")),INVALID)
		return
	var projected:=PackedVector2Array()
	for point:Vector3 in preview.path:
		projected.append(game.camera.unproject_position(point))
	if projected.size()>=2:
		draw_polyline(projected,INACTIVE,2.4,true)
	var impact:Vector3=preview.impact
	var radius:=float(preview.radius)
	var boundary:=PackedVector2Array()
	for segment in range(49):
		var angle:=TAU*float(segment)/48.0
		var edge:=impact+Vector3(cos(angle)*radius,0,sin(angle)*radius)
		boundary.append(game.camera.unproject_position(edge))
	draw_polyline(boundary,INVALID,2.1,true)
	var at:Vector2=game.camera.unproject_position(impact)
	draw_circle(at,4.0,INVALID)
	draw_caption(game.world.cell_at(impact),"爆炸落点",INVALID)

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
	var text_size:=font.get_string_size(words,HORIZONTAL_ALIGNMENT_LEFT,-1,18)
	point.x=clampf(point.x,12.0,maxf(12.0,size.x-text_size.x-18.0))
	draw_rect(Rect2(point+Vector2(-6,-18),text_size+Vector2(12,5)),Color("#15252ded"))
	draw_string(font,point,words,HORIZONTAL_ALIGNMENT_LEFT,-1,18,tint)

func draw_band(muzzle:Vector3,radius:float) -> void:
	for i in 60:
		var start:=TAU*float(i)/60.0
		var end:=start+TAU/90.0
		var a:=muzzle+Vector3(cos(start)*radius,0,sin(start)*radius)
		var b:=muzzle+Vector3(cos(end)*radius,0,sin(end)*radius)
		draw_line(game.camera.unproject_position(a),game.camera.unproject_position(b),Color("#96dcd9b8"),1.6,true)
	var center:Vector2=game.camera.unproject_position(muzzle)
	draw_circle(center,3,Color("#bcf4e9"))
