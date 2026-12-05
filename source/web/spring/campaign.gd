extends "res://scripts/main.gd"


func _parse_args() -> Dictionary:
	var args := super._parse_args()
	if not OS.has_feature("web") and not args.has("floor") and not args.has("level"):
		# The shared release floor begins with the tutorial and ends at Bealtaine's fire.
		args.floor = "web"
		args.release = true
	return args


func _ready() -> void:
	set_physics_process(false)
	set_process_unhandled_input(false)
	var start := _parse_args()
	if OS.has_feature("web") and not B1Release.shown and start.get("floor") == "web" and not start.has("room") and not start.has("rival"):
		B1Release.title(self, _visit_hearth)
		JavaScriptBridge.get_interface("window").springReady("title")
		return
	await super._ready()
	if level == null:
		return
	for child in level.get_children():
		if child is Label:
			child.hide()
	hud.help.hide()
	set_physics_process(true)
	set_process_unhandled_input(true)
	if OS.has_feature("web"):
		await RenderingServer.frame_post_draw
		JavaScriptBridge.get_interface("window").springReady(level_name)


func _visit_hearth() -> void:
	if await preload("res://scripts/room_download.gd").open("hearth", get_tree()):
		get_tree().change_scene_to_file("res://scenes/season_hearth.tscn")


func _unhandled_input(event: InputEvent) -> void:
	if not (OS.has_feature("web") and event.is_action_pressed("quit")):
		super._unhandled_input(event)
