extends CharacterBody2D
## Biome 1 (2026-11-16): an enemy drawn from the enemy chat's painted frame set (enemies/<kind>/<set>/moves.json),
## played live in the greybox. Read-only use of that folder. One script drives every set by its `roles` (stand,
## move_in, move, tell, attack, hit, defeat) and its `kind`:
##   ground  walks at her on its ledge (px_per_frame), stops at `aim` and attacks; root motion where a move has it
##   air     hangs `hover` px over the ground, flits to where the dart passes through her chest, darts
##   rooted  wakes, then shoots seeds on a beat while she is far, and bites when she is within `near`
## Same face to the rest of the greybox as brute.gd: rect(), dead, take_hit(), take_burn(), knock(), burn_t, died.
## Numbers not in a set (health, damage, sight) are tuning.cfg keys [biome1], read with defaults here.

signal died(at: Vector2)

const ENEMIES := "../enemies"
const SETS := {                  ## kind -> the enemy's folder; the set is the one its accepted/sha1.json names
	hedgehog = "briar_hedgehog", moth = "blossom_moth", spitter = "seed_spitter", shade = "shade_small",
	great = "shade_great", blowball = "blowball", toad = "thorn_toad",
	looper = "looper", looper_under = "looper",
	long = "shade_long", snuff = "shade_snuff", cloak = "shade_cloak",   ## 2026-11-28: the gates' waves; played by their roles alone (the snuffer's dusk and the cloak's shield are not built)
	hornet = "hornet", sunflower = "beam_sunflower", knight = "straw_knight",   ## Summer (lf-summer, 2026-11-29); the last two think in scripts/kinds/
	drift = "shade_drift",       ## greybox chat, 2026-11-22: the drifting shade, a flyer as the moth is (Spring 01's cast)
}
const HP := {hornet = 20.0, sunflower = 30.0, knight = 30.0, looper = 30.0, toad = 40.0, blowball = 1.0, hedgehog = 30.0, moth = 20.0, spitter = 30.0, shade = 10.0, great = 60.0, drift = 10.0, long = 30.0, snuff = 20.0, cloak = 20.0}
const DMG := {hornet = 10.0, sunflower = 15.0, knight = 15.0, looper = 10.0, toad = 15.0, blowball = 15.0, hedgehog = 15.0, moth = 10.0, spitter = 10.0, shade = 10.0, great = 20.0, drift = 10.0, long = 8.0, snuff = 5.0, cloak = 5.0}
## How fast its attack plays, of its painted speed (b1_<kind>_attack_pace). Justin, 2026-11-23: "the moths are too
## hard, they need to move slower during their swoop".
const PACE := {hornet = 0.6, moth = 0.6}
## greybox chat, 2026-11-24 (Justin: armour is "a grey healthpool that prevents being staggered on attack until expended",
## "a second hp pool ... attacks deal an amount of damage"; amounts are the combat chat's): b1_<kind>_armour
const ARMOUR := {hedgehog = 30.0}
const LEAD := {hornet = 1.0, hedgehog = 1.0, moth = 1.0, drift = 1.0, spitter = 0.0, shade = 0.0, great = 0.0}   ## how far ahead it reads her run (b1_<kind>_lead)
const B1 = preload("res://scripts/b1_rewards.gd")   # Sorrow-music
const Touch = preload("res://scripts/kinds/touch.gd")
static var cache := {}           ## set path -> {man, tex: {move: [Texture2D]}, body: Rect2}

var kind := "shade"
var parry_lesson := false
var level
var player
var man := {}
var tex := {}
var body := Rect2()              ## its body, from the pivot, facing right
var roles := {}
var touch := {}                  ## its painted striking part, where its folder has a touch.json (enemies/tools/touch.py)
var touch_far := INF             ## how far ahead that goes, for an attack in place
var hp := 10.0
var hp_max := 10.0
var dead := false
var burn_t := 0.0
var armour := false             ## the armoured one: nothing hurts it until a charged move breaks the plates (brute.gd's rule)
var clink_t := 0.0
var pool := 0.0                 ## armour left: a grey pool over its health. Damage comes off it first and while any is left a hit
var pool_max := 0.0             ## does not stagger it. A charged hit goes through to its health and staggers. (What `armour` above is, he calls guard.)
var facing := -1                 ## which way it faces: 1 right
var dir := -1                    ## the way an attack's root motion goes (fixed when it begins)
var move := ""
var f := 0                       ## frame of the move
var root_prev := Vector2.ZERO
var ft := 0.0                    ## how far into the next frame a paced attack is
var knock_v := 0.0
var home := Vector2.ZERO         ## air: where it hangs from; rooted: its root
var awake := false
var was_striking := false        ## Sorrow-music
var gap_t := 0.0                 ## rooted: seconds before it may warn again
var hit_done := false
var spr: Sprite2D
var seeds: Array = []            ## [{s: Sprite2D, v: Vector2, hit: int, back: cut back at it by her}]
static var log_on := OS.get_cmdline_user_args().has("--log")
var _log_t := 0.0


static func _root() -> String:
	var root := ProjectSettings.globalize_path("res://").path_join(ENEMIES)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--enemies-root="):
			root = a.substr(15)
	return root


## The enemy chat's rule: <enemy>/accepted/sha1.json names the accepted set in "set" (else <enemy>/set); no
## accepted/ folder means not accepted, and it is not shipped ("" here: main.gd keeps the greybox's block).
static func set_dir(k: String) -> String:
	if not SETS.has(k):
		return ""
	var acc := _root().path_join(SETS[k]).path_join("accepted/sha1.json")
	if not FileAccess.file_exists(acc):
		return ""
	var j = JSON.parse_string(FileAccess.get_file_as_string(acc))
	var sub := String(j.get("set", "enemies/%s/set" % SETS[k])) if j is Dictionary else "enemies/%s/set" % SETS[k]
	return _root().path_join("..").path_join(sub) + "/"


static func accepted(k: String) -> bool:
	return set_dir(k) != ""


static func prepare_set(k: String) -> Dictionary:
	var d := set_dir(k)
	if cache.has(d):
		return cache[d]
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(d + "moves.json"))
	var t := {}
	var pending := []
	for mv in m["moves"]:
		t[mv] = []
		for fn in m["moves"][mv]["frames"]:
			pending.append([mv, d + String(fn)])
	pending.reverse()
	var shapes := _root().path_join(SETS[k]).path_join("touch.json")
	cache[d] = {man = m, tex = t, body = Rect2(), pending = pending, files = {},
		touch = JSON.parse_string(FileAccess.get_file_as_string(shapes)) if FileAccess.file_exists(shapes) else {}}
	return cache[d]


static func read_frame(path: String) -> Dictionary:
	var img := Image.load_from_file(path)
	var used := img.get_used_rect()
	var crop := used if used.has_area() else Rect2i(0, 0, 1, 1)
	return {image = img.get_region(crop), used = used, size = img.get_size()}


static func read_frames(paths: Array[String], decoded: Dictionary) -> void:
	for path in paths:
		decoded[path] = read_frame(path)


static func load_next_frame(c: Dictionary, decoded := {}) -> void:
	var job: Array = c.pending.pop_back()
	var path: String = job[1]
	if not c.files.has(path):
		var pixels: Dictionary = decoded[path] if decoded.has(path) else read_frame(path)
		var used: Rect2i = pixels.used
		if c.files.is_empty():
			var pivot: Array = c.man.pivot
			c.body = Rect2(Vector2(used.position) - Vector2(pivot[0], pivot[1]), Vector2(used.size)).grow(-6.0)
		# Keep the authored canvas and pivot, but only upload visible pixels.
		if used.size == Vector2i.ZERO:
			used.size = Vector2i.ONE
		var frame := AtlasTexture.new()
		frame.atlas = ImageTexture.create_from_image(pixels.image)
		frame.region = Rect2(Vector2.ZERO, Vector2(used.size))
		frame.margin = Rect2(Vector2(used.position), Vector2(pixels.size - used.size))
		c.files[path] = frame
	c.tex[job[0]].append(c.files[path])
	if c.pending.is_empty():
		c.files.clear()


static func _load_set(k: String) -> Dictionary:
	var c := prepare_set(k)
	while not c.pending.is_empty():
		load_next_frame(c)
	return c


func _ready() -> void:
	var c := _load_set(kind)
	if kind == "looper_under":       # a looper under a bough: same set, hung from the underside above its cell
		kind = "looper"
		under = true
	man = c.man
	tex = c.tex
	body = c.body
	touch = c.touch
	roles = {stand = "idle", move_in = "", move = "", tell = "tell", attack = "", hit = "hit", defeat = "defeat"}
	for mv in man["moves"]:
		if mv.ends_with("_in") and roles.move_in == "":
			roles.move_in = mv
			roles.move = mv.substr(0, mv.length() - 3)
	roles.merge(man.get("roles", {}), true)
	if roles.attack == "":
		var tl: Dictionary = man["moves"].get("tell", {})
		roles.attack = String(tl.get("then", ""))
	if touch.has(roles.attack) and not man["moves"][roles.attack].has("root"):
		touch_far = 0.0
		for squares in touch[roles.attack]:
			for c2 in squares:
				touch_far = maxf(touch_far, float(c2[0]) + Touch.HALF)
	hp_max = _n("hp", HP.get(kind, 30.0))
	var m = get_parent()
	if m.season(m.level_name) == "summer":   # Justin, 2026-11-29: "i would give all summer enemies double health"
		hp_max *= float(T.v.get("summer_hp_mult", 2.0))
	elif m.season(m.level_name) == "autumn":   # Justin, 2026-12-01: "it seems all the enemies need like 2-3x the hp, they should be taking 2-4 hits to kill"
		hp_max = maxf(hp_max * float(T.v.get("autumn_hp_mult", 2.5)), float(T.v.get("autumn_hp_min", 55.0)))
	hp = hp_max
	pool_max = _n("armour", ARMOUR.get(kind, 0.0))
	pool = pool_max
	if man.has("projectile"):
		level.parries.append(self)
	spr = Sprite2D.new()
	spr.centered = false
	spr.offset = -Vector2(float(man["pivot"][0]), float(man["pivot"][1]))
	add_child(spr)
	var shape := RectangleShape2D.new()
	shape.size = Vector2(40, 40)
	var cs := CollisionShape2D.new()
	cs.shape = shape
	cs.position = Vector2(0, -20)
	add_child(cs)
	collision_layer = 8
	collision_mask = 1 if _kind() == "ground" else 0
	floor_snap_length = 12.0
	home = position
	if _kind() == "air":
		position.y -= float(man.get("hover", 95.0))
		home = position
	_play(roles.stand)
	f = randi() % maxi(1, tex[move].size())
	_draw_frame()


func _kind() -> String:
	var k = man.get("kind", "ground")
	return "ground" if k == null else String(k)


func _n(name: String, dflt: float) -> float:
	return float(T.v.get("b1_%s_%s" % [kind, name], dflt))


func rect() -> Rect2:
	var r := body
	if facing < 0:
		r = Rect2(-r.end.x, r.position.y, r.size.x, r.size.y)
	if kind == "looper" and (under or flying):
		if flying:                   # in the air its middle is its pivot
			return Rect2(position - r.size * 0.5, r.size)
		r = Rect2(r.position.x, -r.end.y, r.size.x, r.size.y)
	var out := Rect2(position + r.position, r.size)
	if kind == "toad" and move == "lash" and f >= int(_mv()["active"][0]):   # its tongue lies out: her blade on it is a hit
		out = out.merge(_tongue())
	return out


func _play(mv: String) -> void:
	if not tex.has(mv):
		mv = roles.stand
	move = mv
	f = 0
	ft = 0.0
	root_prev = Vector2.ZERO
	hit_done = false


func _mv() -> Dictionary:
	return man["moves"][move]


## In an attack up to its last hurting frame, or the frame its seed leaves on. What follows in the clip is its wait.
func _striking() -> bool:
	var m := _mv()
	if m.has("active"):
		return f <= int(m["active"][1])
	if move != String(roles.get("attack", "")):
		return false
	var pj: Dictionary = man.get("projectile", {})
	return pj.is_empty() or f <= int(pj.get("leaves_on", 3))


func _physics_process(dt: float) -> void:
	if burn_t > 0.0:
		burn_t = maxf(0.0, burn_t - dt)
	clink_t = maxf(0.0, clink_t - dt)
	var striking := _striking()      # Sorrow-music
	if was_striking and not striking:
		B1.struck(self)
	was_striking = striking
	_seeds_step()
	if log_on:
		_log_t += dt
		if _log_t >= float(T.v.get("b1_log_every", 5.0)):
			_log_t = 0.0
			print("ENEMY %s at col %.1f row %.1f, %s frame %d, hp %.0f%s" % [kind, position.x / 60.0, position.y / 60.0, move, f, hp, " dead" if dead else ""])
	if kind == "blowball":
		_blowball_step()
		return
	if kind == "toad":
		_toad_step(dt)
		return
	if kind == "looper":
		_looper_step(dt)
		return
	var m := _mv()
	var nfr: int = tex[move].size()
	var dx: float = player.position.x - position.x
	var dy: float = player.position.y - position.y if _kind() != "air" else player.position.y - 90.0 - position.y
	var sight := _n("sight", 700.0 if _kind() == "air" else 600.0)
	if awake:                        # once it has seen her it keeps after her further
		sight *= 1.6
	var sees := not dead and absf(dx) < sight and absf(dy) < (600.0 if awake else _n("sight_up", 260.0)) 			and not _gate_between(player.position.x)
	var want := 0.0
	var step := Vector2.ZERO
	# root motion: the pivot's travel this frame, x the way the move began facing, y up
	var role := _role_of(move)
	var pace := _n("attack_pace", PACE.get(kind, 1.0)) if role == "attack" else 1.0
	if m.has("root"):
		var rt: Array = m["root"]
		var r := Vector2(float(rt[mini(f, rt.size() - 1)][0]), float(rt[mini(f, rt.size() - 1)][1]))
		if pace < 1.0:                   # between painted frames, the root goes on smoothly
			var r1: Array = rt[mini(f + 1, rt.size() - 1)]
			r = r.lerp(Vector2(float(r1[0]), float(r1[1])), ft)
		step = Vector2((r.x - root_prev.x) * dir, -(r.y - root_prev.y))
		root_prev = r
	if sees:
		awake = true
	match _kind():
		"ground":
			want = _ground_think(role, m, dx, dy, sees)
		"air":
			_air_think(role, m, dx, dy, sees)
		"rooted":
			_rooted_think(role, m, dx, dy, sees, dt)
	# what hurts her
	if touch.has(move):
		if not dead and not hit_done and Touch.on(touch[move][f], position, Transform2D(0.0, Vector2(facing, 1), 0.0, Vector2.ZERO), player.box()) and not _gate_between(player.position.x):
			hit_done = player.hurt(position.x, _n("damage", DMG.get(kind, 10.0)), self)
	elif not dead and m.has("active") and not hit_done:
		var a: Array = m["active"]
		if f >= int(a[0]) and f <= int(a[1]):
			var hb := rect()
			if not m.has("root") and role == "attack" and _kind() == "ground":
				var reach := float(man.get("aim", [150.0, 0.0])[0]) + 20.0
				hb = hb.merge(Rect2(position.x if facing > 0 else position.x - reach, position.y - 70.0, reach, 70.0))
			if move == "strike":         # the spitter's low bite along the ground
				var bite := float(man.get("near", 170.0)) + 40.0
				hb = Rect2(position.x if facing > 0 else position.x - bite, position.y - 60.0, bite, 60.0)
			if hb.intersects(player.box()) and not _gate_between(player.position.x):
				hit_done = player.hurt(position.x, _n("damage", DMG.get(kind, 10.0)), self)
	# advance the frame
	ft += pace
	if ft < 1.0:
		_move_and_draw(want, step, dt)
		return
	ft -= 1.0
	f += 1
	if f >= nfr:
		if bool(m.get("loop", false)):
			f = 0
			root_prev = Vector2.ZERO
		elif dead:
			level.enemies.erase(self)   # gone: nothing may hold it after it is freed
			queue_free()
			return
		else:
			var nxt = m.get("then", null)
			if move == roles.tell or role == "tell":
				dir = facing
			if m.has("turn_at"):
				facing = -dir
			_play(String(nxt) if nxt != null else roles.stand)
	if m.has("turn_at") and f == int(m["turn_at"]):
		facing = -dir
	_move_and_draw(want, step, dt)


func _move_and_draw(want: float, step: Vector2, dt: float) -> void:
	var move_scale := float(get_meta("winter_move_scale", 1.0))
	if _kind() == "ground":
		if want != 0.0 and is_on_floor() and not _ground_ahead(signf(want)):
			want = 0.0
		if step.x != 0.0 and is_on_floor() and not _ground_ahead(signf(step.x)):
			step.x = 0.0
		knock_v = move_toward(knock_v, 0.0, 1800.0 * dt)
		velocity.x = (want + step.x * 60.0) * move_scale + knock_v
		velocity.y = minf(velocity.y + 2600.0 * dt, 1600.0)
		move_and_slide()
	else:
		position += step * move_scale
	_draw_frame()


func _role_of(mv: String) -> String:
	for k in roles:
		if roles[k] == mv:
			return k
	if mv.begins_with(String(roles.move)) and roles.move != "":
		return "move_out" if mv.contains("_out") else "move"
	return mv


## Where she will be, from it, when a wind-up that starts now ends: x by her speed (b1 lead, 0 = where she is now).
func _lead_dx(dx: float) -> float:
	var tell_s := float(tex[roles.tell].size()) / 60.0 if tex.has(roles.tell) else 0.4
	var am: Dictionary = man["moves"].get(roles.attack, {})
	if am.has("active"):             # and on into the attack, to the middle of its hurting frames
		tell_s += (float(am["active"][0]) + float(am["active"][1])) * 0.5 / 60.0 / _n("attack_pace", PACE.get(kind, 1.0))
	return dx + float(player.velocity.x) * tell_s * _n("lead", LEAD.get(kind, 0.0))


## How far ahead its attack reaches: the attack's own travel over its hurting frames, or `aim` for one in place.
func _reach() -> float:
	var am: Dictionary = man["moves"].get(roles.attack, {})
	if am.has("root") and am.has("active"):
		var rt: Array = am["root"]
		var a: Array = am["active"]
		return float(rt[mini(int(a[1]), rt.size() - 1)][0]) + body.size.x * 0.5
	return minf(float(man.get("aim", [150.0, 0.0])[0]) + 20.0, touch_far)


## Where its attack starts to hurt, ahead of it: the attack's travel at its first hurting frame.
func _reach_from() -> float:
	var am: Dictionary = man["moves"].get(roles.attack, {})
	if am.has("root") and am.has("active"):
		var rt: Array = am["root"]
		return float(rt[mini(int(am["active"][0]), rt.size() - 1)][0])
	return 0.0


func _ground_think(role: String, m: Dictionary, dx: float, dy: float, sees: bool) -> float:
	var aim := minf(float(man.get("aim", [150.0, 0.0])[0]), touch_far - 20.0)
	var ldx := _lead_dx(dx)
	var strike := sees and is_on_floor() and absf(dy) < 110.0 and absf(ldx) <= _reach() and absf(ldx) >= 20.0
	match role:
		"stand", "move", "move_in":
			if strike:                   # she will be inside its attack when the wind-up ends: wind up now, at that spot
				facing = 1 if ldx > 0.0 else -1
				dir = facing
				if B1.may_warn(self):
					_play(roles.tell)
				elif role != "stand":
					_play(roles.stand)
				return 0.0
	match role:
		"stand":
			if sees and is_on_floor():
				facing = 1 if dx > 0.0 else -1
				dir = facing
				if absf(dx) <= aim + 30.0 and absf(dy) < 110.0:
					if B1.may_warn(self):
						_play(roles.tell)
				elif roles.move_in != "" and _ground_ahead(facing):
					_play(roles.move_in)
		"move":
			var close := absf(dx) <= aim + 10.0 and absf(dy) < 110.0
			var stops: Dictionary = m.get("stops", {})
			var edge := is_on_floor() and (not _ground_ahead(facing) or is_on_wall())   # its ledge ends: it stops there, not walk on the spot
			if (close or not sees or signf(dx) != facing or edge) and stops.has(str(f)):
				var out := String(stops[str(f)])
				_play(out)
				if close:
					dir = facing
				return 0.0
			return facing * float(m.get("px_per_frame", 4.0)) * 60.0
		"move_out":
			if f == tex[move].size() - 1 and sees and absf(dx) <= aim + 40.0 and m.get("or_then", []).has("tell") and B1.may_warn(self):
				dir = facing
				_play(roles.tell)
		"tell":
			dir = facing
	return 0.0


func _air_think(role: String, m: Dictionary, dx: float, dy: float, sees: bool) -> void:
	var aim := Vector2(float(man.get("aim", [150.0, -24.0])[0]), float(man.get("aim", [150.0, -24.0])[1]))
	var chest: Vector2 = player.position + Vector2(0, -90)
	var ldx := _lead_dx(dx)
	if sees and role in ["stand", "move", "move_in"] and absf(ldx) <= _reach() and absf(ldx) >= _reach_from() 			and absf(dy) < 140.0:
		facing = 1 if ldx > 0.0 else -1  # her chest will be on the dart's line when the wind-up ends
		dir = facing
		if B1.may_warn(self):
			_play(roles.tell)
		return
	match role:
		"stand":
			if sees and f % int(m.get("leave_on", 12)) == 0:
				facing = 1 if dx > 0.0 else -1
				if roles.move_in != "":
					_play(roles.move_in)
				elif B1.may_warn(self):
					_play(roles.tell)
			elif not sees:
				position = position.move_toward(home, 1.5 * float(get_meta("winter_move_scale", 1.0)))
		"move", "move_in":
			facing = 1 if dx > 0.0 else -1
			var target := chest - Vector2(aim.x * facing, -aim.y)
			var sp := float(m.get("px_per_frame", 5.0))
			position = position.move_toward(target, sp * float(get_meta("winter_move_scale", 1.0)))
			var stops: Dictionary = m.get("stops", {})
			if role == "move" and (position.distance_to(target) < 24.0 or not sees) and stops.has(str(f)):
				dir = facing
				_play(String(stops[str(f)]))
		"move_out":
			if f == tex[move].size() - 1 and sees and m.get("or_then", []).has("tell") and B1.may_warn(self):
				dir = facing
				_play(roles.tell)
		"tell":
			dir = facing


func _rooted_think(role: String, m: Dictionary, dx: float, dy: float, sees: bool, dt: float) -> void:
	gap_t = maxf(0.0, gap_t - dt)
	var near := float(man.get("near", 170.0))
	if role == "stand":
		if absf(dx) < float(man.get("wakes_at", 1100.0)) and absf(dy) < 500.0:
			facing = 1 if dx > 0.0 else -1
			_play(roles.get("wake", "notice"))
		return
	if role == "ready" or move == "aim":
		facing = 1 if dx > 0.0 else -1
		dir = facing
		var busy: Array = m.get("busy", [])
		var is_busy := busy.size() == 2 and f >= int(busy[0]) and f <= int(busy[1])
		if gap_t <= 0.0 and not is_busy:
			var warn := ""
			if not parry_lesson and absf(dx) <= near and absf(dy) < 110.0:
				warn = roles.get("tell2", "coil")
			elif absf(dx) < float(man.get("wakes_at", 1100.0)) * 1.2:
				warn = roles.tell
			if warn == "" or B1.may_warn(self):
				if warn != "":
					_play(warn)
				gap_t = _n("gap", 0.5)
	var pj: Dictionary = man.get("projectile", {})
	if move == roles.attack and not pj.is_empty() and f == int(pj.get("leaves_on", 3)):
		_seed(pj)


## The spitter lets a seed go, aimed at her chest.
func _seed(pj: Dictionary) -> void:
	var from := position + Vector2(float(pj["from"][0]) * facing, -float(pj["from"][1]))
	var to: Vector2 = player.position + Vector2(0, -80)
	var v := (to - from).normalized() * float(pj.get("px_per_frame", 16.0)) * _n("seed_speed", 1.0)
	var s := Sprite2D.new()
	s.centered = false
	var mv: Dictionary = man["moves"][pj["move"]]
	s.offset = -Vector2(float(mv["pivot"][0]), float(mv["pivot"][1]))
	s.position = from
	s.rotation = v.angle()
	get_parent().add_child(s)
	seeds.append({s = s, v = v, hit = -1, f = 0, back = false})


func _seeds_step() -> void:
	var pj: Dictionary = man.get("projectile", {})
	for sd in seeds.duplicate():
		var s: Sprite2D = sd.s
		sd.f += 1
		if sd.hit >= 0:
			var hl: Array = tex[pj["hit"]]
			if sd.hit >= hl.size():
				s.queue_free()
				seeds.erase(sd)
				continue
			s.texture = hl[sd.hit]
			sd.hit += 1
			continue
		s.position += sd.v
		var fl: Array = tex[pj["move"]]
		s.texture = fl[sd.f % fl.size()]
		var c := Vector2i(int(floor(s.position.x / 60.0)), int(floor(s.position.y / 60.0)))
		var hit_her: bool = not sd.back and Rect2(s.position - Vector2(10, 10), Vector2(20, 20)).intersects(player.box())
		if hit_her and not parry_lesson:
			player.hurt(s.position.x - sd.v.x, _n("damage", DMG.get(kind, 10.0)), self, true)
		var hit_it: bool = sd.back and not dead and rect().has_point(s.position)
		if hit_it:
			if parry_lesson:
				hp = 0.0
				_die(rect().get_center())
			else:
				take_hit(_n("parry_damage", hp_max))
		if hit_her or hit_it or level.is_solid(c.x, c.y) or _gate_at(s.position) or sd.f > 180:
			sd.hit = 0


## A shut hold gate (briars to the top of the room) stands between it and that x: it neither sees nor reaches her.
func _gate_between(x: float) -> bool:
	for h in level.holds:
		if h.open:
			continue
		var gx: float = h.rect.get_center().x
		if (gx > position.x) != (gx > x):
			return true
	return false


func _gate_at(p: Vector2) -> bool:
	for h in level.holds:
		if not h.open and h.rect.has_point(p):
			return true
	return false


func _ground_ahead(d: float) -> bool:
	var cell: float = level.CELL
	var hw := body.size.x * 0.5
	var ch: String = level.at(int(floor((position.x + d * (hw + 6.0)) / cell)), int(floor((position.y + 8.0) / cell)))
	return ch == "#" or ch == "-"


func _draw_frame() -> void:
	var arr: Array = tex[move]
	spr.texture = arr[mini(f, arr.size() - 1)]
	spr.scale.x = 1.0 if facing > 0 else -1.0
	if kind == "looper":
		_looper_pose()
	spr.modulate = Color(1.0, 0.75, 0.55) if burn_t > 0.0 else Color(1, 1, 1)
	if pool > 0.0 and clink_t > 0.0:
		spr.modulate = Color(1.5, 1.5, 1.55)
	if armour or parry_lesson:       # plated: pale and cold; white for a moment when a hit rings off
		spr.modulate = Color(1.6, 1.6, 1.7) if clink_t > 0.0 else Color(0.78, 0.82, 0.95)


## Its armour, a filled grey bar over its head while any is left.
func _draw() -> void:
	if pool <= 0.0 or dead:
		return
	var r := rect()
	var o := Vector2(r.get_center().x - 30.0, r.position.y - 16.0) - position
	draw_rect(Rect2(o - Vector2(2, 2), Vector2(64, 12)), Color(0.1, 0.1, 0.13, 0.9))
	draw_rect(Rect2(o, Vector2(60.0 * pool / pool_max, 8)), Color(0.8, 0.82, 0.86))


func knock(d: int, dist: float) -> void:
	if _kind() == "ground":
		knock_v = d * sqrt(2.0 * 1800.0 * dist)


func _die(at: Vector2) -> void:
	dead = true
	queue_redraw()                   # its armour bar goes with it
	died.emit(at)
	var mv := String(roles.defeat)
	var sw: Dictionary = man.get("struck_while", {}).get(move, {})
	if not sw.is_empty() and f >= int(sw.get("from", 0)) and f <= int(sw.get("until", 999)) and sw.has("defeat"):
		mv = String(sw["defeat"])
	dir = facing
	_play(mv)
	collision_layer = 0


func take_hit(dmg: float = 10.0, heavy: bool = false) -> Vector2:
	var at := rect().get_center()
	if dead:
		return at
	if parry_lesson:
		clink_t = 0.15
		return at
	if kind == "blowball":           # any cut sends it off and it bursts: struck, or batted back if it was darting
		_ball_struck(heavy)
		return at
	if armour:
		if not heavy:
			clink_t = 0.15
			return at
		armour = false
	if pool > 0.0 and not heavy:      # armour: the hit comes off the grey pool and it goes on with what it was doing
		var over := dmg - pool         # the combat chat, 2026-11-24: what is past the pool's last points carries on into health
		pool = maxf(pool - dmg, 0.0)
		clink_t = 0.1
		queue_redraw()
		if pool <= 0.0:
			if player.combat != null:
				player.combat.fx.puff(Vector2(at.x, rect().position.y), 10, Vector2(0, -1), 260.0, 8.0, Color(0.72, 0.74, 0.78))
			hp -= maxf(over, 0.0)
			if hp <= 0.0:
				_die(at)
		return at                    # and the hit that empties it still does not stagger
	hp -= dmg
	if hp <= 0.0:
		_die(at)
		return at
	var mv := String(roles.hit)
	var sw: Dictionary = man.get("struck_while", {}).get(move, {})
	if not sw.is_empty() and f >= int(sw.get("from", 0)) and f <= int(sw.get("until", 999)) and sw.has("hit"):
		mv = String(sw["hit"])
	facing = 1 if player.position.x > position.x else -1
	dir = facing
	_play(mv)
	if _kind() == "rooted":
		gap_t = _n("gap", 0.5)
	return at


func take_burn(dmg: float) -> void:
	if kind == "blowball" and not dead:   # her flame bursts it where it is
		_ball_burst()
		return
	if dead or armour or parry_lesson:
		return
	if pool > 0.0:
		var over := dmg - pool
		pool = maxf(pool - dmg, 0.0)
		queue_redraw()
		dmg = maxf(over, 0.0)
	hp -= dmg
	if hp <= 0.0:
		_die(rect().get_center())


# ---------------------------------------------------------------- the blowball (its moves.json "bomb" block)
## It drifts at her; close, it swells (tell), and darts level at where she is; it bursts when it has gone dart_reach,
## or touches her, a wall or another enemy. The burst hurts her AND any enemy within burst_radius. A cut sends it off
## (struck, or batted back the way it came if it was darting) and then it bursts: an enemy that is also a weapon.
var ball_went := 0.0
var ball_hurt := false
var ball_v := Vector2.ZERO         ## its dart's line (Justin, 2026-11-23: "the puffs should fly right at the player but
                                   ## be parriable"): at her chest, up or down too; a cut sends it back along a line

func _bomb(k: String, d: float) -> float:
	return float(man.get("bomb", {}).get(k, d))


func _ball_burst() -> void:
	if move == "burst":
		return
	if not dead:
		dead = true
		died.emit(position)
		collision_layer = 0
	_play("burst")
	ball_hurt = false


func _ball_struck(heavy: bool) -> void:
	if move == "burst" or move == "struck" or move == "batted":
		return
	var darting := move == "dart" or move == "dart_in"
	if darting:                          # parried: at the nearest other enemy ahead within the dart's reach, else back
		var to := position - ball_v * 30.0
		var best := _bomb("dart_reach", 450.0) * 1.5
		for e in level.enemies:
			if e != self and is_instance_valid(e) and not e.dead and (e.rect().get_center() - position).dot(-ball_v) > 0.0 					and position.distance_to(e.rect().get_center()) < best:
				best = position.distance_to(e.rect().get_center())
				to = e.rect().get_center()
		ball_v = (to - position).normalized()
		ball_went = 0.0
		facing = 1 if ball_v.x >= 0.0 else -1
		dir = facing
		_play("batted")
	else:
		facing = 1 if player.position.x > position.x else -1   # faced at her: its root goes a block back from her
		dir = facing
		_play("struck")
	root_scale = 2.0 if heavy and not darting else 1.0


var root_scale := 1.0

func _blowball_step() -> void:
	var m := _mv()
	var dx: float = player.position.x - position.x
	var chest: Vector2 = player.position + Vector2(0, -90)
	var near := position.distance_to(chest)
	if m.has("root") and move != "batted":
		var rt: Array = m["root"]
		var r := Vector2(float(rt[mini(f, rt.size() - 1)][0]), float(rt[mini(f, rt.size() - 1)][1]))
		position += Vector2((r.x - root_prev.x) * dir * root_scale, -(r.y - root_prev.y))
		root_prev = r
	match move:
		"idle", "drift":
			if near < _bomb("sees_within", 900.0) and not _gate_between(player.position.x):
				facing = 1 if dx > 0.0 else -1
				if near < _bomb("swells_within", 380.0):
					_play("tell")
				else:
					if move == "idle":
						_play("drift")
					position = position.move_toward(chest, float(m.get("px_per_frame", 4.0)))
		"dart_in":
			if f == 0:
				facing = 1 if dx > 0.0 else -1
				dir = facing
				ball_went = 0.0
			ball_v = (chest - position).normalized()
		"dart", "batted":
			var step := float(m.get("px_per_frame", _bomb("dart_px_per_frame", 15.0))) * (1.3 if move == "batted" else 1.0)
			position += ball_v * step
			ball_went += step
			var c := Vector2i(int(floor((position.x + facing * 30.0) / 60.0)), int(floor(position.y / 60.0)))
			var hits_enemy := false
			for e in level.enemies:
				if e != self and is_instance_valid(e) and not e.dead and e.rect().has_point(position):
					hits_enemy = true
			var reach := _bomb("dart_reach", 450.0) * (1.5 if move == "batted" else 1.0)
			if ball_went >= reach or (move == "dart" and rect().intersects(player.box())) or level.is_solid(c.x, c.y) 					or _gate_at(position) or hits_enemy:
				_ball_burst()
		"burst":
			var a: Array = m.get("active", [1, 9])
			if f >= int(a[0]) and f <= int(a[1]) and not ball_hurt:
				ball_hurt = true
				var rad := _bomb("burst_radius", 110.0)
				var her: Rect2 = player.box()
				var nearest := Vector2(clampf(position.x, her.position.x, her.end.x), clampf(position.y, her.position.y, her.end.y))
				if nearest.distance_to(position) <= rad:
					player.hurt(position.x, _n("damage", DMG.blowball), self, true)
				for e in level.enemies.duplicate():
					if e == self or not is_instance_valid(e) or e.dead:
						continue
					var er: Rect2 = e.rect()
					var en := Vector2(clampf(position.x, er.position.x, er.end.x), clampf(position.y, er.position.y, er.end.y))
					if en.distance_to(position) <= rad:
						e.take_hit(_n("burst_enemy", 30.0), false)
						if e.dead:               # as level.hit does: a block frees itself at once
							level.enemies.erase(e)
	f += 1
	if f >= tex[move].size():
		if bool(m.get("loop", false)):
			f = 0
			root_prev = Vector2.ZERO
		elif move == "burst":
			level.enemies.erase(self)   # gone: nothing may hold it after it is freed
			queue_free()
			return
		elif move == "batted":           # it flies its line until it meets something or has gone its reach
			f = tex[move].size() - 1
		else:
			var nxt = m.get("then", null)
			if String(nxt) == "burst":
				_ball_burst()
			else:
				_play(String(nxt) if nxt != null else "idle")
	_draw_frame()


# ---------------------------------------------------------------- the thorn toad (its moves.json "leaps" block)
## Sitting, it faces her. Close in front: gape > lash, its tongue out along the ground at her chest. Else: tell >
## leap, aimed at where she will be when it lands (her run read ahead leap_frames), on whatever she would stand on,
## no further than leap_across and no higher than leap_up. The game carries it on an arc; it cannot turn in the air
## and its body hurts her. Landing hurts her if she stands on that surface within `ring`. A landed leap must cool down before another tell.
var leap_cooldown := 0.0
var leap_from := Vector2.ZERO
var leap_to := Vector2.ZERO

func _lp(k: String, d: float) -> float:
	return float(man.get("leaps", {}).get(k, d))


func _tongue() -> Rect2:
	var at: Array = man.get("leaps", {}).get("tongue_at", [22.0, 58.0])
	var reach := _lp("tongue_reach", 200.0)
	var x0 := position.x + float(at[0]) * facing
	var y := position.y - float(at[1])
	return Rect2(x0 if facing > 0 else x0 - reach, y - 22.0, reach, 44.0)


## The top of the first thing to stand on at x, from y down (8 blocks at most); INF if none.
func _surface(x: float, y: float) -> float:
	var cell: float = level.CELL
	var cx := int(floor(x / cell))
	var r0 := int(floor(y / cell))
	for r in range(r0, r0 + 9):
		var ch: String = level.at(cx, r)
		var up: String = level.at(cx, r - 1)
		if (ch == "#" or ch == "-") and up != "#":
			return r * cell
	return INF


## Its mark: where she will be leap_frames from now, on what she would be standing on, within its reach.
func _toad_mark() -> Vector2:
	var lf := _lp("leap_frames", 24.0)
	var x: float = player.position.x + float(player.velocity.x) * lf / 60.0 * _n("lead", 1.0)
	var across := _lp("leap_across", 720.0)
	x = clampf(x, position.x - across, position.x + across)
	var top := maxf(float(player.position.y), position.y - _lp("leap_up", 180.0))
	var d := signf(x - position.x)
	for i in 30:                     # back off toward itself until there is ground, clear of gates
		var y := _surface(x, top - 1.0)
		if y != INF and not _gate_between(x) and absf(x - position.x) > 1.0:
			return Vector2(x, y)
		x -= d * 30.0
		if d == 0.0 or signf(x - position.x) != d:
			break
	return position


func _toad_step(dt: float) -> void:
	leap_cooldown = maxf(0.0, leap_cooldown - dt)
	var m := _mv()
	var dx: float = player.position.x - position.x
	var dy: float = player.position.y - position.y
	var sight := _lp("sees_within", 900.0) * (1.3 if awake else 1.0)
	var sees := not dead and absf(dx) < sight and absf(dy) < (600.0 if awake else _n("sight_up", 300.0)) 		and not _gate_between(player.position.x)
	if sees:
		awake = true
	var step := Vector2.ZERO
	if m.has("root"):
		var rt: Array = m["root"]
		var r := Vector2(float(rt[mini(f, rt.size() - 1)][0]), float(rt[mini(f, rt.size() - 1)][1]))
		step = Vector2((r.x - root_prev.x) * dir, -(r.y - root_prev.y))
		root_prev = r
	var a: Array = m.get("active", [-1, -1])
	var hurting := not dead and not hit_done and f >= int(a[0]) and f <= int(a[1])
	match move:
		"idle":
			if sees and is_on_floor():
				facing = 1 if dx > 0.0 else -1
				dir = facing
				if absf(dx) <= _lp("tongue_within", 240.0) and absf(dy) < 110.0:
					if B1.may_warn(self):
						_play("gape")
				elif leap_cooldown <= 0.0 and B1.may_warn(self):
					_play("tell")
		"tell":
			if f == tex["tell"].size() - 1:
				leap_from = position
				leap_to = _toad_mark()
				if absf(leap_to.x - position.x) > 1.0:
					facing = 1 if leap_to.x > position.x else -1
				dir = facing
		"leap":
			var n := float(tex["leap"].size())
			var t := float(f + 1) / n
			var top := minf(leap_from.y, leap_to.y) - _lp("arc_over", 190.0)
			var p := leap_from.lerp(leap_to, t)
			# a parabola through both ends whose top is `top`
			var h := (leap_from.y + leap_to.y) * 0.5 - top
			p.y -= 4.0 * h * t * (1.0 - t)
			position = p
			if hurting and rect().intersects(player.box()):
				hit_done = player.hurt(position.x, _n("damage", DMG.toad), self)
		"land":
			if hurting:
				var on_it: bool = absf(float(player.position.y) - position.y) < 20.0 and absf(dx) <= _lp("ring", 120.0)
				if on_it or rect().intersects(player.box()):
					hit_done = player.hurt(position.x, _n("damage", DMG.toad), self)
		"lash":
			if hurting and _tongue().intersects(player.box()) and not _gate_between(player.position.x):
				hit_done = player.hurt(position.x, _n("damage", DMG.toad), self)
	f += 1
	if f >= tex[move].size():
		if bool(m.get("loop", false)):
			f = 0
			root_prev = Vector2.ZERO
		elif dead:
			level.enemies.erase(self)
			queue_free()
			return
		else:
			if move == "leap":
				leap_cooldown = _n("leap_delay", 1.5)
				position = leap_to
				velocity = Vector2.ZERO
			var nxt = m.get("then", null)
			_play(String(nxt) if nxt != null else "idle")
	if move != "leap":
		if step.x != 0.0 and is_on_floor() and not _ground_ahead(signf(step.x)):
			step.x = 0.0
		knock_v = move_toward(knock_v, 0.0, 1800.0 * dt)
		velocity.x = step.x * 60.0 + knock_v
		velocity.y = minf(velocity.y + 2600.0 * dt, 1600.0)
		move_and_slide()
	_draw_frame()


# ---------------------------------------------------------------- the looper (its moves.json "shoots" block)
## On a floor or under a bough (walls are not staged by the enemy chat). Every frame is drawn as on a floor: under a
## bough the frame is flipped onto the underside. It crawls at her; within shoots_within with a clear line it tells,
## then shoots itself straight at where her chest will be (spring > shot), 25 px a frame, the frame turned to the
## line and drawn about its air_pivot. Along a floor it goes through her place and 40 px on; from a bough it aims at
## the ground where she will be and stops when its pincers (176 px ahead of its middle) meet it. Then stuck (its
## opening), then idle on that floor. Hit under a bough or in the air, it falls to the ground first.
## Not built: crawling back up to a bough (the enemy chat did not stage climbing).
var under := false
var flying := false
var falling := false
var shot_v := Vector2.ZERO
var shot_left := 0.0
var shot_mark := Vector2.ZERO
const PINCERS := 176.0

func _sh(k: String, d: float) -> float:
	return float(man.get("shoots", {}).get(k, d))


func _surf_ahead(d: float) -> bool:
	var cell: float = level.CELL
	var x := position.x + d * (body.size.x * 0.5 + 6.0)
	var y := position.y - 8.0 if under else position.y + 8.0
	var ch: String = level.at(int(floor(x / cell)), int(floor(y / cell)))
	var wall: String = level.at(int(floor(x / cell)), int(floor((y + (16.0 if under else -16.0)) / cell)))   # a step up is rock, not floor (Justin, 2026-11-24: it crawled into one)
	return (ch == "#" or ch == "-") and wall != "#"


func _clear_line(a: Vector2, b: Vector2) -> bool:
	var n := int(a.distance_to(b) / 20.0)
	for i in range(1, n):
		var p := a.lerp(b, float(i) / n)
		if level.is_solid(int(floor(p.x / level.CELL)), int(floor(p.y / level.CELL))) or _gate_at(p):
			return false
	return true


func _looper_mid() -> Vector2:
	return position + Vector2(0, _sh("air_pivot_up", 31.0) * (1.0 if under else -1.0))


## Hung under a bough: lift it from its cell to the underside above.
func _looper_hang() -> void:
	var cell: float = level.CELL
	var cx := int(floor(position.x / cell))
	for r in range(int(floor((position.y - 1.0) / cell)), -1, -1):
		var ch: String = level.at(cx, r)
		if ch == "#" or ch == "-":
			position.y = (r + 1) * cell
			return


func _looper_take_mark() -> void:
	var start := _looper_mid()
	var sp := _sh("shot_px_per_frame", 25.0)
	var chest: Vector2 = player.position + Vector2(0, -90)
	var t := 0.0
	for i in 3:                      # where her chest will be when it gets there
		chest = player.position + Vector2(0, -90) + Vector2(float(player.velocity.x), 0.0) * t * _n("lead", 1.0)
		t = start.distance_to(chest) / sp / 60.0
	if under:                        # from a bough: the ground where she will be
		var gy := _surface(chest.x, chest.y + 60.0)
		shot_mark = Vector2(chest.x, gy if gy != INF else float(player.position.y))
		var v := shot_mark - start
		shot_left = maxf(0.0, v.length() - PINCERS)
		shot_v = v.normalized() * sp
	else:                            # along a floor: through her place and 40 px on
		var v := chest - start
		shot_left = minf(v.length() + 40.0, _sh("shot_reach", 560.0))
		shot_v = v.normalized() * sp
	if absf(shot_v.x) > 0.01:
		facing = 1 if shot_v.x > 0.0 else -1
	dir = facing
	position = start                 # its pivot is now its middle, in the air
	under = false
	flying = true


func _looper_land() -> void:
	flying = false
	var gy := _surface(position.x, position.y - 30.0)
	if gy == INF or gy - position.y > 90.0:
		falling = true
		return
	position.y = gy


func _looper_step(dt: float) -> void:
	if under and position == home:
		_looper_hang()
		home = Vector2(-1, -1)
	var m := _mv()
	var dx: float = player.position.x - position.x
	var dy: float = player.position.y - position.y
	var sight := _sh("sees_within", 900.0) * (1.3 if awake else 1.0)
	var sees := not dead and absf(dx) < sight and absf(dy) < (600.0 if awake else _n("sight_up", 400.0)) \
		and not _gate_between(player.position.x)
	if sees:
		awake = true
	if (move == "hit" or move == "defeat") and (under or flying) and not falling:
		under = false                # knocked off its bough, or out of the air: it falls to the ground first
		flying = false
		falling = true
		velocity = Vector2.ZERO
	if falling:
		velocity.y = minf(velocity.y + 2600.0 * dt, 1600.0)
		var ny := position.y + velocity.y * dt
		var gy := _surface(position.x, position.y)
		if gy != INF and ny >= gy:
			position.y = gy
			falling = false
			velocity = Vector2.ZERO
		else:
			position.y = ny
	elif m.has("root") and not flying:
		var rt: Array = m["root"]
		var r := Vector2(float(rt[mini(f, rt.size() - 1)][0]), float(rt[mini(f, rt.size() - 1)][1]))
		var stx := (r.x - root_prev.x) * dir
		root_prev = r
		if stx != 0.0 and _surf_ahead(signf(stx)):
			position.x += stx
	var mid := _looper_mid()
	var her_chest: Vector2 = player.position + Vector2(0, -90)
	var in_range := sees and mid.distance_to(her_chest) <= _sh("shoots_within", 560.0) and _clear_line(mid, her_chest)
	var a: Array = m.get("active", [-1, -1])
	var hurting := not dead and not hit_done and f >= int(a[0]) and f <= int(a[1])
	match move:
		"idle":
			if sees and not falling:
				facing = 1 if dx > 0.0 else -1
				dir = facing
				if in_range:
					if B1.may_warn(self):
						_play("tell")
						f = -1
				elif _surf_ahead(facing) and absf(dx) > 30.0:
					_play("crawl")
					f = -1
		"crawl":
			if _surf_ahead(facing):
				position.x += float(m.get("px_per_frame", 6.0)) * facing
			if f == tex["crawl"].size() - 1 and (in_range or not sees or signf(dx) != facing or not _surf_ahead(facing)):
				_play("idle")
				f = -1
		"tell":
			facing = 1 if dx > 0.0 else -1
			if f == tex["tell"].size() - 1:
				_looper_take_mark()
		"spring", "shot":
			var stp := shot_v
			if shot_left < stp.length():
				stp = shot_v.normalized() * shot_left
			var nxt := position + stp
			var ahead := nxt + shot_v.normalized() * 30.0
			var blocked: bool = level.is_solid(int(floor(ahead.x / level.CELL)), int(floor(ahead.y / level.CELL))) or _gate_at(ahead)
			if not blocked:
				position = nxt
				shot_left -= stp.length()
			if (hurting or move == "shot") and not hit_done and rect().intersects(player.box()):
				hit_done = player.hurt(position.x, _n("damage", DMG.looper), self)
			if shot_left <= 0.5 or blocked:
				_looper_land()
				_play("stuck")
				f = -1
	f += 1
	if f >= tex[move].size():
		if bool(m.get("loop", false)):
			f = 0
			root_prev = Vector2.ZERO
		elif dead:
			level.enemies.erase(self)
			queue_free()
			return
		else:
			var nx = m.get("then", null)
			_play(String(nx) if nx != null else "idle")
	_draw_frame()


func _looper_pose() -> void:
	if flying:
		var ap: Array = man.get("air_pivot", [280, 130])
		spr.offset = -Vector2(float(ap[0]), float(ap[1]))
		spr.scale = Vector2(1.0 if facing > 0 else -1.0, 1.0)
		spr.rotation = atan2(shot_v.y, shot_v.x) if facing > 0 else atan2(-shot_v.y, -shot_v.x)
	else:
		spr.offset = -Vector2(float(man["pivot"][0]), float(man["pivot"][1]))
		spr.rotation = 0.0
		spr.scale = Vector2(1.0 if facing > 0 else -1.0, -1.0 if under else 1.0)


## Justin, 2026-11-23: "let's make it so you can parry seeds back at the spitters". A cut that meets a seed in flight
## sends it back at the spitter, a third faster; it fells the spitter (b1_spitter_parry_damage, its whole health).
func parry_cut(r) -> void:
	for sd in seeds:
		var s: Sprite2D = sd.s
		if sd.back or sd.hit >= 0 or not level._meets(r, Rect2(s.position - Vector2(20, 20), Vector2(40, 40))):
			continue
		sd.back = true
		sd.f = 0
		sd.v = (rect().get_center() - s.position).normalized() * sd.v.length() * 1.3
		s.rotation = sd.v.angle()


func _exit_tree() -> void:
	level.parries.erase(self)
	for sd in seeds:                 # its seeds in flight go with it (Justin: parried seeds hung in the air)
		sd.s.queue_free()
