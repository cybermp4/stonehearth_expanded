# Client thread: A9 (animation of every entity every frame) and A11 (terrain re-mesh after load)

Items A9 and A11 of `docs/aoc_vanilla_bugs.md` (the AOC README bug list in our own words; no AOC code read or used),
measured with the hook's `client_probe=1` (measurement only, off by default: `client_probe.tsv` once a second) and the
client-thread sampler (`native_prof_client=1`). Tool: `tools/client_probe_test.ps1` (one launch: town view at the
banner, zoomed in close, zoomed out; game running at speed 1), report `tools/client_probe_report.ps1`.

Run `20261119_062542`: copy of the 200 save, 2560x1441, every graphics option off, main's archives.

## A11: terrain re-mesh after load

**Mechanism (decompile).** The only caller is vanilla `stonehearth/services/client/seasons_render/seasons_render_service.lua`
(ACE does not override it): after `radiant:client:terrain_ready` it calls
`_radiant.renderer.set_terrain_color_map(palette, true)` with the current season's palette (and again at every step of a
season transition; Lua skips a palette equal to the last one it applied). The binding (0x1853CA0) copies the palette
into RenderTerrain (+0x2A8, setter 0xBD8990) without comparing it to the current one, then either (flag false,
0xBD7650) marks every tile dirty at once, or (flag true, 0xBD6250) puts every tile of the tile map (+0xC8) into a
"progressive" queue (+0x240; list +0x248, count +0x250) and registers the frame callback (0xBD83C0).

The dirty list does not hold tiles but **layers**: blocks of 256 x 500 x 256 blocks (constant at 0x2400290; a tile's
layer = floor(tile / size), 0x362DD0). RenderTerrain's frame callback (0xBD8B60) meshes every dirty layer (0xBD9580 ->
0xBD9340: all tiles of the layer, 6 face directions each, then one layer mesh) and moves exactly ONE tile from the
queue to the dirty list per frame (the 1 is a constant). So the progressive path re-meshes a whole layer for every
tile in the queue: each layer is re-meshed once per tile it holds. After the first re-mesh of a layer with the new
palette, the others produce the same geometry again.

**Measured (200 save, run `20261119_062542`).** At t = 56 s the first frame callback meshes the dirty list at load: 42
layers in 79.6 ms (1.9 ms per layer). At t = 59 s the palette arrives and the queue holds **6,530 tiles**; it is empty
at t = 122 s (63 s): 114.8 tiles/s at 114.3 FPS, one per frame (at 60 FPS ~110 s, at 30 FPS ~3.6 min). Each frame
costs **1.91 ms** (one layer mesh; max 9.9 ms): ~200 ms per second, ~20 % of the client thread for the whole time,
~12.5 s of client CPU in all, for a result that one mesh per layer (~42 x 1.9 ms = ~80 ms) also gives. (After the
queue is empty, ordinary terrain changes during play cost ~0.35 ms per frame on average; that is not A11.)

**Fix options and exactness.**

| Option | Picture | Client CPU |
|---|---|---|
| **Engine, built: `terrain_recolor_once=1`** (hook on 0xBD6250: queue one tile per layer, with the engine's own insert 0x6886D0 and frame-callback registration) | same end state (every layer re-meshed once with the new palette, as the first vanilla touch of that layer does; **checked in game, pixel-identical terrain**); the colours finish in ~(number of layers) frames instead of trickling for a minute | 200 save: 18 layer meshes, 22 ms in 18 frames, instead of 6,530 meshes (~12.5 s over 63 s) |
| Lua: first call without the flag | same end state, colours at once | all layers in ONE frame: ~80 ms once (an earlier estimate of 13 s assumed per-tile cost and was wrong) |
| Engine: N tiles per frame within a time budget | faster creep | the same ~12.5 s total. Not useful. |
| Engine: skip when the new palette equals the current one | exact | RenderTerrain already holds a 33-entry colour map when the season palette (33 entries) arrives at load (runs `095419` / `095845`), so this could apply if the two are equal; it would save only the 18 remaining layer meshes (~22 ms once per load) after the fix above. Not built. |
| Engine: give RenderTerrain the season palette before its first mesh | exact, no second pass | would save the same ~22 ms once per load; needs the palette before `terrain_ready` (a server round trip) and a change of load order. Not worth it after the fix above. |

`terrain_recolor_once=1` also logs, per colour change, the tile and layer counts; with `gfx_diag=1` a file
`terrain_remesh.req` in the run folder makes the hook re-mesh every layer at once with the current palette (the vanilla
non-progressive path), for a before/after screenshot check that the fixed pass left exactly what a full re-mesh gives.
Offline (`native/test/client_perf_test.cpp`): the layer key groups 200,000 random tile pairs exactly like the engine's
floor division (negative coordinates included).

**In game (run `20261119_095845`, 200 save copy, `terrain_recolor_once=1`).** Log: `colour change #1: 6530 tiles in 18
layers -> 18 queued`. `client_probe.tsv`: the queue holds 18 tiles at t = 58 s and is empty at t = 59 s (18 frames, 22.2 ms
of terrain meshing in all, max 3.8 ms in one frame; vanilla: 6,530 frames of ~1.9 ms over 63 s). End-state check: after
40 s at the banner the game is paused, screenshot, then every layer is re-meshed at once with the current palette
(`terrain_remesh.req`, the vanilla non-progressive path), screenshot again: the only pixels that differ (0.02 %, all
in one 190 x 33 px strip) are the UI's time bar in the bottom right corner; the terrain is identical. Images:
`docs/img/terrain_recolor/` (`recolor_once_end_state.png`, `diff_x8_full_remesh_minus_recolor_once.png`,
`only_difference_ui_time_bar.png`). Exact, so a default candidate.

## A9: every animated entity is posed every frame

**Mechanism (decompile).** Each AnimationController registers a per-frame callback "update animation" (0xBC1200). It
locks the entity (weak pointer) and calls the controller update (0xBC52D0): first the animation clock advances (a few
integer operations on the current animation state), then the pose step (0xBC1630) runs MoveNodes (0x742D70) over the
animation's bones; per bone a callback (0xBBFA00 -> 0xBBFBB0 -> 0xBC1360) looks up the bone node by name
(`Skeleton::get_bone_node` 0xBC7E70, a string-keyed map at Skeleton+8) and calls the node's `set_transform` (RenderNode
vtable +0xA8). Nothing on this path asks whether the entity is on screen. Skeleton `_visibleCount` (0xBC7FB0) is the
per-bone hide state of effects, not camera culling. Moving the bone nodes then makes Horde's scene update
(`update_nodes` 0x127DA40) recompute their transforms.

**Measured (200 save, game running).**

| View (`tools/client_probe_report.ps1`, phase edges trimmed) | FPS | "update animation" calls per frame | ms per frame | share of frame time |
|---|---|---|---|---|
| Town (banner), 101 s | 83.3 | 4,451 | 2.57 | 21.4 % |
| Zoomed in close (~8 hearthlings on screen), 149 s | 72.9 | 4,622 | 2.64 | 19.3 % |
| Zoomed out, 146 s | 68.5 | 4,740 | 2.66 | 18.2 % |

The work does not drop when almost nothing is on screen: every animated entity of the map is posed every frame (the
count grows slowly as the colony runs). Client-thread sampler (~81,000 samples per phase): town view "update
animation" 20.4 % inclusive, pose step 18.2 %, per-bone set + bone-name lookup 13.4 %, Horde `update_nodes` 15.4 %;
close view 18.2 / 16.0 / - / 13.7 %. Screenshots: `docs/img/client_probe/` (`probe_town.png`, `probe_close.png`;
the far view is in the run folder).

**Fix (visual only), built: `anim_offscreen_skip=1`** (`native/hook/client_perf.h`, off by default). A hook on the pose
step (0xBC1630) keeps the clock step (it runs before, in 0xBC52D0, so an entity is at the right point of its animation
when it comes back into view) and skips only the pose when nobody can see the entity:

- The entity's box: hooks on Horde's `SceneNode::setTransform` (matrix 0x1279B80, t/r/s 0x1279C50) note the first node
  a controller's pose moves (render thread only). From that bone node up, the highest of it and its first 12 ancestors
  whose box (+0x118) is valid, not empty and at most 96 blocks across, stopping at the first box-less node above it
  (group nodes carry no box); `anim_skip_level` 0.. picks a fixed number of parents instead. The choice is cached per
  controller (by Horde handle, resolved again each time with `SceneManager::resolveNodeHandle` 0x12787B0) and re-made
  every 16 checks. Plus `anim_skip_margin` blocks (default 4) all round, so an entity is posed a little before it
  enters the view.
- Cameras: every camera rendered in the last 250 ms (hook on `Renderer::render` 0x129D870 records the camera handle and
  pipeline), tested with Horde's own `Frustum::cullBox` (0x12A7350) on the camera's frustum (+0x230: 6 planes, normal
  + d, then the origin). The list is rebuilt once per frame. Ignored: cameras without a valid frustum, and the
  fog-of-war camera (orthographic, HordeRenderer 0x888610 `pipelines/fow.pipeline.xml` into `FogOfWarRT`, a box over
  the whole explored map: 1,300 x 1,300 blocks on the 200 save; it draws fog-of-war nodes, not entities), recognised
  as an orthographic camera wider than 512 blocks both ways. The portrait camera (orthographic, 2.5 blocks) counts.
- Shadows: the sun's 4 shadow-cascade matrices (light node +0x9E4, copied after `updateShadowMap` 0x12A1C90 for the
  directional light); a box whose projected x/y range overlaps a cascade's map area may cast a visible shadow and is
  posed. Offline check: the centre +- extent bound agrees with a brute-force 8-corner projection on 400,000 random
  boxes. Not yet seen in game: the dev copy's settings have `enable_shadows: false`, and `updateShadowMap` was never
  called in the probe runs.
- Never skipped: a controller's first 30 poses (new entities, portrait / preview copies; the first pose also names the
  node), and whenever no camera was rendered lately or no usable node is found.
- Skipping still does what the pose step does on every return path: it destroys its std::function argument (impl at
  +0x38, vtable +0x20).

Visible differences, by design: an entity coming into view can show the pose it had when it left for at most one
frame (the margin makes that rare); things attached to the bones of an unseen entity (carried items, bone effects)
stay where the bone was until it is posed again; a one-off portrait of an entity that is off screen in the main view
could show its last pose instead of the current one. Game logic does not use these client-side bone nodes.

**How the design was corrected by two probe launches (`anim_probe=1`, 200 save copy).**

1. Run `20261119_095419`: the render thread hung right after the first samples (the game then aborted on close,
   fail-fast code 7). Cause: an int read from a RenderNode at the wrong offset went to `resolveNodeHandle`, which takes
   `handle >> 26` as an index into a table vector (0x1278DF0) and throws when it is past the end. `node_of` now checks
   that index (and a null table) first; any other handle is safe (a binary search, 0x1278700, null when unknown).
2. Run `20261119_100332` (probe, then skip mode with every hook on; it skipped nothing, see 3): the first design read
   the bone's Horde handle out of its RenderNode by scanning for a self-consistent int. The offset differs per
   RenderNode kind (-76 to -124 in 60 samples), and the first match is often a node shared by many entities (38 of 60
   samples resolved to one node with an empty box at the origin). Replaced by the setTransform hooks above, which see
   the nodes the pose really moves.
3. Same run: the frustum planes start at +0x230 and the origin follows them (the first design read them 12 bytes too
   far on, judged every camera degenerate and tested none, so nothing was skipped). Cameras seen: the main camera
   (perspective), the fog-of-war camera (rendered every few frames, orthographic over the whole map) and the portrait
   camera (orthographic, small).

4. Same run, skip mode with every hook on but nothing skipped (so the cost of the hooks and look-ups alone; the
   reworked look-up is cheaper still: one cached node and a camera list built once per frame). 9 minutes, no error.
   "update animation" ms per frame vs run `062542` (no hooks): town 2.63 vs 2.57, close 2.64 vs 2.64, far 3.00 vs 2.66
   (that phase also ran at 61.6 vs 68.5 FPS, so its view differed). The pose step runs ~30,000 times a second
   (~1.8 M a minute, ~430 controllers), while "update animation" runs ~4,500 times per frame (~340,000 a second at
   76 FPS): only ~9 % of the updates reach the pose step (the others have nothing new to pose), and those ~9 % are the
   ~18 % of the client thread the sampler gives the pose step.

`anim_probe=1` (measurement only) writes `anim_probe.txt`: the cameras (frustum planes, kind, pipeline name), the sun's
matrices, then for 60 animated entities the first bone, the nodes their pose moved and the chain above the first one
(type, handle, box, position, inside / outside each camera, position in each shadow cascade) with the node the skip
would test and its verdict. Offline (`native/test/client_perf_test.cpp`): the frustum test with the planes of the
three cameras seen in game, and the climb rule on fake node chains (mesh under a bone, model above joints, an empty
box at the origin, a box wider than 96 blocks, fixed levels).

**In game: run `20261119_120539`** (200 save copy, `terrain_recolor_once=1,anim_probe=1,anim_offscreen_skip=1`, the
same scripted town / close / far phases as `062542`; 10 minutes, no error; probe first, skip mode from t 128 s, i.e.
before the town phase).

- Probe (60 controllers): the node the skip tests is the entity's model node (Horde type 8, one level above the first
  bone the pose moves) in all 59 samples with a node, boxes 1-7 blocks across (hearthlings ~2 x 3.4 x 1.5). The
  verdicts match the main camera exactly: 29 inside it -> posed, 30 outside -> skipped. One sample (6 bones, a model
  box 103 blocks tall) has no usable node and is never skipped. Cameras: main (perspective, used), fog of war
  (`pipelines/fow.pipeline.xml`, whole map, ignored), portrait (`pipelines/portrait.pipeline.xml`, 2.5 blocks, used
  while recent; it had last rendered 56 s before), and a gone camera with `pipelines/ui_only.pipeline.xml`. No shadow
  data (`enable_shadows: false` in the dev copy).
- Skip share per minute (`hook.log`): town 71 % / 85 %, close 91 / 92 / 91 %, far 43 / 34 / 31 %; ~2.9 M poses a
  minute (1.7-1.9 M zoomed out, where the frames got longer), ~440 controllers tracked, 0.24 % without a usable node,
  1 camera tested.
- "update animation" per frame and FPS (`tools/client_probe_report.ps1`):

| View | `062542` (no hooks) | `100332` (all hooks, nothing skipped) | `120539` (skip on) |
|---|---|---|---|
| Town | 2.57 ms, 83.3 FPS | 2.63 ms, 76.1 FPS | **0.91 ms, 119.1 FPS** |
| Close | 2.64 ms, 72.9 FPS | 2.64 ms, 75.6 FPS | **0.60 ms, 125.3 FPS** |
| Far | 2.66 ms, 68.5 FPS | 3.00 ms, 61.6 FPS | **2.20 ms, 77.3 FPS** |

  The frame time drops by more than the animation time (town: 12.0 -> 8.4 ms per frame, of which 1.7 ms is "update
  animation"): a skipped pose also spares the Horde side of its bone moves. Client-thread sampler, close view,
  inclusive samples per second vs `100332`: pose step 0xBC1630 102.5 -> 16.1, the engine's set-transform wrapper
  0x873920 37.9 -> 12.9. The rest of the gain is not broken down; FPS on this PC also varies between runs by ~10 %
  (`062542` vs `100332` town, both without skipping).
- Screenshots (`docs/img/client_probe/skip_on_town.png`, `skip_on_close.png`; far view in the run folder): hearthlings
  and animals posed normally (walking, carrying, working), including at the screen edges; no rest pose seen. A still
  image cannot show the one-frame stale pose an entity could have when it enters the view during a fast camera move:
  that is a play-test item.

**Status (2026-11-19 12:30).** Works in game; off by default (opt-in for now: visual only, but new). Not yet seen:
shadows on (the sun's cascades as a reason to pose), and a play test with fast camera moves and portraits of off-screen
entities.
