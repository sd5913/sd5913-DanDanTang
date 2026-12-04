extends RefCounted
## A visual mask for the upper face of known obstacles between the camera and visible subjects.

const Layout := preload("res://scripts/world/world_layout.gd")
const Layout03 := preload("res://scripts/world/office_layout03_fixtures.gd")
const SAMPLE_INTERVAL := 1.0 / 30.0
const FADE_IN := 0.055
const FADE_OUT := 0.13
const CLEAR_AFTER := 0.10
const MAX_SCAN_RISE := 3.6
const SCAN_STEP := 0.18
const MARKER_RANGE_SQUARED := 45.0
const ENEMY_LIMIT := 8
const FURNITURE_VIEW_LIMIT := 2
const NEARBY_FURNITURE := [
	Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT,
	Vector2i(1, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(-1, -1),
]

var strength: Dictionary[int, float] = {}
var _seen_until: Dictionary[int, float] = {}
var _next_sample := 0.0
var _clock := 0.0


func update(camera: Camera3D, viewer: Vector3, enemies: PackedVector3Array, markers: PackedVector3Array,
		layout: Layout, terrain: PackedByteArray, fog: PackedByteArray, delta: float) -> Dictionary[int, int]:
	_clock += delta
	var back := camera.global_transform.basis.z
	if _next_sample <= _clock:
		_next_sample = _clock + SAMPLE_INTERVAL
		_cast_visible(camera, viewer, back, 0.16, layout, terrain, fog)
		_cast_visible(camera, viewer + Vector3.UP * 0.40, back, 0.12, layout, terrain, fog)
		if layout.recipe_version >= Layout.OFFICE_RECIPE_VERSION:
			_cast_visible_furniture(camera, viewer, back, layout, terrain, fog)
		var used := 0
		for target in enemies:
			if target.distance_squared_to(viewer) > MARKER_RANGE_SQUARED or not _currently_known(target, fog):
				continue
			_cast_visible(camera, target + Vector3.UP * 0.28, back, 0.12, layout, terrain, fog)
			used += 1
			if used >= ENEMY_LIMIT:
				break
		for target in markers:
			if target.distance_squared_to(viewer) <= MARKER_RANGE_SQUARED and _currently_known(target, fog):
				_cast_visible(camera, target, back, 0.10, layout, terrain, fog)
	var changed: Dictionary[int, int] = {}
	for id: int in _seen_until.keys():
		var remembered := fog[id * 4] == 255
		var want := remembered and _seen_until[id] >= _clock
		var fade_duration := FADE_IN if want else FADE_OUT
		var old := float(strength.get(id, 0.0))
		var value := lerpf(old, 1.0 if want else 0.0, 1.0 - exp(-delta / fade_duration)) if remembered else 0.0
		if not want and value < 0.008:
			value = 0.0
			strength.erase(id)
			_seen_until.erase(id)
		else:
			strength[id] = value
		var encoded := roundi(value * 255.0)
		if fog[id * 4 + 3] != encoded:
			changed[id] = encoded
	return changed


func _cast_visible_furniture(camera: Camera3D, viewer: Vector3, back: Vector3, layout: Layout,
		terrain: PackedByteArray, fog: PackedByteArray) -> void:
	var at := _cell(viewer)
	var toward_camera := Vector3(back.x, 0.0, back.z).normalized()
	var used := 0
	for offset: Vector2i in NEARBY_FURNITURE:
		var cell := at + offset
		if not Layout.inside(cell):
			continue
		var id := Layout.index(cell)
		if terrain[id] != Layout.Terrain.SOIL or fog[id * 4] != 255 or layout.furniture_id_at(id) < 0:
			continue
		var support := Layout.support_height(layout.level[id], layout.slopes[id], 0.5, 0.5)
		var target := Vector3(cell.x + 0.5, support + 0.18, cell.y + 0.5) + toward_camera * 0.23
		_cast_visible(camera, target, back, 0.10, layout, terrain, fog, true)
		used += 1
		if used >= FURNITURE_VIEW_LIMIT:
			break


func _cast_visible(camera: Camera3D, target: Vector3, back: Vector3, half_width: float,
		layout: Layout, terrain: PackedByteArray, fog: PackedByteArray, architecture_only: bool = false) -> void:
	var toward_camera := back
	if camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		if camera.is_position_behind(target):
			return
		toward_camera = (camera.global_position - target).normalized()
	if toward_camera.y <= 0.5:
		return
	var rise := toward_camera / toward_camera.y
	_cast(target, rise, half_width, layout, terrain, fog, architecture_only)


func _cast(target: Vector3, rise: Vector3, half_width: float, layout: Layout,
		terrain: PackedByteArray, fog: PackedByteArray, architecture_only: bool) -> void:
	var anchor_cell := _cell(target)
	var across := Vector3(rise.z, 0.0, -rise.x).normalized() * half_width
	if across.is_zero_approx():
		return
	var native := layout.recipe_version >= Layout.OFFICE_RECIPE_VERSION
	var tall_walls := layout.recipe_version >= Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION
	var max_rise := Layout03.WALL_HEIGHT if tall_walls else MAX_SCAN_RISE
	var seen_until := _clock + CLEAR_AFTER
	for side: float in [-1.0, 0.0, 1.0]:
		var origin := target + across * side
		var previous_cell := anchor_cell
		var check_height := false
		var cell_id := -1
		var cell_origin := Vector2.ZERO
		var elevation := 0
		var slope := 0
		var obstacle := 0.0
		for step in range(1, ceili(max_rise / SCAN_STEP) + 1):
			var point := origin + rise * (float(step) * SCAN_STEP)
			var cell := _cell(point)
			if cell != previous_cell:
				previous_cell = cell
				check_height = false
				if cell == anchor_cell or not Layout.inside(cell):
					continue
				cell_id = Layout.index(cell)
				if fog[cell_id * 4] != 255:
					continue
				var kind := int(terrain[cell_id])
				var grade := int(layout.grade[cell_id])
				var exact_furniture := native and layout.furniture_id_at(cell_id) >= 0
				if architecture_only and exact_furniture:
					continue
				var office_partition := native and kind == Layout.Terrain.SOIL and not exact_furniture
				if kind != Layout.Terrain.ROCK and not office_partition and (kind != Layout.Terrain.SOIL or grade < 3):
					continue
				cell_origin = Vector2(cell)
				elevation = layout.level[cell_id]
				slope = layout.slopes[cell_id]
				obstacle = layout.obstacle_rise(cell_id, kind)
				if tall_walls and kind == Layout.Terrain.ROCK and not exact_furniture:
					obstacle = Layout03.WALL_HEIGHT
				check_height = true
			if not check_height:
				continue
			var offset := Vector2(point.x, point.z) - cell_origin
			var support := Layout.support_height(elevation, slope, offset.x, offset.y)
			var height := point.y - support
			if height > 0.36 and height <= obstacle:
				_seen_until[cell_id] = seen_until
				# Later samples in this cell can only write the same expiry.
				check_height = false



func _currently_known(point: Vector3, fog: PackedByteArray) -> bool:
	var cell := _cell(point)
	return Layout.inside(cell) and fog[Layout.index(cell) * 4] == 255


func _cell(point: Vector3) -> Vector2i:
	return Vector2i(floori(point.x), floori(point.z))
