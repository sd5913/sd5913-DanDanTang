extends Node3D
## Mounts original props on presentational blocker plinths. Visibility follows the existing fog and veil.

const Layout := preload("res://scripts/world/world_layout.gd")
const FloorPlan := preload("res://scripts/world/office_floor_plan.gd")
const Fixtures := preload("res://scripts/world/office_floor_fixtures.gd")
const BoundaryWalls := preload("res://scripts/world/office_boundary_walls.gd")
const PRINTER := preload("res://assets/isometric_office/props/printer.tscn")
const COFFEE := preload("res://assets/office_60s/props/coffee_maker.tscn")
const WATER := preload("res://assets/office_60s/props/water_dispenser.tscn")
const STORAGE := preload("res://assets/isometric_office/props/storage_cabinet.tscn")
const REEL := preload("res://assets/office_60s/props/reel_equipment_cabinet.tscn")
const PLANT := preload("res://assets/office_60s/props/potted_plant.tscn")
const ROOM_PROPS := {
	FloorPlan.Zone.RECEPTION: [PLANT],
	FloorPlan.Zone.PRINT: [PRINTER],
	FloorPlan.Zone.PANTRY: [WATER, COFFEE],
	FloorPlan.Zone.ARCHIVE: [STORAGE],
	FloorPlan.Zone.IT_SERVICE: [REEL, REEL],
	FloorPlan.Zone.STORAGE: [STORAGE],
}
const CLOCK := preload("res://assets/isometric_office/props/wall_clock.tscn")
const PICTURE := preload("res://assets/isometric_office/props/framed_picture.tscn")
const NOTICE := preload("res://assets/office_60s/props/notice_board.tscn")
const REMOTE := preload("res://assets/isometric_office/props/remote_control.tscn")
const KEYBOARD := preload("res://assets/isometric_office/props/keyboard.tscn")
const MUG := preload("res://assets/office_60s/props/mug.tscn")
const BINDER := preload("res://assets/office_60s/props/file_binder.tscn")
const BOOK := preload("res://assets/isometric_office/props/book.tscn")
const PAPER := preload("res://assets/office_60s/props/paper_stack.tscn")
const WALL_PROPS := {
	FloorPlan.Zone.WORKSTATIONS: [CLOCK, NOTICE],
	FloorPlan.Zone.MEETING: [NOTICE],
	FloorPlan.Zone.LARGE_MEETING: [NOTICE],
	FloorPlan.Zone.EXECUTIVE: [PICTURE, CLOCK],
	FloorPlan.Zone.RECEPTION: [PICTURE, CLOCK],
	FloorPlan.Zone.PRINT: [NOTICE],
	FloorPlan.Zone.PANTRY: [CLOCK],
	FloorPlan.Zone.ARCHIVE: [NOTICE],
	FloorPlan.Zone.IT_SERVICE: [NOTICE],
	FloorPlan.Zone.STORAGE: [NOTICE],
	FloorPlan.Zone.CORRIDOR: [CLOCK, NOTICE, PICTURE],
}
const EDGE_PROPS := {
	FloorPlan.Zone.WORKSTATIONS: [PAPER, KEYBOARD],
	FloorPlan.Zone.MEETING: [REMOTE],
	FloorPlan.Zone.LARGE_MEETING: [REMOTE],
	FloorPlan.Zone.EXECUTIVE: [PLANT],
	FloorPlan.Zone.RECEPTION: [PLANT],
	FloorPlan.Zone.PRINT: [PAPER, BINDER],
	FloorPlan.Zone.PANTRY: [MUG],
	FloorPlan.Zone.ARCHIVE: [BOOK, BINDER],
	FloorPlan.Zone.IT_SERVICE: [KEYBOARD, REMOTE],
	FloorPlan.Zone.STORAGE: [BOOK, BINDER],
	FloorPlan.Zone.CORRIDOR: [PLANT],
}
const MAX_PROPS := 64
const VEIL_HIDE_ALPHA := 13
const FRONT_EDGE := 0.47
const PROP_WIDTH := 0.74
const PROP_DEPTH := 0.30
const PLINTH_TOP := 0.074
const HEADROOM := 0.035


class PropModel:
	var mesh: Mesh
	var override_all: Material
	var overrides: Array[Material] = []
	var source_transform: Transform3D
	var bounds: AABB


var _models: Dictionary[PackedScene, PropModel] = {}
var _props: Dictionary[int, MeshInstance3D] = {}
var _window := Rect2i()
var _wall_ground := {}
var _prop_rechecks := {}


func setup(layout: Layout, rooms: Array[Dictionary]) -> void:
	for old: MeshInstance3D in _props.values():
		remove_child(old)
		old.queue_free()
	_props.clear()
	_wall_ground.clear()
	_prop_rechecks.clear()
	_window = Rect2i()
	if layout.recipe_version < Layout.OFFICE_ROOM_RECIPE_VERSION:
		return

	var excluded := {}
	for site: Dictionary in layout.sites:
		excluded[site.get("entrance", Layout.INVALID)] = true
		for cell: Vector2i in site.get("breach_cells", []):
			excluded[cell] = true
	for route in [layout.camp_gate, layout.camp_approach]:
		for cell: Vector2i in route:
			excluded[cell] = true
	if layout.recipe_version >= Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION:
		for site: Dictionary in layout.sites:
			excluded[site.get("cell", Layout.INVALID)] = true
		_place_layout03_props(layout, rooms, excluded)
		return
	for room in rooms:
		var zone: int = room.zone
		if not ROOM_PROPS.has(zone):
			continue
		var floors := {}
		for cell: Vector2i in room.floors:
			floors[cell] = true
		for scene: PackedScene in ROOM_PROPS[zone]:
			if _props.size() >= MAX_PROPS:
				return
			var mount := _select_mount(layout, room, floors, excluded)
			if not mount.is_empty():
				_add_prop(layout, mount.cell, mount.facing, scene, zone)


func sync(window: Rect2i, remembered: PackedByteArray, fog: PackedByteArray) -> void:
	_window = window
	for id: int in _props:
		sync_veil(id, remembered, fog)


func sync_veil(id: int, remembered: PackedByteArray, fog: PackedByteArray) -> void:
	_sync_prop(id, remembered, fog)
	for owner_id: int in _prop_rechecks.get(id, []):
		_sync_prop(owner_id, remembered, fog)


func _sync_prop(id: int, remembered: PackedByteArray, fog: PackedByteArray) -> void:
	if not _props.has(id):
		return
	var pixel := id * 4
	var show := (pixel + 3 < fog.size() and id < remembered.size()
		and _window.has_point(Layout.coordinate(id)) and remembered[id] == int(
			_props[id].get_meta(&"office_prop_terrain", Layout.Terrain.SOIL))
		and fog[pixel] == 255 and fog[pixel + 3] < VEIL_HIDE_ALPHA)
	if show and _wall_ground.has(id):
		var floor_id: int = _wall_ground[id]
		show = remembered[floor_id] == Layout.Terrain.GROUND and fog[floor_id * 4] == 255
	_props[id].visible = show


func dressing_at(cell: Vector2i) -> Dictionary:
	if not Layout.inside(cell):
		return {}
	var prop := _props.get(Layout.index(cell)) as MeshInstance3D
	if prop == null:
		return {}
	return {
		"source": prop.get_meta(&"office_prop_source"),
		"zone": prop.get_meta(&"office_prop_zone"),
		"mount": prop.get_meta(&"office_prop_mount", "legacy"),
		"facing": prop.get_meta(&"office_prop_facing", Vector2i.ZERO),
		"face_ground": Layout.coordinate(_wall_ground[Layout.index(cell)])
			if _wall_ground.has(Layout.index(cell)) else Layout.INVALID,
		"bounds": prop.transform * prop.mesh.get_aabb(),
		"shown": prop.visible,
	}


func _place_layout03_props(layout: Layout, rooms: Array[Dictionary], excluded: Dictionary) -> void:
	for room: Dictionary in rooms:
		var zone: int = room.zone
		if WALL_PROPS.has(zone):
			_place_layout03_pair(layout, room.floors, zone, room.anchor, excluded)

	# Corridor placements only use naturally exposed edges. Keep route centers clear.
	for route: Array in layout.routes.values():
		for index in range(9, route.size() - 9, 18):
			if _props.size() >= MAX_PROPS:
				return
			var at: Vector2i = route[index]
			var frontage := [at, at + Vector2i.LEFT, at + Vector2i.RIGHT,
				at + Vector2i.UP, at + Vector2i.DOWN]
			_place_layout03_pair(layout, frontage, FloorPlan.Zone.CORRIDOR, at, excluded)


func _place_layout03_pair(layout: Layout, floors: Array, zone: int, anchor: Vector2i, excluded: Dictionary) -> void:
	if _props.size() >= MAX_PROPS:
		return
	var wall_pick := _prop_scene(WALL_PROPS[zone], layout.seed_effective, anchor, 1)
	var edge_pick := _prop_scene(EDGE_PROPS[zone], layout.seed_effective, anchor, 2)
	var mount := _layout03_mount(layout, floors, anchor, excluded, true)
	if not mount.is_empty():
		_add_layout03_prop(layout, mount.cell, mount.facing, wall_pick, zone, true)
	if _props.size() >= MAX_PROPS:
		return
	mount = _layout03_mount(layout, floors, anchor, excluded, false)
	if not mount.is_empty():
		_add_layout03_prop(layout, mount.cell, mount.facing, edge_pick, zone, false)


func _prop_scene(choices: Array, seed: int, anchor: Vector2i, salt: int) -> PackedScene:
	return choices[posmod(hash(Vector3i(anchor.x, anchor.y, seed ^ salt)), choices.size())]


func _layout03_mount(layout: Layout, floors: Array, anchor: Vector2i,
		excluded: Dictionary, wall_mount: bool) -> Dictionary:
	var pick := {}
	var lowest := 0x7fffffff
	for floor_cell: Vector2i in floors:
		if not Layout.inside(floor_cell) or excluded.has(floor_cell):
			continue
		var floor_id := Layout.index(floor_cell)
		if (layout.kind[floor_id] != Layout.Terrain.GROUND or layout.reserved[floor_id] != 0
				or layout.slopes[floor_id] != Layout.Slope.FLAT):
			continue
		for normal: Vector2i in Layout.DIRECTIONS:
			var rock_cell := floor_cell - normal
			if not _plain_wall(layout, rock_cell, layout.level[floor_id]) or excluded.has(rock_cell):
				continue
			if wall_mount:
				var tangent := Vector2i(-normal.y, normal.x)
				if not (_plain_wall(layout, rock_cell + tangent, layout.level[floor_id])
						and _plain_wall(layout, rock_cell - tangent, layout.level[floor_id])):
					continue
			var spot := rock_cell if wall_mount else floor_cell
			if _props.has(Layout.index(spot)):
				continue
			var distance := floor_cell.distance_squared_to(anchor)
			var score := distance * 128 + posmod(hash(Vector3i(spot.x, spot.y, layout.seed_effective)), 128)
			if score < lowest:
				pick = {"cell": spot, "facing": normal}
				lowest = score
	return pick


func _plain_wall(layout: Layout, cell: Vector2i, level_index: int) -> bool:
	if not Layout.inside(cell):
		return false
	var id := Layout.index(cell)
	return (layout.kind[id] == Layout.Terrain.ROCK and layout.slopes[id] == Layout.Slope.FLAT
		and layout.level[id] == level_index and layout.furniture_id_at(id) < 0)


func _add_layout03_prop(layout: Layout, cell: Vector2i, facing: Vector2i, scene: PackedScene,
		zone: int, wall_mount: bool) -> void:
	var model := _model_for(scene)
	if model == null:
		return
	var id := Layout.index(cell)
	var support := Layout.support_height(layout.level[id], Layout.Slope.FLAT, 0.5, 0.5)
	var limits := Vector3(0.70, 0.55, 0.12) if wall_mount else Vector3(0.22, 0.33, 0.17)
	var ratio := limits / model.bounds.size
	var scale := minf(1.0, minf(ratio.x, minf(ratio.y, ratio.z)))
	var pivot := model.bounds.get_center()
	pivot.y = model.bounds.position.y
	var depth := model.bounds.size.z * scale
	var target := (Vector3(0.0, 1.18, BoundaryWalls.FACE_OFFSET + depth * 0.5 + 0.008) if wall_mount
		else Vector3(0.11, 0.015, -0.405))
	var fitted := Transform3D(Basis.from_scale(Vector3.ONE * scale), target - pivot * scale)
	var pose := Transform3D(Basis(Vector3.UP, Fixtures.entrance_yaw(facing)),
		Vector3(cell.x + 0.5, support, cell.y + 0.5))
	var prop := _place_visual(id, scene, model, pose * fitted, zone)
	prop.set_meta(&"office_prop_terrain", Layout.Terrain.ROCK if wall_mount else Layout.Terrain.GROUND)
	prop.set_meta(&"office_prop_mount", "wall" if wall_mount else "floor_edge")
	prop.set_meta(&"office_prop_facing", facing)
	if wall_mount:
		_register_mount_face(id, cell, facing)


func _register_mount_face(id: int, cell: Vector2i, facing: Vector2i) -> void:
	var floor_cell := cell + facing
	var floor_id := Layout.index(floor_cell)
	_wall_ground[id] = floor_id
	_link_mount_recheck(floor_id, id)


func _link_mount_recheck(changed_id: int, owner_id: int) -> void:
	if not _prop_rechecks.has(changed_id):
		_prop_rechecks[changed_id] = []
	_prop_rechecks[changed_id].append(owner_id)


func _select_mount(layout: Layout, room: Dictionary, floors: Dictionary, excluded: Dictionary) -> Dictionary:
	var anchor: Vector2i = room.anchor
	var preferred: Vector2i = room.direction
	var best_score := 0x7fffffff
	var result := {}
	for cell: Vector2i in room.fringe:
		if not Layout.inside(cell):
			continue
		var id := Layout.index(cell)
		if _props.has(id) or excluded.has(cell) or layout.reserved[id] != 0 or layout.kind[id] != Layout.Terrain.SOIL \
				or layout.grade[id] < 1 or layout.grade[id] > 3 or layout.slopes[id] != Layout.Slope.FLAT \
				or layout.furniture_id_at(id) >= 0:
			continue
		var facing := _floor_facing(layout, id, cell, preferred, floors)
		if facing == Vector2i.ZERO:
			continue
		var score := (cell.distance_squared_to(anchor) * 2 + int(facing != preferred)) * Layout.SIZE + id
		if score < best_score:
			best_score = score
			result = {"cell": cell, "facing": facing}
	return result


func _floor_facing(layout: Layout, id: int, cell: Vector2i, preferred: Vector2i, floors: Dictionary) -> Vector2i:
	var facing := Vector2i.ZERO
	for side: Vector2i in Layout.DIRECTIONS:
		var adjacent := cell + side
		if not floors.has(adjacent):
			continue
		var neighbor := Layout.index(adjacent)
		if layout.kind[neighbor] != Layout.Terrain.GROUND or layout.level[neighbor] != layout.level[id] \
				or layout.slopes[neighbor] != Layout.Slope.FLAT:
			continue
		if side == preferred:
			return side
		if facing == Vector2i.ZERO:
			facing = side
	return facing


func _add_prop(layout: Layout, cell: Vector2i, facing: Vector2i, scene: PackedScene, zone: int) -> void:
	var model := _model_for(scene)
	if model == null:
		return
	var id := Layout.index(cell)
	var support := Layout.support_height(layout.level[id], layout.slopes[id], 0.5, 0.5)
	var max_y := Layout.obstacle_height(Layout.Terrain.SOIL, layout.grade[id]) - PLINTH_TOP - HEADROOM
	var limits := Vector3(PROP_WIDTH, max_y, PROP_DEPTH) / model.bounds.size
	var scale := minf(1.0, minf(limits.x, minf(limits.y, limits.z)))
	var pivot := model.bounds.get_center()
	pivot.y = model.bounds.position.y
	var front := FRONT_EDGE - model.bounds.size.z * scale * 0.5
	var fitted := Transform3D(Basis.from_scale(Vector3.ONE * scale), Vector3(0.0, PLINTH_TOP, front) - pivot * scale)
	var cell_pose := Transform3D(Basis(Vector3.UP, Fixtures.entrance_yaw(facing)), Vector3(cell.x + 0.5, support, cell.y + 0.5))

	_place_visual(id, scene, model, cell_pose * fitted, zone)


func _place_visual(id: int, scene: PackedScene, model: PropModel, pose: Transform3D, zone: int) -> MeshInstance3D:
	var cell := Layout.coordinate(id)
	var prop := MeshInstance3D.new()
	prop.name = "OfficeProp_%d_%d" % [cell.x, cell.y]
	prop.mesh = model.mesh
	prop.material_override = model.override_all
	for surface in model.overrides.size():
		if model.overrides[surface] != null:
			prop.set_surface_override_material(surface, model.overrides[surface])
	prop.transform = pose * model.source_transform
	prop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	prop.visible = false
	prop.set_meta(&"office_prop_source", scene.resource_path)
	prop.set_meta(&"office_prop_zone", zone)
	add_child(prop)
	_props[id] = prop
	return prop


func _model_for(scene: PackedScene) -> PropModel:
	if _models.has(scene):
		return _models[scene]
	var original := scene.instantiate() as Node3D
	var mesh := original.get_node_or_null(^"Mesh") as MeshInstance3D
	if mesh == null or mesh.mesh == null:
		original.free()
		return null
	var model := PropModel.new()
	model.mesh = mesh.mesh
	model.override_all = mesh.material_override
	for surface in mesh.mesh.get_surface_count():
		model.overrides.append(mesh.get_surface_override_material(surface))
	var yaw := PI * 0.5 if scene == STORAGE else 0.0
	model.source_transform = Transform3D(Basis(Vector3.UP, yaw), Vector3.ZERO) * original.transform * mesh.transform
	model.bounds = model.source_transform * model.mesh.get_aabb()
	original.free()
	if not model.bounds.has_volume():
		return null
	_models[scene] = model
	return model
