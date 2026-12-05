"""Export two resolutions of the same Spring 02 room with a shared Godot engine."""
import argparse
import filecmp
import gzip
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from PIL import Image

if __package__:
    from .assets import GREYBOX, patch_loaders, stage_assets
else:
    from assets import GREYBOX, patch_loaders, stage_assets


HERE = Path(__file__).resolve().parent
SITE = HERE / "site"
RAW_EXTENSIONS = {".png", ".webp", ".ogg", ".wav", ".otf"}
PRESET = '''[preset.0]
name="Web"
platform="Web"
runnable=true
export_filter="all_resources"
include_filter="*.txt,*.cfg,*.json,*.webp,*.png,*.wav,*.ogg,*.otf"
exclude_filter="shell.html,export_presets.cfg"

[preset.0.options]
variant/thread_support=false
variant/extensions_support=false
html/custom_html_shell="res://shell.html"
html/canvas_resize_policy=0
html/focus_canvas_on_start=true
progressive_web_app/enabled=false
'''


def godot_path():
    executable = os.environ.get("GODOT") or shutil.which("godot")
    if executable:
        return executable
    installed = Path.home() / "tools/godot/Godot_v4.7.2-stable_win64_console.exe"
    if installed.is_file():
        return str(installed)
    raise SystemExit("Set GODOT to the Godot 4.7.2 executable and install its Web export templates.")


def replace_once(file, old, new):
    source = file.read_text(encoding="utf-8")
    if source.count(old) != 1:
        raise ValueError(f"Review the web build adapter for {file.name}: expected {old!r} once")
    file.write_text(source.replace(old, new), encoding="utf-8")


def stage_base(project, room, title, entry, shell):
    project.mkdir(parents=True, exist_ok=True)
    for folder in ("scripts", "shaders"):
        shutil.copytree(GREYBOX / folder, project / folder, dirs_exist_ok=True)
    files = ["main.tscn", "project.godot", "lights.json", "tuning.cfg", "ui/ui.gd", f"levels/{room}.txt"]
    if room == "spring_02":
        files.append("scenes/grass_bands.gd")
    elif room != "b1_roots":
        files.append("art/biome1_growth.json")
    cast = f"biome1/cast/{room}.txt"
    if (GREYBOX / cast).is_file():
        files.append(cast)
    for name in files:
        dest = project / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(GREYBOX / name, dest)
    shutil.copyfile(entry, project / "scripts" / entry.name)
    shutil.copyfile(shell, project / "shell.html")
    (project / "export_presets.cfg").write_text(PRESET, encoding="utf-8")
    replace_once(project / "main.tscn", "res://scripts/main.gd", f"res://scripts/{entry.name}")
    replace_once(project / "project.godot", 'config/name="Little Flame greybox"',
                 f'config/name="Sunwise Geis - {title}"')
    replace_once(project / "project.godot", "anti_aliasing/quality/msaa_2d=1",
                 "anti_aliasing/quality/msaa_2d=0")
    # The desktop recorder retains a detailed physics snapshot on every tick.
    # Keep explicit recording available for tests. The browser playtest needs none.
    replace_once(project / "scripts/main.gd", 'if opts.has("record") or (not opts.has("demo") and recorded_steps < PLAYED_MAX):',
                 'if opts.has("record"):')


def stage_code(project):
    stage_base(project, "spring_02", "Spring Brook", HERE / "brook.gd", HERE / "shell.html")
    # Give the player a quiet run-up to the first crossing in both versions.
    with (project / "biome1/cast/spring_02.txt").open("a", encoding="utf-8") as cast:
        cast.write("\ndrop 12 27\ndrop 14 27\n")
    patch_loaders(project)


def mark_raw_files(project):
    # The game's loaders open encoded bytes directly using FileAccess / Image.
    for file in project.rglob("*"):
        if file.suffix.lower() in RAW_EXTENSIONS and ".godot" not in file.parts:
            Path(str(file) + ".import").write_text('[remap]\n\nimporter="keep"\n', encoding="utf-8")


def export(project, output, height):
    subprocess.run([godot_path(), "--headless", "--path", str(project), "--import"], check=True)
    output.mkdir(parents=True, exist_ok=True)
    target = ["--export-release", "Web", str(output / "brook.html")] if height == 540 else [
        "--export-pack", "Web", str(output / "brook-720.pck")]
    subprocess.run([godot_path(), "--headless", "--path", str(project), *target], check=True)


def finalize(output):
    with Image.open(GREYBOX.parent / "levels/rooms/spring_02/build/sky.png") as image:
        image.thumbnail((640, 360))
        image.save(output / "brook.webp", quality=64)
    for file in (output / "brook.wasm", output / "brook.pck", output / "brook-720.pck"):
        sidecar = file.with_suffix(file.suffix + ".gz")
        previous = SITE / file.name
        if previous.is_file() and (SITE / sidecar.name).is_file() and filecmp.cmp(file, previous, shallow=False):
            # Keep the same gzip bytes so returning browsers can reuse their engine after a room art update.
            shutil.copyfile(SITE / sidecar.name, sidecar)
        else:
            with file.open("rb") as src, sidecar.open("wb") as stream:
                with gzip.GzipFile(filename=file.name, fileobj=stream, mode="wb", compresslevel=6, mtime=0) as dst:
                    shutil.copyfileobj(src, dst)
    page = (output / "brook.html").read_text(encoding="utf-8")
    # Godot only knows the size of its default pack. The alternative needs a
    # progress total as well, particularly on hosts that serve gzip sidecars.
    sizes = [f'config.fileSizes["{name}"] = {(output / name).stat().st_size};' for name in ("brook.pck", "brook-720.pck")]
    page = page.replace("const engine = new Engine(config);", "\n      ".join([*sizes, "const engine = new Engine(config);"]))
    (output / "index.html").write_text(page, encoding="utf-8")
    SITE.mkdir(exist_ok=True)
    for file in output.iterdir():
        if file.name not in ("brook.html", "index.html"):
            os.replace(file, SITE / file.name)
    os.replace(output / "index.html", SITE / "index.html")
    for name in ("brook.wasm", "brook.pck", "brook-720.pck"):
        print(f"{name}: {(SITE / name).stat().st_size:,} bytes, "
              f"{(SITE / (name + '.gz')).stat().st_size:,} bytes over gzip")


def main():
    argparse.ArgumentParser(description=__doc__).parse_args()
    godot_path()
    # Stage on the site's filesystem so the final file replacements are atomic.
    with tempfile.TemporaryDirectory(prefix=".brook-", dir=HERE) as temp:
        work = Path(temp)
        for height in (540, 720):
            project = work / str(height)
            stage_code(project)
            stage_assets(project, height / 1080)
            mark_raw_files(project)
            export(project, work / "export", height)
        finalize(work / "export")


if __name__ == "__main__":
    main()
