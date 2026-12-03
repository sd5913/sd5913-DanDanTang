extends Control

const OfficeText := preload("res://scripts/ui/office_text.gd")

const ExpeditionTheme := preload("res://scripts/ui/expedition_theme.gd")

var host:Node
var explorer:=Vector2(.58,.64)
var stations:=[
	{"position":Vector2(.20,.60),"label":"仓库","action":"warehouse","icon":"backpack"},
	{"position":Vector2(.39,.60),"label":"整修","action":"maintenance","icon":"repair"},
	{"position":Vector2(.58,.60),"label":"研究","action":"shelter_research","icon":"research"},
	{"position":Vector2(.77,.60),"label":"出击","action":"deploy","icon":"map"}]
var closest:=-1

func setup(game:Node) -> void:
	host=game
	mouse_filter=Control.MOUSE_FILTER_STOP

func _process(delta:float) -> void:
	if not is_visible_in_tree() or not host or not is_instance_valid(host.hud.panels) or host.hud.panels.visible: return
	if get_viewport().gui_get_focus_owner() is LineEdit or host.hud.blocks_world_shortcuts(): return
	var motion := Input.get_vector(&"move_left", &"move_right", &"move_up", &"move_down")
	if not motion.is_zero_approx():
		explorer=(explorer+motion.normalized()*Vector2(.34,.21)*delta).clamp(Vector2(.13,.56),Vector2(.86,.70))
		queue_redraw()
	var nearest:=-1
	for i in stations.size():
		if (explorer-Vector2(stations[i].position)).length()<.115: nearest=i
	if nearest!=closest:
		closest=nearest
		queue_redraw()

func activate(index:int) -> void:
	if index<0: return
	if stations[index].action=="deploy":
		host.perform("deploy",{"seed":host.hud.seed_edit.text})
	else:
		host.hud.open_panel(stations[index].action)

func _gui_input(event:InputEvent) -> void:
	if not is_visible_in_tree() or host.hud.panels.visible or host.hud.blocks_world_shortcuts(): return
	if event is InputEventMouseButton and event.pressed and event.button_index==MOUSE_BUTTON_LEFT:
		for i in stations.size():
			if get_local_mouse_position().distance_to(Vector2(stations[i].position)*size)<size.x*.08:
				activate(i)
				accept_event()
				break

func _unhandled_key_input(event:InputEvent) -> void:
	if not is_visible_in_tree() or host.hud.panels.visible or host.hud.blocks_world_shortcuts(): return
	if event.is_action_pressed(&"interact") and closest>=0:
		activate(closest)
		get_viewport().set_input_as_handled()

# Cross-section cutaway for the expedition preparation screen.
func _draw() -> void:
	var w := size.x
	var h := size.y
	draw_rect(Rect2(Vector2.ZERO,size),Color("#12252d"))
	var horizon := PackedVector2Array()
	for i in 31:
		var x := float(i)/30.0
		var z := (0.32+0.07*sin(x*7.2)+0.047*cos(x*21.0)+0.03*sin(x*38.0))*h
		horizon.append(Vector2(x*w,z))
	var colors := [Color("#4c746e"),Color("#45635f"),Color("#56655a"),Color("#796e55"),Color("#8e714f"),Color("#665046"),Color("#473d3d")]
	for i in colors.size():
		var polygon := PackedVector2Array()
		for p in horizon:
			polygon.append(p)
		var lower := PackedVector2Array()
		for j in horizon.size():
			var top := horizon[j]
			lower.append(Vector2(top.x,top.y+h*(0.09+0.016*sin(j*0.6+i*0.9))))
		for j in range(lower.size()-1,-1,-1):
			polygon.append(lower[j])
		draw_colored_polygon(polygon,colors[i])
		draw_polyline(horizon,colors[i].lightened(0.20),1.5,true)
		horizon=lower
	var path := PackedVector2Array([Vector2(.17,.41)*size,Vector2(.23,.46)*size,Vector2(.23,.62)*size,Vector2(.44,.62)*size,Vector2(.53,.7)*size,Vector2(.73,.7)*size,Vector2(.83,.76)*size])
	draw_polyline(path,Color("#172629"),10,true)
	draw_polyline(path,Color("#d3b377"),2,true)
	for i in [0,3,6]:
		draw_circle(path[i],5,Color("#f5d69b"))
	var room:=Rect2(Vector2(.095,.49)*size,Vector2(.80,.24)*size)
	draw_rect(room,Color("#202e32"))
	draw_rect(room,Color("#82918a"),false,3)
	for ix in range(5):
		var start:=Vector2(room.position.x+(ix+.25)*room.size.x/5.0,room.position.y)
		draw_line(start,start+Vector2(23,20),Color("#54696b"),5)
	draw_line(Vector2(room.position.x,room.end.y-17),room.end-Vector2(0,17),Color("#4c7773"),3)
	var face:=get_theme_default_font()
	var point_size := roundi(20.0 * float(host.hud.ui_scale))
	for i in stations.size():
		var at:Vector2=Vector2(stations[i].position)*size
		var tint:=Color("#f3c372") if closest==i else Color("#8dd1b8")
		draw_rect(Rect2(at-Vector2(27,19),Vector2(54,38)),Color("#42585c"))
		draw_rect(Rect2(at-Vector2(19,14),Vector2(38,26)),Color(tint, .2))
		var icon := ExpeditionTheme.icon(stations[i].icon)
		if icon:
			draw_texture_rect(icon, Rect2(at - Vector2(13, 14), Vector2(26, 26)), false, tint)
		var label := OfficeText.line(stations[i].label)
		if stations[i].action == "shelter_research" and OfficeText.locale() == OfficeText.ENGLISH:
			label = String(TranslationServer.translate(stations[i].label, &"relief_sign"))
		draw_string(face, at - Vector2(95, 36), label, HORIZONTAL_ALIGNMENT_CENTER, 190, point_size, tint)
	var character:=explorer*size
	draw_circle(character+Vector2(2,3),10,Color("#293639"))
	draw_rect(Rect2(character-Vector2(7,12),Vector2(14,18)),Color("#69a7a6"))
	draw_circle(character-Vector2(0,16),9,Color("#edb85d"))
	var interact: String = host.action_caption(&"interact")
	var move: String = "%s%s%s%s" % [host.action_caption(&"move_up"), host.action_caption(&"move_left"),
		host.action_caption(&"move_down"), host.action_caption(&"move_right")]
	var tip := OfficeText.line("%s 移动  ·  %s 使用终端") % [move, interact] if closest < 0 else "%s  %s" % [interact, OfficeText.line(stations[closest].label)]
	draw_string(face, Vector2(room.position.x, room.end.y + 40), tip, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size, ExpeditionTheme.TEXT)
