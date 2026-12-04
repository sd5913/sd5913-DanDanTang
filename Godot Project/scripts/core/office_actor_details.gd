extends RefCounted
## Bake office props into the existing actor and tool meshes.

const INK := Color("#333444")
const PAPER := Color("#f5e8c8")
const PLAYER_TEAL := Color("#2f756d")
const LABEL_RED := Color("#b44e4a")
const SUPERVISOR_BLUE := Color("#465d88")
const PHONE_PLUM := Color("#694872")
const SAFETY_AMBER := Color("#efab50")
const DIRECTOR_WINE := Color("#713c48")
const AUDIT_INK := Color("#423450")
const AUDIT_LILAC := Color("#c6a2e1")


# The caller supplies its Art.Geometry to avoid a preload cycle with Art.
static func append_explorer(model: Variant) -> void:
	# A clipped exit slip sits on the backpack, in view from the field camera.
	model.block(Vector3(0.010, 0.404, 0.225), Vector3(0.160, 0.084, 0.070), INK, 0.12)
	model.block(Vector3(0.010, 0.419, 0.255), Vector3(0.116, 0.060, 0.020), PAPER)
	model.block(Vector3(0.010, 0.452, 0.238), Vector3(0.090, 0.013, 0.030), PLAYER_TEAL)
	model.block(Vector3(0.0, 0.708, 0.018), Vector3(0.153, 0.018, 0.072), PLAYER_TEAL)


static func append_enemy(model: Variant, role: String, width: float) -> void:
	# Models face -Z. The top and +Z pieces read from the steep field camera.
	match role:
		"soldier":
			# Office worker with a folded requisition over one shoulder.
			model.block(Vector3(0.145, 0.724, 0.192), Vector3(0.150, 0.096, 0.133), PAPER)
			model.block(Vector3(0.145, 0.777, 0.175), Vector3(0.102, 0.014, 0.080), LABEL_RED)
		"medium":
			# Team lead with a broad blue roster binder.
			model.block(Vector3(-0.319, 0.601, 0.151), Vector3(0.218, 0.275, 0.252), SUPERVISOR_BLUE, 0.10)
			model.block(Vector3(-0.319, 0.743, 0.155), Vector3(0.165, 0.018, 0.193), PAPER)
			model.block(Vector3(-0.319, 0.600, 0.274), Vector3(0.116, 0.075, 0.021), PAPER)
		"ranged":
			# Overtime enforcement carries a desk phone with a raised handset.
			model.block(Vector3(0.312, 0.626, 0.187), Vector3(0.215, 0.132, 0.267), PHONE_PLUM, 0.14)
			model.block(Vector3(0.312, 0.696, 0.187), Vector3(0.082, 0.045, 0.244), PAPER)
			for end_z: float in [0.089, 0.285]:
				model.block(Vector3(0.312, 0.705, end_z), Vector3(0.144, 0.061, 0.064), PAPER)
		"heavy":
			# The demolition crew has paired safety shoulder guards and a tool case.
			for side: float in [-1.0, 1.0]:
				var shoulder := side * width * 0.52
				model.block(Vector3(shoulder, 0.644, 0.054), Vector3(0.215, 0.152, 0.276), INK)
				model.block(Vector3(shoulder, 0.725, 0.060), Vector3(0.168, 0.027, 0.204), SAFETY_AMBER)
			model.block(Vector3(0.0, 0.550, 0.267), Vector3(0.274, 0.229, 0.182), INK)
		"sapper":
			# A compact hard hat and a service pouch identify the technician.
			model.block(Vector3(0.0, 0.955, -0.025), Vector3(0.518, 0.147, 0.510), SAFETY_AMBER, 0.20, 0.83)
			model.block(Vector3(0.0, 1.032, -0.018), Vector3(0.089, 0.012, 0.303), PAPER)
			model.block(Vector3(0.183, 0.610, 0.252), Vector3(0.159, 0.150, 0.105), INK)
		"boss":
			# A dark executive briefcase with an open brass handle.
			model.block(Vector3(-0.329, 0.525, 0.151), Vector3(0.218, 0.297, 0.186), DIRECTOR_WINE, 0.09)
			for handle_x: float in [-0.389, -0.269]:
				model.block(Vector3(handle_x, 0.690, 0.151), Vector3(0.035, 0.060, 0.045), SAFETY_AMBER)
			model.block(Vector3(-0.329, 0.727, 0.151), Vector3(0.157, 0.031, 0.045), SAFETY_AMBER)
			model.block(Vector3(-0.329, 0.580, 0.247), Vector3(0.144, 0.046, 0.018), PAPER)
		"demon":
			# The HQ auditor carries high violet ledgers with pale protruding tabs.
			for side: float in [-1.0, 1.0]:
				var ledger_x := side * width * 0.46
				model.block(Vector3(ledger_x, 0.790, 0.170), Vector3(0.194, 0.272, 0.214), AUDIT_INK)
				model.block(Vector3(ledger_x, 0.934, 0.168), Vector3(0.173, 0.028, 0.179), AUDIT_LILAC)
			model.block(Vector3(0.0, 0.688, 0.303), Vector3(0.182, 0.144, 0.130), AUDIT_LILAC)


static func append_weapon(model: Variant, id: String) -> void:
	match id:
		"weapon.pistol":
			# Compact label tool. Trim stays between the existing paper pods.
			model.block(Vector3(0.0, 0.043, -0.085), Vector3(0.093, 0.028, 0.075), LABEL_RED)
			model.block(Vector3(0.0, 0.059, -0.085), Vector3(0.060, 0.012, 0.059), PAPER)
			model.block(Vector3(0.047, 0.001, -0.085), Vector3(0.020, 0.046, 0.068), INK)
		"weapon.smg":
			# A longer, offset document feed leaves room beside the moving slide.
			model.block(Vector3(0.052, 0.009, -0.057), Vector3(0.077, 0.088, 0.172), PLAYER_TEAL, 0.10)
			model.block(Vector3(0.060, 0.056, -0.061), Vector3(0.053, 0.015, 0.122), INK)
			for feed_z: float in [-0.107, -0.020]:
				model.block(Vector3(0.060, 0.066, feed_z), Vector3(0.043, 0.011, 0.018), PAPER)


# Fictional office tool silhouettes. Each stays on the ordinary actor mount.
static func append_player_weapon(model: Variant, id: String, length: float) -> void:
	var steel := Color("#587778")
	var cream := Color("#e3dac2")
	model.block(Vector3(0.0, -0.071, -0.051), Vector3(0.062, 0.120, 0.062), INK, 0.12)
	match id:
		"weapon.shotgun":
			# Twin wide apertures with a squat orange stapler housing.
			model.block(Vector3(0, -0.004, -0.070), Vector3(0.138, 0.095, 0.179), Color("#b96a49"), 0.12)
			model.block(Vector3(0, 0.0, 0.050), Vector3(0.093, 0.074, 0.100), INK)
			model.block(Vector3(0, 0.036, -0.115), Vector3(0.104, 0.016, 0.105), cream)
			for x: float in [-0.033, 0.033]:
				model.tube(Vector3(x, 0, -0.100), Vector3(x, 0, -length + 0.006), 0.025, steel, 8)
				model.tube(Vector3(x, 0, -length + 0.021), Vector3(x, 0, -length), 0.033, INK, 8)
		"weapon.sniper_rifle":
			# Slim stock, one forward lens and a high violet finder.
			model.block(Vector3(0, 0.0, -0.041), Vector3(0.081, 0.062, 0.170), SUPERVISOR_BLUE, 0.10)
			model.block(Vector3(0, 0.003, 0.075), Vector3(0.073, 0.054, 0.108), INK)
			model.tube(Vector3(0, 0, -0.105), Vector3(0, 0, -length + 0.011), 0.023, steel, 8)
			model.tube(Vector3(0, 0, -length + 0.048), Vector3(0, 0, -length), 0.040, AUDIT_INK, 8)
			model.tube(Vector3(0, 0.068, -0.090), Vector3(0, 0.068, 0.012), 0.035, AUDIT_LILAC, 8)
			model.block(Vector3(0, 0.045, -0.028), Vector3(0.050, 0.036, 0.071), INK)
		"weapon.machine_gun":
			# Broad document roller, side cassette and ochre label strips.
			model.block(Vector3(0, 0.0, -0.061), Vector3(0.135, 0.105, 0.205), PLAYER_TEAL, 0.12)
			model.block(Vector3(0.045, -0.052, -0.044), Vector3(0.129, 0.082, 0.085), INK, 0.11)
			model.block(Vector3(0, 0.018, 0.066), Vector3(0.104, 0.102, 0.102), INK, 0.11)
			model.tube(Vector3(0, 0, -0.131), Vector3(0, 0, -length), 0.047, steel, 8)
			for offset: float in [-0.170, -0.192, -0.214]:
				model.block(Vector3(0, 0.044, offset), Vector3(0.109, 0.010, 0.011), SAFETY_AMBER)
