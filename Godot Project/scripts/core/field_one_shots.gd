extends Node3D
## Audio lifetime belongs to Main; the expedition and each emitter can be freed.

signal played(event: Dictionary)

const WOOD := preload("res://assets/audio/oneshot/wood_break.wav")
const ENEMY_DEATHS: Array[AudioStream] = [
	preload("res://assets/audio/oneshot/enemy_death_1.wav"),
	preload("res://assets/audio/oneshot/enemy_death_2.wav"),
	preload("res://assets/audio/oneshot/enemy_death_3.wav"),
	preload("res://assets/audio/oneshot/enemy_death_4.wav"),
]
const KIA := preload("res://assets/audio/oneshot/enemy_kia.wav")
const FOOTSTEPS: Array[AudioStream] = [
	preload("res://assets/audio/oneshot/footstep_1.wav"),
	preload("res://assets/audio/oneshot/footstep_2.wav"),
	preload("res://assets/audio/oneshot/footstep_3.wav"),
]
const INJURIES: Array[AudioStream] = [
	preload("res://assets/audio/oneshot/player_injured_1.wav"),
	preload("res://assets/audio/oneshot/player_injured_2.wav"),
]
const PLAYER_DEATH := preload("res://assets/audio/oneshot/player_died.wav")

const EAR_HEIGHT := 0.55
const STEP_METRES := 1.20
const ENEMY_LIMIT := 6
const WOOD_LIMIT := 2
const WOOD_DB := -4.0
const ENEMY_DB := -5.0
const KIA_DB := -4.0
const KIA_SPACING_USEC := 280000
const KIA_PENDING_LIMIT := 3
const STEP_DB := -14.0
const INJURY_DB := [-13.5, -16.0]
const DEATH_DB := -2.5

var listener: AudioListener3D
var enemy_voices: Array[AudioStreamPlayer3D] = []
var wood_voices: Array[AudioStreamPlayer3D] = []
var kia_voice: AudioStreamPlayer
var step_voice: AudioStreamPlayer
var injury_voice: AudioStreamPlayer
var death_voice: AudioStreamPlayer

var _rng := RandomNumberGenerator.new()
var _last_index: Dictionary[String, int] = {}
var _step_metres := 0.0
var _injury_index := 0
var _gain := 1.0
var _death_played := false
var _bus := &"Master"
var _next_kia_usec := 0
var _pending_kia := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.randomize()
	if AudioServer.get_bus_index(&"SFX") >= 0:
		_bus = &"SFX"
	listener = AudioListener3D.new()
	listener.name = "PlayerEars"
	add_child(listener)
	for i in ENEMY_LIMIT:
		enemy_voices.append(_make_spatial("EnemyDeath%d" % (i + 1), 3.5, 22.0))
	for i in WOOD_LIMIT:
		wood_voices.append(_make_spatial("WoodBreak%d" % (i + 1), 3.0, 14.0))
	kia_voice = _make_global("PlayerKillConfirmation")
	kia_voice.max_polyphony = 2
	set_process(false)
	step_voice = _make_global("PlayerFootstep")
	injury_voice = _make_global("PlayerInjury")
	death_voice = _make_global("PlayerDeath")
	set_sfx_gain(_gain)


func _make_global(voice_name: String) -> AudioStreamPlayer:
	var voice := AudioStreamPlayer.new()
	voice.name = voice_name
	voice.bus = _bus
	add_child(voice)
	return voice


func _make_spatial(voice_name: String, unit: float, distance: float) -> AudioStreamPlayer3D:
	var voice := AudioStreamPlayer3D.new()
	voice.name = voice_name
	voice.bus = _bus
	voice.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	voice.unit_size = unit
	voice.max_distance = distance
	voice.panning_strength = 0.72
	add_child(voice)
	return voice


func begin_field(position: Vector3, yaw: float) -> void:
	for voice: AudioStreamPlayer3D in enemy_voices + wood_voices:
		voice.stop()
	stop_kill_confirmations()
	step_voice.stop()
	injury_voice.stop()
	_step_metres = 0.0
	_death_played = false
	listener.rotation.y = yaw
	move_listener(position)
	listener.make_current()


func move_listener(position: Vector3) -> void:
	listener.global_position = position + Vector3.UP * EAR_HEIGHT


func set_sfx_gain(gain: float) -> void:
	_gain = clampf(gain, 0.0, 1.0)
	var trim := linear_to_db(maxf(_gain, 0.0001))
	for voice: AudioStreamPlayer3D in enemy_voices:
		voice.volume_db = ENEMY_DB + trim
		voice.max_db = voice.volume_db
	for voice: AudioStreamPlayer3D in wood_voices:
		voice.volume_db = WOOD_DB + trim
		voice.max_db = voice.volume_db
	kia_voice.volume_db = KIA_DB + trim
	step_voice.volume_db = STEP_DB + trim
	injury_voice.volume_db = INJURY_DB[_injury_index] + trim
	death_voice.volume_db = DEATH_DB + trim
	if _gain == 0.0:
		stop_kill_confirmations()
		for voice: AudioStreamPlayer3D in enemy_voices + wood_voices:
			voice.stop()
		for voice: AudioStreamPlayer in [step_voice, injury_voice, death_voice]:
			voice.stop()


func footstep_distance(distance: float, allowed: bool) -> void:
	if not allowed or _death_played:
		_step_metres = 0.0
		if step_voice.playing:
			step_voice.stop()
		return
	_step_metres += distance
	if _step_metres >= STEP_METRES:
		_step_metres = fmod(_step_metres, STEP_METRES)
		if _gain > 0.0:
			_start_global(step_voice, "footstep", FOOTSTEPS[_pick("footstep", FOOTSTEPS.size())])


func player_damaged(hp: float) -> void:
	if hp <= 0.0:
		if _death_played:
			return
		_death_played = true
		_step_metres = 0.0
		injury_voice.stop()
		step_voice.stop()
		stop_kill_confirmations()
		if _gain > 0.0:
			_start_global(death_voice, "player_died", PLAYER_DEATH)
	elif not _death_played and _gain > 0.0:
		_injury_index = _pick("player_injured", INJURIES.size())
		injury_voice.volume_db = INJURY_DB[_injury_index] + linear_to_db(maxf(_gain, 0.0001))
		_start_global(injury_voice, "player_injured", INJURIES[_injury_index])


func wood_broken(position: Vector3) -> void:
	var voice := _take_spatial(wood_voices, position, false)
	if voice != null:
		_start_spatial(voice, "wood_break", WOOD, position, false)


func enemy_died(position: Vector3, source: String) -> void:
	var player_kill := source in ["player", "explosive"]
	var voice := _take_spatial(enemy_voices, position, player_kill)
	if voice != null:
		_start_spatial(voice, "enemy_death", ENEMY_DEATHS[_pick("enemy_death", ENEMY_DEATHS.size())], position, player_kill)
	if player_kill and _gain > 0.0 and not _death_played:
		if _pending_kia == 0 and Time.get_ticks_usec() >= _next_kia_usec:
			_play_kia()
		else:
			_pending_kia = mini(_pending_kia + 1, KIA_PENDING_LIMIT)
			set_process(true)


func stop_kill_confirmations() -> void:
	_pending_kia = 0
	_next_kia_usec = 0
	set_process(false)
	kia_voice.stop()


func _process(_delta: float) -> void:
	if Time.get_ticks_usec() < _next_kia_usec:
		return
	_pending_kia -= 1
	set_process(_pending_kia > 0)
	_play_kia()


func _play_kia() -> void:
	_next_kia_usec = Time.get_ticks_usec() + KIA_SPACING_USEC
	_start_global(kia_voice, "enemy_kia", KIA)


func _take_spatial(pool: Array[AudioStreamPlayer3D], point: Vector3, important: bool) -> AudioStreamPlayer3D:
	if _gain <= 0.0 or not point.is_finite() or listener.global_position.distance_to(point) >= pool[0].max_distance:
		return null
	var incoming := _rank(point, important)
	var weakest: AudioStreamPlayer3D
	var worst := incoming
	for voice in pool:
		if not voice.playing:
			return voice
		var rank := _rank(voice.global_position, bool(voice.get_meta("important", false)))
		if rank > worst:
			weakest = voice
			worst = rank
	return weakest


func _rank(point: Vector3, important: bool) -> float:
	return listener.global_position.distance_squared_to(point) * (0.72 if important else 1.0)


func _pick(cue: String, count: int) -> int:
	var previous: int = _last_index.get(cue, -1)
	var next := _rng.randi_range(0, count - (1 if previous < 0 else 2))
	if previous >= 0 and next >= previous:
		next += 1
	_last_index[cue] = next
	return next


func _start_global(voice: AudioStreamPlayer, cue: String, clip: AudioStream) -> void:
	if voice.stream != clip:
		voice.stream = clip
	voice.play()
	played.emit({"cue": cue, "sample": clip.resource_path, "voice": String(voice.name),
		"gain_db": voice.volume_db, "usec": Time.get_ticks_usec()})


func _start_spatial(voice: AudioStreamPlayer3D, cue: String, clip: AudioStream, point: Vector3, important: bool) -> void:
	voice.stream = clip
	voice.global_position = point
	voice.set_meta("important", important)
	voice.play()
	played.emit({"cue": cue, "sample": clip.resource_path, "voice": String(voice.name),
		"gain_db": voice.volume_db, "position": [point.x, point.y, point.z], "usec": Time.get_ticks_usec()})
