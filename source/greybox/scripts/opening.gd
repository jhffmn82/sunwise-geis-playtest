extends Control

const Release := preload("res://scripts/b1_release.gd")
const Save := preload("res://scripts/campaign_save.gd")
var film: VideoStreamPlayer
var at_title := false


func _ready() -> void:
	preload("res://ui/campaign_menu.gd").apply_settings(get_window())
	RenderingServer.set_default_clear_color(Color.BLACK)
	film = VideoStreamPlayer.new()
	film.expand = true
	film.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(film)
	_title()


func _start() -> void:
	if FileAccess.file_exists(Save.FILE):
		_enter_hearth()
		return
	film.stream = _movie("film/storybook-full.ogv")
	film.finished.connect(_enter_hearth, CONNECT_ONE_SHOT)
	if film.stream:
		film.show()
		film.play()
	else:
		_enter_hearth()


func _movie(file: String) -> VideoStream:
	var path := ProjectSettings.globalize_path("res://").path_join("../title/" + file).simplify_path()
	if not FileAccess.file_exists(path):
		push_error("Missing opening movie: " + path)
		return null
	var stream := VideoStreamTheora.new()
	stream.file = path
	return stream


func _input(event: InputEvent) -> void:
	if not film.is_playing() or not event.is_pressed() or event.is_echo():
		return
	if (event is InputEventKey and event.keycode == KEY_ESCAPE) or (event is InputEventJoypadButton and event.button_index == JOY_BUTTON_START):
		get_viewport().set_input_as_handled()
		film.stop()
		_enter_hearth()


func _title() -> void:
	if at_title:
		return
	at_title = true
	film.stop()
	film.hide()
	Release.title(self, _start, _movie("screen/title-loop.ogv"))


func _enter_hearth() -> void:
	if not "--review-fire" in OS.get_cmdline_user_args():
		var err := Save.begin()
		if err != OK:
			var message := "This playtest is open in another window. Close it, then press a key to continue." if err == ERR_ALREADY_IN_USE else "Could not read the campaign save. " + error_string(err)
			Release.card(self, message, _enter_hearth)
			return
		var visit = load("res://scripts/season_visit.gd")
		for season in visit.ORDER:
			if visit.met(season):
				visit.last_fire = season
		visit.last_fire = visit.visits.get_value("hearth", "last_fire", visit.last_fire)
		visit.last_fire = Save.data.get_value("campaign", "hearth_fire", visit.last_fire)
		if Save.resume_road:
			get_tree().change_scene_to_file.call_deferred("res://main.tscn")
			return
	get_tree().change_scene_to_file.call_deferred("res://scenes/season_hearth.tscn")
