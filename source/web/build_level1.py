"""Build the 540p Spring campaign, or use --legacy for the original single-pack export.

  python web/build_level1.py stages a fresh project and publishes the room-streamed game to web/level1-site.
  --biome summer builds the Summer walk instead (web/summer/build.py): --out <new folder> to try it, or --publish.
  The --legacy export below uses web/level1-src and produces a single full-resolution pack.

The link plays the tutorial, then the Spring walk to the boss and the border (floors/web.txt, written into the copy
from floors/spring_walk.txt); <link>?level=<name> plays one level (levels/<name>.txt); <link>?rival=1 or 2 (or
?level=rival) starts the walk at the rival's fight on level 4 (1 spring_04, 2 b1_ledges).
The greybox itself is not touched: the path changes are made to the copy only. Served by Tailscale Funnel at
https://justins-work.tail6a925d.ts.net/little-flame/ (tailscale funnel --bg --set-path=/little-flame <site>).
"""
import json, os, shutil, subprocess, sys
from pathlib import Path

if __name__ == "__main__" and "--legacy" not in sys.argv:
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    if "--biome" in sys.argv:
        from web.summer.build import main
    else:
        from web.spring.build import main
    main()
    sys.exit(0)

W = os.path.dirname(os.path.abspath(__file__))
GAME = os.path.dirname(W)
GB = os.path.join(GAME, "greybox")
SRC = os.path.join(W, "level1-src")
SITE = os.path.join(W, "level1-site")
GODOT = os.path.expandvars(r"%USERPROFILE%\tools\godot\Godot_v4.7.2-stable_win64_console.exe")
ENEMIES = ["shade_small", "shade_great", "blossom_moth", "briar_hedgehog", "thorn_toad", "looper", "seed_spitter", "blowball", "shade_drift", "briar_swans"]


def unused_room_masters(build, animation):
    """painted_room.gd draws each of these layers from its tiles when they exist."""
    manifest = json.loads((build / "manifest.json").read_text(encoding="utf-8"))
    masters = set()
    for name in ("back_far", "back", "play"):
        layer = manifest["layers"].get(name, {})
        keys = ("file", "sway") if name == "play" else ("file",)
        pieces = layer.get("pieces")
        if not pieces or not all(p.get(k) and (build / p[k]).is_file() for p in pieces for k in keys):
            continue
        # Remove only the superseded references from this in-memory copy. Keep an image
        # if a prop, another layer, or the room's animated scenery also names it.
        for k in keys:
            master = layer.pop(k, None)
            if master and Path(master).name == master and master.endswith(".png") and (build / master).is_file():
                masters.add(master)

    def strings(value):
        if isinstance(value, str):
            yield value
        elif isinstance(value, dict):
            for child in value.values():
                yield from strings(child)
        elif isinstance(value, list):
            for child in value:
                yield from strings(child)

    masters.difference_update(strings(manifest))
    if animation.is_file():
        masters.difference_update(strings(json.loads(animation.read_text(encoding="utf-8"))))
    return masters

shutil.rmtree(SRC, ignore_errors=True)
# the site is not emptied first: the old build plays on until the new page is in place (below)
shutil.copytree(GB, SRC, ignore=shutil.ignore_patterns("out", "tools", "clips", "demos*", ".godot", "*.bat", "*.md"))
for e in ENEMIES:
    acc = os.path.join(GAME, "enemies", e, "accepted", "sha1.json")
    sub = json.load(open(acc)).get("set", "enemies/%s/set" % e)
    shutil.copytree(os.path.join(GAME, sub), os.path.join(SRC, sub))
    os.makedirs(os.path.join(SRC, "enemies", e, "accepted"))
    shutil.copy(acc, os.path.join(SRC, "enemies", e, "accepted", "sha1.json"))
# 2026-11-26 (Justin: "wire everything together as if it were the released game, up to lighting the fire"): every
# painted Spring room. Their paintings go as lossy WebP (a sixth of the PNG; painted_room.gd is patched below to take a
# .webp where its .png is missing), except any past WebP's 16,383 px.
from PIL import Image
for room in ("tutorial", "spring_01", "spring_02", "spring_03", "spring_04", "spring_05", "b1_roots", "b1_warren", "b1_ledges", "b1_deep",
             "spring_wave_01", "b1_wave_02", "b1_wave_03", "b1_wave_04", "b1_wave_05", "b1_wave_06", "b1_purse", "b1_spring", "b1_market",
             "friend_spring_briar_nurse", "friend_spring_budwick", "friend_spring_petalveil", "friend_spring_rainbell_hopper",
             "elite_spring", "boss_spring", "b1_border"):   # the painted rooms (the tutorial: 2026-11-24; Spring's four friends, 6 MB each, and the under-roots, the swan mere and the bear's glade: Justin, "Yes, add them", 2026-11-25)
    source_build = Path(GAME) / "levels" / "rooms" / room / "build"
    unused = unused_room_masters(source_build, Path(GB) / "art" / "anim" / room / "anim.json")
    shutil.copytree(source_build, os.path.join(SRC, "rooms", room, "build"),
                    ignore=lambda folder, names: unused if Path(folder) == source_build else ())
    shutil.copy(os.path.join(GAME, "levels", "rooms", room, "art.json"), os.path.join(SRC, "rooms", room, "art.json"))   # lights.gd reads its biome (2026-11-26)
    b = os.path.join(SRC, "rooms", room, "build")
    for f in os.listdir(b):
        if f.endswith(".png"):
            im = Image.open(os.path.join(b, f))
            if max(im.size) <= 16383:
                im.save(os.path.join(b, f[:-4] + ".webp"), "WEBP", quality=90, method=4)
                im.close()
                os.remove(os.path.join(b, f))
for d in ("sfx", "music", "narration"):                          # the sound chat's sounds, the Spring music, the Hearthkeeper's lines
    shutil.copytree(os.path.join(GAME, "audio", d), os.path.join(SRC, "audio", d))
# The pictures are read as plain files (Image.load_from_file), so each is packed as it is: Godot's "keep" import.
shutil.rmtree(os.path.join(SRC, "ui", "anim"), ignore_errors=True)    # the interface chat's films, not read by the game (173 MB)
for f in os.listdir(os.path.join(SRC, "ui", "art", "friends")):     # Spring's four only: all twenty-four took 600 MB and the pack 2 GB (2026-11-26)
    if f not in ("hettie", "nubbin", "fenna", "plink"):
        shutil.rmtree(os.path.join(SRC, "ui", "art", "friends", f))
shutil.rmtree(os.path.join(SRC, "ui", "paint"), ignore_errors=True)   # the interface chat's working paintings, not read by the game
# the interface chat's lines (2026-11-25): ui.gd reads ../notes/lines live and greybox/ui/lines in the copy
os.makedirs(os.path.join(SRC, "ui", "lines"), exist_ok=True)
for f in os.listdir(os.path.join(GAME, "notes", "lines")):
    if f.endswith(".txt"):
        shutil.copy(os.path.join(GAME, "notes", "lines", f), os.path.join(SRC, "ui", "lines", f))
for d in ("art", "enemies", "rooms", "audio", "fonts", "ui"):
    for root, dirs, files in os.walk(os.path.join(SRC, d)):
        for f in files:
            if f == ".gdignore":
                os.remove(os.path.join(root, f))
            elif f.endswith((".png", ".webp", ".wav", ".ogg", ".mp3", ".otf")):
                open(os.path.join(root, f + ".import"), "w", newline=chr(10)).write('[remap]' + chr(10) * 2 + 'importer="keep"' + chr(10))


T, N = chr(9), chr(10)

# The bear (greybox/art/bear, already half size) would take 2 GB once read; a browser cannot hold that, so the web copy
# halves it again (about 0.5 GB) and its moves.json scales draw it back up.
from PIL import Image
for root, dirs, files in os.walk(os.path.join(SRC, "art", "bear")):
    for f in files:
        p = os.path.join(root, f)
        if f.endswith(".webp"):
            im = Image.open(p)
            im.resize((max(1, im.width // 2), max(1, im.height // 2)), Image.LANCZOS).save(p, quality=90)
        elif f == "moves.json":
            m = json.load(open(p, encoding="utf-8"))
            m["scale"] = m["scale"] / 2
            json.dump(m, open(p, "w", encoding="utf-8"))


def patch(f, pairs):
    p = os.path.join(SRC, "scripts", f)
    s = open(p, encoding="utf-8").read()
    for a, b in pairs:
        assert a in s, (f, a)
        s = s.replace(a, b)
    open(p, "w", encoding="utf-8", newline="\n").write(s)


# 2026-11-23 (Justin: "Yes, tutorial first"): the link opens on the tutorial; its gate leads to level 1
# 2026-11-23 (Justin: "I'd like it to be playable all the way to the first boss"): then the whole Spring walk
open(os.path.join(SRC, "floors", "web.txt"), "w", newline=N).write("tutorial the tutorial" + N + open(os.path.join(SRC, "floors", "spring_walk.txt"), encoding="utf-8").read())
# rival: <link>?rival=1 (spring_04) or ?rival=2 (b1_ledges), or ?level=rival, starts the walk at the rival's arena on level 4
patch("main.gd", [("var a := OS.get_cmdline_user_args()", 'var lv = JavaScriptBridge.eval("new URLSearchParams(location.search).get(\\"level\\")")' + N + T
                   + 'var rv = JavaScriptBridge.eval("new URLSearchParams(location.search).get(\\"rival\\")")' + N + T
                   + 'if lv == "rival": rv = "1"' + N + T
                   + 'var a := PackedStringArray(["--floor", "web", "--release"] if lv == null or rv != null else ["--level", str(lv)])' + N + T
                   + 'if rv != null: a.append_array(["--rival", str(rv)])'),
                  (T + "get_tree().set_auto_accept_quit(false)", T + "hud.help.visible = false   # the controls card starts hidden (F1)" + N + T + "get_tree().set_auto_accept_quit(false)")])
patch("girl_view.gd", [('ProjectSettings.globalize_path("res://art/her")', '"res://art/her"')])
patch("champion.gd", [('ProjectSettings.globalize_path("res://art/rival")', '"res://art/rival"'),
                       # rival: no threads on the web, so the read-ahead decoded all her frames at once and ran out of memory
                       # (2026-11-26); her frames are read as they are first shown, as the heroine's are
                       ("_task = WorkerThreadPool.add_task(_read_ahead)", "pass")])
patch("border.gd", [('ProjectSettings.globalize_path("res://ui/art/pyre/%d.png" % i)', '"res://ui/art/pyre/%d.png" % i')])
patch("b1_bear.gd", [("ProjectSettings.globalize_path(ART)", "ART"), ("img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_SRGB)", "pass"),
                       ("_thread = Thread.new()" + N + T + T + "_thread.start(_read_all)", "_read_all()")])   # the web build has no threads: read it all as the room opens
patch("b1_swans.gd", [('ProjectSettings.globalize_path("res://").path_join(SETDIR)', '"res://enemies/briar_swans/set/"')])
patch("fx.gd", [('ProjectSettings.globalize_path("res://art/fx2x")', '"res://art/fx2x"')])
patch("player.gd", [('ProjectSettings.globalize_path("res://art/her/motion.json")', '"res://art/her/motion.json"')])
patch("painted_room.gd", [('ProjectSettings.globalize_path("res://").path_join("../levels/rooms")', '"res://rooms"'),
                          ('FileAccess.file_exists(d + "sky.png") or FileAccess.file_exists(d + "backdrop.png")', 'FileAccess.file_exists(d + "sky.webp") or FileAccess.file_exists(d + "backdrop.webp") or FileAccess.file_exists(d + "sky.png")'),
                          ('return FileAccess.file_exists(dir_build + f))', 'return FileAccess.file_exists(dir_build + f) or FileAccess.file_exists(dir_build + f.get_basename() + ".webp"))'),
                          ('Image.load_from_file(dir_build + file)', 'Image.load_from_file(dir_build + (file if FileAccess.file_exists(dir_build + file) else file.get_basename() + ".webp"))')])
# Every other picture read by its desktop path ("res://..." made absolute) is read inside the pack (spells.gd, border.gd).
import re
for f in os.listdir(os.path.join(SRC, "scripts")):
    if f.endswith(".gd"):
        p = os.path.join(SRC, "scripts", f)
        t = open(p, encoding="utf-8").read()
        open(p, "w", encoding="utf-8", newline="\n").write(re.sub(r'ProjectSettings\.globalize_path\(("res://[^"]+")\)', r"\1", t))
patch("sound.gd", [('ProjectSettings.globalize_path("res://").path_join("../audio")', '"res://audio"')])
patch("painted_enemy.gd", [('ProjectSettings.globalize_path("res://").path_join(ENEMIES)', '"res://enemies"'),
                           ('return _root().path_join("..").path_join(sub) + "/"', 'return "res://" + sub + "/"')])

open(os.path.join(SRC, "export_presets.cfg"), "w", newline="\n").write('''[preset.0]
name="Web"
platform="Web"
runnable=true
export_filter="all_resources"
include_filter="*.txt,*.cfg,*.json,*.png,*.webp,*.wav,*.ogg,*.mp3,*.otf"
exclude_filter=""
export_path="../level1-site/index.html"

[preset.0.options]
variant/extensions_support=false
variant/thread_support=false
vram_texture_compression/for_desktop=true
vram_texture_compression/for_mobile=false
html/canvas_resize_policy=2
html/focus_canvas_on_start=true
html/experimental_virtual_keyboard=false
progressive_web_app/enabled=false
''')
os.makedirs(SITE, exist_ok=True)
# Each build its own name (2026-11-24): the Funnel's file server keeps a pack open while a browser loads it, and a
# locked index.pck stopped two builds (the old site deleted, the new one not written). The page is index.html.
import time
STEM = "lf%d" % time.time()
subprocess.run([GODOT, "--headless", "--path", SRC, "--import"], check=False)
subprocess.run([GODOT, "--headless", "--path", SRC, "--export-release", "Web", os.path.join(SITE, STEM + ".html")], check=True)
shutil.copy(os.path.join(SITE, STEM + ".html"), os.path.join(SITE, "index.html"))
for f in os.listdir(SITE):                    # the last builds' files, where nothing holds them
    if not f.startswith(STEM) and f != "index.html":
        try:
            os.remove(os.path.join(SITE, f))
        except OSError:
            pass
for f in sorted(os.listdir(SITE)):
    print("%-30s %8.1f MB" % (f, os.path.getsize(os.path.join(SITE, f)) / 1e6))
