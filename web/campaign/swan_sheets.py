"""Pack the Swan Mere's original animation crops and hit points for browser playback."""

import hashlib
import io
import json

from PIL import Image


def bake_swans(root, cache, packs, sources, files):
    base = "enemies/briar_swans/set"
    folder = root / base
    moves = json.loads((folder / "moves.json").read_bytes())
    frames = list(
        dict.fromkeys(
            name for move in moves["moves"].values() for name in move["frames"]
        )
    )
    receipts = cache / "swan-sheets-v1"
    receipts.mkdir(exist_ok=True)
    result = {}
    for first in range(0, len(frames), 12):
        batch = frames[first : first + 12]
        recipe = [moves["pivot"], [(name, sources[f"{base}/{name}"]) for name in batch]]
        key = hashlib.sha256(json.dumps(recipe).encode()).hexdigest()
        receipt = receipts / (key + ".json")
        entry = json.loads(receipt.read_bytes()) if receipt.is_file() else {}
        if not entry or not (packs / entry["pack"]).exists():
            entry = make_sheet(folder, batch, moves["pivot"], packs)
            receipt.write_text(json.dumps(entry), encoding="utf8")
        path = f"greybox/art/swan-sheets/{first}.webp"
        files[path] = (entry["pack"], 0, entry["length"], 0)
        for name, frame in entry["frames"].items():
            result[name] = ["res://" + path.removeprefix("greybox/"), *frame]
    return result


def head_point(name, crop, left, top, pivot):
    if name.startswith(("strike", "stretched", "stoop")):
        alpha = crop.getchannel("A").load()
        # Same right-to-left, every-other-pixel scan as b1_swans._read.
        for x in range(crop.width - 1, -1, -2):
            rows = [y for y in range(0, crop.height, 2) if alpha[x, y] >= 128]
            if rows:
                return [
                    x - 30 + left - pivot[0],
                    sum(rows) / len(rows) + top - pivot[1],
                ]
    return [0, 0]


def make_sheet(folder, names, pivot, packs):
    entries = {}
    crops = []
    x = y = row_height = width = 0
    for name in names:
        with Image.open(folder / name) as raw:
            image = raw.convert("RGBA")
            bounds = image.getchannel("A").getbbox() or (0, 0, 1, 1)
            crop = image.crop(bounds)
        if x and x + crop.width + 2 > 2048:
            y += row_height
            x = row_height = 0
        entries[name] = [
            x + 1,
            y + 1,
            crop.width,
            crop.height,
            *bounds[:2],
            *head_point(name, crop, *bounds[:2], pivot),
        ]
        crops.append((crop, x + 1, y + 1))
        x += crop.width + 2
        width = max(width, x)
        row_height = max(row_height, crop.height + 2)
    atlas = Image.new("RGBA", (width, y + row_height))
    for crop, left, top in crops:
        atlas.paste(crop, (left, top))
    data = io.BytesIO()
    atlas.save(data, "WEBP", quality=90, method=2)
    payload = data.getvalue()
    pack = hashlib.sha256(payload).hexdigest()[:32] + ".bin"
    if not (packs / pack).exists():
        (packs / pack).write_bytes(payload)
    return {"frames": entries, "pack": pack, "length": len(payload)}
