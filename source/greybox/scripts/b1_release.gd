extends CanvasLayer
## biome1 (Justin, 2026-11-26: "wire everything together as if it were the released game, up to lighting the fire at
## the end of biome 1"): the run as a player meets it, under --release (the web link). The title (its painting and
## music) before the first room; a death ends the walk and a new one starts at level 1; after the border's fire, a
## card, then the title and a new walk. One screen at a time over a paused game; any key or button goes on.

static var shown := false        ## the title has been seen this launch

var main
var _go: Callable
var _music: AudioStreamPlayer
var is_title := false


static func title(m, on_start := Callable(), loop_film: VideoStream = null) -> void:
	shown = true
	var s = load("res://scripts/b1_release.gd").new()
	s.main = m
	s._go = on_start
	s.is_title = true
	m.add_child(s)
	var t := TextureRect.new()
	t.texture = ImageTexture.create_from_image(Image.load_from_file("res://art/title/title-screen.png"))
	t.set_anchors_preset(Control.PRESET_FULL_RECT)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	s.add_child(t)
	if loop_film != null:
		var moving := VideoStreamPlayer.new()
		moving.stream = loop_film
		moving.expand = true
		moving.loop = true
		moving.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		s.add_child(moving)
		moving.play()
	s._words("Press any key", 0.95, 40)
	s._music = AudioStreamPlayer.new()
	s._music.stream = AudioStreamMP3.load_from_file("res://art/title/music.mp3")
	s._music.stream.loop = true
	s.add_child(s._music)
	s._music.play()


## A card over the room (her death, the end of Spring), then go() once a key is pressed.
static func card(m, text: String, go: Callable) -> void:
	var s = load("res://scripts/b1_release.gd").new()
	s.main = m
	s._go = go
	m.add_child(s)
	var c := ColorRect.new()
	c.color = Color(0.03, 0.02, 0.05, 0.82)
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	s.add_child(c)
	s._words(text, 0.42, 56)
	s._words("Press any key", 0.58)


func _ready() -> void:
	layer = 120
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().paused = true


func _words(text: String, y: float, size := 34) -> void:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.anchor_top = y - 0.1
	l.anchor_bottom = y + 0.1
	var f := FontFile.new()
	f.load_dynamic_font("res://fonts/SunwiseHand-Regular.otf")
	l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color("#f6e6c0"))
	l.add_theme_color_override("font_outline_color", Color("#341604"))
	l.add_theme_constant_override("outline_size", 10)
	add_child(l)


var _t := 0.0

func _process(dt: float) -> void:
	_t += dt


func _input(e: InputEvent) -> void:
	if (not is_title and _t < 0.6) or not e.is_pressed() or e.is_echo() or not (e is InputEventKey or e is InputEventJoypadButton or e is InputEventMouseButton):
		return
	get_viewport().set_input_as_handled()
	get_tree().paused = false
	queue_free()
	if _go.is_valid():
		_go.call()
