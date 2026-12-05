extends RefCounted
## Player aim and shots use the fitted furniture itself, including the gaps between its supports.
const SingleDesk := preload("res://scripts/world/office_layout03_fixtures.gd")
const Fixtures := preload("res://scripts/world/office_floor_fixtures.gd")
const SURFACE_EPSILON := 0.0001

static var _shapes: Dictionary[String, TriangleMesh] = {}
var _shape: TriangleMesh
var _to_local: Transform3D


func _init(descriptor: Dictionary, center: Vector3) -> void:
	var kind: String = descriptor.kind
	var pose := Transform3D(Basis(Vector3.UP, descriptor.yaw), center)
	if kind.begins_with("table_"):
		var grade: int = descriptor.grade
		pose = SingleDesk.table_pose(pose, grade)
		if not _shapes.has(kind):
			_shapes[kind] = SingleDesk.meshes()[grade - 1].generate_triangle_mesh()
	elif not _shapes.has(kind):
		var slot: int = Fixtures.REAL_FURNITURE_KINDS[kind]
		_shapes[kind] = Fixtures.fitted_furniture()[slot].mesh.generate_triangle_mesh()
	_shape = _shapes[kind]
	_to_local = pose.inverse()


func contact(origin: Vector3, delta: Vector3, entry: float, exit: float) -> float:
	var length_squared := delta.length_squared()
	if exit < entry or length_squared == 0.0:
		return INF
	var local_origin := _to_local * origin
	var local_delta := _to_local.basis * delta
	# Include triangles coincident with either clipped column boundary.
	var pad := SURFACE_EPSILON / sqrt(length_squared)
	var hit := _shape.intersect_segment(local_origin + local_delta * (entry - pad),
		local_origin + local_delta * (exit + pad))
	if hit.is_empty():
		return INF
	return clampf((Vector3(hit.position) - local_origin).dot(local_delta) / length_squared, entry, exit)


func on_surface(point: Vector3) -> bool:
	var local := _to_local * point
	for axis: Vector3 in [Vector3.UP, Vector3.RIGHT, Vector3.BACK]:
		var offset := axis * SURFACE_EPSILON
		if not _shape.intersect_segment(local - offset, local + offset).is_empty():
			return true
	return false
