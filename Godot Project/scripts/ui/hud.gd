extends CanvasLayer

const Atlas=preload("res://scripts/ui/atlas.gd")
const Relief=preload("res://scripts/ui/relief.gd")
const TowerRange=preload("res://scripts/ui/tower_range.gd")
const TowerInspection=preload("res://scripts/ui/tower_inspection.gd")
const INK=Color("#e6efe6")
const DIM=Color("#a4bfbc")
const AMBER=Color("#f1ba63")
const TEAL=Color("#82d6bc")
var host:Node
var root:Control
var home:Control
var field:Control
var pause_box:Control
var home_box:VBoxContainer
var seed_edit:LineEdit
var home_status:Label
var hud_stats:Label
var objective:Label
var contextual:Label
var inspection_box:PanelContainer
var inspection:TowerInspection
var feedback:Label
var alert_line:Label
var map:Control
var panels
var notice_left:=0.0
var refresh_clock:=0.0
var confirm_box:ConfirmationDialog
var legacy_row:HBoxContainer
var retry_button:Button
var prepare_button:Button
var report_button:Button
var report_box:PanelContainer
var report_text:Label
var abort_button:Button
var settings_box:PanelContainer
var toggles:Dictionary={}
var labels:Array[Label]=[]
var danger:ColorRect
var commit_overlay:ColorRect
var commit_label:Label

func style(bg:Color,border:Color=Color.TRANSPARENT) -> StyleBoxFlat:
	var box:=StyleBoxFlat.new()
	box.bg_color=bg
	box.border_color=border
	box.set_border_width_all(1)
	box.set_corner_radius_all(5)
	box.content_margin_left=16
	box.content_margin_right=16
	box.content_margin_top=10
	box.content_margin_bottom=10
	return box

func label(parent:Control,words:String,font_size:int,tint:=INK) -> Label:
	var l:=Label.new()
	l.text=words
	l.add_theme_font_size_override("font_size",font_size)
	l.add_theme_color_override("font_color",tint)
	l.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	l.set_meta("standard_size",font_size)
	labels.append(l)
	return l

func button(parent:Control,words:String,action:Callable,strong:=false) -> Button:
	var b:=Button.new()
	b.text=words
	b.add_theme_font_size_override("font_size",22)
	b.add_theme_stylebox_override("normal",style(Color("#b5debc") if strong else Color("#263c42"),Color("#547071")))
	b.add_theme_stylebox_override("hover",style(Color("#385b5b"),TEAL))
	b.add_theme_stylebox_override("pressed",style(Color("#456a65"),AMBER))
	b.add_theme_color_override("font_color",Color("#102b28") if strong else INK)
	b.custom_minimum_size.y=55
	b.focus_mode=Control.FOCUS_NONE
	parent.add_child(b)
	b.pressed.connect(action)
	return b

func group(parent:Control,vertical:bool,spacing:int) -> BoxContainer:
	var box:BoxContainer=VBoxContainer.new() if vertical else HBoxContainer.new()
	box.add_theme_constant_override("separation",spacing)
	box.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(box)
	return box

func area(parent:Control,bg:Color,anchors:Vector4,offsets:Vector4) -> PanelContainer:
	var panel:=PanelContainer.new()
	panel.add_theme_stylebox_override("panel",style(bg,Color("#385257")))
	parent.add_child(panel)
	panel.anchor_left=anchors.x
	panel.anchor_top=anchors.y
	panel.anchor_right=anchors.z
	panel.anchor_bottom=anchors.w
	panel.offset_left=offsets.x
	panel.offset_top=offsets.y
	panel.offset_right=offsets.z
	panel.offset_bottom=offsets.w
	return panel

func fill(parent:Node) -> Control:
	var control:=Control.new()
	parent.add_child(control)
	control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	control.mouse_filter=Control.MOUSE_FILTER_IGNORE
	return control

func setup(h:Node,panel_script:Script) -> void:
	host=h
	root=fill(self)
	var typeface:=SystemFont.new()
	typeface.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Segoe UI"])
	var theme:=Theme.new()
	theme.default_font=typeface
	theme.default_font_size=21
	root.theme=theme
	home=fill(root)
	var back:=ColorRect.new()
	back.color=Color("#0c1a21")
	home.add_child(back)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var art=Relief.new()
	home.add_child(art)
	art.setup(host)
	art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	art.anchor_left=0.49
	var banner:=area(home,Color("#10222af9"),Vector4(.065,.16,.50,.85),Vector4.ZERO)
	home_box=group(banner,true,15)
	home_box.alignment=BoxContainer.ALIGNMENT_CENTER
	label(home_box,"掘进式生存塔防",27,TEAL)
	label(home_box,"深层远征",78)
	home_status=label(home_box,"",24,DIM)
	home_status.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	var seed_row:=group(home_box,false,14)
	label(seed_row,"地形种子",20,DIM)
	seed_edit=LineEdit.new()
	seed_edit.placeholder_text="随机"
	seed_edit.custom_minimum_size=Vector2(190,44)
	seed_row.add_child(seed_edit)
	button(home_box,"出击   →",func():host.perform("deploy",{"seed":seed_edit.text}),true)
	var services:=group(home_box,false,10)
	for pair in [["仓库","warehouse"],["收藏","collection"],["档案","archive"]]:
		button(services,pair[0],open_panel.bind(pair[1]))
	var options:=group(home_box,false,10)
	report_button=button(options,"远征复盘",func():report_text.text=host.run.get("debrief",""); report_box.show())
	button(options,"继续存档",func():host.perform("resume",{}))
	button(options,"结束远征",ask_abandon)
	button(options,"设置",show_settings)
	retry_button=button(home_box,"同种子再出击",func():host.perform("deploy",{"seed":str(host.run.get("seed",0))}))
	prepare_button=button(home_box,"整备新远征",func():host.perform("prepare_next",{"seed":seed_edit.text}))
	legacy_row=HBoxContainer.new()
	home_box.add_child(legacy_row)
	field=fill(root)
	var range_preview:=TowerRange.new()
	range_preview.game=host
	range_preview.mouse_filter=Control.MOUSE_FILTER_IGNORE
	field.add_child(range_preview)
	range_preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	danger=ColorRect.new()
	field.add_child(danger)
	danger.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	danger.mouse_filter=Control.MOUSE_FILTER_IGNORE
	danger.color=Color(.62,.09,.04,0.0)
	var left:=area(field,Color("#11232bea"),Vector4(0,0,0,0),Vector4(25,22,600,120))
	var column:=group(left,true,2)
	hud_stats=label(column,"",24)
	objective=label(column,"",19,TEAL)
	var mini:=area(field,Color("#11232bdc"),Vector4(1,0,1,0),Vector4(-215,22,-24,303))
	map=Atlas.new()
	map.host=host
	map.texture_filter=CanvasItem.TEXTURE_FILTER_NEAREST
	map.custom_minimum_size=Vector2(120,235)
	mini.add_child(map)
	inspection_box=area(field,Color("#10222bf4"),Vector4(1,1,1,1),Vector4(-452,-440,-24,-145))
	inspection_box.mouse_filter=Control.MOUSE_FILTER_IGNORE
	inspection=TowerInspection.new()
	inspection_box.add_child(inspection)
	inspection.setup(self)
	inspection_box.hide()
	var bottom:=area(field,Color("#10222bef"),Vector4(0,1,1,1),Vector4(24,-120,-24,-20))
	var tools_col:=group(bottom,true,4)
	contextual=label(tools_col,"",18,DIM)
	var bar:=group(tools_col,false,7)
	for info in [["射击","fire"],["塔  5","build_tower"],["墙  5","build_wall"],["基地  20","build_base"],["回收","recover"]]:
		button(bar,info[0],host.select_mode.bind(info[1]))
	for info in [["背包 B","backpack"],["研究","research"],["制造","workshop"]]:
		button(bar,info[0],open_panel.bind(info[1]))
	button(bar,"交互 E",func():host.perform("interact",{}))
	button(bar,"电台",func():host.perform("radio",{}))
	button(bar,"信号",func():host.perform("signal",{}))
	abort_button=button(bar,"中止航班",func():host.perform("abort_flight",{}))
	button(bar,"暂停",func():host.perform("pause",{}))
	alert_line=label(field,"",23,Color("#ffb28d"))
	alert_line.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	alert_line.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	alert_line.offset_left=-470
	alert_line.offset_right=470
	alert_line.offset_top=93
	alert_line.offset_bottom=141
	feedback=label(root,"",23,AMBER)
	feedback.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	feedback.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	feedback.offset_left=-470
	feedback.offset_right=470
	feedback.offset_top=150
	feedback.offset_bottom=200
	panels=panel_script.new()
	root.add_child(panels)
	panels.setup(host)
	panels.hide()
	pause_box=area(root,Color("#102229fa"),Vector4(.35,.20,.65,.80),Vector4.ZERO)
	var actions:=group(pause_box,true,15)
	actions.alignment=BoxContainer.ALIGNMENT_CENTER
	label(actions,"远征暂停",40)
	button(actions,"继续",func():host.perform("pause",{}),true)
	button(actions,"保存并返回准备页",func():host.perform("save_exit",{}))
	button(actions,"显示与引导",show_settings)
	button(actions,"放弃本次远征",ask_abandon)
	pause_box.hide()
	confirm_box=ConfirmationDialog.new()
	root.add_child(confirm_box)
	confirm_box.dialog_text="结束本次远征？未带回的物品与本次研究将丢失。"
	confirm_box.confirmed.connect(func():host.perform("abandon",{}))
	settings_box=area(root,Color("#13282ffb"),Vector4(.33,.20,.67,.80),Vector4.ZERO)
	var settings:=group(settings_box,true,13)
	settings.alignment=BoxContainer.ALIGNMENT_CENTER
	label(settings,"显示与引导",35,TEAL)
	for option in [["low_flash","减少闪烁"],["low_shake","减少屏幕震动"],["sparse_text","简化战斗提示"],["large_text","放大状态文字"],["skip_guide","跳过新手引导"]]:
		var check:=CheckButton.new()
		check.text=option[1]
		settings.add_child(check)
		toggles[option[0]]=check
		check.toggled.connect(change_option.bind(option[0]))
	button(settings,"返回",func():settings_box.hide())
	settings_box.hide()
	report_box=area(root,Color("#13282ffc"),Vector4(.25,.16,.75,.83),Vector4.ZERO)
	var report:=group(report_box,true,18)
	report.alignment=BoxContainer.ALIGNMENT_CENTER
	label(report,"远征复盘",38,TEAL)
	report_text=label(report,"",25)
	report_text.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	button(report,"返回",func():report_box.hide())
	report_box.hide()
	commit_overlay=ColorRect.new()
	commit_overlay.color=Color("#0c1a21a8")
	root.add_child(commit_overlay)
	commit_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	commit_overlay.mouse_filter=Control.MOUSE_FILTER_STOP
	var commit_panel:=area(commit_overlay,Color("#13282ffc"),Vector4(.5,.5,.5,.5),Vector4(-220,-42,220,42))
	commit_label=label(commit_panel,"",26,INK)
	commit_label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	commit_label.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
	commit_overlay.hide()
	apply_options()

func change_option(enabled:bool,key:String) -> void:
	host.perform("option",{"key":key,"value":enabled})

func hit_flash() -> void:
	if not host.profile.get("options",{}).get("low_flash",false): danger.color.a=.12

func apply_options() -> void:
	var prefs:Dictionary=host.profile.get("options",{})
	for key in toggles: toggles[key].set_pressed_no_signal(prefs.get(key,false))
	for item in labels:
		var base:int=item.get_meta("standard_size")
		item.add_theme_font_size_override("font_size",base+4 if prefs.get("large_text",false) and base<=27 else base)

func show_settings() -> void:
	apply_options()
	settings_box.show()

func ask_abandon() -> void:
	confirm_box.popup_centered()

func open_panel(id:String) -> void:
	if host.paused_sim:
		return
	host.firing=false
	panels.show()
	panels.show_panel(id)

func dismiss() -> bool:
	if report_box.visible:
		report_box.hide()
		return true
	if settings_box.visible:
		settings_box.hide()
		return true
	if panels.visible:
		panels.hide()
		return true
	return false

func notify(message:String) -> void:
	feedback.text=message
	notice_left=4.0

func clear_notice() -> void:
	feedback.text=""
	notice_left=0.0

func show_commit_progress(target:String) -> void:
	home.hide()
	field.hide()
	pause_box.hide()
	panels.hide()
	settings_box.hide()
	report_box.hide()
	clear_notice()
	match target:
		"EXTRACT_COMMIT_PENDING": commit_label.text="正在归档撤离物资…"
		"TRANSIT_COMMIT_PENDING": commit_label.text="正在保存北站进度…"
		"ARRIVAL": commit_label.text="正在进入下一片矿区…"
		_: commit_label.text="正在保存远征结算…"
	commit_overlay.show()

func sync() -> void:
	if host.transition_active:
		show_commit_progress(host.pending)
		return
	commit_overlay.hide()
	var in_field:bool=host.phase=="FIELD"
	home.visible=not in_field
	field.visible=in_field
	pause_box.visible=host.paused_sim and in_field
	if not in_field:
		home_status.text=host.shelter_text()
		retry_button.visible=host.phase=="RESULT" and host.run.has("seed")
		report_button.visible=not host.run.get("debrief","").is_empty()
		prepare_button.visible=host.phase=="RESULT" or (host.phase=="SHELTER" and host.run.is_empty() and host.profile.get("warehouse",{}).size()>0)
		for child in legacy_row.get_children():
			legacy_row.remove_child(child)
			child.queue_free()
		if host.phase=="RESULT":
			for key in host.profile.get("pending_legacy_choices",[]):
				button(legacy_row,"传承 "+str(host.Content.STAT_NAMES.get(key,key)),func():host.perform("legacy_select",{"stat":key}))
	apply_options()
	if not in_field or host.paused_sim:
		panels.hide()
	refresh()

func refresh() -> void:
	if not field.visible or host.run.is_empty():
		return
	var started:int=Time.get_ticks_usec() if host.capture else 0
	var r:Dictionary=host.run
	abort_button.visible=host.events.s.get("flight","") in ["DEFENDING","BOARDING_WINDOW"]
	var slot:String=str(r.get("weapon_slot",1))
	var equipped:Dictionary=r.get("items",{}).get(r.get("equipped",{}).get(slot,""),{})
	var state:Dictionary=equipped.get("state",{})
	var reserve:int=int(state.get("reserve",-1))
	var ammo:String="%d/%s" % [int(state.get("ammo",0)),"∞" if reserve==-1 else str(reserve)]
	if int(state.get("reload_until",0))>int(r.tick): ammo="装填中"
	hud_stats.text="第 %d 阶   生命 %s/%s   金币 %d   %s %s" % [int(r.tier),str(r.hp),str(r.max_hp),int(r.gold),host.Content.label(equipped.get("content_id","weapon.pistol")),ammo]
	objective.text=host.objective_text()
	var selected_structure:Dictionary={}
	if is_instance_valid(host.world) and host.world.is_cell_visible(host.selected):
		selected_structure=host.combat.building_summary(host.selected)
	contextual.text=host.context_text(selected_structure)
	inspection_box.visible=selected_structure.has("stats") and not panels.visible and not host.paused_sim
	if inspection_box.visible: inspection.show_tower(selected_structure)
	map.pull()
	if panels.visible:
		panels.refresh()
	if started: host.capture.last_hud+=Time.get_ticks_usec()-started

func _process(delta:float) -> void:
	if not host:
		return
	if danger.color.a>0: danger.color.a=maxf(0,danger.color.a-delta*.9)
	notice_left-=delta
	if notice_left<=0:
		feedback.text=""
	refresh_clock+=delta
	if refresh_clock>=0.15:
		refresh_clock=0
		refresh()
