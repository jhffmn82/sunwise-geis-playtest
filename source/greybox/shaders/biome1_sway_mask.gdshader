shader_type canvas_item;
#include "res://shaders/paint_light.gdshaderinc"    // lighting: the paint's strokes catch the room's lights
// Wind through the play plane. A weight picture says how far each pixel may move: nothing inside the collision
// moves, and whatever grows out of it (ferns, toadstools, moss beards, vines) moves more the further out it reaches.

uniform sampler2D weight : filter_linear;
uniform sampler2D bend : filter_linear;     // px each part of the plane is pushed sideways by her passing (a coarse grid)
uniform vec2 layer_size = vec2(7320.0, 1080.0);    // the whole plane, px
uniform vec2 origin = vec2(0.0, 0.0);              // where this piece's picture starts on the plane, px
uniform vec2 tex_size = vec2(0.0, 0.0);            // this piece's picture, px (0: the picture is the whole plane)
uniform float amplitude = 7.0;      // px at full weight
uniform float speed = 1.5;
uniform float wind = 1.0;           // extra lean from the air she drags along as she runs

uniform sampler2D solid : filter_nearest;      // biome1: the level's solid cells (1 a cell); 0 where none given
uniform vec2 grid_px = vec2(0.0, 0.0);         // the level's size in px: the cells' grid over the plane
uniform bool fill_solid = true;     // biome1 (2026-11-26): false in a room painted whole (a friend's room, its manifest's fill_rock): its pillars keep their own outline
uniform float wet = 0.0;            // 0 dry .. 1 soaked: darker, richer, with small hard glints
uniform float glint_scroll = 0.0;   // the camera's x: glints slide a little as the eye moves, as wet things do

#include "res://shaders/shade.gdshaderinc"

varying vec4 tint;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	tint = COLOR;
}

void fragment() {
	// The plane is drawn from pieces (a texture is 16,384 px at the most). UV runs over this piece's picture, which
	// holds a margin round the part it draws; px is the place on the whole plane, so the wind and her push run on
	// unbroken from one piece to the next.
	vec2 ts = tex_size.x > 0.0 ? tex_size : layer_size;
	vec2 px = origin + UV * ts;
	float w = texture(weight, UV).r;
	// biome1 (2026-11-23): nothing sways within 40 px beside solid or under it, fading in by 100 px. The weight rises
	// from the collision's edge, so rock painted past a wall face or under a lip swayed and its edge breathed.
	if (grid_px.x > 0.0 && w > 0.0) {
		float near = 100.0;
		for (int i = 1; i <= 4; i++) {
			float d = float(i) * 25.0;
			if (texture(solid, (px + vec2(d, 0.0)) / grid_px).r > 0.5 || texture(solid, (px - vec2(d, 0.0)) / grid_px).r > 0.5
					|| texture(solid, (px - vec2(0.0, d)) / grid_px).r > 0.5) {
				near = min(near, d);
			}
		}
		w *= clamp((near - 40.0) / 60.0, 0.0, 1.0);
	}
	float t = TIME * speed;
	float steady = sin(t + px.x * 0.011 + px.y * 0.017) * 0.6 + sin(t * 1.9 + px.x * 0.023 - px.y * 0.009) * 0.3;
	float gust = smoothstep(0.5, 1.0, sin(t * 0.5 - px.x / 900.0 * 6.2832) * 0.5 + 0.5);
	float off = ((steady + gust * 1.6 * wind) * amplitude + texture(bend, px / layer_size).r) * w;
	vec4 c = texture(TEXTURE, UV - vec2(off / ts.x, 0.0));
	// biome1 (2026-11-23): the painting is part see-through in places over solid ground (the grey blocks hid it).
	// Inside a solid cell it is made whole, a blank spot taking the paint round it.
	// Outside it, a faint veil (under 75%, a band left over the ground in places: "transparent ground ... right above
	// the ground") is dropped; plants and edges, opaque at heart, keep theirs.
	// Beside a wall (solid within 100 px level with it) paint over 15% is the wall's own rock, painted past its face
	// with a see-through band ("transparent lines"): it is made whole as inside.
	bool in_solid = grid_px.x > 0.0 && texture(solid, px / grid_px).r > 0.5;
	// Clear air stays clear through the edge, shadow and painted-normal passes below.
	if (c.a == 0.0 && !in_solid) {
		discard;
	}
	// biome1 (2026-11-26): made whole only deep in the rock, 24 px or more from any face. Along a face the build leaves
	// the painter's own edge (its rock fill stops 8 to 20 px inside, on a wandering line), and filling it here drew the
	// block's ruler-straight edge back (Justin: "check all the rooms for fill"; out/port/square_check.py in levels)
	bool deep = in_solid && texture(solid, (px + vec2(24.0, 0.0)) / grid_px).r > 0.5 && texture(solid, (px - vec2(24.0, 0.0)) / grid_px).r > 0.5
			&& texture(solid, (px + vec2(0.0, 24.0)) / grid_px).r > 0.5 && texture(solid, (px - vec2(0.0, 24.0)) / grid_px).r > 0.5;
	bool by_wall = false;
	// Not over a floor (solid within 60 px below): that is the floor's grass, and filling it left a square block of
	// grass beside the wall foot (Justin's "artifact", 2026-11-23).
	if (grid_px.x > 0.0 && !in_solid && c.a > 0.15 && texture(solid, (px + vec2(0.0, 60.0)) / grid_px).r < 0.5) {
		for (int i = 1; i <= 4; i++) {
			vec2 d = vec2(float(i) * 25.0, 0.0);
			by_wall = by_wall || texture(solid, (px + d) / grid_px).r > 0.5 || texture(solid, (px - d) / grid_px).r > 0.5;
		}
	}
	// Only a veil is dropped. Faint paint is kept where it is a thin stroke (a stem, a blade: clear air on two opposite
	// sides) or the soft rim of something opaque (clear on one side, opaque on the other) ("half erased" plants,
	// 2026-11-24). A veil's own edge (clear on one side, faint on the other) goes with it: kept, it drew the outline of
	// a ground that isn't there (Justin, 2026-11-24).
	if (grid_px.x > 0.0 && !in_solid && !by_wall && c.a < 0.9) {
		float n[8];
		for (int i = 0; i < 8; i++) {
			float ang = float(i) * 0.7854;
			n[i] = texture(TEXTURE, UV - vec2(off / ts.x, 0.0) + vec2(cos(ang), sin(ang)) * 5.0 / ts).a;
		}
		bool keep = false;
		for (int i = 0; i < 4; i++) {
			keep = keep || (n[i] < 0.05 && n[i + 4] < 0.05) || (n[i] < 0.05 && n[i + 4] > 0.9) || (n[i] > 0.9 && n[i + 4] < 0.05);
		}
		if (!keep) {
			c.a *= smoothstep(0.75, 0.9, c.a);
		}
	}
	if (fill_solid && (deep || by_wall) && c.a < 0.99) {
		vec3 acc = c.rgb * c.a;
		float wsum = c.a;
		for (int i = 0; i < 16; i++) {
			float ang = float(i) * 2.39996;
			float rad = 6.0 + float(i) * 2.0;
			vec4 n = texture(TEXTURE, UV + vec2(cos(ang), sin(ang)) * rad / ts);
			acc += n.rgb * n.a;
			wsum += n.a;
		}
		c = vec4(wsum > 0.01 ? mix(acc / wsum, c.rgb, c.a) : c.rgb, 1.0);
	}
	if (wet > 0.0) {
		float lum = dot(c.rgb, vec3(0.299, 0.587, 0.114));
		c.rgb = mix(c.rgb, c.rgb * c.rgb * 1.5 + c.rgb * 0.2, wet * 0.6);          // wet paint: darks deeper, lights kept
		vec2 g = px * 0.40 + vec2(glint_scroll * 0.03, 0.0);
		float n = noise(g) * 0.6 + noise(g * 2.7 + 11.0) * 0.4;
		float spark = smoothstep(0.78, 0.92, n) * smoothstep(0.20, 0.50, lum);
		c.rgb += vec3(0.55, 0.78, 1.0) * spark * wet * (0.55 + 0.45 * sin(TIME * 2.6 + n * 40.0));
	}
	float shade_k = shade_there(px);
	if (shade_k > 0.004) {
		vec4 m = vec4(0.0);
		for (int i = 0; i < 8; i++) {
			float ang = float(i) * 0.7854;
			vec4 n = texture(TEXTURE, UV + vec2(cos(ang), sin(ang)) * 7.0 / ts);
			m += vec4(n.rgb * n.a, n.a);
		}
		c.rgb = shaded(c.rgb, shade_k, dot(c.rgb - m.rgb / max(m.a, 0.01), vec3(0.299, 0.587, 0.114)));
	}
	COLOR = c * tint;
	NORMAL = PAINT_NORMAL(UV - vec2(off / ts.x, 0.0), TEXTURE_PIXEL_SIZE, 3.0, 8.0);   // lighting
}
