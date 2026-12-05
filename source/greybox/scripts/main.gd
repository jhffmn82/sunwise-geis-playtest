extends Node2D
## Little Flame greybox: one room at a time, the fae as a capsule, enemies as blocks, no art.
## Copied 2026-11-14 from the jam's controller copy (C:\Users\jhffm\jam-level\nav) and cut down to this game: the
## jam's route, spirit food, campfires and the spirit are gone; every movement power is always on; a room has
## enemies and an exit; a run by hand is recorded so a note on feel can be measured afterwards.
## Command line, after `--`:
##   --level <name>         which levels/<name>.txt to load (default spring_01)
##   --rival [1|2]          the rival's fight: Spring's level 4 (1 spring_04, 2 b1_ledges), started at her arena   # rival
##   --demo demos/x.txt     play a scripted input file (for clips: add --write-movie out/f.avi --fixed-fps 60)
##   --start <col>,<row>    start her at this cell instead of P
##   --powers 12345         which powers are on (default all: 1 dash, 2 climb, 3 double jump, 4 glide, 5 attack)
##   --quick                start with the quick feel on (the [quick] section of tuning.cfg; F3 in play)
##   --noenemies            leave the enemies out (to test a room's route on its own)
##   --log                  print each jump's height, air time and distance, and every event
##   --trace                position and speed every 0.1 s
##   --quit-at <seconds>    leave after this long, the way Esc does (for testing a run by hand without a hand)
##   --floor <name>         play the rooms listed in floors/<name>.txt one after another: a gate leads to the next
##                          (N and B step forward and back through them). --room <n> starts at the nth
##   --bot <seconds>        the fight rooms' auto-player takes the buttons for this long (for a recording or a clip)
##   --gate lower           biome1: on a floor, take a fork's room as if she left the level before by that gate
##   --grey                 biome1: no painted room and enemies as blocks; --painted: painted enemies under a script too
##   --health <n>           biome1: her health as the room starts (to see a heal)
##   --stats 1234           her ranks as the game starts: might, agility, vitality, spirit (F5 to F8 raise them in play)
##   --record out.json      write her state every physics step: position, velocity, floor, the events of that step,
##                          the camera, the shades. A run by hand (no --demo) is always recorded, to out/played/.

const Level := preload("res://scripts/level.gd")
const PaintedRoom := preload("res://scripts/painted_room.gd")   ## biome1
const B1Release := preload("res://scripts/b1_release.gd")   ## biome1: the title, a death's end of the walk, the end of Spring (--release)
const PaintedEnemy := preload("res://scripts/painted_enemy.gd")   ## biome1
const Player := preload("res://scripts/player.gd")
const Cam := preload("res://scripts/cam.gd")
const Hud := preload("res://scripts/hud.gd")
const Controls := preload("res://scripts/controls.gd")
const Fx := preload("res://scripts/fx.gd")
const Sound := preload("res://scripts/sound.gd")
const Shade := preload("res://scripts/shade.gd")
const Fish := preload("res://scripts/fish.gd")
const Champion := preload("res://scripts/champion.gd")
const SEASONS := ["spring", "summer", "autumn", "winter", "night"]
const FRIENDS := {   ## a walk's "friend_<season>": the season's four, one drawn
	friend_spring = ["friend_spring_budwick", "friend_spring_rainbell_hopper", "friend_spring_briar_nurse", "friend_spring_petalveil"],
	friend_summer = ["friend_summer_heatglass_hart", "friend_summer_honeyknave", "friend_summer_stormwhistle", "friend_summer_sunspindle"],
	friend_autumn = ["friend_autumn_cidergrin", "friend_autumn_gleanwick", "friend_autumn_mourningcap", "friend_autumn_rustlecoat"],
	friend_winter = ["friend_winter_driftling", "friend_winter_hearthmote", "friend_winter_rimelet", "friend_winter_snowstitch"],
	friend_night = ["friend_night_gloamstilt", "friend_night_hushkin", "friend_night_moonspool", "friend_night_starvel"],
}
const Boss := preload("res://scripts/boss.gd")
const Bot := preload("res://scripts/bot.gd")
const Combat := preload("res://scripts/combat.gd")
const Brute := preload("res://scripts/brute.gd")
const POWER_KEYS := ["dash", "claws", "flap", "glide", "attack"]
const POWER_NAMES := {dash = "Dash", claws = "Climb", flap = "Double jump", glide = "Glide", attack = "Attack"}
const PLAYED_MAX := 60 * 60 * 15       ## a run by hand is recorded for at most 15 minutes

const SeasonVisit := preload("res://scripts/season_visit.gd")
const CampaignSave := preload("res://scripts/campaign_save.gd")
static var next_floor := ""
static var starter_spell_pending := false
const Almanac := preload("res://scripts/almanac.gd")
var spell_bearer := "autumn"
static var opening_started := false
static var booted := false
static var floor_name := ""            ## the floor being played ("" = one room on its own)
static var floor_rooms: Array = []     ## its rooms in order: [{level, label}]
static var floor_i := 0
static var floor_t := 0.0              ## the clock and the hits of the rooms already left by their gates
static var floor_hits := 0
static var floor_done := false
static var b1_gate := ""               ## biome1: the gate she left the last level by ("upper", "lower")
static var b1_picks := {}              ## biome1: floor index -> the room drawn for it ("friend_spring": one of four)
static var b1_met: Array = []          ## biome1: Spring's friends met this walk
static var b1_pool: Array = []         ## biome1: the floor's "fork:" pairs, dealt to its "deal" places in a new order each walk
static var b1_deals: Array = []        ## biome1: the floor indices of its "deal" places

var level: Level
var player: Player
var cam: Cam
var hud: Hud
var fx: Fx
var opts := {}
var level_name := "spring_01"
var demo: Array = []         ## [{tick, action, down}] sorted by tick
var demo_at: Array = []      ## [{col, action, hold}]: pressed once she passes that column going right
var demo_on: Array = []      ## [{event, action, hold}]: pressed when she next does that (cling, apex, land...)
var demo_end := -1
var _held_until := {}        ## action -> tick its latest scripted press ends
var _last_x := INF           ## her x last tick, so column triggers fire only when she crosses going right
var tick := 0
var recorded_steps := 0
var pending_steps := PackedStringArray()
var replay_chunks: Array[Dictionary] = []
var _rec_events: Array = []
var sound
var shades: Array = []
var prizes_taken := 0
var bot_on := false          ## a script's "bot" line: the auto-player fights a hold, until its gate opens
var fishes: Array = []       ## the fish in the room's pools: hazards, not enemies
var run_t := 0.0             ## seconds since the first press that moves her
var running := false
var finished := false
var hits_taken := 0
var kills := 0
var gate := ""               ## which of the room's two gates she left by: "upper" or "lower" ("" in a room with one)
var _saved := false
var waves: Array = []        ## an encounter room: the cells where each wave's shades appear
var wave_i := -1             ## the wave that is in the room (-1 before the first)
var wave_t := -1.0           ## seconds until the next wave appears (under 0: none is coming)
var wave_live: Array = []    ## the shades of the wave that is in the room
var _spring_dx := 0.0          ## a healing room: how far right of its N she was a step ago (0: no step yet)
var b1_rew                     ## biome1: scripts/b1_rewards.gd
var bigs: Array = []         ## the champion or the boss
var fight := false           ## this room locks until it is cleared
var cleared := false
var total_enemies := 0
var bot = null
var fighter = null           ## 2026-11-22, --fight: the auto-player takes each fight inside a route script (bot.gd, fight_step)
var fighting := false
var _fight_saved := []
var _next_t := -1.0          ## on a floor: seconds until the next room loads
var combat: Combat           ## her health, her cast, her four ladders
var stat_sel := 0            ## on a pad: which ladder the right stick's click raises
var _out_t := -1.0           ## she has gone out: seconds until the room starts again
var _painted_room = null     ## biome1: the painted room, when this room has one
var _b1_portals: Array = []  ## biome1: [{mat, x, open}] the portals at this room's doorways (_b1_gate_signs)
var _b1_briars: Array = []   ## biome1: the briar standing in each locked way of a painted room
var b1_anim = null           ## biome1: the room's moving parts and the spring's heal (scripts/b1_anim.gd)
var _b1_floats: Array = []   ## biome1: [{s, y, p}] the signs floating in the portals


func _ready() -> void:
	Controls.setup()
	if OS.has_feature("movie"):       # 2026-11-23 (Justin: "why is she appearing low rez in game?"): a clip is filmed in whatever window the
		# session has (1024 px wide in ours) and stretched to 1080p; drawn at the full 1920x1080 instead, whatever the window
		get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	opts = _parse_args()
	if not booted and not opening_started and next_floor.is_empty() and _starts_at_storybook():
		opening_started = true
		process_mode = Node.PROCESS_MODE_DISABLED
		get_tree().change_scene_to_file.call_deferred("res://scenes/opening.tscn")
		return
	if opening_started:
		opts.campaign = true
		opts.release = true
	if opts.has("demo") or opts.has("walk"):   # walk bot: --walk runs are seeded too (--seed N)
		# 2026-11-22: a painted enemy starts on a random frame of its idle, so a script played twice (recorded, then filmed) met them differently; --seed picks another run
		seed(int(opts.get("seed", "1")))
	# a pale sky, so the shades read as the dark shapes they are and she reads as the bright one
	RenderingServer.set_default_clear_color(Color(0.69, 0.74, 0.8))
	if not next_floor.is_empty():
		_load_floor(next_floor, 1)
		next_floor = ""
	elif not CampaignSave.resume_road and not booted and opts.has("floor"):
		_load_floor(str(opts.floor), int(opts.get("room", "1")))
		if opts.has("rival"):   # rival
			floor_i = maxi(0, floor_rooms.find_custom(func(r): return "_04" in str(r.level) and not "wave" in str(r.level)))   # rival
	level_name = str(floor_rooms[floor_i].level) if not floor_rooms.is_empty() else str(opts.get("level", "spring_01"))
	if not booted and opts.has("gate"):   # biome1: --gate lower: start a floor as if the last level was left by that gate
		b1_gate = str(opts.gate)
	if not floor_rooms.is_empty():   # biome1: a fork's room by the gate she took; a friend drawn at random
		level_name = str(_b1_entry().level)
	if not booted:               # only when the game starts: running the room again (R) keeps the feel that is on
		T.set_quick(opts.has("quick"))
		if opts.has("set"):                 # --set name=value,name=value: tuning values for this run only (a check, not a feel)
			for kv in str(opts.set).split(","):
				var sp := kv.split("=")
				if sp.size() == 2:
					T.base[sp[0]] = float(sp[1])
					T.v[sp[0]] = float(sp[1])
		var rew = load("res://scripts/b1_rewards.gd")
		if campaign_active():
			rew.stars_file = SeasonVisit.stars_path()
			if floor_name == "spring_walk" and floor_i <= _b1_first() and not opts.has("freshwalk"):
				starter_spell_pending = true
		if floor_name == "spring_walk" and not opts.has("freshwalk") and rew.untouched():
			rew.equip_starter()
		var own := season(level_name) if floor_rooms.is_empty() and opts.has("walkstart") else floor_name.trim_suffix("_walk")   # --walkstart: one room on its own, with its season's start
		if floor_name == "winter_showcase":
			own = "winter"
		if own in ["summer", "autumn", "winter"] and not opts.has("freshwalk") and rew.untouched():   # Justin: "Yes, desktop too"
			rew.starts = own
			rew.season_start()
		if opts.has("stats"):
			var st := str(opts.stats)
			for i in mini(4, st.length()):
				Combat.stats[Combat.ORDER[i]] = clampi(int(st[i]), 1, 4)
		booted = true
	if opts.has("log"):
		print("ROOM  %s%s" % [level_name, "" if floor_rooms.is_empty() else " (room %d of the %s floor)" % [floor_i + 1, floor_name]])
	CampaignSave.resume_road = false
	CampaignSave.checkpoint(true)
	level = Level.new()
	add_child(level)
	# Summer's, Autumn's and Winter's map labels are layout annotations, including in rooms opened directly (Spring's teach the moves).
	level.load_file("res://levels/%s.txt" % level_name, not season(level_name) in ["summer", "autumn", "winter"] or opts.has("grey"))
	var painted_dir := PaintedRoom.build_dir(level_name) if not opts.has("grey") else ""   # biome1: the painted room, where one is built
	if painted_dir != "":
		var pr := PaintedRoom.new()
		add_child(pr)
		pr.load_room(painted_dir)
		_painted_room = pr
		level.painted = true     # biome1: its blocks under the painting are not drawn
		level.water_art = not pr.man.get("water", []).is_empty() or pr.man["layers"].has("backdrop")   # biome1: and its water is painted (a friend's room: in its one painting)
		# The painted Winter pool represents the healing interaction marked N.
		level.friend_art = not pr.friends.is_empty() or level_name == "winter_spring"
	if _painted_enemies():           # biome1: the walk's cast (biome1/cast/<room>.txt) puts Spring's own kinds in a room
		_cast_overlay()

	player = Player.new()
	player.level = level
	player.z_index = 6  # Above the painted room's foreground leaves and enemy sprites.
	player.position = level.start
	if opts.has("review-fire") and floor_rooms.is_empty() and level.markers.has("Y"):
		player.position = level.cell_feet(level.markers["Y"][0] - Vector2i(1, 0))
	elif opts.has("start"):
		var c: PackedStringArray = opts.start.split(",")
		player.position = level.cell_feet(Vector2i(int(c[0]), int(c[1])))
	elif opts.has("rival") and level.markers.has("C") and level.markers.has("a"):   # rival: a few steps before her arena
		player.position = level.cell_feet(Vector2i(level.markers["a"][0]) - Vector2i(3, 0))   # rival
	player.log_events = opts.has("log")
	for ch in str(opts.get("powers", "12345")):
		if ch.is_valid_int() and int(ch) >= 1 and int(ch) <= 5:
			player.powers[POWER_KEYS[int(ch) - 1]] = true
	add_child(player)
	level.props.player = player      # so a held vine is drawn to her hands
	if _painted_room != null:        # biome1: and the painted vine
		_painted_room.player = player
		level.props.hide_vines = not _painted_room.vines.is_empty()
		var paint_biome: String = _painted_room.man.get("biome", "")
		level.props.hide_targets = paint_biome.begins_with("winter")      # the Winter levels thread: its crystals are painted
		if not level.updrafts.is_empty() and paint_biome in ["spring", "spring_under"]:
			level.updraft_art = preload("res://scripts/root_updraft.gd").install(_painted_room, level.updrafts, player, paint_biome == "spring")
		elif not level.updrafts.is_empty() and paint_biome in ["summer", "summer_oak"]:
			var chaff := preload("res://scripts/summer_drift.gd").painted_bits()
			level.updraft_art = preload("res://scripts/root_updraft.gd").install(_painted_room, level.updrafts, player, true, chaff)
	fx = Fx.new()
	fx.z_index = -1
	fx.snow = _painted_room != null and str(_painted_room.man.get("biome", "")).begins_with("winter")
	add_child(fx)
	player.view.read_ahead = level_name == "tutorial"
	fx.connect_player(player)
	if level_name == "tutorial" and _painted_room != null:
		# A small settling puff at her feet also draws the effects material on the
		# opening frame. Its first draw otherwise stalls her first sprint.
		fx.play("heel", player.position, player.facing, 0.55)
	sound = Sound.new()              # 2026-11-23: the sound chat's sounds, her voice and the Spring music
	sound.season = season(level_name)
	add_child(sound)
	add_child(preload("res://scripts/narration.gd").new().setup(self))   # tutorial: a room's spoken lines (notes/lines/<room>.say.txt)
	level.z_index = -2
	player.event.connect(_on_player_event)
	player.event.connect(func(n): _rec_events.append(n))
	player.jumped.connect(func(k): _rec_events.append("jump_" + k))
	player.landed.connect(func(_s, _h): _rec_events.append("land"))
	player.attacked.connect(func(_d): _rec_events.append("attack"))
	player.struck.connect(func(_a, _p): _rec_events.append("hit"))
	player.struck.connect(func(_a, _p): _on_player_event("hit"))
	player.hurt_by.connect(_on_hurt)
	player.respawned.connect(func(): _rec_events.append("respawn"))
	if opts.has("log"):
		player.struck.connect(func(at, pogo): print("HIT   %s at col %.1f row %.1f" % ["pogo" if pogo else "strike", at.x / Level.CELL, at.y / Level.CELL]))

	_install_spell_book()

	load("res://scripts/b1_rewards.gd").thin(level, level_name)   # biome1
	if not opts.has("noenemies"):
		var cells: Array = level.markers.get("s", [])
		cells.sort_custom(func(a, b): return a.x < b.x)
		for c in cells:
			if not _set_tutorial_guard("shade", c):
				_spawn_shade(c, false)
		total_enemies = cells.size()
		var fcells: Array = level.fish_at.duplicate()
		fcells.sort_custom(func(m, n): return m.x < n.x)
		for c in fcells:
			var f := Fish.new()
			f.level = level
			f.player = player
			f.idx = fishes.size()
			f.position = Vector2((c.x + 0.5) * Level.CELL, (c.y + 0.5) * Level.CELL)
			add_child(f)
			fishes.append(f)
		for k in ["a", "b", "c", "d"]:           # an encounter room's waves
			if level.markers.has(k) and not level.markers.has("C"):   # on a rival's level "a" is where her arena starts
				var w: Array = level.markers[k]
				w.sort_custom(func(a, b): return a.x < b.x)
				waves.append(w)
				total_enemies += w.size()
		for c in level.markers.get("C", []):     # the champion
			var ch := Champion.new()
			ch.level = level
			ch.player = player
			ch.position = level.cell_feet(c)
			_add_big(ch)
		for c in level.markers.get("K", []):     # the boss: the room's own (scripts/bosses/<room>.gd), else the grey one
			if ResourceLoader.exists("res://scripts/bosses/%s.gd" % level_name):
				_add_big(load("res://scripts/bosses/%s.gd" % level_name).make(self, c))
				continue
			var b := Boss.new()
			b.level = level
			b.player = player
			b.floor_y = level.cell_feet(c).y
			b.arena = _arena_rect(c)
			_add_big(b)
		for c in level.markers.get("k", []):     # biome1: Spring's boss, the painted sleeping bear (scripts/b1_bear.gd)
			_add_big(load("res://scripts/b1_bear.gd").make(self, c))
		for sp in level.spawns:                  # header lines: a kind of enemy, there from the start or in a wave
			total_enemies += 1
			if int(sp.wave) <= 0:
				if not _set_tutorial_guard(str(sp.kind), sp.cell):
					_spawn_kind(str(sp.kind), sp.cell, false)
			else:
				while waves.size() < int(sp.wave):
					waves.append([])
				waves[int(sp.wave) - 1].append(sp)
		if not floor_rooms.is_empty() and _b1_entry().has("wmax") and str(_b1_entry().level) == level_name:
			waves.resize(mini(waves.size(), int(_b1_entry().wmax)))   # biome1: the first fork's wave room has two waves
		fight = not waves.is_empty() or not bigs.is_empty() or not level.locks.is_empty()
		for h in level.holds:
			h.generate = level_name != "tutorial"
			h.waves_left = 2 if season(level_name) == "winter" else 1
			for rival in bigs:
				if rival is Champion and level.markers.has("a") and rival.position.x > h.x0 and rival.position.x < h.rect.position.x:
					var ax: float = level.markers["a"][0].x * Level.CELL
					rival.arena = Rect2(ax, level.bounds.position.y, h.rect.position.x - ax, level.bounds.size.y)
					h.live = [rival]
					h.generate = false
					break
		for am in level.ambushes:
			if _set_tutorial_guard(str(am.kind), am.cell):
				total_enemies += 1
		if level_name == "tutorial" and _painted_enemies():
			_warm_tutorial_guards.call_deferred()

	cam = Cam.new()
	cam.process_callback = Camera2D.CAMERA2D_PROCESS_PHYSICS
	cam.player = player
	cam.rooms = level.rooms
	add_child(cam)
	cam.make_current()
	if opts.has("zoom"):                 # --zoom 2: the camera closer in, for a clip of her pictures at twice the size
		cam.zoom = Vector2.ONE * float(opts.zoom)
	_b1_gate_signs()                 # biome1
	cam.snap()
	fx.cam = cam
	player.respawned.connect(func(): cam.trauma = 0.0)

	hud = Hud.new()
	add_child(hud)
	b1_rew = load("res://scripts/b1_rewards.gd").make(self)   # biome1: coin, cinders, drops, chests, goods
	load("res://ui/ui.gd").make(self)   # ui: every interaction's screen and talk (greybox/ui/ui.gd, notes/ui.md)
	if opts.has("bot"):   # rival: the auto-player cannot press on through a talk (scripts/rival_show.gd); any bot run, 2026-11-27
		add_child(load("res://scripts/rival_show.gd").new())   # rival
	if level.markers.has("Y"):         # 2026-11-25: a season's bonfire room (scripts/border.gd)
		load("res://scripts/border.gd").make(self)
	b1_anim = load("res://scripts/b1_anim.gd").make(self)   # biome1: the room's moving parts (the spring's fountain and ribbons)
	if opts.has("health"):             # biome1 (2026-11-27): --health <n>, to see a heal
		combat.health = float(opts.health)
	if _painted_room != null:          # lighting: the room's light (scripts/lights.gd, notes/lighting.md)
		var lights = load("res://scripts/lights.gd").new()
		add_child(lights)
		lights.setup(self)
		preload("res://scripts/biome1_growth.gd").install(self)
		if level.updraft_art and season(level_name) == "spring":
			for column in level.updrafts:
				sound.place_root_wind(column)
	T.reloaded.connect(hud.flash_corner)
	_powers_changed()
	if opts.has("release") and not B1Release.shown and floor_name != "hearth_practice":   # biome1: the title first (scripts/b1_release.gd)
		B1Release.title(self)
	if opts.has("shots"):              # biome1: every screen of the room saved as the game draws it (scripts/b1_shots.gd)
		var shots = load("res://scripts/b1_shots.gd").new()
		shots.main = self
		shots.dir = str(opts.shots)
		add_child(shots)
	if opts.has("demo"):
		_load_demo(opts.demo)
		hud.help.visible = false
		hud.status.visible = false
	if opts.has("fight"):
		fighter = Bot.new()
	if opts.has("bot"):
		bot = (load("res://scripts/walk_bot.gd") if opts.has("walk") else Bot).new()   # walk bot: --walk plays a whole floor (scripts/walk_bot.gd)
		demo_end = roundi(float(opts.bot) * 60)
		hud.help.visible = false
	get_tree().set_auto_accept_quit(false)
	if CampaignSave.active:
		add_child(preload("res://ui/campaign_menu.gd").new())
	if opts.has("review-fire") and floor_rooms.is_empty() and season(level_name) == "night":
		night_victory.call_deferred()


func _starts_at_storybook() -> bool:
	if OS.has_feature("web") or not FileAccess.file_exists(ProjectSettings.globalize_path("res://").path_join("../hearth/hearth.gd")):
		return false
	if opts.is_empty():
		return true
	return (opts.has("campaign") or opts.has("release")) and opts.get("floor", "spring_walk") == "spring_walk" and opts.keys().all(
		func(key): return key in ["campaign", "release", "floor"])


func campaign_active() -> bool:
	if OS.has_feature("web") or opts.has("bot") or opts.has("demo"):
		return false
	return opts.has("campaign") or (opts.has("release") and floor_name.ends_with("_walk")
			and FileAccess.file_exists(ProjectSettings.globalize_path("res://").path_join("../hearth/hearth.gd")))


func return_from_fire(which: String) -> void:
	_save_played()
	Combat.carry = combat.health
	if which == "night":
		_reset_campaign_walk()
	SeasonVisit.arrive(which)
	get_tree().paused = false
	get_tree().change_scene_to_file("res://scenes/season_hearth.tscn")


## Called by the future final victory, after the sun is rekindled.
func night_victory() -> void:
	if campaign_active() and season(level_name) == "night" and not finished:
		finished = true
		if SeasonVisit.met("night"):
			return_from_fire.call_deferred("night")
			return
		var ui = load("res://ui/ui.gd").me
		ui.talk("night_homecoming", "", func(): return_from_fire.call_deferred("night"))


func _load_floor(which: String, room: int) -> void:
	floor_name = which
	floor_rooms.clear()
	b1_pool.clear()
	b1_deals.clear()
	b1_picks.clear()
	b1_gate = ""
	floor_done = false
	for raw in FileAccess.get_file_as_string("res://floors/%s.txt" % floor_name).split("\n"):
		var w := raw.strip_edges().split(" ", false)
		if w.size() > 0 and not w[0].begins_with(";"):
			# biome1: "upper: <room> <label> | <pays>" then "lower: ..." is a fork: the gate she leaves the
			# level before by picks the room. A plain line may end in "| <pays>" too.
			# biome1 (2026-11-24, Justin's five choices): "fork:" starts a pair kept aside; "deal <upper wave room>
			# <lower wave room> <most waves>" is a place a pair is dealt to (_b1_deal), its "wave" rooms named there.
			if w[0] == "fork:":
				b1_pool.append({})
				continue
			if w[0] == "deal":
				b1_deals.append(floor_rooms.size())
				floor_rooms.append({level = "", label = "", pays = "", waves = [w[1], w[2]], wmax = int(w[3])})
				continue
			var fork := ""
			if w[0] == "upper:" or w[0] == "lower:":
				fork = w[0]
				w = w.slice(1)
			var rest := " ".join(w.slice(1)).split("|")
			var entry := {level = w[0], label = rest[0].strip_edges(), pays = rest[1].strip_edges() if rest.size() > 1 else ""}
			if fork != "" and not b1_pool.is_empty() and b1_pool[-1].size() < 2:
				b1_pool[-1][fork] = entry
			elif fork == "lower:" and not floor_rooms.is_empty():
				floor_rooms[-1].lower = entry
			else:
				floor_rooms.append(entry)
	_b1_deal()
	floor_i = clampi(room - 1, 0, floor_rooms.size() - 1)


const SEASON_SPELLS := {
	spring = ["spring_seed", "thorn"],
	summer = ["summer_gust", "gust"],
	winter = ["winter_icicle", "icicle"],
	night = ["night_arrow", "shadow_arrow"],
}


func _install_spell_book() -> void:
	var home := ""
	if campaign_active():
		var bearer := SeasonVisit.chosen_bearer()
		if bearer != "autumn":
			home = bearer
	else:
		if floor_name.ends_with("_walk"):
			home = floor_name.trim_suffix("_walk")
		elif opts.has("walkstart"):
			home = season(level_name)
	var character := "night" if opts.has("night-player") else str(opts.get("character", home))
	spell_bearer = character if SEASON_SPELLS.has(character) else "autumn"
	var selection: Array = SEASON_SPELLS.get(character, [])
	var spells = load("res://scripts/spells.gd")
	if not selection.is_empty():
		spells.spell = selection[1]
		if character != "night":
			player.view.use_painted_pack("res://art/characters/" + character)
	elif character == "autumn":
		spells.spell = "flame"
	combat = (spells if selection.is_empty() else load("res://scripts/" + selection[0] + ".gd")).new()
	add_child(combat)
	combat.setup(self)
	if character == "night":
		combat.equip_for_run()
	elif character == "summer":
		combat.restore_gust_upgrades()
	if starter_spell_pending and campaign_active():
		starter_spell_pending = false
		if SeasonVisit.met("autumn") and CampaignSave.service_unlocked("Almanac-keeper"):
			var starter := Almanac.selected(spell_bearer)
			if not starter.is_empty():
				combat.call(Almanac.SCHOOLS[spell_bearer].add, starter)


func take_road_upgrade(key: String) -> void:
	if combat.call(Almanac.SCHOOLS[spell_bearer].add, key) and campaign_active():
		var err := Almanac.learn(spell_bearer, key)
		if err != OK:
			push_warning("Could not record the spell upgrade: " + error_string(err))


func _reset_run_spells() -> void:
	load("res://scripts/spells.gd").reset_spell()
	if campaign_active():
		starter_spell_pending = true
		# Several bearers can take a turn on one walk. All of their spell upgrades expire together.
		load("res://scripts/spring_seed.gd").run_upgrades.clear()
		load("res://scripts/summer_gust.gd").gust_upgrades.clear()
		load("res://scripts/winter_icicle.gd").icicle_upgrades.clear()
		load("res://scripts/night_arrow.gd").night_upgrades.clear()
	if combat.has_method("reset_season_upgrades"):
		combat.reset_season_upgrades()


func _parse_args() -> Dictionary:
	var out := {}
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k := a[i].trim_prefix("--")
		if i + 1 < a.size() and not a[i + 1].begins_with("--"):
			out[k] = a[i + 1]
			i += 2
		else:
			out[k] = true
			i += 1
	if out.has("rival"):   # rival: --rival [1|2] starts Spring's level 4 (1 spring_04, 2 b1_ledges) just short of her arena
		out.floor = out.get("floor", "spring_walk")   # rival
		out.alt = str(out.rival) if str(out.rival) in ["1", "2"] else out.get("alt", "1")   # rival
	return out


## Demo files: one line per held input, "<start seconds> <action> <hold seconds>", or "x<column> <action> <hold seconds>"
## to press it once her feet pass that column going right ("l<column>" going left; action "-right" lets go; an optional
## fourth number is the earliest second), or "on <event> <action> <hold seconds>" to press it the next time she does
## that (cling, walljump, flap, apex, land, dash, vine, vine_off, ledge, climbed, hit, hurt; each line waits for the one
## before; an optional fifth number is the earliest second it may fire, or "c<column>" the column she must have passed,
## and a sixth waits that long first; "down+attack" presses both); and "end <seconds>".
## "+<seconds> <action> <hold seconds>" is timed from the line before it, whatever kind that was (and a "+" line after
## it from that one), so a run of moves on open ground keeps its spacing when an earlier line is retimed.
## An "on" line cannot fire before the line written above it has: "jump, then at the top of THAT jump..." needs no guard.
func _load_demo(file: String) -> void:
	var prev := {}               # the x or on line a "+" line hangs from; empty after a line with a fixed time
	var prev_tick := 0           # that fixed time, or the ticks since prev fires
	for raw in FileAccess.get_file_as_string("res://" + file).split("\n"):
		var p := raw.strip_edges().split(" ", false)
		if p.size() < 2 or p[0].begins_with(";"):
			continue
		if p[0].begins_with("+"):
			prev_tick += roundi(float(p[0].substr(1)) * 60)
			var h := maxi(1, roundi(float(p[2]) * 60)) if p.size() > 2 else 1
			if prev.is_empty():
				_queue(p[1], prev_tick, h)
			else:
				prev.then.append({offset = prev_tick, action = p[1], hold = h})
			continue
		if p[0] == "on":
			var after := 0
			var after_x := -INF
			if p.size() > 4:
				if p[4].begins_with("c"):       # "c<column>": not before her feet are past that column
					after_x = float(p[4].substr(1)) * Level.CELL
				else:
					after = roundi(float(p[4]) * 60)
			if prev.is_empty():
				after = maxi(after, prev_tick)
			prev = {event = p[1], action = p[2], hold = maxi(1, roundi(float(p[3]) * 60)), after = after, after_x = after_x,
				delay = roundi(float(p[5]) * 60) if p.size() > 5 else 0, then = [], fired_at = -1, needs = prev, needs_offset = prev_tick}
			prev_tick = 0
			demo_on.append(prev)
			continue
		if p[0] == "end":
			demo_end = roundi(float(p[1]) * 60)
			continue
		var hold := maxi(1, roundi(float(p[2]) * 60)) if p.size() > 2 else 1
		if p[0].begins_with("x") or p[0].begins_with("l"):
			prev = {col = float(p[0].substr(1)), action = p[1], hold = hold, left = p[0].begins_with("l"),
				after = roundi(float(p[3]) * 60) if p.size() > 3 else 0, then = [], fired_at = -1}
			prev_tick = 0
			demo_at.append(prev)
			continue
		prev = {}
		prev_tick = roundi(float(p[0]) * 60)
		_queue(p[1], prev_tick, hold)


func _on_player_event(name: String) -> void:
	if fighting:
		return
	if opts.has("log") and name != "apex":
		print("EVENT %s at col %.1f row %.1f t %.2f" % [name, player.position.x / Level.CELL, player.position.y / Level.CELL, tick / 60.0])
	if demo_on.is_empty() or demo_on[0].event != name or tick < demo_on[0].after or player.position.x < demo_on[0].after_x:
		return
	var need: Dictionary = demo_on[0].needs
	if not need.is_empty() and (int(need.fired_at) < 0 or tick < int(need.fired_at) + int(demo_on[0].needs_offset)):
		return                       # the line written above this one has not happened yet
	var a: Dictionary = demo_on.pop_front()
	var at := tick + 1 + int(a.get("delay", 0))
	a.fired_at = at
	_queue(a.action, at, a.hold)
	for n: Dictionary in a.then:
		_queue(n.action, at + int(n.offset), n.hold)


func _crossed(a: Dictionary) -> bool:
	var c: float = a.col * Level.CELL
	if tick < a.after:
		return false
	if a.left:
		return player.position.x <= c and _last_x > c
	return player.position.x >= c and _last_x < c


## Queues presses for "a+b" (both at once); "-a" lets go of a instead.
func _queue(action: String, at: int, hold: int) -> void:
	if action == "bot":            # a script hands a hold to the auto-player; it gives the buttons back when the gate opens
		demo.append({tick = at, action = "bot", down = true, hold = 1})
		demo.sort_custom(func(m, n): return m.tick < n.tick)
		return
	for act in action.split("+"):
		if act.begins_with("-"):
			demo.append({tick = at, action = act.substr(1), down = false, force = true})
		else:
			demo.append({tick = at, action = act, down = true, hold = hold})
			demo.append({tick = at + hold, action = act, down = false})
	demo.sort_custom(func(m, n): return m.tick < n.tick)


## Her state at this step, as the jam's recorder wrote it (the painted scene reads these names), plus this game's.
func _step() -> Dictionary:
	# The camera's own place for THIS step (get_screen_center_position() is a step old where it is read).
	var c: Vector2 = cam.position + cam.offset
	var sh := []
	for s in shades:
		if is_instance_valid(s) and not s.dead:
			sh.append([snappedf(s.position.x, 0.1), snappedf(s.position.y, 0.1), s.state, s.facing])
	var foes := []               # 2026-11-21: every enemy alive, with its kind and health (the brutes were not recorded)
	for e in level.enemies:
		if is_instance_valid(e) and not e.dead:
			foes.append([snappedf(e.position.x, 0.1), snappedf(e.position.y, 0.1), e.get_script().resource_path.get_file().get_basename(), snappedf(float(e.get("hp") if e.get("hp") != null else 0.0), 0.1),
				# 2026-11-22, for the rival's animation chat: what it is doing, how long, and the way it faces (the champion, brutes, painted enemies)
				str(e.NAMES[e.state]) if e.get("NAMES") != null and e.get("state") != null else str(e.get("move") if e.get("move") != null else ""),
				snappedf(float(e.get("state_t") if e.get("state_t") != null else 0.0), 0.001), int(e.get("facing") if e.get("facing") != null else 0)])
	var fi := []
	for f in fishes:
		fi.append([snappedf(f.position.x, 0.1), snappedf(f.position.y, 0.1), f.state, f.dir])
	return {t = snappedf(tick / 60.0, 0.0001), x = snappedf(player.position.x, 0.01), y = snappedf(player.position.y, 0.01),
		vx = snappedf(player.velocity.x, 0.1), vy = snappedf(player.velocity.y, 0.1), floor = player.is_on_floor(),
		crouch = player.crouching, walk = player.walking, squat = player.squat_t > 0.0, landing = player.land_t > 0.0, cling = player.clinging, wall = player.wall,
		dash = player.dash_t > 0.0, attack = player.attack_t > 0.0, adir = [player.attack_dir.x, player.attack_dir.y],
		face = player.facing, hitstop = player.hitstop > 0.0, ev = _rec_events.duplicate(), cam = [snappedf(c.x, 0.1), snappedf(c.y, 0.1)], shake = [snappedf(cam.offset.x, 0.1), snappedf(cam.offset.y, 0.1)],
		ix = player.input_x(), iy = player.input_y(), jump_held = Input.is_action_pressed("jump"), dash_held = Input.is_action_pressed("dash"), attack_held = Input.is_action_pressed("attack"),
		combo = player.combo, combo_t = snappedf(player.combo_t, 0.001), ledge = player.ledge, ledge_t = snappedf(player.ledge_t, 0.001),
		brambles = level.brambles.size(),
		vine = player.vine >= 0, vine_a = snappedf(player.vine_a, 0.0001), vine_r = snappedf(player.vine_r, 0.1),
		vine_at = [level.vines[player.vine].x, level.vines[player.vine].y0] if player.vine >= 0 else [0, 0],
		slope = player.sloping, slope_dir = player.slope_dir, slide = player.rslide,
		glide = player.gliding, dive = player.diving, roll = player.roll_t > 0.0 and player.land_t <= 0.0,
		vault = player.vault_t > 0.0, vault_t = snappedf(player.vault_t, 0.001), vault_at = [player.vault_at.x, player.vault_at.y],
		hurt = player.hurt_t > 0.0, shades = sh, foes = foes, quick = T.quick_on, water = player.in_water, swim = player.in_water,
		wall_squat = player.wsquat_t > 0.0, strike_windup = player.strike_t > 0.0, strike = player.striking,
		charge = player.charge_walk(), flurry = combat.heavy_n, updraft = player.lifted,
		godown = player.godown_t > 0.0, getup = player.getup_t > 0.0, spring = player.spring_t > 0.0 and player.land_t <= 0.0,
		cast_hold = snappedf(maxf(combat.cast_hold, 0.0), 0.001), atk_hold = snappedf(maxf(combat.atk_hold, 0.0), 0.001),
		hp = snappedf(combat.health, 0.1), flames = combat.flames, fish = fi, prizes = prizes_taken,
		lock = player.lock_name if player.lock_t > 0.0 else "", her = [player.view.key, player.view.frame]}


func _physics_process(dt: float) -> void:
	tick += 1
	if fighter != null and not finished and _fight_step():
		if opts.has("record"):
			_record_step()
		sound.step(_rec_events, player, level.enemies)
		_rec_events.clear()
		_after_script(dt)
		return
	if bot != null and not finished and _pilot():   # a boss's or an elite's own auto-player
		pass
	elif bot != null and bot_on:
		bot.step(self)
	elif bot != null:
		if not finished:
			bot.step(self)
		elif demo_end > tick + 110:
			demo_end = tick + 110          # two seconds on the gate, then stop
	if opts.has("record") or (not opts.has("demo") and recorded_steps < PLAYED_MAX):
		_record_step()
	sound.step(_rec_events, player, level.enemies)
	_rec_events.clear()
	while not demo_at.is_empty() and _crossed(demo_at[0]):
		var a: Dictionary = demo_at.pop_front()
		a.fired_at = tick
		_queue(a.action, tick, a.hold)
		for n: Dictionary in a.then:
			_queue(n.action, tick + int(n.offset), n.hold)
	if opts.has("trace") and tick % 6 == 0:
		print("t %.2f col %.1f row %.1f v (%.0f, %.0f)%s%s%s" % [tick / 60.0, player.position.x / Level.CELL, player.position.y / Level.CELL,
			player.velocity.x, player.velocity.y, " glide" if player.gliding else "", " cling" if player.clinging else "", " floor" if player.is_on_floor() else ""])
	while not demo.is_empty() and demo[0].tick <= tick:
		var d: Dictionary = demo.pop_front()
		if d.action == "bot":
			bot = Bot.new()
			bot_on = true
			for act in ["left", "right", "jump", "attack", "cast", "up", "dash"]:
				Input.action_release(act)
				_held_until[act] = tick
			continue
		if d.down:
			if Input.is_action_pressed(d.action) and not _held_until.get(d.action, 0) <= tick:
				# already held: let go for one tick so this counts as a fresh press
				Input.action_release(d.action)
				demo.push_front({tick = tick + 1, action = d.action, down = true, hold = d.hold})
				# the fresh press starts a tick late, so its release must come a tick later too
				demo.append({tick = tick + 1 + int(d.hold), action = d.action, down = false})
				demo.sort_custom(func(m, n): return m.tick < n.tick)
				_held_until[d.action] = tick
				break
			Input.action_press(d.action)
			if opts.has("log"):
				print("PRESS %s at t %.2f col %.1f" % [d.action, tick / 60.0, player.position.x / Level.CELL])
			_held_until[d.action] = tick + d.hold
		elif d.get("force", false) or tick >= _held_until.get(d.action, 0):
			Input.action_release(d.action)
			_held_until[d.action] = tick
	_last_x = player.position.x
	_after_script(dt)


## --fight: true while the auto-player has the buttons. The script stands still meanwhile: its timed lines and
## holds are moved a step later each step, its column and event lines wait.
func _fight_step() -> bool:
	if not fighting:
		if not fighter.fight_wanted(self):
			return false
		fighting = true
		fighter.fight_begin(player.position)
		_fight_saved = []
		for act in ["left", "right", "jump", "attack", "cast", "up", "down", "dash", "walk"]:
			if Input.is_action_pressed(act):
				_fight_saved.append(act)
				Input.action_release(act)
		_rec_events.append("fight")
	for d in demo:
		d.tick += 1
	for k in _held_until:
		_held_until[k] += 1
	demo_end += 1
	if fighter.fight_step(self):
		return true
	fighting = false
	for act in _fight_saved:
		Input.action_press(act)
	_rec_events.append("fight_end")
	return true


func _after_script(dt: float) -> void:
	# the room's clock: from her first move to the exit
	if not running and not finished and (player.input_x() != 0.0 or Input.is_action_pressed("jump") or Input.is_action_pressed("dash")):
		running = true
	if running:
		run_t += dt
	if not finished:
		var b := player.box()
		for r: Rect2 in level.exits:
			if b.intersects(r) and not _way_shut(r.get_center().x):   # 2026-11-28 (Justin: "i can still go through the blocked portal before it opens")
				finished = true
				running = false
				b1_rew.feast()               # the Feast, where nothing shut the way
				if not fight and total_enemies > 0:
					b1_rew.award_wishweight()
				_rec_events.append("exit")
				# a running room ends in two gates: which one she took (the upper is the one higher on the screen)
				if level.exits.size() > 1:
					gate = "upper"
					for o: Rect2 in level.exits:
						if o.position.y < r.position.y:
							gate = "lower"
				b1_gate = gate               # biome1: a fork after this level follows the gate
				if floor_rooms.is_empty() and season(level_name) in ["summer", "autumn"]:
					hud.say("The way is clear.\nPress Start or R to play again.", 600.0)
				elif floor_rooms.is_empty():
					hud.say("Room clear%s   %.1f s     hits taken %d     shades cut down %d of %d\nR runs it again" % ["" if gate == "" else ", by the %s gate" % gate, run_t, hits_taken, kills, total_enemies], 600.0)
				if not floor_rooms.is_empty():
					_next_t = 1.8
				if opts.has("log"):
					print("EXIT  t %.2f s, run %.2f s, hits taken %d, kills %d, gate %s" % [tick / 60.0, run_t, hits_taken, kills, gate])
				break
	hud.clock.text = "%.1f s    hits %d" % [run_t, hits_taken]

	_holds_step(dt)
	_b1_portals_step(dt)             # biome1
	if str(level.friend.get("kind", "")) == "spring":       # in N's column, or over it since the last step: at any height
		var dx: float = player.position.x - level.friend.pos.x
		if absf(dx) < Level.CELL * 0.5 or dx * _spring_dx < 0.0:
			b1_rew.spring_heal()
		_spring_dx = dx
	if not level.friend.is_empty() and not level.friend.met:
		var fd: Vector2 = player.position - level.friend.pos
		if absf(fd.x) < 130.0 and absf(fd.y) < 150.0:
			level.friend.met = true
			_rec_events.append("friend")
			hud.say("%s, the %s\ngives her: %s" % [level.friend.name, level.friend.kind, level.friend.trinket], 6.0)
			b1_rew.met(level.friend)         # biome1: her gift is held, and unlocked for the goblin's market
	for z in level.prizes:
		if not z.taken and player.box().grow(10.0).has_point(z.pos):
			z.taken = true
			prizes_taken += 1
			_rec_events.append("prize")
			fx.puff(z.pos, 10, Vector2(0, -1), 240.0, 10.0, Color(0.98, 0.82, 0.3))
			hud.say("A prize   (%d of %d)" % [prizes_taken, level.prizes.size()], 1.5)
			level.queue_redraw()
	# an encounter room: a wave comes only when the last one is defeated (Justin, 2026-11-14); the way out is locked
	# until every wave, the champion or the boss is down
	if fight and not cleared and not combat.out:   # once she is out nothing clears; under --walkon the room is already left
		var alive := 0
		for sh in wave_live:
			if Level.still_fighting(sh):
				alive += 1
		if alive == 0 and wave_t < 0.0 and wave_i + 1 < waves.size():
			wave_t = float(T.v.get("wave_warn", 0.9))
			for c in waves[wave_i + 1]:          # dark smoke where each will appear
				fx.puff(level.cell_feet(c.cell if c is Dictionary else c) + Vector2(0, -30), 12, Vector2(0, -1), 170.0, 11.0, Color(0.3, 0.17, 0.5))
			_rec_events.append("wave_warn")
		if wave_t >= 0.0:
			wave_t -= dt
			if wave_t < 0.0:
				wave_i += 1
				wave_live.clear()
				for c in waves[wave_i]:
					wave_live.append(_spawn_kind(str(c.kind), c.cell, true) if c is Dictionary else _spawn_shade(c, true))
				alive = wave_live.size()
				_rec_events.append("wave")
				hud.say("Wave %d of %d" % [wave_i + 1, waves.size()], 1.5)
		if alive == 0 and wave_t < 0.0 and wave_i + 1 >= waves.size() and not level.enemies.any(Level.still_fighting):
			cleared = true
			level.unlock()
			_b1_pay()                        # biome1: what the room's gate promised
			b1_rew.cleared()                 # biome1: the last wave's coin, the elite's cinders
			_rec_events.append("cleared")
			hud.say("The way is open", 2.5)
			if opts.has("log"):
				print("CLEAR t %.2f s, hits taken %d" % [tick / 60.0, hits_taken])
	hud.set_combat(combat.health, combat.max_health(), combat.flames, combat.max_flames(), Combat.stats)
	if _out_t >= 0.0:                # she went out: the room starts again, and she is whole
		_out_t -= dt
		if _out_t < 0.0:
			Combat.carry = -1.0
			Combat.relit = false
			if opts.has("release") and not floor_rooms.is_empty() and floor_name != "hearth_practice":   # biome1: a death ends the walk; a new one starts at level 1
				B1Release.card(self, "She has gone out", func() -> void: _b1_new_walk(); _go_room(_b1_first()))
				return
			get_tree().reload_current_scene()
	if _next_t >= 0.0:
		_next_t -= dt
		if _next_t < 0.0:
			floor_t += run_t
			floor_hits += hits_taken
			Combat.carry = combat.health         # on a floor she takes her health with her to the next room
			if level_name == "tutorial":         # biome1 (Justin, 2026-11-24: "yes"): the walk starts whole after the practice
				Combat.carry = -1.0
			if floor_name == "hearth_practice":
				SeasonVisit.complete_practice()
				Combat.relit = false
				get_tree().change_scene_to_file.call_deferred("res://scenes/season_hearth.tscn")
				return
			_go_room(floor_i + 1)

	if opts.has("out-at") and tick == roundi(float(opts["out-at"]) * 60) and not combat.out:
		combat.on_hurt(combat.health + 1.0, null)   # 2026-11-27, a test for her painted defeat: she goes out here (clip.py: LF_OUT_AT=<s>)
	if opts.has("quit-at") and tick >= roundi(float(opts["quit-at"]) * 60):
		_save_played()
		get_tree().quit()
	if demo_end > 0 and tick >= demo_end:
		if opts.has("record"):
			_write(str(opts.record))
		get_tree().quit()


## Keep short blocks of replay JSON so a long playtest doesn't retain a dictionary
## and all of its enemy and animation arrays for every physics tick.
func _record_step() -> void:
	pending_steps.append(JSON.stringify(_step()))
	recorded_steps += 1
	if pending_steps.size() == 32:
		var bytes := ",".join(pending_steps).to_utf8_buffer()
		replay_chunks.append({raw_size = bytes.size(), data = bytes.compress()})
		pending_steps.clear()


func _write(file: String) -> void:
	var f := FileAccess.open(file, FileAccess.WRITE)
	if f == null:
		print("could not write " + file)
		return
	var header := JSON.stringify({cell = Level.CELL, level = level_name, cols = level.cols, rows = level.rows,
		run_speed = T.v.run_speed, finished = finished, run_t = snappedf(run_t, 0.01), hits_taken = hits_taken, kills = kills,
		shades = total_enemies, gate = gate, fight = fight, cleared = cleared, stats = Combat.stats, outs = Combat.outs})
	f.store_string(header.trim_suffix("}") + ",\"frames\":[")
	for i in replay_chunks.size():
		if i > 0:
			f.store_string(",")
		var chunk := replay_chunks[i]
		f.store_buffer(chunk.data.decompress(chunk.raw_size))
	if not pending_steps.is_empty():
		if not replay_chunks.is_empty():
			f.store_string(",")
		f.store_string(",".join(pending_steps))
	f.store_string("]}")
	f.close()
	print("recorded %d steps to %s" % [recorded_steps, file])


## A run by hand is kept in out/played/, so "it felt wrong at the wall" can be looked at step by step afterwards.
func _save_played() -> void:
	if _saved or opts.has("demo") or opts.has("review-fire") or opts.has("record") or recorded_steps < 120:
		return
	_saved = true
	var dir := ProjectSettings.globalize_path("res://out/played")
	DirAccess.make_dir_recursive_absolute(dir)
	var d := Time.get_datetime_dict_from_system()
	_write("%s/%s_%04d%02d%02d-%02d%02d%02d.json" % [dir, level_name, d.year, d.month, d.day, d.hour, d.minute, d.second])


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_save_played()
		get_tree().quit()


func _unhandled_input(e: InputEvent) -> void:
	if e.is_action_pressed("quit"):
		if CampaignSave.active:
			return
		_save_played()
		get_tree().quit()
	elif e.is_action_pressed("fullscreen"):
		var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif e.is_action_pressed("restart"):
		if CampaignSave.active and e is InputEventJoypadButton and e.button_index == JOY_BUTTON_START:
			return
		_save_played()
		Combat.carry = -1.0          # the room again, whole
		Combat.relit = false
		if floor_done:               # the floor is finished: R starts it again from its first room
			floor_done = false
			Combat.b1_more = 0.0         # biome1: a new walk: no hearts, no friends met, no draws
			b1_rew.new_walk()            # biome1: and no coin
			_reset_run_spells()
			b1_met = []
			b1_picks = {}
			_b1_deal()                   # biome1: the forks in a new order
			floor_i = 0
			floor_t = 0.0
			floor_hits = 0
		get_tree().reload_current_scene()
	elif e.is_action_pressed("stat1"):
		_raise(0)
	elif e.is_action_pressed("stat2"):
		_raise(1)
	elif e.is_action_pressed("stat3"):
		_raise(2)
	elif e.is_action_pressed("stat4"):
		_raise(3)
	elif e.is_action_pressed("stat_next"):
		stat_sel = (stat_sel + 1) % 4
		hud.say("%s: the right stick's click raises it" % str(Combat.ORDER[stat_sel]).capitalize(), 2.0)
	elif e.is_action_pressed("stat_up"):
		_raise(stat_sel)
	elif e.is_action_pressed("next_room") and not floor_rooms.is_empty():
		_go_room(floor_i + 1)
	elif e.is_action_pressed("prev_room") and not floor_rooms.is_empty():
		_go_room(floor_i - 1)
	elif e.is_action_pressed("feel"):
		T.set_quick(not T.quick_on)
		_powers_changed()
		hud.say("Feel: %s" % ("QUICK (a short gather, landings keep her speed)" if T.quick_on else "AS THE JAM LEFT IT (she gathers before a jump and a landing holds her)"), 3.0)
	elif e.is_action_pressed("her_art"):
		player.view.toggle()
		hud.say("Her pictures: %s" % ("on (painted where painted, grey 3D cells elsewhere)" if player.view.painted else "off (the capsule)"), 3.0)
	elif e.is_action_pressed("help"):
		hud.toggle_help()
	elif e.is_action_pressed("power_all"):
		var any_off := player.power_count() < POWER_KEYS.size()
		for k in POWER_KEYS:
			player.powers[k] = any_off
		_powers_changed()
	else:
		for i in POWER_KEYS.size():
			if e.is_action_pressed("power%d" % (i + 1)):
				player.powers[POWER_KEYS[i]] = not player.powers[POWER_KEYS[i]]
				_powers_changed()
				hud.say("%s %s" % [POWER_NAMES[POWER_KEYS[i]], "on" if player.powers[POWER_KEYS[i]] else "off"], 1.5)


## A way out at x is shut: the room's fight is not won (its locks stand), or a hold gate before it has not opened.
func _way_shut(x: float) -> bool:
	return not level.locks.is_empty() or level.holds.any(func(h): return not h.open and h.rect.position.x < x)


## Decode the upcoming guards a few frames at a time during the movement lessons.
var _guard_read_task := -1


func _exit_tree() -> void:
	if _guard_read_task != -1:
		WorkerThreadPool.wait_for_task_completion(_guard_read_task)
		_guard_read_task = -1


func _warm_tutorial_guards() -> void:
	var kinds := {}
	for gate_data in level.holds:
		for guard in gate_data.ambush:
			var kind: String = guard.kind
			kinds["great" if kind == "armoured" else kind] = true
	for kind in kinds:
		if not PaintedEnemy.accepted(kind):
			continue
		var frames := PaintedEnemy.prepare_set(kind)
		while not frames.pending.is_empty():
			var count := mini(8, frames.pending.size())
			var paths: Array[String] = []
			for i in count:
				var path: String = frames.pending[-1 - i][1]
				if not frames.files.has(path) and not paths.has(path):
					paths.append(path)
			var decoded := {}
			if not paths.is_empty():
				_guard_read_task = WorkerThreadPool.add_task(PaintedEnemy.read_frames.bind(paths, decoded))
				while not WorkerThreadPool.is_task_completed(_guard_read_task):
					await get_tree().process_frame
				WorkerThreadPool.wait_for_task_completion(_guard_read_task)
				_guard_read_task = -1
			var until := Time.get_ticks_usec() + 1500
			for i in count:
				if frames.pending.is_empty():
					break  # a guard spawned while the worker was reading this batch
				PaintedEnemy.load_next_frame(frames, decoded)
				if Time.get_ticks_usec() >= until:
					await get_tree().process_frame
					until = Time.get_ticks_usec() + 1500


## Keep each lesson's shadows in their authored positions and visible from the approach.
func _set_tutorial_guard(kind: String, cell: Vector2i) -> bool:
	if level_name != "tutorial":
		return false
	var x := level.cell_feet(cell).x
	for h in level.holds:
		if x >= h.x0 and x < h.rect.position.x:
			h.ambush.append({kind = kind, cell = cell})
			h.trigger = maxf(h.x0, minf(h.trigger, x - 480.0))
			return true
	return false


## Pick one uninterrupted stretch of floor on her side of the gate, close to her approach height.
## This keeps a wave together at a cliff, in a low crawl and above a second route under a ledge.
## A gate's wave by season: notes/shade-plan.md (Justin, 2026-12-01: "Yes, use this order"). The lists are lf-autumn's
## reading of it; a kind named more than once comes more often (lf-preview's pick).
const GATE_SHADES := {
	spring = ["shade", "shade", "shade", "drift"],
	summer = ["shade", "drift", "long", "burrow"],
	autumn = ["long", "long", "long", "burrow", "burrow", "burrow", "drift"],
	winter = ["long", "burrow", "hook", "snuff"],  # Lying shades teach the downward strike on the road; compulsory gates use mobile guards.
	night = ["snuff", "lying", "hook"],
}


## Room for this kind at a cell of a stretch so many cells wide.
func _b1_gate_fits(kind: String, x: int, y: int, width: int) -> bool:
	if kind in ["shade", "snuff"]:
		return true
	if kind in ["drift", "long"]:
		return width >= 8 and _headroom(x, y) >= 5
	if kind == "spit":                   # it hovers 110 px up and shoots from 820: open air, no thorns 14 columns either side
		if _headroom(x, y) < 5:
			return false
		for dx in range(-14, 15):
			for row in level.rows:
				if level.at(x + dx, row) == "^":
					return false
		return true
	var solid := 1                       # burrow, hook, lying: eight cells of solid ground, no thorns within eight
	for d in [-1, 1]:
		var at: int = x + d
		while level.at(at, y + 1) == "#" and _headroom(at, y) >= 3:
			solid += 1
			at += d
	if level.at(x, y + 1) != "#" or solid < 8:
		return false
	for dx in range(-8, 9):
		for dy in range(-8, 9):
			if level.at(x + dx, y + dy) == "^":
				return false
	return true


func _b1_gate_wave(h: Dictionary) -> Array:
	var gx := floori(h.rect.position.x / Level.CELL)
	var foot := roundi(h.rect.end.y / Level.CELL) - 1
	var first_x := maxi(1 + floori(h.x0 / Level.CELL), gx - 17)
	var hero := player.position / Level.CELL
	var best := Rect2i()
	var best_cost := INF
	for y in range(maxi(2, foot - 10), mini(level.rows - 1, foot + 6)):
		var start := first_x
		for x in range(first_x, gx + 1):
			if x < gx and level.at(x, y + 1) in ["#", "-"] and _headroom(x, y) >= 3:
				continue
			var width := x - start
			if width > 0:
				var dx := absf(hero.x - clampf(hero.x, start + 0.5, x - 0.5))
				var cost := dx + 1.75 * absf(hero.y - (y + 1)) - 0.35 * mini(width, 10)
				if cost < best_cost:
					best_cost = cost
					best = Rect2i(start, y, width, 1)
			start = x + 1
	var wave: Array = []
	var now := season(level_name)
	var count := mini(3 if now == "winter" else 4, ceili(best.size.x / 3.0))
	for i in count:
		var x := best.position.x + floori((i + 0.5) * best.size.x / count)
		var y := best.position.y
		var kinds: Array = GATE_SHADES[now].filter(func(k): return _b1_gate_fits(k, x, y, best.size.x))
		if now == "winter":
			# Introduce the hook and snuffer along the road first, and limit hooks per wave.
			var stage := level_name.get_slice("_", 1).to_int()
			var can_hook := stage >= 2 and not wave.any(func(guard): return guard.kind == "hook")
			kinds = kinds.filter(func(k): return (k != "hook" or can_hook) and (k != "snuff" or stage >= 3))
			if kinds.is_empty():
				kinds = ["snuff"]       # a mobile fallback for short shelves
		if i == 2 and now in ["summer", "autumn"] and _b1_gate_fits("long", x, y, best.size.x):
			kinds = ["long", "brute"]
		if not kinds.is_empty():             # none fits: one enemy fewer
			wave.append({kind = kinds.pick_random(), cell = Vector2i(x, y)})
	# the flying shooter (Justin: "yes add it"): Autumn, from level 3's gate on, about one wave in four, one at most (lf-autumn)
	if season(level_name) == "autumn" and level_name.get_slice("_", 1).to_int() >= 3 and randf() < 0.25:
		var room_for: Array = wave.filter(func(a): return _b1_gate_fits("spit", a.cell.x, a.cell.y, best.size.x))
		if not room_for.is_empty():
			room_for.pick_random().kind = "spit"
	return wave


func _headroom(x: int, y: int) -> int:
	var height := 0
	while height < 5 and level.at(x, y - height) not in ["#", "-", "^", "B", "V", "G", "H", "L", "~", "<", ">"]:
		height += 1
	return height


func _holds_step(dt: float) -> void:
	for h in level.holds:
		if h.open or h.live.any(Level.still_fighting):
			continue
		if h.generate or not h.ambush.is_empty():
			if h.warn < 0.0:
				if player.position.x < h.trigger or player.position.x > h.rect.end.x + Level.CELL:
					continue
				if h.generate:
					h.ambush = _b1_gate_wave(h)
					total_enemies += h.ambush.size()
					h.waves_left -= 1
					h.generate = h.waves_left > 0 and not h.ambush.is_empty()
				h.warn = float(T.v.get("wave_warn", 0.9))
				for am in h.ambush:
					fx.puff(level.cell_feet(am.cell) + Vector2(0, -30), 12, Vector2(0, -1), 170.0, 11.0, Color(0.3, 0.17, 0.5))
				_rec_events.append("ambush_warn")
				_on_player_event("ambush_warn")
			else:
				h.warn -= dt
				if h.warn < 0.0:
					h.live = []
					for am in h.ambush:
						h.live.append(_spawn_kind(str(am.kind), am.cell, true))
					h.ambush = []
					_rec_events.append("ambush")
			continue
		level.open_hold(h)
		_rec_events.append("hold_open")
		if not h.get("portal_cover", false):
			hud.say("The way opens", 1.5)
		if bot_on:
			bot_on = false
			for act in ["left", "right", "jump", "attack", "cast", "up", "dash"]:
				Input.action_release(act)
				_held_until[act] = tick
			bot = null
		_on_player_event("hold_open")


func _on_hurt(_from_x: float) -> void:
	hits_taken += 1
	fx.shake(0.3)
	fx.puff(player.position + Vector2(0, -70), 8, Vector2(0, -1), 300.0, 12.0, Color(1.0, 0.45, 0.3))
	if opts.has("log"):
		print("HURT  at col %.1f, t %.2f" % [player.position.x / Level.CELL, tick / 60.0])


func _spawn_shade(c: Vector2i, grace: bool) -> Node:
	if _painted_enemies() and PaintedEnemy.accepted("shade"):   # biome1: the painted small shade in place of the block
		var ps := _spawn_painted("shade", c)
		ps.awake = grace             # one that arrives in a wave or an ambush has come for her
		return ps
	var s := Shade.new()
	s.level = level
	s.player = player
	s.idx = shades.size()
	s.position = level.cell_feet(c)
	s.pack = shades
	s.died.connect(_on_shade_died)
	add_child(s)
	if grace:                        # one that has just appeared sits a moment before it can come for her
		s.state = Shade.RECOVER
		s.state_t = 0.0
	shades.append(s)
	level.track_enemy(s)          # the level's own list: a swing takes them out of it
	return s


## Raises one of her four ladders a rank (after 4 it goes back to 1), and says what the rank gives.
func _raise(i: int) -> void:
	var s: String = Combat.ORDER[i]
	var r: int = int(Combat.stats[s]) % 4 + 1
	combat.set_rank(s, r)
	hud.say("%s rank %d: %s" % [s.capitalize(), r, Combat.WHAT[s][r - 1]], 3.5)


func _reset_campaign_walk() -> void:
	b1_rew.starts = ""
	_b1_new_walk(false)
	Combat.carry = -1.0
	Combat.relit = false
	for attribute in Combat.ORDER:
		Combat.stats[attribute] = 1


func on_out() -> void:
	player.frozen = 10.0
	if campaign_active():
		finished = true
		set_physics_process(false)
		set_process_unhandled_input(false)
		b1_rew.set_process(false)
		var ui = load("res://ui/ui.gd").me
		if is_instance_valid(ui):
			ui.hide()
			ui.set_process(false)
		hud.hide()
		_reset_campaign_walk()
		SeasonVisit.fall(Combat.outs)
		var curtain := CanvasLayer.new()
		curtain.layer = 100
		add_child(curtain)
		var shade := ColorRect.new()
		shade.color = Color(0, 0, 0, 0)
		curtain.add_child(shade)
		shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var transition := create_tween()
		transition.tween_interval(1.45)
		transition.tween_property(shade, "color", Color.BLACK, 0.85)
		transition.tween_callback(func(): get_tree().change_scene_to_file.call_deferred("res://scenes/season_hearth.tscn"))
		return
	_out_t = 2.4
	if opts.has("record") and demo_end > 0:     # a recorded run ends where she goes out; it does not start the room again
		demo_end = mini(demo_end, tick + 60)
		_out_t = 100.0
	if not opts.has("release"):   # biome1: in a release run her death's card says it (scripts/b1_release.gd)
		hud.say("Her flame goes out.", 3.0)
	if opts.has("log"):
		print("OUT   t %.2f s" % (tick / 60.0))


func _spawn_kind(kind: String, c: Vector2i, grace: bool) -> Node:
	if kind.begins_with("swan_"):   # biome1: Spring's elite, the briar swans (scripts/b1_swans.gd)
		return load("res://scripts/b1_swans.gd").make(self, kind, c)
	if kind == "shade":
		return _spawn_shade(c, grace)
	if ResourceLoader.exists("res://scripts/kinds/%s.gd" % kind):   # a biome's own kind: it adds and tracks itself, as the swans do
		var own: Node = load("res://scripts/kinds/%s.gd" % kind).make(self, kind, c)
		if "awake" in own:
			own.awake = grace
		return own
	if (PaintedEnemy.accepted(kind) and kind != "great") or (kind in ["brute", "armoured"] and _painted_enemies() and PaintedEnemy.accepted("great")):   # biome1: painted kinds; a big shade is the great shade
		var pe := _spawn_painted("great" if kind in ["brute", "armoured"] else kind, c)
		pe.armour = kind == "armoured"
		pe.awake = grace
		return pe
	var b := Brute.new()
	b.level = level
	b.player = player
	b.armour = kind == "armoured"
	b.position = level.cell_feet(c)
	b.died.connect(_on_shade_died)
	add_child(b)
	if grace:
		b.state = Brute.RECOVER
	level.track_enemy(b)
	return b


func _pilot() -> bool:
	if not bigs.is_empty() and is_instance_valid(bigs[0]) and bigs[0].has_method("pilot"):   # the rival frees herself once beaten
		return bigs[0].pilot(self)
	for e in level.enemies:
		if is_instance_valid(e) and not e.dead and e.has_method("pilot"):
			return e.pilot(self)
	return false


func _add_big(b: Node) -> void:
	b.died.connect(_on_big_died)
	add_child(b)
	bigs.append(b)
	level.track_enemy(b)
	total_enemies += 1


## The inside of the room around a cell: out to the walls either side and up to the ceiling.
func _arena_rect(c: Vector2i) -> Rect2:
	var x0 := c.x
	var x1 := c.x
	var y0 := c.y
	while x0 > 0 and not (level.at(x0 - 1, c.y) in "#L"):
		x0 -= 1
	while x1 < level.cols - 1 and not (level.at(x1 + 1, c.y) in "#L"):
		x1 += 1
	while y0 > 0 and level.at(c.x, y0 - 1) != "#":
		y0 -= 1
	return Rect2(x0 * Level.CELL, y0 * Level.CELL, (x1 - x0 + 1) * Level.CELL, (c.y + 1 - y0) * Level.CELL)


## biome1: a new walk: no hearts, coin, trinkets, boons or friends met, the spell she set out with, the forks dealt again.
func _b1_new_walk(equip_now := true) -> void:
	CampaignSave.clear_room_rewards()
	Combat.b1_more = 0.0
	Combat.last_ember_spent = false
	b1_rew.new_walk()
	if equip_now and floor_name == "spring_walk" and not opts.has("freshwalk"):
		b1_rew.equip_starter()
	_reset_run_spells()
	b1_met = []
	b1_picks = {}
	_b1_deal()
	floor_t = 0.0
	floor_hits = 0


## biome1: a new walk's first room: level 1, past the tutorial.
func _b1_first() -> int:
	return 1 if str(floor_rooms[0].level) == "tutorial" else 0


## On a floor: load its room number i (from 0), or say the floor is done.
func _go_room(i: int) -> void:
	if finished and b1_rew.spring_healed and b1_anim != null:
		b1_anim.finish_fountain_heal()
	_save_played()
	if i >= floor_rooms.size() and opts.has("release"):   # biome1: the fire is lit: Spring is done, then the title and a new walk
		B1Release.card(self, "The fire of %s is lit" % season(level_name).capitalize(), func() -> void: B1Release.shown = false; _b1_new_walk(); _go_room(_b1_first()))
		return
	if i >= floor_rooms.size():
		floor_done = true
		_next_t = -1.0
		hud.say("%s floor clear   %.0f s in its rooms   hits taken %d\nR starts it again" % [floor_name.capitalize(), floor_t, floor_hits], 600.0)
		return
	floor_i = maxi(i, 0)
	get_tree().reload_current_scene()


func _on_big_died(at: Vector2) -> void:
	if combat.out and campaign_active():
		return
	if b1_rew.holds("the Farewell Leaf"):
		b1_rew.farewell.call_deferred(at)
	kills += 1
	_rec_events.append("kill")
	fx.shake(0.6)
	b1_rew.big(at)                   # biome1: the rival's or the boss's cinders
	# 2026-11-23: the rival kneels and goes into shadow herself (champion.gd), so no burst of squares round her
	if not bigs.any(func(b): return is_instance_valid(b) and b.dead and not b.is_queued_for_deletion()):
		fx.puff(at, 30, Vector2(0, -1), 520.0, 16.0, Color(0.5, 0.3, 0.75))


func _on_shade_died(at: Vector2) -> void:
	if combat.out and campaign_active():
		return
	if b1_rew.holds("the Farewell Leaf"):
		b1_rew.farewell.call_deferred(at)
	kills += 1
	if floor_name != "hearth_practice":
		b1_rew.drop(at)                  # biome1: now and then coin, a small heart or a cinder
	_rec_events.append("kill")
	fx.puff(at, 12, Vector2(0, -1), 340.0, 13.0, Color(0.5, 0.3, 0.75))


func _powers_changed() -> void:
	var off := []
	for k in POWER_KEYS:
		if not player.powers[k]:
			off.append(POWER_NAMES[k])
	var where := ""
	if not floor_rooms.is_empty():
		where = "%s floor, room %d of %d: %s  (N next, B back)        " % [floor_name.capitalize(), floor_i + 1, floor_rooms.size(), floor_rooms[floor_i].label]
	hud.status.text = where + "Feel (F3): %s%s" % ["quick" if T.quick_on else "as the jam left it", "" if off.is_empty() else "        OFF: " + ", ".join(off)]


## biome1: painted enemies in play by hand; the blocks under a script or the auto-player, so the greybox's checked
## runs stay as they were. --painted forces them on, --grey off.
func _painted_enemies() -> bool:
	if opts.has("grey"):
		return false
	return opts.has("painted") or not (opts.has("demo") or opts.has("bot"))


## biome1: an enemy drawn from the enemy chat's painted frames (scripts/painted_enemy.gd).
func _spawn_painted(kind: String, c: Vector2i) -> Node:
	var e := PaintedEnemy.new()
	e.kind = kind
	e.parry_lesson = level_name == "tutorial" and kind == "spitter"
	e.level = level
	e.player = player
	e.position = level.cell_feet(c)
	e.died.connect(_on_shade_died)
	add_child(e)
	level.track_enemy(e)
	return e


## biome1: biome1/cast/<room>.txt, read over the room's own file when painted enemies are on. Lines:
##   drop <col> <row>                     take out the small shade the map stands there
##   spawn <wave> <kind> <col> <row>      as the level header's (kinds: shade brute armoured hedgehog moth spitter great blowball toad)
##   ambush <kind> <col> <row>            as the level header's
func _cast_overlay() -> void:
	var path := "res://biome1/cast/%s.txt" % level_name
	if not FileAccess.file_exists(path):
		return
	for raw in FileAccess.get_file_as_string(path).split("\n"):
		var p := raw.strip_edges().split(" ", false)
		if p.is_empty() or p[0].begins_with(";"):
			continue
		match p[0]:
			"drop":
				var c := Vector2i(int(p[1]), int(p[2]))
				for k in ["s", "a", "b", "c", "d"]:
					if level.markers.has(k):
						level.markers[k].erase(c)
			"spawn":
				level.spawns.append({wave = int(p[1]), kind = p[2], cell = Vector2i(int(p[3]), int(p[4]))})
			"ambush":
				level.ambushes.append({kind = p[1], cell = Vector2i(int(p[2]), int(p[3]))})


## biome1: the floor entry being played: a fork's lower room if she left the last level by its lower gate; a
## "friend_spring" entry draws one of Spring's four friends, one not met this walk first (the run chat's rule).
## biome1: the floor's fork pairs in a new order, one to each "deal" place; a "wave" room there is that place's wave
## room (upper or lower), with at most its count of waves.
## The season a room belongs to: the first season in its name (summer_spring is Summer's); the b1_ rooms are Spring's.
static func season(room: String) -> String:
	for part in room.split("_"):
		if part in SEASONS and not room.begins_with("b1_"):
			return part
	return "spring"


static func _b1_deal() -> void:
	var order := b1_pool.duplicate()
	order.shuffle()
	if order.size() > 1 and str(order[0].get("upper:", {}).get("level", "")).ends_with("_purse"):   # walk bot session, 2026-11-27 (Justin: "the coin and the heal shouldn't be after the first run level ... the heal should be closer to after 2 or 4"): that pair never in the first place
		order.insert(1 + randi() % (order.size() - 1), order.pop_front())   # walk bot session: to the second or third place
	for k in mini(b1_deals.size(), order.size()):
		var at: Dictionary = floor_rooms[b1_deals[k]]
		var pair: Dictionary = order[k]
		var up: Dictionary = pair["upper:"].duplicate()
		var lo: Dictionary = pair["lower:"].duplicate()
		for e in [up, lo]:
			if e.level == "wave":
				e.level = at.waves[0 if e == up else 1]
				e.wmax = at.wmax
		up.lower = lo
		up.waves = at.waves
		up.wmax = at.wmax
		floor_rooms[b1_deals[k]] = up


func _b1_entry() -> Dictionary:
	var e: Dictionary = floor_rooms[floor_i]
	if e.has("lower") and b1_gate == "lower":
		e = e.lower
	return _b1_drawn(floor_i, e)


## biome1: the room drawn for a place of the walk (its "a/b" levels, or one of Spring's friends), drawn once and kept.
## A portal draws it as soon as she sees the doorway (2026-11-26), so it shows the room she will enter.
func _b1_drawn(at: int, e: Dictionary) -> Dictionary:
	var floor_i := at
	if "/" in str(e.level):   # biome1: "a/b" is a place with two levels: one is drawn for the walk (--alt N takes the Nth)
		if not b1_picks.has(floor_i):
			var alts := str(e.level).split("/")
			b1_picks[floor_i] = alts[clampi(int(opts.alt) - 1, 0, alts.size() - 1)] if opts.has("alt") else alts[randi() % alts.size()]
		e = e.duplicate()
		e.level = b1_picks[floor_i]
	if FRIENDS.has(str(e.level)):
		if not b1_picks.has(floor_i):
			var all: Array = FRIENDS[str(e.level)]
			var fresh := all.filter(func(r): return not b1_met.has(r))
			var pool: Array = fresh if not fresh.is_empty() else all
			b1_picks[floor_i] = pool[randi() % pool.size()]
			b1_met.append(b1_picks[floor_i])
		e = e.duplicate()
		e.level = b1_picks[floor_i]
	return e


## biome1: over each gate of a level that ends at a fork, what lies behind it.
## biome1 (2026-11-24, Justin: "portal art and icons for each of the branching room types so we don't have to use
## text"): each gate shows what lies behind it, the level art chat's signs (art/portal): its veil of light, the sign,
## and the arch where the room has no painted gate of its own. A level's own way on has no sign.
func _b1_gate_signs() -> void:
	# biome1 (2026-11-26, Justin, of the grey bars at the swan mere's locked way: "let's drop the block here for
	# something else"): in a painted room a way shut until the room is cleared is the Long Night's briar (Spring's own
	# bramble painting), and it withers away when the room is cleared (_b1_portals_step)
	if _painted_room != null:
		for l in level.locks:
			var br := Sprite2D.new()
			br.texture = ImageTexture.create_from_image(Image.load_from_file("res://art/portal/briar.png"))
			var lr: Rect2 = l.rect.grow_individual(30, 30, 30, 6)   # the whole painting, its own ragged outline round it
			br.scale = lr.size / br.texture.get_size()
			br.position = lr.get_center()
			br.z_index = 1
			add_child(br)
			_b1_briars.append(br)
	var d0: Dictionary = (JSON.parse_string(FileAccess.get_file_as_string("res://art/portal/doors.json")) if _painted_room != null and FileAccess.file_exists("res://art/portal/doors.json") else {}).get("%s_0" % level_name, {})   # walk bot session, 2026-11-27 (Justin: "the briar should block the portal out, it currently floats in a weird place"): over the painted doorway's opening
	if d0.has("box") and _b1_briars.size() == 1:
		var ob := Rect2(float(d0.x) + float(d0.box[0]) * float(d0.w), float(d0.y) + float(d0.box[1]) * float(d0.h),
			(float(d0.box[2]) - float(d0.box[0])) * float(d0.w), (float(d0.box[3]) - float(d0.box[1])) * float(d0.h)).grow_individual(20, 20, 20, 4)
		_b1_briars[0].scale = ob.size / _b1_briars[0].texture.get_size()
		_b1_briars[0].position = ob.get_center()
		level.move_lock(level.locks[0], ob.grow_individual(-20, -20, -20, -4))      # the opening itself (the thorns' ragged edges are see-through); 2026-11-28: its wall with it (it stood unseen blocks before the briar, open above)
	var hearth_exit := level_name == "tutorial" and (floor_name == "hearth_practice" or floor_rooms.is_empty())
	var alone := floor_rooms.is_empty() and level_name.begins_with("friend_summer_")   # opened on its own: its way out still shows, onto level 2
	if level.exits.is_empty() or (not hearth_exit and not alone and floor_i + 1 >= floor_rooms.size()):
		return
	var nxt: Dictionary
	if hearth_exit:
		nxt = {level = "hearth", pays = ""}
	elif alone:
		nxt = {level = "summer_02", pays = ""}
	else:
		nxt = floor_rooms[floor_i + 1]
	var ex: Array = level.exits.duplicate()
	ex.sort_custom(func(a, b): return a.position.y < b.position.y)
	for c in level.get_children():     # the rooms' own words (gate names, notes to the player) are placeholders: on a walk they go
		if c is Label:
			c.queue_free()
	var noise := NoiseTexture2D.new()
	noise.seamless = true
	noise.noise = FastNoiseLite.new()
	var tex := func(f: String) -> Texture2D: return ImageTexture.create_from_image(Image.load_from_file("res://art/portal/" + f))
	# biome1 (2026-11-26, started over: "these portals still don't match the levels artwork ... start over with the
	# portals"). A doorway the room's painter framed (an arch, a stone mouth, a hole) has its opening marked on the
	# painting (art/portal/doors.json and mask_<room>_<k>.png, levels/out/port/portal_doors.py): the portal fills only
	# that, over the play plane and under her, and the frame stays. A doorway with no frame painted stands a veil of
	# light. Its sign is a small plaque over the doorway, never on the opening.
	var doors: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://art/portal/doors.json")) 		if _painted_room != null and FileAccess.file_exists("res://art/portal/doors.json") else {}
	for k in ex.size():
		var e: Dictionary = _b1_drawn(floor_i + 1, nxt.lower if k > 0 and nxt.has("lower") else nxt)
		var lv := str(e.level)
		var pay := str(e.pays)
		var sign := "boss" if lv.begins_with("boss_") else "shop" if lv.ends_with("_market") else "elite" if lv.begins_with("elite_") 			else "friend" if lv.begins_with("friend_") else "healing" if lv.ends_with("_spring") else "heart" if pay.begins_with("a heart") 			else "money" if pay.begins_with("a purse") else "spell" if pay.begins_with("a spell") else ""
		var foot: Vector2 = Vector2(ex[k].get_center().x, ex[k].end.y)
		var d: Dictionary = doors.get("%s_%d" % [level_name, k], {})
		var mid := foot.y - 129.0                     # the middle of the opening, where the sign floats
		if d.has("box") and FileAccess.file_exists("res://art/portal/view_%s.png" % lv):
			var sp := Sprite2D.new()
			sp.texture = tex.call("mask_%s_%d.png" % [level_name, k])
			sp.centered = false
			sp.position = Vector2(d.x, d.y)
			sp.z_as_relative = false
			sp.z_index = -1                           # after the painted play plane (also -1) in the tree: over it, under her
			var m := ShaderMaterial.new()
			m.shader = load("res://shaders/portal.gdshader")
			m.set_shader_parameter("view", tex.call("view_%s.png" % lv))
			m.set_shader_parameter("veil", tex.call("veil.png"))
			m.set_shader_parameter("n", noise)
			m.set_shader_parameter("size", Vector2(d.w, d.h))
			m.set_shader_parameter("box", Vector4(d.box[0], d.box[1], d.box[2], d.box[3]))
			if hearth_exit and not level.holds.is_empty():
				var hold: Dictionary = level.holds.back()
				var door_size := Vector2(d.w, d.h)
				var opening := Rect2(sp.position + Vector2(d.box[0], d.box[1]) * door_size,
						Vector2(d.box[2] - d.box[0], d.box[3] - d.box[1]) * door_size)
				hold.portal_cover = true
				hold.wall = opening
				level.move_lock(hold, opening)
				m.set_shader_parameter("covered", true)
				m.set_shader_parameter("briar", tex.call("briar.png"))
			sp.material = m
			add_child(sp)
			var openness := 0.0 if _way_shut(foot.x) else 1.0
			m.set_shader_parameter("open", openness)
			_b1_portals.append({mat = m, x = foot.x, open = openness})
			mid = float(d.y) + (float(d.box[1]) + float(d.box[3])) * 0.5 * float(d.h)
			foot.x = float(d.x) + (float(d.box[0]) + float(d.box[2])) * 0.5 * float(d.w)
		else:
			for part in ["veil"] + ([] if _painted_room != null or season(level_name) != "spring" else ["gate_spring"]):
				var sp := Sprite2D.new()
				sp.texture = tex.call(part + ".png")
				sp.z_index = 4
				sp.position = foot - Vector2(0, sp.texture.get_height() * 0.5)
				add_child(sp)
		# the prize's sign floating in the middle of the portal (2026-11-26, Justin: "keep the room icons that size, but
		# have them floating in the middle of the portal"); crossed daggers beside it where the way is a fight
		var plaque := ([] if sign == "" else ["icon_" + sign]) + (["icon_wave"] if "wave" in lv else [])
		for i in plaque.size():
			var sp := Sprite2D.new()
			sp.texture = tex.call(plaque[i] + ".png")
			sp.z_index = 4
			sp.scale = Vector2.ONE * (60.0 / 256.0)
			sp.position = Vector2(foot.x + (i - (plaque.size() - 1) * 0.5) * 62.0, mid)
			_b1_floats.append({s = sp, y = mid, p = float(k) * 1.7 + float(i) * 0.6})
			add_child(sp)

## biome1: a portal is dim and cold while its way is held shut (a fight not cleared, a hold gate before it still shut),
## and brightens over half a second as it opens
func _b1_portals_step(dt: float) -> void:
	for f in _b1_floats:                        # a slow bob, 5 px, each sign out of step with the others
		f.s.position.y = f.y + sin(Time.get_ticks_msec() / 1000.0 * 1.3 + f.p) * 5.0
	if level.locks.is_empty():
		for br in _b1_briars:                   # withers: darkens, shrinks into the ground and goes
			br.modulate = br.modulate.lerp(Color(0.4, 0.3, 0.45, 0.0), minf(1.0, dt * 1.5))
			br.scale.y *= 1.0 - minf(1.0, dt * 0.8)
	for p in _b1_portals:
		p.open = move_toward(p.open, 0.0 if _way_shut(p.x) else 1.0, dt * 2.0)
		p.mat.set_shader_parameter("open", p.open)


## biome1: a cleared fight room pays what its gate showed. Only the heart does anything yet (the run chat's
## proposal: 25 more at most, and 25 back); arts, the crest and coin are words until the combat chat writes them.
func _b1_pay() -> void:
	if floor_rooms.is_empty():
		return
	var pays := str(_b1_entry().get("pays", ""))
	if pays == "":
		return
	if pays.begins_with("a spell"):   # ui: the spell offer's card
		load("res://ui/ui.gd").me.spell()
		return
	if pays.begins_with("a heart"):
		Combat.b1_more += float(T.v.get("b1_heart", 25.0))
		combat.heal(float(T.v.get("b1_heart", 25.0)))
	if ("crest" in pays or "boon" in pays) and not b1_rew.has_seasons_boon():   # biome1: the season's one boon, chosen from three
		b1_rew.offer_boon()
		return
	hud.say("She takes: %s" % pays, 4.0)
	if opts.has("log"):
		print("PAY   %s; most health %.0f, health %.0f" % [pays, combat.max_health(), combat.health])
	_rec_events.append("pay")
