extends RefCounted

# The localhost publisher mounts this driver only in the first visit of an isolated test profile.
static func start_campaign() -> void:
	var save = load("res://scripts/campaign_save.gd")
	if not save.active:
		save.begin()
	load("res://scripts/b1_release.gd").shown = true

static func fight(main: Node) -> void:
	await main.get_tree().create_timer(1.0).timeout
	for swan in main.level.enemies.duplicate():
		swan.take_hit(9999.0, true)
	while not main.cleared:
		await main.get_tree().process_frame
	for press in 100:
		var event := InputEventAction.new()
		event.action = "ui_accept"
		event.pressed = press % 2 == 0
		Input.parse_input_event(event)
		await main.get_tree().create_timer(0.17).timeout
		if not main.get_tree().paused:
			break
	Input.action_release("ui_accept")
	if not main.b1_rew.has_seasons_boon():
		push_error("Swan test failed to claim the boon.")
		return
	# Touch the real open gate and let the campaign choose and checkpoint the next room.
	main.player.position = main.level.exits[0].get_center()
