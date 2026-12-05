extends RefCounted
## Draw ink shells on the same scene instances as the authorized visible models.

const SHADER := preload("res://scripts/world/office_outline.gdshader")
const WIDTHS := {&"player": 0.029, &"employee": 0.025, &"device": 0.027,
	&"door": 0.020, &"pickup": 0.022, &"fixture": 0.024}
const INKS := {&"player": Color("#172833"), &"employee": Color("#29192e"),
	&"device": Color("#29243b"), &"door": Color("#312339"),
	&"pickup": Color("#22363c"), &"fixture": Color("#31263a")}

static var _materials: Dictionary[StringName, ShaderMaterial] = {}


static func draw_on(instance: GeometryInstance3D, role: StringName) -> void:
	if not _materials.has(role):
		var ink := ShaderMaterial.new()
		ink.shader = SHADER
		ink.set_shader_parameter("line_width", WIDTHS[role])
		ink.set_shader_parameter("ink_color", INKS[role])
		_materials[role] = ink
	instance.material_overlay = _materials[role]
