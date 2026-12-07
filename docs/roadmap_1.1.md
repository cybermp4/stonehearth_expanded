# Stonehearth Expanded 1.1 - roadmap (2026-12-06)

Order agreed by the user 2026-12-06 ("Yes"); work starts after the 1.0 release. The next release after Public release 1.0 (v1.0.0).
(`docs/release_1.1_plan.md` is the plan of 1.0: it kept its old file name.)

Focus (user 2026-12-06): **more FPS**, **load times better than AOC's**, and **our own versions of AOC's performance
features**, now that we have the engine.

Rules that stay: exact changes (same game results) by default; anything that changes what players see or how the game
plays is an opt-in with its own yes; AOC's code is read only to compare, never copied; one benchmark set per section
(below), every table with a base-game column.

## Goals

| Goal | Today (1.0) | Target |
|---|---|---|
| Drawing FPS in a big town | Discord report: 45 fps without AOC, 80-90 with AOC + shadow mods (never measured here) | at least AOC's on the same save and settings, without its trade-offs |
| Save load, click to playable | 41-43 s on the 100 / 200 saves (base game 126-128 s) | faster than AOC on the same saves and mods (AOC's own claim: 38 s on its saves) |
| Game start to title screen | 27-28 s (base game 51 s) | faster than AOC (its claim: 21 s on its setup) |

## A. Measure first (one run set, decides the order of B and C)

1. **FPS: base / Expanded / AOC / both** on the 200 save, speed 1, Ultra shadows: `tools\aoc_fps_test.ps1` (ready,
   dry run OK, never run). Add the per-frame phases (`frame_clock`, `client_phases`) so we see where AOC's FPS comes from.
2. **Load time: Expanded vs AOC vs both** on the 100 and 200 saves, same mod set, start-to-title and click-to-playable
   (`tools\load_times.ps1` milestones). First side-by-side ever: AOC's numbers are from its own saves.

## B. FPS (client and render)

1. **Off-screen figures, engine version** (our own version of AOC's V-858): skip the scene-node update of figures no
   camera can see. Horde's node update is 13-15 % of the client thread in every view; AOC's Lua version (opt-in) halved
   it in its test (14 -> 7.2 %). Ours in the engine: exact, no server list, no visibility handles. Expected: the biggest
   FPS item.
2. **Stutter: `end update` / `process msgs`**: the worst frame each second comes from them (median 7.4 / p90 17.1 ms and
   9.0 / 17.7 ms, item 24 of the 1.0 plan). Find what `end update` does, then fix it.
3. **Zoomed-out animation**: 2.2 ms per frame left after the off-screen skip (13 % of the client thread). Options from
   `docs/lights_and_gpu_animation.md` (multi-threaded poses are built; GPU poses researched).
4. **Shadows: improve the base game's own** (user 2026-12-06: no shadow system of our own, no versions of AOC's
   shadows): make the stock shadows cheaper to draw at the same look and fix their flaws; a change to the look is its own
   yes.
5. **More client work on other cores** (item 22 candidates).

## C. Load time

1. **Catalog cache for every mod set** (our own version of AOC's V-1124, 11 s of its 38 s load): keep the built catalog
   keyed by the mods' content hashes (we already cache the hashes) and reuse it until a mod changes. AOC's is ACE-only and
   single player; ours would cover the base game, every mod set and multiplayer. Exact: rebuilt on any change.
2. **Mod Lua init runs twice** (once for the title screen, again for the game): find what can be kept when the result is
   the same.
3. **One resource reload instead of two** (about 2-3 s; needs a play test).
4. **Client garbage collection during the load** (33-36 s of one core): matters on 2-core PCs; lower it while loading.
5. **AOC's smaller record-based fixes** (recipes, game-master nodes, crafter files, material subsets): our own exact
   versions only where A.2 shows the time.

## D. AOC overlap

0. **Our fixes overtake AOC's** (user 2026-12-06: "for 1.1 add that our fixes should overtake AOC"): where both fix
   the same base-game / ACE bug, ours runs and AOC's steps aside at runtime, in every load order (AOC's settings
   never written). Go through every row of `docs/aoc_best_of.md` section 4 graded "AOC better" or "different scope"
   (today AOC's runs there: permit_reap, ladder_keep, unveil_once, unveil_when_clear, unveil_rescue, trapped_ladder,
   ipf_lease_index, task_wait_wake, ...): first bring ours up to what AOC's covers (our own code, never copied), then
   switch the row to ours, with an in-game check per row. AOC fixes of bugs we do not fix keep running; AOC's own
   bugs stay AOC's.
1. **Off-screen animation**: when our `anim_offscreen_skip` runs, AOC's figure hold (V-1119) and water-plant sway
   (V-1112) step back at runtime, after a measured comparison and a look in game (AOC's settings are never written). Its
   fish rest (V-1116), wild-animal rest (V-1140) and figure hiding (V-858) keep running: they save other things.
2. **Leftovers of item 35**: the 7 "AOC better" rows, PATCH 6 with AOC loaded first, and the AOC-covered bugs waiting for
   a yes / no each.
3. **AOC re-test** on 1.0 with the current AOC.

## E. Server tick (carried over)

1. **luabind boundary** (item 23): the census probe is ready (branch `lb-census-1-1`); it needs one 200-save 4x run.
2. **The Lua update itself** (item 26) and `lua_fastpaths` (built, off): one "on" run decides the default.
3. **Sensors on worker threads** (`sensor_mt=2`, item 22): verify run.

## F. Bugs and features carried over

- Multiplayer: the host leaves -> the guest gets a black screen (item 5; the user's test).
- Multiplayer chat: fine for 1.0, changes come in 1.1 (user 2026-12-06; details from the user).
- Fighters ignoring move orders in late game: the "hold still" / party-order fixes (item 18; not built, need a yes).
- ACE market stall: item tooltips stay open while scrolling, only with Expanded (item 20).
- Builds stuck on one block that is never mined or placed (item 31): one cause (B1, tall holes) is fixed and on in 1.0;
  stalled digs get a fallback in 1.0 (dig_unstick: does what a load does for a stalled zone, logs what it changed). 1.1:
  read players' dig_unstick log lines and fix the cause behind them (piecewise spot updates or leftover claims).
- Hearthling walled into a window gap that never got out (user 2026-12-06, screenshot: upper wall, standing between
  two windows, drop on both sides; idle while the others slept). The logs (`C:\Dev\trapped_logs_20261206`: the
  build installed 19:15 = package of 3046a380, AOC 0.99.3, ACE 0.9.6.22c) show that our `trapped_ladder` was NOT
  running: it steps back when AOC is installed ("its V-906 rescue ladder"), and AOC's V-906 did not free this one (no
  "V906 DELIVERED" line). The overlap table (`docs/aoc_best_of.md` 4.4) graded the pair "different scope: ours fast
  for small spots; AOC slower, catches anyone" and kept AOC's alone. This case says ours should run next to V-906
  (ours for walled-in spots, V-906's broad check kept): test both on a save with the stuck hearthling, with and
  without AOC, and make sure the two never ask for two ladders for one citizen.
  V-906's limits to check: it tests a path to the town's landing point every 30 game minutes, only for awake
  citizens, and skips ticks where most of the town has no path.
- Windows dragged off screen (GitHub issue #6, 1.0 plan item 15) is only half fixed (user 2026-12-06, RC6):
  `window_bounds.js` stops a window going off the TOP, but dragged down or to the sides a window can still be lost
  completely (and the 2 s pull-in does not bring it back). The code means to keep 80 px across and the title bar 40 px
  above the bottom, so its window box is the likely fault: it is the union of the window and its visible children,
  and a wide or tall see-through child (a wrapper, a hidden-but-visible element) can keep that box "on screen" while
  the window itself is gone. Check in game per window (stock, ACE, other mods), log each window's box during a drag,
  and measure only what is drawn.
- Launcher: a new setup with the SAME version number (an RC, a rebuilt package) shows "Ready to play" and PLAY starts
  the old install; only `--cli install` takes the new payload (user 2026-12-06: the RC6 setup ran at 21:28, the game
  still ran the 19:15 build). Offer UPDATE / Reinstall when the release payload differs from the installed one.
- Build ladders not taken down (item 32).
- Title screen: a third banner for the Workshop page (item 9; needs the link and the image).
- Title screen: a fade between the main menu's banners when they change (user 2026-12-06).
- Command reordering from the user's weapon mod (item 3; the user supplies it).
- Workshop item: unsubscribe it automatically once Expanded is installed (needs the Workshop item's ID).
- The generational GC as an opt-in player option (an in-game setting preferred).

## G. Release

- One benchmark set per section (A's set is the baseline; then after B, after C), base-game column, 15-minute window.
- Code signing / VirusTotal / Microsoft submission (left over from Beta 4).
- Workshop item update after the GitHub release (the version is in its README.txt).

## Proposed order

A (measure) -> C.1 catalog cache and B.1 off-screen figures (the two biggest expected wins) -> B.2 stutter -> D.1 ->
the rest by measured size. Each section ends with its benchmark set and a short "worth it / not worth it" report.
