extends RefCounted
## A ray query against a rendered fixture mesh, in the fixture's local space.

const LEAF_SIZE := 8
const BOUNDS_PAD := 0.0001

class Branch:
	var bounds: AABB
	var triangles := PackedInt32Array()
	var left: Branch
	var right: Branch

var _faces: PackedVector3Array
var _root: Branch


func _init(mesh: ArrayMesh) -> void:
	_faces = mesh.get_faces()
	var triangles := PackedInt32Array()
	for i in range(0, _faces.size(), 3):
		triangles.append(i)
	if not triangles.is_empty():
		_root = _branch(triangles, _faces)


func _branch(triangles: PackedInt32Array, faces: PackedVector3Array) -> Branch:
	var node := Branch.new()
	var low := faces[triangles[0]]
	var high := low
	for i in triangles:
		for vertex in range(i, i + 3):
			low = low.min(faces[vertex])
			high = high.max(faces[vertex])
	node.bounds = AABB(low, high - low).grow(BOUNDS_PAD)
	if triangles.size() <= LEAF_SIZE:
		node.triangles = triangles
		return node
	var axis := node.bounds.get_longest_axis_index()
	var sorted: Array[int] = []
	sorted.assign(triangles)
	sorted.sort_custom(func(a: int, b: int) -> bool:
		return faces[a][axis] + faces[a + 1][axis] + faces[a + 2][axis] \
			< faces[b][axis] + faces[b + 1][axis] + faces[b + 2][axis])
	var split := sorted.size() / 2
	node.left = _branch(PackedInt32Array(sorted.slice(0, split)), faces)
	node.right = _branch(PackedInt32Array(sorted.slice(split)), faces)
	return node


func contact(origin: Vector3, delta: Vector3, entry: float, exit: float, upper_cut: float) -> float:
	if _root == null or exit <= entry:
		return INF
	var from := origin + delta * entry
	var to := origin + delta * exit
	if is_finite(upper_cut):
		if from.y > upper_cut and to.y > upper_cut:
			return INF
		if from.y > upper_cut or to.y > upper_cut:
			var edge := from.lerp(to, (upper_cut - from.y) / (to.y - from.y))
			if from.y > upper_cut:
				from = edge
			else:
				to = edge
	return _contact_branch(_root, origin, delta, from, to)


func _contact_branch(node: Branch, origin: Vector3, delta: Vector3, from: Vector3, to: Vector3) -> float:
	if node.bounds.intersects_segment(from, to) == null:
		return INF
	if node.left != null:
		return minf(_contact_branch(node.left, origin, delta, from, to),
			_contact_branch(node.right, origin, delta, from, to))
	var closest := INF
	var squared_length := delta.length_squared()
	for i in node.triangles:
		var hit: Variant = Geometry3D.segment_intersects_triangle(from, to, _faces[i], _faces[i + 1], _faces[i + 2])
		if hit is Vector3:
			closest = minf(closest, (Vector3(hit) - origin).dot(delta) / squared_length)
	return closest
