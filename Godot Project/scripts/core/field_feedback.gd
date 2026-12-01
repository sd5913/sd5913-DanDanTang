extends Node3D

const Art := preload("res://scripts/core/art.gd")
const VOICE_COUNT := 4
const PICKUP_WARM_COUNT := 12
const PICKUP_POOL_SIZE := 48
const SOUND_SPACING := {"hurt": 9, "shot": 5, "soil": 10, "soil_break": 10, "wall": 16, "breach": 10, "kill": 15}
const SOUND_LEVEL := {"hurt": -11.0, "shot": -16.0, "soil": -20.0, "soil_break": -14.0,
	"wall": -17.0, "breach": -13.0, "kill": -16.0, "pickup": -16.0, "build": -17.0}

var host: Node
var markers: Dictionary = {}
var marker_pool: Array[MeshInstance3D] = []
var marker_meshes: Dictionary = {}
var sounds: Dictionary = {}
var voices: Array[AudioStreamPlayer] = []
var sound_ready_at: Dictionary = {}
var next_voice := 0
var sfx_gain := 1.0
var marker_visibility := -1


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
		"shot": make_tone(240.0, 0.078, 0.76, 0.74),
		"soil": make_tone(322.0, 0.091, 0.53, 0.74),
		"soil_break": make_tone(152.0, 0.21, 0.32, 0.83),
		"wall": make_tone(440.0, 0.097, 0.43, 0.31),
		"breach": make_tone(105.0, 0.20, 0.28, 0.83),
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
	sounds = game.tones
	game.combat.visuals.sound_requested.connect(sound)
	apply_options()


func apply_options() -> void:
	sfx_gain = clampf(float(host.profile.get("options", {}).get("sfx_volume", 100.0)) * 0.01, 0.0, 1.0)
	if sfx_gain <= 0.0:
		for voice in voices:
			voice.stop()


func sound(id: String) -> void:
	var tick := int(host.run.tick)
	if sfx_gain <= 0.0 or not sounds.has(id) or tick < int(sound_ready_at.get(id, -1)):
		return
	sound_ready_at[id] = tick + int(SOUND_SPACING.get(id, 9))
	var voice := voices[next_voice]
	next_voice = (next_voice + 1) % VOICE_COUNT
	voice.stream = sounds[id]
	voice.volume_db = float(SOUND_LEVEL.get(id, -24.0)) + linear_to_db(sfx_gain)
	voice.play()


func _exit_tree() -> void:
	for voice in voices:
		if is_instance_valid(voice):
			voice.stop()
			voice.stream = null


func hurt() -> void:
	sound("hurt")


func camera_offset() -> Vector3:
	return Vector3.ZERO


func shot(origin: Vector3, end: Vector3) -> void:
	Art.pitch_weapon(host.actor, end - origin)
	sound("shot")


func _process(_delta: float) -> void:
	if not is_instance_valid(host) or host.phase != "FIELD" or host.world.visibility_revision == marker_visibility:
		return
	marker_visibility = host.world.visibility_revision
	for marker: MeshInstance3D in markers.values():
		marker.visible = host.world.is_cell_visible(host.world.cell_at(marker.position))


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
	return marker


func refresh_ground() -> void:
	var position: Vector3 = host.point(host.run.player)
	var active: Dictionary = {}
	for item in host.run.items.values():
		if not item.location in ["ground", "container_ground"]:
			continue
		var at: Vector3 = host.point(item.position)
		if at.distance_squared_to(position) > 160.0 or not host.world.is_cell_visible(host.world.cell_at(at)):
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
