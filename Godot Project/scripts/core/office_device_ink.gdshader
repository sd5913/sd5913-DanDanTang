shader_type spatial;
render_mode cull_disabled, diffuse_lambert;

global uniform float office_npr_strength;
instance uniform vec4 office_device_accent : source_color = vec4(1.0, 1.0, 1.0, 0.0);
instance uniform bool office_wooden_leaf = false;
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

varying vec2 device_brush_uv;

void vertex() {
	// The device fits are uniform. Measure the stroke in fitted metres on each source mesh.
	float fitted_scale = length(MODEL_MATRIX[0].xyz);
	device_brush_uv = vec2(VERTEX.x + VERTEX.z * 0.64, VERTEX.y + VERTEX.z * 0.43) * fitted_scale;
}

void fragment() {
	vec3 coat = source_color_value.rgb;
	if (use_source_texture) {
		coat *= texture(source_texture, UV * source_uv_scale + source_uv_offset).rgb;
	}
	if (use_source_vertex_color) {
		coat *= COLOR.rgb;
	}
	float strength = office_npr_strength;
	float facing = max(dot(NORMAL, VIEW), 0.0);
	float ink = office_npr_body_ink(facing, strength * 0.66);
	if (strength > 0.0) {
		// Paint over the source colors and texture while keeping the hardware markings.
		// Accent the neutral housing while preserving the source markings and actual screen.
		float intensity = dot(coat, vec3(0.2126, 0.7152, 0.0722));
		float chroma = max(max(coat.r, coat.g), coat.b) - min(min(coat.r, coat.g), coat.b);
		float accepts_ink = smoothstep(0.14, 0.42, intensity) * (1.0 - smoothstep(0.12, 0.37, chroma));
		vec3 accent = office_device_accent.rgb * (0.44 + 0.83 * intensity);
		coat = mix(coat, accent, accepts_ink * office_device_accent.a * strength);
		bool timber = office_wooden_leaf && source_finish.y < 0.25 && coat.r - coat.b > 0.09;
		int palette = timber ? OFFICE_PAINT_WOOD : OFFICE_PAINT_OBJECT;
		float coverage = timber ? 0.87 : 0.41;
		coat = office_npr_paint(coat, device_brush_uv, 11.0, strength * coverage, palette);
		float grazing = (1.0 - smoothstep(0.15, 0.44, facing)) * strength;
		coat = mix(coat, coat * vec3(0.73, 0.71, 0.98), grazing);
	}
	ALBEDO = coat * ink;
	ROUGHNESS = source_finish.x;
	METALLIC = source_finish.y;
	EMISSION = source_emission.rgb * source_emission_energy + coat * (0.065 * strength);
}

void light() {
	float strength = office_npr_strength;
	float facing = max(dot(NORMAL, LIGHT), 0.0);
	float direct = office_npr_direct_band(facing, ATTENUATION, strength);
	vec3 light_color = LIGHT_COLOR / PI;
	DIFFUSE_LIGHT += direct * office_npr_pigment_light(light_color, ATTENUATION, strength);
	float specular = dot(NORMAL, normalize(LIGHT + VIEW));
	float threshold = mix(0.69, 0.96, ROUGHNESS);
	float lobe = smoothstep(threshold, min(1.0, threshold + 0.025), specular);
	vec3 highlight = mix(vec3(0.047), mix(vec3(0.06), ALBEDO * 0.32, 0.55), METALLIC);
	SPECULAR_LIGHT += highlight * (lobe * ATTENUATION * smoothstep(0.0, 0.12, facing)) * light_color;
}
