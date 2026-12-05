"""Bake the browser player's common animations into cropped, padded texture atlases."""

import hashlib
import io
import json
import math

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
    for base in [
        "greybox/art/her",
        *(f"greybox/art/characters/{k}" for k in ("spring", "summer", "winter")),
    ]:
        actor = {}
        for move in sorted(MOVES):
            frames = sorted((root / base / move).glob("[0-9][0-9][0-9].png"))
            for first in range(0, len(frames), 24):
                batch = frames[first : first + 24]
                digest = hashlib.sha256()
                for file in batch:
                    digest.update(file.stem.encode())
                    digest.update(sources[file.relative_to(root).as_posix()].encode())
                receipt = folder / (digest.hexdigest() + ".json")
                meta = json.loads(receipt.read_bytes()) if receipt.exists() else {}
                if not meta or not (packs / meta["blob"]).exists():
                    meta = sheet(batch, packs)
                    receipt.write_text(json.dumps(meta), encoding="utf8")
                name = f"{base}/web-atlases/{move}-{first}.webp"
                manifest[name] = (meta["blob"], 0, meta["length"], 0)
                for frame, region in meta["frames"].items():
                    actor[move + "/" + frame] = [
                        "res://" + name.removeprefix("greybox/"),
                        *region,
                    ]
        poses[base.removeprefix("greybox/")] = actor
    return poses


def sheet(files, packs):
    crops = []
    for file in files:
        with Image.open(file) as raw:
            im = raw.convert("RGBA")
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
