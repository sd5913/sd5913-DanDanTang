shader_type spatial;
render_mode unshaded, shadows_disabled;

uniform sampler2D fog_map : filter_nearest, repeat_disable;
uniform sampler2D damage_map : filter_nearest, repeat_disable;
uniform vec2 grid_dimensions;

varying vec2 terrain_point;
varying vec3 face_normal;

void vertex() {
	face_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	terrain_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz - face_normal.xz * 0.003;
}

void fragment() {
	vec2 square = fract(terrain_point);
	vec2 sample_at = (floor(terrain_point) + vec2(0.5)) / grid_dimensions;
	float fog_level = texture(fog_map, sample_at).r;
	float damage = texture(damage_map, sample_at).r;
	float light = 0.64 + 0.36 * max(0.0, dot(normalize(face_normal), normalize(vec3(-0.4, 0.84, 0.47))));
	vec2 distance_to_line = min(square, 1.0 - square);
	float seam = 1.0 - smoothstep(0.013, 0.032, min(distance_to_line.x, distance_to_line.y));
	float fracture = abs(square.x + square.y * 0.28 - 0.58 + sin(square.y * 18.0) * 0.07);
	float fracture_mask = (1.0 - smoothstep(0.015, 0.038, fracture)) * smoothstep(0.02, 0.8, damage);
	vec3 shaded = COLOR.rgb * light * (1.0 - seam * 0.08 - fracture_mask * 0.6);
	ALBEDO = mix(vec3(0.017, 0.024, 0.031), shaded, pow(fog_level, 1.15));
}
