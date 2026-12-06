extends Node
## Main owns the music so field teardown and pause cannot cut off a fade.

const MENU := preload("res://assets/audio/bgm/Office Defense Protocol.mp3")
const FIELD: Array[AudioStreamMP3] = [
	preload("res://assets/audio/bgm/Paperwork Defense.mp3"),
	preload("res://assets/audio/bgm/Pixelated Paperclips.mp3"),
	preload("res://assets/audio/bgm/Pixel Pogo.mp3"),
]
const MENU_DB := -25.0
const FIELD_DB := -28.0
const FADE_SECONDS := 2.5

var _voices: Array[AudioStreamPlayer] = []
var _envelopes: Array[float] = [0.0, 0.0]
var _from: Array[float] = [0.0, 0.0]
var _goals: Array[float] = [0.0, 0.0]
var _fade_elapsed := FADE_SECONDS
var _active := -1
var _context := ""
var _bag: Array[int] = []
var _last_track := -1
var _random := RandomNumberGenerator.new()
var _duck := 1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_random.randomize()
	for i in 2:
		var voice := AudioStreamPlayer.new()
		voice.name = "MusicVoice%d" % i
		voice.bus = &"Master"
		voice.volume_db = -80.0
		add_child(voice)
		_voices.append(voice)


func _process(delta: float) -> void:
	var host := get_parent()
	var in_field: bool = host.phase == "FIELD"
	var context := "field" if in_field else "menu"
	if context != _context:
		_context = context
		_start_track(_next_field_track() if in_field else -1)
	var duck_target := db_to_linear(-5.0) if in_field and host.paused_sim else 1.0
	_duck = move_toward(_duck, duck_target, delta / 1.5)
	advance(delta)
	if _active >= 0 and _context == "field" and _fade_elapsed >= FADE_SECONDS:
		var voice := _voices[_active]
		var remaining := voice.stream.get_length() - voice.get_playback_position()
		if not voice.playing or remaining <= FADE_SECONDS:
			_start_track(_next_field_track())


func advance(delta: float) -> void:
	_fade_elapsed = minf(_fade_elapsed + delta, FADE_SECONDS)
	var weight := smoothstep(0.0, 1.0, _fade_elapsed / FADE_SECONDS)
	for i in _voices.size():
		_envelopes[i] = lerpf(_from[i], _goals[i], weight)
		var level := _envelopes[i] * _duck
		var baseline := FIELD_DB if _voices[i].get_meta("field", false) else MENU_DB
		_voices[i].volume_db = baseline + linear_to_db(maxf(level, 0.0001))
		if _fade_elapsed >= FADE_SECONDS and _goals[i] == 0.0 and _voices[i].playing:
			_voices[i].stop()


func _start_track(index: int) -> void:
	var next := 0 if _active != 0 else 1
	var source: AudioStreamMP3 = MENU if index < 0 else FIELD[index]
	var stream := source.duplicate() as AudioStreamMP3
	stream.loop = index < 0
	_voices[next].stop()
	_voices[next].stream = stream
	_voices[next].set_meta("field", index >= 0)
	_envelopes[next] = 0.0
	_from = _envelopes.duplicate()
	_goals = [0.0, 0.0]
	_goals[next] = 1.0
	_fade_elapsed = 0.0
	_voices[next].volume_db = -80.0
	_voices[next].play()
	_active = next


func _next_field_track() -> int:
	if _bag.is_empty():
		_bag.assign([0, 1, 2])
		for i in range(_bag.size() - 1, 0, -1):
			var other := _random.randi_range(0, i)
			var value := _bag[i]
			_bag[i] = _bag[other]
			_bag[other] = value
		if _bag.back() == _last_track:
			var value := _bag[0]
			_bag[0] = _bag.back()
			_bag[_bag.size() - 1] = value
	_last_track = _bag.pop_back()
	return _last_track
