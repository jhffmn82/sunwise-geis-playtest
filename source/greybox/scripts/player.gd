extends CharacterBody2D
## The fae. Origin at her feet, 135 px tall, facing right (+x) by default. Every number comes from tuning.cfg (T.v).
## Copied 2026-11-14 from the jam's controller copy (C:\Users\jhffm\jam-level\nav\scripts\player.gd); lines marked
## "jam-level copy" and "jam-look copy" came with it. What this game changed is marked "Little Flame":
##   - every power is on from the start (main.gd): dash, claws (wall cling, wall jump, ledge climb), flap (double
##     jump), glide, attack. All four fae move the same way, and nothing she gains changes her reach;
##   - the glide also arms on the double jump's own press: keep jump held after it and she glides (glide_on_flap);
##   - at a run a swing no longer plants her (attack_keep_run), and a hit only pushes her back if attack_recoil > 0:
##     a running room's enemies must not stop her. What the attack itself is belongs to the combat chat;
##   - hurt(): an enemy's hit. She stumbles and cannot be hurt again for a moment. A dash cannot be hit.

signal jumped(kind: String)          ## "ground", "wall" or "flap"
signal hurt_by(from_x: float)        ## Little Flame: an enemy's hit landed
signal landed(impact_speed: float, fall_height: float)
signal dashed(dir: int)
signal attacked(dir: Vector2)
signal struck(at: Vector2, pogo: bool) ## an attack connected
signal respawned
signal event(name: String)            ## for scripted demos: cling, walljump, flap, apex, land, dash, pogo

const AIR_CUT_START := 3.0 / 60.0   # One lead-in frame before the painted blade reaches frame four.
const HEIGHT := 135.0          ## 2026-11-19 back to 135 (Justin: "i think we need to go back to the 135 px"; 170 on 11-18)
const CROUCH_H := 78.0       ## jam-look copy: her box while crouched (a 120 px tunnel needs it)
const PULLUP := {0: [35, 121], 12: [35, 108], 18: [35, 104], 27: [33, 105], 30: [28, 92], 33: [25, 64], 34: [24, 57], 35: [23, 53], 36: [22, 50], 39: [8, 46], 42: [-30, 10], 43: [-32, 8], 44: [-34, 6], 45: [-36, 0], 47: [-36, 0]}   ## the pull-up's path, from her paintings (see _ledge's climb)
const PULLUP_AT := [0, 12, 18, 27, 30, 33, 34, 35, 36, 39, 42, 43, 44, 45, 47]
const WALK_MULT := 0.2       ## walking speed, times run_speed (hold "walk")
const CROUCH_MULT := 0.13    ## crouch-walking speed, times run_speed
const BOX_W := 46.0          ## collision box width; the drawn capsule is 54 wide
const SOLID := 1
const VEIL := 4              ## shadow veils: walls to everything but a dash

var level                    ## level.gd
var view: Node2D             ## girl_view.gd
var powers := {dash = false, claws = false, flap = false, glide = false, attack = false}
var in_water := false        ## Little Flame: she is swimming (afloat in water, her chin on it)
var combat = null            ## Little Flame: scripts/combat.gd (health, the cast, the ladders), set by main
var facing := 1
var coyote := 0.0
var buffer := 0.0
var squat_t := 0.0           ## jam-level copy: seconds left of the gather before a ground jump (0 = not gathering)
var knocked := false         ## Little Flame: thrown back by a hit: no control until her stagger ends
var knock_air := true        ## ... still in the air (else staggering to a stop on her feet)
var stagger_n := 0           ## ... steps of the stagger left
var knock_v0 := 0.0
var knock_n := 0             ## ... steps since the hit (the hit-stop included): her painted recoil's frame
var knock_land_n := 0        ## ... the step she touched down on          ## ... her speed back as she landed, which the stagger slides to nothing
var air_from := ""           ## Little Flame: how she left the ground: "ground", "wall", "flap" (a jump's kind), "edge" (ran off it)
var soft_t := 0.0            ## Little Flame: seconds left of a soft landing's dip (no hold: the picture only)
var land_hold := 0.0         ## Little Flame: how long the last landing's hold was, seconds (the view plays the land set over it)
var land_t := 0.0            ## jam-level copy: seconds left of the pause after a landing (0 = none)
var run_up := 0.0            ## jam-level copy: her speed when she began to gather, which sets how high she jumps
var rising := false          ## in the rise of a jump, so letting go cuts it short
var was_on_floor := true
var air_top_y := 0.0         ## highest point of the current time in the air, for the landing shake
var safe_pos := Vector2.ZERO ## last solid ground, where a fall or spikes send her back
var _safe_t := 0.0
var frozen := 0.0            ## seconds of no control (after a respawn)
var hitstop := 0.0           ## seconds frozen in place after an attack connects
var unhurt := false           ## ... and it is the Shimmer Pebble's, not a hit's: no red flash
var hurt_t := 0.0            ## Little Flame: seconds left in which nothing can hurt her again (she flickers)

var dash_t := 0.0            ## time left in the current dash
var dash_dir := 1
var dash_cd := 0.0
var dash_buf := 0.0
var air_dash := true         ## one dash per time in the air (refilled by ground, walls and pogo)
var wall := 0                ## -1 a wall on her left, 1 on her right, 0 none
var clinging := false
var wall_coyote := 0.0
var wall_coyote_dir := 0
var wall_lock := 0.0         ## after a wall jump, steering is off for a moment so she leaves the wall
var _unstick := 0.0
var cling_t := 0.0           ## 2026-11-22: seconds on this wall; its first wall_catch_time are the catch (she is held)
var _vx_step0 := 0.0         ## her speed across as this step began (a wall takes it in one step)
var flaps := 0               ## double jumps left
var glide_armed := false     ## jump was pressed again in the air, so holding it glides
var gliding := false
var attack_t := 0.0
var attack_cd := 0.0
var attack_buf := 0.0        ## a swing pressed a moment too early still happens
var attack_dir := Vector2.RIGHT
var _attack_hit := []        ## targets this swing has already hit
## 2026-11-21: the hit shapes (art/her/hits.json, the animation session's arcs, Justin's "perfect"): per move, might
## rank ("1", "2"), move step -> polygon, game px from her point, y down negative, facing right. A move with shapes hits
## only on its steps that have one; the spin and the running spin keep their boxes (their ring is held back)
var HITS := {}
var lunge_swing := false     ## 2026-11-23: swing 1 began with the stick held forward on the ground: the lunge
var swing_air := false       ## the swing of the pattern began in the air (the air slash)
var hurt_from_x := 0.0       ## where the last hit on her came from (fx.gd)
var strike_n := 0            ## steps into the held strike (its looping mark, fx.gd)
var striking := false       ## 2026-11-21: the bounce strike held, the blade straight down under her, until it connects or she lands
var combo := 0               ## jam-level copy: which swing of the attack pattern she is in (1 slash, 2 backhand, 3 spin; 0 none)
var combo_t := 0.0           ## seconds into that swing
var combo_next := false      ## attack was pressed again during the swing: the next one follows it
var combo_grace := 0.0       ## seconds left after a swing in which a press still carries the pattern on
var combo_last := 0
var queued_swing := 0         ## 2026-11-18: the swing pressed for during the last one, waiting out its recovery (attack_gap)
var queue_t := 0.0
## 2026-11-30 (Justin: "let the animation dictate gameplay"): her new combo and throw (notes/handover-autumn-combo.md and
## handover-autumn-forward.md). A standing press 1 plays fire1, fire2, fire3 (or the throw, fire_f, in place of fire1),
## one drawing a game step, moved by its own travel (motion.json "dx"), each running straight into the next; with no
## press kept, its _rec plays. swing: the step its swing sounds. free: from here other input ends it. again: from here
## a kept attack starts press 1. to: the press it leads to
const FIRE := {
	fire1 = {combo = 1, swing = 14, to = "fire2", rec = "fire1_rec"},
	fire_f = {combo = 1, swing = 23, to = "fire2", rec = "fire1_rec"},
	fire2 = {combo = 2, swing = 8, to = "fire3", rec = "fire2_rec"},
	fire3 = {combo = 3, swing = 3, free = 46, again = 62},
	fire1_rec = {free = 0, again = 20},
	fire2_rec = {free = 21, again = 44},
}
const FIRE_HELD := 1 << 30   ## a set with no "free" step holds her to its end
const FIRE_NEAR := Rect2(0, -105, 170, 85)   ## the throw would pass over an enemy in here (ahead of her point): press 1
const FIRE_PARRY := 3         ## from this step until it can hit, each attack of hers sends shots back (Justin: as easy as before)
const FIRE_GAP := 30.0       ## her travel stops this far short of an enemy ahead: touching some hurts her
var fire := ""               ## the set of the new combo she is in
var fire_n := 0              ## and its step
var fire_next := false       ## attack was pressed for what follows it
var ledge := 0               ## jam-level copy: 1 hanging from a ledge by her hands, 2 pulling herself up onto it; 0 neither
var ledge_t := 0.0           ## seconds in that state
var ledge_dir := 1           ## the side the wall is on
var ledge_grab := Vector2.ZERO  ## where she was when her hands caught it
var ledge_from := Vector2.ZERO  ## her feet while she hangs
var ledge_to := Vector2.ZERO    ## her feet once she is up
var _ledge_cd := 0.0
var _swim_y := 0.0           ## Little Flame: where her feet rest while she floats
var wsquat_t := 0.0          ## Little Flame: seconds left of the coil on a wall before a wall jump leaves it (0 = none)
var wsquat_dir := 0          ## the side that wall is on
var lifted := false          ## Little Flame: an updraught is carrying her up (she is gliding in one)
var godown_t := 0.0          ## Little Flame: seconds left of going down onto her belly, when she does not crawl yet
var getup_t := 0.0           ## Little Flame: seconds left of getting up, when she gathers speed slowly
var spring_t := 0.0          ## Little Flame: seconds left of the spring out of a hard landing (after its hold), the same
var lock_t := 0.0            ## Little Flame: seconds left of a committed ground move (tuning.cfg, [locks]); 0: free
var lock_name := ""          ## which: swing, spin, skid, turn, slide_in, slide_out, hurt
var lock_break := ""         ## the presses that may end it early, by name: "jump", "dash", "attack" (it chains the next swing)
var lock_x := 0              ## her stick while it holds: 0 none, 1 or -1 that way, 2 as the player holds it
var _x_last := 0.0
var turn_from_v := 0.0
var turn_n := 0              ## Little Flame, 2026-11-21: steps into the committed turn (skid, pivot, push-off)
var turn_old := 1.0          ## ... the way she was going when it began
var rspin_n := -1            ## Little Flame, 2026-11-21: steps into the running spin (-1: not spinning)
var rspin_v := 0.0           ## ... her speed as it began
var rspin_dir := 1
var rspin_thrust := false    ## ... the lunge's thrust is the hit now (reach thrust_reach, forward)       ## Little Flame: her speed when the turn began (she slows from it over the painted turn's first half)
var strike_t := 0.0          ## Little Flame: seconds left of the raise before a bounce strike comes down (0 = none)

var log_events := false
var _log := {}
var _dash_x0 := 0.0
var _vy_last := 0.0
var crouching := false
var sloping := false         ## jam-level copy: sliding down a slope too steep to stand on
var slope_v := 0.0           ## her speed along it, px/s
var slope_dir := 1           ## the way it takes her: 1 right, -1 left
var rslide := false          ## jam-level copy: a running slide, feet first (down at a run); her box is the crawl's
## jam-level copy: swinging on a vine (level.vines). She hangs by her hands, VINE_HANDS above her feet.
const VINE_HANDS := 132.0
## 2026-11-18 (Justin: "the player isn't positioned correctly on the vine"): her fists in her painted vine frames sit
## 132 px over her feet and 20 px ahead of them (median of the 22 frames; it was 122 straight up, so the vine ran through
## her head). Ahead is the way she faces.
const VINE_HANDS_X := 20.0
var vine := -1               ## which vine she hangs from; -1: none
var vine_a := 0.0            ## the line's angle from straight down, radians, + to the right
var vine_w := 0.0            ## how fast it turns, radians a second
var vine_r := 0.0            ## from the vine's top to her hands, px
var vine_l := 0.0            ## from where the vine turns to her hands, px: the same all through a swing
var vine_rise := 0.0         ## just off a vine: her speed up to the height she let go at on the old swing, on top of her flight, px/s
var _vine_cd := 0.0
var _vine_last := -1         ## Little Flame: the vine she last let go of (only that one is barred for a moment)
## jam-level copy: a vault over a step one block high, taken at a run without slowing: for vault_time her place is
## set, up and over the corner at her own speed.
var vault_t := 0.0           ## seconds into a vault; 0: not vaulting
var vault_from := Vector2.ZERO
var vault_at := Vector2.ZERO  ## the step's top corner
var vault_v := 0.0
## jam-level copy: a dive (down and dash in the air): she plunges straight down, fast, until she lands
var diving := false
## jam-level copy: a roll out of a hard landing with the stick held: she keeps her feet moving instead of sticking
var roll_t := 0.0
var roll_dir := 1
var walking := false
var _shape: RectangleShape2D
var _cs: CollisionShape2D


func _ready() -> void:
	if FileAccess.file_exists("res://art/her/hits.json"):
		HITS = JSON.parse_string(FileAccess.get_file_as_string("res://art/her/hits.json"))
	var shape := RectangleShape2D.new()
	shape.size = Vector2(BOX_W, HEIGHT)
	var cs := CollisionShape2D.new()
	cs.shape = shape
	cs.position = Vector2(0, -HEIGHT / 2)
	add_child(cs)
	_shape = shape
	_cs = cs
	collision_layer = 2
	collision_mask = SOLID | VEIL
	floor_snap_length = 28.0         # jam-level copy: was 10; at a full run she left the top of a slope and fell onto it two blocks down
	floor_max_angle = deg_to_rad(50)
	view = preload("res://scripts/girl_view.gd").new()
	add_child(view)
	safe_pos = position
	air_top_y = position.y


func input_x() -> float:
	var x := Input.get_axis("left", "right")
	return 0.0 if absf(x) < 0.2 else signf(x)


func input_y() -> float:
	var y := Input.get_axis("up", "down")
	return 0.0 if absf(y) < 0.5 else signf(y)


func gravity() -> float:
	return 2.0 * T.v.jump_height / pow(T.v.jump_time_to_apex, 2)


func power_count() -> int:
	var n := 0
	for k in powers:
		n += 1 if powers[k] else 0
	return n


func _physics_process(dt: float) -> void:
	var t := T.v
	_vx_step0 = velocity.x
	if hurt_t > 0.0:               # Little Flame: she flickers while nothing can hurt her
		hurt_t = maxf(0.0, hurt_t - dt)
		# 2026-11-19, the animation session's call: never see-through (at 0.4 she vanished through most of the stun).
		# A red flash for 3 steps, then her brightness pulses every 4 steps while nothing can hurt her, alpha 0.85 at least
		var since := int(roundf((float(t.get("hurt_invuln", 0.8)) - hurt_t) * 60.0))
		if hurt_t <= 0.0:
			view.tint = Color(1, 1, 1, 1)
			unhurt = false
		elif since < 3 and not unhurt:
			view.tint = Color(1.7, 0.55, 0.45, 1)
		else:
			view.tint = Color(1.35, 1.35, 1.35, 1) if (since / 4) % 2 == 0 else Color(1, 1, 1, 0.85)
		view.queue_redraw()
	if knocked:
		knock_n += 1
	if hitstop > 0.0:
		hitstop -= dt
		if powers.attack and Input.is_action_just_pressed("attack"):   # jam-level copy: a press during the freeze still counts
			attack_buf = float(t.get("attack_buffer", t.jump_buffer)) + hitstop
		return
	if knocked:
		_knock_step(dt)
		return
	if powers.attack and Input.is_action_just_pressed("attack"):   # 2026-11-22: a press in any move waits in the buffer
		attack_buf = float(t.get("attack_buffer", t.jump_buffer))
	if rspin_n >= 0:
		_run_spin_step(dt)
		return
	var control := frozen <= 0.0
	frozen = maxf(0.0, frozen - dt)
	var x := input_x() if control else 0.0
	if fire != "":
		var asks := x != 0.0 or charge_walk()      # attack still held: her charge shows, not the recovery
		for a in ["jump", "dash", "cast", "up", "down"]:
			asks = asks or Input.is_action_just_pressed(a)
		if not is_on_floor() or sloping or vine >= 0 or ledge > 0 or in_water or (combat != null and combat.heavy_n >= 0) \
				or (control and asks and fire_n >= int(FIRE[fire].get("free", FIRE_HELD))):
			_fire_end()
			if x == 0.0 and charge_walk():
				velocity.x = 0.0       # her travel is over: the charge starts standing, not on a step of its walk
	# --- Little Flame: committed ground moves (the animation's rule, 2026-11-16: "ground moves and landings commit",
	# everything in the air cancels). While one holds, new presses do not take, bar the one that breaks it.
	var locked := false
	if lock_t > 0.0:
		lock_t = maxf(0.0, lock_t - dt)
		if not is_on_floor() or ("jump" in lock_break and control and Input.is_action_just_pressed("jump")):
			lock_t = 0.0             # she left the ground, or the breaking press came
		elif "dash" in lock_break and control and powers.dash and dash_cd <= 0.0 and Input.is_action_just_pressed("dash"):
			# Justin, 2026-11-16 (combat chat): "Yes, dash breaks it". A dash cuts any swing short, the spin included,
			# and the swing does no damage after the cut.
			lock_t = 0.0
			combo = 0
			combo_next = false
			fire = ""
			attack_t = 0.0
			attack_buf = 0.0
			event.emit("swing_cut")
		elif lock_t > 0.0:
			locked = true
			if lock_x != 2:
				x = float(lock_x)
	elif control and is_on_floor() and not crouching and not sloping and roll_t <= 0.0 and absf(velocity.x) >= float(t.get("lock_from_speed", 450.0)):
		if x == 0.0 and _x_last != 0.0:
			locked = _lock("skid", 9, "jump", 0)
		elif x != 0.0 and signf(x) != signf(velocity.x):
			locked = _start_turn(int(signf(x)))
		if locked and lock_x != 2:
			x = float(lock_x)
	elif control and is_on_floor() and not crouching and not sloping and roll_t <= 0.0 and combo == 0 \
			and absf(velocity.x) >= float(t.get("lock_turn_from", 150.0)) and x != 0.0 and signf(x) != signf(velocity.x):
		# Little Flame, 2026-11-19: a turn at a jog commits too (the jam turned at any run over 150 px/s, 0.28 s)
		locked = _start_turn(int(signf(x)))
		if locked:
			x = float(lock_x)
	elif control and is_on_floor() and not crouching and not sloping and roll_t <= 0.0 and combo == 0 and not walking \
			and float(t.get("skid_jog", 0.0)) > 0.0 and absf(velocity.x) >= float(t.get("lock_turn_from", 150.0)) and x == 0.0 and _x_last != 0.0:
		# Little Flame, 2026-11-19: letting go at a jog is a stop too (the jam skidded from any run): the skid commits
		locked = _lock("skid_jog", 9, "jump", 0)
		if locked:
			x = 0.0
	elif control and is_on_floor() and not crouching and not sloping and roll_t <= 0.0 and combo == 0 and squat_t <= 0.0 \
			and land_t <= 0.0 and absf(get_real_velocity().x) < 25.0 and x != 0.0 and int(signf(x)) != facing:
		# Little Flame, 2026-11-19: turning round where she stands commits (the animation list's 64: 8 steps)
		locked = _lock("turn_stand", 8, "jump,dash,attack", 0)
		if locked:
			facing = int(signf(x))
			x = 0.0
	_x_last = input_x() if control else 0.0
	var free := control and not locked
	var jump_pressed := free and Input.is_action_just_pressed("jump")
	var jump_held := Input.is_action_pressed("jump")
	var on_floor := is_on_floor()

	# --- jam-level copy: on a ledge she hangs, then pulls herself up; nothing else happens meanwhile
	_ledge_cd = maxf(0.0, _ledge_cd - dt)
	if ledge > 0:
		_ledge_step(dt, x, control)
		return
	# --- jam-level copy: a vault runs its course; a roll carries her along the ground
	if vault_t > 0.0:
		_vault_step(dt)
		return
	if on_floor and control and roll_t <= 0.0 and dash_t <= 0.0 and not crouching and squat_t <= 0.0 and combo == 0 and _try_vault(x):   # 2026-11-22: no vault in a dash (it carried her 430 px and the dash ran on after it)
		return
	# --- jam-level copy: on a vine she swings; jump lets go
	_vine_cd = maxf(0.0, _vine_cd - dt)
	if vine >= 0:
		_vine_step(dt, x, jump_pressed)
		return
	# --- Little Flame: the raise before a bounce strike. She keeps moving; only the strike is later.
	if strike_t > 0.0:
		if on_floor or vine >= 0 or in_water:
			strike_t = 0.0            # she landed, or caught something, before it came down: no strike
		else:
			strike_t -= dt
			if strike_t <= 0.0:
				strike_t = 0.0
				_start_attack(false, true)
	# --- Little Flame: the coil before a wall jump. She is held on the wall, then leaps as before.
	if wsquat_t > 0.0:
		wsquat_t -= dt
		velocity = Vector2.ZERO
		if wsquat_t <= 0.0:
			wsquat_t = 0.0
			_wall_jump()
			var wvy := velocity.y
			move_and_slide()
			_after_move(dt, wvy)
		return
	# --- Little Flame: water. She falls in, floats, and goes left or right until her hands catch a bank
	if in_water:
		_swim_step(dt, x)
		return
	var surface: float = level.water_top(position)
	if not is_nan(surface):
		_swim_start(surface)
		return
	if not on_floor and dash_t <= 0.0:
		_try_vine()
		if vine >= 0:
			return

	buffer = t.jump_buffer if jump_pressed else maxf(0.0, buffer - dt)
	if jump_pressed and log_events:
		print("JUMPIN floor %s cling %s wall %s coyote %.2f wcoy %.2f claws %s" % [on_floor, clinging, wall, coyote, wall_coyote, powers.claws])
	coyote = t.coyote_time if on_floor else maxf(0.0, coyote - dt)
	dash_cd = maxf(0.0, dash_cd - dt)
	dash_buf = maxf(0.0, dash_buf - dt)
	wall_coyote = maxf(0.0, wall_coyote - dt)
	wall_lock = maxf(0.0, wall_lock - dt)
	attack_cd = maxf(0.0, attack_cd - dt)
	attack_buf = maxf(0.0, attack_buf - dt)
	if on_floor:
		air_dash = true
		flaps = int(t.air_jumps)
		glide_armed = false

	# --- crouch (jam-look copy): hold down on the ground; she stays down while a ceiling is too low to stand
	var want_crouch := on_floor and control and Input.is_action_pressed("down") and roll_t <= 0.0      # a roll is not a crawl
	if locked and lock_name == "slide_in":
		want_crouch = on_floor            # the slide's first steps play out whatever she holds
	elif locked and not crouching:
		want_crouch = false
	if want_crouch and not crouching:
		_set_height(float(T.v.get("crawl_height", CROUCH_H)))      # jam-level copy: flat on her belly, a low crawl
		crouching = true
		# jam-level copy: at a full run, down is a slide: feet first, low, most of her speed kept, under whatever is there
		rslide = absf(velocity.x) >= float(t.get("slide_from", 400.0))
		event.emit("slide" if rslide else "godown")
		if rslide:
			_lock("slide_in", 9, "", 2)
		getup_t = 0.0
		if not rslide:
			godown_t = float(t.get("godown_time", 0.0))
	elif crouching and not want_crouch and _room_to_stand():
		_set_height(HEIGHT)
		crouching = false
		event.emit("slide_end" if rslide else "getup")
		if rslide:
			_lock("slide_out", 14, "jump", 2)
		godown_t = 0.0
		if not rslide:
			getup_t = float(t.get("getup_time", 0.0))
		rslide = false
	if rslide and absf(velocity.x) < float(t.get("slide_until", 230.0)):
		rslide = false                # the slide has run out under something low: on her belly from here
		event.emit("godown")
	walking = control and (Input.is_action_pressed("walk") or charge_walk()) and not crouching

	# --- attack (works during anything but a dash)
	if (free or (locked and "attack" in lock_break)) and control and powers.attack and Input.is_action_just_pressed("attack"):
		attack_buf = float(t.get("attack_buffer", t.jump_buffer))
	if float(t.get("attack_combo", 0.0)) > 0.0:
		_combo_step(dt, on_floor)         # jam-level copy: the three-swing pattern
	elif attack_buf > 0.0 and attack_cd <= 0.0:
		_start_attack(on_floor)

	# --- dash: a burst along the ground or through the air, passing through shadow veils
	if free and powers.dash and Input.is_action_just_pressed("dash"):
		if not on_floor and Input.is_action_pressed("down") and not diving:
			# jam-level copy: down and dash in the air is a dive: straight down, fast, with little of her sideways speed
			diving = true
			gliding = false
			glide_armed = false
			velocity = Vector2(velocity.x * 0.25, float(t.get("dive_speed", 1500.0)))
			event.emit("dive")
		else:
			dash_buf = 0.1
	if diving and not on_floor:
		velocity.x = move_toward(velocity.x, 0.0, 900.0 * dt)
		velocity.y = float(t.get("dive_speed", 1500.0))
		var dive_vy := velocity.y
		move_and_slide()
		_after_move(dt, dive_vy)
		return
	if dash_buf > 0.0 and dash_t <= 0.0 and dash_cd <= 0.0 and (on_floor or air_dash or clinging):
		_start_dash(x)
	if dash_t > 0.0:
		_dash_step(dt)
		return

	# --- jam-level copy: a slope too steep to stand on. She sits back and slides down it, gathering speed; jump leaps
	# off it; off its foot she keeps what she has gathered.
	var fn := get_floor_normal() if on_floor else Vector2.UP
	if on_floor and absf(fn.x) > 0.5 and roll_t <= 0.0:
		var sdir := 1 if fn.x > 0.0 else -1
		if not sloping:
			sloping = true
			slope_v = maxf(absf(velocity.x), float(t.get("slope_start", 240.0)))
			if crouching:
				_set_height(HEIGHT)
				crouching = false
			rslide = false
			squat_t = 0.0
			land_t = 0.0
			event.emit("slope")
		slope_dir = sdir
		slope_v = minf(slope_v + float(t.get("slope_accel", 1100.0)) * dt, float(t.get("slope_max", 900.0)))
		facing = sdir
		if jump_pressed:
			sloping = false
			velocity.x = sdir * slope_v * 0.7071
			buffer = 0.0
			_jump(_ground_jump_speed(absf(velocity.x)), "ground")
			event.emit("slope_off")
		else:
			velocity = Vector2(-fn.y, fn.x) * slope_v * (1.0 if fn.x > 0.0 else -1.0)     # down along the slope
		var svy := velocity.y
		move_and_slide()
		_after_move(dt, svy)
		return
	if sloping:
		sloping = false
		if on_floor:                   # off the slope's foot onto level ground
			velocity = Vector2(slope_dir * slope_v * float(t.get("slope_keep", 0.9)), 0.0)
		event.emit("slope_off")

	# --- claws: cling to a wall she pushes into while falling; she slides slowly and can leap off
	wall = 0 if on_floor else _wall_side()
	_update_cling(x, dt)
	# jam-level copy: pushing into a wall whose top is by her head, her hands catch the ledge
	if powers.claws and not on_floor and wall != 0 and x == wall and velocity.y >= float(t.get("ledge_catch_vy", 0.0)) and _ledge_cd <= 0.0 and combo == 0:
		if _try_ledge():
			return
	# Little Flame, 2026-11-19 (Justin): "if she can't make it, she falls, then grabs the ledge and pulls herself up".
	# A jump that clears a top lands on it; one that does not is caught on the way down (above), hangs, and pulls up
	# from the hang. Nothing grabs a lip while rising or joins the pull-up part way.

	# --- running: reach top speed in ground_accel_time, stop in ground_stop_time, swing round in turn_time
	var top: float = t.run_speed * (t.glide_speed_mult if gliding else 1.0) * (CROUCH_MULT if crouching else (WALK_MULT if walking else 1.0))
	if crouching:                  # jam-level copy: the low crawl has its own speed
		top = float(t.get("crawl_speed", top))
		if godown_t > 0.0 and not rslide:      # Little Flame: still going down: she does not crawl yet
			top = 0.0
	godown_t = maxf(0.0, godown_t - dt)
	getup_t = maxf(0.0, getup_t - dt)
	spring_t = maxf(0.0, spring_t - dt)
	soft_t = maxf(0.0, soft_t - dt)
	if squat_t > 0.0:              # jam-level copy: she slows as she gathers to jump
		top *= float(t.get("jump_squat_speed", 0.5))
	elif land_t > 0.0:             # jam-level copy: she is still soaking up a landing
		top *= float(t.get("land_speed", 0.2))
	land_t = maxf(0.0, land_t - dt)
	if roll_t > 0.0 and on_floor:      # jam-level copy: rolling, she holds the roll's speed whatever the stick says
		roll_t = maxf(0.0, roll_t - dt)
		if land_t <= 0.0:
			velocity.x = roll_dir * float(t.get("roll_speed", 430.0))
			facing = roll_dir
			x = float(roll_dir)
			top = maxf(top, float(t.get("roll_speed", 430.0)))
	var target: float = x * top
	# jam-level copy: a swing on the ground plants her; while it can hit she lunges forward with it
	var lunging := false
	# Little Flame: at a run (the stick held the way she is going) a swing does not plant her: she keeps her speed
	# and cuts through. From a stand it is the jam's swing: planted, with a short lunge.
	var planted := combo > 0 and on_floor and fire == ""
	if planted and float(t.get("attack_keep_run", 0.0)) > 0.0 and x != 0.0 and signf(x) == signf(velocity.x) \
			and absf(velocity.x) >= float(t.get("attack_keep_from", 200.0)) and not (combo == 1 and lunge_swing):
		planted = false
	var lunge_go := planted and combo == 1 and lunge_swing and combo_t < float(t.get("lunge_steps", 7)) / 60.0
	if planted:
		var sw := _swing(combo)
		lunging = combo_t >= float(sw.wind) and combo_t < float(sw.wind) + float(sw.hit)
		target = facing * float(sw.lunge) if lunging else x * top * float(t.get("attack_move_mult", 0.15))
		if combo == 1 and lunge_swing:
			target = facing * float(t.get("lunge_speed", 950.0)) if lunge_go else 0.0
	var rate: float
	if on_floor:
		if x == 0.0:
			rate = t.run_speed / t.ground_stop_time
		elif velocity.x != 0.0 and signf(x) != signf(velocity.x):
			rate = t.run_speed / t.turn_time
		else:
			rate = t.run_speed / t.ground_accel_time
			# jam-level copy: up to a jog she gains speed at that rate. From a jog to a sprint she builds slowly at
			# first and then quicker (sprint_build_curve: 1 = a steady build), so she holds near the jog a while.
			var jog: float = float(t.get("jog_speed_mult", 1.0)) * float(t.run_speed)
			var build: float = float(t.get("sprint_build_time", 0.0))
			var now := absf(velocity.x)
			if now >= jog - 1.0 and build > 0.0 and jog < float(t.run_speed):
				if now < absf(target):
					var curve: float = maxf(1.0, float(t.get("sprint_build_curve", 1.0)))
					var k := clampf((now - jog) / (float(t.run_speed) - jog), 0.0, 1.0)
					var tau := build * pow(k, 1.0 / curve) + dt        # how far along the build she is, one step on
					var want := jog + (float(t.run_speed) - jog) * pow(minf(tau / build, 1.0), curve)
					rate = maxf(want - now, 0.0) / dt
				else:      # a gather slowing her with the stick still held
					rate = (float(t.run_speed) - jog) / float(t.get("sprint_ease_time", build))
	else:
		rate = t.run_speed / (t.air_stop_time if x == 0.0 else t.air_accel_time)
	# Little Flame: getting up, and springing out of a hard landing, she gathers speed slowly
	if on_floor and x != 0.0 and not crouching and (velocity.x == 0.0 or signf(x) == signf(velocity.x)):
		if getup_t > 0.0:
			rate *= float(t.get("getup_accel", 1.0))
		elif spring_t > 0.0 and land_t <= 0.0:
			rate *= float(t.get("land_spring_accel", 1.0))
	if planted:
		rate = float(t.run_speed) / 0.07
	if lunge_go:
		rate = float(t.get("lunge_speed", 950.0)) * 30.0     # at speed in two steps
	elif crouching and on_floor and absf(velocity.x) > top + 1.0:
		# jam-level copy: going down at a run she dives flat and slides on her belly, losing her speed over a moment
		rate = float(t.run_speed) / float(t.get("slide_time" if rslide else "crawl_slide_time", 0.45))
	if clinging:
		velocity.x = wall * 60.0      # keep pressed into the wall
		facing = -wall
	elif wall_lock <= 0.0:
		velocity.x = move_toward(velocity.x, target, rate * dt)
		if x != 0.0 and combo == 0 and fire == "":
			facing = int(x)
	if fire != "":
		velocity.x = _fire_travel(dt)
	if locked and lock_name == "flurry" and combat != null and combat.heavy_n >= 0:
		# 2026-11-21: the charged attack travels (combat.gd flurry_path): this step's share of it, the way she faces
		var fstep: int = combat.heavy_n
		velocity.x = facing * (combat.flurry_at(fstep + 1) - combat.flurry_at(fstep)) * 60.0
	if locked and lock_name == "turn" and on_floor:
		# 2026-11-21 (Justin: "i think she needs to slide more before turning, i want more of a commit"): a skid on
		# the old way braking evenly to 0 (turn_skid_steps), planted for the pivot (turn_pivot_steps, facing the
		# new way from lock_turn_flip), then the push-off the new way to turn_push_speed (turn_push_steps)
		var tn := turn_n
		turn_n += 1
		var sk := int(t.get("turn_skid_steps", 18))
		var pv := int(t.get("turn_pivot_steps", 6))
		var pu := int(t.get("turn_push_steps", 10))
		if tn < sk:
			velocity.x = turn_old * turn_from_v * (1.0 - float(tn + 1) / float(sk))
		elif tn < sk + pv:
			velocity.x = 0.0
		else:
			velocity.x = -turn_old * float(t.get("turn_push_speed", 250.0)) * minf(1.0, float(tn - sk - pv + 1) / float(pu))
		facing = int(turn_old) if tn < int(t.get("lock_turn_flip", 21)) else -int(turn_old)

	# --- gravity: heavier falling, heavier once jump is let go, lighter hanging at the top while it's held
	# a wall cling or a glide caps the fall; past the cap they brake her rather than snap
	if not jump_held:
		glide_armed = false
	gliding = powers.glide and glide_armed and not on_floor and not clinging and velocity.y >= 0.0
	# Little Flame: an updraught. With her glide open in one (jump held after the double jump) it carries her up.
	var lift: bool = powers.glide and glide_armed and not on_floor and not clinging and level.in_updraft(position + Vector2(0.0, -60.0))
	if lift != lifted:
		lifted = lift
		event.emit("updraft" if lift else "updraft_off")
	if lifted:
		gliding = true
	var mult := 1.0
	if velocity.y > 0.0:
		mult = t.fall_gravity_mult
	elif rising and not jump_held:
		mult = t.release_gravity_mult
	if jump_held and not on_floor and absf(velocity.y) < t.apex_speed:
		mult = t.apex_gravity_mult
	var cap: float = t.max_fall_speed
	if clinging:
		# 2026-11-22 (Justin: "we want the wall hangs / grabs to make sense"): the grab holds her (wall_catch_time, the
		# painted catch), then she starts to slide, gathering to wall_slide_speed at a share of gravity
		cap = 0.0 if cling_t < float(t.get("wall_catch_time", 0.0)) else float(t.wall_slide_speed)
		mult = float(t.get("wall_slide_gravity", 1.0))
	elif gliding:
		cap = t.glide_fall_speed
	if lifted:
		velocity.y = move_toward(velocity.y, -float(t.get("updraft_speed", 520.0)), float(t.get("updraft_accel", 3000.0)) * dt)
	elif velocity.y > cap:
		velocity.y = move_toward(velocity.y, cap, t.glide_brake * dt)
	else:
		velocity.y = minf(velocity.y + gravity() * mult * dt, cap)
	if velocity.y >= 0.0:
		rising = false

	# --- jumps, in order: from the ground (or just after leaving it), off a wall, a flap in the air
	if squat_t > 0.0:              # jam-level copy: the gather ends in the jump
		squat_t -= dt
		if squat_t <= 0.0:
			squat_t = 0.0
			_jump(_ground_jump_speed(run_up), "ground")
	elif buffer > 0.0:
		if coyote > 0.0:
			if float(t.get("jump_squat_time", 0.0)) > 0.0 and on_floor:
				squat_t = float(t.get("jump_squat_time", 0.0))
				run_up = absf(velocity.x)
				buffer = 0.0
				event.emit("squat")
			else:
				_jump(_ground_jump_speed(absf(velocity.x)), "ground")
		elif powers.claws and (clinging or wall != 0 or wall_coyote > 0.0):
			if float(t.get("wall_squat_time", 0.0)) > 0.0:
				wsquat_t = float(t.get("wall_squat_time", 0.0))
				wsquat_dir = wall if wall != 0 else wall_coyote_dir
				buffer = 0.0
				event.emit("wall_squat")
			else:
				wsquat_dir = 0
				_wall_jump()
		elif jump_pressed and powers.flap and flaps > 0:
			flaps -= 1
			_jump(sqrt(2.0 * gravity() * t.double_jump_height), "flap")
			event.emit("flap")
			if float(t.get("glide_on_flap", 0.0)) > 0.0:
				glide_armed = true      # Little Flame: keep jump held after the double jump and she glides
		elif jump_pressed and powers.glide:
			glide_armed = true      # the buffer stays, so a press just before landing still jumps

	var pm := poly_move()
	if attack_t > 0.0:
		attack_t -= dt
		if pm.is_empty():
			_attack_hits()
	if striking and (on_floor or vine >= 0 or in_water or ledge != 0 or clinging or knocked or dash_t > 0.0):
		striking = false             # caught, swimming, dashing or hit: it ends (a landing ends it in _after_move)
	if striking:
		# 2026-11-21 (Justin: "she moves to that position and holds it until she connects"): it hits every step, with
		# its fire lance (hits.json bounce "hold") or, until that comes, the box under her feet; a hit bounces her
		attack_t = maxf(attack_t, 2.0 / 60.0)
		strike_n += 1
		var hold := hit_poly("bounce", "hold")
		_attack_hits(hold if not hold.is_empty() else null)
	elif not pm.is_empty():
		var shape := hit_poly(pm[0], pm[1])
		if int(pm[1]) == first_hit_step(pm[0]):
			_attack_hit.clear()
		if not shape.is_empty():
			_attack_hits(shape)
	if fire != "" and FIRE[fire].has("swing") and fire_n >= FIRE_PARRY and fire_n < first_hit_step(fire):
		attack_dir = Vector2(facing, 0)
		for e in level.parries:
			e.parry_cut(attack_rect())

	var vy_before := velocity.y
	if _vy_last < 0.0 and vy_before >= 0.0 and not on_floor and not clinging:
		event.emit("apex")
	_vy_last = vy_before
	if vine_rise > 0.0:
		var slower := maxf(0.0, vine_rise - gravity() * dt)
		if on_floor or clinging or knocked or _vine_cd <= 0.0 or move_and_collide(Vector2(0.0, -0.5 * (vine_rise + slower) * dt)) != null:
			slower = 0.0
		vine_rise = slower
	move_and_slide()
	if is_on_ceiling() and vy_before < 0.0:
		_corner_slide(vy_before)
	_after_move(dt, vy_before)


func _set_height(h: float) -> void:
	_shape.size = Vector2(BOX_W, h)
	_cs.position = Vector2(0, -h / 2)


func _room_to_stand() -> bool:
	return not test_move(global_transform, Vector2(0, -(HEIGHT - _shape.size.y) - 1.0))


## jam-level copy: the take-off speed of a ground jump. From a standstill she reaches jump_height times
## jump_slow_mult, at full run speed jump_height times jump_fast_mult, and in between by her run-up.
func _ground_jump_speed(run_speed_now: float) -> float:
	var t := T.v
	var k := clampf(run_speed_now / float(t.run_speed), 0.0, 1.0)
	var h: float = float(t.jump_height) * lerpf(float(t.get("jump_slow_mult", 1.0)), float(t.get("jump_fast_mult", 1.0)), k)
	return sqrt(2.0 * gravity() * h)


func _jump(speed: float, kind: String) -> void:
	air_from = kind
	velocity.y = -speed
	rising = true
	buffer = 0.0
	coyote = 0.0
	gliding = false
	jumped.emit(kind)
	if log_events:
		_log = {kind = kind, x0 = position.x, y0 = position.y, top = position.y, t = 0.0}


# --- claws -----------------------------------------------------------------------------------------------

func _wall_side() -> int:
	for d in [facing, -facing]:
		var c := KinematicCollision2D.new()
		if test_move(global_transform, Vector2(d * 4, 0), c) and absf(c.get_normal().x) > 0.9:
			return d
	return 0


func _update_cling(x: float, dt: float) -> void:
	if not powers.claws or wall == 0:
		if clinging:
			_leave_wall()
		return
	if not clinging:
		if x == wall and velocity.y >= 0.0:
			clinging = true
			cling_t = 0.0
			event.emit("cling")
			_unstick = 0.0
			air_dash = true
			flaps = int(T.v.air_jumps)
			rising = false
	elif x == -wall:
		_unstick += dt
		if _unstick >= T.v.wall_stick_time:
			_leave_wall()
	else:
		_unstick = 0.0
	if clinging:
		cling_t += dt


func _leave_wall() -> void:
	clinging = false
	wall_coyote = T.v.wall_coyote_time
	wall_coyote_dir = wall


func _wall_jump() -> void:
	var dir := wall if wall != 0 else wall_coyote_dir
	if wsquat_dir != 0:            # Little Flame: the wall she coiled on
		dir = wsquat_dir
		wsquat_dir = 0
	clinging = false
	wall_coyote = 0.0
	# 2026-11-21 (Justin: "you shouldn't be able to jump up from a wall hang, you should jump up and away from the wall,
	# needing a second wall to go up"): always up and away, stick held toward the wall or not. The kick up the same
	# wall (a small push out, steering on) is gone; height on walls takes a second wall opposite
	velocity.x = -dir * T.v.wall_jump_push
	facing = -dir
	wall_lock = T.v.wall_jump_lock
	_jump(sqrt(2.0 * gravity() * T.v.wall_jump_height), "wall")
	event.emit("walljump")


# --- dash ------------------------------------------------------------------------------------------------

func _start_dash(x: float) -> void:
	combo = 0
	fire = ""
	dash_dir = int(x) if x != 0.0 else facing
	if clinging:
		dash_dir = -wall
		clinging = false
	facing = dash_dir
	dash_t = T.v.dash_time
	dash_cd = T.v.dash_cooldown
	if combat != null:
		dash_cd = combat.dash_cooldown(dash_cd)
	dash_buf = 0.0
	if not is_on_floor():
		air_dash = false
	rising = false
	gliding = false
	wall_lock = 0.0
	collision_mask = SOLID
	dashed.emit(dash_dir)
	event.emit("dash")
	if log_events:
		_dash_x0 = position.x


func _dash_step(dt: float) -> void:
	var before := box()
	var range_mult: float = combat.dash_distance_mult() if combat != null else 1.0
	velocity = Vector2(dash_dir * T.v.dash_distance * range_mult / T.v.dash_time, 0.0)
	move_and_slide()
	if combat != null:
		combat.dash_attack(before.merge(box()))
	dash_t -= dt
	var blocked := is_on_wall()
	if dash_t <= 0.0001 or blocked:
		if _in_veil() and not blocked:
			dash_t = 0.001       # never stop inside a veil
		else:
			dash_t = 0.0
			collision_mask = SOLID | VEIL
			velocity.x = dash_dir * T.v.run_speed * T.v.dash_carry
			if log_events:
				print("DASH  covered %.0f px%s" % [absf(position.x - _dash_x0), " (stopped by a wall)" if blocked else ""])
	_after_move(dt, 0.0)


func _in_veil() -> bool:
	var b := box()
	for r in level.veils:
		if b.intersects(r):
			return true
	return false


# --- attack ----------------------------------------------------------------------------------------------

func _start_attack(on_floor: bool, down := false) -> void:
	var y := input_y()
	if down:                       # Little Flame: the bounce strike, coming down after its raise
		y = 1.0
	elif y > 0.0 and not on_floor and float(T.v.get("strike_windup_time", 0.0)) > 0.0:
		if strike_t <= 0.0:
			strike_t = float(T.v.get("strike_windup_time", 0.0))
			event.emit("strike_windup")
		attack_buf = 0.0
		return
	if down:
		striking = true              # the strike comes down and holds (it ends on a hit or a landing)
		strike_n = 0
		event.emit("strike")
	if y < 0.0:
		attack_dir = Vector2.UP
	elif y > 0.0 and not on_floor:
		attack_dir = Vector2.DOWN
	else:
		attack_dir = Vector2(facing, 0)
	attack_t = T.v.attack_time
	attack_cd = T.v.attack_cooldown
	attack_buf = 0.0
	_attack_hit.clear()
	if combat != null:
		combat.attack_seed = combat.B1.seed_roll()   # the Thunderseed: once an attack
	attacked.emit(attack_dir)
	if log_events:
		print("SWING %s at col %.1f, box %s" % [attack_dir, position.x / 60.0, attack_rect()])


func attack_rect() -> Rect2:
	# 2026-11-20: each swing reaches as far as her painted dagger's tip at its hit steps (the backhand and the spin
	# their own numbers); attack_reach for the first slash and the swings up and down
	var base: float = float(T.v.attack_reach)
	if rspin_thrust:
		base = float(T.v.get("thrust_reach", 110.0))
	elif combo == 2:
		base = float(T.v.get("attack_reach_2", base))
	elif combo == 3:
		base = float(T.v.get("rspin_reach" if rspin_n >= 0 else "spin_reach", base))
	var reach: float = base * (combat.reach_mult() if combat != null else 1.0)    # Little Flame: might 2
	if combo == 3:               # the spin reaches both ways
		return Rect2(position.x - reach, position.y - HEIGHT + 5, reach * 2.0, 125)
	if attack_dir.y < 0.0:
		return Rect2(position.x - 65, position.y - HEIGHT - reach + 30, 130, reach)
	if attack_dir.y > 0.0:
		return Rect2(position.x - 65, position.y - 20, 130, reach)
	var x0 := position.x if attack_dir.x > 0.0 else position.x - reach    # 2026-11-18: from her middle out to her painted dagger's tip
	return Rect2(x0, position.y - HEIGHT + 5, reach, 120)


## The move with a hit shape she is in, and its step on the move's own clock (hit-stop steps not counted): [] if none.
func poly_move() -> Array:
	if fire != "":
		return [fire, fire_n] if HITS.has(fire) else []
	var m := ""
	if combo == 1 or combo == 2:
		m = "air_slash" if swing_air else ("slash" if combo == 1 else "backhand")
		if combo == 1 and lunge_swing and not swing_air:
			m = "lunge"
	elif combo == 3:
		m = "spin"                   # 2026-11-23: the spin hits by its drawn shape too (hits.json), where it has one
	if not HITS.has(m):
		return []
	return [m, int(roundf(combo_t * 60.0))]


## The moves playing now and their steps, for the arcs drawn with them (fx.gd): the shaped ones and the spins.
func arc_moves() -> Array:
	var out := []
	var pm := poly_move()
	if not pm.is_empty():
		out.append(pm)
	if combo == 3 and pm.is_empty():
		out.append(["spin", int(roundf(combo_t * 60.0))])
	if striking:
		out.append(["bounce_hold", strike_n])     # its mark loops through the hold
	if rspin_n >= 0:
		out.append(["run_spin", rspin_n])
		out.append(["run_spin_thrust", rspin_n])
	return out


## 2026-11-21 (Justin: "you charge up and release a flurry ... she'd need to have a walking animation with her dagger
## out"): the attack held on the ground, she walks with her dagger out, no faster than her walk
func charge_walk() -> bool:
	return combat != null and combat.atk_hold >= float(T.v.get("charge_walk_from", 0.12)) and is_on_floor()


func might_key() -> String:
	return "2" if combat != null and combat.rank("might") >= 2 else "1"


func first_hit_step(move: String) -> int:
	var st: Dictionary = HITS.get(move, {}).get("1", {})
	var lo := 1 << 30
	for k in st:
		lo = mini(lo, int(k))
	return lo


## A move's hit shape at a step, in the room, mirrored when she faces left; empty when it does not hit then.
func hit_poly(move: String, step, at: Vector2 = position, face: int = facing) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in HITS.get(move, {}).get(might_key(), {}).get(str(step), []):
		out.append(at + Vector2(float(q[0]) * face, float(q[1])))
	return out


func _attack_hits(shape = null) -> void:
	var hits: Array = level.hit(attack_rect() if shape == null else shape, _attack_hit, position, combo == 1 or combo == 2, combat.swing_info(combo) if combat != null else {})
	if hits.is_empty():
		return
	var pogo := attack_dir.y > 0.0
	if pogo:
		velocity.y = -sqrt(2.0 * gravity() * T.v.pogo_height)
		rising = false
		air_dash = true
		flaps = int(T.v.air_jumps)
		attack_t = 0.0
		striking = false
	elif attack_dir.x != 0.0 and combo != 3:
		if is_on_floor() and float(T.v.attack_recoil) > 0.0:   # jam-level copy: in the air a slash cuts through and she keeps her line. Little Flame: nor on the ground when attack_recoil is 0
			velocity.x = -attack_dir.x * T.v.attack_recoil
	hitstop = T.v.hit_stop
	struck.emit(hits[0], pogo)
	if pogo:
		event.emit("pogo")


# --- jam-level copy: the attack pattern ---------------------------------------------------------------------

## The attack is a pattern of three swings, each pressed for: a slash, a backhand, then a full spin. Each has a
## wind-up, a time it can hit and a recovery. A press during a swing, or just after it, brings the next one.
func _swing(n: int) -> Dictionary:
	var t := T.v
	if n == 3:
		return {wind = float(t.get("spin_wind", 0.14)), hit = float(t.get("spin_time", 0.34)),
			total = float(t.get("spin_total", 0.72)), lunge = float(t.get("spin_lunge", 300.0))}
	if swing_air:
		return {wind = 4.0 / 60.0, hit = float(t.attack_time), total = 17.0 / 60.0, lunge = 0.0}
	return {wind = float(t.get("attack_wind", 0.07)), hit = float(t.attack_time),
		total = float(t.get("attack_total", 0.32)), lunge = float(t.get("attack_lunge", 200.0))}


func _combo_step(dt: float, on_floor: bool) -> void:
	if fire != "":
		_fire_step()
		return
	combo_grace = maxf(0.0, combo_grace - dt)
	if combo == 0 and queued_swing > 0:
		# 2026-11-18 (Justin: "There should be a commit and a delay between attacks"): a swing pressed for during the
		# one before waits out that swing's painted recovery (attack_gap) before it begins; she is in her stand or her
		# run meanwhile, so the view shows the recovery she was painted with
		queue_t -= dt
		if queue_t <= 0.0:
			var n := queued_swing
			queued_swing = 0
			_begin_swing(n)
		attack_buf = 0.0
		return
	if combo == 0:
		if attack_buf > 0.0 and attack_cd <= 0.0 and not (lock_t > 0.0 and lock_name == "flurry"):   # 2026-11-23: a press in the flurry began a running spin inside it
			var y := input_y()
			if y < 0.0 or (y > 0.0 and not on_floor):
				_start_attack(on_floor)          # aimed up or down: the single swing, as before
			elif on_floor and dash_t > 0.0:
				pass                             # 2026-11-22: no attack out of the middle of a dash (the spin began in it and cut down what the dash passed through); the press waits in its buffer
			elif on_floor and absf(velocity.x) >= float(T.v.get("rspin_from", 300.0)):
				_start_run_spin()                # 2026-11-21: at a run the attack is the running spin and its lunge
			else:
				_begin_swing(combo_last + 1 if combo_grace > 0.0 and combo_last < 3 else 1)
		return
	var sw := _swing(combo)
	var before := combo_t
	combo_t += dt
	if before < float(sw.wind) and combo_t >= float(sw.wind):      # the wind-up ends: from here the swing can hit
		attack_dir = Vector2(facing, 0)
		attack_t = float(sw.hit)
		_attack_hit.clear()
		if combat != null:
			combat.attack_seed = combat.B1.seed_roll()
		attacked.emit(attack_dir)
		event.emit("swing%d" % combo)
	if attack_buf > 0.0 and combo < 3:
		combo_next = true
		attack_buf = 0.0
	if combo_t >= float(sw.total):
		combo_last = combo
		if combo_next and combo < 3:
			combo = 0
			queued_swing = combo_last + 1
			queue_t = 2.0 / 60.0 if swing_air and not on_floor else float(T.v.get("attack_gap", 0.0))
			if queue_t <= 0.0:
				queued_swing = 0
				_begin_swing(combo_last + 1)
			else:
				event.emit("swingend")
		else:
			combo = 0
			combo_grace = float(T.v.get("combo_window", 0.25)) if combo_last < 3 else 0.0
			attack_cd = float(T.v.attack_cooldown) if combo_last == 3 else 0.0
			event.emit("swingend")


func _begin_swing(n: int) -> void:
	if n > 1 and swing_air and is_on_floor():     # 2026-12-01: an air slash that has landed: the floor's own attack begins, not the old backhand
		if absf(velocity.x) >= float(T.v.get("rspin_from", 300.0)):
			_start_run_spin()
			return
		n = 1
	if n == 1 and _fire_ready():
		var ahead := input_x() != 0.0 and int(signf(input_x())) == facing
		_fire_set("fire_f" if ahead and not _fire_near() else "fire1")
		return
	combo = n
	swing_air = not is_on_floor()
	combo_t = AIR_CUT_START if swing_air and n < 3 else 0.0
	lunge_swing = n == 1 and is_on_floor() and input_x() != 0.0 and int(signf(input_x())) == facing and HITS.has("lunge")
	if is_on_floor() and (absf(velocity.x) < float(T.v.get("lock_swing_below", 300.0)) or n < 3):     # a standing swing commits; 2026-11-18: a running slash or backhand commits too
		if n < 3:
			_lock("swing", 20, "attack,dash", 2)
		else:
			_lock("spin", 44, "dash", 2)
	combo_next = false
	attack_buf = 0.0
	event.emit("windup%d" % n)


# --- her new combo and throw (FIRE) ------------------------------------------------------------------------------

## A standing press 1 of hers, with everything the new combo needs (press 1 is never aimed, and at a run it is the
## running spin).
func _fire_ready() -> bool:
	return is_on_floor() and not sloping and absf(velocity.x) < float(T.v.get("rspin_from", 300.0)) and view.painted \
			and FIRE.keys().all(func(k): return view.pack.has(k) and _motions().get(k, {}).has("dx"))


func _fire_near() -> bool:
	var r := FIRE_NEAR if facing > 0 else Rect2(-FIRE_NEAR.end.x, FIRE_NEAR.position.y, FIRE_NEAR.size.x, FIRE_NEAR.size.y)
	r.position += position
	for e in level.enemies:
		if not e.dead:
			var b: Rect2 = e.rect()
			if b.has_area() and r.intersects(b):
				return true
	return false


func _fire_set(k: String) -> void:
	fire = k
	fire_n = 0
	fire_next = false
	attack_buf = 0.0
	attack_t = 0.0
	swing_air = false
	lunge_swing = false
	combo_next = false
	combo_last = 0               # nothing of today's pattern follows it
	combo_grace = 0.0
	_fire_hold()
	if combo > 0:
		event.emit("windup%d" % combo)


## combo is its press while it holds her, 0 once other input can end it.
func _fire_hold() -> void:
	var held := fire_n < int(FIRE[fire].get("free", FIRE_HELD))
	combo = int(FIRE[fire].get("combo", 0)) if held else 0
	combo_t = fire_n / 60.0
	if held:
		lock_t = 2.0 / 60.0      # through the next step: only a dash breaks it
		lock_name = "fire"
		lock_break = "dash"
		lock_x = 2
	elif lock_name == "fire":
		lock_t = 0.0


func _fire_step() -> void:
	var d: Dictionary = FIRE[fire]
	if attack_buf > 0.0 and (d.has("to") or fire_n >= int(d.free)):
		fire_next = true
		attack_buf = 0.0
	fire_n += 1
	if fire_n >= int(view.pack[fire].n):
		if not d.has("to"):
			_fire_end()
		elif fire_next:
			_fire_set(d.to)
		else:
			event.emit("swingend")
			_fire_set(d.rec)
		return
	if fire_next and fire_n >= int(d.get("again", FIRE_HELD)):
		_fire_end()
		_begin_swing(1)
		return
	_fire_hold()
	if fire == "fire3" and fire_n == int(d.free):
		event.emit("swingend")
	if fire_n == int(d.get("swing", -1)):
		attack_dir = Vector2(facing, 0)
		_attack_hit.clear()
		if combat != null:
			combat.attack_seed = combat.B1.seed_roll()
		attacked.emit(attack_dir)
		event.emit("swing%d" % combo)
	elif fire == "fire3" and fire_n == 20:
		event.emit("swing_last")     # the last cut's sound
	elif fire == "fire3" and fire_n == 23:
		event.emit("fire_land")      # might 4's ring goes out as she lands


func _fire_end() -> void:
	if combo > 0:
		event.emit("swingend")
	fire = ""
	fire_next = false
	combo = 0
	attack_t = 0.0
	if lock_name == "fire":
		lock_t = 0.0


## Her speed this step by the set's own travel; none where it would take her off an edge, onto a slope (she would slide
## away down it), into thorns or up against an enemy.
func _fire_travel(dt: float) -> float:
	var dx: Array = _motions()[fire].dx
	var by := facing * (float(dx[fire_n]) - (float(dx[fire_n - 1]) if fire_n > 0 else 0.0))
	if by != 0.0 and not test_move(global_transform.translated(Vector2(by, -4.0)), Vector2(0.0, 12.0 + 2.0 * absf(by))):
		return 0.0
	for s in level.slopes:
		var down: bool = s.dir == facing
		var lip: Vector2 = s.top if down else s.bottom
		var gap := (lip.x - position.x) * facing - (0.0 if down else BOX_W / 2 + 12.0)
		if absf(lip.y - position.y) < 8.0 and gap > -BOX_W - 12.0 and gap < by * facing:
			return 0.0
	var b := box()
	b.position.x += by
	for s in level.spikes:
		if b.intersects(s):
			return 0.0
	b = b.grow_side(SIDE_RIGHT if facing > 0 else SIDE_LEFT, FIRE_GAP)
	for e in level.enemies:
		if not e.dead:
			var r: Rect2 = e.rect()
			if r.has_area() and (r.get_center().x - position.x) * facing > 0.0 and b.intersects(r):
				return 0.0
	return by / dt


# --- jam-level copy: ledges -----------------------------------------------------------------------------------

## The wall she is pushing into ends by her head with room above it: her hands catch its top edge.
func _try_ledge(reach_down := -1.0) -> bool:
	var t := T.v
	if reach_down < 0.0:
		reach_down = float(t.get("ledge_reach_down", 60.0))
	var cell: float = level.CELL
	var cx := int(floor((position.x + wall * (BOX_W / 2 + 8)) / cell))
	var head := position.y - HEIGHT
	var near := int(floor(head / cell))
	for row: int in [near, near + 1, near - 1]:
		if level.at(cx, row) != "#" or level.at(cx, row - 1) == "#" or level.at(cx, row - 2) == "#" or level.at(cx, row - 3) == "#":
			continue
		var top: float = float(row) * cell
		# move_and_slide keeps a small clearance from the floor of a shallow pool.
		if head + safe_margin < top - float(t.get("ledge_reach_up", 45.0)) or head > top + reach_down:
			continue
		var face: float = float(cx if wall > 0 else cx + 1) * cell
		ledge = 1
		ledge_t = 0.0
		ledge_dir = wall
		ledge_grab = position
		ledge_from = Vector2(face - wall * float(t.get("ledge_hand_x", BOX_W / 2 + 0.5)), top + float(t.get("ledge_hang", 140.0)))
		ledge_to = Vector2(face + wall * (BOX_W / 2 + 14.0), top)
		clinging = false
		rising = false
		gliding = false
		velocity = Vector2.ZERO
		facing = wall
		air_dash = true
		flaps = int(t.air_jumps)
		event.emit("ledge")
		return true
	return false


## Afloat, swimming at a lily pad: her hands catch its edge, as they do a bank's (_try_ledge), and she pulls herself up onto it.
func _try_pad(dir: int) -> bool:
	var t := T.v
	var hand: float = t.get("ledge_hand_x", BOX_W / 2 + 0.5)
	for r: Rect2 in level.pads:
		var edge: float = r.position.x if dir > 0 else r.end.x
		var gap := (edge - position.x) * dir
		if gap < 0.0 or gap > hand + 6.0 or position.y < r.position.y + 40.0 or position.y - HEIGHT > r.position.y + float(t.get("swim_reach", 100.0)):
			continue
		ledge = 1
		ledge_t = 0.0
		ledge_dir = dir
		ledge_grab = position
		ledge_from = Vector2(edge - dir * hand, r.position.y + float(t.get("ledge_hang", 140.0)))
		ledge_to = Vector2(edge + dir * (BOX_W / 2 + 14.0), r.position.y)
		velocity = Vector2.ZERO
		facing = dir
		air_dash = true
		flaps = int(t.air_jumps)
		event.emit("ledge")
		return true
	return false


## jam-level copy: running at a wall one block high with open ground on top, she vaults it.
func _try_vault(x: float) -> bool:
	var t := T.v
	var v := absf(velocity.x)
	if x == 0.0 or v < float(t.get("vault_from", 260.0)) or signf(x) != signf(velocity.x):
		return false
	var dir := signf(x)
	var ahead := Vector2(dir * (v * 0.06 + 8.0), 0.0)
	if not test_move(global_transform, ahead):
		return false                                   # nothing in her way
	var up := global_transform.translated(Vector2(0.0, -64.0))
	if test_move(global_transform, Vector2(0.0, -64.0)) or test_move(up, Vector2(dir * maxf(64.0, absf(ahead.x) + 4.0), 0.0)):   # 2026-11-22: as far as she looked ahead (a dash looks 107 px ahead: 64 fell short of the wall, read it as a step, and she vaulted through it)
		return false                                   # no headroom, or it is taller than a step
	# the step's face: just ahead of her box, on the grid
	var edge := position.x + dir * (BOX_W * 0.5)
	var face_x := ceilf(edge / 60.0) * 60.0 if dir > 0.0 else floorf(edge / 60.0) * 60.0
	vault_at = Vector2(face_x, position.y - 60.0)
	vault_from = position
	vault_v = maxf(v, 330.0) * dir
	vault_t = 0.0001
	land_t = 0.0
	facing = int(dir)
	event.emit("vault")
	return true


func _vault_step(dt: float) -> void:
	var total: float = float(T.v.get("vault_time", 0.26))
	vault_t += dt
	var k := clampf(vault_t / total, 0.0, 1.0)
	# 2026-11-19: her rise over the step is the 3D's (art/her/motion.json, tools/motion_from_take.py), not a smoothstep
	position = Vector2(vault_from.x + vault_v * minf(vault_t, total), lerpf(vault_from.y, vault_at.y, _motion("vault", "up", k)))
	velocity = Vector2(vault_v, 0.0)
	view.facing = facing
	if k >= 1.0:
		vault_t = 0.0
		position.y = vault_at.y
		was_on_floor = true
		air_top_y = position.y
		land_t = 0.0
		event.emit("vaulted")


## jam-level copy: her hands meet a vine in the air: she catches it there and her speed becomes the swing's.
func _try_vine() -> void:
	var hands := position + Vector2(facing * VINE_HANDS_X, -VINE_HANDS)
	for n in level.vines.size():
		var v: Dictionary = level.vines[n]
		if n == _vine_last and _vine_cd > 0.0:
			continue                 # Little Flame: not the vine she has just left; the next one she can catch at once
		if absf(hands.x - float(v.x)) < 30.0 and hands.y > float(v.y0) + 70.0 and hands.y < float(v.y0) + float(v.len) + 20.0:
			vine = n
			vine_r = clampf(hands.y - float(v.y0), 80.0, float(v.len))
			vine_a = asin(clampf((hands.x - float(v.x)) / vine_r, -0.5, 0.5))
			vine_w = velocity.x / vine_r * float(T.v.get("vine_catch", 0.9))
			var most := sqrt(2.0 * _vine_room())         # a faster grab would carry her past vine_max
			vine_w = clampf(vine_w, -most, most)
			vine_l = Vector2(vine_r * sin(vine_a), float(T.v.vine_hang) + vine_r * cos(vine_a)).length()
			view.vine_face = facing        # 2026-11-28: the way she is drawn facing for the whole swing
			_vine_place()                  # on it the step she catches it (the swing's first drawing showed for a step where she had been)
			clinging = false
			gliding = false
			glide_armed = false
			rising = false
			event.emit("vine")
			return


## Where her hands are: one place on the vine, which turns vine_hang px above its top. 2026-11-30 (Justin: "she slides up
## and down the vine as she swings, you are adding the up and down of the animation to the up and down of the actual
## vine"): she swung on a circle of vine_r about its top cell, rising more than the place she held. vine_a and vine_w
## still time the swing, and she is as far across as they have her: only her height is the vine's.
func vine_grip() -> Vector2:
	var v: Dictionary = level.vines[vine]
	return Vector2(float(v.x), float(v.y0) - float(T.v.vine_hang)) + Vector2(sin(vine_seen()), cos(vine_seen())) * vine_l


## The angle the vine is at, as drawn.
func vine_seen() -> float:
	return asin(vine_r * sin(vine_a) / vine_l)


## Half the square of the turning speed that would just carry her from here to vine_max. 2026-11-30 (Justin: "Yes, stop
## at 80°": pumped on and on, she went right over the top).
func _vine_room() -> float:
	return gravity() * float(T.v.get("vine_gravity", 0.45)) / vine_r * (cos(vine_a) - cos(deg_to_rad(float(T.v.vine_max))))


## 2026-11-28 (Justin: "weird rocking on the vines"): her hands on the vine. The frame is the swing's angle
## (girl_view.vine_hands), drawn facing the way she caught it both ways of the swing; she turned round at each end, over
## frames that did not follow the vine.
func _vine_place() -> void:
	var hp: Vector2 = view.vine_hands(vine_a, vine_w, vine_seen(), Vector2(VINE_HANDS_X, VINE_HANDS))
	position = vine_grip() + Vector2(-view.vine_face * hp.x, hp.y)


## jam-level copy: a weight on a line, under a lighter gravity so the swing is wide and slow enough to read; the
## stick pumps it a little. Jump lets go: she leaves along the swing, a little faster and with a hop, flip in hand.
func _vine_step(dt: float, x: float, jump_pressed: bool) -> void:
	var t := T.v
	var g: float = gravity() * float(t.get("vine_gravity", 0.45))
	var push: float = x * float(t.get("vine_pump", 1.2))
	if push * vine_w > 0.0 and 0.5 * vine_w * vine_w >= _vine_room():      # she would reach vine_max already
		push = 0.0
	vine_w += (-g / vine_r * sin(vine_a) + push) * dt
	vine_w *= 1.0 - float(t.get("vine_drag", 0.1)) * dt
	vine_a += vine_w * dt
	if absf(vine_w) > 0.05:
		facing = 1 if vine_w > 0.0 else -1
	_vine_place()
	velocity = Vector2(1.0, -tan(vine_seen())) * cos(vine_a) * vine_w * vine_r
	view.facing = facing
	if jump_pressed:
		velocity = Vector2(cos(vine_a), -sin(vine_a)) * vine_w * vine_r * float(t.get("vine_fling", 1.2))
		velocity.y -= float(t.get("vine_hop", 260.0))
		# she lets go lower than on the old swing, which the rooms' vine jumps are built for: her flight is the old one, and
		# vine_rise makes up the height on top of it, slowing at her gravity. (Under the angle she caught it at she is a
		# little higher: nothing to make up.)
		var low: float = vine_grip().y - float(level.vines[vine].y0) - cos(vine_a) * vine_r
		vine_rise = sqrt(2.0 * gravity() * low) if velocity.y < 0.0 and low > 0.0 else 0.0
		_vine_last = vine
		vine = -1
		_vine_cd = 0.45
		flaps = int(t.air_jumps)
		air_dash = true
		rising = velocity.y < 0.0
		buffer = 0.0
		event.emit("vine_off")


static var _motion_cache := {}


## The 3D's own motion for a committed move (art/her/motion.json): how far through its rise ("up") or its travel
## ("fwd") she is at k (0 to 1 of the move), read between the take's steps.
func _motions() -> Dictionary:
	if _motion_cache.is_empty():
		var f := ProjectSettings.globalize_path("res://art/her/motion.json")
		if FileAccess.file_exists(f):
			_motion_cache = JSON.parse_string(FileAccess.get_file_as_string(f))
		if _motion_cache.is_empty():
			_motion_cache = {none = true}
	return _motion_cache


func _motion(move: String, part: String, k: float) -> float:
	var m: Dictionary = _motions().get(move, {})
	if not m.has(part):
		var s := clampf(k, 0.0, 1.0)
		return s * s * (3.0 - 2.0 * s)
	var a: Array = m[part]
	var f := clampf(k, 0.0, 1.0) * float(a.size() - 1)
	var i := mini(int(f), a.size() - 2)
	return lerpf(float(a[i]), float(a[i + 1]), f - float(i))


func _ledge_step(dt: float, x: float, control: bool) -> void:
	var t := T.v
	ledge_t += dt
	velocity = Vector2.ZERO
	if ledge == 1:
		# her weight settles onto her arms, then she hangs until she is told to go up (or down)
		var settle := clampf(ledge_t / 0.10, 0.0, 1.0)
		position = ledge_grab.lerp(ledge_from, settle * settle * (3.0 - 2.0 * settle))
		if control and Input.is_action_pressed("down"):
			ledge = 0
			_ledge_cd = 0.35
		elif (x == ledge_dir or Input.is_action_pressed("up") or Input.is_action_pressed("jump")) and ledge_t >= float(t.get("ledge_hang_time", 0.22)):
			ledge = 2
			ledge_t = 0.0
			position = ledge_from
			event.emit("climb")
	else:
		# up first, then in over the edge
		ledge_t += dt * (0.55 / float(t.get("ledge_climb_time", 0.55)) - 1.0)      # Little Flame: ledge_t runs 0 to 0.55
		var k := clampf(ledge_t / 0.55, 0.0, 1.0)                                  # over the pull-up, whatever it takes
		# 2026-11-19: her feet held under the top by as much as her painted hands lie over them (art/her/motion.json "lip",
		# from her.json ledge_up.hands), then in over the edge as the 3D moves. The lip as a share of the rise, laid over
		# the hang's 150 px, had put her 150/124 too low: her hands 12 px under the top at frame 17
		# 2026-11-22 (Justin, with the ledge drawn on three frames: "her movement from wall hang doesn't match her
		# animation", "she needs to be lowered a few pixels in these frames"): her point by where the PAINTED pull-up has
		# her hands and boots (PULLUP: frame: [her point behind the wall's face, below its top], px). Her palms stay on
		# the top to frame 33, the raised boot is on it from 36, the trailing leg hangs at the face. Was the 3D's path
		# (motion.json fwd, lip), which the painting does not follow: hands 50 px over the top, boots 12 px over it.
		var pf := k * 47.0
		var pa: int = PULLUP_AT[0]
		var pb: int = PULLUP_AT[-1]
		for q: int in PULLUP_AT:
			if q <= pf:
				pa = q
			if q >= pf:
				pb = q
				break
		var pu := 0.0 if pa == pb else (pf - pa) / float(pb - pa)
		var corner_x: float = ledge_from.x + ledge_dir * float(t.get("ledge_hand_x", 35.0))
		position = Vector2(corner_x - ledge_dir * lerpf(PULLUP[pa][0], PULLUP[pb][0], pu), ledge_to.y + lerpf(PULLUP[pa][1], PULLUP[pb][1], pu))
		if k >= 1.0:
			ledge = 0
			position = ledge_to
			was_on_floor = true
			air_top_y = position.y
			land_t = 0.0
			event.emit("climbed")
	view.facing = facing
	view.queue_redraw()


# --- Little Flame: water ---------------------------------------------------------------------------------
# Justin, 2026-11-14 (to the animation chat, which wrote the rule and its numbers): "you fall in the water and
# either move left or right until you climb out". No new button. Numbers: tuning.cfg, [water].

## Her feet have met the water: whatever she was doing ends, and she is slowed at once.
func _swim_start(surface: float) -> void:
	var t := T.v
	in_water = true
	wsquat_t = 0.0
	wsquat_dir = 0
	strike_t = 0.0
	_swim_y = surface + float(t.get("swim_depth", 116.0))
	event.emit("splash" if velocity.y > 120.0 else "swim")
	velocity.y = minf(velocity.y, float(t.get("swim_entry", 380.0)))
	if crouching:
		_set_height(HEIGHT)
	crouching = false
	rslide = false
	sloping = false
	diving = false
	gliding = false
	glide_armed = false
	clinging = false
	rising = false
	walking = false
	dash_t = 0.0
	dash_buf = 0.0
	roll_t = 0.0
	squat_t = 0.0
	land_t = 0.0
	buffer = 0.0
	combo = 0
	fire = ""
	attack_t = 0.0
	attack_buf = 0.0
	collision_mask = SOLID | VEIL
	view.rotation = 0.0
	view.low = false


## Afloat: she sinks a little past her floating depth and comes back to it (a damped spring); left and right move her
## slowly; pushing into a bank whose top her hands can reach, they catch it, and from there it is the ledge's own
## hang and pull-up.
func _swim_step(dt: float, x: float) -> void:
	var t := T.v
	velocity.y += (-float(t.get("swim_spring", 110.0)) * (position.y - _swim_y) - float(t.get("swim_damp", 13.0)) * velocity.y) * dt
	velocity.x = move_toward(velocity.x, x * float(t.get("swim_speed", 180.0)), float(t.get("swim_accel", 1150.0)) * dt)
	if x != 0.0:
		facing = int(x)
	move_and_slide()
	air_dash = true
	flaps = int(t.air_jumps)
	air_top_y = position.y
	was_on_floor = false
	_safe_t = 0.0
	view.facing = facing
	view.queue_redraw()
	wall = _wall_side()
	if x != 0.0 and wall == int(x) and _ledge_cd <= 0.0 and _try_ledge(float(t.get("swim_reach", 100.0))):
		in_water = false
		event.emit("swim_off")
		return
	if x != 0.0 and _ledge_cd <= 0.0 and _try_pad(int(x)):
		in_water = false
		event.emit("swim_off")
		return
	if is_nan(level.water_top(Vector2(position.x, _swim_y - 20.0))):      # the water is gone from round her (it should not happen)
		in_water = false
		event.emit("swim_off")


# --- shared ----------------------------------------------------------------------------------------------

## Bumped a ceiling corner while rising: if a small sideways shift clears it, take the shift and keep rising.
func _corner_slide(vy: float) -> void:
	var reach := int(T.v.corner_slide)
	for i in range(1, reach + 1):
		for dir in [1, -1]:
			var off := Vector2(i * dir, 0)
			if not test_move(global_transform, off) and not test_move(global_transform.translated(off), Vector2(0, -6)):
				position += off
				velocity.y = vy
				return


func _after_move(dt: float, vy_before: float) -> void:
	var on_floor := is_on_floor()
	if on_floor and clinging:      # 2026-11-22: slid down to the ground: she lets go still facing the wall, as painted
		clinging = false           # (she faced away, so the stick held to the wall began a turn where she stood)
		facing = -facing
	view.facing = facing
	# jam-level copy: how the greybox stand-in shows a slide: sat back on a slope, laid back feet first in a running slide
	view.rotation = (-0.5 * slope_dir if sloping else (-1.15 * facing if rslide else 0.0))
	view.low = crouching and not rslide and not sloping      # Little Flame: the crawl is drawn lying down (the picture only)
	view.queue_redraw()
	if was_on_floor and not on_floor and not rising and vine < 0:
		air_from = "edge"               # she ran off the edge (a jump sets its own kind)
	# 2026-11-22 (Justin: "how it interacts with running into walls and such seems sloppy"; "weighty with commits"):
	# a wall met on the ground at a run stops her dead: she braces off it for lock_wall_stop steps (jump breaks it)
	if on_floor and was_on_floor and is_on_wall() and lock_t <= 0.0 and roll_t <= 0.0 and not crouching and combo == 0 			and absf(_vx_step0) >= float(T.v.get("wall_stop_from", 250.0)) and signf(get_wall_normal().x) == -signf(_vx_step0):
		if _lock("wall_stop", 12, "jump", 0):
			velocity.x = 0.0
			event.emit("wall_stop")
	if not on_floor and not clinging:
		air_top_y = minf(air_top_y, position.y)
	else:
		if on_floor and not was_on_floor:
			landed.emit(vy_before, position.y - air_top_y)
			event.emit("land")
			# jam-level copy: a landing costs her speed and holds her a moment, the harder the fall the more
			var hard := clampf(vy_before / float(T.v.get("land_hard_speed", 1300.0)), 0.25, 1.0)
			# Little Flame, 2026-11-19 (Justin: "feels twitchy"; the jam's landings held): a landing either commits to
			# her whole painted landing (the hold, then the spring) or is not one at all. Scaled by how hard she fell,
			# a small drop held her 1 or 2 steps and the spring 0 to 6 of its 11: the picture flashed land, spring,
			# run in a few steps (176 of 176 landings in the recorded demos cut short).
			if hard < float(T.v.get("land_soft_below", 0.5)):
				land_t = 0.0
				spring_t = 0.0
				soft_t = float(T.v.get("land_soft_time", 0.1))
			else:
				# coming down with little sideways speed she plays the whole painted landing (the land set, 11
				# steps); at a run, the running landing (4 steps, the running jump's), then the spring
				land_t = float(T.v.get("land_stick_time", 0.0))
				if absf(velocity.x) < float(T.v.get("land_still_below", 200.0)):
					land_t = maxf(land_t, float(T.v.get("land_still_time", 0.183)))
				# 2026-11-19 (the animation session): after a jump from the ground or a run off an edge the jump's own
				# piece paints the spring (11 steps); after anything else the spring set plays, painted 13 steps long
				var piece_spring := air_from == "ground" or air_from == "edge"
				spring_t = land_t + float(T.v.get("land_spring_time" if piece_spring else "spring_set_time", 0.183))
			land_hold = land_t
			if land_t > 0.0:
				velocity.x *= lerpf(1.0, float(T.v.get("land_keep", 1.0)), hard)
			# jam-level copy: a dive ends in a slam; a hard landing with the stick held becomes a roll that carries her on
			var held := input_x()
			var dived := diving
			if dived:
				diving = false
				event.emit("slam")
				land_t = float(T.v.get("slam_time", 0.16)) if held == 0.0 else float(T.v.get("slam_roll_wait", 0.07))
				velocity.x = 0.0
			# (down held as she lands asks for the roll: without it a hard landing still holds her, as Justin set it)
			if held != 0.0 and Input.is_action_pressed("down") and (dived or vy_before >= float(T.v.get("roll_from", 1250.0))):
				if not dived:
					land_t = 0.0
				spring_t = 0.0
				roll_dir = int(signf(held))
				roll_t = float(T.v.get("roll_time", 0.42)) + land_t
				event.emit("roll")
			# 2026-11-21 (Justin: "she should have more of a landing coming close to the ground, if it is a high
			# jump", "the deeper landing should cause a delay before she can run as she completes the animation"):
			# a fall of heavy_land_fall px or more holds her heavy_land_steps, her speed sliding to nothing, no input
			# 2026-11-21: landing in the held strike: its impact holds her lock_strike_land steps
			var struck_down := striking
			if striking:
				striking = false
				attack_t = 0.0
				land_t = 0.0
				spring_t = 0.0
				soft_t = 0.0
				velocity.x = 0.0
				_lock("strike_land", 8, "", 0)
				event.emit("strike_land")
			if roll_t <= 0.0 and not dived and not struck_down and position.y - air_top_y >= float(T.v.get("heavy_land_fall", 300.0)):
				land_t = 0.0
				spring_t = 0.0
				soft_t = 0.0
				_lock("land_heavy", 30, "", 0)
				event.emit("land_heavy")
			if log_events and not _log.is_empty():
				print("LAND  %s jump at col %.1f: rose %.0f px, air %.2f s, travelled %.0f px, impact %.0f px/s, landed col %.1f" % [
					_log.kind, _log.x0 / 60.0, _log.y0 - _log.top, _log.t, absf(position.x - _log.x0), vy_before, position.x / 60.0])
				_log = {}
		air_top_y = position.y
	was_on_floor = on_floor
	if log_events and not _log.is_empty():
		_log.t += dt
		_log.top = minf(_log.top, position.y)

	# remember solid ground with both edges of her box over it, for sending her back after a fall or spikes
	if on_floor and _ground_under(-BOX_W / 2 + 4) and _ground_under(BOX_W / 2 - 4) and not _touching_spikes():
		_safe_t += dt
		if _safe_t > 0.15:
			safe_pos = position
	else:
		_safe_t = 0.0
	var thorns := _touching_spikes()
	if thorns or position.y > level.bounds.end.y + 400:
		respawn(safe_pos)
		_thorn_hit("thorns" if thorns else "fell")


func _ground_under(dx: float) -> bool:
	var q := PhysicsPointQueryParameters2D.new()
	q.position = global_position + Vector2(dx, 6)
	q.collision_mask = SOLID
	# A breakable, gate or enemy can vanish after she leaves it. Only the level's
	# permanent ground and ledges can support a recovery point.
	for hit in get_world_2d().direct_space_state.intersect_point(q):
		if hit.collider == level.body:
			return true
	return false


## Little Flame: falling, her feet will touch down within the next few steps (the view's touchdown pose).
func touchdown_soon() -> bool:
	return not is_on_floor() and velocity.y > 300.0 and test_move(global_transform, Vector2(0.0, velocity.y * float(T.v.get("touchdown_steps", 3.0)) / 60.0))


func box() -> Rect2:
	var h: float = _shape.size.y if _shape != null else HEIGHT   # 2026-11-22: her box as it is now. It was always her full height, so going down or sliding ducked nothing: a dart over her back still hit
	return Rect2(position.x - BOX_W / 2, position.y - h, BOX_W, h)


func _touching_spikes() -> bool:
	var b := box()
	for s in level.spikes:
		if b.intersects(s):
			return true
	return false


## Little Flame: thorns (brambles on a pit's floor, a thorn bed, hanging thorns). They always land, dash or no:
## she is back on the last safe ground already, and they take thorn_damage of her health. A fall out of the
## bottom of a room costs the same (event "fell").
## (Justin, 2026-11-15: "can we fill them with something that causes damage, like brambles at the bottom?")
func _thorn_hit(what: String = "thorns") -> void:
	if fire != "":
		_fire_end()
	hurt_t = float(T.v.get("hurt_invuln", 0.8))
	unhurt = false
	hurt_by.emit(position.x)
	event.emit(what)
	if combat != null:
		combat.on_hurt(float(T.v.get("thorn_damage", 10.0)), null)


## Little Flame: an enemy's hit. Returns false if it could not land (she is dashing, or was hit a moment ago).
## She stumbles and flickers; what it costs her is the combat sheet's: health, in scripts/combat.gd.
func hurt(from_x: float, dmg: float = 10.0, by = null, projectile := false) -> bool:
	if hurt_t > 0.0 or dash_t > 0.0 or frozen > 0.0 or (combat != null and combat.main.finished):   # finished: she has left the room
		return false
	if combat != null and combat.heavy_n >= 0 and lock_t > 0.0 and lock_name == "flurry":
		return false             # 2026-11-21: the charged attack travels through what it meets, as a dash does
	if dmg > 0.0 and combat != null and combat.has_method("absorb_ice_barrier") and combat.absorb_ice_barrier(from_x):
		return true
	if dmg > 0 and combat != null and is_instance_valid(combat.main.b1_rew) and combat.main.b1_rew.block_with_ribbon():
		return false
	hurt_from_x = from_x         # the side the hit came from (fx.gd's painted hurt faces it)
	hurt_t = float(T.v.get("hurt_invuln", 0.8))
	unhurt = false
	# 2026-11-20 (Justin: "i haven't seen a good 'recoil' and stun from taking damage yet. The player should get
	# knocked back and take damage on hit while temporarily having an interupt to control/movement"): a freeze on
	# contact, then thrown back and up off her feet, no friction and no control until she lands, then a stagger that
	# slides her to a stop. Nothing breaks it, a dash included. (_knock_step)
	var away := signf(position.x - from_x) if position.x != from_x else float(-facing)
	velocity = Vector2(away * float(T.v.get("hurt_knock", 450.0)), -float(T.v.get("hurt_hop", 320.0)))
	hitstop = float(T.v.get("hurt_hitstop", 5.0)) / 60.0
	knocked = true
	knock_air = true
	striking = false
	knock_n = 0
	rspin_n = -1                         # a hit ends a running spin
	facing = -int(away)                  # she faces what hit her
	if crouching:
		_set_height(HEIGHT)
	crouching = false
	rslide = false
	clinging = false
	gliding = false
	glide_armed = false
	diving = false
	dash_t = 0.0
	dash_buf = 0.0
	roll_t = 0.0
	squat_t = 0.0
	land_t = 0.0
	spring_t = 0.0
	wsquat_t = 0.0
	strike_t = 0.0
	lock_t = 0.0
	combo = 0
	fire = ""
	queued_swing = 0
	attack_t = 0.0
	attack_buf = 0.0
	buffer = 0.0
	collision_mask = SOLID | VEIL
	hurt_by.emit(from_x)
	event.emit("hurt")
	if combat != null:
		combat.on_hurt(dmg, by, projectile)
	return true


## Little Flame, 2026-11-20: the recoil after a hit. Thrown back and up (hurt_knock, hurt_hop) under her usual gravity,
## with no friction and no control; on landing, hurt_stagger steps in which her speed back slides to nothing; then she
## is hers again. Numbers in tuning.cfg [fae].
func _knock_step(dt: float) -> void:
	var t := T.v
	if knock_air:
		var g: float = gravity() * float(t.get("hurt_gravity", 0.5))   # a slower arc than a jump's, so the throw reads
		velocity.y = minf(velocity.y + g * dt, t.max_fall_speed)
	else:
		velocity.x = move_toward(velocity.x, 0.0, knock_v0 / maxf(1.0, float(t.get("hurt_stagger", 12.0))))
		velocity.y = minf(velocity.y + gravity() * dt, t.max_fall_speed)
	var vy := velocity.y
	move_and_slide()
	if knock_air and is_on_floor() and vy >= 0.0:
		knock_air = false
		knock_land_n = knock_n
		knock_v0 = absf(velocity.x)
		stagger_n = int(t.get("hurt_stagger", 12.0))
		event.emit("hurt_land")
	elif not knock_air:
		stagger_n -= 1
		if stagger_n <= 0:
			knocked = false
			velocity.x = 0.0
			event.emit("hurt_end")
	was_on_floor = true if not knock_air else is_on_floor()   # her landing here is the stagger, not a landing hold
	air_top_y = position.y
	_after_move(dt, vy)


## Little Flame, 2026-11-21: the committed turn (skid, pivot, push-off; lock_turn steps in all). Nothing breaks it.
func _start_turn(to: int) -> bool:
	if not _lock("turn", 34, "", to):
		return false
	turn_n = 0
	turn_old = signf(velocity.x)
	turn_from_v = absf(velocity.x)
	event.emit("turn")                 # for the 3D take: the turn's first step (its facing flips mid-turn)
	return true


## Little Flame, 2026-11-21 (Justin: "the running spin should just be the attack while at a run", "she should come to a
## stop afterward and start running again after a delay ... she launches into an attack and commits", "i want a
## spinning attack with lunge at the end"): attack at rspin_from px/s or faster. Her speed carried through the spin
## (rspin_spin_steps; it hits both ways at spin_reach from rspin_hit_from to rspin_hit_to), out of it into a lunge
## whose thrust hits forward at thrust_reach (rspin_thrust_from to rspin_thrust_to), her speed sliding to 0 over
## rspin_stop_steps, then rspin_recover_steps of recovery. Nothing breaks it; leaving the ground ends it.
func _start_run_spin() -> void:
	rspin_n = 0
	rspin_v = minf(absf(velocity.x), float(T.v.run_speed))   # 2026-11-22: attack pressed in a dash carried the dash's 1650 px/s through the spin (she flew 900 px)
	rspin_dir = int(signf(velocity.x)) if velocity.x != 0.0 else facing
	facing = rspin_dir
	combo = 0
	fire = ""
	queued_swing = 0
	attack_buf = 0.0
	event.emit("run_spin")


func _run_spin_step(dt: float) -> void:
	var t := T.v
	var n := rspin_n
	rspin_n += 1
	attack_buf = maxf(0.0, attack_buf - dt)
	var spin := int(t.get("rspin_spin_steps", 24))
	var stop := int(t.get("rspin_stop_steps", 12))
	var total := spin + stop + int(t.get("rspin_recover_steps", 10))
	if n < spin:
		velocity.x = rspin_dir * rspin_v
	elif n < spin + stop:
		velocity.x = rspin_dir * rspin_v * (1.0 - float(n - spin + 1) / float(stop))
	else:
		velocity.x = 0.0
	velocity.y = minf(velocity.y + gravity() * dt, t.max_fall_speed)
	facing = rspin_dir
	# the hits: both ways through the spin, then the lunge's thrust straight ahead
	var hf := int(t.get("rspin_hit_from", 4))
	var tf := int(t.get("rspin_thrust_from", 26))
	var spin_hit := n >= hf and n <= int(t.get("rspin_hit_to", 20))
	var thrust_hit := n >= tf and n <= int(t.get("rspin_thrust_to", 30))
	if n == hf or n == tf:
		_attack_hit.clear()
		if n == hf and combat != null:
			combat.attack_seed = combat.B1.seed_roll()   # the spin and its thrust are one attack
		event.emit("run_spin_hit" if n == hf else "run_spin_thrust")
	attack_dir = Vector2(rspin_dir, 0)
	rspin_thrust = thrust_hit
	if spin_hit or thrust_hit:
		combo = 3 if spin_hit else 0
		attack_t = dt
		_attack_hits()
		combo = 0
	attack_t = 0.0
	rspin_thrust = false
	var vy := velocity.y
	move_and_slide()
	if not is_on_floor() or rspin_n >= total:
		rspin_n = -1
		event.emit("run_spin_end")
		event.emit("swingend")         # it is the attack at a run: whatever waits for a swing to end waits for it too
	_after_move(dt, vy)


## Starts a committed ground move: lock_<name> in tuning.cfg is its length in game steps (0 switches it off).
func _lock(name: String, steps: int, breaks: String, stick: int) -> bool:
	var n := float(T.v.get("lock_" + name, steps))
	if n <= 0.0 or float(T.v.get("locks_on", 1.0)) <= 0.0:
		return false
	lock_t = n / 60.0
	lock_name = name
	lock_break = breaks
	lock_x = stick
	return true


func respawn(at: Vector2) -> void:
	position = at
	vine = -1
	ledge = 0
	_safe_t = 0.0
	knocked = false
	striking = false
	rspin_n = -1
	fire = ""
	combo = 0
	lock_t = 0.0
	velocity = Vector2.ZERO
	rising = false
	buffer = 0.0
	dash_t = 0.0
	clinging = false
	gliding = false
	in_water = false
	wsquat_t = 0.0
	wsquat_dir = 0
	strike_t = 0.0
	collision_mask = SOLID | VEIL
	frozen = 0.3
	air_top_y = at.y
	reset_physics_interpolation()
	respawned.emit()
