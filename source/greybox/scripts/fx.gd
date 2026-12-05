extends Node2D
## Shape-only feel: attack slashes, dust squares, the dash's shadow trail, squash and stretch, and screen shake.
## Every amount is in the [feel] section of tuning.cfg.

const DUST := Color(0.5, 0.5, 0.52)        # Little Flame: darker, to show against the pale sky
const SHADOW := Color(0.3, 0.1, 0.42)
const TRAIL := Color(0.62, 0.36, 0.86)

var player
var cam
var slashes: Array = []      ## [{dir, t, life}]
var dust: Array = []         ## [{p, v, s, t, life, c}]
var snow := false            ## a painted Winter room: the dust is soft round puffs, her own pale lilac-white (the Winter levels thread: Justin saw grey squares)
var ghosts: Array = []       ## [{p, facing, t, life, sx, sy}]
## 2026-11-20: painted effects (art/fx2x, the animation session's): frames at 2x drawn at half size around the
## anchor, one frame a game step; the shapes they replace are not drawn while the pack is there. Squash and shake stay.
var painted_fx := {}         ## fx.json: name -> {n}
var sprites: Array = []      ## [{name, f, p, face}] playing now
var _fx_dir := ""
var _ftex := {}
var _fuse := {}              ## frame id: where its painted part is in the whole frame (fractions)
static var _fimg := {}       ## frames read from disk (by the thread, or kept from the room before), cut to their painted part
static var _lock := Mutex.new()
var _ahead := -1
var _quit := false
var _lock_was := ""
var _sprint_f := -1
var _run_t := 0.0
var _wall_t := 0.0
var _trail_n := 0


func connect_player(p) -> void:
	player = p
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_fx_dir = ProjectSettings.globalize_path("res://art/fx2x")
	if FileAccess.file_exists(_fx_dir + "/fx.json"):
		painted_fx = JSON.parse_string(FileAccess.get_file_as_string(_fx_dir + "/fx.json"))
		_ahead = WorkerThreadPool.add_task(_read_ahead)
	p.attacked.connect(func(dir): slashes.append({dir = dir, t = 0.0, life = 0.12}))
	p.jumped.connect(_on_jumped)
	p.landed.connect(_on_landed)
	p.dashed.connect(_on_dashed)
	p.struck.connect(_on_struck)
	p.event.connect(_on_event)


## A painted effect starts at p, facing the way she faces (dust and sparks are painted facing right).
func play(name: String, p: Vector2, face: int = 1, sc: float = 1.0) -> bool:
	if not painted_fx.has(name):
		return false
	sprites.append({name = name, f = 0, p = p, face = face, sc = sc})
	return true


## A frame of a painted effect (or a flame trail), mipmapped; null where the frame is empty or missing.
## 2026-11-23 (Justin: "the charge attack and flurry ... cause the game to lag"): each frame was read from disk on its
## first draw, whole (up to 1200 x 1000, mostly empty) and mipmapped: seven of them a step through the flurry. Now a
## frame is cut down to its painted part as it is read (part() gives where that part sits in the whole frame), and a
## thread reads every frame ahead from the start, so a first draw finds it waiting.
func frame_tex(name: String, i: int) -> Texture2D:
	var id := "%s/%03d" % [name, i]
	if not _ftex.has(id):
		_lock.lock()
		var got = _fimg.get(id)
		_lock.unlock()
		if got == null:
			got = _read(id)
		_fuse[id] = got[1]
		_ftex[id] = ImageTexture.create_from_image(got[0]) if got[0] != null else null
	return _ftex[id]


## Reads a frame from disk: [its painted part as an image (null if empty or missing), where that part is in the frame
## as fractions (x, y, w, h)].
func _read(id: String) -> Array:
	var f := "%s/%s.png" % [_fx_dir, id]
	var im: Image = Image.load_from_file(f) if FileAccess.file_exists(f) else null
	if im == null:
		return [null, Rect2(0, 0, 1, 1)]
	var u := im.get_used_rect()
	if u.size.x <= 0 or u.size.y <= 0:
		return [null, Rect2(0, 0, 1, 1)]
	var use := Rect2(float(u.position.x) / im.get_width(), float(u.position.y) / im.get_height(), float(u.size.x) / im.get_width(), float(u.size.y) / im.get_height())
	var cut := im.get_region(u)
	cut.generate_mipmaps()
	return [cut, use]


## Where a frame's painted part is drawn, given where the whole frame would be.
func part(name: String, i: int, whole: Rect2) -> Rect2:
	var u: Rect2 = _fuse.get("%s/%03d" % [name, i], Rect2(0, 0, 1, 1))
	return Rect2(whole.position + u.position * whole.size, u.size * whole.size)


func _read_ahead() -> void:
	for name in painted_fx:
		for i in int(painted_fx[name].get("n", 0)):
			if _quit:
				return
			var id := "%s/%03d" % [name, i]
			_lock.lock()
			var have: bool = _fimg.has(id)
			_lock.unlock()
			if have:
				continue
			var got := _read(id)
			_lock.lock()
			_fimg[id] = got
			_lock.unlock()


func _exit_tree() -> void:
	_quit = true
	if _ahead >= 0:
		WorkerThreadPool.wait_for_task_completion(_ahead)


func _on_jumped(kind: String) -> void:
	var t := T.v
	var feet: Vector2 = player.position
	if kind == "ground" and play("jump", feet, player.facing):
		squash(1.0 - t.squash_jump, 1.0 + t.squash_jump)
		return
	match kind:
		"ground":
			puff(feet, 6, Vector2(0, -1), 160.0, 12.0)
			squash(1.0 - t.squash_jump, 1.0 + t.squash_jump)
		"flap":
			puff(feet + Vector2(0, -20), 4, Vector2(0, 1), 260.0, 9.0, Color(0.86, 0.87, 0.92))   # 2026-11-23: was 8 violet squares that read as one flat square in the air; pale dust like the dash's
			squash(1.0 - t.squash_jump, 1.0 + t.squash_jump)
		"wall":
			var side: int = -player.facing
			puff(feet + Vector2(side * 26, -50), 7, Vector2(-side, -0.4), 220.0, 12.0)
			squash(1.0 - t.squash_jump * 0.7, 1.0 + t.squash_jump * 0.7)


func _on_landed(impact: float, fall: float) -> void:
	var t := T.v
	var k := clampf((impact - 300.0) / 1500.0, 0.0, 1.0)
	squash(1.0 + t.squash_land * k, 1.0 - t.squash_land * k)
	if play("land_big" if impact >= float(t.get("land_hard_speed", 1300.0)) else "land", player.position, player.facing):
		if fall > t.shake_fall_height:
			shake(t.shake_land * clampf(fall / (2.0 * t.shake_fall_height), 0.5, 1.0))
		return
	var n := int(lerpf(3.0, 14.0, k))
	puff(player.position + Vector2(-20, 0), n / 2, Vector2(-1, -0.25), lerpf(120, 360, k), 13.0)
	puff(player.position + Vector2(20, 0), n / 2, Vector2(1, -0.25), lerpf(120, 360, k), 13.0)
	if fall > t.shake_fall_height:
		shake(t.shake_land * clampf(fall / (2.0 * t.shake_fall_height), 0.5, 1.0))


func _on_dashed(dir: int) -> void:
	var t := T.v
	squash(1.0 + t.squash_dash, 1.0 - t.squash_dash * 0.7)
	# 2026-11-22 (Justin: "the dash isn't supposed to deal damage or leave fire until agility is higher"): the painted
	# dash effect is a streak of fire, so it shows from agility 2 (the line of fire); under that, her shadow trail
	if _dash_fire() and play("dash", player.position, dir):
		return                               # left where the dash began: it trails behind her
	puff(player.position + Vector2(-dir * 20, -10), 4, Vector2(-dir, 0), 220.0, 9.0, Color(0.86, 0.87, 0.92))   # 2026-11-22: was 8 lilac squares at her chest; a little pale dust at her heels


## 2026-11-21: the painted effects that hang on her events: the committed turn's dust (at her feet, spraying the way she
## was going, as the skid), the hurt (at her point, painted with the attacker to her right: faced to where the hit
## came from) and vitality 4's relight (at her point).
func _on_event(name: String) -> void:
	match name:
		"turn":
			play("turn", player.position, player.facing)
		"hurt":
			var side := int(signf(player.hurt_from_x - player.position.x))
			play("hurt", player.position, side if side != 0 else -player.facing)
		"relight":
			play("relight", player.position, player.facing)


func _on_struck(at: Vector2, pogo: bool) -> void:
	shake(T.v.shake_hit)
	var r := clampi(player.combat.rank("might") if player.combat != null else 1, 1, 3)
	if play("spark_r%d" % r if painted_fx.has("spark_r%d" % r) else "spark", at + Vector2(0.0, 32.5), player.facing):   # its painted centre is 32.5 px over its anchor: the centre on the hit
		return
	puff(at, 8, Vector2(0, -1) if pogo else Vector2(-player.facing, 0), 380.0, 10.0, Color(1, 1, 1))


func squash(sx: float, sy: float) -> void:
	player.view.scale = Vector2(sx, sy)


func shake(amount: float) -> void:
	cam.trauma = minf(1.0, cam.trauma + amount)


## A burst of dust squares, spread around a direction.
func puff(at: Vector2, count: int, dir: Vector2, speed: float, size: float, color := DUST) -> void:
	var n := int(round(count * T.v.dust_amount))
	for i in n:
		var a := dir.angle() + randf_range(-0.7, 0.7)
		var v := Vector2.from_angle(a) * speed * randf_range(0.5, 1.1)
		dust.append({p = at + Vector2(randf_range(-8, 8), randf_range(-6, 2)), v = v, s = size * T.v.dust_size * randf_range(0.6, 1.2),
			t = 0.0, life = randf_range(0.25, 0.45), c = color})


func _physics_process(dt: float) -> void:
	var t := T.v
	if player == null:
		return
	# the girl springs back to her shape
	var k := 1.0 - exp(-t.squash_return * dt)
	player.view.scale = player.view.scale.lerp(Vector2.ONE, k)
	# the painted effects, one frame a step
	for sp in sprites:
		sp.f += 1
	sprites = sprites.filter(func(sp): return sp.f < int(painted_fx[sp.name].n))
	if not painted_fx.is_empty():
		var lk: String = player.lock_name if player.lock_t > 0.0 else ""
		if lk != _lock_was and (lk == "skid" or lk == "skid_jog"):
			play("skid", player.position, player.facing)
		_lock_was = lk
		# a heel puff at her back foot each time her sprint cycle starts over (about every 1.6 s at a sprint)
		var v = player.view
		if v.key == "sprint":
			if v.frame < _sprint_f:
				play("heel", player.position + Vector2(-player.facing * 18.0, 0.0), player.facing)
			_sprint_f = v.frame
		else:
			_sprint_f = -1
	# dash trail: a fading shadow of her every tick of the dash
	_trail_n += 1
	# 2026-11-22 (Justin: "dash shadow effect is way too much"): three faint afterimages of her own picture, one every
	# fourth step, in place of a lilac block every second step at 0.6
	if player.dash_t > 0.0 and _trail_n % 4 == 0 and not (painted_fx.has("dash") and _dash_fire()):
		ghosts.append({p = player.position, facing = player.facing, t = 0.0, life = float(t.get("dash_ghost_life", 0.14)), sc = player.view.scale,
			key = player.view.key, frame = player.view.frame, fix = player.view.sole_fix, a0 = float(t.get("dash_ghost_alpha", 0.25)), plain = true})
	# 2026-11-21: afterimages of her behind the charged attack's lunge (flurry_ghosts, steps), as in his clip
	var fg := str(t.get("flurry_ghosts", "5-15")).split("-")
	var fn: int = player.combat.heavy_n if player.combat != null else -1
	if fn >= int(fg[0]) and fn <= int(fg[1]) and _trail_n % 2 == 0:
		ghosts.append({p = player.position, facing = player.facing, t = 0.0, life = t.trail_life, sc = player.view.scale,
			key = player.view.key, frame = player.view.frame, fix = player.view.sole_fix})
	# running dust from her heels, a skid when she turns at speed, and dust down a wall she slides on
	var on_floor: bool = player.is_on_floor()
	var vx: float = player.velocity.x
	_run_t -= dt
	if on_floor and absf(vx) > t.run_speed * 0.7 and _run_t <= 0.0 and not painted_fx.has("heel"):
		_run_t = t.run_dust_interval
		puff(player.position + Vector2(-signf(vx) * 18, 0), 1, Vector2(-signf(vx), -0.5), 90.0, 10.0)
	var x: float = player.input_x()
	if on_floor and x != 0.0 and signf(x) != signf(vx) and absf(vx) > 350.0 and _run_t <= 0.0 and not painted_fx.has("skid"):
		_run_t = 0.05
		puff(player.position + Vector2(signf(vx) * 14, 0), 2, Vector2(signf(vx), -0.6), 200.0, 11.0)
	_wall_t -= dt
	if player.clinging and player.velocity.y > 60.0 and _wall_t <= 0.0:
		_wall_t = 0.07
		puff(player.position + Vector2(player.wall * 26, -110), 1, Vector2(-player.wall, -0.3), 70.0, 9.0)


func _process(dt: float) -> void:
	for s in slashes:
		s.t += dt
	slashes = slashes.filter(func(s): return s.t < s.life)
	for d in dust:
		d.t += dt
		d.v *= exp(-5.0 * dt)
		d.v.y -= 40.0 * dt
		d.p += d.v * dt
	dust = dust.filter(func(d): return d.t < d.life)
	for g in ghosts:
		g.t += dt
	ghosts = ghosts.filter(func(g): return g.t < g.life)
	queue_redraw()
	if over == null:               # 2026-11-22: the charge glow is drawn over her picture (her body hid its middle)
		over = Node2D.new()
		over.z_index = 2
		over.draw.connect(_draw_charge_glow)
		add_child(over)
	over.queue_redraw()


## Outline of a capsule standing on its feet at p, as one polygon (so a translucent one has no seams).
static func capsule(p: Vector2, r: float, h: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 11:
		pts.append(p + Vector2(0, -h + r) + Vector2.from_angle(PI + PI * i / 10.0) * r)
	for i in 11:
		pts.append(p + Vector2(0, -r) + Vector2.from_angle(PI * i / 10.0) * r)
	return pts


## 2026-11-21: the charge glow painted on her blade (charge_glow_r<1-3>: "build" frames over the attack's charge, then
## the "flash" frames once, then the "pulse" frames round), at her grip in the piece showing (her.json "grip", game px
## from her point, facing right). null when there is no glow or no grip for the frame she shows.
var over: Node2D


func charge_glow_grip():
	var v = player.view
	if not painted_fx.has("charge_glow_r1") or not v.pack.has(v.key):
		return null
	var g: Array = v.pack[v.key].get("grip", [])
	if v.frame >= g.size() or g[v.frame] == null:
		return null
	return Vector2(float(g[v.frame][0]), float(g[v.frame][1]))


func _draw_charge_glow() -> void:
	if player == null:
		return
	var c = player.combat
	_draw_cast_glow(c)
	if c == null or c.atk_hold <= 0.12 or c.atk_hold < c.cast_hold:
		return
	var grip = charge_glow_grip()
	if grip == null:
		return
	var name := "charge_glow_r%d" % clampi(c.rank("might"), 1, 3)
	var e: Dictionary = painted_fx[name]
	var build := int(e.get("build", 60))
	var full: float = c.atk_full()
	var f := mini(int(c.atk_hold / full * build), build - 1)
	if c.atk_hold >= full:
		var past := int((c.atk_hold - full) * 60.0)
		var fl: Array = e.get("flash", [build, build])
		var pu: Array = e.get("pulse", [build, build])
		var nf := int(fl[1]) - int(fl[0]) + 1
		f = int(fl[0]) + past if past < nf else int(pu[0]) + (past - nf) % (int(pu[1]) - int(pu[0]) + 1)
	_draw_frame_on(over, name, f, player.position + Vector2(grip.x * player.facing, grip.y + player.view.position.y), player.facing)


## 2026-11-23 (Justin: "the spell charging animation is weird"): the flame kindling in her palm while a cast is held
## (cast_glow, read as charge_glow is), at her palm in the frame showing (her.json "palm"), else at a fixed hand spot.
func _draw_cast_glow(c) -> void:
	if c == null or c.cast_hold <= 0.2 or c.cast_hold < c.atk_hold or not painted_fx.has("cast_glow"):   # 0.2: when her hand comes up (girl_view cast_charge)
		return
	var v = player.view
	var at := Vector2(37.0, -93.0)
	var pm: Array = v.pack[v.key].get("palm", []) if v.pack.has(v.key) else []
	if v.frame < pm.size() and pm[v.frame] != null:
		at = Vector2(float(pm[v.frame][0]), float(pm[v.frame][1]))
	var e: Dictionary = painted_fx.cast_glow
	var build := int(e.get("build", 36))
	var full: float = c.cast_full()
	var f := mini(int(c.cast_hold / full * build), build - 1)
	if c.cast_hold >= full:
		var past := int((c.cast_hold - full) * 60.0)
		var fl: Array = e.get("flash", [build, build])
		var pu: Array = e.get("pulse", [build, build])
		var nf := int(fl[1]) - int(fl[0]) + 1
		f = int(fl[0]) + past if past < nf else int(pu[0]) + (past - nf) % (int(pu[1]) - int(pu[0]) + 1)
	_draw_frame_on(over, "cast_glow", f, player.position + Vector2(at.x * player.facing, at.y + v.position.y), player.facing)


## A painted frame: its 2x size and her point in it from fx.json (w, h, ax, ay; 880 x 664 at (440, 518) unless it says)
func _draw_frame(name: String, f: int, p: Vector2, face: int, sc: float = 1.0) -> void:
	_draw_frame_on(self, name, f, p, face, sc)


## The same, drawn by another canvas item (combat.gd draws the burning over the enemies).
## cut: nothing is drawn lower than this far under p, px (the air slash's arc stops at the floor).
func _draw_frame_on(ci: CanvasItem, name: String, f: int, p: Vector2, face: int, sc: float = 1.0, cut: float = INF) -> void:
	var e: Dictionary = painted_fx.get(name, {})
	if e.is_empty() or f < 0:
		return
	if bool(e.get("loop", false)):
		f = f % int(e.n)
	elif f >= int(e.n):
		return
	var tx := frame_tex(name, f)
	if tx == null:
		return
	var w := float(e.get("w", 880)) * 0.5
	var h := float(e.get("h", 664)) * 0.5
	ci.draw_set_transform(p, 0.0, Vector2(face * sc, sc))
	var r := part(name, f, Rect2(-float(e.get("ax", 440)) * 0.5, -float(e.get("ay", 518)) * 0.5, w, h))
	if r.end.y * sc > cut:
		var k := (cut / sc - r.position.y) / r.size.y
		if k > 0.0:
			ci.draw_texture_rect_region(tx, Rect2(r.position, Vector2(r.size.x, r.size.y * k)), Rect2(0, 0, tx.get_width(), tx.get_height() * k))
	else:
		ci.draw_texture_rect(tx, r, false)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## How far under her feet the solid floor is, px (INF with none within five blocks).
func _floor_under() -> float:
	var lv = player.level
	var cx := int(floor(player.position.x / lv.CELL))
	var cy := int(floor(player.position.y / lv.CELL))
	for i in 6:
		if lv.is_solid(cx, cy + i):
			return maxf(float((cy + i) * lv.CELL) - player.position.y, 0.0)
	return INF


func _draw() -> void:
	# painted effects: 880 x 664 frames drawn at 440 x 332, the anchor (440, 518) of the 2x frame on the point
	for sp in sprites:
		_draw_frame(sp.name, sp.f, sp.p, sp.face, sp.sc)
	# 2026-11-21: her attack arcs (arc_<move>_r<1-3>, the animation session's; Justin's "perfect"), one frame a step of
	# the move's own clock, at her point, mirrored when she faces left. Might 1 steel, 2 gold, 3 and 4 fire
	if player != null:
		var r := clampi(player.combat.rank("might") if player.combat != null else 1, 1, 3)
		var moves: Array = player.arc_moves()
		if player.combat != null and player.combat.heavy_n >= 0:
			# the travelling charged attack's parts, each a frame a step of the flurry's clock (empty where it is not)
			if painted_fx.has("arc_flurry_r1"):       # 2026-11-23: the flurry's effect as one set (the animation chat's)
				moves.append(["flurry", player.combat.heavy_n])
			else:
				for fp in ["dash", "x1", "x2", "x3", "x4", "flip", "land"]:
					moves.append(["flurry_" + fp, player.combat.heavy_n])
		for m in moves:
			if m[0] == "air_slash":            # 2026-11-24 (the animation chat): its crescent is not drawn through the floor under her
				_draw_frame_on(self, "arc_air_slash_r%d" % r, int(m[1]), player.position, player.facing, 1.0, _floor_under())
				continue
			_draw_frame("arc_%s_r%d" % [m[0], r], int(m[1]), player.position, player.facing)
	for g in ghosts:
		var a: float = float(g.get("a0", 0.6)) * (1.0 - g.t / g.life)
		var c := Color(TRAIL, a)
		var gt: Texture2D = player.view._texture(g.key, g.frame) if g.has("key") else null
		if gt != null:                       # her picture as it was, tinted and fading
			var cell: Dictionary = player.view.pack._cell
			var w := float(cell.w)
			var h := float(cell.h)
			draw_set_transform(g.p, 0.0, Vector2(g.facing, 1))
			draw_texture_rect(gt, Rect2(-w * 0.5, -h * (1.0 - float(cell.foot)) + float(g.fix), w, h), false, Color(1.0, 1.0, 1.0, a) if g.has("plain") else Color(1.0, 0.7, 0.45, a))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			continue
		draw_colored_polygon(capsule(g.p, 34.0 * g.sc.x, 170.0 * g.sc.y), c)
	for d in dust:
		var f: float = 1.0 - d.t / d.life
		var s: float = d.s * (0.4 + 0.6 * f)
		if snow:
			var c: Color = Color(0.93, 0.91, 0.98) if d.c == DUST or d.c == Color(0.86, 0.87, 0.92) else d.c
			draw_circle(d.p, s * 0.75, Color(c, 0.35 * f))
			draw_circle(d.p, s * 0.45, Color(c, 0.5 * f))
			continue
		draw_rect(Rect2(d.p - Vector2(s, s) / 2, Vector2(s, s)), Color(d.c, 0.85 * f))
	for s in slashes:
		if painted_fx.has("flame_slash1") or painted_fx.has("arc_slash_r1"):
			break                            # the painted flame trail over her blade takes the arc's place (girl_view)
		var k: float = s.t / s.life
		var dir: Vector2 = s.dir
		var centre: Vector2 = player.position + Vector2(0, -70)
		var ang := dir.angle()
		var reach: float = T.v.attack_reach
		var pts := PackedVector2Array()
		var a0 := ang - 1.1
		var a1 := ang + 1.1
		for i in 13:
			pts.append(centre + Vector2.from_angle(lerpf(a0, a1, i / 12.0)) * (reach * 0.9))
		for i in range(12, -1, -1):
			pts.append(centre + Vector2.from_angle(lerpf(a0, a1, i / 12.0)) * (reach * 0.55))
		draw_colored_polygon(pts, Color(1, 1, 1, 0.75 * (1.0 - k)))


func _dash_fire() -> bool:
	return player.combat != null and not player.combat.has_method("dash_contact") and player.combat.rank("agility") >= 2
