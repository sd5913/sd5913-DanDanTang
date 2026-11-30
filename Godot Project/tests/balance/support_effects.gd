extends "res://tests/combat/combat_scenarios.gd"

# The fixture prepares an exposed level field. Towers and modules still pass
# through their normal purchase, placement, shape and line-of-sight rules.
func run_scenarios() -> void:
	test_two_wood_towers()
	test_earth_support()
	print("SUPPORT_RULES checks=%d failures=%d" % [checks,failures])
	quit(0 if failures==0 else 1)

func install_line(session:Dictionary,host:Dictionary,element:String,direction:Vector2i) -> bool:
	var mounted:=true
	for step:int in range(1,5):
		var card:={"kind":"module","content_id":"module."+element,"id":"support.%s.%s.%d"%[element,host.id,step],"tower_id":host.id}
		var placed:Dictionary=session.combat.apply_card(host.cell+direction*step,card,session.run)
		check(placed.ok,"Legal %s module %d: %s"%[element,step,placed.get("message","")])
		mounted=mounted and placed.ok
	return mounted

func test_two_wood_towers() -> void:
	var session:=make_session()
	var field:World=session.world
	var combat:Combat=session.combat
	var run:Dictionary=session.run
	for z:int in range(121,127):
		for x:int in range(25,37):
			var c:=Vector2i(x,z)
			if field.cell_kind(c)=="soil": field.dig(c,100,"horde")
	run.gold=30
	run.player=Rules.write_position(field.center(Vector2i(30,122)))
	field.tick_visibility(Rules.read_position(run.player),8.0,0)
	var towers:Array[Dictionary]=[]
	var walls:Array[Dictionary]=[]
	for x:int in [30,31]:
		var tower:=combat.command("build_tower",Vector2i(x,124),run)
		var wall:=combat.command("build_wall",Vector2i(x,123),run)
		check(tower.ok and wall.ok,"Purchased neighboring wood host and wall")
		if not tower.ok or not wall.ok:
			dispose(session)
			return
		towers.append(combat.structures.by_id[tower.id])
		walls.append(combat.structures.by_id[wall.id])
	if not install_line(session,towers[0],"wood",Vector2i.LEFT) or not install_line(session,towers[1],"wood",Vector2i.RIGHT):
		dispose(session)
		return
	walls[0].hp=2.0
	walls[1].hp=2.0
	advance(session,100)
	check(absf(walls[0].hp-2.5)<.002 and absf(walls[1].hp-2.5)<.002,"Two hosts cap two damaged walls at the single strongest half-HP/second link.")
	walls[0].hp=walls[0].max_hp
	var start_wall:float=walls[1].hp
	run.player=Rules.write_position(field.center(Vector2i(30,125)))
	run.hp=3.0
	advance(session,100)
	check(absf(run.hp-3.1)<.002,"Two overlapping hosts heal the player at most 0.1 HP per second.")
	check(absf(walls[1].hp-start_wall-1.0)<.002,"One remaining damaged building gets one HP per second.")
	check(walls[0].hp==walls[0].max_hp,"Full-health links never overfill.")
	dispose(session)

func test_earth_support() -> void:
	var session:=make_session()
	var field:World=session.world
	var combat:Combat=session.combat
	var run:Dictionary=session.run
	var target:=Vector2i(31,123)
	var host_cell:=Vector2i(30,124)
	for z:int in range(121,127):
		for x:int in range(25,33):
			var c:=Vector2i(x,z)
			if c!=target and field.cell_kind(c)=="soil": field.dig(c,100,"horde")
	run.gold=5
	run.player=Rules.write_position(field.center(Vector2i(30,125)))
	field.tick_visibility(Rules.read_position(run.player),8,0)
	var purchased:=combat.command("build_tower",host_cell,run)
	check(purchased.ok,"Earth host purchased beside exposed ore: "+str(purchased.get("message","")))
	if not purchased.ok:
		dispose(session)
		return
	var host:Dictionary=combat.structures.by_id[purchased.id]
	if not install_line(session,host,"earth",Vector2i.LEFT):
		dispose(session)
		return
	run.player=Rules.write_position(field.center(Vector2i(30,123)))
	field.tick_visibility(Rules.read_position(run.player),8,1)
	var preview:Dictionary=combat.soil_shot_preview(target,run)
	check(preview.damage==2.0 and preview.shots==3,"Earth support increases one soil hit and cuts a five-HP soil block to three shots: %s, groups %s."%[preview,host.groups])
	run.aim=Rules.write_position(field.surface_center(target))
	advance(session,39,{"fire":true})
	check(field.cell_kind(target)=="ground" and run.gold==2,"Earth support changes digging speed without extra gold.")
	dispose(session)
