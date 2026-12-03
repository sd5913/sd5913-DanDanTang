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
