extends "res://tests/combat/combat_scenarios.gd"

# Prepared research and identical terrain isolate each form's contribution.
# All alternatives spend the same 25 gold on towers plus 5 gold on a wall.
const FORMS := ["form.basic","form.shotgun","form.extractor","form.lookout","form.gatling","form.sniper"]
const SITES := [Vector2i(30,124),Vector2i(30,123),Vector2i(29,123),Vector2i(29,124),Vector2i(31,124)]

func run_scenarios() -> void:
	for form:String in FORMS:
		var activated:=false
		for source:Vector2i in [Vector2i(33,124),Vector2i(30,125)]:
			var session:=make_session()
			if run_trial(session,form,source): activated=true
			dispose(session)
		check(activated,"Selected tower performs its role at an appropriate engagement distance.")
	print("BALANCE_FIXTURE checks=%d failures=%d" % [checks,failures])
	quit(0 if failures==0 else 1)

func run_trial(session:Dictionary,form:String,source:Vector2i) -> bool:
	var field:World=session.world
	var combat:Combat=session.combat
	var run:Dictionary=session.run
	var profile:Dictionary=session.profile
	var growth:=Growth.new()
	for x:int in range(27,35):
		for z:int in range(120,127):
			var cell:=Vector2i(x,z)
			if field.cell_kind(cell)=="soil": field.dig(cell,100.0,"horde")
	run.stats.attack=5
	run.stats.speed=5
	run.stats.range=5
	run.gold=30
	field.tick_visibility(field.spawn_position(),3.5,0)
	var wall:=combat.command("build_wall",Vector2i(31,123),run)
	check(wall.ok,"Identical 5-gold wall purchased.")
	if not wall.ok: return false
	var primary:=combat.command("build_tower",SITES[0],run)
	check(primary.ok,"Primary tower purchased.")
	if not primary.ok: return false
	if form!="form.basic":
		for n:int in 4:
			var part:=growth.add_drop(run,{"content_id":form,"source_id":"comparison.%s.%d"%[form,n],"position":run.player})
			check(growth.command("collect_nearby",{"item_ids":[part.id]},run,profile).ok,"Read distinct test blueprint using collection rules.")
		check(growth.command("craft",{"id":form,"drop_position":run.player},run,profile).ok,"Paid for selected tower form.")
		var used:=false
		for item:Dictionary in run.items.values():
			if item.kind=="form" and item.content_id==form:
				used=combat.use_item("item_use",{"cell":SITES[0],"id":item.id},run,profile).ok
				break
		check(used,"Manufactured form deployed on its purchased host.")
	for i:int in range(1,SITES.size()):
		if int(run.gold)<5: break
		check(combat.command("build_tower",SITES[i],run).ok,"Remaining budget buys ordinary support.")
	check(run.gold==0,"Every formation spends exactly 30 gold.")
	var attackers:Dictionary={}
	for i:int in 7:
		var kind:String=["soldier","soldier","ranged","heavy","soldier","medium","soldier"][i]
		var origin:Vector3=combat.forces.open_position(source,kind,3)
		if not origin.is_finite(): continue
		var unit:Dictionary=combat.forces.spawn_enemy(kind,"patrol","patrol",origin,"comparison")
		if unit.is_empty(): continue
		unit.siege=wall.id
		attackers[unit.id]=unit.hp
	check(attackers.size()==7,"Seven mixed opponents enter using ordinary capacity rules.")
	var beacon_used:=false
	var deployed:int=combat.structures.by_id.size()-1
	for tick:int in 900:
		advance(session,1)
		if tick==1 and form=="form.lookout": beacon_used=combat.structures.illuminate(SITES[0],field.center(Vector2i(32,124)),run).ok
		if run.hp<=0: break
	var damage:=0.0
	var alive:=0
	for id:String in attackers:
		var remaining:float=combat.forces.units.get(id,{}).get("hp",0.0)
		damage+=float(attackers[id])-maxf(remaining,0)
		if remaining>0: alive+=1
	var wall_hp:float=combat.structures.by_id.get(wall.id,{}).get("hp",0.0)
	var metrics:=combat.metrics_snapshot()
	print("FORM_TRIAL ",JSON.stringify({"form":form,"start":[source.x,source.y],"budget":30,"towers":deployed,"ticks":run.tick,
		"opponent_damage":snappedf(damage,.01),"killed":attackers.size()-alive,"hp":run.hp,"wall_hp":wall_hp,
		"shots":metrics.get("tower_shots",0),"income":run.gold,"beacon":beacon_used,"skills":run.get("turret_forms_used",{})}))
	return int(run.get("turret_forms_used",{}).get(form,0))>0
