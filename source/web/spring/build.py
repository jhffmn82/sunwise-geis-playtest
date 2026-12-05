"""Build and publish the 540p Spring campaign alongside the shared Brook web engine."""
import argparse
import gzip
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

HERE = Path(__file__).resolve().parent
if __package__ in (None, ""):
    sys.path.insert(0, str(HERE.parents[1]))

from web.brook.assets import GREYBOX, ROOT, copy_file, patch_loaders
from web.brook.build import godot_path, mark_raw_files, replace_once, stage_base
from web.spring.assets import ROOMS, stage_art

SITE = HERE.parent / "level1-site"


def stage_code(project):
    stage_base(project, "tutorial", "The Spring Walk", HERE / "campaign.gd", HERE / "shell.html")
    for name in ("room_download.gd", "web_art.gd"):
        copy_file(HERE / name, project / "scripts" / name)
    copy_file(GREYBOX / "scenes/grass_bands.gd", project / "scenes/grass_bands.gd")
    for file in ("ui/campaign_menu.gd", "ui/hearth_service.gd", "scenes/season_hearth.tscn",
                 "floors/hearth_practice.txt", "floors/spring_walk.txt"):
        copy_file(GREYBOX / file, project / file)
    for file in ("hearth/hearth.gd", "hearth/visit.gd", "portraits/portraits.gd"):
        copy_file(ROOT / file, project / file)
    hearth = project / "hearth/hearth.gd"
    replace_once(hearth, 'ProjectSettings.globalize_path(get_script().resource_path.get_base_dir())', 'get_script().resource_path.get_base_dir()')
    replace_once(hearth, 'var streaming := OS.has_environment("SUNWISE_PREVIEW_PORT")', 'var streaming := true')
    code = hearth.read_text(encoding="utf-8").replace('.png"', '.webp"')
    hearth.write_text(code, encoding="utf-8")
    visit = project / "hearth/visit.gd"
    code = visit.read_text(encoding="utf-8")
    for font in ("SunwiseHand-Regular.otf", "SunwiseTitle-Regular.otf"):
        code = code.replace(f'ProjectSettings.globalize_path("res://").path_join("../fonts/{font}")', f'"res://fonts/{font}"')
    code = code.replace('main.asset("../greybox/ui/', 'main.asset("../ui/')
    code = code.replace('OS.get_data_dir().path_join("Godot/app_userdata/Little Flame greybox")', '"user://"')
    code = code.replace('ProjectSettings.globalize_path("res://").path_join("../portraits/portraits.gd").simplify_path()', '"res://portraits/portraits.gd"')
    code = code.replace('ProjectSettings.globalize_path("res://").path_join("../notes/lines/%s.txt" % scene)', '"res://ui/lines/%s.txt" % scene')
    visit.write_text(code, encoding="utf-8")
    replace_once(project / "portraits/portraits.gd", 'ProjectSettings.globalize_path(here).path_join("%s.png"', 'here.path_join("%s.webp"')
    season = project / "scripts/season_visit.gd"
    replace_once(season, 'ProjectSettings.globalize_path("res://").path_join("../hearth/hearth.gd").simplify_path()', '"res://hearth/hearth.gd"')
    replace_once(season, 'ProjectSettings.globalize_path("res://").path_join("../hearth/save/stars.json").simplify_path()', '"user://stars.json"')
    replace_once(season, 'hearth.visit.handoff_requested.connect',
                 'if OS.has_feature("web"):\n\t\tJavaScriptBridge.get_interface("window").springReady("hearth")\n\thearth.visit.handoff_requested.connect')
    for room in ROOMS:
        for name in (f"levels/{room}.txt", f"levels/{room}.say.txt", f"biome1/cast/{room}.txt", f"lights/{room}.json"):
            if (GREYBOX / name).is_file():
                copy_file(GREYBOX / name, project / name)
    floor = project / "floors/web.txt"
    floor.parent.mkdir(exist_ok=True)
    floor.write_text("tutorial the tutorial\n" + (GREYBOX / "floors/spring_walk.txt").read_text(encoding="utf-8"), encoding="utf-8")
    copy_file(GREYBOX / "art/biome1_growth.json", project / "art/biome1_growth.json")
    copy_file(GREYBOX / "art/border/hill_blooms.webp", project / "art/border/hill_blooms.webp")
    patch_loaders(project)
    scripts = project / "scripts"
    replace_once(scripts / "main.gd", "if not paths.is_empty():", 'if not paths.is_empty() and not OS.has_feature("web"):')
    replace_once(project / "export_presets.cfg", "*.ogg,*.otf", "*.ogg,*.mp3,*.otf")
    replace_once(scripts / "main.gd", "\tlevel = Level.new()",
                 '\tif not await preload("res://scripts/room_download.gd").open(level_name, get_tree()):\n\t\treturn\n\tlevel = Level.new()')
    main = scripts / "main.gd"
    code = main.read_text(encoding="utf-8")
    assert code.count("view_%s.png") == 2
    main.write_text(code.replace("view_%s.png", "view_%s.webp"), encoding="utf-8")
    replace_once(scripts / "b1_anim.gd", '_tex(main._painted_room.dir_build + str(f.file))', 'main._painted_room._tex(str(f.file))')
    replace_once(scripts / "b1_release.gd", "art/title/title-screen.png", "art/title/title-screen.webp")
    replace_once(scripts / "champion.gd", 'ProjectSettings.globalize_path("res://art/rival")', '"res://art/rival"')
    replace_once(scripts / "champion.gd", "_task = WorkerThreadPool.add_task(_read_ahead)", "pass")
    replace_once(scripts / "champion.gd",
                 'var p2 := "%s2x/%s.png" % [_dir, id]\n\tvar im: Image = Image.load_from_file(p2) if FileAccess.file_exists(p2) else Image.load_from_file("%s/%s.png" % [_dir, id])',
                 'var im := Image.load_from_file("%s/%s.webp" % [_dir, id])')
    replace_once(scripts / "b1_swans.gd", 'ProjectSettings.globalize_path("res://").path_join(SETDIR)', '"res://enemies/briar_swans/set/"')
    replace_once(scripts / "b1_swans.gd", "_task = WorkerThreadPool.add_task(_read_ahead)", "pass")
    # The single-threaded browser decodes boss frames on first draw. Its world-space pivots stay in moves.json.
    replace_once(scripts / "b1_bear.gd", "_thread = Thread.new()\n\t\t_thread.start(_read_all)", "pass")
    replace_once(scripts / "b1_bear.gd", 'return tex.get(s + "/" + name, null)',
                 'var key := s + "/" + name\n\tif not tex.has(key):\n\t\ttex[key] = ImageTexture.create_from_image(Image.load_from_file(ART + key))\n\treturn tex[key]')
    replace_once(scripts / "border.gd", 'ImageTexture.create_from_image(Image.load_from_file(ProjectSettings.globalize_path(dir + "%d.png" % i)))',
                 'preload("res://scripts/web_art.gd").texture(dir + "%d.png" % i)')
    ui = project / "ui/ui.gd"
    replace_once(ui, 'ImageTexture.create_from_image(Image.load_from_file(p)) if FileAccess.file_exists(p) else null',
                 'preload("res://scripts/web_art.gd").texture(p)')
    replace_once(ui, 'FileAccess.file_exists(ART + "icons/" + i + ".png")',
                 'FileAccess.file_exists(ART + "icons/" + i + ".webp")')
    replace_once(ui, 'ProjectSettings.globalize_path("res://").path_join("../audio/lines/%s-%d" % [scene, l.n])',
                 '"res://audio/lines/%s-%d" % [scene, l.n]')
    replace_once(ui, 'var feet: int = fr_s.texture.get_image().get_used_rect().end.y',
                 'var image := fr_s.texture.get_image()\n\tvar feet := float(image.get_used_rect().end.y) * fr_s.texture.get_height() / image.get_height()')
    mark_raw_files(project)
    for file in project.rglob("*.mp3"):
        Path(str(file) + ".import").write_text('[remap]\n\nimporter="keep"\n', encoding="utf-8")


def versioned(path):
    with path.open("rb") as file:
        digest = hashlib.file_digest(file, "sha256").hexdigest()[:12]
    name = path.with_stem(f"{path.stem}-{digest}")
    path.replace(name)
    return name


def archive(source, path):
    with ZipFile(path, "w") as package:
        for file in sorted(source.rglob("*")):
            if file.is_file() and file.suffix in {".txt", ".json", ".webp", ".png", ".ogg", ".mp3", ".wav", ".glb", ".svg"}:
                info = ZipInfo(file.relative_to(source).as_posix())
                info.compress_type = ZIP_DEFLATED
                package.writestr(info, file.read_bytes())
    return versioned(path)


def package(work, out=None, height=540, pages=False):
    out = out or work / "export"
    out.mkdir(exist_ok=True)
    project = work / "project"
    stage_code(project)
    cmd = [godot_path(), "--headless", "--path", str(project)]
    subprocess.run([*cmd, "--import"], check=True)
    pack = out / "spring.pck"
    subprocess.run([*cmd, "--export-pack", "Web", str(pack)], check=True)
    pack = versioned(pack)
    with pack.open("rb") as src, gzip.GzipFile(str(pack) + ".gz", "wb", compresslevel=6, mtime=0) as dst:
        shutil.copyfileobj(src, dst)
    packages = {}
    for room in (*ROOMS, "rival", "hearth", "hearth_models"):
        path = archive(work / "rooms" / room, out / (room + ".zip"))
        packages[room] = path.name
    engine = "engine/brook" if pages else "../spring-brook/brook"
    config = {"executable": engine, "mainPack": pack.name, "canvasResizePolicy": 0,
              "fileSizes": {pack.name: pack.stat().st_size, engine + ".wasm": (SITE / "spring-brook/brook.wasm").stat().st_size}}
    page = (HERE / "shell.html").read_text(encoding="utf-8")
    if pages:
        page = page.replace("../spring-brook/brook", engine)
        for ext in (".js", ".wasm", ".audio.worklet.js", ".audio.position.worklet.js"):
            copy_file(SITE / ("spring-brook/brook" + ext), out / (engine + ext))
    copy_file(ROOT / "web/preview/title.webp", out / "title.webp")
    page = page.replace("$SPRING_CONFIG", json.dumps(config)).replace("$ROOM_PACKS", json.dumps(packages))
    width = 2 * round(height * 16 / 9 / 2)
    page = page.replace('width="960" height="540"', f'width="{width}" height="{height}"')
    if height != 540:
        page = page.replace('videoBitsPerSecond:2400000', f'videoBitsPerSecond:{round(2400000 * (height / 540) ** 2)}')
    (out / "index.html").write_text(page, encoding="utf-8")
    return out


def publish(out, destination=SITE / "spring"):
    destination.mkdir(parents=True, exist_ok=True)
    for src in sorted(out.iterdir(), key=lambda f: f.name == "index.html"):
        if src.name != "index.html" and (destination / src.name).is_file():
            continue
        with tempfile.NamedTemporaryFile(dir=destination, delete=False) as staged, src.open("rb") as original:
            shutil.copyfileobj(original, staged)
        os.replace(staged.name, destination / src.name)


def publish_entry():
    with tempfile.NamedTemporaryFile(dir=SITE, delete=False) as entry:
        entry.write((HERE / "entry.html").read_bytes())
    os.replace(entry.name, SITE / "index.html")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--height", type=int, choices=(540, 1040), default=540)
    parser.add_argument("--pages-out", type=Path, help="build a self-contained GitHub Pages site in this directory")
    args = parser.parse_args()
    height = args.height
    with tempfile.TemporaryDirectory(prefix="spring-walk-") as directory:
        work = Path(directory)
        stage_art(work, height / 1080)
        if args.pages_out:
            package(work, out=args.pages_out, height=height, pages=True)
            (args.pages_out / ".nojekyll").touch()
            return
        publish(package(work, height=height), SITE / ("spring" if height == 540 else f"spring-{height}"))
        if height == 540:
            publish_entry()


if __name__ == "__main__":
    main()
