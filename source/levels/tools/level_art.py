"""Level art for Little Flame: a greybox room and a biome's style in, a deep, moving, painted room out.

The room is painted as separate depth layers, each on its own (never one flat picture), then assembled in Godot
(scenes/level_run.gd) with parallax, sway, haze, light shafts and drifting petals. Copied from the jam's
tools/level_art.py on 2026-11-14 and changed in one way that matters: nothing here knows a biome. Every word the
painter is given (the paint, the palette, the light, the weather, each layer, the ground, the ledges, the plants) and
every number of the look comes from biomes/<biome>.json. A new biome is a new file there, not a change here.

  python tools/level_art.py prompts <room>    blockouts and one prompt per painting
  python tools/level_art.py cost <room>       how many paintings `paint` would make now, and which
  python tools/level_art.py paint <room> [--only play_1,back_0]
                                              paints every picture not painted yet (Codex, several at once)
  python tools/level_art.py retry <room>      paints again any play stretch whose standing surfaces are off their
                                              collision lines (up to 3 tries), keeping the earlier tries
  python tools/level_art.py settle <room>     refits a stretch whose one edge-to-edge surface is level but off its line
  python tools/level_art.py build <room>      cuts, joins, fits, measures; writes rooms/<room>/build/ + manifest.json.
                                              The fit is in the build: any solid top whose paint floats below its
                                              line or is sunk well above it is moved onto the line, and any top that
                                              overhangs a pit or stops short of it is brought back to its end

Where things are (all under levels/):
  biomes/<biome>.json     the biome's style block: wording and look. biomes/defaults.json holds what a biome may leave out
  kits/<biome>/           what every room of the biome shares, painted once: sky, far, mid_a, mid_b, fore, plants_kit,
                          brambles, thorns and the biome's own props (prompts/ and raw/)
  rooms/<room>/art.json   {"biome": "spring", "map": <the greybox room, read where it lies>, "recording": {...},
                           "features": {"<col>": "what the grey shape starting at this column is"}, "back": {...},
                           "props": {...}, "plants": true, "fore_anchors": [...], "layers": {a layer worded for this room}}
  rooms/<room>/prompts/, raw/, build/, clips/
A room may be taller than one screen (2026-11-14). Its play plane is then painted as a grid of screen-sized pictures,
play_<i>_<j>, i along the room and j up from its bottom, less the ones that would hold only air or only rock; the
build joins them, fills solid rock from the biome's rock painting, and sets the biome's trees behind boughs and
vines. A room one screen high is painted a picture a stretch, play_<i>, as before.
A room's map is the greybox's own text file. It is read, never written: a room that cannot be painted as laid out is
changed in the greybox, not here.

Layers: sky (opaque), far, mid_a / mid_b, back_N (what stands just behind the play plane, a stretch each, only where
the room or the biome asks for it), play_0..n (the plane she runs on, one screen-wide stretch each, overlapping by
2 blocks), fore (near shapes, cut into pieces and scattered).
"""
import concurrent.futures, json, os, re, shutil, subprocess, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

Image.MAX_IMAGE_PIXELS = None           # a long room's planes are 97 million px: its own pictures, not a bomb

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import room

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT = os.path.dirname(ROOT)             # the game's folder: paths in a biome or a room's art file start here
CELL, SW, SH = 60, 1920, 1080
CHUNK, STEP = 32, 30          # a play stretch is 32 blocks wide; stretches start every 30 (2 blocks overlap)
ROWS, VSTEP = SH // CELL, 16  # a picture is 18 blocks tall; in a room taller than a screen, rows of pictures start every 16
PAINTED = "#-<>|"             # what a play picture paints. Everything else on a map (her start, vines, gates, enemies) is air to it


def resolve(path):
    """A path from a biome or art file: absolute as it is, anything else from the game's folder."""
    return path if os.path.isabs(path) else os.path.normpath(os.path.join(PROJECT, path))


def biome(name):
    """A biome's style block, with what it leaves out of "build" and "look" taken from biomes/defaults.json."""
    base = json.load(open(os.path.join(ROOT, "biomes", "defaults.json"), encoding="utf-8"))
    b = json.load(open(os.path.join(ROOT, "biomes", name + ".json"), encoding="utf-8"))
    for part in ("build", "look"):
        whole = json.loads(json.dumps(base[part]))
        for k, v in b.get(part, {}).items():
            if isinstance(v, dict) and isinstance(whole.get(k), dict):
                whole[k].update(v)
            else:
                whole[k] = v
        b[part] = {k: v for k, v in whole.items() if not k.startswith("_")}
    b.setdefault("props", {})
    b["name"] = name
    return b


def fill(text, **words):
    """Puts each {word} into a biome's wording. (Not str.format: the wording is prose and may hold braces.)"""
    for k, v in words.items():
        text = text.replace("{%s}" % k, v)
    return text


def pictures(bio, layout=False):
    """The sentence that names the attached pictures, in the order paint() attaches them."""
    refs = bio["refs"]
    n = len(refs) + (1 if layout else 0)
    said = ["One picture is", "Two pictures are", "Three pictures are", "Four pictures are"][n - 1] + " attached."
    k = 1
    if layout:
        said += " PICTURE 1 is the LAYOUT: the exact layout of one stretch of the level, flat shapes on a dark ground."
        k = 2
    for r in refs:
        said += " PICTURE %d is the %s: %s" % (k, r["name"], r["is"])
        k += 1
    return said


def prop_of(bio, pr):
    """A room's prop, with what the biome's kit says of it ("kit": "<name>") under the room's own words."""
    if pr.get("kit"):
        whole = dict(bio["props"][pr["kit"]])
        whole.update(pr)
        return whole
    return pr


def run_speed(art):
    """Her top running speed, from the tuning file the room names or the one config.json names."""
    cfg = json.load(open(os.path.join(ROOT, "config.json"), encoding="utf-8"))
    path = resolve(art.get("tuning") or cfg["run_speed_from"])
    for line in open(path, encoding="utf-8"):
        if line.startswith("run_speed="):
            return float(line.split("=")[1].split(";")[0])
    sys.exit("no run_speed in " + path)


def copy_run(art, W, dest):
    """The controller's recording of the room, copied beside the build for the scene and the checks. A room cut from a
    longer level ("until_col") keeps the steps before she passes that column, and its camera stops at the room's end
    as a real room's does ("clamp_camera")."""
    r = art.get("recording")
    if not r:
        if os.path.exists(dest):
            os.remove(dest)
        return None
    src = resolve(r["file"])
    rec = json.load(open(src, encoding="utf-8"))
    frames = rec["frames"]
    if r.get("until_col") is not None:
        past = [i for i, s in enumerate(frames) if s["x"] > float(r["until_col"]) * CELL]
        frames = frames[:past[0]] if past else frames
    if r.get("clamp_camera"):
        for s in frames:
            s["cam"][0] = min(max(s["cam"][0], SW / 2), W - SW / 2)
    rec["frames"] = frames
    json.dump(rec, open(dest, "w"))
    return {"from": r["file"], "steps": len(frames), "seconds": round(len(frames) / 60.0, 2)}


def prop_cells(art):
    """Every cell a prop stands in: left out of the stretches' layout, like the brambles, because it is painted alone."""
    return {(x, y) for pr in art.get("props", {}).values()
            for x in range(pr["cells"][0], pr["cells"][2]) for y in range(pr["cells"][1], pr["cells"][3])}


def low_faces(g):
    """The faces of steps one or two blocks high: [{x, y: [top, bottom], open: the side the air is on}]."""
    hh, ww = len(g), len(g[0])
    low = []
    for x in range(ww):
        for side in (-1, 1):
            nx = x + side
            if nx < 0 or nx >= ww:
                continue
            y = 0
            while y < hh:
                if not (g[y][x] == "#" and g[y][nx] not in "#<>"):
                    y += 1
                    continue
                y0 = y
                while y < hh and g[y][x] == "#" and g[y][nx] not in "#<>":
                    y += 1
                if y - y0 < 3:
                    low.append({"x": (x if side < 0 else x + 1) * CELL, "y": [y0 * CELL, y * CELL], "open": side})
    return low


def lows(level):
    """Writes the low faces into a build made before the artist knew them (the fae leap, 2026-11-10: with none in its
    manifest the scene could not keep a run frame's leading foot out of the step she was about to vault)."""
    p = paths(level)
    mp = os.path.join(p["build"], "manifest.json")
    man = json.load(open(mp))
    man["low_walls"] = low_faces(room.load(p["txt"]))
    json.dump(man, open(mp, "w"), indent=1)
    print("%s: %d low faces written to its manifest" % (level, len(man["low_walls"])))


def apply_paint_patches(layer, pixels, art, raw_dir):
    for patch in art.get("paint_patches", {}).get(layer, []):
        image = Image.open(os.path.join(raw_dir, patch["file"])).convert("RGBA")
        x, y = patch["pos"]
        pixels[y:y + image.height, x:x + image.width] = np.asarray(image)


def paths(level):
    d = os.path.join(ROOT, "rooms", level)
    art_p = os.path.join(d, "art.json")
    art = json.load(open(art_p, encoding="utf-8")) if os.path.exists(art_p) else {}
    global FILL_RIGHT
    FILL_RIGHT = bool(art.get("fill_right", False))
    kit = os.path.join(ROOT, "kits", art.get("biome", "none"))
    return {"txt": resolve(art["map"]) if art.get("map") else os.path.join(d, "map.txt"),
            "art": art_p,
            "notes": os.path.join(d, "prompts"),
            "raw": os.path.join(d, "raw"),
            "build": os.path.join(d, "build"),
            "kit_notes": os.path.join(kit, "prompts"),
            "kit_raw": os.path.join(kit, "raw")}


FILL_RIGHT = False               # the room's art.json "fill_right": one more stretch ends at its right edge (set by paths())


def chunks(g):
    w = len(g[0])
    starts = list(range(0, max(1, w - CHUNK + STEP), STEP))
    out = [s for s in starts if s + CHUNK <= w] or [0]
    if FILL_RIGHT and out[-1] + CHUNK < w:      # a room not 30k + 32 long: its last blocks painted too, by a stretch overlapping its neighbour
        out.append(w - CHUNK)
    return out


def vstarts(g):
    """The row each row of pictures starts at, from the room's top. A room one screen high: [0]. A taller room is
    tiled from its bottom up, 18 blocks a picture, 2 shared with the picture below; the top row starts at 0 and
    shares whatever is left."""
    H = len(g)
    if H <= ROWS:
        return [0]
    out, y = [], H - ROWS
    while y > 0:
        out.append(y)
        y -= VSTEP
    return sorted(set(out + [0]))


def tiles(g):
    """Every picture of the play plane that has something to paint: [{name, tag, c0, r0}]. A room one screen high has
    one a stretch, play_<i>, as the jam did. A taller room has a grid, play_<i>_<j> (j counts rows of pictures from
    the bottom), less the pictures that would hold only air or only rock: the build fills solid rock itself.
    The top row of pictures shares most of its height with the row below. One of its pictures is painted only if
    the part it alone covers holds something to paint, and the build uses only that part of it (and 2 blocks more,
    to join on): laid whole over the row below, two paintings of the same ground would be mixed half and half.
    (Left unpainted at first, the top three blocks of the first tall room's end wall were plain filled rock with a
    square corner.)"""
    hs, vs = chunks(g), vstarts(g)
    if len(vs) == 1:
        return [{"name": "play_%d" % i, "tag": "%d" % i, "c0": c0, "r0": 0} for i, c0 in enumerate(hs)]
    H = len(g)

    def top_cells(c0, ra, rb):
        return sum(1 for r in range(ra, rb) for c in range(c0, c0 + CHUNK)
                   if g[r][c] in "-<>" or (g[r][c] == "#" and r > 0 and g[r - 1][c] not in "#-<>"))
    out = []
    for i, c0 in enumerate(hs):
        for j, r0 in enumerate(reversed(vs)):
            cells = [g[r][c] for r in range(r0, min(H, r0 + ROWS)) for c in range(c0, c0 + CHUNK)]
            painted = sum(ch in PAINTED for ch in cells)
            if painted == 0 or painted == len(cells):
                continue
            # (2026-11-26, spring_04: a standing top ON the lower row's first two rows was then painted only by the
            # lower picture, at its very edge, which the wording paints as plain rock with no moss cap: a bare strip
            # under a straight line. Such a top keeps the picture above it, unless it lies only in the strips a neighbour shares.)
            if r0 == 0 and len(vs) > 1 and vs[1] < ROWS - 2 and not any(
                    g[r][c] in PAINTED for r in range(0, vs[1]) for c in range(c0, c0 + CHUNK)) and not any(
                    g[r][c] in "#<>-" and g[r - 1][c] not in "#<>-" for r in range(vs[1], vs[1] + 2) for c in range(c0 + 2, c0 + CHUNK - 2)):
                continue
            t = {"name": "play_%d_%d" % (i, j), "tag": "%d_%d" % (i, j), "c0": c0, "r0": r0}
            if r0 == 0 and vs[1] < ROWS - 2:
                t["rows"] = vs[1] + 2              # the build uses this many of its rows, from its top
            out.append(t)
    return out


def room_props(art, bio, g):
    """The room's props: the ones its art file names, and one of the biome's own for each thing the greybox marks on
    the map: a vine for each column of S, a gate for each column of X (where the biome's kit has them)."""
    props = {}
    for ch, kit in (("S", "vine"), ("X", "gate")):
        if kit not in bio["props"]:
            continue
        pad = bio["props"][kit].get("pad", [0, 0, 0, 0])            # blocks added left, above, right, below
        for x in range(len(g[0])):
            y = 0
            while y < len(g):
                if g[y][x] != ch:
                    y += 1
                    continue
                y0 = y
                while y < len(g) and g[y][x] == ch:
                    y += 1
                props["%s_%d_%d" % (kit, x, y0)] = {"cells": [x - pad[0], y0 - pad[1], x + 1 + pad[2], y + pad[3]], "kit": kit}
    named = art.get("props", {})

    def overlap(p, q):
        return p[0] < q[2] and q[0] < p[2] and p[1] < q[3] and q[1] < p[3]
    props = {k: v for k, v in props.items() if not any(overlap(v["cells"], q["cells"]) for q in named.values())}
    props.update(named)          # a thing the art file names is not set a second time for its mark on the map
    return props


def prompts(level):
    p = paths(level)
    g = room.load(p["txt"])
    art = json.load(open(p["art"], encoding="utf-8"))
    bio = biome(art["biome"])
    for d in (p["notes"], p["raw"], p["kit_notes"], p["kit_raw"]):
        os.makedirs(d, exist_ok=True)
    if (len(g[0]) - CHUNK) % STEP and not FILL_RIGHT:
        print("WARNING: the room is %d blocks long; the painter needs 30k + 32 (its last %d blocks would go unpainted; art.json \"fill_right\": true paints them)" % (
            len(g[0]), (len(g[0]) - CHUNK) % STEP))
    tall = len(g) > ROWS
    whole = os.path.join(p["raw"], "blockout.png")
    held = prop_cells(art)
    room.blockout(["".join(ch if ch in PAINTED and (x, y) not in held else "." for x, ch in enumerate(row)) for y, row in enumerate(g)],
                  whole)                                            # brambles and props are painted on their own
    end = bio["end"]
    head = pictures(bio) + "\n\n" + bio["style"]

    def write(folder, name, text):
        open(os.path.join(folder, name + ".txt"), "w", encoding="utf-8").write(text.strip() + "\n")

    # the biome's kit: what every room of the biome shares. A room that words a layer for itself keeps that one.
    own = art.get("layers", {})
    for name, layer in bio["layers"].items():
        # a layer painted to the room's layout (a friend's room's backdrop) is given the layout as its first picture
        head_l = (pictures(bio, layout=True) + "\n\n" + bio["style"]) if layer.get("layout") else head
        text = head_l + "\n\n" + bio["scene"] + "\n\n" + own.get(name, layer["text"]) + "\n\n" + end
        write(p["notes"] if name in own else p["kit_notes"], name, text)
    if art.get("plants") and bio["build"]["plant_kit"]:     # separate plants set out along her path, one by one
        write(p["kit_notes"], "plants_kit", head + "\n\n" + bio["plant_kit"] + "\n\n" + end)
    if bio.get("grass_kit"):        # bands of grass and flowers laid unbroken along every top
        write(p["kit_notes"], "grass", head + "\n\n" + bio["grass_kit"] + "\n\n" + end)
    if bio.get("grass_tall_kit"):   # bands of larger growth, set behind the grass in patches
        write(p["kit_notes"], "grass_tall", head + "\n\n" + bio["grass_tall_kit"] + "\n\n" + end)
    if any("B" in row for row in g):
        write(p["kit_notes"], "brambles", head + "\n\n" + bio["brambles"] + "\n\n" + end)
    if bio.get("water") and any("~" in row for row in g):       # still water, laid in every run of ~
        write(p["kit_notes"], "water", head + "\n\n" + bio["water"] + "\n\n" + end)
    if any("^" in row for row in g):
        write(p["kit_notes"], "thorns", head + "\n\n" + bio["thorns"] + "\n\n" + end)
    for name, pr in room_props(art, bio, g).items():
        if pr.get("paint"):
            continue
        whole_pr = prop_of(bio, pr)
        c0x, c0y, c1x, c1y = whole_pr["cells"]
        uw, uh = whole_pr.get("units", [c1x - c0x, c1y - c0y])      # the picture's shape, where it is not the cells' (a bridge 20 blocks by 1)
        text = head + "\n\n" + fill(bio["prop"], w=str(uw), h=str(uh), what=whole_pr["what"]) + "\n\n" + end
        if pr.get("kit"):
            write(p["kit_notes"], "prop_" + pr["kit"], text)
        else:
            write(p["notes"], "prop_" + name, text)

    # the room's own pictures: one a stretch, or a grid of them in a room taller than a screen
    head2 = pictures(bio, layout=True) + "\n\n" + bio["style"]
    full = Image.open(whole)
    wanted = set()
    for t in tiles(g):
        c0, r0, tag = t["c0"], t["r0"], t["tag"]
        full.crop((c0 * CELL, r0 * CELL, (c0 + CHUNK) * CELL, (r0 + ROWS) * CELL)).save(os.path.join(p["raw"], "blockout_%s.png" % tag))
        features = ""
        for key, line in art.get("features", {}).items():      # "<col>", or "<col>,<row>" in a room taller than a screen
            col, _, row = key.partition(",")
            if c0 <= int(col) < c0 + CHUNK and (row == "" or r0 <= int(row) < r0 + ROWS):
                features += line.rstrip() + "\n"
        rows = [row[c0:c0 + CHUNK] for row in g[r0:r0 + ROWS]]
        has_vine = any("|" in row for row in rows)
        # a bar that a prop stands on is not in the layout, so it is not worded either
        has_bars = any(ch == "-" and (c0 + i, r0 + j) not in held for j, row in enumerate(rows) for i, ch in enumerate(row))
        write(p["notes"], t["name"], fill(
            bio["play"], head=head2, scene=bio["scene"], features=features, vine=bio["vine_line"] if has_vine else "",
            bars=art.get("play_bars", bio["play_bars"]) if has_bars else "", plants=bio["plants"][(c0 // STEP + r0 // VSTEP) % len(bio["plants"])], end=end))
        wanted.add(t["name"])
        # what stands just behind the play plane. Where the biome's kit has trees, the build sets them behind the
        # ledges and vines itself, and a picture is painted only if the room words one for this stretch. A biome
        # without them gets a picture wherever there are ledges to carry, as the jam did.
        what = art.get("back", {}).get(tag, "" if bio["layers"].get("trees") or tall else (bio["back_what"] if has_bars else ""))
        if what:
            write(p["notes"], "back_" + tag, fill(bio["back"], head=head2, scene=bio["scene"], what=what, end=end))
            wanted.add("back_" + tag)
    for f in os.listdir(p["notes"]):                       # a prompt left from an earlier layout of the room
        if f.endswith(".txt") and f.startswith(("play_", "back_")) and f[:-4] not in wanted:
            if not os.path.exists(os.path.join(p["raw"], f[:-4] + ".png")):
                os.remove(os.path.join(p["notes"], f))
    print("prompts in %s and %s (%d pictures of the play plane)" % (p["notes"], p["kit_notes"], len(tiles(g))))


def jobs_for(level, only=None):
    """Every painting not made yet: [(name, command)], the biome's kit first."""
    p = paths(level)
    art = json.load(open(p["art"], encoding="utf-8"))
    bio = biome(art["biome"])
    refs = [resolve(r["file"]) for r in bio["refs"]]
    jobs = []
    for notes, raw in ((p["kit_notes"], p["kit_raw"]), (p["notes"], p["raw"])):
        for f in sorted(os.listdir(notes)):
            if not f.endswith(".txt"):
                continue
            name = f[:-4]
            out = os.path.join(raw, name + ".png")
            if os.path.exists(out) or (only and name not in only):
                continue
            cmd = [sys.executable, os.path.join(ROOT, "tools", "paint.py"), os.path.join(notes, f), out]
            if name.startswith(("play_", "back_")):
                cmd += ["--ref", os.path.join(p["raw"], "blockout_%s.png" % name[5:])]
            elif bio["layers"].get(name, {}).get("layout"):
                cmd += ["--ref", os.path.join(p["raw"], "blockout.png")]
            for r in refs:
                cmd += ["--ref", r]
            if bio["layers"].get(name, {}).get("alpha", True):
                cmd += ["--transparent"]
            jobs.append((("kit " if raw == p["kit_raw"] else "") + name, cmd))
    return jobs


def cost(level):
    jobs = jobs_for(level)
    print("%d paintings to make: %s" % (len(jobs), ", ".join(j[0] for j in jobs) or "none"))


def paint(level, workers=5, only=None):
    jobs = jobs_for(level, only)

    def run(job):
        r = subprocess.run(job[1], capture_output=True, text=True)
        return job[0], (r.stdout + r.stderr).strip().splitlines()[-1:] or ["(no output)"]

    with concurrent.futures.ThreadPoolExecutor(workers) as ex:
        for name, last in ex.map(run, jobs):
            print("%-14s %s" % (name, last[0]), flush=True)


def cover(im, size):
    k = max(size[0] / im.width, size[1] / im.height)
    im = im.resize((round(im.width * k), round(im.height * k)), Image.LANCZOS)
    x, y = (im.width - size[0]) // 2, (im.height - size[1]) // 2
    return im.crop((x, y, x + size[0], y + size[1]))


def premul(im):
    a = np.asarray(im.convert("RGBA")).astype(np.float32) / 255
    a[..., :3] *= a[..., 3:]
    return a


def unpremul(a):
    al = a[..., 3:]
    out = a.copy()
    out[..., :3] = np.where(al > 1e-4, a[..., :3] / np.maximum(al, 1e-4), 0)
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8), "RGBA")


def blur(im, r):
    """Blur with the colour weighted by its alpha, so soft edges do not pick up the hidden colour of clear pixels."""
    if r <= 0:
        return im.convert("RGBA")
    from scipy import ndimage
    a = premul(im)
    a = np.dstack([ndimage.gaussian_filter(a[..., c], r) for c in range(4)])
    return unpremul(a)


def haze_under(im, haze, air, r=6):
    """The air's colour laid into the painting's broad colour only: each stroke's difference from it is kept whole, so
    the distance pales and the oil paint still shows (build "strokes": true; Justin, 2026-11-29: "make sure we are
    keeping the oil painting theme throughout the level backgrops")."""
    from scipy import ndimage
    a = np.asarray(im.convert("RGBA")).astype(np.float32)
    w = a[..., 3] / 255.0
    under = np.maximum(ndimage.gaussian_filter(w, r), 1e-3)
    for c in range(3):
        low = ndimage.gaussian_filter(a[..., c] * w, r) / under
        a[..., c] = np.clip(a[..., c] + (air[c] - low) * haze, 0, 255)
    return Image.fromarray(a.astype(np.uint8), "RGBA")


def clean(im):
    """The painter's transparent areas can hold faint leftover blocks of alpha. Anything faint that is not right
    beside solid paint is cleared, so soft painted edges stay and the leftovers go."""
    from scipy import ndimage
    arr = np.asarray(im.convert("RGBA")).copy()
    al = arr[..., 3]
    near = ndimage.binary_dilation(al > 150, iterations=10)
    arr[..., 3] = np.where((al < 90) & ~near, 0, al)
    arr[..., 3] = np.where(al < 14, 0, arr[..., 3])
    return Image.fromarray(arr, "RGBA")


def solid_only(im):
    """For far, flat silhouettes: only solid paint is kept (with a slightly soft edge). Half-clear leftovers, which
    show as faint blocks once the layer is tinted, all go; the mist between layers is drawn by the scene instead."""
    arr = np.asarray(im.convert("RGBA")).copy()
    al = arr[..., 3].astype(np.float32)
    arr[..., 3] = (np.clip((al - 150) / 60, 0, 1) * 255).astype(np.uint8)
    return Image.fromarray(arr, "RGBA")


def by_height(im, h=SH):
    return im.resize((round(im.width * h / im.height), h), Image.LANCZOS)


def lip(opaque, s, x_shift=0, reach=90):
    """Where a standing surface's painted top really is, against its collision line (px, + is below): the first row
    that is painted across most of the surface's span and stays so. Plants, mushrooms and fallen wood painted on the
    ground cover little of any row, so they do not count as ground (walking up each column from the line did count
    them, and passed a bank whose top was 10-15 px low: "she is standing above ground", Justin 2026-11-10).
    Returns (offset or None, share of the span with no paint at the line)."""
    H, W = opaque.shape
    xa, xb = max(0, s["x"][0] + 10 - x_shift), min(W, s["x"][1] - 10 - x_shift)
    if xb - xa < 48:
        return "skip", 0.0
    y0, y1 = max(0, s["y"] - reach), min(H, s["y"] + reach)
    cover_rows = opaque[y0:y1, xa:xb].mean(axis=1)
    at_line = opaque[min(H - 1, s["y"] + 10), xa:xb]
    missing = 1.0 - float(at_line.mean())
    if missing > 0.4:
        return None, missing
    need = 0.8 * (1.0 - missing)
    for r in range(len(cover_rows) - 12):
        if cover_rows[r] >= need and cover_rows[r:r + 12].min() >= need * 0.95:
            return float(y0 + r - s["y"]), missing
    return None, missing


def top_profile(opaque, s, ceil=None, reach=110, win=360, step=120):
    """A standing surface's painted top against its collision line, column by column (px, + is below), or None where
    no stretch of it has a top within `reach`. Read in windows `win` px wide along the surface, as lip reads the
    whole of it: the first row painted across most of the window that stays so. `ceil` (a row for each column of the
    surface, or None): nothing above it is read, so a bough hanging two blocks over a top is not taken for the top.
    One long top painted by four pictures at four heights has no one height to read (the long Spring room)."""
    H, W = opaque.shape
    xa, xb = s["x"]
    wide = xb - xa
    if wide < 68:
        return None
    win = min(win, wide - 20)
    starts = list(range(xa + 10, xb - 10 - win + 1, step))
    if not starts or starts[-1] != xb - 10 - win:
        starts.append(xb - 10 - win)
    at, offs = [], []
    for wa in starts:
        top_from = s["y"] - reach
        if ceil is not None:
            top_from = max(top_from, int(np.max(ceil[wa - xa:wa - xa + win])))
        y0, y1 = max(0, top_from), min(H, s["y"] + reach + 14)
        cover_rows = opaque[y0:y1, wa:wa + win].mean(axis=1)
        for r in range(len(cover_rows) - 12):
            if cover_rows[r] >= 0.8 and cover_rows[r:r + 12].min() >= 0.76:
                at.append(wa + win / 2.0)
                offs.append(float(y0 + r - s["y"]))
                break
    if not at:
        return None
    prof = np.interp(np.arange(xa, xb), at, offs).astype(np.float32)
    k = min(241, max(3, (len(prof) // 2) * 2 - 1))          # the heights run into each other over two blocks either way
    pad = np.pad(prof, k // 2, mode="edge")
    return np.convolve(pad, np.ones(k, np.float32) / k, mode="valid").astype(np.float32)


def slope_profile(opaque, cols, line, win=91, up=140, down=240):
    """A slope's painted surface against its collision line, for each of its columns (px, + is below), or None. Read
    as a top is (top_profile): with the slope laid flat, the first row painted across most of a window `win` px wide
    that stays so, so grass tips and a flower standing on the slope are not taken for it."""
    H = opaque.shape[0]
    offs = np.arange(-up, down)
    rows = np.clip(np.round(line)[None, :].astype(np.int64) + offs[:, None], 0, H - 1)
    flat = opaque[rows, np.asarray(cols)[None, :]].astype(np.float32)
    k = min(win, max(3, (len(cols) // 2) * 2 - 1))
    cover = np.stack([np.convolve(np.pad(r, k // 2, mode="edge"), np.ones(k, np.float32) / k, mode="valid") for r in flat])
    out = np.full(len(cols), np.nan, np.float32)
    for q in range(0, len(cols)):
        c = cover[:, q]
        hit = np.nonzero(c >= 0.8)[0]
        for r in hit:
            if r + 12 <= len(c) and c[r:r + 12].min() >= 0.76:
                out[q] = offs[r]
                break
    if np.isnan(out).mean() > 0.4:
        return None
    idx = np.arange(len(cols))
    good = ~np.isnan(out)
    return np.interp(idx, idx[good], out[good]).astype(np.float32)


def top_offsets(opaque, surf, x_shift=0):
    """For each standing surface: where the painted top sits against its collision line (px, + is below), or None
    when most of its span is unpainted. `opaque` is the layer's solid paint; x_shift is its left edge in the level."""
    out = []
    for s in surf:
        off, missing = lip(opaque, s, x_shift)
        out.append((s, off, missing))
    return out


def refit(level, floats=5, sunk=14, reach=60, aim=-3):
    """Moves a solid surface onto its line where its painted top floats more than `floats` px below the line (she
    would stand in the air) or lies more than `sunk` px above it (she would stand in it): column by column, what is
    above the top moves with it and what is below is stretched to the bottom, so nothing tears. The painting as it
    came is kept in raw/as_painted.
    A surface with a ledge or another surface above it is moved too (the jam's refit left it: its whole column moved,
    and the ledge with it; Spring's first room had a ground 28 px high under a bough). There only the paint below a
    ceiling moves, halfway between the thing above and this surface's line: from the ceiling down to the top the
    picture is stretched, and above the ceiling it is left as painted."""
    from scipy import ndimage
    p = paths(level)
    g = room.load(p["txt"])
    H = len(g) * CELL
    surf = room.surfaces(g)
    done = 0
    for i, c0 in enumerate(chunks(g)):
        f = os.path.join(p["raw"], "play_%d.png" % i)
        if not os.path.exists(f):
            continue
        x0 = c0 * CELL
        im = cover(clean(Image.open(f)), (CHUNK * CELL, H))
        a = np.asarray(im).astype(np.float32)
        op = a[..., 3] > 128
        W = a.shape[1]
        shift = np.zeros(W, np.float32)       # how far each column's top must move (+ down)
        line = np.full(W, -1, np.float32)
        ceil = np.full(W, -1, np.float32)     # where something stands above: nothing above this row moves
        moved = []
        for s2 in surf:
            if s2["kind"] != "solid" or s2["x"][1] <= x0 + 40 or s2["x"][0] >= x0 + W - 40:
                continue
            over = [o for o in surf if o is not s2 and o["y"] < s2["y"] and o["x"][1] > s2["x"][0] and o["x"][0] < s2["x"][1]]
            if any(s2["y"] - o["y"] < 4 * CELL for o in over):
                continue                           # something stands close above it: there is no room to stretch
            off, _ = lip(op, s2, x0)
            if off in (None, "skip") or abs(off) > reach or (-sunk <= off <= floats):
                continue
            xa, xb = max(0, s2["x"][0] - x0), min(W, s2["x"][1] - x0)
            shift[xa:xb] = aim - off           # onto its line and a little over, so her soles sit in the moss
            line[xa:xb] = s2["y"]
            for o in over:
                oa, ob = max(xa, o["x"][0] - x0 - CELL), min(xb, o["x"][1] - x0 + CELL)
                if ob > oa:
                    ceil[oa:ob] = np.maximum(ceil[oa:ob], (o["y"] + CELL + s2["y"]) / 2.0)
            moved.append((s2, off))
        if not moved:
            continue
        # the lip that overhangs a moved surface's end moves with it: up to 120 px of the open air beside it takes its
        # shift and its line. (Left to the blend below, the overhang stayed where it was painted and the moss tore
        # at the collision's edge: Spring's first room, 2026-11-14.)
        taken = np.zeros(W, bool)
        for o in surf:
            taken[max(0, o["x"][0] - x0):max(0, min(W, o["x"][1] - x0))] = True
        for s2, off in moved:
            xa, xb = max(0, s2["x"][0] - x0), min(W, s2["x"][1] - x0)
            for side, k, inside in ((-1, xa - 1, xa), (1, xb, xb - 1)):
                n = 0
                while 0 <= k < W and not taken[k] and n < 120:
                    line[k], shift[k], ceil[k] = line[inside], shift[inside], ceil[inside]
                    k += side
                    n += 1
        # columns between refitted surfaces take a blend of their neighbours' shifts, so faces do not tear
        known = line >= 0
        soft = ndimage.uniform_filter1d(shift, 48)
        shift = np.where(known, shift, soft)
        line = np.where(known, line, H * 0.5)
        rows = np.arange(H, dtype=np.float32)[:, None]
        top = line[None, :] - shift[None, :]                       # where the top is painted now
        below = top + (rows - line[None, :]) * (H - top) / np.maximum(1.0, H - line[None, :])
        c = ceil[None, :]
        under = c + (rows - c) * (top - c) / np.maximum(1.0, line[None, :] - c)     # ceiling..line shows ceiling..top
        above = np.where(c >= 0, np.where(rows < c, rows, under), rows - shift[None, :])
        src = np.where(rows < line[None, :], above, below)
        cols = np.broadcast_to(np.arange(W, dtype=np.float32)[None, :], src.shape)
        pm = a.copy()
        pm[..., :3] *= pm[..., 3:4] / 255.0
        out = np.stack([ndimage.map_coordinates(pm[..., c], [src, cols], order=1, mode="constant", cval=0.0) for c in range(4)], axis=2)
        al = np.maximum(out[..., 3:4], 1e-3)
        out[..., :3] = np.clip(out[..., :3] * 255.0 / al, 0, 255)
        keep = os.path.join(p["raw"], "as_painted")
        os.makedirs(keep, exist_ok=True)
        if not os.path.exists(os.path.join(keep, "play_%d.png" % i)):
            os.replace(f, os.path.join(keep, "play_%d.png" % i))
        Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), "RGBA").save(f)
        done += 1
        print("stretch %d: refitted %s" % (i, "; ".join("x %d-%d y %d was %+.0f px" % (s2["x"][0], s2["x"][1], s2["y"], off) for s2, off in moved)))
    return done


def ends(g):
    """Every end of a standing surface that has open air beside it: [{x, y, open: -1 air on the left, +1 on the
    right, kind, wide: the surface's width}]. These are the edges she runs off and lands on."""
    out = []
    w = len(g[0])
    for s in room.surfaces(g):
        row = s["y"] // CELL
        if s["x"][1] - s["x"][0] < 2 * CELL:
            continue                            # a sliver one block wide (the top of a wall at the room's edge): nowhere to stand
        for side, x in ((-1, s["x"][0]), (1, s["x"][1])):
            col = x // CELL - 1 if side < 0 else x // CELL
            if col < 0 or col >= w or g[row][col] in "#<>-":
                continue
            out.append({"x": x, "y": s["y"], "open": side, "kind": s["kind"], "wide": s["x"][1] - s["x"][0]})
    return out


def lip_reach(op, x, y, side, kind="solid"):
    """How far the painted top of a surface reaches out past its end (px; + is out over the air, - is short of the
    end), read in the rows of its cap. None when most of those rows hold no paint near the end."""
    H, W = op.shape
    outs = []
    for yy in range(y + 4, min(H, y + (24 if kind == "ledge" else 44)), 4):
        xx = x - side * 14                        # a little inside the end
        if not 0 <= xx < W:
            continue
        if op[yy, xx]:                            # painted here: walk out into the air until the paint stops
            while 0 < xx < W - 1 and op[yy, xx + side] and (xx + side - x) * side < 200:
                xx += side
            outs.append((xx - x) * side + 1)
        else:                                     # no paint: walk back in until there is some
            while 0 <= xx < W and not op[yy, xx] and (x - xx) * side < 120:
                xx -= side
            outs.append((xx - x) * side + 1 if 0 <= xx < W and op[yy, xx] else None)
    found = [o for o in outs if o is not None]
    return float(np.median(found)) if outs and len(found) >= 0.6 * len(outs) else None


def trim_lips(pa, g, keep=8, zone=120):
    """A room's art "trim_lips": clears what the fit leaves at a ledge's end (the tutorial, Justin 2026-11-24: "the
    tutorial has vegitation drawn off the ledge", "weird artifact here"). Past each end, in the open air from just
    above its top down to 60 px over the next thing below, thin paint goes (under 13 px across): a strip of moss
    ran two blocks out over the vine pit. And in the last `zone` px before the end, a flat slab standing 5 to 18
    px above the top line (where two pictures joined, one had painted the top that much higher) is cleared down to
    the line: a block of moss stood on its own at the bounce shelf's end. In place on straight RGBA bytes."""
    from scipy import ndimage
    H, W = pa.shape[:2]
    hh, ww = len(g), len(g[0])
    cut = 0
    for e in ends(g):
        X, y, side = e["x"], e["y"], e["open"]
        c_air = X // CELL if side > 0 else X // CELL - 1
        r = y // CELL
        while r < hh and g[r][c_air] not in "#-<>":
            r += 1
        y_bot = min(H, r * CELL - 60, y + 400)
        # only what is thin goes (a strand of moss, a line of grass): a straight cut through all of it left a square
        # edge on every lip (Justin, 2026-11-24: "still some rough cuts")
        x_a, x_b = (X + keep, min(W, X + 300)) if side > 0 else (max(0, X - 300), X - keep)
        if x_b - x_a > 0 and y_bot > y - 6:
            reg = pa[y - 6:y_bot, x_a:x_b, 3]
            thick = ndimage.binary_dilation(ndimage.binary_opening(reg > 128, np.ones((13, 13), bool)), np.ones((5, 5), bool))
            thin = (reg > 0) & ~thick
            # a plant on the floor below is not the lip's: its fronds went in little squares (2026-11-28, Justin: "half
            # errased vegitation"). Only what the lip's own rows hold, or hangs from them, is cleared
            lab, _ = ndimage.label(reg > 0)
            own = np.unique(lab[:60])
            floor = np.unique(lab[-1:]) if y_bot < y + 400 else []
            thin &= np.isin(lab, own[own > 0]) & ~np.isin(lab, floor)
            cut += int((reg[thin] > 128).sum())
            reg[thin] = 0
        # the slab: columns near the end (and 20 px past it) solid from 18 to 5 px above the line and clear from 40 to 24
        # px above it, unbroken (gaps of 3 px closed) over 24 px or more: a tuft of grass is thinner, a plant taller
        x_a, x_b = (X - zone, X + 20) if side > 0 else (X - 20, X + zone)
        x_a, x_b = max(0, x_a), min(W, x_b)
        low = (pa[y - 18:y - 5, x_a:x_b, 3] > 128).mean(axis=0) >= 0.75
        high = (pa[y - 40:y - 24, x_a:x_b, 3] > 128).mean(axis=0) <= 0.25
        slab = ndimage.binary_closing(low & high, structure=np.ones(4, bool))
        lab, n = ndimage.label(slab)
        for k in range(1, n + 1):
            js = np.where(lab == k)[0]
            if len(js) >= 24:
                pa[y - 40:y - 3, x_a + js[0]:x_a + js[-1] + 1, 3] = 0
                cut += 37 * len(js)
                print("  lip x %d y %d: a slab %d px wide cleared" % (X, y, len(js)))
    print("  lips trimmed: %d px of paint past an end or raised at one cleared" % cut)


LIP_OUT, LIP_SHORT, LEDGE_OUT = 20, -12, 30      # how far a top may reach past its end, or stop short of it, px


def lip_ok(reach, kind):
    return reach is not None and LIP_SHORT <= reach <= (LEDGE_OUT if kind == "ledge" else LIP_OUT)


def lipfit(level, aim=4):
    """Brings a painted top back to where the solid ground ends. Where a top reaches out over a pit past its end by
    more than the line (she would fall through painted ground), or stops short of it (she would stand on air), the
    picture is squeezed or stretched sideways over the surface's last 240 px, so its edge lands `aim` px past the end;
    what hangs beyond the edge moves with it. The painter overshoots a pit's far lip by up to 50 px (Spring's first
    room); the jam only noted this, and checked a shaft's faces alone."""
    from scipy import ndimage
    p = paths(level)
    g = room.load(p["txt"])
    H = len(g) * CELL
    done = 0
    for i, c0 in enumerate(chunks(g)):
        f = os.path.join(p["raw"], "play_%d.png" % i)
        if not os.path.exists(f):
            continue
        x0 = c0 * CELL
        im = cover(clean(Image.open(f)), (CHUNK * CELL, H))
        a = np.asarray(im).astype(np.float32)
        W = a.shape[1]
        rows = np.arange(H, dtype=np.float32)[:, None]
        cols = np.arange(W, dtype=np.float32)[None, :]
        src = np.broadcast_to(cols, (H, W)).copy()
        fitted = []
        for e in ends(g):
            X = e["x"] - x0
            if not 90 <= X <= W - 90:
                continue
            reach = lip_reach(a[..., 3] > 128, X, e["y"], e["open"], e["kind"])
            if reach is None or lip_ok(reach, e["kind"]) or abs(reach) > 160:
                continue
            span = float(min(240, 0.45 * e["wide"]))
            u = (cols - X) * e["open"]                                   # + is out over the air
            # beyond the edge the move is whole for 40 px (the creeper on the lip), then dies away: carried all the
            # way across a pit it pushed the far side's lip 49 px out over the gap
            away = max(100.0, 2.5 * abs(reach - aim))
            carry = np.clip(1.0 - (u - aim - 40.0) / away, 0, 1)
            us = np.where(u >= aim, u + (reach - aim) * carry,
                          np.where(u > -span, -span + (u + span) * (reach + span) / (aim + span), u))
            y_top, y_bot = e["y"] - 160, (e["y"] + 200 if e["kind"] == "ledge" else H)
            fade = np.clip((rows - (y_top - 40)) / 40.0, 0, 1) * np.clip((y_bot + 40 - rows) / 40.0, 0, 1)
            near = (u > -span - 20) & (u < 60 + away)
            src = np.where(near, src + (X + e["open"] * us - cols) * fade, src)
            fitted.append((e, reach))
        if not fitted:
            continue
        pm = a.copy()
        pm[..., :3] *= pm[..., 3:4] / 255.0
        rr = np.broadcast_to(rows, src.shape)
        out = np.stack([ndimage.map_coordinates(pm[..., c], [rr, src], order=1, mode="constant", cval=0.0) for c in range(4)], axis=2)
        al = np.maximum(out[..., 3:4], 1e-3)
        out[..., :3] = np.clip(out[..., :3] * 255.0 / al, 0, 255)
        keep = os.path.join(p["raw"], "as_painted")
        os.makedirs(keep, exist_ok=True)
        if not os.path.exists(os.path.join(keep, "play_%d.png" % i)):
            os.replace(f, os.path.join(keep, "play_%d.png" % i))
        Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), "RGBA").save(f)
        done += 1
        print("stretch %d: lip fitted %s" % (i, "; ".join("x %d y %d (%s) was %+.0f px out" % (
            e["x"], e["y"], "left" if e["open"] < 0 else "right", reach) for e, reach in fitted)))
    return done


PIECE_W, PIECE_H, PIECE_PAD = 3840, 1920, 64      # the pieces a plane the size of the room is cut into for the scene, px
BAND = 256                                        # rows worked at a time, where the whole room at once would not fit


def blocks(W, step=4096, halo=0):
    """A wide picture taken a block of columns at a time: (xa, xb, ha, hb), the block's own columns xa..xb and the
    columns ha..hb it has to be worked with (`halo` px more on each side, where the picture has them). The long Spring
    room is 25,320 by 3,840 px: one float picture of it is 1.5 GB, and the build used to hold five or six at once."""
    for xa in range(0, W, step):
        xb = min(W, xa + step)
        yield xa, xb, max(0, xa - halo), min(W, xb + halo)


def near_dist(mask, cap):
    """For every pixel where mask is set, how far it is from the nearest pixel where it is not, px, true up to `cap`
    (anything further reads cap + 1). Worked a block of columns at a time: every use of it stops caring past a few
    blocks, and scipy's answer for a long room all at once is 0.8 GB and takes as much again to make."""
    from scipy import ndimage
    H, W = mask.shape
    out = np.empty((H, W), np.float32)
    for xa, xb, ha, hb in blocks(W, 4096, int(cap) + 2):
        sub = mask[:, ha:hb]
        if sub.all():
            out[:, xa:xb] = cap + 1
            continue
        out[:, xa:xb] = np.minimum(ndimage.distance_transform_edt(sub)[:, xa - ha:xb - ha], cap + 1)
    return out


def to_bytes(plane):
    """A premultiplied 0..1 picture as straight RGBA bytes, a band of rows at a time (unpremul, for a big picture)."""
    H, W = plane.shape[:2]
    out = np.empty((H, W, 4), np.uint8)
    for ya in range(0, H, BAND):
        a = plane[ya:ya + BAND]
        al = a[..., 3:]
        o = a.copy()
        o[..., :3] = np.where(al > 1e-4, a[..., :3] / np.maximum(al, 1e-4), 0)
        out[ya:ya + BAND] = (np.clip(o, 0, 1) * 255).astype(np.uint8)
    return out


def greenness(arr):
    """Which pixels of an RGBA picture are plant green (moss, leaf, fern, grass): green well over blue and not far under red."""
    r_, g_, b_ = (arr[..., k].astype(np.int16) for k in range(3))
    return (arr[..., 3] > 60) & (((g_ - b_ > 30) & (g_ - r_ > -25)) | ((g_ - r_ > 8) & (g_ - b_ > 8)))      # yellow-green, or a dark leaf's green


def clear_ghosts(pa):
    """Faint paint with no solid paint beside it, cleared from the play plane in place: the ghost of a ground or a tuft
    that a painting or the fit leaves in the open air. Justin, 2026-11-24: "artifact at this join here" (the game
    fills faint paint beside a wall solid, so a ghost there became a square block). A soft edge stays: it lies within
    5 px of paint that is over 78% there. Returns (px cleared, specks cleared)."""
    from scipy import ndimage
    n_px = n_sp = 0
    H = pa.shape[0]
    for ya in range(0, H, 2048):                       # a band of rows at a time, each read with 8 px of its neighbours
        y0, y1 = max(0, ya - 8), min(H, ya + 2048 + 8)
        al = pa[y0:y1, :, 3]
        near = ndimage.binary_dilation(al >= 200, iterations=5)
        ghost = ((al > 0) & (al < 200) & ~near)[ya - y0:ya - y0 + 2048]
        n_px += int(ghost.sum())
        pa[ya:ya + 2048][ghost] = 0
    lab, n = ndimage.label(pa[..., 3] > 0)
    if n:
        sizes = ndimage.sum(pa[..., 3] > 0, lab, np.arange(1, n + 1))
        small = np.concatenate(([False], sizes < 80))[lab]
        n_sp = int((sizes < 80).sum())
        pa[small] = 0
    return n_px, n_sp


def cut_pieces(arr, stem, folder, pad=0, more=None):
    """One of the build's planes (the size of the room) cut into pieces for the scene: a texture is 16,384 px at the
    most and the long Spring room is 25,320 long, so the scene draws every such plane from pieces, each PIECE_W by
    PIECE_H at the most. A piece with nothing painted in it is not saved (most of a back layer; the open sky over a
    climb). `pad`: each piece's picture holds this many px more on every side, where the room has them: the play
    plane's shader reads to either side of the pixel it draws (things growing out of the rock sway), and would read
    past the picture's edge at every join. `more`: other pictures cut the same way with the same names plus a word,
    {"sway": (array, "L")}. Returns [{file, pos: where the picture starts on the plane, size: the picture's size,
    rect: the part of the plane this piece draws (x, y, w, h), and a file for each of `more`}]."""
    H, W = arr.shape[:2]
    old = re.compile(r"^%s_p\d+_\d+(_[a-z]+)?\.png$" % re.escape(stem))
    for f in os.listdir(folder):
        if old.match(f):
            os.remove(os.path.join(folder, f))
    out = []
    for j, y0 in enumerate(range(0, H, PIECE_H)):
        for i, x0 in enumerate(range(0, W, PIECE_W)):
            x1, y1 = min(W, x0 + PIECE_W), min(H, y0 + PIECE_H)
            if not arr[y0:y1, x0:x1, 3].any():
                continue
            xa, ya, xb, yb = max(0, x0 - pad), max(0, y0 - pad), min(W, x1 + pad), min(H, y1 + pad)
            name = "%s_p%d_%d" % (stem, i, j)
            Image.fromarray(arr[ya:yb, xa:xb], "RGBA").save(os.path.join(folder, name + ".png"))
            pc = {"file": name + ".png", "pos": [xa, ya], "size": [xb - xa, yb - ya], "rect": [x0, y0, x1 - x0, y1 - y0]}
            for word, (other, mode) in (more or {}).items():
                Image.fromarray(other[ya:yb, xa:xb], mode).save(os.path.join(folder, "%s_%s.png" % (name, word)))
                pc[word] = "%s_%s.png" % (name, word)
            out.append(pc)
    return out


def settle_undersides(paint, grid):
    """Move the painted roof and its strokes together. Keep the standing surface below it fixed."""
    from scipy import ndimage
    from ceilings import underside
    for row in range(len(grid) - 1):
        exposed = "".join("#" if a == "#" and b != "#" else "." for a, b in zip(grid[row], grid[row + 1]))
        line = (row + 1) * CELL
        if line < 90 or line + 90 > paint.shape[0]:
            continue
        for segment in re.finditer(r"#{2,}", exposed):
            left, right = segment.start() * CELL, segment.end() * CELL
            band = paint[line - 90:line + 90, left:right]
            edge = underside(band[..., 3] > 128).astype(float)
            profile = ndimage.gaussian_filter1d(ndimage.median_filter(edge, size=17), 5)
            profile = np.clip(profile, -65, 65)
            target = np.clip(profile * 0.15, -6, 8)
            x = np.arange(right - left)
            taper = np.clip(np.minimum(x, len(x) - 1 - x) / 22, 0, 1)
            floor = np.full(len(x), 89)
            for col in range(segment.start(), segment.end()):
                if row + 2 < len(grid) and grid[row + 2][col] == "#":
                    floor[(col - segment.start()) * CELL:(col - segment.start() + 1) * CELL] = 32
            y = np.arange(-90, 90)[:, None]
            weight = np.minimum((y + 90) / (target + 90), (floor - y) / (floor - target)).clip(0, 1)
            source = np.rint(y + (profile - target) * taper * weight).astype(int).clip(-90, 89)
            band[:] = band[source + 90, x]


def compact_textures(folder, layers):
    """Desktop copies for the live game. Keep the full-resolution PNGs for the art checks and other renderers."""
    files = {}
    for layer in ("play", "back", "back_far"):
        for piece in layers.get(layer, {}).get("pieces", []):
            color = piece["file"]
            target = color[:-4] + ".dds"
            path = os.path.join(folder, target)
            with Image.open(os.path.join(folder, color)) as image:
                with open(path + ".writing", "wb") as texture:
                    image.convert("RGBA").save(texture, format="DDS", pixel_format="DXT5")
                    # DDSD_LINEARSIZE specifies the full top mip. Pillow writes a row pitch.
                    block_bytes = ((image.width + 3) // 4) * ((image.height + 3) // 4) * 16
                    texture.seek(20)
                    texture.write(block_bytes.to_bytes(4, "little"))
                os.replace(path + ".writing", path)
            files[color] = target
            if "sway" in piece:
                mask = piece["sway"]
                target = mask[:-4] + "_small.png"
                path = os.path.join(folder, target)
                with Image.open(os.path.join(folder, mask)) as image:
                    size = tuple((n + 1) // 2 for n in image.size)
                    image.resize(size, Image.Resampling.BOX).save(path + ".writing", format="PNG")
                os.replace(path + ".writing", path)
                files[mask] = target
    return files


def peak_memory():
    """The most memory this run has held at once, GB (Windows; 0 where it cannot be asked)."""
    try:
        import ctypes
        from ctypes import wintypes

        class Counters(ctypes.Structure):
            _fields_ = [("cb", wintypes.DWORD), ("PageFaultCount", wintypes.DWORD)] + [
                (n, ctypes.c_size_t) for n in ("PeakWorkingSetSize", "WorkingSetSize", "QuotaPeakPagedPoolUsage",
                                               "QuotaPagedPoolUsage", "QuotaPeakNonPagedPoolUsage", "QuotaNonPagedPoolUsage",
                                               "PagefileUsage", "PeakPagefileUsage")]
        c = Counters()
        c.cb = ctypes.sizeof(c)
        k32 = ctypes.WinDLL("kernel32")
        k32.GetCurrentProcess.restype = wintypes.HANDLE
        k32.K32GetProcessMemoryInfo.argtypes = [wintypes.HANDLE, ctypes.POINTER(Counters), wintypes.DWORD]
        if not k32.K32GetProcessMemoryInfo(k32.GetCurrentProcess(), ctypes.byref(c), c.cb):
            return 0.0
        return c.PeakPagefileUsage / 2.0 ** 30
    except Exception:
        return 0.0


def ceil_fit(t, im, g, ceilings=True):
    """One play picture with its floors moved onto their lines before the pictures are joined, and (`ceilings`) its
    ceilings too (solid with open air under it): the picture and its piece of the map turned upside down and given
    to fit_plane, which moves tops. Ledges are no ceilings and are left out of the map it is given; what it moves
    round one is put back. Floors are fitted so in every room since 2026-11-24 (Justin: "it looks like this rough
    cut every where"): two pictures that painted one top at two heights met in a cut wherever the join changed
    from one to the other."""
    import contextlib, io as _io
    arr = np.asarray(im.convert("RGBA")).copy()
    rows = [row[t["c0"]:t["c0"] + CHUNK].ljust(CHUNK, "#") for row in g[t["r0"]:t["r0"] + ROWS]]
    rows += ["#" * CHUNK] * (ROWS - len(rows))
    up = [r.replace("-", ".").replace("<", ".").replace(">", ".") for r in reversed(rows)]
    with contextlib.redirect_stdout(_io.StringIO()):
        if ceilings:      # as the under-root room's joins were fixed (2026-11-24): the ceilings, then the floors with the ledges out
            out = np.ascontiguousarray(fit_plane(np.ascontiguousarray(arr[::-1]), up)[::-1])
            out = fit_plane(out, [r.replace("-", ".") for r in rows])      # and its floors, so two pictures bring one floor to a join at one height
        else:             # the floors alone, ledges kept in so a bough is not read for the ground under it
            out = fit_plane(arr.copy(), rows, clear_tight=False)
    for y_l, row_l in enumerate(rows if ceilings else []):
        for x_l, ch_l in enumerate(row_l):
            if ch_l == "-":
                ya, yb, xa, xb = max(0, y_l * CELL - 130), min(SH, y_l * CELL + 110), max(0, x_l * CELL - 30), min(SW, (x_l + 1) * CELL + 30)
                out[ya:yb, xa:xb] = arr[ya:yb, xa:xb]
    return Image.fromarray(out, "RGBA")


def settle_shelves(pa, g, tol=10, aim=-3):
    """One-way ledges that are joined to a wall (a shelf of a cliff), moved onto their bars in place. fit_plane carries
    a ledge only when it is a patch of its own. Here the paint round a shelf whose top lies more than `tol` px off its
    line is warped up or down: the whole way within 70 px of the line, easing to nothing 150 px from it, and easing
    to nothing over 90 px past each end that meets solid ground. Returns what it moved, as text."""
    from scipy import ndimage
    H, W = pa.shape[:2]
    moved = []
    for s2 in room.surfaces(g):
        if s2["kind"] != "ledge":
            continue
        xa, xb, line = s2["x"][0], s2["x"][1], s2["y"]
        row = line // CELL
        left_wall = xa // CELL - 1 >= 0 and g[row][xa // CELL - 1] == "#"
        right_wall = xb // CELL < len(g[0]) and g[row][xb // CELL] == "#"
        if not (left_wall or right_wall) or xb - xa < 120:
            continue
        y_lo, y_hi = max(0, line - 150), min(H, line + 150)
        off, _missing = lip(pa[..., 3] > 128, s2)          # the build's own reading of a painted top: px under its line
        if off is None or off == "skip":
            continue
        if abs(off - aim) <= tol:
            continue
        dy = aim - off                                                  # how far the paint must move down
        x_lo, x_hi = max(0, xa - (90 if left_wall else 260)), min(W, xb + (90 if right_wall else 260))     # its free end, however far the paint overhangs, moves whole
        yy, xx = np.mgrid[y_lo:y_hi, x_lo:x_hi].astype(np.float32)
        wy = np.clip((150.0 - np.abs(yy - line)) / 80.0, 0, 1)
        wx = np.ones_like(xx)
        if left_wall:
            wx = np.minimum(wx, np.clip((xx - (xa - 90)) / 90.0, 0, 1))
        if right_wall:
            wx = np.minimum(wx, np.clip(((xb + 90) - xx) / 90.0, 0, 1))
        src_y = yy - dy * wy * wx
        win = pa[y_lo:y_hi, x_lo:x_hi].astype(np.float32)
        win[..., :3] *= win[..., 3:4] / 255.0
        o = np.stack([ndimage.map_coordinates(win[..., c], [src_y - y_lo, xx - x_lo], order=1, mode="nearest") for c in range(4)], axis=2)
        al = np.maximum(o[..., 3:4], 1e-3)
        o[..., :3] = np.clip(o[..., :3] * 255.0 / al, 0, 255)
        pa[y_lo:y_hi, x_lo:x_hi] = np.clip(o, 0, 255).astype(np.uint8)
        moved.append("x %d-%d y %d by %+.0f px" % (xa, xb, line, dy))
    return moved


def seam_down(cost):
    """The path down a strip that crosses the least cost, one column a row and moving at most one column from row to
    row: the column it takes in each row."""
    h, w = cost.shape
    acc = cost[0].copy()
    back = np.zeros((h, w), np.int8)
    big = np.float32(1e9)
    for y in range(1, h):
        left = np.concatenate(([big], acc[:-1]))
        right = np.concatenate((acc[1:], [big]))
        stack = np.stack([left, acc, right])
        k = np.argmin(stack, axis=0)
        back[y] = k - 1
        acc = stack[k, np.arange(w)] + cost[y]
    out = np.empty(h, np.int64)
    out[-1] = int(np.argmin(acc))
    for y in range(h - 1, 0, -1):
        out[y - 1] = out[y] + back[y, out[y]]
    return out


def settle_faces(pa, g, tol=16, aim=4):
    """Shaft faces whose paint stands off their lines, moved onto them in place (the swan mere's left stone,
    2026-11-25). A face is a run of three or more solid blocks with air beside them; a shaft face is five blocks
    tall or more with another facing it within six blocks: the build fails those when their paint is more than
    `tol` px off. Such a face is squeezed or stretched sideways to `aim` px out: the whole way at the face and
    outside it, easing to nothing 240 px inside the rock; over its height, easing out over 120 px above its top
    (its lip comes with it) and 30 px below its foot. Returns what it moved, as text."""
    from scipy import ndimage
    H, W = pa.shape[:2]
    hh, ww = len(g), len(g[0])
    walls = []
    for x in range(ww):
        for side in (-1, 1):
            nx = x + side
            if nx < 0 or nx >= ww:
                continue
            y = 0
            while y < hh:
                if not (g[y][x] == "#" and g[y][nx] not in "#<>"):
                    y += 1
                    continue
                y0 = y
                while y < hh and g[y][x] == "#" and g[y][nx] not in "#<>":
                    y += 1
                if y - y0 >= 3:
                    walls.append({"x": (x if side < 0 else x + 1) * CELL, "y": [y0 * CELL, y * CELL], "open": side})
    moved = []
    for wl in walls:
        if not (wl["y"][1] - wl["y"][0] >= 5 * CELL and any(
                o is not wl and o["open"] == -wl["open"] and 0 < (o["x"] - wl["x"]) * wl["open"] <= 6 * CELL
                and min(o["y"][1], wl["y"][1]) - max(o["y"][0], wl["y"][0]) >= 3 * CELL for o in walls)):
            continue
        opaque = pa[..., 3] > 128
        offs = []
        for yy in range(wl["y"][0] + 20, wl["y"][1] - 20, 6):
            xx = wl["x"] - wl["open"] * 40
            if xx < 0 or xx >= W or not opaque[yy, xx]:
                continue
            while 0 < xx < W - 1 and opaque[yy, xx + wl["open"]]:
                xx += wl["open"]
            offs.append((xx - wl["x"]) * wl["open"])
        if len(offs) < 3:
            continue
        off = float(np.median(offs))
        if abs(off) <= tol:
            continue
        shift = aim - off                               # along the open side: negative draws the paint back in
        o = wl["open"]
        x_lo, x_hi = max(0, wl["x"] - 260), min(W, wl["x"] + 260)
        y_lo, y_hi = max(0, wl["y"][0] - 120), min(H, wl["y"][1] + 30)
        yy, xx = np.mgrid[y_lo:y_hi, x_lo:x_hi].astype(np.float32)
        u = (xx - wl["x"]) * o                          # px out into the air (negative: inside the rock)
        wx = np.clip((u + 240.0) / 220.0, 0, 1) * np.clip((250.0 - u) / 60.0, 0, 1)
        wy = np.minimum(np.clip((yy - y_lo) / 120.0, 0, 1), np.clip((y_hi - yy) / 30.0, 0, 1))
        src_x = xx - o * shift * wx * wy
        win = pa[y_lo:y_hi, x_lo:x_hi].astype(np.float32)
        win[..., :3] *= win[..., 3:4] / 255.0
        out = np.stack([ndimage.map_coordinates(win[..., c], [yy - y_lo, src_x - x_lo], order=1, mode="nearest") for c in range(4)], axis=2)
        al = np.maximum(out[..., 3:4], 1e-3)
        out[..., :3] = np.clip(out[..., :3] * 255.0 / al, 0, 255)
        pa[y_lo:y_hi, x_lo:x_hi] = np.clip(out, 0, 255).astype(np.uint8)
        moved.append("x %d y %d-%d by %+.0f px" % (wl["x"], wl["y"][0], wl["y"][1], shift * o))
    return moved


def rowtone(a, t, tl, acc, wsum, x0, y0, hgt, tw):
    """A picture laid over the row of pictures already laid below it is tinted to match them in the rows they share,
    column by column (a 3-block window), fading to nothing over 6 blocks above them. Two paintings of the same rock
    met there in a straight change of tone 1 or 2 blocks deep, though both were painted well (2026-11-26, the finishing
    thread, spring_03 to 05; Justin: "yes", to fixing it in the build). Works on a (premultiplied) in place."""
    below = [u for u in tl if u is not t and u["c0"] == t["c0"] and y0 < u["r0"] * CELL < y0 + hgt]
    if not below:
        return
    top = min(u["r0"] for u in below) * CELL - y0            # the shared rows: from here to the bottom of this picture
    old_w = wsum[y0 + top:y0 + hgt, x0:x0 + tw, 0]
    old = acc[y0 + top:y0 + hgt, x0:x0 + tw]
    new = a[top:hgt]
    both = (old_w > 0) & (old[..., 3] > 0.9 * old_w) & (new[..., 3] > 0.9)
    old_c = old[..., :3] / np.maximum(old[..., 3:4], 1e-6)
    new_c = new[..., :3] / np.maximum(new[..., 3:4], 1e-6)
    ratio = np.ones((tw, 3), np.float32)
    win = 3 * CELL
    for cx in range(0, tw, CELL // 2):
        sl = slice(max(0, cx - win // 2), min(tw, cx + win // 2))
        m = both[:, sl]
        if m.sum() > 0.25 * m.size:
            r = old_c[:, sl][m].mean(axis=0) / np.maximum(new_c[:, sl][m].mean(axis=0), 1e-4)
            ratio[cx:cx + CELL // 2] = np.clip(r, 0.8, 1.25)
    k = np.ones(2 * CELL) / (2 * CELL)                         # no step from one window to the next
    ratio = np.stack([np.convolve(np.pad(ratio[:, c], CELL, mode="edge"), k, mode="same")[CELL:CELL + tw] for c in range(3)], axis=1)
    fall = np.clip(1.0 - (top - np.arange(hgt)) / (6.0 * CELL), 0.0, 1.0).astype(np.float32)   # 1 in the shared rows
    a[:hgt, :, :3] *= 1.0 + (ratio[None, :, :] - 1.0) * fall[:, None, None]


def bank_growth_at_seam(old_alpha, upper_alpha, bank):
    """Keep the lower picture's complete plants where the upper picture ends at their feet.

    The final row is immediately above a mapped bank. An isolated mark in open air, or a
    plant already cropped by the lower picture's top edge, is not a recoverable silhouette.
    """
    from scipy import ndimage
    candidates = (old_alpha > 0.04) & (upper_alpha < 0.1) & bank[None, :]
    components, count = ndimage.label(candidates, structure=np.ones((3, 3), bool))
    keep = np.zeros(count + 1, bool)
    keep[components[-1]] = True
    keep[components[0]] = False
    keep[0] = False
    return keep[components]


def join_plane(tl, load, W, H, near_solid=None, pre=None, keep_bank_growth=False):
    """Every picture of the play plane laid in its place, and cross-faded with its neighbours where two share ground
    (2 blocks side to side, 2 or more top to bottom). Each picture is a separate painting, so first its colour is
    pulled toward the average of them all. Returns (premultiplied RGBA 0..1, how much of each pixel the pictures hold:
    1 inside a picture, falling to nothing over the last 2 blocks before an edge no other picture shares; an edge that
    is the room's own edge does not count, or the rock fill would take the place of painted rock all round the room,
    as it did along the bottom of every room for one build).
    Each picture is read twice (once for its average colour, once to lay it), so that no more than one is held."""
    tw, th = CHUNK * CELL, ROWS * CELL

    def part(t):
        im_t = cover(load(t["name"]), (tw, th))
        a = premul(pre(t, im_t) if pre else im_t)
        a[a[..., 3] < 0.04] = 0
        return a
    means = []
    for t in tl:
        a = part(t)
        means.append(a[..., :3].sum(axis=(0, 1)) / max(1e-6, float(a[..., 3].sum())))
    target = np.mean(means, axis=0)
    acc = np.zeros((H, W, 4), np.float32)
    wsum = np.zeros((H, W, 1), np.float32)
    held = np.zeros((H, W), np.float32)
    n_split = 0
    edge = (CHUNK - STEP) * CELL
    dx = np.minimum(np.arange(tw), tw - 1 - np.arange(tw)).astype(np.float32)
    dy = np.minimum(np.arange(th), th - 1 - np.arange(th)).astype(np.float32)
    wgt = np.clip(dx / edge, 0.02, 1.0)[None, :, None] * np.clip(dy / edge, 0.02, 1.0)[:, None, None]
    for m, t in zip(means, tl):
        a = part(t)
        gain = np.clip(target / np.maximum(m, 1e-4), 0.88, 1.12)
        a[..., :3] *= gain
        print("  %s colour gain %.2f %.2f %.2f" % (t["name"], *gain))
        x0, y0 = t["c0"] * CELL, t["r0"] * CELL
        hgt = min(th, H - y0)
        w_t = wgt
        if t.get("rows"):                           # a picture of the top row: only the part no other picture covers
            hgt = min(hgt, t["rows"] * CELL)
            dy_t = np.minimum(np.arange(hgt), hgt - 1 - np.arange(hgt)).astype(np.float32)
            w_t = np.clip(dx / edge, 0.02, 1.0)[None, :, None] * np.clip(dy_t / edge, 0.02, 1.0)[:, None, None]
        rowtone(a, t, tl, acc, wsum, x0, y0, hgt, tw)
        # Where this picture and what is already laid disagree (one clear, one opaque), nothing is faded: the pixel
        # is whichever picture's it lies deeper inside, so each keeps its own painted edge up to the middle of the
        # strip they share (Justin, 2026-11-24: "semi transparent pieces", then "some of these joins are really bad")
        r_acc, r_w = acc[y0:y0 + hgt, x0:x0 + tw], wsum[y0:y0 + hgt, x0:x0 + tw]
        w_n = np.broadcast_to(w_t[:hgt], (hgt, tw, 1))[..., 0]
        w_p = r_w[..., 0]
        a_p = np.where(w_p > 0, r_acc[..., 3] / np.maximum(w_p, 1e-6), 0.5)
        a_n = a[:hgt, :, 3]
        dis = (w_p > 0) & (((a_p < 0.1) & (a_n > 0.9)) | ((a_p > 0.9) & (a_n < 0.1)))
        new_wins = dis & (w_n > w_p)
        if near_solid is not None:        # by the map where it is plain: inside the collision the opaque picture, well out in the air the clear one
            sol_r, near_r = near_solid[0][y0:y0 + hgt, x0:x0 + tw], near_solid[1][y0:y0 + hgt, x0:x0 + tw]
            new_wins = np.where(sol_r, dis & (a_n > 0.9), np.where(near_r, new_wins, dis & (a_n < 0.1)))
            if x0 > 0:
                # in the strip shared with the picture on the left, outside the collision, the pixel is the left
                # picture's up to a seam and this one's after it. The seam winds down the strip through where the two
                # agree, so it goes round a tuft or a lip rather than through it: at one line for every row (the middle
                # of the strip, or its edge) it cut a top painted at two heights in a straight vertical line (Justin,
                # 2026-11-24: "it looks like this rough cut every where")
                ew = min(edge, tw)
                cost = np.where(w_p[:, :ew] > 0, np.abs(a_p[:, :ew] - a_n[:, :ew]), 0.0).astype(np.float32) + 0.002
                cut_at = seam_down(cost)
                right = np.arange(ew)[None, :] >= cut_at[:, None]
                strip_new = dis[:, :ew] & right
                over = near_solid[2][y0:y0 + hgt, x0:x0 + ew] if len(near_solid) > 2 else np.ones_like(strip_new)
                new_wins[:, :ew] = np.where(sol_r[:, :ew] | ~over, new_wins[:, :ew], strip_new)   # only in the air over a top: under a ceiling the clear picture still wins (the under-root room's joins)
        old_wins = dis & ~new_wins
        if keep_bank_growth and near_solid is not None and y0 + hgt < H:
            # Tiles are laid bottom first. If this upper tile stops on the very row of a
            # standing top, only its lower neighbour had the bank in its painting prompt.
            y_end = y0 + hgt
            bank = near_solid[0][y_end, x0:x0 + tw] & ~near_solid[0][y_end - 1, x0:x0 + tw]
            below = [q["r0"] * CELL for q in tl if q["c0"] == t["c0"] and y0 < q["r0"] * CELL < y_end]
            if bank.any() and below:
                start = min(below) - y0
                restored = bank_growth_at_seam(a_p[start:], a_n[start:], bank) & (w_p[start:] > 0)
                new_wins[start:] &= ~restored
                old_wins[start:] |= restored
        add = a[:hgt] * w_t[:hgt]
        add[new_wins] = a[:hgt][new_wins] * (w_n + w_p)[new_wins][:, None]
        add[old_wins] = r_acc[old_wins] * (w_n / np.maximum(w_p, 1e-6))[old_wins][:, None]
        r_acc[new_wins] = 0
        r_acc += add
        r_w += w_t[:hgt]
        n_split += int(dis.sum())
        hx = np.ones(tw, np.float32)
        if x0 > 0:
            hx = np.minimum(hx, np.clip(np.arange(tw) / edge, 0, 1))
        if x0 + tw < W:
            hx = np.minimum(hx, np.clip((tw - 1 - np.arange(tw)) / edge, 0, 1))
        hy = np.ones(hgt, np.float32)
        if y0 > 0:
            hy = np.minimum(hy, np.clip(np.arange(hgt) / edge, 0, 1))
        if y0 + hgt < H:
            hy = np.minimum(hy, np.clip((hgt - 1 - np.arange(hgt)) / edge, 0, 1))
        held[y0:y0 + hgt, x0:x0 + tw] += hy[:, None] * hx[None, :]
    for ya in range(0, H, BAND):
        acc[ya:ya + BAND] /= np.maximum(wsum[ya:ya + BAND], 1e-6)
    del wsum
    np.clip(held, 0, 1, out=held)
    # Justin, 2026-11-24: "i see some issues with it with semi transparent pieces". Where one picture is clear and
    # another opaque, nothing is faded: in or near the collision the opaque one is taken whole, elsewhere it is air
    print("  seams: %d px where two pictures disagreed taken whole from one" % n_split)
    return acc, held


def fill_rock(pa, held, g, rock_file, tone):
    """Solid rock that no picture paints: deep inside a cliff, where a picture's rock ran thin, and whatever solid
    ground lies outside every picture. The biome's rock painting is made to repeat without a seam (its edges melted
    into each other), laid over the room like bricks (each row half a picture along from the last), and set UNDER the
    pictures. Deep in the rock a picture gives way to it over its last 2 blocks, so no picture ends in a straight
    line. Near a face or a top it is left out, so the painted edge stays the edge; where no picture reaches at all
    it fills the block whole. (Turned over at each repeat, as the first try was, the slanting strokes met in a V.)
    `pa` is the joined plane as straight RGBA bytes, AFTER its tops have been moved onto their lines, and is filled
    in place: laid before the fit, the fill showed as a pale band above any ground a picture had painted low."""
    from scipy import ndimage
    H, W = pa.shape[:2]
    solid = np.zeros((H, W), bool)
    for y, row in enumerate(g):
        for x, ch in enumerate(row):
            if ch == "#":
                solid[y * CELL:(y + 1) * CELL, x * CELL:(x + 1) * CELL] = True
    if not os.path.exists(rock_file):
        return float((solid & (pa[..., 3] < 128)).mean())
    rock = np.asarray(cover(Image.open(rock_file).convert("RGB"), (SW, SH))).astype(np.float32) / 255
    m = rock.reshape(-1, 3).mean(axis=0)
    rock = np.clip(rock * np.clip(tone / np.maximum(m, 1e-4), 0.8, 1.25), 0, 1)
    mx, my = SW // 8, SH // 8                         # melt the right edge into the left, the bottom into the top
    wx = np.linspace(0, 1, mx, dtype=np.float32)[None, :, None]
    rock = np.concatenate([rock[:, -mx:] * (1 - wx) + rock[:, :mx] * wx, rock[:, mx:-mx]], axis=1)
    wy = np.linspace(0, 1, my, dtype=np.float32)[:, None, None]
    rock = np.concatenate([rock[-my:] * (1 - wy) + rock[:my] * wy, rock[my:-my]], axis=0)
    th, tw = rock.shape[:2]

    # The fill takes the tone of the paint above it (2026-11-26, the finishing thread; Justin: "yes", to fixing the
    # straight change of tone where a row of pictures ends and the fill begins under it: spring_03 to 05). Each block of
    # fill under a picture's paint is tinted by that paint's colour over the fill's, the whole way in its first block
    # and less each block down, to nothing 6 blocks down; worked on a grid of blocks and smoothed, so it has no edges.
    rows_c, cols_c = H // CELL, W // CELL
    rmean = rock.reshape(-1, 3).mean(axis=0)
    paint_c = np.zeros((rows_c, cols_c, 3), np.float32)
    has_c = np.zeros((rows_c, cols_c), bool)
    fill_c = np.zeros((rows_c, cols_c), bool)
    for r in range(rows_c):
        sub = pa[r * CELL:(r + 1) * CELL, :cols_c * CELL].astype(np.float32).reshape(CELL, cols_c, CELL, 4)
        hs = held[r * CELL:(r + 1) * CELL, :cols_c * CELL].reshape(CELL, cols_c, CELL)
        ok = (hs > 0.95) & (sub[..., 3] > 230)
        n = ok.sum(axis=(0, 2))
        has_c[r] = (n > 0.6 * CELL * CELL) & (np.array([ch == "#" and r > 0 and g[r - 1][c] == "#" for c, ch in enumerate(g[r][:cols_c])])
                                              if r < len(g) else False)      # not the block under a top: that is its moss
        paint_c[r] = (sub[..., :3] * ok[..., None]).sum(axis=(0, 2)) / np.maximum(n, 1)[:, None] / 255.0
        fill_c[r] = (hs.mean(axis=(0, 2)) < 0.5) & (np.array([ch == "#" for ch in g[r][:cols_c]]) if r < len(g) else False)
    gain_c = np.ones((rows_c, cols_c, 3), np.float32)
    for c in range(cols_c):
        last, at = None, -99
        for r in range(rows_c):
            if has_c[r, c]:
                last, at = paint_c[r, c], r
            elif fill_c[r, c] and last is not None and r - at <= 6:
                fall = 1.0 - (r - at - 1) / 6.0
                gain_c[r, c] = 1.0 + (np.clip(last / np.maximum(rmean, 1e-4), 0.75, 1.33) - 1.0) * fall
            elif r >= len(g) or c >= len(g[r]) or g[r][c] != "#":   # air between: the paint above is another ground's
                last = None
    gain_c = np.stack([ndimage.gaussian_filter(gain_c[..., k], 1.0) for k in range(3)], axis=-1)

    def under_rows(ya, yb):
        """Rows ya..yb of the rock laid over the room like bricks: row n of pictures half a picture along from row n - 1."""
        o = np.empty((yb - ya, W, 3), np.float32)
        y = ya
        while y < yb:
            n, r = divmod(y, th)
            take = min(yb - y, th - r)
            o[y - ya:y - ya + take] = np.tile(np.roll(rock[r:r + take], (n % 2) * (tw // 2), axis=1), (1, W // tw + 2, 1))[:, :W]
            if n > 0 and r < my:      # a new row of bricks comes in over its first rows from the row above, carried on
                # (its strokes met the row above's, shifted half a picture, in a ruler-straight line every 945 px)
                e = min(take, my - r)
                prev = np.tile(np.roll(rock[r:r + e], ((n - 1) % 2) * (tw // 2), axis=1), (1, W // tw + 2, 1))[:, :W]
                w = ((np.arange(r, r + e, dtype=np.float32) + 0.5) / my)[:, None, None]
                o[y - ya:y - ya + e] = prev * (1 - w) + o[y - ya:y - ya + e] * w
            y += take
        ys = (np.arange(ya, yb) + 0.5) / CELL - 0.5            # the block grid's tint, read smoothly at each pixel
        xs = (np.arange(W) + 0.5) / CELL - 0.5
        yy, xx = np.meshgrid(np.clip(ys, 0, rows_c - 1), np.clip(xs, 0, cols_c - 1), indexing="ij")
        for k in range(3):
            o[..., k] *= ndimage.map_coordinates(gain_c[..., k], [yy, xx], order=1)
        return o
    deep = near_dist(solid, 54)
    # under clear paint the fill comes in whole, 4 px past its edge (a 30 px ramp showed as a half-clear band). Its edge
    # lies 8 to 20 px inside a side face, wandering along it (to 36 px, two rooms failed their face checks; on a ceiling, its underside left its line): at one depth everywhere it drew the block's outline as a
    # ruler-straight face with square notches (Justin, 2026-11-24: "it looks like this rough cut every where")
    rng = np.random.default_rng(7)
    wander = ndimage.zoom(rng.random((H // 40 + 2, W // 40 + 2)).astype(np.float32), 40, order=1)[:H, :W]
    side = np.zeros((H, W), np.float32)                # on side faces only: a ceiling's underside or a top must stay on its line
    for y, row in enumerate(g):
        for x, ch in enumerate(row):
            if ch == "#" and y + 1 < len(g) and g[y + 1][x] == "#" and (
                    (x > 0 and row[x - 1] not in "#<>-") or (x + 1 < len(row) and row[x + 1] not in "#<>-")):
                side[y * CELL:(y + 1) * CELL, x * CELL:(x + 1) * CELL] = 1.0
    wander *= side
    under_edge = np.clip((deep - 8 - 12 * wander) / 4.0, 0, 1)
    np.subtract(deep, 24, out=deep)
    np.divide(deep, 30, out=deep)
    np.clip(deep, 0, 1, out=deep)
    n_fill = 0
    for ya in range(0, H, BAND):                     # a band of rows at a time (see blocks)
        yb = min(H, ya + BAND)
        under, d, h = under_rows(ya, yb), deep[ya:yb], held[ya:yb]
        p = pa[ya:yb].astype(np.float32) / 255.0
        p[..., :3] *= p[..., 3:4]
        k = (d * (1 - h))[..., None]                 # deep in the rock, a picture gives way toward its own outer edge
        p[..., :3] = p[..., :3] * (1 - k) + under * k
        p[..., 3:4] = p[..., 3:4] * (1 - k) + k
        al = np.where(h > 0.001, under_edge[ya:yb], solid[ya:yb].astype(np.float32))[..., None]
        inv = 1 - p[..., 3:4]
        p[..., :3] += under * al * inv
        p[..., 3:4] += al * inv
        a_p = p[..., 3:4]
        p[..., :3] = np.where(a_p > 1e-4, p[..., :3] / np.maximum(a_p, 1e-4), 0)
        pa[ya:yb] = (np.clip(p, 0, 1) * 255).astype(np.uint8)
        n_fill += int((k[..., 0] > 0.5).sum()) + int(((al[..., 0] > 0.5) & (h <= 0)).sum())
    return n_fill / float(H * W)


def grow_rock(pa, held, g, reach=130):
    """Clear paint inside the collision within `reach` px of painted rock, filled with that rock turned over across its
    painted edge (each clear pixel takes the one as far inside the paint as it is outside it), in place, to 6 px from
    the collision's edge, wandering to 22. The painters stop an underside or a pillar's foot up to 70 px short, and the
    room's rock laid in there stood as a dark flat slab (2026-11-28, Codex's inspection; Justin: "odd blocks")."""
    from scipy import ndimage
    H, W = pa.shape[:2]
    solid = np.zeros((H, W), bool)
    for y, row in enumerate(g):
        for x, ch in enumerate(row):
            if ch == "#":
                solid[y * CELL:(y + 1) * CELL, x * CELL:(x + 1) * CELL] = True
    gap = solid & (pa[..., 3] < 200) & (held > 0.5)
    lab, n = ndimage.label(ndimage.binary_dilation(gap, iterations=4))
    rng = np.random.default_rng(11)
    grown = 0
    for k, sl in enumerate(ndimage.find_objects(lab), 1):
        if ((lab[sl] == k) & gap[sl]).sum() < 400:
            continue
        y0, y1 = max(0, sl[0].start - reach - 10), min(H, sl[0].stop + reach + 10)
        x0, x1 = max(0, sl[1].start - reach - 10), min(W, sl[1].stop + reach + 10)
        win, sol = pa[y0:y1, x0:x1], solid[y0:y1, x0:x1]
        paint = ndimage.binary_erosion(win[..., 3] > 235, iterations=3)
        if not paint.any():
            continue
        d, (iy, ix) = ndimage.distance_transform_edt(~paint, return_indices=True)
        h, w = d.shape
        inside = ndimage.distance_transform_edt(np.pad(sol, 1, mode="edge"))[1:-1, 1:-1]
        wander = ndimage.zoom(rng.random((h // 36 + 2, w // 36 + 2)), 36, order=1)[:h, :w]
        yy, xx = np.mgrid[0:h, 0:w]
        sy, sx = np.clip(2 * iy - yy, 0, h - 1), np.clip(2 * ix - xx, 0, w - 1)
        bad = ~paint[sy, sx]
        sy, sx = np.where(bad, iy, sy), np.where(bad, ix, sx)
        mine = lab[y0:y1, x0:x1] == k
        al = np.clip((inside - 6 - 16 * wander) / 4.0, 0, 1) * np.clip((reach - d) / 30.0, 0, 1) * (mine & sol)
        own = win[..., 3:4].astype(np.float32) / 255.0
        put = win[sy, sx, :3].astype(np.float32)
        a2 = al[..., None].astype(np.float32) * (1 - own)
        tot = own + a2
        rgb = (win[..., :3] * own + put * a2) / np.maximum(tot, 1e-4)
        on = a2[..., 0] > 0
        win[..., :3][on] = np.clip(rgb, 0, 255).astype(np.uint8)[on]
        win[..., 3][on] = np.clip(tot[..., 0] * 255, 0, 255).astype(np.uint8)[on]
        grown += int(on.sum())
    print("  rock grown into %d px of gaps" % grown)


EASE_TOPS = False       # build() sets it from the biome's "ease_tops" (Summer's elite room, 2026-11-29): see fit_plane


def fit_plane(pa, g, floats=5, sunk=14, reach=110, aim=-3, lip_aim=4, clear_tight=True):
    """Moves every solid top onto its collision line, and every top's end onto the end of its ground, on the joined
    plane. The painter sets a ground up to 40 px high (she would run shin-deep in moss) and lets a lip overhang its
    pit by up to 53 px (she would fall through painted ground): Spring's first room, 2026-11-14.
    A top: only the paint between a ceiling (halfway to whatever stands above, or 240 px up) and the foot of its own
    rock moves; above the ceiling and below the foot nothing does, so a room of many storeys is fitted storey by
    storey. The painted top is read window by window along the surface (top_profile) and every column moves by its
    own share: a long top that runs through several pictures is painted at a different height in each.
    A lip: the picture is squeezed or stretched sideways over the surface's last 240 px."""
    from scipy import ndimage
    H, W = pa.shape[:2]
    a = pa.astype(np.float32)
    hh, ww = len(g), len(g[0])
    surf = room.surfaces(g)
    solids = [q for q in surf if q["kind"] == "solid"]

    def body_foot(col, row):
        r = row
        while r < hh and g[r][col] == "#":
            r += 1
        return H if r >= hh else r * CELL

    def warp(x_lo, x_hi, y_lo, y_hi, src_r, src_c):
        win = a[y_lo:y_hi, x_lo:x_hi]
        pm = win.copy()
        pm[..., :3] *= pm[..., 3:4] / 255.0
        o = np.stack([ndimage.map_coordinates(pm[..., c], [src_r - y_lo, src_c - x_lo], order=1, mode="nearest") for c in range(4)], axis=2)
        al = np.maximum(o[..., 3:4], 1e-3)
        o[..., :3] = np.clip(o[..., :3] * 255.0 / al, 0, 255)
        a[y_lo:y_hi, x_lo:x_hi] = o

    moved = []
    for again in range(2):                     # twice: the second pass takes up what the first leaves at a join
        op = a[..., 3] > 128
        for s2 in solids:
            over = [o for o in surf if o is not s2 and o["y"] < s2["y"] and o["x"][1] > s2["x"][0] and o["x"][0] < s2["x"][1]]
            row = s2["y"] // CELL
            xa, xb = s2["x"]
            own_ceil = np.full(xb - xa, s2["y"] - 240.0, np.float32)
            for o in over:
                a_o, b_o = max(xa, o["x"][0] - CELL) - xa, min(xb, o["x"][1] + CELL) - xa
                own_ceil[a_o:b_o] = np.maximum(own_ceil[a_o:b_o], (o["y"] + CELL + s2["y"]) / 2.0)
            prof = top_profile(op, s2, own_ceil, reach)
            if prof is None or (prof.max() <= floats and prof.min() >= -sunk):
                continue
            off = float(prof[np.argmax(np.abs(prof))])
            ext_l = ext_r = 0                      # the lip that overhangs its end moves with it: the open air beside the top
            while ext_l < 120 and xa - ext_l - 1 >= 0 and g[row][(xa - ext_l - 1) // CELL] not in "#-<>":
                ext_l += 1
            while ext_r < 120 and xb + ext_r < W and g[row][(xb + ext_r) // CELL] not in "#-<>":
                ext_r += 1
            # where rock stands beside the top (the wall at the far side of a sunken floor), the move dies away into
            # it over 96 px. Stopped dead at the wall's foot, it left the floor's moss cut off square against the wall
            # (the first tall room, 2026-11-14)
            # (2026-11-29, EASE_TOPS) in the rock beside the top the move also went only 30 px down, by the rule for open
            # air just below, and beside a slope there was no easing at all: the rock under the top moved, the rock beside it
            # did not, and they met in a vertical cut (Summer's elite room: 19 px beside a bank, 8 px at a slope's foot).
            # Beside a slope nothing of the slope moves: the top's own move gets shallower toward it (by_slope, below).
            def by_slope(x):
                c = x // CELL
                return EASE_TOPS and 0 <= c < ww and (g[row][c] in "<>" or (row > 0 and g[row - 1][c] in "<>"))
            slope_l, slope_r = by_slope(xa - 1), by_slope(xb)
            tap_l = tap_r = 0
            if ext_l == 0 and not slope_l:
                while tap_l < 96 and xa - tap_l - 1 >= 0 and g[row][(xa - tap_l - 1) // CELL] == "#":
                    tap_l += 1
            if ext_r == 0 and not slope_r:
                while tap_r < 96 and xb + tap_r < W and g[row][(xb + tap_r) // CELL] == "#":
                    tap_r += 1
            x_lo, x_hi = xa - ext_l - tap_l, xb + ext_r + tap_r
            cols = np.arange(x_lo, x_hi)
            full = np.clip(np.minimum((cols - (xa - ext_l - tap_l)) / max(1.0, float(tap_l)) if tap_l else 1.0,
                                      ((xb + ext_r + tap_r - 1) - cols) / max(1.0, float(tap_r)) if tap_r else 1.0), 0.0, 1.0)
            full = full * np.ones(len(cols), np.float32)     # a top with open air at both ends has no taper: one number, not a row
            inside = np.clip(cols, xa, xb - 1) // CELL                       # the block of the top each column answers to
            ceil = np.full(len(cols), s2["y"] - 240.0, np.float32)
            for o in surf:                         # whatever stands above any column that moves sets that column's ceiling
                if o is s2 or o["y"] >= s2["y"]:
                    continue
                hit = (cols >= o["x"][0] - CELL) & (cols < o["x"][1] + CELL)
                ceil[hit] = np.maximum(ceil[hit], (o["y"] + CELL + s2["y"]) / 2.0)
            # the rock under the top takes up the move over its first 600 px at the most: stretched all the way to the foot of
            # a cliff that runs to the bottom of a tall room, every stroke of 2,500 px of rock was drawn again a little soft
            foot = np.array([min(body_foot(int(c), row), s2["y"] + 600) for c in inside], np.float32)
            # the open air beside the top moves too (its overhanging lip), but only down to 40 px above the next thing she
            # can stand on there: a shelf two blocks below the top's end was dragged 41 px down with it (the short room)
            for q in range(len(cols)):
                if xa <= cols[q] < xb or (EASE_TOPS and not (xa - ext_l <= cols[q] < xb + ext_r)):
                    continue
                r = row + 1
                while r < hh and g[r][int(cols[q]) // CELL] not in "#-<>":
                    r += 1
                if r < hh:
                    foot[q] = max(s2["y"] + 30.0, min(foot[q], r * CELL - 40.0))
            for near_end, at in ((slope_l, xa), (slope_r, xb)):      # 70 px deep at the slope's end, the whole depth from 220 px in
                if near_end:
                    foot = np.minimum(foot, s2["y"] + 70.0 + 530.0 * np.clip(np.abs(cols - at) / 220.0, 0.0, 1.0)).astype(np.float32)
            kf = min(121, max(1, (len(foot) // 2) * 2 - 1))       # and the foot runs smoothly from column to column: no tear
            foot = np.minimum(foot, np.convolve(np.pad(foot, kf // 2, mode="edge"), np.ones(kf, np.float32) / kf, mode="valid")).astype(np.float32)
            t_new = float(s2["y"] + aim)
            off_col = prof[np.clip(cols - xa, 0, xb - xa - 1)]                               # each column's own painted height
            t_old = (t_new + (s2["y"] + off_col - t_new) * full)[None, :].astype(np.float32)     # and its own share of the move
            y_lo, y_hi = max(0, int(ceil.min())), int(foot.max())
            rr = np.arange(y_lo, y_hi, dtype=np.float32)[:, None]
            c2, f2 = ceil[None, :], foot[None, :]
            # A ground painted low is moved UP, and whatever was painted standing on it is squeezed into the air left
            # under its ceiling. Where that air is less than twice the move (a bough two blocks above a ground 85 px low:
            # the long Spring room) the tufts would be crushed to a smear, so they are cleared: the collision must be
            # true, and the scene's own grass grows along the top.
            tight = (off_col > 0) & ((s2["y"] - ceil) < 2.0 * (off_col - aim))
            if clear_tight and tight.any():      # not in a single picture before the join, where it cut boxes out of the grass under a bough
                # only over the top itself and the open air beside it: in the columns of rock beside a sunken floor,
                # where the move dies away, it cut a square hole 96 px wide through each wall of the pit (Summer's
                # first room, 2026-11-14)
                own_cols = ((cols >= xa - ext_l) & (cols < xb + ext_r))[None, :]
                gone = tight[None, :] & own_cols & (rr >= c2) & (rr < t_old - 2.0)
                a[y_lo:y_hi, x_lo:x_hi][gone] = 0
            up = c2 + (rr - c2) * (t_old - c2) / np.maximum(1.0, t_new - c2)
            down = t_old + (rr - t_new) * (f2 - t_old) / np.maximum(1.0, f2 - t_new)
            src_r = np.where(rr < c2, rr, np.where(rr < t_new, up, np.where(rr < f2, down, rr)))
            src_c = np.broadcast_to(cols[None, :].astype(np.float32), src_r.shape)
            warp(x_lo, x_hi, y_lo, y_hi, src_r, src_c)
            moved.append("x %d-%d y %d was %+.0f to %+.0f px" % (xa, xb, s2["y"], float(prof.min()), float(prof.max())))
    if moved:
        print("  tops moved onto their lines: " + "; ".join(moved))

    # slopes. She slides on the slope's line, so the painted hillside is moved onto it column by column, as a top is.
    # (Summer's first room, 2026-11-14: the painter set a slope 60 to 80 px under its line through its middle, and at
    # a different height in each of the two pictures it runs through.) The surface is read as the first paint that is
    # solid for 24 px down, so a flower standing on the slope is not taken for it.
    op = a[..., 3] > 128
    sloped = []
    for d in (1, -1):
        sc = ">" if d > 0 else "<"
        for y in range(hh):
            for x in range(ww):
                if g[y][x] != sc or (y > 0 and 0 <= x - d < ww and g[y - 1][x - d] == sc):
                    continue
                n = 1
                while y + n < hh and 0 <= x + d * n < ww and g[y + n][x + d * n] == sc:
                    n += 1
                x_top = (x if d > 0 else x + 1) * CELL
                x_lo, x_hi = (x_top, x_top + n * CELL) if d > 0 else (x_top - n * CELL, x_top)
                cols = np.arange(x_lo, x_hi)
                line = (y * CELL + np.abs(cols + (0.5 if d > 0 else -0.5) - x_top)).astype(np.float32)
                found = slope_profile(op, cols, line)
                if found is None:
                    continue
                # no smoothing along the slope: where it runs from one picture into the next it is painted at two
                # heights with a jump between them, and a jump smoothed into a ramp left a torn fold of paint 60 px wide
                off_col = found
                if off_col.max() <= floats and off_col.min() >= -sunk:
                    continue
                t_new = line + aim
                t_old = (line + off_col)[None, :]
                c2 = (line - 240.0)[None, :]
                f2 = np.minimum(line + 600.0, float(H))[None, :]
                y_lo, y_hi = int(max(0, c2.min())), int(f2.max())
                rr = np.arange(y_lo, y_hi, dtype=np.float32)[:, None]
                tn = t_new[None, :]
                # what was painted far above a stretch that sat low is the other picture's hillside, cut off where
                # the two pictures meet: lifted with the slope it hung in the air as a torn strip. It is cleared.
                low = (off_col > 40)[None, :] & (rr >= c2) & (rr < t_old - 45.0)
                a[y_lo:y_hi, x_lo:x_hi][low] = 0
                # the surface moves by its own column's share, jump and all; the rock deeper than a block under it
                # moves by a share that runs smoothly along the slope, so the jump does not cut the rock in a straight
                # line from top to bottom
                k_s = min(301, max(3, (len(cols) // 2) * 2 - 1))
                smooth = np.convolve(np.pad(off_col, k_s // 2, mode="edge"), np.ones(k_s, np.float32) / k_s, mode="valid").astype(np.float32)
                deep = np.clip((rr - tn - 20.0) / 100.0, 0.0, 1.0)
                share = (off_col - aim)[None, :] * (1.0 - deep) + (smooth - aim)[None, :] * deep
                up = c2 + (rr - c2) * (t_old - c2) / np.maximum(1.0, tn - c2)
                down = rr + share * (f2 - rr) / np.maximum(1.0, f2 - tn)
                src_r = np.where(rr < c2, rr, np.where(rr < tn, up, np.where(rr < f2, down, rr)))
                src_c = np.broadcast_to(cols[None, :].astype(np.float32), src_r.shape)
                warp(x_lo, x_hi, y_lo, y_hi, src_r, src_c)
                sloped.append("x %d-%d was %+.0f to %+.0f px" % (x_lo, x_hi, float(off_col.min()), float(off_col.max())))
                if os.environ.get("SLOPE_DEBUG"):
                    print("   slope read:", [int(v) for v in found[::30]], "smoothed:", [int(v) for v in off_col[::30]])
    if sloped:
        print("  slopes moved onto their lines: " + "; ".join(sloped))

    # one-way ledges. A bough is a patch of paint on its own in the air, so where its top lies off its bar's line, or
    # it sits to one side of the bar, the whole patch is carried onto the bar as it is. (The first tall room's three
    # boughs were painted 60 to 70 px above their bars and 70 to 100 px to the left: the painter had read each bar as
    # the bough's underside.)
    op = a[..., 3] > 128
    carried = []
    for s2 in surf:
        if s2["kind"] != "ledge":
            continue
        xa, xb, line = s2["x"][0], s2["x"][1], s2["y"]
        # A bar already painted on its own line is left where it is. (A ledge of snow that joined the wall beside it
        # was no patch of its own, so the ledge three blocks below was carried up onto it. 2026-11-21.)
        if xb - xa > 40 and op[min(H - 1, line + 4):min(H, line + 16), xa + 10:xb - 10].mean() >= 0.7 \
                and op[max(0, line - 30):max(1, line - 16), xa + 10:xb - 10].mean() <= 0.3:
            continue
        x_lo, x_hi = max(0, xa - 260), min(W, xb + 260)
        y_lo, y_hi = max(0, line - 240), min(H, line + 220)
        lab, n = ndimage.label(op[y_lo:y_hi, x_lo:x_hi])
        # The bar's own patch is the one whose top lies NEAREST its line, among the patches that are not specks.
        # (It was the largest patch in the window. A friend's room has plank walkways three blocks one above the
        # other, shifted two blocks along: the window of one held the next, a little larger, which was carried
        # 181 px up onto it and left its own bar bare. 2026-11-21.)
        cands = []
        for q, sl in enumerate(ndimage.find_objects(lab)):
            shared = min(sl[1].stop + x_lo, xb) - max(sl[1].start + x_lo, xa)
            px = int((lab[sl] == q + 1).sum())
            whole = sl[0].start > 0 and sl[0].stop < y_hi - y_lo and sl[1].start > 0 and sl[1].stop < x_hi - x_lo
            if shared >= 0.4 * (xb - xa) and whole:       # a patch cut by the window is not a bough
                cands.append((q + 1, px, abs(sl[0].start + y_lo - line)))
        cands = [c for c in cands if c[1] >= 0.3 * max(k[1] for k in cands)]
        if not cands:
            continue
        best, best_px, _ = min(cands, key=lambda c: c[2])
        patch = lab == best
        # what grows on it but is painted apart from it (a flower on a stem too thin to count as paint) goes with it:
        # left behind, two flowers hung in the air above a bough that had been carried down 68 px
        p_rows, p_cols = np.nonzero(patch.any(axis=1))[0], np.nonzero(patch.any(axis=0))[0]
        for q, sl in enumerate(ndimage.find_objects(lab)):
            if q + 1 == best:
                continue
            small = int((lab[sl] == q + 1).sum()) < 0.15 * best_px
            over_it = sl[1].start >= p_cols.min() - 30 and sl[1].stop <= p_cols.max() + 30
            near = sl[0].stop >= p_rows.min() - 200 and sl[0].start < p_rows.max()
            if small and over_it and near:
                patch = patch | (lab == q + 1)
        patch_all = patch
        patch = lab == best
        width = int(patch.any(axis=0).sum())
        across = np.nonzero(patch.sum(axis=1) >= 0.55 * width)[0]
        if not len(across):
            continue
        top = int(across[0]) + y_lo
        cols_at = np.nonzero(patch[across[0]:across[0] + 10].any(axis=0))[0]
        dy = (line - 4) - top
        dx = (xa + xb) / 2.0 - ((cols_at.min() + cols_at.max()) / 2.0 + x_lo)
        if (abs(dy) <= 10 and abs(dx) <= 20) or abs(dy) > 200 or abs(dx) > 200:
            continue
        grow = ndimage.binary_dilation(patch_all, iterations=5)
        piece = a[y_lo:y_hi, x_lo:x_hi].copy()
        piece[~grow] = 0
        a[y_lo:y_hi, x_lo:x_hi][grow] = 0
        iy, ix = int(round(dy)), int(round(dx))
        ty0, tx0 = y_lo + iy, x_lo + ix
        ya, yb, xa2, xb2 = max(0, ty0), min(H, ty0 + piece.shape[0]), max(0, tx0), min(W, tx0 + piece.shape[1])
        src = piece[ya - ty0:yb - ty0, xa2 - tx0:xb2 - tx0]
        dst = a[ya:yb, xa2:xb2]
        k = src[..., 3:4] / 255.0
        dst[..., :3] = src[..., :3] * k + dst[..., :3] * (1 - k)
        dst[..., 3:4] = np.maximum(dst[..., 3:4], src[..., 3:4])
        carried.append("x %d-%d y %d by %+d, %+d px" % (xa, xb, line, ix, iy))
    if carried:
        print("  ledges carried onto their bars (sideways, down): " + "; ".join(carried))

    op = a[..., 3] > 128
    fitted = []
    for e in ends(g):
        X = e["x"]
        if not 90 <= X <= W - 90:
            continue
        rch = lip_reach(op, X, e["y"], e["open"], e["kind"])
        if rch is None or lip_ok(rch, e["kind"]) or abs(rch) > 160:
            continue
        span = float(min(240, 0.45 * e["wide"]))
        away = max(100.0, 2.5 * abs(rch - lip_aim))
        row_e = e["y"] // CELL
        y_top = max(0, e["y"] - 200)
        y_bot = min(H, e["y"] + 240)
        # the air beside the end, as far as the fit reaches: no further than 10 px short of another surface there
        far = X + e["open"] * (60 + away + 60)
        for o in surf:
            if o["y"] == e["y"] and (o["x"][0] == X or o["x"][1] == X):
                continue                        # the lip's own surface
            if not (e["y"] - 260 < o["y"] < e["y"] + 300):
                continue
            if e["open"] > 0 and X < o["x"][0] < far:
                far = o["x"][0]
            elif e["open"] < 0 and far < o["x"][1] < X:
                far = o["x"][1]
        room_out = abs(far - X) - 10.0
        if room_out < 60 + away + 60:
            away = room_out - 44.0 - lip_aim
            if away <= abs(rch - lip_aim) + 6:
                continue                        # no room to move it without folding the picture over itself
        reach_out = lip_aim + 40.0 + away + 2.0
        # and up and down: 20 px under what stands above in that air, 40 px above the next thing she can stand on below
        c_a, c_b = sorted((int(X + e["open"]) // CELL, int(np.clip(X + e["open"] * reach_out, 0, W - 1)) // CELL))
        for c in range(max(0, c_a), min(ww, c_b + 1)):
            r = row_e + 1
            while r < hh and g[r][c] not in "#-<>":
                r += 1
            if r < hh:
                y_bot = min(y_bot, r * CELL - 40)
            r = row_e - 1
            while r >= 0 and (row_e - r) * CELL <= 200 and g[r][c] not in "#-<>":
                r -= 1
            if r >= 0 and (row_e - r) * CELL <= 200:
                y_top = max(y_top, (r + 1) * CELL + 20)
        y_bot = max(y_bot, e["y"] + 60)
        y_top = min(y_top, e["y"] - 40)
        if e["open"] < 0:
            x_lo, x_hi = int(max(0, X - reach_out)), int(min(W, X + span + 21))
        else:
            x_lo, x_hi = int(max(0, X - span - 21)), int(min(W, X + reach_out))
        rr, cc = np.mgrid[y_top:y_bot, x_lo:x_hi].astype(np.float32)
        u = (cc - X) * e["open"]                                         # + is out over the air
        carry = np.clip(1.0 - (u - lip_aim - 40.0) / away, 0, 1)
        us = np.where(u >= lip_aim, u + (rch - lip_aim) * carry,
                      np.where(u > -span, -span + (u + span) * (rch + span) / (lip_aim + span), u))
        fade = np.clip((rr - y_top) / 40.0, 0, 1) * np.clip((y_bot - rr) / 40.0, 0, 1)
        warp(x_lo, x_hi, y_top, y_bot, rr, cc + (X + e["open"] * us - cc) * fade)
        op[y_top:y_bot, x_lo:x_hi] = a[y_top:y_bot, x_lo:x_hi, 3] > 128        # the next lip is read from the plane as this fit left it
        fitted.append("x %d y %d (%s) was %+.0f px out" % (e["x"], e["y"], "left" if e["open"] < 0 else "right", rch))
    if fitted:
        print("  lips moved onto their ends: " + "; ".join(fitted))
    out = np.empty((H, W, 4), np.uint8)
    for ya in range(0, H, BAND):
        out[ya:ya + BAND] = np.clip(a[ya:ya + BAND], 0, 255).astype(np.uint8)
    return out


def tree_pieces(path):
    """The biome's slender trees, each cut out whole from the kit painting: [(RGBA array, the row where its crown
    ends and its bare trunk begins)], left to right."""
    from scipy import ndimage
    arr = np.asarray(clean(Image.open(path)).convert("RGBA")).copy()
    arr[..., 3] = (np.clip((arr[..., 3].astype(np.float32) - 150) / 60, 0, 1) * 255).astype(np.uint8)
    solid = arr[..., 3] > 128
    lab, n = ndimage.label(ndimage.binary_dilation(solid, iterations=5))
    out = []
    for i, sl in enumerate(ndimage.find_objects(lab)):
        mine = (lab[sl] == i + 1)
        if (mine & solid[sl]).sum() < 0.012 * solid.size:
            continue
        cut = arr[sl].copy()
        cut[..., 3] = np.where(mine, cut[..., 3], 0)
        ys, xs = np.nonzero(cut[..., 3] > 128)
        cut = cut[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
        wide = (cut[..., 3] > 128).sum(axis=1).astype(np.float32)
        crown = float(wide[:len(wide) // 2].max())
        split = len(wide)
        for r in range(len(wide) - 1, -1, -1):          # from the foot up: the trunk lasts while the tree stays narrow
            if wide[r] > 0.3 * crown:
                split = r + 1
                break
        out.append((sl[1].start, cut, min(split, int(len(wide) * 0.8))))
    return [(c, sp) for _, c, sp in sorted(out, key=lambda q: q[0])]


def long_trunk(cut, cw, sc, trunk_h):
    """A tree's bare trunk (RGBA rows) `trunk_h` px long at its own scale: its top fifth and its foot as painted, and
    between them the trunk's own bark again and again, each run melted into the next. It was stretched to length, up to
    seven times, and its paint came out as long streaks (2026-11-28, Codex's inspection). RGBA float, cw wide."""
    from scipy import ndimage
    n = max(8, round(cut.shape[0] * sc))
    if trunk_h <= 1.25 * n:
        return np.asarray(Image.fromarray(cut, "RGBA").resize((cw, trunk_h), Image.LANCZOS)).astype(np.float32)
    tr = np.asarray(Image.fromarray(cut, "RGBA").resize((cw, n), Image.LANCZOS)).astype(np.float32)
    on = tr[..., 3] > 128
    has = on.any(axis=1)
    rows = np.arange(n)
    L = np.interp(rows, rows[has], on.argmax(axis=1)[has]).astype(np.float32)
    R = np.interp(rows, rows[has], (cw - 1 - on[:, ::-1].argmax(axis=1))[has]).astype(np.float32)
    tr[..., :3] *= tr[..., 3:4] / 255.0
    top, foot = int(0.2 * n), int(0.4 * n)
    mid, mid_h = n - top - foot, trunk_h - top - foot
    y = np.arange(trunk_h, dtype=np.float32)
    s = np.where(y < top, y, np.where(y < trunk_h - foot, top + (y - top) * mid / mid_h, y - trunk_h + n))     # the outline's row
    Lo, Ro = np.interp(s, rows, L), np.interp(s, rows, R)
    acc, wsum = np.zeros((trunk_h, cw, 4), np.float32), np.zeros((trunk_h, 1, 1), np.float32)
    # runs of the whole trunk, the first on its top and the last on its foot, evenly between, at least 0.4 of each shared
    m = int(np.ceil((trunk_h - n) / (0.6 * n))) + 1
    over = n - (trunk_h - n) / (m - 1)
    xs = np.arange(cw, dtype=np.float32)
    for k, st in enumerate(np.linspace(0, trunk_h - n, m)):
        ya, yb = int(np.ceil(st)), min(trunk_h, int(st) + n)
        t = np.clip(np.arange(ya, yb, dtype=np.float32) - st, 0, n - 1)
        w = np.ones(len(t), np.float32)
        if k:
            w = np.minimum(w, np.clip((t + 1) / over, 0, 1))
        if k < m - 1:
            w = np.minimum(w, np.clip((n - t) / over, 0, 1))
        Lt, Rt = np.interp(t, rows, L), np.interp(t, rows, R)
        u = (xs[None, :] - Lo[ya:yb, None]) / np.maximum(1.0, (Ro - Lo)[ya:yb, None])
        sx = Lt[:, None] + u * (Rt - Lt)[:, None]
        ty = np.broadcast_to(t[:, None], sx.shape)
        got = np.stack([ndimage.map_coordinates(tr[..., c], [ty, sx], order=1, mode="nearest") for c in range(4)], axis=2)
        acc[ya:yb] += got * w[:, None, None]
        wsum[ya:yb] += w[:, None, None]
    acc /= np.maximum(wsum, 1e-4)
    acc[..., :3] = np.clip(acc[..., :3] * 255.0 / np.maximum(acc[..., 3:4], 1e-3), 0, 255)
    return acc


def set_trees(g, props, tree_file, W, H, great_file=None, great=None):
    """What stands just behind the play plane in a room with no picture of its own for that.
    Behind one end of every ledge: one of the biome's slender trees, so the ledge reads as its bough. The crown keeps
    its size; the bare trunk is drawn out as long as it takes to reach the ground beneath.
    Behind every vine: the biome's one great tree, large and set well back (Justin, 2026-11-14, of a slender trunk
    standing right behind a vine: "we need some background trees for the vine to hang off of that are larger and in
    the distance more"). It stands on the higher ground to one side, turned so that its long bough reaches over the
    vine, and the vine's top lies in the underside of its crown. Without a great tree in the kit a vine gets a
    slender one.
    Returns (the slender trees, the great trees), each a list of (x, y, the tree as premultiplied RGBA 0..1) in the
    order they were set, or None where the kit has none. lay_trees draws a list."""
    hh, ww = len(g), len(g[0])

    def ground_under(x, y):
        col, r = int(np.clip(x // CELL, 0, ww - 1)), int(max(0, y // CELL))
        while r < hh and g[r][col] != "#":
            r += 1
        return H if r >= hh else r * CELL

    def stand(placed_on, cut, split, x_foot, under, crown_w, hang=None):
        """One tree: its trunk's foot on the ground beneath x_foot, and its crown's underside at `under`; or, with
        hang = (x, y), set at the height that puts the underside of whatever bough crosses x just above y, so a vine
        whose top is at y hangs from the bough and not from the air beneath it."""
        own_w = float((cut[:split, :, 3] > 128).any(axis=0).sum())
        sc = crown_w / max(1.0, own_w)
        cw, ch = max(8, round(cut.shape[1] * sc)), max(8, round(split * sc))
        crown = np.asarray(Image.fromarray(cut[:split], "RGBA").resize((cw, ch), Image.LANCZOS)).astype(np.float32)
        foot0 = np.nonzero((cut[-8:, :, 3] > 128).any(axis=0))[0]
        fx = float(foot0.mean()) * sc if len(foot0) else cw / 2.0
        x0 = int(round(x_foot - fx))
        top = int(under - ch)
        if hang:
            col = int(np.clip(hang[0] - x0, 30, cw - 31))
            rows_h = np.nonzero((crown[:, col - 30:col + 30, 3] > 128).any(axis=1))[0]
            if len(rows_h):
                top = int(hang[1] + 40 - rows_h.max())
        # down to the lowest ground under the trunk's whole width: a great tree's trunk is 400 px wide, and drawn to the
        # ground under its middle alone, the half that hung over a block's edge stopped in the air (the long room, 43 s)
        half = (float(foot0.max() - foot0.min()) * sc / 2.0) if len(foot0) else 0.0
        under_it = [ground_under(x, max(0, top + ch)) for x in np.arange(x_foot - half, x_foot + half + 1.0, 30.0)]
        trunk_h = int(max(under_it) + 40 - (top + ch))
        if trunk_h < 30:
            return False
        tree = np.zeros((ch + trunk_h, cw, 4), np.float32)
        tree[:ch] = crown
        tree[ch:] = long_trunk(cut[split:], cw, sc, trunk_h)
        tree /= 255.0
        tree[..., :3] *= tree[..., 3:4]
        y0 = top
        ya, yb, xa, xb = max(0, y0), min(H, y0 + tree.shape[0]), max(0, x0), min(W, x0 + cw)
        if yb <= ya or xb <= xa:
            return False
        placed_on.append((x0, y0, tree))
        return True

    vines = [((pr["cells"][0] + pr["cells"][2]) * CELL / 2.0, pr["cells"][1] * CELL - int(pr.get("up", 0))) for pr in props.values()
             if pr.get("kit") == "vine" or pr.get("kind") == "vine"]          # where each vine's picture begins
    far = None
    greats = tree_pieces(great_file) if great_file and os.path.exists(great_file) else []
    if greats and vines:
        far = []
        cut, split = max(greats, key=lambda q: q[0].shape[0] * q[0].shape[1])
        solid_c = cut[:split, :, 3] > 128
        cols_c = np.nonzero(solid_c.any(axis=0))[0]
        foot_c = np.nonzero((cut[-8:, :, 3] > 128).any(axis=0))[0]
        # which way its long bough reaches: the side of the trunk the crown runs further out on
        reach_r = cols_c.max() - foot_c.mean() > foot_c.mean() - cols_c.min()
        crown_w = float(great["crown"])
        sc = crown_w / max(1.0, float(len(cols_c)))
        for vx, vy in vines:
            best = None
            for side in (-1, 1):                 # the trunk to this side of the vine, the long bough reaching back over it
                flip = (side < 0) != reach_r     # stand on the left with the bough to the right, or the other way
                piece = cut[:, ::-1] if flip else cut
                reach = (cols_c.max() - foot_c.mean() if reach_r else foot_c.mean() - cols_c.min()) * sc
                x_foot = vx + side * 0.36 * reach      # near enough that its trunk is on the screen while she is on the vine
                if not 60 < x_foot < W - 60:
                    continue
                gy = ground_under(x_foot, max(0, vy))
                if gy < H and best is None:      # the first side with ground under it: the left, the side she comes from
                    best = (gy, x_foot, piece)
            if best:
                stand(far, best[2], split, best[1], vy + 110, crown_w, hang=(vx, vy))
        print("back   the great tree stands behind %d vines" % len(vines))
    if not os.path.exists(tree_file):
        return None, far
    kinds = tree_pieces(tree_file)
    if not kinds:
        return None, far
    canvas = []
    wants = []                                  # (x of the trunk, y where the crown's underside should be, what for)
    n = 0
    for sf in room.surfaces(g):
        if sf["kind"] != "ledge":
            continue
        # a ledge that is a thing of its own with nothing to grow from (Autumn's rope bridge: "tree": false) gets none
        if any(pr.get("kind") == "lies" and pr.get("tree") is False and pr["cells"][1] == sf["y"] // CELL
               and pr["cells"][0] <= sf["x"][0] // CELL < pr["cells"][2] for pr in props.values()):
            continue
        x = sf["x"][0] + 70 if n % 2 == 0 else sf["x"][1] - 70
        wants.append((x, sf["y"] - 200, "bough"))
        n += 1
    if far is None:
        wants += [(vx, vy + 70, "vine") for vx, vy in vines]
    placed = []
    for k, (x, under, why) in enumerate(sorted(wants)):
        if any(abs(x - px) < 240 and abs(under - pu) < 360 for px, pu in placed):
            continue                            # a tree already stands there
        cut, split = kinds[k % len(kinds)]
        if k % 2:
            cut = cut[:, ::-1]
        if stand(canvas, cut, split, x, under, 460.0 if why == "vine" else 400.0):
            placed.append((x, under))
    print("back   %d of the biome's slender trees set behind %d boughs%s" % (len(placed), n, "" if far is not None else " and vines"))
    return canvas, far


def hollow_backs(g, rock_file, shade, W, H, haze=0.0, air=None):
    """Shadowed rock to stand just behind the play plane in every low hole under a hanging mass of rock: one or two
    blocks of open air with solid rock straight above and straight below, open at both ends. The greybox lays such a
    hole under a wall for the slide; painted as laid out, the wall is a stone floating in the air (the critic, of the
    long Spring room: "the isolated, flat-bottomed floating rock column feels mechanically placed"). With rock behind
    the hole it is a stack standing on the ground with a hollow through its foot. Returns a list for lay_trees:
    (x, y, premultiplied RGBA 0..1), each the biome's rock painting, darkened, reaching 40 px up behind the mass and
    30 px down behind the ground. The layer it is laid in is pulled toward the colour of the air (`haze`, `air`):
    its colour is set here so that it is `shade` of the rock AFTER that. (Left to the layer, a rock at half its
    lightness came out as a pale stub under the stone, and the stone still read as hung in the air.)"""
    hh, ww = len(g), len(g[0])
    if not os.path.exists(rock_file) or shade <= 0:
        return []
    rock = np.asarray(cover(Image.open(rock_file).convert("RGB"), (SW, SH))).astype(np.float32) / 255
    out, seen = [], set()
    for r in range(1, hh - 1):
        for tall in (1, 2):
            c = 0
            while c < ww:
                def is_hole(cc):
                    return (r + tall < hh and g[r - 1][cc] == "#" and g[r + tall][cc] == "#"
                            and all(g[r + q][cc] not in "#-<>" for q in range(tall)))
                if not is_hole(c) or (r, c) in seen:
                    c += 1
                    continue
                c0 = c
                while c < ww and is_hole(c):
                    seen.update((r + q, c) for q in range(tall))
                    c += 1
                open_ends = (c0 > 0 and g[r][c0 - 1] not in "#-<>") and (c < ww and g[r][c] not in "#-<>")
                if not open_ends or c - c0 > 10:
                    continue
                x0, x1, y0, y1 = c0 * CELL + 6, c * CELL - 6, r * CELL - 40, (r + tall) * CELL + 30
                w, h = x1 - x0, y1 - y0
                ox, oy = (x0 * 7) % (SW - w), (y0 * 5) % (SH - h)             # a different place in the painting for each
                patch = np.zeros((h, w, 4), np.float32)
                want = rock[oy:oy + h, ox:ox + w] * shade
                if air is not None and haze < 1.0:
                    want = np.clip((want - np.asarray(air, np.float32) / 255.0 * haze) / (1.0 - haze), 0, 1)
                patch[..., :3] = want
                # its sides fade over 36 px along a wandering line, and its middle is a little open: with a 10 px fade it
                # stood in the game as a flat dark slab under the stone (2026-11-26, Justin: "check all the rooms")
                rng = np.random.default_rng(x0 + y0)
                wob = np.interp(np.arange(h), np.linspace(0, h, 6), rng.uniform(-8, 8, 6))[:, None]
                xs = np.arange(w)[None, :]
                side = np.minimum(np.clip((xs - wob) / 36.0, 0, 1), np.clip((w - 1 - xs + wob) / 36.0, 0, 1))
                patch[..., 3] = side * 0.85
                patch[..., :3] *= patch[..., 3:4]
                out.append((x0, y0, patch))
    return out


def lay_trees(trees, W, H, r, haze, air):
    """A list of trees (from set_trees) drawn as one picture the size of the room, straight RGBA bytes: softened by
    `r` px and set back in the air by `haze`. Drawn a block of columns at a time, each with enough of its neighbours
    for the softening to be true at its edges: the whole room at once is 1.5 GB a picture, five times over."""
    out = np.zeros((H, W, 4), np.uint8)
    halo = int(4 * r + 0.5) + 2
    for xa, xb, ha, hb in blocks(W, 4096, halo):
        mine = [t for t in trees if t[0] < hb and t[0] + t[2].shape[1] > ha]
        if not mine:
            continue
        canvas = np.zeros((H, hb - ha, 4), np.float32)
        for x0, y0, tree in mine:
            ya, yb, xa2, xb2 = max(0, y0), min(H, y0 + tree.shape[0]), max(ha, x0), min(hb, x0 + tree.shape[1])
            if yb <= ya or xb2 <= xa2:
                continue
            piece = tree[ya - y0:yb - y0, xa2 - x0:xb2 - x0]
            dst = canvas[ya:yb, xa2 - ha:xb2 - ha]
            canvas[ya:yb, xa2 - ha:xb2 - ha] = piece + dst * (1 - piece[..., 3:4])
        b = np.asarray(blur(unpremul(canvas), r)).astype(np.float32)
        b[..., :3] = b[..., :3] * (1 - haze) + air * haze
        out[:, xa:xb] = b[:, xa - ha:xb - ha].astype(np.uint8)
    return out


def stretch_faults(level, tol=14):
    """Which play stretches have a standing surface off its line: {stretch: worst offset in px (999 = unpainted)}."""
    p = paths(level)
    g = room.load(p["txt"])
    surf = room.surfaces(g)
    bad = {}
    for i, c0 in enumerate(chunks(g)):
        f = os.path.join(p["raw"], "play_%d.png" % i)
        if not os.path.exists(f):
            continue
        a = np.asarray(cover(clean(Image.open(f)), (CHUNK * CELL, len(g) * CELL)))
        inside = [s for s in surf if s["x"][1] > c0 * CELL + 120 and s["x"][0] < (c0 + CHUNK) * CELL - 120]
        worst = 0.0
        for s, off, missing in top_offsets(a[..., 3] > 128, inside, c0 * CELL):
            if off == "skip":
                continue
            worst = max(worst, 999.0 if off is None else abs(off))
        if worst > tol:
            bad[i] = worst
    return bad


def settle(level, tol=6, reach=200):
    """Refit any stretch whose one edge-to-edge running surface is painted level but off its line."""
    p = paths(level)
    g = room.load(p["txt"])
    H = len(g) * CELL
    surf = room.surfaces(g)
    done = 0
    for i, c0 in enumerate(chunks(g)):
        f = os.path.join(p["raw"], "play_%d.png" % i)
        if not os.path.exists(f):
            continue
        x0, x1 = c0 * CELL, (c0 + CHUNK) * CELL
        across = [s2 for s2 in surf if s2["kind"] == "solid" and s2["x"][0] <= x0 and s2["x"][1] >= x1]
        if len(across) != 1 or any(s2["x"][1] > x0 + 120 and s2["x"][0] < x1 - 120 and s2 is not across[0] and s2["y"] < across[0]["y"]
                                   for s2 in surf):
            continue                                # not a single surface with nothing standing above it
        line = across[0]["y"]
        im = cover(clean(Image.open(f)), (CHUNK * CELL, H))
        a = np.asarray(im)
        op = a[..., 3] > 128
        tops = []
        for x in range(80, a.shape[1] - 80, 8):     # the top of the ground: the first row from which paint stays solid
            run = np.convolve(op[:, x].astype(np.int32), np.ones(60, np.int32), "valid")
            ys = np.nonzero(run == 60)[0]
            if len(ys):
                tops.append(int(ys[0]))
        if len(tops) < 40:
            continue
        top, spread = float(np.median(tops)), float(np.percentile(tops, 90) - np.percentile(tops, 10))
        off = top - line
        if abs(off) <= tol or abs(off) > reach or spread > 40:
            print("stretch %d: top %+.0f px from its line, spread %.0f: left as it is" % (i, off, spread))
            continue
        top = int(round(top))
        upper = im.crop((0, 0, im.width, top))                       # plants and air above the top: moved with it
        lower = im.crop((0, top, im.width, H)).resize((im.width, H - line), Image.LANCZOS)
        out = Image.new("RGBA", im.size, (0, 0, 0, 0))
        out.paste(upper, (0, line - top))
        out.paste(lower, (0, line))
        keep = os.path.join(p["raw"], "as_painted")
        os.makedirs(keep, exist_ok=True)
        os.replace(f, os.path.join(keep, "play_%d.png" % i))
        out.save(f)
        done += 1
        print("stretch %d: its top was %+.0f px from its line (spread %.0f); refitted, the painting kept in %s" % (i, off, spread, keep))
    return done


def retry(level, tries=3):
    """Paint again every play stretch whose surfaces are off their lines, keeping the earlier tries beside it."""
    p = paths(level)
    for n in range(1, tries + 1):
        bad = stretch_faults(level)
        if not bad:
            print("every stretch is on its lines")
            return True
        print("try %d: stretches off their lines: %s" % (n, ", ".join("%d (%.0f px)" % kv for kv in bad.items())))
        keep = os.path.join(p["raw"], "try%d" % n)
        os.makedirs(keep, exist_ok=True)
        for i in bad:
            os.replace(os.path.join(p["raw"], "play_%d.png" % i), os.path.join(keep, "play_%d.png" % i))
        paint(level)
    bad = stretch_faults(level)
    print("still off after %d tries: %s" % (tries, bad) if bad else "every stretch is on its lines")
    return not bad


def finish_spring_vine_tip(image):
    # The repeated extension cuts through a leaf. Turn its own pointed tassel upward
    # and join the two narrow stems; each fitted size has its own join and offset.
    joins = {(81, 1164): (62, 0), (98, 1284): (125, 4)}
    if image.size not in joins:
        return image
    join, shift = joins[image.size]
    height = join + 5
    bottom = image.crop((0, image.height - height, image.width, image.height))
    tip = Image.new("RGBA", (image.width, height))
    tip.paste(bottom.transpose(Image.Transpose.FLIP_TOP_BOTTOM), (shift, 0))
    blend = Image.new("L", (1, height))
    blend.putdata([min(255, round(255 * (height - y) / 10)) for y in range(height)])
    old_top = image.crop((0, 0, image.width, height))
    image.paste(Image.composite(tip, old_top, blend.resize(tip.size)), (0, 0))
    return image


def restore_tile_growth(plane, tile_list, load, grid, ceilings, guide_path):
    """Recover hand-painted stems lost where vertically overlapping paintings chose different banks."""
    with open(guide_path, encoding="utf-8") as guide:
        patches = json.load(guide)
    for patch in patches:
        tile = next(t for t in tile_list if t["name"] == patch["tile"])
        im = ceil_fit(tile, cover(clean(load(tile["name"])), (CHUNK * CELL, ROWS * CELL)), grid, ceilings)
        outline = Image.new("L", im.size)
        ImageDraw.Draw(outline).polygon([tuple(pt) for pt in patch["outline"]], fill=255)
        x0, y0, x1, y1 = rect = outline.getbbox()
        tx, ty = tile["c0"] * CELL, tile["r0"] * CELL
        dest = plane[ty + y0:ty + y1, tx + x0:tx + x1]
        source = np.asarray(im.crop(rect)).copy()
        inside = np.asarray(outline.crop(rect)) > 0
        # The joined tile has already received the room's colour correction. Sample its
        # retained opaque petals so the restored stem has exactly the same local tone.
        shared = inside & (source[..., 3] >= 240) & (dest[..., 3] >= 240)
        if shared.any():
            gain = np.median((dest[shared, :3].astype(np.float32) + 1) /
                             (source[shared, :3].astype(np.float32) + 1), axis=0)
            source[..., :3] = np.clip(source[..., :3] * gain, 0, 255).astype(np.uint8)
        missing = inside & (source[..., 3] > dest[..., 3]) & (source[..., 3] >= 10)
        dest[missing] = source[missing]


def set_painted_boughs(plane, surfaces, guide_path):
    """Replace the isolated paint of named one-way ledges with registered branch paintings.

    Each window surrounds the old branch, including any detached petals. A piece of the
    bank below it can enter the window as well: anything connected to the border stays.
    """
    from scipy import ndimage
    with open(guide_path, encoding="utf-8") as stream:
        paintings = json.load(stream)
    ledges = {(s["x"][0], s["x"][1], s["y"]) for s in surfaces if s["kind"] == "ledge"}
    for bough in paintings:
        surface = tuple(bough["surface"])
        if surface not in ledges:
            continue
        x, _, y = surface
        left, top, right, bottom = bough["clear"]
        area = plane[y + top:y + bottom, x + left:x + right]
        labels, _ = ndimage.label(area[..., 3] > 0, structure=np.ones((3, 3)))
        keep = np.unique(np.concatenate((labels[0], labels[-1], labels[:, 0], labels[:, -1], [0])))
        # A detached blossom on the bank below the lowest bough is also inside its window.
        for px, py in bough.get("keep", []):
            keep = np.append(keep, labels[py - top, px - left])
        area[~np.isin(labels, keep)] = 0
        with Image.open(os.path.join(os.path.dirname(guide_path), bough["file"])) as src:
            branch = src.convert("RGBA")
        dx, dy = bough["offset"]
        dest = plane[y + dy:y + dy + branch.height, x + dx:x + dx + branch.width]
        dest[:] = np.asarray(Image.alpha_composite(Image.fromarray(dest, "RGBA"), branch))


def read_grass_accents(path, surfaces, kit):
    """Load hand-placed growing patches and check their roots against the playable banks."""
    with open(path, encoding="utf-8") as stream:
        accents = json.load(stream)
    files = {p["file"] for p in [kit["blades"], kit["flowers"], *kit.get("big", [])]}
    ground = [s for s in surfaces if s["kind"] == "solid" and not s.get("bare")]
    for patch in accents:
        x0, x1 = patch["x"]
        if patch["file"] not in files or patch["height"] <= 0 or x1 <= x0:
            raise ValueError(f"Invalid grass accent in {path}: {patch}")
        if not any(s["y"] == patch["y"] and s["x"][0] <= x0 and x1 <= s["x"][1] for s in ground):
            raise ValueError(f"Grass accent has no planted bank in {path}: {patch}")
    return accents


def build(level):
    from scipy import ndimage
    p = paths(level)
    g = room.load(p["txt"])
    os.makedirs(p["build"], exist_ok=True)
    W, H = len(g[0]) * CELL, len(g) * CELL
    man = {"level": level, "size": [W, H], "layers": {}}
    art = json.load(open(p["art"], encoding="utf-8"))
    bio = biome(art["biome"])
    bb = bio["build"]
    global EASE_TOPS
    EASE_TOPS = bool(bb.get("ease_tops"))
    air = np.array(bb["air"], np.float32)        # the colour of the air between a far thing and the eye

    def raw_path(n):
        """A room's own painting of a layer if it has one, else the biome kit's."""
        own = os.path.join(p["raw"], n + ".png")
        return own if os.path.exists(own) else os.path.join(p["kit_raw"], n + ".png")
    raw = lambda n: Image.open(raw_path(n))
    out = lambda n: os.path.join(p["build"], n)

    # A room one screen large with a picture of its own (a friend's room, 2026-11-21): "backdrop" is the whole
    # setting behind the play plane, painted to the room's own layout and drawn at the room's own coordinates, never
    # slid or scaled, so what it shows (a wall the steps grow from) stays joined to the steps. Such a room's style
    # block has no sky, far, mid or fore layers, and each of those is left out.
    if "backdrop" in bio["layers"]:
        cover(raw("backdrop").convert("RGB"), (W, H)).save(out("backdrop.png"))
        man["layers"]["backdrop"] = {"file": "backdrop.png", "size": [W, H]}
        print("backdrop the room's own setting, %dx%d" % (W, H))
    if "sky" in bio["layers"]:
        cover(raw("sky").convert("RGB"), (SW, SH)).filter(ImageFilter.GaussianBlur(bb["blur"]["sky"])).save(out("sky.png"))
    # distance: softened, and its colour pulled toward the air between it and the viewer (darks lift first)
    for name, r, haze in (("far", bb["blur"]["far"], bb["haze"]["far"]), ("mid_a", bb["blur"]["mid"], bb["haze"]["mid"]),
                          ("mid_b", bb["blur"]["mid"], bb["haze"]["mid"])):
        if name not in bio["layers"]:
            continue
        im = blur(by_height(solid_only(raw(name)) if name == "far" else clean(raw(name))), r)
        if haze and bb.get("strokes"):
            im = haze_under(im, haze, air)
        elif haze:
            a = np.asarray(im).astype(np.float32)
            a[..., :3] = a[..., :3] * (1 - haze) + air * haze
            im = Image.fromarray(a.astype(np.uint8), "RGBA")
        # the painting's ends fade out, so copies laid end to end (overlapping) dissolve into each other
        arr = np.asarray(im).astype(np.float32)
        # "half_fade": over the outer half of the overlap alone, so one copy is always solid (Summer's deep fields, 2026-11-29)
        k = int(im.width * (0.035 if bb.get("half_fade") else 0.07))
        ramp = np.ones(im.width, np.float32)
        ramp[:k] = np.linspace(0, 1, k)
        ramp[-k:] = np.linspace(1, 0, k)
        arr[..., 3] *= ramp[None, :]
        if name != "far" and bb.get("mid_down"):      # the field goes on this far down, its lowest paint turned over: in a deep pit it ended in a straight line over the bottom of the screen (Summer, 2026-11-29)
            arr = np.concatenate([arr, arr[::-1][1:int(bb["mid_down"]) + 1]], axis=0)
        im = Image.fromarray(arr.astype(np.uint8), "RGBA")
        im.save(out(name + ".png"))
        cov = float((np.asarray(im)[..., 3] > 128).mean())
        man["layers"][name] = {"size": list(im.size), "covered": round(cov, 2)}
        print("%-6s %dx%d, %.0f%% covered" % (name, im.width, im.height, cov * 100))

    # foreground: one painting cut into its separate things, to be scattered along the level
    fore = by_height(clean(raw("fore"))) if "fore" in bio["layers"] else Image.new("RGBA", (SW, SH), (0, 0, 0, 0))
    al = np.asarray(fore)[..., 3]
    lab, n = ndimage.label(ndimage.binary_dilation(al > 60, iterations=6))
    pieces = []
    for i, sl in enumerate(ndimage.find_objects(lab)):
        area = int(((lab[sl] == i + 1) & (al[sl] > 60)).sum())
        if area < 9000:
            continue
        y0, y1, x0, x1 = sl[0].start, sl[0].stop, sl[1].start, sl[1].stop
        keep = ndimage.binary_dilation(lab[sl] == i + 1, iterations=3)
        cut = np.asarray(fore)[sl].copy()
        cut[..., 3] = np.where(keep, cut[..., 3], 0)
        pad = 24
        canvas = Image.new("RGBA", (x1 - x0 + 2 * pad, y1 - y0 + 2 * pad), (0, 0, 0, 0))
        canvas.paste(Image.fromarray(cut, "RGBA"), (pad, pad))
        k = len(pieces)
        blur(canvas, 1.4).save(out("fore_%d.png" % k))
        blur(canvas, 5.0).save(out("fore_%d_soft.png" % k))
        anchor = "both" if (y0 < 30 and y1 > fore.height - 30) else "top" if y0 < 30 else "bottom"
        pieces.append({"file": "fore_%d.png" % k, "soft": "fore_%d_soft.png" % k, "y": y0 - pad,
                       "size": [canvas.width, canvas.height], "anchor": anchor, "area": area,
                       "rigid": bool(bb.get("sway_green_only") and greenness(cut).sum() < 0.3 * (cut[..., 3] > 60).sum())})    # a root, a stone, mushrooms: it does not sway
    # a level whose route runs along the top of the screen keeps only the silhouettes it names (art.json
    # "fore_anchors": ["bottom"]): in the hollow the ones hanging from the top edge hid her vine and her high ledge
    keep_anchor = art.get("fore_anchors", bb.get("fore_anchors"))
    if keep_anchor:
        pieces = [q for q in pieces if q["anchor"] in keep_anchor]
    man["layers"]["fore"] = pieces
    print("fore   %d pieces: %s" % (len(pieces), ", ".join("%s %dx%d" % (q["anchor"], *q["size"]) for q in pieces)))

    # what stands just behind the play plane: the room's own pictures of it where it has them (a room one screen
    # high, a stretch each, laid one over the next and never cross-faded), else the biome's trees set by the map
    starts = chunks(g)
    props_all = {k: prop_of(bio, v) for k, v in room_props(art, bio, g).items()}
    back_arr = back_u8 = None
    # how far what stands behind the play plane sits back in the air: more for a room where she is often seen against it
    bh = float(art.get("back_haze", bb["haze"]["back"]))
    own_back = [i for i in range(len(starts)) if os.path.exists(os.path.join(p["raw"], "back_%d.png" % i))]
    if own_back and H == ROWS * CELL:
        back_arr = np.zeros((H, W, 4), np.float32)
        for i in own_back:
            a_b = premul(cover(clean(raw("back_%d" % i)), (CHUNK * CELL, H)))
            a_b[a_b[..., 3] < 0.04] = 0
            edge_b = np.ones(CHUNK * CELL, np.float32)
            edge_b[:48] = np.linspace(0, 1, 48)
            edge_b[-48:] = np.linspace(1, 0, 48)
            a_b = a_b * edge_b[None, :, None]
            x0 = starts[i] * CELL
            under_b = back_arr[:, x0:x0 + CHUNK * CELL]
            back_arr[:, x0:x0 + CHUNK * CELL] = a_b + under_b * (1 - a_b[..., 3:])
    elif bb.get("stack_trees"):                 # one tree to each stack of boughs (Summer's treetop levels, 2026-11-30)
        import stack_trees
        trees_up = stack_trees.set_stack_trees(g, stack_trees.bars(g), {k: raw_path(k) for k in bb["stack_trees"]}, W, H, tree_pieces, long_trunk,
                                                raw_path(bb["stack_limbs"]) if bb.get("stack_limbs") else None)
        back_u8 = lay_trees(trees_up, W, H, bb["blur"]["back"], bh, air)
        del trees_up
    elif bio["layers"].get("trees"):
        slender, greats = set_trees(g, props_all, raw_path("trees"), W, H,
                                    raw_path("great_tree") if bio["layers"].get("great_tree") else None, bb["great_tree"])
        if greats is not None:                  # the great trees: further back in the air, softer; a layer of their own
            fb = lay_trees(greats, W, H, float(bb["great_tree"]["blur"]), float(bb["great_tree"]["haze"]), air)
            apply_paint_patches("back_far", fb, art, p["raw"])
            Image.fromarray(fb, "RGBA").save(out("back_far.png"))
            man["layers"]["back_far"] = {"file": "back_far.png", "size": [W, H], "pieces": cut_pieces(fb, "back_far", p["build"])}
            print("back   the great trees, %.0f%% of the room" % (100 * float((fb[..., 3] > 128).mean())))
            del fb
        else:
            cut_pieces(np.zeros((1, 1, 4), np.uint8), "back_far", p["build"])      # clears an older build's pieces
            if os.path.exists(out("back_far.png")):
                os.remove(out("back_far.png"))
        del greats
        hollows = [] if art.get("no_hollows") else hollow_backs(g, raw_path("rock"), float(bb.get("hollow_shade", 0.0)), W, H, bh, air)
        if hollows:
            print("back   shadowed rock set behind %d holes she slides through" % len(hollows))
            slender = (slender or []) + hollows
        if slender is not None:
            back_u8 = lay_trees(slender, W, H, bb["blur"]["back"], bh, air)
        del slender
    else:
        # a biome with no trees behind its ledges (Summer: its ledges are slabs hanging in the air) still has holes she
        # slides through: left out, Summer's leaning stone hung in the sky over its hole (its first room, 2026-11-14)
        hollows = [] if art.get("no_hollows", bb.get("no_hollows")) else hollow_backs(g, raw_path("rock"), float(bb.get("hollow_shade", 0.0)), W, H, bh, air)
        if hollows:
            print("back   shadowed rock set behind %d holes she slides through" % len(hollows))
            back_u8 = lay_trees(hollows, W, H, bb["blur"]["back"], bh, air)
    if back_arr is not None:
        b = np.asarray(blur(unpremul(back_arr), bb["blur"]["back"])).astype(np.float32)
        b[..., :3] = b[..., :3] * (1 - bh) + air * bh
        back_u8 = b.astype(np.uint8)
        del b, back_arr
    if back_u8 is not None:
        Image.fromarray(back_u8, "RGBA").save(out("back.png"))
        man["layers"]["back"] = {"file": "back.png", "size": [W, H], "pieces": cut_pieces(back_u8, "back", p["build"])}
        print("back   what stands behind the play plane, %.0f%% covered" % (100 * float((back_u8[..., 3] > 128).mean())))
        del back_u8
    else:
        cut_pieces(np.zeros((1, 1, 4), np.uint8), "back", p["build"])
        if os.path.exists(out("back.png")):
            os.remove(out("back.png"))

    # the play plane: every picture joined; rock filled in where none was painted; then every top moved onto its
    # line and every lip onto its end (the jam did those two as a separate step on each raw painting)
    tl = tiles(g)
    missing = [t["name"] for t in tl if not os.path.exists(os.path.join(p["raw"], t["name"] + ".png"))]
    if missing:
        sys.exit("not painted yet: " + ", ".join(missing))
    # A picture whose open air came back as a soft wash and not clear (a white haze round every bough and along the
    # ground: the long Spring room's last picture, first try). 14.7% of that picture was half-clear; of the 29 good
    # ones painted by then, 2.3% at the most. Such a picture is painted again, not cleaned.
    matte_bad = 0
    for t in tl:
        al = np.asarray(raw(t["name"]).convert("RGBA"))[..., 3]
        t["half_clear"] = round(float(((al > 30) & (al < 225)).mean()), 4)
        if t["half_clear"] > 0.05:
            matte_bad += 1
            print("  FAIL %s: %.1f%% of the picture is half-clear (the line is 5%%): its open air is a haze. Paint it again" % (
                t["name"], t["half_clear"] * 100))
    man["matte_off"] = matte_bad
    near = np.zeros((H, W), bool)
    for y_n, row_n in enumerate(g):
        for x_n, ch_n in enumerate(row_n):
            if ch_n in "#<>":
                near[y_n * CELL:(y_n + 1) * CELL, x_n * CELL:(x_n + 1) * CELL] = True
            elif ch_n == "-":
                near[y_n * CELL:y_n * CELL + 26, x_n * CELL:(x_n + 1) * CELL] = True
    near_in = near.copy()
    # under a bough, down to 40 px below its block, the painted picture wins as inside rock: what hangs from it (flowers,
    # moss, its ragged underside) was cut flat where a picture over the bough met one clear there (2026-11-27, Justin, of
    # spring_02's last bough: "graphical artifact here underneath the platform")
    for y_n, row_n in enumerate(g):
        for x_n, ch_n in enumerate(row_n):
            if ch_n == "-":
                near_in[y_n * CELL + 26:(y_n + 1) * CELL + 40, x_n * CELL:(x_n + 1) * CELL] = True
    near = ndimage.binary_dilation(near, iterations=10)
    over_top = np.zeros((H, W), bool)                 # the 3 blocks of air over every standing top: where join_plane's seam works
    for y_n, row_n in enumerate(g):
        for x_n, ch_n in enumerate(row_n):
            if ch_n in "#-<>" and y_n > 0 and g[y_n - 1][x_n] not in "#-<>":
                over_top[max(0, y_n * CELL - 180):y_n * CELL + 30, x_n * CELL:(x_n + 1) * CELL] = True
    # (2026-11-29, with ease_tops: Summer) each picture is fitted as if what lies on the ground were not there, as the whole is below:
    # with a log for ground, the earth under it was pulled up into a square block, and the grass beside it was torn
    g_each = g
    if EASE_TOPS:
        lies = {(x, y) for v in props_all.values() if v.get("kind") == "lies" for x in range(v["cells"][0], v["cells"][2]) for y in range(v["cells"][1], v["cells"][3])}
        g_each = ["".join("." if (x, y) in lies else ch for x, ch in enumerate(row)) for y, row in enumerate(g)]
    plane, held = join_plane(tl, lambda n: clean(raw(n)), W, H, (near_in, near, over_top),
                             lambda t, im: im if art.get("on_lines") else ceil_fit(t, im, g_each, bool(bb.get("fit_ceilings")) or t["name"] in art.get("fit_ceiling_tiles", [])),
                             keep_bank_growth=art.get("keep_bank_growth", False))
    del near, near_in, over_top
    sums = np.zeros(4, np.float64)
    for ya in range(0, H, BAND):
        sums += plane[ya:ya + BAND].sum(axis=(0, 1), dtype=np.float64)
    tone = (sums[:3] / max(1e-6, float(sums[3]))).astype(np.float32)
    pa = to_bytes(plane)
    del plane
    # A thing lying on the ground (a prop of kind "lies": a fallen log one block high) is one painting of its own,
    # left out of the room's pictures and laid over its blocks here. The ground is fitted as if the thing were not
    # there. Painted into the room's picture, Summer's first log came 307 px long over a block of 180, and the fit of
    # its top lifted only the columns over its block: the middle of the log stood 60 px above its ends over a band of
    # stretched grass (Justin, 2026-11-15: "this part isn't right").
    lying = {k: v for k, v in props_all.items() if v.get("kind") == "lies"}
    lie_cells = {(x, y) for v in lying.values() for x in range(v["cells"][0], v["cells"][2]) for y in range(v["cells"][1], v["cells"][3])}
    g_fit = ["".join("." if (x, y) in lie_cells else ch for x, ch in enumerate(row)) for y, row in enumerate(g)]
    pa = fit_plane(pa, g_fit)
    faces = settle_faces(pa, g_fit)
    if faces:
        print("  shaft faces moved onto their lines: " + "; ".join(faces))
    shelves = settle_shelves(pa, g_fit)
    if shelves:
        print("  shelves joined to a wall moved onto their bars: " + "; ".join(shelves))
        pa = fit_plane(pa, g_fit)             # again, for their ends: a lip is fitted along a top that is on its line
    if art.get("trim_lips"):
        trim_lips(pa, g_fit)
    # a room painted whole may say "fill_rock": false: a friend's room paints its pillars in their own shapes (an
    # hourglass), and the fill squared each one off to its cells in tan rock (2026-11-26, Justin, in Nubbin's room: "i
    # can see the square background for the platforms here")
    if art.get("fill_rock", True):
        grow_rock(pa, held, g_fit)
    filled = fill_rock(pa, held, g_fit, raw_path("rock"), tone * 0.92) if art.get("fill_rock", True) else 0.0
    del held
    man["lying"] = []
    rails = []                                   # (xa, xb, ya, yb): what stands above a lying thing's deck
    # the updraughts (the map's U): one box for each block of them, for the scene to fill with rising leaves
    man["updrafts"] = []
    seen_u = set()
    for yu, row_u in enumerate(g):
        for xu, ch_u in enumerate(row_u):
            if ch_u != "U" or (xu, yu) in seen_u:
                continue
            xe = xu
            while xe < len(row_u) and row_u[xe] == "U":
                xe += 1
            ye = yu
            while ye < len(g) and all(g[ye][q] == "U" for q in range(xu, xe)):
                seen_u.update((q, ye) for q in range(xu, xe))
                ye += 1
            man["updrafts"].append([xu * CELL, yu * CELL, (xe - xu) * CELL, (ye - yu) * CELL])
    for name, pr in lying.items():
        pf = raw_path("prop_%s" % (pr.get("kit") or pr.get("paint", name)))
        if not os.path.exists(pf):
            print("prop %s: not painted yet" % name)
            continue
        c0x, c0y, c1x, c1y = pr["cells"]
        ol, ot, orr, ob = pr.get("over", [10, 3, 10, 10])
        arr2 = np.asarray(clean(Image.open(pf))).copy()
        arr2[..., 3] = (np.clip((arr2[..., 3].astype(np.float32) - 150) / 60, 0, 1) * 255).astype(np.uint8)   # solid paint only
        im = Image.fromarray(arr2, "RGBA")
        im = im.crop(im.getbbox())
        if pr.get("flip"):
            im = im.transpose(Image.FLIP_LEFT_RIGHT)
        size = ((c1x - c0x) * CELL + ol + orr, (c1y - c0y) * CELL + ot + ob)
        x0, y0 = c0x * CELL - ol, c0y * CELL - ot
        if pr.get("deck"):
            # a thing with a flat top to stand on and more above or below it (Autumn's rope bridge with its posts and
            # hand rope, a shelf fungus with its body): it keeps its own shape, sized by its length alone, and is set
            # so that its deck (the first row from the top painted across nine tenths of its widest row) lies on the cells' top.
            # What is above the deck is not ground: the checks of the tops and lips do not read it.
            cov = (np.asarray(im)[..., 3] > 128).mean(axis=1)
            deck = int(np.argmax(cov >= 0.9 * cov.max()))          # 0.6 of the length took the bridge's hand rope, level at its middle, for the deck
            k_s = size[0] / float(im.width)
            size = (size[0], max(1, int(round(im.height * k_s))))
            up = int(round(deck * k_s))
            y0 = c0y * CELL - ot - up
            if up > 0:
                rails.append((x0, x0 + size[0], y0, c0y * CELL - ot))
            print("prop %s: its deck is %d px below its top" % (name, up))
        src = np.asarray(im.resize(size, Image.LANCZOS)).astype(np.float32)
        ya, yb, xa2, xb2 = max(0, y0), min(H, y0 + size[1]), max(0, x0), min(W, x0 + size[0])
        src = src[ya - y0:yb - y0, xa2 - x0:xb2 - x0]
        dst = pa[ya:yb, xa2:xb2].astype(np.float32)
        k_l = src[..., 3:4] / 255.0
        dst[..., :3] = src[..., :3] * k_l + dst[..., :3] * (1 - k_l)
        dst[..., 3:4] = np.maximum(dst[..., 3:4], src[..., 3:4])
        pa[ya:yb, xa2:xb2] = np.clip(dst, 0, 255).astype(np.uint8)
        man["lying"].append({"name": name, "pos": [x0, y0], "size": list(size), "cells": list(pr["cells"])})
        print("prop %s laid on the play plane over cols %d-%d rows %d-%d" % (name, c0x, c1x - 1, c0y, c1y - 1))
    # Nothing grows under the water (2026-11-26, Justin: "gotta fix the plants under water"): the play pictures paint a
    # pool's floor as a floor, ferns and daisies and all, and the water is laid behind them. In each cell of water the
    # paint is cleared but for the floor's moss (its last 14 px over a floor) and beside a bank, faded in over 12 px.
    n_wet = 0
    for y, row in enumerate(g):
        for x, ch in enumerate(row):
            if ch != "~":
                continue
            # faded, not cut: over 12 px down to the floor's moss and in from a bank (a hard cut showed as a straight
            # line through the water: Justin, "check all the rooms ... for the water lines")
            ys = np.arange(y * CELL, (y + 1) * CELL, dtype=np.float32) + 0.5
            xs = np.arange(x * CELL, (x + 1) * CELL, dtype=np.float32) + 0.5
            keep_y = np.zeros_like(ys)
            if y + 1 < len(g) and g[y + 1][x] == "#":
                keep_y = np.clip((ys - ((y + 1) * CELL - 26)) / 12.0, 0, 1)
            keep_x = np.zeros_like(xs)
            if x > 0 and row[x - 1] == "#":
                keep_x = np.maximum(keep_x, np.clip((x * CELL + 16 - xs) / 12.0, 0, 1))
            if x + 1 < len(row) and row[x + 1] == "#":
                keep_x = np.maximum(keep_x, np.clip((xs - ((x + 1) * CELL - 16)) / 12.0, 0, 1))
            keep = np.maximum(keep_y[:, None], keep_x[None, :])
            cell = pa[y * CELL:(y + 1) * CELL, x * CELL:(x + 1) * CELL]
            n_wet += int(((cell[..., 3] > 0) & (keep < 1)).sum())
            cell[..., 3] = (cell[..., 3] * keep).astype(np.uint8)
    if n_wet:
        print("water  %d px of paint cleared from under the water" % n_wet)
    apply_paint_patches("play", pa, art, p["raw"])
    if art.get("fit_undersides"):
        settle_undersides(pa, g)
    print("ghosts %d px of faint paint standing clear of any solid paint, and %d specks, cleared from the play plane" % clear_ghosts(pa))
    if art.get("painted_boughs"):
        set_painted_boughs(pa, room.surfaces(g), resolve(art["painted_boughs"]))
    if art.get("restore_tile_growth"):
        restore_tile_growth(pa, tl, raw, g, bool(bb.get("fit_ceilings")), resolve(art["restore_tile_growth"]))
    Image.fromarray(pa, "RGBA").save(out("play.png"))
    man["tiles"] = tl
    print("play   %dx%d joined from %d pictures; rock filled in over %.0f%% of the room" % (W, H, len(tl), filled * 100))

    # sway weight: nothing inside the collision moves; what grows out of it moves more the further out it reaches
    solid = np.zeros((H, W), bool)
    for y, row in enumerate(g):
        for x, ch in enumerate(row):
            if ch == "#":
                solid[y * CELL:(y + 1) * CELL, x * CELL:(x + 1) * CELL] = True
            elif ch == "-":
                solid[y * CELL:y * CELL + 26, x * CELL:(x + 1) * CELL] = True
            elif ch in "<>":            # a slope cell: solid under its line
                vv, uu = np.mgrid[0:CELL, 0:CELL]
                solid[y * CELL:(y + 1) * CELL, x * CELL:(x + 1) * CELL] = (vv > uu) if ch == ">" else (vv > CELL - uu)
    sway = near_dist(~solid, 75)
    np.subtract(sway, 5, out=sway)
    np.divide(sway, 70, out=sway)
    np.clip(sway, 0, 1, out=sway)
    np.multiply(sway, 255, out=sway)
    sway = sway.astype(np.uint8)
    del solid
    # only what is green sways (Justin, 2026-11-24: "make sure rocks aren't wobbling when you move by them like
    # vegitation does"): each separate thing standing more than 16 px out of the collision is measured, and a stone,
    # a mushroom or a root's end (under 30% green) gets no weight, nor does the paint within 20 px of it
    stands = (pa[..., 3] > 60) & (sway > 40)
    lab_s, n_s = ndimage.label(stands)
    if n_s and bb.get("sway_green_only"):
        idx = np.arange(1, n_s + 1)
        share = ndimage.sum(greenness(pa), lab_s, idx) / np.maximum(ndimage.sum(stands, lab_s, idx), 1)
        rigid = np.concatenate(([False], share < 0.3))[lab_s]
        n_rigid = int((share < 0.3).sum())
        if n_rigid:
            sway[ndimage.binary_dilation(rigid, iterations=20)] = 0
        print("sway   %d of %d things standing out of the ground are not green and do not sway" % (n_rigid, n_s))
        del rigid
    del stands, lab_s
    # a thing lying on the ground that says "still" does not sway (Justin, 2026-11-29: "the heystacks shouldn't wobble as you run past")
    for q in man["lying"]:
        if lying[q["name"]].get("still"):
            (sx, sy), (sw, sh) = q["pos"], q["size"]
            sway[max(0, sy - 20):sy + sh + 20, max(0, sx - 20):sx + sw + 20] = 0
    Image.fromarray(sway, "L").save(out("play_sway.png"))

    # glow: the painting's own small lights (bright, and green, cyan or gold), softened, laid back over it as light
    def glow_of(arr):
        rgb = arr[..., :3].astype(np.float32)
        r, gch, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
        v = rgb.max(axis=2)
        lit = np.clip((v - 195) / 50, 0, 1) * (arr[..., 3] > 180)
        tone = ((gch > r * 1.14) & (b > r * 0.9)).astype(np.float32)      # green-cyan glow; sunlit moss is yellow
        m = ndimage.gaussian_filter(lit * tone, 1.2)
        e = np.dstack([ndimage.gaussian_filter(rgb[..., c] * m, 7) for c in range(3)]) * 1.5
        return np.clip(e, 0, 255).astype(np.uint8), m
    more = {"sway": (sway, "L")}
    if bb["play_glow"]:                 # a block of columns at a time, each with what the softening reads beside it
        gl, share = np.zeros((H, W, 3), np.uint8), 0.0
        for xa, xb, ha, hb in blocks(W, 4096, 40):
            e_b, m_b = glow_of(pa[:, ha:hb])
            gl[:, xa:xb] = e_b[:, xa - ha:xb - ha]
            share += float(m_b[:, xa - ha:xb - ha].sum())
        Image.fromarray(gl, "RGB").save(out("play_glow.png"))
        more["glow"] = (gl, "RGB")
        print("play   glow sources %.2f%% of the plane" % (share / float(H * W) * 100))
    elif os.path.exists(out("play_glow.png")):      # a biome in daylight has no small lights of its own: no glow picture
        os.remove(out("play_glow.png"))
    play_pieces = cut_pieces(pa, "play", p["build"], pad=PIECE_PAD, more=more)
    print("play   cut into %d pieces for the scene" % len(play_pieces))
    del sway, more

    # check: every standing surface's painted top (from the layer's own transparency) against the collision line
    opaque = pa[..., 3] > 128
    for xa_r, xb_r, ya_r, yb_r in rails:        # posts and a hand rope are not ground
        opaque[max(0, ya_r):max(0, yb_r), max(0, xa_r):min(W, xb_r)] = False
    bad, surf = 0, room.surfaces(g)
    for s in surf:
        # the top is the first row painted across most of the span (lip): plants on the ground do not count. She
        # must not stand in the air: a top more than 5 px below its line fails; one up to 14 px above it passes
        # (her soles are in the moss).
        # And every stretch of it: read as one top, a top painted 60 px high over its first 1,300 px and 11 px high over
        # the rest was "11 px high" and passed (the short room's first top, sent to Justin like that). top_profile
        # reads it window by window, and the lowest and the highest window are both held to the line.
        off, missing = lip(opaque, s)
        prof = None
        if s["kind"] == "solid" and off != "skip":
            ceil_s = np.full(s["x"][1] - s["x"][0], s["y"] - 240.0, np.float32)
            for o in surf:
                if o is not s and o["y"] < s["y"] and o["x"][1] > s["x"][0] - CELL and o["x"][0] < s["x"][1] + CELL:
                    a_o, b_o = max(s["x"][0], o["x"][0] - CELL) - s["x"][0], min(s["x"][1], o["x"][1] + CELL) - s["x"][0]
                    ceil_s[a_o:b_o] = np.maximum(ceil_s[a_o:b_o], (o["y"] + CELL + s["y"]) / 2.0)
            prof = top_profile(opaque, s, ceil_s)
        if off is None or off == "skip":
            s.update(offset=None, missing=round(missing, 2))
            ok = off == "skip"
        else:
            s.update(offset=round(off, 1), missing=round(missing, 2))
            ok = -14 <= off <= 5
        if prof is not None:
            s.update(offset_from=round(float(prof.min()), 1), offset_to=round(float(prof.max()), 1))
            ok = ok and -15 <= float(prof.min()) and float(prof.max()) <= 6
        if all((c, s["y"] // CELL) in lie_cells for c in range(s["x"][0] // CELL, s["x"][1] // CELL)):
            s["bare"] = True            # the top of a thing lying on the ground: the scene grows no grass on it
        # nor on a floor that brambles lie on: gold grass and poppies grown over a pit's floor buried the bed of
        # brambles to its tips, and the pit read as a meadow (Summer's first room, 2026-11-15)
        row_s = s["y"] // CELL - 1
        cells_s = range(s["x"][0] // CELL, s["x"][1] // CELL)
        if row_s >= 0 and sum(g[row_s][c] in "^~p" for c in cells_s) >= 0.8 * len(cells_s):      # nor on a pool's bed (the swan mere, 2026-11-24)
            s["bare"] = True
        if s["y"] // CELL in art.get("bare_rows", []):      # a floor the room says is bare earth (Summer's threshing floor, 2026-11-29)
            s["bare"] = True
        bad += not ok
        print("  %s %-5s x %4d-%4d y %4d  painted top %s px%s, %d%% of span unpainted" % (
            "PASS" if ok else "FAIL", s["kind"], s["x"][0], s["x"][1], s["y"],
            "%+.0f" % s["offset"] if s["offset"] is not None else "none",
            (" (%+.0f to %+.0f along it)" % (s["offset_from"], s["offset_to"])) if prof is not None else "", round(s["missing"] * 100)))
    # walls she climbs: every sheer face three blocks tall or more, with open air beside it. The painted edge is
    # read row by row, from the open side, and its median is held to the collision line like a standing top.
    walls = []
    hh, ww = len(g), len(g[0])
    for x in range(ww):
        for side in (-1, 1):                       # the open air is on this side of column x
            nx = x + side
            if nx < 0 or nx >= ww:
                continue
            y = 0
            while y < hh:
                if not (g[y][x] == "#" and g[y][nx] not in "#<>"):
                    y += 1
                    continue
                y0 = y
                while y < hh and g[y][x] == "#" and g[y][nx] not in "#<>":
                    y += 1
                if y - y0 >= 3:
                    walls.append({"x": (x if side < 0 else x + 1) * CELL, "y": [y0 * CELL, y * CELL], "open": side})
    wall_bad = 0
    for wl in walls:
        offs = []
        for yy in range(wl["y"][0] + 20, wl["y"][1] - 20, 6):
            xx = wl["x"] - wl["open"] * 40          # start inside the wall, walk out into the air
            if xx < 0 or xx >= W or not opaque[yy, xx]:
                offs.append(None)
                continue
            while 0 < xx < W - 1 and opaque[yy, xx + wl["open"]]:
                xx += wl["open"]
            offs.append((xx - wl["x"]) * wl["open"])    # + is paint reaching out into the air
        found = [o for o in offs if o is not None]
        if len(found) < len(offs) * 0.6:
            wl.update(offset=None)
            ok = False
        else:
            wl.update(offset=round(float(np.median(found)), 1), ragged=round(float(np.percentile(found, 90) - np.percentile(found, 10)), 1))
            ok = abs(wl["offset"]) <= 16
        # only a shaft's faces must be true: a face five blocks tall or more with another facing it within six blocks
        wl["shaft"] = bool(wl["y"][1] - wl["y"][0] >= 5 * CELL and any(
            o is not wl and o["open"] == -wl["open"] and 0 < (o["x"] - wl["x"]) * wl["open"] <= 6 * CELL
            and min(o["y"][1], wl["y"][1]) - max(o["y"][0], wl["y"][0]) >= 3 * CELL for o in walls))
        wall_bad += (not ok) and wl["shaft"]
        print("  %s wall  x %5d y %4d-%4d open %s  painted face %s px out, ragged %s" % (
            ("PASS" if ok else "FAIL") if wl["shaft"] else ("ok  " if ok else "note"), wl["x"], wl["y"][0], wl["y"][1], "left" if wl["open"] < 0 else "right",
            "%+.0f" % wl["offset"] if wl["offset"] is not None else "none", wl.get("ragged", "-")))
    man["walls"] = walls
    man["walls_off"] = wall_bad
    # lips: each end of a standing surface that has open air beside it. The painted top must end where the solid
    # ground ends: reaching out over a pit she falls through painted ground, stopping short she stands on air.
    lips, lip_bad = ends(g), 0
    for e in lips:
        reach = lip_reach(opaque, e["x"], e["y"], e["open"], e["kind"])
        e["reach"] = None if reach is None else round(reach, 1)
        ok = lip_ok(reach, e["kind"])
        lip_bad += not ok
        print("  %s lip   x %5d y %4d open %s  the painted top reaches %s px past its end" % (
            "PASS" if ok else "FAIL", e["x"], e["y"], "left " if e["open"] < 0 else "right", "none" if reach is None else "%+.0f" % reach))
    man["lips"] = lips
    man["lips_off"] = lip_bad
    # low faces: a step one or two blocks high that she runs at (and vaults). Nothing is checked on them, but the
    # scene keeps her picture out of these too: a run frame's leading foot was drawn 15 px inside a root she was
    # about to vault.
    man["low_walls"] = low_faces(g)
    if not art.get("fill_rock", True):
        man["fill_rock"] = False             # the game does not fill its solid cells square either (painted_room.gd)
    # slopes: each diagonal run of > (down to the right) or < (down to the left). The painted surface is read column
    # by column (the first row painted, from above) and held to the line like a standing top: she slides on it.
    slopes, slope_bad = [], 0
    for d in (1, -1):
        sc = ">" if d > 0 else "<"
        for y in range(hh):
            for x in range(ww):
                if g[y][x] != sc or (y > 0 and 0 <= x - d < ww and g[y - 1][x - d] == sc):
                    continue
                n = 1
                while y + n < hh and 0 <= x + d * n < ww and g[y + n][x + d * n] == sc:
                    n += 1
                top = [(x if d > 0 else x + 1) * CELL, y * CELL]
                bottom = [(x + n if d > 0 else x + 1 - n) * CELL, (y + n) * CELL]
                s_cols = np.arange(min(top[0], bottom[0]), max(top[0], bottom[0]))
                s_line = (top[1] + np.abs(s_cols + (0.5 if d > 0 else -0.5) - top[0])).astype(np.float32)
                s_prof = slope_profile(opaque, s_cols, s_line)
                offs = [] if s_prof is None else [float(v) for v in s_prof[12:-12:6]]
                sl = {"top": top, "bottom": bottom, "dir": d}
                if len(offs) < 0.6 * max(1, (n * CELL - 24) // 6):
                    sl["offset"] = None
                    ok = False
                else:
                    sl["offset"] = round(float(np.median(offs)), 1)
                    sl["rough"] = round(float(np.percentile(offs, 90) - np.percentile(offs, 10)), 1)
                    ok = -14 <= sl["offset"] <= 6 and sl["rough"] <= 26
                slope_bad += not ok
                slopes.append(sl)
                print("  %s slope x %5d-%5d y %4d-%4d  painted surface %s px off its line, rough %s" % (
                    "PASS" if ok else "FAIL", min(top[0], bottom[0]), max(top[0], bottom[0]), top[1], bottom[1],
                    "%+.0f" % sl["offset"] if sl["offset"] is not None else "none", sl.get("rough", "-")))
    man["slopes"] = slopes
    man["slopes_off"] = slope_bad

    # brambles: one painting, fitted over each run of adjacent B columns with a little overhang and cut a column to a
    # piece. Pieces are numbered from the left across every run, the order she cuts them in.
    man["brambles"] = []
    bf = raw_path("brambles")
    cells = [(x, y) for y, row in enumerate(g) for x, ch in enumerate(row) if ch == "B"]
    if cells and os.path.exists(bf):
        whole_b = clean(Image.open(bf))
        whole_b = whole_b.crop(whole_b.getbbox())
        xs_b = sorted({c[0] for c in cells})
        runs_b = []
        for x in xs_b:
            if runs_b and x == runs_b[-1][-1] + 1:
                runs_b[-1].append(x)
            else:
                runs_b.append([x])
        over = 22
        for run_b in runs_b:
            bx0, bx1 = run_b[0], run_b[-1] + 1
            by0 = min(c[1] for c in cells if c[0] in run_b)
            by1 = max(c[1] for c in cells if c[0] in run_b) + 1
            size = ((bx1 - bx0) * CELL + 2 * over, (by1 - by0) * CELL + over)
            im = whole_b
            if bx1 - bx0 < 3:                   # a narrow run: the middle of the painting, not all of it squeezed
                keep_w = round(im.width * (bx1 - bx0 + 0.6) / 3.6)
                im = im.crop(((im.width - keep_w) // 2, 0, (im.width + keep_w) // 2, im.height))
            im = im.resize(size, Image.LANCZOS)
            arr = np.asarray(im)
            for n, cx in enumerate(range(bx0, bx1)):
                a0 = 0 if n == 0 else over + n * CELL - 14          # pieces overlap a little so no seam shows
                a1 = size[0] if cx == bx1 - 1 else over + (n + 1) * CELL + 14
                piece = arr[:, a0:a1].copy()
                ramp = np.ones(a1 - a0, np.float32)
                if n > 0:
                    ramp[:28] = np.linspace(0, 1, 28)
                if cx < bx1 - 1:
                    ramp[-28:] = np.linspace(1, 0, 28)
                piece[..., 3] = (piece[..., 3] * ramp[None, :]).astype(np.uint8)
                k_b = len(man["brambles"])
                Image.fromarray(piece, "RGBA").save(out("bramble_%d.png" % k_b))
                man["brambles"].append({"file": "bramble_%d.png" % k_b, "col": cx, "pos": [bx0 * CELL - over + a0, by0 * CELL - over],
                                        "size": [a1 - a0, size[1]]})
        print("brambles %d pieces in %d places" % (len(man["brambles"]), len(runs_b)))

    # thorns: one painting of a bed of thorns, laid along every run of ^ cells: drawn to stand a little taller than a
    # block, repeated (every other copy mirrored) and cut to the run's length, its ends faded
    man["thorns"] = []
    tf = raw_path("thorns")
    if os.path.exists(tf):
        bed = np.asarray(Image.open(tf).convert("RGBA")).copy()
        bed[..., 3] = (np.clip((bed[..., 3].astype(np.float32) - 110) / 90, 0, 1) * 255).astype(np.uint8)   # solid paint only
        bed_im = Image.fromarray(bed, "RGBA")
        bed_im = bed_im.crop(bed_im.getbbox())
        tall = 84
        bed_im = bed_im.resize((max(8, round(bed_im.width * tall / bed_im.height)), tall), Image.LANCZOS)
        for y, row in enumerate(g):
            x = 0
            while x < len(row):
                if row[x] != "^":
                    x += 1
                    continue
                x0 = x
                while x < len(row) and row[x] == "^":
                    x += 1
                wide = (x - x0) * CELL
                replacement = art.get("thorn_paint", {}).get("%d,%d" % (x0, y))
                if replacement:
                    image = Image.open(os.path.join(p["raw"], replacement["file"]))
                    file = "thorns_%d.png" % len(man["thorns"])
                    dx, dy = replacement["offset"]
                    image.save(out(file))
                    man["thorns"].append({"file": file, "pos": [x0 * CELL + dx, y * CELL + dy], "size": list(image.size)})
                    continue
                strip = Image.new("RGBA", (wide, tall), (0, 0, 0, 0))
                at, n = -((x0 * 37) % 90), 0             # each run starts at a different place in the painting
                while at < wide:
                    piece = bed_im if n % 2 == 0 else bed_im.transpose(Image.FLIP_LEFT_RIGHT)
                    strip.alpha_composite(piece, (max(at, 0), 0), (max(-at, 0), 0, min(piece.width, wide - at), tall))
                    at += piece.width - 6
                    n += 1
                arr3 = np.asarray(strip).copy()
                ramp = np.ones(wide, np.float32)
                ramp[:14] = np.linspace(0, 1, 14)
                ramp[-14:] = np.linspace(1, 0, 14)
                arr3[..., 3] = (arr3[..., 3] * ramp[None, :]).astype(np.uint8)
                k_t = len(man["thorns"])
                Image.fromarray(arr3, "RGBA").save(out("thorns_%d.png" % k_t))
                man["thorns"].append({"file": "thorns_%d.png" % k_t, "pos": [x0 * CELL, (y + 1) * CELL - tall], "size": [wide, tall]})
        print("thorns %d beds" % len(man["thorns"]))

    # water: one painting of still water seen from the side, laid in every block of ~ cells (2026-11-24, under the
    # roots): its painted surface on the top of the block's first row, repeated (every other copy mirrored) to its width
    man["water"] = []
    wf = raw_path("water")
    if os.path.exists(wf):
        wat = np.asarray(Image.open(wf).convert("RGBA")).copy()
        wat[..., 3] = (np.clip((wat[..., 3].astype(np.float32) - 110) / 90, 0, 1) * 255).astype(np.uint8)
        wat_im = Image.fromarray(wat, "RGBA")
        wat_im = wat_im.crop(wat_im.getbbox())
        done_w = set()
        g_wet = [row.replace("p", "~") if "~" in row else row for row in g]      # a lily pad lies on the water: it does not part the pool
        for y, row in enumerate(g_wet):
            x = 0
            while x < len(row):
                if row[x] != "~" or (x, y) in done_w:
                    x += 1
                    continue
                x0 = x
                while x < len(row) and row[x] == "~":
                    x += 1
                y1 = y
                while y1 < len(g) and g_wet[y1][x0] == "~":
                    done_w.update((q, y1) for q in range(x0, x))
                    y1 += 1
                wide, tall = (x - x0) * CELL + 80, (y1 - y) * CELL - 2
                tile = wat_im.resize((max(8, round(wat_im.width * tall / wat_im.height)), tall), Image.LANCZOS)
                strip = Image.new("RGBA", (wide, tall), (0, 0, 0, 0))
                at, n = 0, 0
                while at < wide:
                    piece = tile if n % 2 == 0 else tile.transpose(Image.FLIP_LEFT_RIGHT)
                    strip.alpha_composite(piece, (at, 0), (0, 0, min(piece.width, wide - at), tall))
                    at += piece.width
                    n += 1
                k_w = len(man["water"])
                strip.save(out("water_%d.png" % k_w))
                man["water"].append({"file": "water_%d.png" % k_w, "pos": [x0 * CELL - 40, y * CELL + 2], "size": [wide, tall], "top": 10, "bank": 40})     # top: the still surface, px under the picture's top (the shader moves it); bank: px of it behind each bank
        print("water  %d pools" % len(man["water"]))

    # props: each one painting, fitted over its cells with the overhang it asks for (left, top, right, bottom px)
    man["props"] = []
    for name, pr in props_all.items():
        pr = prop_of(bio, pr)
        if pr.get("kind") == "lies":        # laid on the play plane already
            continue
        pf = raw_path("prop_%s" % (pr.get("kit") or pr.get("paint", name)))     # "kit": the biome's painting; "paint": another prop's
        if not os.path.exists(pf):
            print("prop %s: not painted yet" % name)
            continue
        c0x, c0y, c1x, c1y = pr["cells"]
        ol, ot, orr, ob = pr.get("over", [20, 0, 20, 10])
        im = clean(Image.open(pf))
        if pr.get("solid"):                 # only solid paint: a soft grey haze round a glowing bud would lie over the level
            arr2 = np.asarray(im).copy()
            arr2[..., 3] = (np.clip((arr2[..., 3].astype(np.float32) - 150) / 60, 0, 1) * 255).astype(np.uint8)
            im = Image.fromarray(arr2, "RGBA")
        im = im.crop(im.getbbox())
        size = ((c1x - c0x) * CELL + ol + orr, (c1y - c0y) * CELL + ot + ob)
        at = [c0x * CELL - ol, c0y * CELL - ot]
        if pr.get("keep_shape"):            # fitted by its height alone, centred on its cells (a vine must not be squashed)
            wide = max(8, round(im.width * size[1] / im.height))
            at[0] = round((c0x + c1x) * CELL / 2 - wide / 2)
            size = (wide, size[1])
        im = im.resize(size, Image.LANCZOS)
        up = int(pr.get("up", 0)) if pr.get("kind") == "vine" else 0
        if up > 0:
            # the vine's picture runs on above its marked top: its own middle stretch (not its cut top, not the tassel
            # it ends in) is repeated upward, every other copy turned about, each melted into the next over 30 px
            va = np.asarray(im).astype(np.float32)
            mid = va[int(size[1] * 0.08):int(size[1] * 0.70)]
            ext = np.zeros((up + 30, size[0], 4), np.float32)
            y_e, n_e = up + 30, 0
            while y_e > 0:
                piece = mid[:, ::-1] if n_e % 2 else mid
                hgt = min(len(piece), y_e)
                ramp = np.ones(hgt, np.float32)
                ramp[-30:] = np.linspace(1, 0, 30)[-min(30, hgt):] if n_e else 1.0
                seg = piece[len(piece) - hgt:]
                dst = ext[y_e - hgt:y_e]
                k_e = (seg[..., 3:4] / 255.0) * ramp[:, None, None]
                dst[..., :3] = seg[..., :3] * k_e + dst[..., :3] * (1 - k_e)
                dst[..., 3:4] = np.maximum(dst[..., 3:4], seg[..., 3:4] * ramp[:, None, None])
                if hgt <= 60:                    # what is left is too short to hold another copy
                    break
                y_e -= hgt - 30
                n_e += 1
            whole_v = np.zeros((up + size[1], size[0], 4), np.float32)
            whole_v[:up + 30] = ext
            low = va.copy()
            k_v = low[:30, :, 3:4] / 255.0 * np.linspace(0, 1, 30, dtype=np.float32)[:, None, None]
            whole_v[up:up + 30, :, :3] = low[:30, :, :3] * k_v + whole_v[up:up + 30, :, :3] * (1 - k_v)
            whole_v[up:up + 30, :, 3:4] = np.maximum(whole_v[up:up + 30, :, 3:4] * (1 - k_v), low[:30, :, 3:4] * np.linspace(0, 1, 30, dtype=np.float32)[:, None, None])
            whole_v[up + 30:] = low[30:]
            im = Image.fromarray(np.clip(whole_v, 0, 255).astype(np.uint8), "RGBA")
            if art.get("finish_vine_tips") and os.path.normpath(pf) == resolve("levels/kits/spring/raw/prop_vine.png"):
                im = finish_spring_vine_tip(im)
            at[1] -= up
            size = (size[0], size[1] + up)
        im.save(out("prop_%s.png" % name))
        man["props"].append({"name": name, "file": "prop_%s.png" % name, "pos": at, "size": list(size),
                             "cells": list(pr["cells"]), "kind": pr.get("kind", ""), "up": up})
        print("prop %s over cols %d-%d rows %d-%d" % (name, c0x, c1x - 1, c0y, c1y - 1))

    # the plant kit: one painting of separate plants in a row. Only solid paint counts (the painter's soft grey haze
    # round a glowing flower would join one plant to the next and lie over the level as fog); each plant is the
    # solid paint whose columns hang together. What glows in it (bright paint) is kept as a second, blurred picture
    # for the scene to add as light.
    man["plants"] = []
    # the grass kit: one painting of three bands, one above another (flowers in grass, grass alone, a low band),
    # each cut out whole from its top to its straight bottom line. The scene lays them unbroken along every top.
    man["grass"] = {}
    gf = raw_path("grass")
    grass_bad = 0
    if bio.get("grass_kit") and os.path.exists(gf):
        gk = np.asarray(Image.open(gf).convert("RGBA")).copy()
        solid_g = gk[..., 3] > 150
        gk[..., 3] = (np.clip((gk[..., 3].astype(np.float32) - 150) / 60, 0, 1) * 255).astype(np.uint8)   # solid paint only
        rows = solid_g.mean(axis=1)
        runs, r0 = [], None
        for y_g in range(len(rows) + 1):
            on = y_g < len(rows) and rows[y_g] > 0.02
            if on and r0 is None:
                r0 = y_g
            elif not on and r0 is not None:
                if y_g - r0 >= 24:
                    runs.append((r0, y_g))
                r0 = None
        if len(runs) != 3:
            grass_bad = 1
            print("  FAIL grass kit: %d bands found in the painting, 3 wanted (flowers, blades, low): paint it again" % len(runs))
        else:
            for name_g, (ra, rb) in zip(("flowers", "blades", "low"), runs):
                full = [y_g for y_g in range(ra, rb) if rows[y_g] >= 0.5]      # its bottom line: the last row painted across
                rb2 = (full[-1] + 1) if full else rb
                cols_g = np.nonzero(solid_g[ra:rb2].any(axis=0))[0]
                band = gk[ra:rb2, cols_g[0]:cols_g[-1] + 1]
                Image.fromarray(band, "RGBA").save(out("grass_%s.png" % name_g))
                through = 1.0 - float((band[band.shape[0] // 2:, :, 3] > 128).mean())     # how much air shows in its lower half
                man["grass"][name_g] = {"file": "grass_%s.png" % name_g, "size": [band.shape[1], band.shape[0]]}
                print("grass  %-7s %dx%d, %.0f%% of its lower half is clear" % (name_g, band.shape[1], band.shape[0], through * 100))
    # the larger growth: one painting of bands, however many it holds; each is a kind the scene may set in a patch
    gt = raw_path("grass_tall")
    if man["grass"] and bio.get("grass_tall_kit") and os.path.exists(gt):
        tk = np.asarray(Image.open(gt).convert("RGBA")).copy()
        solid_t = tk[..., 3] > 150
        tk[..., 3] = (np.clip((tk[..., 3].astype(np.float32) - 150) / 60, 0, 1) * 255).astype(np.uint8)
        rows_t = solid_t.mean(axis=1)
        runs_t, r0 = [], None
        for y_t in range(len(rows_t) + 1):
            on = y_t < len(rows_t) and rows_t[y_t] > 0.02
            if on and r0 is None:
                r0 = y_t
            elif not on and r0 is not None:
                if y_t - r0 >= 60:
                    runs_t.append((r0, y_t))
                r0 = None
        man["grass"]["big"] = []
        for n_t, (ra, rb) in enumerate(runs_t):
            full = [y_t for y_t in range(ra, rb) if rows_t[y_t] >= 0.5]
            rb2 = (full[-1] + 1) if full else rb
            cols_t = np.nonzero(solid_t[ra:rb2].any(axis=0))[0]
            band = tk[ra:rb2, cols_t[0]:cols_t[-1] + 1]
            Image.fromarray(band, "RGBA").save(out("grass_big_%d.png" % n_t))
            man["grass"]["big"].append({"file": "grass_big_%d.png" % n_t, "size": [band.shape[1], band.shape[0]]})
            print("grass  big %d   %dx%d" % (n_t, band.shape[1], band.shape[0]))
        if not runs_t:
            grass_bad = 1
            print("  FAIL larger growth: no band found in the painting: paint it again")
    man["grass_off"] = grass_bad

    kf = raw_path("plants_kit")
    if art.get("plants") and bb["plant_kit"] and os.path.exists(kf):
        from scipy import ndimage
        kit = np.asarray(Image.open(kf).convert("RGBA")).copy()
        solid = kit[..., 3] > 150
        kit[..., 3] = (np.clip((kit[..., 3].astype(np.float32) - 150) / 60, 0, 1) * 255).astype(np.uint8)
        # neighbours' leaves overlap sideways without touching: a plant is one connected mass of solid paint, with
        # any small loose bits (a berry, a drop) that lie within a few pixels of it
        lab, n_lab = ndimage.label(solid)
        sizes = ndimage.sum(np.ones_like(lab), lab, range(1, n_lab + 1))
        objs = ndimage.find_objects(lab)
        big = sorted([q + 1 for q, sz in enumerate(sizes) if sz > 0.01 * solid.sum()], key=lambda q: objs[q - 1][1].start)
        _, (ny, nx) = ndimage.distance_transform_edt(~np.isin(lab, big), return_indices=True)
        owner = lab[ny, nx]                                  # the nearest plant to every pixel
        near = ndimage.binary_dilation(np.isin(lab, big), iterations=12)
        for n, q in enumerate(big):
            mine = (owner == q) & near & (kit[..., 3] > 0)
            ys, xs = np.nonzero(mine)
            piece = kit[ys.min():ys.max() + 1, xs.min():xs.max() + 1].copy()
            piece[..., 3] = np.where(mine[ys.min():ys.max() + 1, xs.min():xs.max() + 1], piece[..., 3], 0)
            Image.fromarray(piece, "RGBA").save(out("plant_%d.png" % n))
            rgb = piece[..., :3].astype(np.float32) / 255
            lum = rgb @ np.array([0.299, 0.587, 0.114], np.float32)
            lit = np.clip((lum - 0.60) / 0.25, 0, 1) * (piece[..., 3] / 255.0)
            has_glow = bool(bb["plant_glow"] and lit.sum() > 0.004 * (piece[..., 3] > 128).sum())
            if has_glow:
                g = ndimage.gaussian_filter(lit, 7)
                tone = np.stack([ndimage.gaussian_filter(rgb[..., c] * lit, 7) for c in range(3)], axis=2) / np.maximum(g, 1e-3)[..., None]
                Image.fromarray(np.dstack([np.clip(tone, 0, 1) * 255, np.clip(g * 1.6, 0, 1) * 255]).astype(np.uint8), "RGBA").save(out("plant_%d_glow.png" % n))
            man["plants"].append({"file": "plant_%d.png" % n, "size": [piece.shape[1], piece.shape[0]],
                                  "glow": "plant_%d_glow.png" % n if has_glow else ""})
        print("plants %d pieces from the kit, %d of them glow" % (len(man["plants"]), sum(1 for q in man["plants"] if q["glow"])))

    man["surfaces"] = surf
    if "grass_accents" in art:
        man["grass_accents"] = read_grass_accents(resolve(art["grass_accents"]), surf, man["grass"])
    man["biome"] = bio["name"]
    man["look"] = dict(bio["look"], **art.get("look", {}))     # every tint, haze, light and drifting thing the scene adds; a room may change its own
    if "grass_ledge_scale" in art:
        man["look"]["grass"]["ledge_scale"] = art["grass_ledge_scale"]
    man["actors"] = [dict(q, set=resolve(q["set"]).replace("\\", "/")) for q in art.get("actors", [])]   # a painted enemy's own frames, standing in the room
    man["run_speed"] = run_speed(art)
    shutil.copyfile(p["txt"], out("map.txt"))
    man["run"] = copy_run(art, W, out("run.json"))
    man["surfaces_off"] = bad
    man["layers"]["play"] = {"file": "play.png", "sway": "play_sway.png", "glow": "play_glow.png" if bb["play_glow"] else "",
                             "size": [W, H], "pieces": play_pieces}
    if art.get("compact_textures"):
        man["compact_textures"] = compact_textures(p["build"], man["layers"])
    man["peak_memory_gb"] = round(peak_memory(), 2)
    json.dump(man, open(out("manifest.json"), "w"), indent=1)
    print("the build held %.1f GB at the most" % man["peak_memory_gb"])
    print("%d of %d surfaces off, %d of %d lips off, %d of %d shaft faces off; %s" % (
        bad, len(surf), lip_bad, len(lips), wall_bad, sum(1 for wl in walls if wl["shaft"]), out("manifest.json")))
    return bad == 0 and wall_bad == 0 and lip_bad == 0 and grass_bad == 0 and matte_bad == 0


if __name__ == "__main__":
    a = sys.argv[1:]
    only = None
    if "--only" in a:
        only = a[a.index("--only") + 1].split(",")
        del a[a.index("--only"):a.index("--only") + 2]
    if len(a) == 2 and a[0] == "prompts":
        prompts(a[1])
    elif len(a) == 2 and a[0] == "cost":
        cost(a[1])
    elif len(a) == 2 and a[0] == "paint":
        paint(a[1], only=only)
    elif len(a) == 2 and a[0] == "settle":
        settle(a[1])
    elif len(a) == 2 and a[0] == "refit":
        print("the build now moves every top onto its line and every lip onto its end itself: building")
        sys.exit(0 if build(a[1]) else 1)
    elif len(a) == 2 and a[0] == "retry":
        sys.exit(0 if retry(a[1]) else 1)
    elif len(a) == 2 and a[0] == "build":
        sys.exit(0 if build(a[1]) else 1)
    elif len(a) == 2 and a[0] == "lows":
        lows(a[1])
    else:
        sys.exit(__doc__)
