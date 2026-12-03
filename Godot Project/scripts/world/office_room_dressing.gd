extends Node3D
## Mounts original props on presentational blocker plinths. Visibility follows the existing fog and veil.

const Layout := preload("res://scripts/world/world_layout.gd")
const FloorPlan := preload("res://scripts/world/office_floor_plan.gd")
const Fixtures := preload("res://scripts/world/office_floor_fixtures.gd")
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


func setup(layout: Layout, rooms: Array[Dictionary]) -> void:
	for old: MeshInstance3D in _props.values():
		remove_child(old)
		old.queue_free()
	_props.clear()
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
	if not _props.has(id):
		return
	var pixel := id * 4
	_props[id].visible = pixel + 3 < fog.size() and id < remembered.size() \
		and _window.has_point(Layout.coordinate(id)) and remembered[id] == Layout.Terrain.SOIL \
		and fog[pixel] == 255 and fog[pixel + 3] < VEIL_HIDE_ALPHA


func dressing_at(cell: Vector2i) -> Dictionary:
	if not Layout.inside(cell):
		return {}
	var prop := _props.get(Layout.index(cell)) as MeshInstance3D
	if prop == null:
		return {}
	return {
		"source": prop.get_meta(&"office_prop_source"),
		"zone": prop.get_meta(&"office_prop_zone"),
		"bounds": prop.transform * prop.mesh.get_aabb(),
		"shown": prop.visible,
	}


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

	var prop := MeshInstance3D.new()
	prop.name = "OfficeProp_%d_%d" % [cell.x, cell.y]
	prop.mesh = model.mesh
	prop.material_override = model.override_all
	for surface in model.overrides.size():
		if model.overrides[surface] != null:
			prop.set_surface_override_material(surface, model.overrides[surface])
	prop.transform = cell_pose * fitted * model.source_transform
	prop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	prop.visible = false
	prop.set_meta(&"office_prop_source", scene.resource_path)
	prop.set_meta(&"office_prop_zone", zone)
	add_child(prop)
	_props[id] = prop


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
