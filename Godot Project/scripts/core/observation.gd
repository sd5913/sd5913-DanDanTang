extends Node

# Read-only observations for an opt-in isolated QA profile. Coordinates are in the
# camera viewport and may be scaled by the application's Window content scale.
var host:Node
var destination:String
var elapsed:=0.0
var sequence:=0
var compact:=false
var compact_flag:=""
var writer:int=-1
var surveyed_cells:Dictionary={}
var remaining_cells:Array[Vector2i]=[]
var surveyed_world:int=0
var surveyed_revision:=-1
var surveyed_visibility:=-1
var surveyed_cell:=Vector2i(-1,-1)
var surveyed_basis:=Basis()
var feel_enabled := false
var feel_output: FileAccess
var feel_elapsed := 0.0
var shot_draw_pending: Array[int] = []

func setup(game:Node,path:String) -> void:
	host=game
	destination=path
	compact="--measure-load" in OS.get_cmdline_user_args()
	if not compact and host.qa_profile and destination.is_absolute_path() and "--feel-observation" in OS.get_cmdline_user_args():
		feel_output = FileAccess.open(destination + ".feel.jsonl", FileAccess.WRITE)
		feel_enabled = feel_output != null
		if feel_enabled:
			RenderingServer.frame_post_draw.connect(record_shot_draw)
			record_feel("observation_started", {"display_refresh":DisplayServer.screen_get_refresh_rate(), "fps_cap":Engine.max_fps})
	if not compact and host.qa_profile and destination.is_absolute_path():
		var expected:=destination+".compact"
		if ("--observation-compact-flag="+expected) in OS.get_cmdline_user_args():
			compact_flag=expected
			compact=FileAccess.file_exists(compact_flag)

func _process(delta:float) -> void:
	if not host: return
	if feel_enabled:
		feel_elapsed += delta
		if feel_elapsed >= 1.0 / 30.0 and host.phase == "FIELD" and is_instance_valid(host.actor):
			feel_elapsed = 0.0
			var point: Vector3 = host.aim
			record_feel("trajectory", {
				"player":host.run.player, "rendered":host.coords(host.actor.position),
				"camera":host.coords(host.camera.position), "lead":host.coords(host.camera_lead),
				"mouse":[host.aim_mouse.x, host.aim_mouse.y] if host.aim_mouse.is_finite() else [],
				"aim":host.coords(point), "aim_available":host.aim_available,
				"cursor":field_cursor(), "reticle":observe_reticle(),
				"obstructed":host.shot_preview.get("blocked", false),
				"backpack":host.hud.panels.visible, "paused":host.paused_sim
			})
	elapsed+=delta
	if elapsed>=.25 and not compact_flag.is_empty():
		compact=FileAccess.file_exists(compact_flag)
	if not compact and host.phase=="FIELD" and is_instance_valid(host.world):
		var warming_started:=Time.get_ticks_usec()
		warm_camera_picks()
		if host.capture: host.capture.last_observer+=Time.get_ticks_usec()-warming_started
	if elapsed<.25: return
	elapsed=0
	if writer>=0:
		if not WorkerThreadPool.is_task_completed(writer): return
		WorkerThreadPool.wait_for_task_completion(writer)
		writer=-1
	var started:int=Time.get_ticks_usec()
	var viewport:=get_viewport().get_visible_rect().size
	var window:=get_window().size
	var buttons:Array[Dictionary]=[]
	if not compact or host.phase!="FIELD" or host.paused_sim: list_buttons(host.hud.root,buttons)
	var state:Dictionary={"sequence":sequence,"phase":host.phase,"focus":get_window().has_focus(),
		"paused":host.paused_sim,"profile":host.profile.get("profile_id",""),"writable":host.writable,
		"viewport":[viewport.x,viewport.y],"window":[window.x,window.y],"buttons":buttons,
		"message":host.hud.feedback.text,"summary":host.summary,"mode":host.mode}
	if not compact_flag.is_empty():
		state.observer_mode="compact" if compact else "full"
		state.node_count=int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var data:Dictionary=host.run
	state.run={"seed":data.get("seed"),"tier":data.get("tier"),"map":data.get("map_instance_id",""),
		"expedition":data.get("expedition_id",""),"gold":data.get("gold",0),"hp":data.get("hp",0)}
	state.receipts=host.profile.get("receipts",{}).size()
	state.warehouse=host.profile.get("warehouse",{}).size()
	state.staging=host.profile.get("staging",{}).size()
	sequence+=1
	if compact and host.phase=="FIELD" and is_instance_valid(host.world):
		observe_load(state)
	elif host.phase=="FIELD" and is_instance_valid(host.world):
		var r:Dictionary=host.run
		var pos:Vector3=host.point(r.player)
		var cell:Vector2i=host.world.cell_at(pos)
		var camp:Vector3=host.world.camp_position()
		var north:Vector3=host.world.north_position()
		var land:Array=host.events.s.get("landing",[])
		var camp_cell:Vector2i=host.world.cell_at(camp)
		var current:Dictionary=r.items.get(r.equipped.get(str(r.get("weapon_slot",1)),""),{})
		state.map_seed=r.map_seed
		state.world_seed=r.seed
		state.map_fingerprint=host.world.layout_fingerprint
		state.camp={"cell":[camp_cell.x,camp_cell.y],"screen":projection(camp+Vector3.UP*.55),"hp":r.get("camp_hp",0),"max_hp":r.get("camp_max_hp",0),"visible":host.world.is_cell_visible(camp_cell)}
		state.camp.flag_screen=projection(camp+host.CombatScript.Rules.CAMP_FLAG_OFFSET)
		state.camp.flag=state.camp.visible and not r.get("camp_destroyed",false)
		state.north=projection(north)
		state.landing=projection(host.world.center(Vector2i(int(land[0]),int(land[1])))) if land.size()==2 else []
		state.weapon=current
		var metrics:Dictionary=host.combat.metrics_snapshot()
		state.demon_exchange={"vs_enemy_hits":metrics.get("demon_vs_enemy_hits",0),
			"from_enemy_hits":metrics.get("enemy_vs_demon_hits",0),"player_or_building":metrics.get("demon_hit_player_or_building",0)}
		var actors:Array[Dictionary]=[]
		for unit in host.combat.forces.nearby(pos,9):
			if host.world.is_position_visible(unit.position):
				actors.append({"id":unit.id,"kind":unit.kind,"position":host.coords(unit.position),"screen":projection(unit.position+Vector3.UP*.40)})
		state.enemies=actors
		var cells:Array[Dictionary]=[]
		for z in range(cell.y-6,cell.y+7):
			for x in range(cell.x-7,cell.x+8):
				var at:=Vector2i(x,z)
				if not host.world.is_cell_visible(at): continue
				var here:Vector3=host.world.center(at)
				var screen:Vector2=host.camera.unproject_position(here+Vector3.UP*.04)
				var hit_cell:Vector2i=camera_pick(at,screen)
				var tower:Dictionary=host.combat.structures.check_site("tower",at,r)
				var base:Dictionary=tower if host.world.cell_kind(at)=="ground" else host.combat.structures.check_site("base",at,r)
				var structure:Dictionary=host.combat.structures.by_cell.get(at,{})
				cells.append({"c":[x,z],"h":here.y,"kind":host.world.cell_kind(at),"hp":host.world.soil_hp(at),
					"walk":host.world.is_walkable(at),"screen":[screen.x,screen.y],"aims_at":[hit_cell.x,hit_cell.y],
					"tower":"" if tower.ok else tower.get("message","blocked"),"base":"" if base.ok else base.get("message","blocked"),
					"building":host.world.building_at(at),"structure":{"kind":structure.get("kind",""),"form":structure.get("form",""),"groups":structure.get("groups",{})} if not structure.is_empty() else {}})
		state.merge({"tick":r.tick,"tier":r.tier,"gold":r.gold,"hp":r.hp,"map":r.map_instance_id,
			"held":host.suppress_held,"keys":[Input.is_key_pressed(KEY_W),Input.is_key_pressed(KEY_A),Input.is_key_pressed(KEY_S),Input.is_key_pressed(KEY_D)],
			"expedition":r.expedition_id,"player":r.player,"cell":[cell.x,cell.y],
			"cells":cells,"events":host.events.s,"camp_destroyed":r.camp_destroyed,
			"combat":r.get("combat_status",{}),"equipped":r.equipped,"items":r.items,
			"stats":r.stats,"guide":host.profile.get(host.Guide.PROFILE_KEY,{}),"objective":host.objective_text(),
			"selected":[host.selected.x,host.selected.y],"panel":host.hud.panels.visible})
		if feel_enabled:
			state.feel={"camera":host.coords(host.camera.position), "camera_lead":host.coords(host.camera_lead),
				"aim":host.coords(host.aim), "rendered_player":host.coords(host.actor.position),
				"cursor":field_cursor(), "reticle":observe_reticle(),
				"aim_available":host.aim_available, "obstructed":host.shot_preview.get("blocked", false)}
	writer=WorkerThreadPool.add_task(write_sample.bind(destination,JSON.stringify(state)),false,"Write isolated QA observation")
	if host.capture: host.capture.last_observer+=Time.get_ticks_usec()-started

func field_cursor() -> Array:
	if host.cursor.visible:
		return host.coords(host.cursor.position)
	var ring := host.aim_reticle.get_node("AimRing") as MeshInstance3D
	return host.coords(ring.global_position) if ring.is_visible_in_tree() else []


func observe_reticle() -> Dictionary:
	var view: Node3D = host.aim_reticle
	if not view.visible:
		return {}
	var ring := view.get_node("AimRing") as MeshInstance3D
	var reference := view.get_node("RangeReference") as MeshInstance3D
	var blocker := view.get_node("VisibleBlocker") as MeshInstance3D
	var color := (ring.material_override as StandardMaterial3D).albedo_color
	return {"range": reference.scale.x, "center": host.coords(reference.global_position),
		"target": host.coords(ring.global_position) if ring.is_visible_in_tree() else [],
		"blocker": host.coords(blocker.global_position) if blocker.is_visible_in_tree() else [],
		"ratio": host.shot_preview.get("range_ratio") if host.aim_available else null,
		"clamped": host.aim_available and host.shot_preview.get("range_clamped", false),
		"color": color.to_html(false)}


func record_feel(event: String, data: Dictionary = {}) -> void:
	if not feel_enabled:
		return
	feel_output.store_line(JSON.stringify({"event":event, "us":Time.get_ticks_usec(),
		"tick":host.run.get("tick", 0), "rule_frame":Engine.get_physics_frames(),
		"render_frame":Engine.get_process_frames(), "data":data}))

func record_shot(shot: Dictionary) -> void:
	var event := shot.duplicate()
	for key in event:
		if event[key] is Vector3:
			event[key] = host.coords(event[key])
	record_feel("shot", event)
	shot_draw_pending.append(int(shot.get("accepted_usec", 0)))

func record_shot_draw() -> void:
	if shot_draw_pending.is_empty():
		return
	record_feel("post_draw", {"accepted_usec":shot_draw_pending})
	shot_draw_pending.clear()

# Parallel camera rays through a fixed world point cross the same terrain column as the
# orthographic camera follows the player. Dynamic occupancy is still queried at publication.
func warm_camera_picks() -> void:
	var world_id:int=host.world.get_instance_id()
	var cell:Vector2i=host.world.cell_at(host.point(host.run.player))
	var basis:Basis=host.camera.global_transform.basis
	if world_id!=surveyed_world or host.world.terrain_revision!=surveyed_revision or not surveyed_basis.is_equal_approx(basis):
		surveyed_cells.clear()
		surveyed_world=world_id
		surveyed_revision=host.world.terrain_revision
		surveyed_basis=basis
		surveyed_visibility=-1
	if cell!=surveyed_cell or host.world.visibility_revision!=surveyed_visibility:
		surveyed_cell=cell
		surveyed_visibility=host.world.visibility_revision
		remaining_cells.clear()
		for z:int in range(cell.y-6,cell.y+7):
			for x:int in range(cell.x-7,cell.x+8):
				var at:=Vector2i(x,z)
				if not surveyed_cells.has(at) and host.world.is_cell_visible(at):
					remaining_cells.append(at)
	for i:int in mini(4,remaining_cells.size()):
		var at:Vector2i=remaining_cells.pop_back()
		var screen:Vector2=host.camera.unproject_position(host.world.center(at)+Vector3.UP*.04)
		camera_pick(at,screen)

func camera_pick(at:Vector2i,screen:Vector2) -> Vector2i:
	if surveyed_cells.has(at): return surveyed_cells[at]
	var ray:Vector3=host.camera.project_ray_origin(screen)
	var direction:Vector3=host.camera.project_ray_normal(screen)
	var hit:Vector3=host.world.pick_surface(ray,direction)
	var cell:Vector2i=host.world.cell_at(hit) if hit.is_finite() else Vector2i(-1,-1)
	surveyed_cells[at]=cell
	return cell

static func write_sample(path:String,contents:String) -> void:
	var file:=FileAccess.open(path,FileAccess.WRITE)
	if file: file.store_string(contents)

func _exit_tree() -> void:
	if writer>=0: WorkerThreadPool.wait_for_task_completion(writer)

func observe_load(state:Dictionary) -> void:
	var r:Dictionary=host.run
	var pos:Vector3=host.point(r.player)
	var ground:Array[Dictionary]=[]
	var actors:Array[Dictionary]=[]
	for id:int in host.world.visible_indices():
		var cell:=Vector2i(id%host.world.width,floori(float(id)/host.world.width))
		for uid:String in host.combat.forces.buckets.get(cell,[]):
			var unit:Dictionary=host.combat.forces.units.get(uid,{})
			if not unit.is_empty() and host.combat.forces.targetable(unit):
				actors.append({"position":host.coords(unit.position),"screen":projection(host.combat.forces.aim_position(unit))})
		if ground.size()>=3 or host.world.cell_kind(cell)!="soil" or not host.world.building_at(cell).is_empty(): continue
		var screen:Vector2=host.camera.unproject_position(host.world.surface_center(cell)+Vector3.UP*.025)
		var hit:Vector3=host.world.pick_surface(host.camera.project_ray_origin(screen),host.camera.project_ray_normal(screen))
		if hit.is_finite() and host.world.cell_at(hit)==cell:
			ground.append({"c":[cell.x,cell.y],"kind":"soil","hp":host.world.soil_hp(cell),"screen":[screen.x,screen.y],"aims_at":[cell.x,cell.y],"building":""})
	var player_cell:Vector2i=host.world.cell_at(pos)
	state.merge({"tick":r.tick,"map":r.map_instance_id,"expedition":r.expedition_id,"hp":r.hp,"gold":r.gold,
		"cell":[player_cell.x,player_cell.y],"player":r.player,"held":host.suppress_held,"cells":ground,"enemies":actors,
		"events":host.events.s,"combat":r.get("combat_status",{})})

func projection(where:Vector3) -> Array:
	var xy:Vector2=host.camera.unproject_position(where)
	return [xy.x,xy.y]

func list_buttons(parent:Node,out:Array[Dictionary]) -> void:
	for child in parent.get_children():
		if child is CanvasItem and not child.visible: continue
		if child is Button or child is LineEdit:
			var rect:Rect2=child.get_global_rect()
			var center:=rect.get_center()
			var text:String=child.text
			if text.is_empty() and child is LineEdit: text=child.placeholder_text
			out.append({"label":text,"class":child.get_class(),"point":[center.x,center.y],
				"rect":[rect.position.x,rect.position.y,rect.size.x,rect.size.y],
				"disabled":child.disabled if child is BaseButton else false})
		list_buttons(child,out)
