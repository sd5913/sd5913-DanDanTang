extends AudioStreamPlayer
## A quiet, original ventilation bed mixed under the field's contact and impact cues.

const RATE := 22050
const FRAMES := RATE * 2
const FIELD_LEVEL_DB := -24.0

static var _room_tone: AudioStreamWAV


func set_sfx_gain(value: float) -> void:
	if value <= 0.0:
		stop()
		return
	volume_db = FIELD_LEVEL_DB + linear_to_db(clampf(value, 0.0, 1.0))
	if not playing:
		if _room_tone == null:
			_room_tone = make_room_tone()
		stream = _room_tone
		play()


static func make_room_tone() -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(FRAMES * 2)
	for index in FRAMES:
		var phase := TAU * float(index) / float(FRAMES)
		var motor := sin(phase * 114.0) * 0.34 + sin(phase * 222.0) * 0.11
		var air := sin(phase * 363.0) * 0.13 + sin(phase * 651.0) * 0.065
		air += sin(phase * 991.0) * 0.031 + sin(phase * 1395.0) * 0.019
		var drift := 0.76 + 0.17 * cos(phase) + 0.07 * cos(phase * 3.0)
		data.encode_s16(index * 2, roundi((motor + air * drift) * 9200.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_end = FRAMES
	wav.data = data
	return wav
