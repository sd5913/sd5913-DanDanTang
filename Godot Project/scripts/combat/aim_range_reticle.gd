extends Node3D

## The caller supplies the authorized target, blocker, and nominal weapon radius.
## The reference ring is flat geometry. It neither reads terrain nor tests depth.

const TARGET_RADIUS := 0.295
const TARGET_LIFT := 0.052
const GUIDE_LIFT := 0.026
const FAILURE_TIME := 0.22
const INK := Color("#18212b")
const GREEN := Color("#60dca9")
const NEAR_GREEN := Color("#9bdf90")
const YELLOW := Color("#efd077")
const ORANGE := Color("#f2a76d")
const RED := Color("#ee766e")
const PAPER := Color("#efe8d0")
const GUIDE := Color("#c1cee0")
const BLOCKER_TINT := Color("#e8a77d")

# Arc count, arc fill, and stroke width for each existing device.
const STYLES := {
	"weapon.pistol": Vector3(4.0, 0.76, 0.024),
	"weapon.smg": Vector3(6.0, 0.65, 0.022),
	"weapon.shotgun": Vector3(3.0, 0.64, 0.028),
	"weapon.sniper_rifle": Vector3(4.0, 0.57, 0.020),
	"weapon.machine_gun": Vector3(6.0, 0.74, 0.027),
}

var _reference: MeshInstance3D
var _aim_outline: MeshInstance3D
var _aim_ring: MeshInstance3D
var _limit_outline: MeshInstance3D
var _limit_marks: MeshInstance3D
var _blocker_outline: MeshInstance3D
var _blocker_mark: MeshInstance3D
var _target_shapes: Dictionary = {}
var _current_weapon := ""
var _current_blocked := false
var _failure_left := 0.0


func configure(_world) -> void:
	_ensure_meshes()


func warmup_meshes() -> Array[MeshInstance3D]:
	_ensure_meshes()
	return [_reference, _aim_outline, _aim_ring, _limit_outline, _limit_marks,
		_blocker_outline, _blocker_mark]


func present(target: Vector3, center: Vector3, range_m: float, ratio: float, weapon_id: String,
		blocker: Vector3, clamped: bool, active: bool, delta: float, reduced_flash: bool = false) -> void:
	_ensure_meshes()
	var has_target := target.is_finite()
	var has_blocker := blocker.is_finite()
	var has_reference := center.is_finite() and is_finite(range_m) and range_m > 0.0
	visible = has_target or has_reference or has_blocker
	_reference.visible = has_reference
	if has_reference:
		_reference.global_position = center + Vector3.UP * GUIDE_LIFT
		_reference.scale = Vector3(range_m, 1.0, range_m)
		var guide_opacity := 0.22 if active else 0.16
		_tint(_reference, Color(GUIDE, guide_opacity))

	var distance_fraction := clampf(ratio, 0.0, 1.0) if is_finite(ratio) else 0.0
	if clamped:
		distance_fraction = 1.0
	var margin := smoothstep(0.60, 1.0, distance_fraction)
	_aim_outline.visible = has_target
	_aim_ring.visible = has_target
	_limit_outline.visible = has_target and margin > 0.025
	_limit_marks.visible = _limit_outline.visible
	if has_target:
		_select_style(weapon_id, has_blocker)
		var ink_color := _range_color(distance_fraction)
		var contraction := 0.045 if reduced_flash else 0.092
		var scale_value := 1.0 - contraction * (_failure_left / FAILURE_TIME)
		var aim_point := target + Vector3.UP * TARGET_LIFT
		_place(_aim_outline, aim_point, scale_value)
		_place(_aim_ring, aim_point, scale_value)
		_place(_limit_outline, aim_point, scale_value)
		_place(_limit_marks, aim_point, scale_value)
		_tint(_aim_ring, Color(ink_color, 0.95))
		_tint(_limit_outline, Color(INK, margin * 0.78))
		_tint(_limit_marks, Color(ink_color.lerp(PAPER, 0.14), margin * 0.94))

	_blocker_outline.visible = has_blocker
	_blocker_mark.visible = has_blocker
	if has_blocker:
		var blocker_point := blocker + Vector3.UP * TARGET_LIFT
		_blocker_outline.global_position = blocker_point
		_blocker_mark.global_position = blocker_point

	_failure_left = maxf(0.0, _failure_left - maxf(0.0, delta))


func hide_feedback() -> void:
	hide()
	_failure_left = 0.0


func pulse_failure() -> void:
	if _failure_left <= 0.0:
		_failure_left = FAILURE_TIME


func _ensure_meshes() -> void:
	if _reference != null:
		return
	for weapon in STYLES:
		var style: Vector3 = STYLES[weapon]
		var count := int(style.x)
		_target_shapes[weapon] = [
			_ring_mesh(count, style.y, TARGET_RADIUS, style.z + 0.018),
			_ring_mesh(count, style.y, TARGET_RADIUS, style.z),
			_ring_mesh(count, style.y * 0.56, TARGET_RADIUS, style.z + 0.018),
			_ring_mesh(count, style.y * 0.56, TARGET_RADIUS, style.z),
		]
	var first: Array = _target_shapes["weapon.pistol"]
	_reference = _marker("RangeReference", _ring_mesh(64, 0.54, 1.0, 0.0036), GUIDE, -5)
	_aim_outline = _marker("AimOutline", first[0], Color(INK, 0.88), 1)
	_aim_ring = _marker("AimRing", first[1], GREEN, 2)
	_limit_outline = _marker("LimitOutline", _ring_mesh(4, 0.22, 0.372, 0.036), INK, 1)
	_limit_marks = _marker("LimitMarks", _ring_mesh(4, 0.22, 0.372, 0.018), RED, 2)
	_blocker_outline = _marker("BlockerOutline", _cross_mesh(0.034), Color(INK, 0.90), 3)
	_blocker_mark = _marker("VisibleBlocker", _cross_mesh(0.017), BLOCKER_TINT, 4)
	_current_weapon = "weapon.pistol"
	hide()


func _select_style(weapon: String, blocked: bool) -> void:
	var style_id := weapon if STYLES.has(weapon) else "weapon.pistol"
	if style_id == _current_weapon and blocked == _current_blocked:
		return
	var shapes: Array = _target_shapes[style_id]
	var base := 2 if blocked else 0
	_aim_outline.mesh = shapes[base]
	_aim_ring.mesh = shapes[base + 1]
	_current_weapon = style_id
	_current_blocked = blocked


func _range_color(fraction: float) -> Color:
	if fraction <= 0.60:
		return GREEN.lerp(NEAR_GREEN, smoothstep(0.0, 0.60, fraction))
	if fraction <= 0.85:
		return NEAR_GREEN.lerp(YELLOW, smoothstep(0.60, 0.85, fraction))
	if fraction <= 0.94:
		return YELLOW.lerp(ORANGE, smoothstep(0.85, 0.94, fraction))
	return ORANGE.lerp(RED, smoothstep(0.94, 1.0, fraction))


func _place(marker: MeshInstance3D, point: Vector3, amount: float) -> void:
	marker.global_position = point
	marker.scale = Vector3(amount, 1.0, amount)


func _tint(marker: MeshInstance3D, color: Color) -> void:
	var material := marker.material_override as StandardMaterial3D
	if material.albedo_color != color:
		material.albedo_color = color


func _marker(label: String, shape: Mesh, color: Color, priority: int) -> MeshInstance3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.no_depth_test = true
	material.vertex_color_use_as_albedo = true
	material.render_priority = priority
	material.albedo_color = color
	var marker := MeshInstance3D.new()
	marker.name = label
	marker.mesh = shape
	marker.material_override = material
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	marker.visible = false
	add_child(marker)
	return marker


func _ring_mesh(count: int, duty: float, radius: float, width: float) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sector := TAU / float(count)
	var steps := maxi(2, ceili(40.0 / float(count)))
	for segment in count:
		var start := sector * (float(segment) + (1.0 - duty) * 0.5)
		for index in steps:
			var a := start + duty * sector * float(index) / float(steps)
			var b := start + duty * sector * float(index + 1) / float(steps)
			_stroke(tool, _arc_point(a, radius), _arc_point(b, radius), width)
	return tool.commit()


func _arc_point(angle: float, radius: float) -> Vector2:
	# A small stroke variation is fixed in the mesh and never animated.
	var variation := 0.0009 * sin(angle * 7.0) if radius < 0.5 else 0.0
	return Vector2(cos(angle), sin(angle)) * (radius + variation)


func _cross_mesh(width: float) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_stroke(tool, Vector2(-0.078, -0.078), Vector2(0.078, 0.078), width)
	_stroke(tool, Vector2(0.078, -0.078), Vector2(-0.078, 0.078), width)
	return tool.commit()


func _stroke(tool: SurfaceTool, start: Vector2, end: Vector2, width: float) -> void:
	var along := (end - start).normalized()
	var side := Vector2(-along.y, along.x) * width
	_band(tool, start - side * 0.64, end - side * 0.64,
		end - side * 0.35, start - side * 0.35, 0.0, 1.0)
	_band(tool, start - side * 0.35, end - side * 0.35,
		end + side * 0.35, start + side * 0.35, 1.0, 1.0)
	_band(tool, start + side * 0.35, end + side * 0.35,
		end + side * 0.64, start + side * 0.64, 1.0, 0.0)


func _band(tool: SurfaceTool, a: Vector2, b: Vector2, c: Vector2, d: Vector2,
		near_alpha: float, far_alpha: float) -> void:
	_vertex(tool, a, near_alpha)
	_vertex(tool, b, near_alpha)
	_vertex(tool, c, far_alpha)
	_vertex(tool, a, near_alpha)
	_vertex(tool, c, far_alpha)
	_vertex(tool, d, far_alpha)


func _vertex(tool: SurfaceTool, point: Vector2, opacity: float) -> void:
	tool.set_color(Color(1.0, 1.0, 1.0, opacity))
	tool.add_vertex(Vector3(point.x, 0.0, point.y))
