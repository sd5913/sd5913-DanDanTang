shader_type spatial;
render_mode diffuse_lambert, specular_disabled;

global uniform float office_npr_strength;
#include "res://scripts/world/office_lookdev.gdshaderinc"

void fragment() {
	// Keep the batch opaque. Instance alpha carries the original hit pulse, not transparency.
	float pulse = 1.0 - COLOR.a;
	vec3 coat = COLOR.rgb;
	float ink = office_npr_body_ink(max(dot(NORMAL, VIEW), 0.0), office_npr_strength);
	ALBEDO = coat * (0.90 * ink * (1.0 - pulse));
	// Preserve a dark-side color floor and keep the impact color legible under real shadow.
	EMISSION = mix(coat * (0.16 + 0.070 * office_npr_strength), vec3(1.0, 0.89, 0.72), pulse);
}

void light() {
	float strength = office_npr_strength * 0.86;
	float direct = office_npr_direct_band(dot(NORMAL, LIGHT), ATTENUATION, strength);
	DIFFUSE_LIGHT += direct * LIGHT_COLOR / PI;
}
