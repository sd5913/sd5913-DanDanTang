extends Node3D

const Art := preload("res://scripts/core/art.gd")
const Phone := preload("res://scripts/ui/office_phone_catalog.gd")
const VOICE_COUNT := 4
const FIRST_AMBIENT_VOICE := 1
const Content := preload("res://scripts/progression/progression_content.gd")
const OfficeSkin := preload("res://scripts/combat/office_structure_skin.gd")

const WEAPON_SHOTS := {
	"weapon.pistol": "pistol_shot",
	"weapon.smg": "smg_shot",
	"weapon.shotgun": "shotgun_shot",
	"weapon.sniper_rifle": "sniper_rifle_shot",
	"weapon.machine_gun": "machine_gun_shot",
}
const DEVICE_PULSE_DURATIONS := {
	"weapon.smg": 0.075,
	"weapon.shotgun": 0.155,
	"weapon.sniper_rifle": 0.180,
	"weapon.machine_gun": 0.085,
}
const SOUND_MIX_RATE := 22050
const PICKUP_WARM_COUNT := 12
const PICKUP_POOL_SIZE := 48
const SOUND_SPACING := {"hurt": 9, "pistol_shot": 1, "smg_shot": 1, "soil": 10, "soil_break": 10,
	"wall": 16, "breach": 10, "rock": 12, "ground": 12, "body_hit": 8, "kill": 15,
	"shotgun_shot": 1, "sniper_rifle_shot": 1, "machine_gun_shot": 1}
const SOUND_LEVEL := {"hurt": -11.0, "pistol_shot": -14.0, "smg_shot": -16.0, "soil": -20.0, "soil_break": -14.0,
	"wall": -17.0, "breach": -13.0, "rock": -20.0, "ground": -23.0, "body_hit": -20.0,
	"kill": -16.0, "pickup": -16.0, "build": -17.0,
	"shotgun_shot": -13.0, "sniper_rifle_shot": -14.0, "machine_gun_shot": -17.0}
const IMPACT_LEVEL := {"soil": -14.0, "soil_break": -10.0, "rock": -15.0, "wall": -15.0,
	"camp": -14.0, "body_hit": -14.0, "kill": -10.0, "ground": -23.0}
const SMG_IMPACT_SPACING := 18
const SMG_IMPACT_ATTENUATION := 6.0
const SMG_BODY_HIT_ATTENUATION := 2.0

var host: Node
var markers: Dictionary = {}
var marker_pool: Array[MeshInstance3D] = []
var marker_meshes: Dictionary = {}
var mini_office_props: Dictionary = {}
var pickup_halo: Mesh
var pickup_halo_material: StandardMaterial3D
var pickup_time := 0.0
var pickup_accumulator := 0.0
var scout_badge_mesh: Mesh
var scout_badge_material: StandardMaterial3D
var sounds: Dictionary = {}
const OfficeAmbience := preload("res://scripts/world/office_ambience.gd")

var _office_ambience: OfficeAmbience
var voices: Array[AudioStreamPlayer] = []
var weapon_voice: AudioStreamPlayer
var sound_ready_at: Dictionary = {}
var next_voice := FIRST_AMBIENT_VOICE
var smg_impact_ready_at := 0
var priority_impact_playing := false
var sfx_gain := 1.0
var marker_visibility := -1
var pulsing_device := ""
var pulse_remaining := 0.0
var pulse_duration := 0.0


static func make_tone(hz: float, length: float, fall: float, grain: float, noise_seed := 271) -> AudioStreamWAV:
	var samples := int(SOUND_MIX_RATE * length)
	var bytes := PackedByteArray()
	bytes.resize(samples * 2)
	var signal_phase := 0.0
	var noise := noise_seed
	var filtered_noise := 0.0
	for index in samples:
		var elapsed := float(index) / samples
		noise = (noise * 1664525 + 1013904223) & 0xffffffff
		filtered_noise = lerpf(filtered_noise, float(noise) / 2147483648.0 - 1.0, 0.58)
		signal_phase += TAU * hz * (1.0 - fall * elapsed) / SOUND_MIX_RATE
		var wave := (sin(signal_phase) * 0.82 + sin(signal_phase * 2.0) * 0.16) * (1.0 - grain)
		wave += filtered_noise * grain
		var envelope := minf(1.0, float(index) / 32.0) * pow(1.0 - elapsed, 3.0)
		bytes.encode_s16(index * 2, roundi(wave * envelope * 17000.0))
	return pcm_stream(bytes)


static func pcm_stream(bytes: PackedByteArray) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SOUND_MIX_RATE
	stream.data = bytes
	return stream


static func mix_impact(layers: Array) -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	# Layers specify a source, an onset in seconds, and a linear gain.
	for layer: Array in layers:
		var source: AudioStreamWAV = layer[0]
		var offset := roundi(float(layer[1]) * SOUND_MIX_RATE)
		var gain: float = layer[2]
		var data := source.data
		var count := data.size() >> 1
		if samples.size() < offset + count:
			samples.resize(offset + count)
		for index in count:
			samples[offset + index] += data.decode_s16(index * 2) * gain
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for index in samples.size():
		bytes.encode_s16(index * 2, clampi(roundi(samples[index]), -32768, 32767))
	return pcm_stream(bytes)


static func make_syllable(pitch: float, duration: float, bend: float) -> AudioStreamWAV:
	var count := roundi(SOUND_MIX_RATE * duration)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var phase := 0.0
	for index in count:
		var progress := float(index) / count
		phase += TAU * pitch * (1.0 + bend * progress) / SOUND_MIX_RATE
		var vowel := sin(phase) * 0.61 + sin(phase * 2.0) * 0.24 + sin(phase * 4.0) * 0.10
		var elapsed := float(index) / SOUND_MIX_RATE
		var onset := smoothstep(0.0, 0.004, elapsed)
		var envelope := onset * (1.0 - smoothstep(0.47, 1.0, progress))
		bytes.encode_s16(index * 2, roundi(23000.0 * vowel * envelope))
	return pcm_stream(bytes)


static func shape_chatter(clip: AudioStreamWAV) -> void:
	var bytes := clip.data
	for index in bytes.size() >> 1:
		var elapsed := float(index) / SOUND_MIX_RATE
		# Keep the distinct onset and tail, leaving the middle for coincident contact sounds.
		var contact_window := smoothstep(0.006, 0.012, elapsed) * (1.0 - smoothstep(0.050, 0.082, elapsed))
		var sample := float(bytes.decode_s16(index * 2))
		bytes.encode_s16(index * 2, roundi(sample * lerpf(1.0, 0.15, contact_window)))
	clip.data = bytes


static func sound_bank() -> Dictionary:
	var confirm := make_tone(560.0, 0.077, -0.19, 0.14)
	var dirt := make_tone(145.0, 0.084, 0.52, 0.49)
	var grit := make_tone(580.0, 0.045, 0.71, 0.94, 731)
	var crack := make_tone(880.0, 0.026, 0.58, 0.73, 197)
	var rubble := make_tone(112.0, 0.149, 0.44, 0.82, 431)
	var chip := make_tone(1270.0, 0.039, 0.66, 0.88, 613)
	var rock_ring := make_tone(1715.0, 0.058, 0.36, 0.28, 809)
	var wall_ring := make_tone(925.0, 0.069, 0.44, 0.32, 503)
	var camp_ring := make_tone(555.0, 0.104, 0.26, 0.26, 1229)
	var body := make_tone(205.0, 0.089, 0.39, 0.36, 887)
	var body_snap := make_tone(1130.0, 0.023, 0.39, 0.84, 953)
	var body_weight := make_tone(182.0, 0.035, 0.39, 0.32, 787)
	var body_thump := make_tone(470.0, 0.060, 0.46, 0.51, 853)
	var kill_first := make_tone(495.0, 0.071, -0.10, 0.10, 769)
	var kill_second := make_tone(660.0, 0.103, -0.05, 0.11, 641)
	var bank := {
		"hurt": make_tone(178.0, 0.12, 0.47, 0.32),
		"pistol_shot": make_syllable(214.0, 0.105, 0.24),
		"smg_shot": make_syllable(352.0, 0.062, -0.20),
		"shotgun_shot": mix_impact([[make_syllable(163.0, 0.149, -0.25), 0.0, 0.96],
			[make_syllable(294.0, 0.105, 0.21), 0.022, 0.55]]),
		"sniper_rifle_shot": mix_impact([[make_syllable(542.0, 0.048, -0.10), 0.0, 0.68],
			[make_syllable(206.0, 0.161, -0.21), 0.027, 0.89]]),
		"machine_gun_shot": mix_impact([[make_syllable(286.0, 0.045, -0.13), 0.0, 0.89],
			[make_syllable(192.0, 0.036, -0.16), 0.026, 0.55]]),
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
		"impact.soil": mix_impact([[dirt, 0.0, 1.0], [grit, 0.009, 0.95], [grit, 0.027, 0.37]]),
		"impact.soil_break": mix_impact([[crack, 0.0, 0.94], [rubble, 0.013, 1.23], [grit, 0.030, 0.79],
			[chip, 0.064, 0.60], [grit, 0.098, 0.43]]),
		"impact.rock": mix_impact([[chip, 0.0, 1.0], [rock_ring, 0.006, 0.85], [chip, 0.023, 0.45]]),
		"impact.wall": mix_impact([[crack, 0.0, 0.78], [wall_ring, 0.008, 0.90], [chip, 0.026, 0.38]]),
		"impact.camp": mix_impact([[crack, 0.0, 0.78], [camp_ring, 0.007, 0.91], [wall_ring, 0.023, 0.40]]),
		"impact.body_hit": mix_impact([[body_snap, 0.011, 1.23], [body_weight, 0.013, 0.39],
			[body_thump, 0.018, 1.49]]),
		"impact.kill": mix_impact([[body, 0.0, 0.79], [kill_first, 0.013, 0.85], [kill_second, 0.062, 0.78]]),
	}
	for id: String in WEAPON_SHOTS.values():
		shape_chatter(bank[id])
	return bank


func setup(game: Node) -> void:
	host = game
	scout_badge_mesh = Art.scouting_badge(true)
	scout_badge_material = Art.scouting_badge_material(Color("#a7dfdf"))
	for cue in [["blueprint", "#89bcdb"], ["element", "#9dbf79"], ["module", "#ad9ac1"],
			["weapon_part", "#ddae65"], ["container", "#7cafae"], ["ammo", "#e7bf78"],
			["repair", "#96c6b1"], ["other", "#dcb883"]]:
		marker_meshes[cue[0]] = pickup_model(cue[0], Color(cue[1]))
	var halo := TorusMesh.new()
	halo.inner_radius = 0.215
	halo.outer_radius = 0.25
	halo.rings = 20
	halo.ring_segments = 4
	pickup_halo = halo
	pickup_halo_material = Art.scouting_badge_material(Color("#acd8cb"))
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
	if ProjectSettings.get_setting("estd/presentation/office", false) and DisplayServer.get_name() != "headless":
		_office_ambience = OfficeAmbience.new()
		_office_ambience.name = "OfficeVentilation"
		add_child(_office_ambience)
	apply_options()


func apply_options() -> void:
	var options: Dictionary = host.profile.get("options", {})
	sfx_gain = clampf(float(options.get("sfx_volume", 100.0)) * 0.01, 0.0, 1.0)
	if float(options.get("master_volume", 100.0)) <= 0.0:
		sfx_gain = 0.0
	if _office_ambience != null:
		_office_ambience.set_sfx_gain(sfx_gain)
	if sfx_gain <= 0.0:
		for voice in voices:
			voice.stop()
		weapon_voice.stop()


func sound(id: String) -> bool:
	return play_sound(id, int(host.run.tick))


func play_sound(id: String, tick: int) -> bool:
	if sfx_gain <= 0.0 or not sounds.has(id) or tick < int(sound_ready_at.get(id, -1)):
		return false
	sound_ready_at[id] = tick + int(SOUND_SPACING.get(id, 9))
	var voice := weapon_voice
	if not id.ends_with("_shot"):
		voice = voices[next_voice]
		next_voice = FIRST_AMBIENT_VOICE if next_voice + 1 == VOICE_COUNT else next_voice + 1
	play_voice(voice, sounds[id], float(SOUND_LEVEL.get(id, -24.0)))
	return true


func play_impact(cue: String, smg: bool, tick: int) -> String:
	if sfx_gain <= 0.0 or not IMPACT_LEVEL.has(cue):
		return ""
	var voice := voices[0]
	var priority := cue == "soil_break" or cue == "kill"
	if not priority and ((priority_impact_playing and voice.playing) or (smg and tick < smg_impact_ready_at)):
		return ""
	var level: float = IMPACT_LEVEL[cue]
	if smg:
		smg_impact_ready_at = tick + SMG_IMPACT_SPACING
		if not priority:
			level -= SMG_BODY_HIT_ATTENUATION if cue == "body_hit" else SMG_IMPACT_ATTENUATION
	var sound_id := "ground" if cue == "ground" else "impact." + cue
	play_voice(voice, sounds[sound_id], level)
	priority_impact_playing = priority
	return cue


func play_voice(voice: AudioStreamPlayer, stream: AudioStream, level: float) -> void:
	voice.stream = stream
	voice.volume_db = level + linear_to_db(sfx_gain)
	voice.play()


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
	var rapid := id == "weapon.smg" or id == "weapon.machine_gun"
	var tick: int = event["tick"]
	if not pulsing_device.is_empty() and pulsing_device != id:
		Art.pulse_device(host.actor, pulsing_device, 0.0)
	pulsing_device = id
	pulse_duration = float(DEVICE_PULSE_DURATIONS.get(id, 0.120))
	pulse_remaining = pulse_duration
	Art.pulse_device(host.actor, id, 1.0)
	event["device_pulse_usec"] = Time.get_ticks_usec()
	event["recoil_usec"] = event["device_pulse_usec"] # Existing feedback latency observers.
	var sound_id: String = WEAPON_SHOTS.get(id, "pistol_shot")
	event["audio_usec"] = Time.get_ticks_usec() if play_sound(sound_id, tick) else 0
	var impact_cue := String(event.get("feedback_cue", event.get("impact_cue", "")))
	event["impact_audio_cue"] = play_impact(impact_cue, rapid, tick)


func _process(delta: float) -> void:
	if not is_instance_valid(host) or host.phase != "FIELD":
		return
	if pulse_remaining > 0.0:
		pulse_remaining = maxf(0.0, pulse_remaining - delta)
		var return_fraction := pulse_remaining / pulse_duration
		Art.pulse_device(host.actor, pulsing_device, return_fraction * return_fraction)
	if host.world.scouting_revision != marker_visibility:
		refresh_ground()
	if markers.is_empty():
		return
	pickup_accumulator += minf(delta, 0.05)
	if pickup_accumulator >= 1.0 / 24.0:
		pickup_time += pickup_accumulator
		pickup_accumulator = 0.0
		for marker: MeshInstance3D in markers.values():
			animate_pickup(marker)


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
		"ammo":
			for slot: float in [-0.095, 0.0, 0.095]:
				model.tube(Vector3(slot, 0.035, 0.0), Vector3(slot, 0.167, 0.0), 0.032, tint, 7)
		"repair":
			model.block(Vector3(0, 0.085, 0), Vector3(0.27, 0.14, 0.25), Art.INK, 0.16)
			model.block(Vector3(0, 0.16, 0), Vector3(0.19, 0.018, 0.040), tint)
			model.block(Vector3(0, 0.16, 0), Vector3(0.044, 0.018, 0.19), tint)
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
	var marker := MeshInstance3D.new()
	add_child(marker)
	var pivot := Node3D.new()
	pivot.name = "FloatPivot"
	marker.add_child(pivot)
	var prop := Art.mesh_model(pivot, model)
	prop.name = "VisualItem"
	Art.OfficeOutline.draw_on(prop, &"pickup")
	prop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var halo := Art.mesh_model(marker, pickup_halo)
	halo.name = "GroundHalo"
	halo.material_override = pickup_halo_material
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	halo.position.y = 0.023
	var badge := Art.mesh_model(marker, scout_badge_mesh)
	badge.name = "ScoutedPickup"
	badge.material_override = scout_badge_material
	badge.position.y = 0.63
	return marker


func animate_pickup(marker: MeshInstance3D) -> void:
	var pivot := marker.get_node(^"FloatPivot") as Node3D
	var phase: float = marker.get_meta(&"pickup_phase", 0.0)
	pivot.position.y = 0.23 + sin(pickup_time * 2.65 + phase) * 0.055
	pivot.rotation.y = fposmod(pickup_time * 0.83 + phase, TAU)


func pickup_prop(item: Dictionary) -> Dictionary:
	var kind := String(item.kind)
	var key := kind
	var asset: PackedScene
	var path := NodePath("Mesh")
	match kind:
		"tower":
			key = String(item.get("state", {}).get("form", "form.basic"))
			asset = OfficeSkin.TOWER_SCENES.get(key)
		"base":
			asset = OfficeSkin.BASE_SEATS[0]
		"wall":
			if item.get("state", {}).has("door_axis"):
				key = "directional_wall"
				asset = OfficeSkin.DOOR
				path = ^"Door"
			else:
				asset = OfficeSkin.WALL_DESK
	if asset == null:
		return {}
	if not mini_office_props.has(key):
		mini_office_props[key] = OfficeSkin.mini_prop(asset, 0.29, path)
	return mini_office_props[key]


func refresh_ground() -> void:
	marker_visibility = host.world.scouting_revision
	var active: Dictionary = {}
	var camera: Camera3D = host.camera
	for item in host.run.items.values():
		if not Content.item_available(item) or not item.location in ["ground", "container_ground"]:
			continue
		var at: Vector3 = host.point(item.position)
		if not host.world.is_position_visible(at):
			continue
		var id: String = item.id
		active[id] = true
		var kind: String = "container" if item.location == "container_ground" else str(item.kind)
		if item.content_id == "item.repair":
			kind = "repair"
		elif item.content_id == "item.smg_ammo":
			kind = "ammo"
		var original := pickup_prop(item)
		var model: Mesh = original.get("mesh", marker_meshes.get(kind, marker_meshes.other))
		var marker: MeshInstance3D = markers.get(id)
		if marker == null:
			if marker_pool.is_empty():
				marker = new_pickup(model)
			else:
				marker = marker_pool.pop_back()
				marker.show()
			marker.set_meta(&"pickup_phase", float(posmod(id.hash(), 628)) * 0.01)
			markers[id] = marker
			animate_pickup(marker)
		var pivot := marker.get_node(^"FloatPivot") as Node3D
		var prop := pivot.get_node(^"VisualItem") as MeshInstance3D
		var content_id := String(item.content_id)
		var device_pickup := kind == "weapon" and Phone.has(content_id)
		var device := pivot.get_node_or_null(^"CommunicationsDevice") as Node3D
		if device_pickup and (device == null or device.get_meta(&"content_id") != content_id):
			if device != null:
				pivot.remove_child(device)
				device.queue_free()
			device = Art.attach_device(pivot, content_id, 0.31)
			device.name = "CommunicationsDevice"
			device.set_meta(&"content_id", content_id)
		if device != null:
			device.visible = device_pickup
		prop.visible = not device_pickup
		if prop.mesh != model:
			prop.mesh = model
		prop.transform = original.get("transform", Transform3D.IDENTITY)
		prop.material_override = original.get("material", Art.baked_material if original.is_empty() else null)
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
