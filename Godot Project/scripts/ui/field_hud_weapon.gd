extends "res://scripts/ui/field_hud_icon.gd"

const DIAMOND := preload("res://assets/ui/hud/weapon-diamond.png")
const DIAMOND_SIDE := 90.36
const SELECTED := Color("#ebc866")
const EMPTY_MARK := Color("#877982")

var _weapon_icon: Texture2D
var _selected := false


func setup_weapon(key_paper: Texture2D, font: Font, caption: String, left_slot: bool) -> void:
	var art_x := 61.07 if left_slot else 0.0
	set_art_frame(Rect2(Vector2(art_x, 0.0), Vector2.ONE * DIAMOND_SIDE), true)
	var key_x := 0.0 if left_slot else 104.0
	setup(key_paper, font, caption, Vector2(key_x, 29.25), 32.0, (97.0 - DIAMOND_SIDE) * .5)
	set_art(DIAMOND, DIAMOND)


func set_weapon(icon: Texture2D, selected: bool) -> void:
	if _weapon_icon == icon and _selected == selected:
		return
	_weapon_icon = icon
	_selected = selected
	queue_redraw()


func _draw() -> void:
	super._draw()
	var center := _art_frame.get_center() * _unit
	if _weapon_icon != null:
		var extent := _weapon_icon.get_size()
		extent *= 44.0 * _unit / maxf(extent.x, extent.y)
		draw_texture_rect(_weapon_icon, Rect2(center - extent * .5, extent), false)
	else:
		var dash := Vector2(9.0 * _unit, 0.0)
		draw_line(center - dash, center + dash, EMPTY_MARK, 2.0 * _unit, true)
	if _selected or is_hovered() and not disabled:
		var radius := (DIAMOND_SIDE * .5 - 3.5) * _unit
		var outline := PackedVector2Array([
			center + Vector2(0.0, -radius), center + Vector2(radius, 0.0),
			center + Vector2(0.0, radius), center + Vector2(-radius, 0.0),
			center + Vector2(0.0, -radius),
		])
		if _selected:
			draw_polyline(outline, KEY_INK, 4.0 * _unit, true)
			draw_polyline(outline, SELECTED, 2.3 * _unit, true)
		else:
			draw_polyline(outline, KEY_INK, 2.0 * _unit, true)
