uniform sampler2D albedo_texture : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 albedo_color : source_color = vec4(1.0);

group_uniforms Texture_Details;
uniform float diffuse_gain : hint_range(0.0, 1.0, 0.01) = 1.0;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic;
uniform float normal_strength : hint_range(0.0, 4.0, 0.01) = 0.0;
uniform vec4 emission_color : source_color = vec4(0.0);
uniform float emission_strength : hint_range(0.0, 8.0, 0.01) = 1.0;

group_uniforms Band_Colors;
uniform vec4 shadow_tint : source_color = vec4(0.75, 0.82, 0.98, 1.0);
uniform vec4 transition_tint : source_color = vec4(0.44, 0.49, 0.55, 1.0);
uniform vec4 lit_tint : source_color = vec4(0.77, 0.76, 0.72, 1.0);
uniform vec4 highlight_tint : source_color = vec4(1.0, 0.92, 0.78, 1.0);

group_uniforms Band_Saturation;
uniform float shadow_saturation : hint_range(0.0, 2.0, 0.01) = 1.0;
uniform float transition_saturation : hint_range(0.0, 2.0, 0.01) = 1.0;
uniform float lit_saturation : hint_range(0.0, 2.0, 0.01) = 1.0;
uniform float highlight_saturation : hint_range(0.0, 2.0, 0.01) = 1.0;

group_uniforms Band_Thresholds;
uniform float transition_start : hint_range(0.0, 1.0, 0.01) = 0.20;
uniform float lit_start : hint_range(0.0, 1.0, 0.01) = 0.46;
uniform float highlight_start : hint_range(0.0, 1.0, 0.01) = 0.83;

group_uniforms Planar_Bands;
uniform float planar_band_strength : hint_range(0.0, 0.50, 0.01) = 0.0;
uniform float planar_band_curvature : hint_range(0.0, 1.0, 0.01) = 0.0;

group_uniforms Mesh_Options;
uniform bool use_vertex_color = false;
uniform bool use_face_normals = false;
group_uniforms;

// The material preview sphere keeps smooth normals unless a mesh opts in.
instance uniform bool allow_face_normals = false;
instance uniform vec3 planar_band_center = vec3(0.0);
instance uniform vec3 planar_band_half_size = vec3(0.0);

varying vec3 planar_band_position;
varying vec3 base_albedo;

vec3 ambient_tint() {
	// A tiny floor keeps direct lighting independent of the ambient tint.
	return max(shadow_tint.rgb, vec3(0.001));
}

bool uses_band_saturation() {
	return shadow_saturation != 1.0 || transition_saturation != 1.0
		|| lit_saturation != 1.0 || highlight_saturation != 1.0;
}

vec3 with_saturation(vec3 color, float saturation) {
	float luminance = dot(color, vec3(0.2126, 0.7152, 0.0722));
	return max(mix(vec3(luminance), color, saturation), vec3(0.0));
}

void vertex() {
	planar_band_position = VERTEX;
}

void fragment() {
	vec2 mapped_uv = UV * uv_scale + uv_offset;
	vec4 texel = texture(albedo_texture, mapped_uv);
	base_albedo = texel.rgb * albedo_color.rgb * diffuse_gain;
	if (use_vertex_color) {
		base_albedo *= COLOR.rgb;
	}
	ALBEDO = base_albedo * ambient_tint();
	if (uses_band_saturation()) {
		ALBEDO = max(with_saturation(base_albedo, shadow_saturation) * ambient_tint(), vec3(0.0001));
	}
	if (use_face_normals && allow_face_normals) {
		vec3 face_normal = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
		NORMAL = dot(face_normal, NORMAL) < 0.0 ? -face_normal : face_normal;
	}
	if (normal_strength > 0.0) {
		NORMAL_MAP = texture(normal_texture, mapped_uv).rgb;
		NORMAL_MAP_DEPTH = normal_strength;
	}
	EMISSION = emission_color.rgb * emission_strength;
	#ifdef FOUR_BAND_TEXTURE_ALPHA
	ALPHA = texel.a * albedo_color.a;
	#endif
	ROUGHNESS = 1.0;
}

void light() {
	// A single directional key defines the bands. Godot supplies ambient fill.
	if (LIGHT_IS_DIRECTIONAL) {
		float facing = dot(NORMAL, LIGHT);
		float received_light = max(facing, 0.0);
		if (planar_band_strength > 0.0 && facing > 0.0) {
			vec3 along_surface = LIGHT - NORMAL * facing;
			mat3 view_to_local_axis = transpose(mat3(VIEW_MATRIX * MODEL_MATRIX));
			vec3 local_axis = view_to_local_axis * along_surface;
			float span = dot(abs(local_axis), planar_band_half_size);
			if (span > 0.0001) {
				vec3 offset = planar_band_position - planar_band_center;
				float side = dot(offset, local_axis) / span;
				if (planar_band_curvature > 0.0) {
					vec3 local_cross_axis = view_to_local_axis * cross(NORMAL, along_surface);
					float cross_span = dot(abs(local_cross_axis), planar_band_half_size);
					float across = clamp(dot(offset, local_cross_axis) / max(cross_span, 0.0001), -1.0, 1.0);
					// The light patch reaches farther at the middle than at the sides.
					side -= planar_band_curvature * across * across;
				}
				float grazing = smoothstep(0.0, 0.20, length(along_surface));
				received_light = clamp(received_light + clamp(side, -1.0, 1.0) * planar_band_strength * grazing, 0.0, 1.0);
			}
		}
		received_light *= ATTENUATION;
		float enters_lit = step(lit_start, received_light);
		float enters_highlight = step(highlight_start, received_light);
		vec3 band = mix(vec3(0.0), transition_tint.rgb, step(transition_start, received_light));
		band = mix(band, lit_tint.rgb, enters_lit);
		band = mix(band, highlight_tint.rgb, enters_highlight);

		// Reconstruct the direct color independently of the ambient albedo.
		vec3 direct_color = band / ambient_tint();
		if (uses_band_saturation()) {
			float saturation = mix(transition_saturation, lit_saturation, enters_lit);
			saturation = mix(saturation, highlight_saturation, enters_highlight);
			direct_color = band * with_saturation(base_albedo, saturation) / ALBEDO;
		}
		DIFFUSE_LIGHT += direct_color * LIGHT_COLOR / PI;
	}
}
