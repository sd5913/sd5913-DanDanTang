// Spatial adaptation of PixelFX Particles' Water jet stream.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

#include "res://assets/third_party/pixelfx_water_jet/_water.gdshaderinc"
#include "res://assets/third_party/pixelfx_water_jet/_jet.gdshaderinc"

void fragment() {
	// Sample the authored jet around its curved center, flattening the arc into
	// the discharge plane. The wider falloff holds separate spray droplets.
	vec2 tap = (floor(UV * vec2(50.0, 22.0)) + vec2(0.5)) / vec2(50.0, 22.0);
	float along = tap.x;
	float side = tap.y - 0.5;
	vec2 px = vec2(along * L, side * 25.0 + 9.0 * along * along);
	int band = jet_level(px);

	// Water leaves the nozzle together, then breaks into short, irregular packets.
	float packet = fract(along * 6.4 - t * 12.0 + floor(abs(side) * 13.0) * 0.18);
	bool stream = band >= 0 && (along < 0.21 || packet < mix(0.84, 0.48, along));
	float plume = smoothstep(0.12, 0.71, along);
	vec2 advect = vec2(tap.x * 9.0 - t * 13.0, tap.y * 4.0);
	vec2 cell = floor(advect);
	vec2 bead = fract(advect) - mix(vec2(0.27), vec2(0.72),
		vec2(w_hash2(cell, 23.0), w_hash2(cell, 41.0)));
	float oval = length(bead * vec2(0.84, 1.37));
	bool splash = along > 0.16 && abs(side) < mix(0.12, 0.49, plume)
		&& oval < mix(0.22, 0.39, w_hash2(cell, 9.0));
	if (!stream && !splash) {
		discard;
	}
	// Pale tips belong to droplets. The moving body stays cooler and darker.
	vec3 body = band <= 1 ? pal[5].rgb : pal[4].rgb;
	vec3 spray = mix(pal[5].rgb, pal[6].rgb, (1.0 - smoothstep(0.10, 0.31, oval)));
	ALBEDO = splash ? spray : body;
}
