extends Node2D
## The fae, drawn from her pictures: the painted pieces that exist, and her grey 3D cells for every move not painted
## yet (art/her/, written by tools/her_art.py from the animation chat's folders). Without that pack, or with
## her_painted=0 in tuning.cfg (F4 in play switches it), she is the old shape: a 135 px capsule with an eye.
## Justin, 2026-11-16, passed on by the heroine animation session: "tell it to make those changes".
##
## Which picture, each game step (the first line that is true):
##   on a vine, a ledge, a wall; dashing, diving, rolling, gliding, vaulting; a swing; just hurt; sliding (a slope,
##   or the running slide); going down, crawling, getting up; the jump's gather; a landing and the spring out of it;
##   in the air (rising, falling); on the ground by her speed: stand, walk, jog, sprint.
## A set that loops (stand, walk, jog, sprint, fall, glide, crawl, a wall, a hang, a slope, a vine) runs on from where
## it last was; any other plays from its first frame and holds its last.
## Painted pieces between two hubs play when she goes from one to the other and nothing else happens meanwhile:
##   stand > jog or sprint   start        the skid (letting go at a sprint)   skid
##   stand > walk            walk_start   walk > stand     walk_stop        the running slide   slide
## The painted cuts, running cuts, jump on the spot and running jump play by their key frames (PIECES below).
## A piece is the PICTURE; what holds her movement is the controller's own (tuning.cfg, [locks] and the times it
## names). A piece is dropped the moment she does something it was not painted for.

const HEIGHT := 135.0     ## her height (170 on 2026-11-18, back to 135 on 11-19)
const RADIUS := 34.0
const FLAME := Color(0.93, 0.42, 0.14)     ## the fire fae's orange
## A painted piece: the frames it plays (begin, end) and the states it may play over (on); or, for a piece painted to
## one recording's timing, the frames that belong to each state (marks: [first, one past the last]): it runs through
## a state's frames, waits on the last if she is in that state longer than it was painted, and skips ahead when she
## leaves it sooner. The frame numbers are the animation chat's (notes/animation-list.md, "For the greybox").
const PIECES := {
	start = {begin = 14, on = ["walk", "jog", "sprint"]},   # po11: she is painted standing to frame 14 and leans into the run from 15 (begin was 0: 14 steps sliding upright);   # 2026-11-18: her Omni start (sprites/astra/tools/piece_to_greybox.py), 24 frames into the jog
	skid = {begin = 0, on = ["sprint", "jog", "walk", "stand"]},   # 2026-11-18: her Omni stop, sprint > skid > settle > stand, 64 frames
	walk_start = {on = ["walk"]},
	walk_stop = {on = ["stand"]},
	## the polished core set (anim3d/out/pieces.json, 2026-11-16), by the parts it names
	slide = {marks = {slide = [6, 95], sprint = [95, 109], jog = [95, 109], stand = [95, 109], walk = [95, 109]}},
	slidecrawl = {marks = {slide = [6, 95], crawl = [95, 117]}, drop = ["crawl"]},
	turn = {begin = 0, map = TURN_MAP, on = ["sprint", "jog", "stand", "walk"]},   # po11: by TURN_MAP below;   # 2026-11-22: the 3D's 35-step turn (skid 0-17, pivot 18-23, push-off 24-34), one frame a step of the game's 34-step turn, into the jog (was cut at 18)
	offedge = {marks = {fall = [22, 30], land = [30, 36], spring = [30, 36], sprint = [30, 36], jog = [30, 36]}, drop = ["fall"]},
	slash1 = {marks = {cut1 = [7, 27], stand = [27, 38]}},
	slash2 = {marks = {cut1 = [7, 27], cut2 = [27, 47], stand = [47, 60]}},
	cuts = {marks = {cut1 = [9, 29], cut2 = [29, 49], cut3 = [49, 93], stand = [93, 100]}},
	fire2_rec = {begin = 21, on = ["cut1", "cut2", "land", "spring", "stand"]},   # 2026-12-01: an air slash that lands: her combo's painted landing, from its touchdown
	run_cuts = {marks = {run_cut1 = [6, 24], run_cut2 = [24, 40], sprint = [40, 44], jog = [40, 44]}},   # 2026-11-26: po24's 44 frames (first cut 10-12, second 36; was [6, 34], [34, 58], [58, 64] of 64);   # 2026-11-18: her upright Omni repaint (anim3d/out/astra/runswings-omni), one frame a game step
	jump = {marks = {squat = [24, 28], rise = [28, 45], fall = [45, 54], land = [54, 66], spring = [54, 66], stand = [58, 72]}, by_vy = true},   # po11: she is painted standing to 27, up 30-42, down 45-51, crouched 54-63, rising 66 on; in the air the frame goes by her speed up or down (was squat 8, rise 12, fall 33, land 50: she rose standing);   # 2026-11-22 (pm8): 72 frames, her whole rise to a stand
	running_jump = {marks = {squat = [7, 11], rise = [11, 36], fall = [36, 53], land = [53, 57], spring = [57, 68], sprint = [57, 68], jog = [57, 68]}},   # spring: the painted rise back into the run (2026-11-18; was [53, 57], so she waited on frame 56)
}
## po11: the turn's frame at each step of the game's turn. Painted: the brake 0-20, standing up turned 21-35, the step
## off 36-47. The game: skid 18 steps, pivot 6, push-off 10. One frame a step she stood upright through the push-off.
const TURN_MAP := [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 21, 23, 26, 28, 31, 33,
	36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47]
const HANG_FROM := 15       ## po11: ledge_hang's frames before this are wrong drawings (0-9) and a back view (12); 72 on likewise
const HANG_TO := 72
const HUBS := ["stand", "walk", "jog", "sprint"]
const SKID_STEPS := 9       ## the skid set: its first 9 frames are the skid, the 20 after them the settle (the 3D's "stop")
const SLOPE_RISE := 5       ## and its last five the rise: the 3D's slide out and the first steps of the sprint it joins
const SLOPE_OUT := 92       ## the slope set: its frames from here are the rise out of the slide into her run
## 2026-11-19 ("Animations the movement needs", notes/greybox.md): states the game now asks for that have no picture
## of their own yet. Until one is painted it shows a held frame of the nearest set: [set, frame] (-1: the set played
## through over the soft landing's time). A painted set of the state's own name in the pack takes over by itself.
const STAND_IN := {top = ["fall", 0], touchdown = ["land", 0], land_soft = ["land", -1], turn_stand = ["stand", 0], skid_jog = ["stand", 0],
	run_spin = ["run_cut", -2]}   # 2026-11-21: -2 = the set one frame a step of the running spin

var facing := 1
var color := FLAME
var tint := Color(1, 1, 1, 1)   ## multiplied in: she flickers after a hit
var low := false                ## on her belly (the crawl): the capsule is drawn lying along the ground

var pack := {}                  ## key -> {n, loop, step, painted}
var painted := false            ## the pack is loaded and switched on
var key := ""                   ## the set showing now
var frame := 0                  ## which of its frames
var shown_painted := false      ## the frame showing is a painted one (not a grey cell)
var piece := ""                 ## a painted piece playing over the state, or ""
var piece_t := 0
var _t := 0                     ## steps in the set that does not loop
var _phase := {}                ## key -> steps a looping set has run
var _last := ""
var _loop_was := ""             ## the painted cycle shown last step, and its frame (2026-11-18: her.json "match")
var _loop_frame := 0
var _lock_last := ""
var _tex := {}
var read_ahead := false
var _pose_task := -1
var _pose_batch := {}
var _prepared_poses := {}
var _dir := ""
var _dash_air := false          ## the dash showing began in the air
var _dash_last := 0.0
var _cling_n := 0               ## steps on this wall (its first ones are the catch)
var _land_from := -1             ## the landing's frame press 1 began on: her dagger is still out
var _cast_air := false           ## the cast showing began in the air: it ends on her landing
var _air := ""                  ## a set that plays over the rise and fall: wall_jump, kickup, djump
var _flaps_last := 0
var _xf_tx: Texture2D = null    ## 2026-11-27 (Justin: "a harsh transition from whatever she was doing before the stand to the stand"): her last drawing before the stand, fading out over it
var _xf_f := 1.0
var _xf_sole := 0.0
var _xf_n := 0
const XF_STEPS := 8
var _drawn_tx: Texture2D = null   ## the drawing shown last, its set and frame, its facing and its sole offset
var _drawn_key := ""
var _drawn_frame := 0
var _drawn_f := 1.0
var _drawn_sole := 0.0
var _up_t := 0                  ## frames of land_up shown (2026-11-27: her painted rise out of a landing's crouch, before the stand)
## 2026-11-28 (Justin: "weird rocking on the vines"): her drawing on a vine is the swing's angle, as in the 3D
## (fae_take.gd _vine_pose), not a clock. her.json vine "from": the first frame's angle ahead of straight down, degrees,
## "by": degrees a frame. The picture is turned from its frame's angle to the angle the vine is seen at, her hands on it.
const VINE_LAG := 0.12          ## her pose is this many seconds of the vine's turning behind it: her legs trail
const VINE_HIPS := 76.0         ## her hips above her point in the pack's vine frames (the cells are centred on them)
var vine_face := 1              ## the way she faced when she caught it, kept for the whole swing
var _vine_frame := 0
var _vine_rot := 0.0
var _water_n := 0               ## steps she has been in the water (2026-11-27: her painted fall in plays its 34 first)
## 2026-11-19 (Justin: "there seems to be some misalignment of animation and the game here with positioning ...
## during the attack sequence she seems to float"): where each painted frame puts her soles and hands, from
## tools/pack_measure.py (art/her/measure.json). Her pieces were steadied by her trunk, so in a landing's crouch, a swing
## or the crawl her soles sit up to 47 px over the point the game puts on the floor. On the ground the picture is set
## down by its own soles: frame by frame for a held move, by the set's lowest for a run (its strides keep their lift).
var measure := {}
const SOLES_BY_SET := ["run_cuts", "run_cut", "vault"]   # po11: the turn is set down frame by frame (its brake stood 9 px up)
const SOLES_FREE := ["fire1", "fire2", "fire3", "fire_f", "fire1_rec", "fire2_rec", "flurry", "charge", "charge_walk", "stand", "walk", "jog", "sprint", "slope", "ledge_up", "ledge_hang", "wall", "wall_catch", "wall_coil", "start", "skid", "turn"]   # 2026-11-26: start, skid, turn placed by their feet on the 3D's in the pack (seated each frame, her mid-stride drawings dropped her 10 px: "the sprite bounces")
var sole_fix := 0.0
var _set_low := {}
var _finer_last := ""
var _finer_t := 0
var _turn_to := 1              ## the way a turn at a run ends up facing
var _sp_last := 0.0            ## her ground speed last step, with its sign
var _plain_last := false       ## last step she was plainly on the ground (no squat, landing or crawl)
var _settle := false           ## the skid piece is in its settle
var _walked := false           ## the walk she is in is a held walk (not a run slowing through walking speed)
var _glide_t := 0              ## steps the glide has shown: its first ones are the opening (glide_open)
var _vy0 := 1.0                ## the fastest she has risen in the jump piece playing
var _out := ""                 ## a ground set played out after its state ends: the slope's rise into her run


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	use_painted_pack("res://art/her")


func use_painted_pack(directory: String) -> void:
	_finish_pose_read()
	_prepared_poses.clear()
	_dir = ProjectSettings.globalize_path(directory)
	pack.clear()
	measure.clear()
	_tex.clear()
	var f := _dir + "/her.json"
	if FileAccess.file_exists(f):
		pack = JSON.parse_string(FileAccess.get_file_as_string(f))
	if FileAccess.file_exists(_dir + "/measure.json"):
		measure = JSON.parse_string(FileAccess.get_file_as_string(_dir + "/measure.json"))
	painted = not pack.is_empty() and float(T.v.get("her_painted", 1.0)) > 0.0


func toggle() -> void:
	painted = not painted and not pack.is_empty()
	queue_redraw()


## The set for her state now.
func state_key(p) -> String:
	var on_floor: bool = p.is_on_floor()
	# 2026-11-19: her real speed, not the one she is pushing for: running into a wall or a held gate her pushed speed
	# went 0, 21, 42, 0 and the picture flicked stand, start, stand every step (19 thousand flicks in the demos)
	var sp: float = absf(p.get_real_velocity().x) if on_floor else absf(p.velocity.x)
	if p.combat != null and p.combat.out and not p.knocked and not p.in_water and pack.has("goes_out"):
		return "goes_out"                      # 2026-11-27 (Justin: "do all"): her health gone, once the hit's recoil is over: down onto her knees, held (she had frozen in whatever pose she was in)
	if p.lock_t > 0.0 and p.lock_name == "flurry" and p.combat != null and p.combat.heavy_n >= 0 and pack.has("flurry"):
		return "flurry"                        # 2026-11-23 (po21): the charged attack let go, a frame a step of its clock
	if p.vine >= 0:
		return "vine"
	if p.ledge == 2:
		return "ledge_up"
	if p.ledge == 1:
		return "ledge_hang"
	if p.in_water and pack.has("tread"):
		# 2026-11-27 (Justin: "we need to do a swim animation"): her painted fall in, then a breaststroke when she moves
		# and treading water when she is still, a hit too (the stagger stood her up in the water)
		if pack.has("water_enter") and _water_n <= int(pack.water_enter.n):
			return "water_enter"
		return "swim" if absf(p.velocity.x) > 30.0 else "tread"
	if p.wsquat_t > 0.0:
		return "wall_coil"
	if p.clinging:
		return "wall"
	if p.dash_t > 0.0:
		return "dash"
	if p.diving:
		return "dive"
	if p.roll_t > 0.0 and p.land_t <= 0.0:
		return "roll"
	if p.fire != "" and on_floor:
		return p.fire                        # her new combo and throw (player.gd FIRE)
	if p.combo > 0 and p.combo < 3 and p.swing_air and not on_floor:
		return "air_cut"                     # 2026-11-26 (po24: she strikes on frames 4-7): the air cut's set begins with the press, not after the wind-up, so her blade is out as the hit begins (step 5)
	if (p.strike_t > 0.0 or p.striking) and not on_floor and pack.has("down_cut"):
		return "down_cut"                    # 2026-11-26 (Justin, of the bounce strike on a target: "she should be doing the down attack here"): from its raise; through the raise it showed her jump, and a strike that hits at once ends before attack_t shows it
	if p.attack_t > 0.0 and not on_floor:
		return "down_cut" if p.attack_dir.y > 0.5 else "air_cut"
	if p.combo == 3 and not on_floor:
		return "cut3"
	if p.gliding:
		return "glide"
	if p.vault_t > 0.0:
		return "vault"
	if p.combo > 0 and on_floor and p.land_t <= 0.0 and not (p.swing_air and p.combo < 3 and p.spring_t > 0.0):             # a swing of the pattern, from its wind-up to its end
		# 2026-11-20: a swing at a run, as the controller tells it (attack_keep_run): the stick held the way she is going at
		# attack_keep_from or faster. It went by the lock, and since 11-18 a running slash locks too: run cuts never showed
		var x: float = p.input_x()
		if p.combo == 1 and p.lunge_swing and pack.has("lunge"):
			return "lunge"                       # 2026-11-23: the forward lunge (swing 1 with the stick held forward)
		if p.combo < 3 and x != 0.0 and signf(x) == signf(p.velocity.x) and sp >= float(T.v.get("attack_keep_from", 200.0)):
			return "run_cut1" if p.swing_air else "run_cut%d" % p.combo
		return "cut%d" % p.combo
	if p.knocked:
		return "hurt"
	if p.rspin_n >= 0:
		return "run_spin"                      # 2026-11-21: the running spin and its lunge                          # 2026-11-20: the whole recoil, from the hit to the stagger's end
	# 2026-11-22 (Justin: "i also see no cast animation"): her painted casts, one frame a step from the press. From a
	# stand the lob, the toss up or the big toss; in the air the air throw; at a run her running picture stays (my pick,
	# until the running toss is painted). Cast held at a stand: the charge loop.
	var c = p.combat
	if c != null and p.roll_t <= 0.0 and not p.crouching and not p.rslide and not p.in_water:
		var cs: String = "" if _cast_air and on_floor else c.cast_show
		if cs == "cast_down" and (on_floor or not pack.has("cast_down")):
			cs = "cast"                      # po20: the down toss is an air set
		if cs != "" and not on_floor and cs != "cast_big" and cs != "cast_down":
			cs = "cast_air"
		if cs == "cast" and on_floor and sp > 180.0:
			cs = "cast_run"                  # po19: the throw at a jog or a sprint, her legs running
		if cs != "" and pack.has(cs) and c.cast_n < int(pack[cs].n) and ((not on_floor) == (cs == "cast_air" or cs == "cast_down")) and (cs == "cast_air" or cs == "cast_down" or cs == "cast_run" or sp <= 20.0):
			return cs
		if c.cast_hold > 0.2 and on_floor and sp <= 20.0 and pack.has("cast_charge") and p.land_t <= 0.0 and p.squat_t <= 0.0:
			return "cast_charge"
	# 2026-11-23 (po21): attack held on the floor: her dagger drawn, standing or walking
	if p.charge_walk() and pack.has("charge") and not p.sloping and not p.rslide and not p.crouching and p.squat_t <= 0.0 and p.land_t <= 0.0:
		return "charge" if sp <= 20.0 else "charge_walk"
	if p.sloping:
		return "slope"
	if p.rslide:
		return "slide"
	if p.crouching:
		return "crawl_down" if p.godown_t > 0.0 else "crawl"
	if p.getup_t > 0.0 and on_floor:
		return "crawl_up"
	if p.squat_t > 0.0:
		return "squat"
	if p.land_t > 0.0:
		return "land"
	if p.spring_t > 0.0 and on_floor:
		return "spring"
	if p.in_water:
		return "swim"
	if not on_floor:
		return "rise" if p.velocity.y < 0.0 else "fall"
	# 2026-11-22: the gaits as the 3D take picks them (anim3d/scenes/fae_take.gd _drive): her pictures are its cells now
	if sp > 400.0:
		return "sprint"
	if sp <= 20.0:
		return "stand"
	if p.walking or sp < 180.0:
		return "walk"
	return "jog"


func _physics_process(_dt: float) -> void:
	if not painted:
		return
	var p = get_parent()
	var key_was := key
	# 2026-11-23 (Justin: "the players feet don't rest on the ground ... the bottoms of her feet should be slightly lower
	# than the very top of the ground"): in a painted room her picture is set feet_sink px down, into the ground's paint
	position.y = float(T.v.get("feet_sink", 0.0)) if p.level != null and p.level.painted and p.vine < 0 else 0.0
	rotation = 0.0                               # the capsule leans on a slope and in a slide; her pictures do it themselves
	if p.hitstop > 0.0 and not p.knocked:
		# Show the blade at contact before holding that drawing for hitstop.
		if p.fire != "" and key == p.fire:
			frame = p.fire_n
			queue_redraw()
		if p.swing_air and p.combo in [1, 2] and key == "air_cut":
			frame = mini(roundi(p.combo_t * 60.0), int(pack.air_cut.n) - 1)
			queue_redraw()
		return                                   # a hit she lands holds her picture as it holds her (her own recoil plays on)
	_water_n = _water_n + 1 if p.in_water else 0
	if p.combat != null and p.combat.cast_n <= 1:
		_cast_air = not p.is_on_floor()
	var k := state_key(p)
	var hold_climb_finish := false
	if k == "fall" and key == "ledge_up" and absf(p.velocity.y) < 1.0:
		# The pull-up ends one tick before the controller detects the floor. Seed the next ground move here.
		k = "stand"
		hold_climb_finish = p.input_x() != 0.0
	# moves the controller has no state of its own for
	if p.dash_t > 0.0 and _dash_last <= 0.0:
		_dash_air = not p.is_on_floor()
	_dash_last = p.dash_t
	if k == "dash" and _dash_air:
		k = "air_dash"
	_cling_n = _cling_n + 1 if p.clinging else 0
	# 2026-11-22 (pm8): the catch is the 3D's: in the air, held against a wall she faces, before the cling (it covered the
	# cling's first 14 steps). On the cling the wall set begins.
	# 2026-11-22 (Justin: "we want the wall hangs / grabs to make sense"): the catch is the grab itself, the first
	# wall_catch_time of the cling, when the controller holds her; then the slide. (It showed while she still rose along the wall.)
	var catch_n := int(roundf(float(T.v.get("wall_catch_time", 0.0)) * 60.0))
	if k == "wall" and _cling_n <= catch_n and pack.has("wall_catch"):
		k = "wall_catch"
	if k == "rise" and _last in ["wall", "wall_coil"]:
		_air = "wall_jump"                       # 2026-11-21: every jump off a wall is up and away (the kick-up is retired)
	if p.flaps < _flaps_last and not p.is_on_floor():
		_air = "djump"
		_t = 0
	_flaps_last = p.flaps
	if k == "air_cut" or k == "down_cut" or k == "air_dash":   # painted longer than the controller's state: played out in the air
		_air = k
	if _air != "":
		if k == _air:
			pass
		elif (k == "rise" or k == "fall" or (k == "glide" and _air == "djump")) and pack.has(_air) and (_last != _air or _t < int(pack[_air].n)):   # 2026-11-22: the flip plays out before the glide opens (the 3D's rule)
			k = _air
		else:
			_air = ""
	var lk: String = p.lock_name if p.lock_t > 0.0 else ""
	if lk != _lock_last:                         # a committed move begins: the skid has a painted piece
		_lock_last = lk
		if lk == "wall_stop" and pack.has("skid"):   # 2026-11-22: the brace off a wall she ran into: the skid's lean back, then its settle
			piece = "skid"
			piece_t = SKID_STEPS - 3
			_settle = false
		if lk == "skid_jog" and pack.has("skid") and piece == "":   # 2026-11-27 (Justin: "do all"): a stop from a jog is the skid too (the 3D plays the same stop); it showed stand 0
			piece = "skid"
			piece_t = 0
			_settle = false
		if lk == "turn" and pack.has("turn"):
			piece = "turn"
			piece_t = int(PIECES.turn.begin)
			_turn_to = int(signf(p.lock_x)) if p.lock_x != 0 else p.facing
	# 2026-11-22: the stop as the 3D take calls it: from 250 px/s or more, slowing by 40 or more in a step with the stick
	# let go. (It played whenever a run's picture gave way to a stand: after landings, against walls.)
	var vx: float = p.get_real_velocity().x
	var plain: bool = p.is_on_floor() and p.squat_t <= 0.0 and p.land_t <= 0.0 and not p.crouching
	if piece == "" and _plain_last and plain and absf(_sp_last) >= 250.0 and absf(vx) > 20.0 and absf(_sp_last) - absf(vx) >= 40.0 			and p.input_x() == 0.0 and signf(_sp_last) == signf(vx) and pack.has("skid") and k in PIECES.skid.on:
		piece = "skid"
		piece_t = 0
		_settle = false
	_sp_last = vx
	_plain_last = plain
	if k == "walk":
		_walked = p.walking or (_walked and _last == "walk")
	elif k != "stand":
		_walked = false
	# off a hill's foot she comes out faster than she runs: she slides on along the flat until she is down to her run's
	# speed, then the set's last five frames bring her up (the 3D take's rule; the picture cut to a sprint at the foot)
	if _last == "slope" and k != "slope" and k in HUBS and absf(vx) > 150.0 and pack.has("slope") and int(pack.slope.n) > SLOPE_OUT:
		_out = "slope"
		_t = maxi(_t, SLOPE_OUT)
	if _out != "":
		var on := int(pack[_out].n)
		if absf(vx) <= float(T.v.get("run_speed", 600.0)) + 1.0:
			_t = maxi(_t, on - SLOPE_RISE)
		if k in HUBS and _t < on:
			k = _out
		else:
			_out = ""
	if k != _last and piece == "turn" and lk == "turn":
		_t = 0                                   # 2026-11-19: the turn plays out while the turn holds. Slowing to a stop
		_last = k                                # in it, her speed read as a stand: the skid and the start cut in at step 8
	elif k != _last:
		# a painted piece that starts here
		var want := ""
		if _last == "air_cut" and k in ["cut1", "cut2", "land", "stand"] and absf(vx) < float(T.v.get("land_still_below", 200.0)):
			want = "fire2_rec"
		elif piece == "fire2_rec" and p.swing_air and k in PIECES.fire2_rec.on:
			want = "fire2_rec"
		elif k == "cut1":
			want = "slash1"
		elif k == "cut2":
			want = "slash2"
		elif k == "cut3":
			want = "cuts"
		elif k == "crawl" and piece == "slide":
			want = "slidecrawl"
		elif k == "fall" and (_last == "sprint" or _last == "jog"):
			want = "offedge"
		elif k == "run_cut1" or k == "run_cut2":
			want = "run_cuts"
		elif k == "squat":
			want = "jump" if _last == "stand" else "running_jump"
		elif _last == "stand" and k in ["walk", "jog", "sprint"]:
			want = "walk_start" if p.walking else "start"
		elif k == "stand" and ((_last == "walk" and _walked) or piece in ["walk_start", "start"]):   # 2026-12-01: a start cut short stops too (it cut to the stand)
			want = "walk_stop"
		elif piece == "skid" and k in PIECES.skid.on:
			want = "skid"
		elif k == "slide":
			want = "slide"
		if want != "" and pack.has(want):
			if piece != want:
				var was := piece if piece in ["walk_start", "start"] else _loop_was
				var was_f := piece_t - 1 if was == piece else _loop_frame
				piece = want
				piece_t = int(PIECES[want].get("begin", 0))
				if want == "run_cuts" and p.swing_air:
					piece_t = int(PIECES.run_cuts.marks.run_cut1[0]) + roundi(p.combo_t * 60.0)
				var mk2: String = was + ">" + want
				if want == "walk_stop" and pack.has("match") and pack.match.has(mk2):
					piece_t = int(pack.match[mk2][was_f])   # 2026-11-26 (Justin: "rough joins"): the stop begins on its frame most like the walk's
				_vy0 = 1.0
		elif piece != "" and not _piece_over(piece, k):
			_land_from = piece_t - 1 if piece == "fire2_rec" and k == "fire1" and piece_t <= 60 else -1
			piece = ""
		_t = 0
		_last = k
	if piece == "skid":
		var sn := int(pack.skid.n)
		var sv: float = absf(p.get_real_velocity().x)
		var pushed: bool = p.input_x() != 0.0 and signf(p.input_x()) == signf(p.get_real_velocity().x) and lk != "wall_stop"
		if not _settle and (sv <= 20.0 or lk == "wall_stop"):
			_settle = true
			piece_t = maxi(piece_t, SKID_STEPS)
		if (not _settle and pushed) or (_settle and ((sv > 20.0 and lk != "wall_stop") or piece_t >= sn)):
			if _settle and piece_t >= sn and pack.has("stand"):
				_phase["stand"] = 0
			piece = ""
		else:
			key = "skid"
			frame = mini(piece_t, SKID_STEPS - 1) if not _settle else piece_t
			piece_t += 1
	elif piece != "":
		var d: Dictionary = PIECES[piece]
		var n := int(pack[piece].n)
		if d.has("marks"):
			var r: Array = d.marks[k]
			piece_t = maxi(piece_t, int(r[0]))
			if d.has("by_vy") and (k == "rise" or k == "fall"):   # po11: up by how much of her rise is spent, down by how fast she falls
				if k == "rise":
					_vy0 = maxf(_vy0, -p.velocity.y)
				var u: float = clampf(1.0 + p.velocity.y / _vy0, 0.0, 1.0) if k == "rise" else clampf(p.velocity.y / (_vy0 * 1.2), 0.0, 1.0)
				piece_t = maxi(piece_t, int(r[0]) + int(u * float(int(r[1]) - int(r[0]) - 1)))
			if piece_t >= int(r[1]) and (k in HUBS or k in d.get("drop", [])):
				var to2: Array = pack[piece].get("to", ["", 0])
				if to2[0] == k and pack.has(k):
					_phase[k] = (int(to2[1]) + 1) * int(pack[k].step)
					_loop_was = k                  # a piece's own hand-on wins over the "match" from the cycle before it
					_loop_frame = int(to2[1])
				piece = ""                           # played out, and she is back in a hub
			else:
				key = piece
				frame = mini(mini(piece_t, int(r[1]) - 1), n - 1)
				if not (d.has("by_vy") and (k == "rise" or k == "fall")):
					piece_t = mini(piece_t + 1, int(r[1]))
		elif d.has("map") and piece_t < d.map.size():
			key = piece
			frame = mini(int(d.map[piece_t]), n - 1)
			piece_t += 1
		elif piece_t >= mini(n, int(d.get("end", n))) or d.has("map"):   # played out: its hub carries on from the frame it was painted to
			var to: Array = pack[piece].get("to", [k, 0])
			if (not d.has("end") or int(d.end) >= n) and pack.has(to[0]):   # played to its own end: the hub carries on
				_phase[to[0]] = (int(to[1]) + 1) * int(pack[to[0]].step)
				_loop_was = to[0]
				_loop_frame = int(to[1])
			piece = ""
		else:
			key = piece
			frame = piece_t
			piece_t += 1
	if piece == "":
		key = _finer(p, k)
		if key != _finer_last:
			_finer_t = 0
		_finer_last = key
		if not pack.has(key) and STAND_IN.has(key):
			var si: Array = STAND_IN[key]
			key = si[0]
			var sn := int(pack[key].n)
			if int(si[1]) == -2:
				frame = mini(p.rspin_n + int(T.v.get("rspin_begin", 0)), sn - 1)
			elif int(si[1]) >= 0:
				frame = mini(int(si[1]), sn - 1)
			else:
				frame = mini(int(float(_finer_t) * sn / maxf(1.0, float(T.v.get("land_soft_time", 0.1)) * 60.0)), sn - 1)
			_finer_t += 1
			shown_painted = bool(pack[key].get("painted", false))
			sole_fix = _sole_fix(p)
			queue_redraw()
			return
		if key != k and pack.has(key):               # a finer state with a set of its own (land_heavy): one frame a step
			frame = mini(_finer_t, int(pack[key].n) - 1)
			_finer_t += 1
			shown_painted = bool(pack[key].get("painted", false))
			sole_fix = _sole_fix(p)
			queue_redraw()
			return
		if k != "glide":
			_glide_t = 0
		elif pack.has("glide_open") and _glide_t < int(pack.glide_open.n):   # the glide opens (8 steps), then holds
			key = "glide_open"
			frame = _glide_t
			_glide_t += 1
			shown_painted = bool(pack[key].get("painted", false))
			sole_fix = _sole_fix(p)
			queue_redraw()
			return
		key = k
		if not pack.has(key):
			key = key.rstrip("0123456789")
		if not pack.has(key):
			key = "slope" if k == "slide" else "stand"
		var s: Dictionary = pack[key]
		var n := int(s.n)
		if key == "hurt" and p.knocked and n >= 40:
			# 2026-11-20: her painted recoil, one frame a step of it: the hit and hit-stop 0-6, thrown back in the air
			# 7-27 (held on 27 if she is up longer, cut short if less), touchdown 28, the stagger 28-39
			if p.knock_air:
				frame = mini(p.knock_n, 27)
			else:
				frame = mini(28 + p.knock_n - p.knock_land_n, n - 1)
		elif key == "land" and p.land_hold > 0.0:
			# the land set plays through over the hold, whatever its length, and hands on to the spring set's first
			# frame (the two are one painting): shown 1:1 a running landing's 4-step hold cut it at frame 3
			frame = mini(int(float(_t) * n / maxf(1.0, p.land_hold * 60.0)), n - 1)
			_t += 1
			_loop_was = key
			_loop_frame = frame
		elif key == "vine" and s.has("from"):
			frame = _vine_frame
		elif key == "flurry":
			frame = clampi(p.combat.heavy_n + 1, 0, n - 1)   # + 1: combat counts the step after this runs, and the effect and hits go by the counted step
		elif key == "ledge_up":
			frame = clampi(int(p.ledge_t / 0.55 * n), 0, n - 1)
		elif s.loop:
			var moving: bool = key != "crawl" or absf(p.velocity.x) > 10.0
			if s.has("speed"):
				# her painted cycles (walk, jog, sprint, 2026-11-18) go by ground covered: one frame for every
				# speed/60 px she moves, so her planted foot keeps pace with the ground at any speed (the jog is
				# shown from 222 to 449 px/s while she builds to a sprint; one frame a step slid her feet)
				# from jog to sprint or back she goes on from the frame of the new cycle most like the one she was
				# in (her.json "match", sprites/astra/tools/joins.py); each cycle had kept its own count, a pop
				var mk := _loop_was + ">" + key
				if _loop_was != key and pack.has("match") and pack.match.has(mk):
					_phase[key] = float(pack.match[mk][_loop_frame])
				var d := float(_phase.get(key, 0))
				frame = int(d) % n
				_loop_was = key
				_loop_frame = frame
				_phase[key] = d + absf(p.velocity.x) / float(s.speed)
			else:
				if key_was != key and key in ["fall", "glide", "wall", "ledge_hang"]:
					_phase[key] = 0                  # 2026-11-22: a held pose begins at its first frame each time (it went on from where it was left)
				_loop_was = key
				var ph := int(_phase.get(key, 0))
				var fr := ph / int(s.step)
				if key == "ledge_hang" and n >= HANG_TO:
					frame = HANG_FROM + fr % (HANG_TO - HANG_FROM)
				elif s.has("loop_from") and fr >= n:       # pm8: frames before loop_from are the blend into the pose, played once
					var lf := int(s.loop_from)
					frame = lf + (fr - lf) % (n - lf)
				else:
					frame = fr % n
				_loop_frame = frame                  # walk is one of these, and walk_stop begins by its frame
				if moving:
					_phase[key] = ph + 1
		else:
			if p.fire != "" and key == p.fire:
				_t = p.fire_n
			if key.begins_with("cast"):
				_t = maxi(p.combat.cast_n - 1, 0)
			if key == "air_cut" and p.swing_air and p.combo in [1, 2]:
				_t = roundi(p.combo_t * 60.0)
			frame = mini(_t, n - 1)
			if key == "wall_catch" and p.clinging and catch_n > 0:   # the whole catch over the grab's hold
				frame = mini(_t * n / catch_n, n - 1)
			if key == "spring":                      # po11: painted a run-crouch at 0 and a deep squat 3-12; played backwards it is her rise out of the landing
				frame = n - 1 - frame
			if key == "slope" and n > SLOPE_OUT:
				frame = mini(_t, SLOPE_OUT - 1) if _out == "" else (mini(_t, n - SLOPE_RISE - 1) if _t < n - SLOPE_RISE else _t)
			_t += 1
			# 2026-11-19 (the animation session): the last set shown is a one-shot too, so a run picked up after a
			# landing or spring starts on the frame most like the one she was in (her.json "match", "spring>jog" and
			# so on); it cut from spring 12, half crouched, to a full stride
			_loop_was = key
			_loop_frame = frame
	if key == "fire1" and p.fire_n < 4 and _land_from >= 0:   # 2026-12-01: out of that landing her dagger comes down to her side: press 1 is painted drawing it, from her stand
		key = "fire2_rec"
		frame = roundi(lerpf(_land_from, maxf(_land_from, 54.0), (p.fire_n + 1) / 4.0))
	elif key != "fire2_rec":
		_land_from = -1
	# A landing in place rises straight from the crouch. The spring's last two drawings push off into a run.
	var still_spring: bool = key == "spring" and p.input_x() == 0.0 and absf(p.get_real_velocity().x) <= 20.0
	if hold_climb_finish and key == "stand":
		key = "ledge_up"
		frame = int(pack.ledge_up.n) - 1
	elif (key == "stand" or still_spring) and pack.has("land_up") and (key_was == "land" \
			or (key_was == "land_up" and (still_spring or _up_t < int(pack.land_up.n)))):
		if key_was == "land":
			_up_t = 0
		key = "land_up"
		frame = mini(_up_t, int(pack.land_up.n) - 1)
		_up_t += 1
		_phase["stand"] = 0
	shown_painted = bool(pack[key].get("painted", false))
	sole_fix = _sole_fix(p)
	queue_redraw()


## A finer state inside k, for the picture only: the top of a jump, the steps before touchdown, a soft landing, a turn
## where she stands, a stop at a jog. The pieces and the air sets go by k; these show when no piece plays.
func _finer(p, k: String) -> String:
	var lk: String = p.lock_name if p.lock_t > 0.0 else ""
	if lk == "turn_stand" or lk == "skid_jog" or lk == "land_heavy":
		return lk
	if k == "rise" or k == "fall":
		if p.touchdown_soon():
			return "touchdown"
		if absf(p.velocity.y) < float(T.v.get("apex_speed", 140.0)):
			return "top"
	if p.soft_t > 0.0 and k in HUBS:
		return "land_soft"
	return k


## How tall she is painted in a frame (measure.json, game px; 0 where it is not measured).
func _tall(k: String, f: int) -> float:
	if not measure.has(k):
		return 0.0
	var fr = measure[k][clampi(f, 0, measure[k].size() - 1)]
	return float(fr.top) - float(fr.sole) if fr != null else 0.0


## Only the completed walk stop and skid have measured final silhouettes that line up with idle.
func _finished_stop_matches(face: int) -> bool:
	if _drawn_key not in ["walk_stop", "skid"] or _drawn_f != face or _drawn_tx == null:
		return false
	if _drawn_frame != int(pack[_drawn_key].n) - 1:
		return false
	var stop_height := _tall(_drawn_key, _drawn_frame)
	var stand_height := _tall("stand", frame)
	return stop_height > 0.0 and stand_height > 0.0 and absf(stop_height - stand_height) < 9.0


## How far to set the picture down so her soles meet the floor (0 off the ground and for the sets painted on it).
func _sole_fix(p) -> float:
	if not measure.has(key) or key in SOLES_FREE or not (p.is_on_floor() or p.vault_t > 0.0):
		return 0.0
	var m: Array = measure[key]
	if key in SOLES_BY_SET:
		if not _set_low.has(key):
			var lo := 999.0
			for f in m:
				if f != null:
					lo = minf(lo, float(f.sole))
			_set_low[key] = lo
		return float(_set_low[key])
	var fr = m[clampi(frame, 0, m.size() - 1)]
	return float(fr.sole) if fr != null else 0.0


## Where her hands are in the frame showing: [forward, up] of her point (her highest painted point, which on a vine
## or a ledge is her hands). Without a measure, the given default.
func hands(default: Vector2) -> Vector2:
	if painted and pack.has(key) and pack[key].has("hands"):   # 2026-11-22: her palms from the 3D's joints, where the pack has them
		var hs: Array = pack[key].hands
		var h = hs[clampi(frame, 0, hs.size() - 1)]
		if h != null:
			return Vector2(float(h[0]), float(h[1]))
	if not painted or not measure.has(key):
		return default
	var m: Array = measure[key]
	var fr = m[clampi(frame, 0, m.size() - 1)]
	return Vector2(float(fr.top_x), float(fr.top)) if fr != null else default


## Her hands from her point ([forward, up], vine_face forward) on a vine at angle a, turning at w, seen at angle seen
## (radians). Picks the frame and how far to turn it; her point stays VINE_HIPS straight below her hips as turned.
func vine_hands(a: float, w: float, seen: float, default: Vector2) -> Vector2:
	if not painted or not pack.has("vine") or not pack.vine.has("from"):
		vine_face = get_parent().facing
		return hands(default)
	var s: Dictionary = pack.vine
	var read := rad_to_deg((a - VINE_LAG * w) * vine_face)
	_vine_frame = clampi(roundi((read - float(s.from)) / float(s.by)), 0, int(s.n) - 1)
	_vine_rot = vine_face * deg_to_rad(float(s.from) + float(s.by) * _vine_frame) - seen
	var h: Array = s.hands[_vine_frame]
	var hips := Vector2(-vine_face * float(h[0]), float(h[1]) - VINE_HIPS).rotated(_vine_rot)      # from her hands
	return Vector2(-vine_face * hips.x, hips.y + VINE_HIPS)


## Whether a piece may go on playing over state k.
func _piece_over(pc: String, k: String) -> bool:
	var d: Dictionary = PIECES[pc]
	return d.marks.has(k) if d.has("marks") else (k in d.on)


static func _read_pose(directory: String, id: String) -> Dictionary:
	var path := "%s2x/%s.png" % [directory, id]
	var im := Image.load_from_file(path) if FileAccess.file_exists(path) else null
	if im == null:
		im = Image.load_from_file("%s/%s.png" % [directory, id])
	if im == null:
		return {}
	var used := im.get_used_rect().grow(8).intersection(Rect2i(Vector2i.ZERO, im.get_size()))
	var cropped := im.get_region(used)
	cropped.generate_mipmaps()
	return {image = cropped, used = used, size = im.get_size()}


static func _read_poses(directory: String, ids: Array[String], batch: Dictionary) -> void:
	for id in ids:
		batch[id] = _read_pose(directory, id)


func _finish_pose_read() -> void:
	if _pose_task != -1:
		WorkerThreadPool.wait_for_task_completion(_pose_task)
		_pose_task = -1
		_prepared_poses.merge(_pose_batch, true)
		_pose_batch = {}


func _exit_tree() -> void:
	_finish_pose_read()


func _texture(k: String, i: int) -> Texture2D:
	var id := "%s/%03d" % [k, i]
	if _pose_task != -1 and WorkerThreadPool.is_task_completed(_pose_task):
		_finish_pose_read()
	if not _tex.has(id):
		var pixels: Dictionary = _prepared_poses[id] if _prepared_poses.has(id) else _read_pose(_dir, id)
		_tex[id] = null
		if not pixels.is_empty():
			var used: Rect2i = pixels.used
			var pose := AtlasTexture.new()
			pose.atlas = ImageTexture.create_from_image(pixels.image)
			pose.region = Rect2(Vector2.ZERO, Vector2(used.size))
			pose.margin = Rect2(Vector2(used.position), Vector2(pixels.size - used.size))
			_tex[id] = pose
	if read_ahead and _pose_task == -1:
		var ids: Array[String] = []
		for next in range(i + 1, mini(i + 5, int(pack[k].n))):
			var next_id := "%s/%03d" % [k, next]
			if not _tex.has(next_id) and not _prepared_poses.has(next_id):
				ids.append(next_id)
		if not ids.is_empty():
			for cached: String in _prepared_poses.keys():
				if _tex.has(cached) or cached.get_base_dir() != k or absi(cached.get_file().to_int() - i) > 4:
					_prepared_poses.erase(cached)
			_pose_task = WorkerThreadPool.add_task(_read_poses.bind(_dir, ids, _pose_batch))
	return _tex[id]


func _draw() -> void:
	if painted and key != "":
		var tx := _texture(key, frame)
		if tx != null:
			var c: Dictionary = pack._cell
			var w := float(c.w)
			var h := float(c.h)
			var f := facing
			if key == "turn":                        # painted through the turn: its first half faces the old way
				f = -_turn_to if frame < int(pack.turn.get("flip_at", 13)) else _turn_to
			elif key == "turn_stand":                # 2026-11-27: painted from her profile round to facing us and back; the controller faces her the new way at once: the first half the old way
				f = -facing if frame < int(pack.turn_stand.get("flip_at", 4)) else facing
			elif key == "wall_catch" and get_parent().clinging:   # po11: the catch is painted facing right, to the wall; clinging, the controller faces her away. (The `wall` set as po11 has it faces left, so drawn her facing it meets the wall: its po6 mirror is off.)  #                      # 2026-11-22, pack po6: the slide is painted FACING the wall; the controller faces her away from it
				f = -facing
			var ox := 0.0
			if get_parent().clinging and (key == "wall" or key == "wall_catch"):   # po11: these are painted 30 and 22 px into the wall (hands and boots past her box): set back to its face
				ox = facing * (30.0 if key == "wall" else 22.0)
			if key == "stand" and _finished_stop_matches(f):
				_xf_tx = _drawn_tx; _xf_f = _drawn_f; _xf_sole = _drawn_sole; _xf_n = XF_STEPS
			elif key != "stand" or _xf_f != f:
				_xf_n = 0
			elif _xf_n > 0:
				_xf_n -= 1
			var rot := 0.0
			var off := Vector2(ox, 0.0)
			if key == "vine" and pack.vine.has("from"):
				f = vine_face
				rot = _vine_rot
				off = Vector2(0.0, VINE_HIPS).rotated(rot) - Vector2(0.0, VINE_HIPS)
			draw_set_transform(off, rot, Vector2(f, 1))
			draw_texture_rect(tx, Rect2(-w * 0.5, -h * (1.0 - float(c.foot)) + sole_fix, w, h), false, tint)
			if _xf_n > 0 and _xf_tx != null:          # the drawing before the stand, fading out over it
				draw_set_transform(Vector2.ZERO, 0.0, Vector2(_xf_f, 1))
				draw_texture_rect(_xf_tx, Rect2(-w * 0.5, -h * (1.0 - float(c.foot)) + _xf_sole, w, h), false, Color(tint.r, tint.g, tint.b, tint.a * float(_xf_n) / float(XF_STEPS + 1)))
				draw_set_transform(Vector2(ox, 0.0), 0.0, Vector2(f, 1))
			_drawn_tx = tx; _drawn_key = key; _drawn_frame = frame; _drawn_f = f; _drawn_sole = sole_fix
			# 2026-11-20: the painted flame trail along her blade (art/fx2x/flame_<piece>, frame for frame with the piece)
			var fx = get_parent().get_parent().get("fx") if get_parent().get_parent() != null else null
			if fx != null and key in ["slash1", "slash2", "cuts"] and not fx.painted_fx.has("arc_slash_r1"):   # 11-21: the arcs (fx.gd) replace these trails
				var ft: Texture2D = fx.frame_tex("flame_" + key, frame)
				if ft != null:
					draw_texture_rect(ft, fx.part("flame_" + key, frame, Rect2(-w * 0.5, -h * (1.0 - float(c.foot)) + sole_fix, w, h)), false, Color(1, 1, 1, tint.a))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			return
	var col := color * tint
	if low:
		var lh := 44.0
		var half := HEIGHT * 0.5
		draw_circle(Vector2(-half + lh * 0.5, -lh * 0.5), lh * 0.5, col)
		draw_circle(Vector2(half - lh * 0.5, -lh * 0.5), lh * 0.5, col)
		draw_rect(Rect2(-half + lh * 0.5, -lh, HEIGHT - lh, lh), col)
		draw_circle(Vector2(facing * (half - 22), -lh * 0.5 - 4), 6.5, Color(1, 0.97, 0.9, tint.a))
		return
	draw_circle(Vector2(0, -HEIGHT + RADIUS), RADIUS, col)
	draw_circle(Vector2(0, -RADIUS), RADIUS, col)
	draw_rect(Rect2(-RADIUS, -HEIGHT + RADIUS, RADIUS * 2, HEIGHT - RADIUS * 2), col)
	draw_circle(Vector2(facing * 12, -HEIGHT + 32), 6.5, Color(1, 0.97, 0.9, tint.a))
