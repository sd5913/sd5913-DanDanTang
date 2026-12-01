shader_type spatial;
render_mode unshaded, shadows_disabled;

void fragment() {
	// The opaque batch uses instance alpha for the hit pulse. Vertex RGB retains the model's painted shading.
	float pulse = 1.0 - COLOR.a;
	ALBEDO = mix(COLOR.rgb, vec3(1.0, 0.89, 0.72), pulse);
}
