"""Tutorial: one room that teaches every control in order, movement first, the attacks and the flame last.

  python tools/room_tutorial.py [--show]     writes levels/tutorial.txt
  play.bat tutorial                          play it

Justin, 2026-11-23: "design a tutorial level, it should start with movement end with the different types of attacks
and a cast. And go through the full gambit of controls." The beats and what makes each control the way through are in
notes/tutorial.md. Heights are u: blocks above the floor she starts on.
"""
import sys
from roomkit import Kit

TOP = 34                                    # the room's top, in u
k = Kit("tutorial", "Tutorial", 482, TOP, TOP + 4)        # 30k + 32 blocks: the level painter's stretches
g = k.g


def clear(c0, c1, u0, u1):
    """Air in the cells between heights u0 and u1, columns c0 to c1."""
    for u in range(u0 + 1, u1 + 1):
        k.cells(c0, c1, u, ".")


def veil(c0, c1, u):
    for c in range(c0, c1 + 1):
        for r in range(0, k.row(u)):
            g[r][c] = "V"


# ---- 1 MOVE: flat, then a one-block step she vaults at a run
k.start(0, wall=TOP)
k.ground(0, 13, 0)
k.ground(14, 19, 1)
k.ground(20, 27, 0)

# ---- 2 JUMP: a box three high
k.ground(28, 35, 3)
k.ground(36, 45, 0)

# ---- 3 DOUBLE JUMP: a wall nine high (one jump and a ledge catch reach 7.6); its top is the glide's run-up
k.ground(46, 64, 9)

# ---- 4 GLIDE: a thorn pit 26 wide (a double jump and a dash cross 19 at most)
k.ground(65, 90, -1)
k.brambles(65, 90, -1)
k.ground(91, 127, 7)                            # the landing shelf: the dash and the slide are on it

# ---- 5 DASH: a shadow veil, shelf to sky; only a dash passes
veil(104, 105, 7)

# ---- 6 SLIDE: a wall with one block of air under it
k.block(114, 117, 8, TOP)
k.ground(128, 135, 0)

# ---- 7 WALLS: a shaft between two walls up to the high ground (u 14)
B = 14
k.block(130, 131, 3, TOP)
k.ground(136, 155, B)

# ---- 8 VINE: a thorn pit 50 wide (a glide and a dash cross 42 at most); one vine, 24 out
k.ground(156, 205, B - 6)
k.brambles(156, 205, B - 6)
k.vine(180, B - 1, length=12)
k.ground(206, 221, B)

# ---- 9 SWIM: a pool 19 wide under a ceiling three blocks over the banks
k.pool(222, 240, B)
k.ground(241, 255, B)
k.block(212, 252, B + 3, TOP)

# ---- 10 SWING: a bramble wall three thick under the same ceiling: three cuts, slash, backhand, spin
for c in (246, 247, 248):
    for u in (B + 1, B + 2, B + 3):
        k.cells(c, c, u, "B")

# ---- 11 RUNNING CUT: a pack of four on a long run, held in by a gate
k.ground(256, 300, B)
k.pack(B, 274, 276, 278, 280)
k.hold(292, B)

# ---- 12 DOWN STRIKE: a shelf 13 up, floating, over a wall that bars the way under it; three dummies to bounce off
k.ground(301, 362, B)
k.cells(301, 301, B + 4, "D")                   # 3.5 up: one running jump over it (Justin, 2026-11-23: "a 3rd one slightly lower")
k.cells(305, 305, B + 6, "D")                   # its middle 5.5 up
k.cells(308, 308, B + 8, "D")                   # 7.5 up
k.block(312, 330, B + 11, B + 13)               # the shelf, 11 to 13 up, nothing under it
k.block(323, 324, B, B + 11)                    # the wall under it

# ---- 13 HEAVY CUT: an armoured shade (only a charged move breaks its plates), held in by a gate
k.head.append("spawn 0 armoured 348 %d" % (k.row(B) - 1))
k.hold(362, B)

# ---- 14 FLAME, FORWARD: a shade in a cage across a thorn gap; its window is too low for her
k.ground(363, 371, B)
k.stand(366, B, "D")
k.ground(372, 374, B - 1)
k.brambles(372, 374, B - 1)
k.ground(375, 379, B + 1)                       # the cage's floor
k.block(375, 379, B + 3, B + 5)                 # its roof: the window is two blocks high
k.ground(379, 379, B + 5)                       # its back wall
k.stand(377, B + 1, "s")
k.ground(380, 389, B)
k.hold(386, B)

# ---- 15 FLAME, UP: a shade on a ledge in a pocket over a low ceiling; thorns in the pocket's mouth
k.ground(390, 412, B)
k.block(390, 410, B + 4, TOP)
k.cells(400, 400, B + 5, "^")
k.cells(400, 400, B + 6, "-")
clear(400, 400, B + 6, B + 8)
k.stand(400, B + 6, "s")
k.hold(412, B)

# ---- 16 FLAME, DOWN: a permanent root bridge over the well supports her while she casts through it.
k.ground(413, 440, B)
k.stand(416, B, "D")
clear(423, 425, B - 6, B)
k.cells(423, 425, B, "=")
k.cells(423, 425, B - 1, "^")
k.stand(424, B - 6, "s")
k.hold(432, B)

# ---- 17 THE BIG FLAME: down a drop, three shades in a cage; a dummy to fill her flames; the gate out
F = B - 10
k.ground(441, 481, F)
k.stand(447, F, "D")
k.ground(450, 452, F - 1)
k.brambles(450, 452, F - 1)
k.ground(453, 459, F + 1)
k.block(453, 459, F + 3, F + 5)
k.ground(459, 459, F + 5)
k.pack(F + 1, 454, 455, 456)
k.hold(461, F)

# ---- 18 PARRY: a clear lane for the seed's outward and return flights.
k.spawn("spitter", 468, F)
k.hold(470, F)
for u in (F + 1, F + 2, F + 3):
    k.cells(471, 471, u, "X")
k.block(481, 481, F, TOP)

k.at.update(glide=65, dash=104, slide=114, shaft=130, vine=180, pool=222, brambles=246, pack=274, shelf=312,
            heavy=348, fwd=377, up=400, down=424, big=454)

# The narration and its trigger columns live in notes/lines/tutorial.say.txt.
if __name__ == "__main__":
    k.write("--show" in sys.argv)
