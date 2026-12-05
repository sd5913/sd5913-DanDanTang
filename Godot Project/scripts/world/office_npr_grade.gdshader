shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D world_screen : hint_screen_texture, filter_nearest, repeat_disable;
uniform sampler2D tone_ramp : source_color, hint_default_white, filter_linear, repeat_disable;
uniform float strength = 0.58;
uniform float palette_mix = 0.30;
uniform float paper_amount = 0.018;
uniform float hatch_amount = 0.037;

void fragment() {
	vec3 world = texture(world_screen, SCREEN_UV).rgb;
	float luma = dot(world, vec3(0.2126, 0.7152, 0.0722));
	float high = max(world.r, max(world.g, world.b));
	float chroma = high - min(world.r, min(world.g, world.b));
	// Preserve the void, fog floor, and high-visibility combat colors.
	float amount = strength * smoothstep(0.045, 0.185, luma)
		* mix(1.0, 0.17, smoothstep(0.24, 0.65, chroma));
	float tone = smoothstep(0.035, 0.955, luma);
	vec3 ink = texture(tone_ramp, vec2(tone, 0.5)).rgb;
	vec3 graded = mix(world, ink, palette_mix);
	graded *= mix(0.88, 1.08, smoothstep(0.11, 0.76, luma));

	vec2 pixel = floor(FRAGCOORD.xy);
	float grain = fract(sin(dot(floor(pixel * 0.5), vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
	float hatch = step(0.80, fract((pixel.x + pixel.y) * 0.185));
	float mid_shadow = smoothstep(0.15, 0.29, luma) * (1.0 - smoothstep(0.31, 0.56, luma));
	graded += vec3(grain * paper_amount - hatch * hatch_amount * mid_shadow);
	COLOR = vec4(clamp(mix(world, graded, amount), vec3(0.0), vec3(1.0)), 1.0);
}
