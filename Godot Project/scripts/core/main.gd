extends Node3D

const WorldScript = preload("res://scripts/world/world.gd")
const CombatScript = preload("res://scripts/combat/combat.gd")
const GrowthScript = preload("res://scripts/progression/progression.gd")
const StoreScript = preload("res://scripts/persistence/store.gd")
const PanelScript = preload("res://scripts/ui/panels/panels.gd")
const Interface = preload("res://scripts/ui/hud.gd")
const Art = preload("res://scripts/core/art.gd")
const EventScript = preload("res://scripts/core/evacuation.gd")
const FrameCapture = preload("res://scripts/core/frame_capture.gd")
const Content = preload("res://scripts/progression/progression_content.gd")
const FieldFeedback = preload("res://scripts/core/field_feedback.gd")
const Observer = preload("res://scripts/core/observation.gd")

var world
var combat
var growth = GrowthScript.new()
var storage = StoreScript.new()
var events = EventScript.new()
var hud = Interface.new()
var profile:Dictionary = {}
var run:Dictionary = {}
var phase := "SHELTER"
var paused_sim := false
var firing := false
var mode := "fire"
var camera:Camera3D
var actor:Node3D
var cursor:MeshInstance3D
var landing_ring:MeshInstance3D
var helicopter:Node3D
var session:Node3D
var aim := Vector3.ZERO
var selected := Vector2i(-1,-1)
var last_seen_cell := Vector2i(-1,-1)
var reload_pressed := false
var suppress_held := false
var writable := false
var field_save_active := false
var closing_after_save := false
var resume_data:Dictionary = {}
var summary := ""
var pending := ""
enum CommitStage { IDLE, SNAPSHOT, CHECKPOINT, OUTCOME }
var commit_stage := CommitStage.IDLE
var close_after_transition := false
var arrival_frame := -1
var retiring_nodes: Array[Node] = []
var transition_active: bool:
	get: return commit_stage != CommitStage.IDLE
var rng := RandomNumberGenerator.new()
var marker_meshes:Dictionary = {}
var offsets := Vector3(0,14,10)
var capture
var field_feedback
var previous_gold := 0
var previous_hp := 0.0
var guide_queue:Array[String] = []
var lookout_source:=Vector2i(-1,-1)
var alert_until := -1
var alert_priority := 0
var tones:Dictionary={}
var qa_profile := false
var warming_frames := 0
var aim_on_camp := false
var aim_tick := -1
var aim_mouse := Vector2.INF
var aim_camera := Vector3.INF
var aim_mode := ""
var aim_panel := false

func uid(prefix:String) -> String:
	return prefix + "." + Crypto.new().generate_random_bytes(12).hex_encode()

func point(arr:Array) -> Vector3:
	return Vector3(float(arr[0]),float(arr[1]),float(arr[2]))

func coords(v:Vector3) -> Array:
	return [v.x,v.y,v.z]

func _ready() -> void:
	get_tree().auto_accept_quit=false
	var env:=Environment.new()
	env.background_mode=Environment.BG_COLOR
	env.background_color=Color("#162831")
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color=Color("#dae8de")
	env.ambient_light_energy=0.95
	var sky:=WorldEnvironment.new()
	sky.environment=env
	add_child(sky)
	var sun:=DirectionalLight3D.new()
	sun.rotation_degrees=Vector3(-54,-38,0)
	sun.light_color=Color("#ffdfab")
	sun.light_energy=1.15
	add_child(sun)
	tones=FieldFeedback.sound_bank()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--test-profile="):
			var tag:String=arg.trim_prefix("--test-profile=")
			if tag.is_valid_identifier() and tag.length()<=72:
				storage=StoreScript.new("user://qa/"+tag)
				qa_profile=true
			else:
				push_error("Invalid test profile name")
				get_tree().quit(2)
				return
	var lock:Dictionary=storage.open_profile()
	writable=lock.get("ok",false) and lock.get("writable",true)
	if not writable:
		summary=lock.get("message","此档案正在另一个窗口使用。")
	else:
		var read:Dictionary=storage.load_state()
		if read.get("ok",false):
			resume_data=read.data
			profile=resume_data.get("profile",{})
			run=resume_data.get("run",{})
			if resume_data.get("phase","") in ["SHELTER","RESULT"]:
				phase=resume_data.phase
				summary=run.get("summary","")
		elif read.get("code","")!="missing":
			writable=false
			summary=read.get("message","无法打开档案。")
	if profile.is_empty():
		profile={"profile_id":lock.get("profile_id","local")}
	growth.setup_profile(profile)
	add_child(hud)
	hud.setup(self,PanelScript)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--frame-capture="):
			capture=FrameCapture.new()
			add_child(capture)
			capture.setup(self,arg.trim_prefix("--frame-capture="))
		if arg.begins_with("--observation=") and qa_profile:
			var viewer:=Observer.new()
			add_child(viewer)
			viewer.setup(self,arg.trim_prefix("--observation="))
	hud.sync()

func _exit_tree() -> void:
	storage.close_profile()

func _notification(what:int) -> void:
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT and phase=="FIELD":
		paused_sim=true
		clear_input()
		if is_instance_valid(hud) and hud.is_node_ready(): hud.sync()
	elif what==NOTIFICATION_WM_CLOSE_REQUEST:
		if closing_after_save: return
		if transition_active:
			close_after_transition=true
			return
		if not pending.is_empty():
			close_after_transition=true
			transition(pending)
			return
		if phase=="FIELD" and writable:
			paused_sim=true
			clear_input()
			hud.sync()
			closing_after_save=request_field_save()
			return
		get_tree().quit()

func clear_input() -> void:
	firing=false
	reload_pressed=false
	suppress_held=true

func shelter_text() -> String:
	if not summary.is_empty(): return summary
	if not resume_data.is_empty() and resume_data.get("phase","") not in ["SHELTER","RESULT"]:
		return "发现前线存档。继续后将从上次保存的位置行动。"
	if run.get("expedition_id","")!="" and phase!="RESULT":
		return "已返回安全屋。整理补给后可继续第 %d 阶。" % int(run.get("tier",1))
	return "从南部矿区出发。开采土层，构筑防线，寻找撤离航线。"

func fresh_run(seed_value:int) -> void:
	run={"expedition_id":uid("expedition"),"seed":seed_value,"tier":1,"map_serial":0,
		"tick":0,"hp":12.0,"max_hp":12.0,"gold":0,"weapon":"weapon.pistol",
		"player":[0,0,0],"aim":[0,0,0],"hit_tick":-1,"phase":"SHELTER"}
	growth.setup(run,profile)
	growth.apply_legacy(run,profile)

func discard_scene(retire_gradually:bool=false) -> void:
	if is_instance_valid(session):
		if retire_gradually:
			session.process_mode=Node.PROCESS_MODE_DISABLED
			session.hide()
			retiring_nodes.append(session)
		else:
			remove_child(session)
			session.queue_free()
	session=null
	world=null
	combat=null
	actor=null
	camera=null
	cursor=null
	landing_ring=null
	helicopter=null
	marker_meshes.clear()
	lookout_source=Vector2i(-1,-1)
	field_feedback=null
	guide_queue.clear()
	warming_frames=0
	aim_on_camp=false
	aim_tick=-1
	last_seen_cell=Vector2i(-1,-1)

func release_retired_nodes(finish:bool=false) -> void:
	var deadline:=Time.get_ticks_usec()+650
	while not retiring_nodes.is_empty():
		var node:Node=retiring_nodes.back()
		if not is_instance_valid(node):
			retiring_nodes.pop_back()
		elif node.get_child_count()>0:
			retiring_nodes.append(node.get_child(-1))
		else:
			retiring_nodes.pop_back()
			node.free()
		if not finish and Time.get_ticks_usec()>=deadline: break

func enter_field(saved:Dictionary={}) -> bool:
	if capture: capture.mark("enter map begin")
	arrival_frame=-1
	release_retired_nodes(true)
	discard_scene()
	if saved.is_empty():
		run.map_serial=int(run.get("map_serial",0))+1
		run.map_instance_id=str(run.expedition_id)+"/"+str(run.map_serial)
		run.map_seed=int(run.seed) if int(run.map_serial)==1 else (int(run.seed)*1664525+int(run.map_serial)*1013904223) & 0xffffffff
		run.camp_destroyed=false
		run.consumed_sites={}
		run.hit_tick=-1
		run.erase("combat_alert")
		run.erase("combat_status")
		run.erase("last_damage_source")
	alert_until=-1
	alert_priority=0
	hud.alert_line.text=""
	phase="FIELD"
	run.phase=phase
	paused_sim=false
	mode="fire"
	summary=""
	clear_input()
	session=Node3D.new()
	add_child(session)
	world=WorldScript.new()
	session.add_child(world)
	if saved.is_empty():
		world.setup(int(run.map_seed),int(run.tier))
		run.player=coords(world.spawn_position())
	elif not world.restore(saved.world):
		discard_scene()
		phase="SHELTER"
		summary="地图存档与当前生成器不兼容。请从档案页检查备份。"
		hud.sync()
		return false
	events.reset(run.map_instance_id)
	if not saved.is_empty(): events.s=saved.events.duplicate(true)
	rng.seed=int(run.map_seed)^0x12ed57
	if events.s.has("landing_rng"): rng.state=int(events.s.landing_rng)
	combat=CombatScript.new()
	session.add_child(combat)
	combat.setup(world,run)
	combat.profile_timing=capture!=null
	sync_combat_options()
	if not saved.is_empty() and not combat.restore(saved.combat):
		discard_scene()
		phase="SHELTER"
		summary="无法恢复这份战场记录。档案原件仍可从档案页导出。"
		hud.sync()
		return false
	for key in run.get("consumed_sites",{}): world.set_poi_consumed(key,true)
	actor=Art.explorer()
	session.add_child(actor)
	actor.position=point(run.player)
	previous_gold=int(run.gold)
	previous_hp=float(run.hp)
	field_feedback=FieldFeedback.new()
	session.add_child(field_feedback)
	field_feedback.setup(self)
	if combat.has_signal("shot_fired"): combat.shot_fired.connect(field_feedback.shot)
	camera=Camera3D.new()
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect=Camera3D.KEEP_WIDTH
	camera.size=10.8
	camera.near=0.05
	camera.far=150
	session.add_child(camera)
	camera.current=true
	camera.position=actor.position+offsets
	camera.look_at(actor.position,Vector3.UP)
	cursor=Art.marker(Color("#e9bf78"),0.75)
	session.add_child(cursor)
	landing_ring=Art.marker(Color("#f9ce56"),2.6)
	session.add_child(landing_ring)
	helicopter=Node3D.new()
	session.add_child(helicopter)
	Art.box(helicopter,Vector3(.8,.48,1.6),Vector3(0,1.3,0),Art.material(Color("#e8b05b")))
	Art.box(helicopter,Vector3(2.8,.065,.12),Vector3(0,1.7,0),Art.material(Color("#323933")))
	Art.box(helicopter,Vector3(.15,.18,1.45),Vector3(0,1.36,1.1),Art.material(Color("#597c75")))
	world.tick_visibility(actor.position,vision_radius(),run.tick)
	if capture: world.profile_presentation(capture)
	world.reserve_navigation_fields(ceili(float(combat.forces.units.size()) / 12.0))
	combat.structures.prepare_target_footprints(run)
	if DisplayServer.get_name()!="headless":
		combat.visuals.prepare_effects()
		warming_frames=2
		hud.notify("正在准备矿区…")
	hud.map.reset()
	hud.sync()
	guide("start","WASD 移动 · 瞄准身边的松土，按住左键打碎它")
	if capture: capture.mark("map built")
	return true

func vision_radius() -> float:
	return 3.5+int(run.get("stats",{}).get("vision",0))

func state_dict(raw_combat:bool=false) -> Dictionary:
	if not is_instance_valid(world) and phase=="SHELTER" and resume_data.get("phase","")=="FIELD":
		return resume_data
	var battle:Dictionary={}
	if is_instance_valid(combat):
		battle=combat.snapshot_data() if raw_combat else combat.snapshot()
	return {"profile":profile,"run":run,"phase":phase,"events":events.s if is_instance_valid(world) else {},
		"world":world.snapshot() if is_instance_valid(world) else {},
		"combat":battle}

func request_field_save() -> bool:
	if not writable or phase!="FIELD": return false
	if capture: capture.mark("field save snapshot begin")
	var snapshot:Dictionary=state_dict(true).duplicate(true)
	var queued:Dictionary=storage.enqueue_field(snapshot)
	field_save_active=storage.field_write_pending()
	if capture: capture.mark("field save snapshot end")
	hud.notify("正在保存前线检查点…" if queued.ok else str(queued.message))
	return queued.ok

func finish_field_save() -> void:
	var completed:Dictionary=storage.poll_field_write()
	field_save_active=storage.field_write_pending()
	if completed.is_empty(): return
	if capture: capture.mark("field save completed" if completed.ok else "field save failed")
	if completed.ok:
		resume_data=completed.data
	if field_save_active: return
	if not completed.ok:
		closing_after_save=false
		hud.notify(str(completed.message))
	elif closing_after_save:
		get_tree().quit()
	else:
		hud.notify("前线检查点已保存")

func save_now() -> bool:
	if not writable: return false
	if capture: capture.mark("save begin")
	var data:=state_dict()
	var result:Dictionary=storage.save_state(data)
	if capture: capture.mark("save end")
	if not result.get("ok",false):
		hud.notify(result.get("message","保存失败，请重试。"))
		return false
	resume_data=data.duplicate(true)
	return true

func resume_saved() -> void:
	var read:Dictionary=storage.load_state()
	if not read.get("ok",false):
		hud.notify(read.get("message","暂无可继续的档案"))
		return
	var data:Dictionary=read.data
	profile=data.profile
	run=data.run
	if data.phase!="RESULT": growth.setup(run,profile)
	if data.phase in ["FIELD","EXTRACT_COMMIT_PENDING","TRANSIT_COMMIT_PENDING","DEATH_COMMIT_PENDING"]:
		if data.phase=="DEATH_COMMIT_PENDING" and run.get("pending_from","FIELD")=="SHELTER":
			phase=data.phase
			transition(data.phase)
			return
		if not enter_field(data): return
		if data.phase!="FIELD": transition(data.phase)
	elif data.phase=="ARRIVAL":
		enter_field()
	else:
		phase=data.phase
		summary=run.get("summary","")
		hud.sync()
		hud.notify("安全屋档案已就绪")

func transition(target:String) -> void:
	if transition_active: return
	clear_input()
	if run.phase!=target: run.pending_from=phase
	phase=target
	run.phase=target
	pending=target
	commit_stage=CommitStage.SNAPSHOT
	hud.show_commit_progress(target)
	if capture: capture.mark("transition requested")

func fail_transition(message:String) -> void:
	commit_stage=CommitStage.IDLE
	close_after_transition=false
	hud.sync()
	hud.notify(message+" · 可重试或导出恢复档")
	if capture: capture.mark("transition failed")

func finish_transition(wait:bool=false) -> void:
	if commit_stage==CommitStage.SNAPSHOT:
		if capture: capture.mark("commit snapshot begin")
		var snapshot:=state_dict(true).duplicate(true)
		var queued:Dictionary=storage.enqueue_transition(snapshot,is_instance_valid(combat))
		if capture: capture.mark("commit snapshot end")
		if not queued.ok:
			fail_transition(queued.get("message","转场存档未能开始"))
			return
		field_save_active=false
		commit_stage=CommitStage.CHECKPOINT
		if not wait: return
	if commit_stage==CommitStage.CHECKPOINT:
		var saved:Dictionary=storage.poll_transition_write(wait)
		if saved.is_empty(): return
		if not saved.ok:
			fail_transition(saved.get("message","转场存档待重试"))
			return
		resume_data=saved.data
		if capture: capture.mark("checkpoint committed")
		var outcome:=prepare_transition_outcome(pending)
		if not outcome.get("ok",false):
			fail_transition(outcome.get("message","结算未提交"))
			return
		var queued:Dictionary=storage.enqueue_transition(outcome.data)
		if not queued.ok:
			fail_transition(queued.get("message","结算待重试"))
			return
		commit_stage=CommitStage.OUTCOME
		if not wait: return
	if commit_stage!=CommitStage.OUTCOME: return
	var saved:Dictionary=storage.poll_transition_write(wait)
	if saved.is_empty(): return
	if not saved.ok:
		fail_transition(saved.get("message","结算待重试"))
		return
	if capture: capture.mark("outcome committed")
	commit_stage=CommitStage.IDLE
	pending=""
	resume_data=saved.data
	# The two mutable live dictionaries must stay independent of the durable
	# recovery snapshot, including after preparing or abandoning the next run.
	run=resume_data.run.duplicate(true)
	profile=resume_data.profile.duplicate(true)
	phase=resume_data.phase
	if close_after_transition:
		get_tree().quit()
		return
	if phase=="ARRIVAL":
		if wait:
			enter_field()
		else:
			hud.show_commit_progress("ARRIVAL")
			arrival_frame=Engine.get_process_frames()
	else:
		discard_scene(true)
		paused_sim=false
		summary=run.get("summary","")
		hud.clear_notice()
		hud.sync()

func prepare_transition_outcome(target:String) -> Dictionary:
	var new_run:=run.duplicate(true)
	var new_profile:=profile.duplicate(true)
	var next_phase:="SHELTER"
	var outcome:Dictionary={}
	match target:
		"EXTRACT_COMMIT_PENDING":
			outcome=growth.archive(new_run,new_profile,str(run.map_instance_id)+"/extract",combat.structures.by_id)
			if int(run.tier)==3 and run.camp_destroyed: new_profile.completed_tier_three=true
			var receipt:Dictionary=outcome.get("receipt",{})
			var returned:Array=receipt.get("returned",[])
			new_run.summary="安全撤离 · 第 %d 阶 · 种子 %d\n带回 %d 件：%s。遗留 %d 件。%s" % [run.tier,run.seed,returned.size(),"、".join(returned) if not returned.is_empty() else "无",receipt.get("left_count",0),"第三阶远征已完成。" if int(run.tier)==3 and run.camp_destroyed else ""]
		"TRANSIT_COMMIT_PENDING":
			growth.leave_map(new_run,new_profile)
			new_run.tier+=1
			next_phase="ARRIVAL"
		"DEATH_COMMIT_PENDING":
			var lost:int=growth.settlement_preview(new_run,new_profile).carried.size()
			growth.end_expedition(new_run,new_profile,"")
			next_phase="RESULT"
			var causes:Dictionary={"soldier":"步兵","heavy":"重装兵","ranged":"远程兵","medic":"支援兵","boss":"攻城巨兽","demon":"天魔","pioneer":"破土先锋"}
			var cause:String=causes.get(run.get("last_damage_source",""),"敌方单位")
			new_run.summary="远征结束 · 第 %d 阶 · 种子 %d\n%s。随身物资遗失 %d 件，仓库保留 %d 件。" % [run.tier,run.seed,new_run.get("end_reason","遭"+cause+"击倒"),lost,new_profile.warehouse.size()]
	if not outcome.get("ok",true):
		return outcome
	if next_phase in ["SHELTER","RESULT"]:
		new_run.debrief=str(new_run.summary)+"\n\n"+make_debrief(run,outcome.get("receipt",{}))
	new_run.phase=next_phase
	new_run.erase("pending_from")
	var data:Dictionary={"profile":new_profile,"run":new_run,"world":{},"combat":{},"phase":next_phase,"events":{}}
	return {"ok":true,"data":data}

func select_mode(next:String) -> void:
	if phase!="FIELD" or paused_sim: return
	mode=next
	firing=false
	hud.dismiss()
	hud.refresh()

func _input(event:InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and not event.pressed:
		firing=false

func _unhandled_input(event:InputEvent) -> void:
	if phase!="FIELD" or warming_frames>0: return
	if event is InputEventKey and event.pressed and not event.echo:
		if (hud.panels.visible or paused_sim) and event.keycode!=KEY_ESCAPE:
			return
		match event.keycode:
			KEY_ESCAPE:
				if hud.dismiss(): clear_input()
				elif mode!="fire": select_mode("fire")
				else: perform("pause")
			KEY_B,KEY_TAB: hud.open_panel("backpack")
			KEY_F5: request_field_save()
			KEY_E: perform("interact")
			KEY_R: reload_pressed=true
			KEY_1,KEY_2: perform("weapon_slot",{"slot":1 if event.keycode==KEY_1 else 2})
			KEY_T: select_mode("build_tower")
			KEY_Y: select_mode("build_wall")
			KEY_U: select_mode("build_base")
			KEY_G: select_mode("explosive_target")
			KEY_F: perform("signal")
	if paused_sim or hud.panels.visible: return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index==MOUSE_BUTTON_RIGHT: select_mode("fire")
		elif event.button_index==MOUSE_BUTTON_LEFT:
			update_aim()
			if mode=="fire": firing=true
			else: perform(mode,{"cell":selected})
		get_viewport().set_input_as_handled()

func resolve_aim(mouse:Vector2) -> Vector3:
	var origin:=camera.project_ray_origin(mouse)
	var dir:=camera.project_ray_normal(mouse)
	var hit:Vector3=world.pick_surface(origin,dir)
	var closest:=origin.distance_to(hit) if hit.is_finite() else 256.0
	var target:=hit
	if mode in ["fire","explosive_target"] and not hud.panels.visible and not run.get("camp_destroyed",false):
		var camp:Vector3=world.camp_position()
		if world.is_cell_visible(world.cell_at(camp)):
			var size:Vector3=CombatScript.Rules.CAMP_FLAG_SIZE
			var flag:=AABB(camp+CombatScript.Rules.CAMP_FLAG_OFFSET-size*.5,size)
			var contact:Variant=flag.intersects_segment(origin,origin+dir*256.0)
			if contact is Vector3 and origin.distance_to(contact)<=closest:
				closest=origin.distance_to(contact)
				target=camp
	if mode=="fire" and not hud.panels.visible and hit.is_finite() and world.is_cell_visible(world.cell_at(hit)):
		for unit:Dictionary in combat.forces.nearby(hit,2.25):
			if not combat.forces.targetable(unit) or not world.is_cell_visible(unit.cell): continue
			var rule:Dictionary=CombatScript.Rules.ENEMIES[unit.kind]
			var radius:float=rule.radius
			var body:=AABB(unit.position-Vector3(radius,0,radius),Vector3(radius*2.0,rule.height,radius*2.0))
			var impact:Variant=body.intersects_segment(origin,origin+dir*closest)
			if impact is Vector3:
				closest=origin.distance_to(impact)
				target=combat.forces.aim_position(unit)-Vector3.UP*.46
	return target

func update_aim() -> void:
	var mouse:=get_viewport().get_mouse_position()
	if aim_tick==int(run.tick) and aim_mouse==mouse and aim_camera==camera.position and aim_mode==mode and aim_panel==hud.panels.visible:
		return
	aim_tick=run.tick
	aim_mouse=mouse
	aim_camera=camera.position
	aim_mode=mode
	aim_panel=hud.panels.visible
	var hit:=resolve_aim(mouse)
	aim_on_camp=false
	if not hit.is_finite():
		selected=Vector2i(-1,-1)
		return
	aim=hit
	selected=world.cell_at(hit)
	aim_on_camp=mode=="fire" and selected==world.cell_at(world.camp_position()) and not run.get("camp_destroyed",false) and world.is_cell_visible(selected)
	cursor.position=aim+Vector3.UP*.04

func _process(_delta:float) -> void:
	if arrival_frame>=0 and Engine.get_process_frames()>arrival_frame:
		enter_field()
	if not retiring_nodes.is_empty(): release_retired_nodes()
	if transition_active:
		finish_transition()
	elif field_save_active:
		finish_field_save()
	if phase!="FIELD" or not is_instance_valid(actor): return
	var view_started:int=Time.get_ticks_usec() if capture else 0
	if warming_frames>0:
		warming_frames-=1
		if warming_frames==0:
			hud.clear_notice()
			if capture: capture.mark("playable map")
	var pos:=point(run.player)
	actor.position=pos
	camera.position=pos+offsets+field_feedback.camera_offset()
	if not paused_sim:
		update_aim()
		var facing:=Vector3(aim.x-pos.x,0,aim.z-pos.z)
		if facing.length_squared()>0.001: actor.rotation.y=atan2(-facing.x,-facing.z)
	cursor.visible=not paused_sim and not hud.panels.visible and world.is_cell_visible(selected)
	if cursor.visible and mode.begins_with("build_"):
		var kind:=mode.trim_prefix("build_")
		var allowed:bool=combat.structures.check_site(kind,selected,run).ok
		cursor.material_override.albedo_color=Color("#85e1b0") if allowed else Color("#e87562")
	landing_ring.visible=false
	helicopter.visible=false
	if not events.s.landing.is_empty():
		var l:Array=events.s.landing
		var c:=Vector2i(int(l[0]),int(l[1]))
		landing_ring.position=world.center(c)+Vector3.UP*.05
		landing_ring.visible=world.is_cell_visible(c)
		helicopter.position=landing_ring.position
		helicopter.visible=landing_ring.visible and events.s.flight=="BOARDING_WINDOW"
		if helicopter.visible: helicopter.get_child(1).rotation.y=run.tick*0.16
	if hud.notice_left<=0.0 and not guide_queue.is_empty() and not paused_sim:
		hud.notify(guide_queue.pop_front())
	if capture: capture.field_view_us+=Time.get_ticks_usec()-view_started

func _physics_process(_delta:float) -> void:
	if phase!="FIELD" or paused_sim or warming_frames>0: return
	var start_us:int=Time.get_ticks_usec() if capture else 0
	physics_step()
	if capture: capture.last_logic+=Time.get_ticks_usec()-start_us

func physics_step() -> void:
	run.tick=int(run.tick)+1
	var dir:=Vector2(float(Input.is_key_pressed(KEY_D))-float(Input.is_key_pressed(KEY_A)),float(Input.is_key_pressed(KEY_S))-float(Input.is_key_pressed(KEY_W)))
	if suppress_held:
		if dir==Vector2.ZERO and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not Input.is_key_pressed(KEY_E):
			suppress_held=false
		dir=Vector2.ZERO
	var pos:=point(run.player)
	if not dir.is_zero_approx():
		dir=dir.normalized()*(5.0+0.4*int(run.get("stats",{}).get("movement",0)))*.01
		for change in [Vector3(dir.x,0,0),Vector3(0,0,dir.y)]:
			var next:Vector3=pos+change
			if world.can_move(pos,next,combat.Rules.PLAYER_RADIUS) and not combat.blocks_movement(pos,next):
				next.y=world.height_at(next)
				pos=next
		run.player=coords(pos)
	run.aim=coords(aim)
	var nav_start:int=Time.get_ticks_usec() if capture else 0
	world.tick_navigation()
	if world.cell_at(pos)!=last_seen_cell or run.tick%15==0:
		world.tick_visibility(pos,vision_radius(),run.tick)
		last_seen_cell=world.cell_at(pos)
	if capture: capture.last_nav+=Time.get_ticks_usec()-nav_start
	var combat_start:int=Time.get_ticks_usec() if capture else 0
	combat.step(run,{"fire":firing and not suppress_held and mode=="fire" and not hud.panels.visible,"reload":reload_pressed})
	if capture: capture.last_combat+=Time.get_ticks_usec()-combat_start
	if events.s.demon=="LANDING": check_demon_entrance(pos)
	if not run.get("combat_drops",[]).is_empty(): growth.receive_drops(run,profile)
	if run.tick>=alert_until and alert_priority>0:
		hud.alert_line.text=""
		alert_priority=0
	var alert:Dictionary=combat.pop_alert(alert_priority+1 if alert_priority>0 else 0)
	if not alert.is_empty():
		alert_priority=int(alert.priority)
		alert_until=run.tick+200
		hud.alert_line.text=str(alert.text)+"  "+str(alert.direction)+(" ×%d"%int(alert.count) if int(alert.count)>1 else "")
	if int(run.gold)>previous_gold:
		guide("earned","金币已入账。塔耗 5 金，可建在视野内的土台或空地。")
	if float(run.hp)<previous_hp:
		field_feedback.hurt()
		hud.hit_flash()
	if run.tick%10==0: field_feedback.refresh_ground()
	previous_hp=float(run.hp)
	previous_gold=int(run.gold)
	reload_pressed=false
	if run.get("camp_destroyed",false) and events.s.camp_tick==-1:
		events.camp_fell(run.tick)
		guide("station","敌营已毁。前两阶可去北站继续，随身新发现仍有丢失风险；想存入仓库就呼叫直升机。")
	var dist:=landing_distance(pos)
	var held:bool=Input.is_key_pressed(KEY_E) and not suppress_held and not hud.panels.visible
	for effect in events.step(run.tick,dist,run.get("hit_tick",-1)==run.tick,run.hp>0,held):
		if capture: capture.mark("event "+effect)
		match effect:
			"death": transition("DEATH_COMMIT_PENDING")
			"extract": transition("EXTRACT_COMMIT_PENDING")
			"warning":
				var sites:Array=world.demon_spawn_cells(world.cell_at(pos),pos)
				if not sites.is_empty():
					var c:Vector2i=sites[0]
					events.s.warning_cell=[c.x,c.y]
				combat.alert(run,"demon_warning",world.center(sites[0]) if not sites.is_empty() else pos,"天魔正在降临 · 留意外围预警")
			"demon":
				if not events.s.warning_cell.is_empty():
					var c:Array=events.s.warning_cell
					combat.spawn_wave("demon",1,world.center(Vector2i(int(c[0]),int(c[1]))))
				else:
					events.s.demon="WAIT"
					events.s.due=int(run.tick)+100
			"arrived": combat.alert(run,"evacuation_arrived",world.center(Vector2i(events.s.landing[0],events.s.landing[1])),"直升机已抵达 · 在核心按住 E 三秒登机")
			"aborted": combat.alert(run,"evacuation_aborted",pos,"本次航班已中止 · 新信号弹可以重新呼叫")

func check_demon_entrance(pos:Vector3) -> void:
	var wave:Dictionary=combat.wave_status("demon")
	if wave.get("spawned",0)>=1:
		events.confirm_demon_birth()
		combat.alert(run,"demon_landed",world.center(wave.cell),"天魔已落地 · 它也会攻击营地部队")
		return
	if wave.get("reason","") not in ["entry_occupied","no_entry"]: return
	var tick:int=run.tick
	if tick<int(events.s.get("retry_entrance_at",int(events.s.warning_tick)+EventScript.WARNING_TICKS)): return
	events.s.retry_entrance_at=tick+100
	for cell:Vector2i in world.demon_spawn_cells(world.cell_at(pos),pos):
		if [cell.x,cell.y]==events.s.warning_cell: continue
		if combat.redirect_demon(world.center(cell),tick+EventScript.WARNING_TICKS):
			events.s.warning_cell=[cell.x,cell.y]
			events.s.retry_entrance_at=tick+EventScript.WARNING_TICKS+1
			combat.alert(run,"demon_warning",world.center(cell),"原入口受阻 · 天魔将在五秒后由 %d, %d 进入" % [cell.x,cell.y])
			if capture: capture.mark("demon entry redirected")
			return

func result(ok:bool,message:String) -> Dictionary:
	return {"ok":ok,"message":message}

func make_debrief(state:Dictionary,receipt:Dictionary) -> String:
	var incoming:=0
	var outgoing:=0
	for key:String in state.get("ledger",{}):
		var amount:int=int(state.ledger[key])
		if key.begins_with("gain.") or key.begins_with("income."): incoming+=amount
		else: outgoing+=amount
	var built:Array[String]=[]
	for key:String in state.get("turret_forms_used",{}):
		built.append(Content.label(key))
	var lost:Array[String]=[]
	for key:String in state.get("structure_losses",{}):
		lost.append("%s ×%d" % [Content.label("building."+key),int(state.structure_losses[key])])
	var breach:int=int(state.get("first_breach_tick",-1))
	var names:Array=receipt.get("returned",[])
	var lines:=PackedStringArray()
	lines.append("地形种子 %d   ·   第 %d 阶   ·   原生内容 1" % [int(state.get("map_seed",state.seed)),int(state.tier)])
	lines.append("远征用时 %d 分 %02d 秒   ·   结余 %d 金" % [int(state.tick)/6000,(int(state.tick)/100)%60,int(state.gold)])
	lines.append("总收入 %d 金   ·   总支出 %d 金" % [incoming,outgoing])
	lines.append("首次破墙 %s" % ("%d 分 %02d 秒" % [breach/6000,(breach/100)%60] if breach>=0 else "未发生"))
	lines.append("阵地损失   "+("、".join(lost) if not lost.is_empty() else "无"))
	lines.append("实战塔型   "+("、".join(built) if not built.is_empty() else "无"))
	lines.append("本次带回   "+("、".join(names) if not names.is_empty() else "无"))
	return "\n".join(lines)

func perform(action:String,payload:Dictionary={}) -> Dictionary:
	var item_kind:String=run.get("items",{}).get(payload.get("id",payload.get("item_id","")),{}).get("kind","") if action=="item_use" else ""
	var reply:Dictionary=dispatch(action,payload.duplicate())
	if capture and reply.get("ok",false): capture.mark(action)
	var message:String=str(reply.get("message",reply.get("reason","")))
	if not message.is_empty(): hud.notify(message)
	if reply.get("boarding",false): return reply
	if phase=="FIELD" and reply.get("ok",false):
		if action in ["build_tower","build_base","build_wall","item_use"]: field_feedback.sound("build")
		elif action in ["collect_nearby","interact"] and is_instance_valid(field_feedback): field_feedback.sound("pickup")
		match action:
			"build_tower","build_wall": guide("built","按 U 在可见空地建基地，靠近后可研究、制造或使用电台。")
			"build_base": guide("base","走到基地旁按 E。三个研究池分别计价；可以先看候选。")
			"research_choose": guide("research","在矿区找图纸。读到同形态四个不同来源，再满足本局科技可制造改造卡。")
			"radio": guide("radio","金圈只标出无线电坐标。在基地造信号弹，再到核心按 F。")
			"recover": guide("recover","回收会留下保留损伤的实体卡；按 E 拾取，B 查看格位。")
			"item_use":
				if item_kind=="module":
					guide("element","同元素的四个模块在塔旁排成直线或 2×2 方阵后生效。可先拆下再调整；一塔最多两组。")
				elif item_kind in ["form","tower","wall","base"]:
					guide("card","建筑保留损伤和冷却。回收有模块的塔前，请先拆下模块。")
			"interact","collect_nearby":
				if not run.get("trial_receipts",{}).is_empty() and not profile.get("unlimited",{}).get("weapon.smg",false):
					guide("trial","刚取得的冲锋枪使用有限弹药。按 2 切换，按 R 换弹；三种组件真正带回后可在安全屋研究无限备弹。")
	if is_instance_valid(hud.panels) and hud.panels.visible: hud.panels.refresh()
	return reply

func dispatch(action:String,payload:Dictionary) -> Dictionary:
	if closing_after_save: return result(false,"正在保存并退出")
	if arrival_frame>=0: return result(false,"正在进入下一片矿区")
	if transition_active: return result(false,"正在保存转场进度")
	if not writable: return result(false,"档案只读 · 请先关闭其他游戏窗口，或恢复备份")
	if (not pending.is_empty() or str(resume_data.get("phase","")).ends_with("_COMMIT_PENDING")) and action not in ["deploy","resume","archive_export"]:
		return result(false,"有一笔转场正在提交，请先继续并完成结算")
	if action=="option":
		var key:String=payload.get("key","")
		if key not in ["low_flash","low_shake","sparse_text","large_text","skip_guide"]: return result(false,"未知设置")
		if not profile.has("options"): profile.options={}
		profile.options[key]=bool(payload.get("value",false))
		if key=="skip_guide":
			profile.skip_guide=profile.options[key]
			guide_queue.clear()
		hud.apply_options()
		sync_combat_options()
		if phase!="FIELD" and resume_data.get("phase","")!="FIELD": save_now()
		return result(true,"")
	if action in ["resume","deploy"] and pending!="":
		transition(pending)
		return result(transition_active,"")
	if action=="resume" or (action=="deploy" and resume_data.get("phase","") in ["FIELD","EXTRACT_COMMIT_PENDING","TRANSIT_COMMIT_PENDING","DEATH_COMMIT_PENDING","ARRIVAL"]):
		resume_saved()
		return result(true,"")
	if action=="deploy":
		if phase=="FIELD": return result(false,"远征已开始")
		if not profile.get("staging",{}).is_empty(): return result(false,"请先整理结算暂存")
		if phase=="RESULT" or run.get("expedition_id","")=="":
			var entered:=str(payload.get("seed","")).strip_edges()
			if entered!="" and not entered.is_valid_int(): return result(false,"种子须为整数，或留空随机")
			if entered!="" and (int(entered)<-2147483648 or int(entered)>4294967295): return result(false,"请输入 32 位地形种子")
			fresh_run(int(entered) if entered!="" else randi())
		else: growth.setup(run,profile)
		enter_field()
		return result(save_now(),"")
	if action=="prepare_next":
		if phase!="RESULT" and not (phase=="SHELTER" and run.is_empty()): return result(false,"已有正在进行的远征")
		var value:String=str(payload.get("seed","")).strip_edges()
		if value!="" and (not value.is_valid_int() or int(value)<-2147483648 or int(value)>4294967295): return result(false,"请输入 32 位地形种子")
		var old:Dictionary=state_dict().duplicate(true)
		fresh_run(int(value) if value!="" else randi())
		phase="SHELTER"
		summary="第一阶出击准备 · 可从仓库取回装备"
		run.summary=summary
		if not save_now():
			phase=old.phase
			run=old.run
			profile=old.profile
			return result(false,"整备写入失败，可重试")
		hud.sync()
		return result(true,"")
	if action=="pause" and phase=="FIELD":
		paused_sim=not paused_sim
		clear_input()
		hud.sync()
		return result(true,"")
	if action in ["save","save_exit"]:
		if phase!="FIELD": return result(false,"没有正在进行的远征")
		if not save_now(): return result(false,"保存失败，仍停留在原处")
		if action=="save_exit":
			discard_scene()
			phase="SHELTER"
			paused_sim=false
			summary="前线检查点已保存 · 可继续远征"
			hud.sync()
		return result(true,"已保存")
	if action=="abandon":
		if phase=="FIELD" or not resume_data.get("run",{}).is_empty() and phase!="RESULT":
			if phase!="FIELD" and resume_data.get("phase","")=="FIELD": resume_saved()
			run.end_reason="主动结束远征"
			transition("DEATH_COMMIT_PENDING")
			return result(true,"")
		return result(false,"暂无进行中的远征")
	if paused_sim: return result(false,"暂停中")
	if action=="skip_guide":
		profile.skip_guide=true
		guide_queue.clear()
		return result(true,"已跳过新手引导")
	if action=="legacy_select" and phase=="RESULT":
		var before:Dictionary=profile.duplicate(true)
		var choice:Dictionary=growth.command(action,payload,run,profile)
		if choice.get("ok",false) and not save_now():
			profile=before
			return result(false,"传承写入失败，可重试")
		hud.sync()
		return choice
	if action=="archive_export":
		var export_data:=state_dict() if phase=="FIELD" or not pending.is_empty() or resume_data.is_empty() else resume_data
		return storage.export_state(str(payload.path),export_data)
	if action=="archive_import":
		if phase=="FIELD": return result(false,"请先保存并返回准备页")
		var inspected:Dictionary=storage.inspect_import(str(payload.path))
		if not inspected.get("ok",false) or not payload.get("confirm",false): return inspected
		if payload.get("digest","")!=inspected.get("digest",""):
			return result(false,"文件在预览后发生变化，请重新预览")
		var installed:Dictionary=storage.install_import(inspected)
		if installed.get("ok",false): resume_saved()
		return installed
	if phase!="FIELD":
		if action in ["item_take","item_store","item_move","item_equip","item_unequip","item_discard","item_expand","shelter_upgrade_weapon","shelter_heal","shelter_repair","staging_take","staging_discard"]:
			if resume_data.get("phase","")=="FIELD": return result(false,"请先继续已保存的前线远征")
			var previous_run:=run.duplicate(true)
			var previous_profile:=profile.duplicate(true)
			var outcome:Dictionary=growth.command(action,payload,run,profile)
			if outcome.get("ok",false) and not save_now():
				run=previous_run
				profile=previous_profile
				growth.setup(run,profile)
				return result(false,"写入失败，仓库操作已撤回")
			return outcome
		return result(false,"请先出击")
	var cell:Vector2i=payload.get("cell",selected)
	var pos:=point(run.player)
	match action:
		"explosive_target":
			var thrown:Dictionary=combat.command("throw_explosive",cell,run)
			if thrown.get("ok",false): select_mode("fire")
			return thrown
		"lookout_target":
			if not world.inside(lookout_source) or not world.inside(cell): return result(false,"请选择照明落点")
			var flare:Dictionary=combat.structures.illuminate(lookout_source,world.center(cell),run)
			if flare.get("ok",false): select_mode("fire")
			return flare
		"build_tower","build_wall","build_base","recover","toggle_door","activate_boss","throw_explosive","lookout":
			return combat.command(action,cell,run)
		"weapon_slot":
			var slot:=int(payload.get("slot",1))
			var id:String=str(run.get("equipped",{}).get(str(slot),""))
			if id=="": return result(false,"该武器槽为空")
			run.weapon_slot=slot
			run.weapon=run.items[id].content_id
			return result(true,"")
		"radio":
			if not near_base(): return result(false,"到完好的基地旁使用电台")
			if not events.s.event_id.is_empty(): return result(false,"落点已标记在小地图")
			var options:Array=world.landing_candidates(pos)
			if options.is_empty(): return result(false,"暂无合法落点")
			var chosen:Vector2i=options[rng.randi_range(0,options.size()-1)]
			if not world.reserve_landing(chosen): return result(false,"该处核心被占用")
			events.s.landing_rng=str(rng.state)
			events.radio([chosen.x,chosen.y])
			combat.spawn_wave("pioneer",events.PIONEERS,world.center(chosen))
			return result(true,"已接通 · 前往小地图金圈，使用信号弹")
		"signal":
			if not events.can_signal(): return result(false,"先到基地呼叫，或等待本次航班")
			var l:Array=events.s.landing
			var centre:Vector3=world.center(Vector2i(int(l[0]),int(l[1])))
			if pos.distance_to(centre)>1.5: return result(false,"到落点核心使用信号弹")
			var flare_id := ""
			for item in run.get("items",{}).values():
				if item.content_id=="item.signal" and growth.item_available(run,item.id):
					flare_id=item.id
					break
			if flare_id.is_empty(): return result(false,"需要信号弹 · 基地制造 5 金")
			var first:bool=events.s.first_signal < 0
			if not growth.consume(run,flare_id): return result(false,"信号弹已不可用")
			events.signal_flare(run.tick)
			if first:
				combat.release_garrison(centre)
				combat.spawn_wave("main",events.MAIN_WAVE,centre)
			return result(true,"坚守 120 秒 · 离开防区最多 10 秒")
		"abort_flight":
			if events.s.flight not in ["DEFENDING","BOARDING_WINDOW"]: return result(false,"暂无进行中的航班")
			events.abandon_flight()
			return result(true,"本次航班已中止")
		"interact":
			return interact(pos,cell)
		"collect_nearby":
			return collect_visible(pos)
		"item_use","item_detach":
			return use_card(action,payload,cell)
		"container_place":
			if payload.has("screen_position"):
				var screen:Vector2=payload.screen_position
				var hit:Vector3=world.pick_surface(camera.project_ray_origin(screen),camera.project_ray_normal(screen))
				if not hit.is_finite(): return result(false,"请选择附近可见空地")
				cell=world.cell_at(hit)
			if not world.inside(cell) or not world.is_walkable(cell) or not world.building_at(cell).is_empty() or not accessible_point(pos,world.center(cell),1.8):
				return result(false,"箱子需要放在身边可到达的空地上")
			payload.position=coords(world.center(cell))
	var base_needed:bool=action=="research_buy" or (action=="craft" and Content.CONSUMABLES.has(payload.get("id","")))
	if base_needed:
		if not near_base(): return result(false,"请靠近完好的基地")
		var delivery:=base_delivery(pos)
		payload.base_available=true
		if delivery.is_finite(): payload.base_position=coords(delivery)
		elif action!="research_buy": return result(false,"基地附近没有可达交付点，请腾出空地")
	if action=="research_choose" and near_base():
		var delivery:=base_delivery(pos)
		if delivery.is_finite(): payload.base_position=coords(delivery)
	payload.drop_position=run.player
	return growth.command(action,payload,run,profile)

func near_base() -> bool:
	if not is_instance_valid(combat): return false
	var pos:=point(run.player)
	var cell:Vector2i=combat.nearest_base(pos)
	return world.inside(cell) and combat.structures.service_available(cell,run)

func base_delivery(pos:Vector3) -> Vector3:
	var base:Vector2i=combat.nearest_base(pos)
	var nearest:=Vector3.INF
	var distance:=INF
	for offset in [Vector2i.UP,Vector2i.RIGHT,Vector2i.DOWN,Vector2i.LEFT,Vector2i(-1,-1),Vector2i(1,-1),Vector2i(1,1),Vector2i(-1,1)]:
		var cell:Vector2i=base+offset
		if not world.is_walkable(cell) or not world.building_at(cell).is_empty(): continue
		var at:Vector3=world.center(cell)
		var d:=at.distance_squared_to(pos)
		if d<distance and accessible_point(pos,at,1.8):
			distance=d
			nearest=at
	return nearest

func sync_combat_options() -> void:
	if not is_instance_valid(combat): return
	var opts:Dictionary=profile.get("options",{}).duplicate()
	opts.float_density=3 if opts.get("sparse_text",false) else 12
	opts.float_font=32 if opts.get("large_text",false) else 27
	combat.options=opts

func landing_distance(pos:Vector3) -> float:
	var landing:Array=events.s.landing
	if landing.is_empty(): return INF
	return pos.distance_to(world.center(Vector2i(int(landing[0]),int(landing[1]))))

func interact(pos:Vector3,cell:Vector2i) -> Dictionary:
	if events.s.flight=="BOARDING_WINDOW" and landing_distance(pos)<=EventScript.BOARD_RADIUS:
		return {"ok":true,"boarding":true,"message":"登机核心 · 长按 E 三秒"}
	if pos.distance_to(world.north_position())<=1.6:
		if not run.get("camp_destroyed",false): return result(false,"北站关闭 · 先摧毁本图敌营")
		if int(run.tier)>=3: return result(false,"第三阶已是终点 · 请呼叫直升机带回物资")
		transition("TRANSIT_COMMIT_PENDING")
		return result(true,"经北站进入下一阶")
	if events.can_signal():
		if landing_distance(pos)<=1.5:
			return dispatch("signal",{})
	var loot:Dictionary=collect_visible(pos)
	if loot.get("ok",false): return loot
	if world.is_cell_visible(cell):
		var structure:Dictionary=combat.structure_at(cell)
		if structure.get("form","")=="form.lookout":
			lookout_source=cell
			select_mode("lookout_target")
			return result(true,"瞭望塔已选中 · 点击射程内的目标地面投射照明")
		if structure.get("kind","")=="wall" and world.can_reach_near(pos,cell):
			return combat.command("toggle_door",cell,run)
	for site in world.poi_sites():
		if run.consumed_sites.has(site.id) or not world.is_cell_visible(site.cell): continue
		if not accessible_point(pos,world.center(site.cell),1.65): continue
		if str(site.kind).contains("boss") or str(site.kind).contains("warden"):
			return combat.command("activate_boss",site.cell,run)
		var rewards:Array=site.get("reward_ids",[]).duplicate()
		if site.kind=="armory": rewards.append("item.smg_ammo")
		if rewards.is_empty(): continue
		for i in rewards.size():
			var rarity:int=Content.reward_rarity(rewards[i],int(site.get("zone",1)))
			growth.add_drop(run,{"content_id":rewards[i],"source_id":"%s/%s/%d" % [run.map_instance_id,site.id,i],"rarity":rarity,"position":coords(world.center(site.cell))})
		run.consumed_sites[site.id]=true
		world.set_poi_consumed(site.id,true)
		collect_visible(pos)
		return result(true,"物资已开启 · 背包放不下的物品留在原地")
	if near_base():
		hud.open_panel("workshop")
		return result(true,"基地服务")
	if world.inside(cell): return combat.command("interact",cell,run)
	return result(false,"靠近物资、基地或北站，再按 E")

func accessible_point(from:Vector3,to:Vector3,radius:float) -> bool:
	return from.distance_squared_to(to)<=radius*radius and absf(from.y-to.y)<=0.8 and world.is_cell_visible(world.cell_at(to)) and world.clear_ray(from+Vector3.UP*.39,to+Vector3.UP*.39)

func collect_visible(pos:Vector3) -> Dictionary:
	var ids:Array[String]=[]
	for it in run.items.values():
		if it.location in ["ground","container_ground"] and accessible_point(pos,point(it.position),1.8): ids.append(it.id)
	return growth.command("collect_nearby",{"item_ids":ids},run,profile)

func guide(key:String,words:String) -> void:
	if profile.get("skip_guide",false): return
	if not profile.has("guide"): profile.guide={}
	if profile.guide.has(key): return
	profile.guide[key]=true
	guide_queue.append(words)

func use_card(action:String,payload:Dictionary,cell:Vector2i) -> Dictionary:
	if payload.has("screen_position"):
		var screen:Vector2=payload.screen_position
		var target:Vector3=world.pick_surface(camera.project_ray_origin(screen),camera.project_ray_normal(screen))
		if not target.is_finite(): return result(false,"请选择可见地面")
		cell=world.cell_at(target)
	var item:Dictionary=run.get("items",{}).get(payload.get("id",payload.get("item_id","")),{})
	if item.get("kind")=="explosive" and action=="item_use":
		if not world.is_explored(cell): return result(false,"炸药只能投向已探索区域")
	elif not world.is_cell_visible(cell): return result(false,"目标不在视野内")
	payload.cell=cell
	if combat.has_method("use_item"): return combat.use_item(action,payload,run,profile)
	return result(false,"此物品不能在这里使用")

func objective_text() -> String:
	var s:Dictionary=events.s
	var clock: int=int(run.tick)
	var flight:=str(s.flight)
	var text:=""
	match flight:
		"DEFENDING": text="守点 %d / 120 秒" % int(s.hold/100)
		"BOARDING_WINDOW": text="登机窗口 %d 秒 · 长按 E" % maxi(0,ceili((float(s.window_end)-clock)/100))
		"CALLED","ABORTED": text="落点 %d, %d · 备好信号弹" % [s.landing[0],s.landing[1]]
		_:
			if not run.get("camp_destroyed",false): text="开辟路线 · 北站待解锁"
			elif int(run.tier)>=3: text="第三阶敌营已毁 · 呼叫直升机带回物资"
			else: text="敌营已毁 · 北站开放"
	if s.camp_tick>=0 and s.demon=="WAIT": text+="   天魔 %d 秒" % maxi(0,ceili((float(s.due)-clock)/100))
	if s.demon=="WARNING": text+="   天魔降临预警"
	if s.demon=="LANDING": text+="   天魔正在进入战场"
	if s.demon=="LANDED": text+="   天魔已降临"
	if s.outside>0 and flight=="DEFENDING": text+="   返回 %d 秒" % ceili((1000.0-s.outside)/100)
	return text

func context_text(selected_structure:Dictionary) -> String:
	if not world: return ""
	if mode=="explosive_target": return "瞄准炸药落点 · 左键投掷 · 右键取消"
	if aim_on_camp: return "敌营   生命 %s / %s  ·  左键射击" % [run.get("camp_hp",0),run.get("camp_max_hp",0)]
	if mode=="lookout_target": return "选择照明落点   ·   左键施放   右键取消"
	if events.s.get("flight","")=="BOARDING_WINDOW":
		var preview:Dictionary=growth.settlement_preview(run,profile,combat.structures.by_id)
		var names:Array[String]=[]
		for item in preview.carried:
			names.append(Content.label(item.content_id))
		return "登机 %d%%  ·  带回 %s  ·  留在地图 %d 件物资及已部署设施" % [int(events.s.board)/3,"、".join(names) if not names.is_empty() else "无",preview.left.size()]
	if not world.is_cell_visible(selected): return "WASD 移动  ·  E 交互  ·  R 换弹  ·  1 / 2 换枪"
	if selected==world.cell_at(world.north_position()):
		if int(run.tier)>=3: return "第三阶北站 · 最终带回需乘直升机"
		return "北站 · 按 E 晋阶，随身新发现仍有丢失风险" if run.get("camp_destroyed",false) else "北站尚未开放 · 摧毁本图敌营后可以晋阶"
	if not selected_structure.is_empty():
		var name_:String=Content.label(selected_structure.get("display_id",selected_structure.get("form","building."+str(selected_structure.get("kind","")))))
		if selected_structure.has("stats"):
			return "%s   生命 %s/%s   冷却剩余 %.2f 秒   %s" % [name_,str(selected_structure.hp),str(selected_structure.max_hp),float(selected_structure.cooldown_remaining)*.01,selected_structure.get("reason","")]
		return "%s   生命 %s/%s   有效高地层 %s   %s" % [name_,str(selected_structure.get("hp",0)),str(selected_structure.get("max_hp",0)),str(selected_structure.get("active_high_hp",0)),selected_structure.get("reason","")]
	for item in run.items.values():
		if item.location in ["ground","container_ground"] and world.cell_at(point(item.position))==selected:
			return "%s  ·  靠近后按 E 拾取" % growth.ground_item_info(item,run,profile)
	var kind:String=world.cell_kind(selected)
	if kind=="soil":
		var estimate:Dictionary=combat.soil_shot_preview(selected,run)
		return "%d 级土层   耐久 %s   单发 %s   预计 %d 发    ·   左键开采  /  T 建塔" % [world.soil_grade(selected),str(estimate.hp),str(estimate.damage),int(estimate.shots)]
	if mode!="fire": return "建造与回收   ·   左键确认   右键取消   |   T 塔   Y 墙   U 基地"
	return "左键射击  ·  E 拾取或交互  ·  B 背包  ·  G 投掷炸药  ·  F 信号"
