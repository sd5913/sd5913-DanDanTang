extends Node3D

const OfficeText := preload("res://scripts/ui/office_text.gd")

const WorldScript = preload("res://scripts/world/world.gd")
const CombatScript = preload("res://scripts/combat/combat.gd")
const GrowthScript = preload("res://scripts/progression/progression.gd")
const StoreScript = preload("res://scripts/persistence/store.gd")
const PanelScript = preload("res://scripts/ui/panels/panels.gd")
const Interface = preload("res://scripts/ui/hud.gd")
const Art = preload("res://scripts/core/art.gd")
const AimRangeReticle := preload("res://scripts/combat/aim_range_reticle.gd")
const OfficeStructureSkin := preload("res://scripts/combat/office_structure_skin.gd")
const OfficeDevices := preload("res://scripts/combat/office_device_rules.gd")
const EventScript = preload("res://scripts/core/evacuation.gd")
const FrameCapture = preload("res://scripts/core/frame_capture.gd")
const Content = preload("res://scripts/progression/progression_content.gd")
const FieldFeedback = preload("res://scripts/core/field_feedback.gd")
const FieldOneShots := preload("res://scripts/core/field_one_shots.gd")
const BackgroundMusic := preload("res://scripts/core/background_music.gd")
const Observer = preload("res://scripts/core/observation.gd")
const AiBehaviorDiagnostics := preload("res://scripts/actors/ai_behavior_diagnostics.gd")
const Controls = preload("res://scripts/core/control_bindings.gd")
const Guide = preload("res://scripts/core/field_guide.gd")
const ExpeditionReceipt := preload("res://scripts/ui/expedition_receipt.gd")
const FieldCameraFollow = preload("res://scripts/core/field_camera_follow.gd")
const FieldShake = preload("res://scripts/core/field_shake.gd")
const OfficeNprView := preload("res://scripts/world/office_npr.gd")
const FIELD_AIM_TINT := Color("#e9bf78")
const PLACE_OK_TINT := Color("#85e1b0")
const PLACE_BLOCKED_TINT := Color("#e87562")
const FIELD_VIEW_WIDTH := 16.2
const FIELD_VIEW_PITCH := 53.0
const FIELD_VIEW_YAW := 35.0
const FIELD_VIEW_HEIGHT := 18.0
const FIELD_VIEW_OFFSET := Vector3(0.0, FIELD_VIEW_HEIGHT, FIELD_VIEW_HEIGHT / tan(deg_to_rad(FIELD_VIEW_PITCH)))
const FIELD_VIEW_LOOK_NORTH := Vector3(0.0, 0.0, -0.45)
const FIELD_LOOK_AHEAD := 1.15
const FIELD_LOOK_RESPONSE := 12.0
const FIELD_LOOK_RETURN := 16.0
const BASE_MOVE_SPEED := 4.0
const MOVE_SPEED_PER_LEVEL := 0.4
const BUILD_THREAT_RANGE := 6.0
const BUILD_HIT_GRACE_SECONDS := 1.5
const BASE_VISION := 4.0
const VISION_PER_LEVEL := 1.0

var world
var combat
var growth = GrowthScript.new()
var storage = StoreScript.new()
var events = EventScript.new()
var hud = Interface.new()
@onready var office_npr := get_node_or_null("OfficeNpr") as OfficeNprView
var profile:Dictionary = {}
var run:Dictionary = {}
var phase := "SHELTER"
var paused_sim := false
enum FireOwner { IDLE, WORLD_HELD, UI_HELD }

var fire_owner := FireOwner.IDLE
var firing: bool:
	get: return fire_owner == FireOwner.WORLD_HELD
	set(held):
		if held:
			fire_owner = FireOwner.WORLD_HELD
		elif fire_owner == FireOwner.WORLD_HELD:
			fire_owner = FireOwner.IDLE
var fire_pointer := Vector2.INF
var last_fire_aim: Dictionary = {}
var last_fire_route := Vector2i(-1, -1)
var mode := "fire"
var camera:Camera3D
var actor:Node3D
var cursor:MeshInstance3D
var aim_reticle: AimRangeReticle
var build_ghost: MeshInstance3D
var office_preview_furniture: Node3D
var office_preview_key := ""
var door_edge_guide: MeshInstance3D
var wall_extension := Vector2i.RIGHT
var ghost_meshes: Dictionary
var landing_ring:MeshInstance3D
var hold_boundary:MeshInstance3D
var helicopter:Node3D
var session:Node3D
var aim := Vector3.ZERO
var selected := Vector2i(-1,-1)
var last_build_cell := Vector2i(-1,-1)
var construction_active := false
var _construction_card_id := ""
var captured_field_cursor := false
var captured_field_press := false
var reload_pressed := false
var suppress_held := false
var interact_pointer := Vector2.INF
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
var offsets := FIELD_VIEW_OFFSET
var field_camera_yaw := FIELD_VIEW_YAW
var field_camera_focus_offset := FIELD_VIEW_LOOK_NORTH
# 基准俯仰角。狙击顶镜头在它之上叠加偏置，每帧必须设置回基准 + 偏置。
var field_camera_pitch := 0.0
var _field_camera_follow := FieldCameraFollow.new()
var _field_shake := FieldShake.new()
var capture
var observer: Node
var ai_diagnostics: AiBehaviorDiagnostics
var field_feedback
var one_shots: FieldOneShots
var previous_hp := 0.0
var guide_moved := false
var guide_aimed := false
var guide_hint_id := ""
var guide_hint_tick := 0
var guide_threat_until := -1
var lookout_source:=Vector2i(-1,-1)
var alert_until := -1
var alert_priority := 0
var _active_alert := {}
var _language_path := "user://language.cfg"
var tones:Dictionary={}
var qa_profile := false
var warming_frames := 0
var aim_on_camp := false
var aim_tick := -1
var aim_mouse := Vector2.INF
var aim_camera := Transform3D.IDENTITY
var aim_view_size := Vector2.ZERO
var aim_terrain_revision := -1
var aim_veil_revision := -1
var aim_mode := ""
var aim_sight_revision := -1
var aim_available := false
var aim_mining := false
var aim_visible := false
var previous_player_position := Vector3.ZERO
var camera_lead := Vector3.ZERO
var shot_preview: Dictionary = {}
var preview_origin := Vector3.INF
var preview_target := Vector3.INF
var preview_revision := -1
var preview_weapon := ""
var preview_mining := false
var firing_press_us := 0
var pending_shot: Dictionary = {}

func uid(prefix:String) -> String:
	return prefix + "." + Crypto.new().generate_random_bytes(12).hex_encode()

func point(arr:Array) -> Vector3:
	return Vector3(float(arr[0]),float(arr[1]),float(arr[2]))

func coords(v:Vector3) -> Array:
	return [v.x,v.y,v.z]

func _ready() -> void:
	get_tree().auto_accept_quit=false
	Controls.install()
	tones=FieldFeedback.sound_bank()
	one_shots = FieldOneShots.new()
	one_shots.name = "FieldOneShots"
	add_child(one_shots)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--test-profile="):
			var tag:String=arg.trim_prefix("--test-profile=")
			if tag.is_valid_identifier() and tag.length()<=72:
				storage=StoreScript.new("user://qa/"+tag)
				_language_path = "user://qa/%s/language.cfg" % tag
				qa_profile=true
			else:
				push_error("Invalid test profile name")
				get_tree().quit(2)
				return
	TranslationServer.set_locale(OfficeText.load_preference(_language_path, OS.get_locale()))
	get_window().title = OfficeText.line("摸鱼保卫战")
	OfficeText.prepare_display()
	var lock:Dictionary=storage.open_profile()
	writable=lock.get("ok",false) and lock.get("writable",true)
	if not writable:
		summary=lock.get("message",OfficeText.line("此档案正在另一个窗口使用。"))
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
			summary=read.get("message",OfficeText.line("无法打开档案。"))
	if profile.is_empty():
		profile={"profile_id":lock.get("profile_id","local")}
	growth.setup_profile(profile)
	growth.park_dormant_inventory(run,profile)
	apply_audio_options()
	var music := BackgroundMusic.new()
	music.name = "BackgroundMusic"
	add_child(music)
	add_child(hud)
	hud.setup(self,PanelScript)
	hud.add_home_catalog_button(hud.open_panel.bind("devices"))
	growth.funds_changed.connect(hud.show_funds_change)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--frame-capture="):
			capture=FrameCapture.new()
			add_child(capture)
			capture.setup(self,arg.trim_prefix("--frame-capture="))
		if arg.begins_with("--observation=") and qa_profile:
			observer = Observer.new()
			add_child(observer)
			observer.setup(self, arg.trim_prefix("--observation="))
		if arg.begins_with("--ai-trace=") and qa_profile and ai_diagnostics == null:
			var selected_units: Array[String] = []
			for option: String in OS.get_cmdline_user_args():
				if option.begins_with("--ai-trace-unit="):
					selected_units.append(option.trim_prefix("--ai-trace-unit="))
			var trace := AiBehaviorDiagnostics.new()
			if trace.configure(arg.trim_prefix("--ai-trace="), selected_units):
				ai_diagnostics = trace
			else:
				push_warning("AI trace needs a new absolute .jsonl file under an existing parent directory.")
	if observer and observer.feel_enabled:
		one_shots.played.connect(func(event: Dictionary): observer.record_feel("one_shot", event))
		one_shots.death_voice.finished.connect(func(): observer.record_feel("one_shot_finished", {"cue": "player_died"}))
	hud.sync()

func _exit_tree() -> void:
	storage.close_profile()

func _notification(what:int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT:
		interact_pointer = Vector2.INF
		if firing:
			fire_pointer = Vector2(-1, -1)
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT] and phase=="FIELD":
		interact_pointer = Vector2.INF
		if observer and not paused_sim:
			observer.record_feel("focus_lost", {"owner": FireOwner.keys()[fire_owner]})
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
	clear_pointer_input()
	if is_instance_valid(one_shots):
		one_shots.footstep_distance(0.0, false)
	suppress_held=true

func clear_pointer_input() -> void:
	clear_fire_input()
	preview_origin=Vector3.INF
	reload_pressed=false
	if is_instance_valid(hud) and hud.is_node_ready() and hud.has_method("cancel_pointer_interaction"):
		hud.cancel_pointer_interaction()


func clear_fire_input() -> void:
	fire_owner = FireOwner.IDLE
	fire_pointer = Vector2.INF
	firing_press_us = 0
	last_fire_aim.clear()
	last_fire_route = Vector2i(-1, -1)
	pending_shot.clear()

func action_caption(action: StringName) -> String:
	return Controls.caption(action)

func uses_directional_doors() -> bool:
	return not is_instance_valid(world) or world.recipe_version() >= WorldScript.Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION


func can_use_device_research() -> bool:
	return writable and phase == "SHELTER" and resume_data.get("phase", "") != "FIELD"


func help_topics() -> Array[Dictionary]:
	return Guide.help_topics(uses_directional_doors())

func shelter_text() -> String:
	if not pending.is_empty() or str(resume_data.get("phase","")).ends_with("_COMMIT_PENDING"):
		return OfficeText.line("结算等待写入。选择继续存档重试，或在档案中导出恢复副本。")
	if not summary.is_empty(): return OfficeText.history(summary, Content.legacy_element_label)
	if not resume_data.is_empty() and resume_data.get("phase","") not in ["SHELTER","RESULT"]:
		return OfficeText.line("发现前线存档。继续后将从上次保存的位置行动。")
	if run.get("expedition_id","")!="" and phase!="RESULT":
		return OfficeText.line("已返回安全屋。整理补给后可继续第 %d 阶。") % int(run.get("tier",1))
	return OfficeText.line("开路收集，搭建防线，把发现带回安全屋。\n毁营后可在北站继续深入，也可用电台呼叫直升机及时撤离。")


func set_player_locale(requested: String) -> void:
	var selected := OfficeText.supported_locale(requested)
	if selected.is_empty():
		return
	var changed := OfficeText.locale() != selected
	TranslationServer.set_locale(selected)
	get_window().title = OfficeText.line("摸鱼保卫战")
	if changed and is_instance_valid(hud) and hud.is_node_ready():
		hud.refresh_locale()
		relocalize_active_alert()
		if is_instance_valid(world):
			var terrain: Node = world.get_node_or_null("Terrain")
			if terrain != null:
				terrain.refresh_locale()
	if OfficeText.save_preference(_language_path, selected) != OK and is_instance_valid(hud) and hud.is_node_ready():
		hud.notify(OfficeText.line("语言设置未能保存。"))


func relocalize_active_alert() -> void:
	if _active_alert.is_empty():
		hud.set_alert("")
		return
	var bearing := OfficeText.display(str(_active_alert.direction))
	var count := int(_active_alert.count)
	hud.set_alert(OfficeText.display(str(_active_alert.text)) \
		+ ("" if bearing.is_empty() else "  ·  " + bearing) + (" ×%d" % count if count > 1 else ""))


func fresh_run(seed_value:int) -> void:
	run={"expedition_id":uid("expedition"),"seed":seed_value,"tier":1,"map_serial":0,
		"tick":0,"gold":50,"production_progress":0,"weapon":"weapon.pistol",
		"player":[0,0,0],"aim":[0,0,0],"hit_tick":-1,"phase":"SHELTER"}
	growth.setup(run,profile)
	growth.apply_legacy(run,profile)

func discard_scene(retire_gradually:bool=false) -> void:
	one_shots.stop_kill_confirmations()
	if office_npr:
		office_npr.set_field_active(false)
	interact_pointer = Vector2.INF
	construction_active = false
	_construction_card_id = ""
	hud.clear_funds_feedback()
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
	aim_reticle=null
	build_ghost=null
	office_preview_furniture=null
	office_preview_key=""
	ghost_meshes.clear()
	last_build_cell=Vector2i(-1,-1)
	captured_field_cursor=false
	captured_field_press=false
	landing_ring=null
	hold_boundary=null
	helicopter=null
	marker_meshes.clear()
	lookout_source=Vector2i(-1,-1)
	field_feedback=null
	warming_frames=0
	aim_on_camp=false
	aim_tick=-1
	aim_available=false
	camera_lead=Vector3.ZERO
	shot_preview.clear()
	preview_origin=Vector3.INF
	preview_revision=-1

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
	_active_alert.clear()
	hud.set_alert("")
	hud.panels.hide()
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
		world.setup(int(run.map_seed),int(run.tier),WorldScript.Layout.RECIPE_VERSION,capture)
		run.player=coords(world.spawn_position())
	elif not world.restore(saved.world,capture):
		discard_scene()
		phase="SHELTER"
		summary=OfficeText.line("地图存档与当前生成器不兼容。请从档案页检查备份。")
		hud.sync()
		return false
	events.reset(run.map_instance_id)
	if not saved.is_empty(): events.s=saved.events.duplicate(true)
	rng.seed=int(run.map_seed)^0x12ed57
	if events.s.has("landing_rng"): rng.state=int(events.s.landing_rng)
	combat=CombatScript.new()
	session.add_child(combat)
	combat.setup(world,run)
	combat.forces.diagnostics=ai_diagnostics
	combat.funds_changed.connect(hud.show_funds_change)
	combat.shake_requested.connect(_field_shake.add)
	combat.profile_timing=capture!=null
	sync_combat_options()
	if not saved.is_empty() and not combat.restore(saved.combat):
		discard_scene()
		phase="SHELTER"
		summary=OfficeText.line("无法恢复这份战场记录。档案原件仍可从档案页导出。")
		hud.sync()
		return false
	if not combat.structures.dormant_modules.is_empty():
		growth.park_dormant_deployments(run,profile,combat.structures.dormant_modules)
		combat.structures.dormant_modules.clear()
	if capture: capture.mark("combat ready")
	for key in run.get("consumed_sites",{}): world.set_poi_consumed(key,true)
	actor=Art.explorer()
	session.add_child(actor)
	actor.position=point(run.player)
	_field_camera_follow.reset(actor.position)
	# 新战斗开始时清空残留的创伤值，避免读档后莫名震动。
	_field_shake.reset()
	previous_player_position=actor.position
	var saved_aim: Array = run.get("aim", run.player)
	aim=point(saved_aim)
	Art.set_weapon(actor,str(combat.weapon_data(run).id))
	previous_hp=float(run.hp)
	field_feedback=FieldFeedback.new()
	session.add_child(field_feedback)
	field_feedback.setup(self)
	if field_feedback.has_method("apply_options"): field_feedback.apply_options()
	if observer and observer.feel_enabled:
		combat.player_shot_resolved.connect(observer.record_shot)
	if combat.has_signal("player_soil_hit"): combat.player_soil_hit.connect(guide_soil_hit)
	camera=Camera3D.new()
	camera.near=0.05
	camera.far=150
	session.add_child(camera)
	camera.current=true
	configure_field_camera(FIELD_VIEW_PITCH, FIELD_VIEW_YAW, false)
	one_shots.begin_field(actor.position, deg_to_rad(field_camera_yaw))
	combat.player_wood_broken.connect(one_shots.wood_broken)
	combat.enemy_died.connect(one_shots.enemy_died)
	combat.player_damaged.connect(one_shots.player_damaged)
	cursor=Art.marker(FIELD_AIM_TINT,0.75)
	cursor.visible=false
	session.add_child(cursor)
	aim_reticle = AimRangeReticle.new()
	aim_reticle.name = "AimRangeReticle"
	session.add_child(aim_reticle)
	aim_reticle.configure(world)
	combat.player_shot_resolved.connect(on_aim_shot_resolved)
	setup_build_views()
	landing_ring=Art.marker(Color("#f2bc63"),EventScript.BOARD_RADIUS*2.0)
	session.add_child(landing_ring)
	hold_boundary=Art.marker(Color("#7dd2ae"),EventScript.HOLD_RADIUS*2.0)
	(hold_boundary.mesh as TorusMesh).inner_radius=EventScript.HOLD_RADIUS-.055
	session.add_child(hold_boundary)
	helicopter=Art.helicopter(session)
	world.tick_visibility(actor.position,vision_radius(),run.tick)
	if capture: world.profile_presentation(capture)
	world.reserve_navigation_fields(ceili(float(combat.forces.units.size()) / 12.0))
	combat.structures.refresh_terrain()
	if office_npr:
		office_npr.set_field_active(ProjectSettings.get_setting("estd/presentation/office", false))
	if DisplayServer.get_name()!="headless":
		var scene_markers: Array[MeshInstance3D] = [cursor, landing_ring, hold_boundary, build_ghost]
		scene_markers.append_array(aim_reticle.warmup_meshes())
		if capture: capture.mark("effect warmup begin")
		combat.visuals.prepare_effects(scene_markers)
		if capture: capture.mark("effect warmup end")
		warming_frames=2
		hud.notify(OfficeText.line("正在准备矿区…"))
	hud.map.reset()
	hud.sync()
	guide_moved=Guide.done(profile,"move")
	guide_aimed=Guide.done(profile,"aim")
	guide_hint_id=""
	guide_threat_until=-1
	if int(run.get("ledger",{}).get("gain.mining",0))>0: Guide.record(profile,"ore")
	if run.get("camp_destroyed",false): Guide.record(profile,"camp")
	if run.get("discovered",{}).keys().any(Content.content_available): Guide.record(profile,"blueprint")
	for building:Dictionary in combat.structures.by_id.values():
		if building.kind in ["tower","wall","base"]: Guide.record(profile,str(building.kind))
	if capture: capture.mark("map built")
	return true

func vision_radius() -> float:
	return BASE_VISION + VISION_PER_LEVEL * int(run.get("stats",{}).get("vision",0))

func research_choice_value(stat: String, level: int) -> String:
	match stat:
		"vision": return OfficeText.line("%.1f 格") % (BASE_VISION + VISION_PER_LEVEL * level)
		"extraction": return "%d%%" % roundi(100.0 * (1.0 + Content.EXTRACTOR_YIELD_PER_LEVEL * level))
	return ""

func setup_build_views() -> void:
	var visuals = combat.visuals
	ghost_meshes = {
		"ground": visuals.structure_mesh("tower", "form.basic", "ground"),
		"soil": visuals.structure_mesh("tower", "form.basic", "soil"),
		"wall": visuals.structure_mesh("wall", "closed", "ground"),
		"base": visuals.structure_mesh("base", "", "ground"),
	}
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(PLACE_OK_TINT, 0.43)
	build_ghost = MeshInstance3D.new()
	build_ghost.mesh = ghost_meshes.ground
	build_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	build_ghost.material_override = material
	door_edge_guide = MeshInstance3D.new()
	var edge := BoxMesh.new()
	edge.size = Vector3(0.99, 0.028, 0.063)
	var signal_material := StandardMaterial3D.new()
	signal_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	signal_material.albedo_color = Color(1.0, 0.70, 0.24)
	door_edge_guide.mesh = edge
	door_edge_guide.material_override = signal_material
	door_edge_guide.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	build_ghost.add_child(door_edge_guide)
	door_edge_guide.hide()
	build_ghost.visible = false
	session.add_child(build_ghost)

func update_build_views(pointer_in_field: bool) -> void:
	var placing := is_previewing_build()
	cursor.visible = mode != "fire" and pointer_in_field and aim_available and aim_visible
	if capture and cursor.visible and not captured_field_cursor:
		captured_field_cursor = true
		capture.mark("first visible field cursor")
	build_ghost.visible = cursor.visible and placing
	if build_ghost.visible:
		var kind := mode.trim_prefix("build_")
		var preview := build_preview(selected)
		var tint := PLACE_OK_TINT if preview.ok else PLACE_BLOCKED_TINT
		cursor.material_override.albedo_color = tint
		var key := kind
		if kind == "tower":
			key = "soil" if world.floor_support(selected) == "soil" else "ground"
		var mesh: Mesh = ghost_meshes[key]
		var extent := Vector2i.ZERO
		var door_axis := -1
		if kind == "wall" and world.recipe_version() >= WorldScript.Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION:
			door_axis = CombatScript.Structures.DOOR_SPANS.find(wall_extension)
		elif kind == "wall" and world.recipe_version() >= 5 and world.is_cell_visible(selected + wall_extension):
			extent = wall_extension
		var device := OfficeDevices.device_for(world, "form.basic") if kind == "tower" else ""
		if extent != Vector2i.ZERO or door_axis >= 0 or kind in ["tower", "base"]:
			var support := "soil" if key == "soil" else "ground"
			var type := "closed" if kind == "wall" else "form.basic"
			var base_level: int = 1 + combat.level(run, "production") if kind == "base" else 1
			mesh = null if kind == "base" else combat.visuals.structure_mesh(kind, type, support, extent, device, door_axis)
			set_office_preview(kind, type, support, extent, device, door_axis, base_level)
		elif is_instance_valid(office_preview_furniture):
			office_preview_furniture.hide()
		door_edge_guide.visible = door_axis >= 0
		if door_axis >= 0:
			var edge_normal: Vector2i = WorldScript.DOOR_EDGE_NORMALS[door_axis]
			door_edge_guide.position = Vector3(edge_normal.x * 0.5, 0.030, edge_normal.y * 0.5)
			door_edge_guide.rotation.y = door_axis * PI * 0.5
		if build_ghost.mesh != mesh: build_ghost.mesh = mesh
		build_ghost.position = world.tower_support_point(selected) if key == "soil" else world.center(selected)
		build_ghost.material_override.albedo_color = Color(tint, 0.43)
	elif cursor.visible:
		cursor.position = aim + Vector3.UP * 0.04
		if mode == "recover" and construction_active:
			cursor.material_override.albedo_color = PLACE_OK_TINT if recovery_preview(selected).ok else PLACE_BLOCKED_TINT
		else:
			cursor.material_override.albedo_color = FIELD_AIM_TINT


func update_range_reticle(pointer_in_field: bool, player: Vector3, delta: float) -> void:
	if construction_active or mode != "fire" or not pointer_in_field or warming_frames > 0:
		aim_reticle.hide_feedback()
		return
	var preview := shot_preview if aim_available else {}
	var weapon: String = preview.get("weapon", preview_weapon)
	if weapon.is_empty() or preview.is_empty():
		weapon = combat.equipped_weapon_id(run, combat.weapon_record(run))
	var range_m := float(preview.get("range_m", CombatScript.Rules.WEAPONS[weapon]["range"]))
	var clamped := bool(preview.get("range_clamped", false))
	var target: Vector3 = preview.get("aim_reach", Vector3.INF)
	if aim_visible:
		# A cell may be revealed while part of its surface is beyond the
		# scout disk. Do not draw a depth-independent mark at that contact.
		if not world.is_position_visible(aim):
			target = Vector3.INF
	var blocker := visible_aim_blocker(preview)
	aim_reticle.present(target, player, range_m, float(preview.get("range_ratio", 0.0)),
		weapon, blocker, clamped, firing, delta, bool(combat.options.get("low_flash", false)))
	if capture and target.is_finite() and not captured_field_cursor:
		captured_field_cursor = true
		capture.mark("first visible field cursor")


func visible_aim_blocker(shot: Dictionary) -> Vector3:
	if not shot.get("aim_blocked", false):
		return Vector3.INF
	var contact: Dictionary = shot["terrain"]
	var impact: Vector3 = contact.get("position", Vector3.INF)
	if not impact.is_finite() or not world.is_cell_visible(contact["cell"]) or not world.is_position_visible(impact):
		return Vector3.INF
	return impact


func on_aim_shot_resolved(shot: Dictionary) -> void:
	if construction_active or mode != "fire" or not is_instance_valid(aim_reticle):
		return
	var cue: String = shot.get("feedback_cue", shot.get("impact_cue", ""))
	if cue in ["body_hit", "kill", "camp", "soil", "soil_break"]:
		return
	if shot.get("range_clamped", false) or visible_aim_blocker(shot).is_finite():
		aim_reticle.pulse_failure()


func set_office_preview(kind: String, type: String, support: String, extent: Vector2i, device: String,
		door_axis: int = -1, base_level: int = 1) -> void:
	var key := "%s/%s/%s/%s/%d/%d" % [kind, support, extent, device, door_axis, base_level]
	if office_preview_key != key or not is_instance_valid(office_preview_furniture):
		if is_instance_valid(office_preview_furniture):
			office_preview_furniture.hide()
			office_preview_furniture.queue_free()
		office_preview_furniture = Node3D.new()
		build_ghost.add_child(office_preview_furniture)
		OfficeStructureSkin.attach_primary_prop(office_preview_furniture, null, kind, type, support, extent, device, door_axis, base_level)
		for part: MeshInstance3D in office_preview_furniture.find_children("*", "MeshInstance3D", true, false):
			part.material_override = build_ghost.material_override
			part.material_overlay = null
			part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		office_preview_key = key
	office_preview_furniture.show()

func is_previewing_build() -> bool:
	return mode.begins_with("build_") and (last_build_cell.x < 0 or selected != last_build_cell)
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
	hud.notify(OfficeText.line("正在保存前线检查点…") if queued.ok else str(queued.message))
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
		hud.notify(OfficeText.line("前线检查点已保存"))

func save_now() -> bool:
	if not writable: return false
	if capture: capture.mark("save begin")
	var data:=state_dict()
	var result:Dictionary=storage.save_state(data)
	if capture: capture.mark("save end")
	if not result.get("ok",false):
		hud.notify(result.get("message",OfficeText.line("保存失败，请重试。")))
		return false
	resume_data=data.duplicate(true)
	return true

func resume_saved() -> void:
	var read:Dictionary=storage.load_state()
	if not read.get("ok",false):
		hud.notify(read.get("message",OfficeText.line("暂无可继续的档案")))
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
		hud.notify(OfficeText.line("安全屋档案已就绪"))

func transition(target:String) -> void:
	if transition_active: return
	clear_input()
	# 场景切换时清空震动，避免残留的创伤值带到下一个场景。
	_field_shake.reset()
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
	hud.notify(message+OfficeText.line(" · 可重试或导出恢复档"))
	if capture: capture.mark("transition failed")

func finish_transition(wait:bool=false) -> void:
	if commit_stage==CommitStage.SNAPSHOT:
		if capture: capture.mark("commit snapshot begin")
		var snapshot:=state_dict(true).duplicate(true)
		var queued:Dictionary=storage.enqueue_transition(snapshot,is_instance_valid(combat))
		if capture: capture.mark("commit snapshot end")
		if not queued.ok:
			fail_transition(queued.get("message",OfficeText.line("转场存档未能开始")))
			return
		field_save_active=false
		commit_stage=CommitStage.CHECKPOINT
		if not wait: return
	if commit_stage==CommitStage.CHECKPOINT:
		var saved:Dictionary=storage.poll_transition_write(wait)
		if saved.is_empty(): return
		if not saved.ok:
			fail_transition(saved.get("message",OfficeText.line("转场存档待重试")))
			return
		resume_data=saved.data
		if capture: capture.mark("checkpoint committed")
		var outcome:=prepare_transition_outcome(pending)
		if not outcome.get("ok",false):
			fail_transition(outcome.get("message",OfficeText.line("结算未提交")))
			return
		var queued:Dictionary=storage.enqueue_transition(outcome.data)
		if not queued.ok:
			fail_transition(queued.get("message",OfficeText.line("结算待重试")))
			return
		commit_stage=CommitStage.OUTCOME
		if not wait: return
	if commit_stage!=CommitStage.OUTCOME: return
	var saved:Dictionary=storage.poll_transition_write(wait)
	if saved.is_empty(): return
	if not saved.ok:
		fail_transition(saved.get("message",OfficeText.line("结算待重试")))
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
		hud.show_results()

func prepare_transition_outcome(target:String) -> Dictionary:
	var new_run:=run.duplicate(true)
	var new_profile:=profile.duplicate(true)
	var next_phase:="SHELTER"
	var outcome:Dictionary={}
	var field_items: Array[Dictionary] = []
	var manifest := {}
	var ending := ""
	match target:
		"EXTRACT_COMMIT_PENDING":
			manifest = growth.settlement_preview(run, profile, combat.structures.by_id)
			field_items = manifest.left
			ending = "evacuated"
			outcome=growth.archive(new_run,new_profile,str(run.map_instance_id)+"/extract",combat.structures.by_id)
			if outcome.get("ok",false): Guide.record(new_profile,"archive")
			if int(run.tier)==3 and run.camp_destroyed: new_profile.completed_tier_three=true
			var receipt:Dictionary=outcome.get("receipt",{})
			var returned:Array=receipt.get("returned",[])
			new_run.summary=OfficeText.line("安全撤离 · 第 %d 阶 · 种子 %d\n带回 %d 件：%s。遗留 %d 件。%s") % [run.tier,run.seed,returned.size(),OfficeText.line("、").join(returned) if not returned.is_empty() else OfficeText.line("无"),receipt.get("left_count",0),OfficeText.line("第三阶远征已完成。") if int(run.tier)==3 and run.camp_destroyed else ""]
		"TRANSIT_COMMIT_PENDING":
			growth.leave_map(new_run,new_profile)
			new_run.tier+=1
			next_phase="ARRIVAL"
		"DEATH_COMMIT_PENDING":
			manifest = growth.settlement_preview(run, profile)
			field_items = manifest.carried
			ending = "abandoned" if run.has("end_reason") else "defeated"
			growth.end_expedition(new_run,new_profile,"")
			next_phase="RESULT"
			var end_reason := String(new_run.get("end_reason", ExpeditionReceipt.defeat_reason(String(run.get("last_damage_source", "")))))
			new_run.summary=OfficeText.line("远征结束 · 第 %d 阶 · 种子 %d\n%s。随身物资遗失 %d 件，仓库保留 %d 件。") % [run.tier,run.seed,end_reason,field_items.size(),new_profile.warehouse.size()]
	if not outcome.get("ok",true):
		return outcome
	if not ending.is_empty():
		new_run.debrief=str(new_run.summary)+"\n\n"+make_debrief(run,outcome.get("receipt",{}),field_items)
		new_run.debrief_data = ExpeditionReceipt.capture(run, ending, manifest, outcome.get("receipt", {}), new_profile.warehouse.size())
	new_run.phase=next_phase
	new_run.erase("pending_from")
	var data:Dictionary={"profile":new_profile,"run":new_run,"world":{},"combat":{},"phase":next_phase,"events":{}}
	return {"ok":true,"data":data}

func select_mode(next:String) -> void:
	if phase!="FIELD" or paused_sim: return
	if next == "fire":
		construction_active = false
		_construction_card_id = ""
	mode=next
	last_build_cell=Vector2i(-1,-1)
	clear_fire_input()
	hud.dismiss()
	hud.refresh()

func construction_blocked() -> bool:
	if not is_instance_valid(combat) or events.s.get("flight", "") in ["DEFENDING", "BOARDING_WINDOW"]:
		return true
	var last_hit := int(run.get("hit_tick", -1))
	if last_hit >= 0 and int(run.tick) - last_hit < BUILD_HIT_GRACE_SECONDS * Engine.physics_ticks_per_second:
		return true
	var position := point(run.player)
	for enemy: Dictionary in combat.forces.nearby(position, BUILD_THREAT_RANGE):
		if combat.forces.targetable(enemy) and position.distance_squared_to(enemy.position) <= BUILD_THREAT_RANGE ** 2:
			return true
	return false


func toggle_construction() -> bool:
	if phase != "FIELD" or paused_sim or transition_active or hud.blocks_world_shortcuts():
		return false
	if construction_active:
		select_mode("fire")
		return false
	if construction_blocked():
		hud.notify(OfficeText.line("附近有战斗，脱战后才能进入建造模式。"))
		return false
	hud.clear_notice()
	construction_active = true
	ready_construction()
	return true


func ready_construction() -> void:
	_construction_card_id = ""
	clear_pointer_input()
	select_mode("construction")


func construction_offer(kind: String) -> Dictionary:
	var cards: Array[String] = []
	for item: Dictionary in run.get("items", {}).values():
		if item.get("kind") != kind or item.get("location") != "bag" or not Content.item_available(item):
			continue
		if kind == "tower" and item.get("state", {}).get("form", "form.basic") != "form.basic":
			continue
		cards.append(item.id)
	var cost := int(CombatScript.Rules.BUILDINGS[kind].cost)
	return {"card": cards.front() if not cards.is_empty() else "", "count": cards.size(),
		"cost": cost, "missing": 0 if not cards.is_empty() else maxi(0, cost - int(run.get("gold", 0)))}


func choose_construction(kind: String) -> void:
	if not construction_active:
		return
	var offer := construction_offer(kind)
	if offer.missing > 0:
		hud.notify(OfficeText.line("预算还差 %d") % offer.missing)
		return
	hud.clear_notice()
	_construction_card_id = offer.card
	select_mode("build_" + kind)


func _confirm_construction() -> void:
	if construction_blocked():
		_exit_construction_for_combat()
		return
	if mode == "recover":
		if perform("recover", {"cell": selected}).ok:
			select_mode("fire")
	elif is_previewing_build():
		var reply: Dictionary
		if _construction_card_id.is_empty():
			reply = perform(mode, {"cell": selected})
		else:
			reply = perform("item_use", {"id": _construction_card_id, "cell": selected, "build_extension": wall_extension})
		if reply.ok:
			ready_construction()

func _exit_construction_for_combat() -> void:
	select_mode("fire")
	hud.notify(OfficeText.line("战斗已开始，已退出建造模式。"))

func _input(event:InputEvent) -> void:
	if event.is_action_released(&"fire"):
		if observer and observer.feel_enabled and fire_owner != FireOwner.IDLE:
			observer.record_feel("fire_release", {"owner": FireOwner.keys()[fire_owner]})
		if firing:
			get_viewport().set_input_as_handled()
		fire_owner = FireOwner.IDLE
		fire_pointer = Vector2.INF
		firing_press_us = 0
		last_fire_aim.clear()
	if phase!="FIELD" or not is_instance_valid(hud) or not hud.is_node_ready(): return
	if event is InputEventMouse:
		interact_pointer = event.position
	if event is InputEventMouseButton and event.is_action_pressed(&"fire"):
		var over_ui := not field_pointer_available(event.position)
		fire_owner = FireOwner.UI_HELD if over_ui else FireOwner.IDLE
		firing_press_us = Time.get_ticks_usec()
		if observer and observer.feel_enabled:
			observer.record_feel("fire_press", {"ui_consumed":over_ui,
				"owner": FireOwner.keys()[fire_owner], "screen":[event.position.x, event.position.y]})
	elif event is InputEventMouseMotion:
		if firing:
			fire_pointer = event.position
		if not guide_aimed and field_pointer_available(event.position):
			guide_aimed=true
			Guide.record(profile,"aim")
	elif observer and observer.feel_enabled and event is InputEventKey and not event.echo:
		for action in [&"move_left", &"move_right", &"move_up", &"move_down", &"reload", &"backpack", &"cancel_action", &"weapon_1", &"weapon_2"]:
			if event.is_action(action):
				observer.record_feel("key", {"action":str(action), "pressed":event.pressed})

func _unhandled_input(event:InputEvent) -> void:
	if warming_frames > 0: return
	if phase != "FIELD":
		if event.is_action_pressed(&"cancel_action") and hud.dismiss():
			get_viewport().set_input_as_handled()
		return
	var modal: bool = paused_sim or hud.panels.visible or hud.blocks_world_shortcuts()
	if event is InputEventKey and event.pressed and not event.echo:
		if event.is_action_pressed(&"backpack") and hud.panels.visible and not hud.blocks_world_shortcuts() \
				and (hud.panels.active_panel() == "backpack" or hud.panels.station_open()):
			hud.toggle_backpack()
			get_viewport().set_input_as_handled()
			return
		if modal and not event.is_action_pressed(&"cancel_action"):
			return
		if construction_active and (event.is_action_pressed(&"reload") or event.is_action_pressed(&"rotate_wall")):
			if mode == "build_wall":
				wall_extension = Vector2i(-wall_extension.y, wall_extension.x)
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed(&"cancel_action"):
			if hud.dismiss(): clear_pointer_input()
			elif construction_active and mode != "construction": ready_construction()
			elif mode!="fire": select_mode("fire")
			else: perform("pause")
		elif event.is_action_pressed(&"backpack"):
			hud.toggle_backpack()
			Guide.record(profile,"backpack")
		elif event.is_action_pressed(&"build_tower"): toggle_construction()
		elif event.is_action_pressed(&"build_wall") or event.is_action_pressed(&"build_base"):
			if construction_active or toggle_construction():
				choose_construction("wall" if event.is_action_pressed(&"build_wall") else "base")
		elif construction_active and event.is_action_pressed(&"build_recover"): select_mode("recover")
		elif event.is_action_pressed(&"quick_save"): request_field_save()
		elif construction_active: return
		elif event.is_action_pressed(&"interact"):
			var mouse := interact_pointer if interact_pointer.is_finite() else get_viewport().get_mouse_position()
			var cell := selected
			if field_pointer_available(mouse):
				var contact := pointer_surface(mouse, "interact")
				if contact.is_finite():
					cell = world.cell_at(contact)
				var door: Vector2i = combat.structures.pick_directional_door(
					camera.project_ray_origin(mouse), camera.project_ray_normal(mouse), contact, run)
				if door != CombatScript.Rules.NO_CELL:
					cell = door
			perform("interact", {"cell": cell})
		elif event.is_action_pressed(&"reload"): reload_pressed=true
		elif event.is_action_pressed(&"weapon_1"): perform("weapon_slot",{"slot":1})
		elif event.is_action_pressed(&"weapon_2"): perform("weapon_slot",{"slot":2})
		elif event.is_action_pressed(&"rotate_wall") and mode == "build_wall":
			wall_extension = Vector2i(-wall_extension.y, wall_extension.x)
		elif event.is_action_pressed(&"throw_explosive"): select_mode("explosive_target")
		elif event.is_action_pressed(&"signal"): perform("signal")
	if modal: return
	if event is InputEventMouseButton and event.pressed:
		if event.is_action_pressed(&"cancel_target"):
			if not field_pointer_available(event.position):
				return
			if construction_active:
				if mode == "construction": hud.open_build_wheel()
				else: ready_construction()
			else:
				select_mode("fire")
		elif event.is_action_pressed(&"fire") and field_pointer_available(event.position):
			update_aim(event.position)
			if mode == "fire":
				fire_owner = FireOwner.WORLD_HELD
				fire_pointer = event.position
				last_fire_route = Vector2i(-1, -1)
				last_fire_aim = shot_input() if aim_available else {}
				pending_shot = last_fire_aim.duplicate()
				if observer and observer.feel_enabled:
					observer.record_feel("field_accept", {"owner": "WORLD_HELD", "target":coords(shot_target()) if aim_available else [],
						"mining":aim_mining, "aim_scouted": aim_visible})
			elif aim_available:
				if construction_active:
					_confirm_construction()
				else:
					perform(mode,{"cell":selected})
			if aim_available:
				if capture and not captured_field_press:
					captured_field_press = true
					capture.mark("first accepted field pointer press")
		get_viewport().set_input_as_handled()

func resolve_aim(mouse:Vector2) -> Vector3:
	return sample_aim(mouse).target

func pointer_surface(screen: Vector2, purpose: String) -> Vector3:
	return world.pick_pointer_surface(camera.project_ray_origin(screen), camera.project_ray_normal(screen), purpose)

func sample_aim(mouse: Vector2) -> Dictionary:
	var origin:=camera.project_ray_origin(mouse)
	var dir:=camera.project_ray_normal(mouse)
	var hit:Vector3=world.pick_pointer_surface(origin,dir,mode)
	var closest:=origin.distance_to(hit) if hit.is_finite() else 256.0
	var camp_target := false
	var target := hit
	var is_visible: bool = hit.is_finite() and world.is_cell_visible(world.cell_at(hit))
	if mode in ["fire","explosive_target"] and not hud.panels.visible and not run.get("camp_destroyed",false):
		var camp:Vector3=world.camp_position()
		if world.is_cell_visible(world.cell_at(camp)):
			var size:Vector3=CombatScript.Rules.CAMP_FLAG_SIZE
			var flag:=AABB(camp+CombatScript.Rules.CAMP_FLAG_OFFSET-size*.5,size)
			var contact:Variant=flag.intersects_segment(origin,origin+dir*256.0)
			if contact is Vector3 and origin.distance_to(contact)<=closest:
				closest=origin.distance_to(contact)
				target=camp
				camp_target=true
	if mode=="fire" and not hud.panels.visible:
		var candidate_end := hit
		if not hit.is_finite() and dir.y < -0.00001:
			# An exact actor anchor can still be in range when its terrain center is outside the disk.
			var depth := clampf((-1.0 - origin.y) / dir.y, 0.0, closest)
			candidate_end = origin + dir * depth
		var enemy: Vector3 = combat.pick_fire_target(origin, dir, closest, candidate_end)
		if enemy.is_finite():
			return {"target":enemy, "camp":false, "mining":false, "visible":true}
	if mode == "fire" and not camp_target and not is_visible and absf(dir.y) > 0.00001:
		# Aim as if the player's floor continued under the cursor. A bore-height
		# plane would aim over low cover as soon as the cursor enters fog.
		var floor_height := point(run.player).y
		target = origin + dir * ((floor_height - origin.y) / dir.y)
	return {"target":target, "camp":camp_target, "visible":camp_target or is_visible,
		"mining":mode=="fire" and not camp_target and is_visible and world.pointer_hits_destructible(hit, true)}

func field_pointer_available(mouse: Vector2) -> bool:
	return not paused_sim and not hud.panels.visible and not get_viewport().gui_is_dragging() \
		and get_viewport().get_visible_rect().has_point(mouse) and not hud.blocks_world_pointer(mouse)

func update_aim(mouse: Vector2) -> void:
	var sight_revision: int = world.scouting_revision
	var view_size := get_viewport().get_visible_rect().size
	var camera_transform := camera.get_camera_transform()
	var terrain_revision: int = world.terrain_revision
	var veil_revision: int = world.pointer_veil_revision()
	if aim_tick==int(run.tick) and aim_mouse==mouse and aim_camera==camera_transform \
			and aim_view_size==view_size and aim_mode==mode and aim_sight_revision==sight_revision \
			and aim_terrain_revision==terrain_revision and aim_veil_revision==veil_revision:
		return
	aim_tick=run.tick
	aim_mouse=mouse
	aim_camera=camera_transform
	aim_view_size=view_size
	aim_terrain_revision=terrain_revision
	aim_veil_revision=veil_revision
	aim_mode=mode
	aim_sight_revision=sight_revision
	var resolved := sample_aim(mouse)
	var hit: Vector3 = resolved.target
	aim_on_camp=resolved.camp
	aim_mining=resolved.mining
	aim_visible=resolved.visible
	aim_available=hit.is_finite()
	if not aim_available:
		selected=Vector2i(-1,-1)
		last_build_cell=selected
		return
	aim=hit
	selected=world.cell_at(hit)
	if selected!=last_build_cell: last_build_cell=Vector2i(-1,-1)
	cursor.position=aim+Vector3.UP*.04

func shot_target() -> Vector3:
	return aim + Vector3.UP * 0.46 if aim_on_camp else aim

func shot_input() -> Dictionary:
	return {"aim_world":shot_target(), "aim_mining":aim_mining,
		"aim_yaw":actor.rotation.y, "input_usec":firing_press_us, "aim_scouted":aim_visible}


func held_fire_aim(pos: Vector3) -> Dictionary:
	# Controlled replays can provide an already resolved aim without a mouse event.
	if not fire_pointer.is_finite():
		return shot_input() if aim_available else {"input_usec": firing_press_us}
	var world_space := field_pointer_available(fire_pointer)
	if world_space:
		update_aim(fire_pointer)
		if aim_available:
			update_actor_aim(pos)
			last_fire_aim = shot_input()
	var valid := aim_available if world_space else not last_fire_aim.is_empty()
	if observer and observer.feel_enabled:
		var scouted := valid and bool(last_fire_aim.get("aim_scouted", false))
		var route := Vector2i(int(world_space), int(scouted) if valid else -1)
		if route != last_fire_route:
			last_fire_route = route
			observer.record_feel("fire_pointer_route", {"owner": "WORLD_HELD", "world_space": world_space,
				"aim_scouted": scouted, "screen": [fire_pointer.x, fire_pointer.y]})
	return last_fire_aim if valid else {}

func configure_field_camera(pitch: float, yaw: float, perspective: bool) -> void:
	field_camera_yaw = yaw
	offsets = Vector3(0.0, FIELD_VIEW_HEIGHT, FIELD_VIEW_HEIGHT / tan(deg_to_rad(pitch))).rotated(Vector3.UP, deg_to_rad(yaw))
	field_camera_focus_offset = FIELD_VIEW_LOOK_NORTH.rotated(Vector3.UP, deg_to_rad(yaw))
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.size = FIELD_VIEW_WIDTH
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE if perspective else Camera3D.PROJECTION_ORTHOGONAL
	if perspective:
		camera.fov = rad_to_deg(2.0 * atan(FIELD_VIEW_WIDTH / (2.0 * offsets.length())))
	var focus := actor.position + field_camera_focus_offset
	camera.position = focus + offsets
	camera.look_at(focus, Vector3.UP)
	# 记录基准俯仰角。狙击顶镜头会在此基础上叠加偏置，
	# 每帧必须**设置**回基准 + 偏置，不能累加，否则俯仰会永久漂走。
	field_camera_pitch = camera.rotation.x
	aim_tick = -1

func screen_direction(direction: Vector2) -> Vector3:
	return Vector3(direction.x, 0.0, direction.y).rotated(Vector3.UP, deg_to_rad(field_camera_yaw))

func update_field_camera(delta: float, mouse: Vector2, pointer_in_field: bool) -> void:
	var desired := Vector3.ZERO
	if pointer_in_field:
		var frame := get_viewport().get_visible_rect()
		var neutral := camera.unproject_position(camera.position - offsets - field_camera_focus_offset)
		var displacement := (mouse - neutral) / maxf(frame.size.x * 0.5, 1.0)
		var distance := displacement.length()
		if distance > 0.12:
			var strength := smoothstep(0.12, 0.72, distance) * FIELD_LOOK_AHEAD
			desired = screen_direction(displacement) * (strength / distance)
	var response := FIELD_LOOK_RESPONSE if pointer_in_field else FIELD_LOOK_RETURN
	camera_lead = camera_lead.lerp(desired, 1.0 - exp(-response * delta))
	if camera_lead.distance_squared_to(desired) < 0.000004:
		camera_lead = desired
	var camera_base := _field_camera_follow.smooth_follow(actor.position, delta, paused_sim)
	# Apply a short translation to the rendered camera before sampling the pointer.
	# Construction, menus and pause use the resting camera transform.
	_field_shake.advance(delta)
	var shake := _field_shake.offset() * 0.55 if pointer_in_field and mode == "fire" else Vector3.ZERO
	camera.position = camera_base + field_camera_focus_offset + camera_lead + offsets + shake
	# 俯仰偏置（狙击顶镜头）只改相机朝向，不动位置，也不影响瞄准点。
	#
	# 必须**设置**而不是累加 —— 相机的基准朝向只在 configure_field_camera 算一次，
	# 每帧累加会让俯仰一路漂走再也回不来。
	var bias := deg_to_rad(_field_shake.pitch_bias)
	if not is_equal_approx(bias, 0.0):
		camera.rotation.x = field_camera_pitch + bias
	elif not is_equal_approx(camera.rotation.x, field_camera_pitch):
		camera.rotation.x = field_camera_pitch
	# 滚转（roll）来自震动的横向分量。只改相机朝向，不动位置。
	# 低震动模式下 FieldShake.roll() 恒为 0，这里仍然赋值以保持状态同步。
	camera.rotation.z = _field_shake.roll()

func update_actor_aim(pos: Vector3) -> void:
	var target := shot_target()
	var revision: int = world.terrain_revision
	if mode == "fire":
		var weapon: String = combat.equipped_weapon_id(run, combat.weapon_record(run))
		if shot_preview.is_empty() or preview_origin != pos or preview_target != target or preview_revision != revision \
				or preview_weapon != weapon or preview_mining != aim_mining:
			if preview_weapon != weapon:
				Art.set_weapon(actor, weapon)
			shot_preview = combat.preview_player_shot(run, target, actor.rotation.y, aim_mining)
			preview_origin = pos
			preview_target = target
			preview_revision = revision
			preview_weapon = weapon
			preview_mining = aim_mining
		var direction: Vector3 = shot_preview.get("direction", Vector3.ZERO)
		if Vector2(direction.x, direction.z).length_squared() > 0.0001:
			actor.rotation.y = atan2(-direction.x,-direction.z)
	else:
		var facing := Vector3(aim.x-pos.x,0,aim.z-pos.z)
		if facing.length_squared()>0.001: actor.rotation.y=atan2(-facing.x,-facing.z)

func _process(delta:float) -> void:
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
	var velocity := (pos - previous_player_position) * 100.0 if not paused_sim else Vector3.ZERO
	actor.position = pos if paused_sim else previous_player_position.lerp(pos, Engine.get_physics_interpolation_fraction())
	var mouse := fire_pointer if firing and fire_pointer.is_finite() else get_viewport().get_mouse_position()
	var pointer_in_field := field_pointer_available(mouse)
	update_field_camera(delta, mouse, pointer_in_field)
	world.update_foreground_view(camera, pos, delta)
	var terrain_view: Node = world.get_node_or_null("Terrain")
	if terrain_view != null:
		terrain_view.update_office_occlusion(camera, actor.position, combat.visuals.occlusion_targets, delta)
	if pointer_in_field:
		update_aim(mouse)
		if aim_available: update_actor_aim(pos)
	elif not firing:
		aim_tick=-1
	var presentation_time := (float(run.tick) + (Engine.get_physics_interpolation_fraction() if not paused_sim else 0.0)) * 0.01
	# 顶枪与套筒后退必须作为**参数**传给 pose_device ——
	# pose_device 每帧硬写 mount.rotation，事后累加会被下一帧抹掉，
	# 表现为开火只闪现一帧，或者回位时把瞄准角一起减掉。
	var recoil_kick := Vector2.ZERO
	var recoil_travel := 0.0
	if is_instance_valid(field_feedback) and field_feedback.has_method("recoil_pose"):
		var pose: Dictionary = field_feedback.recoil_pose()
		recoil_kick = pose.get("kick", Vector2.ZERO)
		recoil_travel = float(pose.get("travel", 0.0))
	Art.pose_device(actor, camera, presentation_time, recoil_kick, recoil_travel)
	if not paused_sim:
		Art.pose_movement(actor, velocity, presentation_time)
	update_build_views(pointer_in_field)
	var held_over_hud: bool = firing and not last_fire_aim.is_empty() and not hud.panels.visible and not hud.blocks_world_shortcuts()
	update_range_reticle(pointer_in_field or held_over_hud, pos, delta)
	landing_ring.visible=false
	hold_boundary.visible=false
	helicopter.visible=false
	if not events.s.landing.is_empty():
		var l:Array=events.s.landing
		var c:=Vector2i(int(l[0]),int(l[1]))
		landing_ring.position=world.center(c)+Vector3.UP*.05
		landing_ring.visible=world.is_cell_visible(c)
		hold_boundary.visible=landing_ring.visible and events.s.flight=="DEFENDING"
		if hold_boundary.visible: hold_boundary.position=landing_ring.position
		helicopter.position=landing_ring.position
		helicopter.visible=landing_ring.visible and events.s.flight=="BOARDING_WINDOW"
		if helicopter.visible: helicopter.get_child(1).rotation.y=run.tick*0.16
	if capture: capture.field_view_us+=Time.get_ticks_usec()-view_started

func _physics_process(_delta:float) -> void:
	if phase!="FIELD" or paused_sim or warming_frames>0: return
	var start_us:int=capture.begin_rule_step() if capture else 0
	var before := int(run.tick)
	physics_step()
	# Safe construction moves the player in fixed steps without advancing the combat clock.
	if capture and int(run.tick) != before:
		capture.record_rule_step(int(run.tick), start_us, Time.get_ticks_usec())

func physics_step() -> void:
	if construction_active and construction_blocked():
		_exit_construction_for_combat()
	if not construction_active:
		run.tick=int(run.tick)+1
	var dir:=Vector2(Input.get_axis(&"move_left",&"move_right"),Input.get_axis(&"move_up",&"move_down"))
	var modal: bool = hud.blocks_world_shortcuts()
	if suppress_held:
		if dir==Vector2.ZERO and not Input.is_action_pressed(&"fire") and not Input.is_action_pressed(&"interact"):
			suppress_held=false
		dir=Vector2.ZERO
	if modal: dir=Vector2.ZERO
	var pos:=point(run.player)
	previous_player_position=pos
	if not dir.is_zero_approx():
		var speed := BASE_MOVE_SPEED + MOVE_SPEED_PER_LEVEL * int(run.get("stats", {}).get("movement", 0))
		var move := screen_direction(dir.normalized()) * speed * CombatScript.Rules.TICK_SECONDS
		var moved := false
		for change in [Vector3(move.x,0,0),Vector3(0,0,move.z)]:
			var next:Vector3=pos+change
			if world.can_move(pos,next,combat.Rules.PLAYER_RADIUS) and not combat.blocks_movement(pos,next):
				next.y=world.height_at(next)
				moved=moved or next!=pos
				pos=next
		run.player=coords(pos)
		if moved and not guide_moved:
			guide_moved=true
			Guide.record(profile,"move")
	var travelled := pos.distance_to(previous_player_position)
	if travelled > 0.0:
		one_shots.move_listener(pos)
	var steps_allowed: bool = not paused_sim and not hud.blocks_field_footsteps()
	var nav_start:int=Time.get_ticks_usec() if capture else 0
	world.tick_navigation()
	world.tick_visibility(pos,vision_radius(),run.tick)
	if capture: capture.last_nav+=Time.get_ticks_usec()-nav_start
	if construction_active:
		one_shots.footstep_distance(travelled, steps_allowed and float(run.hp) > 0.0)
		run.aim=coords(aim)
		return
	var combat_start:int=Time.get_ticks_usec() if capture else 0
	var fire_allowed: bool = mode == "fire" and not modal and not hud.panels.visible and not transition_active
	var intent: Dictionary = {}
	if fire_allowed:
		# Live holds sample this step's pointer. A completed short tap keeps its own point.
		intent = held_fire_aim(pos) if firing else pending_shot
	elif firing or not pending_shot.is_empty():
		clear_fire_input()
	var input := {"fire":not intent.is_empty(), "reload":reload_pressed}
	input.merge(intent)
	pending_shot.clear()
	run.aim=coords(aim)
	combat.step(run, input)
	one_shots.footstep_distance(travelled, steps_allowed and float(run.hp) > 0.0)
	if capture: capture.last_combat+=Time.get_ticks_usec()-combat_start
	if events.s.demon=="LANDING": check_demon_entrance(pos)
	if not run.get("combat_drops",[]).is_empty(): growth.receive_drops(run,profile)
	if run.tick>=alert_until and alert_priority>0:
		hud.set_alert("")
		alert_priority=0
		_active_alert.clear()
	var alert:Dictionary=combat.pop_alert(alert_priority+1 if alert_priority>0 else 0)
	if not alert.is_empty() and alert.kind != "gain":
		alert_priority=int(alert.priority)
		alert_until=run.tick+200
		_active_alert = alert
		relocalize_active_alert()
		if alert.kind in ["wall_under_attack", "tower_under_attack", "raid_departed", "raid_alerted", "ranged_windup"]:
			guide_threat_until = run.tick + 800
	if float(run.hp)<previous_hp:
		hud.hit_flash()
	if run.tick%10==0:
		field_feedback.refresh_ground()
		if int(run.get("ledger",{}).get("gain.production",0))>0:
			Guide.record(profile,"income")
	previous_hp=float(run.hp)
	reload_pressed=false
	if run.get("camp_destroyed",false) and events.s.camp_tick==-1:
		events.camp_fell(run.tick)
		Guide.record(profile,"camp")
	var dist:=landing_distance(pos)
	var held:bool=Input.is_action_pressed(&"interact") and not suppress_held and not modal and not hud.panels.visible
	var wounded:bool=run.get("hit_tick",-1)==run.tick
	var previous_board:=int(events.s.board)
	var effects:Array[String]=events.step(run.tick,dist,wounded,run.hp>0,held)
	if previous_board>0 and int(events.s.board)==0 and events.s.flight=="BOARDING_WINDOW" and run.hp>0:
		var reason:=OfficeText.line("受伤") if wounded else (OfficeText.line("离开核心") if dist>EventScript.BOARD_RADIUS else OfficeText.line("松开按键"))
		hud.notify(OfficeText.format("登机中断 · %s，重新长按 %s", [reason, action_caption(&"interact")]))
	for effect in effects:
		if capture: capture.mark("event "+effect)
		match effect:
			"death":
				one_shots.player_damaged(0.0)
				transition("DEATH_COMMIT_PENDING")
			"extract":
				Guide.record(profile,"board")
				transition("EXTRACT_COMMIT_PENDING")
			"warning":
				var sites:Array=world.demon_spawn_cells(world.cell_at(pos),pos)
				if not sites.is_empty():
					var c:Vector2i=sites[0]
					events.s.warning_cell=[c.x,c.y]
				combat.alert(run,"demon_warning",world.center(sites[0]) if not sites.is_empty() else pos,OfficeText.line("天魔正在降临 · 留意外围预警"))
			"demon":
				if not events.s.warning_cell.is_empty():
					var c:Array=events.s.warning_cell
					combat.spawn_wave("demon",1,world.center(Vector2i(int(c[0]),int(c[1]))))
				else:
					events.s.demon="WAIT"
					events.s.due=int(run.tick)+100
			"arrived":
				hud.clear_notice()
				combat.alert(run,"evacuation_arrived",world.center(Vector2i(events.s.landing[0],events.s.landing[1])),OfficeText.line("直升机已抵达 · 到落点长按 %s 登机") % action_caption(&"interact"))
			"aborted": combat.alert(run,"evacuation_aborted",pos,OfficeText.line("本次航班已中止 · 回到落点使用新信号弹"))

func check_demon_entrance(pos:Vector3) -> void:
	var wave:Dictionary=combat.wave_status("demon")
	if wave.get("spawned",0)>=1:
		events.confirm_demon_birth()
		combat.alert(run,"demon_landed",world.center(wave.cell),OfficeText.line("天魔已落地 · 它也会攻击营地部队"))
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
			combat.alert(run,"demon_warning",world.center(cell),OfficeText.line("原入口受阻 · 天魔将在五秒后由 %d, %d 进入") % [cell.x,cell.y])
			if capture: capture.mark("demon entry redirected")
			return

func result(ok:bool,message:String) -> Dictionary:
	return {"ok":ok,"message":message}

func make_debrief(state:Dictionary,receipt:Dictionary,field_items:Array[Dictionary]) -> String:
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
	var lines:=PackedStringArray()
	lines.append(OfficeText.line("地形种子 %d   ·   第 %d 阶") % [int(state.get("map_seed",state.seed)),int(state.tier)])
	lines.append(OfficeText.line("远征用时 %d 分 %02d 秒   ·   结余 %d 金") % [int(state.tick)/6000,(int(state.tick)/100)%60,int(state.gold)])
	lines.append(OfficeText.line("总收入 %d 金   ·   总支出 %d 金") % [incoming,outgoing])
	lines.append(OfficeText.line("首次破墙 %s") % (OfficeText.line("%d 分 %02d 秒") % [breach/6000,(breach/100)%60] if breach>=0 else OfficeText.line("未发生")))
	lines.append(OfficeText.line("阵地损失   ")+(OfficeText.line("、").join(lost) if not lost.is_empty() else OfficeText.line("无")))
	lines.append(OfficeText.line("实战塔型   ")+(OfficeText.line("、").join(built) if not built.is_empty() else OfficeText.line("无")))
	var fields := ExpeditionReceipt.item_counts(field_items)
	if receipt.is_empty():
		lines.append(OfficeText.line("遗失的随身物资   ")+debrief_counts(fields))
		lines.append(OfficeText.line("此前归档的知识与留在安全屋的库存可在整备时使用。"))
	else:
		var names:Array=receipt.get("returned",[])
		lines.append(OfficeText.line("本次带回   ")+(OfficeText.line("、").join(names) if not names.is_empty() else OfficeText.line("无")))
		lines.append(OfficeText.line("新归档知识   ")+debrief_counts(receipt.get("new_knowledge",{})))
		lines.append(OfficeText.line("留在前线   ")+debrief_counts(fields))
		var staged:Array=receipt.get("staged",[])
		if not staged.is_empty():
			lines.append(OfficeText.line("仓库空间不足 · %d 件待整理") % staged.size())
	return "\n".join(lines)

func debrief_counts(items:Dictionary) -> String:
	var labels := PackedStringArray()
	for id: String in items:
		var count := int(items[id])
		labels.append("%s ×%d" % [Content.label(id),count] if count>1 else Content.label(id))
	return OfficeText.line("、").join(labels) if not labels.is_empty() else OfficeText.line("无")

func perform(action:String,payload:Dictionary={}) -> Dictionary:
	var placing: bool = action in ["build_tower","build_base","build_wall"]
	if placing: last_build_cell=Vector2i(-1,-1)
	var item_kind:String=run.get("items",{}).get(payload.get("id",payload.get("item_id","")),{}).get("kind","") if action=="item_use" else ""
	var reply:Dictionary=dispatch(action,payload.duplicate())
	if capture and reply.get("ok",false): capture.mark(action)
	var message:String=str(reply.get("message",reply.get("reason","")))
	if not message.is_empty(): hud.notify(message)
	if reply.get("boarding",false): return reply
	if phase=="FIELD" and reply.get("ok",false):
		if placing: last_build_cell=payload.get("cell",selected)
		var delivery_items: Array = reply.get("delivery_items", [])
		if not delivery_items.is_empty() and hud.has_method("show_delivery"):
			hud.show_delivery(String(delivery_items[0]))
		if action in ["weapon_slot","item_equip","item_unequip","item_drop","item_discard"] and is_instance_valid(actor):
			Art.set_weapon(actor,str(combat.weapon_data(run).id))
		if placing or action=="item_use": field_feedback.sound("build")
		match action:
			"build_tower": Guide.record(profile,"tower")
			"build_wall": Guide.record(profile,"wall")
			"build_base": Guide.record(profile,"base")
			"radio": Guide.record(profile,"radio")
			"recover": Guide.record(profile,"recovered")
			"research_choose":
				Guide.record(profile,"research")
				field_feedback.sound("research")
			"item_use":
				if item_kind=="module":
					for structure:Dictionary in combat.structures.by_id.values():
						if not structure.get("groups",{}).is_empty():
							Guide.record(profile,"element")
							break
				elif item_kind=="form": Guide.record(profile,"refit")
				elif item_kind in ["base", "tower", "wall"]: Guide.record(profile, item_kind)
	if is_instance_valid(hud.panels) and hud.panels.visible: hud.panels.refresh()
	return reply

func dispatch(action:String,payload:Dictionary) -> Dictionary:
	if closing_after_save: return result(false,OfficeText.line("正在保存并退出"))
	if arrival_frame>=0: return result(false,OfficeText.line("正在进入下一片矿区"))
	if transition_active: return result(false,OfficeText.line("正在保存转场进度"))
	if not writable: return result(false,OfficeText.line("档案只读 · 请先关闭其他游戏窗口，或恢复备份"))
	if (not pending.is_empty() or str(resume_data.get("phase","")).ends_with("_COMMIT_PENDING")) and action not in ["deploy","resume","archive_export"]:
		return result(false,OfficeText.line("有一笔转场正在提交，请先继续并完成结算"))
	if action=="option":
		var key:String=payload.get("key","")
		if not profile.has("options"): profile.options={}
		var value:Variant=payload.get("value",false)
		if key=="ui_scale":
			if not value is float and not value is int: return result(false,OfficeText.line("界面缩放只支持 100%、125% 或 150%"))
			if float(value) not in [1.0,1.25,1.5]: return result(false,OfficeText.line("界面缩放只支持 100%、125% 或 150%"))
			profile.options[key]=float(value)
		elif key in ["master_volume","sfx_volume"]:
			if not value is float and not value is int: return result(false,OfficeText.line("音量值无效"))
			profile.options[key]=clampi(int(value),0,100)
		elif key in ["low_flash","low_shake","sparse_text","large_text","skip_guide"]:
			profile.options[key]=bool(value)
		else: return result(false,OfficeText.line("未知设置"))
		if key=="skip_guide":
			profile.skip_guide=profile.options[key]
		hud.apply_options()
		sync_combat_options()
		apply_audio_options()
		if phase!="FIELD" and resume_data.get("phase","")!="FIELD": save_now()
		return result(true,"")
	if action in ["resume","deploy"] and pending!="":
		transition(pending)
		return result(transition_active,"")
	if action=="resume" or (action=="deploy" and resume_data.get("phase","") in ["FIELD","EXTRACT_COMMIT_PENDING","TRANSIT_COMMIT_PENDING","DEATH_COMMIT_PENDING","ARRIVAL"]):
		resume_saved()
		return result(true,"")
	if action=="deploy":
		if phase=="FIELD": return result(false,OfficeText.line("远征已开始"))
		if not growth.visible_staging(profile).is_empty(): return result(false,OfficeText.line("请先整理结算暂存"))
		if phase=="RESULT" or run.get("expedition_id","")=="":
			var entered:=str(payload.get("seed","")).strip_edges()
			if entered!="" and not entered.is_valid_int(): return result(false,OfficeText.line("种子须为整数，或留空随机"))
			if entered!="" and (int(entered)<-2147483648 or int(entered)>4294967295): return result(false,OfficeText.line("请输入 32 位地形种子"))
			fresh_run(int(entered) if entered!="" else randi())
		else: growth.setup(run,profile)
		enter_field()
		return result(save_now(),"")
	if action=="prepare_next":
		if phase!="RESULT" and not (phase=="SHELTER" and run.is_empty()): return result(false,OfficeText.line("已有正在进行的远征"))
		var value:String=str(payload.get("seed","")).strip_edges()
		if value!="" and (not value.is_valid_int() or int(value)<-2147483648 or int(value)>4294967295): return result(false,OfficeText.line("请输入 32 位地形种子"))
		var old:Dictionary=state_dict().duplicate(true)
		fresh_run(int(value) if value!="" else randi())
		phase="SHELTER"
		summary=OfficeText.line("第一阶出击准备 · 可从仓库取回装备")
		run.summary=summary
		if not save_now():
			phase=old.phase
			run=old.run
			profile=old.profile
			return result(false,OfficeText.line("整备写入失败，可重试"))
		hud.sync()
		return result(true,"")
	if action=="pause" and phase=="FIELD":
		if construction_active:
			select_mode("fire")
		paused_sim=not paused_sim
		clear_input()
		hud.sync()
		return result(true,"")
	if action in ["save","save_exit"]:
		if phase!="FIELD": return result(false,OfficeText.line("没有正在进行的远征"))
		if not save_now(): return result(false,OfficeText.line("保存失败，仍停留在原处"))
		if action=="save_exit":
			discard_scene()
			phase="SHELTER"
			paused_sim=false
			summary=OfficeText.line("前线检查点已保存 · 可继续远征")
			hud.sync()
		return result(true,OfficeText.line("已保存"))
	if action=="abandon":
		if phase=="FIELD" or not resume_data.get("run",{}).is_empty() and phase!="RESULT":
			if phase!="FIELD" and resume_data.get("phase","")=="FIELD": resume_saved()
			run.end_reason=OfficeText.line("主动结束远征")
			transition("DEATH_COMMIT_PENDING")
			return result(true,"")
		return result(false,OfficeText.line("暂无进行中的远征"))
	if paused_sim: return result(false,OfficeText.line("暂停中"))
	if action=="skip_guide":
		profile.skip_guide=true
		if not profile.has("options"): profile.options={}
		profile.options.skip_guide=true
		return result(true,OfficeText.line("已跳过新手引导"))
	if action=="legacy_select" and phase=="RESULT":
		var before:Dictionary=profile.duplicate(true)
		var choice:Dictionary=growth.command(action,payload,run,profile)
		if choice.get("ok",false) and not save_now():
			profile=before
			return result(false,OfficeText.line("传承写入失败，可重试"))
		hud.sync()
		return choice
	if action=="archive_export":
		var export_data:=state_dict() if phase=="FIELD" or not pending.is_empty() or resume_data.is_empty() else resume_data
		return storage.export_state(str(payload.path),export_data)
	if action=="archive_import":
		if phase=="FIELD": return result(false,OfficeText.line("请先保存并返回准备页"))
		var inspected:Dictionary=storage.inspect_import(str(payload.path))
		if not inspected.get("ok",false) or not payload.get("confirm",false): return inspected
		if payload.get("digest","")!=inspected.get("digest",""):
			return result(false,OfficeText.line("文件在预览后发生变化，请重新预览"))
		var installed:Dictionary=storage.install_import(inspected)
		if installed.get("ok",false): resume_saved()
		return installed
	if phase!="FIELD":
		if action in ["item_take","item_store","item_move","item_equip","item_unequip","item_discard","item_expand","shelter_upgrade_weapon","shelter_heal","shelter_repair","staging_take","staging_discard"]:
			if resume_data.get("phase","")=="FIELD": return result(false,OfficeText.line("请先继续已保存的前线远征"))
			var previous_run:=run.duplicate(true)
			var previous_profile:=profile.duplicate(true)
			var outcome:Dictionary=growth.command(action,payload,run,profile)
			if outcome.get("ok",false) and not save_now():
				run=previous_run
				profile=previous_profile
				growth.setup(run,profile)
				return result(false,OfficeText.line("写入失败，仓库操作已撤回"))
			return outcome
		return result(false,OfficeText.line("请先出击"))
	var cell:Vector2i=payload.get("cell",selected)
	var pos:=point(run.player)
	match action:
		"explosive_target":
			var thrown:Dictionary=combat.command("throw_explosive",cell,run)
			if thrown.get("ok",false): select_mode("fire")
			return thrown
		"lookout_target":
			if not world.inside(lookout_source) or not world.inside(cell): return result(false,OfficeText.line("请选择照明落点"))
			var flare:Dictionary=combat.structures.illuminate(lookout_source,world.center(cell),run)
			if flare.get("ok",false): select_mode("fire")
			return flare
		"build_tower","build_wall","build_base","recover","toggle_door","activate_boss","throw_explosive","lookout":
			var extension: Vector2i = payload.get("extension", wall_extension)
			return combat.command(action, cell, run, extension)
		"weapon_slot":
			var slot:=int(payload.get("slot",1))
			var id:String=str(run.get("equipped",{}).get(str(slot),""))
			if id=="": return result(false,OfficeText.line("该武器槽为空"))
			run.weapon_slot=slot
			run.weapon=run.items[id].content_id
			return result(true,"")
		"radio":
			if not near_base(): return result(false,OfficeText.line("到完好的基地旁使用电台"))
			if not events.s.event_id.is_empty(): return result(false,OfficeText.line("落点已标记在小地图"))
			var options:Array=world.landing_candidates(pos)
			if options.is_empty(): return result(false,OfficeText.line("暂无合法落点"))
			var chosen:Vector2i=options[rng.randi_range(0,options.size()-1)]
			if not world.reserve_landing(chosen): return result(false,OfficeText.line("该处核心被占用"))
			events.s.landing_rng=str(rng.state)
			events.radio([chosen.x,chosen.y])
			combat.spawn_wave("pioneer",events.PIONEERS,world.center(chosen))
			return result(true,OfficeText.line("已接通 · 前往小地图金圈，使用信号弹"))
		"signal":
			if not events.can_signal(): return result(false,OfficeText.line("先到基地呼叫，或等待本次航班"))
			var l:Array=events.s.landing
			var centre:Vector3=world.center(Vector2i(int(l[0]),int(l[1])))
			if pos.distance_to(centre)>EventScript.SIGNAL_RADIUS: return result(false,OfficeText.line("到落点核心使用信号弹"))
			var flare_id := ""
			for item in run.get("items",{}).values():
				if item.content_id=="item.signal" and growth.item_available(run,item.id):
					flare_id=item.id
					break
			if flare_id.is_empty(): return result(false,OfficeText.line("需要信号弹 · 基地制造 5 金"))
			var first:bool=events.s.first_signal < 0
			if not growth.consume(run,flare_id): return result(false,OfficeText.line("信号弹已不可用"))
			events.signal_flare(run.tick)
			Guide.record(profile,"defend")
			if first:
				combat.release_garrison(centre)
				combat.spawn_wave("main",events.MAIN_WAVE,centre)
			return result(true,OfficeText.line("坚守 120 秒 · 离开防区最多 10 秒"))
		"abort_flight":
			if events.s.flight not in ["DEFENDING","BOARDING_WINDOW"]: return result(false,OfficeText.line("暂无进行中的航班"))
			events.abandon_flight()
			return result(true,OfficeText.line("本次航班已中止"))
		"interact":
			return interact(pos,cell)
		"collect_nearby":
			return collect_visible(pos)
		"item_use","item_detach":
			return use_card(action,payload,cell)
		"container_place":
			if payload.has("screen_position"):
				var screen:Vector2=payload.screen_position
				var hit := pointer_surface(screen, "ground")
				if not hit.is_finite(): return result(false,OfficeText.line("请选择附近可见空地"))
				cell=world.cell_at(hit)
			if not world.inside(cell) or not world.is_walkable(cell) or not world.building_at(cell).is_empty() or not accessible_point(pos,world.center(cell),1.8):
				return result(false,OfficeText.line("箱子需要放在身边可到达的空地上"))
			payload.position=coords(world.center(cell))
	var base_needed:bool=action=="research_buy" or (action=="craft" and Content.CONSUMABLES.has(payload.get("id","")))
	if base_needed:
		if not near_base(): return result(false,OfficeText.line("请靠近完好的基地"))
		var delivery:=base_delivery(pos)
		payload.base_available=true
		if delivery.is_finite(): payload.base_position=coords(delivery)
		elif action!="research_buy": return result(false,OfficeText.line("基地附近没有可达交付点，请腾出空地"))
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
	# 减少屏幕震动：创伤值按比例缩减并完全关闭 roll（防晕眩）。
	_field_shake.set_accessible(opts.get("low_shake",false))
	if is_instance_valid(field_feedback) and field_feedback.has_method("apply_options"):
		field_feedback.apply_options()

## 累加一次镜头震动。amount 为 0..1 的创伤值。
func add_shake(amount: float) -> void:
	_field_shake.add(amount)


## 设置一次相机俯仰偏置（度）。狙击开火时顶一下镜头。
##
## 它只改相机朝向，**不**改弹道 —— 点击射击契约要求瞄准点与命中点一致。
func add_shake_pitch(degrees: float) -> void:
	_field_shake.set_pitch_bias(degrees)


func apply_audio_options() -> void:
	var opts: Dictionary=profile.get("options",{})
	var volume:=clampf(float(opts.get("master_volume",100))/100.0,0.0,1.0)
	AudioServer.set_bus_mute(0,volume==0.0)
	AudioServer.set_bus_volume_db(0,linear_to_db(maxf(volume,0.0001)))
	one_shots.set_sfx_gain(clampf(float(opts.get("sfx_volume", 100.0)) * 0.01, 0.0, 1.0))

func landing_distance(pos:Vector3) -> float:
	var landing:Array=events.s.landing
	if landing.is_empty(): return INF
	return pos.distance_to(world.center(Vector2i(int(landing[0]),int(landing[1]))))

func interact(pos:Vector3,cell:Vector2i) -> Dictionary:
	if events.s.flight=="BOARDING_WINDOW" and landing_distance(pos)<=EventScript.BOARD_RADIUS:
		return {"ok":true,"boarding":true,"message":OfficeText.line("登机核心 · 长按 %s %d 秒") % [
			action_caption(&"interact"),EventScript.BOARD_TICKS/Engine.physics_ticks_per_second]}
	if pos.distance_to(world.north_position())<=1.6:
		if not run.get("camp_destroyed",false): return result(false,OfficeText.line("北站关闭 · 先摧毁本图敌营"))
		if int(run.tier)>=3: return result(false,OfficeText.line("第三阶已是终点 · 请呼叫直升机带回物资"))
		transition("TRANSIT_COMMIT_PENDING")
		return result(true,OfficeText.line("准备前往下一阶 · 新发现随身保留，本次未归档"))
	if events.can_signal():
		if landing_distance(pos)<=EventScript.SIGNAL_RADIUS:
			return dispatch("signal",{})
	var loot:Dictionary=collect_visible(pos)
	if loot.get("ok",false): return loot
	if world.is_cell_visible(cell):
		var structure:Dictionary=combat.structure_at(cell)
		if structure.get("form","")=="form.lookout":
			lookout_source=cell
			select_mode("lookout_target")
			return result(true,OfficeText.line("瞭望塔已选中 · 点击射程内的目标地面投射照明"))
		if structure.get("kind","")=="wall" and world.can_reach_near(pos,cell):
			return combat.command("toggle_door",cell,run)
	for site in world.poi_sites():
		if not Content.site_available(site) or run.consumed_sites.has(site.id) or not world.is_cell_visible(site.cell): continue
		if not accessible_point(pos,world.center(site.cell),1.65): continue
		if str(site.kind).contains("boss") or str(site.kind).contains("warden"):
			return combat.command("activate_boss",site.cell,run)
		var rewards:Array=site.get("reward_ids",[]).duplicate()
		if site.kind=="armory": rewards.append("item.smg_ammo")
		rewards.append_array(GrowthScript.weapon_rewards_for_site(String(site.id)))
		var first_component := rewards.size()
		rewards.append_array(Content.component_rewards_for_site(String(site.id)))
		if rewards.is_empty(): continue
		for i in rewards.size():
			var reward: String = rewards[i]
			if not Content.content_available(reward) or (i >= first_component and Content.part_archived(profile, reward)): continue
			var rarity:int=Content.reward_rarity(reward,int(site.get("zone",1)))
			growth.add_drop(run,{"content_id":reward,"source_id":"%s/%s/%d" % [run.map_instance_id,site.id,i],"rarity":rarity,"position":coords(world.center(site.cell))})
		run.consumed_sites[site.id]=true
		world.set_poi_consumed(site.id,true)
		collect_visible(pos)
		return result(true,OfficeText.line("物资已开启 · 背包放不下的物品留在原地"))
	if near_base():
		hud.open_panel("workshop")
		return result(true,"")
	if world.inside(cell): return combat.command("interact",cell,run)
	return result(false,OfficeText.line("靠近物资、基地或北站，再按 E"))

func accessible_point(from:Vector3,to:Vector3,radius:float) -> bool:
	return from.distance_squared_to(to)<=radius*radius and absf(from.y-to.y)<=0.8 and world.is_position_visible(to) and world.clear_ray(from+Vector3.UP*.39,to+Vector3.UP*.39)

func collect_visible(pos:Vector3) -> Dictionary:
	var ids:Array[String]=[]
	for it in run.items.values():
		if Content.item_available(it) and it.location in ["ground","container_ground"] and accessible_point(pos,point(it.position),1.8): ids.append(it.id)
	var reply: Dictionary = growth.command("collect_nearby",{"item_ids":ids},run,profile)
	if reply.get("ok", false):
		if is_instance_valid(field_feedback): field_feedback.sound("pickup")
		if is_instance_valid(actor): Art.set_weapon(actor, str(combat.weapon_data(run).id))
		if capture: capture.mark("item pickup committed")
		if run.get("discovered", {}).keys().any(Content.content_available): Guide.record(profile, "blueprint")
	return reply

func guide_soil_hit(_cell: Vector2i, destroyed: bool) -> void:
	Guide.record(profile,"mine_hit")
	if destroyed: Guide.record(profile,"ore")

func use_card(action:String,payload:Dictionary,cell:Vector2i) -> Dictionary:
	if payload.has("screen_position"):
		var screen:Vector2=payload.screen_position
		var target := pointer_surface(screen, "item")
		if not target.is_finite(): return result(false,OfficeText.line("请选择可见地面"))
		cell=world.cell_at(target)
	var item:Dictionary=run.get("items",{}).get(payload.get("id",payload.get("item_id","")),{})
	if item.get("kind")=="explosive" and action=="item_use":
		if not world.is_explored(cell): return result(false,OfficeText.line("炸药只能投向已探索区域"))
	elif not world.is_cell_visible(cell): return result(false,OfficeText.line("目标不在视野内"))
	payload.cell=cell
	if combat.has_method("use_item"): return combat.use_item(action,payload,run,profile)
	return result(false,OfficeText.line("此物品不能在这里使用"))

func seconds_left(ticks: int) -> int:
	return maxi(0,ceili(float(ticks)/Engine.physics_ticks_per_second))

func objective_view() -> Dictionary:
	if phase!="FIELD" or events.s.is_empty() or not is_instance_valid(world):
		return Guide.hint("", "")
	var s: Dictionary=events.s
	var clock:=int(run.tick)
	var position:=point(run.player)
	var distance:=landing_distance(position)
	var objective: Dictionary
	match str(s.flight):
		"DEFENDING":
			var hold:=float(s.hold)/EventScript.HOLD_TICKS
			if int(s.outside)>0:
				objective=Guide.hint(OfficeText.line("返回守点区"),OfficeText.line("守点暂停 · 还可在 %d 秒内返回") % seconds_left(EventScript.RETURN_TICKS-int(s.outside)),hold)
			else:
				objective=Guide.hint(OfficeText.line("守住撤离区"),OfficeText.line("直升机抵达前还需守 %d 秒") % seconds_left(EventScript.HOLD_TICKS-int(s.hold)),hold)
		"BOARDING_WINDOW":
			var key:=action_caption(&"interact")
			var remaining:=seconds_left(int(s.window_end)-clock)
			var required:=seconds_left(EventScript.BOARD_TICKS)
			if int(s.board)>0:
				objective=Guide.hint(OfficeText.line("正在登机"),OfficeText.line("继续按住 %s · 窗口剩 %d 秒，受伤或离开核心会中断") % [key,remaining],float(s.board)/EventScript.BOARD_TICKS)
			elif distance<=EventScript.BOARD_RADIUS:
				objective=Guide.hint(OfficeText.line("直升机已抵达"),OfficeText.line("长按 %s %d 秒登机 · 窗口剩 %d 秒") % [key,required,remaining],0.0)
			else:
				objective=Guide.hint(OfficeText.line("到落点登机"),OfficeText.line("前往核心并长按 %s · 窗口剩 %d 秒") % [key,remaining])
		"CALLED","ABORTED":
			var title:=OfficeText.line("撤离位置已标记") if s.flight=="CALLED" else OfficeText.line("航班已中止")
			if s.get("abort_reason") == "left_area":
				title = OfficeText.line("未及时返回守点区")
			elif s.get("abort_reason") == "missed_window":
				title = OfficeText.line("已错过登机窗口")
			var has_flare := has_signal_flare()
			if not has_flare:
				objective=Guide.hint(title,OfficeText.line("先从基地制造并拾取%s信号弹，再到标记的核心。") % (OfficeText.line("新") if s.flight=="ABORTED" else ""))
			elif distance<=EventScript.SIGNAL_RADIUS:
				objective=Guide.hint(title,OfficeText.line("信号弹已备好 · 在核心按 %s 点火") % action_caption(&"signal"))
			else:
				objective=Guide.hint(title,OfficeText.line("信号弹已备好 · 前往标记核心，距此 %d 格") % roundi(distance))
		_:
			if run.get("camp_destroyed",false):
				if int(run.tier)>=3:
					objective=Guide.hint(OfficeText.line("第三阶敌营已清除"),OfficeText.line("北站已到尽头 · 乘直升机带回发现，完成远征"))
				else:
					objective=Guide.hint(OfficeText.line("北站已开放"),OfficeText.line("晋阶保留当次成长与随身物资 · 搭乘直升机才会归档"))
			else:
				var costs:Dictionary=CombatScript.Rules.BUILDINGS
				if not profile.get("skip_guide",false):
					var camp: Dictionary = combat.forces.camp
					var wave := int(camp.get("wave_number", 0))
					if wave > 1 or (wave == 1 and camp.get("phase") == "rest"):
						Guide.record(profile, "first_wave")
					if wave == 1 and camp.get("phase") == "fighting" and not Guide.done(profile, "first_wave"):
						objective = Guide.first_wave_hint(uses_directional_doors())
					elif clock < guide_threat_until and Guide.done(profile,"tower") and not Guide.done(profile,"wall"):
						var tip := OfficeText.line("按 %s 试摆近身围墙。己方塔可以隔墙开火。") % action_caption(&"build_wall")
						if uses_directional_doors():
							tip = OfficeText.line("按 %s 预览办公室门，再按 %s 旋转。让标线横断来路。") % [action_caption(&"build_wall"), action_caption(&"rotate_wall")]
						objective = Guide.hint(OfficeText.line("稳住阵地"), tip, -1.0, "wall")
					else:
						objective = pending_research_hint()
						if objective.is_empty():
							objective=Guide.view(profile,int(run.gold),int(costs.tower.cost),int(costs.base.cost))
						if objective.is_empty(): objective=guide_field_detail()
				if not objective.is_empty(): objective.is_guide=true
				if objective.is_empty():
					objective=Guide.hint(OfficeText.line("开辟路线"),OfficeText.line("毁营解锁北站 · 也可用基地电台提前撤离"))
	var hint_id := str(objective.get("id",""))
	if hint_id != guide_hint_id:
		guide_hint_id = hint_id
		guide_hint_tick = clock
	if not hint_id.is_empty() and clock - guide_hint_tick >= Guide.NUDGE_SECONDS * Engine.physics_ticks_per_second:
		var detail := Guide.nudge(hint_id, uses_directional_doors())
		if not detail.is_empty(): objective.detail=detail
	var event_suffix := ""
	if s.camp_tick>=0 and s.demon=="WAIT":
		event_suffix=OfficeText.line("  ·  天魔 %d 秒后预警") % seconds_left(int(s.due)-clock)
	elif s.demon in ["WARNING","LANDING"]:
		event_suffix=OfficeText.line("  ·  天魔降临预警")
	if not event_suffix.is_empty():
		objective.base_detail=objective.detail
		objective.event_detail=event_suffix.strip_edges().trim_prefix("·").strip_edges()
		objective.detail+=event_suffix
	return objective

func has_signal_flare() -> bool:
	for item: Dictionary in run.get("items", {}).values():
		if item.content_id == "item.signal" and growth.item_available(run, item.id):
			return true
	return false


func boarding_manifest() -> Dictionary:
	return growth.settlement_preview(run, profile, combat.structures.by_id)

func pending_research_hint() -> Dictionary:
	if not near_base():
		return {}
	for pool: Dictionary in run.research.pools.values():
		if not growth.visible_research_choices(pool.pending).is_empty():
			return Guide.hint(OfficeText.line("选择研究结果"), OfficeText.line("这次候选已经付费，可回到研究选择。"), -1.0, "research")
	return {}

func guide_field_detail() -> Dictionary:
	var at_base := near_base()
	if at_base and not Guide.done(profile, "research"):
		var cheapest := -1
		for pool_name: String in Content.POOLS:
			var pool: Dictionary = run.research.pools[pool_name]
			if pool.pending.is_empty():
				var price := growth.research_price(run, pool_name)
				if cheapest < 0 or price < cheapest:
					cheapest = price
		if cheapest >= 0 and int(run.gold) >= cheapest:
			return Guide.research_hint(cheapest)
	if at_base and not Guide.done(profile, "income"):
		return Guide.hint(OfficeText.line("基地开始生产"), OfficeText.line(Guide.BASE_GRANT_NOTE), -1.0, "income")
	var modules:Dictionary={}
	var need_refit:=not Guide.done(profile,"refit")
	var need_element:=Content.ELEMENTS_ENABLED and not Guide.done(profile,"element")
	if need_refit or need_element:
		for item:Dictionary in run.items.values():
			if item.location!="bag": continue
			if need_refit and item.kind=="form" and growth.form_eligible(item.content_id,run,profile):
				return Guide.hint(OfficeText.line("改造现有炮塔"),OfficeText.line("按 %s 打开背包，将改造卡拖到可见的普通塔。") % action_caption(&"backpack"),-1.0,"refit")
			if need_element and item.kind=="module":
				var amount:=int(modules.get(item.content_id,0))+1
				if amount>=combat.structures.MODULES_PER_GROUP:
					return Guide.hint(OfficeText.line("连接同类元素"),OfficeText.line("把同类模块接在兼容炮塔旁。观察连接预览与生效提示。"),-1.0,"element")
				modules[item.content_id]=amount
	if not Guide.done(profile, "radio") and (Guide.done(profile, "first_wave") or Guide.done(profile, "blueprint")) and at_base:
		return Guide.extraction_hint()
	if not Guide.done(profile, "blueprint"):
		return Guide.exploration_hint()
	if not Guide.done(profile,"backpack"):
		return Guide.hint(OfficeText.line("查看随身物品"),OfficeText.line("按 %s 整理背包，战场仍在继续。") % action_caption(&"backpack"))
	if not Guide.done(profile,"recovered") and world.is_cell_visible(selected) and world.can_reach_near(point(run.player), selected):
		var building: Dictionary = combat.structures.by_cell.get(selected, {})
		if building.get("kind", "") in ["wall","tower","base"]:
			return Guide.hint(OfficeText.line("回收附近设施"),OfficeText.line("在建造中选择回收，然后拾取原设施。已有损伤会保留。"))
	return {}

func objective_text() -> String:
	var objective:=objective_view()
	return "%s · %s" % [objective.title,objective.detail] if not objective.title.is_empty() else ""

func build_preview(cell: Vector2i) -> Dictionary:
	var kind:=mode.trim_prefix("build_")
	var buildings:Dictionary=CombatScript.Rules.BUILDINGS
	if not mode.begins_with("build_") or not buildings.has(kind) or not is_instance_valid(combat):
		return {"ok":false,"message":"","cost":0}
	var uses_card := construction_active and not _construction_card_id.is_empty()
	var cost:=0 if uses_card else int(buildings[kind].cost)
	if not world.is_cell_visible(cell):
		return {"ok":false,"message":OfficeText.line("位置不在当前视野内"),"cost":cost}
	var site: Dictionary
	if uses_card:
		var card: Dictionary = run.items.get(_construction_card_id, {})
		if card.is_empty() or not growth.item_available(run, _construction_card_id):
			return {"ok":false,"message":OfficeText.line("这件物品需要在当前背包内"),"cost":cost}
		site = combat.structures.deployment_site(cell, card, run, true, wall_extension)
	else:
		site = combat.structures.check_site(kind, cell, run, true, wall_extension)
	if not site.ok: return {"ok":false,"message":site.get("message",OfficeText.line("此处无法布置")),"cost":cost}
	var missing:=cost-int(run.gold)
	if missing>0: return {"ok":false,"message":OfficeText.line("金币还差 %d") % missing,"cost":cost}
	var label:=Content.label("building."+kind)
	if kind == "tower":
		label = OfficeStructureSkin.form_name("form.basic")
	elif site.has("door_axis"):
		label = OfficeText.line("办公室门")
	var message := OfficeText.line("%s · 所需经费 %d") % [label, cost]
	if uses_card:
		message = OfficeText.line("%s · 库存建筑卡") % label
	if kind == "base":
		message += "\n" + OfficeText.line(Guide.BASE_GRANT_NOTE)
	if site.has("door_axis"):
		message += "\n" + OfficeText.line("门关闭时只阻挡横穿标线的单位")
	return {"ok":true,"message":message,"cost":cost}

func recovery_preview(cell: Vector2i) -> Dictionary:
	if Content.ELEMENTS_ENABLED and combat.structures.modules.has(cell) and combat.structures.near(cell, run):
		return {"ok": true}
	return combat.structures.recovery_check(cell, run, true)


func fire_reach_hint() -> String:
	if construction_active or mode != "fire" or not aim_available or preview_target != shot_target() or shot_preview.is_empty():
		return ""
	if shot_preview.get("range_clamped", false):
		return OfficeText.line("超出设备射程")
	if visible_aim_blocker(shot_preview).is_finite():
		return OfficeText.line("瞄准点被遮挡")
	return ""

func context_text(selected_structure:Dictionary) -> String:
	if not world: return ""
	if is_previewing_build():
		return str(build_preview(selected).message)
	if aim_on_camp:
		var reach_hint := fire_reach_hint()
		if not reach_hint.is_empty(): return reach_hint
		return OfficeText.line("敌营 · 生命 %s / %s") % [run.get("camp_hp",0),run.get("camp_max_hp",0)]
	if mode in ["explosive_target", "lookout_target"]: return ""
	if events.s.get("flight","")=="BOARDING_WINDOW":
		return ""
	if not world.is_cell_visible(selected): return ""
	if selected==world.cell_at(world.north_position()):
		if int(run.tier)>=3: return OfficeText.line("第 3 层北站")
		return OfficeText.line("北站已开放 · 发现尚未归档" if run.get("camp_destroyed", false) else "北站尚未开放 · 敌营仍在运作")
	if not selected_structure.is_empty():
		var name_:String=Content.label(selected_structure.get("display_id",selected_structure.get("form","building."+str(selected_structure.get("kind","")))))
		if selected_structure.get("kind") == "tower":
			name_ = OfficeStructureSkin.form_name(selected_structure.get("form", "form.basic"))
		var description := OfficeStructureSkin.building_description(selected_structure.get("kind", ""), selected_structure.get("form", ""))
		if selected_structure.has("door_axis"):
			name_ = OfficeText.line("办公室门")
		elif selected_structure.get("kind") == "wall":
			description = OfficeText.line("公司提倡开放式办公，你仍然可以设防。\n关闭后阻挡通行；可打开让单位通过。")
		if selected_structure.get("kind")=="module":
			var shape:=str(selected_structure.get("shape",""))
			if shape.is_empty():
				return OfficeText.line("%s · 尚未生效 · %s") % [name_, OfficeText.display(String(selected_structure.get("reason",OfficeText.line("等待与炮塔连接"))))]
			var shape_name:=str({"square":OfficeText.line("方阵"),"line":OfficeText.line("直线"),"connected":OfficeText.line("连通")}.get(shape,shape))
			return OfficeText.line("%s · %s已生效") % [name_,shape_name]
		var stats: String
		if selected_structure.has("stats"):
			stats = OfficeText.line("%s   生命 %s/%s   冷却剩余 %.2f 秒   %s") % [name_, str(selected_structure.hp), str(selected_structure.max_hp), float(selected_structure.cooldown_remaining) * .01, OfficeText.display(String(selected_structure.get("reason", "")))]
		else:
			stats = OfficeText.line("%s   生命 %s/%s   有效高地层 %s   %s") % [name_, str(selected_structure.get("hp", 0)), str(selected_structure.get("max_hp", 0)), str(selected_structure.get("active_high_hp", 0)), OfficeText.display(String(selected_structure.get("reason", "")))]
		return stats if description.is_empty() else stats + "\n" + description
	for item in run.items.values():
		if Content.item_available(item) and item.location in ["ground","container_ground"]:
			var item_point := point(item.position)
			if world.cell_at(item_point)==selected and world.is_position_visible(item_point):
				return growth.ground_item_info(item, run, profile, true)
	var kind:String=world.cell_kind(selected)
	if kind=="soil":
		var reach_hint := fire_reach_hint()
		if not reach_hint.is_empty(): return reach_hint
		var estimate:Dictionary=combat.soil_shot_preview(selected,run)
		var grade: int = world.soil_grade(selected)
		return OfficeText.line("可挖 · %s 阶土层 · 耐久 %s · 单发 %s · 预计 %d 发") % [["I", "II", "III", "IV"][grade - 1], str(estimate.hp), str(estimate.damage), int(estimate.shots)]
	if kind=="rock": return OfficeText.line("山岩 · 不可破坏")
	return ""
