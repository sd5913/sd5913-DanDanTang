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
	vec3 pigment = mix(vec3(0.73, 0.85, 1.21), vec3(1.035, 0.995, 0.955), edge);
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

// Value relief, hue drift, coverage and brush scale are tuned independently.
vec4 office_npr_paint_controls(int palette) {
	if (palette == OFFICE_PAINT_WOOD) {
		return vec4(0.164, 0.59, 0.89, 0.95);
	}
	if (palette == OFFICE_PAINT_PLASTER) {
		return vec4(0.106, 0.36, 0.83, 0.67);
	}
	if (palette == OFFICE_PAINT_FLOOR) {
		return vec4(0.082, 0.26, 0.76, 0.85);
	}
	return vec4(0.061, 0.23, 0.71, 1.0);
}

vec3 office_npr_surface_base(vec3 color, int palette, float strength) {
	float value = dot(color, OFFICE_PAINT_LUMA);
	if (palette == OFFICE_PAINT_WOOD) {
		float warm_wood = smoothstep(0.055, 0.31, color.r - color.b) * smoothstep(0.07, 0.26, value);
		vec3 quiet_wood = mix(color, vec3(value), 0.16) + vec3(-0.083, 0.002, 0.044) * warm_wood;
		return mix(color, max(vec3(0.0), quiet_wood), strength);
	}
	if (palette == OFFICE_PAINT_PLASTER || palette == OFFICE_PAINT_FLOOR) {
		float usable = smoothstep(0.10, 0.44, value);
		vec3 neutral = mix(color, vec3(value), 0.16) + vec3(-0.027, 0.007, 0.024) * usable;
		return mix(color, max(vec3(0.0), neutral), strength);
	}
	return color;
}

// These colors are shifts from the surface. Their luma is removed separately
// so wood, walls and tile can carry the same brush value under different hues.
vec3 office_npr_pigment_bias(int palette, float pigment) {
	vec3 cool = vec3(-0.065, -0.017, 0.093);
	vec3 middle = vec3(-0.038, 0.057, 0.011);
	vec3 warm = vec3(0.065, 0.019, -0.028);
	if (palette == OFFICE_PAINT_PLASTER) {
		cool = vec3(0.000, -0.042, 0.095); // Lavender.
		middle = vec3(-0.063, 0.049, 0.018); // Gray-green.
		warm = vec3(0.077, 0.038, 0.012); // Chalk, with little yellow.
	} else if (palette == OFFICE_PAINT_FLOOR) {
		cool = vec3(-0.051, -0.008, 0.082);
		middle = vec3(-0.043, 0.031, 0.011);
		warm = vec3(0.049, 0.028, -0.018);
	} else if (palette == OFFICE_PAINT_WOOD) {
		cool = vec3(-0.046, -0.033, 0.075); // Violet-brown.
		middle = vec3(0.066, -0.026, -0.008); // Umber and red-brown.
		warm = vec3(0.083, 0.058, 0.022); // Ochre tips.
	}
	vec3 bias = mix(cool, middle, smoothstep(0.08, 0.55, pigment));
	bias = mix(bias, warm, smoothstep(0.56, 0.97, pigment));
	return bias - vec3(dot(bias, OFFICE_PAINT_LUMA));
}

vec3 office_npr_apply_pigment(vec3 source, vec2 mark, int palette, float opacity, float relief, float hue) {
	float key = mark.y;
	// A bounded dark trough and dry light tips. Opacity and hue do not set either value.
	float dark_ledge = 0.69 * (1.0 - smoothstep(0.12, 0.49, key));
	float dry_tip = smoothstep(0.54, 0.92, key);
	vec3 pigment = source + vec3((dry_tip - dark_ledge) * relief)
		+ office_npr_pigment_bias(palette, key) * hue;
	return mix(source, clamp(pigment, vec3(0.0), vec3(1.0)), mark.x * opacity);
}

// World and object units are in metres. The coarse, offset stencils stay put
// during camera motion, while the shorter stroke follows the same grain.
vec3 office_npr_paint_surface(vec3 color, vec2 brush_uv, float seed, float gain, int palette, bool broad_strokes) {
	if (gain <= 0.0) {
		return color;
	}
	vec4 controls = office_npr_paint_controls(palette);
	vec3 base = office_npr_surface_base(color, palette, gain);
	float value = dot(base, OFFICE_PAINT_LUMA);
	float headroom = smoothstep(0.045, 0.29, value);
	float relief = controls.x * gain * headroom;
	float hue = controls.y * gain * mix(0.35, 1.0, headroom);
	float coverage = controls.z * gain;
	vec2 sheet = brush_uv * controls.w;
	if (palette == OFFICE_PAINT_PLASTER) {
		// Wall daubs vary over broad panels, avoiding machine-straight bands.
		sheet += vec2(sin(sheet.y * 4.7 + seed), sin(sheet.x * 3.8 - seed)) * vec2(0.082, 0.046);
	}
	vec2 bed_density = vec2(1.72, 4.40);
	float bed_relief = relief;
	float stroke_coverage = 0.53;
	// Shift a little relief into the broader layer on selected walls and desks.
	if (broad_strokes && (palette == OFFICE_PAINT_WOOD || palette == OFFICE_PAINT_PLASTER)) {
		bool wood = palette == OFFICE_PAINT_WOOD;
		bed_density = vec2(wood ? 1.50 : 1.40, 4.05);
		bed_relief *= wood ? 1.04 : 1.05;
		stroke_coverage = wood ? 0.46 : 0.44;
	}
	vec2 bed = office_npr_brush_mark(sheet, bed_density, seed);
	vec2 stroke = office_npr_brush_mark(sheet + vec2(0.183, -0.077), vec2(3.42, 10.40), seed + 9.3);
	vec3 painted = office_npr_apply_pigment(base, bed, palette, coverage, bed_relief, hue);
	return office_npr_apply_pigment(painted, stroke, palette, coverage * stroke_coverage, relief * 0.59, hue * 0.76);
}

vec3 office_npr_paint(vec3 color, vec2 brush_uv, float seed, float gain, int palette) {
	return office_npr_paint_surface(color, brush_uv, seed, gain, palette, false);
}

// Terrain authorizes the receiver and supplies cues from existing edge or door data.
vec3 office_npr_local_accent(vec3 color, float cool_mask, float warm_mask, float strength) {
	if (max(cool_mask, warm_mask) <= 0.0 || strength <= 0.0) {
		return color;
	}
	float warm = clamp(warm_mask, 0.0, 1.0);
	float cool = clamp(cool_mask, 0.0, 1.0) * (1.0 - warm);
	vec3 hue = vec3(-0.026, 0.000, 0.036) * cool + vec3(0.039, 0.014, -0.024) * warm;
	float value = dot(color, OFFICE_PAINT_LUMA);
	float value_shift = 0.012 * warm - 0.005 * cool;
	vec3 accent = hue + vec3(value_shift - dot(hue, OFFICE_PAINT_LUMA));
	float weight = clamp(strength, 0.0, 1.0) * smoothstep(0.045, 0.26, value);
	return clamp(color + accent * weight, vec3(0.0), vec3(1.0));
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
