"""Build an incrementally cached web campaign from runtime files in the shared checkout."""

import hashlib
import inspect
import io
import json
import os
import sqlite3
import zipfile
from collections import defaultdict, deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image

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
                if (room / compact_file).is_file():
                    files.add(prefix + compact_file)
    return sorted(files)


def stat(name):
    s = (ROOT / name).stat()
    return s.st_size, s.st_mtime_ns


def compact(obj):
    return json.dumps(obj, ensure_ascii=True, separators=(",", ":")).encode()


def script_adapter(name, data):
    text = data.decode("utf-8-sig")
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
    elif name == "greybox/scripts/b1_bear.gd":
        change("_thread = Thread.new()\n\t\t_thread.start(_read_all)", "pass")
        change(
            'return tex.get(s + "/" + name, null)',
            'var key := s + "/" + name\n\tif not tex.has(key):\n\t\tvar im := preload("res://scripts/web_image.gd").read(_art(s) + key)\n\t\tif im != null:\n\t\t\ttex[key] = ImageTexture.create_from_image(im)\n\treturn tex.get(key)',
        )
    elif name == "greybox/scripts/season_visit.gd":
        change(
            "hearth.visit.opening_completed.connect(_remember_opening)",
            """hearth.visit.opening_completed.connect(_remember_opening)\n\tJavaScriptBridge.eval('document.documentElement.dataset.scene="hearth-ready"')""",
        )
        change(
            "func _ready() -> void:",
            'func _ready() -> void:\n\tif not await preload("res://scripts/web_loading.gd").prepare(self, "hearth"):\n\t\treturn',
        )
        change(
            'ProjectSettings.globalize_path("res://").path_join("../hearth/save/stars.json").simplify_path()',
            '"user://stars.json"',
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
            'if not await preload("res://scripts/web_loading.gd").prepare(self, "storybook"):\n\t\treturn\n\tfilm.stream = _movie("film/storybook-full.ogv")',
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
        small = image.resize((image.width // scale, image.height // scale), Image.Resampling.LANCZOS)
        out = io.BytesIO()
        small.save(out, "WEBP", lossless=name.endswith("_n.png"), quality=92, method=3)
        return out.getvalue(), True


def convert(name, data):
    if name.endswith(".gd"):
        return script_adapter(name, data), False
    scale = hearth_sheet_scale(name)
    if scale > 1 and (name.endswith(".png") or name.endswith("/sets.json")):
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
    sheet_version = hashlib.sha256((inspect.getsource(hearth_sheet) + inspect.getsource(hearth_sheet_scale)).encode()).hexdigest()
    if db.execute("SELECT value FROM settings WHERE name='sheet_version'").fetchone() != (sheet_version,):
        db.execute("DELETE FROM files WHERE name LIKE 'hearth/art/her/%' OR name LIKE 'hearth/art/bearers/%'")
        db.execute("INSERT OR REPLACE INTO settings VALUES('sheet_version',?)", (sheet_version,))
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
    # Small web-only files are installed by the loader directly.
    bootstrap = {
        ("greybox/scripts/" + n): (HERE / n).read_text(encoding="utf8")
        for n in ("web_image.gd", "web_loading.gd")
    }
    bootstrap["greybox/.godot/global_script_class_cache.cfg"] = "list=[]\n"
    doc = {"files": manifest, "bootstrap": bootstrap}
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
