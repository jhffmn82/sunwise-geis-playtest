"""Build an incrementally cached web campaign from runtime files in the shared checkout."""

import hashlib
import inspect
import io
import json
import os
import re
import sqlite3
import subprocess
import zipfile
from collections import defaultdict, deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image
from poses import bake, bundle_sheets
from swan_sheets import bake_set, bake_swans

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
            ) and ".tmp." not in path.name and path.is_file():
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
        "title/screen/title-screen.png",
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
        change("_next_t = 1.8", "_next_t = 0.0")
        change(
            "\tlevel = Level.new()",
            '\tif not await preload("res://scripts/web_loading.gd").prepare(self, level_name):\n\t\treturn\n\tlevel = Level.new()',
        )
        change(
            "floor_i = maxi(i, 0)\n\tCampaignSave.checkpoint(true)",
            'var dest: Dictionary = floor_rooms[maxi(i,0)]\n\tif b1_gate == "lower" and dest.has("lower"):\n\t\tdest = dest.lower\n\tif not await preload("res://scripts/web_loading.gd").wait_for_exit(self,str(_b1_drawn(maxi(i,0),dest).level)):\n\t\treturn\n\tfloor_i = maxi(i, 0)\n\tCampaignSave.checkpoint(true)\n\tJavaScriptBridge.get_interface("window").beginCampaignTransition()',
        )
        change('transition.tween_callback(func(): get_tree().change_scene_to_file.call_deferred("res://scenes/season_hearth.tscn"))',
               'transition.tween_callback(_web_enter_hearth)')
        change("var transition := create_tween()\n\t\ttransition.tween_interval(1.45)", 'await get_tree().create_timer(1.45).timeout\n\t\tif not await preload("res://scripts/web_loading.gd").wait_for_exit(self,"hearth"):\n\t\t\treturn\n\t\tvar transition := create_tween()')
        change('get_tree().change_scene_to_file("res://scenes/season_hearth.tscn")', '_web_enter_hearth()')
        change('get_tree().change_scene_to_file.call_deferred("res://scenes/season_hearth.tscn")', '_web_enter_hearth()')
        text += '\nfunc _web_enter_hearth() -> void:\n\tif await preload("res://scripts/web_loading.gd").wait_for_exit(self,"hearth"):\n\t\tget_tree().change_scene_to_file.call_deferred("res://scenes/season_hearth.tscn")\n'
        change(
            "level = Level.new()\n\tadd_child(level)",
            'var staged := preload("res://scripts/web_rooms.gd").take(level_name)\n\tlevel = staged.level if not staged.is_empty() else Level.new()\n\tadd_child(level)',
        )
        change(
            "\n\tlevel.load_file(", "\n\tif staged.is_empty():\n\t\tlevel.load_file("
        )
        change(
            "var pr := PaintedRoom.new()",
            'var pr: PaintedRoom = staged.get("paint") if not opts.has("grey") else null\n\t\tif pr == null:\n\t\t\tpr = PaintedRoom.new()',
        )
        change(
            "\n\t\tpr.load_room(painted_dir)",
            '\n\t\tif not staged.get("built", false):\n\t\t\tpr.load_room(painted_dir)',
        )
        change(
            "_load_floor(next_floor, 1)\n",
            '_load_floor(next_floor, 1)\n\t\tvar planned = preload("res://scripts/web_rooms.gd")\n\t\tif next_floor == planned.departure_floor and not opts.has("alt"):\n\t\t\tb1_picks[0] = planned.departure_room\n\t\t\tif FRIENDS.has(str(floor_rooms[0].level)) and not b1_met.has(planned.departure_room):\n\t\t\t\tb1_met.append(planned.departure_room)\n\t\tplanned.departure_floor = ""\n',
        )
        change(
            "SeasonVisit.fall(Combat.outs)",
            'SeasonVisit.fall(Combat.outs)\n\t\tpreload("res://scripts/web_rooms.gd").discard_except("hearth")\n\t\tJavaScriptBridge.get_interface("window").redirectCampaign("hearth")',
        )
        change(
            'if level.markers.has("Y"):',
            'if level.markers.has("Y"):\n\t\tJavaScriptBridge.get_interface("window").queueCampaignRoom("hearth")',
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
        change("var _layer_noise: NoiseTexture2D", "static var _layer_noise: NoiseTexture2D")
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
            'func _exit_tree() -> void:\n\tpair.erase(self)',
        )
    elif name == "greybox/scripts/b1_bear.gd":
        change("_thread = Thread.new()\n\t\t_thread.start(_read_all)", "pass")
        change(
            'return tex.get(s + "/" + name, null)',
            'return preload("res://scripts/web_enemy_art.gd").texture(_art(s) + s + "/" + name)',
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
        var floor_season: String = "spring" if last_fire.is_empty() or last_fire == "night" else ORDER[(ORDER.find(last_fire)+1) % ORDER.size()]
        JavaScriptBridge.get_interface("window").queueCampaignRoom(preload("res://scripts/web_rooms.gd").first_room(floor_season + "_walk"))
        hearth.gate_crossed.connect(_depart, CONNECT_ONE_SHOT)""".replace(
                "\n        ", "\n\t"
            ).replace("\t    ", "\t\t"),
        )
        change(
            'visits.set_value("hearth", "bearer", key)',
            'visits.set_value("hearth", "bearer", key)\n\tJavaScriptBridge.get_interface("window").changeCampaignBearer(key)',
        )
    elif name == "hearth/hearth.gd":
        change('var im := preload("res://scripts/web_image.gd").read(asset("art/%s.png" % n))\n\t\tim.generate_mipmaps()\n\t\ttex[n] = ImageTexture.create_from_image(im)', 'tex[n] = preload("res://scripts/web_rooms.gd").court_texture(asset("art/%s.png" % n), true)')
        for suffix in (".png", "_n.png"):
            change(f'ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read(path + "{suffix}"))', f'preload("res://scripts/web_rooms.gd").court_texture(path + "{suffix}", false)')
        change(
            "doc.append_from_file(path, state)\n\tvar scene: Node3D = doc.generate_scene(state)",
            'var prepared := preload("res://scripts/web_rooms.gd").models\n\tvar scene: Node3D = prepared.get(path.simplify_path())\n\tif scene == null:\n\t\tdoc.append_from_file(path, state)\n\t\tscene = doc.generate_scene(state)\n\telse:\n\t\tprepared.erase(path.simplify_path())',
        )
    elif name == "greybox/scripts/sound.gd":
        change("AudioStreamOggVorbis.load_from_file(ogg)", 'preload("res://scripts/web_rooms.gd").music(ogg)')
    elif name == "greybox/scripts/b1_rewards.gd":
        change('ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read("res://art/pickups/%s.png" % k))', 'preload("res://scripts/web_rooms.gd").art("res://art/pickups/%s.png" % k)')
    elif name == "greybox/ui/ui.gd":
        change("if not tex.has(name):", 'if name in ["box", "tab", "pip-flame", "ring"]:\n\t\treturn preload("res://scripts/web_rooms.gd").art(ART + name + ".png")\n\tif not tex.has(name):')
    elif name == "greybox/scripts/spells.gd":
        change("var _painted_fire_wheel:", "static var _painted_fire_wheel:")
        change("var _wheel_contact :=", "static var _wheel_contact :=")
        begin = text.index("\tvar wheel_path :=")
        end = text.index("\t_pack = ", begin)
        wheel = text[begin:end]
        text = text[:begin] + "\tprepare_web_wheel()\n" + text[end:]
        text += '\nstatic func prepare_web_wheel() -> void:\n\tif _painted_fire_wheel != null:\n\t\treturn\n\tvar dir := ProjectSettings.globalize_path("res://art/spells2x")\n' + wheel
        change("func _measure_wheel_contact(", "static func _measure_wheel_contact(")
        change('if m.level_name != "tutorial":\n\t\t\tfor i in arr.size():\n\t\t\t\tframe(name, i)', "")
        change("var _rival := {}", "static var _rival := {}")
        change('var rd := ProjectSettings.globalize_path("res://art/rival")', 'if not _rival.is_empty():\n\t\treturn\n\tvar rd := ProjectSettings.globalize_path("res://art/rival")')
        change('ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read("%s/%s/%03d.png" % [rd, mv, i]))', 'preload("res://scripts/web_poses.gd").frame(rd, "%s/%03d" % [mv,i])')
        change('var im := preload("res://scripts/web_image.gd").read("%s/%s/%03d.png" % [_spell_art_dir, name, index])\n\t\tim.generate_mipmaps()\n\t\tarr[index] = ImageTexture.create_from_image(im)', 'arr[index] = preload("res://scripts/web_poses.gd").frame(_spell_art_dir, "%s/%03d" % [name,index])')
    elif name == "greybox/scripts/painted_enemy.gd":
        change('static func set_dir(k: String) -> String:', 'static var web_dirs := {}\nstatic func set_dir(k: String) -> String:\n\tif not web_dirs.has(k):\n\t\tweb_dirs[k] = _resolve_dir(k)\n\treturn web_dirs[k]\n\nstatic func _resolve_dir(k: String) -> String:')
        change(
            "while not c.pending.is_empty():\n\t\tload_next_frame(c)\n\treturn c",
            'return preload("res://scripts/web_enemy_art.gd").prepare(set_dir(k),c)',
        )
        for expr in (
            "hl[sd.hit]",
            "fl[sd.f % fl.size()]",
            "arr[mini(f, arr.size() - 1)]",
        ):
            change(
                "texture = " + expr,
                'texture = preload("res://scripts/web_enemy_art.gd").frame('
                + expr
                + ")",
            )
    elif name == "greybox/scripts/kinds/art.gd":
        change('m.frames.map(func(f): return ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read(d.path_join(f))))',
               'm.frames.map(func(f): return d.path_join(f).simplify_path())')
        change("canvas.draw_texture(m.tex[i],", 'canvas.draw_texture(preload("res://scripts/web_enemy_art.gd").texture(m.tex[i]),')
    elif name in ("greybox/scripts/kinds/hang.gd","greybox/scripts/kinds/burrow.gd"):
        expr="pose.tex[frame]" if "hang.gd" in name else "m.tex[frame]"
        change("= "+expr, '= preload("res://scripts/web_enemy_art.gd").texture('+expr+')')
        # Alpha tests use the original padded canvas; reconstruct it from the atlas just once.
        expr="texture" if "hang.gd" in name else "tex"
        change(expr+".get_image()", 'preload("res://scripts/web_enemy_art.gd").pixels('+expr+')')
    elif name == "greybox/scripts/kinds/roller.gd":
        change("task = WorkerThreadPool.add_task(_read_ahead.bind(paths))","pass")
        a=text.index("\t\tif textures.has(path):",text.index("func frame(k: String"))
        b=text.index("\n\tfunc paint(",a)
        text=text[:a]+'\t\treturn {tex=preload("res://scripts/web_enemy_art.gd").texture(path), off=-m.pivot_px}\n\n'+text[b:]
    elif name in ("greybox/scripts/kinds/ox.gd","greybox/scripts/kinds/bat.gd","greybox/scripts/bosses/boss_winter.gd"):
        change('ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read(file))', 'preload("res://scripts/web_enemy_art.gd").texture(file)')
        if name.endswith("boss_winter.gd"):
            change('ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read(sd.path_join(k + ".png")))', 'preload("res://scripts/web_enemy_art.gd").texture(sd.path_join(k + ".png"))')
    elif name in ("greybox/scripts/kinds/robins.gd","greybox/scripts/kinds/evergreen.gd"):
        change('ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read(path))', 'preload("res://scripts/web_enemy_art.gd").texture(path)')
    elif name == "greybox/scripts/bosses/creeper_art.gd":
        change('ImageTexture.create_from_image(ART.picture("creeper/%s.png" % k))', 'preload("res://scripts/web_enemy_art.gd").texture(ART.dir().path_join("creeper/%s.png" % k))')
    elif name == "greybox/scripts/bosses/thorn_art.gd":
        change('ImageTexture.create_from_image(preload("res://scripts/web_image.gd").read(root.path_join(k + ".png")))', 'preload("res://scripts/web_enemy_art.gd").texture(root.path_join(k + ".png"))')
    elif name == "greybox/scripts/bosses/giant_art.gd":
        a=text.index("\tvar im :=",text.index("static func picture("))
        b=text.index("\n\n",a)
        text=text[:a]+'\treturn preload("res://scripts/web_enemy_art.gd").texture(dir().path_join(file))'+text[b:]
    elif name == "greybox/scripts/bosses/stag_art.gd":
        a=text.index("\n",text.index("func read(list:"))
        b=text.index("\nfunc _read(",a)
        text=text[:a]+'\n\tpass\n\n'+text[b:]
        change('ImageTexture.create_from_image(picture(f))', 'preload("res://scripts/web_enemy_art.gd").texture(dir().path_join(f))')
        change('ImageTexture.create_from_image(picture("parts/%s.png" % k))', 'preload("res://scripts/web_enemy_art.gd").texture(dir().path_join("parts/%s.png" % k))')
    elif name == "greybox/scripts/kinds/sunflower.gd":
        change(
            "= tex[strip][phase]",
            '= preload("res://scripts/web_enemy_art.gd").frame(tex[strip][phase])',
        )
    elif name == "greybox/scripts/campaign_save.gd":
        change(
            'session_lock.listen(34000 + int(OS.get_user_data_dir().hash() % 20000), "127.0.0.1")',
            "OK",
        )  # Web Locks owns the browser profile.
    elif name == "hearth/visit.gd":
        change('if leaving:\n\t\tfade.color.a', 'if leaving:\n\t\tvar dest: String = "tutorial" if leaving_for_practice else preload("res://scripts/web_rooms.gd").departure_room\n\t\tif main.campaign_return != "" and not dest.is_empty():\n\t\t\tvar page := JavaScriptBridge.get_interface("window")\n\t\t\tif int(page.campaignExitState(page.selectCampaignExit(dest, main.bearer))) != 1:\n\t\t\t\treturn\n\t\tfade.color.a')
        change(
            'OS.get_data_dir().path_join("Godot/app_userdata/Little Flame greybox").path_join(name)',
            '"user://".path_join(name)',
        )
    elif name == "greybox/scripts/opening.gd":
        change('get_tree().change_scene_to_file.call_deferred("res://main.tscn")', 'var preview = load("res://scripts/main.gd").new()\n\t\t\tvar target: String = preview._b1_entry().level\n\t\t\tpreview.free()\n\t\t\tif await preload("res://scripts/web_loading.gd").wait_for_exit(self,target):\n\t\t\t\tget_tree().change_scene_to_file.call_deferred("res://main.tscn")')
        change('get_tree().change_scene_to_file.call_deferred("res://scenes/season_hearth.tscn")', 'if await preload("res://scripts/web_loading.gd").wait_for_exit(self,"hearth"):\n\t\tJavaScriptBridge.get_interface("window").dismissCampaignStory()\n\t\tget_tree().change_scene_to_file.call_deferred("res://scenes/season_hearth.tscn")')
        change(
            "Release.title(self, _start,",
            "JavaScriptBridge.eval('document.documentElement.dataset.scene=\"title\"')\n\tRelease.title(self, _start,",
        )
        change(
            'film.stream = _movie("film/storybook-full.ogv")',
            """var page := JavaScriptBridge.get_interface("window")
        preload("res://scripts/web_rooms.gd").install(get_tree())
        page.playCampaignStory()
        while str(page.campaignMovieState) == "playing":
            await get_tree().process_frame
        var failed := str(page.campaignMovieState) == "error"
        if not failed:
            _enter_hearth()
            return
        page.dismissCampaignStory()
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
    if name in ("greybox/scripts/main.gd","greybox/scripts/season_visit.gd","greybox/scripts/opening.gd"):
        rooms = 'preload("res://scripts/web_rooms.gd")'
        for scene in ("res://scenes/season_hearth.tscn","res://main.tscn"):
            text = text.replace(f'get_tree().change_scene_to_file.call_deferred("{scene}")',f'{rooms}.enter(self,"{scene}")')
        if name == "greybox/scripts/main.gd":
            change('CampaignSave.checkpoint(true)\n\tJavaScriptBridge.get_interface("window").beginCampaignTransition()\n\tget_tree().reload_current_scene()',
                   'CampaignSave.checkpoint(true)\n\tJavaScriptBridge.get_interface("window").beginCampaignTransition()\n\t'+rooms+'.enter(self,"res://main.tscn")')
            change('JavaScriptBridge.get_interface("window").campaignRoadReady(level_name)', rooms+'.drawn(self)\n\tJavaScriptBridge.get_interface("window").campaignRoadReady(level_name)')
        elif name == "greybox/scripts/season_visit.gd":
            change('JavaScriptBridge.get_interface("window").campaignHearthReady()', rooms+'.drawn(self)\n\tJavaScriptBridge.get_interface("window").campaignHearthReady()')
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


def enemy_folders():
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
    for source in (ROOT/"greybox/scripts/kinds").glob("*.gd"):
        code = source.read_text(encoding="utf8")
        found = re.search(r'(?:\bprepare\(|\bArt\.of\(|var folder := )"([\w/]+)"',code)
        if found and (ROOT/"enemies"/found[1]/"set").is_dir():
            folders[source.stem] = "enemies/"+found[1]+"/set"
    return folders


def extra_cast():
    return {
        "swan_ledge": ["enemies/briar_swans/set"], "swan_water": ["enemies/briar_swans/set"],
        "bat": ["enemies/dusk_bats/set"], "ox": ["enemies/frost_ox/set","enemies/frost_ox/fx"],
        "roller": ["enemies/sun_rollers/"+p for p in ("set","set2","fx","fx2")],
        "boss_autumn": ["enemies/briar_stag/set"], "boss_summer": ["enemies/harvest_giant/set"],
        "boss_winter": ["enemies/white_owl/set"],
        "boss_spring": [p.relative_to(ROOT).as_posix() for root in ("bear","bear2")
                        for p in (ROOT/"greybox/art"/root).iterdir() if (p/"moves.json").is_file() and p.name not in ("set","set2","set3")],
    }


def room_dependencies(files, folders, enemies, poses):
    locomotion = defaultdict(set)
    by_directory = defaultdict(set)
    common = set()
    rival_packs = set()
    swan_packs = set()
    for name, (pack, *_) in files.items():
        parts = name.split("/")
        by_directory[name.rpartition("/")[0]].add(pack)
        if (
            name.startswith("greybox/art/swan-sheets/")
            or name == "enemies/briar_swans/set/moves.json"
        ):
            swan_packs.add(pack)
        if name.startswith("greybox/art/rival/web-atlases/"):
            rival_packs.add(pack)
        if name.startswith(("greybox/art/her/", "greybox/art/characters/")):
            offset = 4 if parts[2] == "characters" else 3
            actor = "/".join(parts[1:offset])
            pose = "/".join(parts[offset:]).removesuffix(".png")
            # The player uses individual frames for actions without a baked sheet.
            if actor in poses and (parts[offset] == "web-atlases" or name.endswith(".json")
                    or (name.endswith(".png") and pose not in poses[actor])):
                locomotion[parts[3] if offset == 4 else "autumn"].add(pack)
        if name.startswith(("audio/sfx/", "greybox/art/fx2x/web-atlases/", "greybox/art/spells2x/web-atlases/")):
            common.add(pack)
    extras = extra_cast()
    deps = {}
    casts = {}
    for level in (ROOT / "greybox/levels").glob("*.txt"):
        room = ROOT / "levels/rooms" / level.stem
        grid = level.read_text(encoding="utf8").partition("---")[2]
        cast = ROOT / "greybox/biome1/cast" / (room.name + ".txt")
        source = level.read_text(encoding="utf8") + (
            "\n" + cast.read_text(encoding="utf8") if cast.exists() else ""
        )
        tokens = set(
            re.findall(
                r"\w+", "\n".join(line.split(";")[0] for line in source.splitlines())
            )
        )
        boss_script = ROOT / "greybox/scripts/bosses" / (room.name + ".gd")
        if boss_script.is_file():
            tokens.update(re.findall(r'_spawn_kind\("([\w]+)"', boss_script.read_text(encoding="utf8")))
        season = next((s for s in ("summer", "autumn", "winter", "night") if s in room.name.split("_")), "spring")
        packs = common | by_directory.get("greybox/art/anim/" + room.name, set())
        if "Y" in grid:
            pyre = "pyre" if season == "spring" else "pyre_" + season
            packs.update(by_directory.get("greybox/ui/art/" + pyre, ()))
        friend = re.search(r"^friend ([^|\r\n]+)\|", source, re.M)
        if friend:
            name = friend[1].lower()
            packs.update(by_directory.get("greybox/ui/art/friends/" + name, ()))
            portrait = files.get("greybox/ui/art/portraits/" + name + ".png")
            if portrait:
                packs.add(portrait[0])
        if tokens & {"swan_ledge", "swan_water"}:
            packs.update(swan_packs)
        if "C" in grid:
            packs.update(rival_packs)
        if "s" in grid or ("C" not in grid and any(marker in grid for marker in "abcd")):
            tokens.add("shade")
        if room.name != "tutorial" and "H" in grid:
            gates = (ROOT/"greybox/scripts/main.gd").read_text(encoding="utf8").split("const GATE_SHADES := {",1)[1].split("}",1)[0]
            tokens.update(re.findall(r'"(\w+)"', re.search(r"\b"+season+r"\s*=\s*\[([^\]]+)\]",gates)[1]))
            if season in ("summer","autumn"):tokens.add("brute")
            if season == "autumn":tokens.add("spit")
        bases = {folders[kind] for kind in tokens & folders.keys()}
        for kind in tokens | {room.name}:
            bases.update(extras.get(kind, []))
        casts[room.name] = sorted(b for b in bases if b in enemies or b=="enemies/briar_swans/set")
        for base in casts[room.name]:
            sheets = [row[0] for row in enemies.get(base, {}).values()]
            packs.update(
                files[path.replace("res://", "greybox/")][0] for path in set(sheets)
            )
            for path in (base + "/moves.json", base.rsplit("/",1)[0] + "/touch.json", base.rsplit("/",1)[0] + "/accepted/sha1.json"):
                if path in files:
                    packs.add(files[path][0])
        deps[room.name] = sorted(packs)
    return deps, {key: sorted(value) for key, value in locomotion.items()}, casts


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
    enemy_pages = {}
    swans = bake_swans(ROOT, CACHE, PACKS, sources, manifest, enemy_pages)
    bundle_sheets(sorted({r[0].replace("res://","greybox/",1) for r in swans.values()}),PACKS,manifest)
    # Small web-only files are installed by the loader directly.
    bootstrap = {
        ("greybox/scripts/" + n): (HERE / n).read_text(encoding="utf8")
        for n in (
            "web_image.gd",
            "web_loading.gd",
            "web_poses.gd",
            "web_swans.gd",
            "web_enemy_art.gd",
            "web_rooms.gd",
        )
    }
    bootstrap["greybox/.godot/global_script_class_cache.cfg"] = "list=[]\n"
    sizes = {}
    paint_sizes = {}
    for name in manifest:
        if name.startswith(("levels/rooms/", "hearth/art/")) and name.endswith((".png", ".webp")):
            with Image.open(ROOT / name) as source:
                w, h = source.size
            if road_sheet(name):
                sizes[name] = (w, h)
                w, h = (w + 1) // 2, (h + 1) // 2
            elif name.startswith("hearth/art/"):
                scale = hearth_sheet_scale(name)
                w, h = (w + scale - 1) // scale, (h + scale - 1) // scale
            paint_sizes[name] = (w, h)
    bootstrap["greybox/web_room_sizes.json"] = compact(sizes).decode()
    bootstrap["greybox/web_paint_sizes.json"] = compact(paint_sizes).decode()
    bootstrap["greybox/web_swans.json"] = compact(swans).decode()
    bootstrap["greybox/web_poses.json"] = compact(poses).decode()
    folders = enemy_folders()
    enemies = {}
    extra = set().union(*extra_cast().values()) - {"enemies/briar_swans/set"}
    for base in sorted(set(folders.values()) | extra):
        folder = ROOT / base
        if folder.is_dir():
            prefix = "greybox/art/road-enemies/" + base.replace("/","-")
            enemies[base] = bake_set(
                base,
                folder,
                CACHE / "road-enemy-gpu-v1",
                PACKS,
                sources,
                manifest,
                prefix, enemy_pages,
            )
            bundle_sheets(sorted({row[0].replace("res://", "greybox/", 1) for row in enemies[base].values()}), PACKS, manifest)
    bootstrap["greybox/web_enemies.json"] = compact(enemies).decode()
    bootstrap["greybox/web_enemy_pages.json"] = compact(enemy_pages).decode()
    deps, walk, casts = room_dependencies(manifest, folders, enemies, poses)
    doc = {
        "files": manifest,
        "bootstrap": bootstrap,
        "dependencies": deps,
        "locomotion": walk,
        "casts": casts,
        "rivals": sorted(room for room in casts if "C" in (ROOT/"greybox/levels"/(room+".txt")).read_text(encoding="utf8").partition("---")[2]),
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
