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
    bear = base.startswith("greybox/art/bear2/")
    # The flood transformation has taller frames. Bound its page height on WebGL.
    batch_size = 6 if base == "greybox/art/bear2/new3f" else 12
    for first in range(0, len(frames), batch_size):
        batch = frames[first : first + batch_size]
        recipe = [pivot, [(name, sources[f"{base}/{name}"]) for name in batch]]
        if bear:
            recipe.append("bear-75-padded-bc3-v1")
        key = hashlib.sha256(json.dumps(recipe).encode()).hexdigest()
        receipt = receipts / (key + ".json")
        entry = json.loads(receipt.read_bytes()) if receipt.is_file() else {}
        if not entry or not (packs / entry["pack"]).exists():
            entry = make_sheet(folder, batch, pivot, packs, resolution=0.75 if bear else 1.0)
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


def make_sheet(folder, names, pivot, packs, *, resolution=1.0):
    # Reduced pages need a transparent gutter wider than the resize filter and BC3 block.
    padding = 8 if resolution < 1.0 else 1
    entries = {}
    crops = []
    x = y = row_height = width = 0
    for name in names:
        with Image.open(folder / name) as raw:
            image = raw.convert("RGBA")
            bounds = image.getchannel("A").getbbox() or (0, 0, 1, 1)
            crop = image.crop(bounds)
        if x and x + crop.width + 2 * padding > 2048:
            y += row_height
            x = row_height = 0
        entries[name] = [
            x + padding,
            y + padding,
            crop.width,
            crop.height,
            *bounds[:2],
            *(
                head_point(name, crop, *bounds[:2], pivot)
                if pivot is not None
                else image.size
            ),
        ]
        crops.append((crop, x + padding, y + padding))
        x += crop.width + 2 * padding
        width = max(width, x)
        row_height = max(row_height, crop.height + 2 * padding)
    atlas = Image.new("RGBA", ((width+3)//4*4,(y+row_height+3)//4*4))
    for crop, left, top in crops:
        atlas.paste(crop, (left, top))
    logical = atlas.size
    if resolution != 1.0:
        import ispc_texcomp

        dimensions = tuple(max(4, 4 * round(size * resolution / 4)) for size in logical)
        atlas = atlas.resize(dimensions, Image.Resampling.LANCZOS)
        surface = ispc_texcomp.RGBASurface(atlas.tobytes(), *atlas.size)
        blocks = ispc_texcomp.compress_blocks_bc3(surface)
    else:
        data = io.BytesIO()
        atlas.save(data, "DDS", pixel_format="DXT5")
        blocks = data.getvalue()[128:]
    payload = zlib.compress(blocks, 3)
    pack = hashlib.sha256(payload).hexdigest()[:32] + ".bin"
    if not (packs / pack).exists():
        (packs / pack).write_bytes(payload)
    return {"frames": entries, "pack": pack, "length": len(payload), "size": [*atlas.size,*logical] if atlas.size != logical else atlas.size}
