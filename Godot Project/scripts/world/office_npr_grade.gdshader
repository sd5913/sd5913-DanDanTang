shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D world_screen : hint_screen_texture, filter_nearest, repeat_disable;
uniform sampler2D tone_ramp : source_color, hint_default_white, filter_linear, repeat_disable;
uniform float strength = 0.58;
uniform float palette_mix = 0.30;
uniform float paper_amount = 0.018;
uniform float hatch_amount = 0.037;
uniform float edge_ink = 0.72;
uniform float edge_radius = 2.25;

float luminance(vec3 color_value) {
	return dot(color_value, vec3(0.2126, 0.7152, 0.0722));
}

void fragment() {
	vec3 world = texture(world_screen, SCREEN_UV).rgb;
	float luma = luminance(world);
	float high = max(world.r, max(world.g, world.b));
	float chroma = high - min(world.r, min(world.g, world.b));
	float bright_paint = smoothstep(0.56, 0.80, luma);
	float cool_signal = smoothstep(0.035, 0.18, min(world.g, world.b) - world.r)
		* smoothstep(0.35, 0.58, luma);
	float signal_keep = max(bright_paint, cool_signal);
	// Preserve the void, fog floor, and high-visibility combat colors.
	float amount = strength * smoothstep(0.045, 0.185, luma)
		* mix(1.0, 0.17, smoothstep(0.24, 0.65, chroma)) * (1.0 - 0.85 * signal_keep);
	float tone = smoothstep(0.035, 0.955, luma);
	float paint_step = floor(tone * 8.0 + 0.5) / 8.0;
	vec3 ink = texture(tone_ramp, vec2(mix(tone, paint_step, strength * 0.68), 0.5)).rgb;
	vec3 matched_ink = clamp(ink + vec3(luma - luminance(ink)), vec3(0.0), vec3(1.0));
	vec3 graded = mix(world, matched_ink, palette_mix);
	float contrast = (smoothstep(0.18, 0.78, luma) - 0.5) * 0.078;
	graded += vec3(contrast * smoothstep(0.07, 0.25, luma));

	vec2 pixel = floor(FRAGCOORD.xy);
	float grain = fract(sin(dot(floor(pixel * 0.5), vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
	float hatch = step(0.80, fract((pixel.x + pixel.y) * 0.185));
	float mid_shadow = smoothstep(0.15, 0.29, luma) * (1.0 - smoothstep(0.31, 0.56, luma));
	// Keep the screen's paper finish in colored ink. Actual shadows come from the scene.
	graded += vec3(grain * paper_amount * 0.34)
		+ vec3(-0.18, -0.02, 0.72) * hatch * hatch_amount * mid_shadow;
	vec3 pigment = mix(world, graded, amount);
	// Terrain trims and table legs share the line language without another world pass.
	// Work on the lit side of a contour, so the empty fog side never acquires an edge.
	if (luma > 0.14 && signal_keep < 0.999) {
		vec2 at = SCREEN_PIXEL_SIZE * edge_radius;
		float adjacent = min(
			min(luminance(texture(world_screen, SCREEN_UV + vec2(at.x, 0.0)).rgb),
				luminance(texture(world_screen, SCREEN_UV - vec2(at.x, 0.0)).rgb)),
			min(luminance(texture(world_screen, SCREEN_UV + vec2(0.0, at.y)).rgb),
				luminance(texture(world_screen, SCREEN_UV - vec2(0.0, at.y)).rgb)));
		float contour = smoothstep(0.10, 0.31, luma - adjacent);
		float chromatic_keep = 1.0 - 0.72 * smoothstep(0.32, 0.68, chroma);
		pigment = mix(pigment, vec3(0.12, 0.093, 0.155), contour * chromatic_keep * edge_ink * strength * (1.0 - signal_keep));
	}
	COLOR = vec4(clamp(pigment, vec3(0.0), vec3(1.0)), 1.0);
}
