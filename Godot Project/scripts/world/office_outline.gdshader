shader_type spatial;
render_mode world_vertex_coords, unshaded, cull_front, depth_draw_never, shadows_disabled;

global uniform float office_npr_strength;
uniform float line_width = 0.025;
uniform vec4 ink_color : source_color = vec4(0.14, 0.10, 0.18, 1.0);

void vertex() {
	vec3 normal = normalize(NORMAL);
	vec3 camera_back = normalize(INV_VIEW_MATRIX[2].xyz);
	vec3 silhouette = normal - camera_back * dot(normal, camera_back);
	float width = line_width * clamp(office_npr_strength / 0.92, 0.0, 1.0);
	VERTEX += (silhouette - camera_back * 1.4) * width;
}

void fragment() {
	// The shell tests against the ordinary depth buffer and never writes to it.
	if (IN_SHADOW_PASS || office_npr_strength <= 0.0) {
		discard;
	}
	ALBEDO = ink_color.rgb;
}
