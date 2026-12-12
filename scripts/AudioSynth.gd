class_name AudioSynth
extends Node

const MIX_RATE: int = 22050
const POOL_SIZE: int = 6

var _players: Array[AudioStreamPlayer] = []
var _pool_idx: int = 0
var _sounds: Dictionary = {}
var muted: bool = false

const BGM_OGG_PATH: String = "res://assets/audio/bgm_korobeiniki_prism.ogg"

var _music_player: AudioStreamPlayer

# Korobeiniki (the classic Tetris theme) as a square-wave chiptune loop.
# 0 = A4 (440Hz); each entry is (semitone offset, beats).
const BGM_MELODY: Array = [
	[0,1], [7,0.5], [10,0.5], [12,0.5], [10,0.5], [7,0.5], [5,0.5],
	[5,0.5], [3,0.5], [5,0.5], [7,0.5], [5,0.5], [3,0.5], [2,1],
	[2,0.5], [3,0.5], [5,0.5], [7,1], [10,0.5], [7,0.5], [5,0.5],
	[3,0.5], [2,0.5], [3,0.5], [2,0.5], [0,0.5], [-2,0.5], [0,1.5],
	[0,0.5], [7,0.5], [10,0.5], [12,0.5], [10,0.5], [7,0.5], [5,0.5],
	[5,0.5], [3,0.5], [5,0.5], [7,0.5], [5,0.5], [3,0.5], [2,1],
	[2,0.5], [3,0.5], [5,0.5], [7,1], [10,0.5], [7,0.5], [5,0.5],
	[3,0.5], [2,0.5], [3,0.5], [2,0.5], [0,0.5], [-2,0.5], [0,1.5],
]
const BGM_BASS: Array = [
	[-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1],
	[-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1],
	[-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1],
	[-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1], [-12,1],
]


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		muted = true
		return
	for i in range(POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.volume_db = -8.0
		add_child(p)
		_players.append(p)

	_sounds["move"] = _make_tone(320.0, 280.0, 0.045, 0.25)
	_sounds["rotate"] = _make_tone(440.0, 560.0, 0.055, 0.28)
	_sounds["lock"] = _make_tone(160.0, 95.0, 0.09, 0.45)
	_sounds["gravity"] = _make_tone(220.0, 480.0, 0.16, 0.40)
	_sounds["line"] = _make_chord([440.0, 554.37, 659.25], 0.22, 0.42)
	_sounds["nova"] = _make_chord([523.25, 659.25, 783.99, 1046.5], 0.36, 0.50)
	_sounds["gameover"] = _make_tone(240.0, 80.0, 0.45, 0.45)

	# Looping Korobeiniki-inspired Prism Shift background music (44.1kHz stereo OGG, ~70s)
	_music_player = AudioStreamPlayer.new()
	_music_player.volume_db = -10.0
	add_child(_music_player)
	_music_player.stream = _load_bgm()
	_music_player.play()


func play_sfx(key: String) -> void:
	if muted or not _sounds.has(key):
		return
	_play_stream(_sounds[key])

func set_music_muted(value: bool) -> void:
	if not is_instance_valid(_music_player):
		return
	if value and _music_player.playing:
		_music_player.stop()
	elif not value and not _music_player.playing:
		_music_player.play()


func play_combo(chain_depth: int) -> void:
	if muted:
		return
	var base := 392.0 * pow(1.12246, mini(chain_depth - 1, 8))
	var stream := _make_chord([base, base * 1.25, base * 1.5], 0.18, 0.42)
	_play_stream(stream)


func _play_stream(stream: AudioStreamWAV) -> void:
	if _players.is_empty():
		return
	var p := _players[_pool_idx]
	_pool_idx = (_pool_idx + 1) % _players.size()
	p.stream = stream
	p.play()


func _make_tone(freq_start: float, freq_end: float, duration: float, amp: float) -> AudioStreamWAV:
	var count := int(MIX_RATE * duration)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var phase := 0.0
	for i in range(count):
		var t := float(i) / float(maxi(count - 1, 1))
		var freq := lerpf(freq_start, freq_end, t)
		phase += TAU * freq / float(MIX_RATE)
		var env := (1.0 - t) * minf(1.0, float(i) / 80.0)
		var sample := sin(phase) * amp * env
		var s16 := clampi(int(sample * 32767.0), -32768, 32767)
		bytes.encode_s16(i * 2, s16)

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.data = bytes
	return wav


func _make_chord(freqs: Array, duration: float, amp: float) -> AudioStreamWAV:
	var count := int(MIX_RATE * duration)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var n := float(maxi(freqs.size(), 1))
	for i in range(count):
		var t := float(i) / float(maxi(count - 1, 1))
		var env := pow(1.0 - t, 1.3) * minf(1.0, float(i) / 90.0)
		var val := 0.0
		for f in freqs:
			val += sin(TAU * float(f) * (float(i) / float(MIX_RATE)))
		var sample := (val / n) * amp * env
		var s16 := clampi(int(sample * 32767.0), -32768, 32767)
		bytes.encode_s16(i * 2, s16)

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.data = bytes
	return wav


func _load_bgm() -> AudioStream:
	if ResourceLoader.exists(BGM_OGG_PATH):
		var res = load(BGM_OGG_PATH)
		if res is AudioStreamOggVorbis:
			res.loop = true
			return res
	var fallback := _make_bgm()
	return fallback


func _make_bgm() -> AudioStreamWAV:
	# Build one loop of the Tetris (Korobeiniki) melody + bass at ~132 BPM.
	var bpm := 132.0
	var beat := 60.0 / bpm
	var total_beats := 0.0
	for n in BGM_MELODY:
		total_beats += float(n[1])
	var count := int(MIX_RATE * total_beats * beat)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)

	var melody_pos := 0.0
	var bass_pos := 0.0
	var mi := 0
	var bi := 0
	var melody_note: Array = BGM_MELODY[0]
	var bass_note: Array = BGM_BASS[0]
	for i in range(count):
		var t := float(i) / float(MIX_RATE)
		while mi < BGM_MELODY.size() and t >= melody_pos + float(melody_note[1]) * beat:
			melody_pos += float(melody_note[1]) * beat
			mi += 1
			if mi < BGM_MELODY.size():
				melody_note = BGM_MELODY[mi]
		while bi < BGM_BASS.size() and t >= bass_pos + float(bass_note[1]) * beat:
			bass_pos += float(bass_note[1]) * beat
			bi += 1
			if bi < BGM_BASS.size():
				bass_note = BGM_BASS[bi]

		var mel_freq := 0.0
		if mi < BGM_MELODY.size():
			mel_freq = 440.0 * pow(2.0, float(melody_note[0]) / 12.0)
		var bass_freq := 0.0
		if bi < BGM_BASS.size():
			bass_freq = 440.0 * pow(2.0, float(bass_note[0]) / 12.0)

		var mel := 0.0
		if mel_freq > 0.0:
			mel = signf(sin(TAU * mel_freq * t)) * 0.5
		var bass := 0.0
		if bass_freq > 0.0:
			bass = signf(sin(TAU * bass_freq * t)) * 0.32
		var menv := clampf((melody_pos + float(melody_note[1]) * beat - t) / 0.04, 0.0, 1.0) * clampf((t - melody_pos) / 0.01, 0.0, 1.0)
		var benv := clampf((bass_pos + float(bass_note[1]) * beat - t) / 0.04, 0.0, 1.0) * clampf((t - bass_pos) / 0.01, 0.0, 1.0)
		var sample := (mel * menv + bass * benv) * 0.5
		var s16 := clampi(int(sample * 32767.0), -32768, 32767)
		bytes.encode_s16(i * 2, s16)

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.data = bytes
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = count
	return wav
