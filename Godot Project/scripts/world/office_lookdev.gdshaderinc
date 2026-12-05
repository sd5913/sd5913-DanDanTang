// Zone IDs from office_floor_plan.gd. Reuse the receiver's own known cell.
const float OFFICE_LOOK_WORKSTATIONS = 2.0;
const float OFFICE_LOOK_MEETING = 3.0;
const float OFFICE_LOOK_EXECUTIVE = 4.0;
const float OFFICE_LOOK_PRINT = 6.0;
const float OFFICE_LOOK_PANTRY = 7.0;
const float OFFICE_LOOK_ARCHIVE = 8.0;
const float OFFICE_LOOK_IT = 9.0;

vec3 office_look_zone_tint(float zone) {
	if (zone == OFFICE_LOOK_WORKSTATIONS) {
		return vec3(0.995, 1.014, 0.990);
	}
	if (zone == OFFICE_LOOK_MEETING) {
		return vec3(0.967, 1.005, 1.047);
	}
	if (zone == OFFICE_LOOK_EXECUTIVE) {
		return vec3(1.105, 1.015, 0.916);
	}
	if (zone == OFFICE_LOOK_PRINT) {
		return vec3(0.963, 1.010, 1.050);
	}
	if (zone == OFFICE_LOOK_PANTRY) {
		return vec3(1.065, 1.015, 0.945);
	}
	if (zone == OFFICE_LOOK_ARCHIVE) {
		return vec3(0.945, 1.010, 1.125);
	}
	if (zone == OFFICE_LOOK_IT) {
		return vec3(0.915, 1.024, 1.120);
	}
	return vec3(1.0);
}

float office_look_roughness(float surface, float fixture_tag, float source_roughness, float zone) {
	if (fixture_tag >= 10.0) {
		return clamp(source_roughness, 0.0, 1.0);
	}
	if (surface < 0.5) {
		if (zone == OFFICE_LOOK_WORKSTATIONS || zone == OFFICE_LOOK_MEETING || zone == OFFICE_LOOK_ARCHIVE) {
			return 0.94; // Woven carpet, including the quieter meeting zone.
		}
		if (zone == OFFICE_LOOK_EXECUTIVE) {
			return 0.70; // Sealed wood boards.
		}
		if (zone == OFFICE_LOOK_PANTRY) {
			return 0.68; // Satin ceramic.
		}
		return 0.86;
	}
	if (surface == 5.0) {
		return 0.65; // Painted reinforced panel.
	}
	if (surface == 6.0) {
		return 0.88; // Permanent walls and concrete columns.
	}
	if (fixture_tag == 1.0) {
		return surface == 4.0 ? 0.76 : 0.92; // Painted service screens and cloth dividers.
	}
	return clamp(source_roughness, 0.0, 1.0);
}

float office_look_specular(float surface, float fixture_tag, float metallic, float roughness) {
	if (fixture_tag >= 10.0) {
		if (metallic > 0.25) {
			return 0.44; // Keep original metallic hardware distinct.
		}
		if (fixture_tag < 13.0) {
			return mix(0.33, 0.19, smoothstep(0.49, 0.90, roughness)); // Chair shells and upholstery.
		}
		return fixture_tag < 16.0 ? 0.26 : 0.30; // Wood finish and coated filing cabinets.
	}
	if (surface < 2.0) {
		return mix(0.28, 0.17, smoothstep(0.68, 0.94, roughness)); // Ceramic, concrete and carpet.
	}
	if (surface == 6.0 || fixture_tag == 1.0) {
		return roughness > 0.86 ? 0.18 : 0.27;
	}
	return 0.30;
}

float office_look_metallic(float surface, bool original, float source_metallic) {
	if (original) {
		return clamp(source_metallic, 0.0, 1.0);
	}
	return surface == 5.0 ? 0.10 : 0.0;
}

// Coverage must already be authorized by current fog, damage, and veil.
float office_look_contact_ao(float occlusion) {
	return 1.0 - 0.32 * clamp(occlusion, 0.0, 1.0);
}


// A paper light, a russet half-tone and two cool ink values. Gate the bands
// with the actual shadow map so a removed caster cannot leave a painted shadow.
float office_npr_direct_band(float cosine, float attenuation, float strength) {
	float facing = clamp(cosine, 0.0, 1.0);
	float bands = 0.17 * smoothstep(0.108, 0.135, facing)
		+ 0.24 * smoothstep(0.330, 0.359, facing)
		+ 0.37 * smoothstep(0.586, 0.613, facing)
		+ 0.22 * smoothstep(0.829, 0.854, facing);
	float shadow = clamp(attenuation, 0.0, 1.0);
	float hard_shadow = smoothstep(0.437, 0.563, shadow);
	return mix(facing, bands, strength) * mix(shadow, hard_shadow, strength * 0.93);
}

// Keep the original hue relationships. Warm paper light comes from the key and
// the shade hue comes from the blue-violet fill, leaving source inks identifiable.
vec3 office_npr_albedo(vec3 albedo, float strength) {
	float luma = dot(albedo, vec3(0.2126, 0.7152, 0.0722));
	float chroma = max(max(albedo.r, albedo.g), albedo.b) - min(min(albedo.r, albedo.g), albedo.b);
	float neutral = 1.0 - smoothstep(0.10, 0.39, chroma);
	vec3 pigment = mix(albedo, vec3(luma) * vec3(0.90, 0.93, 1.05), 0.25 * neutral);
	return mix(albedo, pigment, strength);
}

vec3 office_npr_pigment_light(vec3 light_color, float shadow, float strength) {
	float edge = smoothstep(0.31, 0.69, shadow);
	vec3 pigment = mix(vec3(0.75, 0.83, 1.24), vec3(1.12, 0.98, 0.85), edge);
	return light_color * mix(vec3(1.0), pigment, strength);
}

float office_npr_brush_key(vec2 key) {
	vec3 p = fract(vec3(key.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

const vec3 OFFICE_PAINT_LUMA = vec3(0.2126, 0.7152, 0.0722);
const int OFFICE_PAINT_OBJECT = 0;
const int OFFICE_PAINT_PLASTER = 1;
const int OFFICE_PAINT_FLOOR = 2;
const int OFFICE_PAINT_WOOD = 3;

// Staggered rows, tapered ends and a dragged edge define each paint stroke.
// Pigment is independent of coverage: a cool stroke carries color, never black ink.
vec2 office_npr_brush_mark(vec2 brush_uv, vec2 density, float seed) {
	vec2 sheet = brush_uv * density;
	sheet.y += sheet.x * 0.085;
	float row = floor(sheet.y);
	sheet.x += office_npr_brush_key(vec2(row + seed, 16.3 + seed)) * 0.94;
	vec2 key = floor(sheet);
	vec2 p = fract(sheet);
	float pigment = office_npr_brush_key(key + vec2(seed, seed * 1.41));
	float tip = smoothstep(0.0, 0.23, min(p.x, 1.0 - p.x));
	float drag = (fract(p.x * 3.0 + pigment) - 0.5) * 0.070;
	float center = 0.49 + (p.x - 0.5) * (pigment - 0.50) * 0.36 + drag;
	float width = mix(0.19, 0.42, pigment) * (0.52 + 0.48 * tip);
	float mask = 1.0 - smoothstep(width - 0.042, width + 0.048, abs(p.y - center));
	return vec2(tip * mask, pigment);
}

vec3 office_npr_tube_color(int palette, float pigment) {
	vec3 cool = vec3(0.25, 0.42, 0.68);
	vec3 middle = vec3(0.35, 0.60, 0.53);
	vec3 warm = vec3(0.94, 0.68, 0.47);
	if (palette == OFFICE_PAINT_PLASTER) {
		cool = vec3(0.43, 0.43, 0.76);
		middle = vec3(0.44, 0.69, 0.59);
		warm = vec3(1.00, 0.77, 0.58);
	} else if (palette == OFFICE_PAINT_FLOOR) {
		cool = vec3(0.42, 0.52, 0.76);
		middle = vec3(0.50, 0.63, 0.63);
		warm = vec3(0.88, 0.72, 0.61);
	} else if (palette == OFFICE_PAINT_WOOD) {
		cool = vec3(0.61, 0.33, 0.56);
		middle = vec3(0.87, 0.43, 0.30);
		warm = vec3(1.00, 0.71, 0.41);
	}
	vec3 color = mix(cool, middle, smoothstep(0.12, 0.52, pigment));
	return mix(color, warm, smoothstep(0.48, 0.92, pigment));
}

// Match the paint value to the surface so overlapping daubs retain the true
// shadow bands. Warm bristle tips pick up a small amount of cream highlight.
vec3 office_npr_apply_pigment(vec3 source, vec2 mark, int palette, float opacity, float tip_light) {
	vec3 pigment = office_npr_tube_color(palette, mark.y);
	float value = dot(source, OFFICE_PAINT_LUMA);
	float bloom = tip_light * smoothstep(0.58, 0.96, mark.y);
	vec3 matched = pigment + vec3(value - dot(pigment, OFFICE_PAINT_LUMA) + bloom);
	return mix(source, clamp(matched, vec3(0.0), vec3(1.0)), mark.x * opacity);
}

// Both scales are attached to the surface in metres. No screen noise or
// dark multiply layer is involved in the material.
vec3 office_npr_paint(vec3 color, vec2 brush_uv, float seed, float gain, int palette) {
	if (gain <= 0.0) {
		return color;
	}
	float value = dot(color, OFFICE_PAINT_LUMA);
	float pigment_strength = gain * (0.18 + 0.82 * smoothstep(0.07, 0.32, value));
	vec2 bed = office_npr_brush_mark(brush_uv, vec2(1.72, 4.40), seed);
	vec2 stroke = office_npr_brush_mark(brush_uv + vec2(0.183, -0.077), vec2(3.42, 10.40), seed + 9.3);
	vec3 painted = office_npr_apply_pigment(color, bed, palette, 0.57 * pigment_strength, 0.026);
	return office_npr_apply_pigment(painted, stroke, palette, 0.31 * pigment_strength, 0.044);
}

// Width here is an interior pigment accent. The true silhouette uses the
// independently depth-tested drawing pass and this shader stays opaque.
float office_npr_body_ink(float view_facing, float strength) {
	return 1.0 - 0.25 * strength * (1.0 - smoothstep(0.09, 0.34, view_facing));
}


// The calling scene must provide a verified source edge and a currently known
// receiver. size.x is the mouth half-width and size.y the inward range in metres.
float office_npr_portal_light(vec2 world_xz, vec2 source_xz, vec2 inward, vec2 size) {
	if (size.x <= 0.0 || size.y <= 0.0 || dot(inward, inward) < 0.5) {
		return 0.0;
	}
	vec2 from_source = world_xz - source_xz;
	float depth = dot(from_source, inward);
	float across = abs(dot(from_source, vec2(-inward.y, inward.x)));
	float half_width = size.x + 0.15 * max(depth, 0.0);
	float edge = 1.0 - smoothstep(half_width - 0.025, half_width + 0.025, across);
	float opening = smoothstep(0.0, 0.055, depth);
	float end = 1.0 - smoothstep(max(0.0, size.y - 0.11), size.y, depth);
	return edge * opening * end;
}
