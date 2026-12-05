shader_type spatial;
render_mode cull_disabled, diffuse_lambert;

global uniform float office_npr_strength;
uniform vec4 source_color_value : source_color = vec4(1.0);
uniform sampler2D source_texture : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform bool use_source_texture = false;
uniform bool use_source_vertex_color = false;
uniform vec2 source_uv_scale = vec2(1.0);
uniform vec2 source_uv_offset = vec2(0.0);
uniform vec4 source_emission : source_color = vec4(0.0);
uniform float source_emission_energy = 0.0;
uniform vec2 source_finish = vec2(0.9, 0.0); // Roughness, metallic.

#include "res://scripts/world/office_lookdev.gdshaderinc"

void fragment() {
	vec3 coat = source_color_value.rgb;
	if (use_source_texture) {
		coat *= texture(source_texture, UV * source_uv_scale + source_uv_offset).rgb;
	}
	if (use_source_vertex_color) {
		coat *= COLOR.rgb;
	}
	float shade = office_npr_body_ink(max(dot(NORMAL, VIEW), 0.0), office_npr_strength * 0.58);
	ALBEDO = coat * shade;
	ROUGHNESS = source_finish.x;
	METALLIC = source_finish.y;
	EMISSION = source_emission.rgb * source_emission_energy + coat * (0.05 * office_npr_strength);
}

void light() {
	float facing = max(dot(NORMAL, LIGHT), 0.0);
	float direct = office_npr_direct_band(facing, ATTENUATION, office_npr_strength);
	vec3 light_color = LIGHT_COLOR / PI;
	DIFFUSE_LIGHT += direct * light_color;
	float specular = dot(NORMAL, normalize(LIGHT + VIEW));
	float threshold = mix(0.69, 0.96, ROUGHNESS);
	float lobe = smoothstep(threshold, min(1.0, threshold + 0.025), specular);
	vec3 highlight = mix(vec3(0.047), mix(vec3(0.06), ALBEDO * 0.32, 0.55), METALLIC);
	SPECULAR_LIGHT += highlight * (lobe * ATTENUATION * smoothstep(0.0, 0.12, facing)) * light_color;
}
