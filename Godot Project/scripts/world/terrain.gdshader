shader_type spatial;
render_mode unshaded, shadows_disabled;

uniform sampler2D fog_map : filter_nearest, repeat_disable;
uniform sampler2D damage_map : filter_nearest, repeat_disable;
uniform vec2 grid_dimensions;

varying vec3 terrain_point;
varying vec3 face_normal;

void vertex() {
	face_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	terrain_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - face_normal * 0.003;
}

void fragment() {
	vec2 square = fract(terrain_point.xz);
	vec2 sample_at = (floor(terrain_point.xz) + vec2(0.5)) / grid_dimensions;
	float fog_level = texture(fog_map, sample_at).r;
	float material_id = floor(COLOR.a * 32.0 + 0.5);
	float surface = mod(material_id, 8.0);
	bool terrace = material_id >= 16.0;
	bool danger_stamp = mod(floor(material_id / 8.0), 2.0) > 0.5;
	bool is_soil = surface >= 2.0 && surface <= 5.0;
	float damage = is_soil ? texture(damage_map, sample_at).r : 0.0;
	// The HP texture hides a removed face immediately while dirty chunks rebuild.
	if (damage > 0.998) {
		discard;
	}
	vec3 fog_color = vec3(0.026, 0.043, 0.055);
	vec3 shaded = fog_color;
	if (fog_level > 0.0) {
		vec3 normal = normalize(face_normal);
		bool top = normal.y > 0.5;
		float light = 0.64 + 0.37 * max(0.0, dot(normal, vec3(-0.44, 0.77, 0.46)));
		vec2 edge_distance = min(square, 1.0 - square);
		float edge = min(edge_distance.x, edge_distance.y);
		float finish = 1.0;
		vec3 tint = COLOR.rgb;
		float side_x = abs(normal.x) > 0.5 ? square.y : square.x;
		float layer = fract(terrain_point.y * 3.25 + (side_x - 0.5) * 0.13);
		if (is_soil) {
			float base = top ? 0.98 : 0.73 + 0.22 * smoothstep(0.09, 0.57, layer);
			float lip = top ? smoothstep(0.015, 0.05, edge) : 1.0;
			vec2 cut = top ? square : vec2(side_x, fract(terrain_point.y * 0.77));
			float fracture = abs(cut.x + cut.y * 0.25 - 0.62 + sin(cut.y * 23.0) * 0.058);
			float split = abs(cut.x - cut.y * 0.71 - 0.25);
			float crack = (1.0 - smoothstep(0.008, 0.023, fracture)) * smoothstep(0.04, 0.57, damage);
			crack += (1.0 - smoothstep(0.009, 0.024, split)) * smoothstep(0.32, 0.93, damage) * 0.52;
			float facet = mix(0.989, 1.011, smoothstep(-0.18, 0.18, square.x - square.y));
			finish *= base * (top ? facet : 1.0) * mix(0.81, 1.0, lip) * (1.0 - crack * 0.58);
			if (top) {
				// One stamped bar per mining grade, distinct even in grayscale.
				float grade = surface - 1.0;
				float bar_x = (square.x - 0.5) * 9.0 + grade * 0.5;
				float bar = step(0.0, bar_x) * (1.0 - step(grade, bar_x));
				bar *= 1.0 - smoothstep(0.18, 0.30, abs(fract(bar_x) - 0.5));
				bar *= 1.0 - smoothstep(0.028, 0.041, abs(square.y - 0.75));
				finish *= 1.0 - bar * 0.39;
				if (grade >= 3.0) {
					float seam_y = abs(square.y - (square.x * 0.41 + 0.18));
					float vein = (1.0 - smoothstep(0.033, 0.063, seam_y)) * smoothstep(0.13, 0.29, edge);
					tint = mix(tint, grade == 4.0 ? vec3(0.67, 0.43, 0.35) : vec3(0.58, 0.65, 0.75), 0.48 * vein);
				}
			}
		} else if (surface == 6.0) {
			vec2 rock = top ? square : vec2(side_x, terrain_point.y);
			float cut_line = rock.x - 0.29 * rock.y;
			float cut_facet = smoothstep(0.12, 0.16, cut_line) * (1.0 - smoothstep(0.48, 0.52, cut_line));
			float vein = abs(fract(rock.y * 2.4 - rock.x * 0.82) - 0.5);
			float mineral = (1.0 - smoothstep(0.015, 0.066, vein)) * cut_facet;
			finish *= top ? 0.82 + 0.28 * cut_facet + 0.17 * mineral : 0.77 + 0.19 * layer + 0.18 * mineral;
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
			finish *= 0.69 + 0.21 * smoothstep(0.14, 0.50, layer);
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
		shaded = tint * light * finish;
	}
	ALBEDO = mix(fog_color, shaded, fog_level * (0.35 + 0.65 * fog_level));
}
