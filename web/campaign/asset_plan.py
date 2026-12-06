"""Compile room and loadout resources from the game's own Godot inspection pass."""
import argparse
from collections import defaultdict
import gzip
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def inspect_game(*level_files):
    engine = os.getenv("GODOT") or shutil.which("godot") or Path.home() / "tools/godot/Godot_v4.7.2-stable_win64_console.exe"
    with tempfile.TemporaryDirectory(prefix="sunwise-asset-plan-") as tmp:
        target = Path(tmp) / "catalog.json"
        result = subprocess.run([str(engine), "--headless", "--path", str(ROOT / "greybox"),
            "--script", str(HERE / "inspect_assets.gd"), "--", str(target), *map(str, level_files)],
            capture_output=True, text=True, encoding="utf8", errors="replace", timeout=120)
        if result.returncode or not target.exists() or "SCRIPT ERROR:" in result.stderr:
            raise RuntimeError("Godot asset inspection failed.\n" + result.stdout + result.stderr)
        return json.loads(target.read_bytes())


def actor_roots(catalog):
    return {path for table in ("rooms", "items") for entry in catalog[table].values() for path in entry["sets"]}


def compile_plan(files, catalog, enemies, swans, poses):
    directories = defaultdict(set)
    trees = defaultdict(set)
    actors = defaultdict(set)
    active_bodies = {school["player"] for school in catalog["schools"].values()}
    for path, (pack, *_) in files.items():
        directory = path.rpartition("/")[0]
        directories[directory].add(pack)
        parent = directory
        while parent:
            trees[parent].add(pack)
            parent = parent.rpartition("/")[0]
        base = directory.rpartition("/")[0]
        if base in active_bodies:
            actor = poses.get(base.removeprefix("greybox/"), {})
            frame = path[len(base)+1:].removesuffix(".png")
            if "/web-atlases/" in path or (path.endswith(".png") and frame not in actor):
                actors[base].add(pack)
        if directory in active_bodies and path.endswith(".json"):
            actors[directory].add(pack)

    def packs_for(paths):
        packs = set()
        for path in paths:
            if path in files:
                packs.add(files[path][0])
            elif path in trees:
                packs.update(trees[path])
            else:
                raise ValueError("Asset provider requested a missing file or directory: " + path)
        return packs

    sheets = {**enemies, **swans}
    pages = {base: sorted({row[0] for row in rows.values()}) for base, rows in sheets.items()}
    set_packs = {}
    for base in sorted(actor_roots(catalog)):
        if not pages.get(base):
            raise ValueError("No baked animation pages for " + base)
        metadata = [base + "/moves.json", base.rpartition("/")[0] + "/touch.json",
                    base.rpartition("/")[0] + "/accepted/sha1.json"]
        set_packs[base] = sorted(packs_for([p.replace("res://","greybox/") for p in pages[base]]
                                           + [p for p in metadata if p in files]))

    common = set()
    for directory in ("audio/sfx", "audio/lines", "greybox/art/fx2x/web-atlases", "greybox/art/spells2x/web-atlases",
                      "greybox/art/pickups", "greybox/art/portal"):
        common.update(trees[directory])
    # Scripts, shaders, fonts and shared effect metadata stay available after the boot cache is evicted.
    effect_dirs = {"greybox/art", "greybox/art/fx2x", "greybox/art/spells2x", catalog["apparition"]["player"]}
    common.update(row[0] for path, row in files.items() if path.endswith((".gd", ".gdshader", ".gdshaderinc", ".otf"))
                  or (path.endswith(".json") and path.rpartition("/")[0] in effect_dirs))
    apparition = catalog["apparition"]
    body = poses[apparition["player"].removeprefix("greybox/")]
    common.update(packs_for({row[0].replace("res://", "greybox/") for frame, row in body.items()
                             if frame.split("/")[0] in apparition["moves"] and int(frame.split("/")[1]) < apparition["frames"]}))
    # Any school can open the shared HUD and reward screens; icons specific to held
    # items and schools are added separately.
    common.update(directories["greybox/ui/art"])
    common.update(directories["greybox/ui/art/icons"])
    items = {}
    for key, item in catalog["items"].items():
        packs = packs_for([item["icon"]])
        for base in item["sets"]:
            packs.update(set_packs[base])
        items[key] = {**item, "packs": sorted(packs)}

    schools = {}
    for key, school in catalog["schools"].items():
        packs = actors[school["player"]] | packs_for([*school["paths"], school["icons"]])
        # Night uses the rival's original individual frames as well as baked pages.
        if not packs:
            raise ValueError("No assets for playable character " + key)
        schools[key] = {**school, "packs": sorted(packs)}

    files_by_season = defaultdict(list)
    for path in files:
        directory, _, name = path.rpartition("/")
        if directory == "greybox/art" and "_" in name:
            files_by_season[name.split("_", 1)[0]].append(path)
    rooms = {}
    for room, facts in catalog["rooms"].items():
        friend = facts["friend"]
        season = facts["season"]
        paths = [p for p in [facts["music"], *facts["narration"]] if p in files]
        paths.extend(facts["actor_files"])
        paths.extend(p for p in files_by_season[season])
        for directory in ("greybox/art/anim/" + room, "levels/rooms/" + room + "/build"):
            if directory in trees:
                paths.append(directory)
        offers = []
        if friend:
            speaker = friend["speaker"]
            paths.extend(p for p in ("greybox/ui/art/friends/" + speaker,
                "greybox/ui/art/portraits/" + speaker + ".png") if p in trees or p in files)
            if friend["kind"] == "market":
                offers = sorted(items)
                paths.extend(p for p in ("greybox/ui/art/brogan", "greybox/ui/art/portraits/brogan.png")
                             if p in trees or p in files)
            elif friend["trinket"] in items:
                offers.append(friend["trinket"])
        if facts["fire"]:
            pyre = "greybox/ui/art/" + ("pyre" if season == "spring" else "pyre_" + season)
            if pyre in trees:
                paths.append(pyre)
        packs = packs_for(paths)
        for base in facts["sets"]:
            packs.update(set_packs[base])
        for item in offers:
            packs.update(items[item]["packs"])
        if facts["rival"]:
            packs.update(trees["greybox/art/rival/web-atlases"])
        rooms[room] = {**facts, "offers": offers, "resources": paths, "packs": sorted(packs)}
    layout = json.loads((ROOT / "hearth/layout.json").read_bytes())
    props = [p for p in layout["props"] if "later" not in p]
    model_names = set(layout["architecture"].values()) | {p["model"] for p in props if "model" in p}
    models = []
    for name in sorted(model_names):
        low = f"hearth/models/{name}-low.glb"
        models.append(low if low in files else f"hearth/models/{name}.glb")
    hearth_packs = packs_for(models) | trees["hearth/art/her"] | trees["hearth/art/bearers"]
    for person in layout["people"]:
        for key in ("art", "moving"):
            base = "hearth/art/" + person.get(key, "")
            hearth_packs.update(trees.get(base, ()))
            if base + ".png" in files:
                hearth_packs.add(files[base + ".png"][0])
    return {"hearth": {"models": models, "packs": sorted(hearth_packs)}, "wheel": catalog["wheel"],
            "rooms": rooms, "schools": schools, "items": items, "common": sorted(common), "pages": pages}


def main():
    parser = argparse.ArgumentParser(description="Inspect the same asset plan used by the browser.")
    parser.add_argument("--index", type=Path, help="Packed campaign manifest. Defaults to the latest local build.")
    parser.add_argument("--room", required=True)
    parser.add_argument("--bearer", default="autumn")
    parser.add_argument("--item", action="append", default=[])
    parser.add_argument("--files", action="store_true", help="List every file carried by the scheduled packs.")
    args = parser.parse_args()
    site = Path(os.getenv("SUNWISE_BUILD_CACHE", Path.home()/".cache/sunwise-campaign")) / "site"
    source = args.index or max(site.glob("campaign-*.json.gz"), key=lambda p: p.stat().st_mtime_ns)
    doc = json.loads(gzip.decompress(source.read_bytes()))
    plan = doc.get("assetPlan")
    if not plan:
        parser.error("This build predates asset plans. Run the campaign builder first.")
    if args.room == "hearth":
        hearth = plan["hearth"]
        detail = {"files": sorted(p for p, row in doc["files"].items() if row[0] in hearth["packs"])} if args.files else {}
        print(json.dumps({"build": source.name, "room": "hearth", **hearth, **detail}, indent=2))
        return
    try:
        room = plan["rooms"][args.room]
        school = plan["schools"][args.bearer]
        items = {name: plan["items"][name] for name in sorted(set(args.item + room["offers"]))}
    except KeyError as error:
        parser.error("Unknown room, bearer, or item: " + str(error))
    packs = sorted(set(plan["common"]).union(room["packs"], school["packs"], *(i["packs"] for i in items.values())))
    sets = sorted(set(room["sets"]).union(*(i["sets"] for i in items.values())))
    selected = set(packs)
    detail = {"files": sorted(path for path, row in doc["files"].items() if row[0] in selected)} if args.files else {}
    print(json.dumps({**detail, "build": source.name, "room": args.room, "bearer": args.bearer, "equipped": args.item,
        "player": school["player"], "spellResources": school["paths"], "possibleUpgrades": school["upgrades"],
        "roomResources": room["resources"], "casts": room["kinds"], "animationSets": sets,
        "possibleItems": room["offers"], "music": room["music"], "narration": room["narration"],
        "pages": sum(len(plan["pages"][s]) for s in sets), "packs": packs}, indent=2))


if __name__ == "__main__":
    main()
