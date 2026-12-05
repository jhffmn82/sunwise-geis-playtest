extends Node3D
## The hearth: a 2.5D court. Built from layout.json (metres; x east, z south; the camera looks north at the gate).
## The walls, the gate, the platform, the telescope, the fire pit and the chair are 3D models (models/*.glb, made
## from their paintings by tools/tripo_models.py), lit by the fire and the night; the floor is its painting laid
## flat; the people, the flames and the smaller props are painted cards standing among them. A stand-in of her
## height walks it in four directions, arrow keys. visit.gd runs the visit on top.
##   -- --grey    plain grey blocks with labels, for layout work
##   -- --after1  the hearth once Spring's boss has been beaten: the Star-reader and her telescope have arrived
##   -- --after2, --after3  after Summer's (the old runner in his yard) and Autumn's (the almanac-keeper at his desk)
##   -- --demo    play the filmed walk (layout.json: "visit", or "demo" in grey), then quit

const LEAN := 1.08  # a card is painted from above and stands upright: stretched by what the camera's tilt takes
const FRONT := -PI / 2.0
const METRES_PER_STEP := 0.80
const COURT := Vector3(0.82, 0.84, 0.91)
const FIRE_ENERGY := 6.4
const WARM := Color(1.0, 0.93, 0.82)
const COOL := Color(0.46, 0.45, 0.74)

## A painting repeated as mirror images of itself, so no seam shows.
const MIRROR := """
shader_type spatial;
render_mode cull_disabled LIT;
uniform sampler2D t: source_color, filter_linear_mipmap, repeat_enable;
uniform vec2 s;
uniform vec3 tint = vec3(1.0);
void fragment() {
	vec2 u = UV * s;
	u = 1.0 - abs(1.0 - mod(u, 2.0));
	ALBEDO = texture(t, u).rgb * tint;
	ROUGHNESS = 1.0;
}
"""

## Keep the original brushwork visible even in the darkest gaps between stars.
const SKY_PAINT := """
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D t : source_color, filter_linear_mipmap;
uniform vec4 zenith : source_color;
uniform vec4 horizon : source_color;
void fragment() {
	vec3 sky = mix(zenith.rgb, horizon.rgb, smoothstep(0.2, 0.85, UV.y));
	ALBEDO = sky + (1.0 - sky) * texture(t, UV).rgb * 0.85;
}
"""

## A painted figure is lit by the fire: `n` is which way each point of the paint faces (tools/normals.py). The side
## toward the fire is warmed and the far side cooled; the paint is tinted, nothing is laid over it. `fwd` draws the
## feet that far nearer the camera, so toes painted below her heels are not cut off by the floor.
const SHADE := """
uniform sampler2D n: filter_linear;
uniform vec3 fire;
uniform float fwd;
varying vec3 wp;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 p = PROJECTION_MATRIX * v;
	vec4 q = PROJECTION_MATRIX * (v + vec4(0.0, 0.0, fwd * clamp(1.0 - VERTEX.y / 0.6, 0.0, 1.4), 0.0));
	POSITION = vec4(p.xy, q.z / q.w * p.w, p.w);
}
vec3 shade(vec3 c, vec2 uv, float mirror) {
	vec3 m = texture(n, uv).rgb * 2.0 - 1.0;
	m.x *= mirror;
	vec3 to = fire - wp;
	float d = dot(normalize(m), normalize(to));
	float near = clamp(1.6 - length(to) / 7.0, 0.45, 1.0);
	vec3 tint = mix(vec3(0.6, 0.58, 0.88), vec3(1.0) + vec3(0.36, 0.18, 0.0) * near, smoothstep(-0.35, 0.75, d));
	return c * tint + c * vec3(1.0, 0.7, 0.4) * pow(max(d, 0.0), 4.0) * (1.0 - m.z) * 0.6 * near;
}
"""

## Her card: a frame of her sheet, lit by the fire.
const HER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_prepass_alpha;
uniform sampler2D t: source_color, filter_linear;
SHADE
void fragment() {
	vec4 c = texture(t, UV);
	ALBEDO = shade(c.rgb, UV, 1.0) * 1.1;
	ALPHA = c.a;
}
"""

## A painted figure standing idle: her chest rises and falls and she sways a little. The paint is moved; it is
## still the one painting.
const IDLE := """
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D t: source_color, filter_linear_mipmap;
uniform float phase;
uniform float flip;
uniform float sway = 1.0;
uniform vec2 cells = vec2(1.0);
uniform vec2 cell = vec2(0.0);  // the frame's column and row in the sheet, whole numbers
uniform vec2 cell2 = vec2(0.0);
uniform float blend = 0.0;
SHADE
void fragment() {
	vec2 uv = (UV - 0.5) * 1.08 + 0.5;
	uv.x = mix(uv.x, 1.0 - uv.x, flip);
	float h = 1.0 - uv.y;
	uv.y = 1.0 - h / (1.0 + sway * 0.016 * sin(TIME * 1.5 + phase) * smoothstep(0.35, 0.95, h));
	uv.x += sway * 0.007 * sin(TIME * 0.7 + phase * 1.7) * h * h;
	vec2 in_cell = clamp(uv, 0.003, 0.997);
	vec2 at = (cell + in_cell) / cells;
	vec4 c = texture(t, at);
	if (blend > 0.0) {
		c = mix(c, texture(t, (cell2 + in_cell) / cells), blend);
	}
	ALBEDO = shade(c.rgb, at, 1.0 - 2.0 * flip) * 1.12;
	ALPHA = c.a * step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
"""

## The gate as a portal: Spring's dawn seen through a surface that ripples. `open` is 0 while the snow shuts it
## (dim and grey) and 1 once it has melted.
const PORTAL := """
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D t: source_color, filter_linear_mipmap;
uniform sampler2D n: repeat_enable;
uniform float open;
void fragment() {
	vec2 c = UV - 0.5;
	float r = length(c);
	float w1 = texture(n, UV * 0.6 + vec2(TIME * 0.03, TIME * 0.05)).r - 0.5;
	float w2 = texture(n, UV * 0.9 + vec2(-TIME * 0.04, TIME * 0.02) + 0.37).r - 0.5;
	vec2 uv = UV + vec2(w1, w2) * 0.11 + c * sin(r * 20.0 - TIME * 2.2) * 0.016;
	vec3 col = texture(t, vec2(uv.x, 0.06 + uv.y * 0.6)).rgb;
	col = col * vec3(0.82, 0.86, 0.92) + vec3(0.05, 0.04, 0.03) * smoothstep(0.22, 0.6, r) * open;
	col = mix(vec3(dot(col, vec3(0.33))) * vec3(0.28, 0.32, 0.55), col, open);
	ALBEDO = col;
	ALPHA = (UV.y > 0.5 || r < 0.5) ? 1.0 : 0.0;  // the shape of the arch: square below, round above
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
"""

## A tile of floor, repeated, lit by the fire, with fine brush strokes laid over it so it holds up close.
const TILED := """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D t: source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D d: source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 s;
uniform vec3 tint = vec3(1.0);
void fragment() {
	float l = dot(texture(d, UV * s * 2.3).rgb, vec3(0.333));
	vec3 stone = texture(t, UV * s).rgb;
	float value = dot(stone, vec3(0.2126, 0.7152, 0.0722));
	ALBEDO = mix(vec3(value), stone, 0.54) * tint * (0.84 + 0.42 * l);
	ROUGHNESS = 1.0;
}
"""

## A model's own painted texture, with fine brush strokes laid over it from three sides (its own texture is coarse).
const MODEL := """
shader_type spatial;
uniform sampler2D t: source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D d: source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 tint = vec3(1.0);
varying vec3 wp;
varying vec3 wn;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec3 b = abs(wn);
	b /= b.x + b.y + b.z;
	vec3 det = texture(d, wp.zy * 0.45).rgb * b.x + texture(d, wp.xz * 0.45).rgb * b.y + texture(d, wp.xy * 0.45).rgb * b.z;
	vec3 paint = texture(t, UV).rgb;
	float value = dot(paint, vec3(0.2126, 0.7152, 0.0722));
	ALBEDO = mix(vec3(value), paint, 0.78) * tint * clamp(0.86 + 0.5 * dot(det, vec3(0.333)), 0.85, 1.2);
	ROUGHNESS = 1.0;
}
"""

var L: Dictionary
var fire_light: OmniLight3D
var portal: ShaderMaterial
var grey := false
var her: CharacterBody3D
var card: Sprite3D
var cam: Camera3D
var fires: Array = []
var snow: Sprite3D
var gate_body: StaticBody3D
var visit: Node
var stage := 0  # how many biomes' bosses have been beaten; people and props marked "after" n arrive at stage n
var people_pos := {}  # name -> where she stands
var steps: Array = []  # her footsteps, one at random each step
var step_p: AudioStreamPlayer
var voice_p: AudioStreamPlayer
var films: Array = []  # the people's filmed idles: each a sheet, its order of frames and its material
var turned: Array = []  # the people's painted cards: each turns about its foot to face the camera
var heads := {}  # name -> just over her head
var talk_spot := {}  # name -> where the heroine stands to talk to her
var faces := {}
var sets := {}  # her painted sets (art/her, tools/her_sheets.py): name -> {tex, n, rows, loop}
var facing := "down"
var playing := ""
var play_t := 0.0
var tex := {}
var models := {}
var shaders := {}
var court_env: Environment
var dim_to := 0.0  # how far the court is darkened behind a talk's portraits
var dim_now := 0.0
var demo: Array = []
var auto: Array = []  # [x, z] places she walks to by herself (the opening); the player and the demo wait
var held := ""
var wait := 0.0
var axis := 0
var time := 0.0
var centre := Vector3(0, 0, 0.5)
var fire_at: Vector3


const BEARERS := {
	"autumn": {"name": "Aodhnait", "title": "the fire fae", "speed": 120},
	"spring": {"name": "BlÃ¡thnaid", "title": "the bloom fae", "speed": 110},
	"summer": {"name": "Gaothnait", "title": "the wind fae", "speed": 110},
	"winter": {"name": "Fionnait", "title": "the frost fae", "speed": 90},
	"night": {"name": "Ethniu", "title": "the hooded girl", "speed": 120},
}
const FIRE_SLOTS := {"Fire fae": "autumn", "Bloom fae": "spring", "Wind fae": "summer", "Frost fae": "winter", "Hooded girl": "night"}

var unlocked_bearers: Array[String] = []
var bearer := "autumn"
var bearer_packs := {}
var waiting: Array[Dictionary] = []
var fireside_places := {}
var handoff_camera_offset := Vector3.ZERO
signal bearer_changed(key: String)
signal gate_crossed
var campaign_return := ""
var wake_dialogue := ""
var practice_available := false
var guide_practice := false
var dummy_at := Vector3.ZERO
var dummy_height := 0.0
var road_cinders := 0
var saved_stars: Array = []
var buy_star: Callable
var stars_path := "res://save/stars.json"

func asset(file: String) -> String:
	return ProjectSettings.globalize_path(get_script().resource_path.get_base_dir()).path_join(file).simplify_path()


func _ready() -> void:
	L = JSON.parse_string(FileAccess.get_file_as_string(asset("layout.json")))
	grey = campaign_return.is_empty() and "--grey" in OS.get_cmdline_user_args()
	for k in 4:
		if "--after%d" % k in OS.get_cmdline_user_args():
			stage = k
	for f in ["down", "up", "left", "right"]:
		faces[f] = picture("standin_" + f)
	var g: Dictionary = L.gate
	var fire: Dictionary = L.fire
	var wh: float = L.wall_h
	fire_at = Vector3(fire.x, 0, fire.z)
	var pts := PackedVector2Array()
	for p in L.outline:
		pts.append(Vector2(p[0], p[1]))

	# the night and the fire light the models; cards and people carry their own painted light
	var env := Environment.new()
	court_env = env
	env.adjustment_enabled = true
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#0c1034")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#a59ce0")
	env.ambient_light_energy = 0.75 if grey else 0.22
	env.glow_enabled = not grey
	env.glow_intensity = 0.3
	env.glow_bloom = 0.03
	env.ssao_enabled = not grey
	env.ssao_intensity = 2.5
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var streaming := OS.has_environment("SUNWISE_PREVIEW_PORT")
	get_viewport().msaa_3d = Viewport.MSAA_2X if streaming else Viewport.MSAA_4X
	get_viewport().scaling_3d_scale = 1.0 if streaming else 2.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var glow := OmniLight3D.new()
	fire_light = glow
	glow.position = fire_at + Vector3(0, 1.8, 0)
	glow.light_color = Color("#ffb060")
	glow.light_energy = 4.0 if grey else FIRE_ENERGY
	glow.omni_range = 13.0
	glow.omni_attenuation = 1.7
	glow.shadow_enabled = not grey
	glow.shadow_opacity = 0.64
	glow.shadow_bias = 0.01  # at the default her shadow began a hand's width from her feet
	glow.shadow_normal_bias = 0.0
	add_child(glow)
	if not grey:
		var moon := DirectionalLight3D.new()
		moon.light_color = Color("#b9c9ed")
		moon.light_energy = 0.48
		moon.rotation_degrees = Vector3(-38, 155, 0)  # from behind the far walls: their tops catch a cool edge
		moon.shadow_enabled = true
		moon.shadow_opacity = 0.24
		moon.directional_shadow_max_distance = 40.0
		moon.shadow_bias = 0.0  # at the defaults the people's moon shadows began a foot from their feet
		moon.shadow_normal_bias = 0.0
		add_child(moon)

	# the floor, in the outline's shape
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = lo.min(p)
		hi = hi.max(p)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	var vs := PackedVector3Array()
	var ns := PackedVector3Array()
	var uvs := PackedVector2Array()
	for p in pts:
		vs.append(Vector3(p.x, 0, p.y))
		ns.append(Vector3.UP)
		uvs.append((p - lo) / (hi - lo))
	arr[Mesh.ARRAY_VERTEX] = vs
	arr[Mesh.ARRAY_NORMAL] = ns
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = Geometry2D.triangulate_polygon(pts)
	var fm := ArrayMesh.new()
	fm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var floor_mi := MeshInstance3D.new()
	floor_mi.mesh = fm
	# The flat court receives the figures' shadows. Casting its own causes stripes across the stones.
	floor_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if grey:
		var floor_mat := mat(Color("#6a6480"))
		floor_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		floor_mi.material_override = floor_mat
	else:  # one tile of flagstones repeated at about 4 m, lit by the fire
		floor_mi.material_override = shader_mat(TILED, {"t": picture("flagtile2"), "s": Vector2(4, 3), "tint": Vector3(0.47, 0.50, 0.57), "d": picture("floor_detail")})
	add_child(floor_mi)

	# the walls: one length of the wall model to each side of the outline. The last side is the gate; the open sides
	# face the camera and have none; a low side is the same wall sunk to a parapet, where the court opens to the stars.
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var mid := Vector3((a.x + b.x) / 2.0, 0, (a.y + b.y) / 2.0)
		var turn := -atan2(b.y - a.y, b.x - a.x)
		var length := a.distance_to(b)
		solid_box(mid + Vector3(0, wh / 2, 0), Vector3(length, wh, 0.5)).rotation.y = turn
		if float(i) in L.open_edges:
			continue
		var low: bool = float(i) in L.low_edges
		if grey:
			var h: float = L.low_h if low else wh
			box(mid + Vector3(0, h / 2, 0), Vector3(length, h, 0.5), Color("#585270")).rotation.y = turn
		else:
			var w := model("wall", mid, 0.0, turn, wh, length + 0.5)
			if not low:  # the wall's lantern is a real light: a small warm pool on the stones and the floor below it
				var lamp := OmniLight3D.new()
				lamp.position = mid + (centre - mid).normalized() * 0.9 + Vector3(0, wh * 0.56, 0)
				lamp.light_color = Color("#ffa040")
				lamp.light_energy = 1.35
				lamp.omni_range = 4.3
				lamp.omni_attenuation = 1.5
				add_child(lamp)
			if low:
				w.position.y = L.low_h - wh

	gate_body = solid_box(Vector3(g.x, 0.5, g.z), Vector3(g.w, 1.0, 0.9))
	var fb := StaticBody3D.new()
	fb.position = fire_at
	add_child(fb)
	shape(fb, fire.r)
	if grey:
		box(Vector3(g.x, g.h + 0.3, g.z), Vector3(g.w + 1.2, 0.6, 0.8), Color("#807898"))
		box(Vector3(g.x, 0.2, g.z), Vector3(g.w, 0.4, 0.9), Color("#f4f4ff"))
		label("The gate (snow)", Vector3(g.x, g.h + 1.0, g.z))
		cyl(fire_at, fire.r, 0.4, Color("#807898"))
		cyl(fire_at + Vector3(0, 0.4, 0), fire.r * 0.6, 1.0, Color("#ff9030"))
	else:
		# the gate wall: its west end is built as a ruin that steps down toward the parapet (Justin, 2026-11-24: "you
		# need to actually re do the wall"). The arch sits 0.637 of the way along the model, so it is shifted to keep
		# the arch on the gate.
		model("gate2", Vector3(g.x - 0.137 * 9.3, 0, g.z), 9.3, 0.0, 0.0, 0.0)
		snow = stand("snow", Vector3(g.x, 0, g.z + 0.6), 3.4, LEAN * 1.6)
		# the gate is a portal: Spring's dawn, seen through a rippling surface that fills the arch
		var noise := NoiseTexture2D.new()
		noise.seamless = true
		noise.noise = FastNoiseLite.new()
		noise.noise.frequency = 0.012
		portal = shader_mat(PORTAL, {"t": picture("dawn"), "n": noise, "open": 0.0})
		var pq := QuadMesh.new()
		pq.size = Vector2(g.w + 0.6, g.h)
		var pqi := MeshInstance3D.new()
		pqi.mesh = pq
		pqi.material_override = portal
		pqi.position = Vector3(g.x, pq.size.y / 2.0, g.z - 0.1)
		add_child(pqi)
		# beyond everything: the night sky, one painting far off, square to the camera. The court stands in the stars.
		var e := eye(centre)
		var sky := QuadMesh.new()
		sky.size = Vector2(216, 122)
		var smi := MeshInstance3D.new()
		smi.mesh = sky
		smi.material_override = shader_mat(SKY_PAINT, {"t": picture("sky_far"), "zenith": Color("#192440"), "horizon": Color("#464567")})
		smi.transform = Transform3D(e.basis, e.origin - e.basis.z * 110.0)
		add_child(smi)
		# the sky's paint is out of focus; its stars are not: small painted stars, sharp, just in front of it
		var rng := RandomNumberGenerator.new()
		rng.seed = 7
		for k in 90:
			var st := Sprite3D.new()
			st.texture = picture("star")
			st.pixel_size = rng.randf_range(0.5, 1.0) * (2.2 if k % 9 == 0 else 1.0) / st.texture.get_width()
			st.shaded = false
			st.modulate = Color(1.0, 0.93, 0.78).lerp(Color(0.8, 0.88, 1.0), rng.randf()) * Color(1, 1, 1, rng.randf_range(0.45, 0.95))
			st.transform = Transform3D(e.basis, e.origin - e.basis.z * 108.0 + e.basis.x * rng.randf_range(-105, 105) + e.basis.y * rng.randf_range(-58, 58))
			add_child(st)
		# the fire: the pit's model, and the flames as painted frames (tools/fire_sheet.py), 48 at 12 a second
		# The fire. The pit's model, lit from inside; the painted flames (tools/
		# fire_sheet.py, 48 frames at 12 a second) on three crossed sheets, each at its own point in the loop, so the
		# fire has a body from above; sparks.
		for mi in model("pit", fire_at, fire.r * 2.5, 0.0, 0.0, 0.0).find_children("*", "MeshInstance3D", true, false):
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF  # the fire is inside it
		var inner := OmniLight3D.new()
		inner.position = fire_at + Vector3(0, 0.45, 0)
		inner.light_color = Color("#ff8a30")
		inner.light_energy = 3.2
		inner.omni_range = 2.6
		add_child(inner)
		for k in 3:
			var f := stand("fire", fire_at + Vector3(0, 0.2, 0), (2.3 - 0.25 * k) * 8 * fire.flame, LEAN)
			f.rotation.y = k * PI / 3.0
			f.hframes = 8
			f.vframes = 6
			f.offset = Vector2(0, f.texture.get_height() / 12.0)
			f.alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED
			f.modulate = Color(1.6, 1.5, 1.4, 0.85)
			f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			fires.append(f)
		var sp := CPUParticles3D.new()
		sp.position = fire_at + Vector3(0, 1.0, 0)
		sp.amount = 14
		sp.lifetime = 2.8
		sp.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		sp.emission_sphere_radius = 0.45
		sp.direction = Vector3.UP
		sp.spread = 20.0
		sp.initial_velocity_min = 0.5
		sp.initial_velocity_max = 1.2
		sp.gravity = Vector3(0.2, 0.3, 0)
		sp.scale_amount_min = 0.5
		var ramp := Gradient.new()
		ramp.set_color(0, Color(1.8, 1.4, 0.7, 1))
		ramp.set_color(1, Color(1.5, 0.5, 0.1, 0))
		sp.color_ramp = ramp
		var sq := QuadMesh.new()
		sq.size = Vector2(0.16, 0.16)
		var spark := StandardMaterial3D.new()
		spark.albedo_texture = picture("star")
		spark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		spark.vertex_color_use_as_albedo = true
		spark.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		spark.blend_mode = BaseMaterial3D.BLEND_MODE_ADD  # a spark only ever adds light
		spark.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		sq.material = spark
		sp.mesh = sq
		add_child(sp)

	for p in L.props.filter(func(q): return not q.has("later") and q.get("after", 0) <= stage):
		var pos := Vector3(p.x, p.get("y", 0.0), p.z)
		if p.get("model", "") == "dummy":
			dummy_at = pos
			dummy_height = p.h
		if p.solid:
			if p.kind == "box":
				solid_box(pos + Vector3(0, 1, 0), Vector3(p.w, 2, p.d))
			else:
				var b := StaticBody3D.new()
				b.position = pos
				add_child(b)
				shape(b, p.r)
		if grey:
			if p.kind == "box":
				box(pos + Vector3(0, p.h / 2.0, 0), Vector3(p.w, p.h, p.d), Color(p.color))
			else:
				cyl(pos, p.r, p.h, Color(p.color))
			if p.name != "":
				label(p.name, pos + Vector3(0, p.h + 0.5, 0))
		elif p.has("model"):
			model(p.model, pos, p.model_w, deg_to_rad(p.get("yaw", 0.0)), 0.0, 0.0)
		elif p.has("card"):
			stand(p.card, pos + Vector3(0, 0, p.d / 2.0 if p.kind == "box" else p.r), p.card_w, LEAN)
		elif p.has("flat"):
			var q := PlaneMesh.new()
			q.size = Vector2(p.r * 2, p.r * 2)
			var qm := mat(Color(0.67, 0.64, 0.61))
			qm.albedo_texture = picture(p.flat)
			qm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var qmi := MeshInstance3D.new()
			qmi.mesh = q
			qmi.material_override = qm
			qmi.position = pos + Vector3(0, 0.02, 0)
			add_child(qmi)
	for s in L.spots.filter(func(q): return grey and not q.has("later")):
		cyl(Vector3(s.x, 0, s.z), 0.35, 0.02, Color("#ffd080"))
	for p in L.people.filter(func(q): return not q.has("later") and q.get("after", 0) <= stage):
		var pos := Vector3(p.x, p.get("y", 0.0), p.z)
		var body := StaticBody3D.new()
		body.position = pos
		add_child(body)
		shape(body, 0.3)
		var fig: Sprite3D
		if not grey and p.has("art"):  # at full brightness, so she stands out from the court
			var pt := picture(p.art)
			var q := QuadMesh.new()
			q.size = Vector2(p.height * pt.get_width() / pt.get_height(), p.height) * 1.08
			# a moving figure: every frame of its filmed idle in one sheet (tools/friends.py), played by its cycle
			var film: Dictionary = {}
			if p.has("moving") and FileAccess.file_exists(asset("art/friends/%s.json" % p.moving)):
				film = JSON.parse_string(FileAccess.get_file_as_string(asset("art/friends/%s.json" % p.moving)))
				pt = picture("friends/" + p.moving)
				q.size = Vector2(film.w, film.h) * (p.height / float(film.fig_h)) * 1.08
			var qi := MeshInstance3D.new()
			qi.mesh = q
			qi.position.y = q.size.y / 2.0 - p.height * 0.04
			if not film.is_empty():  # the sheet's clear margin lies below her feet
				qi.position.y -= p.height * float(film.pad) / float(film.fig_h) * 1.08
			qi.material_override = shader_mat(IDLE.replace("SHADE", SHADE), {"t": pt, "phase": pos.x * 3.0, "flip": float(p.has("flip")),
					"n": picture(p.art + "_n"), "fire": fire_at + Vector3(0, 1.0, 0)})
			if not film.is_empty():
				qi.material_override.set_shader_parameter("n", picture("friends/%s_n" % p.moving))
				qi.material_override.set_shader_parameter("cells", Vector2(film.cols, film.rows))
				qi.material_override.set_shader_parameter("sway", 0.0)
				film.mat = qi.material_override
				films.append(film)
			body.add_child(qi)
			turned.append(qi)
			under_feet(body, q.size.x * 0.85)
		else:
			fig = figure(faces.down, Color(p.color) * lit(pos), L.her_height)
			body.add_child(fig)
		people_pos[p.name] = pos
		heads[p.name] = pos + Vector3(0, p.get("height", L.her_height) + 0.25, 0)
		talk_spot[p.name] = Vector3(p.talk[0], 0, p.talk[1]) if p.has("talk") else pos
		if grey:
			label(p.name, pos + Vector3(0, L.her_height + 0.35, 0))

	her = CharacterBody3D.new()
	her.axis_lock_linear_y = true
	her.position = Vector3(L.wake[0], 0, L.wake[1])
	add_child(her)
	shape(her, 0.3)
	card = figure(faces.down, Color("#ff7a30"), L.her_height)
	her.add_child(card)
	if not grey:  # a soft dark patch under her feet joins them to the floor and to her cast shadow; the floor's paint is tinted
		under_feet(her, 0.85)
	if not grey and FileAccess.file_exists(asset("art/her/sets.json")):
		_equip_bearer(bearer)
		_place_bearers()

	cam = Camera3D.new()
	cam.fov = L.camera.fov
	add_child(cam)
	if not grey:
		# between the walls and the sky: far trees in mist, on every side but the one open to the stars
		for tl in [[Vector3(19, -3, -22), 0.0], [Vector3(24, -3, 2), -PI / 2.0], [Vector3(-25, -3, 8), PI / 2.0]]:
			var trees := stand("treeline", tl[0], 38.0, 1.0)
			trees.rotation.y = tl[1]
			trees.modulate = Color(0.62, 0.6, 0.9)
			trees.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# south of the court, under the camera: dark roots, so the floor's cut corners do not open onto the sky
		var th := PlaneMesh.new()
		th.size = Vector2(70, 22)
		var tmi := MeshInstance3D.new()
		tmi.mesh = th
		tmi.material_override = shader_mat(MIRROR.replace("LIT", ", unshaded"), {"t": picture("thicket"), "s": Vector2(4, 1.5),
				"tint": Vector3(0.3, 0.28, 0.5)})
		tmi.position = Vector3(0, -0.05, 14.0)
		add_child(tmi)
		# near the camera: two blossom boughs in shadow, which slide across the court as she walks
		for side in [-1.0, 1.0]:
			var bough := stand("bough", Vector3(side * 5.6, -0.3, 8.8), 6.0, 1.0)
			bough.flip_h = side > 0
			bough.modulate = Color(0.55, 0.5, 0.8)
			bough.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		visit = load(asset("visit.gd")).new()
		add_child(visit)
		visit.setup(self)
		sound()
	_frame_court()
	cam.reset_physics_interpolation()
	if "--demo" in OS.get_cmdline_user_args():
		demo = (L.demo if grey else L.walk if "--walk" in OS.get_cmdline_user_args() else L.visit3 if stage > 2 else L.visit1 if stage > 0 else L.visit).duplicate()


func _physics_process(dt: float) -> void:
	var dir := Vector2.ZERO
	var speed: float = L.speed * BEARERS[bearer].speed / 120.0
	if held != "":
		Input.action_release(held)
		held = ""
	if auto.size() > 0:
		var av: Vector2 = Vector2(auto[0][0], auto[0][1]) - Vector2(her.position.x, her.position.z)
		if av.length() < 0.01:
			auto.pop_front()
		elif absf(av.x) >= 0.01:
			dir = Vector2(signf(av.x), 0)
			speed = minf(speed, absf(av.x) / dt)
		else:
			dir = Vector2(0, signf(av.y))
			speed = minf(speed, absf(av.y) / dt)
	elif visit and visit.opening:
		pass
	elif demo.size() > 0:
		# a step of the filmed walk: [x, z] walks there, a number waits that many seconds, a word presses that key
		var step = demo[0]
		if step is String:
			Input.action_press(step)
			held = step
			demo.pop_front()
		elif step is float:
			wait += dt
			if wait >= step:
				wait = 0.0
				demo.pop_front()
		else:
			var v: Vector2 = Vector2(step[0], step[1]) - Vector2(her.position.x, her.position.z)
			if v.length() < 0.01:
				demo.pop_front()
			elif absf(v.x) >= 0.01:
				dir = Vector2(signf(v.x), 0)
				speed = minf(speed, absf(v.x) / dt)
			else:
				dir = Vector2(0, signf(v.y))
				speed = minf(speed, absf(v.y) / dt)
		if demo.is_empty():
			get_tree().quit()
	elif visit and visit.busy:
		pass
	else:
		# four directions, no diagonals: the axis pressed last wins
		var prefix := "" if InputMap.has_action("left") else "ui_"
		if Input.is_action_just_pressed(prefix + "left") or Input.is_action_just_pressed(prefix + "right"):
			axis = 0
		if Input.is_action_just_pressed(prefix + "up") or Input.is_action_just_pressed(prefix + "down"):
			axis = 1
		var a := Vector2(Input.get_axis(prefix + "left", prefix + "right"), Input.get_axis(prefix + "up", prefix + "down")).sign()
		if axis == 0:
			dir = Vector2(a.x, 0) if a.x != 0 else Vector2(0, a.y)
		else:
			dir = Vector2(0, a.y) if a.y != 0 else Vector2(a.x, 0)
	var want := facing
	if dir.x != 0:
		want = "right" if dir.x > 0 else "left"
	elif dir.y != 0:
		want = "down" if dir.y > 0 else "up"
	var from := her.position
	her.velocity = Vector3(dir.x, 0, dir.y) * speed
	# A four-way walk stops against the pit or a figure without drifting sideways.
	her.move_and_collide(her.velocity * dt)
	her.position.z = minf(her.position.z, L.south)
	var distance := from.distance_to(her.position)
	if sets.is_empty():
		card.texture = faces[want]
	else:
		# a quarter turn plays its two frames first; then the walk or the idle of the way she faces
		var turn := "turn_%s_%s" % [facing, want]
		var turning: bool = playing.begins_with("turn_") and play_t * sets[playing].fps < sets[playing].n
		if want != facing and sets.has(turn):
			play(turn)
		elif not turning:
			play(("walk_" if distance > 0.0001 else "idle_") + want)
		var s: Dictionary = sets[playing]
		var previous_frame := card.frame
		play_t += _animation_delta(playing, s, bearer, distance, dt)
		card.frame = int(play_t * s.fps) % int(s.n) if s.loop else mini(int(play_t * s.fps), int(s.n) - 1)
		# a step sounds on the walk frames where a foot lands (her stride is widest at 3, 15, 27 and 39 of the 50)
		if step_p and playing.begins_with("walk_") and previous_frame != card.frame:
			var contacts := [3, 15, 27, 39] if bearer == "autumn" else [roundi(s.n * 0.08), roundi(s.n * 0.58)]
			for contact: int in contacts:
				var ahead := posmod(contact - previous_frame, int(s.n))
				if ahead > 0 and ahead <= posmod(card.frame - previous_frame, int(s.n)):
					step_p.stream = steps.pick_random()
					step_p.play()
					break
	facing = want
	time += dt
	dim_now = move_toward(dim_now, dim_to, dt / 0.4)  # the court's own picture goes darker and greyer; nothing is laid over it
	court_env.adjustment_brightness = 1.0 - 0.42 * dim_now
	court_env.adjustment_saturation = 1.0 - 0.25 * dim_now
	if visit:
		visit.tick(dt)
	if not fires.is_empty():
		fire_light.light_energy = FIRE_ENERGY * (1.0 + 0.055 * sin(time * 9.0) + 0.025 * sin(time * 23.0))
		for k in fires.size():
			fires[k].frame = (int(time * 12.0) + k * 16) % 48
	if sets.is_empty():
		card.modulate = Color("#ff7a30") * lit(her.position)
	handoff_camera_offset = handoff_camera_offset.move_toward(Vector3.ZERO, 2.8 * dt)
	_frame_court()
	for f in films:
		var k: int = int(time * float(f.fps)) % int(f.seq.size())
		var c1 := int(f.seq[k])
		var c2 := int(f.seq[-1])  # the cycle's end fades into its start
		var cols := int(f.cols)
		f.mat.set_shader_parameter("cell", Vector2(c1 % cols, c1 / cols))
		f.mat.set_shader_parameter("cell2", Vector2(c2 % cols, c2 / cols))
		f.mat.set_shader_parameter("blend", maxf(0.0, 1.0 - float(k) / (float(f.fade) * float(f.fps))))
	for slot in waiting:
		_update_waiting_bearer(slot, dt)
	for q in turned:
		var to: Vector3 = cam.global_position - q.global_position
		q.rotation.y = atan2(to.x, to.z)


## The court's sound, from ..udio (the sound chat's files; volumes theirs): the fire and the music loop, her steps,
## and the spoken lines.
func sound() -> void:
	var dir := asset("../audio")
	var fire_s := AudioStreamOggVorbis.load_from_file(dir.path_join("hearth/fire.ogg"))
	fire_s.loop = true
	speaker(fire_s, 0.5).play()
	var music := AudioStreamOggVorbis.load_from_file(dir.path_join("music/hearth.ogg"))
	music.loop = true
	speaker(music, 0.45).play()
	for k in 4:
		steps.append(AudioStreamWAV.load_from_file(dir.path_join("hearth/step-%d.wav" % (k + 1))))
	step_p = speaker(null, 0.12)
	voice_p = speaker(null, 0.9)


func speaker(s: AudioStream, vol: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = s
	p.volume_db = linear_to_db(vol)
	add_child(p)
	return p


## Speaks a line (audio\hearth\<n>.wav), cutting off the one before; "" only cuts it off.
func speak(n: String) -> void:
	if not voice_p:
		return
	voice_p.stop()
	if n != "":
		voice_p.stream = AudioStreamWAV.load_from_file(asset("../audio/hearth/%s.wav" % n))
		voice_p.play()


func _pack(key: String) -> Dictionary:
	if not bearer_packs.has(key):
		var folder := "art/her" if key == "autumn" else "art/bearers/" + key
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(asset(folder + "/sets.json")))
		data.folder = folder
		bearer_packs[key] = data
	return bearer_packs[key]


func _show_set(sprite: Sprite3D, pack: Dictionary, anim: String) -> void:
	var s: Dictionary = pack[anim]
	if not s.has("tex"):
		var path := asset("%s/%s" % [pack.folder, anim])
		s.tex = ImageTexture.create_from_image(Image.load_from_file(path + ".png"))
		s.nrm = ImageTexture.create_from_image(Image.load_from_file(path + "_n.png"))
	sprite.frame = 0
	sprite.texture = s.tex
	sprite.hframes = int(s.get("cols", 10))
	sprite.vframes = int(s.rows)
	sprite.material_override.set_shader_parameter("t", s.tex)
	sprite.material_override.set_shader_parameter("n", s.nrm)


func _dress(sprite: Sprite3D, pack: Dictionary) -> void:
	var fr: Dictionary = pack._frame
	sprite.pixel_size = float(L.her_height) / fr.her_height_px
	sprite.offset = Vector2(fr.w / 2.0 - fr.feet[0], fr.feet[1] - fr.h / 2.0)
	if sprite.material_override == null:
		sprite.material_override = shader_mat(HER.replace("SHADE", SHADE), {"fire": fire_at + Vector3.UP, "fwd": 0.5})


func _equip_bearer(key: String) -> void:
	bearer = key
	sets = _pack(key)
	_dress(card, sets)
	playing = ""
	play("idle_" + facing)


func _seat(slot: Dictionary, key: String) -> void:
	var pack := _pack(key)
	_dress(slot.sprite, pack)
	slot.key = key
	slot.anim = ""
	_waiting_animation(slot, "idle_right" if slot.body.position.x < 0.0 else "idle_left")


func _waiting_animation(slot: Dictionary, anim: String) -> void:
	if slot.anim != anim:
		_show_set(slot.sprite, _pack(slot.key), anim)
		slot.anim = anim
		slot.elapsed = 0.0


func _place_bearers() -> void:
	for p in L.people:
		var key: String = FIRE_SLOTS.get(p.name, "")
		if key.is_empty():
			continue
		fireside_places[key] = Vector3(p.x, 0, p.z)
		if key == bearer or (key != "autumn" and key not in unlocked_bearers):
			continue
		var body := CharacterBody3D.new()
		body.axis_lock_linear_y = true
		body.position = fireside_places[key]
		add_child(body)
		shape(body, 0.26)
		var sprite := Sprite3D.new()
		body.add_child(sprite)
		under_feet(body, 0.8)
		var slot := {"body": body, "sprite": sprite, "returning": false, "route": PackedVector3Array(), "retry": 0.0}
		_seat(slot, key)
		waiting.append(slot)


func hand_flame(slot: Dictionary) -> void:
	var previous := bearer
	var from := her.position
	var guest_at: Vector3 = slot.body.position
	slot.body.position = from
	slot.body.force_update_transform()
	slot.body.reset_physics_interpolation()
	her.position = guest_at
	her.force_update_transform()
	her.reset_physics_interpolation()
	handoff_camera_offset += from - guest_at
	facing = "right" if her.position.x < 0 else "left"
	_equip_bearer(slot.key)
	_seat(slot, previous)
	slot.returning = true
	slot.route = PackedVector3Array()
	slot.retry = 0.0
	bearer_changed.emit(bearer)


func _update_waiting_bearer(slot: Dictionary, dt: float) -> void:
	var from: Vector3 = slot.body.position
	if slot.returning:
		_walk_to_fire(slot, dt)
	var anim: Dictionary = _pack(slot.key)[slot.anim]
	slot.elapsed += _animation_delta(slot.anim, anim, slot.key, from.distance_to(slot.body.position), dt)
	slot.sprite.frame = int(slot.elapsed * anim.fps) % int(anim.n)


func _animation_delta(anim: String, sheet: Dictionary, key: String, distance: float, dt: float) -> float:
	if anim.begins_with("walk_"):
		# Autumn's sheet contains four footfalls. The other sheets contain two.
		var steps_per_loop := 4 if key == "autumn" else 2
		return distance / (steps_per_loop * METRES_PER_STEP) * float(sheet.n) / sheet.fps
	return dt


func _walk_to_fire(slot: Dictionary, dt: float) -> void:
	var body: CharacterBody3D = slot.body
	var home: Vector3 = fireside_places[slot.key]
	if body.position.is_equal_approx(home):
		slot.returning = false
		_waiting_animation(slot, "idle_right" if home.x < 0 else "idle_left")
		return
	slot.retry -= dt
	if slot.route.is_empty() and slot.retry <= 0.0:
		slot.route = _fireside_route(body, home)
		slot.retry = 0.45
	if slot.route.is_empty():
		_waiting_animation(slot, "idle_" + slot.anim.get_slice("_", 1))
		return
	var step: Vector3 = slot.route[0] - body.position
	var direction := "right" if step.x > 0 else "left"
	if absf(step.z) > absf(step.x):
		direction = "down" if step.z > 0 else "up"
	_waiting_animation(slot, "walk_" + direction)
	var speed: float = L.speed * BEARERS[slot.key].speed / 120.0
	if body.move_and_collide(step.limit_length(speed * dt)):
		slot.route = PackedVector3Array()
	elif body.position.is_equal_approx(slot.route[0]):
		slot.route.remove_at(0)


## The walk sheets face four directions. Join destinations with clear, axis-aligned
## legs, trying the longer axis first so open stretches read as one stride.
func _clear_legs(body: CharacterBody3D, at: Transform3D, target: Vector3) -> PackedVector3Array:
	var delta := target - at.origin
	var across := Vector3(target.x, 0, at.origin.z)
	var along := Vector3(at.origin.x, 0, target.z)
	var corners := [across, along] if absf(delta.x) >= absf(delta.z) else [along, across]
	for corner: Vector3 in corners:
		var via := at
		var legs := PackedVector3Array()
		if not corner.is_equal_approx(at.origin):
			if body.test_move(at, corner - at.origin):
				continue
			legs.append(corner)
			via.origin = corner
		if not target.is_equal_approx(via.origin):
			if body.test_move(via, target - via.origin):
				continue
			legs.append(target)
		return legs
	return PackedVector3Array()


func _fireside_route(body: CharacterBody3D, home: Vector3) -> PackedVector3Array:
	var direct := _clear_legs(body, body.global_transform, home)
	if not direct.is_empty():
		return direct
	const CELL := 0.35
	var grid := AStarGrid2D.new()
	grid.cell_size = Vector2.ONE * CELL
	grid.region = Rect2i(-16, -12, 33, 24)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.update()
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = (body.get_child(0) as CollisionShape3D).shape
	query.exclude = [body.get_rid()]
	var space := get_world_3d().direct_space_state
	for x in range(grid.region.position.x, grid.region.end.x):
		for z in range(grid.region.position.y, grid.region.end.y):
			query.transform.origin = Vector3(x * CELL, 0, z * CELL)
			if not space.intersect_shape(query, 1).is_empty():
				grid.set_point_solid(Vector2i(x, z))
	var start := Vector2i(roundi(body.position.x / CELL), roundi(body.position.z / CELL))
	var end := Vector2i(roundi(home.x / CELL), roundi(home.z / CELL))
	grid.set_point_solid(start, false)
	var points := grid.get_point_path(start, end)
	if points.is_empty():
		return PackedVector3Array()
	var route := PackedVector3Array()
	var at := body.global_transform
	var next := 0
	while next < points.size():
		var furthest := points.size() - 1
		while furthest >= next:
			var target := Vector3(points[furthest].x, 0, points[furthest].y)
			var legs := _clear_legs(body, at, target)
			if not legs.is_empty() or at.origin.is_equal_approx(target):
				route.append_array(legs)
				at.origin = target
				break
			furthest -= 1
		if furthest < next:
			return PackedVector3Array()
		next = furthest + 1
	var last := _clear_legs(body, at, home)
	if last.is_empty() and not at.origin.is_equal_approx(home):
		return PackedVector3Array()
	route.append_array(last)
	return route


func play(n: String) -> void:
	if n == playing:
		return
	playing = n
	play_t = 0.0
	_show_set(card, sets, n)

func _frame_court() -> void:
	var look: Vector3 = centre + (her.position + handoff_camera_offset - centre) * float(L.camera.follow)
	look.x = clampf(look.x, -L.camera.side, L.camera.side)  # the side walls' cut ends stay out of view
	cam.global_transform = eye(look)


## The camera's place and aim when it follows the point t.
func eye(t: Vector3) -> Transform3D:
	var o: Array = L.camera.offset
	return Transform3D(Basis(), t + Vector3(o[0], o[1], o[2])).looking_at(t + Vector3(0, 0.8, L.camera.aim))


## A point in the far sky, at depth z: (u, v) is a place in the view of the camera over the court's middle,
## 0 to 1 across and down. The shop's stars are set in the sky with this.
func sky_point(u: float, v: float, z: float) -> Vector3:
	var e := eye(centre)
	var half := tan(deg_to_rad(float(L.camera.fov)) / 2.0)
	var d: Vector3 = e.basis * Vector3((2.0 * u - 1.0) * half * 16.0 / 9.0, (1.0 - 2.0 * v) * half, -1.0)
	return e.origin + d * ((z - e.origin.z) / d.z)


## The tint of a card or figure standing at pos: warm by the fire, cool and dimmer away from it. The paint is
## tinted; nothing is laid over it.
func lit(pos: Vector3) -> Color:
	if grey:
		return Color.WHITE
	return WARM.lerp(COOL, clampf((pos.distance_to(fire_at) - 1.5) / 8.0, 0, 1))


func picture(n: String) -> ImageTexture:
	if not tex.has(n):
		var im := Image.load_from_file(asset("art/%s.png" % n))
		im.generate_mipmaps()
		tex[n] = ImageTexture.create_from_image(im)
	return tex[n]


## A 3D model from models/<n>.glb, standing on pos, turned by yaw. Sized by its width (metres across its own x), or,
## when width is 0, by its height; `length`, when given, then stretches it along x to that many metres (a wall).
func model(n: String, pos: Vector3, width: float, yaw: float, height: float, length: float) -> Node3D:
	var pivot := Node3D.new()
	add_child(pivot)
	var box_: AABB
	if models.has(n):
		pivot.add_child(models[n].scene.duplicate())
		box_ = models[n].bounds
	else:
		box_ = _load_model(n, pivot)
	var k: float = width / box_.size.x if width > 0.0 else height / box_.size.y
	pivot.scale = Vector3(k if length == 0.0 else length / box_.size.x, k, k)
	pivot.rotation.y = yaw
	pivot.position = pos
	return pivot


func _load_model(n: String, pivot: Node3D) -> AABB:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_file(asset("models/%s.glb" % n), state)
	var scene: Node3D = doc.generate_scene(state)
	pivot.add_child(scene)
	scene.rotation.y = FRONT  # Tripo's models are wide along z and face along x
	var box_ := AABB()
	var first := true
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = mi.global_transform * mi.get_aabb()
		box_ = b if first else box_.merge(b)
		first = false
		# the court is tinted cooler and darker than its paintings, so the figures are the warm, bright things in it
		for si in mi.mesh.get_surface_count():
			var m: BaseMaterial3D = mi.get_active_material(si)
			mi.set_surface_override_material(si, shader_mat(MODEL, {"t": m.albedo_texture, "d": picture("sky"), "tint": COURT}))
	scene.position = -Vector3(box_.get_center().x, box_.position.y, box_.get_center().z)
	models[n] = {scene = scene, bounds = box_}
	return box_


## A soft dark patch on the floor under a figure's feet, joining them to the floor and to the cast shadow. It tints the
## floor's paint; nothing is laid over it.
func under_feet(on: Node3D, w: float) -> void:
	var under := MeshInstance3D.new()
	var uq := QuadMesh.new()
	uq.size = Vector2(w, w * 0.54)
	under.mesh = uq
	under.rotation.x = -PI / 2.0
	under.position = Vector3(0, 0.012, 0.05)
	under.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	under.material_override = shader_mat("shader_type spatial; render_mode unshaded, blend_mul; void fragment() { ALBEDO = mix(vec3(1.0), vec3(0.13, 0.11, 0.3), 1.0 - smoothstep(0.25, 1.0, length(UV - 0.5) * 2.0)); }", {})
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		under.material_override = shader_mat("shader_type spatial; render_mode unshaded; void fragment() { ALBEDO = vec3(0.05, 0.03, 0.1); ALPHA = 0.58 * (1.0 - smoothstep(0.2, 1.0, length(UV - 0.5) * 2.0)); }", {})
	on.add_child(under)


func shader_mat(code: String, params: Dictionary) -> ShaderMaterial:
	if not shaders.has(code):
		var sh := Shader.new()
		sh.code = code
		shaders[code] = sh
	var m := ShaderMaterial.new()
	m.shader = shaders[code]
	for k in params:
		m.set_shader_parameter(k, params[k])
	return m


func mat(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	return m


## A painted piece standing upright on pos, `width` metres wide, facing south.
func stand(n: String, pos: Vector3, width: float, stretch: float) -> Sprite3D:
	var s := Sprite3D.new()
	s.texture = picture(n)
	s.pixel_size = width / s.texture.get_width()
	s.offset = Vector2(0, s.texture.get_height() / 2.0)
	s.shaded = false
	s.alpha_cut = SpriteBase3D.ALPHA_CUT_OPAQUE_PREPASS
	s.position = pos
	s.scale.y = stretch
	s.modulate = lit(pos)
	add_child(s)
	return s


func box(pos: Vector3, size: Vector3, col: Color) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat(col)
	mi.position = pos
	add_child(mi)
	return mi


func solid_box(pos: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	body.add_child(cs)
	add_child(body)
	return body


## A cylinder standing on pos.
func cyl(pos: Vector3, r: float, h: float, col: Color) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = r
	mesh.bottom_radius = r
	mesh.height = h
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat(col)
	mi.position = pos + Vector3(0, h / 2.0, 0)
	add_child(mi)
	return mi


func shape(body: Node3D, r: float) -> void:
	var cs := CollisionShape3D.new()
	var sh := CylinderShape3D.new()
	sh.radius = r
	sh.height = 4.0
	cs.shape = sh
	body.add_child(cs)


## A flat upright figure, feet at the origin, facing south (the camera never turns).
func figure(t: Texture2D, col: Color, height: float) -> Sprite3D:
	var s := Sprite3D.new()
	s.texture = t
	s.pixel_size = height / t.get_height()
	s.offset = Vector2(0, t.get_height() / 2.0)
	s.shaded = false
	s.modulate = col
	s.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	return s


func label(text: String, pos: Vector3) -> void:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.font_size = 48
	l.pixel_size = 0.006
	add_child(l)

