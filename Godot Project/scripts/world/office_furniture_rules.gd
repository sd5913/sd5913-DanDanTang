extends RefCounted
## Fitted assets use one metre cells and a y=0 floor. Profiles use the original mesh orientation.

enum Profile { NONE, DESK_1, DESK_2, DESK_3, CHAIR_1, CHAIR_2, CHAIR_3, CABINET_1, CABINET_2, TABLE_1, TABLE_2, TABLE_3, TABLE_4 }

const NAMES := ["", "desk_1", "desk_2", "desk_3", "chair_1", "chair_2", "chair_3", "cabinet_1", "cabinet_2",
	"table_1", "table_2", "table_3", "table_4"]
const DESKTOP_HEIGHTS := [0.0, 0.907637, 0.365003, 0.741054, 0.0, 0.0, 0.0, 0.0, 0.0,
	0.43529546, 0.19593861, 0.37458213, 0.35540588]
const TABLE_DEPTHS := [0.40635920, 0.51534168, 0.34259736, 0.39781742]
const TABLE_CENTER_Z := [-0.155, -0.175, -0.14, -0.15]
const CONTACT_CENTER_HEIGHTS := [0.0, 0.907637, 0.365003, 0.741054, 0.59, 0.49, 0.70, 1.315, 1.967,
	0.43529546, 0.19593861, 0.37458213, 0.35540588]
const OBSTACLE_HEIGHTS := [0.0, 0.907637, 0.365003, 0.741054, 1.13, 1.03848, 1.344297, 1.315, 1.967,
	0.43529546, 0.19593861, 0.37458213, 0.35540588]
const CHAIR_HP := [0.0, 3.0, 18.0, 48.0]

# Panels, seats, backs and main supports approximate the visible solid parts.
# Separate short slabs follow the oval desktop, preserving its corner clearance.
const CONTACT_BOXES := [
	[],
	[
		AABB(Vector3(-0.980, 0.831, -0.423), Vector3(1.960, 0.076637, 0.846)),
		AABB(Vector3(-0.923, 0.044, -0.350), Vector3(0.565, 0.787, 0.704)),
		AABB(Vector3(0.818, 0.000, -0.365), Vector3(0.103, 0.831, 0.730)),
		AABB(Vector3(-0.355, 0.658, -0.369), Vector3(1.174, 0.173, 0.077)),
	],
	[
		AABB(Vector3(-0.481, 0.326, -0.476), Vector3(0.962, 0.039003, 0.952)),
		AABB(Vector3(-0.704, 0.326, -0.402), Vector3(1.408, 0.039003, 0.804)),
		AABB(Vector3(-0.826, 0.326, -0.286), Vector3(1.652, 0.039003, 0.572)),
		AABB(Vector3(-0.874, 0.326, -0.151), Vector3(1.748, 0.039003, 0.302)),
		AABB(Vector3(-0.662, 0.000, -0.147), Vector3(0.140, 0.326, 0.294)),
		AABB(Vector3(0.522, 0.000, -0.147), Vector3(0.140, 0.326, 0.294)),
	],
	[
		AABB(Vector3(-0.980, 0.660, -0.414), Vector3(1.960, 0.081054, 0.828)),
		AABB(Vector3(-0.925, 0.029, -0.371), Vector3(0.448, 0.632, 0.708)),
		AABB(Vector3(0.477, 0.029, -0.371), Vector3(0.448, 0.632, 0.708)),
		AABB(Vector3(-0.477, 0.301, -0.371), Vector3(0.954, 0.360, 0.077)),
	],
	[
		AABB(Vector3(-0.261, 0.465, -0.266), Vector3(0.522, 0.125, 0.508)),
		AABB(Vector3(-0.266, 0.568, 0.242), Vector3(0.532, 0.472, 0.143)),
		AABB(Vector3(-0.198, 1.039, 0.309), Vector3(0.396, 0.091, 0.112)),
		AABB(Vector3(-0.054, 0.095, -0.052), Vector3(0.108, 0.370, 0.104)),
		AABB(Vector3(-0.296, 0.062, -0.069), Vector3(0.592, 0.081, 0.138)),
		AABB(Vector3(-0.066, 0.062, -0.271), Vector3(0.132, 0.081, 0.542)),
	],
	[
		AABB(Vector3(-0.347, 0.376, -0.312), Vector3(0.694, 0.114, 0.709)),
		AABB(Vector3(-0.300, 0.469, -0.388), Vector3(0.600, 0.293, 0.167)),
		AABB(Vector3(-0.267, 0.735, -0.471), Vector3(0.534, 0.30348, 0.171)),
		AABB(Vector3(-0.440, 0.012, -0.327), Vector3(0.071, 0.366, 0.093)),
		AABB(Vector3(0.369, 0.012, -0.327), Vector3(0.071, 0.366, 0.093)),
		AABB(Vector3(-0.440, 0.012, 0.299), Vector3(0.071, 0.366, 0.092)),
		AABB(Vector3(0.369, 0.012, 0.299), Vector3(0.071, 0.366, 0.092)),
	],
	[
		AABB(Vector3(-0.328, 0.546, -0.302), Vector3(0.656, 0.154, 0.730)),
		AABB(Vector3(-0.317, 0.681, -0.352), Vector3(0.634, 0.295, 0.094)),
		AABB(Vector3(-0.310, 0.962, -0.477), Vector3(0.620, 0.382297, 0.263)),
		AABB(Vector3(-0.064, 0.125, -0.070), Vector3(0.128, 0.421, 0.140)),
		AABB(Vector3(-0.366, 0.066, -0.054), Vector3(0.732, 0.100, 0.108)),
		AABB(Vector3(-0.055, 0.066, -0.322), Vector3(0.110, 0.100, 0.672)),
	],
	[
		AABB(Vector3(-0.480, 0.000, -0.169), Vector3(0.960, 1.315, 0.338)),
	],
	[
		AABB(Vector3(-0.402, 0.000, -0.480), Vector3(0.804, 1.967, 0.960)),
	],
]


static func placed_boxes(profile: int, midpoint: Vector3, yaw: float) -> Array[AABB]:
	var result: Array[AABB] = []
	var pose := Transform3D(Basis(Vector3.UP, yaw), midpoint)
	var boxes: Array = _table_boxes(profile) if profile >= Profile.TABLE_1 else CONTACT_BOXES[profile]
	for box: AABB in boxes:
		result.append(pose * box)
	return result


static func table_support_offset(profile: int, yaw: float) -> Vector3:
	if profile < Profile.TABLE_1:
		return Vector3.ZERO
	return Vector3(0.0, 0.0, TABLE_CENTER_Z[profile - Profile.TABLE_1]).rotated(Vector3.UP, yaw)


static func _table_boxes(profile: int) -> Array[AABB]:
	var table := profile - Profile.TABLE_1
	var top: float = DESKTOP_HEIGHTS[profile]
	var depth: float = TABLE_DEPTHS[table]
	var middle: float = TABLE_CENTER_Z[table]
	var bottom := top - (0.029 if table == 1 else 0.038)
	var boxes: Array[AABB] = []
	if table == 1:
		# The meeting-table top is oval. Leave the outer corners and the space
		# around the pedestal open to projectiles.
		for shape: Vector2 in [Vector2(0.47, 0.48), Vector2(0.39, 0.8), Vector2(0.26, 1.0)]:
			var half_depth := 0.5 * depth * shape.y
			boxes.append(AABB(Vector3(-shape.x, bottom, middle - half_depth), Vector3(shape.x * 2, top - bottom, half_depth * 2)))
		for x: float in [-0.29, 0.22]:
			boxes.append(AABB(Vector3(x, 0.0, middle - 0.07), Vector3(0.07, bottom, 0.14)))
	else:
		boxes.append(AABB(Vector3(-0.47, bottom, middle - depth * 0.5), Vector3(0.94, top - bottom, depth)))
		var support_width := 0.044 if table == 2 else 0.12
		for x: float in [-0.42, 0.38 - support_width]:
			for leg_side: float in [-0.36, 0.23]:
				boxes.append(AABB(Vector3(x, 0.0, middle + depth * leg_side), Vector3(support_width, bottom, depth * 0.13)))
	return boxes
