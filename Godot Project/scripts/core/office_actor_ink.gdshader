shader_type spatial;
render_mode diffuse_lambert, specular_disabled;

global uniform float office_npr_strength;
instance uniform bool office_player_pigment = false;
#include "res://scripts/world/office_lookdev.gdshaderinc"

varying vec2 actor_brush_uv;

void vertex() {
	// The panel-sized strokes move with the body, including during a turn.
	actor_brush_uv = vec2(VERTEX.x + VERTEX.z * 0.58, VERTEX.y + VERTEX.z * 0.36);
}

void fragment() {
	vec3 source = COLOR.rgb;
	vec3 coat = source;
	float strength = office_npr_strength;
	float facing = max(dot(NORMAL, VIEW), 0.0);
	float ink = office_npr_body_ink(facing, strength);
	float fill = 0.095 * strength;
	if (strength > 0.0) {
		if (office_player_pigment) {
			// Keep the hero's cyan-and-white identifier in the theatre blue shade.
			float canvas = smoothstep(0.045, 0.15, min(source.g, source.b) - source.r)
				* smoothstep(0.25, 0.48, max(source.g, source.b));
			float cream = smoothstep(0.54, 0.76, min(source.r, source.g))
				* smoothstep(0.48, 0.65, source.b);
			vec3 cold_canvas = vec3(0.48, 0.78, 0.83);
			vec3 paper = min(vec3(1.0), source * vec3(1.08, 1.12, 1.16));
			coat = mix(coat, cold_canvas, canvas * min(1.0, strength * 1.52));
			coat = mix(coat, paper, cream * strength);
			fill += (0.06 + 0.15 * max(canvas, cream)) * strength;
		}
		float paint_gain = strength * (office_player_pigment ? 0.25 : 0.35);
		coat = office_npr_paint(coat, actor_brush_uv, 4.0, paint_gain, OFFICE_PAINT_OBJECT);
		float grazing = (1.0 - smoothstep(0.16, 0.47, facing)) * strength;
		coat = mix(coat, coat * vec3(0.69, 0.67, 0.93), grazing);
		fill *= 1.0 - 0.24 * grazing;
	}
	ALBEDO = coat * ink;
	EMISSION = coat * fill;
	ROUGHNESS = 0.86;
}

void light() {
	float strength = office_npr_strength;
	float direct = office_npr_direct_band(dot(NORMAL, LIGHT), ATTENUATION, strength);
	vec3 pigment = office_npr_pigment_light(LIGHT_COLOR / PI, ATTENUATION, strength);
	DIFFUSE_LIGHT += direct * pigment;
}
