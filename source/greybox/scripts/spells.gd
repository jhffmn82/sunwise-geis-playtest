extends "res://scripts/combat.gd"
## The 25 spells on her cast (notes/combat.md "The other characters' spells", notes/rewards.md "The fire fae's other
## four spells"), built on Flame's cast path: the same five throws, charging, flames held and their coming back are
## combat.gd's; only what leaves her hand differs. Rank is her spirit rank (F8). Flame itself is combat.gd's own code.
## Used by the spell test room (scripts/spell_test.gd); the fire fae's body casts all 25. Numbers are starting
## values, in N (tuning.cfg "sp_<key>" overrides). Effects: art/spells2x (sprites/fx/spell_fx.py), the razor-and-star
## look of her flame in each character's colours; lines whose shape is the hit are drawn here in the same look.

const BOOK := {
	fire = ["flame", "wheel", "wisp", "firewall", "ember_spray"],
	bloom = ["thorn", "lashing_vine", "blossom", "leech_seed", "thistledown"],
	wind = ["gust", "whirlwind", "lightning", "storms_eye", "sickle_wind"],
	frost = ["icicle", "frost_bloom", "snow_owl", "ice_wall", "hailstorm"],
	rival = ["shadow_arrow", "arrow_rain", "pinning_arrow", "split_arrow", "shade"],
}
const FIRE_UPGRADES := {
	firewall = "On impact, raise a 3-second firewall that burns enemies and blocks shots.",
	spray = "Fire five smaller fireballs in a fan at 80% damage each.",
	clinging_flame = "Fireballs stick to enemies and burn them over time.",
	orbiting_fire = "Each cast adds a damaging orb for 10 seconds. Up to three can orbit you.",
	wheel = "On impact, drop a fire wheel that turns at barriers and ledges for 3 seconds.",
	wisp = "On impact, summon a wisp that shoots nearby enemies.",
	lava_drip = "Flying fireballs drip lava. The pools burn enemies and last 3 seconds.",
	echo_flame = "After half a second, fire a 60%-strength echo from the same spot.",
	shrapnel = "On impact, scatter six burning fragments up and out.",
	mirror = "Repeat the cast in the opposite direction.",
}
const MAX_FIRE_UPGRADES := 5
const ECHO_DELAY := 0.5
const SCHEME := {     ## rim, mid, core: as spell_fx.py
	fire = [Color8(240, 84, 24), Color8(255, 168, 48), Color8(255, 250, 228)],
	bloom = [Color8(58, 118, 46), Color8(168, 206, 84), Color8(250, 248, 214)],
	wind = [Color8(52, 92, 210), Color8(236, 222, 176), Color8(255, 252, 240)],
	frost = [Color8(72, 84, 200), Color8(176, 206, 255), Color8(250, 252, 255)],
	rival = [Color8(58, 26, 112), Color8(146, 84, 236), Color8(232, 214, 255)],
}
const N := {
	flat_speed = 1000.0, flat_range = 1200.0, flat_up = 40.0,
	wheel_speed = 270.0, wheel_dmg = 20.0, wheel_burst = 20.0, wheel_burst_r = 90.0, wheel_life = 6.0,
	wisp_every = 1.0, wisp_dmg = 10.0, wisp_reach = 660.0,
	firewall_w = 60.0, firewall_h = 120.0, firewall_t = 3.0, firewall_dmg = 20.0, firewall_throw = 120.0, firewall_ahead = 84.0,
	spray_mult = 0.8, echo_mult = 0.6, orbit_dmg = 15.0,
	ember_dmg = 20.0, ember_overlap = 4.0, ember_range = 270.0, ember_speed = 800.0,
	thorn_dmg = 12.0, bloom_r = 60.0,
	vine_t = 6.0, vine_reach = 180.0, vine_dmg = 8.0,
	blossom_wait = 1.5, blossom_r = 120.0, blossom_dmg = 15.0, petals_dps = 5.0,
	leech_dps = 3.0, leech_t = 5.0, leech_jump = 600.0,
	down_dmg = 8.0, down_burst = 8.0, down_seek = 1000.0, down_speed = 380.0,
	gust_range = 540.0, gust_speed = 900.0, gust_dmg = 6.0, gust_shove = 120.0, gust_heavy = 20.0, gust_lift = 2.0,
	twister_speed = 150.0, twister_t = 4.0, twister_throw = 20.0,
	bolt_dmg = 15.0, bolt_chain = 300.0, bolt_reach = 1000.0, bolt_burst_r = 90.0,
	eye_r = 240.0, eye_pull = 1.0, eye_hold = 1.5, eye_burst = 20.0, eye_burst_r = 100.0,
	sickle_dmg = 10.0, sickle_out = 240.0, sickle_speed = 800.0,
	icicle_dmg = 12.0, block_t = 3.0, shard_dmg = 6.0, shard_range = 360.0,
	frost_w = 180.0, frost_t = 4.0, frost_hold = 2.0, frost_mult = 1.5,
	owl_t = 8.0, owl_every = 2.0, owl_dmg = 10.0, owl_reach = 500.0,
	icewall_w = 60.0, icewall_h = 120.0, icewall_t = 5.0, icewall_shard = 8.0,
	hail_t = 3.0, hail_w = 180.0, hail_every = 0.15, hail_dmg = 3.0, hail_big = 10.0, hail_drift = 80.0,
	arrow_dmg = 15.0, arrow_burst = 15.0, arrow_burst_r = 90.0,
	rain_t = 2.0, rain_w = 180.0, rain_ahead = 240.0, rain_every = 0.1, rain_dmg = 4.0, rain_follow = 150.0,
	pin_dmg = 10.0, pin_t = 3.0, pin_mult = 1.5,
	split_dmg = 10.0,
	shade_t = 5.0, shade_every = 0.9, shade_reach = 200.0, shade_dmg = 10.0, shade_shot_every = 1.5, shade_shot_reach = 700.0,
	big_mult = 1.5,
}

static var spell := "flame"
static var upgrades: Array[String] = []


static func add_upgrade(key: String) -> bool:
	if upgrades.size() < MAX_FIRE_UPGRADES and FIRE_UPGRADES.has(key) and key not in upgrades:
		upgrades.append(key)
		return true
	return false


static func roll_upgrade() -> String:
	if upgrades.size() >= MAX_FIRE_UPGRADES:
		return ""
	var available := FIRE_UPGRADES.keys().filter(func(key): return key not in upgrades)
	return "" if available.is_empty() else available.pick_random()


static func reset_spell() -> void:
	spell = "flame"
	upgrades.clear()

var objs: Array = []          ## what her spells have put in the room: [{k, pos, ...}]
var held := {}                ## enemy -> {t, at}: held in place (its own movement off); at: where it is held (or null)
var marks := {}               ## enemy -> {frost (next hit x1.5), shadow (next dagger hit x2), pin (s pinned, r4: x1.5)}
var thorns := {}              ## enemy -> thorns stuck in it (Thorn rank 4)
var frozen_by_bloom := {}     ## enemy -> true: frozen by Frost Bloom (rank 4 spreads it when it dies)
var tally := {dmg = 0.0, heal = 0.0, held = {}, hits = {}, events = []}   ## for the test: what this spell has done
var _spell_dmg := false       ## a hurt done by a spell (not her dagger)
var _tex := {}
var _pack := {}
var _spell_art_dir := ""
const WHEEL_ART_AXLE := Vector2(633.0, 592.5)
const WHEEL_CONTACT_SAMPLES := 96
var _painted_fire_wheel: Texture2D
var _wheel_contact := PackedFloat32Array()
var _fire_embers: Array[Dictionary] = []
var _ember_rng := RandomNumberGenerator.new()
var _rival := {}              ## the Shade: the rival's painted thrust and stand
var big_now := false
var _burst := {}           ## one charged cast's burst, shared by all its shots: it bursts once


func school(s := spell) -> String:
	for k in BOOK:
		if s in BOOK[k]:
			return k
	return "fire"


func num(k: String) -> float:
	return float(T.v.get("sp_" + k, N[k]))


func sr() -> int:
	return rank("spirit")


func setup(m) -> void:
	super(m)
	var dir := ProjectSettings.globalize_path("res://art/spells2x")
	_spell_art_dir = dir
	var wheel_path := dir.path_join("fire-wheel-painted-v2.png")
	if FileAccess.file_exists(wheel_path):
		var wheel_image := Image.load_from_file(wheel_path)
		if wheel_image != null and not wheel_image.is_empty():
			_measure_wheel_contact(wheel_image)
			wheel_image.generate_mipmaps()
			_painted_fire_wheel = ImageTexture.create_from_image(wheel_image)
	_pack = JSON.parse_string(FileAccess.get_file_as_string(dir + "/fx.json"))
	for name in _pack:
		var arr: Array = []
		arr.resize(int(_pack[name].n))
		_tex[name] = arr
		# The long tutorial teaches one base spell. Other schools' animations
		# can stay on disk until an actual draw asks for their frame.
		if m.level_name != "tutorial":
			for i in arr.size():
				frame(name, i)
	player.attacked.connect(_on_swing)
	var rd := ProjectSettings.globalize_path("res://art/rival")
	var rp: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(rd + "/rival.json"))
	_rival = {cell = rp._cell, thrust = [], stand = []}
	for mv in ["thrust1", "stand"]:
		var key := "thrust" if mv == "thrust1" else "stand"
		for i in mini(int(rp[mv].n), 17):
			_rival[key].append(ImageTexture.create_from_image(Image.load_from_file("%s/%s/%03d.png" % [rd, mv, i])))


## Ice Wall 4: her swing breaks the wall in front of her, and its shards fly away from her.
func _on_swing(_d: Vector2) -> void:
	if spell != "ice_wall" or sr() < 4:
		return
	for o in objs:
		if o.k == "icewall" and absf(player.position.x - o.rect.get_center().x) < 150.0 and signf(o.rect.get_center().x - player.position.x) == float(player.facing):
			o.broken = true


func reset_tally() -> void:
	tally = {dmg = 0.0, heal = 0.0, held = {}, hits = {}, events = []}


func note(ev: String) -> void:
	tally.events.append(ev)
	if main.opts.has("debug"):
		print("  %.2f %s" % [Engine.get_physics_frames() / 60.0, ev])


## ---------------------------------------------------------------- hurting, holding, healing
func damage_enemy(e, dmg: float, heavy := false, burn := false) -> Vector2:
	if not is_instance_valid(e) or e.dead:
		return super(e, dmg, heavy, burn)
	var fire_cast := spell == "flame" and (by_spell or _spell_dmg)
	if fire_cast:
		dmg *= spirit_damage_mult()
	var mk: Dictionary = marks.get(e, {})
	if mk.get("frost", false):
		dmg *= num("frost_mult")
		mk.erase("frost")
		note("frost_mult")
	if mk.get("shadow", false) and not _spell_dmg:
		dmg *= 2.0
		mk.erase("shadow")
		note("shadow_mult")
	if float(mk.get("pin", 0.0)) > 0.0 and sr() >= 4 and spell == "pinning_arrow":
		dmg *= num("pin_mult")
		note("pin_mult")
	var hp0: float = e.hp if "hp" in e else 0.0
	if not _spell_dmg:
		note("dagger %.1f" % dmg)
		if not tally.has("first_dagger"):
			tally.first_dagger = {}
		var mid := str(e.get_instance_id())
		if not tally.first_dagger.has(mid):
			tally.first_dagger[mid] = dmg
	var at := super(e, dmg, heavy, burn)
	if fire_cast and sr() >= 2 and not e.dead and "burn_t" in e:
		e.burn_t = maxf(e.burn_t, n("burn_time", 3.0) * spirit_duration_mult())
	_after_hurt(e, hp0)
	return at


func _burn(e, dmg: float) -> void:
	var hp0: float = e.hp if "hp" in e else 0.0
	super(e, dmg)
	_after_hurt(e, hp0)


func _after_hurt(e, hp0: float) -> void:
	if "hp" in e:
		var d := maxf(0.0, hp0 - maxf(e.hp, 0.0))
		tally.dmg += d
		tally.hits[e.get_instance_id()] = float(tally.hits.get(e.get_instance_id(), 0.0)) + d
	if e.dead:
		_on_kill(e)


func hurt(e, dmg: float, burn := false, heavy := false) -> void:
	if e == null or not is_instance_valid(e) or e.dead:
		return
	_spell_dmg = true
	damage_enemy(e, dmg * B1.silver_mult() * (num("big_mult") if big_now else 1.0), heavy, burn)
	_spell_dmg = false


func hurt_around(at: Vector2, r: float, dmg: float, skip = null) -> int:
	var n := 0
	for e in level.enemies.duplicate():
		if e != skip and not e.dead and e.rect().grow(r).has_point(at):
			hurt(e, dmg)
			n += 1
	return n


## A charged fire spell has one splash for the whole cast, including later Wisp bolts.
## When a second pellet or wheel reaches a splashed target, credit the splash toward that hit.
func _fire_hit(o: Dictionary, e, base: float, burn := false) -> void:
	var cast: Dictionary = o.burst
	var boon := B1.cast_mult(big_now)
	if big_now:
		var credit: float = cast.credit.get(e.get_instance_id(), 0.0)
		cast.credit[e.get_instance_id()] = maxf(0.0, credit - base)
		base = maxf(0.0, base - credit)
	if base > 0.0:
		hurt(e, base * boon, burn)
	elif burn and "burn_t" in e:
		e.burn_t = n("burn_time", 3.0)
	if not big_now or cast.done:
		return
	cast.done = true
	var radius := n("big_reach_3", 140.0) if sr() >= 3 else n("big_reach", 70.0)
	var splash := n("big_damage", 24.0) / num("big_mult")
	for other in alive():
		if other != e and other.rect().grow(radius).has_point(o.pos):
			cast.credit[other.get_instance_id()] = splash
			hurt(other, splash * boon)
	_play_hit("flame_hit_big", o.pos, radius / 80.0, true)


func hold(e, secs: float, at = null) -> void:
	if e == null or not is_instance_valid(e) or e.dead:
		return
	var h: Dictionary = held.get(e, {t = 0.0, at = null})
	h.t = maxf(float(h.t), secs)
	if at != null:
		h.at = at
	held[e] = h
	e.set_physics_process(false)
	var id = e.get_instance_id()
	tally.held[id] = maxf(float(tally.held.get(id, 0.0)), secs)


func release(e) -> void:
	held.erase(e)
	if is_instance_valid(e):
		e.set_physics_process(true)


func spell_heal(amount: float) -> void:
	var h0 := health
	heal(amount)
	tally.heal += health - h0


func is_air(e) -> bool:
	return e.has_method("_kind") and e._kind() == "air"


func alive() -> Array:
	return level.enemies.filter(func(e): return is_instance_valid(e) and not e.dead)


func nearest(p: Vector2, within := INF, skip := []) -> Variant:
	var best = null
	var bd := within
	for e in alive():
		if e in skip:
			continue
		var d := p.distance_to(e.rect().get_center())
		if d < bd:
			bd = d
			best = e
	return best


func solid_at(p: Vector2) -> bool:
	return level.is_solid(int(floor(p.x / level.CELL)), int(floor(p.y / level.CELL)))


## The ground's top under a point, looking further down than combat.gd's ground_y (NAN with none in the room).
func floor_y(p: Vector2, solid_only := false) -> float:
	var cell: float = level.CELL
	var cx := int(floor(p.x / cell))
	for cy in range(int(floor(p.y / cell)), level.rows):
		if level.at(cx, cy) == "#" or (not solid_only and level.at(cx, cy) == "-"):
			return float(cy) * cell
	return NAN


func _fire_floor(p: Vector2) -> float:
	var y := floor_y(p)
	for ramp in level.slopes:
		var across: float = (p.x - ramp.top.x) * ramp.dir
		var surface: float = ramp.top.y + across
		if across >= 0.0 and surface <= ramp.bottom.y and surface >= p.y and (is_nan(y) or surface < y):
			y = surface
	return y


func _roll_impact_wheel(o: Dictionary, dt: float) -> bool:
	if o.t <= 0.0:
		return false
	var travel := num("wheel_speed") * dt
	var next: Vector2 = o.pos + Vector2(o.dir * travel, 0.0)
	var space: PhysicsDirectSpaceState2D = level.get_world_2d().direct_space_state
	var front := PhysicsRayQueryParameters2D.create(o.pos, next + Vector2(o.dir * 35.0, 0.0), 1 | 4)
	var barrier := space.intersect_ray(front)
	var reach := Vector2(0.0, travel + 1.0)
	var foot := next + Vector2(0.0, 35.0)
	var support := space.intersect_ray(PhysicsRayQueryParameters2D.create(foot - reach, foot + reach, 1))
	# Ramps can meet the wheel's front on the way uphill. Only a vertical face stops it.
	var blocked: bool = not barrier.is_empty() and absf(barrier.normal.x) > 0.9
	if blocked or support.is_empty():
		o.dir = -o.dir
		var box := Rect2(o.pos - Vector2(35, 35), Vector2(70, 70))
		o.hit = alive().filter(func(e): return box.intersects(e.rect()))
		note("wheel_bounce")
	else:
		o.pos = support.position - Vector2(0, 35)
		o.rolled += travel
		o.spin = fposmod(o.get("spin", 0.0) + o.dir * travel / 35.0, TAU)
		_shed_wheel_embers(o)
	_cut_with_wheel(o)
	return true


func _cut_with_wheel(o: Dictionary) -> void:
	var box := Rect2(o.pos - Vector2(35, 35), Vector2(70, 70))
	for e in alive():
		if not e in o.hit and not is_air(e) and box.intersects(e.rect()):
			o.hit.append(e)
			_play_hit("flame_hit", box.intersection(e.rect()).get_center(), 0.6, true)
			_fire_hit(o, e, num("wheel_dmg"))


func _on_kill(e) -> void:
	var at: Vector2 = e.rect().get_center()
	if thorns.has(e):                               # Thorn 4: three thorns thrown outward
		thorns.erase(e)
		if spell == "thorn" and sr() >= 4:
			for d in [Vector2(-1, -0.6), Vector2(0, -1), Vector2(1, -0.6)]:
				_shot("thorn", at, d.normalized() * num("flat_speed"), 0.0, {pierce = 0, child = true})
			note("thorn_burst")
	if frozen_by_bloom.has(e):                      # Frost Bloom 4: the frost spreads under it
		frozen_by_bloom.erase(e)
		if spell == "frost_bloom" and sr() >= 4:
			_frost_patch(Vector2(at.x, e.rect().end.y - 4.0))
			note("frost_spread")
	if spell == "icicle" and sr() >= 3 and marks.get(e, {}).get("icicle", false):   # Icicle 3: frozen solid, a block
		_ice_block(e.rect())
		note("ice_block")
	if spell == "lightning" and sr() >= 3 and marks.get(e, {}).get("bolt", false):   # Lightning 3: a second bolt bursts
		objs.append({k = "zap", pts = _bolt_pts(at + Vector2(0, -500), at), t = 0.3})
		_play_hit("wind_hit", at, num("bolt_burst_r") / 46.0)
		hurt_around(at, num("bolt_burst_r"), num("bolt_dmg"), e)
		note("bolt_burst")
	for o in objs.duplicate():                      # Leech Seed 2 and 4: the seed jumps on
		if o.k == "leech" and o.e == e:
			objs.erase(o)
			if sr() >= 2:
				var skip := [e]
				for i in (2 if sr() >= 4 else 1):
					var nx = nearest(at, num("leech_jump"), skip)
					if nx != null:
						skip.append(nx)
						objs.append({k = "leech", e = nx, t = num("leech_t"), acc = 0.0, pos = nx.rect().get_center()})
						objs.append({k = "line", a = at, b = nx.rect().get_center(), t = 0.25, s = "bloom"})
						note("leech_jump")
	held.erase(e)
	e.set_physics_process(true)


## ---------------------------------------------------------------- the cast: what leaves her hand
func _throw(kind: String, big: bool) -> void:
	if spell != "flame":
		_throw_effect(spell, kind, big)
		return
	super(kind, big)
	var center: Dictionary = shots.back()
	center.upgrades = upgrades.duplicate()
	center.lava_cd = 0.0
	# Each fan and its echo share one placement per hazard. Mirror has its own placements.
	center.impact_slots = {}
	if "spray" in upgrades:
		center.visual_size = 0.64
		center.damage_scale = num("spray_mult")
		_add_fire_fan(center)
		note("spray")
	if "mirror" in upgrades:
		var other := center.duplicate()
		other.impact_slots = {}
		match kind:
			"up": other.vel = Vector2(0.0, n("flame_down", 1200.0))
			"down": other.vel = Vector2(0.0, -n("flame_up", 1200.0))
			_: other.vel.x = -other.vel.x
		shots.append(other)
		if "spray" in upgrades:
			_add_fire_fan(other)
		note("mirror")
	if "echo_flame" in upgrades:
		var echo := center.duplicate()
		echo.visual_size = 1.0
		echo.damage_scale = num("echo_mult")
		objs.append({k = "echo_flame", pos = center.pos, t = ECHO_DELAY, shot = echo, seed = seed_now})
	if "orbiting_fire" in upgrades:
		var orbs := objs.filter(func(o): return o.k == "orbit_fire")
		if orbs.size() >= 3:
			objs.erase(orbs[0])
		var life := 10.0 * spirit_duration_mult()
		objs.append({k = "orbit_fire", pos = center.pos, t = life, life_total = life, big = big, seed = seed_now, hits = {}})


func _add_fire_fan(center: Dictionary) -> void:
	var aimed: Vector2 = center.vel
	for angle in [-30.0, -15.0, 15.0, 30.0]:
		var side := center.duplicate()
		side.vel = aimed.rotated(deg_to_rad(angle))
		shots.append(side)


func _flame_arrives(s: Dictionary, at: Vector2, e) -> void:
	var target_id: int = e.get_instance_id() if is_instance_valid(e) else 0
	super(s, at, e)
	var size: float = s.get("visual_size", 1.0)
	_burst_embers(at, 7 if s.big else (4 if size >= 1.0 else 2), size)
	var picked: Array = s.get("upgrades", [])
	var slots: Dictionary = s.get("impact_slots", {})
	var burst_info := {done = true, credit = {}}
	var hazard_life := 3.0 * spirit_duration_mult()
	var wall_ready := "firewall" in picked and not slots.has("firewall")
	var wheel_ready := "wheel" in picked and not slots.has("wheel")
	if wall_ready or wheel_ready:
		var surface_y := _fire_floor(at - Vector2(0, 3.0))
		if not is_nan(surface_y):
			var ground := Vector2(at.x, surface_y)
			if wall_ready:
				_place_firewall(ground, 60.0, hazard_life, s.big, burst_info, s.seed, true)
				slots.firewall = true
			if wheel_ready:
				var dir := signf(s.vel.x)
				if dir == 0.0:
					dir = float(player.facing)
				objs.append({k = "wheel", pos = ground - Vector2(0, 35), dir = dir, t = hazard_life,
					hit = [], rolled = 0.0, big = s.big, burst = burst_info, seed = s.seed, impact = true})
				slots.wheel = true
	if "wisp" in picked and not slots.has("wisp"):
		_place_wisp(at, s.big, burst_info, s.seed, true)
		slots.wisp = true
	if "clinging_flame" in picked and target_id != 0 and is_instance_valid(e) and not e.dead:
		var attached := objs.filter(func(o): return o.k == "clinging_fire" and o.target_id == target_id)
		if attached.is_empty():
			var bounds: Rect2 = e.rect()
			var grip := (at - bounds.position) / bounds.size
			grip.x = clampf(grip.x, 0.36, 0.64)
			grip.y = clampf(grip.y, 0.38, 0.68) if is_air(e) else clampf(grip.y, 0.78, 0.90)
			objs.append({k = "clinging_fire", e = e, target_id = target_id, grip = grip,
				pos = bounds.position + bounds.size * grip, age = 0.0, t = hazard_life, cd = 0.4, big = s.big, seed = s.seed})
		else:
			attached[0].t = hazard_life
	if "shrapnel" in picked:
		var hit := [e] if target_id != 0 else []
		var ceiling_hit: bool = target_id == 0 and s.vel.y < 0.0 and solid_at(Vector2(at.x, s.pos.y))
		for dx: float in [-350.0, -235.0, -110.0, 110.0, 235.0, 350.0]:
			var speed := 390.0 + 0.26 * (350.0 - absf(dx))
			var vel := Vector2(dx, speed * 0.65 if ceiling_hit else -speed)
			objs.append({k = "shrapnel", pos = at, vel = vel, g = 1450.0, life = 0.95, hit = hit.duplicate(),
				went = 0.0, range = INF, art = "flame_shot", sc = 0.34, big = s.big, burst = burst_info, seed = s.seed})
		_play_hit("flame_hit", at, 0.8, true)


func _throw_effect(effect: String, kind: String, big: bool) -> void:
	big_now = big
	_burst = {done = false, credit = {}}
	if seed_now != null:                            # the Thunderseed: what this cast makes shares its one roll
		for o in objs:
			if not o.has("seed"):
				o.seed = null
	var hand: Vector2 = player.position + Vector2(player.facing * 20.0, -n("flame_hand", 90.0))
	var lob := Vector2(player.facing * n("flame_throw", 500.0) + player.velocity.x, -n("flame_lift", 400.0) + 0.5 * player.velocity.y)
	var flat := Vector2(player.facing * num("flat_speed") + player.velocity.x * 0.5, 0.0)
	var dir := Vector2(player.facing, 0)
	var low: Vector2 = player.position + Vector2(player.facing * 30.0, -num("flat_up"))   # flat throws leave at the small shades' height
	if kind == "up":
		low = hand
		lob = Vector2(0.0, -n("flame_up", 1200.0))
		flat = Vector2(0.0, -num("flat_speed"))
		dir = Vector2(0, -1)
	elif kind == "down":
		low = hand
		lob = Vector2(0.0, n("flame_down", 1200.0) + maxf(player.velocity.y, 0.0))
		flat = Vector2(0.0, num("flat_speed"))
		dir = Vector2(0, 1)
	var g := n("flame_gravity", 2000.0)
	var r := sr()
	note("cast")
	match effect:
		"wheel":
			var first_pass := []
			for side: float in ([1.0, -1.0] if r >= 4 else [1.0]):
				objs.append({k = "wheel", pos = player.position - Vector2(0, 35), dir = player.facing * side,
					t = num("wheel_life"), hit = first_pass, bounced = false, rolled = 0.0,
					grounded = player.is_on_floor(), big = big, burst = _burst})
			_play_hit("flame_hit", player.position - Vector2(0, 35), 0.45, true)
		"wisp":
			_shot("seed_wisp", hand, lob, g, {art = "flame_shot", sc = 0.6})
		"firewall":
			for o in objs.duplicate():          # rank 4: it stands until she throws again
				if o.k == "firewall":
					objs.erase(o)
			var near_x: float = player.position.x + player.facing * num("firewall_ahead")
			_shot("seed_firewall", hand, Vector2(player.facing * 265.0, 30.0), 1800.0,
				{art = "flame_shot", sc = 0.7, near_x = near_x})
		"ember_spray":
			var fan := [-40, 0, 40] if r < 2 else [-40, -20, 0, 20, 40]
			var contacts := {}
			_play_hit("flame_hit", hand + dir * 16.0, 0.35, true)
			for a in fan:
				var aim: Vector2 = dir.rotated(deg_to_rad(float(a) + randf_range(-1.5, 1.5)))
				_shot("ember", hand, aim * num("ember_speed") * randf_range(0.93, 1.07), 0.0,
					{art = "flame_shot", sc = 0.7, range = num("ember_range"), contacts = contacts, pierce = -1 if r >= 4 else 0})
		"thorn":
			_shot("thorn", low, flat, 0.0, {pierce = 1 if r >= 2 else 0, range = num("flat_range")})
		"lashing_vine":
			_shot("seed_vine", hand, lob, g, {art = "seed"})
		"blossom":
			_shot("seed_blossom", hand, lob, g, {art = "seed", tint = true})
		"leech_seed":
			_shot("leech", low, flat, 0.0, {art = "leech", range = num("flat_range")})
		"thistledown":
			var count := 5 if r >= 2 else 3
			for i in count:
				var a := (float(i) - (count - 1) * 0.5) * 0.35
				_shot("down", hand, Vector2(0, -260).rotated(a) + Vector2(player.facing * 60.0, 0), 0.0, {art = "down", seek = 0.35, life = 9.0 if r >= 4 else 4.0, wait = 5.0 if r >= 4 else 0.0, sc = 0.9})
		"gust":
			_shot("gust", (low + Vector2(0, -20)) if kind == "fwd" else hand, dir * num("gust_speed"), 0.0, {art = "gust", sc = 0.9, pierce = -1, range = num("gust_range"), dir = dir})
		"whirlwind":
			_shot("seed_twister", hand, lob, g, {art = "wind_seed"})
		"lightning":
			var first := alive()
			first.sort_custom(func(a, b): return player.position.distance_to(a.rect().get_center()) < player.position.distance_to(b.rect().get_center()))
			first = first.filter(func(e): return player.position.distance_to(e.rect().get_center()) <= num("bolt_reach"))
			for i in mini(2 if r >= 4 else 1, first.size()):
				_bolt(first[i])
		"storms_eye":
			_shot("seed_eye", hand, lob, g, {art = "wind_seed"})
		"sickle_wind":
			var lanes := [0.0] if r < 4 else [-55.0, 35.0]
			for dy in lanes:
				_shot("sickle", (low if kind == "fwd" else hand) + Vector2(0, dy - 20.0), dir * num("sickle_speed"), 0.0, {art = "sickle", sc = 1.0, pierce = -1, range = num("sickle_out") * (1.5 if r >= 2 else 1.0), dir = dir, phase = 0})
		"icicle":
			_shot("icicle", low, flat, 0.0, {pierce = -1 if r >= 2 else 1, range = num("flat_range"), dir = dir})
		"frost_bloom":
			_shot("seed_frost", hand, lob, g, {art = "frost_seed"})
		"snow_owl":
			for o in objs.duplicate():          # one owl out at a time (two at rank 4, from one cast)
				if o.k == "owl":
					objs.erase(o)
			for i in (2 if r >= 4 else 1):
				objs.append({k = "owl", pos = hand, t = num("owl_t") * (2.0 if r >= 2 else 1.0), ph = PI * i, cd = num("owl_every") * (0.5 + 0.5 * i), dive = null, home = Vector2.ZERO})
		"ice_wall":
			_shot("seed_icewall", hand, lob, g, {art = "frost_seed"})
		"hailstorm":
			_shot("seed_hail", hand, lob, g, {art = "frost_seed"})
		"shadow_arrow":
			_shot("arrow", low, flat, 0.0, {art = "arrow", pierce = -1 if r >= 2 else 0, range = num("flat_range"), sc = 0.85})
		"arrow_rain":
			_shot("arrow_up", hand, Vector2(player.facing * 60.0, -1400.0), 0.0, {art = "arrow", sc = 0.85, range = 500.0})
			var cx: float = player.position.x + player.facing * num("rain_ahead")
			objs.append({k = "rain", pos = Vector2(cx, player.position.y), t = num("rain_t") * (2.0 if r >= 2 else 1.0), w = num("rain_w") * (5.0 / 3.0 if r >= 4 else 1.0), cd = 0.3, i = 0})
		"pinning_arrow":
			_shot("pin", low, flat, 0.0, {art = "arrow", pierce = 2 if r >= 3 else 0, range = num("flat_range"), sc = 0.85})
		"split_arrow":
			var fan := [-0.2, 0.0, 0.2] if r < 2 else [-0.34, -0.17, 0.0, 0.17, 0.34]
			for a in fan:
				_shot("split", hand, flat.rotated(a * (1 if flat.x >= 0 else -1)), 0.0, {art = "arrow", sc = 0.85, pierce = -1 if r >= 3 else 0, range = num("flat_range"), bounce = 1 if r >= 4 else 0})
		"shade":
			_shot("seed_shade", hand, lob, g, {art = "arrow", sc = 0.85})
	if seed_now != null:
		for o in objs:
			if not o.has("seed"):
				o.seed = seed_now
	big_now = false


func _shot(k: String, at: Vector2, vel: Vector2, g: float, extra := {}) -> void:
	var s := {seed = seed_now, k = k, pos = at, vel = vel, g = g, hit = [], pierce = 0, range = INF, went = 0.0, life = 6.0, art = k, sc = 1.0, big = big_now, burst = _burst}
	s.merge(extra, true)
	if big_now:
		s.sc = float(s.sc) * 1.4
	objs.append(s)


func _is_shot(o: Dictionary) -> bool:
	return o.has("vel")


## A shot meets an enemy: true if it ends there.
func _shot_meets(s: Dictionary, e) -> bool:
	var r := sr()
	var at: Vector2 = s.pos
	match s.k:
		"seed_firewall":                              # land on the terrain, even when an enemy stands over it
			return false
		"ember":
			var hits: int = s.contacts.get(e.get_instance_id(), 0)
			if hits < 3:
				s.contacts[e.get_instance_id()] = hits + 1
				_fire_hit(s, e, num("ember_dmg") if hits == 0 else num("ember_overlap"), r >= 3)
				_play_hit("flame_hit", at, 0.5 if hits == 0 else 0.3, true)
			return int(s.pierce) == 0
		"thorn":
			if int(s.pierce) <= 0 or s.get("child", false):        # it sticks in this one, and blooms 2 s later
				thorns[e] = int(thorns.get(e, 0)) + 1
				objs.append({k = "thorn_in", e = e, t = 2.0, off = at - e.rect().get_center(), dir = s.vel.normalized()})
				hurt(e, num("thorn_dmg"))
				return true
			hurt(e, num("thorn_dmg"))
			s.pierce = int(s.pierce) - 1
			return false
		"leech":
			objs.append({k = "leech", e = e, t = num("leech_t"), acc = 0.0, pos = at})
			note("leech_stuck")
			return true
		"down":
			hurt(e, num("down_dmg"))
			if r >= 3:
				hurt_around(at, 60.0, num("down_burst"), e)
				_play_hit("bloom_hit", at, 0.6)
			return true
		"gust", "gust_back":
			hurt(e, num("gust_dmg"))
			if s.k == "gust_back":
				hold(e, 0.6)
				s.drag = s.get("drag", []) + [e]
				return false
			_start_gust_shove(s, e)
			return false
		"sickle", "sickle_back", "sickle_hang":
			hurt(e, num("sickle_dmg"))
			_play_hit("wind_hit", at, 0.4)
			return false
		"icicle":
			marks[e] = marks.get(e, {})
			marks[e]["icicle"] = true
			hurt(e, num("icicle_dmg"))
			if int(s.pierce) == 0:
				_icicle_end(s, at)
				return true
			if int(s.pierce) > 0:
				s.pierce = int(s.pierce) - 1
			return false
		"shard":
			hurt(e, num("shard_dmg"))
			return false
		"arrow":
			hurt(e, num("arrow_dmg"))
			if r >= 4:
				marks[e] = marks.get(e, {})
				marks[e]["shadow"] = true
				note("marked")
			if int(s.pierce) == 0:
				_arrow_end(at)
				return true
			return false
		"pin":
			hurt(e, num("pin_dmg"))
			var pt := num("pin_t") * (2.0 if r >= 2 else 1.0)
			hold(e, pt)
			marks[e] = marks.get(e, {})
			marks[e]["pin"] = pt
			objs.append({k = "pinned", e = e, t = pt})
			if int(s.pierce) == 0:
				return true
			s.pierce = int(s.pierce) - 1
			return false
		"split":
			hurt(e, num("split_dmg"))
			return int(s.pierce) == 0
		"bolt_wisp":
			_fire_hit(s, e, num("wisp_dmg"))
			_play_hit("flame_hit", at, 0.5, true)
			return true
		"shrapnel":
			hurt(e, 5.0 * B1.cast_mult(big_now))
			_play_hit("flame_hit", at, 0.34, true)
			return true
		"shade_arrow":
			hurt(e, num("shade_dmg"))
			return true
		"thrown":                                     # Whirlwind 3: what it held, thrown at another
			if e == s.what:
				return false
			hurt(e, num("twister_throw"))
			hurt(s.what, num("twister_throw"))
			_play_hit("wind_hit", at, 0.8)
			release(s.what)
			note("thrown_hit")
			return true
		_:
			if str(s.k).begins_with("seed_"):        # a seed that meets an enemy lands at its feet
				_seed_lands(s, Vector2(at.x, e.rect().end.y if not is_air(e) else at.y))
				return true
	return true


## A shot reaches the ground, a wall or the end of its flight.
func _start_gust_shove(shot: Dictionary, enemy) -> Dictionary:
	var shove := {k = "shove", e = enemy, dir = shot.dir, left = num("gust_shove"), heavy = false, lift = sr() >= 3}
	objs.append(shove)
	hold(enemy, 0.5)
	return shove


func _shot_stops(s: Dictionary, at: Vector2, why: String) -> bool:
	var r := sr()
	match s.k:
		"icicle":
			_icicle_end(s, at)
			return true
		"arrow":
			_arrow_end(at)
			return true
		"gust":
			if r >= 4 and why != "range_back":
				s.k = "gust_back"
				s.hit = []
				s.went = 0.0
				s.range = INF
				note("gust_back")
				return false
			return true
		"sickle":
			if r >= 3 and not s.get("hung", false):
				s.k = "sickle_hang"
				s.hung = true
				s.hang = 1.0
				s.hit = []
				s.vel = Vector2.ZERO
				note("sickle_hang")
				return false
			s.k = "sickle_back"
			s.hit = []
			s.range = INF
			note("sickle_back")
			return false
		"split":
			if why == "wall" and int(s.get("bounce", 0)) > 0:
				s.bounce = 0
				s.vel.x = -s.vel.x
				s.hit = []
				note("split_bounce")
				return false
			return true
		"down":
			if why == "ground" and r >= 3:
				hurt_around(at, 60.0, num("down_burst"))
				_play_hit("bloom_hit", at, 0.6)
			return true
		"thrown":
			release(s.what)
			return true
		"leech":
			return true
		"ember", "shrapnel":                          # at the end of its reach it goes out in a puff
			_play_hit("flame_hit", at, 0.3, true)
			return true
		_:
			if str(s.k).begins_with("seed_") and why != "range":
				_seed_lands(s, at)
			return true


func _icicle_end(s: Dictionary, at: Vector2) -> void:
	if sr() >= 4:                                     # Icicle 4: it shatters into shards flying back
		var back: Vector2 = -s.vel.normalized()
		for a in [-0.18, 0.0, 0.18]:
			_shot("shard", at, back.rotated(a) * 900.0, 0.0, {pierce = -1, range = num("shard_range"), sc = 1.0})
		_play_hit("frost_hit", at, 0.6)
		note("icicle_shatter")


func _arrow_end(at: Vector2) -> void:
	if sr() >= 3:                                     # Shadow Arrow 3: where it stops it bursts after 1 s
		objs.append({k = "late_burst", pos = at, t = 1.0})


func _seed_lands(s: Dictionary, at: Vector2) -> void:
	var r := sr()
	var gy := floor_y(at + Vector2(0, -20))
	var ground := Vector2(at.x, gy if not is_nan(gy) else at.y)
	note("lands")
	match s.k:
		"seed_wisp":
			_place_wisp(at, s.big, s.burst, s.seed)
		"seed_firewall":
			gy = _fire_floor(at - Vector2(0, 12))
			if is_nan(gy):
				return
			ground.y = gy
			_place_firewall(ground, num("firewall_w") * (2.0 if r >= 2 else 1.0),
				INF if r >= 4 else num("firewall_t"), s.big, s.burst, s.seed)
		"seed_vine":
			var live := objs.filter(func(o): return o.k == "vine")
			if live.size() >= (2 if r >= 3 else 1):
				objs.erase(live[0])
			objs.append({k = "vine", pos = ground, t = num("vine_t") * (2.0 if r >= 2 else 1.0), cd = 0.5})
		"seed_blossom":
			objs.append({k = "bud", pos = ground, t = num("blossom_wait"), opens = 2 if r >= 4 else 1, f = 0})
		"seed_twister":
			objs.append({k = "twister", pos = ground, dir = signf(s.vel.x) if s.vel.x != 0.0 else float(player.facing), t = num("twister_t") * (2.0 if r >= 2 else 1.0), caught = []})
		"seed_eye":
			objs.append({k = "eye", pos = at + Vector2(0, -40), t = num("eye_pull"), hold = num("eye_hold") if r >= 3 else 0.0, r = num("eye_r") * (1.5 if r >= 2 else 1.0), caught = [], burst = r >= 4})
		"seed_frost":
			_frost_patch(ground)
		"seed_icewall":
			_ice_wall(ground)
		"seed_hail":
			objs.append({k = "cloud", pos = Vector2(at.x, floor_y(at + Vector2(0, -20), true) - 330.0), gy = ground.y, t = num("hail_t") * (2.0 if r >= 2 else 1.0), cd = 0.0, i = 0})
		"seed_shade":
			var live := objs.filter(func(o): return o.k == "shade")
			if live.size() >= (2 if r >= 3 else 1):
				objs.erase(live[0])
			objs.append({k = "shade", pos = ground, t = num("shade_t") * (2.0 if r >= 2 else 1.0), cd = 0.4, scd = 0.8, f = -1, face = player.facing})
			_play_hit("shadow_hit", ground + Vector2(0, -60), 0.8)


func _place_firewall(ground: Vector2, width: float, life: float, big: bool, burst_info: Dictionary, seed, impact := false) -> void:
	_play_hit("flame_hit", ground + Vector2(0, -30), 0.6, true)
	objs.append({k = "firewall", pos = ground, w = width, h = num("firewall_h"), t = life,
		burnt = [], age = 0.0, big = big, burst = burst_info, seed = seed, impact = impact})


func _place_wisp(at: Vector2, big: bool, burst_info: Dictionary, seed, impact := false) -> void:
	var r := sr()
	var live := objs.filter(func(o): return o.k == "wisp" and o.get("impact", false) == impact)
	var slot := live.size() % 2
	if not impact and live.size() >= (2 if r >= 3 else 1):
		slot = int(live[0].slot)
		objs.erase(live[0])
	var pos := at + Vector2(0, -50)
	_play_hit("flame_hit", pos, 0.5, true)
	var life := 4.0 * spirit_duration_mult() if impact else (8.0 if r >= 2 else 4.0)
	objs.append({k = "wisp", pos = pos, t = life,
		cd = 0.12, age = 0.0, slot = slot, big = big, burst = burst_info, seed = seed, impact = impact})


func _wisp_hover(wisp: Dictionary) -> Vector2:
	var phase: float = wisp.age * 4.6 + wisp.slot * 1.2
	return wisp.pos + Vector2(5.0 * sin(phase), 8.0 * cos(phase))


func _frost_patch(ground: Vector2) -> void:
	var w := num("frost_w")
	objs.append({k = "frost", pos = ground, w = w, t = num("frost_t") * (2.0 if sr() >= 2 else 1.0), done = []})


func _ice_block(r: Rect2) -> void:
	var b := StaticBody2D.new()
	var cs := CollisionShape2D.new()
	var sh := RectangleShape2D.new()
	sh.size = r.size
	cs.shape = sh
	cs.position = r.get_center()
	b.add_child(cs)
	level.add_child(b)
	objs.append({k = "block", rect = r, body = b, t = num("block_t")})


func _ice_wall(ground: Vector2) -> void:
	var h := num("icewall_h") * (1.5 if sr() >= 2 else 1.0)
	var r := Rect2(ground.x - num("icewall_w") * 0.5, ground.y - h, num("icewall_w"), h)
	var b := StaticBody2D.new()
	var cs := CollisionShape2D.new()
	var sh := RectangleShape2D.new()
	sh.size = r.size
	cs.shape = sh
	cs.position = r.get_center()
	b.add_child(cs)
	level.add_child(b)
	objs.append({k = "icewall", rect = r, body = b, t = num("icewall_t"), cold = {}})


func _bolt(e) -> void:
	var r := sr()
	var hitlist := [e]
	var prev: Vector2 = e.rect().get_center()
	objs.append({k = "zap", pts = _bolt_pts(prev + Vector2(randf_range(-40, 40), -620), prev), t = 0.45})
	_strike(e)
	for i in (4 if r >= 2 else 2):
		var nx = nearest(prev, num("bolt_chain"), hitlist)
		if nx == null:
			break
		hitlist.append(nx)
		var p: Vector2 = nx.rect().get_center()
		objs.append({k = "zap", pts = _bolt_pts(prev, p), t = 0.45})
		prev = p
		_strike(nx)
	note("bolt %d" % hitlist.size())


func _strike(e) -> void:
	marks[e] = marks.get(e, {})
	marks[e]["bolt"] = true
	_play_hit("wind_hit", e.rect().get_center(), 0.6)
	hurt(e, num("bolt_dmg"))


## The Thunderseed's bolt, drawn as the Lightning spell's.
func bolt_down(at: Vector2) -> void:
	super(at)
	objs.append({k = "zap", pts = _bolt_pts(at + Vector2(randf_range(-40, 40), -620), at), t = 0.45})
	_play_hit("wind_hit", at, 0.6)


func _bolt_pts(a: Vector2, b: Vector2) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var nrm := (b - a).orthogonal().normalized()
	for i in 9:
		var u := i / 8.0
		pts.append(a.lerp(b, u) + nrm * (0.0 if i == 0 or i == 8 else randf_range(-22.0, 22.0)))
	return pts


func _play_hit(name: String, at: Vector2, sc: float, fire := false) -> void:
	if fire:
		fx.play(name, at, 1, sc)
		_burst_embers(at, 4 if sc >= 0.55 else 2, clampf(sc, 0.44, 1.05))
		return
	objs.append({k = "pop", art = name, pos = at, f = 0, sc = sc})


## ---------------------------------------------------------------- each step
func _physics_process(dt: float) -> void:
	var tick := Engine.get_physics_frames()
	_fire_embers = _fire_embers.filter(func(ember): return tick - ember.tick < ember.life * 60.0)
	for shot in shots:
		_trail_fire_embers(shot, shot.get("visual_size", 1.0) * (1.25 if shot.big else 1.0))
		if "lava_drip" in shot.get("upgrades", []):
			_drip_lava(shot, dt)
	super(dt)
	if out:
		return
	for fire in fires:
		var rect: Rect2 = fire.rect
		var at := Vector2(rect.get_center().x, rect.end.y - 12.0)
		_rise_fire_ember(fire, at, rect.size.x * 0.45, 7, 0.76, 125.0)
	for e in held.keys():
		if not is_instance_valid(e) or e.dead:
			release(e)
			continue
		var h: Dictionary = held[e]
		h.t -= dt
		if h.at != null:
			e.position = h.at
		if h.t <= 0.0:
			release(e)
	for e in marks.keys():
		if not is_instance_valid(e):
			marks.erase(e)
	for o in objs.duplicate():
		big_now = o.get("big", false) or o.get("mult", false)   # a charged cast's shots and what they leave hit x big_mult
		var was := objs.size()
		seed_now = o.get("seed")                # and what it leaves behind
		var keep := _step(o, dt)
		if seed_now != null:
			for i in range(mini(was, objs.size()), objs.size()):
				objs[i].seed = seed_now
		seed_now = null
		if big_now:
			for i in range(mini(was, objs.size()), objs.size()):
				objs[i].mult = true
		big_now = false
		if not keep:
			objs.erase(o)
			if o.has("body") and is_instance_valid(o.body):
				o.body.queue_free()
	_stop_seeds()


func _drip_lava(s: Dictionary, dt: float) -> void:
	s.lava_cd -= dt
	if s.lava_cd > 0.0:
		return
	s.lava_cd = 0.15
	var floor := _fire_floor(s.pos)
	if floor < s.pos.y:
		floor = _fire_floor(Vector2(s.pos.x, floor + level.CELL))
	if not is_nan(floor):
		objs.append({k = "lava_drop", pos = s.pos, floor = floor, speed = 80.0, t = 3.0, seed = s.seed})


## Firewall and Ice Wall stop shots: a spitter's seed that enters one is spent there.
func _stop_seeds() -> void:
	var walls: Array = []
	for o in objs:
		if o.k == "firewall":
			walls.append({rect = Rect2(o.pos.x - o.w * 0.5, o.pos.y - o.h, o.w, o.h), fire = true})
		elif o.k == "icewall":
			walls.append({rect = o.rect, fire = false})
	if walls.is_empty():
		return
	for e in level.enemies:
		if is_instance_valid(e) and "seeds" in e:
			for sd in e.seeds:
				if sd.hit < 0:
					for w in walls:
						if w.rect.has_point(sd.s.position):
							sd.hit = 0
							if w.fire:
								_play_hit("flame_hit", sd.s.position, 0.55, true)
							note("shot_stopped")
							break


func _step(o: Dictionary, dt: float) -> bool:
	if _is_shot(o):
		return _step_shot(o, dt)
	var r := sr()
	if o.has("t"):
		o.t -= dt
	match o.k:
		"echo_flame":
			if o.t > 0.0:
				_rise_fire_ember(o, o.pos, 9.0, 5, 0.63, 92.0)
				return true
			shots.append(o.shot)
			_play_hit("flame_hit", o.pos, 0.42, true)
			note("echo_flame")
			return false
		"lava_drop":
			_rise_fire_ember(o, o.pos, 4.0, 6, 0.53, 70.0)
			o.speed += 1300.0 * dt
			o.pos.y = minf(o.floor, o.pos.y + o.speed * dt)
			if o.pos.y >= o.floor:
				objs.append({k = "lava_pool", pos = o.pos, t = 3.0 * spirit_duration_mult(), cd = 0.0, seed = o.seed})
				_play_hit("flame_hit", o.pos - Vector2(0, 6), 0.3, true)
				return false
			return o.t > 0.0
		"lava_pool":
			_rise_fire_ember(o, o.pos - Vector2(0, 9), 21.0, 10, 0.86, 108.0)
			o.cd -= dt
			if o.cd <= 0.0:
				o.cd = 0.35
				var pool := Rect2(o.pos - Vector2(26, 16), Vector2(52, 20))
				for e in alive():
					if pool.intersects(e.rect()):
						hurt(e, 2.0 * B1.cast_mult(false))
			return o.t > 0.0
		"clinging_fire":
			if not is_instance_valid(o.e) or o.e.dead or o.t <= 0.0:
				return false
			var bounds: Rect2 = o.e.rect()
			o.pos = bounds.position + bounds.size * o.grip
			_rise_fire_ember(o, o.pos - Vector2(0, 12), clampf(bounds.size.x * 0.21, 9.0, 28.0), 5, 0.95, 126.0)
			o.age += dt
			o.cd -= dt
			if o.cd <= 0.0:
				o.cd = 0.4
				hurt(o.e, 2.0 * B1.cast_mult(big_now))
				note("clinging_tick")
			return true
		"orbit_fire":
			var orbit := objs.filter(func(item): return item.k == "orbit_fire")
			var a := Engine.get_physics_frames() * 0.06 + TAU * orbit.find(o) / orbit.size()
			o.pos = player.position + Vector2(100.0 * cos(a), -75.0 + 62.0 * sin(a))
			if _ember_due(o, 4):
				var back := Vector2(70.0 * sin(a), -44.0 * cos(a) - 43.0)
				_add_ember(o.pos, back, 0.92, 0.50, 130.0)
			for e in alive():
				var id: int = e.get_instance_id()
				if e.rect().grow(18.0).has_point(o.pos) and o.t <= o.hits.get(id, o.life_total):
					o.hits[id] = o.t - 0.65
					hurt(e, num("orbit_dmg") * B1.cast_mult(big_now))
					_play_hit("flame_hit", o.pos, 0.45, true)
			return o.t > 0.0
		"pop":
			o.f += 1
			return o.f < int(_pack[o.art].n) * 2
		"zap", "line":
			return o.t > 0.0
		"late_burst":
			if o.t <= 0.0:
				hurt_around(o.pos, num("arrow_burst_r"), num("arrow_burst"))
				_play_hit("shadow_hit", o.pos, num("arrow_burst_r") / 60.0)
				note("shadow_burst")
				return false
			return true
		"thorn_in":
			if not is_instance_valid(o.e) or o.e.dead:
				return false
			if o.t <= 0.0:
				var at: Vector2 = o.e.rect().get_center() + o.off
				_play_hit("bloom_hit", at, (num("bloom_r") / 46.0) if r >= 3 else 0.5)
				var e = o.e
				if r >= 3:
					hurt_around(at, num("bloom_r"), num("thorn_dmg"), e)
				hurt(e, num("thorn_dmg"))
				if is_instance_valid(e) and not e.dead:
					thorns[e] = int(thorns.get(e, 1)) - 1
					if thorns[e] <= 0:
						thorns.erase(e)
				note("bloom")
				return false
			return true
		"leech":
			if not is_instance_valid(o.e) or o.e.dead:
				return false
			var d := num("leech_dps") * dt
			o.acc += d
			hurt(o.e, d)
			var per := 2.0 if r >= 3 else 3.0
			while o.acc >= per:
				o.acc -= per
				spell_heal(1.0)
			return o.t > 0.0 and is_instance_valid(o.e) and not o.e.dead
		"pinned":
			if is_instance_valid(o.e) and marks.has(o.e):
				marks[o.e]["pin"] = maxf(0.0, float(o.t))
			return o.t > 0.0
		"wheel":
			if o.get("impact", false):
				return _roll_impact_wheel(o, dt)
			if o.grounded or o.rolled > 0.0:
				var travel := num("wheel_speed") * dt
				o.pos.x += o.dir * travel
				o.rolled += travel
				o.spin = fposmod(o.get("spin", 0.0) + o.dir * travel / 35.0, TAU)
			var gy := _fire_floor(o.pos)
			if is_nan(gy):
				o.pos.y += 900.0 * dt
				o.grounded = false
			else:
				o.pos.y = minf(o.pos.y + 900.0 * dt, gy - 35.0)
				o.grounded = is_equal_approx(o.pos.y, gy - 35.0)
			if o.pos.y > level.bounds.end.y + 35.0:
				return false
			var box := Rect2(o.pos - Vector2(35, 35), Vector2(70, 70))
			if o.grounded:
				_cut_with_wheel(o)
				_shed_wheel_embers(o)
			var wall := solid_at(o.pos + Vector2(o.dir * 38.0, 0))
			if wall or o.t <= 0.0:
				if r >= 2 and not o.bounced and o.t > 0.0:
					_play_hit("flame_hit", o.pos + Vector2(o.dir * 32.0, 0), 0.7, true)
					o.bounced = true
					o.dir = -o.dir
					o.hit = alive().filter(func(e): return box.intersects(e.rect()))
					note("wheel_bounce")
					return true
				if r >= 3:
					hurt_around(o.pos, num("wheel_burst_r"), num("wheel_burst") * B1.cast_mult(big_now))
					_play_hit("flame_hit_big", o.pos, num("wheel_burst_r") / 100.0, true)
					note("wheel_burst")
				return false
			return true
		"wisp":
			if r >= 4 and not o.get("impact", false):    # the standalone Wisp follows her
				var want: Vector2 = player.position + Vector2(-player.facing * (50.0 + 40.0 * o.slot), -150.0 - 30.0 * o.slot)
				o.pos = o.pos.move_toward(want, 420.0 * dt)
			o.age += dt
			_rise_fire_ember(o, _wisp_hover(o) + Vector2(0, 7), 11.0, 5, 0.8, 90.0)
			o.cd -= dt
			if o.cd <= 0.0:
				var e = _wisp_target(o.pos)
				if e != null:
					o.cd = num("wisp_every")
					var to: Vector2 = e.rect().get_center()
					var origin := _wisp_hover(o)
					var aim: Vector2 = (to - origin).normalized()
					_play_hit("flame_hit", origin + aim * 16.0, 0.45, true)
					_shot("bolt_wisp", origin, aim * 900.0, 0.0, {art = "flame_shot", sc = 0.65, range = num("wisp_reach") + 60.0, burst = o.burst})
					note("wisp_shot")
			return o.t > 0.0
		"firewall":
			o.age += dt
			var flame_top: float = o.h * minf(1.0, o.age / 0.15)
			_rise_fire_ember(o, o.pos - Vector2(0, flame_top * 0.78), o.w * 0.47, 3, 1.2, 165.0)
			var wr := Rect2(o.pos.x - o.w * 0.5, o.pos.y - o.h, o.w, o.h)
			for e in alive():
				if wr.intersects(e.rect()):
					if not e in o.burnt:
						o.burnt.append(e)
						_fire_hit(o, e, num("firewall_dmg"), not o.get("impact", false))
						note("wall_burn")
					if r >= 3 and not o.get("impact", false) and is_instance_valid(e) and not e.dead:
						var away := signf(e.rect().get_center().x - o.pos.x)
						if away == 0.0:
							away = float(player.facing)
						if not held.has(e):
							objs.append({k = "shove", e = e, dir = Vector2(away, 0), left = num("firewall_throw"), heavy = false, lift = false, quiet = true})
							hold(e, 0.4)
							note("wall_throw")
			return o.t > 0.0
		"vine":
			o.cd -= dt
			if o.cd <= 0.0:
				var top: Vector2 = o.pos + Vector2(0, -80)
				var e = nearest(top, num("vine_reach") + 40.0)
				if e != null:
					o.cd = 1.0
					objs.append({k = "line", a = o.pos + Vector2(0, -130), b = e.rect().get_center(), t = 0.25, s = "bloom", lash = true})
					hurt(e, num("vine_dmg"))
					if r >= 4:
						hold(e, 1.0)
					note("lash")
			return o.t > 0.0
		"bud":
			o.f += 1
			if o.t <= 0.0:
				var rad := num("blossom_r") * (2.0 if r >= 2 else 1.0)
				var c: Vector2 = o.pos + Vector2(0, -40)
				hurt_around(c, rad, num("blossom_dmg"))
				_play_hit("bloom_hit", c, rad / 46.0)
				note("blossom_open")
				if r >= 3:
					objs.append({k = "petals", pos = o.pos, w = rad * 2.0, t = 3.0})
				o.opens -= 1
				if o.opens > 0:
					o.t = num("blossom_wait")
					o.f = 0
					return true
				return false
			return true
		"petals":
			var pr := Rect2(o.pos.x - o.w * 0.5, o.pos.y - 50.0, o.w, 52.0)
			for e in alive():
				if pr.intersects(e.rect()):
					hurt(e, num("petals_dps") * dt)
			return o.t > 0.0
		"shove":
			var e = o.e
			if not is_instance_valid(e) or e.dead:
				return false
			var stepx: float = minf(o.left, 700.0 * dt)
			var rc: Rect2 = e.rect()
			var lead := Vector2(rc.end.x + 4.0 if o.dir.x > 0 else rc.position.x - 4.0, rc.get_center().y)
			var gy0 := floor_y(Vector2(rc.get_center().x, rc.end.y - 10.0))
			var why := ""
			if o.dir.y != 0.0:
				e.position.y += o.dir.y * stepx
			elif solid_at(lead + Vector2(o.dir.x * stepx, 0)):
				why = "wall"
			else:
				e.position.x += o.dir.x * stepx
				for other in alive():
					if other != e and other.rect().intersects(e.rect()):
						why = "enemy"
				var gy1 := floor_y(Vector2(e.rect().get_center().x, e.rect().end.y - 10.0))
				if not is_air(e) and (is_nan(gy1) or gy1 - gy0 > 30.0):
					why = "ledge"
			o.left -= stepx
			if why != "" and r >= 2 and not o.heavy and not o.get("quiet", false):
				o.heavy = true
				hurt(e, num("gust_heavy"), false, true)
				_play_hit("wind_hit", e.rect().get_center(), 0.8)
				note("heavy_" + why)
			if why == "wall" or o.left <= 0.0 or (why == "ledge"):
				if o.lift and is_instance_valid(e) and not e.dead:
					objs.append({k = "lift", e = e, t = num("gust_lift"), y0 = e.position.y})
					hold(e, num("gust_lift"))
					note("lift")
				elif is_instance_valid(e):
					release(e)
				return false
			if held.has(e):
				held[e].t = maxf(held[e].t, 0.1)
			return true
		"lift":
			if not is_instance_valid(o.e) or o.e.dead:
				return false
			o.e.position.y = move_toward(o.e.position.y, o.y0 - 80.0, 300.0 * dt)
			if held.has(o.e):
				held[o.e].at = o.e.position
			return o.t > 0.0
		"twister":
			if r >= 4:                                  # it follows her
				o.dir = signf(player.position.x - o.pos.x) if absf(player.position.x - o.pos.x) > 40.0 else 0.0
			var nx: float = o.pos.x + o.dir * num("twister_speed") * dt
			if solid_at(Vector2(nx + o.dir * 40.0, o.pos.y - 30.0)):
				o.dir = -o.dir
			else:
				o.pos.x = nx
			var gy := floor_y(o.pos + Vector2(0, -30))
			if not is_nan(gy):
				o.pos.y = gy
			var box := Rect2(o.pos.x - 45.0, o.pos.y - 200.0, 90.0, 200.0)
			for e in alive():
				if not e in o.caught and box.intersects(e.rect()):
					o.caught.append(e)
					note("caught")
			var i := 0
			for e in o.caught.duplicate():
				if not is_instance_valid(e) or e.dead:
					o.caught.erase(e)
					continue
				var spin: float = Time.get_ticks_msec() * 0.006 + i * 2.1
				hold(e, 0.2, Vector2(o.pos.x + sin(spin) * 20.0, o.pos.y - 100.0 - 20.0 * i))
				i += 1
			if o.t <= 0.0:
				for e in o.caught:
					if r >= 3:                          # thrown at the nearest enemy when it ends
						var tg = nearest(e.rect().get_center(), INF, o.caught)
						if tg != null:
							hold(e, 3.0)
							_shot("thrown", e.rect().get_center(), (tg.rect().get_center() - e.rect().get_center()).normalized() * 900.0, 0.0, {art = "", what = e, range = 1500.0, hit = o.caught.duplicate()})
							note("throw")
							continue
					release(e)
				return false
			return true
		"eye":
			for e in alive():
				if e.rect().get_center().distance_to(o.pos) <= o.r and not e in o.caught:
					o.caught.append(e)
					o.from = maxf(float(o.get("from", 0.0)), e.rect().get_center().distance_to(o.pos))   # the farthest it pulled from
					note("pulled")
			for e in o.caught:
				if is_instance_valid(e) and not e.dead:
					var c: Vector2 = e.rect().get_center()
					var off: Vector2 = e.position - c
					var to: Vector2 = c.move_toward(o.pos, 600.0 * dt)
					if not is_air(e):
						to.y = c.y
						if solid_at(to + Vector2(signf(to.x - c.x) * 30.0, 0)):
							to = c
					hold(e, 0.1 + (o.hold if o.t <= dt else 0.0), to + off)
			if o.t <= 0.0:
				if o.burst:
					hurt_around(o.pos, num("eye_burst_r"), num("eye_burst"))
					_play_hit("wind_hit", o.pos, num("eye_burst_r") / 46.0)
					note("eye_burst")
				if o.hold > 0.0:
					note("eye_hold")
				return false
			return true
		"frost":
			var fr := Rect2(o.pos.x - o.w * 0.5, o.pos.y - 40.0, o.w, 42.0)
			for e in alive():
				if not e in o.done and not is_air(e) and fr.intersects(e.rect()):
					o.done.append(e)
					hold(e, num("frost_hold"))
					frozen_by_bloom[e] = true
					if r >= 3:
						marks[e] = marks.get(e, {})
						marks[e]["frost"] = true
					note("frozen")
			return o.t > 0.0
		"block":
			return o.t > 0.0
		"icewall":
			if r >= 3:
				for e in alive():
					if o.rect.grow(6.0).intersects(e.rect()) and float(o.cold.get(e, -9.0)) < o.t - 2.0:
						o.cold[e] = o.t
						hold(e, 1.0)
						note("wall_freeze")
			if o.get("broken", false):
				_shatter(o, signf(o.rect.get_center().x - player.position.x))
				note("wall_broken")
				return false
			if o.t <= 0.0:
				_shatter(o, 0.0)
				return false
			return true
		"cloud":
			if r >= 3:
				var e = nearest(o.pos, INF)
				if e != null:
					o.pos.x = move_toward(o.pos.x, e.rect().get_center().x, num("hail_drift") * dt)
					var gy := floor_y(Vector2(o.pos.x, o.gy - 20.0))
					if not is_nan(gy):
						o.gy = gy
			o.cd -= dt
			if o.cd <= 0.0 and o.t > 0.0:
				o.cd = num("hail_every")
				o.i += 1
				var x: float = o.pos.x + (fmod(o.i * 0.618, 1.0) - 0.5) * num("hail_w")
				var bigst: bool = r >= 4 and o.i % 3 == 0
				_shot("hail", Vector2(x, o.pos.y + 30.0), Vector2(0, 900), 0.0, {art = "hail_big" if bigst else "hail", sc = 1.0, big_stone = bigst, range = 900.0})
			return o.t > -0.4
		"owl":
			if o.dive == null:
				o.ph += dt * 3.0
				o.pos = player.position + Vector2(cos(o.ph) * 90.0, -110.0 + sin(o.ph) * 35.0)
				o.cd -= dt
				if o.cd <= 0.0:
					var e = nearest(o.pos, num("owl_reach"))
					if e != null:
						o.dive = e
						o.cd = num("owl_every")
			else:
				var e = o.dive
				if not is_instance_valid(e) or e.dead:
					o.dive = null
				else:
					o.pos = o.pos.move_toward(e.rect().get_center(), 1000.0 * dt)
					if e.rect().grow(10.0).has_point(o.pos):
						hurt(e, num("owl_dmg"))
						if r >= 3:
							hold(e, 1.0)
							note("owl_freeze")
						_play_hit("frost_hit", o.pos, 0.5)
						note("owl_dive")
						o.dive = null
			return o.t > 0.0
		"rain":
			if r >= 3:
				var e = nearest(o.pos + Vector2(0, -60), INF)
				if e != null:
					o.pos.x = move_toward(o.pos.x, e.rect().get_center().x, num("rain_follow") * dt)
			o.cd -= dt
			if o.cd <= 0.0 and o.t > 0.0:
				o.cd = num("rain_every")
				o.i += 1
				var x: float = o.pos.x + (fmod(o.i * 0.618, 1.0) - 0.5) * o.w
				_shot("rain_arrow", Vector2(x, o.pos.y - 560.0), Vector2(0, 1400), 0.0, {art = "arrow", sc = 0.75, range = 900.0})
			return o.t > -0.5
		"shade":
			o.cd -= dt
			o.scd -= dt
			if o.f >= 0:
				o.f += 1
				if o.f == 6:
					var e = nearest(o.pos + Vector2(0, -60), num("shade_reach") + 30.0)
					if e != null:
						hurt(e, num("shade_dmg"))
						_play_hit("shadow_hit", e.rect().get_center(), 0.5)
						note("shade_thrust")
				if o.f >= 17:
					o.f = -1
			elif o.cd <= 0.0:
				var e = nearest(o.pos + Vector2(0, -60), num("shade_reach"))
				if e != null:
					o.face = 1 if e.rect().get_center().x > o.pos.x else -1
					o.f = 0
					o.cd = num("shade_every")
			if r >= 4 and o.scd <= 0.0 and o.f < 0:
				var far = nearest(o.pos + Vector2(0, -60), num("shade_shot_reach"))
				if far != null:
					o.scd = num("shade_shot_every")
					var from: Vector2 = o.pos + Vector2(0, -80)
					o.face = 1 if far.rect().get_center().x > o.pos.x else -1
					_shot("shade_arrow", from, (far.rect().get_center() - from).normalized() * num("flat_speed"), 0.0, {art = "arrow", sc = 0.5, range = num("shade_shot_reach") + 80.0})
					note("shade_arrow")
			return o.t > 0.0
	return o.get("t", 0.0) > 0.0


## A Wisp skips targets behind solid terrain so it can protect the player from the next visible enemy.
func _wisp_target(at: Vector2) -> Variant:
	var target = null
	var closest := num("wisp_reach")
	for e in alive():
		var center: Vector2 = e.rect().get_center()
		var distance := at.distance_to(center)
		if distance >= closest:
			continue
		var steps := maxi(1, ceili(distance / 15.0))
		var blocked := false
		for i in range(1, steps + 1):
			if solid_at(at.lerp(center, float(i) / steps)):
				blocked = true
				break
		if not blocked:
			target = e
			closest = distance
	return target


func _shatter(o: Dictionary, away: float) -> void:
	var c: Rect2 = o.rect
	var dirs: Array = []
	if away == 0.0:
		dirs = [Vector2(-1, -0.3), Vector2(-1, 0.1), Vector2(1, -0.3), Vector2(1, 0.1)]
	else:
		dirs = [Vector2(away, -0.4), Vector2(away, -0.15), Vector2(away, 0.05), Vector2(away, 0.2)]
	for d in dirs:
		_shot("shard", c.get_center(), d.normalized() * 900.0, 0.0, {pierce = -1, range = num("shard_range")})
	_play_hit("frost_hit", c.get_center(), 0.9)
	note("shatter")


func _step_shot(s: Dictionary, dt: float) -> bool:
	s.life -= dt
	if s.life <= 0.0:
		return false
	if s.art == "flame_shot":
		_trail_fire_embers(s, s.sc, 5)
	var prev: Vector2 = s.pos
	match s.k:
		"thrown":
			if is_instance_valid(s.what) and not s.what.dead:
				hold(s.what, 0.2, s.pos + (s.what.position - s.what.rect().get_center()))
		"down":                                        # Thistledown: drift up, then find the nearest
			if s.seek > 0.0:
				s.seek -= dt
				s.vel *= 0.97
			else:
				var e = nearest(s.pos, num("down_seek"))
				if e != null:
					var want: Vector2 = (e.rect().get_center() - s.pos).normalized() * num("down_speed")
					s.vel = s.vel.lerp(want, minf(1.0, 4.0 * dt))
				elif s.wait > 0.0:
					s.wait -= dt
					s.vel *= 0.9
				else:
					s.vel = s.vel.lerp(Vector2(0, 60), 2.0 * dt)
		"sickle_hang":
			s.hang -= dt
			if s.hang <= 0.0:
				s.k = "sickle_back"
				s.hit = []
			_shot_enemies(s)
			return true
		"sickle_back":
			var to: Vector2 = player.position + Vector2(0, -90)
			s.vel = (to - s.pos).normalized() * num("sickle_speed")
			if s.pos.distance_to(to) < 30.0:
				return false
		"gust_back":
			var to: Vector2 = player.position + Vector2(0, -60)
			s.vel = (to - s.pos).normalized() * num("gust_speed")
			for e in s.get("drag", []):
				if is_instance_valid(e) and not e.dead:
					var c: Vector2 = e.rect().get_center()
					hold(e, 0.2, e.position + Vector2(s.pos.x - c.x, 0.0 if not is_air(e) else s.pos.y - c.y))
			if absf(s.pos.x - to.x) < 70.0:
				return false
	s.vel.y += float(s.g) * dt
	s.pos += s.vel * dt
	if s.k == "seed_firewall":
		if (s.vel.x > 0.0 and s.pos.x >= s.near_x) or (s.vel.x < 0.0 and s.pos.x <= s.near_x):
			s.pos.x = s.near_x
			s.vel.x = 0.0
		var support := _fire_floor(Vector2(s.pos.x, prev.y))
		if not is_nan(support) and s.pos.y >= support and prev.y <= support:
			_seed_lands(s, Vector2(s.pos.x, support))
			return false
	s.went += (s.pos - prev).length()
	if _shot_enemies(s):
		return false
	var p: Vector2 = s.pos
	if s.k in ["sickle_back", "gust_back"]:
		return true
	if s.k == "hail" or s.k == "rain_arrow":            # they fall through boughs onto the ground
		var gy := floor_y(prev, true)
		if not is_nan(gy) and p.y >= gy:
			if s.k == "hail" and s.get("big_stone", false):
				hurt_around(Vector2(p.x, gy - 10.0), 60.0, num("hail_big"))
				_play_hit("frost_hit", Vector2(p.x, gy - 10.0), 0.6)
				note("big_hail")
			return false
	var landed: bool = solid_at(p)
	if not landed and s.vel.y > 0.0 and s.g > 0.0:
		for l: Rect2 in level.ledges:
			if prev.y <= l.position.y and p.y >= l.position.y and p.x >= l.position.x and p.x <= l.end.x:
				landed = true
	if landed:
		var why := "wall" if solid_at(Vector2(p.x, prev.y)) and not solid_at(Vector2(prev.x, p.y)) else "ground"
		if s.g == 0.0 and why == "ground" and absf(s.vel.x) > absf(s.vel.y):
			why = "wall"
		return not _shot_stops(s, prev, why)
	if s.went >= float(s.range):
		return not _shot_stops(s, p, "range")
	return level.bounds.grow(600.0).has_point(p)


## True if the shot ends on an enemy.
func _shot_enemies(s: Dictionary) -> bool:
	var rad := 14.0 if s.k in ["hail", "rain_arrow"] else 18.0
	if s.k in ["gust", "gust_back"]:
		rad = 40.0
	if s.k.begins_with("sickle"):
		rad = 32.0
	for e in alive():
		if e in s.hit:
			continue
		if e.rect().grow(rad).has_point(s.pos):
			s.hit.append(e)
			if s.k == "hail":
				hurt(e, num("hail_dmg"))
				if s.get("big_stone", false):
					hurt_around(s.pos, 60.0, num("hail_big"), e)
					_play_hit("frost_hit", s.pos, 0.6)
					note("big_hail")
				return true
			if s.k == "rain_arrow":
				hurt(e, num("rain_dmg"))
				return true
			if _shot_meets(s, e):
				if s.big and not s.burst.done and s.k not in ["seed_wisp", "bolt_wisp", "ember"]:
					s.burst.done = true
					hurt_around(s.pos, n("big_reach_3", 140.0) if sr() >= 3 else n("big_reach", 70.0), n("big_damage", 20.0) / num("big_mult"))   # the charge's own burst: not multiplied again
					_play_hit(school() + "_hit" if school() != "rival" else "shadow_hit", s.pos, 1.2)
				return true
	return false


## ---------------------------------------------------------------- drawing
func frame(name: String, f: int) -> Texture2D:
	var arr: Array = _tex.get(name, [])
	if arr.is_empty():
		return null
	var index := posmod(f, arr.size()) if bool(_pack[name].loop) else clampi(f, 0, arr.size() - 1)
	if arr[index] == null:
		var im := Image.load_from_file("%s/%s/%03d.png" % [_spell_art_dir, name, index])
		im.generate_mipmaps()
		arr[index] = ImageTexture.create_from_image(im)
	return arr[index]


func blit(name: String, f: int, at: Vector2, sc := 1.0, rot := 0.0, flip := false, col := Color(1, 1, 1)) -> void:
	var tx := frame(name, f)
	if tx == null:
		return
	var e: Dictionary = _pack[name]
	draw_set_transform(at, rot, Vector2(-sc if flip else sc, sc))
	draw_texture_rect(tx, Rect2(-float(e.ax) * 0.5, -float(e.ay) * 0.5, float(e.w) * 0.5, float(e.h) * 0.5), false, col)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func razor_line(pts: PackedVector2Array, sch: String, w: float, a := 1.0) -> void:
	var c: Array = SCHEME[sch]
	draw_polyline(pts, Color(c[0], 0.9 * a), w, true)
	draw_polyline(pts, Color(c[1], a), w * 0.6, true)
	draw_polyline(pts, Color(c[2], a), maxf(1.0, w * 0.25), true)


func star4(at: Vector2, arm: float, sch: String, a := 1.0, rot := 0.35) -> void:
	var c: Color = SCHEME[sch][2]
	for k in 4:
		var d := Vector2.from_angle(rot + k * PI / 2.0)
		draw_colored_polygon(PackedVector2Array([at + d * arm, at + d.orthogonal() * arm * 0.12, at - d.orthogonal() * arm * 0.12]), Color(c, a))


func _draw_fireball(at: Vector2, velocity: Vector2, size: float, tick: int) -> void:
	var entry: Dictionary = fx.painted_fx.get("flame_shot", {})
	if entry.is_empty():
		draw_circle(at, 9.0 * size, SCHEME.fire[1])
		return
	var index := tick % int(entry.n)
	var texture: Texture2D = fx.frame_tex("flame_shot", index)
	if texture == null:
		return
	var left := velocity.x < 0.0
	draw_set_transform(at, velocity.angle() - (PI if left else 0.0), Vector2(-size if left else size, size))
	var frame_rect := Rect2(-float(entry.ax) * 0.5, -float(entry.ay) * 0.5, float(entry.w) * 0.5, float(entry.h) * 0.5)
	draw_texture_rect(texture, fx.part("flame_shot", index, frame_rect), false)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _measure_wheel_contact(paint: Image) -> void:
	# The furthest opaque paint at each angle gives the uneven rim its ground contact.
	var edges := PackedVector2Array()
	for y in range(0, paint.get_height(), 6):
		var left := -1
		var right := -1
		for x in range(0, paint.get_width(), 6):
			if paint.get_pixel(x, y).a >= 0.8:
				if left < 0:
					left = x
				right = x
		if left >= 0:
			edges.append(Vector2(left, y) - WHEEL_ART_AXLE)
			edges.append(Vector2(right, y) - WHEEL_ART_AXLE)
	_wheel_contact.resize(WHEEL_CONTACT_SAMPLES)
	for i in WHEEL_CONTACT_SAMPLES:
		var angle := TAU * i / WHEEL_CONTACT_SAMPLES
		var down := Vector2(sin(angle), cos(angle))
		for point in edges:
			_wheel_contact[i] = maxf(_wheel_contact[i], point.dot(down))


func _shed_wheel_embers(wheel: Dictionary) -> void:
	if _painted_fire_wheel == null:
		return
	var tick := Engine.get_physics_frames()
	if tick % 3 != 0:
		return
	var embers: Array = wheel.get("embers", [])
	while not embers.is_empty() and tick - embers[0].tick >= 38:
		embers.pop_front()
	var foot := _wheel_painted_foot(wheel.pos)
	for i in 2:
		var scatter := 0.5 + 0.5 * sin(tick * 1.41 + i * 2.08)
		var kick := 0.5 + 0.5 * sin(tick * 2.7 + i * 1.7)
		embers.append({tick = tick, life = 0.34 + 0.28 * scatter,
			pos = foot + Vector2(wheel.dir * (4.0 - 14.0 * scatter), -2.0),
			velocity = Vector2(-wheel.dir * (52.0 + 98.0 * scatter), -72.0 - 119.0 * kick),
			size = 1.6 + 1.8 * kick})
	wheel.embers = embers


func _wheel_painted_foot(center: Vector2) -> Vector2:
	var sink := float(T.v.get("feet_sink", 0.0)) if level.painted else 0.0
	return center + Vector2(0.0, 35.0 + sink)


func _ember_due(source: Dictionary, interval: int) -> bool:
	var tick := Engine.get_physics_frames()
	if tick < source.get("ember_next", 0):
		return false
	source.ember_next = tick + interval
	return true


func _add_ember(at: Vector2, velocity: Vector2, size: float, life: float, gravity: float) -> void:
	_fire_embers.append({tick = Engine.get_physics_frames(), pos = at, velocity = velocity,
		size = size * _ember_rng.randf_range(1.9, 3.6), life = life, gravity = gravity})


func _trail_fire_embers(shot: Dictionary, scale: float, interval := 3) -> void:
	if not _ember_due(shot, interval):
		return
	var aim: Vector2 = shot.vel.normalized()
	var side := aim.orthogonal()
	var at: Vector2 = shot.pos - aim * 12.0 * scale + side * _ember_rng.randf_range(-9.0, 9.0) * scale
	var drift := -aim * _ember_rng.randf_range(45.0, 115.0) + side * _ember_rng.randf_range(-52.0, 52.0)
	_add_ember(at, drift + Vector2(0, -28), scale, _ember_rng.randf_range(0.22, 0.40), 145.0)


func _rise_fire_ember(source: Dictionary, at: Vector2, width: float, interval: int, size: float, lift: float) -> void:
	if not _ember_due(source, interval):
		return
	var offset := Vector2(_ember_rng.randf_range(-width, width), _ember_rng.randf_range(-3.0, 6.0))
	var drift := Vector2(_ember_rng.randf_range(-42.0, 46.0), -lift * _ember_rng.randf_range(0.55, 1.25))
	_add_ember(at + offset, drift, size, _ember_rng.randf_range(0.34, 0.64), 140.0)


func _burst_embers(at: Vector2, count: int, size: float) -> void:
	for i in count:
		var angle := lerpf(-2.9, -0.24, (float(i) + _ember_rng.randf()) / count)
		var kick := Vector2.from_angle(angle) * _ember_rng.randf_range(85.0, 205.0) * (0.56 + size * 0.44)
		_add_ember(at, kick, size, _ember_rng.randf_range(0.24, 0.48), 235.0)


func _draw_fire_embers(embers: Array, tick: int, fade: float) -> void:
	for ember in embers:
		var age := (tick - int(ember.tick)) / 60.0
		if age >= ember.life:
			continue
		var heat := 1.0 - age / float(ember.life)
		var down := Vector2(0, ember.get("gravity", 230.0))
		var at: Vector2 = ember.pos + ember.velocity * age + down * (0.5 * age * age)
		var tail: Vector2 = (ember.velocity + down * age).normalized() * (2.0 + 7.0 * heat)
		var glow := Color(1.0, 0.21 + 0.31 * heat, 0.045, heat * fade)
		var core := Color(1.0, 0.60 + 0.34 * heat, 0.12 + 0.56 * heat, heat * fade)
		draw_line(at - tail, at, glow, ember.size * (0.85 + heat * 0.65), true)
		draw_line(at - tail * 0.42, at, core, ember.size * (0.55 + heat * 0.30), true)


func _draw_fire_wheel(wheel: Dictionary, tick: int) -> void:
	if _painted_fire_wheel == null:
		blit("wheel", int(wheel.rolled / 9.2), wheel.pos, 1.0, 0.0, wheel.dir < 0)
		return
	var center: Vector2 = wheel.pos
	var side: float = wheel.dir
	var fade := smoothstep(0.0, 0.22, wheel.t)
	var flicker := float(tick) / 60.0
	var angle: float = wheel.get("spin", 0.0)
	var scale := 0.075 * (1.0 + 0.016 * sin(flicker * 24.0))
	if wheel.get("impact", false) or wheel.get("grounded", false):
		var sample := angle * WHEEL_CONTACT_SAMPLES / TAU
		var index := floori(sample)
		var extent := lerpf(_wheel_contact[index % WHEEL_CONTACT_SAMPLES],
			_wheel_contact[(index + 1) % WHEEL_CONTACT_SAMPLES], sample - index)
		var foot := _wheel_painted_foot(center)
		center.y = foot.y - extent * scale + 2.0
		draw_set_transform(foot - Vector2(0.0, 1.0), 0.0, Vector2(1.0, 0.16))
		draw_circle(Vector2.ZERO, 23.0, Color(0.21, 0.055, 0.025, fade * 0.24), true, -1.0, true)
		draw_circle(Vector2.ZERO, 13.0, Color(1.0, 0.32, 0.045, fade * 0.44), true, -1.0, true)
	var surface := Rect2(-WHEEL_ART_AXLE, _painted_fire_wheel.get_size())
	draw_set_transform(center, angle, Vector2.ONE * scale)
	draw_texture_rect(_painted_fire_wheel, surface, false, Color(1.0, 1.0, 1.0, fade))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_draw_fire_embers(wheel.get("embers", []), tick, fade)
	for i in 3:
		var wave := sin(flicker * (18.0 + i * 2.4) + i * 1.8)
		var at := center + Vector2(side * (14.0 - i * 19.0 + 2.5 * wave), -29.0 + i * 4.0)
		var aim := Vector2(side * (0.50 + 0.14 * i), 0.84 + 0.11 * wave)
		var size := (0.10 + 0.05 * i + 0.04 * wave) * fade
		if size > 0.025:
			_draw_fireball(at, aim, size, tick + i * 3)


func draw_light_blade(blade: Dictionary) -> void:
	if frame("sickle", 3) == null:
		super(blade)
		return
	var direction: int = blade.dir
	blit("sickle", 3, blade.pos, 1.5, -2.0 * direction, direction < 0, Color("#eff8ff"))


func _draw() -> void:
	super()
	var tick := Engine.get_physics_frames()
	var sch := school()
	for o in objs:
		if _is_shot(o):
			var art: String = o.art
			if art == "" or art == "fire_seed" or art == "wind_seed" or art == "frost_seed":
				if art == "" :
					continue
				var c: Array = SCHEME[{fire_seed = "fire", wind_seed = "wind", frost_seed = "frost"}[art]]
				draw_circle(o.pos, 9.0 * o.sc, c[0])
				draw_circle(o.pos, 6.0 * o.sc, c[1])
				draw_circle(o.pos, 3.0 * o.sc, c[2])
				star4(o.pos, 16.0 * o.sc, {fire_seed = "fire", wind_seed = "wind", frost_seed = "frost"}[art], 0.9, tick * 0.2)
				continue
			if art == "flame_shot":
				_draw_fireball(o.pos, o.vel, o.sc, tick)
				continue
			if art == "wisp":
				blit("wisp", tick / 4, o.pos, o.sc)
				continue
			var v: Vector2 = o.vel if o.vel.length() > 1.0 else Vector2(1, 0)
			if art == "sickle":
				blit("sickle", tick / 2, o.pos, o.sc, 0.0, v.x < 0.0)
				continue
			var left2: bool = v.x < 0.0
			blit(art, tick / 3, o.pos, o.sc, v.angle() - (PI if left2 else 0.0), left2)
			continue
		match o.k:
			"pop":
				blit(o.art, o.f / 2, o.pos, o.sc)
			"orbit_fire":
				var age: float = o.life_total - o.t
				blit("orbit_fireball", floori(age * 15.0), o.pos, 1.0, age * 0.8)
			"echo_flame":
				var progress := 1.0 - clampf(o.t / ECHO_DELAY, 0.0, 1.0)
				blit("orbit_fireball", floori(progress * 8.0), o.pos, lerpf(0.26, 0.61, progress))
			"clinging_fire":
				if is_instance_valid(o.e) and not o.e.dead:
					var bounds: Rect2 = o.e.rect()
					var ignition := smoothstep(0.0, 0.16, o.age)
					var cooling := smoothstep(0.0, 0.32, o.t)
					var scale := clampf(bounds.size.x / 86.0, 0.78, 1.34) * lerpf(0.72, 1.0, ignition)
					blit("clinging_flame", floori(o.age * 18.0), o.pos, scale, 0.0, o.grip.x > 0.5,
						Color(1.0, 1.0, 1.0, lerpf(0.65, 1.0, ignition) * cooling))
			"lava_drop":
				fx._draw_frame_on(self, "flame_shot", tick % 12, o.pos, 1, 0.28)
			"lava_pool":
				var opacity := minf(1.0, o.t * 2.0)
				var pool_art := frame("firewall", tick + int(o.pos.x))
				draw_texture_rect(pool_art, Rect2(o.pos - Vector2(29, 18), Vector2(58, 22)), false,
					Color(1.0, 0.65, 0.35, opacity))
			"zap":
				razor_line(o.pts, "wind", 14.0, clampf(o.t / 0.45, 0.0, 1.0))
				star4(o.pts[o.pts.size() - 1], 44.0, "wind", clampf(o.t / 0.45, 0.0, 1.0))
			"line":
				var mid: Vector2 = (o.a + o.b) * 0.5 + Vector2(0, -50)
				var pts := PackedVector2Array()
				for i in 11:
					var u := i / 10.0
					pts.append(o.a.lerp(mid, u).lerp(mid.lerp(o.b, u), u))
				razor_line(pts, o.s, 12.0 if o.get("lash", false) else 4.0, clampf(o.t / 0.25, 0.0, 1.0))
				star4(o.b, 22.0, o.s, clampf(o.t / 0.25, 0.0, 1.0), tick * 0.3)
			"thorn_in":
				if is_instance_valid(o.e):
					var at: Vector2 = o.e.rect().get_center() + o.off
					blit("thorn", 0, at - o.dir * 6.0, 0.6, o.dir.angle() - (PI if o.dir.x < 0 else 0.0), o.dir.x < 0)
					star4(at, 8.0 + 10.0 * (1.0 - o.t / 2.0), "bloom", 0.8, tick * 0.1)
			"leech":
				if is_instance_valid(o.e):
					var at: Vector2 = o.e.rect().get_center()
					blit("leech", 0, at + Vector2(0, -10), 0.7)
					var pts := PackedVector2Array([at, at.lerp(player.position + Vector2(0, -80), 0.5) + Vector2(0, -40 + 6 * sin(tick * 0.2)), player.position + Vector2(0, -80)])
					razor_line(pts, "bloom", 2.0, 0.35 + 0.2 * sin(tick * 0.3))
			"pinned":
				if is_instance_valid(o.e):
					var rc: Rect2 = o.e.rect()
					blit("arrow", 0, Vector2(rc.get_center().x, rc.end.y - 6.0), 0.5, PI / 2 - 0.35, false)
					draw_line(Vector2(rc.position.x - 6, rc.end.y + 2), Vector2(rc.end.x + 6, rc.end.y + 2), Color(SCHEME.rival[0], 0.8), 6.0)
			"wheel":
				_draw_fire_wheel(o, tick)
			"wisp":
				var recoil := clampf((o.cd - num("wisp_every") + 0.16) / 0.16, 0.0, 1.0)
				blit("wisp_spirit", floori(o.age * 15.0), _wisp_hover(o), 0.98 + 0.14 * recoil)
			"firewall":
				# one row of painted flames, a 60 px tile each side by side, each moving by itself (fire_spell_fx.py),
				# drawn to its height, rising over 0.15 s
				var tiles := maxi(1, int(round(o.w / 60.0)))
				var k: float = o.h / 140.0 * minf(1.0, o.age / 0.15)        # its flames stand about 140 px in the painting
				var fe: Dictionary = _pack.firewall
				for i in tiles:
					var at := Vector2(o.pos.x + (i - (tiles - 1) * 0.5) * 60.0, o.pos.y)
					draw_set_transform(at, 0.0, Vector2(0.5 * (-1.0 if i % 2 == 1 else 1.0), k))
					draw_texture_rect(frame("firewall", tick + i * 17), Rect2(-float(fe.ax) * 0.5, -float(fe.ay) * 0.5, float(fe.w) * 0.5, float(fe.h) * 0.5), false, Color(1, 1, 1, clampf(o.t, 0.0, 1.0)))
				draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			"vine":
				blit("vine", tick / 4, o.pos, 1.0)
			"bud":
				blit("bud", int(float(o.f) / (num("blossom_wait") * 60.0) * 11.0), o.pos + Vector2(0, -40), 0.9)
			"petals":
				for i in int(o.w / 60.0):
					blit("petals", tick / 4 + i * 2, Vector2(o.pos.x - o.w * 0.5 + 30.0 + i * 60.0, o.pos.y), 1.0, 0.0, i % 2 == 1, Color(1, 1, 1, clampf(o.t, 0.0, 1.0)))
			"twister":
				blit("twister", tick / 2, o.pos + Vector2(0, -65), 1.0)
			"eye":
				blit("eye", tick / 2, o.pos, o.r / 200.0 * 1.0)
			"frost":
				for i in int(o.w / 60.0):
					blit("frost", tick / 4 + i * 3, Vector2(o.pos.x - o.w * 0.5 + 30.0 + i * 60.0, o.pos.y), 1.0, 0.0, i % 2 == 1, Color(1, 1, 1, clampf(o.t, 0.0, 1.0)))
			"block":
				var rc: Rect2 = o.rect
				draw_rect(rc, Color(SCHEME.frost[1], 0.75))
				draw_rect(rc, Color(SCHEME.frost[0], 0.9), false, 4.0)
				draw_line(rc.position + Vector2(8, 8), rc.position + Vector2(8, rc.size.y - 8), Color(SCHEME.frost[2], 0.9), 3.0)
				star4(rc.position + Vector2(rc.size.x - 10, 10), 14.0, "frost", 0.9, tick * 0.05)
			"icewall":
				var rc: Rect2 = o.rect
				blit("icewall", tick / 6, Vector2(rc.get_center().x, rc.end.y), rc.size.y / 120.0)
			"cloud":
				blit("cloud", tick / 4, o.pos, 0.9, 0.0, false, Color(1, 1, 1, clampf(o.t + 0.4, 0.0, 1.0)))
			"owl":
				var dv = o.dive
				blit("owl", tick / 3, o.pos, 0.8, 0.0, dv != null and is_instance_valid(dv) and dv.rect().get_center().x < o.pos.x)
			"rain":
				var c: Array = SCHEME.rival
				draw_line(Vector2(o.pos.x - o.w * 0.5, o.pos.y + 2), Vector2(o.pos.x + o.w * 0.5, o.pos.y + 2), Color(c[1], 0.5), 4.0)
			"shade":
				var cell: Dictionary = _rival.cell
				var w := float(cell.w)
				var h := float(cell.h)
				var tx: Texture2D = _rival.thrust[clampi(o.f, 0, 16)] if o.f >= 0 else _rival.stand[(tick / 3) % _rival.stand.size()]
				var a := clampf(o.t, 0.0, 1.0)
				draw_set_transform(o.pos, 0.0, Vector2(o.face, 1))
				draw_texture_rect(tx, Rect2(-w * 0.5, -h * (1.0 - float(cell.foot)), w, h), false, Color(0.32, 0.16, 0.6, 0.82 * a))
				draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_draw_fire_embers(_fire_embers, tick, 1.0)
	for e in held:                                    # what is held: a ring of the spell's colour at its feet
		if is_instance_valid(e) and not e.dead and sch != "fire" and held[e].get("draw_marker", true):
			var rc: Rect2 = e.rect()
			var c: Array = SCHEME[sch]
			draw_arc(Vector2(rc.get_center().x, rc.end.y - 4.0), rc.size.x * 0.6, 0, TAU, 24, Color(c[1], 0.7), 3.0)
			if sch == "frost":
				draw_rect(rc, Color(SCHEME.frost[1], 0.35))
