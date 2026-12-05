extends Node
## Sounds, her voice and the music (2026-11-23), as the sound chat's audio\tools\mix.py lays them over a clip: the files
## are read from ..\audio beside the greybox, and the tables below are that file's PLAYS and SAYS.

const PLAYS := {             # event: [file, volume, pitch]
	swing1 = ["swing1", 0.55, 1.0], swing2 = ["swing2", 0.55, 1.0], swing3 = ["swing3", 0.60, 1.0], swing_last = ["swing3", 0.60, 1.0],
	run_spin = ["swing3", 0.60, 1.0], hit = ["hit", 0.75, 1.0], kill = ["kill", 0.70, 1.0],
	jump_ground = ["jump", 0.40, 1.0], flap = ["jump", 0.40, 1.25], walljump = ["jump", 0.40, 1.1],
	land = ["land", 0.40, 1.0], land_heavy = ["land", 0.70, 0.8], dash = ["dash", 0.55, 1.0], hurt = ["hurt", 0.80, 1.0],
	# the second batch (notes\sound.md), 2026-11-23
	cast_fwd = ["cast", 0.50, 1.0], cast_up = ["cast", 0.50, 1.0], cast_down = ["cast", 0.50, 1.0],
	flame_land = ["flameland", 0.40, 1.0], bigcast = ["bigcast", 0.60, 1.0], blast = ["blast", 0.70, 1.0],
	cling = ["cling", 0.35, 1.0], ledge = ["ledge", 0.40, 1.0], cleared = ["gate", 0.60, 1.0], hold_open = ["gate", 0.60, 1.0],
	strike_windup = ["tell", 0.50, 1.0], strike = ["strike", 0.55, 1.0], strike_land = ["strikeland", 0.40, 1.0]}
const SAYS := {              # her voice, on top: event: [file, volume, one in how many]
	hurt = ["voice-hurt", 0.70, 1], jump_ground = ["voice-jump", 0.35, 3],
	heavy = ["voice-charge", 0.50, 1], out = ["voice-death", 0.60, 1]}
const FOES := {              # the third batch: a painted enemy's kind, the move it begins: [file, volume]
	hedgehog = {charge = ["hedgehog", 0.55]}, moth = {dart = ["moth", 0.45]}, spitter = {spit = ["spitter", 0.50]},
	toad = {tell = ["toad", 0.55], lash = ["toadlash", 0.50]}, looper = {tell = ["looper", 0.50]}}
const BALL_POP := 0.34      # blowball.wav: its pop is this far into the file, so it starts that long before the burst
const STEP_VOLUME := 0.22
const MUSIC_VOLUME := 0.30
const MUSIC_FADE := 1.5     # seconds from one season's track to the next's

var season := "spring"      # the room's: main.gd gives it before this is in the tree
var on := false
var _dir := ""
var _streams := {}
var _voices: Array = []
var _next := 0
var _said := {}
var _walked := 0.0
var _moves := {}             # painted enemies: the move each was last seen in
var _balls := {}
var _last_x := 0.0
var _music: AudioStreamPlayer
var _rng := RandomNumberGenerator.new()   # its own dice: the game's are seeded under a script


func _ready() -> void:
	_dir = ProjectSettings.globalize_path("res://").path_join("../audio")
	on = DisplayServer.get_name() != "headless" and DirAccess.dir_exists_absolute(_dir.path_join("sfx"))
	if not on:
		return
	for i in 12:
		var v := AudioStreamPlayer.new()
		add_child(v)
		_voices.append(v)
	# the season's own track, or Spring's where it has none; the one playing goes on while it is the same one
	var ogg := _dir.path_join("music/%s.ogg" % season)
	if not FileAccess.file_exists(ogg):
		ogg = _dir.path_join("music/spring.ogg")
	var was: AudioStreamPlayer = get_tree().root.get_node_or_null("LfMusic")
	if FileAccess.file_exists(ogg) and (was == null or was.get_meta("track") != ogg):
		# on the tree's root, so it plays on through a change of room (the scene is loaded again for each)
		var m := AudioStreamOggVorbis.load_from_file(ogg)
		m.loop = true
		_music = AudioStreamPlayer.new()
		if was != null:
			was.name = "LfMusicWas"
		_music.name = "LfMusic"
		_music.add_to_group("road_music")
		_music.set_meta("track", ogg)
		_music.stream = m
		_music.volume_db = linear_to_db(MUSIC_VOLUME)
		_music.autoplay = true
		_music.process_mode = Node.PROCESS_MODE_ALWAYS   # rival: plays on through a talk, which pauses the game (Justin, 2026-11-27: "keep the music playing during dialogue")
		get_tree().root.add_child.call_deferred(_music)
		if was != null:                                   # another season's: one fades into the other
			_music.volume_linear = 0.0
			var fade := get_tree().create_tween().set_parallel().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
			fade.tween_property(_music, "volume_linear", MUSIC_VOLUME, MUSIC_FADE)
			fade.tween_property(was, "volume_linear", 0.0, MUSIC_FADE)
			fade.chain().tween_callback(was.queue_free)


## The sound belongs to each painted updraft and falls away with distance from its column.
func place_root_wind(column: Rect2) -> void:
	var file := "res://art/underroot/root_wind.ogg"
	if not on or not FileAccess.file_exists(file):
		return
	var stream := AudioStreamOggVorbis.load_from_file(file)
	if stream == null:
		return
	stream.loop = true
	var wind := AudioStreamPlayer2D.new()
	wind.name = "RootWind"
	wind.position = column.get_center()
	wind.stream = stream
	wind.volume_db = -17.0
	wind.max_distance = 1200.0
	wind.attenuation = 1.15
	wind.panning_strength = 0.45
	add_child(wind)
	# Start outside the audible range and release the decoder after leaving the chamber.
	var nearby := VisibleOnScreenNotifier2D.new()
	nearby.rect = Rect2(-wind.max_distance, -wind.max_distance, wind.max_distance * 2, wind.max_distance * 2)
	nearby.screen_entered.connect(wind.play)
	nearby.screen_exited.connect(wind.stop)
	wind.add_child(nearby)


func put(file: String, volume: float, pitch: float, from := 0.0) -> void:
	if not _streams.has(file):
		_streams[file] = AudioStreamWAV.load_from_file(_dir.path_join("sfx/%s.wav" % file))
	var v: AudioStreamPlayer = _voices[_next]
	_next = (_next + 1) % _voices.size()
	v.stream = _streams[file]
	v.volume_db = linear_to_db(volume)
	v.pitch_scale = pitch
	v.play(from)


## One step of the game: this step's events (main.gd's _rec_events) and her footfalls.
func step(events: Array, p, foes: Array = []) -> void:
	if not on:
		return
	for e in foes:
		if not is_instance_valid(e) or not ("roles" in e):
			continue
		var id: int = e.get_instance_id()
		var mv: String = e.move
		if _moves.get(id, "") == mv:
			continue
		_moves[id] = mv
		var k: String = e.kind
		if FOES.has(k) and FOES[k].has(mv):
			put(FOES[k][mv][0], FOES[k][mv][1], _rng.randf_range(0.96, 1.04))
		elif k == "blowball":
			# the swell before the pop: a dart bursts after dart_reach (450 px at 15 a frame, 0.5 s), a cut one after its
			# struck or batted frames; one that bursts with no warning (her flame, a touch) plays the pop alone
			var lead := -1.0
			if mv == "dart":
				lead = 0.5
			elif mv == "struck" or mv == "batted":
				lead = float(e.tex[mv].size()) / 60.0
			elif mv == "burst" and not _balls.has(id):
				lead = 0.03
			if lead >= 0.0:
				_balls[id] = true
				put("blowball", 0.40, 1.0, maxf(0.0, BALL_POP - lead))
	for e in events:
		if PLAYS.has(e):
			put(PLAYS[e][0], PLAYS[e][1], PLAYS[e][2] * _rng.randf_range(0.96, 1.04))
		if SAYS.has(e):
			_said[e] = int(_said.get(e, 0)) + 1
			if _said[e] % int(SAYS[e][2]) == 0:
				put(SAYS[e][0], SAYS[e][1], _rng.randf_range(0.97, 1.03))
	var vx: float = absf(p.velocity.x)
	var afoot: bool = p.is_on_floor() and vx > 60.0 and not (p.rslide or p.crouching or p.godown_t > 0.0 or p.getup_t > 0.0 \
			or p.roll_t > 0.0 or p.vault_t > 0.0 or p.knocked or p.dash_t > 0.0)
	_walked = _walked + absf(p.position.x - _last_x) if afoot else 0.0
	_last_x = p.position.x
	if _walked >= 70.0 + 0.12 * vx:
		_walked = 0.0
		put("step-%d" % _rng.randi_range(1, 4), STEP_VOLUME * _rng.randf_range(0.8, 1.0), _rng.randf_range(0.94, 1.06))
