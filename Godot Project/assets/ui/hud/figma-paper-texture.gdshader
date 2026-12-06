shader_type canvas_item;
render_mode unshaded;

uniform sampler2D group_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform sampler2D figma_noise : repeat_enable, filter_linear;
uniform vec2 design_origin = vec2(4.0, 1.0);
uniform float design_scale = 1.0;
uniform float texture_radius = 1.0;
varying vec2 card_position;

void vertex() {
	card_position = VERTEX;
}

void fragment() {
	// The exported displacement map is sampled at two pixels per Figma unit.
	vec2 noise_extent = vec2(textureSize(figma_noise, 0)) * 0.5;
	vec2 noise_uv = (card_position / design_scale + design_origin) / noise_extent;
	vec2 displacement = 2.0 * texture_radius * design_scale * (texture(figma_noise, noise_uv).rg - vec2(0.5));
	vec2 stage_units_per_pixel = vec2(dFdx(card_position.x), dFdy(card_position.y));
	vec2 sample_uv = SCREEN_UV + displacement * SCREEN_PIXEL_SIZE / stage_units_per_pixel;
	vec4 sample_color = textureLod(group_texture, sample_uv, 0.0);
	if (sample_color.a > 0.0001) {
		sample_color.rgb /= sample_color.a;
	}
	COLOR *= sample_color;
}
