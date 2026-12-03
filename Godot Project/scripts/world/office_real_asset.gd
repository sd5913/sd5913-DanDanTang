extends RefCounted
## Reads original meshes and surfaces from the packed scene, with only a uniform fit.
## The field shader supplies shared lighting, fog and the native grade's damage visibility.

class FittedModel:
	var mesh: ArrayMesh
	var albedo: Texture2D
	var roughness_metallic: Texture2D
	var roughness_channel := BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	var metallic_channel := BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	var normal_texture: Texture2D
	var normal_scale := 1.0
	# The first material sets the fallback. Mapped materials keep their own factors.
	var roughness := 1.0
	var metallic := 0.0
	var source: String
	var authored_bounds: AABB
	var uniform_scale: float
	var source_vertices := 0
	var source_triangles := 0


static func fit(scene: PackedScene, limits: Vector3, surface: int, source_tag: int) -> FittedModel:
	var model := scene.instantiate() as Node3D
	var found := model.find_children("*", "MeshInstance3D", true, false)
	if model is MeshInstance3D:
		found.push_front(model)
	var parts: Array[MeshInstance3D] = []
	var poses: Array[Transform3D] = []
	var bounds := AABB()
	for entry in found:
		var part := entry as MeshInstance3D
		if part.mesh == null:
			continue
		var pose := part.transform
		var parent := part.get_parent() as Node3D
		while parent != null:
			pose = parent.transform * pose
			parent = parent.get_parent() as Node3D
		var part_bounds := pose * part.mesh.get_aabb()
		bounds = part_bounds if parts.is_empty() else bounds.merge(part_bounds)
		parts.append(part)
		poses.append(pose)
	var result: FittedModel
	if not parts.is_empty() and bounds.has_volume():
		var ratios := limits / bounds.size
		var scale := minf(ratios.x, minf(ratios.y, ratios.z))
		var anchor := bounds.get_center()
		anchor.y = bounds.position.y
		result = _assemble(scene, parts, poses, Transform3D(Basis.from_scale(Vector3.ONE * scale),
			-anchor * scale), surface, source_tag)
		if result != null:
			result.authored_bounds = bounds
			result.uniform_scale = scale
	model.free()
	return result


static func _assemble(scene: PackedScene, parts: Array[MeshInstance3D], poses: Array[Transform3D],
		fit_pose: Transform3D, surface: int, source_tag: int) -> FittedModel:
	var result := FittedModel.new()
	result.source = scene.resource_path
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var colors := PackedColorArray()
	var uv := PackedVector2Array()
	var material_values := PackedFloat32Array()
	var indices := PackedInt32Array()
	for part_id in parts.size():
		var part := parts[part_id]
		var pose := fit_pose * poses[part_id]
		var normal_basis := pose.basis.inverse().transposed()
		var basis_sign := -1.0 if pose.basis.determinant() < 0.0 else 1.0
		for face in part.mesh.get_surface_count():
			var values := part.mesh.surface_get_arrays(face)
			var face_points: PackedVector3Array = values[Mesh.ARRAY_VERTEX]
			var face_normals: Variant = values[Mesh.ARRAY_NORMAL]
			var face_tangents: Variant = values[Mesh.ARRAY_TANGENT]
			var face_uv: Variant = values[Mesh.ARRAY_TEX_UV]
			var face_colors: Variant = values[Mesh.ARRAY_COLOR]
			var face_indices: Variant = values[Mesh.ARRAY_INDEX]
			var material := part.get_active_material(face) as BaseMaterial3D
			if material == null:
				push_error("Unrecognized original material: " + result.source)
				return null
			var textured := material.albedo_texture != null
			if textured:
				if result.albedo != null and result.albedo != material.albedo_texture:
					push_error("Multiple original albedo maps require an explicit atlas: " + result.source)
					return null
				result.albedo = material.albedo_texture
			var has_normals: bool = face_normals is PackedVector3Array and face_normals.size() == face_points.size()
			var has_uv: bool = face_uv is PackedVector2Array and face_uv.size() == face_points.size()
			var has_tangents: bool = face_tangents is PackedFloat32Array and face_tangents.size() == face_points.size() * 4
			var has_color: bool = face_colors is PackedColorArray and face_colors.size() == face_points.size()
			if textured and not has_uv:
				push_error("Original texture has no UV: " + result.source)
				return null
			var base_index := points.size()
			if base_index == 0:
				result.roughness = material.roughness
				result.metallic = material.metallic
			if not _read_mapped_material(result, material, has_uv, has_normals, has_tangents):
				return null
			var roughness := material.roughness
			var metallic := material.metallic
			for index in face_points.size():
				points.append(pose * face_points[index])
				var normal: Vector3 = face_normals[index] if has_normals else Vector3.UP
				var fitted_normal := (normal_basis * normal).normalized()
				normals.append(fitted_normal)
				var tangent: Vector3
				var handedness := 1.0
				if has_tangents:
					var first := index * 4
					var source_tangent := Vector3(face_tangents[first], face_tangents[first + 1], face_tangents[first + 2])
					tangent = (pose.basis * source_tangent).normalized()
					handedness = face_tangents[first + 3] * basis_sign
				else:
					var axis := Vector3.UP if absf(fitted_normal.y) < 0.95 else Vector3.RIGHT
					tangent = axis.cross(fitted_normal).normalized()
				tangents.append(tangent.x)
				tangents.append(tangent.y)
				tangents.append(tangent.z)
				tangents.append(handedness)
				var color := material.albedo_color
				if material.vertex_color_use_as_albedo and has_color:
					color *= face_colors[index]
				color.a = 1.0 if textured else 0.0
				colors.append(color)
				uv.append(face_uv[index] if has_uv else Vector2.ZERO)
				material_values.append(roughness)
				material_values.append(metallic)
			if face_indices is PackedInt32Array and not face_indices.is_empty():
				for index: int in face_indices:
					indices.append(index + base_index)
			else:
				for index in face_points.size():
					indices.append(index + base_index)
	var tags := PackedVector2Array()
	tags.resize(points.size())
	tags.fill(Vector2(float(surface), float(source_tag)))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = tags
	arrays[Mesh.ARRAY_CUSTOM0] = material_values
	arrays[Mesh.ARRAY_INDEX] = indices
	result.mesh = ArrayMesh.new()
	var material_format := Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	result.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, material_format)
	result.source_vertices = points.size()
	result.source_triangles = floori(float(indices.size()) / 3.0)
	return result


static func _read_mapped_material(result: FittedModel, material: BaseMaterial3D, has_uv: bool, has_normals: bool,
		has_tangents: bool) -> bool:
	var packed := material.roughness_texture
	if packed != null and packed == material.metallic_texture:
		if not has_uv or (result.roughness_metallic != null and result.roughness_metallic != packed):
			push_error("Original packed roughness and metallic maps require one shared UV texture: " + result.source)
			return false
		result.roughness_metallic = packed
		result.roughness_channel = material.roughness_texture_channel
		result.metallic_channel = material.metallic_texture_channel
		result.roughness = material.roughness
		result.metallic = material.metallic
	var normal_map := material.normal_texture
	if material.normal_enabled and normal_map != null:
		if not (has_uv and has_normals and has_tangents) or (result.normal_texture != null and result.normal_texture != normal_map):
			push_error("Original normal map requires one texture and its authored UV and tangent basis: " + result.source)
			return false
		result.normal_texture = normal_map
		result.normal_scale = material.normal_scale
	return true
