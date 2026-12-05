extends Node2D
## A level read from a text file in levels/. Header lines come first, then a line starting with ---, then the map,
## one character per 60 x 60 px cell:
##   #  solid block            -  one-way ledge (jump up through it, stand on it)     ^  thorns (hurt, send her back)
##   P  where she starts       F  campfire (save point)          1 2 3 4  spirit food (each grants a power)
##   B  breakable brambles    V  dash practice veil    G  combat veil (its shadow guards hold it)    D  practice dummy
##   .  or a space: empty
##   jam-level copy:  S  a vine to swing on (a column of them)     >  <  a slope (a diagonal run of them)
##   Little Flame:    s  a small shade stands here (a row of them is a pack)     X  a gate out of the room (a column of
##                       them; a running room ends in two, one above the other, and she chooses by the road she takes)
##                    ~  water (she floats and swims to a bank)           L  a locked way (solid until the room is cleared)
##                    H  a hold gate (a column of them, to the top of the room): shut until everything between it and
##                       the gate before it is dead, what arrives by ambush included
##                    N  a friend stands here (a friend's room: no fight; coming near is the meeting)
##                    $  a prize on a side path (she takes it by touching it)
##                    p  a lily pad: a one-way ledge lying on the water (a water cell with a ledge at its top)
##                    i  an icicle hangs here      l  a lantern hangs here     (marks for the elite arenas: drawn only)
##                    f  a fish, in a water cell: it swims its pool, leaps, and its touch hurts
##                    U  an updraught (a block of them): gliding in it, she is carried up
##                    a b c d  where the small shades of wave 1, 2, 3, 4 appear (an encounter room)
##                    C  the champion stands here     K  the boss's place (the middle of its arena's floor)
## Header lines:   friend <name>|<kind>|<trinket>                (who the N of a friend's room is)
##                 ambush <shade|brute|armoured> <col> <row>   (appears in its hold once the hold's first enemies are dead)
##                 room <col> <row> <cols> <rows> <name>     (the camera stays inside the room she is in)
##                 label <col> <row> <text>                  (\n starts a new line)

const CELL := 60.0
const SOLID_COLOR := Color(0.36, 0.38, 0.43)
const TOP_COLOR := Color(0.9, 0.92, 0.95)      # Little Flame: the lit top edge, pale against the grey (the sky is pale too)
const SIDE_COLOR := Color(0.29, 0.31, 0.35)
const LEDGE_COLOR := Color(0.42, 0.36, 0.3)
const SPIKE_COLOR := Color(0.78, 0.8, 0.86)

var grid: Array[String] = []
var cols := 0
var rows := 0
var rooms: Array = []          ## [{rect: Rect2 in px, name: String}]
var labels: Array = []         ## [{pos: Vector2 px, text}]
var start := Vector2.ZERO      ## her feet at the P cell
var solids: Array[Rect2] = []
var ledges: Array[Rect2] = []
var root_bridges: Array[Rect2] = []   ## = supports feet while a downward Flame passes between the roots
var pads: Array[Rect2] = []   ## the lily pads, as they lie (they are in ledges too): her hands catch one from the water
var spikes: Array[Rect2] = []
var parries: Array = []          ## biome1: enemies whose shots a cut can send back (parry_cut)
var friend_art := false         ## biome1: the painted room draws its friend
var water_art := false          ## biome1: the painted room draws its own water
var painted := false             ## biome1: a painted room is drawn over this one, so its blocks and ledges are not drawn
var markers := {}              ## char -> Array of cell coords (Vector2i)
var bounds := Rect2()
var body: StaticBody2D
var veils: Array[Rect2] = []
var brambles: Array = []       ## [{rect, hp, body, shake}]
var targets: Array = []        ## practice targets: [{pos, flash, wobble}]
var slopes: Array = []         ## jam-level copy: [{top, bottom (px), dir: 1 down to the right, -1 down to the left}]
var vines: Array = []          ## jam-level copy: vines to swing on, a column of S cells each: [{x, y0, len}] px
var foods: Array = []          ## spirit food: [{pos, kind ("1" to "4"), taken}]
var fires: Array = []          ## campfires: [{pos (her feet beside it), lit}]
var exits: Array[Rect2] = []   ## Little Flame: the room's exit, one rectangle a column of X cells
var enemies: Array = []        ## Little Flame: set by main; each has rect(), take_hit() and dead
var updrafts: Array[Rect2] = []   ## Little Flame: updraughts
var updraft_art := false         ## a painted current marks the same physics bounds
var fish_at: Array[Vector2i] = []  ## Little Flame: the water cells a fish starts in (f in the map)
var water: Array[Rect2] = []   ## Little Flame: water she swims in
var water_drop := WATER_DROP   ## distance from the top of a water cell to this room's painted waterline
const WATER_DROP := 24.0       ## the water lies this far under the top of its blocks, so a bank level with them stands that
                               ## much clear of it and her hands on its edge leave her chin on the water
var holds: Array = []          ## Little Flame: [{rect, body, open, x0 (px, where its stretch starts), live, ambush, warn}] gates on the road
var ambushes: Array = []       ## Little Flame: header lines "ambush <kind> <col> <row>": [{kind, cell}]
var friend := {}               ## Little Flame: {name, kind, trinket, pos (feet), met} the friend of a friend's room
var prizes: Array = []         ## Little Flame: [{pos, taken}] prizes on side paths ($)
var locks: Array = []          ## Little Flame: [{rect, body}] ways shut until the room is cleared
var spawns: Array = []         ## Little Flame: header lines "spawn <wave> <kind> <col> <row>": [{wave (0 = from the start), kind, cell}]
var dangers: Array = []        ## Little Flame: [{rect, t (seconds until it strikes), live (it can hurt now)}] a boss's warnings, drawn here
var props: Node2D              ## draws the things that change: brambles, targets, veils


func load_file(file: String, show_map_labels := true) -> void:
	var text := FileAccess.get_file_as_string(file)
	var in_map := false
	for raw in text.split("\n"):
		var line := raw.rstrip("\r")
		if in_map:
			grid.append(line)
			continue
		if line.begins_with("---"):
			in_map = true
			continue
		var s := line.strip_edges()
		if s == "" or s.begins_with(";"):
			continue
		var p := s.split(" ", false)
		match p[0]:
			"water_drop":
				water_drop = clampf(float(p[1]), 0.0, CELL - 1.0)
			"room":
				rooms.append({rect = Rect2(int(p[1]) * CELL, int(p[2]) * CELL, int(p[3]) * CELL, int(p[4]) * CELL),
					name = " ".join(p.slice(5))})
			"spawn":                 # Little Flame: spawn <wave, 0 = there from the start> <shade|brute|armoured> <col> <row>
				spawns.append({wave = int(p[1]), kind = p[2], cell = Vector2i(int(p[3]), int(p[4]))})
			"friend":
				var fp := s.substr(7).split("|")
				friend = {name = fp[0].strip_edges(), kind = fp[1].strip_edges() if fp.size() > 1 else "", trinket = fp[2].strip_edges() if fp.size() > 2 else "", pos = Vector2.ZERO, met = false}
			"ambush":
				ambushes.append({kind = p[1], cell = Vector2i(int(p[2]), int(p[3]))})
			"label":
				if show_map_labels:
					labels.append({pos = Vector2(int(p[1]), int(p[2])) * CELL, text = " ".join(p.slice(3)).replace("\\n", "\n")})
	while grid.size() > 0 and grid[-1].strip_edges() == "":
		grid.pop_back()
	rows = grid.size()
	for g in grid:
		cols = maxi(cols, g.length())
	for i in rows:
		grid[i] = grid[i].rpad(cols, ".")
	for i in rows:                       # a fish's cell is water
		var fx := grid[i].find("f")
		while fx >= 0:
			fish_at.append(Vector2i(fx, i))
			grid[i] = grid[i].substr(0, fx) + "~" + grid[i].substr(fx + 1)
			fx = grid[i].find("f")
	bounds = Rect2(0, 0, cols * CELL, rows * CELL)
	if rooms.is_empty():
		rooms.append({rect = bounds, name = ""})
	_build()


func at(x: int, y: int) -> String:
	if x < 0 or y < 0 or x >= cols or y >= rows:
		return "#"
	return grid[y][x]


func cell_feet(c: Vector2i) -> Vector2:
	return Vector2((c.x + 0.5) * CELL, (c.y + 1) * CELL)


func _build() -> void:
	for y in rows:
		for x in cols:
			var ch := grid[y][x]
			if ch in "#.-= ^BVG<>~LH":
				continue
			if not markers.has(ch):
				markers[ch] = []
			markers[ch].append(Vector2i(x, y))
	if markers.has("P"):
		start = cell_feet(markers["P"][0])
	solids = _merge("#")
	for r in _runs("-"):
		ledges.append(Rect2(r.position, Vector2(r.size.x, 16)))
	for r in _runs("p"):                 # a lily pad: a one-way ledge on the water, and the water goes on under it
		pads.append(Rect2(r.position, Vector2(r.size.x, 16)))
		ledges.append(Rect2(r.position, Vector2(r.size.x, 16)))
	for i in rows:
		grid[i] = grid[i].replace("p", "~")
	for r in _runs("^"):
		spikes.append(Rect2(r.position + Vector2(6, CELL * 0.45), Vector2(r.size.x - 12, CELL * 0.55)))
	body = StaticBody2D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	for r in solids:
		_shape(body, r, false)
	for r in ledges:
		_shape(body, r, true)
	for r in _runs("="):
		var bridge := Rect2(r.position, Vector2(r.size.x, 16))
		root_bridges.append(bridge)
		_shape(body, bridge, true)
	# jam-level copy: slopes. A diagonal run of > cells goes down to the right, of < cells down to the left; a run is
	# one triangle, so she never snags on a seam between cells
	for d: int in [1, -1]:
		var sc := ">" if d > 0 else "<"
		for y in rows:
			for x in cols:
				if grid[y][x] != sc or at(x - d, y - 1) == sc:
					continue                      # not the top of a run
				var n := 1
				while at(x + d * n, y + n) == sc:
					n += 1
				var top := Vector2((x if d > 0 else x + 1) * CELL, y * CELL)
				var bottom := Vector2((x + n if d > 0 else x + 1 - n) * CELL, (y + n) * CELL)
				slopes.append({top = top, bottom = bottom, dir = d})
				var scs := CollisionShape2D.new()
				var ssh := ConvexPolygonShape2D.new()
				ssh.points = PackedVector2Array([top, bottom, Vector2(top.x, bottom.y)])
				scs.shape = ssh
				body.add_child(scs)
	veils = _merge("V")
	var veil_body := StaticBody2D.new()
	veil_body.collision_layer = 4
	veil_body.collision_mask = 0
	add_child(veil_body)
	for i in veils.size():           # 2026-11-28 (Justin: "shadow barrieris don't go all the way up to the top of the map"): to the rock over it, or past the map's top
		veils[i] = _to_top(veils[i])
		_shape(veil_body, veils[i], false)
	exits = _columns("X")
	updrafts = _merge("U")
	water = _merge("~")
	for i in water.size():
		water[i] = Rect2(water[i].position + Vector2(0, water_drop), water[i].size - Vector2(0, water_drop))
	# 2026-11-27 (Justin: "do all"): the water drawn again, lighter, in front of her (the level draws under her, so
	# afloat her legs showed over it). The painted rooms draw their own water over her.
	var wf := Node2D.new()
	wf.z_as_relative = false
	wf.z_index = 1
	add_child(wf)
	wf.draw.connect(func():
		for r in ([] if water_art else water):
			wf.draw_rect(r, Color(0.2, 0.42, 0.72, 0.4))
			wf.draw_rect(Rect2(r.position, Vector2(r.size.x, 6)), Color(0.75, 0.88, 1.0, 0.8)))
	for r in _columns("L"):
		var lb := StaticBody2D.new()
		lb.collision_layer = 1
		lb.collision_mask = 0
		add_child(lb)
		_shape(lb, r, false)
		locks.append({rect = r, body = lb})
	var hcols := _columns("H")
	var shadow_veils := _columns("G")
	hcols.append_array(shadow_veils)
	hcols.sort_custom(func(m, n): return m.position.x < n.position.x)
	var hx := 0.0
	for r in hcols:
		var hb := StaticBody2D.new()
		hb.collision_layer = 1
		hb.collision_mask = 0
		add_child(hb)
		var wall := _to_top(r)
		_shape(hb, wall, false)
		holds.append({rect = r, wall = wall, veil = r in shadow_veils, body = hb, open = false,
				x0 = hx, trigger = maxf(hx, r.position.x - 600.0), generate = false, live = [], ambush = [], warn = -1.0})
		hx = r.end.x
	for c in markers.get("N", []):
		if friend.is_empty():
			friend = {name = "A friend", kind = "", trinket = "", pos = Vector2.ZERO, met = false}
		friend.pos = cell_feet(c)
	for c in markers.get("$", []):
		prizes.append({pos = Vector2((c.x + 0.5) * CELL, (c.y + 0.5) * CELL), taken = false})
	for r in _columns("S"):      # jam-level copy: a hanging vine, from the top of its first cell to the bottom of its last
		vines.append({x = r.position.x + r.size.x * 0.5, y0 = r.position.y, len = r.size.y})
	for r in _columns("B"):      # jam-level copy: a bramble wall is one piece a column, so it falls a layer to a swing
		var b := StaticBody2D.new()
		b.collision_layer = 1
		b.collision_mask = 0
		add_child(b)
		_shape(b, r, false)
		brambles.append({rect = r, hp = 1, body = b, shake = 0.0})
	for k in ["1", "2", "3", "4"]:
		for c in markers.get(k, []):
			foods.append({pos = Vector2((c.x + 0.5) * CELL, (c.y + 0.5) * CELL), kind = k, taken = false})
	for c in markers.get("F", []):
		fires.append({pos = cell_feet(c), lit = false})
	fires.sort_custom(func(a, b): return a.pos.x < b.pos.x)   # route order, left to right
	for c in markers.get("D", []):
		targets.append({pos = Vector2((c.x + 0.5) * CELL, (c.y + 0.5) * CELL), flash = 0.0, wobble = 0.0})
	props = preload("res://scripts/props.gd").new()
	props.level = self
	add_child(props)
	for l in labels:
		var lab := Label.new()
		lab.text = l.text
		lab.position = l.pos
		var ls := LabelSettings.new()
		ls.font_size = 30
		ls.font_color = Color(0.13, 0.14, 0.2, 0.85)      # Little Flame: dark words, the sky is pale
		ls.line_spacing = 2
		lab.label_settings = ls
		add_child(lab)
	queue_redraw()


func _shape(to: StaticBody2D, r: Rect2, one_way: bool) -> void:
	var cs := CollisionShape2D.new()
	var sh := RectangleShape2D.new()
	sh.size = r.size
	cs.shape = sh
	cs.position = r.get_center()
	cs.one_way_collision = one_way
	to.add_child(cs)


## A barrier's rectangle carried up to the rock over it; with none, 20 blocks past the top of the map (she can jump
## over the map's top row).
func _to_top(r: Rect2) -> Rect2:
	var x0 := int(r.position.x / CELL)
	var x1 := int(r.end.x / CELL)
	var y := int(r.position.y / CELL)
	while y > 0 and range(x0, x1).all(func(x): return grid[y - 1][x] != "#"):
		y -= 1
	var top: float = y * CELL if y > 0 else -20.0 * CELL
	return Rect2(r.position.x, top, r.size.x, r.end.y - top)


## A locked way's wall moved to where its briar is drawn.
func move_lock(l: Dictionary, r: Rect2) -> void:
	l.rect = r
	var cs: CollisionShape2D = l.body.get_child(0)
	cs.shape.size = r.size
	cs.position = r.get_center()


func track_enemy(enemy: Node) -> void:
	enemies.append(enemy)
	if enemy is CanvasItem and enemy.z_index == 0:      # Justin, 2026-12-02: "the player should be drawn in front of enemies"; one set lower or higher keeps its own
		enemy.z_index = -1               # over the play plane and the level (-2), under her
	enemy.tree_exiting.connect(func(): enemies.erase(enemy), CONNECT_ONE_SHOT)
	# Justin, 2026-12-02: "enemies need to be a few pixels lower everywhere, they read as not being on the platform". In a painted
	# room each picture is drawn feet_sink px lower, as hers is (girl_view.gd); its body does not move. Not the bosses (their own
	# ground), nor the kinds that already sink themselves (the chaff devil, the mirage lizard, Ethniu).
	var own: String = enemy.get_script().resource_path if enemy.get_script() != null else ""
	if painted and enemy is CanvasItem and enemy.material == null and not "bx" in enemy and not own.ends_with("champion.gd") \
			and not str(enemy.get("kind")) in ["chaff", "mirage"]:
		if sunk == null:
			sunk = ShaderMaterial.new()
			sunk.shader = Shader.new()
			sunk.shader.code = "shader_type canvas_item;\nuniform float sink = 0.0;\nvoid vertex() { VERTEX.y += sink; }\n"
			sunk.set_shader_parameter("sink", float(T.v.get("feet_sink", 0.0)))
		enemy.material = sunk
		for part in enemy.get_children():        # a picture drawn by a child (painted_enemy.gd's, the swans')
			if part is CanvasItem and part.material == null:
				part.use_parent_material = true


static var sunk: ShaderMaterial          ## every sunk enemy's picture


func _physics_process(_delta: float) -> void:
	# Knockback can carry a ground enemy past a bank. An actor below the map cannot rejoin the encounter.
	for enemy in enemies:
		if enemy.position.y > bounds.end.y + 300.0 and not enemy.is_queued_for_deletion():
			enemy.dead = true
			enemy.queue_free()


static func still_fighting(enemy) -> bool:
	return is_instance_valid(enemy) and enemy.is_inside_tree() and not enemy.is_queued_for_deletion() and not enemy.dead


## Little Flame: a hold's gate opens.
func open_hold(h: Dictionary) -> void:
	h.open = true
	h.body.queue_free()
	h.fade = 1.0                 # biome1: the painted briar lets go, drawn up into the ceiling as it fades (0.4 s)
	create_tween().tween_method(func(v: float) -> void: h.fade = v; queue_redraw(), 1.0, 0.0, 0.4)
	queue_redraw()


## Little Flame: the room is cleared: every locked way opens.
func unlock() -> void:
	for l in locks:
		l.body.queue_free()
	locks.clear()
	queue_redraw()


## The height of the water's surface where p is in water; NAN where it is not.
func water_top(p: Vector2) -> float:
	for r in water:
		if r.has_point(p):
			return r.position.y
	return NAN


func in_updraft(p: Vector2) -> bool:
	for r in updrafts:
		if r.has_point(p):
			return true
	return false


func in_water(p: Vector2) -> bool:
	for r in water:
		if r.has_point(p):
			return true
	return false


## An attack's box against breakables and targets. Returns the centres of things newly hit (each once per swing).
func hit(r, already: Array, from = null, nearest_only := false, info := {}) -> Array:
	var out := []
	for t in targets:
		if t in already:
			continue
		if _meets(r, Rect2(t.pos - Vector2(36, 36), Vector2(72, 72))):
			already.append(t)
			t.flash = 0.15
			t.wobble = 1.0
			out.append(t.pos)
	for e in enemies.duplicate():      # Little Flame: a swing takes every enemy it reaches
		if e.dead or e in already:
			continue
		var at = where(r, e.rect())   # 2026-11-27 (the effects chat): the blow lands where the hit shape lies on it, not at its middle
		if at != null:
			var first := not already.any(func(target): return target is Node and is_instance_valid(target) and target.has_method("take_hit")) if info.has("combat") else false
			already.append(e)
			if info.has("combat"):   # Little Flame: what a swing does (its damage, burning) is the combat sheet's
				info.combat.seed_now = info.combat.attack_seed   # the Thunderseed
				var silver_arm: bool = not info.combat.by_dash and info.combat.B1.holds("the Silver Arm")
				info.combat.damage_enemy(e, float(info.dmg), silver_arm, bool(info.burn))
				info.combat.seed_now = null
				info.combat.B1.swing_hit(e, float(info.dmg))   # biome1: the Hammer
				if first and not info.combat.by_dash and is_instance_valid(info.combat.B1.me) and info.combat.B1.holds("the Moonstitch Needle"):
					var primary := enemies.filter(func(other): return _meets(r, other.rect()))
					info.combat.B1.me.needle(e, float(info.dmg), primary)
			else:
				e.take_hit()
			out.append(at)
			if e.dead:               # a champion or a boss takes many hits and stays in the list
				enemies.erase(e)
	for e in parries:            # biome1: a seed in flight is cut back at the spitter that let it go
		e.parry_cut(r)
	# jam-level copy: a plain swing (nearest_only) takes the one nearest column of brambles and no more
	var bram: Array = brambles.duplicate()
	if nearest_only:
		if "bramble" in already:
			bram = []
		else:
			bram = bram.filter(func(b): return _meets(r, b.rect.grow(4)))
			bram.sort_custom(func(a, b): return absf(a.rect.get_center().x - from.x) < absf(b.rect.get_center().x - from.x))
			bram = bram.slice(0, 1)
	for b in bram:
		if b in already:
			continue
		if _meets(r, b.rect.grow(4)):
			if nearest_only:
				already.append("bramble")
			already.append(b)
			b.hp -= 1
			b.shake = 0.2
			out.append(b.rect.get_center())
			if b.hp <= 0:
				b.body.queue_free()
				brambles.erase(b)
	return out


## An attack's box (Rect2) or hit shape (a polygon in the room) against a box.
## The middle of the part of box b that the hit shape r (a Rect2 or a polygon) covers; null if they do not meet.
static func where(r, b: Rect2):
	if r is Rect2:
		return r.intersection(b).get_center() if r.intersects(b) else null
	var parts := Geometry2D.intersect_polygons(r, PackedVector2Array([b.position, Vector2(b.end.x, b.position.y), b.end, Vector2(b.position.x, b.end.y)]))
	if parts.is_empty():
		return null
	var box := Rect2(parts[0][0], Vector2.ZERO)
	for part in parts:
		for q in part:
			box = box.expand(q)
	return box.get_center()


static func _meets(r, b: Rect2) -> bool:
	if r is Rect2:
		return r.intersects(b)
	return not Geometry2D.intersect_polygons(r, PackedVector2Array([b.position, Vector2(b.end.x, b.position.y), b.end, Vector2(b.position.x, b.end.y)])).is_empty()


## jam-level copy: one rectangle for each unbroken vertical run of a character.
func _columns(ch: String) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for x in cols:
		var y := 0
		while y < rows:
			if grid[y][x] != ch:
				y += 1
				continue
			var y0 := y
			while y < rows and grid[y][x] == ch:
				y += 1
			out.append(Rect2(x * CELL, y0 * CELL, CELL, (y - y0) * CELL))
	return out


## Greedy merge of a character's cells into few large rectangles, so the girl never snags on seams.
func _merge(ch: String) -> Array[Rect2]:
	var used := {}
	var out: Array[Rect2] = []
	for y in rows:
		var x := 0
		while x < cols:
			if grid[y][x] != ch or used.has(Vector2i(x, y)):
				x += 1
				continue
			var w := 1
			while x + w < cols and grid[y][x + w] == ch and not used.has(Vector2i(x + w, y)):
				w += 1
			var h := 1
			while y + h < rows and _row_free(x, y + h, w, ch, used):
				h += 1
			for yy in range(y, y + h):
				for xx in range(x, x + w):
					used[Vector2i(xx, yy)] = true
			out.append(Rect2(x * CELL, y * CELL, w * CELL, h * CELL))
			x += w
	return out


func _row_free(x: int, y: int, w: int, ch: String, used: Dictionary) -> bool:
	for xx in range(x, x + w):
		if grid[y][xx] != ch or used.has(Vector2i(xx, y)):
			return false
	return true


func _runs(ch: String) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for y in rows:
		var x := 0
		while x < cols:
			if grid[y][x] != ch:
				x += 1
				continue
			var w := 1
			while x + w < cols and grid[y][x + w] == ch:
				w += 1
			out.append(Rect2(x * CELL, y * CELL, w * CELL, CELL))
			x += w
	return out


func is_solid(x: int, y: int) -> bool:
	return at(x, y) == "#"


func _draw() -> void:
	if painted:                  # biome1
		_draw_rest()
		return
	for r in solids:
		draw_rect(r, SOLID_COLOR)
	# lighter tops and darker sides on exposed edges, so ledges read at a glance
	for y in rows:
		for x in cols:
			if grid[y][x] != "#":
				continue
			var cx := x * CELL
			var cy := y * CELL
			if not is_solid(x, y - 1):
				draw_rect(Rect2(cx, cy, CELL, 7), TOP_COLOR)
			if not is_solid(x - 1, y):
				draw_rect(Rect2(cx, cy, 4, CELL), SIDE_COLOR)
			if not is_solid(x + 1, y):
				draw_rect(Rect2(cx + CELL - 4, cy, 4, CELL), SIDE_COLOR)
	for sl in slopes:
		draw_colored_polygon(PackedVector2Array([sl.top, sl.bottom, Vector2(sl.top.x, sl.bottom.y)]), SOLID_COLOR)
		draw_line(sl.top, sl.bottom, TOP_COLOR, 7.0)
	for r in ledges + root_bridges:
		draw_rect(r, LEDGE_COLOR)
	_draw_rest()


## biome1: the hold gate's painted briar (art/hold, from levels/ui/hold): its top, its middle repeated and cut to length,
## its foot; 220 px wide on the gate's centre line. f under 1 draws it shrunk up into the ceiling and faded as it opens.
static var HOLD_ART: Array = ["top", "mid", "foot"].filter(func(n): return FileAccess.file_exists("res://art/hold/hold_%s.png" % n)).map(func(n): return ImageTexture.create_from_image(Image.load_from_file("res://art/hold/hold_%s.png" % n)))

func _hold_art(hr: Rect2, f: float) -> void:
	var top: Texture2D = HOLD_ART[0]
	var mid: Texture2D = HOLD_ART[1]
	var foot: Texture2D = HOLD_ART[2]
	var x := hr.get_center().x - 110.0
	var y := hr.position.y
	var end := hr.position.y + hr.size.y * f
	var c := Color(1, 1, 1, f)
	draw_texture(top, Vector2(x, y), c)
	y += top.get_height()
	while y < end - foot.get_height():
		var h := minf(mid.get_height(), end - foot.get_height() - y)
		draw_texture_rect_region(mid, Rect2(x, y, 220.0, h), Rect2(0, 0, 220.0, h), c)
		y += h
	draw_texture(foot, Vector2(x, maxf(end - foot.get_height(), hr.position.y)), c)


func _draw_rest() -> void:
	for r: Rect2 in ([] if updraft_art else updrafts):
		draw_rect(r, Color(1.0, 0.86, 0.55, 0.22))
		var k := 0
		var ux := r.position.x + 30.0
		while ux < r.end.x:
			var uy := r.position.y + 40.0 + (k % 3) * 70.0
			while uy < r.end.y - 20.0:
				draw_line(Vector2(ux, uy), Vector2(ux, uy - 50.0), Color(1.0, 0.8, 0.4, 0.55), 4.0)
				draw_line(Vector2(ux, uy - 50.0), Vector2(ux - 10.0, uy - 36.0), Color(1.0, 0.8, 0.4, 0.55), 4.0)
				draw_line(Vector2(ux, uy - 50.0), Vector2(ux + 10.0, uy - 36.0), Color(1.0, 0.8, 0.4, 0.55), 4.0)
				uy += 210.0
			ux += 90.0
			k += 1
	for r in ([] if water_art else water):   # Little Flame: water, with its surface drawn (biome1: not where it is painted)
		draw_rect(r, Color(0.2, 0.42, 0.72, 0.5))
		draw_rect(Rect2(r.position, Vector2(r.size.x, 6)), Color(0.75, 0.88, 1.0, 0.8))
	for l in ([] if painted else locks):   # a locked way: dark bars (biome1: a painted room stands the Long Night's briar there, main.gd)
		var lr: Rect2 = l.rect
		draw_rect(lr, Color(0.2, 0.17, 0.12, 0.55))
		var n := int(lr.size.x / 20.0)
		for i in n:
			draw_rect(Rect2(lr.position.x + 6 + i * 20.0, lr.position.y, 8, lr.size.y), Color(0.33, 0.27, 0.16))
	for h in holds:              # a hold gate: thick briar bars, until its stretch is cleared
		if h.veil or h.get("portal_cover", false):  # These barriers are drawn by their veil or portal.
			continue
		if HOLD_ART.size() == 3 and (not h.open or h.get("fade", 0.0) > 0.0):   # biome1: the painted briar (levels/ui/hold)
			_hold_art(h.rect, 1.0 if not h.open else h.fade)
			continue
		if h.open:
			continue
		var hr: Rect2 = h.rect
		draw_rect(hr, Color(0.25, 0.12, 0.2, 0.6))
		for i in 3:
			draw_rect(Rect2(hr.position.x + 6 + i * 20.0, hr.position.y, 8, hr.size.y), Color(0.4, 0.16, 0.28))
	if not friend.is_empty() and not friend_art:    # a friend: one round pale body with two bright eyes (biome1: not where it is painted)
		var fpos: Vector2 = friend.pos
		draw_circle(fpos + Vector2(0, -34), 34.0, Color(0.56, 0.86, 0.62))
		draw_rect(Rect2(fpos.x - 34, fpos.y - 34, 68, 34), Color(0.56, 0.86, 0.62))
		draw_circle(fpos + Vector2(-12, -42), 6.0, Color(1, 1, 0.9))
		draw_circle(fpos + Vector2(12, -42), 6.0, Color(1, 1, 0.9))
	for z in prizes:             # a prize: a gold diamond
		if not z.taken:
			var zp: Vector2 = z.pos
			draw_colored_polygon(PackedVector2Array([zp + Vector2(0, -22), zp + Vector2(16, 0), zp + Vector2(0, 22), zp + Vector2(-16, 0)]), Color(0.98, 0.82, 0.3))
	for c in markers.get("i", []):   # an icicle hanging here (an elite arena's mark: drawn, nothing more yet)
		var ip := Vector2(c.x * CELL, c.y * CELL)
		draw_colored_polygon(PackedVector2Array([ip + Vector2(8, 0), ip + Vector2(52, 0), ip + Vector2(30, 100)]), Color(0.86, 0.93, 1.0))
	for c in markers.get("l", []):   # a lantern hanging here (the same: a mark)
		var lp := Vector2((c.x + 0.5) * CELL, (c.y + 0.5) * CELL)
		draw_line(lp + Vector2(0, -90), lp + Vector2(0, -20), Color(0.3, 0.3, 0.36), 3.0)
		draw_rect(Rect2(lp + Vector2(-14, -20), Vector2(28, 40)), Color(0.3, 0.3, 0.36))
		draw_rect(Rect2(lp + Vector2(-8, -12), Vector2(16, 24)), Color(0.75, 0.72, 0.6))
	for d in dangers:            # a boss's warning: where it is about to strike (pale), or striking (red)
		var dr: Rect2 = d.rect
		draw_rect(dr, Color(0.85, 0.2, 0.15, 0.55) if d.live else Color(0.95, 0.75, 0.3, 0.18 + 0.2 * float(int(d.t * 10.0) % 2)))
	for r in ([] if painted else exits):   # Little Flame: the exit, as a doorway (biome1: a painted room paints its own, and its portal stands in it)
		var gold := Color(0.95, 0.8, 0.4)
		draw_rect(Rect2(r.position, Vector2(8, r.size.y)), gold)
		draw_rect(Rect2(r.position + Vector2(r.size.x - 8, 0), Vector2(8, r.size.y)), gold)
		draw_rect(Rect2(r.position, Vector2(r.size.x, 8)), gold)
		draw_rect(r.grow(-8), Color(gold, 0.18))
	var thorn_runs: Array[Rect2] = []
	if not painted:              # biome1: a painted room paints its own thorns
		thorn_runs = _runs("^")
	for r in thorn_runs:
		var n := int(r.size.x / 30.0)
		for i in n:
			var x0 := r.position.x + i * 30.0
			var yb := r.position.y + CELL
			draw_colored_polygon(PackedVector2Array([Vector2(x0, yb), Vector2(x0 + 15, yb - 30), Vector2(x0 + 30, yb)]), SPIKE_COLOR)
