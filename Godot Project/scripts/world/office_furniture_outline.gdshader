shader_type spatial;
render_mode world_vertex_coords, unshaded, cull_front, depth_draw_never, shadows_disabled;

global uniform float office_npr_strength;
uniform sampler2D fog_map : filter_nearest, repeat_disable;
uniform sampler2D fixture_tiles : filter_nearest, repeat_disable;
uniform sampler2D damage_map : filter_nearest, repeat_disable;
uniform vec2 grid_dimensions;
uniform float line_width = 0.020;
uniform vec4 ink_color : source_color = vec4(0.15, 0.10, 0.19, 1.0);

varying vec3 furniture_point;
varying vec3 ink_point;
varying flat vec2 furniture_type;

void vertex() {
	furniture_point = VERTEX;
	furniture_type = UV2;
	vec3 normal = normalize(NORMAL);
	vec3 camera_back = normalize(INV_VIEW_MATRIX[2].xyz);
	vec3 silhouette = normal - camera_back * dot(normal, camera_back);
	float width = line_width * clamp(office_npr_strength / 0.92, 0.0, 1.0);
	// Keep reverse faces of thin double-sided tabletops behind their painted front.
	VERTEX += (silhouette - camera_back * 1.4) * width;
	ink_point = VERTEX;
}

void fragment() {
	if (IN_SHADOW_PASS || office_npr_strength <= 0.0 || furniture_type.y < 10.0) {
		discard;
	}
	vec2 owner = (floor(furniture_point.xz) + 0.5) / grid_dimensions;
	vec2 edge = (floor(ink_point.xz) + 0.5) / grid_dimensions;
	vec4 owner_fog = texture(fog_map, owner);
	if (min(owner_fog.r, texture(fog_map, edge).r) < 0.99 || owner_fog.a > 0.03
			|| texture(fixture_tiles, owner).r < 0.5) {
		discard;
	}
	if (furniture_type.x >= 2.0 && furniture_type.x <= 5.0 && texture(damage_map, owner).r > 0.998) {
		discard;
	}
	ALBEDO = ink_color.rgb;
}
