"""Bake browser animation sheets for the player, rival, and painted effects."""

import hashlib
import io
import json
import math
from itertools import groupby

from PIL import Image

MOVES = {
    "stand",
    "start",
    "walk",
    "walk_start",
    "walk_stop",
    "jog",
    "sprint",
    "stop",
    "turn",
    "turn_stand",
    "jump",
    "fall",
    "land",
    "dash",
}


def bake(root, cache, packs, sources, manifest):
    folder = cache / "pose-atlases-v1"
    folder.mkdir(exist_ok=True)
    poses = {}
    characters = [
        "greybox/art/her",
        *(f"greybox/art/characters/{k}" for k in ("spring", "summer", "winter")),
    ]
    effects = json.loads((root / "greybox/art/fx2x/fx.json").read_bytes())
    rival_moves = [
        "stand",
        "sprint",
        "dash",
        "thrust1",
        "thrust2",
        "lunge",
        "parry",
        "flinch",
        "hurt",
        "squat",
        "rise",
        "fall",
        "defeat",
        "balestra",
        "fleche",
        "flurry",
        "roll",
        "aircut",
        "plunge",
    ]
    actors = [(base, MOVES, 1) for base in characters]
    actors.extend(
        [("greybox/art/fx2x", effects, 2), ("greybox/art/rival", rival_moves, 1)]
    )
    spell_effects = json.loads((root / "greybox/art/spells2x/fx.json").read_bytes())
    actors.append(("greybox/art/spells2x", spell_effects, 1))
    for base, moves, scale in actors:
        actor = {}
        for move in sorted(moves):
            frames = sorted((root / base / move).glob("[0-9][0-9][0-9].png"))
            for first in range(0, len(frames), 24):
                batch = frames[first : first + 24]
                digest = hashlib.sha256()
                if scale != 1:
                    digest.update(f"resize-{scale}".encode())
                for file in batch:
                    digest.update(file.stem.encode())
                    digest.update(sources[file.relative_to(root).as_posix()].encode())
                receipt = folder / (digest.hexdigest() + ".json")
                meta = json.loads(receipt.read_bytes()) if receipt.exists() else {}
                if not meta or not (packs / meta["blob"]).exists():
                    meta = sheet(batch, packs, scale)
                    receipt.write_text(json.dumps(meta), encoding="utf8")
                name = f"{base}/web-atlases/{move}-{first}.webp"
                manifest[name] = (meta["blob"], 0, meta["length"], 0)
                for frame, region in meta["frames"].items():
                    actor[move + "/" + frame] = [
                        "res://" + name.removeprefix("greybox/"),
                        *region,
                    ]
        poses[base.removeprefix("greybox/")] = actor
    # Keep related sheets in the same request while retaining random access to each page.
    atlas_names = sorted(name for name in manifest if "/web-atlases/" in name)
    for _, group in groupby(
        atlas_names, key=lambda name: name.split("/web-atlases/")[0]
    ):
        bundle_sheets(group, packs, manifest)
    return poses


def bundle_sheets(group, packs, manifest):
    buf = bytearray()
    entries = []

    def flush():
        if not entries:
            return
        blob = hashlib.sha256(buf).hexdigest()[:32] + ".bin"
        if not (packs / blob).exists():
            (packs / blob).write_bytes(buf)
        for name, offset, size in entries:
            manifest[name] = (blob, offset, size, 0)
        buf.clear()
        entries.clear()

    for name in group:
        blob, _, size, _ = manifest[name]
        if len(buf) + size > 2 * 1024**2:
            flush()
        entries.append((name, len(buf), size))
        buf.extend((packs / blob).read_bytes())
    flush()


def sheet(files, packs, scale):
    crops = []
    for file in files:
        with Image.open(file) as raw:
            im = raw.convert("RGBA")
            if scale != 1:
                im = im.reduce(scale)
            bounds = im.getchannel("A").getbbox() or (0, 0, 1, 1)
            left, top, right, bottom = bounds
            left = max(0, left - 8)
            top = max(0, top - 8)
            box = (left, top, min(im.width, right + 8), min(im.height, bottom + 8))
            crops.append((file.stem, im.crop(box), left, top, *im.size))
    w = max(c[1].width for c in crops) + 2
    h = max(c[1].height for c in crops) + 2
    cols = min(len(crops), max(1, min(6, 2048 // w)))
    atlas = Image.new("RGBA", (cols * w, math.ceil(len(crops) / cols) * h))
    frames = {}
    for i, (frame, im, left, top, cw, ch) in enumerate(crops):
        x = (i % cols) * w + 1
        y = (i // cols) * h + 1
        atlas.paste(im, (x, y))
        frames[frame] = [x, y, im.width, im.height, left, top, cw, ch]
    buf = io.BytesIO()
    atlas.save(buf, "WEBP", quality=92, method=2)
    data = buf.getvalue()
    blob = hashlib.sha256(data).hexdigest()[:32] + ".bin"
    if not (packs / blob).exists():
        (packs / blob).write_bytes(data)
    return {"blob": blob, "length": len(data), "frames": frames}
