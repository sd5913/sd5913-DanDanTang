extends Node3D

const Art := preload("res://scripts/core/art.gd")
const VOICE_COUNT := 4
const PICKUP_WARM_COUNT := 12
const PICKUP_POOL_SIZE := 48
const SOUND_SPACING := {"hurt": 9, "pistol_shot": 1, "smg_shot": 1, "soil": 10, "soil_break": 10,
	"wall": 16, "breach": 10, "rock": 12, "ground": 12, "body_hit": 8, "kill": 15}
const SOUND_LEVEL := {"hurt": -11.0, "pistol_shot": -14.0, "smg_shot": -16.0, "soil": -20.0, "soil_break": -14.0,
	"wall": -17.0, "breach": -13.0, "rock": -20.0, "ground": -23.0, "body_hit": -20.0,
	"kill": -16.0, "pickup": -16.0, "build": -17.0}

var host: Node
var markers: Dictionary = {}
var marker_pool: Array[MeshInstance3D] = []
var marker_meshes: Dictionary = {}
var scout_badge_mesh: Mesh
var scout_badge_material: StandardMaterial3D
var sounds: Dictionary = {}
var voices: Array[AudioStreamPlayer] = []
var weapon_voice: AudioStreamPlayer
var sound_ready_at: Dictionary = {}
var next_voice := 0
var sfx_gain := 1.0
var marker_visibility := -1
var recoil_weapon := ""
var recoil_remaining := 0.0
var recoil_duration := 0.0


static func make_tone(hz: float, length: float, fall: float, grain: float) -> AudioStreamWAV:
	var rate := 22050
	var samples := int(rate * length)
	var bytes := PackedByteArray()
	bytes.resize(samples * 2)
	var signal_phase := 0.0
	var noise := 271
	var filtered_noise := 0.0
	for index in samples:
		var elapsed := float(index) / samples
		noise = (noise * 1664525 + 1013904223) & 0xffffffff
		filtered_noise = lerpf(filtered_noise, float(noise) / 2147483648.0 - 1.0, 0.58)
		signal_phase += TAU * hz * (1.0 - fall * elapsed) / rate
		var wave := (sin(signal_phase) * 0.82 + sin(signal_phase * 2.0) * 0.16) * (1.0 - grain)
		wave += filtered_noise * grain
		var envelope := minf(1.0, float(index) / 32.0) * pow(1.0 - elapsed, 3.0)
		bytes.encode_s16(index * 2, roundi(wave * envelope * 17000.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.data = bytes
	return stream


static func sound_bank() -> Dictionary:
	var confirm := make_tone(560.0, 0.077, -0.19, 0.14)
	return {
		"hurt": make_tone(178.0, 0.12, 0.47, 0.32),
		"pistol_shot": make_tone(188.0, 0.111, 0.73, 0.67),
		"smg_shot": make_tone(360.0, 0.066, 0.51, 0.82),
		"soil": make_tone(322.0, 0.091, 0.53, 0.74),
		"soil_break": make_tone(152.0, 0.21, 0.32, 0.83),
		"wall": make_tone(440.0, 0.097, 0.43, 0.31),
		"breach": make_tone(105.0, 0.20, 0.28, 0.83),
		"rock": make_tone(653.0, 0.084, 0.56, 0.44),
		"ground": make_tone(204.0, 0.065, 0.63, 0.88),
		"body_hit": make_tone(273.0, 0.070, 0.69, 0.55),
		"kill": make_tone(410.0, 0.115, 0.17, 0.42),
		"pickup": make_tone(710.0, 0.14, -0.46, 0.047),
		"build": make_tone(292.0, 0.135, -0.51, 0.25),
		"hover": make_tone(680.0, 0.048, 0.23, 0.30),
		"click": confirm,
		"confirm": confirm,
		"cancel": make_tone(440.0, 0.079, 0.44, 0.13),
		"invalid": make_tone(211.0, 0.093, 0.26, 0.20),
		"research": make_tone(486.0, 0.19, -0.87, 0.05),
	}


func setup(game: Node) -> void:
	host = game
	scout_badge_mesh = Art.scouting_badge(true)
	scout_badge_material = Art.scouting_badge_material(Color("#a7dfdf"))
	for cue in [["blueprint", "#89bcdb"], ["element", "#9dbf79"], ["module", "#ad9ac1"],
			["weapon_part", "#ddae65"], ["container", "#7cafae"], ["other", "#dcb883"]]:
		marker_meshes[cue[0]] = pickup_model(cue[0], Color(cue[1]))
	for index in PICKUP_WARM_COUNT:
		var marker := new_pickup(marker_meshes.other)
		marker.hide()
		marker_pool.append(marker)
	for index in VOICE_COUNT:
		var voice := AudioStreamPlayer.new()
		add_child(voice)
		voices.append(voice)
	weapon_voice = AudioStreamPlayer.new()
	add_child(weapon_voice)
	sounds = game.tones
	game.combat.visuals.sound_requested.connect(sound)
	game.combat.player_shot_resolved.connect(shot)
	apply_options()


func apply_options() -> void:
	sfx_gain = clampf(float(host.profile.get("options", {}).get("sfx_volume", 100.0)) * 0.01, 0.0, 1.0)
	if sfx_gain <= 0.0:
		for voice in voices:
			voice.stop()
		weapon_voice.stop()


func sound(id: String) -> bool:
	var tick := int(host.run.tick)
	if sfx_gain <= 0.0 or not sounds.has(id) or tick < int(sound_ready_at.get(id, -1)):
		return false
	sound_ready_at[id] = tick + int(SOUND_SPACING.get(id, 9))
	var voice := weapon_voice
	if id != "pistol_shot" and id != "smg_shot":
		voice = voices[next_voice]
		next_voice = (next_voice + 1) % VOICE_COUNT
	voice.stream = sounds[id]
	voice.volume_db = float(SOUND_LEVEL.get(id, -24.0)) + linear_to_db(sfx_gain)
	voice.play()
	return true


func _exit_tree() -> void:
	for voice in voices:
		if is_instance_valid(voice):
			voice.stop()
			voice.stream = null
	if is_instance_valid(weapon_voice):
		weapon_voice.stop()
		weapon_voice.stream = null


func hurt() -> void:
	sound("hurt")


func camera_offset() -> Vector3:
	return Vector3.ZERO


func shot(event: Dictionary) -> void:
	var id: String = event["weapon"]
	var smg := id == "weapon.smg"
	if not recoil_weapon.is_empty() and recoil_weapon != id:
		Art.recoil_weapon(host.actor, recoil_weapon, 0.0)
	recoil_weapon = id
	recoil_duration = 0.075 if smg else 0.120
	recoil_remaining = recoil_duration
	Art.pose_weapon(host.actor, event["direction"], event["travel"])
	Art.recoil_weapon(host.actor, id, 1.0)
	event["recoil_usec"] = Time.get_ticks_usec()
	event["audio_usec"] = Time.get_ticks_usec() if sound("smg_shot" if smg else "pistol_shot") else 0


func _process(delta: float) -> void:
	if not is_instance_valid(host) or host.phase != "FIELD":
		return
	if recoil_remaining > 0.0:
		recoil_remaining = maxf(0.0, recoil_remaining - delta)
		var return_fraction := recoil_remaining / recoil_duration
		Art.recoil_weapon(host.actor, recoil_weapon, return_fraction * return_fraction)
	if host.world.scouting_revision != marker_visibility:
		refresh_ground()


func pickup_model(kind: String, tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	match kind:
		"container":
			model.block(Vector3(0, 0.14, 0), Vector3(0.44, 0.26, 0.37), Art.INK, 0.17)
			model.block(Vector3(0, 0.27, 0), Vector3(0.46, 0.094, 0.38), tint, 0.18, 0.91)
			for side: float in [-1.0, 1.0]:
				model.block(Vector3(side * 0.11, 0.20, 0.197), Vector3(0.064, 0.105, 0.028), Art.CREAM)
		"blueprint":
			model.block(Vector3(0, 0.075, 0), Vector3(0.25, 0.14, 0.32), Art.INK, 0.12)
			model.block(Vector3(0, 0.153, 0), Vector3(0.215, 0.025, 0.28), tint, 0.13)
			model.block(Vector3(0, 0.169, -0.078), Vector3(0.12, 0.026, 0.06), Art.CREAM)
		"element":
			model.block(Vector3(0, 0.05, 0), Vector3(0.23, 0.10, 0.23), Art.INK, 0.17)
			model.tube(Vector3(0, 0.093, 0), Vector3(0, 0.262, 0), 0.107, tint, 5, 0.43)
			model.block(Vector3(0, 0.261, 0), Vector3(0.05, 0.028, 0.053), Art.CREAM)
		_:
			model.block(Vector3(0, 0.075, 0), Vector3(0.25, 0.15, 0.23), Art.INK, 0.16)
			model.block(Vector3(0, 0.143, 0), Vector3(0.23, 0.12, 0.21), tint, 0.18, 0.74)
			model.block(Vector3(0, 0.21, 0), Vector3(0.11, 0.025, 0.062), Art.CREAM, 0.16)
	return model.mesh()


func new_pickup(model: Mesh) -> MeshInstance3D:
	var marker := Art.mesh_model(self, model)
	marker.rotation.y = 0.42
	var badge := Art.mesh_model(marker, scout_badge_mesh)
	badge.name = "ScoutedPickup"
	badge.material_override = scout_badge_material
	badge.position.y = 0.43
	return marker


func refresh_ground() -> void:
	marker_visibility = host.world.scouting_revision
	var active: Dictionary = {}
	var camera: Camera3D = host.camera
	for item in host.run.items.values():
		if not item.location in ["ground", "container_ground"]:
			continue
		var at: Vector3 = host.point(item.position)
		if not host.world.is_position_visible(at):
			continue
		var id: String = item.id
		active[id] = true
		var kind: String = "container" if item.location == "container_ground" else str(item.kind)
		var model: Mesh = marker_meshes.get(kind, marker_meshes.other)
		var marker: MeshInstance3D = markers.get(id)
		if marker == null:
			if marker_pool.is_empty():
				marker = new_pickup(model)
			else:
				marker = marker_pool.pop_back()
				marker.show()
			markers[id] = marker
		if marker.mesh != model:
			marker.mesh = model
		if marker.position != at:
			marker.position = at
		if is_instance_valid(camera):
			var badge := marker.get_node("ScoutedPickup") as MeshInstance3D
			badge.global_basis = camera.global_transform.basis
	for id: String in markers.keys():
		if active.has(id):
			continue
		var marker: MeshInstance3D = markers[id]
		markers.erase(id)
		marker.hide()
		if marker_pool.size() < PICKUP_POOL_SIZE:
			marker_pool.append(marker)
		else:
			marker.queue_free()
