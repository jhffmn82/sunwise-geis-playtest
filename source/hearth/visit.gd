extends Node
## A visit to the hearth, on top of the scene hearth.gd builds. The first visit (main.stage 0): talking to the
## Hearthkeeper (the snow at the gate melts when she has spoken) and leaving by the gate. Once Spring's boss is
## beaten (stage 1) the gate stands open and the Star-reader is there: her shop (the sky through her telescope, twelve stars bought with
## cinders), the same stars in the sky over the court, the two overheard, and leaving by the gate.
## Keys: Space/Enter talks, goes on and buys; arrows pick a star; Escape leaves the sky.
## The lines are the ones Justin accepted in notes/story.md. Prices and what each star gives are his, from notes/rewards.md
## (2026-11-24); the cinders in hand are a stand-in (one winning walk).

## The shop's look is concept/ui-shop-stars.png: the four figures are painted in the sky (art/shopsky2.png) and each
## figure carries four stars, one for each upgrade (Justin, 2026-11-24: "4 per constilation"); `at` is where, 0 to 1 across and down the painting.
const SEASONS := [
	{"name": "Blossom Branch", "season": "Spring", "color": Color("#ff9ccf"), "mid": 0.12, "links": [0, 1, 1, 2, 1, 3],
		"at": [Vector2(0.072, 0.531), Vector2(0.129, 0.446), Vector2(0.218, 0.338), Vector2(0.157, 0.523)]},
	{"name": "Oak Crown", "season": "Summer", "color": Color("#ffd75a"), "mid": 0.385, "links": [0, 1, 1, 2, 1, 3],
		"at": [Vector2(0.293, 0.468), Vector2(0.395, 0.356), Vector2(0.484, 0.468), Vector2(0.392, 0.459)]},
	{"name": "Lantern Stag", "season": "Autumn", "color": Color("#ff8a3c"), "mid": 0.64, "links": [0, 1, 1, 2, 1, 3],
		"at": [Vector2(0.571, 0.282), Vector2(0.688, 0.494), Vector2(0.727, 0.319), Vector2(0.589, 0.579)]},
	{"name": "Owl", "season": "Winter", "color": Color("#a8dcff"), "mid": 0.875, "links": [0, 1, 1, 2, 1, 3],
		"at": [Vector2(0.772, 0.393), Vector2(0.870, 0.484), Vector2(0.975, 0.372), Vector2(0.858, 0.579)]},
]
const STARS := [
	["Hardy", "15 more health at the start of every walk.", 100],
	["Second trinket slot", "Carry two trinkets.", 200],
	["Hardy", "15 more health again.", 400],
	["Gate heart", "The gate’s heart gives 35 health, not 25.", 800],
	["Purse", "Start every walk with 30 coin.", 100],
	["Honey slot", "Carry one more honey.", 200],
	["Purse", "60 more coin at the start.", 400],
	["Third trinket slot", "Carry three trinkets.", 800],
	["Small hearts", "They drop twice as often.", 100],
	["Small hearts", "They heal twice as much.", 200],
	["Last ember", "Once a walk, at nothing, she relights at 30 health.", 400],
	["Full ember", "Last ember relights her at full health.", 800],
	["Honey pot", "Start every walk carrying one honey.", 100],
	["Hardy", "15 more health again.", 200],
	["Owl’s counsel", "Once a walk, ask a boon for a fresh set.", 400],
	["Owl’s patience", "Owl’s counsel twice a walk.", 800],
]
const GOLD := Color("#e8c070")
const CREAM := Color("#f6ecd2")
const OTHERS := {"Old runner": "hearth_runner", "Almanac-keeper": "hearth_almanac"}
## Who speaks: the name and the title on the quote box's tab (names from notes/story.md).
const NAMES := {
	"Hearthkeeper": ["Danu", "the Hearthkeeper"], "Lightbearer": ["Aodhnait", "the Lightbearer"],
	"Star-reader": ["Réaltín", "the Star-reader"], "Faolán": ["Faolán", "the old runner"],
	"Seanchán": ["Seanchán", "the almanac-keeper"],
}
const SIZE := Vector2(1280, 720)
const OFFER_SIZE := Vector2(282, 58)
## Wrap the dialogue painting's gold brushstroke around each rounded choice.
const OFFER_FRAME := """
shader_type canvas_item;
uniform vec2 button_size;
varying vec4 tint;
void vertex() {
	tint = COLOR;
}
void fragment() {
	float radius = 10.0;
	vec2 corner = abs((UV - 0.5) * button_size) - (button_size * 0.5 - radius);
	float edge = length(max(corner, vec2(0.0))) + min(max(corner.x, corner.y), 0.0) - radius;
	float aa = max(fwidth(edge), 0.25);
	vec2 paint_uv = mix(vec2(0.06, 0.10), vec2(0.94, 0.90), UV);
	vec3 fill = texture(TEXTURE, paint_uv).rgb;
	vec3 gold = texture(TEXTURE, vec2(paint_uv.x, mix(0.020, 0.038, clamp(-edge / 2.5, 0.0, 1.0)))).rgb;
	COLOR = tint * vec4(mix(fill, gold, smoothstep(-2.5-aa, -2.5+aa, edge)), 1.0-smoothstep(-aa, aa, edge));
}
"""

var main: Node3D
var busy := false
var opening := false  # the first visit opens by itself: she walks to the fire and an ember floats out to her
var ember: Sprite3D
var ember_t := 0.0
var opened := false
var open_lines: Array = []
var line_t := 0.0
var cinders := 750
var lit: Array = []
var talk: Array = []
var after := Callable()
var met_keeper := false
var met_reader := false
var met := {}
var heard := false
var gate_open := false
signal practice_requested
signal opening_completed
signal wake_completed
var leaving := false
var leaving_for_practice := false
var practice_arrow: Sprite3D
var in_shop := false
var runner_choices: Array = []
var runner_pick := 0
var handoff_slot := {}
signal handoff_requested(guest: String, current: String, invitation: String, done: Callable)
signal service_requested(who: String, done: Callable)
var service_open := false
var offer_buttons: Array[Button] = []
var offer_reply: Callable
var pay_selected := false
var resume_bubble := false
var handoff_cooldown := 0.0
var pick := 0
var over: Array = []
var over_t := 0.0
var over_who := ""
var tab: Panel
var faces: Control  # the talk's side portraits (..\portraits\portraits.gd, the portraits chat's)
var rank: Label

var box: Panel
var who: Label
var words: Label
var hint: Label
var purse: Label
var bubble: Label
var shop: Control
var cursor: TextureRect
var fade: ColorRect
var ui_stars: Array = []
var sky_stars: Array = []
var sky_lines: Array = []  # three to a figure
var sky_figs: ShaderMaterial
var pen: FontFile
var title: FontFile
var tip: Panel
var tip_line: Line2D
var tip_name: Label
var tip_what: Label
var tip_cost: Label
var tip_cinder: TextureRect
var said: Label
var star_tex: Texture2D
var ring_tex: Texture2D


func setup(m: Node3D) -> void:
	main = m
	lit.resize(16)
	lit.fill(false)
	star_tex = main.picture("star")
	if main.saved_stars.size() == 16:
		lit = main.saved_stars.duplicate()
	elif FileAccess.file_exists(main.stars_path) and not "--demo" in OS.get_cmdline_user_args():  # clips start from a dark sky
		lit = JSON.parse_string(FileAccess.get_file_as_string(main.stars_path)).lit
	if main.campaign_return != "":
		cinders = main.road_cinders
		met_reader = main.stage >= 1
		if main.stage >= 2:
			met["Old runner"] = true
		if main.stage >= 3:
			met["Almanac-keeper"] = true
	var died: bool = not main.wake_dialogue.is_empty() or "--died" in OS.get_cmdline_user_args()
	var trained: bool = main.campaign_return == "trained"
	if main.stage == 0 and not died and not trained:
		opening = true
		open_lines = lines("hearth_opening")
		main.her.position = Vector3(0, 0, main.L.south)
		main.auto = [[0.0, 3.0]]
	elif died or main.campaign_return == "" or main.campaign_return == "spring":
		# waking: a short exchange from notes/lines/danu_return.txt, spoken over play with no talk box (Justin,
		# 2026-11-25: "just 2 lines and read without the dialogue boxes"). Which block: --first-death, --by=ethniu,
		# --by=boss, else the first waking after Spring is won, else one of the later ones at random.
		var args := OS.get_cmdline_user_args()
		var which := "later"
		if not main.wake_dialogue.is_empty():
			which = main.wake_dialogue
		elif "--first-death" in args:
			which = "first"
		elif "--by=ethniu" in args:
			which = "if ethniu"
		elif "--by=boss" in args:
			which = "if boss"
		elif (main.stage == 1 or main.campaign_return == "spring") and not died:
			which = "after spring"
		over = lines("danu_return", "", which)
		over_t = 1.0  # a breath after she wakes, then the first line
	var im := Image.create(96, 96, false, Image.FORMAT_RGBA8)
	for y in 96:
		for x in 96:
			var r := Vector2(x - 47.5, y - 47.5).length() / 48.0
			im.set_pixel(x, y, Color(1, 1, 1, clampf(1.0 - absf(r - 0.6) / 0.12, 0, 1)))
	ring_tex = ImageTexture.create_from_image(im)

	var layer := CanvasLayer.new()
	layer.scale = Vector2(1.5, 1.5)  # the screen is 1920 x 1080; this was laid out at 1280 x 720
	add_child(layer)
	shop = Control.new()
	shop.visible = false
	layer.add_child(shop)
	var sky := TextureRect.new()
	sky.texture = main.picture("shopsky4")
	sky.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	sky.stretch_mode = TextureRect.STRETCH_SCALE
	sky.size = SIZE
	shop.add_child(sky)
	# the game's own fonts (wheel-of-the-year/fonts, the font chat's): the pen hand for talk, the title hand for gold names and prices
	pen = FontFile.new()
	pen.load_dynamic_font(ProjectSettings.globalize_path("res://").path_join("../fonts/SunwiseHand-Regular.otf"))
	pen.oversampling = 2.0
	title = FontFile.new()
	title.load_dynamic_font(ProjectSettings.globalize_path("res://").path_join("../fonts/SunwiseTitle-Regular.otf"))
	title.oversampling = 2.0
	for c in SEASONS:
		gold(written(shop, Rect2(c.mid * 1280 - 150, 548, 300, 34), 22, true)).text = c.name
	for c in SEASONS:  # thin pale lines join a figure's stars, placed as in concept/ui-shop-stars.png (four a figure, 2026-11-24)
		for k in range(0, c.links.size(), 2):
			var ln := Line2D.new()
			ln.width = 1.6
			ln.default_color = Color(1.0, 0.95, 0.85, 0.85)
			ln.points = PackedVector2Array([c.at[c.links[k]] * SIZE, c.at[c.links[k + 1]] * SIZE])
			shop.add_child(ln)
	for c in SEASONS:
		for p in c.at:
			ui_stars.append(icon(shop, p * SIZE, 60))
			# the same star in the sky over the court, left of the arch
			var s := Sprite3D.new()
			s.shaded = false
			s.position = sky_at(p)
			main.add_child(s)
			sky_stars.append(s)
	# the figures' lines in the sky over the court too (Justin, 2026-11-24: "can we have the outlines of the
	# constilations along with the dots in the sky maybe?")
	# behind them, faintly, the outline of the plant or animal each one forms (art/skyfigs.png, cut from the shop's
	# painting by tools/skyfigs.py); it is laid on the same slanted patch of sky the stars are placed on
	var fa := []
	fa.resize(Mesh.ARRAY_MAX)
	fa[Mesh.ARRAY_VERTEX] = PackedVector3Array([sky_at(Vector2(0, 0)), sky_at(Vector2(1, 0)), sky_at(Vector2(1, 1)), sky_at(Vector2(0, 1))])
	fa[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	fa[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var fmesh := ArrayMesh.new()
	fmesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, fa)
	# each figure starts very faint and brightens with every star lit in it (Justin, 2026-11-24); `glow` is the four
	# figures' brightness, left to right
	sky_figs = main.shader_mat("shader_type spatial; render_mode unshaded, cull_disabled; uniform sampler2D t: source_color; uniform vec4 glow; void fragment() { vec4 c = texture(t, UV); float g = UV.x < 0.24 ? glow.x : UV.x < 0.54 ? glow.y : UV.x < 0.75 ? glow.z : glow.w; ALBEDO = c.rgb * (0.8 + 0.5 * g); ALPHA = c.a * g; }", {"t": main.picture("skyfigs")})
	var figs := MeshInstance3D.new()
	figs.mesh = fmesh
	figs.material_override = sky_figs
	figs.position.z = -0.5
	figs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	main.add_child(figs)
	for c in SEASONS:
		for k in range(0, c.links.size(), 2):
			var a: Vector3 = sky_at(c.at[c.links[k]])
			var b: Vector3 = sky_at(c.at[c.links[k + 1]])
			var q := QuadMesh.new()
			q.size = Vector2(a.distance_to(b), 0.1)
			var lm := StandardMaterial3D.new()
			lm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			lm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			lm.albedo_color = c.color.lerp(Color.WHITE, 0.5)
			sky_lines.append(lm)
			q.material = lm
			var ln := MeshInstance3D.new()
			ln.mesh = q
			ln.position = (a + b) / 2.0
			ln.rotation.z = atan2(b.y - a.y, b.x - a.x)
			ln.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			main.add_child(ln)
	cursor = icon(shop, Vector2.ZERO, 40)
	cursor.texture = ring_tex
	cursor.modulate = Color("#ffd060")
	tip_line = Line2D.new()
	tip_line.width = 1.2
	tip_line.default_color = GOLD
	shop.add_child(tip_line)
	tip = Panel.new()
	tip.size = Vector2(310, 112)
	var tb := StyleBoxFlat.new()
	tb.bg_color = Color(0.1, 0.07, 0.25, 0.82)
	tb.set_corner_radius_all(8)
	tb.set_border_width_all(1)
	tb.border_color = GOLD
	tip.add_theme_stylebox_override("panel", tb)
	shop.add_child(tip)
	tip_name = gold(written(tip, Rect2(16, 8, 280, 30), 20))
	tip_what = written(tip, Rect2(16, 40, 282, 48), 17)
	tip_cinder = icon(tip, Vector2(28, 94), 22)
	tip_cinder.texture = main.picture("cinder")
	tip_cost = gold(written(tip, Rect2(46, 80, 200, 26), 19))
	said = written(shop, Rect2(240, 600, 800, 60), 20, true)
	written(shop, Rect2(0, 680, 1280, 26), 15, true).text = "Arrows: pick a star    Space: light it    Esc: leave"

	hint = label(layer, Rect2(0, 516, 1280, 40), 28, Color("#fff0c0"), true)
	hint.add_theme_constant_override("outline_size", 3)
	_set_hint("")
	purse = gold(written(layer, Rect2(1170, 18, 100, 34), 24))
	icon(purse, Vector2(-22, 18), 34).texture = main.picture("cinder")
	bubble = label(layer, Rect2(0, 0, 520, 60), 20, Color("#fff8e0"), true)
	bubble.visible = false
	# The hearth uses the same painted dialogue frame and speaker tab as the road.
	box = Panel.new()
	box.position = Vector2(24, 568)
	box.size = Vector2(1232, 136)
	box.add_theme_stylebox_override("panel", _painted_frame("box", 34))
	box.visible = false
	faces = load(ProjectSettings.globalize_path("res://").path_join("../portraits/portraits.gd").simplify_path()).new()
	layer.add_child(faces)
	layer.add_child(box)
	tab = Panel.new()
	tab.size = Vector2(330, 82)
	tab.add_theme_stylebox_override("panel", _painted_frame("tab", 30))
	box.add_child(tab)
	who = gold(label(tab, Rect2(32, 13, 266, 32), 25, Color("#ffcf70"), true))
	rank = label(tab, Rect2(32, 45, 266, 26), 18, Color("#f2d9a0"), true)
	words = label(box, Rect2(56, 26, 1120, 104), 28, Color("#f6dc9a"))
	var flame := icon(box, Vector2(1192, 104), 38)
	flame.texture = ImageTexture.create_from_image(Image.load_from_file(main.asset("../greybox/ui/art/pip-flame.png")))
	flame.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	fade = ColorRect.new()
	fade.color = Color(1.0, 0.86, 0.74, 0.0)
	fade.size = SIZE
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(fade)
	refresh()
	purse.visible = main.stage > 0  # cinders wait until the Star-reader comes
	if main.guide_practice:
		practice_arrow = Sprite3D.new()
		practice_arrow.texture = ImageTexture.create_from_image(Image.load_from_file(main.asset("art/tutorial_arrow.svg")))
		practice_arrow.pixel_size = 0.014
		practice_arrow.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		practice_arrow.shaded = false
		practice_arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		practice_arrow.hide()
		main.add_child(practice_arrow)
	if main.stage > 0 or died or trained:
		met_keeper = true
		gate_open = true
		main.snow.visible = false
		main.portal.set_shader_parameter("open", 1.0)
		main.gate_body.queue_free()
	if not main.wake_dialogue.is_empty():
		main.her.hide()
		busy = true
		fade.color = Color.BLACK
		light_ember()
		var wake := create_tween()
		wake.tween_property(fade, "color:a", 0.0, 0.75)
		wake.tween_interval(1.25)
		wake.tween_callback(func():
			main.her.show()
			busy = false
			fade.color = Color(1.0, 0.86, 0.74, 0.0)
			over_t = 0.35)
		over_t = 0.0


## Called by hearth.gd each physics step, after she has moved.
func tick(dt: float) -> void:
	handoff_cooldown = maxf(0.0, handoff_cooldown - dt)
	var accept := handoff_cooldown == 0.0 and Input.is_action_just_pressed("ui_accept")
	# The first gate opens when the thaw following Danu's last line finishes.
	var practice_ready: bool = main.practice_available and gate_open and not (opening or busy or box.visible or leaving)
	if practice_arrow:
		practice_arrow.visible = practice_ready
		practice_arrow.position = main.dummy_at + Vector3.UP * (main.dummy_height + 0.64 + 0.08 * sin(main.time * 3.0))
	if ember:
		float_ember(dt * 3.0 if not main.wake_dialogue.is_empty() else dt)
	if not main.wake_dialogue.is_empty() and not main.her.visible:
		return
	if opening:  # she has walked to the fire: the Hearthkeeper speaks, each line following the last by itself
		if not opened and main.auto.is_empty():
			opened = true
			met_keeper = true
			say(open_lines, func():
				opening = false  # the player has her from here
				melt())
		elif box.visible:
			line_t -= dt
			if line_t <= 0.0:
				say_next()
		return
	if over_t > 0.0 and handoff_slot.is_empty() and not service_open:
		over_t -= dt
		bubble.position = main.cam.unproject_position(main.heads.get(over_who, main.her.position + Vector3(0, 1.8, 0))) / 1.5 - Vector2(260, 60)
		if over_t <= 0.0:
			hear()
	if leaving:
		fade.color.a = minf(1.0, fade.color.a + dt / 1.5)
		if fade.color.a >= 1.0 and main.campaign_return != "":
			leaving = false
			if leaving_for_practice:
				practice_requested.emit()
			else:
				main.gate_crossed.emit()
		return
	if service_open:
		if offer_reply.is_valid() and talk.is_empty():
			if Input.is_action_just_pressed("ui_left") or Input.is_action_just_pressed("ui_right"):
				_focus_offer(not pay_selected)
			elif Input.is_action_just_pressed("ui_cancel"):
				_answer_offer(false)
			elif accept:
				_answer_offer(pay_selected)
		elif box.visible and accept:
			say_next()
		return
	if not handoff_slot.is_empty():
		return
	if in_shop:
		shopping(accept)
		return
	if not runner_choices.is_empty():
		choose_starter(accept)
		return
	if box.visible:
		if accept:
			say_next()
		return
	var p: Vector3 = main.her.position
	if practice_ready and p.distance_to(main.dummy_at) < 1.55:
		_set_hint("Space / A · Play tutorial")
		if accept:
			_set_hint("")
			leaving_for_practice = true
			leaving = true
			busy = true
		return
	var near_keeper: bool = p.distance_to(main.people_pos["Hearthkeeper"]) < 1.5
	var near_reader: bool = main.stage > 0 and p.distance_to(main.talk_spot["Star-reader"]) < 1.3
	var other := ""
	for o in OTHERS:
		if main.talk_spot.has(o) and p.distance_to(main.talk_spot[o]) < 1.5:
			other = o
	_set_hint("Space: talk" if near_keeper or near_reader or other != "" else "")
	if other != "":
		_set_hint("Space / A · Speak to " + ("Faolán" if other == "Old runner" else "Seanchán"))
	var nearest := {}
	var distance := 1.35
	if near_keeper:
		distance = minf(distance, p.distance_to(main.people_pos["Hearthkeeper"]))
	if near_reader:
		distance = minf(distance, p.distance_to(main.talk_spot["Star-reader"]))
	if other != "":
		distance = minf(distance, p.distance_to(main.talk_spot[other]))
	for slot: Dictionary in main.waiting:
		if slot.returning:
			continue
		var gap := p.distance_to(slot.body.position)
		if gap < distance:
			nearest = slot
			distance = gap
	if not nearest.is_empty():
		_set_hint("Space / A · Speak to " + str(main.BEARERS[nearest.key].name))
		if accept:
			_open_handoff(nearest)
		return
	if accept and near_keeper:
		if met_keeper:
			say(lines("hearth_opening").slice(-1), Callable())
		else:
			met_keeper = true
			say(lines("hearth_opening"), melt)
	elif accept and near_reader:
		if met_reader:
			open_shop()
		else:
			met_reader = true
			say(lines("realtin_stars"), open_shop)
	elif accept and other != "":
		var next := _open_service.bind(other) if service_requested.has_connections() else (open_runner if other == "Old runner" else Callable())
		if met.has(other) and service_requested.has_connections():
			next.call()
		else:
			var meeting := lines(OTHERS[other])
			say(meeting.slice(-1) if met.has(other) else meeting, next)
		met[other] = true
	if main.wake_dialogue.is_empty() and main.stage > 0 and not heard and p.x < -3.4:
		heard = true
		over = lines("hearth_overheard")
		hear()
	if gate_open and p.z < main.L.gate.z + 0.2:
		leaving = true
		busy = true


func _hold_hearth_menu() -> void:
	busy = true
	_set_hint("")
	resume_bubble = bubble.visible
	bubble.hide()
	if over_t > 0.0 and main.voice_p.playing:
		main.voice_p.stream_paused = true
	main.dim_to = 1.0


func _open_service(npc: String) -> void:
	service_open = true
	_hold_hearth_menu()
	service_requested.emit(npc, _finish_service)


func _finish_service() -> void:
	service_open = false
	_release_hearth_menu()


func ask_service(what: Array, price: int, reply: Callable) -> void:
	if offer_buttons.is_empty():
		var skin := StyleBoxEmpty.new()
		var paint := ImageTexture.create_from_image(Image.load_from_file(main.asset("../greybox/ui/art/box.png")))
		var material: ShaderMaterial = main.shader_mat(OFFER_FRAME, {"button_size": OFFER_SIZE})
		for i in 2:
			var button := Button.new()
			button.position = Vector2(52 + i * 300, -76)
			button.size = OFFER_SIZE
			var background := TextureRect.new()
			background.texture = paint
			background.material = material
			background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			background.mouse_filter = Control.MOUSE_FILTER_IGNORE
			background.show_behind_parent = true
			button.add_child(background)
			background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			button.focus_mode = Control.FOCUS_NONE
			button.add_theme_font_override("font", title)
			button.add_theme_font_size_override("font_size", 22)
			for state in ["normal", "hover", "pressed"]:
				button.add_theme_stylebox_override(state, skin)
				button.add_theme_color_override("font_color" if state == "normal" else "font_" + state + "_color", GOLD)
			button.pressed.connect(_answer_offer.bind(i == 0))
			button.mouse_entered.connect(_focus_offer.bind(i == 0))
			box.add_child(button)
			offer_buttons.append(button)
	offer_buttons[0].text = "Pay %d cinders" % price
	offer_buttons[1].text = "Maybe later"
	offer_reply = reply
	_focus_offer(false)
	say(what, Callable())


func _focus_offer(pay: bool) -> void:
	pay_selected = pay
	for i in offer_buttons.size():
		offer_buttons[i].modulate = Color.WHITE if (i == 0) == pay else Color(0.67, 0.64, 0.72)


func _answer_offer(pay: bool) -> void:
	if not offer_reply.is_valid() or not talk.is_empty():
		return
	var reply := offer_reply
	offer_reply = Callable()
	for button in offer_buttons:
		button.hide()
	say_next()
	handoff_cooldown = 0.18
	reply.call(pay)


func _open_handoff(slot: Dictionary) -> void:
	handoff_slot = slot
	_hold_hearth_menu()
	var guest: Dictionary = main.BEARERS[slot.key]
	var invitation := lines("hearth_handoff", "", slot.key)
	var line := str(invitation[0][1]) if not invitation.is_empty() else ""
	handoff_requested.emit(guest.name, main.BEARERS[main.bearer].name, line, _finish_handoff)


func _finish_handoff(pass_flame: bool) -> void:
	if handoff_slot.is_empty():
		return
	if pass_flame:
		main.hand_flame(handoff_slot)
	handoff_slot = {}
	_release_hearth_menu()


func _release_hearth_menu() -> void:
	handoff_cooldown = 0.15
	bubble.visible = resume_bubble
	if main.voice_p.stream_paused:
		main.voice_p.stream_paused = false
	main.dim_to = 0.0
	busy = false


## The opening's ember (Justin, 2026-11-24: "an ember float out of it and towards the girl"): a small bright star of
## fire with its own light. It rises out of the flames, drifts across to her and fades into her chest.
func light_ember() -> void:
	ember = Sprite3D.new()
	ember.texture = star_tex
	ember.pixel_size = 0.5 / star_tex.get_width()
	ember.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	ember.shaded = false
	ember.no_depth_test = true
	ember.modulate = Color(1.0, 0.86, 0.5)
	var halo := Sprite3D.new()  # a soft round glow behind it, so it reads apart from the fire's own sparks
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(1.0, 0.72, 0.3, 0.75), Color(1.0, 0.45, 0.1, 0.0)])
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 128
	gt.height = 128
	halo.texture = gt
	halo.pixel_size = 0.9 / 128.0
	halo.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	halo.shaded = false
	halo.no_depth_test = true
	halo.render_priority = -1
	ember.add_child(halo)
	var l := OmniLight3D.new()
	l.light_color = Color("#ff9a3c")
	l.light_energy = 1.6
	l.omni_range = 2.2
	ember.add_child(l)
	main.add_child(ember)
	ember_t = 0.0


func float_ember(dt: float) -> void:
	ember_t += dt
	var a: Vector3 = main.fire_at + Vector3(0, 0.6, 0)
	var b: Vector3 = main.fire_at + Vector3(0.5, 2.7, 0.6)
	var c: Vector3 = main.her.position + Vector3(0, 0.95, 0.12)
	var k := smoothstep(0.0, 1.0, minf(ember_t / 6.0, 1.0))
	var sway := Vector3(sin(ember_t * 2.3) * 0.12, sin(ember_t * 3.1) * 0.05, 0) * (1.0 - k * 0.7)
	ember.position = a.lerp(b, k).lerp(b.lerp(c, k), k) + sway
	ember.scale = Vector3.ONE * (1.0 + 0.15 * sin(ember_t * 9.0)) * lerpf(1.3, 0.75, k)
	var gone := clampf((ember_t - 6.0) / 1.5, 0.0, 1.0)  # having reached her, it fades into her
	ember.modulate.a = 1.0 - gone
	for part in ember.get_children():
		if part is Sprite3D:
			part.modulate.a = 1.0 - gone
		else:
			part.light_energy = 1.6 * (1.0 - gone)
	if gone >= 1.0:
		ember.queue_free()
		ember = null


## Which stars are lit, kept between visits and read by the walk: hearth/save/stars.json, {"lit": [16 true/false in
## STARS' order], "names": [the 16 names]}. Index 1 is the second trinket slot, 7 the third.
func save_stars() -> void:
	if "--demo" in OS.get_cmdline_user_args() or "--review-fire" in OS.get_cmdline_user_args():
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(main.stars_path.get_base_dir()))
	var names := []
	for s in STARS:
		names.append(s[0])
	FileAccess.open(main.stars_path, FileAccess.WRITE).store_string(JSON.stringify({"lit": lit, "names": names}, " "))


## The story chat's lines for a scene (notes/lines/<scene>.txt;"Speaker: words", "#" notes, "==" starts a block).
## `block` is "first" (the lines before the first "=="), "later" (one "== later" block at random) or a block's own
## name ("after spring"); `tag` is "" for a block's opening lines or "on buy", "too poor", "all lit" for a part of it.
## Returns [[speaker key, words], ...], or [] when there is no such file, block or part.
func lines(scene: String, tag := "", block := "first") -> Array:
	var path := ProjectSettings.globalize_path("res://").path_join("../notes/lines/%s.txt" % scene)
	if not FileAccess.file_exists(path):
		return []
	const KEYS := {"Danu": "Hearthkeeper", "Aodhnait": "Lightbearer", "Réaltín": "Star-reader"}
	var blocks: Array = [{"name": "first", "parts": {}}]
	var cur := ""
	var count := 0
	var recording := ""
	var ember_cue := false
	for raw in FileAccess.get_file_as_string(path).split("\n"):
		var s := raw.strip_edges()
		if s.begins_with("=="):
			blocks.append({"name": s.trim_prefix("==").strip_edges(), "parts": {}})
			cur = ""
		elif s.begins_with("#"):
			var note_ := s.trim_prefix("#").strip_edges().to_lower()
			if note_.begins_with("voice "):
				recording = note_.trim_prefix("voice ")
			elif note_ == "ember":
				ember_cue = true
			elif note_ in ["on buy", "too poor", "all lit"]:
				cur = note_
		elif ":" in s:
			var p := s.split(":", true, 1)
			if not blocks[-1].parts.has(cur):
				blocks[-1].parts[cur] = []
			count += 1  # the file's spoken lines from 1: a voiced read is audio/lines/<scene>-<count>.wav
			blocks[-1].parts[cur].append([KEYS.get(p[0].strip_edges(), p[0].strip_edges()), p[1].strip_edges().replace("'", "’"),
				recording if recording != "" else "../lines/%s-%d" % [scene, count], ember_cue])
			recording = ""
			ember_cue = false
	var fit: Array = blocks.filter(func(b): return b.name == block and b.parts.has(tag))
	return [] if fit.is_empty() else fit.pick_random().parts[tag]


func shop_line(tag: String) -> String:
	var l := lines("realtin_stars", tag, "later")
	return "" if l.is_empty() else l[0][1]


func say(what: Array, then: Callable) -> void:
	talk = what.duplicate()
	after = then
	busy = true
	_set_hint("")
	say_next()


func say_next() -> void:
	if talk.is_empty():
		main.speak("")
		faces.hide_all()
		main.dim_to = 0.0
		box.visible = false
		busy = false
		var f := after
		after = Callable()
		if f.is_valid():
			f.call()
		return
	var l: Array = talk.pop_front()
	var speaker: Array = NAMES.get(l[0], [l[0], ""])
	who.text = speaker[0]
	faces.show_speaker(l[0])
	main.dim_to = 1.0
	rank.text = speaker[1]
	tab.position = Vector2(40.0 if l[0] == "Lightbearer" else 862.0, 14.0 - tab.size.y)
	words.text = l[1]
	if offer_reply.is_valid():
		for button in offer_buttons:
			button.visible = talk.is_empty()
	var recording := recorded_line(l)
	main.speak(recording)
	line_t = main.voice_p.stream.get_length() if recording != "" else 1.2 + 0.055 * l[1].length()
	if opening and l[3]:  # "Give me your hands. ... There."
		light_ember()
	box.visible = true


func recorded_line(line: Array) -> String:
	var read := str(line[2])
	return read if FileAccess.file_exists(main.asset("../audio/hearth/%s.wav" % read)) else ""


## The next overheard line, shown over the head of whoever says it.
func hear() -> void:
	bubble.visible = not over.is_empty()
	if over.is_empty():
		if not main.wake_dialogue.is_empty():
			main.wake_dialogue = ""
			wake_completed.emit()
		return
	var l: Array = over.pop_front()
	over_who = l[0]
	bubble.text = l[1]
	over_t = 1.4 + 0.055 * l[1].length()
	var read := recorded_line(l)
	if read != "":
		main.speak(read)
		over_t = main.voice_p.stream.get_length()
		bubble.visible = not read.begins_with("../lines/")  # a voiced wake has no words on screen


func rewards_save(name: String) -> String:
	return OS.get_data_dir().path_join("Godot/app_userdata/Little Flame greybox").path_join(name)


func open_runner() -> void:
	var unlocked_path := rewards_save("b1_unlocked.json")
	var unlocked = JSON.parse_string(FileAccess.get_file_as_string(unlocked_path)) if FileAccess.file_exists(unlocked_path) else null
	if not unlocked is Dictionary or unlocked.is_empty():
		say(lines("hearth_runner", "", "empty"), Callable())
		return
	runner_choices = unlocked.keys()
	runner_choices.sort()
	runner_choices.push_front("")
	var path := rewards_save("b1_starter_trinket.json")
	var previous = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	runner_pick = maxi(0, runner_choices.find(previous))
	busy = true
	who.text = "Faolán"
	rank.text = "Starting trinket"
	tab.position = Vector2(862, 14.0 - tab.size.y)
	box.visible = true
	choose_starter(false)


func choose_starter(accept: bool) -> void:
	var step := int(Input.is_action_just_pressed("ui_right")) - int(Input.is_action_just_pressed("ui_left"))
	runner_pick = posmod(runner_pick + step, runner_choices.size())
	var selected: String = runner_choices[runner_pick]
	words.text = "%s\nLeft / Right to choose   ·   Space to confirm   ·   Esc to close" % ("Start without a trinket" if selected.is_empty() else selected.capitalize())
	if accept and not "--demo" in OS.get_cmdline_user_args() and not "--review-fire" in OS.get_cmdline_user_args():
		var file := FileAccess.open(rewards_save("b1_starter_trinket.json"), FileAccess.WRITE)
		if file == null:
			words.text = "Could not save your choice. Press Space to try again."
			return
		file.store_string(JSON.stringify(selected))
	if accept or Input.is_action_just_pressed("ui_cancel"):
		runner_choices.clear()
		busy = false
		box.visible = false


## The snow at the gate melts once the Hearthkeeper has lit her flame, and the gate is open.
func melt() -> void:
	var s: Sprite3D = main.snow
	s.alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED
	var tw := create_tween().set_parallel()
	tw.tween_property(s, "scale:y", 0.15, 3.0)
	tw.tween_property(s, "modulate:a", 0.0, 3.0)
	tw.tween_method(func(v: float): main.portal.set_shader_parameter("open", v), 0.0, 1.0, 3.0)
	tw.chain().tween_callback(func():
		main.gate_body.queue_free()
		gate_open = true
		opening_completed.emit())


func open_shop() -> void:
	in_shop = true
	busy = true
	shop.visible = true
	pick = maxi(0, lit.find(false))
	refresh()
	note(shop_line("") if lit.has(false)
			else shop_line("all lit"))


func shopping(accept: bool) -> void:
	var step := int(Input.is_action_just_pressed("ui_right")) - int(Input.is_action_just_pressed("ui_left"))
	if step != 0:
		pick = posmod(pick + step, 16)
		refresh()
		said.text = ""
	elif accept and not lit[pick]:
		if cinders < STARS[pick][2]:
			note(shop_line("too poor"))
		else:
			var remaining: int = cinders - STARS[pick][2]
			lit[pick] = true
			if main.buy_star.is_valid():
				if not main.buy_star.call(remaining, lit):
					lit[pick] = false
					note("Could not save the purchase. Try again.")
					return
			else:
				save_stars()
			cinders = remaining
			refresh()
			note(shop_line("on buy") if lit.has(false)
					else shop_line("all lit"))
	elif Input.is_action_just_pressed("ui_cancel"):
		in_shop = false
		busy = false
		shop.visible = false
		box.visible = false


func note(line: String) -> void:
	said.text = line


## Shows which stars are lit, in the shop and in the sky over the court: an unlit star is a faint ring.
func refresh() -> void:
	purse.text = str(cinders)
	for i in 16:
		var col: Color = SEASONS[i / 4].color
		ui_stars[i].texture = star_tex if lit[i] else ring_tex
		ui_stars[i].modulate = Color(1.0, 0.97, 0.88) if lit[i] else Color(1.0, 0.95, 0.85)
		ui_stars[i].scale = Vector2.ONE if lit[i] else Vector2(0.4, 0.4)
		var s: Sprite3D = sky_stars[i]
		s.texture = star_tex if lit[i] else ring_tex
		s.pixel_size = (3.4 if lit[i] else 1.1) / s.texture.get_width()
		s.modulate = col.lerp(Color.WHITE, 0.25) if lit[i] else Color(col.lerp(Color.WHITE, 0.4), 0.22)
	var glow := []
	for k in 4:
		var g: float = 0.1 + 0.225 * lit.slice(k * 4, k * 4 + 4).count(true)
		glow.append(g)
		for ln in sky_lines.slice(k * 3, k * 3 + 3):
			ln.albedo_color.a = g * 0.6
	sky_figs.set_shader_parameter("glow", Vector4(glow[0], glow[1], glow[2], glow[3]))
	var at: Vector2 = SEASONS[pick / 4].at[pick % 4] * SIZE
	cursor.position = at - cursor.size / 2.0
	tip.position = Vector2(clampf(at.x - 60, 10, 960), 428)  # under the figures, as in the concept
	tip_line.points = PackedVector2Array([at + Vector2(4, 16), tip.position + Vector2(90, 0)])
	tip_name.text = STARS[pick][0]
	tip_what.text = STARS[pick][1]
	tip_cost.text = "Lit" if lit[pick] else str(STARS[pick][2])
	tip_cinder.visible = not lit[pick]

func _painted_frame(art: String, margin: int) -> StyleBoxTexture:
	var skin := StyleBoxTexture.new()
	skin.texture = ImageTexture.create_from_image(Image.load_from_file(main.asset("../greybox/ui/art/%s.png" % art)))
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		skin.set_texture_margin(side, margin)
	return skin


func icon(parent: Node, at: Vector2, side: float) -> TextureRect:
	var t := TextureRect.new()
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_SCALE
	t.size = Vector2(side, side)
	t.position = at - t.size / 2.0
	t.pivot_offset = t.size / 2.0
	parent.add_child(t)
	return t


func _set_hint(text: String) -> void:
	hint.text = text
	hint.visible = not text.is_empty()


func label(parent: Node, r: Rect2, font: int, col: Color, centred := false) -> Label:
	var l := Label.new()
	l.position = r.position
	l.size = r.size
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_override("font", pen)
	l.add_theme_font_size_override("font_size", font)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0.05, 0.03, 0.12))
	l.add_theme_constant_override("outline_size", 6)
	if centred:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(l)
	return l


## A line in the game's pen hand, warm cream.
func written(parent: Node, r: Rect2, font: int, centred := false) -> Label:
	var l := label(parent, r, font, CREAM, centred)
	l.add_theme_constant_override("outline_size", 2)
	return l


## A gold name or price in the title hand.
func gold(l: Label) -> Label:
	l.add_theme_font_override("font", title)
	l.add_theme_color_override("font_color", Color("#F2B640"))
	l.add_theme_color_override("font_outline_color", Color("#341604"))
	l.add_theme_constant_override("outline_size", 4)
	return l


## Where a star of the shop's painting stands in the sky over the court, left of the arch.
func sky_at(p: Vector2) -> Vector3:
	var o: Vector3 = main.sky_point(0.03, -0.06, -55.0)
	return o + (main.sky_point(0.45, -0.06, -55.0) - o) * p.x + (main.sky_point(0.03, 0.36, -55.0) - o) * p.y
