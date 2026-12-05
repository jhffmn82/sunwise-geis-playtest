"""Build the Brook's browser assets from the desktop paintings, in a staged project."""
import json
import os
import shutil
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image


ROOT = Path(__file__).resolve().parents[2]
GREYBOX = ROOT / "greybox"
ROOM = "spring_02"
CAST = ("briar_hedgehog", "blossom_moth", "seed_spitter", "blowball",
        "looper", "thorn_toad", "shade_drift", "shade_small")


def copy_file(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)


def write_json(target, data):
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(data, separators=(",", ":"), ensure_ascii=False), encoding="utf-8")


def read_json(source):
    return json.loads(source.read_text(encoding="utf-8"))


def webp(source, target, scale, mask=False):
    with Image.open(source) as image:
        original = image.size
        if scale != 1:
            size = tuple(max(1, round(n * scale)) for n in original)
            image = image.resize(size, Image.Resampling.LANCZOS)
        target.parent.mkdir(parents=True, exist_ok=True)
        image.save(target, format="WEBP", quality=83, method=2, lossless=mask)
        return original


def stage_paintings(project, scale, room):
    """Only the layers the playable room draws. The full-width painting duplicates its tiles."""
    source = ROOT / "levels" / "rooms" / room
    dest = project / "rooms" / room
    copy_file(source / "art.json", dest / "art.json")
    copy_file(source / "build" / "map.txt", dest / "build" / "map.txt")
    manifest = read_json(source / "build" / "manifest.json")
    layers = manifest["layers"]
    files = {"backdrop.png"} if "backdrop" in layers else {"sky.png"}
    files.update(name + ".png" for name in ("far", "hills", "mid_a", "mid_b") if name in layers)
    for name in ("back_far", "back", "play"):
        if name not in layers:
            continue
        layer = layers[name]
        for piece in layer.get("pieces", [layer]):
            files.add(piece["file"])
            if piece.get("sway"):
                files.add(piece["sway"])
    for name in ("water", "props", "brambles", "thorns"):
        files.update(p["file"] for p in manifest.get(name, []))
    if "grass_accents" in manifest:
        files.update(accent["file"] for accent in manifest["grass_accents"])
    elif grass := manifest.get("grass"):
        files.update(grass[name]["file"] for name in ("blades", "flowers", "low"))
        files.update(piece["file"] for piece in grass.get("big", []))
    logical_sizes = {}
    for name in sorted(files):
        target = dest / "build" / Path(name).with_suffix(".webp")
        logical_sizes[name] = webp(source / "build" / name, target, scale, mask=name.endswith("_sway.png"))
    manifest["source_sizes"] = logical_sizes
    write_json(dest / "build" / "manifest.json", manifest)


def stage_room(project, scale):
    stage_paintings(project, scale, ROOM)
    for name in ("lily.webp", "foliage.webp"):
        copy_file(GREYBOX / "art/brook" / name, project / "art/brook" / name)


def stage_assets(project: Path, scale: float = 0.5, *, room=ROOM, room_stager=stage_room, cast=CAST):
    if not 0 < scale <= 1:
        raise ValueError("scale must be greater than zero and at most one")
    project = Path(project)
    jobs = []
    for folder, extension in (("art/hold", "*.png"), ("art/pickups", "*.png"),
                              ("art/veil", "veil.png"), (f"art/anim/{room}", "*"),
                              ("fonts", "*.otf")):
        for file in (GREYBOX / folder).glob(extension):
            if file.suffix in {".png", ".webp", ".json", ".otf"}:
                copy_file(file, project / folder / file.name)
    for name in ("briar.png", "doors.json"):
        copy_file(GREYBOX / "art/portal" / name, project / "art/portal" / name)
    for name in ("bar-fill", "bar-frame", "box", "tab", "ring", "goods-honey",
                 "pip-slot", "pip-flame", "pip-empty", "icons/spell-flame",
                 "icons/drop-coin", "icons/drop-cinder"):
        file = Path("ui/art", name + ".png")
        copy_file(GREYBOX / file, project / file)
    for file in (ROOT / "audio/sfx").glob("*.wav"):
        copy_file(file, project / "audio/sfx" / file.name)
    copy_file(ROOT / "audio/music/spring.ogg", project / "audio/music/spring.ogg")

    her = GREYBOX / "art/her"
    for name in ("her", "measure", "motion", "hits", "ledge_up_path"):
        copy_file(her / (name + ".json"), project / "art/her" / (name + ".json"))
    for name, move in read_json(her / "her.json").items():
        if name.startswith("_") or "n" not in move:
            continue
        for i in range(move["n"]):
            file = Path("art/her", name, f"{i:03}.png")
            jobs.append((GREYBOX / file, (project / file).with_suffix(".webp"), scale))

    fx = read_json(GREYBOX / "art/fx2x/fx.json")
    fx = {key: effect for key, effect in fx.items() if not key.startswith("rival_")}
    write_json(project / "art/fx2x/fx.json", fx)
    for name, effect in fx.items():
        for i in range(effect["n"]):
            file = Path("art/fx2x", name, f"{i:03}.png")
            # Empty effect frames are intentionally absent; fx.gd treats them as transparent.
            if (GREYBOX / file).is_file():
                jobs.append((GREYBOX / file, (project / file).with_suffix(".webp"), scale * 0.5))

    # spells.gd prepares its spell book and two short rival clips even in a standalone room.
    for folder in ("art/spells2x", "art/rival"):
        manifest_name = "fx.json" if folder.endswith("spells2x") else "rival.json"
        data = read_json(GREYBOX / folder / manifest_name)
        copy_file(GREYBOX / folder / manifest_name, project / folder / manifest_name)
        for name in (data if manifest_name == "fx.json" else ("stand", "thrust1")):
            count = data[name]["n"]
            if manifest_name == "rival.json":
                count = min(17, count)
            for i in range(count):
                file = Path(folder, name, f"{i:03}.png")
                jobs.append((GREYBOX / file, (project / file).with_suffix(".webp"), scale))

    for kind in cast:
        accepted = Path("enemies", kind, "accepted", "sha1.json")
        folder = Path(read_json(ROOT / accepted).get("set", f"enemies/{kind}/set"))
        # The web frames have been transcoded: retain the desktop selection, not its checksums.
        write_json(project / accepted, {"set": folder.as_posix()})
        manifest = read_json(ROOT / folder / "moves.json")
        for move in manifest["moves"].values():
            with Image.open(ROOT / folder / move["frames"][0]) as im:
                move["source_size"] = im.size
                left, top, right, bottom = im.convert("RGBA").getchannel("A").getbbox() or (0, 0, 0, 0)
                move["source_bounds"] = [left, top, right-left, bottom-top]
            move["frames"] = [str(Path(frame).with_suffix(".webp")) for frame in move["frames"]]
            for frame in move["frames"]:
                jobs.append((ROOT / folder / Path(frame).with_suffix(".png"), project / folder / frame, scale))
        write_json(project / folder / "moves.json", manifest)

    with ThreadPoolExecutor(max_workers=min(os.cpu_count() or 2, 12)) as pool:
        room_job = pool.submit(room_stager, project, scale)
        for _ in pool.map(lambda job: webp(*job), jobs):
            pass
        room_job.result()


def patch_loaders(project: Path):
    """Adapt the staged desktop scripts to raw PCK paths and browser-sized pictures."""
    scripts = Path(project) / "scripts"

    def patch(filename, pairs):
        target = scripts / filename
        code = target.read_text(encoding="utf-8")
        for before, after in pairs:
            if before not in code:
                raise ValueError(f"{filename}: expected loader text is missing: {before}")
            code = code.replace(before, after)
        target.write_text(code, encoding="utf-8", newline="\n")

    def resource(path):
        return f'ProjectSettings.globalize_path("res://{path}")', f'"res://{path}"'

    patch("painted_room.gd", [
        ('ProjectSettings.globalize_path("res://").path_join("../levels/rooms")', '"res://rooms"'),
        ('d + "sky.png"', 'd + "sky.webp"'),
        ('d + "backdrop.png"', 'd + "backdrop.webp"'),
        ('FileAccess.file_exists(dir_build + f)', 'FileAccess.file_exists(dir_build + f.get_basename() + ".webp")'),
        ('img = Image.load_from_file(dir_build + file)', 'img = Image.load_from_file(dir_build + file.get_basename() + ".webp")'),
        ('_cache[file] = ImageTexture.create_from_image(img)', '''var tx := ImageTexture.create_from_image(img)
		var size: Array = man.source_sizes[file]
		tx.set_size_override(Vector2i(size[0], size[1]))
		_cache[file] = tx'''),
    ])
    patch("girl_view.gd", [
        ('_dir = ProjectSettings.globalize_path(directory)', '_dir = directory'),
        ('im = Image.load_from_file("%s/%s.png"', 'im = Image.load_from_file("%s/%s.webp"'),
        ('if read_ahead and _pose_task', 'if read_ahead and not OS.has_feature("web") and _pose_task'),
    ])
    patch("player.gd", [resource("art/her/motion.json")])
    patch("sound.gd", [
        ('ProjectSettings.globalize_path("res://").path_join("../audio")', '"res://audio"'),
    ])
    patch("fx.gd", [
        resource("art/fx2x"), ('"%s/%s.png"', '"%s/%s.webp"'),
        ('\n\t\t_ahead = WorkerThreadPool.add_task(_read_ahead)', ''),
    ])
    patch("spells.gd", [
        resource("art/spells2x"), resource("art/rival"),
        ('"%s/%s/%03d.png"', '"%s/%s/%03d.webp"'),
    ])
    patch("painted_enemy.gd", [
        ('ProjectSettings.globalize_path("res://").path_join(ENEMIES)', '"res://enemies"'),
        ('return _root().path_join("..").path_join(sub) + "/"', 'return "res://" + sub + "/"'),
        ('var used: Rect2i = pixels.used', '''var source: Array = c.man.moves[job[0]].source_size
		var factor := Vector2(source[0], source[1]) / Vector2(pixels.size)
		var used := Rect2i(Vector2(pixels.used.position) * factor, Vector2(pixels.used.size) * factor)'''),
        ('frame.region = Rect2(', 'frame.atlas.set_size_override(used.size)\n\t\tframe.region = Rect2('),
        ('Vector2(pixels.size - used.size)', 'Vector2(source[0], source[1]) - Vector2(used.size)'),
    ])
