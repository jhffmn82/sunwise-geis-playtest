"""Build the complete 540p Spring campaign as an offline Windows x64 ZIP."""
import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from web.brook.build import godot_path, replace_once
from web.spring.assets import GREYBOX, ROOMS, stage_art
from web.spring.build import stage_code

PRESET = '''[preset.0]
name="Windows Desktop"
platform="Windows Desktop"
runnable=true
export_filter="all_resources"
include_filter="*.txt,*.cfg,*.json,*.webp,*.png,*.wav,*.ogg,*.mp3,*.otf"
exclude_filter="shell.html,export_presets.cfg"

[preset.0.options]
binary_format/architecture="x86_64"
binary_format/embed_pck=false
debug/export_console_wrapper=0
application/modify_resources=false
'''


def export(work, output):
    project = work / "project"
    for room in (*ROOMS, "rival"):
        shutil.copytree(work / "rooms" / room, project, dirs_exist_ok=True)
    stage_code(project)
    shutil.copyfile(GREYBOX / "floors/spring_walk.txt", project / "floors/spring_walk.txt")
    replace_once(project / "project.godot", "window/size/mode=2",
                 "window/size/mode=0\nwindow/size/window_width_override=960\nwindow/size/window_height_override=540")
    (project / "export_presets.cfg").write_text(PRESET, encoding="utf-8")

    release = work / "windows"
    release.mkdir()
    exe = release / "Sunwise Geis.exe"
    godot = [godot_path(), "--headless", "--quiet", "--path", str(project)]
    subprocess.run([*godot, "--import"], check=True)
    subprocess.run([*godot, "--export-release", "Windows Desktop", str(exe)], check=True)
    # Both files must use the same base name so a double-click discovers the game pack.
    output = Path(output).resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as partial:
        archive = Path(partial) / output.name
        with ZipFile(archive, "w", compression=ZIP_DEFLATED, compresslevel=6) as package:
            for file in (exe, exe.with_suffix(".pck")):
                package.write(file, arcname=file.name)
        archive.replace(output)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="destination ZIP file")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="sunwise-win64-") as directory:
        work = Path(directory)
        stage_art(work)
        print(export(work, args.output))


if __name__ == "__main__":
    main()
