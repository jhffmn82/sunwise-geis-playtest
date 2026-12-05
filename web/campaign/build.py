"""Build an incrementally cached web campaign from runtime files in the shared checkout."""

import hashlib
import inspect
import io
import json
import os
import re
import sqlite3
import struct
import subprocess
import zipfile
from collections import defaultdict, deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image
from poses import bake
from swan_sheets import bake_swans

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
CACHE = Path(
    os.environ.get("SUNWISE_BUILD_CACHE", Path.home() / ".cache/sunwise-campaign")
)
SITE = CACHE / "site"
PACKS = CACHE / "packs"
VERSION = 3
MEDIA = {".png", ".webp", ".ogg", ".wav", ".mp3", ".json", ".svg", ".otf"}
ENGINE = (
    Path(os.environ.get("APPDATA", ""))
    / "Godot/export_templates/4.7.2.stable/web_nothreads_release.zip"
)


class WorkspaceChanged(RuntimeError):
    pass


def inputs():
    files = set()

    def add(pattern, extensions=None):
        for path in ROOT.glob(pattern):
            if (
                extensions is None or path.suffix.lower() in extensions
            ) and path.is_file():
                files.add(path.relative_to(ROOT).as_posix())

    for name in [
        "greybox/project.godot",
        "greybox/main.tscn",
        "greybox/tuning.cfg",
        "greybox/lights.json",
        "hearth/hearth.gd",
        "hearth/visit.gd",
        "hearth/layout.json",
        "portraits/portraits.gd",
        "title/film/storybook-full.ogv",
        "title/screen/title-loop.ogv",
    ]:
        if not (ROOT / name).is_file():
            raise FileNotFoundError(name)
        files.add(name)
    files.add("title/film/storybook-full-small.mp4")
    for pattern in [
        "greybox/scripts/**/*.gd",
        "greybox/scenes/*.gd",
        "greybox/scenes/*.tscn",
        "greybox/ui/*.gd",
        "greybox/shaders/**/*.gdshader",
        "greybox/shaders/**/*.gdshaderinc",
        "greybox/floors/*.txt",
        "greybox/levels/*.txt",
        "greybox/biome1/cast/*.txt",
        "greybox/lights/*.json",
        "hearth/models/*.glb",
        "fonts/*.otf",
        "portraits/*.png",
        "notes/lines/*.txt",
        "enemies/*/touch.json",
        "enemies/*/accepted/sha1.json",
        "sprites/wind/hearth/wind-v3/idle_left/000.png",
        "sprites/frost/hearth/idle_left/000.png",
    ]:
        add(pattern)
    for directory in [
        "greybox/art",
        "greybox/ui/art",
        "greybox/fonts",
        "hearth/art",
        "audio/sfx",
        "audio/hearth",
        "audio/lines",
        "audio/music",
        "audio/narration",
    ]:
        add(directory + "/**/*", MEDIA)
    for folder in ("set", "set2", "fx", "fx2"):
        add("enemies/*/" + folder + "/**/*", MEDIA)
    for p in ROOT.glob("enemies/*/accepted/sha1.json"):
        target = json.loads(p.read_bytes()).get("set", "")
        if target and target.startswith("enemies/") and ".." not in Path(target).parts:
            add(target + "/**/*", MEDIA)
    for room in ROOT.glob("levels/rooms/*/build"):
        if (ROOT / "greybox/levels" / (room.parent.name + ".txt")).is_file():
            prefix = room.relative_to(ROOT).as_posix() + "/"
            add(prefix + "**/*", MEDIA - {".json"})
            files.add(prefix + "manifest.json")
            for file in (room / "map.txt", room.parent / "art.json"):
                if file.is_file():
                    files.add(file.relative_to(ROOT).as_posix())
            manifest = json.loads((room / "manifest.json").read_bytes())
            for layer in manifest.get("layers", {}).values():
                if isinstance(layer, dict) and layer.get("pieces"):
                    for key in ("file", "sway", "glow"):
                        if key in layer:
                            files.discard(prefix + layer[key])
            for compact_file in manifest.get("compact_textures", {}).values():
                if (
                    not compact_file.endswith(".dds")
                    and (room / compact_file).is_file()
                ):
                    files.add(prefix + compact_file)
    return sorted(files)


def stat(name):
    s = (ROOT / name).stat()
    return s.st_size, s.st_mtime_ns


def compact(obj):
    return json.dumps(obj, ensure_ascii=True, separators=(",", ":")).encode()


def script_adapter(name, data):
    text = data.decode("utf-8-sig").replace("\r\n", "\n")
    if name.endswith(".gd"):
        text = text.replace(
            "Image.load_from_file(", 'preload("res://scripts/web_image.gd").read('
        )

    def change(old, new):
        nonlocal text
        if text.count(old) != 1:
            raise ValueError("Review browser adapter for " + name + ": " + old)
        text = text.replace(old, new)

    if name == "greybox/scripts/main.gd":
        change(
            'if opts.has("review-fire") and floor_rooms.is_empty() and season(level_name) == "night":',
            'JavaScriptBridge.get_interface("window").campaignRoadReady(level_name)\n\tif opts.has("review-fire") and floor_rooms.is_empty() and season(level_name) == "night":',
        )
        change(
            'OS.has_feature("web") or not FileAccess.file_exists',
            "not FileAccess.file_exists",
        )
        change('OS.has_feature("web") or opts.has("bot")', 'opts.has("bot")')
        change('not opts.has("demo") and recorded_steps < PLAYED_MAX', "false")
        change(
            "\tlevel = Level.new()",
            '\tif not await preload("res://scripts/web_loading.gd").prepare(self, level_name):\n\t\treturn\n\tlevel = Level.new()',
        )
        change(
            "\n\t\t_guard_read_task = -1\n\n\nfunc _warm_tutorial_guards",
            "\n\t\t_guard_read_task = -1\n\tPaintedEnemy.cache.clear()\n\n\nfunc _warm_tutorial_guards",
        )
        change(
            "floor_i = maxi(i, 0)\n\tCampaignSave.checkpoint(true)",
            'floor_i = maxi(i, 0)\n\tCampaignSave.checkpoint(true)\n\tJavaScriptBridge.get_interface("window").beginCampaignTransition()',
        )
        # Warm guard textures before the tutorial's first visible frame on the single-threaded browser.
        change("_warm_tutorial_guards.call_deferred()", "_warm_web_guards()")
        text += """
func _warm_web_guards() -> void:
    var kinds := {}
    for gate_data in level.holds:
        for guard in gate_data.ambush:
            var kind: String = guard.kind
            kinds["great" if kind == "armoured" else kind] = true
    for kind in kinds:
        if PaintedEnemy.accepted(kind):
            PaintedEnemy._load_set(kind)
""".replace("    ", "\t")
        change(
            "var lv := str(e.level)",
            'var lv := str(e.level)\n\t\tJavaScriptBridge.get_interface("window").queueCampaignRoom(lv)',
        )
    elif name == "greybox/scripts/painted_room.gd":
        change(
            "func _tex(file: String) -> ImageTexture:",
            'static var web_sizes: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://web_room_sizes.json"))\n\nfunc _tex(file: String) -> ImageTexture:',
        )
        change(
            "_cache[file] = ImageTexture.create_from_image(img)",
            """var texture := ImageTexture.create_from_image(img)
        var loaded := compact if compact != "" and FileAccess.file_exists(dir_build + compact) else file
        var path := (dir_build + loaded).simplify_path().trim_prefix("/campaign/")
        if web_sizes.has(path):
            texture.set_size_override(Vector2i(web_sizes[path][0],web_sizes[path][1]))
        _cache[file] = texture""".replace("\n        ", "\n\t\t").replace(
                "\t\t    ", "\t\t\t"
            ),
        )
    elif name == "greybox/scripts/girl_view.gd":
        change(
            "if not _tex.has(id):\n\t\tvar pixels:",
            'if not _tex.has(id):\n\t\tvar atlas := preload("res://scripts/web_poses.gd").frame(_dir,id)\n\t\tif atlas != null:\n\t\t\t_tex[id] = atlas\n\t\t\treturn atlas\n\t\tvar pixels:',
        )
        change(
            "if read_ahead and _pose_task == -1:",
            'if read_ahead and _pose_task == -1 and not preload("res://scripts/web_poses.gd").layout.get(_dir.trim_prefix("/campaign/greybox/"), {}).has(id):',
        )
        change(
            'var path := "%s2x/%s.png" % [directory, id]',
            'var path := "%s/%s.png" % [directory, id]',
        )
        change(
            'im = Image.load_from_file("%s/%s.png" % [directory, id])'.replace(
                "Image.load_from_file(", 'preload("res://scripts/web_image.gd").read('
            ),
            'im = preload("res://scripts/web_image.gd").read("%s2x/%s.png" % [directory, id])',
        )
    elif name == "greybox/scripts/fx.gd":
        change("\n\t\t_ahead = WorkerThreadPool.add_task(_read_ahead)", "")
        change(
            "if not _ftex.has(id):",
            """if not _ftex.has(id):
		const Poses = preload("res://scripts/web_poses.gd")
		var atlas: Texture2D = Poses.frame("art/fx2x", id, true)
		if atlas != null:
			var row: Array = Poses.layout["art/fx2x"][id]
			_fuse[id] = Rect2(float(row[5])/row[7], float(row[6])/row[8], float(row[3])/row[7], float(row[4])/row[8])
			_ftex[id] = atlas
			return atlas""",
        )
    elif name == "greybox/scripts/champion.gd":
        change("\n\t_task = WorkerThreadPool.add_task(_read_ahead)", "")
        change(
            "if not _tex.has(id):",
            """if not _tex.has(id):
		var atlas := preload("res://scripts/web_poses.gd").frame("art/rival", id)
		if atlas != null:
			_tex[id] = atlas
			return atlas""",
        )
    elif name == "greybox/scripts/b1_swans.gd":
        start = text.index("func _start_reader() -> void:")
        end = text.index("func _exit_tree()", start)
        text = text[:start] + "func _start_reader() -> void:\n\tpass\n\n\n" + text[end:]
        start = text.index("static func _frame(fn: String) -> Dictionary:")
        end = text.index("func _fn(", start)
        text = (
            text[:start]
            + 'static func _frame(fn: String) -> Dictionary:\n\treturn preload("res://scripts/web_swans.gd").frame(fn)\n\n\n'
            + text[end:]
        )
        change(
            "func _exit_tree() -> void:",
            'func _exit_tree() -> void:\n\tpair.erase(self)\n\tif pair.is_empty():\n\t\tpreload("res://scripts/web_swans.gd").clear()',
        )
    elif name == "greybox/scripts/b1_bear.gd":
        change("_thread = Thread.new()\n\t\t_thread.start(_read_all)", "pass")
        change(
            'return tex.get(s + "/" + name, null)',
            'var key := s + "/" + name\n\tif not tex.has(key):\n\t\tvar im := preload("res://scripts/web_image.gd").read(_art(s) + key)\n\t\tif im != null:\n\t\t\ttex[key] = ImageTexture.create_from_image(im)\n\treturn tex.get(key)',
        )
    elif name == "greybox/scripts/season_visit.gd":
        change(
            "hearth.visit.opening_completed.connect(_remember_opening)",
            """hearth.visit.opening_completed.connect(_remember_opening)\n\tJavaScriptBridge.get_interface("window").campaignHearthReady()""",
        )
        change(
            "func _ready() -> void:",
            'func _ready() -> void:\n\tif not await preload("res://scripts/web_loading.gd").prepare(self, "hearth"):\n\t\treturn',
        )
        change(
            'ProjectSettings.globalize_path("res://").path_join("../hearth/save/stars.json").simplify_path()',
            '"user://stars.json"',
        )
        change(
            "hearth.gate_crossed.connect(_depart, CONNECT_ONE_SHOT)",
            """if hearth.practice_available:
            JavaScriptBridge.get_interface("window").queueCampaignRoom("tutorial")
        var floor_season: String = "spring" if last_fire.is_empty() else ORDER[(ORDER.find(last_fire)+1) % ORDER.size()]
        JavaScriptBridge.get_interface("window").queueCampaignRoom(floor_season + "_01")
        hearth.gate_crossed.connect(_depart, CONNECT_ONE_SHOT)""".replace(
                "\n        ", "\n\t"
            ).replace("\t    ", "\t\t"),
        )
    elif name == "greybox/scripts/campaign_save.gd":
        change(
            'session_lock.listen(34000 + int(OS.get_user_data_dir().hash() % 20000), "127.0.0.1")',
            "OK",
        )  # Web Locks owns the browser profile.
    elif name == "hearth/visit.gd":
        change(
            'OS.get_data_dir().path_join("Godot/app_userdata/Little Flame greybox").path_join(name)',
            '"user://".path_join(name)',
        )
    elif name == "greybox/scripts/opening.gd":
        change(
            "Release.title(self, _start,",
            "JavaScriptBridge.eval('document.documentElement.dataset.scene=\"title\"')\n\tRelease.title(self, _start,",
        )
        change(
            'film.stream = _movie("film/storybook-full.ogv")',
            """var page := JavaScriptBridge.get_interface("window")
        page.playCampaignStory()
        while str(page.campaignMovieState) == "playing":
            await get_tree().process_frame
        var failed := str(page.campaignMovieState) == "error"
        page.dismissCampaignStory()
        if not failed:
            _enter_hearth()
            return
        if not await preload("res://scripts/web_loading.gd").prepare(self, "storybook"):
            return
        film.stream = _movie("film/storybook-full.ogv")""".replace(
                "\n        ", "\n\t"
            ).replace("\t    ", "\t\t"),
        )
        change(
            "if not film.is_playing() or not event.is_pressed() or event.is_echo():",
            """var page := JavaScriptBridge.get_interface("window")
        if str(page.campaignMovieState) == "playing" and event.is_pressed() and not event.is_echo():
            if (event is InputEventKey and event.keycode == KEY_ESCAPE) or (event is InputEventJoypadButton and event.button_index == JOY_BUTTON_START):
                page.campaignMovieState = "skipped"
                get_viewport().set_input_as_handled()
                return
        if not film.is_playing() or not event.is_pressed() or event.is_echo():""".replace(
                "\n        ", "\n\t"
            )
            .replace("\t    ", "\t\t")
            .replace("\t    ", "\t\t"),
        )
    return text.encode()


# Hearth animation sheets are authored at two or four times their game-pixel size.
# Scale the complete grid together with its feet and height to preserve every pose.
def hearth_sheet_scale(name):
    if name.startswith("hearth/art/her/"):
        return 4
    if name.startswith("hearth/art/bearers/"):
        return 2
    return 1


def hearth_sheet(name, data, scale):
    if name.endswith("/sets.json"):
        sheet = json.loads(data)
        frame = sheet["_frame"]
        for key in ("w", "h", "her_height_px", "px_per_game_px"):
            frame[key] /= scale
        frame["feet"] = [v / scale for v in frame["feet"]]
        return compact(sheet), False
    with Image.open(io.BytesIO(data)) as image:
        small = image.resize(
            (image.width // scale, image.height // scale), Image.Resampling.LANCZOS
        )
        out = io.BytesIO()
        small.save(out, "WEBP", lossless=name.endswith("_n.png"), quality=92, method=3)
        return out.getvalue(), True


# Large parallax and play-plane sheets are drawn below source resolution in the
# browser. Keep their authored dimensions on the Godot texture for placement.
def road_sheet(name):
    if not name.startswith("levels/rooms/") or not name.endswith(".png"):
        return False
    stem = name.rsplit("/", 1)[-1][:-4]
    return stem in {
        "sky",
        "far",
        "mid_a",
        "mid_b",
        "backdrop",
        "play",
        "hills",
    } or stem.startswith(("play_p", "back_p", "back_far_p", "fore_"))


def road_image(name, data):
    with Image.open(io.BytesIO(data)) as image:
        small = image.resize(
            ((image.width + 1) // 2, (image.height + 1) // 2), Image.Resampling.LANCZOS
        )
        out = io.BytesIO()
        small.save(
            out,
            "WEBP",
            quality=88,
            method=1,
            lossless=("sway" in name or "glow" in name),
        )
        return out.getvalue(), True


def convert(name, data):
    if name == "title/screen/title-loop.ogv":
        import imageio_ffmpeg

        result = subprocess.run(
            [
                imageio_ffmpeg.get_ffmpeg_exe(),
                "-loglevel",
                "error",
                "-i",
                "pipe:0",
                "-vf",
                "scale=768:-2",
                "-c:v",
                "libtheora",
                "-q:v",
                "6",
                "-an",
                "-f",
                "ogg",
                "pipe:1",
            ],
            input=data,
            capture_output=True,
            check=True,
        )
        return result.stdout, False
    if road_sheet(name):
        return road_image(name, data)
    if name.endswith(".gd"):
        return script_adapter(name, data), False
    scale = hearth_sheet_scale(name)
    if scale > 1 and name.endswith((".png", "/sets.json")):
        return hearth_sheet(name, data, scale)
    if name.endswith("/accepted/sha1.json"):
        return compact(
            {"set": json.loads(data).get("set", name.split("/accepted/")[0] + "/set")}
        ), False
    # Retain native dimensions, alpha and authored masks. The browser adapter decodes
    # WebP-backed PNGs at their original paths so sprite pivots and collision stay intact.
    if (
        name.endswith(".png")
        and len(data) >= 12000
        and not any(x in name.lower() for x in ("mask", "sway", "normal", "_n.png"))
    ):
        with Image.open(io.BytesIO(data)) as im:
            if max(im.size) <= 16383:
                result = io.BytesIO()
                im.save(result, "WEBP", quality=83, method=0, exact=True)
                if result.tell() < len(data) * 0.9:
                    return result.getvalue(), True
    return data, False


def room_dependencies(files):
    # Group the game's declared cast and frequently used movement/audio by room.
    # Use the same accepted set the native enemy loader resolves.
    sets_source = (ROOT / "greybox/scripts/painted_enemy.gd").read_text(encoding="utf8")
    body = sets_source.split("const SETS := {", 1)[1].split("}", 1)[0]
    kinds = dict(re.findall(r'(\w+)\s*=\s*"([^"]+)"', body))
    kinds.update(armoured=kinds["great"], brute=kinds["great"])
    folders = {}
    for kind, folder in kinds.items():
        accepted = ROOT / "enemies" / folder / "accepted/sha1.json"
        folders[kind] = (
            json.loads(accepted.read_bytes()).get("set", "enemies/" + folder + "/set")
            if accepted.is_file()
            else "enemies/" + folder + "/set"
        )
    accepted_dirs = set(folders.values())
    enemy_packs = defaultdict(set)
    locomotion = defaultdict(set)
    common = set()
    rival_packs = set()
    swan_packs = set()
    for name, (pack, *_) in files.items():
        parts = name.split("/")
        if (
            name.startswith("greybox/art/swan-sheets/")
            or name == "enemies/briar_swans/set/moves.json"
        ):
            swan_packs.add(pack)
        if name.startswith("greybox/art/rival/web-atlases/"):
            rival_packs.add(pack)
        if name.startswith("enemies/") and len(parts) > 3:
            for depth in range(3, len(parts)):
                directory = "/".join(parts[:depth])
                if directory in accepted_dirs:
                    enemy_packs[directory].add(pack)
                    break
        if name.startswith("greybox/art/her/") and (
            parts[3] == "web-atlases" or name.endswith(".json")
        ):
            locomotion["autumn"].add(pack)
        if (
            name.startswith("greybox/art/characters/")
            and len(parts) > 4
            and (parts[4] == "web-atlases" or name.endswith(".json"))
        ):
            locomotion[parts[3]].add(pack)
        if name.startswith(("audio/sfx/", "greybox/art/fx2x/web-atlases/")):
            common.add(pack)
    deps = {}
    for room in (ROOT / "levels/rooms").iterdir():
        level = ROOT / "greybox/levels" / (room.name + ".txt")
        if not level.is_file() or not (room / "build/manifest.json").is_file():
            continue
        cast = ROOT / "greybox/biome1/cast" / (room.name + ".txt")
        source = level.read_text(encoding="utf8") + (
            "\n" + cast.read_text(encoding="utf8") if cast.exists() else ""
        )
        tokens = set(
            re.findall(
                r"\w+", "\n".join(line.split(";")[0] for line in source.splitlines())
            )
        )
        packs = set(common)
        if tokens & {"swan_ledge", "swan_water"}:
            packs.update(swan_packs)
        if "C" in source:
            packs.update(rival_packs)
        for kind in tokens & folders.keys():
            packs.update(enemy_packs[folders[kind]])
        deps[room.name] = sorted(packs)
    return deps, {key: sorted(value) for key, value in locomotion.items()}


def build():
    SITE.mkdir(parents=True, exist_ok=True)
    PACKS.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(CACHE / "index.sqlite", timeout=60)
    db.execute("PRAGMA journal_mode=WAL")
    db.execute(
        "CREATE TABLE IF NOT EXISTS files (name TEXT PRIMARY KEY, size INTEGER, stamp INTEGER, hash TEXT)"
    )
    db.execute(
        "CREATE TABLE IF NOT EXISTS blobs (hash TEXT PRIMARY KEY, pack TEXT, pos INTEGER, length INTEGER, webp INTEGER)"
    )
    db.execute("CREATE TABLE IF NOT EXISTS settings (name TEXT PRIMARY KEY,value TEXT)")
    cached_version = db.execute(
        "SELECT value FROM settings WHERE name='media_version'"
    ).fetchone()
    if cached_version != (str(VERSION),):
        db.execute("DELETE FROM files")
        db.execute(
            "INSERT OR REPLACE INTO settings VALUES('media_version',?)", (str(VERSION),)
        )
    road_version = hashlib.sha256(
        (inspect.getsource(road_sheet) + inspect.getsource(road_image)).encode()
    ).hexdigest()
    if db.execute(
        "SELECT value FROM settings WHERE name='road_version'"
    ).fetchone() != (road_version,):
        db.execute("DELETE FROM files WHERE name LIKE 'levels/rooms/%/build/%.png'")
        db.execute(
            "INSERT OR REPLACE INTO settings VALUES('road_version',?)", (road_version,)
        )
    title_version = "768-q6-v1"
    if db.execute("SELECT value FROM settings WHERE name='title_video'").fetchone() != (
        title_version,
    ):
        db.execute("DELETE FROM files WHERE name='title/screen/title-loop.ogv'")
        db.execute(
            "INSERT OR REPLACE INTO settings VALUES('title_video',?)", (title_version,)
        )
    sheet_version = hashlib.sha256(
        (
            inspect.getsource(hearth_sheet) + inspect.getsource(hearth_sheet_scale)
        ).encode()
    ).hexdigest()
    if db.execute(
        "SELECT value FROM settings WHERE name='sheet_version'"
    ).fetchone() != (sheet_version,):
        db.execute(
            "DELETE FROM files WHERE name LIKE 'hearth/art/her/%' OR name LIKE 'hearth/art/bearers/%'"
        )
        db.execute(
            "INSERT OR REPLACE INTO settings VALUES('sheet_version',?)",
            (sheet_version,),
        )
    adapter = hashlib.sha256(inspect.getsource(script_adapter).encode()).hexdigest()
    files = inputs()
    snapshot = {n: stat(n) for n in files}
    known = {n: (s, t, h) for n, s, t, h in db.execute("SELECT * FROM files")}
    blobs = {
        h: (p, o, l, w)
        for h, p, o, l, w in db.execute("SELECT * FROM blobs")
        if (PACKS / p).exists()
    }
    manifest = {}
    pending = []
    buf = bytearray()

    def flush():
        if not pending:
            return
        pack = hashlib.sha256(buf).hexdigest()[:32] + ".bin"
        path = PACKS / pack
        if not path.exists():
            tmp = path.with_suffix(".tmp")
            tmp.write_bytes(buf)
            tmp.replace(path)
        for h, o, l, w in pending:
            blobs[h] = (pack, o, l, w)
            db.execute(
                "INSERT OR REPLACE INTO blobs VALUES(?,?,?,?,?)", (h, pack, o, l, w)
            )
        pending.clear()
        buf.clear()
        db.commit()

    def consume(job):
        h, future = job
        data, webp = future.result()
        if len(buf) + len(data) > 3 * 1024 * 1024:
            flush()
        pending.append((h, len(buf), len(data), int(webp)))
        buf.extend(data)

    todo = deque()
    scheduled = set()
    names = []
    with ThreadPoolExecutor(max_workers=8) as pool:
        for i, name in enumerate(files):
            if name == "title/film/storybook-full-small.mp4":
                continue
            size, stamp = snapshot[name]
            prev = known.get(name)
            h = (
                prev[2]
                if prev and prev[:2] == (size, stamp) and not name.endswith(".gd")
                else None
            )
            if not h or h not in blobs:
                data = (ROOT / name).read_bytes()
                salt = adapter if name.endswith(".gd") else str(VERSION)
                if name == "title/screen/title-loop.ogv":
                    salt += "/768-q6-v1"
                if road_sheet(name):
                    salt += road_version
                scale = hearth_sheet_scale(name)
                if scale > 1:
                    salt += f"/hearth/{scale}/{sheet_version}"
                h = hashlib.sha256(
                    salt.encode() + bytes([name.endswith(".png")]) + data
                ).hexdigest()
                if h not in blobs and h not in scheduled:
                    scheduled.add(h)
                    todo.append((h, pool.submit(convert, name, data)))
                    if len(todo) >= 20:
                        consume(todo.popleft())
                db.execute(
                    "INSERT OR REPLACE INTO files VALUES(?,?,?,?)",
                    (name, size, stamp, h),
                )
            names.append((name, h))
            if i % 10000 == 0:
                print(f"Indexing {i:,} / {len(files):,}", flush=True)
        while todo:
            consume(todo.popleft())
    flush()
    db.commit()
    db.close()
    for name, h in names:
        manifest[name] = blobs[h]
    # A previous build can share a physical pack with files since removed. Publish only live slices.
    by_pack = defaultdict(list)
    for name, (pack, offset, length, _) in manifest.items():
        by_pack[pack].append((name, offset, length))
    for pack, members in by_pack.items():
        ranges = sorted({(offset, length) for _, offset, length in members})
        original = PACKS / pack
        if sum(length for _, length in ranges) == original.stat().st_size:
            continue
        data = original.read_bytes()
        trimmed = bytearray()
        offsets = {}
        for offset, length in ranges:
            offsets[offset] = len(trimmed)
            trimmed.extend(data[offset : offset + length])
        replacement = hashlib.sha256(trimmed).hexdigest()[:32] + ".bin"
        if not (PACKS / replacement).exists():
            (PACKS / replacement).write_bytes(trimmed)
        for name, offset, length in members:
            manifest[name] = (replacement, offsets[offset], length, manifest[name][3])
    sources = dict(names)
    poses = bake(ROOT, CACHE, PACKS, sources, manifest)
    swans = bake_swans(ROOT, CACHE, PACKS, sources, manifest)
    # Small web-only files are installed by the loader directly.
    bootstrap = {
        ("greybox/scripts/" + n): (HERE / n).read_text(encoding="utf8")
        for n in ("web_image.gd", "web_loading.gd", "web_poses.gd", "web_swans.gd")
    }
    bootstrap["greybox/.godot/global_script_class_cache.cfg"] = "list=[]\n"
    sizes = {}
    for name in manifest:
        if road_sheet(name):
            with (ROOT / name).open("rb") as source:
                source.seek(16)
                sizes[name] = struct.unpack(">II", source.read(8))
    bootstrap["greybox/web_room_sizes.json"] = compact(sizes).decode()
    bootstrap["greybox/web_swans.json"] = compact(swans).decode()
    bootstrap["greybox/web_poses.json"] = compact(poses).decode()
    deps, walk = room_dependencies(manifest)
    doc = {
        "files": manifest,
        "bootstrap": bootstrap,
        "dependencies": deps,
        "locomotion": walk,
    }
    movie = (ROOT / "title/film/storybook-full-small.mp4").read_bytes()
    movie_name = "storybook-" + hashlib.sha256(movie).hexdigest()[:20] + ".mp4"
    if not (SITE / movie_name).exists():
        (SITE / movie_name).write_bytes(movie)
    doc["movie"] = movie_name
    raw = compact(doc)
    import gzip

    index = gzip.compress(raw, mtime=0)
    index_name = "campaign-" + hashlib.sha256(index).hexdigest()[:20] + ".json.gz"
    (SITE / index_name).write_bytes(index)
    with zipfile.ZipFile(ENGINE) as template:
        for n in (
            "godot.js",
            "godot.wasm",
            "godot.audio.worklet.js",
            "godot.audio.position.worklet.js",
        ):
            data = template.read(n)
            if n == "godot.js":
                anchor = b'Module["initFS"]=GodotFS.init;'
                if data.count(anchor) != 1:
                    raise ValueError("Review Godot filesystem integration")
                data = data.replace(anchor, anchor + b"globalThis.campaignFS=FS;")
                mount = b"FS.mount(IDBFS,{},path)"
                if data.count(mount) != 1:
                    raise ValueError("Review Godot browser save mount")
                data = data.replace(mount, b"FS.mount(IDBFS,{autoPersist:true},path)")
            (SITE / n).write_bytes(data)
    changed = [n for n in files if not (ROOT / n).is_file() or stat(n) != snapshot[n]]
    if changed or inputs() != files:
        raise WorkspaceChanged(
            "Workspace changed during the build. Run again to include the latest changes. "
            + str(changed[:3])
        )
    packs = sorted({v[0] for v in manifest.values()})
    print(
        f"{len(manifest):,} runtime paths, {len(packs):,} packs, {sum((PACKS / p).stat().st_size for p in packs) / 1e6:.0f} MB",
        flush=True,
    )
    return index_name, packs


if __name__ == "__main__":
    print(build()[0])
