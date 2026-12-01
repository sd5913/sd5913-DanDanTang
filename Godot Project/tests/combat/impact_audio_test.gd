extends SceneTree

const FieldFeedback := preload("res://scripts/core/field_feedback.gd")
const CombatRules := preload("res://scripts/combat/combat_rules.gd")


class VisualsStub extends RefCounted:
	signal sound_requested(id: String)


class CombatStub extends RefCounted:
	signal player_shot_resolved(shot: Dictionary)
	var visuals := VisualsStub.new()


class FieldStub extends Node:
	var profile := {"options": {"master_volume": 100.0, "sfx_volume": 100.0}}
	var run := {"tick": 1000}
	var tones := FieldFeedback.sound_bank()
	var combat := CombatStub.new()
	var actor := FieldFeedback.Art.explorer()
	var phase := "SHELTER"


var checks := 0
var failures := 0
var field: FieldStub
var feedback: FieldFeedback
var impact: AudioStreamPlayer


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	field = FieldStub.new()
	root.add_child(field)
	field.add_child(field.actor)
	feedback = FieldFeedback.new()
	field.add_child(feedback)
	feedback.setup(field)
	impact = feedback.voices[0]
	check_samples()
	check_mixing()
	await check_priority_and_rate()
	check_options()
	check_body_hit_mix()
	field.free()
	# Let the audio thread retire its last block after the players leave the tree.
	await create_timer(0.2).timeout
	print("IMPACT_AUDIO checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL ", label)


func fire(weapon: String, cue: String, tick: int) -> Dictionary:
	var shot := {"weapon": "weapon." + weapon, "tick": tick, "direction": Vector3.FORWARD,
		"travel": 0.25, "impact_cue": cue}
	field.combat.player_shot_resolved.emit(shot)
	return shot


func ambient_streams() -> Array[AudioStream]:
	var streams: Array[AudioStream] = []
	for index in range(FieldFeedback.FIRST_AMBIENT_VOICE, feedback.voices.size()):
		streams.append(feedback.voices[index].stream)
	return streams


func check_samples() -> void:
	var samples: Array[PackedByteArray] = []
	for cue: String in ["soil", "soil_break", "rock", "wall", "camp", "body_hit", "kill"]:
		var clip: AudioStreamWAV = field.tones["impact." + cue]
		check(clip.get_length() > 0.04 and not samples.has(clip.data), cue + " uses distinct precomputed audio")
		samples.append(clip.data)


func check_mixing() -> void:
	check(feedback.voices.size() == 4 and not feedback.voices.has(feedback.weapon_voice), "gun has its own voice")
	var miss := fire("pistol", "", 10)
	check(miss.audio_usec >= miss.recoil_usec and miss.impact_audio_cue == "" and impact.stream == null,
		"a miss publishes a gun timestamp without starting impact audio")
	var ground := fire("pistol", "ground", 20)
	check(ground.impact_audio_cue == "ground" and impact.stream == field.tones.ground
		and impact.volume_db < FieldFeedback.IMPACT_LEVEL.soil, "physical ground contact keeps its soft original cue")
	var soil := fire("pistol", "soil", 29)
	check(soil.audio_usec >= soil.recoil_usec and feedback.weapon_voice.stream == field.tones.pistol_shot,
		"gun uses the shot tick when the host tick is unchanged")
	check(soil.impact_audio_cue == "soil" and impact.stream == field.tones["impact.soil"] and impact.playing,
		"the reserved voice plays the direct impact")
	check(ambient_streams().all(func(stream: AudioStream) -> bool: return stream == null),
		"the same shot starts no duplicate impact on an ambient voice")
	check(is_equal_approx(impact.volume_db, FieldFeedback.IMPACT_LEVEL.soil)
		and is_equal_approx(feedback.weapon_voice.volume_db, FieldFeedback.SOUND_LEVEL.pistol_shot),
		"pistol and impact keep independent levels")
	for cue: String in ["hurt", "wall", "kill", "build"]:
		field.combat.visuals.sound_requested.emit(cue)
	check(impact.stream == field.tones["impact.soil"] and ambient_streams() == [field.tones.build,
		field.tones.wall, field.tones.kill], "ambient rotation leaves the direct impact voice alone")


func check_priority_and_rate() -> void:
	var ambient_before := ambient_streams()
	check(fire("pistol", "soil_break", 48).impact_audio_cue == "soil_break" and impact.playing
		and impact.stream == field.tones["impact.soil_break"] and ambient_streams() == ambient_before,
		"soil break replaces an ordinary impact without a second voice")
	check(fire("pistol", "rock", 67).impact_audio_cue == "" and impact.stream == field.tones["impact.soil_break"],
		"an ordinary pistol impact leaves the break tail playing")
	check(fire("smg", "kill", 76).impact_audio_cue == "kill" and impact.stream == field.tones["impact.kill"]
		and ambient_streams() == ambient_before, "kill can replace a lower-priority cue on the same voice")
	check(fire("smg", "body_hit", 94).impact_audio_cue == "" and impact.stream == field.tones["impact.kill"],
		"an SMG body hit leaves the kill tail playing after its cadence gate opens")
	var deadline := Time.get_ticks_msec() + 500
	while impact.playing and Time.get_ticks_msec() < deadline:
		await process_frame
	check(not impact.playing, "priority audio releases the reserved voice after its tail")
	check(fire("smg", "soil", 103).impact_audio_cue == "soil"
		and is_equal_approx(impact.volume_db, FieldFeedback.IMPACT_LEVEL.soil - FieldFeedback.SMG_IMPACT_ATTENUATION),
		"ordinary SMG impacts are quieter than pistol impacts")
	var suppressed := fire("smg", "wall", 112)
	check(suppressed.impact_audio_cue == "" and suppressed.audio_usec >= suppressed.recoil_usec
		and feedback.weapon_voice.stream == field.tones.smg_shot, "SMG limits ordinary impacts across materials and keeps each gunshot")
	check(fire("smg", "wall", 121).impact_audio_cue == "wall" and impact.stream == field.tones["impact.wall"],
		"ordinary SMG impacts resume at the cadence boundary")
	check(fire("smg", "kill", 130).impact_audio_cue == "kill"
		and is_equal_approx(impact.volume_db, FieldFeedback.IMPACT_LEVEL.kill),
		"SMG kill bypasses the ordinary impact limit at full cue level")


func check_options() -> void:
	field.profile.options.sfx_volume = 0.0
	feedback.apply_options()
	var muted := fire("pistol", "soil_break", 149)
	check(muted.audio_usec == 0 and muted.impact_audio_cue == "" and not impact.playing
		and not feedback.weapon_voice.playing, "zero effects volume stops active audio and suppresses new audio")
	field.profile.options.sfx_volume = 50.0
	feedback.apply_options()
	var audible := fire("pistol", "body_hit", 168)
	check(audible.impact_audio_cue == "body_hit" and is_equal_approx(impact.volume_db,
		FieldFeedback.IMPACT_LEVEL.body_hit + linear_to_db(0.5)) and is_equal_approx(feedback.weapon_voice.volume_db,
		FieldFeedback.SOUND_LEVEL.pistol_shot + linear_to_db(0.5)), "effects volume scales both voices")
	field.profile.options.master_volume = 0.0
	feedback.apply_options()
	var master_muted := fire("pistol", "kill", 187)
	check(master_muted.audio_usec == 0 and master_muted.impact_audio_cue == "" and not impact.playing,
		"zero master volume also suppresses direct feedback")


func check_body_hit_mix() -> void:
	field.profile.options.master_volume = 100.0
	field.profile.options.sfx_volume = 100.0
	feedback.apply_options()
	var body: AudioStreamWAV = field.tones["impact.body_hit"]
	var smg_shot_ticks: int = CombatRules.WEAPONS["weapon.smg"].cooldown_ticks
	check(window_rms(body, 0.0, 0.008) == 0.0
		and body.get_length() < smg_shot_ticks * CombatRules.TICK_SECONDS,
		"body hits leave room for the gun attack and finish before the next SMG shot")
	var pistol := fire("pistol", "body_hit", 220)
	check(pistol.impact_audio_cue == "body_hit" and impact.stream == body and impact.playing
		and feedback.weapon_voice.stream == field.tones.pistol_shot, "pistol and body hit use separate voices")
	check_body_over_gun("pistol", 3.0)
	for index in 8:
		var smg := fire("smg", "body_hit", 230 + index * smg_shot_ticks)
		var expected := "body_hit" if index % 2 == 0 else ""
		check(smg.impact_audio_cue == expected and smg.audio_usec >= smg.recoil_usec
			and impact.stream == body and feedback.weapon_voice.stream == field.tones.smg_shot,
			"SMG burst keeps each gunshot and alternates body hits at shot %d" % (index + 1))
		if index == 0:
			check_body_over_gun("SMG", 6.0)


func check_body_over_gun(weapon: String, margin_db: float) -> void:
	var body := impact.stream as AudioStreamWAV
	var gun := feedback.weapon_voice.stream as AudioStreamWAV
	for window: Vector2 in [Vector2(0.012, 0.026), Vector2(0.026, 0.049)]:
		var body_rms := window_rms(body, window.x, window.y) * db_to_linear(impact.volume_db)
		var gun_rms := window_rms(gun, window.x, window.y) * db_to_linear(feedback.weapon_voice.volume_db)
		check(body_rms > gun_rms * db_to_linear(margin_db),
			"%s body hit clears the coincident gunshot by %.0f dB at %.0f–%.0f ms"
			% [weapon, margin_db, window.x * 1000.0, window.y * 1000.0])


func window_rms(clip: AudioStreamWAV, start: float, end: float) -> float:
	var first := roundi(start * clip.mix_rate)
	var last := roundi(end * clip.mix_rate)
	var data := clip.data
	var energy := 0.0
	for index in range(first, mini(last, data.size() >> 1)):
		var sample := float(data.decode_s16(index * 2)) / 32768.0
		energy += sample * sample
	return sqrt(energy / (last - first))
