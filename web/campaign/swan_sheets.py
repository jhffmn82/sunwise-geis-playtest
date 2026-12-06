"""Pack the Swan Mere's original animation crops and hit points for browser playback."""

import hashlib
import io
import json
import zlib

from PIL import Image


def bake_swans(root, cache, packs, sources, files, pages):
    base = "enemies/briar_swans/set"
    folder = root / base
    return bake_set(
        base,
        folder,
        cache / "swan-gpu-v1",
        packs,
        sources,
        files,
        "greybox/art/swan-sheets",
        pages, swan=True,
    )


def bake_set(base, folder, receipts, packs, sources, files, prefix, pages, swan=False):
    pivot = json.loads((folder / "moves.json").read_bytes())["pivot"] if swan else None
    frames = sorted(p.relative_to(folder).as_posix() for p in folder.rglob("*")
                    if p.suffix.lower() in {".webp",".png"} and base+"/"+p.relative_to(folder).as_posix() in sources)
    receipts.mkdir(exist_ok=True)
    result = {}
    for first in range(0, len(frames), 12):
        batch = frames[first : first + 12]
        recipe = [pivot, [(name, sources[f"{base}/{name}"]) for name in batch]]
        half = base.startswith("greybox/art/bear2/")
        if half:
            recipe.append("half")
        key = hashlib.sha256(json.dumps(recipe).encode()).hexdigest()
        receipt = receipts / (key + ".json")
        entry = json.loads(receipt.read_bytes()) if receipt.is_file() else {}
        if not entry or not (packs / entry["pack"]).exists():
            entry = make_sheet(folder, batch, pivot, packs, half)
            receipt.write_text(json.dumps(entry), encoding="utf8")
        path = f"{prefix}/{first}.bc3"
        files[path] = (entry["pack"], 0, entry["length"], 0)
        pages["res://" + path.removeprefix("greybox/")] = entry["size"]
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


def make_sheet(folder, names, pivot, packs, half=False, *, resolution=1.0):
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
            *(
                head_point(name, crop, *bounds[:2], pivot)
                if pivot is not None
                else image.size
            ),
        ]
        crops.append((crop, x + 1, y + 1))
        x += crop.width + 2
        width = max(width, x)
        row_height = max(row_height, crop.height + 2)
    atlas = Image.new("RGBA", ((width+3)//4*4,(y+row_height+3)//4*4))
    for crop, left, top in crops:
        atlas.paste(crop, (left, top))
    logical = atlas.size
    if half:
        atlas = atlas.resize((max(4,(atlas.width+7)//8*4),max(4,(atlas.height+7)//8*4)),Image.Resampling.LANCZOS)
    elif resolution != 1.0:
        dimensions = tuple(max(4, 4 * round(size * resolution / 4)) for size in logical)
        atlas = atlas.resize(dimensions, Image.Resampling.LANCZOS)
    data = io.BytesIO()
    atlas.save(data, "DDS", pixel_format="DXT5")
    payload = zlib.compress(data.getvalue()[128:], 3)
    pack = hashlib.sha256(payload).hexdigest()[:32] + ".bin"
    if not (packs / pack).exists():
        (packs / pack).write_bytes(payload)
    return {"frames": entries, "pack": pack, "length": len(payload), "size": [*atlas.size,*logical] if atlas.size != logical else atlas.size}
