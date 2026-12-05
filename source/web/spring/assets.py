"""540p assets for the Spring walk. Only the current room's paintings and cast are mounted."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from web.brook import assets as brook
from web.brook.assets import GREYBOX, ROOT, copy_file, read_json, webp, write_json


FRIENDS = {"friend_spring_briar_nurse": "hettie", "friend_spring_budwick": "nubbin",
           "friend_spring_petalveil": "fenna", "friend_spring_rainbell_hopper": "plink"}
ROOMS = ("tutorial", *(f"spring_0{i}" for i in range(1, 6)), "spring_wave_01",
         "b1_roots", "b1_warren", "b1_ledges", "b1_deep", *(f"b1_wave_0{i}" for i in range(2, 7)),
         "b1_purse", "b1_spring", "b1_market", *FRIENDS, "elite_spring", "boss_spring", "b1_border")


def copy_assets(source, dest, extensions):
    for file in source.rglob("*"):
        if file.suffix in extensions and file.is_file():
            copy_file(file, dest / file.relative_to(source))


def ui_folder(dest, folder, scale):
    source = GREYBOX / "ui/art" / folder
    target = dest / "ui/art" / folder
    sizes = {}
    for file in sorted(source.glob("*.png")):
        sizes[file.stem] = webp(file, target / (file.stem + ".webp"), scale)
    for file in source.glob("*.json"):
        copy_file(file, target / file.name)
    write_json(target / "sizes.json", sizes)


def stage_common(project, scale):
    extras = tuple(kind for kind in ("shade_great", "shade_long", "shade_snuff", "shade_cloak")
                   if (ROOT / "enemies" / kind / "accepted/sha1.json").is_file())
    brook.stage_assets(project, scale, room="tutorial", room_stager=lambda *_: None, cast=(*brook.CAST, *extras))
    for name in ("card.png", "goods-oatcake.png"):
        copy_file(GREYBOX / "ui/art" / name, project / "ui/art" / name)
    ui_folder(project, "icons", scale)
    ui_folder(project, "icons/loose", scale)
    ui_folder(project, "portraits", scale)
    copy_assets(GREYBOX / "art/underroot", project / "art/underroot", {".webp", ".ogg"})
    copy_assets(ROOT / "audio/lines", project / "audio/lines", {".mp3", ".ogg", ".wav"})
    copy_assets(ROOT / "notes/lines", project / "ui/lines", {".txt"})
    for file in (GREYBOX / "art/portal").glob("*.png"):
        # Only this walk's gateways: view_<room> and mask_<room>_<doorway>.
        kind, _, room = file.stem.partition("_")
        if kind == "view" and room not in ROOMS or kind == "mask" and room.rpartition("_")[0] not in ROOMS:
            continue
        target = project / "art/portal" / file.name
        if file.name.startswith("view_"):
            webp(file, target.with_suffix(".webp"), scale)
        else:
            copy_file(file, target)
    # The rival shares these moves with the player's spell. Her remaining moves are streamed.
    copy_file(GREYBOX / "art/fx2x/rival_hits.json", project / "art/fx2x/rival_hits.json")
    copy_file(GREYBOX / "art/fx2x/fx.json", project / "art/fx2x/fx.json")
    # A new walk may restart after a death from any room.
    copy_file(GREYBOX / "art/title/music.mp3", project / "art/title/music.mp3")
    webp(GREYBOX / "art/title/title-screen.png", project / "art/title/title-screen.webp", scale)


def stage_rival(dest, scale):
    rival = GREYBOX / "art/rival"
    for name in read_json(rival / "rival.json"):
        for frame in (rival / name).glob("*.png"):
            webp(frame, dest / "art/rival" / name / (frame.stem + ".webp"), scale)
    for move in (GREYBOX / "art/fx2x").glob("rival_*"):
        for file in move.glob("*.png"):
            webp(file, dest / "art/fx2x" / move.name / (file.stem + ".webp"), scale * 0.5)


def stage_room_extras(dest, room, scale):
    copy_assets(GREYBOX / "art/anim" / room, dest / "art/anim" / room, {".png", ".webp", ".json"})
    if room == "spring_02":
        for name in ("foliage.webp", "lily.webp"):
            copy_file(GREYBOX / "art/brook" / name, dest / "art/brook" / name)
    elif room in FRIENDS:
        ui_folder(dest, "friends/" + FRIENDS[room], scale)
    elif room == "b1_market":
        ui_folder(dest, "brogan", scale)
        for name in ("brogan.png", "cart-only.png"):
            copy_file(GREYBOX / "ui/art" / name, dest / "ui/art" / name)
    elif room == "b1_border":
        ui_folder(dest, "pyre", scale)
    elif room == "tutorial":
        copy_assets(ROOT / "audio/narration", dest / "audio/narration", {".mp3", ".ogg", ".wav"})
    elif room == "boss_spring":
        source = GREYBOX / "art/bear"
        for file in source.rglob("moves.json"):
            data = read_json(file)
            data["scale"] *= scale
            write_json(dest / "art/bear" / file.relative_to(source), data)
        for file in source.rglob("*.webp"):
            webp(file, dest / "art/bear" / file.relative_to(source), scale)
    elif room == "elite_spring":
        # Swan head strikes use the full-size painted silhouette for their reach.
        source = ROOT / "enemies/briar_swans/set"
        target = dest / "enemies/briar_swans/set"
        moves = read_json(source / "moves.json")
        for move in moves["moves"].values():
            move["frames"] = [str(Path(f).with_suffix(".webp")) for f in move["frames"]]
        write_json(target / "moves.json", moves)
        for file in source.glob("*.png"):
            webp(file, target / (file.stem + ".webp"), 1)


def stage_hearth(work):
    court = work / "rooms/hearth"
    copy_file(ROOT / "hearth/layout.json", court / "hearth/layout.json")
    copy_assets(ROOT / "hearth/art", court / "hearth/art", {".json", ".svg"})
    models = ROOT / "hearth/models"
    layout = read_json(ROOT / "hearth/layout.json")
    names = {"wall", "gate2", "pit"}
    names.update(prop["model"] for prop in layout["props"] if "model" in prop)
    for name in sorted(names):
        low = models / (name + "-low.glb")
        copy_file(low if low.is_file() else models / (name + ".glb"),
                  work / "rooms/hearth_models/hearth/models" / (name + ".glb"))
    copy_assets(ROOT / "audio/hearth", court / "audio/hearth", {".wav", ".ogg"})
    copy_file(ROOT / "audio/music/hearth.ogg", court / "audio/music/hearth.ogg")
    # Preserve sprite sheet and normal map dimensions. Their pixel pivots position the actors.
    for source in (ROOT / "hearth/art").rglob("*.png"):
        dest = court / source.relative_to(ROOT).with_suffix(".webp")
        webp(source, dest, 1, mask=source.stem.endswith("_n"))
    for source in (ROOT / "portraits").glob("*.png"):
        webp(source, court / "portraits" / (source.stem + ".webp"), 0.75)


def stage_art(work, scale=0.5):
    jobs = [(stage_common, work / "project", scale), (stage_rival, work / "rooms/rival", scale),
            (stage_hearth, work)]
    for room in ROOMS:
        dest = work / "rooms" / room
        jobs.append((stage_room_extras, dest, room, scale))
        jobs.append((brook.stage_paintings, dest, scale, room))
    with ThreadPoolExecutor(max_workers=4) as pool:
        futures = [pool.submit(fn, *args) for fn, *args in jobs]
        for future in futures:
            future.result()
