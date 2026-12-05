extends Control

const FILL := preload("res://assets/ui/hud/health-fill.png")
const HEALTH_OUTLINE := preload("res://assets/ui/hud/health-red-outline.png")
const SPENT_OUTLINE := preload("res://assets/ui/hud/health-paper-outline.png")
const HEALTH := Color("#ac4f63")
const PAPER := Color("#f1e7e6")
const BOARD_WIDTH := 304.0
const FILL_RECT := Rect2(14.55, 5.70, 277.964, 44.59)

# Each sample stores the fraction of colored fill and the two outline edges
# measured from the Figma examples. The fill itself tracks HP linearly.
const OUTLINE_SAMPLES := [
	Vector3(0.0, 36.0, 23.0),
	Vector3(135.0 / 277.0, 179.0, 159.0),
	Vector3(215.0 / 277.0, 276.0, 249.0),
	Vector3(1.0, 304.0, 304.0),
]

var fraction := 1.0


func set_health(current: float, maximum: float, description: String) -> void:
	if tooltip_text != description:
		tooltip_text = description
	var remaining := clampf(current / maximum, 0.0, 1.0) if maximum > 0.0 else 0.0
	if not is_equal_approx(remaining, fraction):
		fraction = remaining
		queue_redraw()


func _draw() -> void:
	if size.x <= 0.0:
		return
	var unit := size.x / BOARD_WIDTH
	var next := 1
	while fraction > OUTLINE_SAMPLES[next].x:
		next += 1
	var low: Vector3 = OUTLINE_SAMPLES[next - 1]
	var high: Vector3 = OUTLINE_SAMPLES[next]
	var edges := low.lerp(high, inverse_lerp(low.x, high.x, fraction))
	_draw_outline(HEALTH_OUTLINE, -2.0, -2.0, edges.y + 4.0, unit)
	if fraction < 1.0:
		_draw_outline(SPENT_OUTLINE, edges.z - 2.0, 11.0, BOARD_WIDTH - edges.z + 4.0, unit)
	_draw_fill(0.0, fraction, unit, HEALTH)
	_draw_fill(fraction, 1.0, unit, PAPER)


func _draw_fill(left: float, right: float, unit: float, tint: Color) -> void:
	var span := right - left
	if span <= 0.0:
		return
	var source_size := FILL.get_size()
	var source := Rect2(left * source_size.x, 0.0, span * source_size.x, source_size.y)
	var dest := Rect2(FILL_RECT.position + Vector2(left * FILL_RECT.size.x, 0.0),
		Vector2(span * FILL_RECT.size.x, FILL_RECT.size.y))
	draw_texture_rect_region(FILL, Rect2(dest.position * unit, dest.size * unit), source, tint)


func _draw_outline(art: Texture2D, x: float, y: float, width: float, unit: float) -> void:
	# Preserve the Figma stroke and vertical ends when a frame changes width.
	var source := art.get_size()
	var source_cap := 24.0
	var cap := minf(6.0, width * .5)
	var dest := Rect2(x * unit, y * unit, width * unit, 47.0 * unit)
	draw_texture_rect_region(art, Rect2(dest.position, Vector2(cap * unit, dest.size.y)),
		Rect2(0.0, 0.0, source_cap, source.y))
	draw_texture_rect_region(art, Rect2(dest.position + Vector2(cap * unit, 0.0),
		Vector2((width - 2.0 * cap) * unit, dest.size.y)),
		Rect2(source_cap, 0.0, source.x - 2.0 * source_cap, source.y))
	draw_texture_rect_region(art, Rect2(dest.position + Vector2((width - cap) * unit, 0.0),
		Vector2(cap * unit, dest.size.y)),
		Rect2(source.x - source_cap, 0.0, source_cap, source.y))
