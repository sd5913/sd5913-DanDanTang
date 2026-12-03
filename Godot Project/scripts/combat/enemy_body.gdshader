shader_type spatial;
render_mode diffuse_lambert, specular_disabled;

void fragment() {
	// Keep the batch opaque. Instance alpha carries the original hit pulse, not transparency.
	float pulse = 1.0 - COLOR.a;
	vec3 coat = COLOR.rgb;
	ALBEDO = coat * (0.90 * (1.0 - pulse));
	// Preserve a dark-side color floor and keep the impact color legible under real shadow.
	EMISSION = mix(coat * 0.16, vec3(1.0, 0.89, 0.72), pulse);
}
