extends Node2D
## Biome 1 (2026-11-16): draws a painted room from the level painter's build (levels/rooms/<room>/build/manifest.json)
## behind and over the greybox collision, live, following the greybox camera. A light copy of the stacking in
## levels/scenes/level_run.gd: sky, far and mid strips in parallax, the great trees, the play plane, thorn beds, vines
## and gates, and the play plane's sway: the wind, and plants pushed aside as she passes (2026-11-23, level_run.gd's
## springs; shaders/biome1_sway_mask.gdshader is its sway_mask). Left out for now: grass bands, plants, mist, fog,
## fore scatter. The tutorial places fireflies behind the play plane.
## The greybox's own blocks are hidden by main.gd when this loads, so what she stands on is what is painted (the
## build fits every top onto the collision).

var man := {}
var _layer_noise: NoiseTexture2D = null   ## biome1: shared by the far layers' movement
var dir_build := ""
var level_w := 1920.0
var level_h := 1080.0
var base_y := 540.0
var look := {}
var holders: Array = []          ## [node, factor, up_down]
var vines: Array = []            ## [{s: Sprite2D, x, top: the greybox vine's top (px), up, a, w}]
var brambles: Array = []         ## [{s: Sprite2D, x: the column's left (px)}]: hidden once the greybox's column breaks
const BEND_CELL := 30.0          ## the push-aside grid, as level_run.gd's
const BEND_SPRING := 150.0
const BEND_DAMP := 5.5
const BEND_SHOVE := 1.2       ## biome1: 3.0 and 34 smeared thin petals into streaks (Justin, 2026-11-23)
const BEND_MAX := 10.0
var bend_w := 0
var bend_h := 0
var bend_pos := PackedFloat32Array()
var bend_vel := PackedFloat32Array()
var bending := {}
var bend_tex: ImageTexture
var last_x := 0.0
var player                       ## set by main.gd, so the vine she holds turns to her hands
var _cache := {}
var friends: Array = []          ## biome1: a friend's painting standing in its room {s, x, y: its feet, met 0..1}
var water_mats: Array = []       ## biome1: each pool's pictures {m, x, w, y: its still surface}; the level art chat's _water_step
var water_rings := {}
var splashes: Array = []
var splash_next := 0
var was_wet := false
var clock := 0.0


## The build folder for a greybox room, or "" when that room has not been painted.
static func build_dir(room: String) -> String:
	var root := ProjectSettings.globalize_path("res://").path_join("../levels/rooms")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--painted-root="):
			root = a.substr(15)
	var d := root.path_join(room).path_join("build") + "/"
	return d if FileAccess.file_exists(d + "sky.png") or FileAccess.file_exists(d + "backdrop.png") else ""   # biome1: a friend room has a backdrop in place of a sky


func load_room(dir: String) -> void:
	dir_build = dir
	man = JSON.parse_string(FileAccess.get_file_as_string(dir_build + "manifest.json"))
	level_w = float(man["size"][0])
	level_h = float(man["size"][1])
	base_y = level_h - 540.0
	look = man.get("look", {})
	var back_layer := Node2D.new()            # everything behind the greybox's z (the level is -2)
	back_layer.z_index = -20
	back_layer.z_as_relative = false
	add_child(back_layer)
	var front_layer := Node2D.new()           # the play plane: over the hidden blocks, under her and the enemies
	front_layer.z_index = -1
	front_layer.z_as_relative = false
	add_child(front_layer)

	if man["layers"].has("backdrop"):         # biome1 (2026-11-25): a friend's room, one painting at the room's own place, never slid or scaled
		var bd := _sprite("backdrop.png", back_layer)
		bd.modulate = _lc("sky_tint")
	else:
		var sky := _holder(back_layer, 0.03, _lf("sky_v", 0.02))
		var s := _sprite("sky.png", sky)
		var sp := _span(0.03)
		s.scale = Vector2(maxf(1.14, (sp.y - sp.x + 80.0) / float(s.texture.get_width())), 1.14)
		s.position = Vector2(sp.x - 40.0, -80.0)
		s.modulate = _lc("sky_tint")
		if str(man.get("biome", "")) not in ["summer_oak", "autumn", "winter"]:     # the oak wood's sky picture is the wood itself; Autumn's and Winter's have ridges
			s.material = _layer_anim(0, s.texture, 5.0)     # biome1 (2026-11-27): the clouds churn slowly
		_strip(back_layer, ["far.png"], 0.16, _lf("far_scale", 1.0), _lf("far_y", 0.0), _lc("far_tint"), 0.07, _lf("far_v", 0.06))
		if look.has("hills"):   # Summer (2026-11-30): a strip between the far one and the middle ones, for a room that asks for it
			_strip(back_layer, ["hills.png"], float(look.hills.factor), 1.0, float(look.hills.y), Color.WHITE, 0.07, float(look.hills.v), false)
		_strip(back_layer, ["mid_a.png", "mid_b.png"], 0.45, _lf("mid_scale", 1.0), _lf("mid_y", 0.0), _lc("mid_tint"), 0.07, _lf("mid_v", 0.18), bool(look.get("mid_flip", true)))
	for layer in ["back_far", "back"]:
		if man["layers"].has(layer):
			for pc in _pieces_of(layer):
				var b := _sprite(pc["file"], back_layer)
				b.position = Vector2(float(pc["pos"][0]), float(pc["pos"][1]))
				b.modulate = _lc("back_tint")
				if layer == "back" and man.get("biome", "") == "summer_oak":      # its climbed trees: she stands on their boughs
					var bm := ShaderMaterial.new()
					bm.shader = load("res://shaders/tree_shade.gdshader")
					bm.set_shader_parameter("origin", b.position)
					bm.set_shader_parameter("tex_size", Vector2(float(pc["size"][0]), float(pc["size"][1])))
					b.material = bm
					shade_mats.append(bm)
	if look.has("fireflies"):
		preload("res://scripts/forest_fireflies.gd").plant(back_layer, look.fireflies)
	bend_w = int(ceil(level_w / BEND_CELL))
	bend_h = int(ceil(level_h / BEND_CELL))
	bend_pos.resize(bend_w * bend_h)
	bend_vel.resize(bend_w * bend_h)
	bend_tex = ImageTexture.create_from_image(Image.create_from_data(bend_w, bend_h, false, Image.FORMAT_RF, bend_pos.to_byte_array()))
	var sway := load("res://shaders/biome1_sway_mask.gdshader")
	# the grid: the lines with no space (a header line has; a map is written with "---" before its grid or without)
	var grid: Array = Array(FileAccess.get_file_as_string(dir_build + "map.txt").split(String.chr(10), false)).filter(func(l): return not " " in l and not l.begins_with("---") and not l.begins_with(";"))
	var solid_img := Image.create(grid[0].length(), grid.size(), false, Image.FORMAT_L8)
	for r in grid.size():
		for c in String(grid[r]).length():
			if String(grid[r])[c] == "#":
				solid_img.set_pixel(c, r, Color.WHITE)
	var solid_tex := ImageTexture.create_from_image(solid_img)
	# biome1 (2026-11-24): the level art chat's living water (its levels/scenes/level_run.gd _water_sprite): each pool
	# whole behind the play plane, and thin over her between its banks
	var over_layer := Node2D.new()
	over_layer.z_index = 5
	over_layer.z_as_relative = false
	add_child(over_layer)
	for wt in man.get("water", []):
		_water_sprite(wt, 1.0, false, front_layer)
		_water_sprite(wt, _lf("water_over", 0.5), true, over_layer)
	if not man.get("water", []).is_empty() or man.get("flood", false):   # drops thrown up where she breaks the surface
		var drop := Gradient.new()
		drop.set_color(0, Color(1, 1, 1, 0.95))
		drop.set_color(1, Color(1, 1, 1, 0.0))
		var dtx := GradientTexture2D.new()
		dtx.gradient = drop
		dtx.fill = GradientTexture2D.FILL_RADIAL
		dtx.fill_from = Vector2(0.5, 0.5)
		dtx.fill_to = Vector2(1.0, 0.5)
		dtx.width = 16
		dtx.height = 16
		var dfade := Gradient.new()
		dfade.set_color(0, Color(1, 1, 1, 1))
		dfade.set_color(1, Color(1, 1, 1, 0))
		for n_sp in 3:
			var spl := CPUParticles2D.new()
			spl.texture = dtx
			spl.one_shot = true
			spl.emitting = false
			spl.explosiveness = 0.92
			spl.amount = 26
			spl.lifetime = 0.75
			spl.direction = Vector2(0, -1)
			spl.spread = 38.0
			spl.gravity = Vector2(0, 1500)
			spl.initial_velocity_min = 220.0
			spl.initial_velocity_max = 560.0
			spl.scale_amount_min = 0.35
			spl.scale_amount_max = 0.8
			spl.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
			spl.emission_rect_extents = Vector2(26, 2)
			spl.color = _lc("water_drops") if look.has("water_drops") else Color(0.9, 0.97, 1.0, 0.9)
			spl.color_ramp = dfade
			over_layer.add_child(spl)
			splashes.append(spl)
	for pc in _pieces_of("play"):
		var play := _sprite(pc["file"], front_layer)
		var pm := ShaderMaterial.new()
		pm.shader = sway
		pm.set_shader_parameter("weight", _tex(pc["sway"]))
		pm.set_shader_parameter("layer_size", Vector2(level_w, level_h))
		pm.set_shader_parameter("origin", Vector2(float(pc["pos"][0]), float(pc["pos"][1])))
		pm.set_shader_parameter("tex_size", Vector2(float(pc["size"][0]), float(pc["size"][1])))
		pm.set_shader_parameter("bend", bend_tex)
		pm.set_shader_parameter("amplitude", 3.5)    # biome1: 7 stretched the bough blossoms
		pm.set_shader_parameter("solid", solid_tex)
		pm.set_shader_parameter("grid_px", Vector2(grid[0].length(), grid.size()) * 60.0)
		pm.set_shader_parameter("fill_solid", bool(man.get("fill_rock", true)))   # biome1: a room painted whole is not filled square
		play.material = pm
		shade_mats.append(pm)
		var at := Vector2(float(pc["pos"][0]), float(pc["pos"][1]))
		var sz := Vector2(float(pc["size"][0]), float(pc["size"][1]))
		var own := Rect2(float(pc["rect"][0]), float(pc["rect"][1]), float(pc["rect"][2]), float(pc["rect"][3]))
		play.position = own.position
		if own.position != at or own.size != sz:
			play.region_enabled = true
			play.region_rect = Rect2(own.position - at, own.size)
		play.modulate = _lc("play_tint")
	for th in man.get("thorns", []):
		var t := _sprite(th["file"], front_layer)
		t.position = Vector2(float(th["pos"][0]), float(th["pos"][1]))
		t.modulate = _lc("thorns_tint")
	for b in man.get("brambles", []):
		var bs := _sprite(b["file"], front_layer)
		bs.position = Vector2(float(b["pos"][0]), float(b["pos"][1]))
		bs.modulate = _lc("brambles_tint")
		brambles.append({s = bs, x = float(b["col"]) * 60.0})
	for pr in man.get("props", []):
		var ps := _sprite(pr["file"], front_layer)
		if String(pr.get("kind", "")) == "vine":  # turns about its top, as level_run.gd's; drawn over the greybox's line
			ps.offset = Vector2(-float(pr["size"][0]) * 0.5, 0.0)
			ps.position = Vector2(float(pr["pos"][0]) + float(pr["size"][0]) * 0.5, float(pr["pos"][1]))
			ps.z_index = 1
			vines.append({s = ps, x = ps.position.x, top = ps.position.y + float(pr.get("up", 0.0)),
					up = float(pr.get("up", 0.0)), a = 0.0, w = 0.0, r = 278.0})
			continue
		ps.position = Vector2(float(pr["pos"][0]), float(pr["pos"][1]))
		ps.modulate = _lc("props_tint")
		if String(pr.get("kind", "")) == "friend":   # breathes, faces her and hops when she comes near (level_run.gd's friend_props)
			ps.offset = Vector2(-float(pr["size"][0]) * 0.5, -float(pr["size"][1]))
			ps.position += Vector2(float(pr["size"][0]) * 0.5, float(pr["size"][1]))
			var fgain := float(look.get("friend_room", {}).get("gain", 1.0))
			ps.modulate = Color(fgain, fgain, fgain)
			ps.z_index = 1
			friends.append({s = ps, x = ps.position.x, y = ps.position.y, met = 0.0})
	if man.get("biome", "") in ["summer", "summer_oak"]:
		var drift := preload("res://scripts/summer_drift.gd").new()
		drift.setup(man.biome == "summer_oak", str(man.get("level", "")).hash())
		drift.z_index = -3  # behind the ground, water, enemies and the runner
		add_child(drift)
	RenderingServer.set_default_clear_color(_lc("sky_tint") * Color(0.62, 0.7, 0.82))
	set_process(true)


## The painted vines, for main.gd to hand to the greybox's props (the picture of each, by its top cell).
func vine_props() -> Array:
	var out: Array = []
	for pr in man.get("props", []):
		if String(pr.get("kind", "")) == "vine":
			out.append({tex = _tex(pr["file"]), pos = Vector2(float(pr["pos"][0]), float(pr["pos"][1])),
					size = Vector2(float(pr["size"][0]), float(pr["size"][1])), cells = pr.get("cells", [])})
	return out


## Ground shadows (Justin, 2026-11-30: "A: ground shadow"), hers and those of the enemies nearest her, on the ground's
## own paint where a line down from the feet meets it. Spring's sun is low at the left, so they fall long to the right;
## elsewhere they are short and underneath. Off the ground they shrink and fade.
var shade_mats: Array = []
const SHADE_FADE := 420.0        ## px over the ground at which it is gone
## Painted bodies, across, where the box also holds leaves, arms, wings or a shield (the rest: the box and 10 px).
const SHADE_WIDE := {long = 84.0, knight = 120.0, sunflower = 90.0, spitter = 90.0, locust = 80.0}

## body: how wide and how tall it is painted. Justin, 2026-12-01: "proportional to their bodies".
func _shade_add(out: Array, at: Vector2, body: Vector2, floor_n: Vector2) -> void:
	var n := floor_n
	var up := 0.0
	if n == Vector2.ZERO:
		var q := PhysicsRayQueryParameters2D.create(at - Vector2(0, 8), at + Vector2(0, SHADE_FADE), 1)
		var r: Dictionary = player.get_world_2d().direct_space_state.intersect_ray(q)
		if r.is_empty() or r.normal.y > -0.3 or (r.collider is CharacterBody2D):
			return
		up = maxf(0.0, r.position.y - at.y)
		at = r.position
		n = r.normal
	var f := clampf(1.0 - up / SHADE_FADE, 0.0, 1.0)
	var half := body.x * 0.5 * lerpf(0.6, 1.0, f)
	var cast := body.y * 0.6 * f if str(man.get("biome", "")) == "spring" else 0.0
	out.append([Vector3(at.x, at.y + float(T.v.get("feet_sink", 0.0)), f), Vector2(-n.y, n.x),
			Vector4(half, cast, clampf(1.0 - up / 60.0, 0.0, 1.0), clampf(5.0 + half * 0.22, 8.0, 30.0))])


func _shade_step() -> void:
	var all := []
	if not player.in_water:
		_shade_add(all, player.global_position, Vector2(62, 136), player.get_floor_normal() if player.is_on_floor() else Vector2.ZERO)
	var near := []
	for e in player.level.enemies:
		if is_instance_valid(e) and e.has_method("shade") and not e.dead:   # the briar stag: under the body it shows this step (Justin: "his shadow isn't under him during the turns")
			var sh: Array = e.shade()
			near.append([absf(sh[0].x - player.position.x), sh[0], sh[1]])
		elif is_instance_valid(e) and "bx" in e:      # the harvest giant, until it falls
			if e.stage < 3:
				near.append([0.0, Vector2(e.bx, e.fy), Vector2(460, 600)])
		elif is_instance_valid(e) and not e.dead:
			var b: Rect2 = e.rect()
			var d := absf(b.get_center().x - player.position.x)
			if b.has_area() and b.size.x < 320.0 and d < 1300.0:
				near.append([d, Vector2(b.get_center().x, b.end.y), Vector2(SHADE_WIDE.get(str(e.get("kind")), b.size.x + 10.0), b.size.y)])
	near.sort_custom(func(a, b): return a[0] < b[0])
	for e in near:
		if all.size() == 8:
			break
		_shade_add(all, e[1], e[2], Vector2.ZERO)
	var got := all.size()
	while all.size() < 8:
		all.append([Vector3.ZERO, Vector2.RIGHT, Vector4.ONE])
	var positions := PackedVector3Array(all.map(func(a): return a[0]))
	var axes := PackedVector2Array(all.map(func(a): return a[1]))
	var sizes := PackedVector4Array(all.map(func(a): return a[2]))
	for m: ShaderMaterial in shade_mats:
		m.set_shader_parameter("shade_n", got)
		m.set_shader_parameter("shade_at", positions)
		m.set_shader_parameter("shade_along", axes)
		m.set_shader_parameter("shade_size", sizes)


func _process(_d: float) -> void:
	if player != null and not shade_mats.is_empty():
		_shade_step()
	if player != null and not friends.is_empty():
		_friends_step(_d)
	if player != null and not water_mats.is_empty():
		_water_step(_d)
	var cam := get_viewport().get_camera_2d()
	if cam == null:
		return
	var c := cam.get_screen_center_position()
	_vines_step(_d)
	if player != null:
		_bend_step(_d)
		for b in brambles:      # 2026-11-24, Justin: "briar in the tutorial doesn't go away when destroyed"
			if b.s.visible and not player.level.brambles.any(func(g): return absf(g.rect.position.x - b.x) < 1.0):
				b.s.visible = false
	for h in holders:
		h[0].position.x = c.x * (1.0 - h[1])
		h[0].position.y = (base_y - 540.0) + (c.y - base_y) * (1.0 - h[2])


func _pieces_of(layer: String) -> Array:
	var l: Dictionary = man["layers"][layer]
	if l.has("pieces"):
		return l["pieces"]
	return [{"file": l["file"], "pos": [0, 0], "size": l["size"], "rect": [0, 0, l["size"][0], l["size"][1]]}]


func _tex(file: String) -> ImageTexture:
	if not _cache.has(file):
		var compact: String = man.get("compact_textures", {}).get(file, "")
		var img: Image
		if compact != "" and FileAccess.file_exists(dir_build + compact):
			if compact.ends_with(".dds"):
				if RenderingServer.has_os_feature("s3tc"):
					var encoded := Image.new()
					if encoded.load_dds_from_buffer(FileAccess.get_file_as_bytes(dir_build + compact)) == OK:
						img = encoded
			else:
				img = Image.load_from_file(dir_build + compact)
		if img == null:
			img = Image.load_from_file(dir_build + file)
		_cache[file] = ImageTexture.create_from_image(img)
	return _cache[file]


func _friends_step(dt: float) -> void:
	clock += dt if water_mats.is_empty() else 0.0     # (the water's step keeps the clock where there is water)
	var pos: Vector2 = player.position
	for fp in friends:
		var near: bool = absf(fp.x - pos.x) < 150.0 and absf(fp.y - pos.y) < 150.0
		fp.met = move_toward(fp.met, 1.0 if near else 0.0, dt * 3.0)
		var breath := sin(clock * 2.4)
		var fsq: float = 1.0 + 0.035 * breath + 0.05 * fp.met * sin(clock * 14.0)
		var fs: Sprite2D = fp.s
		fs.scale = Vector2((2.0 - fsq) * (-1.0 if pos.x > fp.x + 8.0 else 1.0), fsq)
		fs.position = Vector2(fp.x, fp.y - absf(sin(clock * 7.0)) * 16.0 * fp.met)
		fs.rotation = 0.03 * sin(clock * 1.3) * (1.0 - fp.met)


func _water_sprite(wt: Dictionary, strength: float, over: bool, parent: Node) -> void:
	var s := _sprite(wt["file"], parent)
	s.centered = false
	s.position = Vector2(float(wt["pos"][0]), float(wt["pos"][1]))
	var bank := float(wt.get("bank", 0))
	if over:
		s.region_enabled = true
		s.region_rect = Rect2(bank, 0, float(wt["size"][0]) - 2.0 * bank, float(wt["size"][1]))
		s.position.x += bank
	s.modulate = _lc("water_tint") if look.has("water_tint") else Color(1, 1, 1)
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/level_water.gdshader")
	m.set_shader_parameter("size", Vector2(float(wt["size"][0]), float(wt["size"][1])))
	m.set_shader_parameter("strength", strength)
	m.set_shader_parameter("top", float(wt.get("top", 10)))
	m.set_shader_parameter("phase", float(wt["pos"][0]) * 0.01)
	s.material = m
	water_mats.append({m = m, x = float(wt["pos"][0]), w = float(wt["size"][0]), y = float(wt["pos"][1]) + float(wt.get("top", 10))})


## The level art chat's _water_step (levels/scenes/level_run.gd, 2026-11-24): the shader's clock, her wake while she
## swims at the surface, and a ring and a splash where she goes in or comes out.
func _water_step(dt: float) -> void:
	clock += dt
	var pos: Vector2 = player.position
	var wet: bool = player.in_water
	for wm in water_mats:
		var m: ShaderMaterial = wm.m
		m.set_shader_parameter("now", clock)
		var over: bool = pos.x > wm.x - 60.0 and pos.x < wm.x + wm.w + 60.0
		var at_top: bool = wet and over and pos.y - 150.0 < wm.y and pos.y > wm.y
		m.set_shader_parameter("wake", Vector2(pos.x - wm.x, clampf(absf(player.velocity.x) / 220.0, 0.25, 1.0) if at_top else 0.0))
		if wet != was_wet and over:
			var hard := clampf(maxf(absf(player.velocity.y), absf(player.velocity.x) * 0.6) / 520.0, 0.45, 1.5)
			var key: float = wm.x
			if not water_rings.has(key):
				var v0 := PackedVector3Array()
				v0.resize(4)
				water_rings[key] = {v = v0, n = 0, at = -1.0}
			var ring: Dictionary = water_rings[key]
			if ring.at != clock:             # the pool is drawn twice: one ring and one splash for the two
				ring.at = clock
				var v: PackedVector3Array = ring.v
				v[int(ring.n) % 4] = Vector3(pos.x - key, clock, hard)
				ring.v = v
				ring.n = int(ring.n) + 1
				var sp: CPUParticles2D = splashes[splash_next % splashes.size()]
				splash_next += 1
				sp.position = Vector2(pos.x, wm.y)
				sp.amount = int(16.0 + 14.0 * hard)
				sp.initial_velocity_max = 380.0 + 240.0 * hard
				sp.restart()
				sp.emitting = true
			m.set_shader_parameter("ripples", ring.v)
		elif water_rings.has(wm.x):
			m.set_shader_parameter("ripples", water_rings[wm.x].v)
	was_wet = wet


func _sprite(file: String, parent: Node) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = _tex(file)
	s.centered = false
	parent.add_child(s)
	return s


func _holder(parent: Node, factor: float, up_down: float) -> Node2D:
	var h := Node2D.new()
	parent.add_child(h)
	holders.append([h, factor, up_down])
	return h


func _span(factor: float) -> Vector2:
	return Vector2(factor * 960.0 - 960.0, factor * (level_w - 960.0) + 960.0)


func _strip(parent: Node, files: Array, factor: float, scale_by: float, y: float, tint: Color, overlap: float, up_down: float, flip := true) -> void:
	files = files.filter(func(f): return FileAccess.file_exists(dir_build + f))   # a build still being painted may lack one (b1_roots' mid_b, 2026-11-24)
	if files.is_empty():
		return
	var h := _holder(parent, factor, up_down)
	var span := _span(factor)
	var x := span.x - 120.0
	var i := 0
	while x < span.y + 120.0:
		var s := _sprite(files[i % files.size()], h)
		s.scale = Vector2(scale_by, scale_by)
		s.position = Vector2(x, y)
		s.modulate = tint
		s.flip_h = flip and (i / files.size()) % 2 == 1   # look's "mid_flip": false where mirrored strokes would meet in a V
		# Summer's strips have no blossom (Justin, 2026-12-01: the sway "doesn't make sense for stone, wood, or anything solid")
		if str(man.get("biome", "")) not in ["spring_under", "autumn", "winter"] and not str(man.get("biome", "")).begins_with("summer"):   # under the roots nothing behind moves (Justin, 2026-11-27: "the roots in the under root should not be")
			s.material = _layer_anim(1, s.texture, 4.0 if factor > 0.3 else 2.5)
		x += s.texture.get_width() * scale_by * (1.0 - overlap)
		i += 1


## biome1 (2026-11-27): the far layers' slow movement (shaders/anim_layer.gdshader), one material a picture
func _layer_anim(mode: int, tex: Texture2D, amp: float) -> ShaderMaterial:
	if _layer_noise == null:
		_layer_noise = NoiseTexture2D.new()
		_layer_noise.seamless = true
		_layer_noise.noise = FastNoiseLite.new()
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/anim_layer.gdshader")
	m.set_shader_parameter("n", _layer_noise)
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("tex_px", tex.get_size())
	m.set_shader_parameter("amp", amp)
	return m


func _lf(name: String, dflt: float) -> float:
	return float(look.get(name, dflt))


func _lc(name: String) -> Color:
	var v = look.get(name, [1, 1, 1, 1])
	return Color(float(v[0]), float(v[1]), float(v[2]), float(v[3]) if v.size() > 3 else 1.0)


## The vine she hangs from turns to her hands; one let go swings on by itself and settles (level_run.gd's rule).
func _vines_step(dt: float) -> void:
	for vp in vines:
		var held := false
		var r: float = vp.r
		if player != null and player.vine >= 0:
			var hands: Vector2 = player.vine_grip()   # 2026-11-28: from the vine itself (from her point plus a fixed offset it wobbled with her frames)
			var top := Vector2(float(vp.x), float(vp.top))
			if absf(hands.x - top.x) < 700.0 and absf(player.level.vines[player.vine].x - float(vp.x)) < 40.0:
				held = true
				var d := hands - top
				var a := atan2(-d.x, d.y) * -1.0
				vp.w = (a - float(vp.a)) / maxf(dt, 1.0 / 120.0)
				vp.a = a
				r = d.length()
				vp.r = r            # it swings on from where she let go (it jumped to 278's angle)
		if not held:
			var vw: float = clampf(float(vp.w), -6.0, 6.0)
			vw += (-34.0 * float(vp.a) - 2.2 * vw) * dt
			vp.a = float(vp.a) + vw * dt
			vp.w = vw
		var seen := atan2(r * sin(float(vp.a)), float(vp.up) + r * cos(float(vp.a)))
		vp.s.rotation = -seen


## Her body shoves the grid cells it overlaps along her run; each springs back and settles (level_run.gd's _bend_step).
func _bend_step(dt: float) -> void:
	var gx: float = player.position.x
	var gy: float = player.position.y
	var vx := clampf((gx - last_x) / maxf(dt, 0.0001), -1000.0, 1000.0)
	last_x = gx
	if vx != 0.0:
		for cy in range(maxi(0, int((gy - 150.0) / BEND_CELL)), mini(bend_h - 1, int((gy + 8.0) / BEND_CELL)) + 1):
			for cx in range(maxi(0, int((gx - 50.0) / BEND_CELL)), mini(bend_w - 1, int((gx + 50.0) / BEND_CELL)) + 1):
				var i := cy * bend_w + cx
				bend_vel[i] += vx * BEND_SHOVE * dt
				bending[i] = true
	if bending.is_empty():
		return
	for i: int in bending.keys():
		var v := bend_vel[i]
		var p := bend_pos[i]
		v += (-BEND_SPRING * p - BEND_DAMP * v) * dt
		p = clampf(p + v * dt, -BEND_MAX, BEND_MAX)
		if absf(p) < 0.02 and absf(v) < 0.5:
			p = 0.0
			v = 0.0
			bending.erase(i)
		bend_vel[i] = v
		bend_pos[i] = p
	bend_tex.update(Image.create_from_data(bend_w, bend_h, false, Image.FORMAT_RF, bend_pos.to_byte_array()))

