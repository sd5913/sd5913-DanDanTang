shader_type spatial;
render_mode diffuse_lambert, specular_disabled;

global uniform float office_npr_strength;
#include "res://scripts/world/office_lookdev.gdshaderinc"

varying vec3 enemy_paint_position;

void vertex() {
	// Use the shared model coordinates so the brushwork follows a reacting instance.
	enemy_paint_position = VERTEX;
}

void fragment() {
	// Keep the batch opaque. Instance alpha carries the original hit pulse, not transparency.
	float pulse = 1.0 - COLOR.a;
	vec3 source = COLOR.rgb;
	vec3 coat = source;
	float strength = office_npr_strength;
	float facing = max(dot(NORMAL, VIEW), 0.0);
	float ink = office_npr_body_ink(facing, strength);
	if (strength > 0.0) {
		float height = enemy_paint_position.y;
		float jacket = smoothstep(0.24, 0.30, height) * (1.0 - smoothstep(0.70, 0.76, height));
		float red_or_purple = smoothstep(0.055, 0.14, max(source.r, source.b) - source.g);
		float ochre_badge = smoothstep(0.12, 0.26, source.g - source.b);
		float dyed = jacket * red_or_purple * (1.0 - 0.63 * ochre_badge);
		// Shift existing ranks toward crimson and violet without sharing a single jacket color.
		vec3 uniform_pigment = min(vec3(1.0), source * vec3(1.14, 0.79, 1.20) + vec3(0.022, 0.0, 0.034));
		coat = mix(coat, uniform_pigment, dyed * min(1.0, strength * 1.34));
		vec2 brush_uv = vec2(enemy_paint_position.x * 0.60 + enemy_paint_position.z * 0.35,
			height * 0.82 + enemy_paint_position.z * 0.32);
		coat = office_npr_paint(coat, brush_uv, 7.0, strength * 0.38, OFFICE_PAINT_OBJECT);
		float grazing = (1.0 - smoothstep(0.16, 0.46, facing)) * strength;
		coat = mix(coat, coat * vec3(0.76, 0.65, 0.95), grazing);
	}
	ALBEDO = coat * (0.90 * ink * (1.0 - pulse));
	// Preserve the original impact color and alpha-driven blend in shadow.
	EMISSION = mix(coat * (0.16 + 0.070 * strength), vec3(1.0, 0.89, 0.72), pulse);
}

void light() {
	float strength = office_npr_strength;
	float direct = office_npr_direct_band(dot(NORMAL, LIGHT), ATTENUATION, strength);
	vec3 pigment = office_npr_pigment_light(LIGHT_COLOR / PI, ATTENUATION, strength);
	DIFFUSE_LIGHT += direct * pigment;
}
