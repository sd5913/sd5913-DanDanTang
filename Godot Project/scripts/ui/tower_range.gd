extends Control

var game:Node
var cached_cell:=Vector2i(-1,-1)
var cached_mode:=""
var last_draw_tick:=-100

func _process(_delta:float) -> void:
	if not is_visible_in_tree() or not is_instance_valid(game.world): return
	var tick:int=game.run.tick
	if tick<last_draw_tick or tick>=last_draw_tick+10 or game.selected!=cached_cell or game.mode!=cached_mode:
		cached_cell=game.selected
		cached_mode=game.mode
		last_draw_tick=tick
		queue_redraw()

func _draw() -> void:
	if not is_instance_valid(game) or not is_instance_valid(game.world) or not is_instance_valid(game.camera) or game.paused_sim: return
	var cell:Vector2i=game.selected
	if not game.world.is_cell_visible(cell): return
	var built:Dictionary=game.combat.structures.by_cell.get(cell,{})
	var form:String=built.get("form","form.basic")
	var item_id:String=game.hud.panels.targeting_id() if is_instance_valid(game.hud.panels) else ""
	var item:Dictionary=game.run.items.get(item_id,{})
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

func draw_band(muzzle:Vector3,radius:float) -> void:
	for i in 60:
		var start:=TAU*float(i)/60.0
		var end:=start+TAU/90.0
		var a:=muzzle+Vector3(cos(start)*radius,0,sin(start)*radius)
		var b:=muzzle+Vector3(cos(end)*radius,0,sin(end)*radius)
		draw_line(game.camera.unproject_position(a),game.camera.unproject_position(b),Color("#96dcd9b8"),1.6,true)
	var center:Vector2=game.camera.unproject_position(muzzle)
	draw_circle(center,3,Color("#bcf4e9"))
