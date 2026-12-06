extends SceneTree
## Build-time inspection. Nodes stay detached, so scenes never run _ready or touch a save.
var root_dir: String
var problems: Array[String] = []

func _initialize() -> void:
	call_deferred("inspect_game")

func relative(path: String) -> String:
	var resolved := ProjectSettings.globalize_path("res://").path_join(path) if path.begins_with("..") else ProjectSettings.globalize_path(path)
	return resolved.simplify_path().trim_prefix(root_dir + "/").trim_suffix("/")

func enemy_sets(script: Script) -> Array:
	if script == null:
		return []
	var constants := script.get_script_constant_map()
	if script.has_method("asset_sets"):
		return script.call("asset_sets").map(relative)
	if constants.has("ART_SETS"):
		return constants.ART_SETS.map(relative)
	if script.has_method("art_family"):
		return ["enemies/%s/set" % script.call("art_family")]
	return []

func actor(plan: Dictionary, main, kind: String, visited: Dictionary) -> void:
	if visited.has(kind):
		return
	visited[kind] = true
	var script: Script = main.kind_script(kind)
	var sets := enemy_sets(script)
	if sets.is_empty():
		var painted: String = main.PaintedEnemy.set_dir(main.painted_kind(kind))
		if not painted.is_empty():
			sets.append(relative(painted))
		elif script != null and not script.get_script_constant_map().get("PROCEDURAL_ART", false):
			problems.append("Missing asset provider for %s (%s)" % [kind, script.resource_path])
	for path in sets:
		plan.sets[path] = true
	if script != null:
		summons(plan, main, script, visited)

func summons(plan: Dictionary, main, script: Script, visited: Dictionary) -> void:
	if script.has_method("asset_files"):
		for file in script.call("asset_files"):
			if not relative(file) in plan.actor_files:
				plan.actor_files.append(relative(file))
	for child in script.get_script_constant_map().get("SUMMON_KINDS", []):
		actor(plan, main, child, visited)

func inspect_room(main, room: String, file := "") -> Dictionary:
	var level = main.Level.new()
	main.level = level
	main.level_name = room
	level.load_file(file if not file.is_empty() else "res://levels/%s.txt" % room, false)
	main._cast_overlay()
	var rewards = load("res://scripts/b1_rewards.gd")
	rewards.thin(level, room)
	var season_name: String = main.season(room)
	var plan := {season = season_name, sets = {}, rival = level.markers.has("C"), friend = level.friend,
		fire = level.markers.has("Y"), kinds = [], actor_files = []}
	var audio := ProjectSettings.globalize_path("res://").path_join("../audio")
	plan.music = relative(main.Sound.music_file(audio, season_name))
	plan.narration = []
	for cue in load("res://scripts/narration.gd").cues(room):
		plan.narration.append(relative(audio.path_join("narration").path_join(cue.file)))
	var visited := {}
	if room.begins_with("elite_") and rewards.POOLS.has(season_name):
		for boon in rewards.POOLS[season_name].boons:
			if rewards.BOON_ACTORS.has(boon):
				for path in enemy_sets(rewards.BOON_ACTORS[boon]):
					plan.sets[path] = true
	for spawn in level.spawns + level.ambushes:
		actor(plan, main, spawn.kind, visited)
	if not level.markers.get("s", []).is_empty() or (not plan.rival and ["a","b","c","d"].any(func(k): return not level.markers.get(k, []).is_empty())):
		actor(plan, main, "shade", visited)
	if not level.holds.is_empty() and room != "tutorial":
		for kind in main.GATE_SHADES[season_name] + main.GATE_REINFORCEMENTS.get(season_name, []):
			actor(plan, main, kind, visited)
		if main.GATE_SHOOTERS.has(season_name):
			actor(plan, main, main.GATE_SHOOTERS[season_name], visited)
	for marker in ["k", "K"]:
		if not level.markers.has(marker):
			continue
		var script: Script = main.boss_script(room, marker)
		if script != null:
			var sets := enemy_sets(script)
			if sets.is_empty() and not script.get_script_constant_map().get("PROCEDURAL_ART", false):
				problems.append("Missing boss art provider for " + script.resource_path)
			for path in sets:
				plan.sets[path] = true
			summons(plan, main, script, visited)
	plan.sets = plan.sets.keys()
	plan.sets.sort()
	plan.kinds = visited.keys()
	plan.kinds.sort()
	level.free()
	return plan

func resource_constants(value: Variant, paths: Dictionary) -> void:
	if value is String and value.begins_with("res://") and not value.ends_with(".gd"):
		paths[relative(value)] = true
	elif value is Dictionary:
		for child in value.values():
			resource_constants(child, paths)
	elif value is Array or value is PackedStringArray:
		for child in value:
			resource_constants(child, paths)

func inspect_game() -> void:
	root_dir = ProjectSettings.globalize_path("res://").path_join("..").simplify_path().trim_suffix("/")
	var main = load("res://scripts/main.gd").new()
	var ui = load("res://ui/ui.gd").new()
	var args := OS.get_cmdline_user_args()
	var spells = load("res://scripts/spells.gd")
	var catalog := {rooms = {}, schools = {}, items = {}, wheel = relative(spells.WHEEL_ART),
		apparition = {player = relative(main.player_art("night")), moves = spells.APPARITION_MOVES, frames = spells.APPARITION_FRAMES}}
	var files := DirAccess.get_files_at("res://levels") if args.size() == 1 else args.slice(1)
	for file in files:
		if file.ends_with(".txt"):
			var room := file.get_file().get_basename()
			catalog.rooms[room] = inspect_room(main, room, file if args.size() > 1 else "")
	for key in main.Almanac.SCHOOLS:
		var school: Dictionary = main.Almanac.SCHOOLS[key]
		var script = load("res://scripts/%s.gd" % school.script)
		var paths := {}
		var source: Script = script
		while source != null:
			resource_constants(source.get_script_constant_map(), paths)
			source = source.get_base_script()
		catalog.schools[key] = {paths = paths.keys(), player = relative(main.player_art(key)), icons = relative(ui.ART + "icons/" + school.icons), upgrades = main.Almanac.catalog(key).keys()}
	var rewards = load("res://scripts/b1_rewards.gd")
	for item in ui.TRINKETS:
		catalog.items[item] = {icon = relative(ui.ART + ui._trinket_icon(item) + ".png"), sets = []}
	for season in rewards.POOLS.values():
		for boon in season.boons:
			if rewards.BOON_ACTORS.has(boon):
				catalog.items[boon] = {icon = relative(ui.ART + "icons/" + ui._boon_icon(boon, season.icon) + ".png"),
					sets = enemy_sets(rewards.BOON_ACTORS[boon])}
	for room in catalog.rooms.values():
		var friend: Dictionary = room.friend
		if not friend.is_empty():
			friend.erase("pos")
			friend.erase("met")
			friend.speaker = ui.SPEAKERS.get(friend.name, str(friend.name).to_lower())
			if ui.SPEAKERS.has(friend.name) and not str(friend.trinket).is_empty():
				var item: Dictionary = catalog.items.get_or_add(friend.trinket, {sets = []})
				item.icon = relative(ui.ART + ui._trinket_icon(friend.trinket, friend.name) + ".png")
	ui.free()
	main.free()
	if not problems.is_empty():
		for problem in problems:
			printerr(problem)
		quit(1)
		return
	var dest := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
	if dest == null:
		quit(1)
		return
	dest.store_string(JSON.stringify(catalog))
	dest.close()
	quit()
