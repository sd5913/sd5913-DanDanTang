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

// Compress light incidence into broad ink, midtone and paper planes. The real
// Godot shadow and distance attenuation remains authoritative at both extremes.
float office_npr_direct_band(float cosine, float attenuation, float strength) {
	float facing = clamp(cosine, 0.0, 1.0);
	float bands = 0.20 * smoothstep(0.105, 0.162, facing)
		+ 0.32 * smoothstep(0.355, 0.420, facing)
		+ 0.40 * smoothstep(0.695, 0.765, facing);
	float shadow = clamp(attenuation, 0.0, 1.0);
	float hard_shadow = smoothstep(0.27, 0.73, shadow);
	return mix(facing, bands, strength) * mix(shadow, hard_shadow, strength * 0.56);
}

// Environmental paint is quieter than the high-chroma markings on actors and devices.
vec3 office_npr_albedo(vec3 albedo, float strength) {
	float luma = dot(albedo, vec3(0.2126, 0.7152, 0.0722));
	float chroma = max(max(albedo.r, albedo.g), albedo.b) - min(min(albedo.r, albedo.g), albedo.b);
	float muted = mix(0.27, 0.09, smoothstep(0.12, 0.53, chroma));
	return mix(albedo, vec3(luma), muted * strength);
}

// Stay inside the visible body surface. There is no outline silhouette outside
// the mesh and no screen-space lookup capable of drawing through obstacles.
float office_npr_body_ink(float view_facing, float strength) {
	return 1.0 - 0.29 * strength * (1.0 - smoothstep(0.14, 0.41, view_facing));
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
