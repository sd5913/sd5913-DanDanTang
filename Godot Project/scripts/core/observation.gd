extends Node

# Read-only observations for an opt-in isolated QA profile. Coordinates are in the
# camera viewport and may be scaled by the application's Window content scale.
var host:Node
var destination:String
var elapsed:=0.0
var sequence:=0

func setup(game:Node,path:String) -> void:
	host=game
	destination=path

func _process(delta:float) -> void:
	if not host: return
	elapsed+=delta
	if elapsed<.25: return
	elapsed=0
	var viewport:=get_viewport().get_visible_rect().size
	var window:=get_window().size
	var buttons:Array[Dictionary]=[]
	list_buttons(host.hud.root,buttons)
	var state:Dictionary={"sequence":sequence,"phase":host.phase,"focus":get_window().has_focus(),
		"paused":host.paused_sim,"profile":host.profile.get("profile_id",""),"writable":host.writable,
		"viewport":[viewport.x,viewport.y],"window":[window.x,window.y],"buttons":buttons,
		"message":host.hud.feedback.text,"summary":host.summary,"mode":host.mode}
	var data:Dictionary=host.run
	state.run={"seed":data.get("seed"),"tier":data.get("tier"),"map":data.get("map_instance_id",""),
		"expedition":data.get("expedition_id",""),"gold":data.get("gold",0),"hp":data.get("hp",0)}
	state.receipts=host.profile.get("receipts",{}).size()
	state.warehouse=host.profile.get("warehouse",{}).size()
	state.staging=host.profile.get("staging",{}).size()
	sequence+=1
	if host.phase=="FIELD" and is_instance_valid(host.world):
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
			if host.world.is_cell_visible(unit.cell):
				actors.append({"id":unit.id,"kind":unit.kind,"position":host.coords(unit.position),"screen":projection(unit.position+Vector3.UP*.40)})
		state.enemies=actors
		var cells:Array[Dictionary]=[]
		for z in range(cell.y-6,cell.y+7):
			for x in range(cell.x-7,cell.x+8):
				var at:=Vector2i(x,z)
				if not host.world.is_cell_visible(at): continue
				var here:Vector3=host.world.center(at)
				var screen:Vector2=host.camera.unproject_position(here+Vector3.UP*.04)
				var mouse_origin:Vector3=host.camera.project_ray_origin(screen)
				var mouse_direction:Vector3=host.camera.project_ray_normal(screen)
				var hit:Vector3=host.world.pick_surface(mouse_origin,mouse_direction)
				var hit_cell:Vector2i=host.world.cell_at(hit) if hit.is_finite() else Vector2i(-1,-1)
				var tower:Dictionary=host.combat.structures.check_site("tower",at,r)
				var base:Dictionary=host.combat.structures.check_site("base",at,r)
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
			"stats":r.stats,"guide":host.profile.get("guide",{}),"objective":host.objective_text(),
			"selected":[host.selected.x,host.selected.y],"panel":host.hud.panels.visible})
	var file:=FileAccess.open(destination,FileAccess.WRITE)
	if file: file.store_string(JSON.stringify(state))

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
				"disabled":child.disabled if child is BaseButton else false})
		list_buttons(child,out)
