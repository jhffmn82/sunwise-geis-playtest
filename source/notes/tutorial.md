# The tutorial level

Asked for by Justin on 2026-11-23, while playing level 1 on the web link: "design a tutorial level, it should start
with movement end with the different types of attacks and a cast. And go through the full gambit of controls." Level 1's
on-screen messages are being removed (the biome1 session); this room is where the teaching words go.

Play it: `greybox\play.bat tutorial`. Written by `greybox\tools\room_tutorial.py` (`levels\tutorial.txt`); its scripted
run is `greybox\demos\tutorial.txt` (`python tools/record.py tutorial`). Greybox only, no painting. On the web link since 2026-11-23 (Justin: "Yes, tutorial first"): `web/build_level1.py`
writes a floor into its copy (`floors/web.txt`), so the link opens on the tutorial and its gate leads to level 1 and
the rooms after it. On a floor her health carries from room to room, so she starts level 1 with what the tutorial left.

One room, left to right, 476 blocks. Each beat has its words on the wall over it (keyboard / pad) and a piece of the
room that only that control gets her through. Numbers are blocks; "reach" is `tools/reach.py`'s table.

| # | Beat | What stands in her way | Why that control and no other |
|---|---|---|---|
| 1 | Move | open ground and a one-block step | the step is vaulted at a run, no press |
| 2 | Jump | a box 3 high | |
| 3 | Double jump | a wall 9 high | one jump and a ledge catch reach 7.6 (tried: she clung at 3.9 and slid off) |
| 4 | Glide (jump held after the double jump) | a thorn pit 26 wide | double jump and dash cross 19 (tried: thorns) |
| 5 | Dash | a shadow veil, shelf to sky | only a dash passes a veil |
| 6 | Slide (down at a run) | a wall with one block of air under it | **not forced**: a crawl (down when slow) also goes under |
| 7 | Wall cling and climb | a shaft 4 wide up to ground 14 high | no other way up; she ledge-catches the top |
| 8 | Vine | a thorn pit 50 wide, one vine 24 out | glide and dash cross 42; letting go of the vine gives her double jump and glide back |
| 9 | Swim | a pool 19 wide under a ceiling 3 over the banks | the ceiling keeps her low: her best jump and dash still land 6 short of the far bank |
| 10 | Swing: slash, backhand, spin | a bramble wall 3 thick under the ceiling | each swing takes one column |
| 11 | Running cut | a pack of four on a long run, behind a hold gate | **not forced**: standing swings kill them too |
| 12 | Down strike (pogo) | a shelf 11 to 13 up with nothing under it, a wall under it barring the way; three dummies, 3.5, 5.5 and 7.5 up | a double jump reaches 7.5 (tried: max 6 up); a bounce off a dummy gives the double jump back. The lowest was added 2026-11-23 (Justin: hard to hit, "a 3rd one slightly lower"): one running jump over it chains all three |
| 13 | Heavy cut (attack held, let go) | an armoured shade behind a hold gate | only a charged move breaks its plates (the big flame would too, but it is not taught yet) |
| 14 | Flame, forward | a shade in a cage across a 3-block thorn gap; the window is 2 blocks high | she is 2.25 tall: the window will not take her. A dummy before it ("two cuts give a flame back") |
| 15 | Flame, up | a shade on a ledge in a pocket over a 4-high ceiling, thorns in the pocket's mouth | flames pass a ledge going up; it sits 6 over her, out of sight and reach |
| 16 | Flame, down (in the air) | a permanent root bridge spans a three-block well, with thorns underneath and a shade at the bottom | she refills at the dummy, hops above the roots and casts through them |
| 17 | Big flame (flame held, let go) | down a 10-block drop, three shades in a cage 1 up, across a 3-block thorn gap | the tap throws one flame and the big one bursts on the rest: three kills from two flames. **Not forced**: the dummy in this part refills flames, so three small flames do it too. Without that dummy a player who arrived short of flames could not get out but by R |

Left out: the dive (down + dash in the air), the up-swing and air slash, walking (Alt), the art buttons (nothing reads
them yet).

## Checked (2026-11-23)

Every beat played headless by script, and each forced beat tried without its control (`--powers` with that one off,
or the move left out): without the double jump she clings at 3.9 and slides off the 9-high wall (at 7 high she had
ledge-caught it, so it was raised); without the glide, thorns; the pool's best jump and dash land 6 short; without the
bounces she rises 6 of the shelf's 11. The dash, walls, cages, pocket and well fail by how they are built.

The whole room by script (`python tools/record.py tutorial`): out by the gate at 95.8 s, no fall, all 11 enemies cut
down, one hit taken (the armoured shade's swipe). The running room's "never still over 0.5 s" line fails, as it
should here: she stops to cut dummies and throw.

Found on the way, not mine to change: the auto-player (`scripts/bot.gd`) lets go of a held attack after 42 steps
(0.7 s), but the heavy cut now needs `atk_charge_time` 1.0 s, so against an armoured enemy it only swings at the
plates and is put out. The script fights the armoured shade by hand instead.

## Changed after Justin played it (2026-11-23)

- The thrown flame (`tuning.cfg`, `[flame]`): `flame_throw` 500 to 1100, `flame_lift` 400 to 150, `flame_gravity`
  2000 to 700 ("it arcs too much and should fly more forward and faster with a slight arc"). The up and down throws
  share the gravity, so an up throw now rises about 17 blocks, not 6.
- The cast (`scripts/combat.gd`): nothing leaves her hand on the press. Let go before `charge_time`: a flame; held
  full and let go: the big flame alone, one flame spent ("pressing to charge the flame shoots the flame and then
  charges, wasting one of your charges"). The big flame finale still takes two flames: a tap, then the big one.
- A third, lower dummy on the bounce climb (above).

Rerun after the change: the tutorial (gate at 94.3 s, 11 of 11, one hit). spring_04, spring_05 and their low runs
go out in their first fight at 10 s, before any flame is thrown, so not from this; flame_yard has no gate.

## Painting it (set up 2026-11-23, not painted)

Justin: paint it with the jam's 2D level pipeline, layered parallax rooms, in a look "that isn't tied to any biome and
can be used in any of the trials from the hearth". Set up in the game's own copy of that painter (`levels\`):
`biomes\trial.json` (the jam's paint, light and scene wording, the jam's fae-anchor as concept), `kits\trial\raw\`
(the jam's fae_hollow sky, far, mid_a, mid_b, fore, plants_kit, thorns and vine, copied, not painted again),
`rooms\tutorial\art.json`, prompts written. The room was widened to 482 blocks (the painter's stretches are 30k + 32).

Waiting on Codex: Justin is out of credits (2026-11-23). `python tools/level_art.py cost tutorial` says 41
paintings: 7 kit pieces the jam never painted (brambles, grass, grass_tall, great_tree, prop_gate, rock, trees) and
34 pictures of the play plane. `trial.json` was reworded for the dusk forest the same day (the jam painter's own words
for the layers copied from it; the look numbers are the jam forest's defaults). Held by Justin until 2026-11-24.

## Painted and spoken (2026-11-24)

- **Painted** in the trials' look (`levels\biomes\trial.json`, kit `levels\kits\trial\`): 41 Codex paintings
  (7 kit, 34 play), built to `levels\rooms\tutorial\build\`. All 28 standing surfaces and 26 lips on their lines; two
  wall faces off: the shaft's outer face (col 130) 32 px out, and the down-flame well's wall (col 426) not painted as a
  face (no wording was given for the well, so the painter guessed). Frames looked at by eye.
- **Spoken**: the Hearthkeeper's 18 lines (`SAYS` in `tools\room_tutorial.py`, written to `levels\tutorial.say.txt`),
  read in "Wheel - Danu, the Hearthkeeper" by `tools\tutorial_voice.py` into `audio\narration\tutorial\` (1,459
  characters of ElevenLabs plan credits). `scripts\narration.gd` (hook in `main.gd`) plays each the first time she
  passes its column, its words as a subtitle with the buttons beneath; a line reached while another plays waits.
  The wall labels were taken out: dark words on the painting could not be read.
- At the scripted run's pace the lines from the down strike on fall up to one beat behind (their lines run 11 to 15
  s); a first-time player is slower.
- A fault of mine, fixed within the hour: the first `narration.gd` did not compile, which stopped `main.gd` and so
  every room for about ten minutes (2026-11-24).
- The web link copies the tutorial's painting and the narration (`web\build_level1.py`).

### Subtitles in the game's fonts (2026-11-24)
The fonts chat made Sunwise Geis (`fonts\README.md`). `scripts/narration.gd` now draws its own subtitle in place of
`hud.say`: her words in SunwiseHand 34 px (cream, dark outline), the buttons under them in SunwiseTitle 30 px gold
(`#F2B640`, outline `#341604`). Straight quotes become ’, which the fonts draw. The fonts are loaded with
`load_dynamic_font`, as hud.gd does: the .otf files have no import, so `load()` gives nothing.

### Justin's playthrough faults (2026-11-24 evening), fixed
- **Briar stayed after breaking:** `greybox/scripts/painted_room.gd` hides a painted bramble once its greybox column breaks (every painted room).
- **Top of the layer showing:** the leafy mid strip lagged 0.18 of the camera's climb, so in this room's 1200 px of climb its top came 96 px into the screen. `levels/biomes/trial.json` now sets `look.mid_v` 0.06.
- **Vegetation off a ledge, lone mossy block:** `level_art.py trim_lips`, switched on by `"trim_lips": true` in a room's art.json (only the tutorial for now). Past each ledge end it clears paint in the open air. In the last 120 px before an end it clears a flat slab 5 to 18 px over the line, 24 px or more wide. Cleared at cols 28, 91 and 330, plus the moss strip two blocks out over the vine pit (col 206).
- Not fixed: small steps in a top where two pictures meet (e.g. the double-jump wall's top). Justin photographed others like them, but they weren't on his list.

### Square steps (2026-11-24, Justin: "it looks like the greybox is still visible beyond the paint")
Codex painted the steps as boxes. `biomes/trial.json` "play" now asks for rounded shoulders and broken faces, and a repaint of `play_0_0` came out round (the old one is in `raw/tries_square/`). But the build squares it again. Codex paints the step up to 73 px narrower than its blocks, so `fit_plane` stretches the top out to the block's end and lifts the shoulder onto the line, leaving square corners and vertical faces. Neither leaving corners out of the rock fill nor letting a shoulder stop 36 px short changed that, and both were taken out again. The fix belongs in `fit_plane`: move a painted end sideways whole, keeping its shape, instead of reshaping it onto the box. Until then, repainting the other 33 pictures would not show.
