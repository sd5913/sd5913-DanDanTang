extends CanvasLayer
## Office color grade. Layer 0 follows the 3D field and precedes the HUD layer.

const GRADE := preload("res://scripts/world/office_npr_grade.gdshader")
const SHADER_STRENGTH := &"office_npr_strength"
const STRENGTHS := {"off": 0.0, "light": 0.32, "medium": 0.58, "strong": 0.92}
const BASE_AMBIENT := Color(0.95, 0.975, 1.0)
const BASE_KEY := Color(1.0, 0.98, 0.95)
const BASE_AMBIENT_ENERGY := 0.60
const BASE_KEY_ENERGY := 0.68

@export var grade_ramp: GradientTexture1D
@export var default_strength := "strong"
@export_range(0.0, 1.0) var palette_mix := 0.39
@export_range(0.0, 0.05, 0.001) var paper_amount := 0.013
@export_range(0.0, 0.15, 0.005) var hatch_amount := 0.02
@export_range(0.0, 1.0) var edge_ink := 0.72
@export_range(1.0, 4.0, 0.25) var edge_radius := 2.25

@onready var _field_light: DirectionalLight3D = $"../OfficeFieldLighting/KeyLight"
@onready var _environment: Environment = $"../OfficeFieldLighting/ReferenceEnvironment".environment

var _grade := ShaderMaterial.new()
var _screen := ColorRect.new()
var _field_active := false
var _grade_enabled := true
var _strength := 0.0
var _key_color: Color
var _key_energy: float
var _ambient_color: Color
var _ambient_energy: float


func _ready() -> void:
	_environment = _environment.duplicate()
	$"../OfficeFieldLighting/ReferenceEnvironment".environment = _environment
	_key_color = _field_light.light_color
	_key_energy = _field_light.light_energy
	_ambient_color = _environment.ambient_light_color
	_ambient_energy = _environment.ambient_light_energy
	_grade.shader = GRADE
	_grade.set_shader_parameter("tone_ramp", grade_ramp)
	_grade.set_shader_parameter("palette_mix", palette_mix)
	_grade.set_shader_parameter("paper_amount", paper_amount)
	_grade.set_shader_parameter("hatch_amount", hatch_amount)
	_grade.set_shader_parameter("edge_ink", edge_ink)
	_grade.set_shader_parameter("edge_radius", edge_radius)
	_screen.name = "WorldGrade"
	_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.material = _grade
	add_child(_screen)
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	set_strength(default_strength)


func set_field_active(active: bool) -> void:
	_field_active = active
	_apply_style()


func set_strength(preset: String) -> void:
	if STRENGTHS.has(preset):
		_strength = STRENGTHS[preset]
		_apply_style()


func set_grade_enabled(enabled: bool) -> void:
	_grade_enabled = enabled
	_apply_style()


func _apply_style() -> void:
	var active_strength := _strength if _field_active else 0.0
	var light_mix := active_strength / float(STRENGTHS.strong)
	_field_light.light_color = BASE_KEY.lerp(_key_color, light_mix).clamp()
	_field_light.light_energy = lerpf(BASE_KEY_ENERGY, _key_energy, light_mix)
	_environment.ambient_light_color = BASE_AMBIENT.lerp(_ambient_color, light_mix).clamp()
	_environment.ambient_light_energy = lerpf(BASE_AMBIENT_ENERGY, _ambient_energy, light_mix)
	RenderingServer.global_shader_parameter_set(SHADER_STRENGTH, active_strength)
	_grade.set_shader_parameter("strength", active_strength)
	_screen.visible = _grade_enabled and active_strength > 0.0 and grade_ramp != null
