"""Are a built room's ceilings on their lines, and level across the joins of its paintings?

Justin, 2026-11-24, of the under-root room: "some of these joins are really bad" (a ceiling's underside stepping in
straight-sided blocks where two play paintings meet: each had hung the ceiling at its own height).

  python tools/ceilings.py <room>

Reads rooms/<room>/build/play.png and map.txt. A ceiling is a run of solid blocks with open air under them. Along
each, in windows 30 px wide, measure the median edge of the roof. Stop at a clear gap before a floor or fern below it.
Pass line: every window between -12 and +24 px of the line, and no step over 12 px between neighbouring windows.
"""
import os, sys
import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
R = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import room as roomlib

CELL = 60


def underside(band):
    """Distance from the centre line to the roof, stopping at a 12 px air gap."""
    centre = len(band) // 2
    # A one-block shelf may have sky at the top of this 180 px search window.
    # Seed in its rock, looking up first if the underside is recessed.
    seed = centre - 24
    above = band[:seed + 1]
    anchor = np.where(above.any(axis=0), seed - above[::-1].argmax(axis=0),
                      seed + band[seed:centre + 1].argmax(axis=0))
    air = ~band
    gap = np.logical_and.reduce([air[i:i + len(band) - 11] for i in range(12)])
    gap &= np.arange(len(gap))[:, None] > anchor
    first = np.where(gap.any(axis=0), gap.argmax(axis=0), len(band))
    return np.where(band[:centre + 1].any(axis=0), first - 1 - centre, -centre - 1)


def main():
    name = sys.argv[1]
    b = os.path.join(R, "rooms", name, "build")
    g = roomlib.load(os.path.join(b, "map.txt"))
    op = np.asarray(Image.open(os.path.join(b, "play.png")).convert("RGBA"))[..., 3] > 128
    H, W = op.shape
    bad = n = 0
    worst_off = worst_step = 0.0
    for r in range(len(g) - 1):
        c = 0
        while c < len(g[0]):
            if not (g[r][c] == "#" and g[r + 1][c] not in "#"):
                c += 1
                continue
            c0 = c
            while c < len(g[0]) and g[r][c] == "#" and g[r + 1][c] not in "#":
                c += 1
            line = (r + 1) * CELL
            if c - c0 < 2 or line + 90 > H:
                continue
            band = op[line - 90:line + 90, c0 * CELL:c * CELL]
            low = underside(band)
            med = np.array([np.median(low[i:i + 30]) for i in range(30, band.shape[1] - 60, 30)])   # the ends are the walls'
            if not len(med):
                continue
            n += 1
            step = float(np.abs(np.diff(med)).max()) if len(med) > 1 else 0.0
            worst_off, worst_step = max(worst_off, float(np.abs(med).max())), max(worst_step, step)
            if med.min() < -12 or med.max() > 24 or step > 12:
                bad += 1
                at = int(np.argmax(np.abs(np.diff(med)))) if len(med) > 1 else 0
                print("  ceiling cols %3d-%3d y %4d: underside %+.0f to %+.0f px of its line, largest step %.0f px at x %d" % (
                    c0, c - 1, line, med.min(), med.max(), step, c0 * CELL + 30 + at * 30))
    print("CEILINGS (%s): %s (%d of %d off or stepped; furthest %.0f px, largest step %.0f px; the lines are -12..+24 and 12)" % (
        name, "PASS" if not bad else "FAIL", bad, n, worst_off, worst_step))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
