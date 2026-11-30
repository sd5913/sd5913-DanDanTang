extends RefCounted

static func material(color: Color, emissive := false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.86
	if emissive:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = 0.5
	return mat

static func box(parent: Node3D, dimensions: Vector3, offset: Vector3, mat: Material) -> MeshInstance3D:
	var surface := BoxMesh.new()
	surface.size = dimensions
	var instance := MeshInstance3D.new()
	instance.mesh = surface
	instance.material_override = mat
	parent.add_child(instance)
	instance.position = offset
	return instance

static func explorer() -> Node3D:
	var actor := Node3D.new()
	var suit := material(Color("#3f7980"))
	var dark := material(Color("#26383e"))
	var helmet := material(Color("#edb55b"))
	var light := material(Color("#c7fff3"),true)
	box(actor,Vector3(0.28,0.34,0.19),Vector3(0,0.32,0),suit)
	box(actor,Vector3(0.25,0.20,0.23),Vector3(0,0.58,0),helmet)
	box(actor,Vector3(0.20,0.065,0.04),Vector3(0,0.57,-0.12),light)
	box(actor,Vector3(0.19,0.24,0.14),Vector3(0,0.32,0.13),dark)
	for side in [-1,1]:
		box(actor,Vector3(0.085,0.17,0.13),Vector3(side*0.08,0.085,0),dark)
		box(actor,Vector3(0.08,0.17,0.11),Vector3(side*0.18,0.31,-0.02),suit)
	box(actor,Vector3(0.065,0.085,0.25),Vector3(0.17,0.30,-0.17),helmet)
	return actor

static func marker(tint:Color, diameter:float) -> MeshInstance3D:
	var ring := TorusMesh.new()
	ring.inner_radius = diameter * 0.45
	ring.outer_radius = diameter * 0.5
	ring.rings = 28
	ring.ring_segments = 4
	var mesh := MeshInstance3D.new()
	mesh.mesh = ring
	mesh.material_override = material(tint,true)
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mesh
