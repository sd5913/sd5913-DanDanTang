extends Control

const ExpeditionTheme := preload("res://scripts/ui/expedition_theme.gd")

var host: Node
var texture: ImageTexture
var revision := -100
var landmarks: Array = []
var tactical:Dictionary={}
var grid_size := Vector2(64,128)
var map_rect := Rect2()
var pixels:Image
var known_count:=0
var previous_visible:=PackedInt32Array()
const COLORS := [Color("#65918c"),Color("#bc8b57"),Color("#77838c"),Color("#367b9f")]

func reset() -> void:
	revision = -100
	texture = null
	pixels=null
	known_count=0
	previous_visible.clear()
	landmarks.clear()
	tactical.clear()
	queue_redraw()

func pull() -> void:
	if not is_instance_valid(host.world):
		return
	var w = host.world
	if revision != int(w.visibility_revision):
		var snap: Dictionary = w.minimap_updates(known_count,previous_visible)
		revision = int(w.visibility_revision)
		grid_size=Vector2(w.width,w.height)
		if pixels==null:
			pixels=Image.create_empty(w.width,w.height,false,Image.FORMAT_RGB8)
			pixels.fill(Color("#182831"))
		for value:int in snap.cells:
			var index:int=value&16383
			var color:Color=COLORS[(value>>14)&7]
			color=color.lightened(minf(.22,(value>>18)*.07))
			if (value&131072)==0: color=color.darkened(.42)
			pixels.set_pixel(index%int(grid_size.x),index/int(grid_size.x),color)
		known_count=snap.count
		previous_visible=snap.visible
		if texture == null:
			texture=ImageTexture.create_from_image(pixels)
		else:
			texture.update(pixels)
		landmarks=snap.landmarks
	if is_instance_valid(host.combat): tactical=host.combat.tactical_snapshot()
	queue_redraw()

func dot(pos:Vector2) -> Vector2:
	return map_rect.position + pos / grid_size * map_rect.size

func _draw() -> void:
	var capture=host.capture if is_instance_valid(host) else null
	var started:int=Time.get_ticks_usec() if capture else 0
	draw_map()
	if capture: capture.minimap_view_us+=Time.get_ticks_usec()-started

func draw_map() -> void:
	draw_rect(Rect2(Vector2.ZERO,size),ExpeditionTheme.BACKGROUND)
	if not texture or not is_instance_valid(host) or not host.run.has("player"):
		return
	var ratio := minf((size.x-12)/grid_size.x,(size.y-12)/grid_size.y)
	map_rect=Rect2((size-grid_size*ratio)*0.5,grid_size*ratio)
	draw_texture_rect(texture,map_rect,false)
	for site in landmarks:
		var at := dot(Vector2(site.cell) + Vector2(0.5, 0.5))
		if site.kind == "north":
			draw_rect(Rect2(at - Vector2(3, 3), Vector2(6, 6)), ExpeditionTheme.INFO, false, 1.5)
		else:
			draw_circle(at, 2, ExpeditionTheme.FOCUS)
	for site in tactical.get("structures",[]):
		var at:=dot(Vector2(site.cell)+Vector2(.5,.5))
		draw_rect(Rect2(at-Vector2(1.7,1.7),Vector2(3.4,3.4)),Color("#adcfce") if site.kind!="camp" else Color("#ee876d"))
	for cell in tactical.get("contacts",[]):
		draw_circle(dot(Vector2(cell)+Vector2(.5,.5)),1.4,Color("#f68374"))
	var event:Dictionary=host.events.s
	if not event.get("landing",[]).is_empty():
		var land: Array=event.landing
		draw_arc(dot(Vector2(land[0]+0.5,land[1]+0.5)),5,0,TAU,12,Color("#fabb50"),2)
	if event.get("demon","") in ["WARNING","LANDING"] and not event.warning_cell.is_empty():
		var warning := Vector2i(int(event.warning_cell[0]), int(event.warning_cell[1]))
		if host.world.is_cell_visible(warning):
			draw_arc(dot(Vector2(warning) + Vector2(0.5, 0.5)), 6, 0, TAU, 10, ExpeditionTheme.DANGER, 2)
	var pp: Array = host.run.player
	var player_marker := dot(Vector2(pp[0], pp[2]))
	if not is_zero_approx(float(host.field_camera_yaw)):
		# The atlas stays north-up. The short ray shows where the screen points.
		var heading: Vector3 = host.screen_direction(Vector2.UP)
		var facing := Vector2(heading.x, heading.z)
		draw_line(player_marker, player_marker + facing * 9.0, ExpeditionTheme.INFO, 1.5, true)
	draw_circle(player_marker, 4, Color("#d4fff1"))
