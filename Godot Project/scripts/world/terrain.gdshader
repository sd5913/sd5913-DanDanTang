shader_type spatial;
#include "res://scripts/world/office_lookdev.gdshaderinc"

global uniform float office_npr_strength;
uniform sampler2D fog_map : filter_nearest, repeat_disable;
uniform sampler2D damage_map : filter_nearest, repeat_disable;
uniform sampler2D office_zone_map : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D office_red_chair_diffuse : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D office_meeting_chair_diffuse : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D office_executive_desk_diffuse : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D office_long_table_diffuse : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D office_red_chair_surface : filter_linear_mipmap, repeat_enable;
uniform sampler2D office_red_chair_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D office_executive_desk_surface : filter_linear_mipmap, repeat_enable;
uniform vec3 office_red_chair_finish;
uniform vec2 office_executive_desk_finish;
uniform sampler2D office_fixture_tiles : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D office_portal_map : filter_nearest, repeat_disable, hint_default_black;
uniform vec2 grid_dimensions;
uniform float level_height;
uniform vec4 relief_focus;
uniform float relief_pitch_min;
uniform vec2 relief_wall_height;
uniform vec2 relief_distance_squared;
uniform vec2 relief_depth_feather;
uniform float relief_depth_limit;
uniform float relief_source_radius_squared;
uniform float relief_max_coverage;
uniform vec3 office_camera_back = vec3(0.0, 1.0, 0.0);
uniform float office_occluder_veil_cut = 0.72;
uniform bool office_finish = false;
uniform bool office_exact_furniture = false;
uniform bool office_use_thin_boundaries = false;
uniform float office_boundary_sill = 0.52;
uniform float office_boundary_height = 2.55;
uniform int office_lookdev_stage = 3;
uniform vec4 office_fixture_window;

varying vec3 terrain_point;
varying vec3 fixture_paint_point;
varying flat float fixture_paint_seed;
varying vec3 face_normal;
varying flat vec2 office_mesh;
varying flat vec2 source_material;
varying vec3 source_tangent;
varying vec3 source_binormal;
varying flat vec2 boundary_owner;
varying float ink_specular;

float office_threshold_light(vec2 at) {
	vec3 opening = round(texture(office_portal_map, at).rgb * 255.0);
	if (opening.z < 0.5) {
		return 0.0;
	}
	vec2 inward = opening.z < 1.5 ? vec2(0.0, -1.0) :
		(opening.z < 2.5 ? vec2(1.0, 0.0) : (opening.z < 3.5 ? vec2(0.0, 1.0) : vec2(-1.0, 0.0)));
	vec2 cell_center = opening.xy + 0.5;
	vec2 threshold = cell_center + inward * 0.5;
	vec2 midway = mix(threshold, terrain_point.xz, 0.5);
	float authorized = min(texture(fog_map, cell_center / grid_dimensions).r,
		texture(fog_map, (floor(midway) + 0.5) / grid_dimensions).r);
	return authorized > 0.99 ? office_npr_portal_light(terrain_point.xz, threshold, inward, vec2(0.34, 2.65)) : 0.0;
}

float room_wall_height(vec2 owner) {
	vec4 field = textureLod(fog_map, owner / grid_dimensions, 0.0);
	float cut = field.r > 0.99 ? smoothstep(0.03, 0.85, field.a) : 0.0;
	return mix(office_boundary_height, office_boundary_sill, cut);
}

void vertex() {
	office_mesh = UV2;
	fixture_paint_point = VERTEX;
	fixture_paint_seed = office_npr_brush_key(MODEL_MATRIX[3].xz);
	source_material = CUSTOM0.xy;
	face_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	source_tangent = mat3(MODEL_MATRIX) * TANGENT;
	source_binormal = mat3(MODEL_MATRIX) * BINORMAL;
	boundary_owner = vec2(0.0);
	if (office_use_thin_boundaries && (office_mesh.y == 4.0 || office_mesh.y == 5.0)) {
		boundary_owner = CUSTOM0.xy;
		float floor_y = CUSTOM0.z;
		float owner_height = room_wall_height(boundary_owner);
		float vertex_height = VERTEX.y - floor_y;
		if (office_mesh.y == 5.0) {
			// Both sides supply an oriented stop. Collapse one (or both)
			// rather than leaving two faces occupying the same position.
			float neighbor_height = room_wall_height(UV);
			bool top = vertex_height > (office_boundary_sill + office_boundary_height) * 0.5;
			vertex_height = top ? owner_height : min(owner_height, neighbor_height);
		} else {
			vertex_height = min(vertex_height, owner_height);
		}
		VERTEX.y = floor_y + vertex_height;
	}
	// Original furniture uses the actual fragment cell at a shared footprint seam.
	float cell_bias = office_mesh.y >= 10.0 ? 0.0 : 0.003;
	terrain_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - face_normal * cell_bias;
}

// The encoded plane has a base at the tile's origin and a signed rise per world unit.
vec3 support_plane(float encoded) {
	float code = floor(encoded * 255.0 + 0.5);
	float slope = mod(code, 8.0);
	float dx = slope == 2.0 ? 1.0 : (slope == 4.0 ? -1.0 : 0.0);
	float dz = slope == 3.0 ? 1.0 : (slope == 1.0 ? -1.0 : 0.0);
	float base = floor(code / 8.0) + ((slope == 1.0 || slope == 4.0) ? 1.0 : 0.0);
	return vec3(dx, dz, base) * level_height;
}

float foreground_coverage(vec3 point, vec3 camera_back, float support_code) {
	vec2 from_focus = point.xz - relief_focus.xz;
	if (dot(from_focus, from_focus) >= relief_source_radius_squared || camera_back.y < relief_pitch_min) {
		return 0.0;
	}
	vec3 support = support_plane(support_code);
	float above_support = point.y - support.z - dot(support.xy, fract(point.xz));
	float upper = smoothstep(relief_wall_height.x, relief_wall_height.y, above_support);
	if (upper <= 0.0) {
		return 0.0;
	}

	// Follow this orthographic pixel to nearby authorized ground, beyond the obstacle.
	// Use vertical drop as the ray parameter. Its planar gradient changes on a ramp.
	vec2 ray = -camera_back.xz / camera_back.y;
	vec2 cell = floor(point.xz);
	vec2 step_cell = sign(ray);
	vec2 advance = 1.0 / max(abs(ray), vec2(0.00001));
	vec2 next = mix(fract(point.xz), 1.0 - fract(point.xz), step(vec2(0.0), ray)) * advance;
	if (abs(ray.x) < 0.00001) {
		next.x = 100000.0;
	}
	if (abs(ray.y) < 0.00001) {
		next.y = 100000.0;
	}
	for (int i = 0; i < 7; i++) {
		float entry = min(next.x, next.y);
		if (entry >= relief_depth_limit) {
			break;
		}
		vec2 cross_edge = step(next, vec2(entry + 0.00001));
		cell += step_cell * cross_edge;
		next += advance * cross_edge;
		if (any(lessThan(cell, vec2(0.0))) || any(greaterThanEqual(cell, grid_dimensions))) {
			break;
		}
		vec4 target = texture(fog_map, (cell + vec2(0.5)) / grid_dimensions);
		if (target.b < 0.5) {
			continue;
		}
		vec3 plane = support_plane(target.g);
		float drop = (point.y - plane.z - dot(plane.xy, point.xz - cell)) / (1.0 + dot(plane.xy, ray));
		if (drop > 0.0 && drop >= entry && drop <= min(relief_depth_limit, min(next.x, next.y))) {
			vec2 landing = point.xz + ray * drop - relief_focus.xz;
			float local = 1.0 - smoothstep(relief_distance_squared.x, relief_distance_squared.y, dot(landing, landing));
			return upper * local * smoothstep(relief_depth_feather.x, relief_depth_feather.y, drop) * relief_max_coverage;
		}
	}
	return 0.0;
}

float ordered_threshold(vec2 pixel) {
	vec2 low = mod(floor(pixel), 2.0);
	vec2 high = mod(floor(pixel * 0.5), 2.0);
	float first = mod(2.0 * low.x + 3.0 * low.y, 4.0);
	float second = mod(2.0 * high.x + 3.0 * high.y, 4.0);
	return (first * 4.0 + second + 0.5) / 16.0;
}

// Keep each top-face shape readable under the field camera and after desaturation.
vec3 soil_face(vec3 tint, vec2 square, float edge, float grade) {
	float inner = smoothstep(0.075, 0.16, edge);
	if (grade == 1.0) {
		float split = abs(square.y - (0.26 + square.x * 0.48 + sin(square.x * 17.0) * 0.036));
		float branch = abs(square.y - (0.88 - square.x * 0.62));
		float crack = 1.0 - smoothstep(0.014, 0.039, split);
		crack = max(crack, (1.0 - smoothstep(0.012, 0.032, branch)) * smoothstep(0.48, 0.58, square.x));
		return tint * (1.0 - crack * inner * 0.37);
	}
	if (grade == 2.0) {
		float layer = abs(fract((square.y + square.x * 0.28) * 3.65) - 0.5);
		float strata = 1.0 - smoothstep(0.075, 0.16, layer);
		return tint * (1.04 - strata * inner * 0.43);
	}
	if (grade == 3.0) {
		vec2 offset = square - vec2(0.51, 0.47);
		float nodule = max(abs(offset.x * 0.85 + offset.y * 0.56), abs(offset.y * 0.85 - offset.x * 0.56) * 1.55);
		float rim = 1.0 - smoothstep(0.22, 0.25, nodule);
		float core = 1.0 - smoothstep(0.145, 0.175, nodule);
		float facet = smoothstep(-0.02, 0.03, offset.x + offset.y * 0.46);
		return mix(tint, mix(tint * 0.55, tint * (1.15 + 0.31 * facet), core), rim);
	}
	float seam = square.y - (0.22 + abs(square.x - 0.5) * 0.78);
	float upper = 1.0 - smoothstep(0.038, 0.067, abs(seam));
	float lower = 1.0 - smoothstep(0.038, 0.067, abs(seam - 0.25));
	return mix(tint * 0.95, vec3(0.93, 0.65, 0.57), max(upper, lower) * inner * 0.81);
}

float office_grain(vec2 position) {
	vec2 aggregate = floor(position * 19.0);
	return fract(dot(aggregate, vec2(0.139, 0.437))) - 0.5;
}

vec3 office_floor(float surface, bool top, bool terrace, vec2 square, vec3 normal, float height) {
	vec3 concrete = terrace ? vec3(0.460, 0.470, 0.450) : vec3(0.485, 0.477, 0.443);
	if (!top) {
		// Follow the exposed support face, so trim ends at a flush floor or a ramp.
		float trim = smoothstep(-0.134, -0.106, height) * (1.0 - smoothstep(-0.040, -0.022, height));
		return mix(concrete * 0.70, vec3(0.205, 0.289, 0.294), trim * 0.80);
	}
	vec2 position = terrain_point.xz;
	vec2 slab = floor(position * 0.5);
	float batch = fract(dot(slab, vec2(0.181, 0.411))) - 0.5;
	vec2 joint_distance = abs(fract(position * 0.5 + 0.5) - 0.5) * 2.0;
	float joint = min(joint_distance.x, joint_distance.y);
	float grout = 1.0 - smoothstep(0.006, 0.022, joint);
	float shoulder = smoothstep(0.018, 0.039, joint) - smoothstep(0.037, 0.057, joint);
	float trowel = 1.0 - abs(2.0 * fract(dot(position, vec2(0.121, 0.163))) - 1.0);
	concrete += batch * 0.029 + (trowel - 0.5) * 0.014 + office_grain(position) * 0.019;
	concrete *= 1.0 - grout * 0.23 + shoulder * 0.067;
	if (surface == 1.0) {
		vec2 downhill = normalize(normal.xz);
		vec2 centered = square - 0.5;
		float cross_ramp = abs(dot(centered, vec2(-downhill.y, downhill.x)));
		float along_ramp = dot(centered, downhill);
		float strip = 1.0 - smoothstep(0.024, 0.052, abs(along_ramp - (0.12 - cross_ramp * 0.77)));
		concrete = mix(concrete, vec3(0.685, 0.580, 0.355), strip * (1.0 - smoothstep(0.26, 0.31, cross_ramp)));
	}
	return concrete;
}

vec3 office_zone_floor(float zone, vec3 concrete, vec2 square) {
	vec2 position = terrain_point.xz;
	float grain = office_grain(position * 1.56);
	if (zone == 1.0) {
		// Light stone marks the established circulation spine. Joints stay subservient to actors.
		return mix(concrete, vec3(0.55, 0.55, 0.52), 0.33) + grain * 0.018;
	}
	if (zone == 4.0) {
		vec2 board = vec2(position.x * 4.0, position.y * 0.5);
		board.y += mod(floor(board.x), 3.0) * 0.33;
		float joint = min(fract(board.x), fract(board.y));
		float finish = mix(0.81, 1.0, smoothstep(0.009, 0.050, joint));
		return vec3(0.52, 0.413, 0.343) * finish + grain * 0.019;
	}
	if (zone == 2.0 || zone == 3.0 || zone == 8.0) {
		vec3 textile = vec3(0.389, 0.436, 0.419);
		if (zone == 3.0) {
			textile = vec3(0.395, 0.455, 0.484);
		} else if (zone == 8.0) {
			textile = vec3(0.445, 0.425, 0.379);
		}
		float square_seam = smoothstep(0.005, 0.031, min(min(square.x, square.y),
			min(1.0 - square.x, 1.0 - square.y)));
		return textile * mix(0.88, 1.0, square_seam) + grain * 0.031;
	}
	if (zone == 5.0 || zone == 7.0) {
		vec2 tiles = fract(position * (zone == 5.0 ? 1.0 : 2.0));
		float joint = min(min(tiles.x, tiles.y), min(1.0 - tiles.x, 1.0 - tiles.y));
		vec3 tile = zone == 5.0 ? vec3(0.514, 0.490, 0.430) : vec3(0.429, 0.496, 0.464);
		return tile * mix(0.82, 1.0, smoothstep(0.009, 0.04, joint)) + grain * 0.024;
	}
	if (zone == 9.0) {
		float ribbed = smoothstep(0.035, 0.30, abs(fract(position.x * 11.0) - 0.5));
		return mix(vec3(0.35, 0.39, 0.405), vec3(0.39, 0.43, 0.455), ribbed);
	}
	if (zone == 6.0) {
		return mix(concrete, vec3(0.45, 0.49, 0.51), 0.45) + grain * 0.012;
	}
	return concrete;
}

vec3 office_surface_tint(float surface) {
	if (surface == 2.0) {
		return vec3(0.58, 0.413, 0.281);
	}
	if (surface == 3.0) {
		return vec3(0.290, 0.429, 0.398);
	}
	if (surface == 4.0) {
		return vec3(0.418, 0.295, 0.323);
	}
	if (surface == 5.0) {
		return vec3(0.248, 0.333, 0.340);
	}
	return vec3(0.261, 0.328, 0.363);
}

float face_height(vec3 point, float support_code) {
	vec3 plane = support_plane(support_code);
	return point.y - plane.z - dot(plane.xy, fract(point.xz));
}

vec3 office_partition(vec3 color, vec2 panel) {
	vec2 border = min(panel, 1.0 - panel);
	float rim = min(border.x, border.y);
	float center = smoothstep(0.10, 0.13, rim);
	float bevel = smoothstep(0.037, 0.060, rim) - smoothstep(0.086, 0.110, rim);
	float join = 1.0 - smoothstep(0.013, 0.027, abs(panel.x - 0.5));
	float tread = smoothstep(0.38, 0.48, fract((panel.x - panel.y * 0.55) * 8.0));
	float warning = (1.0 - smoothstep(0.068, 0.085, abs(panel.y - 0.5))) * center;
	float fastener = 1.0 - smoothstep(0.012, 0.027, distance(border, vec2(0.081)));
	vec3 steel = mix(color * 0.73, color * (0.85 + panel.y * 0.21), center);
	steel += bevel * vec3(0.095, 0.110, 0.105);
	steel = mix(steel, vec3(0.68, 0.500, 0.232), warning * tread);
	steel = mix(steel, vec3(0.185, 0.263, 0.280), join * center * (1.0 - warning));
	return mix(steel, vec3(0.568, 0.555, 0.484), fastener);
}

vec3 office_case(float surface, vec2 square, bool top, float side_x, float height) {
	vec3 paint = office_surface_tint(surface);
	if (surface == 5.0) {
		return office_partition(paint, top ? square : vec2(side_x, clamp(height / 1.46, 0.0, 1.0)));
	}
	if (surface == 6.0) {
		float plinth = 1.0 - smoothstep(0.195, 0.255, height);
		float coping = smoothstep(2.135, 2.235, height);
		return paint * (top ? 1.12 : 0.93 - plinth * 0.16 + coping * 0.15);
	}
	vec2 panel = top ? square : vec2(side_x, fract(max(0.0, height) / 0.33));
	vec2 border = min(panel, 1.0 - panel);
	float rim = min(border.x, border.y);
	float trim = smoothstep(0.020, 0.039, rim) - smoothstep(0.064, 0.079, rim);
	float inset = smoothstep(0.08, 0.13, rim);
	return paint * (0.77 + trim * 0.24 + inset * 0.28);
}

float excavation_fracture(vec2 cut, float damage) {
	float fracture = abs(cut.x + cut.y * 0.25 - 0.62 + sin(cut.y * 23.0) * 0.058);
	float split = abs(cut.x - cut.y * 0.71 - 0.25);
	float crack = (1.0 - smoothstep(0.008, 0.023, fracture)) * smoothstep(0.04, 0.57, damage);
	crack += (1.0 - smoothstep(0.009, 0.024, split)) * smoothstep(0.32, 0.93, damage) * 0.52;
	return crack;
}

bool office_fixture_replaces(float surface, vec2 cell, vec2 sample_at) {
	if (surface < 2.0 || surface > 6.0) {
		return false;
	}
	if (office_exact_furniture) {
		// Only suppress terrain where a fixture was submitted, including an authorized table half across the window edge.
		return texture(office_fixture_tiles, sample_at).r > 0.5;
	}
	return all(greaterThanEqual(cell, office_fixture_window.xy)) && all(lessThan(cell, office_fixture_window.zw));
}

vec3 office_asset_light(vec3 albedo, vec3 normal, vec3 camera_back, float roughness, float metallic) {
	vec3 key = vec3(-0.53, 0.70, 0.47);
	vec3 bounce = vec3(0.71, 0.26, -0.65);
	float skylight = 0.38 + 0.23 * (0.5 + 0.5 * normal.y);
	float diffuse = skylight + 0.46 * max(0.0, dot(normal, key)) + 0.14 * max(0.0, dot(normal, bounce));
	vec3 half_dir = normalize(key + camera_back);
	float sheen = smoothstep(mix(0.95, 0.67, roughness), 1.0, dot(normal, half_dir));
	vec3 reflection = mix(vec3(0.071, 0.078, 0.085), albedo * 0.36, metallic);
	return albedo * diffuse + 0.09 * sqrt(max(albedo, vec3(0.0))) + reflection * sheen * (1.0 - 0.70 * roughness);
}

float office_fog_edge(vec2 square, vec2 sample_at) {
	float feather = 1.0;
	vec2 edge = min(square, 1.0 - square);
	vec2 step_to_edge = step(vec2(0.5), square) * 2.0 - 1.0;
	if (edge.x < 0.065 && texture(fog_map, sample_at + vec2(step_to_edge.x / grid_dimensions.x, 0.0)).r == 0.0) {
		feather *= mix(0.63, 1.0, smoothstep(0.0, 0.065, edge.x));
	}
	if (edge.y < 0.065 && texture(fog_map, sample_at + vec2(0.0, step_to_edge.y / grid_dimensions.y)).r == 0.0) {
		feather *= mix(0.63, 1.0, smoothstep(0.0, 0.065, edge.y));
	}
	return feather;
}

vec2 visible_floor_edge(vec2 square, vec2 sample_at) {
	// Reuse the contact samples to shade only inward from an unknown boundary.
	vec2 edge = min(square, 1.0 - square);
	vec2 direction = step(vec2(0.5), square) * 2.0 - 1.0;
	float amount = 0.0;
	float feather = 1.0;
	if (edge.x < 0.23) {
		vec4 neighbor = texture(fog_map, sample_at + vec2(direction.x / grid_dimensions.x, 0.0));
		if (neighbor.r > 0.99 && neighbor.b < 0.5) {
			amount = (1.0 - smoothstep(0.02, 0.23, edge.x)) * (1.0 - smoothstep(0.03, 0.35, neighbor.a));
		} else if (neighbor.r == 0.0) {
			feather = mix(0.76, 1.0, smoothstep(0.0, 0.11, edge.x));
		}
	}
	if (edge.y < 0.23) {
		vec4 neighbor = texture(fog_map, sample_at + vec2(0.0, direction.y / grid_dimensions.y));
		if (neighbor.r > 0.99 && neighbor.b < 0.5) {
			float contact = (1.0 - smoothstep(0.02, 0.23, edge.y)) * (1.0 - smoothstep(0.03, 0.35, neighbor.a));
			amount = max(amount, contact);
		} else if (neighbor.r == 0.0) {
			feather = min(feather, mix(0.76, 1.0, smoothstep(0.0, 0.11, edge.y)));
		}
	}
	return vec2(amount, feather);
}

void fragment() {
	ink_specular = 0.0;
	vec2 square = fract(terrain_point.xz);
	vec2 cell = floor(terrain_point.xz);
	bool boundary = office_use_thin_boundaries && (office_mesh.y == 4.0 || office_mesh.y == 5.0);
	vec2 sample_at = (boundary ? boundary_owner : cell + vec2(0.5)) / grid_dimensions;
	vec4 terrain_view = texture(fog_map, sample_at);
	float fog_level = terrain_view.r;
	float material_id = floor(COLOR.a * 32.0 + 0.5);
	bool fixture = office_finish && office_mesh.x > 1.5;
	bool original = fixture && office_mesh.y >= 10.0;
	float surface = fixture ? office_mesh.x : mod(material_id, 8.0);
	// The original ROCK volume is visual-only here. Ground and terrace support
	// keep their own surface IDs and the world keeps all original ROCK rules.
	if (office_use_thin_boundaries && !fixture && surface == 6.0) {
		discard;
	}
	bool terrace = !fixture && material_id >= 16.0;
	bool danger_stamp = !fixture && mod(floor(material_id / 8.0), 2.0) > 0.5;
	bool is_soil = surface >= 2.0 && surface <= 5.0;
	float damage = is_soil ? texture(damage_map, sample_at).r : 0.0;
	bool visible_now = fog_level > 0.99;
	bool receiving_light = office_finish && office_lookdev_stage > 0 && visible_now;
	// The HP texture hides a removed face immediately while dirty chunks rebuild.
	if (damage > 0.998 || (fixture && fog_level == 0.0)) {
		discard;
	}
	if (original && texture(office_fixture_tiles, sample_at).r < 0.5) {
		discard;
	}
	if (fog_level > 0.0 && office_finish && !fixture && office_fixture_replaces(surface, cell, sample_at)) {
		discard;
	}
	// The shadow camera must never turn remembered, hidden or fading geometry into a clue.
	if (IN_SHADOW_PASS && (office_lookdev_stage < 2 || !visible_now ||
			surface < 2.0 || surface > 6.0 || terrain_view.a > 0.03)) {
		discard;
	}
	if (!boundary && (is_soil || surface == 6.0)) {
		float coverage = 0.0;
		if (relief_focus.w > 0.5) {
			coverage = foreground_coverage(terrain_point, office_camera_back, terrain_view.g);
		}
		bool architectural_veil = office_exact_furniture && !original && (surface <= 4.0 || surface == 6.0);
		if (office_finish && fog_level > 0.99 && (surface >= 4.0 || architectural_veil)) {
			float h = face_height(terrain_point, terrain_view.g);
			float outline = smoothstep(0.015, 0.055, min(min(square.x, 1.0 - square.x), min(square.y, 1.0 - square.y)));
			float upper = architectural_veil ? smoothstep(0.34, office_occluder_veil_cut, h) : smoothstep(0.35, 0.64, h);
			float maximum = architectural_veil ? mix(0.76, 0.92, outline) : mix(0.38, 0.71, outline);
			float veil = terrain_view.a * upper * maximum;
			coverage = max(min(coverage, 0.71), veil);
		}
		if (coverage > (IN_SHADOW_PASS ? 0.10 : ordered_threshold(FRAGCOORD.xy))) {
			discard;
		}
	}
	bool closed_core = false;
	if (office_use_thin_boundaries && !fixture && surface < 2.0 && face_normal.y > 0.5 && fog_level > 0.0) {
		float room_bits = floor(texture(office_fixture_tiles, sample_at).r * 255.0 + 0.5);
		closed_core = mod(room_bits, 128.0) >= 64.0;
	}
	if (closed_core && !IN_SHADOW_PASS) {
		// A flat readable section fill over known solid ROCK. No carpet,
		// navigation marks or bright illumination inside the blocked mass.
		ALBEDO = vec3(0.0);
		EMISSION = mix(vec3(0.015, 0.025, 0.031), vec3(0.031, 0.041, 0.043), fog_level);
		ROUGHNESS = 1.0;
	} else if (!IN_SHADOW_PASS) {
		vec3 fog_color = vec3(0.026, 0.043, 0.055);
		vec3 shaded = fog_color;
		vec3 lit_tint = vec3(0.0);
		vec3 lit_normal = normalize(face_normal);
		float lit_roughness = 1.0;
		float lit_metallic = 0.0;
		float lit_specular = 0.0;
		vec2 floor_edge = vec2(0.0, 1.0);
		float portal_light = 0.0;
		if (fog_level > 0.0) {
			vec3 normal = normalize(face_normal);
			bool top = normal.y > 0.5;
			float light = 0.64 + 0.37 * max(0.0, dot(normal, vec3(-0.44, 0.77, 0.46)));
			vec2 edge_distance = min(square, 1.0 - square);
			float edge = min(edge_distance.x, edge_distance.y);
			float finish = 1.0;
			float roughness = 0.72;
			float metallic = 0.0;
			vec3 tint = COLOR.rgb;
			float zone = 0.0;
			float side_x = abs(normal.x) > 0.5 ? square.y : square.x;
			float layer = fract(terrain_point.y * 3.25 + (side_x - 0.5) * 0.13);
			if (office_finish && surface != 7.0) {
				if ((surface < 0.5 && top) || (receiving_light && office_lookdev_stage >= 3)) {
					zone = floor(texture(office_zone_map, sample_at).r * 255.0 + 0.5);
				}
				if (surface < 2.0) {
					tint = office_floor(surface, top, terrace, square, normal, face_height(terrain_point, terrain_view.g));
					if (top && office_exact_furniture && texture(office_fixture_tiles, sample_at).r > 0.5) {
						finish *= mix(0.78, 1.0, smoothstep(0.15, 0.68, length(square - vec2(0.5))));
					}
					if (top && surface < 0.5 && zone > 0.5) {
						tint = office_zone_floor(zone, tint, square);
					} else if (top && surface < 0.5) {
						vec3 original_floor = COLOR.rgb;
						if (original_floor.r > original_floor.g + 0.040) {
							tint *= vec3(0.89, 0.93, 0.96);
						} else if (original_floor.b > original_floor.r + 0.044) {
							vec2 board = vec2(terrain_point.x * 5.0, terrain_point.z * 0.5);
							board.y += mod(floor(board.x), 3.0) * 0.33;
							float seam = min(fract(board.x), fract(board.y));
							tint = vec3(0.49, 0.411, 0.36) * mix(0.82, 1.0, smoothstep(0.01, 0.06, seam));
						} else if (original_floor.g > original_floor.b + 0.17 && !terrace) {
							float weave = office_grain(terrain_point.xz * 1.7);
							tint = vec3(0.388, 0.427, 0.419) + weave * 0.033;
						}
					}
				} else if (fixture) {
					// Original furniture keeps the source vertex UV, unmodified diffuse and material colors.
					if (original) {
						if (receiving_light) {
							roughness = source_material.x;
							metallic = source_material.y;
						}
						if (COLOR.a > 0.5 && office_mesh.y < 10.5) {
							tint *= texture(office_red_chair_diffuse, UV).rgb;
							vec2 material_sample = texture(office_red_chair_surface, UV).gb;
							roughness = material_sample.x * office_red_chair_finish.x;
							metallic = material_sample.y * office_red_chair_finish.y;
							vec2 slope = (texture(office_red_chair_normal, UV).rg * 2.0 - 1.0) * office_red_chair_finish.z;
							float normal_height = sqrt(max(0.001, 1.0 - dot(slope, slope)));
							normal = normalize(normalize(source_tangent) * slope.x + normalize(source_binormal) * slope.y + normal * normal_height);
						} else if (COLOR.a > 0.5 && office_mesh.y < 11.5) {
							tint *= texture(office_meeting_chair_diffuse, UV).rgb;
						} else if (COLOR.a > 0.5 && abs(office_mesh.y - 15.0) < 0.5) {
							tint *= texture(office_executive_desk_diffuse, UV).rgb;
							vec2 material_sample = texture(office_executive_desk_surface, UV).gb;
							roughness = material_sample.x * office_executive_desk_finish.x;
							metallic = material_sample.y * office_executive_desk_finish.y;
						} else if (COLOR.a > 0.5 && abs(office_mesh.y - 22.0) < 0.5) {
							tint *= texture(office_long_table_diffuse, UV).rgb;
						} else if (COLOR.a > 0.5 && abs(office_mesh.y - 23.0) < 0.5) {
							tint *= texture(office_executive_desk_diffuse, UV).rgb;
							roughness *= texture(office_executive_desk_surface, UV).r;
						}
					} else if (office_mesh.y < 1.5) {
						tint = mix(tint, office_surface_tint(surface), 0.065);
						finish *= top ? 1.09 : 0.99;
					}
				} else {
					tint = office_case(surface, square, top, side_x, face_height(terrain_point, terrain_view.g));
				}
				if (is_soil) {
					vec2 cut = top ? square : vec2(side_x, fract(terrain_point.y * 0.77));
					finish *= 1.0 - excavation_fracture(cut, damage) * 0.58;
				}
			} else if (is_soil) {
				float base = top ? 0.98 : 0.82 + 0.08 * smoothstep(0.09, 0.57, layer);
				float lip = top ? smoothstep(0.015, 0.05, edge) : 1.0;
				vec2 cut = top ? square : vec2(side_x, fract(terrain_point.y * 0.77));
				float crack = excavation_fracture(cut, damage);
				float facet = mix(0.989, 1.011, smoothstep(-0.18, 0.18, square.x - square.y));
				finish *= base * (top ? facet : 1.0) * mix(0.81, 1.0, lip) * (1.0 - crack * 0.58);
				if (top) {
					tint = soil_face(tint, square, edge, surface - 1.0);
				}
			} else if (surface == 6.0) {
				vec2 rock = top ? square : vec2(side_x, terrain_point.y);
				float slab = rock.x + rock.y * 0.62;
				float face = smoothstep(0.42, 0.46, slab) * (1.0 - smoothstep(0.94, 0.98, slab));
				float ridge = 1.0 - smoothstep(0.016, 0.055, abs(slab - 0.47));
				float fracture = smoothstep(0.24, 0.27, rock.y - rock.x * 0.31);
				finish *= top ? 0.59 + face * (0.30 + 0.30 * fracture) + 0.43 * ridge : 0.72 + 0.13 * layer + 0.12 * face;
			} else if (surface == 1.0 && top) {
				vec2 downhill = normalize(normal.xz);
				vec2 around = square - 0.5;
				float cross_ramp = abs(dot(around, vec2(-downhill.y, downhill.x)));
				float along_ramp = dot(around, downhill);
				float arrow = 1.0 - smoothstep(0.026, 0.052, abs(along_ramp - (0.11 - cross_ramp * 0.72)));
				finish += 0.27 * arrow * (1.0 - smoothstep(0.20, 0.24, cross_ramp));
			} else if (surface == 7.0 && top) {
				float ripples = abs(fract(terrain_point.z * 1.72 + terrain_point.x * 0.16) - 0.5);
				float crest = 1.0 - smoothstep(0.016, 0.062, ripples);
				tint = mix(tint * 0.94, tint * vec3(1.05, 1.16, 1.18), crest);
			} else if (!top) {
				finish *= 0.75 + 0.10 * smoothstep(0.14, 0.50, layer);
			} else {
				// Broad moss patches continue across excavated and natural ground.
				float sweep = 1.0 - abs(fract(dot(terrain_point.xz, vec2(0.19, 0.27))) * 2.0 - 1.0);
				float cross_sweep = 1.0 - abs(fract(dot(terrain_point.xz, vec2(-0.29, 0.11))) * 2.0 - 1.0);
				float moss = smoothstep(0.27, 0.77, sweep * cross_sweep);
				tint *= mix(vec3(1.040, 1.003, 0.952), vec3(0.912, 1.047, 0.908), moss);
				if (terrace) {
					float slate = smoothstep(0.4, 0.8, sweep * 0.67 + cross_sweep * 0.33);
					tint *= mix(vec3(0.94, 0.97, 1.03), vec3(1.12, 1.15, 1.17), slate);
				}
			}
			if (danger_stamp && top && surface != 7.0) {
				vec2 mark = square - vec2(0.28, 0.26);
				float width = abs(mark.x);
				float sides = 1.0 - smoothstep(0.008, 0.019, abs(mark.y - (width * 1.43 - 0.07)));
				float base = 1.0 - smoothstep(0.009, 0.019, abs(mark.y - 0.057));
				float stamp = max(sides, base) * (1.0 - smoothstep(0.078, 0.094, width));
				tint = mix(tint, vec3(0.88, 0.48, 0.30), 0.75 * stamp);
			}
			if (receiving_light) {
				if (office_lookdev_stage >= 3) {
					tint *= office_look_zone_tint(zone);
					if (surface < 0.5 && top) {
						floor_edge = visible_floor_edge(square, sample_at);
					}
				}
				vec2 brush_uv = top ? terrain_point.xz : vec2(abs(normal.x) > 0.5 ? terrain_point.z : terrain_point.x, terrain_point.y);
				// Recipes 5 and 6 use tags 13–15. Recipe 7 uses tags 20–23.
				bool desk = original && ((office_mesh.y >= 13.0 && office_mesh.y < 16.0)
					|| (office_mesh.y >= 20.0 && office_mesh.y < 24.0));
				bool timber = desk && tint.r - tint.b > 0.065;
				bool chair = original && (office_mesh.y < 13.0 || office_mesh.y == 24.0);
				int paint_palette = OFFICE_PAINT_OBJECT;
				float material_paint = 0.64;
				float paint_seed = surface * 3.17;
				if (surface < 2.0) {
					paint_palette = OFFICE_PAINT_FLOOR;
					material_paint = 1.0;
				} else if (timber) {
					paint_palette = OFFICE_PAINT_WOOD;
					material_paint = top ? 1.0 : 0.85;
					brush_uv = top ? fixture_paint_point.xz : vec2(
						fixture_paint_point.x + fixture_paint_point.z * 0.58, fixture_paint_point.y);
					paint_seed += fixture_paint_seed * 17.0;
					finish *= top ? 1.0 : mix(0.90, 0.96, roughness);
				} else if (surface == 6.0 && !original) {
					paint_palette = OFFICE_PAINT_PLASTER;
					material_paint = 1.0;
				}
				bool structural_wall = surface == 6.0 && !original;
				bool common_wood = timber && (office_mesh.y == 13.0 || office_mesh.y == 14.0
					|| office_mesh.y == 20.0 || office_mesh.y == 21.0);
				vec3 pigment = office_npr_albedo(tint, office_npr_strength);
				vec3 painted = office_npr_paint_surface(pigment, brush_uv, paint_seed,
					material_paint * office_npr_strength, paint_palette, structural_wall || common_wood);
				if (desk || chair) {
					// Keep the grain and colored seats. Reduce bright furniture competing with field cues.
					float value = dot(painted, OFFICE_PAINT_LUMA);
					float quiet_chroma = desk ? 0.09 : 0.16;
					float bright_finish = smoothstep(0.28, 0.68, value);
					painted = mix(painted, vec3(value), quiet_chroma * office_npr_strength);
					painted *= 1.0 - (desk ? 0.047 : 0.035) * bright_finish * office_npr_strength;
				}
				if (office_npr_strength > 0.0 && surface < 0.5 && top) {
					portal_light = office_threshold_light(sample_at);
					// FloorPlan corridor and service corridor receive the existing contact mask.
					float corridor_contact = (zone == 1.0 || zone == 12.0) ? floor_edge.x : 0.0;
					painted = office_npr_local_accent(painted, corridor_contact * 0.46,
						portal_light * 0.55, office_npr_strength);
				} else if (structural_wall && !top) {
					// Tie the local cool ramp to the wall base and the existing painted key direction.
					float recess = 1.0 - smoothstep(0.15, 1.42, face_height(terrain_point, terrain_view.g));
					float key_side = smoothstep(-0.40, 0.44, dot(normal, vec3(-0.44, 0.77, 0.46)));
					float corner_shade = recess * mix(0.94, 0.40, key_side);
					painted = office_npr_local_accent(painted, corner_shade, 0.0, office_npr_strength);
					finish *= 1.0 - 0.047 * corner_shade * office_npr_strength;
				}
				lit_tint = painted * finish;
				lit_normal = normal;
				float fixture_tag = fixture ? office_mesh.y : 0.0;
				lit_roughness = office_look_roughness(surface, fixture_tag, roughness, zone);
				lit_metallic = office_look_metallic(surface, original, metallic);
				lit_specular = surface == 7.0 ? 0.42 : office_look_specular(surface, fixture_tag, lit_metallic, lit_roughness);
				if (desk || chair) {
					lit_specular *= 1.0 - 0.17 * office_npr_strength;
				}
			} else {
				shaded = original ? office_asset_light(tint, normal, office_camera_back, roughness, metallic) * finish
					: tint * light * finish;
			}
		}
		if (original && fog_level > 0.99) {
			fog_level *= office_fog_edge(square, sample_at);
		}
		fog_level *= floor_edge.y;
		float reveal = fog_level * (0.51 + 0.49 * fog_level);
		ALBEDO = lit_tint * reveal;
		NORMAL = normalize((VIEW_MATRIX * vec4(lit_normal, 0.0)).xyz);
		ROUGHNESS = lit_roughness;
		METALLIC = lit_metallic;
		SPECULAR = lit_specular * reveal;
		ink_specular = lit_specular * reveal;
		AO = office_look_contact_ao(floor_edge.x);
		EMISSION = mix(fog_color, receiving_light ? vec3(0.0) : shaded, reveal);
		EMISSION += vec3(0.32, 0.16, 0.052) * portal_light * reveal * office_npr_strength;
	}
}

void light() {
	float direct = office_npr_direct_band(dot(NORMAL, LIGHT), ATTENUATION, office_npr_strength);
	DIFFUSE_LIGHT += direct * office_npr_pigment_light(LIGHT_COLOR, ATTENUATION, office_npr_strength) / PI;
	vec3 halfway = normalize(LIGHT + VIEW);
	float gloss = pow(max(0.0, dot(NORMAL, halfway)), mix(44.0, 6.0, ROUGHNESS));
	float highlight = mix(gloss, smoothstep(0.51, 0.67, gloss) * 0.7, office_npr_strength);
	vec3 reflectance = mix(vec3(0.12), ALBEDO, METALLIC);
	SPECULAR_LIGHT += highlight * reflectance * direct * ink_specular * LIGHT_COLOR / PI;
}
