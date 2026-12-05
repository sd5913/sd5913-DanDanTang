shader_type spatial;
render_mode diffuse_lambert, specular_disabled;

global uniform float office_npr_strength;
#include "res://scripts/world/office_lookdev.gdshaderinc"

void fragment() {
	vec3 coat = COLOR.rgb;
	float ink = office_npr_body_ink(max(dot(NORMAL, VIEW), 0.0), office_npr_strength);
	ALBEDO = coat * ink;
	EMISSION = coat * (0.095 * office_npr_strength);
	ROUGHNESS = 0.86;
}

void light() {
	float strength = office_npr_strength * 0.86;
	float direct = office_npr_direct_band(dot(NORMAL, LIGHT), ATTENUATION, strength);
	DIFFUSE_LIGHT += direct * LIGHT_COLOR / PI;
}
