extends "res://scripts/ui/relief.gd"

const DRAFTING_SURFACE := Color("#141e23")
const ROOM_FLOOR := Color("#26383a")
const PASSAGE := Color("#2b4547")
const WALL_LINE := Color("#587276")
const PARTITION := Color("#41595c")
const FURNITURE := Color("#6d6d59")
const DESK_TOP := Color("#928476")
const DESK_SHADOW := Color("#1a282b")
const TERMINAL_FACE := Color("#17272a")


func _draw() -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		return
	draw_rect(Rect2(Vector2.ZERO, size), DRAFTING_SURFACE)
	_draw_floor_plan()
	_draw_workstations()
	_draw_operator()
	_draw_controls()


func _draw_floor_plan() -> void:
	var plan := _region(.065, .10, .87, .72)
	draw_rect(plan, ROOM_FLOOR)
	draw_rect(_region(.065, .47, .87, .25), PASSAGE)
	draw_colored_polygon(PackedVector2Array([
		Vector2(.065, .10) * size, Vector2(.39, .10) * size,
		Vector2(.83, .47) * size, Vector2(.42, .47) * size,
	]), Color("#344744"))
	for index in range(1, 8):
		var x := lerpf(.065, .935, index / 8.0)
		_draw_segment(Vector2(x, .10), Vector2(x, .82), Color(WALL_LINE, .18), 1.0)
	for index in range(1, 6):
		var y := lerpf(.10, .82, index / 6.0)
		_draw_segment(Vector2(.065, y), Vector2(.935, y), Color(WALL_LINE, .18), 1.0)
	draw_rect(plan, WALL_LINE, false, 2.0)

	for x: float in [.34, .58, .80]:
		_draw_segment(Vector2(x, .10), Vector2(x, .47), WALL_LINE, 3.0)
	for span: Vector2 in [Vector2(.065, .15), Vector2(.25, .34), Vector2(.34, .40),
			Vector2(.52, .58), Vector2(.58, .65), Vector2(.75, .80), Vector2(.80, .865)]:
		_draw_segment(Vector2(span.x, .47), Vector2(span.y, .47), WALL_LINE, 3.0)
	_draw_segment(Vector2(.065, .72), Vector2(.935, .72), PARTITION, 2.0)
	for x: float in [.23, .53, .68, .85]:
		_draw_segment(Vector2(x, .72), Vector2(x, .82), WALL_LINE, 2.0)

	_draw_desk(Vector2(.11, .18), Vector2(.075, .083))
	_draw_desk(Vector2(.225, .18), Vector2(.075, .083))
	_draw_desk(Vector2(.11, .32), Vector2(.075, .071))
	_draw_desk(Vector2(.225, .32), Vector2(.075, .071))
	_draw_desk(Vector2(.39, .17), Vector2(.132, .128))
	_draw_desk(Vector2(.627, .20), Vector2(.11, .105))
	draw_rect(_region(.839, .135, .064, .22), DESK_SHADOW)
	for index in 3:
		draw_rect(_region(.847, .150 + index * .064, .048, .043), FURNITURE)
	var aisle := PackedVector2Array([
		Vector2(.108, .68) * size, Vector2(.43, .68) * size,
		Vector2(.54, .695) * size, Vector2(.89, .695) * size,
	])
	draw_polyline(aisle, Color(ExpeditionTheme.CONFIRM, .34), 1.5, true)


func _draw_desk(origin: Vector2, footprint: Vector2) -> void:
	var desk := Rect2(origin * size, footprint * size)
	draw_rect(Rect2(desk.position + Vector2(4, 5), desk.size), DESK_SHADOW)
	draw_rect(desk, FURNITURE)
	draw_line(desk.position, desk.position + Vector2(desk.size.x, 0), DESK_TOP, 2.0, true)
	var chair := Vector2(desk.get_center().x, desk.end.y + 7.0)
	draw_circle(chair, minf(desk.size.x * .18, 9.0), PARTITION, true, -1.0, true)


func _draw_workstations() -> void:
	var point_size := roundi(20.0 * float(host.hud.ui_scale))
	var face := get_theme_default_font()
	var label_width := size.x * .181
	for index in stations.size():
		var station: Dictionary = stations[index]
		var at := Vector2(station.position) * size
		var active := index == closest
		var tint := ExpeditionTheme.FOCUS if active else ExpeditionTheme.MUTED
		var monitor_size := Vector2(minf(label_width, 56.0), minf(size.y * .088, 42.0))
		var screen := Rect2(at - monitor_size * .5, monitor_size)
		draw_rect(Rect2(screen.position + Vector2(4, 4), screen.size), DESK_SHADOW)
		draw_rect(screen, TERMINAL_FACE)
		draw_rect(screen, tint if active else WALL_LINE, false, 2.0)
		draw_line(Vector2(at.x - 7, screen.end.y), Vector2(at.x + 7, screen.end.y), tint, 2.0)
		var icon := ExpeditionTheme.icon(station.icon)
		if icon:
			var edge := minf(monitor_size.y * .65, 26.0)
			draw_texture_rect(icon, Rect2(at - Vector2.ONE * edge * .5, Vector2.ONE * edge), false, tint)
		var caption: String = host.hud.home_launch_caption() if station.action == "deploy" else OfficeText.line(station.label)
		if station.action == "shelter_research" and OfficeText.locale() == OfficeText.ENGLISH:
			caption = String(TranslationServer.translate(station.label, &"relief_sign"))
		_draw_caption(face, caption, Vector2(at.x - label_width * .5, screen.position.y - 10.0),
			label_width, point_size, tint, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_operator() -> void:
	var at := explorer * size
	draw_circle(at + Vector2(1, 2), 10.0, DESK_SHADOW, true, -1.0, true)
	draw_circle(at, 8.0, ExpeditionTheme.FOCUS, false, 2.0, true)
	draw_circle(at, 3.5, ExpeditionTheme.FOCUS, true, -1.0, true)


func _draw_controls() -> void:
	var interact: String = host.action_caption(&"interact")
	var movement := "%s%s%s%s" % [host.action_caption(&"move_up"), host.action_caption(&"move_left"),
		host.action_caption(&"move_down"), host.action_caption(&"move_right")]
	var caption := OfficeText.line("%s 移动  ·  %s 使用终端") % [movement, interact]
	if closest >= 0:
		var station: Dictionary = stations[closest]
		var action: String = host.hud.home_launch_caption() if station.action == "deploy" else OfficeText.line(station.label)
		caption = "%s  %s" % [interact, action]
	_draw_caption(get_theme_default_font(), caption, Vector2(.065, .94) * size, size.x * .87,
		roundi(20.0 * float(host.hud.ui_scale)), ExpeditionTheme.MUTED, HORIZONTAL_ALIGNMENT_LEFT)


func _draw_caption(face: Font, caption: String, origin: Vector2, width: float, point_size: int,
		tint: Color, alignment: HorizontalAlignment) -> void:
	var measured := face.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size).x
	var fit := maxi(1, floori(point_size * minf(1.0, (width - 2.0) / maxf(1.0, measured))))
	draw_string(face, origin, caption, alignment, floori(width), fit, tint)


func _region(x: float, y: float, width: float, height: float) -> Rect2:
	return Rect2(Vector2(x, y) * size, Vector2(width, height) * size)


func _draw_segment(from: Vector2, to: Vector2, tint: Color, stroke: float) -> void:
	draw_line(from * size, to * size, tint, stroke, true)
