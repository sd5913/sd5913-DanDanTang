extends Control

const MAP_PAPER := preload("res://assets/ui/hud/map-paper-shadow.png")
const MAP_BACKGROUND := Color("#b1a7a0")
const INK := Color("#4f4fac")
const ALERT := Color("#ac4f63")
const FOCUS := Color("#ebc866")
const COLORS := [Color("#f1e7e6"), Color("#cbb6a5"), Color("#d3c9c7"), Color("#a5b2cd")]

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
			pixels=Image.create_empty(w.width,w.height,false,Image.FORMAT_RGBA8)
			pixels.fill(Color.TRANSPARENT)
		for value:int in snap.cells:
			var index:int=value&16383
			var color:Color=COLORS[(value>>14)&7]
			color=color.lightened(minf(.22,(value>>18)*.07))
			if (value&131072)==0: color=color.lerp(MAP_BACKGROUND, .38)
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
	var diameter := minf(size.x, size.y)
	if diameter <= 0.0:
		return
	var unit := diameter / 246.0
	var paper := Rect2((size - Vector2.ONE * diameter) * .5, Vector2.ONE * diameter)
	draw_texture_rect(MAP_PAPER, Rect2(paper.position - Vector2.ONE * .9 * unit, MAP_PAPER.get_size() * (.5 * unit)), false)
	if not texture or not is_instance_valid(host) or not host.run.has("player"):
		return
	# Inscribe the complete, north-up grid inside the circle. Leave space for
	# the marker radii, heading ray, compass and landing readout.
	var ratio := (diameter - 76.0 * unit) / grid_size.length()
	var map_size := grid_size * ratio
	map_rect = Rect2((size - map_size) * .5, map_size)
	draw_texture_rect(texture, map_rect, false)
	for site in landmarks:
		var at := dot(Vector2(site.cell) + Vector2(0.5, 0.5))
		if site.kind == "north":
			draw_rect(Rect2(at - Vector2.ONE * 3.5 * unit, Vector2.ONE * 7.0 * unit), INK, false, 1.5 * unit)
		else:
			draw_circle(at, 2.7 * unit, INK, true, -1.0, true)
	for site in tactical.get("structures",[]):
		var at := dot(Vector2(site.cell) + Vector2(.5, .5))
		draw_rect(Rect2(at - Vector2.ONE * 2.0 * unit, Vector2.ONE * 4.0 * unit), INK if site.kind != "camp" else ALERT)
	for cell in tactical.get("contacts",[]):
		draw_circle(dot(Vector2(cell) + Vector2(.5, .5)), 2.1 * unit, ALERT, true, -1.0, true)
	var event:Dictionary=host.events.s
	if not event.get("landing",[]).is_empty():
		var land: Array=event.landing
		var at := dot(Vector2(land[0] + .5, land[1] + .5))
		draw_arc(at, 6.0 * unit, 0, TAU, 20, INK, 3.0 * unit, true)
		draw_arc(at, 6.0 * unit, 0, TAU, 20, FOCUS, 1.5 * unit, true)
	if event.get("demon","") in ["WARNING","LANDING"] and not event.warning_cell.is_empty():
		var warning := Vector2i(int(event.warning_cell[0]), int(event.warning_cell[1]))
		if host.world.is_cell_visible(warning):
			draw_arc(dot(Vector2(warning) + Vector2(.5, .5)), 7.0 * unit, 0, TAU, 20, ALERT, 2.0 * unit, true)
	var pp: Array = host.run.player
	var player_marker := dot(Vector2(pp[0], pp[2]))
	if not is_zero_approx(float(host.field_camera_yaw)):
		# The atlas stays north-up. The short ray shows where the screen points.
		var heading: Vector3 = host.screen_direction(Vector2.UP)
		var facing := Vector2(heading.x, heading.z)
		draw_line(player_marker, player_marker + facing * 10.0 * unit, INK, 1.8 * unit, true)
	draw_circle(player_marker, 5.0 * unit, INK, true, -1.0, true)
	draw_circle(player_marker, 3.5 * unit, FOCUS, true, -1.0, true)
