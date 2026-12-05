extends Node3D
## The visible speech follows resolved shot contacts. Its timing and palette never affect combat.

const Field := preload("res://scripts/world/world.gd")
const MAX_GLYPHS := 20
const GLYPHS := ["!", "?", "@", "#", "%", "&", "*", "()", "_", "+", "=", "~", "?!", "!.", "#!"]
const COLORS := [Color("#f6bd63"), Color("#ed8a91"), Color("#88d3cf"),
	Color("#aeb9ec"), Color("#f0d58b"), Color("#a9d594")]
const INK := Color("#302732")
const MUTED := Color("#d9c9b6")

var world: Field
var active: Array[Dictionary] = []
var available: Array[Label3D] = []


func setup(field: Field) -> void:
	world = field


func prepare_pool() -> void:
	while available.size() + active.size() < MAX_GLYPHS:
		available.append(_new_label())


func warmup_label() -> Label3D:
	var label := _make_label()
	label.text = "!?@#%&*()_+=~."
	return label


func flight(from: Vector3, to: Vector3, tick: int, pellet: int, weapon: String,
		reduced: bool) -> int:
	if not from.is_finite() or not to.is_finite() or not world.is_position_visible(from):
		return 0
	var distance := from.distance_to(to)
	if distance < 0.045:
		return 0
	var visible := world.scouted_line_interval(from, to)
	if visible.x < 0.0 or visible.y <= visible.x:
		return 0
	var reach := distance * visible.y
	if visible.y < 1.0:
		reach = maxf(0.0, reach - 0.13)
	if reach < 0.045:
		return 0
	var finish := from.lerp(to, reach / distance)
	var key := hash(Vector3i(tick, pellet, 83))
	var size := 1.0
	var travel_rate := 3.8
	match weapon:
		"weapon.smg":
			travel_rate = 3.1
			size = 0.90
		"weapon.shotgun":
			size = 1.06 if pellet == 0 else 0.80
		"weapon.sniper_rifle":
			travel_rate = 2.8
			size = 1.10
		"weapon.machine_gun":
			travel_rate = 3.5
			size = 0.93
	var duration := clampi(roundi(reach * travel_rate), 8, 24)
	var queued := _queue(from, finish, tick, duration, key, size, reduced, false)
	return duration if queued else 0


func emphasis(point: Vector3, direction: Vector3, tick: int, delay: int) -> bool:
	if not point.is_finite() or not direction.is_finite() or direction.is_zero_approx() or not world.is_position_visible(point):
		return false
	var glyph_point := point - direction.normalized() * 0.08 + Vector3.UP * 0.10
	var key := hash(Vector2i(tick, 211))
	return _queue(glyph_point, glyph_point, tick + delay, 13, key, 0.91, false, true)


func advance(tick: int) -> void:
	if active.is_empty():
		return
	var camera := get_viewport().get_camera_3d()
	var facing := camera.global_basis.orthonormalized() if is_instance_valid(camera) else Basis.IDENTITY
	for index in range(active.size() - 1, -1, -1):
		var effect := active[index]
		var label: Label3D = effect.label
		var age := tick - int(effect.start)
		var duration := int(effect.duration)
		if age < 0:
			continue
		if age >= duration:
			_release(index)
			continue
		var progress := float(age) / float(duration)
		var from: Vector3 = effect.from
		var to: Vector3 = effect.to
		var reduced := bool(effect.reduced)
		var arc := 4.0 * progress * (1.0 - progress)
		var point := from.lerp(to, progress)
		var angle := 0.0
		var size := float(effect.size)
		if bool(effect.emphasis):
			point.y += 0.11 * progress
			size *= lerpf(0.73, 1.15, minf(progress * 2.3, 1.0))
			angle = float(effect.lean) * (1.0 - progress)
		elif not reduced:
			point.y += 0.10 * arc
			size *= 0.88 + arc * 0.15
			angle = float(effect.lean) + sin(progress * PI * 1.7) * 0.20
		if not world.is_position_visible(point):
			_release(index)
			continue
		var opacity := 1.0 - smoothstep(0.63, 1.0, progress)
		var tint: Color = effect.tint
		label.position = point
		label.basis = (facing * Basis(Vector3.BACK, angle)).scaled(Vector3.ONE * size)
		label.modulate = Color(tint, opacity)
		label.outline_modulate = Color(INK, opacity)
		label.show()


func _queue(from: Vector3, to: Vector3, tick: int, duration: int, key: int, size: float,
		reduced: bool, is_emphasis: bool) -> bool:
	var label: Label3D
	if not available.is_empty():
		label = available.pop_back()
	elif active.size() < MAX_GLYPHS:
		label = _new_label()
	else:
		return false
	var tint: Color = MUTED if reduced else COLORS[posmod(key, COLORS.size())]
	var glyph: String = GLYPHS[posmod(key >> 7, GLYPHS.size())]
	label.text = ("?!" if (key & 1) != 0 else "!!") if is_emphasis else glyph
	label.modulate = tint
	label.outline_modulate = INK
	label.position = from
	if not is_emphasis:
		var camera := get_viewport().get_camera_3d()
		var facing := camera.global_basis.orthonormalized() if is_instance_valid(camera) else Basis.IDENTITY
		label.basis = facing.scaled(Vector3.ONE * size)
		label.show()
	active.append({"label": label, "from": from, "to": to, "start": tick, "duration": duration,
		"tint": tint, "size": size, "lean": float(posmod(key >> 11, 13) - 6) * 0.057,
		"reduced": reduced, "emphasis": is_emphasis})
	return true


func _make_label() -> Label3D:
	var label := Label3D.new()
	label.font_size = 42
	label.outline_size = 6
	label.pixel_size = 0.0093
	label.shaded = false
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return label


func _new_label() -> Label3D:
	var label := _make_label()
	label.hide()
	add_child(label)
	return label


func _release(index: int) -> void:
	var label: Label3D = active[index].label
	label.hide()
	available.append(label)
	active.remove_at(index)
